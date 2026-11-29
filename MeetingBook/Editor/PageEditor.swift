import SwiftUI
import PhotosUI
import MeetingBookCore

enum EditorCommandSymbol: String, CaseIterable {
    case dismiss="keyboard.chevron.compact.down",mode="pencil.and.outline",previous="chevron.left",next="chevron.right",undo="arrow.uturn.backward",page="doc"
}

struct PageEditor: View {
    @Environment(\.paperAppearance) private var paperAppearance
    // A closed cover hides these buttons, but their keyboard shortcuts would still reach them.
    @Environment(\.notebookCovered) private var notebookCovered
    // The bar above the keyboard is hosted on its own and inherits nothing; its page menu gets these handed over.
    @Environment(\.bookActions) private var bookActions
    @Environment(\.personalSymbols) private var personalSymbols
    @Bindable var session: EditorSession
    var navigationPending=false
    var indexIsPresented=false
    var indexPaper: AnyView? = nil
    var onIndex: (() -> Void)? = nil
    var bookmarkButton: AnyView? = nil
    var workspaceCommands: AnyView? = nil
    var libraryCommands: AnyView? = nil
    var navigationIDs: [UUID]? = nil
    var onNavigate: ((UUID) -> Void)? = nil
    var leadingPageNumber: Int? = nil
    var trailingPageNumber: Int? = nil
    var leadingPaper: AnyView? = nil
    var leadingIsIndex=false
    var trailingPaper: AnyView? = nil
    private var pageIDs: [UUID] { navigationIDs ?? session.snapshot.note.pageIDs }
    // Leaving a page with an open composition fails as a conflict; the buttons wait for the composition instead.
    private var composing: Bool { session.drafts.values.contains(where: \.markedText) }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var keyboardActions=EditorKeyboardActions()
    @State private var softwareKeyboardVisible=false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @ScaledMetric(relativeTo:.caption) private var footerHeight: CGFloat = 34
    @State private var viewportOffset=CGPoint.zero
    // Where the drag on the page beside began and how far it had come. SwiftUI ends a drag it cancels without a word, so a new drag is told by where it began.
    @State private var besideDrag=(start:CGPoint.zero,moved:CGSize.zero)
    // Every page change makes a new editor. Starting it from "no column" put the rail on the leaf for a moment and took it off again;
    // that change of geometry cancels a page turn and could leave the book without its turn layer. A new editor starts from the last measurement.
    // shortcut: one value for all windows, corrected by the probe within a frame; make it per scene if a second window ever shows a different bar edge.
    private static var measuredBar: (edge: HorizontalEdge?,inset: CGFloat,lower: CGFloat)=(nil,0,0)
    @State private var barEdge: HorizontalEdge?=PageEditor.measuredBar.edge
    @State private var sideInset: CGFloat=PageEditor.measuredBar.inset
    // What the window keeps free at its lower edge. Read from the window, so the keyboard does not move it.
    @State private var lowerInset: CGFloat=PageEditor.measuredBar.lower
    // shortcut: no API gives the extent of the status items at the head of the column. On the outer display of the Duo simulator they end near 150 pt; on the device the owner saw icons at the top run into them (Build 22), which he did not name further. The outer display therefore shows at most eight buttons, which begin where the rail of Build 20 began, and the two buttons over the index stand 68 pt lower there. Revisit when the device can be measured.
    private static let columnHead: CGFloat=172
    private static let outerIndexHead: CGFloat=240
    // For tests on the iPad simulator, MEETINGBOOK_SYNTHETIC_DUO="column,lower,fold" lays the book out as the inner display of iPhone Duo does: 951 x 669 points, the system column at the right, the strip at the lower edge and the fold down the middle, "flat", "bent" or "none".
    // No simulator shows a spread beside the column; the Duo simulator has no inner display.
    private static let syntheticDuo: (column: CGFloat,lower: CGFloat,fold: String)? = {
        #if DEBUG
        let environment=ProcessInfo.processInfo.environment
        guard UUID(uuidString:environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil,let parts=environment["MEETINGBOOK_SYNTHETIC_DUO"]?.split(separator:","),parts.count == 3,
              let column=Double(parts[0]),let lower=Double(parts[1]) else {return nil}
        return (column,lower,String(parts[2]))
        #else
        return nil
        #endif
    }()
    private var railColumn: CGFloat {Self.syntheticDuo?.column ?? (barEdge == .trailing ? sideInset : 0)}
    private var lowerStrip: CGFloat {Self.syntheticDuo?.lower ?? lowerInset}
    private static func syntheticFold(_ size: CGSize) -> [BookPresentation.Exclusion] {
        switch syntheticDuo?.fold {
        case "flat": [.init(frame:CGRect(x:size.width/2,y:0,width:0,height:size.height),division:true,active:false)]
        case "bent": [.init(frame:CGRect(x:size.width/2-30.5,y:0,width:61,height:size.height),division:true,active:true)]
        default: []
        }
    }
    @State private var photo: PhotosPickerItem?
    @State private var showingPhotoPicker=false
    @State private var showingSources=false
    @State private var error: String?
    @State private var altText=""
    @State private var editingAlt=false
    var body: some View {
        VStack(spacing:0) {
            GeometryReader { geometry in
                // On iPhone Duo the system keeps a column for its status items along the trailing edge. The tool rail stands in it below them, and the leaves keep their whole width for the page.
                let column=railColumn
                let railInColumn=column>=BookPresentation.commandMargin
                // With the rail in the column this view reaches into it and down to the lower edge of the display. The leaves fill the display; what is written stays inside the safe area.
                let lower=railInColumn ? lowerStrip : 0
                let presentation=BookPresentation.resolve(geometry,regular:horizontalSizeClass == .regular,accessibility:typeSize.isAccessibilitySize,layoutDirection:layoutDirection,indexPresented:indexIsPresented,footerHeight:footerHeight,rail:railInColumn ? 0 : BookPresentation.commandMargin,column:railInColumn ? column : 0,bottom:lower,regions:Self.syntheticFold(geometry.size))
                let activeIndex=presentation.spread && (indexIsPresented || leadingPaper != nil) ? 1 : 0
                let active=presentation.contentFrames[activeIndex]
                let passive=presentation.spread ? (indexIsPresented || leadingIsIndex ? presentation.written[0] : presentation.contentFrames[leadingPaper != nil ? 0 : 1]) : .zero
                let activeLeaf=presentation.written[activeIndex]
                let hidingEditor=indexIsPresented && !presentation.spread
                let numbers=presentation.leafPageNumbers(active:(pageIDs.firstIndex(of:session.activePageID) ?? 0)+1,leading:leadingPageNumber,trailing:trailingPageNumber,activeOnRight:leadingPaper != nil)
                let binding=presentation.binding(offset:viewportOffset,enlarged:session.enlarged)
                let sides=presentation.spread && !indexIsPresented && !leadingIsIndex ? leadingPageNumber.flatMap { left in trailingPageNumber.map { right in
                    // The other page comes forward by the way a tap on it takes. As with the arrows, not while a composition is open: leaving the page then fails as a conflict.
                    PageSides(left:left,right:right,rightActive:leadingPaper != nil) { toRight in if !composing,toRight != (leadingPaper != nil),pageIDs.indices.contains((toRight ? right : left)-1) {onNavigate?(pageIDs[(toRight ? right : left)-1])} }
                } } : nil
                ZStack(alignment:.topLeading) {
                ZStack(alignment:.topLeading) {
                    paperAppearance.color
                    CanvasHost(session:session,indexObscuresEditor:hidingEditor,error:$error,keyboardCommands:AnyView(keyboardCommands.environment(\.personalSymbols,personalSymbols).environment(\.bookActions,bookActions).environment(\.pageSides,sides).paperContext(paperAppearance)),onOffset:{ value in if viewportOffset != value {viewportOffset=value} },onSoftwareKeyboard:{softwareKeyboardVisible=$0},onTurn:{turnByDrag($0,spread:presentation.spread && !indexIsPresented)},keyboardActions:keyboardActions,outerEdgeLeft:presentation.spread && activeIndex == 0,sheetUp:showingSources,onAltText:{
                        if let id=session.selectedElementID,let image=session.activeContent.images.first(where: { $0.id == id }) { altText=image.altText;editingAlt=true }
                    })
                        .frame(width:active.width,height:active.height).position(x:active.midX,y:active.midY)
                        .allowsHitTesting(!hidingEditor && !session.isUnavailable).accessibilityHidden(hidingEditor)
                    if presentation.spread {
                        (indexIsPresented ? indexPaper : (leadingPaper ?? trailingPaper))
                            .environment(\.paperViewportOffset,viewportOffset)
                            .frame(width:passive.width,height:passive.height).position(x:passive.midX,y:passive.midY)
                            // The page beside the active one turns with a sideways drag in every mode; nothing is written on it. Enlarged, it moves both pages as the active one does.
                            .simultaneousGesture(DragGesture(minimumDistance:24).onChanged { value in
                                guard session.enlarged else {return}
                                keyboardActions.controller?.scrollPage(by:PageCanvasController.scrollStep(start:value.startLocation,moved:value.translation,after:besideDrag));besideDrag=(value.startLocation,value.translation)
                            }.onEnded { value in
                                defer {besideDrag=(.zero,.zero)}
                                if session.zoom == 1,!session.enlarged,let step=PageCanvasController.turnStep(for:CGPoint(x:value.translation.width,y:value.translation.height)) {turnByDrag(step,spread:true)}
                            },including:indexIsPresented || leadingIsIndex ? .subviews : .all)
                        BookBinding(frame:binding)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    if hidingEditor {
                        indexPaper.environment(\.indexCommandsInRail,railInColumn).frame(width:activeLeaf.width,height:activeLeaf.height).position(x:activeLeaf.midX,y:activeLeaf.midY)
                    }
                    if !hidingEditor && !softwareKeyboardVisible && !railInColumn {
                        edgeCommands(coveringIndex:false).frame(width:BookPresentation.commandMargin,height:max(0,activeLeaf.height-LeafHitView.cornerHeight*2),alignment:.top)
                            .position(x:presentation.spread && activeIndex == 0 ? activeLeaf.minX+BookPresentation.commandMargin/2 : activeLeaf.maxX-BookPresentation.commandMargin/2,y:activeLeaf.midY)
                    }
                    ForEach(presentation.written.indices,id: \.self) { index in
                        if let number=numbers[index] {
                            // Disabled while a tap could do nothing, so VoiceOver says so; the button style keeps the number looking as it does in a turn picture.
                            BookFooter(number:number,total:pageIDs.count,state:presentation.written[index] == activeLeaf ? session.saveState : nil,onTap:bookActions.goToPage)
                                .disabled(session.isUnavailable || session.navigationLocked || session.strokeActive || composing || notebookCovered || navigationPending)
                                .frame(width:presentation.written[index].width,height:footerHeight)
                                .position(x:presentation.written[index].midX,y:presentation.written[index].maxY-footerHeight/2)
                        }
                    }
                }.contentShape(.accessibility,Rectangle())
                 .accessibilityElement(children:.contain).accessibilityIdentifier("notebook.paper")
                 .frame(width:geometry.size.width,height:geometry.size.height)
                    if railInColumn && !softwareKeyboardVisible {
                        // Below the status items at the head of the column; the system starts its own bar items at about this height.
                        // Over the index the two buttons stand at the head, where the search field's keyboard does not reach.
                        let outer=geometry.size.width<600
                        let height=max(0,geometry.size.height-lower-(outer && hidingEditor ? Self.outerIndexHead : Self.columnHead))
                        edgeCommands(coveringIndex:hidingEditor,full:!outer).frame(width:column,height:height,alignment:hidingEditor ? .top : .bottom)
                            // The hand that reaches for the right page at the edge of the unfolded display lands on this column; a sideways pull there turns as the arrows do.
                            .contentShape(Rectangle())
                            .simultaneousGesture(DragGesture(minimumDistance:24).onEnded { value in
                                if !hidingEditor,session.zoom == 1,let step=PageCanvasController.turnStep(for:CGPoint(x:value.translation.width,y:value.translation.height)) {turnByDrag(step,spread:presentation.spread)}
                            })
                            .position(x:geometry.size.width-column/2,y:geometry.size.height-lower-height/2)
                    }
                }
                 .environment(\.pageSides,sides)
                 .preference(key:BookPresentationPreference.self,value:presentation)
                 .preference(key:PaperViewportPreference.self,value:viewportOffset)
            }
            .ignoresSafeArea(.container,edges:railColumn>=BookPresentation.commandMargin ? (lowerStrip>0 ? [.trailing,.bottom] : .trailing) : [])
            // The synthetic Duo takes the size of its inner display, in the upper left corner, where the turn layer of the notebook expects the paper.
            // The outer frame takes whatever height it is offered: reporting 669 above the keyboard made the notebook centre the book and push it 150 points up.
            .frame(width:Self.syntheticDuo == nil ? nil : 951,height:Self.syntheticDuo == nil ? nil : 669).frame(minWidth:0,maxWidth:.infinity,minHeight:0,maxHeight:.infinity,alignment:.topLeading)

        }
        // Measured on a view that stays inside the safe area, so the width of the column does not change when the paper view reaches into it.
        .background {GeometryReader {proxy in Color.clear.preference(key:SideInsetPreference.self,value:proxy.safeAreaInsets.trailing)}}
        .onPreferenceChange(SideInsetPreference.self) {sideInset=$0;Self.measuredBar.inset=$0}
        .paperSurface()
        .background {VerticalBarProbe(edge:$barEdge,lower:$lowerInset).frame(width:0,height:0)}
        .onChange(of:barEdge) {_,edge in Self.measuredBar.edge=edge}
        .onChange(of:lowerInset) {_,inset in Self.measuredBar.lower=inset}
        .ignoresSafeArea(.keyboard,edges:.bottom)
        .disabled(session.navigationLocked && !session.retainsTypingFocusDuringTurn)
        .allowsHitTesting(!session.navigationLocked)
        .interactiveDismissDisabled(session.strokeActive)
        .task {
            await session.loadFonts();if let warning=session.errorMessage { error=warning };await session.recoverBoards()
            #if DEBUG
            await Self.receiveTestPhoto(session)
            #endif
        }
        .photosPicker(isPresented:$showingPhotoPicker,selection:$photo,matching:.images)
        .preference(key:NoteSheetUp.self,value:showingPhotoPicker || editingAlt || session.board != nil || showingSources)
        // It shows contact data, so it hides under the closed cover like the rest of the book.
        .sheet(isPresented:$showingSources,onDismiss:{ SourceSearch.shared.reset() }) {
            SourcesSheet(picture:{ item,offset in let token=session.beginAssetWrite(pageID:session.activePageID);try await session.importImage(completingAssetToken:token,offset:offset) { try await SourcesSheet.pictureData(item) } },
                         text:{ lines in guard let controller=keyboardActions.controller else { throw EditorOperationError.inProgress };try await controller.insertLines(lines) },
                         together:{ try await session.oneUndoStep($0) })
                .bookCoverShield()
        }
        .onChange(of:photo) { _,item in
            guard let item else { return }
            let token=session.beginAssetWrite(pageID:session.activePageID)
            run {
                defer { photo=nil }
                try await session.importImage(completingAssetToken:token) { try await item.loadTransferable(type:Data.self) }
            }
        }
        .alert("Editor error",isPresented:Binding(get:{error != nil},set:{ if !$0 { error=nil } })) { Button("OK",role:.cancel) {} } message: { Text(error ?? "") }
        // While a board is open its cover says this.
        .alert("Board",isPresented:Binding(get:{session.boardNotice != nil && session.board == nil},set:{ if !$0 { session.boardNotice=nil } })) { Button("OK",role:.cancel) {} } message: { Text(session.boardNotice ?? "") }
        .alert("Board changed meanwhile",isPresented:Binding(get:{session.boardChoice != nil},set:{ if !$0 { session.boardChoice=nil } }),presenting:session.boardChoice) { id in
            Button("Keep both versions") { run { try await session.resolveBoardDrafts(of:id,keep:true) } }
            Button("Discard changes",role:.destructive) { run { try await session.resolveBoardDrafts(of:id,keep:false) } }
            Button("Cancel",role:.cancel) {}
        } message: { _ in Text("You left a draft of this board, and the board has changed since. Keep both versions puts the draft beside it as a board of its own.") }
        .alert("Alternative text",isPresented:$editingAlt) {
            TextField("Description",text:$altText)
            Button("Save") { session.setAltText(altText) };Button("Cancel",role:.cancel) {}
        }
        // The photo library and the alert would otherwise lie above the closed cover and stay usable there.
        // A choice from the sources belongs to this book and this opening of it; it waits only through a fold.
        .onChange(of:notebookCovered) { _,covered in if covered { showingPhotoPicker=false;editingAlt=false;showingSources=false;SourceSearch.shared.reset() } }
        .onDisappear { SourceSearch.shared.reset();run { try await session.leave() } }
    }
    // Over the index the page tools would act on a hidden page; the rail then carries what the index header held.
    @ViewBuilder private func edgeCommands(coveringIndex: Bool,full: Bool=true) -> some View {
        Group {
            if coveringIndex {
                VStack(spacing:4) {indexButton(closing:true);notebookActions}
            } else {
                ViewThatFits(in:.vertical) {
                    if full { VStack(spacing:4) {
                        indexButton()
                        // The bookmark keeps its place in every mode, so the rail does not move under a finger or under the open mode menu.
                        if !typeSize.isAccessibilitySize {bookmarkButton}
                        modeButton
                        if !typeSize.isAccessibilitySize {navigationButtons();pageButton}
                        // What stands on the rail is not repeated in the menu.
                        moreButton(repeatsRail:typeSize.isAccessibilitySize)
                    } }
                    // Where the full rail does not fit, the bookmark goes into the menu first: the arrows are the way on for a finger that draws.
                    VStack(spacing:4) {indexButton();modeButton;navigationButtons();pageButton;moreButton(repeatsRail:false,bookmark:true)}
                    VStack(spacing:4) {indexButton();modeButton;moreButton(repeatsRail:true)}
                }
            }
        }.labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size:18))
         .foregroundStyle(Color(uiColor:.label)).padding(.vertical,8)
         .disabled(navigationPending)
    }
    @ViewBuilder private func indexButton(closing: Bool=false) -> some View {
        if let onIndex {
            Button(action:onIndex) {Label {Text(closing ? LocalizedStringKey("Close index") : LocalizedStringKey("Index"))} icon: {AppSymbol.library.image(in:personalSymbols)}.frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                .disabled(session.strokeActive || notebookCovered).accessibilityIdentifier(closing ? "notebook.closeIndex" : "notebook.showIndex").keyboardShortcut("i",modifiers:[.command,.shift])
        }
    }
    private var notebookActions: some View {
        Menu {libraryCommands} label: {Label {Text("Notebook actions")} icon: {AppSymbol.settings.image(in:personalSymbols)}.frame(minWidth:44,minHeight:44)}.accessibilityIdentifier("notebook.actions")
    }
    private var modeButton: some View {
        EditorModeMenu(session:session,error:$error,minimumTarget:44).accessibilityIdentifier("editor.mode").disabled(session.isUnavailable)
    }
    private var pageButton: some View {
        EditorPageMenu(session:session,showingPhotoPicker:$showingPhotoPicker,showingSources:$showingSources,error:$error,altText:$altText,editingAlt:$editingAlt,minimumTarget:44).accessibilityIdentifier("editor.pageMenu").disabled(session.isUnavailable)
    }
    private func moreButton(repeatsRail: Bool,bookmark: Bool=false) -> some View {
        Menu {
            if repeatsRail {
                bookmarkButton
                navigationButtons()
                pageButton
            } else if bookmark {bookmarkButton}
            workspaceCommands.disabled(session.isUnavailable)
            libraryCommands
        } label: {Label {Text("More")} icon: {AppSymbol.appearance.image(in:personalSymbols)}.frame(minWidth:44,minHeight:44)}.accessibilityIdentifier("editor.more")
    }
    private var keyboardCommands: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:4) {keyboardPrimaryCommands;keyboardNavigationCommands}
            VStack(spacing:4) {keyboardPrimaryCommands;keyboardNavigationCommands}
        }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.tint).font(.body)
         .frame(maxWidth:.infinity,minHeight:44).padding(.vertical,4)
         .background(paperAppearance.color).disabled(navigationPending || session.navigationLocked)
    }
    private var keyboardPrimaryCommands: some View {
        HStack(spacing:4) {
            Button {keyboardActions.controller?.view.endEditing(true)} label: {
                Label { Text("Hide keyboard") } icon: { AppSymbol.hideKeyboard.image(in:personalSymbols) }.fixedSize().frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("editor.keyboard.dismiss")
            EditorModeMenu(session:session,error:$error,minimumTarget:44).accessibilityIdentifier("editor.keyboard.mode")
            // The style of the paragraph the caret stands in.
            Menu {
                Button {keyboardActions.controller?.setParagraph(.normal)} label: {Label("Normal text",systemImage:"text.alignleft")}
                Button {keyboardActions.controller?.setParagraph(.title)} label: {Label("Heading",systemImage:"textformat.size")}
                Button {keyboardActions.controller?.setParagraph(.bullet)} label: {Label("Bulleted list",systemImage:"list.bullet")}
                Button {keyboardActions.controller?.setParagraph(.checklist)} label: {Label("Checklist",systemImage:"checklist")}
            } label: {
                Label("Paragraph",systemImage:"list.bullet").fixedSize().frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("editor.keyboard.paragraph")
            // The search of the sources, one tap from where the caret is; what is chosen lands after its line.
            Button {showingSources=true} label: {
                Label { Text("Insert from sources") } icon: { Image(systemName:"plus") }.fixedSize().frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.accessibilityIdentifier("editor.keyboard.sources")
             .disabled(session.isUnavailable || session.navigationLocked || session.strokeActive || session.busy || session.hasCurrentAssetWrites)
            EditorPageMenu(session:session,showingPhotoPicker:$showingPhotoPicker,showingSources:$showingSources,error:$error,altText:$altText,editingAlt:$editingAlt,minimumTarget:44).accessibilityIdentifier("editor.keyboard.pageMenu")
        }
    }
    private var keyboardNavigationCommands: some View {
        HStack(spacing:4) {navigationButtons(keyboard:true)}
    }
    @ViewBuilder private func navigationButtons(keyboard: Bool=false) -> some View {
        Button {navigate(-1)} label: {Label { Text("Previous page") } icon: { AppSymbol.previous.image(in:personalSymbols) }.fixedSize(horizontal:false,vertical:false).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
            .keyboardShortcut(.leftArrow,modifiers:.command).accessibilityIdentifier(keyboard ? "editor.keyboard.previous" : "editor.previous")
            .disabled(session.isUnavailable || session.navigationLocked || session.strokeActive || composing || notebookCovered || pageIDs.first == session.activePageID)
        Button {navigate(1)} label: {Label { Text("Next page") } icon: { AppSymbol.next.image(in:personalSymbols) }.fixedSize(horizontal:false,vertical:false).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
            .keyboardShortcut(.rightArrow,modifiers:.command).accessibilityIdentifier(keyboard ? "editor.keyboard.next" : "editor.next")
            .disabled(session.isUnavailable || session.navigationLocked || session.strokeActive || composing || notebookCovered || pageIDs.last == session.activePageID)
        Button {run {try await session.flush();try await session.undo()}} label: {Label { Text("Undo") } icon: { AppSymbol.undo.image(in:personalSymbols) }.fixedSize(horizontal:false,vertical:false).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
            .keyboardShortcut("z").accessibilityIdentifier(keyboard ? "editor.keyboard.undo" : "editor.undo")
            .disabled(session.isUnavailable || session.navigationLocked || notebookCovered || (!session.canUndo && session.saveState == .saved))
    }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) { Task { do { try await operation() } catch { self.error=error.localizedDescription } } }
    /// A drag turns the sheet. In an open spread that passes the page beside the active one: the left page of a spread has an odd place in the book.
    private func turnByDrag(_ direction: Int,spread: Bool) {
        guard !(session.isUnavailable || session.navigationLocked || session.strokeActive || composing || notebookCovered || navigationPending),
              let index=pageIDs.firstIndex(of:session.activePageID) else { return }
        navigate(Self.turnOffset(direction,index:index,spread:spread))
    }
    static func turnOffset(_ direction: Int,index: Int,spread: Bool) -> Int {
        let left=spread && index%2 == 1
        return direction>0 ? (left ? 2 : 1) : (spread && !left ? -2 : -1)
    }
    private func navigate(_ offset: Int) {
        guard let index=pageIDs.firstIndex(of:session.activePageID),pageIDs.indices.contains(index+offset) else { return }
        let target=pageIDs[index+offset]
        if let onNavigate { onNavigate(target);return }
        run { try await session.leave();session.select(pageID:target) }
    }
    #if DEBUG
    private static var testPhotoPlaced=false
    /// For UI tests: MEETINGBOOK_TEST_IMPORT_PHOTO=1 puts a photo as large as an iPhone camera takes, 4032 by 3024, on the page the editor opens first, once a launch.
    private static func receiveTestPhoto(_ session: EditorSession) async {
        let environment=ProcessInfo.processInfo.environment
        guard !testPhotoPlaced,environment["MEETINGBOOK_TEST_IMPORT_PHOTO"] == "1",UUID(uuidString:environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil else { return }
        testPhotoPlaced=true
        // Colour with grain, so its PNG is about as large as a photo's, some 20 MB.
        let width=4032,height=3024,space=CGColorSpaceCreateDeviceRGB()
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue),let grain=context.data,
              let gradient=CGGradient(colorsSpace:space,colors:[UIColor.systemTeal.cgColor,UIColor.brown.cgColor] as CFArray,locations:nil) else { return }
        arc4random_buf(grain,context.bytesPerRow*height)
        context.setAlpha(0.92);context.drawLinearGradient(gradient,start:.zero,end:CGPoint(x:width,y:height),options:[])
        guard let image=context.makeImage(),let jpeg=UIImage(cgImage:image).jpegData(compressionQuality:0.9) else { return }
        try? await session.importImage(jpeg)
    }
    #endif
}
private struct EditorModeMenu: View {
    @Environment(\.personalSymbols) private var personalSymbols
    let session: EditorSession
    @Binding var error: String?
    var minimumTarget: CGFloat=0
    /// Erasing is drawing with the eraser. On a narrow display the system palette folds to one round button and hides its own, so the menu offers it as a mode.
    private enum Choice: Hashable { case mode(EditorSession.Mode),erase }
    var body: some View {
        Menu {
            Picker("Mode",selection:Binding(get:{ session.erasing ? Choice.erase : .mode(session.mode) },set:{ choice in Task { do {
                if case .mode(let mode)=choice { try await session.setMode(mode);session.erasing=false } else { try await session.setMode(.drawing);session.erasing=true }
            } catch { self.error=error.localizedDescription } } })) {
                Label { Text("Read") } icon: { AppSymbol.reading.image(in:personalSymbols) }.tag(Choice.mode(.reading))
                Label { Text("Type") } icon: { AppSymbol.typing.image(in:personalSymbols) }.tag(Choice.mode(.typing))
                Label { Text("Draw") } icon: { AppSymbol.drawing.image(in:personalSymbols) }.tag(Choice.mode(.drawing))
                Label { Text("Erase") } icon: { AppSymbol.eraser.image(in:personalSymbols) }.tag(Choice.erase)
                Label { Text("Select") } icon: { AppSymbol.selecting.image(in:personalSymbols) }.tag(Choice.mode(.selecting))
            }
        } label: { Label { Text("Mode") } icon: { (session.erasing ? AppSymbol.eraser : .mode).image(in:personalSymbols) }.fixedSize(horizontal:false,vertical:false).frame(minWidth:minimumTarget,minHeight:minimumTarget).contentShape(Rectangle()) }.disabled(session.navigationLocked)
    }
}
/// What the page menu asks of the notebook around the editor.
struct BookActions {
    var insertPage: (() -> Void)? = nil
    var showOverview: (() -> Void)? = nil
    /// The page number at the foot of a leaf asks for a page to go to.
    var goToPage: (() -> Void)? = nil
}
/// The two pages of an open spread by their numbers. What Insert puts into the book goes to the active one; `choose` brings the left (false) or right (true) one forward.
struct PageSides {
    let left: Int,right: Int,rightActive: Bool
    let choose: (Bool) -> Void
}
extension EnvironmentValues { @Entry var pageSides: PageSides? = nil }
private struct BookActionsKey: EnvironmentKey { static var defaultValue: BookActions { BookActions() } }
extension EnvironmentValues {
    var bookActions: BookActions {
        get { self[BookActionsKey.self] }
        set { self[BookActionsKey.self]=newValue }
    }
}

private struct EditorPageMenu: View {
    @Environment(\.personalSymbols) private var personalSymbols
    @Environment(\.bookActions) private var book
    @Environment(\.pageSides) private var sides
    @Bindable var session: EditorSession
    @Binding var showingPhotoPicker: Bool
    @Binding var showingSources: Bool
    @Binding var error: String?
    @Binding var altText: String
    @Binding var editingAlt: Bool
    var minimumTarget: CGFloat=0
    /// Whether the page has its date line, and whether a line is free for one. Looking takes a walk through the lines of the page, tens of milliseconds on a full one,
    /// so it is done once the page has rested and not for every letter typed. The commands look again themselves.
    @State private var date=(has:false,free:true)
    var body: some View {
        Menu {
            // Submenus keep the menu within the outer Duo display, also above the keyboard (342 pt there), so no entry needs a swipe.
            Menu {
                // Build 32: with two pages in view, Insert says which one it puts things on and switches to the other. The menu stays open for the next tap.
                if let sides {
                    Section {
                        Toggle(isOn:Binding(get:{ !sides.rightActive },set:{ if $0 {sides.choose(false)} })) { Text("Left page");Text("Page \(sides.left)") }
                        Toggle(isOn:Binding(get:{ sides.rightActive },set:{ if $0 {sides.choose(true)} })) { Text("Right page");Text("Page \(sides.right)") }
                    }.menuActionDismissBehavior(.disabled)
                }
                // Feedback on Build 31: the date is something put on the page, so it heads Insert.
                if date.has {
                    Button { run { try await session.removeDate() } } label: { Label("Remove date",systemImage:"calendar") }.accessibilityIdentifier("editor.removeDate").disabled(session.frozenPageIDs.contains(session.activePageID))
                } else {
                    // The date never pushes written lines onto a new page; where it would, the entry says so instead of greying out without a word.
                    if date.free {
                        Button { run { try await session.insertDate(Date.now.formatted(date:.long,time:.omitted)) } } label: { Label("Add date",systemImage:"calendar") }.accessibilityIdentifier("editor.addDate")
                            .disabled(session.frozenPageIDs.contains(session.activePageID))
                    } else { Button {} label: { Text("Add date");Text("This page is full");Image(systemName:"calendar") }.accessibilityIdentifier("editor.addDate").disabled(true) }
                }
                // Build 32: a page is something put into the book too, so Insert offers it beside Edit page.
                Button(action:insertPage) { Label("Insert page",systemImage:"doc.badge.plus") }.accessibilityIdentifier("editor.insertPage")
                Button { showingSources=true } label: { Label { Text("Insert from sources") } icon: { AppSymbol.search.image(in:personalSymbols) } }.accessibilityIdentifier("editor.insertFromSources")
                Button { showingPhotoPicker=true } label: { Label { Text("Import image") } icon: { AppSymbol.importImage.image(in:personalSymbols) } }
                Button { run { try await session.insertBoard() } } label: { Label("Add board",systemImage:"rectangle.on.rectangle.angled") }.accessibilityIdentifier("editor.addBoard")
                // Always open: a copy made in an app beside this one is not announced here, so a greyed entry could stay grey over a full clipboard. An empty one answers in words.
                Button { run { try await PageClipboard.paste(into:session) } } label: { Label("From clipboard",systemImage:"doc.on.clipboard") }.accessibilityIdentifier("editor.paste")
            } label: { Label("Insert",systemImage:"plus") }.accessibilityIdentifier("editor.insertMenu")
            if let overview=book.showOverview {
                Button(action:overview) { Label("Page overview",systemImage:"square.grid.2x2") }.accessibilityIdentifier("editor.pageOverview")
            }
            Button { run { try await session.redo() } } label: { Label { Text("Redo") } icon: { AppSymbol.redo.image(in:personalSymbols) } }.disabled(!session.canRedo)
            Button { run { try await session.leave() } } label: { Label { Text("Save locally") } icon: { AppSymbol.save.image(in:personalSymbols) } }.disabled(session.busy)
            Menu {
                Button("Insert page",action:insertPage)
                Button("Duplicate page") { run { try await session.duplicate(pageID:session.activePageID) } }
                Button("Copy page") { run { try await PageClipboard.copy(content:session.activeContent,store:session.store) } }
                Button("Clear page",role:.destructive) { run { try await session.clear(pageID:session.activePageID) } }
                Button("Remove page",role:.destructive) { run { try await session.remove(pageID:session.activePageID) } }.disabled(session.snapshot.pages.count<2)
            } label: { Label("Edit page",systemImage:"doc") }.accessibilityIdentifier("editor.pageActions")
            Menu {
                Toggle("Larger reading view",isOn:$session.largerReadingView)
            } label: { Label("Options",systemImage:"slider.horizontal.3") }.accessibilityIdentifier("editor.pageOptions")
            if let id=session.selectedElementID,let image=session.activeContent.images.first(where: { $0.id == id }) {
                if session.boardAssets.contains(image.assetHash) { Button { run { try await session.openBoard(id) } } label: { Label("Open board",systemImage:"rectangle.on.rectangle.angled") } }
                // While a picture file is written (a turn, an import) these would join its undo step or take the picture from under it, as on the picture bar.
                Button("Edit alternative text") { altText=image.altText;editingAlt=true }.disabled(session.hasCurrentAssetWrites)
                Button("Remove image",role:.destructive) { session.removeSelectedImage() }.disabled(session.hasCurrentAssetWrites)
            }
        } label: {Label { Text("Page") } icon: { AppSymbol.page.image(in:personalSymbols) }.fixedSize(horizontal:false,vertical:false).frame(minWidth:minimumTarget,minHeight:minimumTarget).contentShape(Rectangle())}
        // The first item stands next to the button also where the menu opens upwards, as from the bar above the keyboard.
        .menuOrder(.priority)
        .disabled(session.navigationLocked || session.strokeActive || session.busy || session.hasCurrentAssetWrites)
        .task(id:session.activeContent) {
            // The first look at a page is at once, so the entry speaks of the page it is opened on, also after Left page or Right page under the open menu; after that only when typing pauses.
            if looked == session.activePageID { guard (try? await Task.sleep(for:.milliseconds(400))) != nil else {return} }
            looked=session.activePageID
            let has=session.undated(session.activeContent) != nil
            date=(has,has || session.dated(session.activeContent,with:Date.now.formatted(date:.long,time:.omitted)) != nil)
        }
    }
    @State private var looked: UUID?
    // In a notebook the reader chooses the template; a lone editor continues the template of the page.
    private func insertPage() { if let insert=book.insertPage {insert()} else {run { try await session.insert(templates:[session.activeContent.template],after:session.activePageID) }} }
    private func run(_ operation: @escaping @MainActor () async throws -> Void) { Task { do { try await operation() } catch { self.error=error.localizedDescription } } }
}

private struct CanvasHost: UIViewControllerRepresentable {
    let session: EditorSession
    let indexObscuresEditor: Bool
    @Binding var error: String?
    var keyboardCommands: AnyView
    var onOffset: (CGPoint)->Void
    var onSoftwareKeyboard: (Bool)->Void
    var onTurn: (Int)->Void
    let keyboardActions: EditorKeyboardActions
    var outerEdgeLeft=false
    var sheetUp=false
    var onAltText: ()->Void={}
    func makeUIViewController(context: Context) -> PageCanvasController {
        let controller=PageCanvasController(session:session);controller.reportError={ error=$0.localizedDescription }
        configureCallbacks(controller)
        #if DEBUG
        controller.traceKeyboardEnvironment(context.environment.dynamicTypeSize)
        #endif
        controller.setPaperAppearance(context.environment.paperAppearance)
        controller.setKeyboardCommands(keyboardCommands,dynamicTypeSize:context.environment.dynamicTypeSize);return controller
    }
    func updateUIViewController(_ controller: PageCanvasController,context: Context) {
        // The selection is read later, in takeFocus. It is named here so that a change of it still brings an update.
        _ = session.selectedElementID
        _ = session.navigationLocked;_ = session.retainsTypingFocusDuringTurn;_ = session.zoom;_ = session.activePageID;_ = session.activeContent;_ = session.mode;_ = session.erasing;_ = session.versions;_ = session.largerReadingView;_ = session.chosenWhileReading
        #if DEBUG
        controller.traceKeyboardEnvironment(context.environment.dynamicTypeSize)
        #endif
        controller.setPaperAppearance(context.environment.paperAppearance)
        controller.setKeyboardCommands(keyboardCommands,dynamicTypeSize:context.environment.dynamicTypeSize)
        configureCallbacks(controller);controller.outerEdgeLeft=outerEdgeLeft;controller.sheetUp=sheetUp;controller.setCoverPresented(context.environment.notebookCovered || indexObscuresEditor,insideUpdate:true);controller.refresh(insideUpdate:true)
    }
    private func configureCallbacks(_ controller: PageCanvasController) {
        keyboardActions.controller=controller
        controller.reportViewportOffset={value in DispatchQueue.main.async {onOffset(value)}}
        controller.reportSoftwareKeyboard={visible in DispatchQueue.main.async {onSoftwareKeyboard(visible)}}
        controller.turnPage={step in DispatchQueue.main.async {onTurn(step)}}
        controller.editAltText=onAltText
    }
}

private final class EditorKeyboardActions {
    weak var controller: PageCanvasController?
}

extension EnvironmentValues {
    // The index covers the page and the rail stands in the system column: the rail closes the index and holds the notebook actions.
    @Entry var indexCommandsInRail=false
}
private struct PaperViewportOffsetKey: EnvironmentKey { static let defaultValue=CGPoint.zero }
extension EnvironmentValues {
    var paperViewportOffset: CGPoint { get {self[PaperViewportOffsetKey.self]} set {self[PaperViewportOffsetKey.self]=newValue} }
}

/// Whether a note shows a sheet, a picker or an alert of its own. A question that arrives from outside waits for it.
struct NoteSheetUp: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool,nextValue: () -> Bool) {value=value || nextValue()}
}

struct PaperViewportPreference: PreferenceKey {
    static var defaultValue: CGPoint { .zero }
    static func reduce(value: inout CGPoint,nextValue: () -> CGPoint) {value=nextValue()}
}

/// Reports the edge on which the system shows its vertical bar, if any. Only iPhone Duo has one.
private struct VerticalBarProbe: UIViewRepresentable {
    @Binding var edge: HorizontalEdge?
    @Binding var lower: CGFloat
    final class Probe: UIView {
        var report: (HorizontalEdge?,CGFloat)->Void={_,_ in}
        override init(frame: CGRect) {
            super.init(frame:frame);isUserInteractionEnabled=false
            if #available(iOS 27.1, *) {registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {(view: Probe,_) in view.read()}}
        }
        required init?(coder: NSCoder) {nil}
        override func didMoveToWindow() {super.didMoveToWindow();read()}
        override func safeAreaInsetsDidChange() {super.safeAreaInsetsDidChange();read()}
        func read() {
            var value: HorizontalEdge?
            if #available(iOS 27.1, *) {
                switch traitCollection.verticalBarEdge {
                case .leading: value = .leading
                case .trailing: value = .trailing
                default: value=nil
                }
            }
            let inset=window?.safeAreaInsets.bottom ?? 0
            DispatchQueue.main.async {[weak self] in self?.report(value,inset)}
        }
    }
    func makeUIView(context: Context) -> Probe {Probe()}
    func updateUIView(_ view: Probe,context: Context) {view.report={if edge != $0 {edge=$0};if lower != $1 {lower=$1}}}
}
private struct SideInsetPreference: PreferenceKey {
    static var defaultValue: CGFloat {0}
    static func reduce(value: inout CGFloat,nextValue: () -> CGFloat) {value=max(value,nextValue())}
}

