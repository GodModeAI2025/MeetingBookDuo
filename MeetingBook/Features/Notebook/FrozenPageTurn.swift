import SwiftUI
import AVFoundation
import MeetingBookCore

struct BookPageNumber: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let number: Int
    /// The number of pages in the book, shown after the page's own number.
    var total: Int? = nil
    /// The live notebook passes this, so a tap on the number asks for a page to go to. The turn picture passes nothing and stays plain text.
    var onTap: (() -> Void)? = nil
    var body: some View {
        let alignment: Alignment=typeSize.isAccessibilitySize ? .top : .center
        let label=HStack(spacing:4) {
            Text("Page \(number)")
            if let total {Text("of \(total)")}
        }.font(.caption)
        Group {
            if let onTap {
                // At least 44 points high for a finger, reaching a little past the foot; the text stays where the turn picture draws it.
                Button(action:onTap) {label.padding(.horizontal,8).frame(minHeight:44,alignment:alignment).contentShape(Rectangle())}.buttonStyle(FolioButtonStyle())
                    .accessibilityLabel(Text("Page \(number)")).accessibilityValue(total.map {Text("of \($0)")} ?? Text(verbatim:""))
                    .accessibilityHint(Text("Shows all pages to go to another one")).accessibilityIdentifier("notebook.folio.\(number)")
            } else {label}
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:alignment)
    }
}
/// Neither dimmed while the editor is disabled during a turn nor tinted: the live folio must look as the turn picture draws it.
private struct FolioButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {configuration.label.opacity(configuration.isPressed ? 0.5 : 1)}
}

/// The foot of a leaf: its page number and, on the active leaf, the save status. The resting book and the turn image both draw this view, so the status does not blink away during a turn.
struct BookFooter: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let number: Int
    var total: Int? = nil
    var state: EditorSession.SaveState? = nil
    var onTap: (() -> Void)? = nil
    var body: some View {
        BookPageNumber(number:number,total:total,onTap:onTap).frame(maxWidth:.infinity)
            .overlay(alignment:typeSize.isAccessibilitySize ? .bottom : .trailing) {
                if let state {
                    status(state).font(.caption2).fixedSize(horizontal:false,vertical:typeSize.isAccessibilitySize)
                        .padding(.trailing,typeSize.isAccessibilitySize ? 0 : 12)
                        .frame(maxWidth:typeSize.isAccessibilitySize ? .infinity : 120,alignment:typeSize.isAccessibilitySize ? .center : .trailing)
                        // Full width at large sizes; the number beneath it must still take the tap.
                        .allowsHitTesting(false)
                }
            }
    }
    @ViewBuilder private func status(_ state: EditorSession.SaveState) -> some View {
        switch state {
        case .saved: Text("Saved locally").foregroundStyle(.secondary)
        case .dirty: Text("Unsaved changes")
        case .saving: ProgressView("Saving")
        case .conflict: Text("Conflict: draft retained").foregroundStyle(.red)
        case .failed(let message): Text(message).foregroundStyle(.red)
        }
    }
}

struct FrozenPageTurn: UIViewRepresentable {
    @Environment(\.paperAppearance) private var paperAppearance
    let source: UIImage
    let destination: UIImage
    let completion: () -> Void
    func makeUIView(context: Context) -> SnapshotTurnView { SnapshotTurnView(source:source,destination:destination,completion:completion) }
    func updateUIView(_ view: SnapshotTurnView,context: Context) {view.backgroundColor=paperAppearance.uiColor}
}
final class SnapshotTurnView: UIView {
    private let source=UIImageView(),destination=UIImageView()
    private let completion: () -> Void
    private var started=false
    init(source: UIImage,destination: UIImage,completion: @escaping () -> Void) {
        self.completion=completion
        super.init(frame:.zero);backgroundColor = .clear
        self.source.image=source;self.destination.image=destination
        for image in [self.source,self.destination] { image.contentMode = .scaleAspectFit;image.autoresizingMask=[.flexibleWidth,.flexibleHeight];addSubview(image) }
        self.destination.isHidden=true
        accessibilityLabel=String(localized:"Turning frozen page preview")
    }
    required init?(coder:NSCoder) { nil }
    override func layoutSubviews() { super.layoutSubviews();source.frame=bounds;destination.frame=bounds }
    override func didMoveToWindow() {
        super.didMoveToWindow();guard window != nil,!started else { return };started=true
        DispatchQueue.main.async { [weak self] in
            guard let self,self.window != nil else { return }
            UIView.transition(from:self.source,to:self.destination,duration:0.2,options:[.transitionCrossDissolve,.showHideTransitionViews]) { [weak self] _ in
                guard let self,self.window != nil else { return };PageTurnSound.turnEnded(completed:true);self.completion()
            }
        }
    }
}

