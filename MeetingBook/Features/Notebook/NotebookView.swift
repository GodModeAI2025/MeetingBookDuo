import SwiftUI
import UniformTypeIdentifiers
import MeetingBookCore

struct SearchHit: Identifiable, Sendable {
    let note: Note
    let pageID: UUID
    let snippet: String
    var id: UUID { pageID }
}
/// What an index row or an overview page carries while dragged. Its own type, kept inside the app: plain text would fill the search field with the identifier,
/// and a general type would make every row a target for files dragged in from elsewhere.
struct DraggedID: Codable, Transferable {
    let id: UUID
    static let contentType=UTType(exportedAs:"de.meetingbook.dragged-id")
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType:contentType).visibility(.ownProcess) }
}

struct NotebookView: View {
    @Environment(\.personalSymbols) private var personalSymbols
    // A switch builds this view anew; the hinge it knew keeps the first report after that from counting as an unfold.
    @State private var cover=BookCoverPresentation(lastHinge:BookShelf.current?.lastHinge)
    @State private var defaultCoverFont: String?
    @State private var coverFonts:[(name:String,label:String)]=[]
    @Bindable var library: LibraryModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var route=WidgetRouteCoordinator()
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var navigating=false
    @State private var book: BookPresentation?
    @State private var viewport=PaperViewportState()
    @State private var indexIsPresented=true
    @State private var namingNote=false
    @State private var turn: (source: UIImage,destination: UIImage,editor: EditorSession,target: UUID,token: UUID,native: PreparedLeaves?)?
    @Environment(\.displayScale) private var displayScale
    @State private var preparedLeaves: PreparedLeaves?
    @State private var interactiveTurn: LeafTurnTransaction?
    @State private var committing=false
    @State private var liveLeaves=LiveLeaves()
    @State private var preparationEpoch=0
    @State private var sessions: [UUID:EditorSession]=[:]
    @State private var archivedSessions:[UUID:[UUID:EditorSession]]=[:]
    @State private var selection: UUID?
    @State private var openingID=UUID()
    @State private var session: EditorSession?
    @State private var query=""
    @State private var hits: [SearchHit]=[]
    @State private var scope="notes"
    @State private var addingPage=false
    @State private var overview=false
    /// The overview was opened from the page number, to name a page.
    @State private var askingPage=false
    /// The page chosen in the overview. It opens once the sheet and its keyboard are gone: the keyboard leaving changes the book's geometry, and that cancels a navigation under way.
    @State private var jump: UUID?
    @State private var choosingPDF=false
    /// What the PDF import is doing, while it runs.
    @State private var importingPDF: String?
    /// PDFs that wait for the question how to import them, one after the other.
    @State private var arrivingPDFs:[URL]=[]
    @State private var askingPDF: URL?
    @State private var pdfLengths:[URL:Int]=[:]
    @State private var noteSheetUp=false
    @State private var newTitle=""
    @State private var renaming: UUID?
    @State private var renamedTitle=""
    @State private var studio=false
    @State private var settings=false
    @State private var syncSettings=false
    @State private var recovery=false
    @State private var coldRecovery=false
    @State private var importURL: URL?
    @State private var pendingPackage: URL?
    @State private var fontStudioToken=UUID()
    @State private var didStart=false
    private var defaultPaper: String {BookShelf.paper ?? "classic"}
    @State private var night=Self.nightPaper()
    @AppStorage("startup") private var startup="last"
    @AppStorage("haptics") private var haptics=true
    private var paperAppearance: PaperAppearance { PaperAppearance(activePaper:(session?.activeContent).map(PageRenderer.paper(of:)),defaultPaper:defaultPaper,dark:night) }
    /// Whether the open book shows night paper. The owner wants the book light whatever the system shows (18 Nov 2026), so nothing but the test argument turns it on.
    // shortcut: the night paper of Build 20 stays in the code behind this switch; take it out with its tests once the decision has stood for a while.
    static func nightPaper() -> Bool { UserDefaults.standard.bool(forKey:"nightPaper") }
    private var routeSheetPresented:Bool {studio || settings || syncSettings || recovery || coldRecovery || route.chooserPresented}
    /// On a spread the index stands beside the first page of the book, where no leaf is. It is not opened or closed there.
    private var indexStandsBesideFirstPage: Bool {
        guard book?.spread == true,!indexIsPresented,let session else {return false}
        return NotebookSearch.spreadIDs(active:session.activePageID,notes:library.notes).left == nil
    }
    private var indexPaper: some View {
        IndexPaperView(hits:hits,selection:selection,query:$query,scope:$scope,numbers:LibraryRules.displayNumbers(notes:library.notes),entryFont:coverFont,onSelect:open,onNew:{namingNote=true},onTrash:{ hit in
            // Only the trashed note leaves the book; its session must not reopen it from the trash list.
            run { if let draft=sessions[hit.note.id] { try await draft.leave() };try await library.store?.trash(noteID:hit.note.id);sessions.removeValue(forKey:hit.note.id);if session?.snapshot.note.id == hit.note.id {selection=nil;session=nil;indexIsPresented=true};try await library.reload();await search() }
        },onRestore:{ hit in
            // A note that comes back as a copy leaves the trash entry behind; the copy is shown among the notes.
            run { if try await library.store?.restore(noteID:hit.note.id) == true {scope="notes"};try await library.reload();await search() }
        },onMove:{ id,target in
            run { try await library.store?.moveNote(id:id,onto:target);try await library.reload();await search() }
        },onRename:{ id,title in renamedTitle=title;renaming=id
        },onClose:session == nil || indexStandsBesideFirstPage ? nil : {indexIsPresented=false},failure:openFailure,transferEnabled:library.syncScope?.enabled == true && library.syncScope?.accountFingerprint != nil,commands:AnyView(libraryCommands)).disabled(navigating)
    }
    private var openFailure: (retry: () -> Void,recovery: () -> Void)? {
        guard library.openFailed else {return nil}
        return (retry:{Task {await library.retry()}},recovery:{presentRecovery()})
    }
    private var libraryCommands: some View {
        Group {
            Button {cover.close()} label: {Label {Text("Close book")} icon: {AppSymbol.closeBook.image(in:personalSymbols)}}.accessibilityIdentifier("cover.close")
            Button { studio=true } label: { Label { Text("Font Studio") } icon: { AppSymbol.fontStudio.image(in:personalSymbols) } }.disabled(library.store == nil)
            Button { choosingPDF=true } label: { Label("Import PDF",systemImage:"doc.badge.plus") }.disabled(library.store == nil || importingPDF != nil).accessibilityIdentifier("notebook.importPDF")
            Button { presentRecovery() } label: { Label { Text("Export and recovery") } icon: { AppSymbol.exportRecovery.image(in:personalSymbols) } }.disabled(Self.recoveryRoute(storeReady:library.storeReady,openFailed:library.openFailed) == .wait)
            Button { syncSettings=true } label: { Label { Text("iCloud and recovery") } icon: { AppSymbol.cloudRecovery.image(in:personalSymbols) } }.accessibilityIdentifier("sync.settings")
            Button { settings=true } label: { Label { Text("Settings") } icon: { AppSymbol.settings.image(in:personalSymbols) } }.disabled(library.store == nil)
        }
    }
    private var cancelTurnButton: some View {
        Button(action:cancelTurn) {Label("Cancel page turn",systemImage:"xmark").frame(width:44,height:44).contentShape(Rectangle())}
            .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size:18))
            .foregroundStyle(Color(uiColor:.label)).background(paperAppearance.color)
            // Escape belongs to the question about a PDF while that is open.
            .accessibilityIdentifier("notebook.cancelTurn").keyboardShortcut(.cancelAction).disabled(askingPDF != nil)
    }
    @ViewBuilder private var cancelTurnControl: some View {
        if let book,let session {
            let pair=NotebookSearch.spreadIDs(active:session.activePageID,notes:library.notes)
            let index=book.spread && (indexIsPresented || pair.right == session.activePageID) ? 1 : 0
            let leaf=book.written[index]
            cancelTurnButton.position(x:book.spread && index == 0 ? leaf.minX+26 : leaf.maxX-26,y:leaf.minY+LeafHitView.cornerHeight+30)
        } else {cancelTurnButton.frame(maxWidth:.infinity,alignment:.trailing).padding(4)}
    }
    private var notebook: some View {
        ZStack {
            paperAppearance.color.ignoresSafeArea()
            if let session {
                NoteWorkspace(session:session,notes:library.notes,navigationPending:navigating,indexIsPresented:indexIsPresented,indexPaper:AnyView(indexPaper),libraryCommands:AnyView(libraryCommands),onIndex:{if !indexStandsBesideFirstPage {indexIsPresented.toggle()}},onSelect:open,onAdd:{addingPage=true;route.presentChooser(.user)},onBookmark:{ _ in library.bookmarkGeneration += 1;library.syncForeground() })
                    .allowsHitTesting(!navigating)
                    .environment(\.bookActions,BookActions(insertPage:{addingPage=true;route.presentChooser(.user)},showOverview:{overview=true},goToPage:{askingPage=true;overview=true}))
                    .id("\(session.store.identity)-\(library.restoreGeneration)-\(session.snapshot.note.id)")
            } else { indexPaper }
        }.paperSurface().overlay(alignment:.topLeading) {
            ZStack(alignment:.topLeading) {
                if let turn {
                    if let leaves=turn.native {
                        NativeLeafPager(leaves:leaves,destination:turn.target,onBegin:{_,_ in true},onFinish:{_,_,completed in if completed {finishTurn(token:turn.token)} else {cancelTurn()}})
                            .frame(width:leaves.plan.frame.width,height:leaves.plan.frame.height).offset(x:leaves.plan.frame.minX,y:leaves.plan.frame.minY).id(leaves.token)
                    } else {
                        FrozenPageTurn(source:turn.source,destination:turn.destination) { finishTurn(token:turn.token) }.frame(width:turn.source.size.width,height:turn.source.size.height)
                            .mask(alignment:.topLeading) {Rectangle().frame(width:max(0,turn.source.size.width-(book?.column ?? 0)))}
                    }
                } else if let leaves=preparedLeaves {
                    NativeLeafPager(leaves:leaves,onBegin:beginInteractiveTurn,onFinish:finishInteractiveTurn,mayGrab:mayGrabPaper)
                        .frame(width:leaves.plan.frame.width,height:leaves.plan.frame.height).offset(x:leaves.plan.frame.minX,y:leaves.plan.frame.minY).id(leaves.token)
                        // Leaves left over from reading must not take a drag meant for a picture near the edge of the display.
                        .allowsHitTesting(!committing && session?.mode != .selecting)
                }
                // A finished turn only waits for its pages: nothing is left to cancel and nothing to announce.
                if navigating && !committing {
                    if turn == nil && interactiveTurn == nil {PreparingPage()}
                    // A page under the finger is let go or pulled back; a cross lying on it only covers the turn.
                    if interactiveTurn == nil {AfterAWait(content:cancelTurnControl)}
                }
            }
        }.onPreferenceChange(BookPresentationPreference.self) { value in
            if let previous=book,let value,previous != value,navigating {traceNavigation("geometry old=\(previous) new=\(value)");cancelTurn()}
            book=value
        }
        .onPreferenceChange(PaperViewportPreference.self) {viewport.offset=$0}
        .environment(\.liveLeaves,liveLeaves)
        .task(id:leafPreparationKey) {await prepareLeaves()}
        .alert("New note",isPresented:$namingNote) {
            TextField("Title",text:$newTitle)
            Button("Choose template") {addingPage=false;route.presentChooser(.user)}
            Button("Cancel",role:.cancel) {newTitle=""}
        }
        // Held here and not in the index: the index is built anew when the window changes between one page and a spread, and what was typed would go with it.
        .alert("Rename note",isPresented:Binding(get:{renaming != nil},set:{if !$0 {renaming=nil}}),presenting:renaming) { id in
            TextField("Title",text:$renamedTitle)
            Button("Rename") {run { try await library.store?.rename(noteID:id,title:renamedTitle);try await library.reload();await search() }}
            Button("Cancel",role:.cancel) {}
        }
    }
    private var routedNotebook: some View {
        notebook
        // The question covers the editor as the closed cover does: the pen palette, the keys and the focus of the canvas stay away.
        // So does the page overview: in Draw mode the canvas would take the focus back from its number field and leave the pen palette above it.
        .transformEnvironment(\.notebookCovered) {$0=$0 || askingPDF != nil || overview}
        .onPreferenceChange(NoteSheetUp.self) {noteSheetUp=$0}
        // While the question is open the book beneath takes no taps, notebookCovered shuts its keys and VoiceOver passes it by. It is not disabled for that:
        // an alert of the book that stands above the question would get dead buttons and could never be closed.
        .disabled(library.restoring || route.processing).allowsHitTesting(askingPDF == nil).accessibilityHidden(askingPDF != nil)
        // On the book itself, not a system dialog: a dialog stays away while a sheet is up, and the question would wait unseen. Sheets and alerts come above it.
        // While the library is busy nobody could act on the answer, so the panel stays away until it is back.
        .overlay {if let url=askingPDF,!library.restoring,!route.processing {PDFImportPanel(name:url.lastPathComponent,pages:pdfLengths[url] ?? 0,onChoose:answerPDF)}}
        .onChange(of:library.store?.identity) { old,new in
            cancelTurn();route.chooserPresented=false;studio=false;settings=false;recovery=false;importURL=nil
            if let old {archivedSessions[old]=sessions}
            sessions=new.flatMap{archivedSessions[$0]} ?? [:];session=nil;selection=nil
            Task {await search();await receiveRoute()}
        }
        .onChange(of:session?.isUnavailable) {_,_ in reconcileUnavailableSession()}
        .onChange(of:session?.activePageID) {_,id in if !navigating {selection=id}}
        .onChange(of:library.restoreGeneration) { _,_ in cancelTurn();sessions=[:];session=nil;selection=nil;Task { await search();await receiveRoute() } }
        .onOpenURL(perform:receiveURL)
        .onChange(of:nextPDF) {_,url in
            guard let url,arrivingPDFs.first == url else {return}
            // Typing would go on into the page under the panel. One turn later: taking the focus within this update makes UIKit ask SwiftUI for the next responder.
            arrivingPDFs.removeFirst();askingPDF=url;DispatchQueue.main.async {UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),to:nil,from:nil,for:nil)}
        }
        .onChange(of:library.storeReady) {_,ready in if ready {if let url=pendingPackage {pendingPackage=nil;presentRecovery(package:url)};Task {await receiveRoute();await start()}}}
        .onChange(of:library.restoring) {_,busy in if !busy {Task {await receiveRoute()}}}
        .onChange(of:scenePhase) {_,phase in
            if phase == .active {WidgetLeftovers.sweep();night=Self.nightPaper();reloadShelf();Task {library.syncForeground();await receiveRoute()}} else {cancelTurn()}
            if phase == .background {
                let task=UIApplication.shared.beginBackgroundTask(),editors=Array(sessions.values)
                Task {await Self.saveForBackground(editors);UIApplication.shared.endBackgroundTask(task)}
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.protectedDataDidBecomeAvailableNotification)) {_ in reloadShelf();Task {library.syncForeground();await receiveRoute()}}
    }
    var body: some View {
        routedNotebook
        // A listed book whose folder is gone gets no Design cover: saving one would make the folder again, and Retry would then open an empty library there.
        .bookCoverShield(offersDesign:shelf?.active == nil || !library.openFailed,switchBook:shelf == nil ? nil : {await switchBook(to:$0)},removal:removal)
        .background {NotebookHingeObserver(presentation:cover).frame(width:1,height:1)}
        .onChange(of:cover.lastHinge) {_,hinge in shelf?.lastHinge=hinge}
        .sheet(isPresented:$coldRecovery,onDismiss:{importURL=nil}) { if let base=library.baseRoot { ColdRecoveryView(library:library,baseRoot:base,initialImportURL:importURL).bookCoverShield(allowInitiallyClosed:true) } }
        .sheet(isPresented:$recovery,onDismiss:{importURL=nil}) { RecoveryView(library:library,session:session,sessions:Array(sessions.values),initialImportURL:importURL,archivedSessions:archivedSessions).bookCoverShield(allowInitiallyClosed:true) }
        .sensoryFeedback(.selection,trigger:selection) { _,_ in haptics }
        .onChange(of:cover.isOpen) {_,opened in
            if opened {Task {await start()}}
            // An alert would stay above the closed cover and could still be answered there.
            else {namingNote=false;renaming=nil;cancelTurn();Task {do {try await session?.flush()} catch {library.error=error.localizedDescription}}}
        }
        .task {
            await library.open();await search();await receiveRoute();await start();await unifyPaperOnce()
            #if DEBUG
            receiveTestPDF();await receiveTestPages()
            #endif
        }
        #if DEBUG
        .modifier(BoardDebugEntry())
        #endif
        .task(id:library.store?.identity) {await loadCoverFont()}
        .onChange(of:settings) {_,shown in if !shown {Task {await loadCoverFont()}}}
        .onChange(of:studio) {_,shown in if !shown {Task {await loadCoverFont()}}}
        .task(id:query+scope+String(library.bookmarkGeneration)) { await search() }
        .onChange(of:routeSheetPresented) {_,shown in if !shown {Task {await receiveRoute()}}}
        .onChange(of:session?.board == nil) {_,closed in if closed {Task {await receiveRoute()}}}
        // Over the whole book. Probed on iOS 27.2 with a page open: presenting and dismissing it restarts neither the notebook's tasks nor the page editor's. A closed book covers the board and keeps it.
        .fullScreenCover(isPresented:Binding(get:{session?.board != nil},set:{_ in})) { if let session,let open=session.board { BoardCover(session:session,open:open).bookCoverShield() } }
        .onChange(of:navigating) {_,busy in if !busy {preparationEpoch += 1;Task {await receiveRoute()}}}
        .onChange(of:selection) { _,id in if let id,session?.activePageID != id { open(id) } }
        .sheet(isPresented:$route.chooserPresented) {
            if let store=library.store { TemplateChooser(store:store) { templates,selectedDefaults in
                var created: UUID?
                // An inserted page is the one the reader goes on with.
                if addingPage,let session { created=try await session.insert(contents:templates,after:session.activePageID) }
                else { let result=try await store.createNote(title:newTitle,contents:templates);newTitle="";created=result.pages[0].id }
                if let size=templates.first?.style.fontSize {
                    var preferences=await store.preferences();preferences.version=2
                    var defaults=selectedDefaults;defaults.fontSize=size;preferences.textDefaults=defaults
                    do { try await store.savePreferences(preferences);await session?.loadFonts() } catch { library.error=error.localizedDescription }
                }
                do { try await library.reload();await search() } catch { library.error=error.localizedDescription }
                if let created { open(created) }
            }.bookCoverShield() }
        }
        .fileImporter(isPresented:$choosingPDF,allowedContentTypes:[.pdf]) { result in
            guard case .success(let url)=result else { return }
            receivePDF(url)
        }
        .overlay {
            if let importingPDF {
                ProgressView(importingPDF).padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12)).accessibilityIdentifier("notebook.importingPDF")
            }
        }
        .sheet(isPresented:$overview,onDismiss:{askingPage=false;if let id=jump {jump=nil;open(id)}}) {
            if let store=library.store {
                PageOverview(store:store,notes:library.notes,active:session?.activePageID,asksNumber:askingPage,drafts:sessions.values.reduce(into:[:]) {result,editor in for (id,draft) in editor.drafts {result[id]=draft.content}},onSelect:{jump=$0},
                             onMove:{page,target in try await changePages(of:page) {try await $0.move(pageID:page,to:target)}},
                             onRemove:{page in try await changePages(of:page) {try await $0.remove(pageID:page)}}).bookCoverShield()
            }
        }
        .sheet(isPresented:$studio) { if let store=library.store { FontStudio(store:store,didCommit:{library.syncForeground()}).bookCoverShield().onAppear { library.openFontStudios.insert(fontStudioToken) }.onDisappear { library.openFontStudios.remove(fontStudioToken) } } }
        .sheet(isPresented:$syncSettings) { SyncSettingsView(library:library).bookCoverShield() }
        .sheet(isPresented:$settings) { if let store=library.store { CustomizeView(store:store,session:session,library:library).bookCoverShield() } }
        .alert("Notebook error",isPresented:showingError) {
            Button("OK",role:.cancel) {}
            if route.pending != nil {Button("Retry link") {Task {await receiveRoute()}}}
            if library.openFailed { Button("Retry") { Task { await library.retry() } };Button("Recovery mode") { presentRecovery(package:pendingPackage);pendingPackage=nil } }
        } message: { Text(library.error ?? "") }
        .environment(\.coverPresentation,cover)
        .environment(\.coverTitleFont,coverFontName)
        .environment(\.coverFonts,coverFonts)
        .paperContext(paperAppearance)
        .preferredColorScheme(cover.isOpen ? (night ? .dark : .light) : .dark)
        .onAppear {night=Self.nightPaper()}
    }
    private var coverFont: Font {.custom(coverFontName,size:38,relativeTo:.largeTitle)}
    private var coverFontName: String {
        if session == nil,let defaultCoverFont {return defaultCoverFont}
        let defaults=session?.textDefaults ?? TextDefaults()
        return HandwritingFontCatalog.font(catalogID:defaults.fontCatalogID ?? "bundled.caveat",personalVersion:session?.versions.first{$0.id==defaults.fontVersionID},size:38).fontName
    }
    private func loadCoverFont() async {
        guard let store=library.store else {return}
        let defaults=await store.preferences().textDefaults ?? TextDefaults()
        var version:FontVersion?
        if let id=defaults.fontVersionID {
            do {
                version=try await store.fontVersions().first{$0.id==id}
                if let version {try await PersonalFontService(assets:store.assets).register(version:version)}
            } catch {version=nil}
        }
        guard library.store?.identity==store.identity else {return}
        defaultCoverFont=HandwritingFontCatalog.font(catalogID:defaults.fontCatalogID ?? "bundled.caveat",personalVersion:version,size:38).fontName
        let fonts=await TemplateRenderer.registeredFonts(store)
        guard library.store?.identity==store.identity else {return}
        coverFonts=fonts.versions.filter {version in fonts.projects.contains {$0.publicationIDs.contains(version.id)}}.map {($0.postScriptName,PersonalFontLabels.version($0.id,projects:fonts.projects))}
    }
    private var showingError: Binding<Bool> {Binding(get:{library.error != nil},set:{if !$0 {library.error=nil}})}
    private func reconcileUnavailableSession() {
        guard let editor=session,editor.isUnavailable else {return}
        cancelTurn();library.error=editor.errorMessage
        if editor.leasedPageIDs.isEmpty,!editor.busy,!editor.hasCurrentAssetWrites,!editor.canUndo,!editor.canRedo {
            sessions.removeValue(forKey:editor.snapshot.note.id);session=nil;selection=nil;indexIsPresented=true
        }
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) { Task { do { try await action() } catch { library.error=error.localizedDescription } } }
    enum RecoveryRoute {case library,cold,wait}
    // A library that is still opening is not a failed one. Cold recovery there would switch the app away from healthy notes.
    static func recoveryRoute(storeReady: Bool,openFailed: Bool) -> RecoveryRoute {openFailed ? .cold : storeReady ? .library : .wait}
    private func presentRecovery(package: URL? = nil) {
        switch Self.recoveryRoute(storeReady:library.storeReady,openFailed:library.openFailed) {
        case .library: importURL=package;recovery=true
        case .cold: importURL=package;coldRecovery=true
        case .wait: pendingPackage=package
        }
    }
    private func receiveURL(_ url: URL) {
        if url.scheme?.lowercased()=="meetingbook" {
            guard let parsed=MeetingBookRoute.parse(url.absoluteString) else {library.error=String(localized:"This notebook link is invalid.");return}
            cover.arrive();route.receive(parsed);cancelTurn();Task {await receiveRoute()}
        } else if url.isFileURL && url.pathExtension.lowercased()=="notebookpkg" {
            cover.arrive();presentRecovery(package:url)
        } else if url.isFileURL,((try? url.resourceValues(forKeys:[.contentTypeKey]))?.contentType ?? UTType(filenameExtension:url.pathExtension))?.conforms(to:.pdf) == true {
            receivePDF(url)
        }
    }
    /// The PDF to ask about next: only on an open book with a ready library, and while nothing else is shown or imported.
    private var nextPDF: URL? {
        askingPDF == nil && importingPDF == nil && !choosingPDF && library.storeReady && library.store != nil && cover.isOpen && !library.restoring && !route.processing
            && !routeSheetPresented && !overview && !namingNote && renaming == nil && !noteSheetUp && library.error == nil ? arrivingPDFs.first : nil
    }
    private func receivePDF(_ url: URL) {
        // With a new note as the startup page the template chooser would come up first, or is up already, and hold the question back. The import brings its own note.
        // A chooser that is up closes once the PDF has passed the check; a refused PDF leaves it and what was typed there.
        if startup == "new" {didStart=true}
        cover.arrive()
        Task {do {pdfLengths[url]=try await Self.checkPDF(url);if route.chooserOwner == .startup {route.chooserPresented=false};arrivingPDFs.append(url)} catch {Self.discardInboxCopy(url);library.error=error.localizedDescription}}
    }
    /// Opens the PDF as the import will, so a locked or unreadable file is refused before anyone is asked how to lay it out. Answers with its number of pages.
    @discardableResult nonisolated static func checkPDF(_ url: URL) async throws -> Int {
        let scoped=url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count<=PDFPages.maxBytes else { throw NotebookError.invalidAsset }
        return try PDFPages.document(data).numberOfPages
    }
    /// The answer on the panel. The next PDF is asked once this import has finished, as importingPDF holds it back until then.
    private func answerPDF(_ layout: PDFPages.Layout?) {
        guard let url=askingPDF else {return}
        askingPDF=nil;pdfLengths[url]=nil
        if let layout {importPDF(url,layout:layout)} else {Self.discardInboxCopy(url)}
    }
    private func importPDF(_ url: URL,layout: PDFPages.Layout) {
        guard let store=library.store,importingPDF == nil,!library.restoring,!route.processing else {arrivingPDFs.insert(url,at:0);return}
        importingPDF=String(localized:"Importing PDF")
        run {
            defer {importingPDF=nil;Self.discardInboxCopy(url)}
            let first=try await Self.importPDF(url,layout:layout,into:store) { page,count in importingPDF=String(localized:"Importing PDF: page \(page) of \(count)") }
            try await library.reload();await search();open(first)
        }
    }
    /// Removes the copy the system put into the app's Inbox for a PDF from another app. A file anywhere else is never touched.
    static func discardInboxCopy(_ url: URL) {
        guard url.isFileURL,let documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first else {return}
        // The system hands over /private/var paths where the app sees /var, so both sides are resolved before they are compared.
        let inbox=documents.appendingPathComponent("Inbox").resolvingSymlinksInPath().pathComponents,file=url.resolvingSymlinksInPath().pathComponents
        // With scenes the copy usually lands in tmp/<bundle id>-Inbox instead.
        let temporary=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().pathComponents
        let inTemporaryInbox=file.count>temporary.count+1 && Array(file.prefix(temporary.count)) == temporary && file[temporary.count].hasSuffix("-Inbox")
        if inTemporaryInbox || (file.count>inbox.count && Array(file.prefix(inbox.count)) == inbox) {try? FileManager.default.removeItem(at:url)}
    }
    #if DEBUG
    /// For UI tests: a PDF with a wide and a tall page arrives where and as a PDF shared by another app arrives.
    private func receiveTestPDF() {
        let environment=ProcessInfo.processInfo.environment
        guard let wanted=environment["MEETINGBOOK_TEST_IMPORT_PDF"],UUID(uuidString:environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil else {return}
        let inbox=FileManager.default.temporaryDirectory.appendingPathComponent((Bundle.main.bundleIdentifier ?? "MeetingBook")+"-Inbox")
        let data=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:400,height:300)).pdfData { context in
            for (words,size) in [("Quarterly review",CGSize(width:400,height:300)),("Notes for the team",CGSize(width:300,height:400))] {
                context.beginPage(withBounds:CGRect(origin:.zero,size:size),pageInfo:[:])
                (words as NSString).draw(at:CGPoint(x:24,y:24),withAttributes:[.font:UIFont.systemFont(ofSize:28)])
            }
        }
        // "2" brings a second PDF right behind the first, as two files shared together arrive.
        do {
            try FileManager.default.createDirectory(at:inbox,withIntermediateDirectories:true)
            for name in wanted == "2" ? ["Test slides.pdf","More slides.pdf"] : ["Test slides.pdf"] {let url=inbox.appendingPathComponent(name);try data.write(to:url);receiveURL(url)}
        } catch {library.error=error.localizedDescription}
    }
    /// For UI tests: MEETINGBOOK_TEST_PAGES=150 adds a note of that many lined pages, as a long book, and opens its last page.
    private func receiveTestPages() async {
        let environment=ProcessInfo.processInfo.environment
        guard let count=Int(environment["MEETINGBOOK_TEST_PAGES"] ?? ""),count>0,UUID(uuidString:environment["MEETINGBOOK_TEST_LIBRARY"] ?? "") != nil,let store=library.store else {return}
        do {
            let lined=try TemplateCatalog.builtIn().instantiate(id:"meetingbook.lined",configuration:TemplateConfiguration())
            let note=try await store.createNote(title:"Long book",templates:Array(repeating:lined[0],count:count))
            try await library.reload();await search();open(note.pages[count-1].id)
        } catch {library.error=error.localizedDescription}
    }
    #endif
    private func traceNavigation(_ message: @autoclosure () -> String) {
        #if DEBUG
        let environment=ProcessInfo.processInfo.environment
        guard environment["MEETINGBOOK_TRACE_NAVIGATION"] == "1",
              let value=environment["MEETINGBOOK_TEST_LIBRARY"],let id=UUID(uuidString:value),
              let root=library.store?.root,
              let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else {return}
        let expected=support.appendingPathComponent("UITestLibraries").appendingPathComponent(id.uuidString)
        guard root.standardizedFileURL == expected.standardizedFileURL,
              (try? root.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false,
              (try? root.deletingLastPathComponent().resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false else {return}
        NSLog("MB_NAV %@",message())
        #endif
    }
    private func open(_ id: UUID) { navigate(id,animated:true) }
    /// The overview changes a note through its editor, so the note's undo, drafts and open page stay in step.
    private func changePages(of id: UUID,_ change: (EditorSession) async throws -> Void) async throws {
        guard !navigating,!route.processing,let store=library.store else { throw EditorOperationError.inProgress }
        let page=try await store.openPage(id:id),editor: EditorSession
        if let existing=sessions[page.noteID],existing.store.identity==store.identity {if existing.isUnavailable {try await existing.refresh()};editor=existing}
        else {
            let capture=try await store.captureNote(id:page.noteID)
            guard library.store?.identity==store.identity,!navigating else { throw EditorOperationError.inProgress }
            editor=sessions[page.noteID] ?? EditorSession(store:store,snapshot:capture.snapshot,lease:capture.lease);sessions[page.noteID]=editor;library.register(editor)
        }
        // In a note that is not on screen the page becomes its editor's open page first; a removal then leaves the neighbour open, not page 1.
        if editor !== session {editor.select(pageID:id)}
        try await change(editor)
        // An editor taken up here has no didCommit; the book order and the turn leaves follow library.notes.
        try await library.reload();await search()
        // Undo on the rail belongs to the note on screen, so the changed note comes forward, unless the overview was left meanwhile.
        if editor !== session,overview {navigate(editor.activePageID,animated:false)}
    }
    /// Makes a note of a PDF, one page for each of its pages, and answers with the page of the first one.
    /// With room for notes a free lined page follows each PDF page, and the PDF pages take the left leaves of the book's spreads.
    /// The pictures are drawn away from the main thread and one page at a time, so a long PDF neither stalls the app nor fills its memory.
    nonisolated static func importPDF(_ url: URL,layout: PDFPages.Layout,into store: NotebookStore,progress: @escaping @MainActor (Int,Int) -> Void) async throws -> UUID {
        let scoped=url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        guard data.count<=PDFPages.maxBytes else { throw NotebookError.invalidAsset }
        let pages=try PDFPages(data),images=ImageImportService(assets:store.assets)
        // Beside or below a sheet with notes the paper is lined; the opaque picture covers the lines beneath it.
        let paper=try TemplateCatalog.builtIn().instantiate(id:layout == .withNotes ? "meetingbook.lined" : "meetingbook.blank",configuration:TemplateConfiguration())[0]
        var contents: [PageContent]=[],free=PageContent();free.template=paper;free.prepareForEditing()
        for number in 1...pages.count {
            try Task.checkCancellation()
            await progress(number,pages.count)
            var content=PageContent();content.template=paper;content.prepareForEditing()
            for (level,layer) in try pages.layers(at:number,in:layout).enumerated() {
                let stored=try await images.importData(layer.png)
                let frame=PDFPages.placement(of:layer.size,in:layout).frame
                var image=ImageElement(frame:.init(x:frame.minX,y:frame.minY,width:frame.width,height:frame.height),zIndex:level,assetHash:stored.assetHash,
                                       altText:level == 0 ? String(localized:"PDF page \(number)") : String(localized:"Handwriting on PDF page \(number)"))
                image.previewAssetHash=stored.previewAssetHash;content.images.append(image)
            }
            try content.validate();contents.append(content)
            if layout == .withNotes {contents.append(free)}
        }
        // The new note comes last in the book, and even book pages are left leaves. A PDF page that would come out odd gets a free page before it.
        // shortcut: a page added, removed or moved in front of this note or inside it (text running over onto a new page too) puts the PDF pages after it on right leaves, realign them once people trip over it.
        let note=try await store.createNote(title:PDFPages.title(of:url,data),contents:contents,leading:layout == .withNotes ? free : nil)
        return note.pages[note.pages.count-contents.count].id
    }
    private func navigate(_ id: UUID,animated: Bool) {
        traceNavigation("request active=\(String(describing:session?.activePageID)) target=\(id) navigating=\(navigating) route=\(route.processing) global=\(LibraryRules.orderedNotes(library.notes).flatMap(\.pageIDs))")
        // The page under an open board stays; a shortcut of the book must not turn it away.
        guard !navigating,!route.processing,session?.board == nil else { return }
        session?.zoom=1
        let sourceIsPresented = !indexIsPresented
        let token=UUID();openingID=token;navigating=true
        Task {
            do {
                guard let store=library.store else { committing=false;navigating=false;return }
                let old=session
                if let old,old.activePageID != id {
                    try await old.leave();traceNavigation("first-flush target=\(id)");guard openingID==token,library.store?.identity==store.identity else {return}
                    old.retainsTypingFocusDuringTurn=true;old.navigationLocked=true;await Task.yield();try await old.leave();traceNavigation("locked-flush target=\(id)")
                    guard openingID==token,library.store?.identity==store.identity else {return}
                }
                let page=try await store.openPage(id:id)
                guard openingID==token,library.store?.identity==store.identity else {return}
                let editor: EditorSession
                if let existing=sessions[page.noteID],existing.store.identity==store.identity {if existing.isUnavailable {try await existing.refresh()};editor=existing}
                else {
                    let capture=try await store.captureNote(id:page.noteID)
                    guard openingID==token,library.store?.identity==store.identity else {return}
                    editor=EditorSession(store:store,snapshot:capture.snapshot,lease:capture.lease);sessions[page.noteID]=editor;library.register(editor)
                }
                library.register(editor)
                await editor.loadFonts();guard openingID==token,library.store?.identity==store.identity else { return }
                if let old,old.activePageID != id,sourceIsPresented,animated,let presentation=book,
                   LeafTurnPlan(active:old.activePageID,notes:library.notes,presentation:presentation).direction(to:id) != nil {
                    let key=LeafPreparationKey(store:store.identity,restore:library.restoreGeneration,revision:library.bookmarkGeneration,active:old.activePageID,presentation:presentation,offset:viewport.offset,enlarged:old.enlarged,density:displayScale,contents:[:],dynamicType:typeSize,dark:night)
                    let source: UIImage,destination: UIImage,native: PreparedLeaves?
                    if reducedMotion || !LeafTurnPlan(active:old.activePageID,notes:library.notes,presentation:presentation).supportsCurl {
                        source=try await NotebookFrozenRenderer.image(activeID:old.activePageID,notes:library.notes,sessions:sessions,store:store,presentation:presentation,offset:viewport.offset,enlarged:key.enlarged,density:displayScale,dynamicType:typeSize,symbols:personalSymbols,dark:night)
                        let destinationViewport=Self.destinationViewport(from:old,to:editor,offset:viewport.offset)
                        destination=try await NotebookFrozenRenderer.image(activeID:id,notes:library.notes,sessions:sessions,store:store,presentation:presentation,offset:destinationViewport.offset,enlarged:destinationViewport.enlarged,density:displayScale,dynamicType:typeSize,symbols:personalSymbols,dark:night)
                        native=nil
                    } else {
                        source=UIImage();destination=UIImage()
                        native=try await NotebookFrozenRenderer.leaves(key:key,notes:library.notes,sessions:sessions,store:store,destination:id,symbols:personalSymbols)
                    }
                    guard openingID==token,library.store?.identity==store.identity,book==presentation else {return}
                    turn=(source,destination,editor,id,token,native)
                } else {
                    try await commitNavigation(editor:editor,id:id)
                    if committing {await liveLeavesShow(id,in:editor);guard openingID==token else {return};endCommit()}
                    navigating=false
                }
            } catch { guard openingID==token else {return};traceNavigation("error type=\(String(reflecting:type(of:error)))");cancelTurn();library.error=error.localizedDescription }
        }
    }
    static func destinationViewport(from source: EditorSession,to destination: EditorSession,offset: CGPoint) -> (offset: CGPoint,enlarged: Bool) {
        (source === destination ? offset : .zero,destination.enlarged)
    }
    private func cancelTurn() {
        traceNavigation("cancel active=\(String(describing:session?.activePageID)) rendering=\(turn != nil)")
        openingID=UUID();session?.retainsTypingFocusDuringTurn=false;session?.navigationLocked=false;turn=nil;interactiveTurn=nil;preparedLeaves=nil;committing=false;navigating=false;preparationEpoch += 1
        selection=session?.activePageID
    }
    static func canPrepareLeafTurn(_ session: EditorSession) -> Bool {
        // A zoomed page has no turn layer: its corners belong to the page, and the leaves are drawn for the whole page.
        !session.isUnavailable && !session.busy && !session.hasCurrentAssetWrites && !session.strokeActive && session.zoom == 1 &&
            session.drafts.values.allSatisfy {$0.state == .saved && !$0.markedText}
    }
    private var leafPreparationKey: LeafPreparationKey? {
        // In selection mode a finger moves and scales pictures, and the corners of a leaf would take the grips of a picture there.
        guard cover.isOpen,scenePhase == .active,!reducedMotion,!indexIsPresented,let book,let session,session.mode != .selecting,
              Self.canPrepareLeafTurn(session),LeafTurnPlan(active:session.activePageID,notes:library.notes,presentation:book).supportsCurl,book.pages.allSatisfy({$0.width>0 && $0.height>0}),!library.restoring,!route.processing else {return nil}
        var key=LeafPreparationKey(store:session.store.identity,restore:library.restoreGeneration,revision:library.bookmarkGeneration,active:session.activePageID,presentation:book,offset:viewport.offset,enlarged:session.enlarged,density:displayScale,contents:sessions.values.reduce(into:[:]) {result,editor in for (id,draft) in editor.drafts {result[id]=draft.content}},notes:library.notes,dynamicType:typeSize,broadEdges:session.mode == .reading,drawingEdge:PageCanvasController.fingerDraws(mode:session.mode) ? BookPresentation.visibleMargin(book.contentFrames[0].size) : 0,dark:night)
        key.epoch=preparationEpoch
        return key
    }
    // Leaves are not prepared while a turn is handed over. A change that fell into that time would be lost, so the end of the handover asks again.
    private func endCommit() {committing=false;preparationEpoch += 1}
    private func prepareLeaves() async {
        if interactiveTurn != nil {cancelTurn();return}
        // The pager of a just finished turn still shows the destination spread and stays until the live leaves do.
        guard !committing else {return}
        preparedLeaves=nil
        guard !navigating,let key=leafPreparationKey,let store=library.store else {return}
        do {
            let leaves=try await NotebookFrozenRenderer.leaves(key:key,notes:library.notes,sessions:sessions,store:store,symbols:personalSymbols)
            try Task.checkCancellation()
            // The book changed while its leaves were drawn. A change made in a preference callback does not always restart this task, so it asks again itself.
            guard key==leafPreparationKey,!navigating else {if !navigating {preparationEpoch += 1};return}
            preparedLeaves=leaves
            traceNavigation("native-ready source=\(key.active) token=\(leaves.token)")
        } catch is CancellationError {} catch {if key==leafPreparationKey {library.error=error.localizedDescription}}
    }
    /// A finger that does not draw takes hold of the paper wherever it touches an open page that is shown whole.
    /// Not while typing: there the finger places blocks and scrolls under the keyboard, and a leaf taken in the middle of the page turns on a short pull. The sideways drag of the editor serves there as before.
    private func mayGrabPaper() -> Bool {
        // The pan that takes the leaf listens on the root of the scene, below every view; the panel over the book cannot shield the paper from it.
        guard let session,session.mode != .typing,cover.isOpen,!navigating,!committing,!indexIsPresented,importingPDF == nil,askingPDF == nil,!library.restoring,!route.processing,
              session.zoom == 1,!session.navigationLocked,!session.busy,!session.enlarged else {return false}
        return PageCanvasController.fingerMayTurn(mode:session.mode,strokeActive:session.strokeActive)
    }
    private func beginInteractiveTurn(token: UUID,target: UUID) -> Bool {
        guard !navigating,let leaves=preparedLeaves,leaves.token==token,leaves.key==leafPreparationKey,
              leaves.plan.direction(to:target) != nil,let session,!session.navigationLocked else {return false}
        traceNavigation("native-begin source=\(session.activePageID) target=\(target) token=\(token)")
        openingID=token;interactiveTurn=LeafTurnTransaction(token:token,source:session.activePageID,target:target)
        session.retainsTypingFocusDuringTurn=true;session.navigationLocked=true;navigating=true
        return true
    }
    private func finishInteractiveTurn(token: UUID,target: UUID,completed: Bool) {
        guard token==openingID,var transaction=interactiveTurn,transaction.target==target,transaction.source==session?.activePageID else {return}
        traceNavigation("native-result source=\(transaction.source) target=\(target) completed=\(completed)")
        let destination=transaction.finish(token:token,completed:completed)
        interactiveTurn=transaction
        guard let destination else {cancelTurn();return}
        interactiveTurn=nil;navigating=false;session?.navigationLocked=false;committing=true
        navigate(destination,animated:false)
        // A refused navigation leaves the old page active; the pager must not keep showing the destination.
        if !navigating {cancelTurn()}
    }
    private func finishTurn(token: UUID) {
        traceNavigation("finish active=\(String(describing:session?.activePageID))")
        guard let value=turn,value.token==token,value.token==openingID,!committing else { return }
        committing=true
        Task {
            do {
                guard openingID==token else {return};try await commitNavigation(editor:value.editor,id:value.target);guard openingID==token else {return}
                await liveLeavesShow(value.target,in:value.editor);guard openingID==token else {return}
                turn=nil;endCommit();navigating=false
            } catch {cancelTurn();library.error=error.localizedDescription}
        }
    }
    /// The shelf that shows this view's library. A view over another library, as in a test, has none.
    private var shelf: BookShelf? {BookShelf.current.flatMap {$0.library === library ? $0 : nil}}
    /// Why this view may not be built anew for another book now: something open or running would be lost or cut off. Nil when nothing is.
    private var switchRefusal: String? {
        // Archived sessions were left when their library was replaced; an undo history there holds nothing unsaved, leases do.
        if archivedSessions.values.contains(where:{$0.values.contains {!$0.leasedPageIDs.isEmpty || !$0.pendingAssetWrites.isEmpty}}) {return String(localized:"Export the earlier library drafts in Export and recovery, then restart the app to switch books.")}
        return library.restoring || !library.openFontStudios.isEmpty || importingPDF != nil || askingPDF != nil || !arrivingPDFs.isEmpty || choosingPDF
            || route.processing || route.pending != nil || navigating || committing || routeSheetPresented || overview || jump != nil || namingNote || renaming != nil || noteSheetUp || cover.isOpen
            ? String(localized:"Finish or close what is open in this book, then switch books.") : nil
    }
    /// Saves every open note, then shows the other book. Refused, with the reason, while anything would be lost by the switch.
    private func switchBook(to id: UUID?) async -> Bool {
        guard let shelf else {return false}
        if let refusal=switchRefusal {library.error=refusal;return false}
        guard !sessions.values.contains(where:{$0.drafts.values.contains(where:\.markedText)}) else {library.error=String(localized:"Finish the word you are typing, then switch books.");return false}
        do {for editor in sessions.values {try await editor.leave()}} catch {library.error=error.localizedDescription;return false}
        // Something may have opened the book or arrived while the notes were saved.
        guard switchRefusal == nil,sessions.values.allSatisfy({$0.leasedPageIDs.isEmpty && $0.pendingAssetWrites.isEmpty}) else {library.error=switchRefusal ?? String(localized:"Finish or close what is open in this book, then switch books.");return false}
        shelf.select(id);Self.announceShownBook(shelf);return true
    }
    /// The view is built anew and VoiceOver's focus goes with it; this says where the user is now.
    private static func announceShownBook(_ shelf:BookShelf) {AccessibilityNotification.Announcement(shelf.cover.snapshot.configuration.displayTitle).post()}
    /// After an unlock. The book shown last may come back only while a rebuild would drop nothing.
    private func reloadShelf() {shelf?.reloadIndexIfUnreadable(showsLast:switchRefusal == nil && sessions.values.allSatisfy {$0.leasedPageIDs.isEmpty && $0.pendingAssetWrites.isEmpty})}
    /// Offered only with true numbers: a book whose library has not opened, or failed to, shows no removal.
    private var removal: (title:String,notes:Int,pages:Int,remove:()->Void)? {
        guard let shelf,let id=shelf.active,!shelf.unreadable,!shelf.busy,library.storeReady,!library.openFailed else {return nil}
        // Notes in the index's trash count too: they could still be restored, and they go with the book.
        let notes=library.notes
        return (shelf.cover.snapshot.configuration.displayTitle,notes.count,notes.reduce(0) {$0+$1.pageIDs.count},{do {try shelf.remove(id);Self.announceShownBook(shelf)} catch {shelf.library.error=error.localizedDescription}})
    }
    // The autosave waits half a second. Leaving the app within it must not cost the last words.
    /// A save already on its way is waited for: the flush would refuse, and the background task would end with newer words unsaved. Five seconds for all editors bound the wait.
    static func saveForBackground(_ editors: [EditorSession]) async {
        let deadline=ContinuousClock.now.advanced(by:.seconds(5))
        for editor in editors {
            while editor.busy,ContinuousClock.now<deadline {try? await Task.sleep(for:.milliseconds(10))}
            try? await editor.flush()
        }
    }
    static func livePagesNeeded(active: UUID,notes: [Note],spread: Bool,indexPresented: Bool) -> Set<UUID> {
        guard spread,!indexPresented else {return [active]}
        let pair=NotebookSearch.spreadIDs(active:active,notes:notes)
        return Set([pair.left,pair.right,active].compactMap {$0})
    }
    // The snapshot of a finished turn stays until the live leaves show the same pages. Otherwise ink, images and the neighbour page pop in after release.
    private func liveLeavesShow(_ id: UUID,in editor: EditorSession) async {
        let neighbours=Self.livePagesNeeded(active:id,notes:library.notes,spread:book?.spread == true,indexPresented:indexIsPresented).subtracting([id])
        let deadline=ContinuousClock.now.advanced(by:.seconds(1))
        while editor.loadedPageID != id || !neighbours.isSubset(of:liveLeaves.pages),ContinuousClock.now<deadline {
            do {try await Task.sleep(for:.milliseconds(16))} catch {return}
        }
    }
    private func commitNavigation(editor: EditorSession,id: UUID) async throws {
        guard library.store?.identity==editor.store.identity else {throw NotebookError.revisionConflict}
        session?.retainsTypingFocusDuringTurn=false;editor.retainsTypingFocusDuringTurn=false
        session?.navigationLocked=false;editor.navigationLocked=false;editor.select(pageID:id);session=editor;selection=id;indexIsPresented=false
        traceNavigation("commit target=\(id)")
        sessions=sessions.filter { $0.key == editor.snapshot.note.id || !$0.value.leasedPageIDs.isEmpty || $0.value.busy || $0.value.hasCurrentAssetWrites || $0.value.canUndo || $0.value.canRedo }
        let original=editor.store
        editor.didCommit={ _ in Task { await library.localCommit(from:original);if library.store?.identity==original.identity {await search()} } }
        var p=await editor.store.preferences();p.lastPageID=id;try await editor.store.savePreferences(p)
    }
    private func receiveRoute() async {
        // A page under an open board stays where it is; the link waits until the board is closed.
        let eligible = !navigating && !routeSheetPresented && !library.restoring && library.storeReady && library.store != nil && session?.board == nil
        guard route.beginAttempt(eligible:eligible),let store=library.store else {return}
        let token=route.generation,departing=session,restoreEpoch=library.restoreGeneration
        func current() -> Bool {
            token==route.generation && library.store?.identity==store.identity && library.restoreGeneration==restoreEpoch && !library.restoring && library.storeReady
        }
        defer {
            departing?.navigationLocked=false
            let retry=route.endAttempt()
            if retry {Task {await receiveRoute()}}
        }
        do {
            let destination=try await route.resolve(store:store) {
                if let departing {try await departing.leave();departing.navigationLocked=true;try await departing.leave()}
            }
            guard current(),let destination else {return}
            switch destination {
            case .new: addingPage=false;route.presentChooser(.route)
            case .unavailable:
                session=nil;selection=nil;indexIsPresented=true
                library.error=(shelf?.ids.count ?? 1)>1 ? String(localized:"This page is not in this book. It may be in another book on your shelf.") : String(localized:"This page is no longer available. Choose a note from the index.")
            case .page(let id):
                let page=try await store.openPage(id:id)
                guard current() else {return}
                let editor:EditorSession
                if let existing=sessions[page.noteID] {if existing.isUnavailable {try await existing.refresh()};editor=existing}
                else {let capture=try await store.captureNote(id:page.noteID);editor=EditorSession(store:store,snapshot:capture.snapshot,lease:capture.lease)}
                await editor.loadFonts()
                guard current() else {return}
                // Revalidate membership after all suspension points, before changing the window.
                guard try await store.resolveWidgetRoute(route.pending!) == .page(id) else {throw NotebookError.notFound}
                guard current() else {return}
                sessions[page.noteID]=editor;library.register(editor)
                try await commitNavigation(editor:editor,id:id)
            }
            if current() {route.finish();didStart=true}
        } catch {if current() {library.error=error.localizedDescription}}
    }
    /// Before a notebook had one paper, every note kept the paper it was created with. Once, the book takes the paper most of its pages have.
    private func unifyPaperOnce() async {
        // Book 1 only: the other books have no pages from before, and their paper is their own.
        guard !UserDefaults.standard.bool(forKey:"paperUnified"),let shelf,shelf.active == nil,let store=library.store else {return}
        var papers:[String]=[]
        for id in LibraryRules.orderedNotes(library.notes).flatMap(\.pageIDs) {
            if let content=try? await store.openPage(id:id).content {papers.append(content.style.paper)}
        }
        // A switch during the loop ends this view; book 1 then unifies at its next launch instead of never.
        guard shelf.active == nil,!Task.isCancelled else {return}
        if let paper=PaperAppearance.prevailing(papers) {shelf.setPaper(paper)}
        UserDefaults.standard.set(true,forKey:"paperUnified")
    }
    private func start() async {
        guard !didStart,!route.hasReceivedRoute,library.storeReady,let store=library.store else { return }
        if startup == "new",!cover.isOpen {return}
        didStart=true
        if startup == "new" { route.presentChooser(.startup);return }
        let id: UUID?
        if startup == "bookmark" { do { id=try await store.latestBookmarkedPageID() } catch { library.error=error.localizedDescription;return } }
        else { id=await store.preferences().lastPageID }
        guard !route.hasReceivedRoute,library.store?.identity==store.identity else {return}
        if let id,library.notes.contains(where:{$0.deletedAt == nil && $0.pageIDs.contains(id)}) { open(id) }
    }
    private func search() async {
        guard let store=library.store else { return }
        let capturedQuery=query,capturedScope=scope,capturedGeneration=library.restoreGeneration
        do {
            let result=try await store.search(query:capturedQuery,scope:capturedScope)
            try Task.checkCancellation();guard capturedQuery==query,capturedScope==scope,library.store?.identity==store.identity,library.restoreGeneration==capturedGeneration else { return };hits=result
        } catch is CancellationError {} catch { guard library.store?.identity==store.identity,library.restoreGeneration==capturedGeneration else {return};library.error=error.localizedDescription }
    }
}

struct NoteWorkspace: View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Environment(\.personalSymbols) private var personalSymbols
    @Bindable var session: EditorSession
    let notes: [Note]
    var navigationPending=false
    var indexIsPresented=false
    var indexPaper: AnyView? = nil
    var libraryCommands: AnyView? = nil
    var onIndex: (() -> Void)? = nil
    let onSelect: (UUID) -> Void
    let onAdd: () -> Void
    let onBookmark: (UUID) -> Void
    @State private var readable=false
    @State private var customizing=false
    @State private var history=false
    @State private var destinations:[PageSnapshot]=[]
    @State private var error: String?
    var body: some View {
        SpreadWorkspace(session:session,notes:notes,navigationPending:navigationPending,indexIsPresented:indexIsPresented,indexPaper:indexPaper,onIndex:onIndex,bookmarkButton:AnyView(bookmarkButton),workspaceCommands:AnyView(workspaceCommands),libraryCommands:libraryCommands,onSelect:onSelect,onAdd:onAdd)
            .sheet(isPresented:$readable) { NavigationStack { ScrollView { VStack(alignment:.leading,spacing:16) { ForEach(session.activeContent.textBlocks) { Text($0.text).frame(maxWidth:.infinity,alignment:.leading) };ForEach(session.activeContent.images) { Label($0.altText,systemImage:"photo") } }.padding().textSelection(.enabled) }.paperSurface().navigationTitle("Readable text").toolbar { Button("Done") { readable=false } } }.bookCoverShield() }
            .task(id:session.activePageID) {
                do { let catalog=try TemplateCatalog.builtIn();let ids=catalog.entries.first{$0.id==session.activeContent.template.definitionID}?.navigationDestinationIDs ?? [];destinations=session.snapshot.pages.filter{ids.contains($0.content.template.definitionID)} } catch { self.error=error.localizedDescription }
            }
            .sheet(isPresented:$history) { RevisionHistoryView(session:session).bookCoverShield() }
            .sheet(isPresented:$customizing) { CustomizeView(store:session.store,session:session).bookCoverShield() }
            .transformPreference(NoteSheetUp.self) {$0=$0 || readable || history || customizing}
            .alert("Notebook error",isPresented:Binding(get:{error != nil},set:{if !$0 { error=nil }})) { Button("OK",role:.cancel) {} } message: { Text(error ?? "") }
    }
    private var bookmarkButton: some View {
                    Button {
                        Task { do { let id=session.activePageID;let value=session.snapshot.pages.first(where:{$0.id==id})?.bookmark != true;try await session.setBookmark(pageID:id,value:value);onBookmark(id) } catch { self.error=error.localizedDescription } }
                    } label: { Label { Text("Bookmark") } icon: { AppSymbol.bookmark.image(in:personalSymbols,selected:session.snapshot.pages.first(where:{$0.id==session.activePageID})?.bookmark == true) }.frame(minWidth:44,minHeight:44).contentShape(Rectangle()) }
        .frame(minWidth:44,minHeight:44).accessibilityIdentifier("editor.bookmark")
        .disabled(session.isUnavailable || navigationPending || session.navigationLocked)
    }
    private var workspaceCommands: some View {
        Group {
                    Button(action:onAdd) {Label {Text("Choose template")} icon: {AppSymbol.addPage.image(in:personalSymbols)}}.disabled(session.busy || session.hasCurrentAssetWrites)
                    Group {
                        Button { readable=true } label: { Label { Text("Readable text") } icon: { AppSymbol.readableText.image(in:personalSymbols) } }
                        Button { customizing=true } label: { Label { Text("Customize") } icon: { AppSymbol.customize.image(in:personalSymbols) } }
                        Button { history=true } label: { Label { Text("Page history") } icon: { AppSymbol.history.image(in:personalSymbols) } }.disabled(session.busy || session.hasCurrentAssetWrites)
                        ForEach(destinations) { page in Button("Page \(LibraryRules.displayNumbers(notes:notes)[page.id] ?? 0)") { onSelect(page.id) } }
                    }
        }.disabled(session.isUnavailable || navigationPending || session.navigationLocked)
    }

}

