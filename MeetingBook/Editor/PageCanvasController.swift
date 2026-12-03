import UIKit
import PencilKit
import SwiftUI
import MeetingBookCore

@MainActor final class PageCanvasController: UIViewController, UITextViewDelegate, PKCanvasViewDelegate, UIGestureRecognizerDelegate, PKToolPickerObserver {
    let session: EditorSession
    let scroll=UIScrollView(),page=UIView()
    private let canvas=SessionCanvas()
    private let keyboardCommands=UIHostingController(rootView:AnyView(EmptyView()))
    let commandBar=UIView()
    private lazy var keyboardHeightConstraint=commandBar.heightAnchor.constraint(equalToConstant:44)
    private var keyboardHeight: CGFloat=44
    private var keyboardSizeObservation: NSKeyValueObservation?
    #if DEBUG
    private var debugSwiftUIType="unseen"
    private var debugKeyboardFloor: CGFloat=0
    func traceKeyboardEnvironment(_ type: DynamicTypeSize) {
        debugSwiftUIType=String(describing:type);traceKeyboard("SwiftUI")
    }
    private func traceKeyboard(_ event: String,notified: String = "none") {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_TRACE_KEYBOARD"] == "1" else {return}
        let viewCategory=viewIfLoaded?.traitCollection.preferredContentSizeCategory.rawValue ?? "unloaded"
        let windowCategory=viewIfLoaded?.window?.traitCollection.preferredContentSizeCategory.rawValue ?? "no-window"
        let hostViewCategory=keyboardCommands.viewIfLoaded?.traitCollection.preferredContentSizeCategory.rawValue ?? "unloaded"
        NSLog("MB_KEYBOARD %@","event=\(event) notified=\(notified) global=\(UIApplication.shared.preferredContentSizeCategory.rawValue) swiftUI=\(debugSwiftUIType) controller=\(traitCollection.preferredContentSizeCategory.rawValue) view=\(viewCategory) window=\(windowCategory) host=\(keyboardCommands.traitCollection.preferredContentSizeCategory.rawValue) hostView=\(hostViewCategory) accessory=\(commandBar.traitCollection.preferredContentSizeCategory.rawValue) preferred=\(keyboardCommands.preferredContentSize.height) floor=\(debugKeyboardFloor) frame=\(commandBar.bounds.height) viewBounds=\(String(describing:viewIfLoaded?.bounds)) windowBounds=\(String(describing:viewIfLoaded?.window?.bounds)) safeArea=\(String(describing:viewIfLoaded?.safeAreaInsets)) locked=\(session.navigationLocked) turnFocus=\(session.retainsTypingFocusDuringTurn) responder=\(textViews.values.contains(where: \.isFirstResponder))")
    }
    @objc private func traceKeyboardNotification(_ notification: Notification) {
        traceKeyboard("notification",notified:notification.userInfo?[UIContentSizeCategory.newValueUserInfoKey] as? String ?? "missing")
    }
    @objc private func traceKeyboardFrame(_ notification: Notification) {
        let begin=(notification.userInfo?[UIResponder.keyboardFrameBeginUserInfoKey] as? NSValue)?.cgRectValue
        let end=(notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        traceKeyboard("keyboard-frame",notified:"begin=\(String(describing:begin)) end=\(String(describing:end))")
    }
    #endif
    let palette=PKToolPicker()
    /// The pen the palette held last, for the way back from its own eraser, and the choice it showed last.
    /// The palette repeats its choice when it comes back into view, after a save or a page turn; only a new choice is the user's.
    private var toolBeforeEraser: PKToolPickerInkingItem?
    private var paletteChoice: String?
    private let paper=PaperView()
    /// A finger that draws turns the page from the empty margin at its outer edge. The leaf takes it there once its pictures are drawn; until then, some 2 s after a stroke, this strip does, as the arrow on the rail would.
    private let edgeGrip=EdgeGrip()
    private let handles=ImageHandles(),pictureBar=UIStackView()
    private var barLabels: [String:(title: String,symbol: String)]=[:]
    /// A pull on a grip: the corners of the picture itself as shares of its frame where they are not those of the frame, for the pull shown (`quad`) and for the pull made again on the box a turn is stored with (`follow`).
    private var resizing: (id: UUID,frame: CGRect,corner: Int,quad: [CGPoint]?,follow: [CGPoint]?)?,scaling: (id: UUID,frame: CGRect)?
    /// The grip turning a picture, around the centre of its box in handle points from the stored angle; and the picture whose turn is being baked.
    private var turning: (id: UUID,centre: CGPoint,from: CGPoint,angle: Int)?,turnPending: UUID?
    /// Pulls on the grips while the turn is baked, made again on the box it is stored with; and whether the bake is done and waits for the finger to let go.
    private var turnFollow: ((CGRect)->CGRect)?,turnBaked=false
    var outerEdgeLeft=false { didSet { if outerEdgeLeft != oldValue { view.setNeedsLayout() } } }
    /// The sources sheet lies over the page; it stays open after an insert from its preview.
    var sheetUp=false
    private(set) var coverPresented=false
    private var coveredInputs: [UUID:(UIView?,UIView?)]=[:]
    func setCoverPresented(_ covered:Bool,insideUpdate: Bool = false) {
        guard covered != coverPresented else {return}
        coverPresented=covered
        for (id,text) in textViews {
            if covered {
                coveredInputs[id]=(text.inputView,text.inputAccessoryView)
                // Keep the native selection and marked text on the same responder.
                text.inputView=UIView(frame:.zero);text.inputAccessoryView=nil
            } else if let original=coveredInputs.removeValue(forKey:id) {
                text.inputView=original.0;text.inputAccessoryView=original.1
            }
            // Inside a SwiftUI update the reload lays the keyboard out at once, and that renders SwiftUI again from within its own update. Once this ran in a circle without end. So it waits for the update to finish.
            if text.isFirstResponder {
                if insideUpdate {DispatchQueue.main.async {[weak text] in if text?.isFirstResponder == true {text?.reloadInputViews()}}} else {text.reloadInputViews()}
            }
        }
        if covered {palette.setVisible(false,forFirstResponder:canvas)}
        refresh(insideUpdate:insideUpdate)
    }
    private var textViews: [UUID:TextBlockView]=[:]
    private var configuredBlocks: [UUID:TextBlock]=[:]
    private var imageViews: [UUID:UIImageView]=[:]
    private var shownPageID: UUID?
    private struct FocusIntent: Equatable {let page: UUID;let mode: EditorSession.Mode;let selection: UUID?}
    private var appliedFocusIntent: FocusIntent?
    private var resources=PageRenderer.Resources()
    private var loadTask: Task<Void,Never>?
    private var lastViewportSize=CGSize.zero
    private var settingDrawing=false
    private var drawingHash: String?
    private var lostDrawingPage: UUID?
    private var refreshing=false
    private var drawingGenerations: [UUID:UInt64]=[:]
    var reportError: ((Error)->Void)?
    var editAltText: (()->Void)?
    var reportViewportOffset: ((CGPoint)->Void)?
    var reportSoftwareKeyboard: ((Bool)->Void)?
    private var softwareKeyboardVisible=false
    init(session: EditorSession) {
        self.session=session;super.init(nibName:nil,bundle:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(softwareKeyboardFrameChanged(_:)),name:UIResponder.keyboardWillChangeFrameNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(softwareKeyboardDidHide),name:UIResponder.keyboardDidHideNotification,object:nil)
        keyboardCommands.sizingOptions = .preferredContentSize
        keyboardCommands.safeAreaRegions=[]
        // The app owns command layout; keyboard-window accessory sizing can clamp large symbols.
        #if DEBUG
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: PageCanvasController, _) in
            controller.traceKeyboard("trait")
        }
        if ProcessInfo.processInfo.environment["MEETINGBOOK_TRACE_KEYBOARD"] == "1" {
            NotificationCenter.default.addObserver(self,selector:#selector(traceKeyboardNotification(_:)),name:UIContentSizeCategory.didChangeNotification,object:nil)
            NotificationCenter.default.addObserver(self,selector:#selector(traceKeyboardFrame(_:)),name:UIResponder.keyboardWillChangeFrameNotification,object:nil)
        }
        #endif
        keyboardSizeObservation=keyboardCommands.observe(\.preferredContentSize,options:[.new]) { [weak self] _,_ in
            Task { @MainActor [weak self] in self?.updateKeyboardHeight() }
        }
    }
    @objc private func softwareKeyboardFrameChanged(_ notification: Notification) {
        guard let window=viewIfLoaded?.window,let frame=(notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {return}
        let overlap=window.bounds.intersection(window.convert(frame,from:window.screen.coordinateSpace)).height
        let visible=overlap>1 && textViews.values.contains(where: \.isFirstResponder)
        if visible != softwareKeyboardVisible {softwareKeyboardVisible=visible;updateKeyboardVisibility();reportSoftwareKeyboard?(visible)}
    }
    @objc private func softwareKeyboardDidHide() {
        if softwareKeyboardVisible {softwareKeyboardVisible=false;updateKeyboardVisibility();reportSoftwareKeyboard?(false)}
    }
    private func updateKeyboardVisibility() {
        let visible=softwareKeyboardVisible && session.mode == .typing && !coverPresented
        commandBar.isHidden = !visible
        keyboardHeightConstraint.constant=visible ? keyboardHeight : 0
    }
    override func viewDidDisappear(_ animated: Bool) {super.viewDidDisappear(animated);softwareKeyboardDidHide()}
    required init?(coder: NSCoder) { nil }
    func setPaperAppearance(_ appearance: PaperAppearance) {
        loadViewIfNeeded()
        overrideUserInterfaceStyle=appearance.dark ? .dark : .light
        // The palette stands outside this controller. It shows its colours as they look on the canvas; the ink it hands over keeps its light colour.
        palette.colorUserInterfaceStyle=overrideUserInterfaceStyle;palette.overrideUserInterfaceStyle=overrideUserInterfaceStyle
        // The page draws its paper itself; a new paper for the book has to reach it.
        if view.backgroundColor != appearance.uiColor || paper.dark != appearance.dark { paper.dark=appearance.dark;paper.setNeedsDisplay() }
        view.backgroundColor=appearance.uiColor
        commandBar.backgroundColor=appearance.uiColor
        keyboardCommands.view.backgroundColor=appearance.uiColor
    }
    func setKeyboardCommands(_ content: AnyView,dynamicTypeSize: DynamicTypeSize) {
        keyboardCommands.traitOverrides.preferredContentSizeCategory=UIContentSizeCategory(dynamicTypeSize)
        keyboardCommands.rootView=content
        updateKeyboardHeight()
    }
    private func updateKeyboardHeight() {
        guard isViewLoaded,commandBar.bounds.width>0 else {return}
        let font=UIFont.preferredFont(forTextStyle:.body,compatibleWith:keyboardCommands.traitCollection)
        let configuration=UIImage.SymbolConfiguration(font:font)
        let glyphHeight=EditorCommandSymbol.allCases.compactMap {UIImage(systemName:$0.rawValue,withConfiguration:configuration)?.size.height}.max() ?? 0
        // SwiftUI's ideal height can under-report scaled symbol ink.
        let measured=keyboardCommands.sizeThatFits(in:CGSize(width:commandBar.bounds.width,height:max(44,view.bounds.height)))
        let height=ceil(max(44,measured.height,glyphHeight+8))
        #if DEBUG
        debugKeyboardFloor=height;traceKeyboard("measure")
        #endif
        guard height.isFinite,height != keyboardHeight else {return}
        keyboardHeight=height;updateKeyboardVisibility()
        commandBar.setNeedsLayout()
    }
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title:String(localized:"Undo"),action:#selector(undoAction),input:"z",modifierFlags:.command),
         UIKeyCommand(title:String(localized:"Redo"),action:#selector(redoAction),input:"z",modifierFlags:[.command,.shift])]
    }
    @objc private func undoAction() { guard !coverPresented,session.board == nil else {return};view.endEditing(true);Task { do { try await session.flush();try await session.undo();refresh() } catch { reportError?(error) } } }
    @objc private func redoAction() { guard !coverPresented,session.board == nil else {return};view.endEditing(true);Task { do { try await session.redo();refresh() } catch { reportError?(error) } } }
    override func viewDidLoad() {
        super.viewDidLoad();view.backgroundColor = PageRenderer.paperColor(PageRenderer.paper(of:session.activeContent))
        keyboardCommands.view.backgroundColor = .clear
        commandBar.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(commandBar)
        addChild(keyboardCommands)
        keyboardCommands.view.translatesAutoresizingMaskIntoConstraints=false
        commandBar.addSubview(keyboardCommands.view)
        keyboardCommands.didMove(toParent:self)
        NSLayoutConstraint.activate([keyboardHeightConstraint,
            commandBar.leadingAnchor.constraint(equalTo:view.leadingAnchor),
            commandBar.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            commandBar.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor),
            keyboardCommands.view.leadingAnchor.constraint(equalTo:commandBar.leadingAnchor),
            keyboardCommands.view.trailingAnchor.constraint(equalTo:commandBar.trailingAnchor),
            keyboardCommands.view.topAnchor.constraint(equalTo:commandBar.topAnchor),
            keyboardCommands.view.bottomAnchor.constraint(equalTo:commandBar.bottomAnchor)])
        scroll.accessibilityIdentifier="editor.viewport";scroll.delegate=self
        scroll.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(scroll)
        fillLeaf(with:scroll,above:commandBar.topAnchor)
        page.accessibilityIdentifier="Canonical page";page.frame=CGRect(x:0,y:0,width:720,height:1000);scroll.addSubview(page);scroll.contentSize=page.bounds.size
        paper.frame=page.bounds;paper.reportError={ [weak self] error in Task { @MainActor in self?.reportError?(error) } };page.addSubview(paper)
        canvas.frame=page.bounds;canvas.backgroundColor = .clear;canvas.isOpaque=false;canvas.delegate=self
        // PencilKit's own rule: a finger draws wherever no Pencil is preferred, such as on the Duo, and the system's "Only Draw with Apple Pencil" holds once a Pencil is used.
        canvas.isScrollEnabled=false;canvas.drawingPolicy = .default;page.addSubview(canvas)
        palette.addObserver(canvas);palette.addObserver(self);paletteChoice=palette.selectedToolItem.identifier
        let tap=UITapGestureRecognizer(target:self,action:#selector(insertText(_:)));paper.addGestureRecognizer(tap);paper.isUserInteractionEnabled=true
        // On the view, not the scroll view: the grips lie beside the scroll view, and a finger on one is part of a pinch on the picture too.
        pagePinch.addTarget(self,action:#selector(zoomPage(_:)));pagePinch.delegate=self;view.addGestureRecognizer(pagePinch)
        turnPan.addTarget(self,action:#selector(turnByDrag(_:)));turnPan.delegate=self;turnPan.maximumNumberOfTouches=1
        // The Pencil writes and draws; it never turns the page.
        turnPan.allowedTouchTypes=[NSNumber(value:UITouch.TouchType.direct.rawValue)];scroll.addGestureRecognizer(turnPan)
        edgeGrip.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(turnFromEdge(_:))));view.addSubview(edgeGrip)
        handles.frame=view.bounds;handles.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        let pull=UIPanGestureRecognizer(target:self,action:#selector(resizeImage(_:)));pull.delegate=self;pull.maximumNumberOfTouches=1;handles.addGestureRecognizer(pull);view.addSubview(handles)
        for (title,symbol,id,action) in [(String(localized:"Open board"),"rectangle.on.rectangle.angled","editor.picture.openBoard",#selector(openChosenBoard)),(String(localized:"Alternative text"),"text.below.photo","editor.picture.altText",#selector(editPictureAltText)),(String(localized:"Rotate"),"rotate.right","editor.picture.rotate",#selector(rotatePicture)),(String(localized:"Format"),"paintbrush","editor.picture.format",nil),(String(localized:"Remove"),"trash","editor.picture.remove",#selector(removePicture))] as [(String,String,String,Selector?)] {
            // One line, so the bar is measured with whole titles and falls back to symbols instead of letting a title wrap in a narrow pill (seen on the inner Duo display).
            var configuration=UIButton.Configuration.filled();configuration.title=title;configuration.cornerStyle = .capsule;configuration.titleLineBreakMode = .byTruncatingTail
            if id == "editor.picture.remove" { configuration.baseBackgroundColor = .systemRed }
            let button=UIButton(configuration:configuration);button.accessibilityIdentifier=id;pictureBar.addArrangedSubview(button)
            button.widthAnchor.constraint(greaterThanOrEqualToConstant:44).isActive=true
            // Built when it opens, so its marks show the look the picture has now.
            if let action { button.addTarget(self,action:action,for:.primaryActionTriggered) } else {
                // In the board's order also where it opens upwards: reversed, the frame's colours ended up below the scroll on the outer display.
                button.menu=UIMenu(children:[UIDeferredMenuElement.uncached { [weak self] done in done(MainActor.assumeIsolated { self?.formatMenu() ?? [] }) }]);button.showsMenuAsPrimaryAction=true;button.preferredMenuElementOrder = .fixed
            }
            button.accessibilityLabel=id == "editor.picture.rotate" ? String(localized:"Rotate 90 degrees") : title;barLabels[id]=(title,symbol)
        }
        pictureBar.spacing=8;pictureBar.isHidden=true;view.addSubview(pictureBar)
        refresh()
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated);refresh() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateKeyboardHeight()
        guard scroll.bounds.width>0 else { return }
        let margin=BookPresentation.visibleMargin(view.bounds.size)
        edgeGrip.frame=CGRect(x:outerEdgeLeft ? scroll.frame.minX : scroll.frame.maxX-margin,y:scroll.frame.minY,width:margin,height:scroll.frame.height)
        let previousScale=page.transform.a
        let origin=CGPoint(x:scroll.contentOffset.x/max(previousScale,0.001),y:scroll.contentOffset.y/max(previousScale,0.001))
        // The leaf, not the part of it the keyboard leaves free, decides the size of the page.
        let scale=BookPresentation.pageScale(view.bounds.size,enlarged:session.enlarged)*session.zoom
        page.transform = .identity;page.frame=CGRect(x:0,y:0,width:720,height:1000)
        page.transform=CGAffineTransform(scaleX:scale,y:scale);page.frame.origin = .zero
        scroll.contentSize=CGSize(width:720*scale,height:1000*scale)
        if lastViewportSize != scroll.bounds.size || previousScale != scale {
            scroll.contentOffset=BookPresentation.viewportOffset(origin,scale:scale,viewport:scroll.bounds.size)
            lastViewportSize=scroll.bounds.size;revealCaret()
        }
        showHandles()
    }
    private static func focused(in view: UIView) -> UIView? { view.isFirstResponder ? view : view.subviews.lazy.compactMap(focused(in:)).first }
    /// `insideUpdate` marks the call SwiftUI makes while it updates its own views; the caret then follows one turn of the main queue later.
    func refresh(insideUpdate: Bool = false) {
        guard isViewLoaded else { return }
        // Taking the focus from the canvas makes UIKit ask SwiftUI for the next responder, and inside SwiftUI's own update that question never returns: the app stalls.
        // So the canvas gives its focus up one turn of the main queue later, outside the update, and the refresh follows it.
        // PencilKit keeps the focus in a view of its own inside the canvas, so the canvas itself does not report it.
        let canvasEnabled=Self.canvasTakesInk(mode:session.mode,busy:session.busy,savingDrafts:session.savingDrafts,locked:session.navigationLocked)
        if insideUpdate,!canvasEnabled || coverPresented,Self.focused(in:canvas) != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                Self.focused(in:self.canvas)?.resignFirstResponder();self.refresh()
            }
            return
        }
        // Focus that refresh itself takes away, to swap a view or leave a page, is not the reader leaving a block.
        let outer=refreshing;refreshing=true;defer { refreshing=outer }
        let id=session.activePageID,content=session.activeContent
        // A picture chosen while reading belongs to its page. On the next page the reader reads again, or a swipe there would move a picture nobody chose.
        if session.chosenWhileReading,let shown=shownPageID,shown != id { Task { try? await session.setMode(.reading) } }
        updateKeyboardVisibility()
        let keepsFocus=session.navigationLocked && session.retainsTypingFocusDuringTurn && session.mode == .typing
        scroll.isUserInteractionEnabled = !session.navigationLocked || keepsFocus
        scroll.isScrollEnabled = !session.navigationLocked && !session.strokeActive
        // Where a finger draws, one finger belongs to the ink; a larger page is moved with two.
        scroll.panGestureRecognizer.minimumNumberOfTouches=Self.fingerDraws(mode:session.mode) ? 2 : 1
        view.setNeedsLayout()
        // A block that gives up the caret makes UIKit ask SwiftUI for the next responder, and inside SwiftUI's own update that question never returns:
        // the app stalled for minutes after a page turn with the caret in the page. The caret then leaves one turn of the main queue later.
        if insideUpdate,(session.navigationLocked && !keepsFocus) || shownPageID != id || session.mode != .typing,textViews.values.contains(where: \.isFirstResponder) {
            DispatchQueue.main.async { [weak self] in self?.refresh() }
            return
        }
        if session.navigationLocked && !keepsFocus { view.endEditing(true) }
        if shownPageID != id {
            view.endEditing(true);textViews.values.forEach { $0.removeFromSuperview() };textViews=[:]
            imageViews.values.forEach { $0.removeFromSuperview() };imageViews=[:];shownPageID=id;drawingHash=nil
            // Ink belongs to its page. Left on the canvas it would show on a page without a drawing and be saved into it with the next stroke.
            settingDrawing=true;canvas.drawing=PKDrawing();settingDrawing=false
        }
        // Taking away or swapping the block that holds the focus moves the focus, and UIKit must not be asked that while SwiftUI updates its graph:
        // the keyboard change renders the hosting view inside its own update and the app stalls. The refresh then runs one turn of the main queue later.
        if insideUpdate,let focused=textViews.first(where: { $0.value.isFirstResponder }) {
            let block=content.textBlocks.first { $0.id == focused.key }
            var previous=configuredBlocks[focused.key];previous?.text=block?.text ?? ""
            if block == nil || (focused.value.markedTextRange == nil && previous != nil && previous != block) {
                DispatchQueue.main.async { [weak self] in self?.refresh() }
                return
            }
        }
        paper.content=content;paper.setNeedsDisplay()
        for key in textViews.keys where !content.textBlocks.contains(where: { $0.id == key }) { textViews.removeValue(forKey:key)?.removeFromSuperview() }
        for block in content.textBlocks {
            if let old=configuredBlocks[block.id],let text=textViews[block.id],text.markedTextRange == nil {
                var previous=old;previous.text=block.text
                if previous != block {
                    let selection=text.selectedRange,focused=text.isFirstResponder
                    text.removeFromSuperview();let replacement=TextBlockView(block:block,content:content,versions:session.versions)
                    if coverPresented {replacement.inputView=UIView(frame:.zero);replacement.inputAccessoryView=nil}
                    replacement.delegate=self;addBlockGestures(replacement);page.insertSubview(replacement,belowSubview:canvas);textViews[block.id]=replacement
                    let count=(block.text as NSString).length,location=min(selection.location,(block.text as NSString).length)
                    replacement.selectedRange=NSRange(location:location,length:min(selection.length,count-location))
                    if focused { replacement.becomeFirstResponder() }
                }
            }
            configuredBlocks[block.id]=block
            if let text=textViews[block.id] {
                if !text.text.utf8.elementsEqual(block.text.utf8) && text.markedTextRange == nil {
                    let selection=text.selectedRange;text.text=block.text
                    let count=(block.text as NSString).length,location=min(selection.location,(block.text as NSString).length)
                    text.selectedRange=NSRange(location:location,length:min(selection.length,count-location))
                }
                text.isInputLocked={ [weak self,weak session] in self?.coverPresented != false || (session.map {$0.isUnavailable || $0.navigationLocked || $0.frozenPageIDs.contains(id)} ?? true) }
                text.isEditable = !session.isUnavailable && session.mode == .typing && !session.frozenPageIDs.contains(id) && (!session.navigationLocked || keepsFocus);text.isSelectable=session.mode == .typing && (!session.navigationLocked || keepsFocus)
            } else {
                let text=TextBlockView(block:block,content:content,versions:session.versions);text.delegate=self;addBlockGestures(text)
                text.isInputLocked={ [weak self,weak session] in self?.coverPresented != false || (session.map {$0.isUnavailable || $0.navigationLocked || $0.frozenPageIDs.contains(id)} ?? true) }
                text.isEditable = !session.isUnavailable && session.mode == .typing && !session.frozenPageIDs.contains(id) && (!session.navigationLocked || keepsFocus);text.isSelectable=session.mode == .typing && (!session.navigationLocked || keepsFocus)
                if coverPresented {
                    coveredInputs[block.id]=(text.inputView,text.inputAccessoryView)
                    text.inputView=UIView(frame:.zero);text.inputAccessoryView=nil
                }
                page.insertSubview(text,belowSubview:canvas);textViews[block.id]=text
            }
            // The moves work in Select mode only; offered elsewhere they would fail without a word.
            textViews[block.id]?.accessibilityCustomActions=session.mode == .selecting ? blockActions(block.id) : nil
        }
        // Outside Typing mode a block is an object: words selected while typing would keep a finger from taking it.
        if session.mode != .typing { textViews.values.forEach { $0.resignFirstResponder();if $0.selectedRange.length>0 { $0.selectedRange.length=0 } } }
        canvas.isUserInteractionEnabled=canvasEnabled
        edgeGrip.isHidden=coverPresented || session.zoom != 1 || !Self.fingerDraws(mode:session.mode)
        // The eraser of the mode menu rubs out with the canvas itself and leaves the palette its pen, so the way back needs no memory of its own.
        // Asked again on every refresh: the palette hands the canvas its own tool whenever it comes back into view.
        if session.erasing { if !(canvas.tool is PKEraserTool) { canvas.tool=PKEraserTool(.vector) } }
        else if canvas.tool is PKEraserTool {
            let ink=(palette.selectedToolItem as? PKToolPickerInkingItem) ?? toolBeforeEraser ?? palette.toolItems.compactMap { $0 as? PKToolPickerInkingItem }.first
            if let ink { if palette.selectedToolItem !== ink { palette.selectedToolItem=ink;paletteChoice=ink.identifier };canvas.tool=ink.inkingTool }
        }
        palette.setVisible(!coverPresented && session.mode == .drawing,forFirstResponder:canvas)
        if insideUpdate { DispatchQueue.main.async { [weak self] in self?.takeFocus() } } else { takeFocus() }
        // At once, not after the load: a drag right after the tap that selects a picture found its pan still off.
        for item in content.images { if let image=imageViews[item.id] { takeTouch(image,item) } }
        showHandles()
        loadTask?.cancel()
        loadTask=Task { [weak self] in
            guard let self else { return }
            do {
                let loaded=try await PageRenderer.resources(for:content,store:session.store)
                // A load the page has moved on from leaves the views to the refresh that change brings; its frames would throw a picture just let go back.
                try Task.checkCancellation();guard shownPageID == id,session.drafts[id]?.content == content else { return };resources=loaded
                if drawingHash != content.drawingAssetHash,!session.strokeActive { settingDrawing=true;canvas.drawing=loaded.drawing;settingDrawing=false;drawingHash=content.drawingAssetHash }
                // Said once per page: an empty canvas would otherwise pass for a page without a drawing.
                if loaded.lostDrawing,lostDrawingPage != id { lostDrawingPage=id;reportError?(EditorOperationError.lostDrawing) }
                for key in imageViews.keys where !content.images.contains(where: { $0.id == key }) { imageViews.removeValue(forKey:key)?.removeFromSuperview() }
                if !loaded.boards.isSubset(of:session.boardAssets) { session.boardAssets.formUnion(loaded.boards) }
                for item in content.images {
                    let board=loaded.boards.contains(item.assetHash)
                    let image=imageViews[item.id] ?? PictureView()
                    // What the pixels hold is set with them: a picture whose turn is baked keeps the old pixels, and its grips stay on them.
                    // A tilted picture and one with a shadow name the size of their original, which puts the grips on the picture itself. The shadow's room counts from the width its look was drawn for.
                    if item.id != turnPending {
                        let size=loaded.sizes[item.assetHash],angle=loaded.angles[item.assetHash] ?? 0,pad=loaded.styles[item.assetHash]?.padding ?? 0,at=loaded.styles[item.assetHash]?.bw ?? item.frame.width
                        image.image=loaded.images[item.assetHash];(image as? PictureView)?.tilt=size.flatMap { angle%90_000 == 0 && pad == 0 ? nil : (angle:angle,size:$0,pad:pad,at:at) }
                    }
                    // A picture under the finger keeps the frame the finger gives it. A save or a new selection in mid-drag would throw it back to where the drag began.
                    // A picture being turned keeps the turn and the unturned file shown until the bake is done; a frame set under a transform would be undefined.
                    if resizing?.id != item.id,scaling?.id != item.id,!Self.handled(image),item.id != turning?.id,item.id != turnPending { image.transform = .identity;image.frame=CGRect(x:item.frame.x,y:item.frame.y,width:item.frame.width,height:item.frame.height) }
                    image.isAccessibilityElement=true;image.accessibilityLabel=board ? String(localized:"Board") : item.altText.isEmpty ? String(localized:"Image") : item.altText;image.accessibilityValue=board ? item.altText : nil
                    // A lost image keeps its place, so it can be seen and removed.
                    if image.image == nil { image.backgroundColor=UIColor.gray.withAlphaComponent(0.15);image.accessibilityLabel=String(localized:"Image file damaged") } else { image.backgroundColor = .clear }
                    image.accessibilityCustomActions=(board ? [UIAccessibilityCustomAction(name:String(localized:"Open board")) { [weak self] _ in self?.openBoard(item.id);return true }] : [])+[
                        UIAccessibilityCustomAction(name:String(localized:"Select image")) { [weak self] _ in self?.session.selectedElementID=item.id;return true },
                        UIAccessibilityCustomAction(name:String(localized:"Move left")) { [weak self] _ in self?.adjustImage(item.id,dx:-10,dy:0,scale:1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Move right")) { [weak self] _ in self?.adjustImage(item.id,dx:10,dy:0,scale:1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Move up")) { [weak self] _ in self?.adjustImage(item.id,dx:0,dy:-10,scale:1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Move down")) { [weak self] _ in self?.adjustImage(item.id,dx:0,dy:10,scale:1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Larger")) { [weak self] _ in self?.adjustImage(item.id,dx:0,dy:0,scale:1.1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Smaller")) { [weak self] _ in self?.adjustImage(item.id,dx:0,dy:0,scale:1/1.1) ?? false },
                        UIAccessibilityCustomAction(name:String(localized:"Remove image")) { [weak self] _ in guard let self,turnPending == nil else { return false };session.selectedElementID=item.id;session.removeSelectedImage();return true }
                    ]
                    if imageViews[item.id] == nil {
                        image.addGestureRecognizer(UIPanGestureRecognizer(target:self,action:#selector(moveImage(_:))))
                        image.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(selectImage(_:))))
                        // The finger held to choose a picture moves it on without lifting.
                        let hold=UILongPressGestureRecognizer(target:self,action:#selector(selectImage(_:)));hold.addTarget(self,action:#selector(moveImage(_:)));image.addGestureRecognizer(hold)
                        page.insertSubview(image,belowSubview:canvas);imageViews[item.id]=image
                    }
                    takeTouch(image,item)
                }
                let ordered=content.textBlocks.map { ($0.zIndex,textViews[$0.id] as UIView?) }+content.images.map { ($0.zIndex,imageViews[$0.id] as UIView?) }
                for (_,element) in ordered.sorted(by: { $0.0<$1.0 }) { if let element { page.insertSubview(element,belowSubview:canvas) } }
                showHandles()
                session.loadedPageID=id
                // A tap on a board of the neighbouring page brought this page forward; the board opens now. An old wish is dropped: the page may have come forward another way.
                if let pending=OpenBoard.pending,pending.page == id { OpenBoard.pending=nil;if session.mode == .reading,Date().timeIntervalSince(pending.asked)<5 { openBoard(pending.element) } }
            } catch is CancellationError {} catch { reportError?(error) }
        }
    }
    /// Which fingers a picture takes in the mode of the moment.
    private func takeTouch(_ image: UIImageView,_ item: ImageElement) {
        let takes=Self.pictureTakesTouch(mode:session.mode,frame:item.frame,selected:session.selectedElementID == item.id,chosenWhileReading:session.chosenWhileReading)
        // A board opens with a tap while reading or typing, whatever its size; it takes no text, and the tap began a block on it. One that spans the page takes no held finger.
        let opens=(session.mode == .reading || session.mode == .typing) && session.boardAssets.contains(item.assetHash)
        image.isUserInteractionEnabled=(takes || opens) && item.id != turnPending
        // In reading a tap or a held finger selects a small picture; a drag there still takes the leaf. The page keeps its scale, the larger reading view too.
        // A held finger stays on into Select mode: the change of mode it brings would cancel it while it moves the picture.
        image.gestureRecognizers?.forEach { $0.isEnabled=$0 is UILongPressGestureRecognizer ? session.mode == .reading && takes || $0.state == .began || $0.state == .changed : $0 is UITapGestureRecognizer ? session.mode == .reading || session.mode == .selecting || opens : session.mode == .selecting }
    }
    // A new first responder makes the hosting view read its view graph. Inside SwiftUI's own update that read went in circles and froze the app after an undo, so this runs after the update and looks at the state of that moment.
    private func takeFocus() {
        let id=session.activePageID
        guard isViewLoaded,shownPageID == id else { return }
        let intent=FocusIntent(page:id,mode:session.mode,selection:session.selectedElementID)
        if !coverPresented,!session.navigationLocked,intent != appliedFocusIntent {
            if session.mode == .typing,let selected=session.selectedElementID,let text=textViews[selected] {
                let alreadyFocused=text.isFirstResponder
                if alreadyFocused || text.becomeFirstResponder() {
                    appliedFocusIntent=intent
                    if !alreadyFocused {text.selectedRange=NSRange(location:(text.text as NSString).length,length:0)}
                }
            } else {appliedFocusIntent=intent}
        }
        // This runs a turn after the refresh that asked for it, and a newer draft (Undo from the keyboard bar) may not be shown yet. Its caret waits for the refresh that shows it,
        // else the stale text clamps it and that refresh puts the clamped caret back.
        // Under an open sheet the caret waits too: the page would take the keyboard behind it.
        if !sheetUp,let selection=session.pendingTextSelection,selection.pageID == id,let text=textViews[selection.blockID],
           text.text.utf8.elementsEqual((session.activeContent.textBlocks.first { $0.id == selection.blockID }?.text ?? "").utf8) {
            if session.mode == .typing,!session.navigationLocked {text.becomeFirstResponder()}
            text.selectedRange=selection.range;session.pendingTextSelection=nil
        }
        if !coverPresented && Self.canvasTakesInk(mode:session.mode,busy:session.busy,savingDrafts:session.savingDrafts,locked:session.navigationLocked) { canvas.becomeFirstResponder() }
    }
    /// The room a line needs above it for the tallest letters of the bundled fonts at 36, the largest size the pickers offer.
    // shortcut: a font of one's own with taller letters reaches a little into a picture above its line; measure the font of the tap once that shows.
    static let lineHeadroom: Double=(HandwritingFontCatalog.entries.compactMap { try? TemplateRenderer.measuredConfiguration(TemplateConfiguration(),font:HandwritingFontCatalog.font(catalogID:$0.id,size:36)).inkAscent }.max() ?? 38)+2
    /// A tool newly chosen in the system palette ends the eraser of the mode menu, or begins it when it is the palette's own eraser.
    func toolPickerSelectedToolItemDidChange(_ toolPicker: PKToolPicker) {
        let item=toolPicker.selectedToolItem,erasing=item is PKToolPickerEraserItem
        if let ink=item as? PKToolPickerInkingItem { toolBeforeEraser=ink }
        if item.identifier != paletteChoice {
            paletteChoice=item.identifier
            if session.erasing != erasing { session.erasing=erasing }
        }
        // The canvas hears the palette too and takes its tool, before this call or after it. While that eraser is on it gets the eraser back, now and a turn later.
        guard session.erasing else { return }
        if !(canvas.tool is PKEraserTool) { canvas.tool=PKEraserTool(.vector) }
        DispatchQueue.main.async { [weak self] in if let self,self.session.erasing,!(self.canvas.tool is PKEraserTool) { self.canvas.tool=PKEraserTool(.vector) } }
    }
    @objc private func insertText(_ gesture: UITapGestureRecognizer) {
        guard session.mode == .selecting else { insertBlock(at:gesture.location(in:page));return }
        // The chosen picture takes no finger while its turn is stored, and a tap on it fell through to here and let it go.
        if let id=session.selectedElementID,imageViews[id]?.frame.contains(gesture.location(in:page)) == true { return }
        letGo()
    }
    /// A tap beside the selected picture lets it go; a picture chosen while reading hands the page back to reading.
    private func letGo() {
        session.selectedElementID=nil
        if session.chosenWhileReading { Task { try? await session.setMode(.reading) } }
    }
    func insertBlock(at point: CGPoint) {
        guard session.mode == .typing,!session.navigationLocked else { return }
        var content=session.activeContent;content.prepareForEditing()
        switch Self.blockPlace(at:point,in:&content,written:written) {
        case nil: return
        case .taken(let id)?: textViews[id]?.becomeFirstResponder();session.selectedElementID=id
        case .line(let frame,let region,let index)?:
            var block=TextBlock(text:"",frame:frame,zIndex:(content.textBlocks.map(\.zIndex)+content.images.map(\.zIndex)).max().map { $0+1 } ?? 0,fontVersionID:session.selectedFontVersionID)
            block.fontSize=session.textDefaults.fontSize;block.ink=session.textDefaults.ink;block.fontCatalogID=session.textDefaults.fontCatalogID;block.writingRegionID=region;block.baselineIndex=index
            content.textBlocks.append(block);session.setDraft(content,pageID:session.activePageID);refresh()
            textViews[block.id]?.becomeFirstResponder();session.selectedElementID=block.id;session.activeRegionID=region
        }
    }
    private func written(_ block: TextBlock) -> Double { block.frame.y+Double(textViews[block.id]?.usedHeight ?? CGFloat(block.frame.height)) }
    enum BlockPlace: Equatable { case line(PageRect,region: UUID,index: Int),taken(UUID) }
    /// Where a block begins: on a line of a writing region, beside pictures and the blocks around it. Blocks above that end there are cut short in `content`.
    /// For a tap `point` is the tap and the line nearest to it is taken; a line written on already means that block. For a move (`width` given) `point` is the top left corner
    /// of the block where it was let go, the nearest region and the free line nearest to it that `fits` are taken, and the block keeps `width` where it fits.
    static func blockPlace(at point: CGPoint,width: Double?=nil,in content: inout PageContent,written: (TextBlock)->Double,fits: (BlockPlace)->Bool={ _ in true }) -> BlockPlace? {
        func rect(_ r: PageRect) -> CGRect { CGRect(x:r.x,y:r.y,width:r.width,height:r.height) }
        func distance(_ r: CGRect) -> CGFloat { hypot(max(r.minX-point.x,0,point.x-r.maxX),max(r.minY-point.y,0,point.y-r.maxY)) }
        let regions=content.template.writingRegions
        guard let region=regions.first(where: { rect($0.frame).contains(point) }) ?? (width == nil ? nil : regions.min { distance(rect($0.frame))<distance(rect($1.frame)) }) else { return nil }
        let edge=region.frame.x+region.frame.width,x: Double
        if let width {
            x=min(max(region.frame.x,(point.x*8).rounded()/8),edge-min(width,region.frame.width))
        } else {
            let clamped=min(max(region.frame.x,point.x),max(region.frame.x,edge-120))
            // The 120 points a block likes to have can reach back onto a picture the tap lies right beside. The block then begins at that picture's edge, as long as 60 points fit there.
            let beside=content.images.filter { $0.frame.x+$0.frame.width<=point.x && $0.frame.y<point.y && $0.frame.y+$0.frame.height>point.y }.map { $0.frame.x+$0.frame.width }.max() ?? clamped
            x=beside<=edge-60 ? max(clamped,beside) : clamped
        }
        // A tap below or above a picture never begins its line on the picture: lines the picture covers where the block begins are left out, and lines so close below it that tall letters reach into it.
        // A picture that begins 60 points or more to the right leaves a tapped block its room and counts no more than on any page with a photo. A tap on the picture means the picture.
        // A moved block keeps its width, so a picture anywhere across it counts. Where pictures leave no line free, as on a PDF page, a moved block counts none, as the date does.
        let pictures=width != nil && EditorSession.pictured(content) ? [] : content.images.filter { (width != nil || !rect($0.frame).contains(point)) && $0.frame.x<x+(width ?? 60) && $0.frame.x+$0.frame.width>x }
        let first=region.baselines.first ?? region.frame.y
        func top(_ line: Int) -> Double { region.frame.y+region.baselines[line]-first }
        // A block ends where the next one below it begins, and a block above ends here. Text that outgrows its block continues on the next page, as at the foot of a page, and never runs over its neighbour.
        let neighbours=content.textBlocks.filter { $0.writingRegionID == region.id }
        // A moved block lands only where its first 60 points are free of other text.
        func occupied(_ line: Int) -> Bool { width != nil && neighbours.contains { $0.frame.y<=top(line) && written($0)>top(line)+0.5 && $0.frame.x<x+60 && $0.frame.x+$0.frame.width>x } }
        let target: (Int)->Double=width == nil ? { region.baselines[$0] } : top
        for index in region.baselines.indices.filter({ line in !occupied(line) && !pictures.contains { region.baselines[line]>$0.frame.y && region.baselines[line]<$0.frame.y+$0.frame.height+Self.lineHeadroom } })
            .sorted(by: { abs(target($0)-point.y)<abs(target($1)-point.y) }) {
            let y=top(index)
            // The line a tap is moved to may be written on already. The tap then means that block: a second one would lie on top of it.
            if let taken=neighbours.first(where: { $0.frame.y<=y && written($0)>y+0.5 && $0.frame.x<=x && $0.frame.x+$0.frame.width>x }) { return .taken(taken.id) }
            var bottom=neighbours.filter { $0.frame.y>y }.map(\.frame.y).min() ?? region.frame.y+region.frame.height
            // With an uneven ruling the tapped line may not fit above the next block. A block without a single line could never take a character.
            if region.baselines[index]>bottom { bottom=region.frame.y+region.frame.height }
            // A block whose text reaches down beside the new one keeps its height; the new block ends at its left edge instead.
            let right=neighbours.filter { $0.frame.y<=y && written($0)>y+0.5 && $0.frame.x>x }.map(\.frame.x).min() ?? edge
            let place=BlockPlace.line(.init(x:x,y:y,width:max(60,min(width.map { ($0*8).rounded()/8 } ?? .infinity,right-x)),height:bottom-y),region:region.id,index:index)
            guard fits(place) else { continue }
            for i in content.textBlocks.indices where content.textBlocks[i].writingRegionID == region.id && content.textBlocks[i].frame.y<y && content.textBlocks[i].frame.y+content.textBlocks[i].frame.height>y && written(content.textBlocks[i])<=y+0.5 {
                content.textBlocks[i].frame.height=y-content.textBlocks[i].frame.y
            }
            return place
        }
        return nil
    }
    /// Puts prepared lines on the active page in one undo step and leaves the mode as it was. Answers the page the lines went to.
    /// With a caret they follow its paragraph; without one they start on the first line below the text, pictures and ink of the page.
    /// Lines that would run past a page that is not plain paper, or find no free line, go onto lined pages of their own after it.
    @discardableResult func insertLines(_ text: String) async throws -> UUID {
        let caret=session.mode == .typing ? session.textSelection : nil
        try await session.leave()
        let pageID=session.activePageID
        guard !coverPresented,!session.navigationLocked,!session.isUnavailable,!session.frozenPageIDs.contains(pageID) else { throw EditorOperationError.inProgress }
        let before=session.activeContent;var content=before;content.prepareForEditing()
        let defaults=session.textDefaults,versions=session.versions
        func fresh(_ region: WritingRegion,line: Int,above: PageContent) -> TextBlock {
            let y=region.frame.y+region.baselines[line]-region.baselines[0]
            var block=TextBlock(text:"",frame:.init(x:region.frame.x,y:y,width:region.frame.width,height:region.frame.y+region.frame.height-y),zIndex:(above.textBlocks.map(\.zIndex)+above.images.map(\.zIndex)).max().map { $0+1 } ?? 0,fontVersionID:session.selectedFontVersionID)
            block.fontSize=defaults.fontSize;block.ink=defaults.ink;block.fontCatalogID=defaults.fontCatalogID;block.writingRegionID=region.id;block.baselineIndex=line
            return block
        }
        // A heading takes two rows: a region with fewer never gets one, and a block whose first row is its last cannot begin with one.
        func fitted(rows: Int,left: Int,atStart: Bool) -> String {
            if rows<2 { return text.replacingOccurrences(of:TextParagraph.titleMark,with:"") }
            return left<2 && atStart && text.hasPrefix(TextParagraph.titleMark) ? String(text.dropFirst()) : text
        }
        var target: (index: Int,caret: Int)?
        if let caret,caret.pageID == pageID,caret.blockID == session.selectedElementID,let index=content.textBlocks.firstIndex(where: { $0.id == caret.blockID }) {
            let block=content.textBlocks[index],old=block.text as NSString,left=StoredRegionLayout(block:block,template:content.template).availableLines
            let paragraph=old.paragraphRange(for:NSRange(location:min(caret.range.location,old.length),length:0))
            // After the caret's line, never inside it: a mark only counts at the start of a line, and a selection is not replaced.
            let end=NSMaxRange(paragraph)>paragraph.location && old.character(at:NSMaxRange(paragraph)-1) == 10 ? NSMaxRange(paragraph)-1 : NSMaxRange(paragraph)
            let insertion=(end>paragraph.location ? "\n" : "")+fitted(rows:content.template.writingRegions.first { $0.id == block.writingRegionID }?.baselines.count ?? left,left:left,atStart:end == 0)
            content.textBlocks[index].text=old.replacingCharacters(in:NSRange(location:end,length:0),with:insertion)
            target=(index,end+(insertion as NSString).length)
        } else if let region=content.template.writingRegions.first(where: { $0.id == session.activeRegionID }) ?? content.template.writingRegions.max(by: { $0.baselines.count<$1.baselines.count }),!region.baselines.isEmpty {
            var floor=content.textBlocks.filter { $0.writingRegionID == region.id || $0.writingRegionID == nil }.map { $0.frame.y+Double(textViews[$0.id]?.usedHeight ?? TextBlockView(block:$0,content:content,versions:versions).usedHeight) }.max() ?? 0
            // Nothing typed lies over handwriting. Ink not loaded yet counts as covering the page.
            let ink=shownPageID == pageID && drawingHash == content.drawingAssetHash ? canvas.drawing.bounds : content.drawingAssetHash == nil ? .null : page.bounds
            if !ink.isNull,!ink.isEmpty { floor=max(floor,ink.maxY) }
            let pictures=content.images.map { $0.frame.y+$0.frame.height+Self.lineHeadroom }.max() ?? 0,lead=region.baselines[0]-region.frame.y
            if let line=region.baselines.indices.first(where: { region.baselines[$0]-lead >= floor-0.5 && region.baselines[$0] >= pictures }) {
                var block=fresh(region,line:line,above:content)
                for i in content.textBlocks.indices where content.textBlocks[i].writingRegionID == region.id && content.textBlocks[i].frame.y<block.frame.y && content.textBlocks[i].frame.y+content.textBlocks[i].frame.height>block.frame.y {
                    content.textBlocks[i].frame.height=block.frame.y-content.textBlocks[i].frame.y
                }
                block.text=fitted(rows:region.baselines.count,left:region.baselines.count-line,atStart:true);content.textBlocks.append(block)
                target=(content.textBlocks.count-1,(block.text as NSString).length)
            }
        }
        // Measured before anything changes. What does not fit here goes whole onto a lined page of its own, which is shown; a planner or printed sheet is never copied.
        // Continued below the last line, as typing does, a full page showed the first entry of several and hid the rest on the next page.
        if let target,let chunks=try? TextBlockView.paginate(block:content.textBlocks[target.index],content:content,versions:versions),chunks.count == 1 {
            if caret != nil {
                let selection=EditorSession.TextSelection(pageID:pageID,blockID:content.textBlocks[target.index].id,range:NSRange(location:target.caret,length:0))
                session.textSelection=selection;session.pendingTextSelection=selection
            }
            session.setDraft(content,pageID:pageID)
            // Left in the draft, a failed insertion would be saved later and a second Insert would add the text twice.
            do { try await session.flush() } catch { session.setDraft(before,pageID:pageID);if caret != nil { session.textSelection=caret;session.pendingTextSelection=caret };throw error }
            refresh()
            return session.activePageID
        }
        var style=content.style;if !content.template.takesPaperRuling { style.ruling=nil }
        let pages=try Self.linedPages(text,style:style,defaults:defaults,fontVersionID:session.selectedFontVersionID,versions:versions)
        guard let first=try await session.insert(contents:pages,after:pageID) else { throw EditorOperationError.inProgress }
        session.select(pageID:first);refresh()
        return first
    }
    /// The lined paper `linedPages` writes on, measured for the font of `defaults`.
    static func linedSheet(defaults: TextDefaults,fontVersionID: UUID?,versions: [FontVersion]) throws -> TemplateInstance {
        let font=HandwritingFontCatalog.font(catalogID:defaults.fontCatalogID,personalVersion:versions.first { $0.id == fontVersionID },size:defaults.fontSize)
        return try TemplateCatalog.builtIn().instantiate(id:"meetingbook.lined",configuration:TemplateRenderer.measuredConfiguration(TemplateConfiguration(),font:font))[0]
    }
    /// `text` on lined pages of its own, as many as it takes, in the font, size and ink of `defaults`. `sheet` saves measuring the paper again for many calls.
    static func linedPages(_ text: String,style: PageStyle,defaults: TextDefaults,fontVersionID: UUID?,versions: [FontVersion],sheet template: TemplateInstance?=nil) throws -> [PageContent] {
        var sheet=PageContent();sheet.version=2;sheet.style=style;sheet.style.fontSize=defaults.fontSize
        sheet.template=try template ?? linedSheet(defaults:defaults,fontVersionID:fontVersionID,versions:versions)
        let region=sheet.template.writingRegions[0]
        var block=TextBlock(text:text,frame:region.frame,zIndex:0,fontVersionID:fontVersionID)
        block.fontSize=defaults.fontSize;block.ink=defaults.ink;block.fontCatalogID=defaults.fontCatalogID;block.writingRegionID=region.id;block.baselineIndex=0
        return try TextBlockView.paginate(block:block,content:sheet,versions:versions).map { chunk in var page=sheet;page.textBlocks=[chunk];return page }
    }
    // An empty block left behind by a stray tap is taken away again, and the blocks it had cut short get their room back.
    // This runs a turn later: the focus is still moving to its next view here, and frames changed now would replace that view under it.
    func textViewDidEndEditing(_ textView: UITextView) {
        guard !refreshing,let id=(textView as? TextBlockView)?.blockID else { return }
        DispatchQueue.main.async { [weak self] in self?.removeEmptyBlock(id) }
    }
    func removeEmptyBlock(_ id: UUID) {
        guard session.mode == .typing,!session.navigationLocked,!coverPresented,shownPageID == session.activePageID,textViews[id]?.isFirstResponder != true else { return }
        var content=session.activeContent
        guard let index=content.textBlocks.firstIndex(where: { $0.id == id }),content.textBlocks[index].text.isEmpty else { return }
        let empty=Self.takeOut(index,from:&content)
        if session.selectedElementID == empty.id { session.selectedElementID=nil }
        session.setDraft(content,pageID:session.activePageID);refresh()
    }
    /// Takes a block off the page; the blocks it had cut short get their room back.
    private static func takeOut(_ index: Int,from content: inout PageContent) -> TextBlock {
        let block=content.textBlocks.remove(at:index)
        for i in content.textBlocks.indices where content.textBlocks[i].writingRegionID == block.writingRegionID && abs(content.textBlocks[i].frame.y+content.textBlocks[i].frame.height-block.frame.y)<0.5 {
            content.textBlocks[i].frame.height += block.frame.height
        }
        return block
    }
    /// Moves a block in Select mode to the free line nearest to `origin`, its top left corner in page units, with `width`. Answers whether it moved.
    /// A move lands on the line nearest to `origin` where the whole block fits, and goes back only where its region has none; most of a block must not go to a new page unseen.
    /// A grip (`resizing`) keeps the block on its line, and text that no longer fits in the new width continues on the next page, as it does while typing.
    @discardableResult func placeBlock(_ id: UUID,at origin: CGPoint,width: Double,resizing: Bool=false) -> Bool {
        guard session.mode == .selecting,!session.navigationLocked,!session.isUnavailable,!coverPresented,shownPageID == session.activePageID,!session.frozenPageIDs.contains(session.activePageID) else { return false }
        let pageID=session.activePageID,before=session.activeContent
        var content=before;content.prepareForEditing()
        guard let index=content.textBlocks.firstIndex(where: { $0.id == id }) else { return false }
        var block=Self.takeOut(index,from:&content)
        let page=content
        let fits={ (place: BlockPlace) -> Bool in
            guard !resizing,case .line(let frame,let region,let line)=place else { return true }
            var moved=block;moved.frame=frame;moved.writingRegionID=region;moved.baselineIndex=line
            return (try? TextBlockView.paginate(block:moved,content:page,versions:self.session.versions).count) == 1
        }
        guard case .line(let frame,let region,let line)?=Self.blockPlace(at:origin,width:width,in:&content,written:written,fits:fits),!resizing || region == block.writingRegionID && line == block.baselineIndex else { return false }
        block.frame=frame;block.writingRegionID=region;block.baselineIndex=line;content.textBlocks.insert(block,at:index)
        // A block without a row, or with a title on its only row, could never be saved, and the page with it could not be left.
        guard content != before,(try? content.validate()) != nil,let pieces=try? TextBlockView.paginate(block:block,content:content,versions:session.versions),resizing || pieces.count == 1 else { return false }
        session.setDraft(content,pageID:pageID);refresh()
        // The rest of the text goes to the next page and the reader stays here: pagination follows the selection, so it points at the start of the block.
        // Set after the refresh, which hands a focused block its old caret again and with it the selection.
        session.textSelection = .init(pageID:pageID,blockID:id,range:NSRange(location:0,length:0))
        // Saved at once, so each move is its own step of undo and not merged with the next one by the autosave.
        Task { do { try await session.commitText(blockID:id,pageID:pageID);try await session.flush();refresh() } catch { reportError?(error) } }
        return true
    }
    /// The writing region a block stands in, or the page for a block from before regions.
    private func bounds(of block: TextBlock) -> CGRect {
        let regions=session.activeContent.template.writingRegions
        guard let region=regions.first(where: { $0.id == block.writingRegionID }) ?? regions.first(where: { CGRect(x:$0.frame.x,y:$0.frame.y,width:$0.frame.width,height:$0.frame.height).contains(CGPoint(x:block.frame.x,y:block.frame.y)) }) else { return CGRect(x:0,y:0,width:720,height:1000) }
        return CGRect(x:region.frame.x,y:region.frame.y,width:region.frame.width,height:region.frame.height)
    }
    /// The frame of a block whose left (grip 0) or right edge (grip 1) is pulled sideways by `dx`: at least 60 wide and inside `bounds`.
    static func resizedBlockFrame(_ frame: CGRect,corner: Int,by dx: CGFloat,within bounds: CGRect) -> CGRect {
        if corner%2 == 1 { return CGRect(x:frame.minX,y:frame.minY,width:max(min(60,bounds.maxX-frame.minX),min(frame.width+dx,bounds.maxX-frame.minX)),height:frame.height) }
        let x=max(bounds.minX,min(frame.minX+dx,frame.maxX-60))
        return CGRect(x:x,y:frame.minY,width:frame.maxX-x,height:frame.height)
    }
    @objc private func selectBlock(_ gesture: UITapGestureRecognizer) {
        // After a picture chosen while reading, text is still read: the tap counts as one beside the picture.
        if session.chosenWhileReading { letGo() } else if let id=(gesture.view as? TextBlockView)?.blockID { session.selectedElementID=id }
    }
    /// Moves a block by a drag once it is chosen, or by a finger held on it, which chooses it.
    @objc private func moveBlock(_ gesture: UIGestureRecognizer) {
        guard let text=gesture.view as? TextBlockView,let block=session.activeContent.textBlocks.first(where: { $0.id == text.blockID }) else { return }
        if gesture.state == .began { moveStart=gesture.location(in:view);(gesture as? UIPanGestureRecognizer)?.setTranslation(.zero,in:view);session.selectedElementID=block.id }
        let offset=pageTranslation(gesture),home=CGPoint(x:block.frame.x,y:block.frame.y)
        text.frame.origin=CGPoint(x:home.x+offset.x,y:home.y+offset.y);showHandles()
        // A finger that only rested to choose the block leaves it where it was.
        let rested=gesture is UILongPressGestureRecognizer && hypot(offset.x,offset.y)*page.transform.a<10
        if gesture.state == .cancelled || gesture.state == .ended && (rested || !placeBlock(block.id,at:text.frame.origin,width:block.frame.width)) { text.frame.origin=home;showHandles() }
    }
    /// The drag in page units, measured where the page does not scroll: a scroll during the drag must not carry the block further.
    /// A held finger has no translation of its own and counts from where it was taken, by its first touch; neither leaps when a second finger lands.
    private func pageTranslation(_ gesture: UIGestureRecognizer) -> CGPoint {
        let finger=gesture.numberOfTouches>0 ? gesture.location(ofTouch:0,in:view) : gesture.location(in:view),scale=max(page.transform.a,0.001)
        let move=(gesture as? UIPanGestureRecognizer)?.translation(in:view) ?? CGPoint(x:finger.x-moveStart.x,y:finger.y-moveStart.y)
        return CGPoint(x:move.x/scale,y:move.y/scale)
    }
    private func adjustBlock(_ id: UUID,dx: CGFloat,lines: CGFloat,wider: CGFloat) -> Bool {
        guard let block=session.activeContent.textBlocks.first(where: { $0.id == id }),let text=textViews[id] else { return false }
        let frame=Self.resizedBlockFrame(CGRect(x:block.frame.x+dx,y:block.frame.y+lines*CGFloat(text.ruling.step),width:block.frame.width,height:block.frame.height),corner:1,by:wider,within:bounds(of:block))
        guard placeBlock(id,at:frame.origin,width:frame.width,resizing:wider != 0) else { return false }
        session.selectedElementID=id;return true
    }
    private func blockActions(_ id: UUID) -> [UIAccessibilityCustomAction] {
        [(String(localized:"Move left"),-10,0,0),(String(localized:"Move right"),10,0,0),(String(localized:"Move up"),0,-1,0),(String(localized:"Move down"),0,1,0),
         (String(localized:"Wider"),0,0,40),(String(localized:"Narrower"),0,0,-40)].map { (name: String,dx: CGFloat,lines: CGFloat,wider: CGFloat) in
            UIAccessibilityCustomAction(name:name) { [weak self] _ in self?.adjustBlock(id,dx:dx,lines:lines,wider:wider) ?? false }
        }
    }
    /// The tap that selects a block, the drag that moves it and the held finger that does both, all in Select mode only.
    private func addBlockGestures(_ text: TextBlockView) {
        let tap=UITapGestureRecognizer(target:self,action:#selector(selectBlock(_:)));tap.name=Self.blockSelect;tap.cancelsTouchesInView=false;tap.delegate=self;text.addGestureRecognizer(tap)
        let pan=UIPanGestureRecognizer(target:self,action:#selector(moveBlock(_:)));pan.name=Self.blockMove;pan.maximumNumberOfTouches=1;pan.delegate=self;text.addGestureRecognizer(pan)
        let hold=UILongPressGestureRecognizer(target:self,action:#selector(moveBlock(_:)));hold.name=Self.blockMove;hold.delegate=self;text.addGestureRecognizer(hold)
    }
    private static let blockSelect="block.select",blockMove="block.move"
    func textViewDidBeginEditing(_ textView: UITextView) {
        session.selectedElementID=(textView as? TextBlockView)?.blockID
        // Focus the reader gave by hand is the focus that is wanted. Without this note the next refresh would hand the keyboard back after it was put away.
        if let page=shownPageID {appliedFocusIntent=FocusIntent(page:page,mode:session.mode,selection:session.selectedElementID)}
    }
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !coverPresented && !session.navigationLocked && session.mode == .typing && !session.frozenPageIDs.contains(session.activePageID) else { return false }
        if textView.markedTextRange == nil,let block=textView as? TextBlockView {
            if text == "\n",block.continueList(at:range) { return false }
            if text.isEmpty,block.removeListMark(deleting:range) { return false }
        }
        return true
    }
    /// Sets the paragraph style where the caret stands.
    func setParagraph(_ style: TextParagraph) { textViews.values.first(where: \.isFirstResponder)?.setParagraph(style) }
    func textViewDidChange(_ textView: UITextView) {
        guard !session.navigationLocked,let text=textView as? TextBlockView,let id=shownPageID,var content=session.drafts[id]?.content,
              let index=content.textBlocks.firstIndex(where: { $0.id == text.blockID }) else { return }
        content.prepareForEditing();content.textBlocks[index].text=text.text
        session.textSelection = .init(pageID:id,blockID:text.blockID,range:text.selectedRange)
        session.setDraft(content,pageID:id,markedText:text.markedTextRange != nil);revealCaret()
        if text.markedTextRange == nil { Task { do { try await session.commitText(blockID:text.blockID,pageID:id);refresh() } catch { reportError?(error) } } }
    }
    func textViewDidChangeSelection(_ textView: UITextView) {
        (textView as? TextBlockView)?.keepCaretBehindTitleMark()
        if textView.isFirstResponder,let text=textView as? TextBlockView,let id=shownPageID {
            session.selectedElementID=text.blockID
            session.textSelection = .init(pageID:id,blockID:text.blockID,range:text.selectedRange)
        }
        revealCaret()
    }
    /// How far a drag on the page beside moved since its last report. A drag that began elsewhere is a new one and starts from zero, whatever the last one left behind.
    static func scrollStep(start: CGPoint,moved: CGSize,after last: (start: CGPoint,moved: CGSize)) -> CGSize {
        let from=last.start == start ? last.moved : .zero
        return CGSize(width:moved.width-from.width,height:moved.height-from.height)
    }
    /// Moves the page by a finger on the page beside it, which shows the same part of its own page and follows.
    func scrollPage(by move: CGSize) {
        let limit=CGPoint(x:max(0,scroll.contentSize.width-scroll.bounds.width),y:max(0,scroll.contentSize.height-scroll.bounds.height))
        scroll.contentOffset=CGPoint(x:min(max(0,scroll.contentOffset.x-move.width),limit.x),y:min(max(0,scroll.contentOffset.y-move.height),limit.y))
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === scroll else { return }
        // A page that overhangs only by its margins does not pan sideways; a scroll to the caret must not push it off centre.
        let scale=max(page.transform.a,0.001)
        if BookPresentation.restsCentred(scale:scale,viewport:scroll.bounds.size) {
            let rest=max(0,720*scale-scroll.bounds.width)/2
            if abs(scroll.contentOffset.x-rest)>0.01 { scroll.contentOffset.x=rest;return }
        }
        reportViewportOffset?(CGPoint(x:scroll.contentOffset.x/max(page.transform.a,0.001),y:scroll.contentOffset.y/max(page.transform.d,0.001)))
        showHandles()
    }
    private func revealCaret() {
        guard session.mode == .typing,let text=textViews.values.first(where: \.isFirstResponder),let selection=text.selectedTextRange else { return }
        let rect=text.convert(text.caretRect(for:selection.end).insetBy(dx:-8,dy:-12),to:scroll)
        scroll.scrollRectToVisible(rect,animated:false)
    }
    /// Whether the pen may draw. The session saves by itself half a second after the last stroke; with the canvas switched off for that moment,
    /// a stroke that began just then was never drawn. Saving drafts changes nothing on the page, so the canvas stays on; every other operation still closes it.
    static func canvasTakesInk(mode: EditorSession.Mode,busy: Bool,savingDrafts: Bool,locked: Bool) -> Bool {
        mode == .drawing && (!busy || savingDrafts) && !locked
    }
    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        session.strokeActive=true;scroll.isScrollEnabled=false
        // A hand that slid over the page before the stroke began must not turn the page when it lifts.
        turnPan.isEnabled=false;turnPan.isEnabled=true
    }
    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        session.strokeActive=false;scroll.isScrollEnabled=true
        saveDrawing()
    }
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        if !settingDrawing,!session.strokeActive { saveDrawing() }
    }
    private func saveDrawing() {
        guard !settingDrawing,let id=shownPageID else { return }
        let token=session.beginAssetWrite(pageID:id)
        let bytes=canvas.drawing.dataRepresentation()
        drawingGenerations[id,default:0] &+= 1
        let generation=drawingGenerations[id]
        Task {
            defer { session.endAssetWrite(token) }
            do {
                let asset=try await session.store.assets.stage(data:bytes);let hash=try await session.store.assets.finalize(asset)
                guard drawingGenerations[id] == generation,session.completeDrawingWrite(token,hash:hash) else { return }
                if shownPageID == id { drawingHash=hash }
            } catch { reportError?(error) }
        }
    }
    /// Whether a picture takes a finger. While reading only a small one does: a picture that spans the page, as every imported PDF page does (624 wide, or 1000 high for a narrow sheet),
    /// is the page to the reader, so a tap or a resting thumb on it changes nothing. Once reading chose a picture only that one does, so a swipe never moves a picture nobody chose.
    static func pictureTakesTouch(mode: EditorSession.Mode,frame: PageRect,selected: Bool,chosenWhileReading: Bool) -> Bool {
        switch mode {
        case .reading: frame.width<600 && frame.height<900
        case .selecting: !chosenWhileReading || selected
        case .typing,.drawing: false
        }
    }
    @objc private func selectImage(_ gesture: UIGestureRecognizer) {
        guard gesture is UITapGestureRecognizer || gesture.state == .began,let id=imageViews.first(where: { $0.value === gesture.view })?.key else { return }
        guard session.mode == .reading || session.mode == .typing else { session.selectedElementID=id;return }
        guard !session.navigationLocked,!session.isUnavailable,!coverPresented else { return }
        // A board opens with a tap while reading or typing; any other picture is chosen by it. The keyboard goes first, or it stays over the board.
        if gesture is UITapGestureRecognizer,let hash=session.activeContent.images.first(where: { $0.id == id })?.assetHash,session.boardAssets.contains(hash) { view.endEditing(true);openBoard(id);return }
        guard session.mode == .reading else { return }
        Task { do { session.chosenWhileReading=true;try await session.setMode(.selecting);session.selectedElementID=id } catch { session.chosenWhileReading=false;reportError?(error) } }
    }
    private func openBoard(_ id: UUID) { Task { do { try await session.openBoard(id) } catch { reportError?(error) } } }
    @objc private func openChosenBoard() { if let id=session.selectedElementID { openBoard(id) } }
    // An edit while a turn is baked would go into the undo step of the turn.
    @objc private func editPictureAltText() { if turnPending == nil { editAltText?() } }
    @objc private func rotatePicture() { if let id=session.selectedElementID,turnPending == nil,let image=imageViews[id] { image.transform=image.transform.rotated(by:.pi/2);turnPicture(id,by:90) } }
    private func turnPicture(_ id: UUID,by degrees: Double) { bakePicture(id) { [session] in try await session.rotateImage(id,by:degrees) } }
    private func formatPicture(_ id: UUID,_ style: PictureStyle) { bakePicture(id) { [session] in try await session.formatImage(id,style:style) } }
    private func formatMenu() -> [UIMenuElement] {
        guard let id=session.selectedElementID,let hash=session.activeContent.images.first(where: { $0.id == id })?.assetHash else { return [] }
        return BoardContextMenu.elements(Self.formatEntries(resources.styles[hash] ?? PictureStyle()) { [weak self] in self?.formatPicture(id,$0) })
    }
    /// The Format menu of a picture in the words of the board's context menu for an image; each choice is one look, baked as one step of undo.
    /// A width or a dash without a frame brings the frame in ink, as on the board.
    static func formatEntries(_ style: PictureStyle,pick: @escaping (PictureStyle)->Void) -> [BoardMenuEntry] {
        typealias Menu=BoardContextMenu
        // The entry already chosen changes nothing and bakes nothing.
        func take(_ new: PictureStyle) { if new.look != style.look { pick(new) } }
        func choose(_ title: String,_ symbol: String?=nil,_ on: Bool,_ change: @escaping (inout PictureStyle)->Void) -> BoardMenuEntry { Menu.check(Menu.action(title,symbol) { var new=style;change(&new);take(new) },on) }
        let framed=style.stroke != nil,dashes: [(BoardLineStyle.Dash,String)]=[(.solid,String(localized:"Solid")),(.dashed,String(localized:"Dashed")),(.dotted,String(localized:"Dotted"))]
        let shadows: [(String,BoardShadow?)]=[(String(localized:"No shadow"),nil),(String(localized:"Soft"),.soft),(String(localized:"Strong"),.strong)]
        return [
            Menu.submenu(String(localized:"Frame"),"square",[
                BoardMenuEntry(title:"",children:[choose(String(localized:"No frame"),"slash.circle",!framed) { $0.stroke=nil }]+Menu.palette(BoardPalette.swatches,current:[style.stroke]) { color in var new=style;new.stroke=color;take(new) }),
                BoardMenuEntry(title:"",children:[1.0,2,4,8].map { width in choose("\(Int(width)) pt","lineweight",framed && style.lineWidth == width) { $0.lineWidth=width;$0.stroke=$0.stroke ?? .ink } }),
                BoardMenuEntry(title:"",children:dashes.map { value,title in choose(title,nil,framed && style.dash == value) { $0.dash=value;$0.stroke=$0.stroke ?? .ink } }),
            ]),
            Menu.submenu(String(localized:"Corners"),"circle.square",[choose(String(localized:"Square"),nil,style.cornerRadius == 0) { $0.cornerRadius=0 },choose(String(localized:"Rounded"),nil,style.cornerRadius>0) { $0.cornerRadius=16 }]),
            Menu.submenu(String(localized:"Shadow"),"shadow",shadows.map { title,shadow in choose(title,nil,style.shadow == shadow) { $0.shadow=shadow } }),
            Menu.submenu(String(localized:"Opacity"),"circle.lefthalf.filled",MediaStyle.opacities.map { value in choose("\(Int(value*100)) %",nil,style.opacity == value) { $0.opacity=value } }),
        ]
    }
    /// Bakes a turn, a new look or a size as one step of undo. A turn already shows as a transform of the view; a look or a size leaves what shows, which may be a turn just stored. Until it is stored Rotate and Format are disabled, and a pull on a corner grip waits to be made on the stored box.
    private func bakePicture(_ id: UUID,_ work: @escaping @MainActor () async throws -> (hash: String,style: PictureStyle)?) {
        guard turnPending == nil,let image=imageViews[id] else { return }
        // Until the bake is stored the view shows the turn as a transform, and a move would store its turned box as the frame.
        turnPending=id;image.isUserInteractionEnabled=false;showHandles()
        Task {
            #if DEBUG
            // For UI tests: MEETINGBOOK_TEST_SLOW_TURN=1 stores a turn or a look as slowly as a photo on the phone, some seconds.
            if ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_SLOW_TURN"] == "1" { try? await Task.sleep(for:.seconds(4)) }
            #endif
            // Known before the page loads it again, so a pull made meanwhile is measured against the width of a look baked just now.
            do { if let done=try await work() { resources.styles[done.hash]=done.style.isPlain ? nil : done.style } } catch { image.transform = .identity;reportError?(error) }
            turnBaked=true;settleTurn()
        }
    }
    /// Ends a baked turn once no finger pulls a grip. Pulls made meanwhile follow on the stored box, as a step of undo of their own.
    private func settleTurn() {
        guard turnBaked,let id=turnPending,resizing?.id != id else { return }
        turnBaked=false;turnPending=nil
        if let follow=turnFollow,let frame=session.activeContent.images.first(where: { $0.id == id })?.frame { storeImageFrame(id,follow(CGRect(x:frame.x,y:frame.y,width:frame.width,height:frame.height))) }
        turnFollow=nil;refresh()
    }
    /// The grip above the picture turns it around its centre: the picture follows the finger, stands straight near a quarter turn and is baked once on release.
    private func turnByGrip(_ gesture: UIPanGestureRecognizer) -> Bool {
        if gesture.state == .began {
            let start=gripDown
            guard turnPending == nil,let id=session.selectedElementID,let hash=session.activeContent.images.first(where: { $0.id == id })?.assetHash,let picture=handles.picture,
                  handles.corner(at:start) == nil,handles.turns(at:start) else { return false }
            turning=(id,CGPoint(x:picture.midX,y:picture.midY),start,resources.angles[hash] ?? 0)
        }
        // A picture that went mid-turn (its page left, an undo) ends the turn. Left standing it hid the picture bar and turned the old picture at the next grip.
        guard let turning,let image=imageViews[turning.id] else { self.turning=nil;return false }
        let location=gesture.location(in:handles),centre=turning.centre
        let delta=atan2(location.y-centre.y,location.x-centre.x)-atan2(turning.from.y-centre.y,turning.from.x-centre.x)
        let degrees=PictureRotation.snapped(from:turning.angle,by:Double(delta)*180 / .pi)
        image.transform=CGAffineTransform(rotationAngle:degrees * .pi/180);showHandles()
        guard gesture.state == .ended || gesture.state == .cancelled else { return true }
        self.turning=nil
        if gesture.state == .ended,Int((degrees*1000).rounded())%PictureRotation.fullTurn != 0 { turnPicture(turning.id,by:degrees) } else { image.transform = .identity;showHandles() }
        return true
    }
    @objc private func removePicture() {
        guard turnPending == nil else { return }
        session.removeSelectedImage()
        if session.chosenWhileReading { Task { try? await session.setMode(.reading) } }
    }
    /// The grips follow the selected picture wherever the page is scaled or scrolled.
    private func showHandles() {
        let id=session.mode == .selecting && !session.navigationLocked && !coverPresented ? session.selectedElementID : nil
        let image=id.flatMap { imageViews[$0] },text=id.flatMap { textViews[$0] }
        // While a turn is baked only the grips of that picture take a finger; their pull waits for the bake.
        handles.isUserInteractionEnabled=turnPending == nil || id == turnPending
        // A block reaches down to the foot of its region; the outline shows the lines it has written on.
        handles.picture=image.map { page.convert($0.frame,to:handles) } ?? text.map { page.convert(CGRect(x:$0.frame.minX,y:$0.frame.minY,width:$0.frame.width,height:$0.ownedHeight),to:handles) }
        // The grips stand on the corners of the picture itself. Those of its box are the same until it is tilted, has a shadow or a turn shows as a transform.
        handles.quad=image.flatMap { image in (image as? PictureView)?.tilt == nil && image.transform.isIdentity ? nil : Self.corners(of:image).map { image.convert($0,to:handles) } }
        handles.block=image == nil && text != nil
        // A board, a text block and a lost picture do not turn. A board opens from the bar, where a finger looks for it once it is chosen.
        let board=session.activeContent.images.first(where: { $0.id == id }).map { session.boardAssets.contains($0.assetHash) }
        handles.turnable=image?.image != nil && board == false
        // Beside it the German Alternativtext made the bar wider than the outer Duo display; a board's text stays in the page menu.
        pictureBar.arrangedSubviews.forEach { if $0.accessibilityIdentifier == "editor.picture.openBoard" { $0.isHidden=board != true } else if $0.accessibilityIdentifier == "editor.picture.altText" { $0.isHidden=board == true } }
        for case let button as UIButton in pictureBar.arrangedSubviews where ["editor.picture.rotate","editor.picture.format"].contains(button.accessibilityIdentifier) { button.isHidden = !handles.turnable;button.isEnabled=turnPending == nil }
        // What the page menu offers for the picture, beside it, above the grips or below them where the display ends.
        // It waits until the finger lets go: placed again on every move it flipped from above the picture to below it.
        guard image.map(Self.handled) == false,resizing == nil,scaling == nil,turning == nil,let picture=handles.picture else { pictureBar.isHidden=true;return }
        // Titles where they fit, else symbols with the titles kept for VoiceOver: in German the titles outgrew the outer Duo display and the bar ran off its left edge.
        let room=view.bounds.inset(by:view.safeAreaInsets).insetBy(dx:8,dy:0)
        var size=CGSize.zero
        for titles in [true,false] {
            for case let button as UIButton in pictureBar.arrangedSubviews where (button.configuration?.title != nil) != titles {
                let label=barLabels[button.accessibilityIdentifier ?? ""];button.configuration?.title=titles ? label?.title : nil;button.configuration?.image=titles ? nil : label.flatMap { UIImage(systemName:$0.symbol) }
            }
            size=pictureBar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            if size.width<=room.width { break }
        }
        let height=max(44,size.height)
        // Clear of the turning grip wherever it stands: 62 from the box when it is 40 away, more above a tilted picture.
        let grip=handles.turnGrip?.y,above=picture.minY-max(36,grip.map { picture.minY-$0+22 } ?? 0)-8-height,below=picture.maxY+max(36,grip.map { $0-picture.maxY+22 } ?? 0)+8
        pictureBar.frame=CGRect(x:max(room.minX,min(picture.midX-size.width/2,room.maxX-size.width)),y:min(max(above>=view.safeAreaInsets.top ? above : below,0),view.bounds.height-height),width:size.width,height:height)
        pictureBar.isHidden=false
    }
    /// Whether a finger works the view right now: a drag, a pinch or a held finger.
    private static func handled(_ view: UIView) -> Bool { view.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed } == true }
    @objc private func resizeImage(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began,let down=Self.down(of:gesture.location(in:handles),among:gripDowns.map { ($0.key.location(in:handles),$0.value) }) { gripDown=down }
        if turnByGrip(gesture) { return }
        if gesture.state == .began {
            guard let id=session.selectedElementID,let element=imageViews[id] ?? textViews[id],let corner=handles.corner(at:gripDown) else { gesture.isEnabled=false;gesture.isEnabled=true;return }
            let points=handles.quad
            func shares(_ box: CGRect?) -> [CGPoint]? { box.flatMap { box in points?.map { CGPoint(x:($0.x-box.minX)/box.width,y:($0.y-box.minY)/box.height) } } }
            // A turn stores the box around the picture itself. While a transform shows the turn the view's box is wider, so the pull made again counts in the box of the corners.
            let tight=element.transform.isIdentity ? nil : points.map { p in let xs=p.map(\.x),ys=p.map(\.y);return CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!) }
            // A picture an earlier build tilted names no size, so under a free turn the corners shown are those of its old box: the pull is made again from a corner of the stored box.
            let sizeless=(element as? PictureView)?.tilt == nil && abs(element.transform.a*element.transform.b)>0.0001 && session.activeContent.images.first(where: { $0.id == id }).map { (resources.angles[$0.assetHash] ?? 0)%90_000 != 0 } == true
            resizing=(id,element.frame,corner,shares(handles.picture),sizeless ? nil : shares(tight ?? handles.picture))
        }
        // A grip of a block changes its width only; its height follows its text.
        if let resizing,let text=textViews[resizing.id],let block=session.activeContent.textBlocks.first(where: { $0.id == resizing.id }) {
            let frame=Self.resizedBlockFrame(resizing.frame,corner:resizing.corner,by:gripPull(gesture).x,within:bounds(of:block))
            text.frame=frame;text.textContainer.size.width=frame.width;showHandles()
            guard gesture.state == .ended || gesture.state == .cancelled else { return }
            self.resizing=nil
            if gesture.state == .cancelled || !placeBlock(resizing.id,at:frame.origin,width:frame.width,resizing:true) { text.frame=resizing.frame;text.textContainer.size.width=resizing.frame.width;showHandles() }
            return
        }
        guard let resizing,let image=imageViews[resizing.id] else { if gesture.state == .ended || gesture.state == .cancelled { self.resizing=nil;showHandles();settleTurn() };return }
        let translation=gripPull(gesture)
        Self.place(image,Self.resizedImageFrame(resizing.frame,corner:resizing.corner,by:translation,quad:resizing.quad));showHandles()
        if gesture.state == .cancelled { self.resizing=nil;Self.place(image,resizing.frame);showHandles();settleTurn() }
        if gesture.state == .ended {
            self.resizing=nil
            // The box a turn is stored with can differ a little from the one shown, so the pull is made again on it.
            if resizing.id == turnPending { let earlier=turnFollow;turnFollow={ Self.resizedImageFrame(earlier?($0) ?? $0,corner:resizing.corner,by:translation,quad:resizing.follow) } } else { storeImageFrame(resizing.id,image.frame) }
            showHandles();settleTurn()
        }
    }
    /// Gives a picture the box `rect`. While its turn is baked it stands turned by a transform, under which a frame is undefined, so the turn is scaled and moved instead.
    private static func place(_ image: UIView,_ rect: CGRect) {
        guard !image.transform.isIdentity else { image.frame=rect;return }
        let angle=atan2(image.transform.b,image.transform.a),scale=rect.width/image.bounds.applying(CGAffineTransform(rotationAngle:angle)).width
        image.transform=CGAffineTransform(rotationAngle:angle).scaledBy(x:scale,y:scale);image.center=CGPoint(x:rect.midX,y:rect.midY)
    }
    /// The corners of the picture a view shows, in its bounds and numbered as the grips. Those of a tilted one lie on the sides of its box, those of one with a shadow inside the shadow's room.
    private static func corners(of image: UIView) -> [CGPoint] {
        let box=image.bounds
        guard let tilt=(image as? PictureView)?.tilt,tilt.at>0 else { return [CGPoint(x:box.minX,y:box.minY),CGPoint(x:box.maxX,y:box.minY),CGPoint(x:box.minX,y:box.maxY),CGPoint(x:box.maxX,y:box.maxY)] }
        return PictureRotation.corners(in:box,size:tilt.size,angle:tilt.angle,pad:tilt.pad*box.width/tilt.at)
    }
    /// The frame of a picture whose corner (0 top left, 1 top right, 2 bottom left, 3 bottom right) is pulled by `translation` page units.
    /// The opposite corner stays, the picture keeps its aspect, its sides stay at least 20 long and it stays on the page, or grows no further past it.
    /// `quad` gives the corners of a tilted picture as shares of its frame, numbered the same way: the frame then grows and shrinks around the one opposite.
    static func resizedImageFrame(_ frame: CGRect,corner: Int,by translation: CGPoint,quad: [CGPoint]?=nil) -> CGRect {
        guard frame.width>0,frame.height>0 else { return frame }
        let quad=quad ?? [.zero,CGPoint(x:1,y:0),CGPoint(x:0,y:1),CGPoint(x:1,y:1)],to=quad[3-corner],from=quad[corner]
        let anchor=CGPoint(x:frame.minX+to.x*frame.width,y:frame.minY+to.y*frame.height),diagonal=CGPoint(x:(from.x-to.x)*frame.width,y:(from.y-to.y)*frame.height)
        // The pull counts along the diagonal, so a sideways slip of the finger neither grows nor shrinks the picture.
        let along=((diagonal.x+translation.x)*diagonal.x+(diagonal.y+translation.y)*diagonal.y)/(diagonal.x*diagonal.x+diagonal.y*diagonal.y)
        // Each side of the frame the anchor does not lie on moves away from it and stops at the page. A corner worked out by sine and cosine lies a hair off its side.
        let room=[(to.x*frame.width,anchor.x),((1-to.x)*frame.width,720-anchor.x),(to.y*frame.height,anchor.y),((1-to.y)*frame.height,1000-anchor.y)].filter { $0.0>0.001 }.map { $0.1/$0.0 }.min() ?? 1
        // A frame that already sticks out past the page, as the box of a turn still being baked does, is not shrunk for it: the pull made again on the stored box keeps that on the page.
        let wanted=max(20/min(frame.width,frame.height),along),scale=max(min(room,wanted),min(1,wanted))
        return CGRect(x:anchor.x-to.x*frame.width*scale,y:anchor.y-to.y*frame.height*scale,width:frame.width*scale,height:frame.height*scale)
    }
    /// Where the finger was when it was held on a picture or a block long enough to take it, in the view that does not scroll.
    private var moveStart=CGPoint.zero
    /// Moves a picture by a drag, or by the finger that was held to choose it.
    @objc private func moveImage(_ gesture: UIGestureRecognizer) {
        // A pinch on a picture ended this drag. Its picture is where the pinch puts it, any other goes back, and the choice stays with the pinched one.
        guard scaling == nil else { if gesture.state == .cancelled { refresh() };return }
        guard let image=gesture.view,let id=imageViews.first(where: { $0.value === image })?.key,let item=session.activeContent.images.first(where: { $0.id == id }) else { return }
        // The way the finger went before the drag was recognised is left out. On a page drawn small the picture leapt by it at the start, and a small nudge was impossible.
        if gesture.state == .began { moveStart=gesture.location(in:view);(gesture as? UIPanGestureRecognizer)?.setTranslation(.zero,in:view) }
        // A finger held while reading moves the picture once Select mode has taken it; the change can be refused.
        guard session.mode == .selecting else { return }
        session.selectedElementID=id
        // While a picture is baked no other can be stored at a new place, so none follows the finger.
        guard turnPending == nil else { if gesture.state == .ended || gesture.state == .cancelled { refresh() };return }
        let stored=CGRect(x:item.frame.x,y:item.frame.y,width:item.frame.width,height:item.frame.height),move=pageTranslation(gesture)
        image.frame=Self.movedImageFrame(stored,by:move)
        // A finger that only rested to choose the picture puts it back: a rounded frame or a nudge would cost a save and an empty step of undo.
        if gesture.state == .ended,gesture is UILongPressGestureRecognizer,hypot(move.x,move.y)*page.transform.a<10 { image.frame=stored }
        else if gesture.state == .ended { storeImageFrame(id,image.frame) } else if gesture.state == .cancelled { refresh() }
        showHandles()
    }
    /// Where a picture lies that a drag took `translation` page units from `frame`, its place when the drag began, kept on the page.
    /// The whole way is clamped once: a finger that went past the edge and comes back finds the picture under it again.
    static func movedImageFrame(_ frame: CGRect,by translation: CGPoint) -> CGRect {
        CGRect(x:min(max(0,frame.minX+translation.x),720-frame.width),y:min(max(0,frame.minY+translation.y),1000-frame.height),width:frame.width,height:frame.height)
    }
    private let pagePinch=UIPinchGestureRecognizer()
    private var pinchStart: CGFloat?
    // The canvas and the scroll view have recognizers of their own for two fingers. The pinch must not wait for them or lose to them, or zooming out fails where the fingers start far apart.
    // The tap that selects a block leaves the text view its own taps.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { gestureRecognizer === pagePinch || gestureRecognizer === turnPan || gestureRecognizer.name == Self.blockSelect }
    // Where the leaf itself follows the finger, the drag turns nothing a second time.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldRequireFailureOf other: UIGestureRecognizer) -> Bool { gestureRecognizer === turnPan && other.name == LeafPagerController.grabName }
    // The pinch sits on the whole view; the bars and the strip at the edge keep their fingers, as when it sat on the scroll view, and a button there is not cancelled.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer.view === handles { gripDowns=gripDowns.filter { $0.key.phase != .ended && $0.key.phase != .cancelled };gripDowns[touch]=touch.location(in:handles) }
        return gestureRecognizer !== pagePinch || ![commandBar,pictureBar,edgeGrip].contains { touch.view?.isDescendant(of:$0) == true }
    }
    /// Where the finger came down on a grip. A pan begins some 10 points along the pull, and later still where touches arrive late: a quick pull into the picture began off its grip.
    private var gripDown=CGPoint.zero
    /// Where each finger on the grips came down. A second one may rest there and the first lift before the pull begins with it.
    private var gripDowns=[UITouch:CGPoint]()
    /// Where the finger now at `finger` came down, of the fingers on the grips: the one standing nearest to it.
    static func down(of finger: CGPoint,among fingers: [(at: CGPoint,down: CGPoint)]) -> CGPoint? { fingers.min { hypot($0.at.x-finger.x,$0.at.y-finger.y)<hypot($1.at.x-finger.x,$1.at.y-finger.y) }?.down }
    /// The pull on a grip in page units, from where the finger came down. The grip stays under the finger, and no part of a quick pull is lost before the pan begins.
    private func gripPull(_ gesture: UIGestureRecognizer) -> CGPoint {
        let finger=gesture.numberOfTouches>0 ? gesture.location(ofTouch:0,in:handles) : gesture.location(in:handles),scale=max(page.transform.a,0.001)
        return CGPoint(x:(finger.x-gripDown.x)/scale,y:(finger.y-gripDown.y)/scale)
    }
    // A sideways drag anywhere on the page turns it, as the arrows do. It is offered where one finger has nothing else to do on the page, with the whole page in view.
    private let turnPan=UIPanGestureRecognizer()
    var turnPage: ((Int)->Void)?
    /// The page a drag asks for: 1 for the next, -1 for the previous, nil where the drag was short or not sideways.
    static func turnStep(for translation: CGPoint) -> Int? {
        guard abs(translation.x)>=48,abs(translation.x)>abs(translation.y)*1.5 else { return nil }
        return translation.x<0 ? 1 : -1
    }
    /// Whether a finger draws on the canvas. The default policy follows the system's "Only Draw with Apple Pencil" while the palette shows, as it does in drawing mode,
    /// and that stays off where no Pencil is paired, as on the Duo and in the simulator.
    static func fingerDraws(mode: EditorSession.Mode,pencilOnly: Bool=UIPencilInteraction.prefersPencilOnlyDrawing) -> Bool { mode == .drawing && !pencilOnly }
    /// Whether one finger on the page is free to turn it. In drawing mode it is while the finger draws nothing and no stroke runs.
    static func fingerMayTurn(mode: EditorSession.Mode,strokeActive: Bool,pencilOnly: Bool=UIPencilInteraction.prefersPencilOnlyDrawing) -> Bool {
        switch mode {
        case .reading,.typing: true
        case .drawing: !fingerDraws(mode:mode,pencilOnly:pencilOnly) && !strokeActive
        case .selecting: false
        }
    }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let free=session.mode == .selecting && !session.navigationLocked && !coverPresented
        if gestureRecognizer.name == Self.blockSelect { return free }
        // A drag moves only the block already chosen, so a swipe never moves a block nobody chose; a held finger takes any block.
        if gestureRecognizer.name == Self.blockMove,let text=gestureRecognizer.view as? TextBlockView { return free && !session.chosenWhileReading && (gestureRecognizer is UILongPressGestureRecognizer || text.blockID == session.selectedElementID) }
        // A finger on a grip or a pull under way zooms no page; it is part of a pinch only where the pinch scales the picture.
        if gestureRecognizer === pagePinch { let pinched=pinched();return pinched.id != nil || resizing == nil && turning == nil && !pinched.grip }
        guard gestureRecognizer === turnPan else { return true }
        let velocity=turnPan.velocity(in:scroll),touch=turnPan.location(in:page)
        return Self.fingerMayTurn(mode:session.mode,strokeActive:session.strokeActive) && session.zoom == 1 && !session.navigationLocked && !session.busy
            && abs(velocity.x)>abs(velocity.y)
            && BookPresentation.restsCentred(scale:max(page.transform.a,0.001),viewport:scroll.bounds.size)
            // A drag in the text being written belongs to its caret and selection. A new block reaches to the foot of the writing region, so its frame would shut the page.
            && !textViews.values.contains { $0.isFirstResponder && CGRect(x:$0.frame.minX,y:$0.frame.minY,width:$0.frame.width,height:$0.usedHeight).insetBy(dx:-24,dy:-24).contains(touch) }
    }
    @objc private func turnByDrag(_ gesture: UIPanGestureRecognizer) {
        // A stroke that starts under the finger after all keeps the drag for the ink.
        if session.strokeActive { gesture.isEnabled=false;gesture.isEnabled=true;return }
        guard gesture.state == .ended,session.zoom == 1,let step=Self.turnStep(for:gesture.translation(in:scroll)) else { return }
        turnPage?(step)
    }
    @objc private func turnFromEdge(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended,let step=Self.turnStep(for:gesture.translation(in:view)) else { return }
        turnPage?(step)
    }
    @objc private func zoomPage(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            let point=gesture.location(in:page)
            // Two fingers zoom; the drag of the first one no longer turns the page.
            turnPan.isEnabled=false;turnPan.isEnabled=true
            // Two fingers on a picture that takes a finger scale it, also where one came down on a grip. The picture saw only the other one then and moved by it.
            if let id=pinched().id,let item=session.activeContent.images.first(where: { $0.id == id }),let image=imageViews[id] {
                let stored=CGRect(x:item.frame.x,y:item.frame.y,width:item.frame.width,height:item.frame.height)
                scaling=(id,Self.pinchStartFrame(stored:stored,shown:image.frame,dragged:Self.handled(image),pulled:resizing != nil || turning != nil));session.selectedElementID=id;pinchStart=nil
                // Every drag lets go, of any picture or grip: it would move a picture under the pinch. A held finger stays off until the mode turns it on again.
                for drag in Self.drags(on:imageViews.values.map { $0 as UIView }+[handles]) { drag.isEnabled=false;drag.isEnabled=drag is UIPanGestureRecognizer }
                return
            }
            let onPicture=session.mode == .selecting && imageViews.values.contains { $0.frame.contains(point) }
            // A pinch that scales no picture ends every picture drag, wherever its midpoint falls: the picture goes back unstored. The midpoint only decides whether the page zooms.
            if session.mode == .selecting { for drag in Self.drags(on:imageViews.values.map { $0 as UIView }) { drag.isEnabled=false;drag.isEnabled=drag is UIPanGestureRecognizer } }
            pinchStart=session.navigationLocked || session.strokeActive || onPicture ? nil : session.zoom
        case .changed:
            if let scaling,let image=imageViews[scaling.id] { Self.place(image,Self.pinchedImageFrame(scaling.frame,scale:gesture.scale));showHandles();return }
            guard let pinchStart else { return }
            let touch=gesture.location(in:scroll)
            setZoom(pinchStart*gesture.scale,around:CGPoint(x:touch.x-scroll.contentOffset.x,y:touch.y-scroll.contentOffset.y))
        case .ended,.cancelled,.failed:
            if let scaling { self.scaling=nil;if gesture.state == .ended,let image=imageViews[scaling.id] { storeImageFrame(scaling.id,image.frame) } else { refresh() };showHandles();return }
            // Almost back at the whole page means the whole page.
            if pinchStart != nil,session.zoom<1.08 { setZoom(1,around:CGPoint(x:scroll.bounds.width/2,y:scroll.bounds.height/2)) }
            pinchStart=nil
        default: break
        }
    }
    /// Zooms the page between its full view and three times that. The point of the page under `anchor`, a point of the visible leaf, stays under it.
    func setZoom(_ zoom: CGFloat,around anchor: CGPoint) {
        let old=max(page.transform.a,0.001)
        let canonical=CGPoint(x:(scroll.contentOffset.x+anchor.x)/old,y:(scroll.contentOffset.y+anchor.y)/old)
        session.zoom=min(3,max(1,zoom))
        view.setNeedsLayout();view.layoutIfNeeded()
        let scale=page.transform.a
        scroll.contentOffset=CGPoint(x:min(max(0,canonical.x*scale-anchor.x),max(0,scroll.contentSize.width-scroll.bounds.width)),y:min(max(0,canonical.y*scale-anchor.y),max(0,scroll.contentSize.height-scroll.bounds.height)))
    }
    /// What the fingers of the page's pinch lie on: the picture they scale, and whether one rests on a grip.
    private func pinched() -> (id: UUID?,grip: Bool) {
        let fingers=(0..<pagePinch.numberOfTouches).map { pagePinch.location(ofTouch:$0,in:page) }
        func grip(_ point: CGPoint) -> Bool { let point=page.convert(point,to:handles);return handles.corner(at:point) != nil || handles.turns(at:point) }
        func block(_ point: CGPoint) -> Bool { page.hitTest(point,with:nil).map { sequence(first:$0,next:\.superview).contains { $0 is TextBlockView } } ?? false }
        let pictures=session.activeContent.images.compactMap { item -> (id: UUID,frame: CGRect,zIndex: Int)? in imageViews[item.id].flatMap { $0.isUserInteractionEnabled ? (item.id,$0.frame,item.zIndex) : nil } }
        let id=session.mode == .selecting && !session.navigationLocked && turnPending == nil ? Self.pinchedPicture(fingers,among:pictures,chosen:session.selectedElementID,grip:grip,block:block) : nil
        return (id,fingers.contains(where:grip))
    }
    /// The picture two fingers pinch: one of `pictures` that has both under it, the chosen one first, else the one on top.
    /// A finger on a grip of the chosen picture lies on it, though most of a grip lies outside; one on a block over a picture lies on none.
    static func pinchedPicture(_ fingers: [CGPoint],among pictures: [(id: UUID,frame: CGRect,zIndex: Int)],chosen: UUID?,grip: (CGPoint)->Bool={ _ in false },block: (CGPoint)->Bool={ _ in false }) -> UUID? {
        guard fingers.count == 2 else { return nil }
        return pictures.filter { picture in fingers.allSatisfy { grip($0) ? picture.id == chosen : !block($0) && picture.frame.contains($0) } }.max { ($0.id == chosen ? 1 : 0,$0.zIndex)<($1.id == chosen ? 1 : 0,$1.zIndex) }?.id
    }
    /// The frame a pinch scales a picture from: where its own drag shows it, else where it is stored, which a cancelled pull on a grip puts it back to.
    static func pinchStartFrame(stored: CGRect,shown: CGRect,dragged: Bool,pulled: Bool) -> CGRect { dragged && !pulled ? shown : stored }
    /// The drags and held fingers on `views` that a pinch on a picture ends.
    static func drags(on views: [UIView]) -> [UIGestureRecognizer] { views.flatMap { $0.gestureRecognizers ?? [] }.filter { $0 is UIPanGestureRecognizer || $0 is UILongPressGestureRecognizer } }
    /// The frame of a picture that a pinch scales by `scale` from `frame`: its top left stays, its sides stay at least 20 long and it stays on the page.
    static func pinchedImageFrame(_ frame: CGRect,scale: CGFloat) -> CGRect {
        guard frame.width>0,frame.height>0 else { return frame }
        let scale=min((720-frame.minX)/frame.width,(1000-frame.minY)/frame.height,max(20/min(frame.width,frame.height),scale))
        return CGRect(x:frame.minX,y:frame.minY,width:frame.width*scale,height:frame.height*scale)
    }
    private func adjustImage(_ id: UUID,dx: CGFloat,dy: CGFloat,scale: CGFloat) -> Bool {
        guard session.mode == .selecting,turnPending == nil,let image=imageViews[id] else { return false }
        var rect=image.frame
        let factor=min(scale,min(720/rect.width,1000/rect.height))
        guard rect.width*factor>=20,rect.height*factor>=20 else { return false }
        rect.size=CGSize(width:rect.width*factor,height:rect.height*factor)
        rect.origin.x=min(max(0,rect.minX+dx),720-rect.width);rect.origin.y=min(max(0,rect.minY+dy),1000-rect.height)
        image.frame=rect;session.selectedElementID=id;storeImageFrame(id,rect);showHandles();return true
    }
    /// A frame from a view comes back a hair off the page at its edges, and a page refuses to be saved with such a frame. Eighths of a unit are exact in binary.
    static func storableImageFrame(_ rect: CGRect) -> CGRect {
        let width=min((rect.width*8).rounded()/8,720),height=min((rect.height*8).rounded()/8,1000)
        return CGRect(x:min(max(0,(rect.minX*8).rounded()/8),720-width),y:min(max(0,(rect.minY*8).rounded()/8),1000-height),width:width,height:height)
    }
    private func storeImageFrame(_ id: UUID,_ rect: CGRect) {
        guard turnPending == nil else { refresh();return }
        var content=session.activeContent;guard let index=content.images.firstIndex(where: { $0.id == id }) else { return }
        let frame=Self.storableImageFrame(rect),stored=PageRect(x:frame.minX,y:frame.minY,width:frame.width,height:frame.height)
        // A frame that did not change leaves the page as it was, without a save or a step of undo.
        guard content.images[index].frame != stored else { return }
        // A styled picture is baked anew once a pull leaves the band around the width its look was drawn for. Within it the frame alone changes, as for a plain picture, and no file is written.
        if stored.width != content.images[index].frame.width,let style=resources.styles[content.images[index].assetHash],!PictureRotation.keepsLook(style,at:stored.width) { bakePicture(id) { [session] in try await session.resizeImage(id,to:stored) };return }
        content.images[index].frame=stored;session.setDraft(content,pageID:session.activePageID)
    }
}
@MainActor private final class PaperView: UIView {
    var content=PageContent() { didSet { if content.template != oldValue.template || content.style != oldValue.style { reportedError=false } } }
    var reportError: ((Error)->Void)?
    var reportViewportOffset: ((CGPoint)->Void)?
    var dark=false
    private var reportedError=false
    override func draw(_ rect: CGRect) {
        guard let context=UIGraphicsGetCurrentContext() else { return }
        do { try PageRenderer.drawPaper(content,in:context,dark:dark) }
        catch { if !reportedError { reportedError=true;reportError?(error) } }
    }
}

