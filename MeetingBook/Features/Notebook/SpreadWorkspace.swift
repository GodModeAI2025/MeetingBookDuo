import SwiftUI
import MeetingBookCore

struct SpreadWorkspace: View {
    @Bindable var session: EditorSession
    let notes: [Note]
    var navigationPending=false
    var indexIsPresented=false
    var indexPaper: AnyView? = nil
    var onIndex: (() -> Void)? = nil
    var bookmarkButton: AnyView? = nil
    var workspaceCommands: AnyView? = nil
    var libraryCommands: AnyView? = nil
    let onSelect: (UUID) -> Void
    let onAdd: () -> Void
    var body: some View {
        let pair=NotebookSearch.spreadIDs(active:session.activePageID,notes:notes)
        let numbers=LibraryRules.displayNumbers(notes:notes)
        // The first page of the book has no page beside it. On a spread the index stands there, not a blank leaf.
        let indexBeside=pair.left == nil && pair.right == session.activePageID && indexPaper != nil
        PageEditor(session:session,navigationPending:navigationPending,indexIsPresented:indexIsPresented,indexPaper:indexPaper,onIndex:onIndex,bookmarkButton:bookmarkButton,workspaceCommands:workspaceCommands,libraryCommands:libraryCommands,navigationIDs:LibraryRules.orderedNotes(notes).flatMap(\.pageIDs),onNavigate:onSelect,
                   leadingPageNumber:pair.left.flatMap{numbers[$0]},trailingPageNumber:pair.right.flatMap{numbers[$0]},
                   leadingPaper:pair.right == session.activePageID ? (indexBeside ? indexPaper : paper(pair.left,blank:true)) : nil,leadingIsIndex:indexBeside,
                   trailingPaper:pair.left == session.activePageID ? paper(pair.right) : nil)

    }
    private func paper(_ id: UUID?,blank: Bool=false) -> AnyView {
        if id == nil && blank {return AnyView(BookPlaceholder(paper:PageRenderer.paper(of:session.activeContent),add:false,enlarged:session.enlarged).accessibilityHidden(true))}
        if let id { return AnyView(FrozenPage(store:session.store,pageID:id,content:session.drafts[id]?.content,enlarged:session.enlarged,opensBoards:session.mode == .reading,onSelect:onSelect)) }
        return AnyView(Button(action:onAdd) {BookPlaceholder(paper:PageRenderer.paper(of:session.activeContent),add:true,enlarged:session.enlarged)})
    }

}
struct BookPlaceholder: View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Environment(\.personalSymbols) private var personalSymbols
    let paper: String
    let add: Bool
    var enlarged=false
    @Environment(\.paperViewportOffset) private var offset
    var body: some View {
        GeometryReader { geometry in
            let scale=BookPresentation.pageScale(geometry.size,enlarged:enlarged)
            let origin=BookPresentation.viewportOffset(offset,scale:scale,viewport:geometry.size)
            ZStack(alignment:.topLeading) {
                paperAppearance.color
                ZStack(alignment:.trailing) {
                    Color(uiColor:PageRenderer.paperColor(paper,dark:paperAppearance.dark))
                    LinearGradient(colors:[.clear,.black.opacity(0.08)],startPoint:.leading,endPoint:.trailing).frame(width:24)
                    if add {Label { Text("Add page") } icon: { AppSymbol.addPage.image(in:personalSymbols) }.foregroundStyle(Color(uiColor:paperAppearance.dark ? .lightGray : .darkGray)).frame(maxWidth:.infinity,maxHeight:.infinity)}
                }.frame(width:720*scale,height:1000*scale)
                 .position(x:360*scale-origin.x,y:500*scale-origin.y)
            }.clipped()
        }
    }
}