/// Shows its content only after a wait. A page turn is over before a cross to cancel it could be reached; the cross appears where a turn hangs.
/// Hidden, the button still answers its keyboard shortcut.
private struct AfterAWait<Content: View>: View {
    @State private var due=false
    let content: Content
    var body: some View {
        content.opacity(due ? 1 : 0).allowsHitTesting(due).accessibilityHidden(!due)
            .task {
                do {try await Task.sleep(for:.seconds(1.5));due=true} catch {}
            }
    }
}

@MainActor @Observable private final class PaperViewportState {
    var offset=CGPoint.zero
}


private struct IndexPaperView: View {
    @Environment(\.personalSymbols) private var personalSymbols
    @Environment(\.notebookCovered) private var notebookCovered
    @Environment(\.indexCommandsInRail) private var commandsInRail
    // A drawn bookmark comes as a picture of fixed size; the mark beside a title stays as small as the caption symbol it replaces.
    @ScaledMetric(relativeTo:.caption) private var markSide: CGFloat=12
    let hits: [SearchHit]
    let selection: UUID?
    @Binding var query: String
    @Binding var scope: String
    let numbers: [UUID:Int]
    let entryFont: Font
    let onSelect: (UUID) -> Void
    let onNew: () -> Void
    let onTrash: (SearchHit) -> Void
    let onRestore: (SearchHit) -> Void
    let onMove: (UUID,UUID) -> Void
    let onRename: (UUID,String) -> Void
    let onClose: (() -> Void)?
    var failure: (retry: () -> Void,recovery: () -> Void)? = nil
    let transferEnabled: Bool
    let commands: AnyView
    @State private var dropTarget: UUID?
    @State private var trashing: SearchHit.ID?
    // The page's ruling, on night paper as the renderer inverts it.
    private static let ruling=Color(uiColor:UIColor { @Sendable in $0.userInterfaceStyle == .dark ? UIColor(red:77/255,green:76/255,blue:80/255,alpha:1) : UIColor(red:200/255,green:200/255,blue:194/255,alpha:1) })
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                HStack(alignment:.firstTextBaseline) {
                    VStack(alignment:.leading,spacing:6) {
                        Text("Index").font(entryFont).lineLimit(1).minimumScaleFactor(0.65).accessibilityAddTraits(.isHeader)
                        Rectangle().fill(Color(uiColor:.label).opacity(0.5)).frame(width:36,height:1).accessibilityHidden(true)
                    }.foregroundStyle(Color(uiColor:.label))
                    Spacer(minLength:8)
                    if let onClose,!commandsInRail {
                        Button(action:onClose) {Label("Close index",systemImage:"xmark").frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                            .labelStyle(.iconOnly).accessibilityIdentifier("notebook.closeIndex")
                    }
                    if !commandsInRail {Menu { commands } label: {Label {Text("Notebook actions")} icon: {AppSymbol.settings.image(in:personalSymbols)}.frame(minWidth:44,minHeight:44)}.labelStyle(.iconOnly).accessibilityIdentifier("notebook.actions")}
                }
                HStack {
                    TextField("Titles and typed text",text:$query).textFieldStyle(.plain).accessibilityIdentifier("notebook.search").frame(minHeight:44)
                    if !query.isEmpty {Button("Clear search",systemImage:"xmark.circle.fill") {query=""}.labelStyle(.iconOnly).frame(minWidth:44,minHeight:44)}
                }.padding(.horizontal,12).background(.primary.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                ViewThatFits(in:.horizontal) {
                    HStack {scopePicker;Spacer();newButton}
                    VStack(alignment:.leading) {scopePicker;newButton}
                }
                LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(hits) { hit in
                        // A trashed note cannot be opened for writing: its entry offers the way back instead.
                        if scope == "trash" {
                            Menu {Button("Restore") {onRestore(hit)}} label: {row(hit)}.buttonStyle(.plain).accessibilityIdentifier("notebook.hit."+hit.pageID.uuidString)
                        } else {
                            reorderable(Button {onSelect(hit.pageID)} label: {row(hit)}.buttonStyle(.plain).accessibilityIdentifier("notebook.hit."+hit.pageID.uuidString)
                                .accessibilityAddTraits(marks(hit) ? .isSelected : [])
                                .contextMenu {
                                    if reordering,let i=hits.firstIndex(where:{$0.id == hit.id}) {
                                        if i>0 {Button("Move up",systemImage:"arrow.up") {onMove(hit.note.id,hits[i-1].note.id)}}
                                        if i<hits.count-1 {Button("Move down",systemImage:"arrow.down") {onMove(hit.note.id,hits[i+1].note.id)}}
                                    }
                                    Button("Rename",systemImage:"pencil") {onRename(hit.note.id,hit.note.title)}
                                    Button("Move to Trash",role:.destructive) {trashing=hit.id}
                                }
                                // A finger that waits before it drags lets go on this menu, so the trash asks once more.
                                .confirmationDialog("Move to Trash",isPresented:Binding(get:{trashing == hit.id},set:{if !$0 {trashing=nil}}),titleVisibility:.hidden) {
                                    Button("Move to Trash",role:.destructive) {onTrash(hit)}.accessibilityIdentifier("notebook.confirmTrash")
                                },hit)
                        }
                    }
                    if let failure {
                        // An unopened library is not an empty one: say so and offer the two ways out.
                        ContentUnavailableView {Label("Notebook error",systemImage:"exclamationmark.triangle")} description: {Text("The original library could not be opened. It will remain untouched. Inspect a notebook package to recover into a separate local library.")} actions: {
                            Button("Retry",action:failure.retry).frame(minHeight:44);Button("Recovery mode",action:failure.recovery).frame(minHeight:44)
                        }
                    } else if hits.isEmpty {
                        ContentUnavailableView(query.isEmpty ? LocalizedStringKey("No notes here") : LocalizedStringKey("No results"),systemImage:"book",description:Text(query.isEmpty ? LocalizedStringKey("Create a note to begin.") : LocalizedStringKey("Search titles and typed text. Drawings are not searched.")))
                    }
                }
                Text(transferEnabled ? LocalizedStringKey("Private notebook · optional iCloud transfer enabled") : LocalizedStringKey("Private. On your device.")).font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal,24).padding(.vertical,20).tint(Color(uiColor:.label))
        }.paperSurface().accessibilityIdentifier("notebook.index")
        // The question about the trash would stay above the closed cover and could still be answered there.
        .onChange(of:notebookCovered) {_,covered in if covered {trashing=nil}}
    }
    private func row(_ hit: SearchHit) -> some View {
        HStack(alignment:.firstTextBaseline,spacing:12) {
            AppSymbol.bookmark.image(in:personalSymbols,selected:true).resizable().scaledToFit().frame(width:markSide,height:markSide).opacity(marks(hit) ? 1 : 0).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:4) {
                // Handwriting faces draw past their typographic bounds and a Text is clipped there; the space leaves room for the ink.
                let title=hit.note.title.isEmpty ? String(localized:"Untitled note") : hit.note.title
                Text(verbatim:title+"\u{00A0}").font(entryFont).accessibilityLabel(title)
                if !query.isEmpty {Text(hit.snippet).font(.subheadline).lineLimit(3)}
            }
            IndexLeader().stroke(Color(uiColor:.label).opacity(0.45),style:StrokeStyle(lineWidth:1.5,lineCap:.round,dash:[0.1,6]))
                .frame(minWidth:12,maxWidth:.infinity).frame(height:2).layoutPriority(-1).accessibilityHidden(true)
            let number=numbers[hit.pageID].map{String($0)} ?? "–"
            Text(verbatim:number+"\u{00A0}").monospacedDigit().font(entryFont).accessibilityLabel(number)
        }.foregroundStyle(Color(uiColor:.label)).frame(minHeight:52).padding(.vertical,6).contentShape(Rectangle())
         .background(alignment:.bottom) {
             let strong=marks(hit) || dropTarget == hit.note.id
             Rectangle().fill(strong ? Color(uiColor:.label).opacity(0.4) : Self.ruling).frame(height:strong ? 2 : 0.7)
         }
    }
    // Without a search each entry is a whole note, in the order of the book; only then can entries change places.
    private var reordering: Bool { scope == "notes" && query.isEmpty }
    @ViewBuilder private func reorderable(_ entry: some View,_ hit: SearchHit) -> some View {
        if reordering {
            entry.draggable(DraggedID(id:hit.note.id)).dropDestination(for:DraggedID.self) { items,_ in
                guard let id=items.first?.id,id != hit.note.id,hits.contains(where:{$0.note.id == id}) else {return false}
                onMove(id,hit.note.id);return true
            } isTargeted: { targeted in
                if targeted {dropTarget=hit.note.id} else if dropTarget == hit.note.id {dropTarget=nil}
            }
        } else {entry}
    }
    // Without a search one entry stands for its whole note, so it is marked while any of its pages is open.
    private func marks(_ hit: SearchHit) -> Bool {
        guard let selection else {return false}
        return scope == "notes" && query.isEmpty ? hit.note.pageIDs.contains(selection) : hit.pageID == selection
    }
    private var scopePicker: some View {
        Menu {
            Picker("Show",selection:$scope) {Text("Notes").tag("notes");Text("Bookmarks").tag("bookmarks");Text("Trash").tag("trash")}
        } label: {
            HStack {Text(scope == "notes" ? LocalizedStringKey("Notes") : scope == "bookmarks" ? LocalizedStringKey("Bookmarks") : LocalizedStringKey("Trash"));Image(systemName:"chevron.down")}
                .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel(Text("Show")).accessibilityIdentifier("notebook.scope")
    }
    private var newButton: some View {
        Button(action:onNew) {Label {Text("New note")} icon: {AppSymbol.newNote.image(in:personalSymbols)}.frame(minHeight:44).contentShape(Rectangle())}.keyboardShortcut("n").disabled(failure != nil || notebookCovered)
    }
}