@MainActor private final class EdgeGrip: UIView {
    // The Pencil draws on through the strip.
    override func point(inside point: CGPoint,with event: UIEvent?) -> Bool { super.point(inside:point,with:event) && event?.allTouches?.contains { $0.type == .pencil } != true }
}
/// Grips of the selected picture or block, in screen points so a finger finds them at any scale of the page. Only the grips take a touch.
/// A tilted picture, and one inside the room of its shadow, has them on its own corners, which `quad` gives; otherwise they stand on the corners of `picture`.
@MainActor final class ImageHandles: UIView {
    var picture: CGRect? { didSet { if picture != oldValue { setNeedsDisplay() } } }
    /// The corners of the picture itself, numbered as `grips`, where they are not those of `picture`: tilted, inside a shadow, or turned by a transform while a turn is shown.
    var quad: [CGPoint]? { didSet { if quad != oldValue { setNeedsDisplay() } } }
    /// Whether the top edge of the picture runs askew: one corner then lies somewhere on the top side of its box, under the turning grip.
    private var tilted: Bool { quad.map { abs($0[0].x-$0[1].x)>0.5 && abs($0[0].y-$0[1].y)>0.5 } ?? false }
    var turnable=false { didSet { if turnable != oldValue { setNeedsDisplay() } } }
    /// A block changes only its width, so it has a grip in the middle of its left and right edges instead of four corners.
    var block=false { didSet { if block != oldValue { setNeedsDisplay() } } }
    /// The turning grip above the middle of the top edge. Where above lies outside the view it goes below the picture, so a small picture at the top keeps a middle that moves it,
    /// and inside only a picture so tall that the grip and the bar under it find no room below either.
    var turnGrip: CGPoint? {
        guard turnable,let picture else { return nil }
        // A grip on a corner on the top side reaches 36 above the box. 60 above it the two targets never meet.
        let up: CGFloat=tilted ? 60 : 40
        let y=picture.minY-up-22>=safeAreaInsets.top ? picture.minY-up : picture.maxY+up+74<=bounds.height-safeAreaInsets.bottom ? picture.maxY+up : picture.minY+40
        return CGPoint(x:min(max(22,picture.midX),bounds.width-22),y:y)
    }
    func turns(at point: CGPoint) -> Bool { turnGrip.map { abs($0.x-point.x)<=22 && abs($0.y-point.y)<=22 } ?? false }
    override init(frame: CGRect) { super.init(frame:frame);isOpaque=false;backgroundColor = .clear;contentMode = .redraw;accessibilityElementsHidden=true }
    required init?(coder: NSCoder) { nil }
    private static func corners(of rect: CGRect) -> [CGPoint] { [CGPoint(x:rect.minX,y:rect.minY),CGPoint(x:rect.maxX,y:rect.minY),CGPoint(x:rect.minX,y:rect.maxY),CGPoint(x:rect.maxX,y:rect.maxY)] }
    /// The grips drawn and taken, numbered for `resizeImage` (corners 0 to 3 as those of `quad`, or of `picture` where there is no quad: top left, top right, bottom left, bottom right of the picture the pixels show; a block's left edge 0 and right edge 1), with their point and the centre of their 44 points:
    /// mostly outside, moved in at the display edge, where the outer Duo display cuts the page margin. One far outside, on a zoomed page, would lie unseen and has none.
    /// The centre stands out from the picture along both of its edges at the corner, 14 at most on each axis: the target then reaches 36 beyond the side and 8 past the dot, as on an upright picture.
    var grips: [(index: Int,point: CGPoint,centre: CGPoint)] {
        guard let picture else { return [] }
        let seen=bounds.insetBy(dx:-44,dy:-44),points=block ? [CGPoint(x:picture.minX,y:picture.midY),CGPoint(x:picture.maxX,y:picture.midY)] : quad ?? Self.corners(of:picture)
        func out(_ i: Int) -> CGPoint {
            guard !block else { return CGPoint(x:i == 1 ? 14 : -14,y:0) }
            let a=points[i],b=points[i^1],c=points[i^2],u=max(hypot(a.x-b.x,a.y-b.y),0.001),v=max(hypot(a.x-c.x,a.y-c.y),0.001)
            return CGPoint(x:min(max(-14,14*((a.x-b.x)/u+(a.x-c.x)/v)),14),y:min(max(-14,14*((a.y-b.y)/u+(a.y-c.y)/v)),14))
        }
        return points.enumerated().filter { seen.contains($0.element) }.map { index,point in
            let step=out(index);return (index,point,CGPoint(x:min(max(22,point.x+step.x),bounds.width-22),y:min(max(22,point.y+step.y),bounds.height-22)))
        }
    }
    /// Inside the picture a grip reaches no further than a quarter of each side from its dot, so a small picture keeps a middle that moves it, at the display edge too. A block keeps its middle the same way across its width.
    /// Counted from the corner, a narrow picture reaching past the display edge refused the finger on its dot. For a tilted picture the quarter is one of its box, on whose sides its corners lie.
    func corner(at point: CGPoint) -> Int? {
        guard let picture else { return nil }
        return grips.filter { grip in
            let dot=CGPoint(x:min(max(9,grip.point.x),bounds.width-9),y:min(max(9,grip.point.y),bounds.height-9))
            return abs(grip.centre.x-point.x)<=22 && abs(grip.centre.y-point.y)<=22 && (!picture.contains(point) || abs(dot.x-point.x)<=picture.width/4 && (block || abs(dot.y-point.y)<=picture.height/4))
        }.min { hypot($0.centre.x-point.x,$0.centre.y-point.y)<hypot($1.centre.x-point.x,$1.centre.y-point.y) }?.index
    }
    override func point(inside point: CGPoint,with event: UIEvent?) -> Bool { corner(at:point) != nil || turns(at:point) }
    override func draw(_ rect: CGRect) {
        guard let picture else { return }
        tintColor.setStroke();UIColor.white.setFill()
        let outline=quad.map { q -> UIBezierPath in let path=UIBezierPath();path.move(to:q[0]);for i in [1,3,2] { path.addLine(to:q[i]) };path.close();return path } ?? UIBezierPath(rect:picture.insetBy(dx:-1,dy:-1))
        outline.lineWidth=2;outline.stroke()
        // A grip that moved in from beyond the display edge shows where the finger takes it. A block's dot stands beside its edge, off the first letter.
        for grip in grips { let x=min(max(9,grip.point.x+(block ? grip.index == 1 ? 8 : -8 : 0)),bounds.width-9),y=min(max(9,grip.point.y),bounds.height-9),dot=UIBezierPath(ovalIn:CGRect(x:x-8,y:y-8,width:16,height:16));dot.lineWidth=2;dot.fill();dot.stroke() }
        if let grip=turnGrip {
            let dot=UIBezierPath(ovalIn:CGRect(x:grip.x-14,y:grip.y-14,width:28,height:28));dot.lineWidth=2;dot.fill();dot.stroke()
            if let arrow=UIImage(systemName:"arrow.clockwise",withConfiguration:UIImage.SymbolConfiguration(pointSize:14,weight:.semibold))?.withTintColor(tintColor,renderingMode:.alwaysOriginal) { arrow.draw(at:CGPoint(x:grip.x-arrow.size.width/2,y:grip.y-arrow.size.height/2)) }
        }
    }
}
@MainActor private final class SessionCanvas: PKCanvasView {
    override var undoManager: UndoManager? { nil }
    // A menu of the rail hides the system palette for a moment, and the system then offers the focused canvas a keyboard. The canvas never types.
    private let noKeyboard=UIView()
    override var inputView: UIView? { get { noKeyboard } set {} }
}

/// A picture on the live page. It has a name of its own so the leaf can tell it from the picture that stands for the page beside the one being read.
final class PictureView: UIImageView {
    /// What the pixels shown hold of a picture whose grips stand on the picture itself: its angle, the size of its original, the room of its shadow and the frame width that room was drawn for.
    var tilt: (angle: Int,size: CGSize,pad: Double,at: Double)?
}