@MainActor enum NotebookFrozenRenderer {
    static func image(activeID: UUID,notes: [Note],sessions: [UUID:EditorSession],store: NotebookStore,presentation: BookPresentation,offset: CGPoint = .zero,enlarged: Bool = false,density: CGFloat = 1,dynamicType: DynamicTypeSize = .large,symbols: PersonalSymbolStore? = nil,dark: Bool = false) async throws -> UIImage {
        let pair=NotebookSearch.spreadIDs(active:activeID,notes:notes)
        let ids: [UUID?]=presentation.spread ? (presentation.indexPresented ? [nil,activeID] : [pair.left,pair.right]) : [activeID]
        var images:[UIImage?]=[]
        var paper="classic"
        for id in ids {
            guard let id else {images.append(nil);continue}
            let content: PageContent
            if let editor=sessions.values.first(where:{$0.drafts[id] != nil}) {
                guard !editor.hasCurrentAssetWrites,!editor.strokeActive else {throw EditorOperationError.inProgress}
                content=editor.drafts[id]!.content
            } else {content=try await store.openPage(id:id).content}
            if id == activeID {paper=PageRenderer.paper(of:content)}
            let resources=try await PageRenderer.resources(for:content,store:store)
            images.append(try PageRenderer.image(content,resources:resources,scale:max(1,BookPresentation.pageScale(presentation.contentFrames[images.count].size,enlarged:enlarged)*density),dark:dark))
        }
        let format=UIGraphicsImageRendererFormat();format.scale=density;format.opaque=true
        return UIGraphicsImageRenderer(size:presentation.size,format:format).image { context in
            PageRenderer.paperColor(paper,dark:dark).setFill();context.fill(CGRect(origin:.zero,size:presentation.size))
            for (index,image) in images.enumerated() {
                let frame=presentation.contentFrames[index]
                let leaf=presentation.written[index]
                context.cgContext.saveGState();context.cgContext.clip(to:frame)
                if let image {
                    let scale=BookPresentation.pageScale(frame.size,enlarged:enlarged)
                    var origin=BookPresentation.viewportOffset(offset,scale:scale,viewport:frame.size)
                    // With the keyboard up the live page scrolls further than a full leaf allows. The turn image keeps that position, or the text would jump down before the page turns.
                    if ids[index] == activeID { origin.y=min(max(0,offset.y*scale),1000*scale) }
                    image.draw(in:CGRect(x:frame.minX-origin.x,y:frame.minY-origin.y,width:720*scale,height:1000*scale))
                } else if !(presentation.indexPresented && index == 0) {
                    let placeholder=ImageRenderer(content:BookPlaceholder(paper:paper,add:index == 1,enlarged:enlarged).environment(\.personalSymbols,symbols).environment(\.dynamicTypeSize,dynamicType).environment(\.paperViewportOffset,offset).paperContext(PaperAppearance(defaultPaper:paper,dark:dark)).frame(width:frame.width,height:frame.height))
                    placeholder.scale=density
                    placeholder.uiImage?.draw(in:frame)
                }
                context.cgContext.restoreGState()
                let numbers=LibraryRules.displayNumbers(notes:notes)
                if let id=ids[index],let number=numbers[id] {
                    // A page no editor holds is as saved as the store has it.
                    let state=id == activeID ? sessions.values.lazy.compactMap({$0.drafts[id]?.state}).first ?? .saved : nil
                    let footer=ImageRenderer(content:BookFooter(number:number,total:numbers.count,state:state).environment(\.dynamicTypeSize,dynamicType).foregroundStyle(Color(uiColor:.label)).environment(\.colorScheme,dark ? .dark : .light).frame(width:leaf.width,height:presentation.footerHeight))
                    footer.scale=density
                    footer.uiImage?.draw(in:CGRect(x:leaf.minX,y:leaf.maxY-presentation.footerHeight,width:leaf.width,height:presentation.footerHeight))
                }
            }
            if presentation.spread {
                let binding=ImageRenderer(content:BookBinding(frame:presentation.binding(offset:offset,enlarged:enlarged)).frame(width:presentation.size.width,height:presentation.size.height))
                binding.scale=density
                binding.uiImage?.draw(at:.zero)
            }
        }
    }
}