private struct IndexLeader: Shape {
    func path(in rect: CGRect) -> Path { Path { $0.move(to:CGPoint(x:rect.minX,y:rect.midY));$0.addLine(to:CGPoint(x:rect.maxX,y:rect.midY)) } }
}

/// Asks how the pages of a PDF lie on the pages of the new note. The card stays in the safe area, which on iPhone Duo leaves out the system column at the right edge.
private struct PDFImportPanel: View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Environment(\.dynamicTypeSize) private var typeSize
    let name: String
    let pages: Int
    let onChoose: (PDFPages.Layout?) -> Void
    private let ink=Color(uiColor:.label)
    private let explanation=Text("“Whole page” fills each page with one PDF page and turns wide ones. “With room for notes” puts each PDF page on a left page and a free lined page beside it.")
    var body: some View {
        ZStack {
            Color.black.opacity(0.3).ignoresSafeArea().accessibilityHidden(true)
            GeometryReader { geometry in
                let width=max(0,min(460,geometry.size.width-32)),stacked=typeSize.isAccessibilitySize || width<320
                ViewThatFits(in:.vertical) {card(stacked:stacked);ScrollView {card(stacked:stacked)}}
                    .frame(width:width).background(paperAppearance.color,in:RoundedRectangle(cornerRadius:16)).shadow(color:.black.opacity(0.2),radius:16,y:4)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }.padding(.vertical,16)
        }.accessibilityElement(children:.contain).accessibilityAddTraits(.isModal).accessibilityIdentifier("pdf.import.panel")
    }
    private func card(stacked: Bool) -> some View {
        VStack(spacing:16) {
            VStack(spacing:4) {
                Text("Import PDF").font(.headline).accessibilityAddTraits(.isHeader)
                Text(verbatim:name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                if pages>PDFPages.limit {
                    Text("This PDF has \(pages) pages. The first \(PDFPages.limit) are imported.").font(.subheadline).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true).accessibilityIdentifier("pdf.import.shortened")
                }
            }
            (stacked ? AnyLayout(VStackLayout(spacing:12)) : AnyLayout(HStackLayout(alignment:.top,spacing:12))) {
                choice(.wholePage,"Whole page",id:"pdf.import.wholePage")
                choice(.withNotes,"With room for notes",id:"pdf.import.withNotes")
            }.fixedSize(horizontal:false,vertical:true)
            explanation.font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            Button(role:.cancel) {onChoose(nil)} label: {Text("Cancel").frame(minWidth:88,minHeight:44).contentShape(Rectangle())}
                .keyboardShortcut(.cancelAction).accessibilityIdentifier("pdf.import.cancel")
        }.padding(20).foregroundStyle(ink).tint(ink)
    }
    private func choice(_ layout: PDFPages.Layout,_ title: LocalizedStringKey,id: String) -> some View {
        Button {onChoose(layout)} label: {
            VStack(spacing:10) {
                PDFLayoutDiagram(layout:layout,ink:ink).accessibilityHidden(true)
                Text(title).font(.body.weight(.medium)).multilineTextAlignment(.center).fixedSize(horizontal:false,vertical:true)
            }.padding(12).frame(maxWidth:.infinity,minHeight:44,maxHeight:.infinity)
            .overlay(RoundedRectangle(cornerRadius:12).stroke(ink.opacity(0.3),lineWidth:1)).contentShape(RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain).accessibilityHint(explanation).accessibilityIdentifier(id)
    }
}

