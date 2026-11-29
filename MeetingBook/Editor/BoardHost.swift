import SwiftUI
import MeetingBookCore

/// A board open over its page. Its working folder beside the store is the draft: the board session writes every change there, so a crash or a failed
/// save loses nothing, and the folder goes only once the board is on its page.
@MainActor struct OpenBoard {
    let pageID: UUID,elementID: UUID,start: String,folder: URL,session: BoardSession
    /// The board as its picture holds it. An unchanged board writes nothing: the encoding is not byte-stable, and each write would be a new asset and an undo step.
    let opened: Board
    /// The picture on the page was rendered on another paper than the page has now: an older build's white, or a paper changed since. Closing renders it anew.
    let repaint: Bool
    /// Folders of the boards open in this process, so a second window on the same note does not take one for a draft left by a crash.
    static var folders=Set<String>()
    /// A board tapped on the page beside the active one: it opens once that page has come forward.
    static var pending: (page: UUID,element: UUID,asked: Date)?
}

enum BoardHostError: LocalizedError {
    case newer,unreadable,draftKept
    var errorDescription: String? {
        switch self {
        case .newer: String(localized:"This board needs a newer version of MeetingBook.")
        case .unreadable: String(localized:"This board could not be read. Its picture stays on the page as it is.")
        case .draftKept: String(localized:"The draft could not be put on the page. It stays and is offered again when the board opens.")
        }
    }
}