/// The sound of a leaf that has turned. Only a turn that went through is heard, and only while the setting is on.
@MainActor enum PageTurnSound {
    /// The player; a test puts a counter here. Under test the leaf turns in silence: with several simulators at work the Mac's audio service answers late,
    /// and the audio engine then stops the app (seen in the Build 33 gate). A UI test is known by one of the app's own test switches, the host of the unit tests by XCTest being loaded.
    static var play: () -> Void={ if NSClassFromString("XCTestCase") == nil,!ProcessInfo.processInfo.environment.keys.contains(where:{ $0.hasPrefix("MEETINGBOOK_") }) { LeafRustle.shared.play() } }
    static func turnEnded(completed: Bool,defaults: UserDefaults = .standard) {
        guard completed,defaults.object(forKey:"pageTurnSound") as? Bool ?? true else {return}
        play()
    }
}
/// A rustle of paper made here, so no recording comes with the app: a short burst of noise filtered to the band of paper, rising softly and dying away.
/// It sounds beside other audio and keeps silent with the ring switch.
@MainActor private final class LeafRustle {
    static let shared=LeafRustle()
    private let engine=AVAudioEngine(),player=AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer?
    private init() {
        let rate=44_100.0,length=0.3,format=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)
        buffer=format.flatMap {AVAudioPCMBuffer(pcmFormat:$0,frameCapacity:AVAudioFrameCount(rate*length))}
        if let buffer,let samples=buffer.floatChannelData?[0] {
            buffer.frameLength=buffer.frameCapacity
            // Two one-pole filters leave about 600 Hz to 6 kHz, where paper rustles; quiet, so it never stands out.
            var high: Float=0,low: Float=0
            for index in 0..<Int(buffer.frameLength) {
                let time=Float(index)/Float(rate)
                high+=0.6*(Float.random(in:-1...1)-high);low+=0.08*(high-low)
                samples[index]=(high-low)*min(1,time/0.05)*exp(-time/0.07)*0.3
            }
        }
        if let format {engine.attach(player);engine.connect(player,to:engine.mainMixerNode,format:format)}
    }
    func play() {
        guard let buffer else {return}
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient,options:.mixWithOthers)
            if !engine.isRunning {try engine.start()}
            player.scheduleBuffer(buffer,at:nil,options:.interrupts);player.play()
        } catch {}
    }
}

struct LeafTurnTransaction {
    let token: UUID
    let source: UUID
    let target: UUID
    private(set) var resolved=false
    mutating func finish(token: UUID,completed: Bool) -> UUID? {
        guard token == self.token,!resolved else {return nil}
        resolved=true
        return completed ? target : nil
    }
}

struct LeafPreparationKey: Equatable {
    var store: UUID
    var restore: Int
    var revision: Int
    var active: UUID
    var presentation: BookPresentation
    var offset: CGPoint
    var enlarged: Bool
    var density: CGFloat
    var contents: [UUID:PageContent]
    var notes: [Note] = []
    var epoch: Int = 0
    var dynamicType: DynamicTypeSize = .large
    var broadEdges=true
    /// Where the edges are not broad: the strip in drawing mode that takes the leaf from a finger that draws, in the empty margin of the page.
    var drawingEdge: CGFloat=0
    var dark=false
}

