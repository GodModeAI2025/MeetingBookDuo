import SwiftUI
import UIKit

@MainActor @Observable final class BookCoverPresentation {
    enum HingeState: Equatable {case unknown,closed,partiallyOpen,fullyOpen}
    private(set) var isOpen=false
    private(set) var lastHinge: HingeState?
    init(lastHinge: HingeState? = nil) {self.lastHinge=lastHinge}
    /// Until when a fold that is only now reported leaves the book open.
    @ObservationIgnored private var heldUntil=Date.distantPast
    func open() {isOpen=true}
    /// Opens the book for a link or a file that brought the app forward. The hinge is reported only once the app is in front, a moment after the link: the first report of a folded Duo,
    /// or a fold made while the app was away. Either shut the book the link had just opened, so on the folded Duo a link ended on the cover.
    /// Measured in the simulator: 0.17 s between link and report. Five seconds leave room; nobody folds the device that soon after arriving.
    func arrive(now: Date=Date()) {isOpen=true;heldUntil=now.addingTimeInterval(5)}
    func close() {isOpen=false}
    func updateHinge(_ state: HingeState?,now: Date=Date()) {
        guard let state,state != .unknown,state != lastHinge else {return}
        // Only a fold or unfold moves the cover; partly open to flat keeps a manual choice.
        let wasOpen=lastHinge.map{$0 != .closed};lastHinge=state
        if wasOpen != (state != .closed),state != .closed || now>=heldUntil {isOpen=state != .closed}
    }
}

extension EnvironmentValues {
    @Entry var coverPresentation: BookCoverPresentation? = nil
    /// A PostScript name, so each title line can set its own size in it.
    @Entry var coverTitleFont="Caveat-Regular"
    /// The published personal faces a title line can use, registered in this process.
    @Entry var coverFonts: [(name:String,label:String)]=[]
    @Entry var notebookCovered=false
}

/// The interaction belongs to this view's scene; detachment is not a fold.
struct NotebookHingeObserver: UIViewRepresentable {
    let presentation: BookCoverPresentation
    func makeUIView(context: Context) -> UIView {
        let view=UIView();view.isUserInteractionEnabled=false
        if #available(iOS 27.1, *) {
            let interaction=UIHingeInteraction { [weak presentation] _,update in
                let state:BookCoverPresentation.HingeState?
                switch update.hinge?.status {
                case .unknown: state = .unknown
                case .closed: state = .closed
                case .partiallyOpen: state = .partiallyOpen
                case .fullyOpen: state = .fullyOpen
                case nil: state=nil
                @unknown default: state=nil
                }
                presentation?.updateHinge(state)
            }
            view.addInteraction(interaction)
        }
        return view
    }
    func updateUIView(_ uiView: UIView,context: Context) {}
    static func dismantleUIView(_ uiView: UIView,coordinator: ()) {
        for interaction in uiView.interactions {uiView.removeInteraction(interaction)}
    }
}