/// The PDF page drawn as the choice it stands for: filling a page, or at the top of a left page with a free lined page beside it.
private struct PDFLayoutDiagram: View {
    let layout: PDFPages.Layout
    let ink: Color
    var body: some View {
        HStack(spacing:4) {
            sheet(picture:true)
            if layout == .withNotes {sheet(picture:false)}
        }
    }
    private func sheet(picture: Bool) -> some View {
        RoundedRectangle(cornerRadius:3).stroke(ink,lineWidth:1.5).frame(width:54,height:76).overlay {
            VStack(spacing:6) {
                if picture {Rectangle().fill(ink.opacity(0.7)).frame(height:layout == .wholePage ? nil : 30)}
                if layout == .withNotes {
                    ForEach(0..<(picture ? 4 : 8),id:\.self) {_ in Rectangle().fill(ink.opacity(0.45)).frame(height:1)}
                    Spacer(minLength:0)
                }
            }.padding(7)
        }
    }
}

// Most page changes are ready within a few frames. A spinner flashing for those reads as a glitch, so it waits.
private struct PreparingPage: View {
    @State private var overdue=false
    var body: some View {
        ProgressView("Preparing page").opacity(overdue ? 1 : 0).accessibilityHidden(!overdue).frame(maxWidth:.infinity,maxHeight:.infinity)
            .task {try? await Task.sleep(for:.milliseconds(400));overdue=true}
    }
}