struct LeafTurnPlan {
    let centerSpine: Bool
    let supportsCurl: Bool
    let frame: CGRect
    let previous: UUID?
    let next: UUID?
    private let previousIDs: [UUID]
    private let nextIDs: [UUID]
    init(active: UUID,notes: [Note],presentation: BookPresentation) {
        let ids=LibraryRules.orderedNotes(notes).flatMap(\.pageIDs)
        let index=ids.firstIndex(of:active) ?? 0
        let pages=presentation.pages
        centerSpine=presentation.spread && !presentation.indexPresented &&
            abs(pages[0].width-pages[1].width)<0.5 && abs(pages[0].height-pages[1].height)<0.5 &&
            abs(pages[0].minY-pages[1].minY)<0.5 && abs(pages[0].maxX-pages[1].minX)<0.5
        supportsCurl = !presentation.spread || centerSpine
        frame=supportsCurl ? (centerSpine ? pages[0].union(pages[1]) : pages[0]) : CGRect(origin:.zero,size:presentation.size)
        let start=presentation.spread ? (index == 0 ? -1 : (index%2 == 0 ? index-1 : index)) : index
        let step=presentation.spread ? 2 : 1
        previousIDs=(start-step..<start).compactMap {ids.indices.contains($0) ? ids[$0] : nil}
        nextIDs=(start+step..<start+step+step).compactMap {ids.indices.contains($0) ? ids[$0] : nil}
        previous=previousIDs.first;next=nextIDs.first
    }
    func direction(to id: UUID) -> UIPageViewController.NavigationDirection? {
        if previousIDs.contains(id) {return .reverse}
        if nextIDs.contains(id) {return .forward}
        return nil
    }
}

struct PreparedLeaves {
    let token=UUID()
    let key: LeafPreparationKey
    let plan: LeafTurnPlan
    let targets: [UUID]
    let images: [UIImage]
    let current: Int
}

struct NativeLeafPager: UIViewControllerRepresentable {
    let leaves: PreparedLeaves
    var destination: UUID? = nil
    let onBegin: (UUID,UUID) -> Bool
    let onFinish: (UUID,UUID,Bool) -> Void
    /// Whether a finger on the paper may take hold of the leaf, asked as it touches down. The corners and edges of the leaf always do.
    var mayGrab: (() -> Bool)? = nil
    func makeUIViewController(context: Context) -> LeafPagerController {
        let controller=LeafPagerController(leaves:leaves,destination:destination,onBegin:onBegin,onFinish:onFinish)
        controller.mayGrab=mayGrab
        return controller
    }
    func updateUIViewController(_ controller: LeafPagerController,context: Context) {}
    static func dismantleUIViewController(_ controller: LeafPagerController,coordinator: ()) {controller.invalidate()}
}