/// Apply at presentation boundaries, so an open draft is covered without dismissal.
private struct BookCoverShield: ViewModifier {
    @Environment(\.coverPresentation) private var presentation
    @Environment(\.bookCover) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.coverFonts) private var fonts
    @State private var customizing=false
    var allowInitiallyClosed=false
    var offersDesign=true
    /// Set on the root cover only: there the closed book moves along the shelf.
    var switchBook: ((UUID?) async -> Bool)? = nil
    var removal: (title:String,notes:Int,pages:Int,remove:()->Void)? = nil
    @State private var hasBeenOpen=false
    @State private var shelfDrag: CGFloat=0
    @State private var shelfVertical: Bool?
    /// Resets when the drag ends or is cancelled; onEnded never runs for a cancelled one.
    @GestureState private var shelfTracking=false
    @State private var scrollingTitle: CGRect?
    @State private var atNewBook=false
    @State private var turning=false
    @State private var creating=false
    @State private var newBookError: String?
    /// The height the cover fills, safe areas included: one book's distance from the next.
    @State private var shelfHeight: CGFloat=0
    private var covered: Bool {presentation?.isOpen == false && (!allowInitiallyClosed || hasBeenOpen)}
    private var shelf: BookShelf? {switchBook == nil ? nil : BookShelf.current}
    private enum Stop {case book(UUID?),newBook,back}
    /// Where a move up (toward later books) or down leads from what is shown; nil where the shelf ends.
    private func stop(_ shelf:BookShelf,up:Bool) -> Stop? {
        if atNewBook {return up ? nil : .back}
        guard let index=shelf.ids.firstIndex(of:shelf.active) else {return nil}
        if !up {return index>0 ? .book(shelf.ids[index-1]) : nil}
        return index+1<shelf.ids.count ? .book(shelf.ids[index+1]) : shelf.unreadable ? nil : .newBook
    }
    private func move(_ shelf:BookShelf,up:Bool,height:CGFloat) -> (()->Void)? {
        guard !customizing,!turning,let target=stop(shelf,up:up) else {return nil}
        return {go(target,up:up,height:height)}
    }
    private func go(_ target:Stop,up:Bool,height:CGFloat) {
        guard !turning else {return}
        turning=true
        Task {
            defer {turning=false}
            if !reduceMotion {withAnimation(.easeOut(duration:0.22)) {shelfDrag=up ? -height : height};try? await Task.sleep(for:.milliseconds(220))}
            // Unfolded or opened by a link meanwhile: the book that was shown stays the one under the cover.
            guard presentation?.isOpen != true else {shelfDrag=0;return}
            switch target {
            case .newBook: atNewBook=true;AccessibilityNotification.Announcement(String(localized:"New book")).post()
            case .back: atNewBook=false
            case .book(let id): if await switchBook?(id) == true {return}
                withAnimation(reduceMotion ? nil : .spring(response:0.3,dampingFraction:0.85)) {shelfDrag=0};return
            }
            shelfDrag=0
        }
    }
    private func createBook(_ shelf:BookShelf) {
        guard !creating else {return}
        creating=true;newBookError=nil
        Task {
            defer {creating=false}
            // A refused switch says why; the new book then waits on the shelf next to the shown one, so another tap makes no second book.
            do {let id=try await shelf.create();if await switchBook?(id) != true {atNewBook=false}} catch {newBookError=error.localizedDescription}
        }
    }
    @ViewBuilder private func shownCover(_ presentation:BookCoverPresentation,next:(()->Void)?=nil,previous:(()->Void)?=nil) -> some View {
        BookCoverView(configuration:store?.snapshot.configuration ?? BookCoverConfiguration(),open:presentation.open,customize:offersDesign ? {customizing=true} : nil,nextBook:next,previousBook:previous,
                      notice:shelf?.unreadable == true ? String(localized:"The list of books could not be read. Nothing was changed.") : nil)
    }
    @ViewBuilder private func picture(_ stop:Stop?,_ shelf:BookShelf) -> some View {
        switch stop {
        case .book(let id)?: ClosedCoverPicture(configuration:shelf.cover(id).snapshot.configuration)
        case .back?: ClosedCoverPicture(configuration:shelf.cover.snapshot.configuration)
        case .newBook?: NewBookPage(shelf:shelf)
        case nil: EmptyView()
        }
    }
    private func shelfCover(_ shelf:BookShelf,_ presentation:BookCoverPresentation) -> some View {
        let height=shelfHeight
        return ZStack {
            if shelfDrag != 0 {picture(stop(shelf,up:shelfDrag<0),shelf).offset(y:shelfDrag<0 ? height+shelfDrag : shelfDrag-height)}
            Group {
                if atNewBook {NewBookPage(shelf:shelf,create:{createBook(shelf)},creating:creating,error:newBookError,previous:move(shelf,up:false,height:height))}
                else {shownCover(presentation,next:move(shelf,up:true,height:height),previous:move(shelf,up:false,height:height))}
            }.offset(y:shelfDrag)
        }
        .onPreferenceChange(ScrollingCoverTitle.self) {scrollingTitle=$0}
        .simultaneousGesture(DragGesture(minimumDistance:10,coordinateSpace:.global)
            .updating($shelfTracking) {_,state,_ in state=true}
            .onChanged {value in
                // Decided once, at the start, by the rule the band uses too: a pull on the band, or a long title being scrolled, never also moves the book.
                if shelfVertical == nil {shelfVertical=scrollingTitle?.contains(value.startLocation) != true && BookCoverView.vertical(value.translation)}
                guard shelfVertical == true else {return}
                let dy=value.translation.height
                shelfDrag=stop(shelf,up:dy<0) == nil ? dy*0.2 : dy
            }
            .onEnded {value in
                defer {shelfVertical=nil}
                guard shelfVertical == true else {return}
                let dy=value.translation.height,predicted=value.predictedEndTranslation.height
                if let target=stop(shelf,up:dy<0),abs(dy)>height*0.25 || (abs(predicted)>height*0.5 && (predicted<0) == (dy<0)) {go(target,up:dy<0,height:height)}
                else {withAnimation(reduceMotion ? nil : .spring(response:0.3,dampingFraction:0.85)) {shelfDrag=0}}
            },isEnabled:!customizing && !turning && !creating)
            .onChange(of:shelfTracking) {_,on in if !on,!turning {shelfVertical=nil;withAnimation(reduceMotion ? nil : .spring(response:0.3,dampingFraction:0.85)) {shelfDrag=0}}}
            // Where this book stands on the shelf, so a second book never hides the first one unseen. VoiceOver has the actions instead.
            // At the foot of the cover: its head is where the system keeps its status items on the iPhone Duo.
            .overlay(alignment:.bottomTrailing) {
                if shelf.ids.count>1,!atNewBook,let index=shelf.ids.firstIndex(of:shelf.active) {
                    VStack(spacing:2) {Image(systemName:"chevron.up");Text(verbatim:"\(index+1) / \(shelf.ids.count)");Image(systemName:"chevron.down")}
                        .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.8)).padding(CoverTitleLayout.margin).accessibilityHidden(true).allowsHitTesting(false)
                }
            }
            .background {Color.clear.ignoresSafeArea().onGeometryChange(for:CGFloat.self) {$0.size.height} action: {shelfHeight=$0}}
    }
    func body(content: Content) -> some View {
        ZStack {
            content
                .environment(\.notebookCovered,covered)
                .opacity(covered ? 0 : 1)
                .accessibilityHidden(covered)
                .allowsHitTesting(!covered)
            // The saved cover is read a moment after launch. Until then the default cover would flash before a designed one.
            if covered,let presentation,store?.loaded != false {
                ZStack {if let shelf {shelfCover(shelf,presentation)} else {shownCover(presentation)}}
                        .transition(reduceMotion ? .opacity : .asymmetric(insertion:.opacity,removal:.modifier(active:CoverOpening(angle:-88,opacity:0),identity:CoverOpening(angle:0,opacity:1))))
            }
        }
            .background {CoverSheetKeyboard(covered:covered).frame(width:0,height:0)}
            #if DEBUG
            .overlay(alignment:.topTrailing) {
                if ProcessInfo.processInfo.environment["MEETINGBOOK_SYNTHETIC_HINGE"] == "1",
                   UUID(uuidString:ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil,
                   let presentation {
                    Button(presentation.isOpen ? "Synthetic fold" : "Synthetic unfold") {
                        presentation.updateHinge(presentation.isOpen ? .closed : .fullyOpen)
                    }.accessibilityIdentifier("cover.syntheticHinge").buttonStyle(.bordered)
                }
            }
            #endif
            .animation(reduceMotion ? .easeOut(duration:0.15) : .easeInOut(duration:0.32),value:covered)
            .onChange(of:presentation?.isOpen,initial:true) {_,open in if open == true {hasBeenOpen=true;atNewBook=false;shelfDrag=0;shelfVertical=nil}}
            .sheet(isPresented:$customizing) {if let store {CoverSettingsView(store:store,fonts:fonts,removal:removal).bookCoverShield(allowInitiallyClosed:true,offersDesign:false)}}
    }
}
private struct CoverOpening: ViewModifier {
    var angle: Double
    var opacity: Double
    func body(content:Content) -> some View {content.rotation3DEffect(.degrees(angle),axis:(x:0,y:1,z:0),anchor:.leading,perspective:0.35).opacity(opacity)}
}
extension View {
    func bookCoverShield(allowInitiallyClosed:Bool=false,offersDesign:Bool=true,switchBook:((UUID?) async -> Bool)? = nil,removal:(title:String,notes:Int,pages:Int,remove:()->Void)? = nil) -> some View {
        modifier(BookCoverShield(allowInitiallyClosed:allowInitiallyClosed,offersDesign:offersDesign,switchBook:switchBook,removal:removal))
    }
}