/// Every page of the book as a small picture in book order, as a slide sorter shows slides. A tap opens the page, and so does its number typed below.
/// Pages move and go only within their own note: each note is a section, and a page dropped on another note flies back.
struct PageOverview: View {
    let store: NotebookStore
    let notes: [Note]
    let active: UUID?
    /// Opened from the page number: the reader came to name a page, so the number field has the focus.
    var asksNumber=false
    /// Pages with unsaved changes, as the editors hold them.
    let drafts: [UUID:PageContent]
    let onSelect: (UUID) -> Void
    /// Puts the first page where the second one stands.
    let onMove: (UUID,UUID) async throws -> Void
    let onRemove: (UUID) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dragging: UUID?
    @State private var targeted: UUID?
    @State private var removing: UUID?
    @State private var error: String?
    @State private var typed=""
    @State private var refused=false
    @FocusState private var numberFocused: Bool
    /// The page a typed number names, counted through the whole book as the page foot counts.
    static func page(_ typed: String,in ids: [UUID]) -> UUID? {
        // Digits of any script count, as a keyboard set to Arabic or Japanese types them. The range is checked before the subtraction: the smallest integer would overflow there.
        let latin=String(typed.trimmingCharacters(in:.whitespaces).map {$0.wholeNumberValue.map {Character("\($0)")} ?? $0})
        guard let number=Int(latin),number>0,number<=ids.count else {return nil}
        return ids[number-1]
    }
    var body: some View {
        let ordered=LibraryRules.orderedNotes(notes),numbers=LibraryRules.displayNumbers(notes:notes)
        let target=Self.page(typed,in:ordered.flatMap(\.pageIDs))
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:104),spacing:16)],spacing:16) {
                        ForEach(Array(ordered.enumerated()),id:\.element.id) { position,note in
                            Section {
                                ForEach(Array(note.pageIDs.enumerated()),id:\.element) { index,id in cell(id,number:numbers[id] ?? 0,index:index,in:note,target:target) }
                            } header: {
                                Text(note.title.isEmpty ? String(localized:"Untitled note") : note.title).font(.headline).frame(maxWidth:.infinity,alignment:.leading)
                                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("overview.note.\(position+1)")
                            }
                        }
                    }.padding(16)
                // The keyboard that comes up for the number covers the lower part, so the page being read then stands at the top.
                }.onAppear { if let active {proxy.scrollTo(active,anchor:asksNumber ? .top : .center)} }
                // The picture of the page shows before Go, so a wrong number is seen in time.
                .onChange(of:typed) {_,value in refused=false;if let id=Self.page(value,in:ordered.flatMap(\.pageIDs)) {proxy.scrollTo(id,anchor:.center)}}
                // Above the keyboard: the number pad of the phone has no return key, so Go stays in sight.
                .safeAreaInset(edge:.bottom) {
                    VStack(spacing:6) {
                        HStack(spacing:12) {
                            // On an iPad with a keyboard attached the number pad comes as a popover: it covers the pictures, and the first tap beside it only sends it away. The keyboard with digits has no such popover.
                            TextField("Page number",text:$typed).keyboardType(UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad).submitLabel(.go).textFieldStyle(.roundedBorder).frame(maxWidth:200)
                                .focused($numberFocused).onSubmit {go(target,count:numbers.count)}.accessibilityIdentifier("overview.number")
                            Button("Go to page") {go(target,count:numbers.count)}.buttonStyle(.borderedProminent).disabled(typed.isEmpty).accessibilityIdentifier("overview.go")
                        }
                        if refused {Text("This book has pages 1 to \(numbers.count).").font(.footnote).foregroundStyle(.red).accessibilityIdentifier("overview.refused")}
                        Text("Pages: \(numbers.count)").font(.footnote).foregroundStyle(.secondary).accessibilityIdentifier("overview.total")
                    }.padding(8).frame(maxWidth:.infinity).background(.bar)
                }
            }
            .task { if asksNumber {numberFocused=true} }
            .navigationTitle("Page overview").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Close") {dismiss()}.accessibilityIdentifier("overview.close") } }
            .alert("Notebook error",isPresented:Binding(get:{error != nil},set:{ if !$0 { error=nil } })) { Button("OK",role:.cancel) {} } message: { Text(error ?? "") }
        }
    }
    /// A number outside the book is refused where it was typed; the overview stays open to correct it.
    private func go(_ target: UUID?,count: Int) {
        guard let target else {refused=true;UIAccessibility.post(notification:.announcement,argument:String(localized:"This book has pages 1 to \(count)."));return}
        numberFocused=false;dismiss();if target != active {onSelect(target)}
    }
    private func cell(_ id: UUID,number: Int,index: Int,in note: Note,target: UUID?) -> some View {
        let highlighted=(targeted == id && dragging != id && dragging.map(note.pageIDs.contains) == true) || target == id
        return Button { dismiss();if id != active {onSelect(id)} } label: {
            VStack(spacing:4) {
                PageThumbnail(store:store,pageID:id,content:drafts[id])
                    .overlay { Rectangle().stroke(id == active || highlighted ? Color.accentColor : Color.secondary.opacity(0.4),lineWidth:id == active || highlighted ? 3 : 1) }
                Text(verbatim:"\(number)").font(.caption).monospacedDigit().fontWeight(id == active ? .bold : .regular)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).id(id)
            .accessibilityLabel(Text("Page \(number)")).accessibilityAddTraits(id == active ? .isSelected : [])
            .accessibilityIdentifier("overview.page.\(number)")
            .contextMenu { actions(id,index:index,in:note) }
            .accessibilityActions { actions(id,index:index,in:note) }
            // The payload is asked for when the drag begins; that is when the page being carried becomes known.
            .draggable({ dragging=id;return DraggedID(id:id) }())
            .dropDestination(for:DraggedID.self) { items,_ in
                guard let source=items.first?.id,source != id,note.pageIDs.contains(source) else { return false }
                change { try await onMove(source,id) };return true
            } isTargeted: { targeted = $0 ? id : targeted == id ? nil : targeted }
            .confirmationDialog("Remove page",isPresented:Binding(get:{removing == id},set:{ if !$0 { removing=nil } }),titleVisibility:.hidden) {
                Button("Remove page",role:.destructive) { change { try await onRemove(id) } }.accessibilityIdentifier("overview.confirmRemove")
                Button("Cancel",role:.cancel) {}
            }
    }
    @ViewBuilder private func actions(_ id: UUID,index: Int,in note: Note) -> some View {
        if index>0 {Button("Move before previous page") { change { try await onMove(id,note.pageIDs[index-1]) } }.accessibilityIdentifier("overview.moveBefore")}
        if index<note.pageIDs.count-1 {Button("Move after next page") { change { try await onMove(id,note.pageIDs[index+1]) } }.accessibilityIdentifier("overview.moveAfter")}
        // Undo stands on the rail, which the overview covers; so a removal is confirmed first.
        Button("Remove page",role:.destructive) { removing=id }.disabled(note.pageIDs.count<2).accessibilityIdentifier("overview.remove")
    }
    private func change(_ operation: @escaping @MainActor () async throws -> Void) { Task { do { try await operation() } catch { self.error=error.localizedDescription } } }
}
private struct PageThumbnail: View {
    private struct RenderKey: Equatable { let content: PageContent?;let dark: Bool }
    let store: NotebookStore
    let pageID: UUID
    let content: PageContent?
    @Environment(\.displayScale) private var density
    @Environment(\.paperAppearance) private var paperAppearance
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            Color(uiColor:.secondarySystemBackground)
            if let image {Image(uiImage:image).resizable()}
        }.aspectRatio(720.0/1000.0,contentMode:.fit)
            .task(id:RenderKey(content:content,dark:paperAppearance.dark)) {
                do {
                    let value: PageContent
                    if let content { value=content } else { value=try await store.openPage(id:pageID).content }
                    let resources=try await PageRenderer.resources(for:value,store:store);try Task.checkCancellation()
                    // A cell is at most some 180 points wide; a quarter of the page per display pixel is enough for it.
                    image=try PageRenderer.image(value,resources:resources,scale:0.25*density,dark:paperAppearance.dark)
                } catch {}
            }
    }
}
private struct FrozenPage: View {
    private struct RenderKey: Equatable { let id: UUID;let content: PageContent?;let store: UUID;let width: CGFloat;let density: CGFloat;let enlarged: Bool;let paper: PaperAppearance }
    let store: NotebookStore
    let pageID: UUID
    let content: PageContent?
    let enlarged: Bool
    /// While reading, a tap on a board of this page opens it in one go; otherwise the tap only brings the page forward.
    var opensBoards=false
    let onSelect: (UUID) -> Void
    @State private var shown: (content: PageContent,boards: Set<String>)?
    @Environment(\.displayScale) private var density
    @Environment(\.liveLeaves) private var liveLeaves
    @Environment(\.paperAppearance) private var paperAppearance
    @State private var leaf=UUID()
    @State private var image: UIImage?
    @State private var imageID: UUID?
    @State private var imagePaper: PaperAppearance?
    @State private var error: String?
    var body: some View {
        GeometryReader { geometry in
        Group {
            // Bare paper until this page is rendered: neither the page of the previous spread nor a spinner belongs on the leaf.
            // So too when the paper turns to night or day: the live leaf beside it changes at once, and the old picture would show the other paper.
            if let image,imageID == pageID,imagePaper == paperAppearance { FrozenPaperHost(image:image,enlarged:enlarged,onSelect:{point in choose(point)}) }
            else if let error { Text(error).foregroundStyle(.red) }
            else { Color.clear }
        }
        .paperSurface()
        .onChange(of:pageID) {liveLeaves?.show(nil,leaf:leaf)}
        .onChange(of:paperAppearance) {liveLeaves?.show(nil,leaf:leaf)}
        .onDisappear {liveLeaves?.show(nil,leaf:leaf)}
        .task(id:RenderKey(id:pageID,content:content,store:store.identity,width:geometry.size.width,density:density,enlarged:enlarged,paper:paperAppearance)) {
            do {
                let value: PageContent
                if let content { value=content } else { value=try await store.openPage(id:pageID).content }
                let resources=try await PageRenderer.resources(for:value,store:store);try Task.checkCancellation()
                image=try PageRenderer.image(value,resources:resources,scale:max(1,BookPresentation.pageScale(geometry.size,enlarged:enlarged)*density),dark:paperAppearance.dark);imageID=pageID;imagePaper=paperAppearance;shown=(value,resources.boards);liveLeaves?.show(pageID,leaf:leaf)
            } catch is CancellationError {} catch { self.error=error.localizedDescription }
        }
        }
    }
}