final class LeafHitView: UIView {
    static let cornerHeight: CGFloat=80
    var broadEdges=true
    var drawingEdge: CGFloat=0
    var turning=false
    /// The pager shows a turn, in flight or finished. Until it rests again no second turn begins on it: the leaf in view belongs to the page it was promised to.
    var shown=false
    /// A refused turn still runs its course unseen. Until it has ended and the pager stands on its page again, no further turn begins on it.
    var refused=false
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {!shown && !refused && super.gestureRecognizerShouldBegin(gesture)}
    // For UI tests, which cannot see the hidden pager: whether it shows a leaf.
    override var accessibilityValue: String? {get {shown ? "shown" : "rest"} set {}}
    var edgeInsets=UIEdgeInsets.zero
    /// How far the leaves run on past the written pages. Under the system's column the leaf carries the rail, and the strip opposite stays bare: neither takes hold of the page.
    /// The lower corners begin above the strip the system keeps at the lower edge.
    var reach=UIEdgeInsets.zero
    /// Outer edges of the book. Their corners stay finger-sized where the tool rail stands in the system's side column and leaves no margin on the leaf.
    var outerEdges=(left:false,right:false)
    override func point(inside point: CGPoint,with event: UIEvent?) -> Bool {
        guard super.point(inside:point,with:event) else {return false}
        if event?.allTouches?.contains(where:{$0.type == .pencil}) == true {return false}
        if turning {return true}
        let width=bounds.width-reach.left-reach.right,height=bounds.height-reach.bottom,x=point.x-reach.left
        guard x>=0,x<=width else {return false}
        // Only outer corners grow; an edge at the binding keeps its existing writing boundary.
        let wideLeft=edgeInsets.left>0 || outerEdges.left,wideRight=edgeInsets.right>0 || outerEdges.right
        let leftCorner=CGSize(width:wideLeft ? BookPresentation.commandMargin : 44,height:wideLeft ? Self.cornerHeight : 44)
        let rightCorner=CGSize(width:wideRight ? BookPresentation.commandMargin : 44,height:wideRight ? Self.cornerHeight : 44)
        if x<leftCorner.width && (point.y<leftCorner.height || point.y>height-leftCorner.height) {return true}
        if x>width-rightCorner.width && (point.y<rightCorner.height || point.y>height-rightCorner.height) {return true}
        let strip=broadEdges ? 44 : drawingEdge
        guard strip>0 else {return false}
        let left=edgeInsets.left,right=width-edgeInsets.right
        return (x>=left && x<=left+strip) || (x<=right && x>=right-strip)
    }
}