extension EditorSession {
    /// Beside the store's folder, so restore, retention and packages never see it. A book other than the first keeps it in its own folder, which goes to the Trash with the book.
    var boardDrafts: URL { store.root.deletingLastPathComponent().appendingPathComponent(store.root.lastPathComponent+"-Boards",isDirectory:true) }
    private static let boardFrame=PageRect(x:80,y:80,width:560,height:400)
    private func boardAspect(pageID: UUID,elementID: UUID) -> CGFloat {
        let frame=drafts[pageID]?.content.images.first { $0.id == elementID }?.frame ?? Self.boardFrame
        return frame.width/frame.height
    }
    /// The light paper of the page, as the open book always shows it. The board and its picture take it, so the picture lies on the page like the paper around it.
    func paper(of page: UUID) -> UIColor { PageRenderer.paperColor(PageRenderer.paper(of:drafts[page]?.content ?? PageContent())) }
    private func render(_ board: Board,files: BoardFiles,aspect: CGFloat,page: UUID) throws -> (original: Data,preview: Data) {
        let original=try BoardDocument.write(board,files:files,aspect:aspect,paper:paper(of:page))
        // The original without its document: the page and everything that shows pages decode no more than this.
        return (original,try BoardPNG.write(png:original,format:BoardDocument.format))
    }
    /// An empty board on the active page, one undo step, opened at once. Small enough that it never counts as a picture spanning the page.
    func insertBoard() async throws {
        let page=activePageID,token=beginAssetWrite(pageID:page),id: UUID
        do {
            defer {endAssetWrite(token)}
            let png=try render(Board(),files:BoardFiles(store:BoardStore(folder:boardDrafts),key:nil),aspect:Self.boardFrame.width/Self.boardFrame.height,page:page)
            id=try await placeBoard(pageID:page,elementID:nil,start:nil,original:png.original,preview:png.preview,completingAssetToken:token)
        }
        try await openBoard(id)
    }
    /// Opens the board behind a picture on the active page. A picture whose board this build cannot read stays closed and untouched.
    func openBoard(_ id: UUID) async throws {
        guard board == nil,!isUnavailable else {return}
        try await leave()
        let page=activePageID
        guard let element=drafts[page]?.content.images.first(where: { $0.id == id }) else {return}
        // Opened as it is now, the board would hide such a draft and a later close would leave it behind; the user decides first.
        guard staleDrafts(of:id).isEmpty else {boardChoice=id;return}
        let data=try await store.assets.read(hash:element.assetHash)
        guard let document=BoardDocument.read(data) else { throw (BoardPNG.format(in:data) ?? 0)>BoardDocument.format ? BoardHostError.newer : BoardHostError.unreadable }
        let folder=boardDrafts.appendingPathComponent("\(snapshot.note.id)_\(page)_\(id)_\(element.assetHash)",isDirectory:true)
        // Another window may hold this board open. Two editors on one draft folder would lose the pictures of whichever closes last.
        guard !OpenBoard.folders.contains(folder.lastPathComponent) else {return}
        let work=BoardStore(folder:folder)
        for file in document.files.values {work.addImage(file,for:nil)}
        // Waits for the files above, which the paper reads from disk as soon as it shows them.
        let draft=try? work.load(nil)
        // A second tap may have opened it while this one waited.
        guard board == nil else {return}
        if draft != nil {boardNotice=String(localized:"Unsaved changes on this board were restored.")}
        // The board's own switch draws with the Pencil only when off, so it starts from what a finger does on the page: on the Duo, without a Pencil, it draws.
        let session=BoardSession(board:draft ?? document.board,store:work);session.fingerDraws=PageCanvasController.fingerDraws(mode:.drawing);session.paper=paper(of:page)
        OpenBoard.folders.insert(folder.lastPathComponent)
        board=OpenBoard(pageID:page,elementID:id,start:element.assetHash,folder:folder,session:session,opened:BoardSession(board:document.board).board,repaint:document.paper != BoardDocument.hex(paper(of:page)))
    }
    /// Puts the board and a fresh rendering into its element as one page edit. A failure throws its reason and leaves the board open with its draft.
    func closeBoard() async throws {
        guard let open=board else {return}
        let changed=open.session.board != open.opened
        if changed || open.repaint,let files=open.session.files {
            // Taken before the rendering, so nothing can save or switch the book in between.
            let token=beginAssetWrite(pageID:open.pageID);defer {endAssetWrite(token)}
            do {
                let png=try render(open.session.board,files:files,aspect:boardAspect(pageID:open.pageID,elementID:open.elementID),page:open.pageID)
                try await placeBoard(pageID:open.pageID,elementID:open.elementID,start:open.start,original:png.original,preview:png.preview,completingAssetToken:token)
            } catch {
                // A new picture for the paper alone must never keep an unchanged board open; its old picture stays.
                if changed {throw error}
            }
        }
        board=nil;OpenBoard.folders.remove(open.folder.lastPathComponent)
        BoardStore.writes.async {try? FileManager.default.removeItem(at:open.folder)}
    }
    /// Leaves a board that cannot be saved now, such as a page changed on another device meanwhile. Its draft stays and comes back
    /// when the board opens again or, after the next launch, beside a picture that changed.
    func leaveBoardKeepingDraft() {
        guard let open=board else {return}
        board=nil;OpenBoard.folders.remove(open.folder.lastPathComponent)
    }
    /// Changed drafts of a board on the active page made from another picture than the one it shows now, as after an undo or a sync.
    private func staleDrafts(of id: UUID) -> [URL] {
        let prefix="\(snapshot.note.id)_\(activePageID)_\(id)_"
        guard let current=drafts[activePageID]?.content.images.first(where: { $0.id == id })?.assetHash else {return []}
        // A board just closed is still being removed on the queue; read before that and it looks like a draft.
        BoardStore.writes.sync {}
        return ((try? FileManager.default.contentsOfDirectory(at:boardDrafts,includingPropertiesForKeys:nil)) ?? []).filter {
            $0.lastPathComponent.hasPrefix(prefix) && $0.lastPathComponent != prefix+current && !OpenBoard.folders.contains($0.lastPathComponent)
                && FileManager.default.fileExists(atPath:BoardStore(folder:$0).root(nil).appendingPathComponent("board.json").path)
        }
    }
    /// The user's answer for a board with such drafts: they go beside it on the page as boards of their own, or they go. Then the board opens as it is now.
    func resolveBoardDrafts(of id: UUID,keep: Bool) async throws {
        boardChoice=nil
        for folder in staleDrafts(of:id) {
            if !keep {BoardStore.writes.async {try? FileManager.default.removeItem(at:folder)};continue}
            guard await placeDraft(folder,page:activePageID,element:id,start:String(folder.lastPathComponent.split(separator:"_")[3])) else {throw BoardHostError.draftKept}
        }
        BoardStore.writes.sync {}
        try await openBoard(id)
    }
    /// Puts a draft on its page, or the last one, as a new board beside the picture it came from. What fails stays on disk to be tried again.
    private func placeDraft(_ folder: URL,page: UUID,element: UUID,start: String) async -> Bool {
        let work=BoardStore(folder:folder)
        guard let draft=try? work.load(nil),let target=drafts[page] != nil ? page : snapshot.note.pageIDs.last else {return false}
        let token=beginAssetWrite(pageID:target);defer {endAssetWrite(token)}
        guard let png=try? render(draft,files:BoardFiles(store:work,key:nil),aspect:boardAspect(pageID:target,elementID:element),page:target),
              (try? await placeBoard(pageID:target,elementID:element,start:start,original:png.original,preview:png.preview,completingAssetToken:token)) != nil else {return false}
        BoardStore.writes.async {try? FileManager.default.removeItem(at:folder)}
        return true
    }
    /// Drafts of this note left by a crash. One whose element still shows the picture it started from waits for that board to open; any other
    /// goes on its page, or the last one, as a new board.
    func recoverBoards() async {
        guard !recoveredBoards else {return}
        recoveredBoards=true
        for folder in (try? FileManager.default.contentsOfDirectory(at:boardDrafts,includingPropertiesForKeys:nil)) ?? [] where !OpenBoard.folders.contains(folder.lastPathComponent) {
            let parts=folder.lastPathComponent.split(separator:"_").map(String.init)
            guard parts.count == 4,parts[0] == snapshot.note.id.uuidString,let page=UUID(uuidString:parts[1]),let element=UUID(uuidString:parts[2]) else {continue}
            let work=BoardStore(folder:folder)
            // Opened and left unchanged; nothing to keep.
            guard FileManager.default.fileExists(atPath:work.root(nil).appendingPathComponent("board.json").path) else {BoardStore.writes.async {try? FileManager.default.removeItem(at:folder)};continue}
            guard drafts[page]?.content.images.contains(where: { $0.id == element && $0.assetHash == parts[3] }) != true,await placeDraft(folder,page:page,element:element,start:parts[3]) else {continue}
            boardNotice=String(localized:"A board with unsaved changes was put back on the page.")
        }
    }
}

/// The board full screen over the notebook, light whatever the book shows. A save that fails keeps it open and says why.
struct BoardCover: View {
    @Environment(\.notebookCovered) private var notebookCovered
    let session: EditorSession
    let open: OpenBoard
    @State private var failure: String?
    @State private var saving=false
    var body: some View {
        BoardView(session:open.session) {close()}
            .disabled(saving)
            .alert("Board not saved",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})) {
                Button("Keep editing",role:.cancel) {}
                Button("Close and keep draft") {session.leaveBoardKeepingDraft()}
            } message: {Text(failure ?? "")}
            .alert("Board",isPresented:Binding(get:{session.boardNotice != nil && failure == nil},set:{if !$0 {session.boardNotice=nil}})) {Button("OK",role:.cancel) {}} message: {Text(session.boardNotice ?? "")}
            .environment(\.colorScheme,.light)
            // The closed book covers the board and keeps it; the pen palette, the keyboard and a sheet of the board would stay above the cover.
            .onChange(of:notebookCovered) {_,covered in if covered {open.session.settle();open.session.dismissSheet()}}
    }
    private func close() {
        saving=true
        Task {do {try await session.closeBoard()} catch {failure=error.localizedDescription};saving=false}
    }
}