extension FrozenPage {
    /// `point` is where the page was tapped, as a part of its width and height.
    fileprivate func choose(_ point: CGPoint) {
        let x=Double(point.x)*720,y=Double(point.y)*1000
        if opensBoards,let shown,imageID == pageID,
           let board=shown.content.images.filter({ shown.boards.contains($0.assetHash) && $0.frame.x<=x && x<=$0.frame.x+$0.frame.width && $0.frame.y<=y && y<=$0.frame.y+$0.frame.height }).max(by:{ $0.zIndex<$1.zIndex }) {
            OpenBoard.pending=(pageID,board.id,Date())
        }
        onSelect(pageID)
    }
}
private struct FrozenPaperHost: UIViewControllerRepresentable {
    @Environment(\.paperAppearance) private var paperAppearance
    let image: UIImage
    let enlarged: Bool
    @Environment(\.paperViewportOffset) private var offset
    let onSelect: (CGPoint) -> Void
    func makeUIViewController(context: Context) -> FrozenPaperController { let view=FrozenPaperController();view.onSelect=onSelect;return view }
    func updateUIViewController(_ controller: FrozenPaperController,context: Context) { controller.overrideUserInterfaceStyle=paperAppearance.dark ? .dark : .light;controller.view.backgroundColor=paperAppearance.uiColor;controller.image.image=image;controller.enlarged=enlarged;controller.offset=offset;controller.onSelect=onSelect;controller.view.setNeedsLayout() }
}
extension UIViewController {
    // BookPresentation already places every leaf beside bars and reserved regions. Honoring an inset again shrinks the page against its turn snapshot.
    func fillLeaf(with scroll: UIScrollView,above bottom: NSLayoutYAxisAnchor) {
        view.keyboardLayoutGuide.usesBottomSafeArea=false;scroll.contentInsetAdjustmentBehavior = .never;scroll.automaticallyAdjustsScrollIndicatorInsets=false
        NSLayoutConstraint.activate([scroll.leadingAnchor.constraint(equalTo:view.leadingAnchor),scroll.trailingAnchor.constraint(equalTo:view.trailingAnchor),scroll.topAnchor.constraint(equalTo:view.topAnchor),scroll.bottomAnchor.constraint(equalTo:bottom)])
    }
}
final class FrozenPaperController: UIViewController {
    let scroll=UIScrollView(),image=UIImageView()
    var enlarged=false
    var offset=CGPoint.zero
    var onSelect: ((CGPoint) -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad();view.backgroundColor = PageRenderer.paperColor("classic")
        scroll.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(scroll)
        fillLeaf(with:scroll,above:view.keyboardLayoutGuide.topAnchor)
        scroll.isScrollEnabled=false;scroll.addSubview(image);image.contentMode = .scaleToFill;image.isUserInteractionEnabled=true
        image.accessibilityIdentifier="passive.paper";image.isAccessibilityElement=true;image.accessibilityLabel=String(localized:"Open neighboring page");image.accessibilityTraits = .button
        image.addGestureRecognizer(UITapGestureRecognizer(target:self,action:#selector(tapPage(_:))))
        image.accessibilityCustomActions=[UIAccessibilityCustomAction(name:String(localized:"Open neighboring page"),target:self,selector:#selector(selectPage))]
    }
    @objc private func selectPage() -> Bool {onSelect?(CGPoint(x:-1,y:-1));return true}
    @objc private func tapPage(_ gesture: UITapGestureRecognizer) {let point=gesture.location(in:image);onSelect?(CGPoint(x:point.x/max(1,image.bounds.width),y:point.y/max(1,image.bounds.height)))}
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The leaf, not the part of it the keyboard leaves free, decides the size of the page.
        let scale=BookPresentation.pageScale(view.bounds.size,enlarged:enlarged)
        image.frame=CGRect(x:0,y:0,width:720*scale,height:1000*scale);scroll.contentSize=image.bounds.size
        scroll.contentOffset=BookPresentation.viewportOffset(offset,scale:scale,viewport:scroll.bounds.size)
    }
}