/// Stands in front of the page view controller as the delegate of the pan that curls a leaf.
/// The page view controller answers through delegate methods that UIKit does not publish, among them whether a turn may begin at all.
/// Without that answer a pull towards a page that does not exist begins, and only the bare leaves past the book refuse it. Whatever this object does not answer itself therefore goes on to it.
final class LeafGrabGate: NSObject,UIGestureRecognizerDelegate {
    // Held, not merely known: UIKit notes once which questions this object answers, and a question passed on must always find the page view controller.
    nonisolated(unsafe) var owner: UIGestureRecognizerDelegate?
    var receives: (UIGestureRecognizer,UITouch) -> Bool={_,_ in false}
    var besideOthers: () -> Bool={false}
    func gestureRecognizer(_ gesture: UIGestureRecognizer,shouldReceive touch: UITouch) -> Bool {receives(gesture,touch)}
    func gestureRecognizer(_ gesture: UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {besideOthers()}
    override func responds(to selector: Selector!) -> Bool {super.responds(to:selector) || owner?.responds(to:selector) == true}
    override func forwardingTarget(for selector: Selector!) -> Any? {owner?.responds(to:selector) == true ? owner : super.forwardingTarget(for:selector)}
}

final class LeafPagerController: UIViewController,UIPageViewControllerDataSource,UIPageViewControllerDelegate {
    static let grabName="notebook.leafGrab"
    #if DEBUG
    /// For UI tests: MEETINGBOOK_TEST_UNGUARDED_TURN=1 withholds the page view controller's own answer to a pull, so a turn begins where UIKit would have refused it.
    private static let unguarded=ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_UNGUARDED_TURN"] == "1" && UUID(uuidString:ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil
    #else
    private static let unguarded=false
    #endif
    var mayGrab: (() -> Bool)?
    private var grab: UIGestureRecognizer?
    private let gate=LeafGrabGate()
    let pager: UIPageViewController
    private let leaves: PreparedLeaves
    private let destination: UUID?
    private let onBegin: (UUID,UUID) -> Bool
    private let onFinish: (UUID,UUID,Bool) -> Void
    private var controllers: [UIViewController]=[]
    private var pending: UUID?
    private var valid=true
    private var started=false
    private var hit: LeafHitView {view as! LeafHitView}
    init(leaves: PreparedLeaves,destination: UUID?,onBegin: @escaping (UUID,UUID)->Bool,onFinish: @escaping (UUID,UUID,Bool)->Void) {
        self.leaves=leaves;self.destination=destination;self.onBegin=onBegin;self.onFinish=onFinish
        pager=UIPageViewController(transitionStyle:.pageCurl,navigationOrientation:.horizontal,options:[.spineLocation:NSNumber(value:(leaves.plan.centerSpine ? UIPageViewController.SpineLocation.mid : .min).rawValue)])
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder:NSCoder) {nil}
    override func loadView() {view=LeafHitView();view.backgroundColor = .clear}
    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier="notebook.leafPager"
        view.accessibilityElementsHidden=true
        for image in leaves.images {
            let controller=UIViewController(),imageView=UIImageView(image:image)
            imageView.contentMode = .scaleAspectFit;imageView.isUserInteractionEnabled=true;controller.view=imageView;controllers.append(controller)
        }
        pager.delegate=self
        // The edge spine uses UIKit's translucent reverse; only a center spine displays two real sides.
        pager.isDoubleSided=leaves.plan.centerSpine
        addChild(pager);view.addSubview(pager.view);pager.didMove(toParent:self)
        pager.setViewControllers(pair(leaves.current),direction:.forward,animated:false)
        pager.dataSource=destination == nil ? self : nil
        // UIKit permits relocating these recognizers; the clear edge host remains hittable while snapshots are hidden.
        // A pager that only plays a turn has no data source and takes no finger: a turn begun with no leaf to show stops the app.
        for gesture in pager.gestureRecognizers {gesture.isEnabled=destination == nil;view.addGestureRecognizer(gesture)}
        pager.view.alpha=destination == nil ? 0 : 1;hit.shown=destination != nil
        hit.broadEdges=leaves.key.broadEdges;hit.drawingEdge=leaves.key.drawingEdge
        let p=leaves.key.presentation
        let activeRight=p.spread && leaves.plan.frame == p.pages.last
        hit.outerEdges=leaves.plan.centerSpine ? (true,true) : (p.spread && !activeRight,!p.spread || activeRight)
        hit.edgeInsets=UIEdgeInsets(top:0,left:hit.outerEdges.left ? p.rail : 0,bottom:0,right:hit.outerEdges.right ? p.rail : 0)
        let frame=leaves.plan.frame
        hit.reach=UIEdgeInsets(top:0,left:max(0,(p.written.map(\.minX).min() ?? frame.minX)-frame.minX),bottom:max(0,frame.maxY-(p.written.map(\.maxY).max() ?? frame.maxY)),right:max(0,frame.maxX-(p.written.map(\.maxX).max() ?? frame.maxX)))
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews();pager.view.frame=view.bounds
        // Outer commands stay live and stationary while the paper and its folio turn beneath them.
        let mask=CAShapeLayer(),path=UIBezierPath(rect:view.bounds)
        let margin=BookPresentation.commandMargin,corner=LeafHitView.cornerHeight
        let height=max(0,view.bounds.height-corner*2)
        if hit.edgeInsets.left>0 {path.append(UIBezierPath(rect:CGRect(x:0,y:corner,width:margin,height:height)))}
        if hit.edgeInsets.right>0 {path.append(UIBezierPath(rect:CGRect(x:view.bounds.width-margin,y:corner,width:margin,height:height)))}
        // On iPhone Duo the rail stands in the system's column, which the leaf reaches under at rest. The rail stays in view while the leaf turns.
        if hit.reach.right>0 {path.append(UIBezierPath(rect:CGRect(x:view.bounds.width-hit.reach.right,y:0,width:hit.reach.right,height:view.bounds.height)))}
        mask.path=path.cgPath;mask.fillRule = .evenOdd;pager.view.layer.mask=mask
        // Feedback from the iPhone Duo: a finger that does not draw should take hold of the paper wherever it touches the page.
        // The pan that curls the leaf therefore listens on the root of the scene: it sees a finger anywhere on the paper, and the editor underneath keeps its taps.
        if destination == nil,grab == nil,valid,view.window != nil,let pan=pager.gestureRecognizers.first(where:{$0 is UIPanGestureRecognizer}),
           let root=Array(sequence(first:view as UIView,next:{$0.superview is UIWindow ? nil : $0.superview})).last,root !== view {
            gate.owner=Self.unguarded ? nil : pan.delegate
            gate.receives={[weak self] gesture,touch in self?.receives(gesture,touch) ?? false}
            gate.besideOthers={[weak self] in self?.onPaper ?? false}
            pan.delegate=gate;pan.name=Self.grabName;root.addGestureRecognizer(pan);grab=pan
        }
        if let destination,!started,view.window != nil {
            started=true
            DispatchQueue.main.async { [weak self] in self?.turn(to:destination) }
        }
    }
    private var sides: Int {leaves.plan.centerSpine ? 2 : 1}
    private func pair(_ index: Int) -> [UIViewController] {Array(controllers[(index*sides)..<(index*sides+sides)])}
    private func target(for controller: UIViewController?) -> UUID? {
        guard let controller,let index=controllers.firstIndex(where:{$0 === controller}) else {return nil}
        return leaves.targets[index/sides]
    }
    private func turn(to target: UUID) {
        guard valid,let index=leaves.targets.firstIndex(of:target),index != leaves.current else {return}
        hit.turning=true;pending=target
        pager.setViewControllers(pair(index),direction:index>leaves.current ? .forward : .reverse,animated:true) { [weak self] finished in self?.finish(completed:finished) }
    }
    // The pan outlives the view of this controller, for it listens on the root of the scene. As a precaution it is ended before the leaves go,
    // so that a pan in flight is not handed on to a pager that has lost its pages.
    func invalidate() {valid=false;release();pager.gestureRecognizers.forEach {$0.isEnabled=false};pager.delegate=nil;pager.dataSource=nil}
    private func release() {if let grab {grab.isEnabled=false;grab.view?.removeGestureRecognizer(grab);grab.delegate=gate.owner};grab=nil}
    deinit {MainActor.assumeIsolated {release()}}
    // Whether the touch the pan follows came down on the paper. There the scroll view of the page has a pan of its own that would shut this one out,
    // as it would the sideways drag of the editor; corners and edges of the leaf keep the rules the page view controller gives them.
    private var onPaper=false
    private func drop(_ gesture: UIGestureRecognizer) {gesture.isEnabled=false;gesture.isEnabled=true}
    private func receives(_ gesture: UIGestureRecognizer,_ touch: UITouch) -> Bool {
        guard valid,view.window != nil,!((hit.shown || hit.refused) && gesture.numberOfTouches == 0) else {return false}
        // Corners and edges of the leaf take whatever touches them, as before.
        if touch.view === view {if gesture.numberOfTouches == 0 {onPaper=false};return true}
        let held=gesture.numberOfTouches>0 && onPaper
        // On the paper only one finger takes the leaf. The Pencil never does, and a hand that holds a leaf lets go when the Pencil or a second finger comes down: they belong to the page.
        guard touch.type == .direct,gesture.numberOfTouches == 0 else {if held {drop(gesture)};return false}
        // A picture that takes a held finger keeps that finger: the leaf under it does not lift while the finger settles. A swipe across it still turns the page, by the editor's own drag.
        // A board that spans the page takes only a tap, so there the leaf lifts as on bare paper.
        if touch.view is PictureView,touch.view?.gestureRecognizers?.contains(where:{$0 is UILongPressGestureRecognizer && $0.isEnabled}) == true {return false}
        let point=touch.location(in:view)
        let paper=view.bounds.inset(by:UIEdgeInsets(top:0,left:hit.reach.left+hit.edgeInsets.left,bottom:hit.reach.bottom,right:hit.reach.right+hit.edgeInsets.right))
        // A drag in the block being written belongs to its caret and selection.
        guard paper.contains(point),mayGrab?() == true,
              !sequence(first:touch.view,next:{$0?.superview}).contains(where:{($0 as? UITextView)?.isFirstResponder == true}) else {return false}
        onPaper=true
        return true
    }
    private func finish(completed: Bool) {
        guard valid else {return}
        guard let target=pending else {
            // A refused turn has ended. Where it went through, the hidden pager returns to the page it stands for, once UIKit is done with the turn.
            guard completed,!hit.shown else {hit.refused=false;return}
            DispatchQueue.main.async { [weak self] in
                guard let self,self.valid else {return}
                if self.pending == nil,!self.hit.shown {self.pager.setViewControllers(self.pair(self.leaves.current),direction:.forward,animated:false)}
                self.hit.refused=false
            }
            return
        }
        pending=nil;hit.turning=false
        if !completed {pager.view.alpha=0;hit.shown=false}
        PageTurnSound.turnEnded(completed:completed)
        onFinish(leaves.token,target,completed)
    }
    // UIKit asks which leaf lies the way of a pull before the pull begins and once more as it begins. Where the second answer is none it stops the app, as it did on an iPhone Duo.
    // Past the leaves there is therefore always a bare one. It stands for no page, so a turn towards it is refused like any other.
    func pageViewController(_ pageViewController: UIPageViewController,viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard valid else {return nil}
        guard let index=controllers.firstIndex(where:{$0 === viewController}),index>0 else {return UIViewController()}
        return controllers[index-1]
    }
    func pageViewController(_ pageViewController: UIPageViewController,viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard valid else {return nil}
        guard let index=controllers.firstIndex(where:{$0 === viewController}),index+1<controllers.count else {return UIViewController()}
        return controllers[index+1]
    }
    func pageViewController(_ pageViewController: UIPageViewController,willTransitionTo pendingViewControllers: [UIViewController]) {
        // A refused turn runs its course under the hidden pager and is taken back when it has ended: the pager is never set anew under a leaf in flight.
        guard let target=target(for:pendingViewControllers.first),onBegin(leaves.token,target) else {hit.refused=true;return}
        pending=target;hit.turning=true;hit.shown=true;pager.view.alpha=1
    }
    func pageViewController(_ pageViewController: UIPageViewController,didFinishAnimating finished: Bool,previousViewControllers: [UIViewController],transitionCompleted completed: Bool) {finish(completed:completed)}
}