/// The neighbour on the shelf while the book is dragged. A still picture without buttons, so there is never a second Open book.
private struct ClosedCoverPicture: View {
    let configuration: BookCoverConfiguration
    var body: some View {
        GeometryReader { safeArea in
            BookCoverArtwork(configuration:configuration,fillsViewport:true,bandInset:safeArea.safeAreaInsets.trailing).ignoresSafeArea()
            BookCoverTitle(lines:configuration.titleLines,plate:configuration.plate) {index,font in Text(configuration.titleLines[index].text).font(font)}
                .frame(width:CoverTitleLayout.width(safeArea:safeArea.size),alignment:.leading)
                .padding(.top,CoverTitleLayout.top(safeArea:safeArea.size)).padding(CoverTitleLayout.margin)
        }.environment(\.coverTitleFont,"Caveat-Regular").accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// After the last book: the place where a new one is made.
private struct NewBookPage: View {
    let shelf: BookShelf
    var create: (()->Void)?
    var creating=false
    var error: String?
    var previous: (()->Void)?
    @Environment(\.personalSymbols) private var symbols
    var body: some View {
        ZStack {
            BookCoverColor.graphite.materialColor.ignoresSafeArea()
            VStack(spacing:16) {
                if creating {ProgressView().tint(.white).frame(minWidth:44,minHeight:44)}
                else {
                    Button {create?()} label: {Label("New book",systemImage:"plus").padding(.horizontal,16).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                        .buttonStyle(.plain).foregroundStyle(.white).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:10))
                        .disabled(create == nil || shelf.busy).accessibilityIdentifier("shelf.new")
                        .accessibilityActions {if let previous {Button("Previous book",action:previous)}}
                }
                if let error {Text(error).font(.callout).foregroundStyle(.white).multilineTextAlignment(.center).accessibilityIdentifier("shelf.error")}
            }.padding(CoverTitleLayout.margin)
        }
        .background {if let previous {Button("Previous book",action:previous).keyboardShortcut(.upArrow,modifiers:[]).opacity(0).allowsHitTesting(false).accessibilityHidden(true)}}
        .preferredColorScheme(.dark)
    }
}

/// Only this attached window is inspected; editor text uses its own marked-text-preserving suspension.
private struct CoverSheetKeyboard: UIViewRepresentable {
    let covered: Bool
    final class Anchor: UIView {
        weak var suspended: UIView?
        var selection: UITextRange?
        func update(_ covered:Bool) {
            if covered {
                func firstResponder(_ view:UIView) -> UIView? {
                    if view.isFirstResponder {return view}
                    return view.subviews.lazy.compactMap {firstResponder($0)}.first
                }
                guard suspended == nil,let window,let view=firstResponder(window),!(view is TextBlockView),let input=view as? any UITextInput else {return}
                suspended=view;selection=input.selectedTextRange;view.resignFirstResponder()
            } else if let view=suspended {
                if view.window != nil {view.becomeFirstResponder();(view as? any UITextInput)?.selectedTextRange=selection}
                suspended=nil;selection=nil
            }
        }
    }
    func makeUIView(context:Context) -> Anchor {Anchor()}
    func updateUIView(_ view:Anchor,context:Context) {DispatchQueue.main.async {[weak view] in view?.update(covered)}}
}