@MainActor extension NotebookFrozenRenderer {
    static func leaves(key: LeafPreparationKey,notes: [Note],sessions: [UUID:EditorSession],store: NotebookStore,destination: UUID? = nil,symbols: PersonalSymbolStore? = nil) async throws -> PreparedLeaves {
        let plan=LeafTurnPlan(active:key.active,notes:notes,presentation:key.presentation)
        let targets=[plan.previous,key.active,plan.next].compactMap{$0}.map {target in
            if let destination,plan.direction(to:target) == plan.direction(to:destination),target != key.active {return destination}
            return target
        }
        var images:[UIImage]=[]
        for target in targets {
            try Task.checkCancellation()
            let sourceEditor=sessions.values.first{$0.drafts[key.active] != nil}
            let targetEditor=sessions.values.first{$0.drafts[target] != nil}
            let sameNote=sourceEditor != nil && sourceEditor === targetEditor
            let offset=sameNote ? key.offset : .zero
            let enlarged=sameNote ? key.enlarged : targetEditor?.enlarged == true
            let snapshot=try await image(activeID:target,notes:notes,sessions:sessions,store:store,presentation:key.presentation,offset:offset,enlarged:enlarged,density:key.density,dynamicType:key.dynamicType,symbols:symbols,dark:key.dark)
            let pair=NotebookSearch.spreadIDs(active:target,notes:notes)
            let frames=plan.centerSpine ? key.presentation.pages : [key.presentation.pages[key.presentation.spread && pair.right == target ? 1 : 0]]
            for frame in frames {
                let format=UIGraphicsImageRendererFormat();format.scale=key.density;format.opaque=true
                let leaf=UIGraphicsImageRenderer(size:frame.size,format:format).image {_ in snapshot.draw(at:CGPoint(x:-frame.minX,y:-frame.minY))}
                images.append(leaf)

            }
        }
        try Task.checkCancellation()
        return PreparedLeaves(key:key,plan:plan,targets:targets,images:images,current:targets.firstIndex(of:key.active)!)
    }
}
