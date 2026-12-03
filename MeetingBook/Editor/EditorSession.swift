import Foundation
import Observation
import MeetingBookCore

@MainActor @Observable final class EditorSession {
    enum Mode: String, CaseIterable { case reading, typing, drawing, selecting }
    enum SaveState: Equatable { case saved, dirty, saving, failed(String), conflict }
    struct Draft { var content: PageContent;var generation: UInt64=0;var state: SaveState = .saved;var markedText=false }
    struct Preview { let snapshot: NoteSnapshot;let contents: [UUID:PageContent];let reason: RevisionReason;let generations: [UUID:UInt64] }
    struct DraftLease: Sendable { let pageID: UUID;let baseRevisionID: UUID;let generation: UInt64;let content: PageContent }
    private struct Action {
        let before: NoteSnapshot;let after: NoteSnapshot
        var beforeSelection: TextSelection?;var afterSelection: TextSelection?
    }
    #if DEBUG
    var lastPaginationMS:Double?
    #endif
    let store: NotebookStore
    private(set) var snapshot: NoteSnapshot { didSet {refreshProtection()} }
    private(set) var drafts: [UUID:Draft] { didSet {refreshProtection()} }
    private(set) var activePageID: UUID
    // Every change of mode ends a choice made while reading unless it leads to Select mode, also where the mode is set without setMode.
    private(set) var mode: Mode = .reading { didSet { if mode != .selecting { chosenWhileReading=false } } }
    private(set) var isUnavailable=false
    var largerReadingView=false
    /// A picture tapped or held in reading is moved in Select mode; letting it go returns to reading. Any other mode ends it.
    var chosenWhileReading=false
    /// Whether the page is drawn in the larger reading view. A picture chosen while reading keeps that scale, so choosing it does not make the page jump.
    var enlarged: Bool { (mode == .reading || chosenWhileReading) && largerReadingView }
    /// How far the reader has pinched into the page; 1 shows the whole page. Not saved, and a page change starts at 1 again.
    var zoom: CGFloat=1
    var selectedElementID: UUID?
    struct TextSelection {let pageID: UUID;let blockID: UUID;let range: NSRange}
    @ObservationIgnored var textSelection: TextSelection?
    @ObservationIgnored var pendingTextSelection: TextSelection?
    /// The page whose ink and images the live canvas has finished loading; a turn snapshot waits for it before it gives way.
    @ObservationIgnored var loadedPageID: UUID?
    var activeRegionID: UUID?
    var selectedFontVersionID: UUID?
    var textDefaults=TextDefaults()
    private(set) var pendingAssetWrites: [UUID:UUID]=[:]
    /// Session-owned publication epochs also invalidate receipts held by old controllers.
    private var assetEpochs: [UUID:UInt64]=[:]
    private var assetWriteEpochs: [UUID:UInt64]=[:]
    /// The board open over this note. Its page counts as leased, so sync, restore and a book switch leave the page alone until the board is saved.
    var board: OpenBoard? { didSet {refreshProtection()} }
    /// Asset hashes that page loads found to be boards.
    var boardAssets=Set<String>()
    /// Said once on screen: a draft came back after a crash or a failed save.
    var boardNotice: String?
    /// A board with a draft of an earlier state of it. It opens once the user says what becomes of the draft.
    var boardChoice: UUID?
    @ObservationIgnored var recoveredBoards=false
    /// The eraser instead of the pen. Erase in the mode menu sets it, and so does a choice in the system palette.
    var erasing=false
    private var activeStroke=false
    var strokeActive:Bool {
        get {activeStroke}
        set {store.protection.locked {activeStroke=newValue;refreshProtection()}}
    }
    var navigationLocked=false
    var retainsTypingFocusDuringTurn=false
    private(set) var busy=false
    /// True while the autosave writes the drafts to the store. Nothing on the page changes then, so the pen may go on drawing.
    /// A save that another operation runs first (clear, remove, insert) keeps the pen still: that operation reads the drafts right after it.
    private(set) var savingDrafts=false
    private var textCommitTask: Task<Void,Error>?
    private struct Pagination {
        let pageID: UUID
        let blockID: UUID
        var continuationIDs: [UUID]=[]
        var undoIndex: Int?
    }
    private var pagination: Pagination? {didSet {refreshProtection()}}
    @ObservationIgnored private var textCommitWaiters: [UUID:CheckedContinuation<Void,Error>]=[:]
    private(set) var frozenPageIDs: Set<UUID>=[]
    private(set) var errorMessage: String?
    private(set) var versions: [FontVersion]=[]
    private var history: [Action]=[] { didSet {refreshProtection()} }
    @ObservationIgnored private var storageLease: StorageLease?
    @ObservationIgnored private var publicationLeases:[UUID:StorageLease]=[:]
    private var cursor=0
    /// Inside `oneUndoStep`: false until its first step is recorded, then true. nil outside.
    @ObservationIgnored private var joining: Bool?
    private var retainedHeads: [UUID:UUID]=[:]
    @ObservationIgnored var didCommit: ((NoteSnapshot) -> Void)?
    @ObservationIgnored private var autosave: Task<Void,Never>?
    /// An open board covers its page, so the book's undo waits until it is closed.
    var canUndo: Bool { cursor>0 && !busy && board == nil }
    var canRedo: Bool { cursor<history.count && !busy && board == nil }
    private var activeTextSelection: TextSelection? {
        guard mode == .typing,let textSelection,selectedElementID == textSelection.blockID,activePageID == textSelection.pageID else {return nil}
        return textSelection
    }
    var activeContent: PageContent { drafts[activePageID]!.content }
    var saveState: SaveState { drafts[activePageID]?.state ?? .saved }
    /// A dirty/marked/stroking page is leased by this window and must never be replaced by sync.
    var leasedPageIDs: Set<UUID> { Set(drafts.filter { $0.value.state != .saved || $0.value.markedText }.keys).union(strokeActive ? [activePageID] : []).union(pagination.map {[$0.pageID]+$0.continuationIDs} ?? []).union(board.map {[$0.pageID]} ?? []) }
    var draftLeases: [DraftLease] {
        snapshot.pages.compactMap { page in
            guard leasedPageIDs.contains(page.id),let draft=drafts[page.id] else { return nil }
            return DraftLease(pageID:page.id,baseRevisionID:page.currentRevisionID,generation:draft.generation,content:draft.content)
        }
    }
    var draftSnapshot: NoteSnapshot {
        NoteSnapshot(note:snapshot.note,pages:snapshot.pages.map { page in var p=page;p.content=drafts[p.id]?.content ?? p.content;return p })
    }
    func beginAssetWrite(pageID: UUID) -> UUID { let token=UUID();publicationLeases[token]=store.protection.retain(draftPages:[pageID],blocksCollection:true);pendingAssetWrites[token]=pageID;assetWriteEpochs[token]=assetEpochs[pageID,default:0];return token }
    func endAssetWrite(_ token: UUID) { publicationLeases.removeValue(forKey:token);pendingAssetWrites.removeValue(forKey:token);assetWriteEpochs.removeValue(forKey:token) }
    var hasCurrentAssetWrites: Bool { pendingAssetWrites.contains { assetWriteEpochs[$0.key] == assetEpochs[$0.value,default:0] } }
    func completeDrawingWrite(_ token: UUID, hash: String) -> Bool {
        guard let id=pendingAssetWrites[token],assetWriteEpochs[token] == assetEpochs[id,default:0],var content=drafts[id]?.content else { return false }
        guard content.drawingAssetHash != hash else { return true }
        content.drawingAssetHash=hash;setDraft(content,pageID:id);return true
    }
    init(store: NotebookStore, snapshot: NoteSnapshot,lease: StorageLease? = nil) {
        precondition(!snapshot.pages.isEmpty)
        self.store=store;self.snapshot=snapshot;activePageID=snapshot.pages[0].id
        drafts=Dictionary(uniqueKeysWithValues:snapshot.pages.map { ($0.id,Draft(content:$0.content)) })
        retainedHeads=Dictionary(uniqueKeysWithValues:snapshot.pages.map { ($0.id,$0.currentRevisionID) })
        storageLease=lease ?? store.protection.retain();refreshProtection()
    }
    private func refreshProtection() {
        let pages=snapshot.pages+history.flatMap{$0.before.pages+$0.after.pages}
        let hashes=pages.reduce(into:Set<String>()){$0.formUnion($1.content.assetHashes)}.union(drafts.values.reduce(into:Set<String>()){$0.formUnion($1.content.assetHashes)})
        storageLease?.update(hashes:hashes,revisions:Set(pages.map(\.currentRevisionID)),draftPages:leasedPageIDs,remotePages:Set(history.flatMap{$0.before.pages+$0.after.pages}.map(\.id)))
    }
    func loadFonts() async {
        textDefaults=await store.preferences().textDefaults ?? TextDefaults()
        selectedFontVersionID=textDefaults.fontVersionID
        let published: [FontVersion]
        do {published=try await store.fontVersions()} catch {errorMessage=error.localizedDescription;return}
        let service=PersonalFontService(assets:store.assets)
        for version in published {
            do { try await service.register(version:version) }
            catch { errorMessage=error.localizedDescription }
        }
        versions=published
    }
    func setMode(_ mode: Mode) async throws {
        guard !isUnavailable || mode == .reading else {throw NotebookError.notFound}
        if mode == .drawing && self.mode != .drawing { try await leave() }
        self.mode=mode
        // Back in drawing mode the pen draws: an eraser left on would rub out the first stroke.
        if mode != .drawing { erasing=false }
    }
    func setBookmark(pageID: UUID,value: Bool) async throws {
        try await store.setBookmark(pageID:pageID,value:value)
        if let index=snapshot.pages.firstIndex(where:{$0.id==pageID}) { var pages=snapshot.pages;pages[index].bookmark=value;snapshot=NoteSnapshot(note:snapshot.note,pages:pages) }
    }
    func select(pageID: UUID) {
        guard !strokeActive, drafts[pageID] != nil else { return }
        activePageID=pageID;selectedElementID=nil;activeRegionID=nil;pendingTextSelection=nil
        // A picture chosen while reading belongs to its page; elsewhere the reader reads again, not Select mode with nothing chosen.
        if chosenWhileReading { mode = .reading }
    }
    func setDraft(_ content: PageContent, pageID: UUID, markedText: Bool = false) {
        store.protection.locked {
            guard var draft=drafts[pageID] else { return }
            draft.content=content;draft.generation &+= 1;draft.state = isUnavailable ? .conflict : .dirty;draft.markedText=markedText;drafts[pageID]=draft
            autosave?.cancel()
            guard !markedText,!isUnavailable else { return }
            autosave=Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(500));try Task.checkCancellation();try await self?.flush(keepingInk:true) }
                catch is CancellationError {} catch { self?.errorMessage=error.localizedDescription }
            }
        }
    }
    func flush(keepingInk: Bool = false) async throws {
        if isUnavailable {if !leasedPageIDs.isEmpty {throw NotebookError.revisionConflict};return}
        if let task=textCommitTask {try await task.value}
        if let pending=pagination {try await commitText(blockID:pending.blockID,pageID:pending.pageID)}
        guard pagination == nil else {throw NotebookError.revisionConflict}
        guard !busy,!strokeActive,!hasCurrentAssetWrites else { throw EditorOperationError.inProgress }
        let dirty=drafts.filter { $0.value.state != .saved && !$0.value.markedText }
        guard !dirty.isEmpty else { return }
        #if DEBUG
        let paginationStart=ContinuousClock.now
        #endif
        for (id,draft) in dirty {
            for block in draft.content.textBlocks {
                if try paginationChunks(block:block,content:draft.content,pageID:id).count>1 {
                    try await commitText(blockID:block.id,pageID:id);try await flush(keepingInk:keepingInk);return
                }
            }
        }
        #if DEBUG
        let paginationDuration=paginationStart.duration(to:.now).components
        lastPaginationMS=Double(paginationDuration.seconds)*1000+Double(paginationDuration.attoseconds)/1e15
        #endif
        let changes=dirty.map { NoteChange.update(pageID:$0.key,content:$0.value.content,reason:.edit) }
        savingDrafts=keepingInk;defer { savingDrafts=false }
        try await perform(changes)
    }
    func leave() async throws {
        guard !strokeActive,!drafts.values.contains(where: \.markedText) else { throw NotebookError.revisionConflict }
        while !pendingAssetWrites.isEmpty || busy { try await Task.sleep(for:.milliseconds(10)) }
        try await flush()
    }
    private func perform(_ changes: [NoteChange], recordUndo: Bool = true, basis: NoteSnapshot? = nil, importedFonts: [FontVersion] = [], completingAssetToken: UUID? = nil, continuingPagination: Bool = false) async throws {
        guard pagination == nil || continuingPagination else {throw EditorOperationError.inProgress}
        guard !busy,!strokeActive,!pendingAssetWrites.contains(where: { $0.key != completingAssetToken && assetWriteEpochs[$0.key] == assetEpochs[$0.value,default:0] }) else { throw EditorOperationError.inProgress }
        guard !drafts.values.contains(where: \.markedText) else { throw NotebookError.revisionConflict }
        for change in changes { assetEpochs[change.pageID,default:0] &+= 1 }
        let before=basis ?? snapshot
        let beforeSelection=clampedSelection(activeTextSelection,in:before)
        var edit=NoteEditTransaction(snapshot:before,changes:changes)
        edit.importedFonts=importedFonts
        for change in changes {
            if case .restore=change { edit.expectedRevisionIDs[change.pageID]=retainedHeads[change.pageID] }
        }
        let generations=drafts.mapValues(\.generation)
        busy=true;errorMessage=nil
        for change in changes where drafts[change.pageID] != nil { drafts[change.pageID]?.state = .saving }
        var completion:Result<Void,Error> = .success(())
        defer {
            busy=false
            let waiters=textCommitWaiters.values;textCommitWaiters=[:]
            for waiter in waiters {waiter.resume(with:completion)}
        }
        do {
            let receipt=try await store.commit(edit)
            snapshot=receipt.snapshot
            let touched=Set(changes.map(\.pageID))
            for page in receipt.snapshot.pages {
                retainedHeads[page.id]=page.currentRevisionID
                if drafts[page.id] != nil && !touched.contains(page.id) { continue }
                if let draft=drafts[page.id],draft.generation != generations[page.id] { drafts[page.id]?.state = .dirty }
                else { drafts[page.id]=Draft(content:page.content,generation:generations[page.id] ?? 0) }
            }
            for id in receipt.removedPageIDs { drafts.removeValue(forKey:id) }
            if drafts[activePageID] == nil {
                // Stay beside the removed page; page 1 would throw the reader back to the start of the note.
                let index=before.note.pageIDs.firstIndex(of:activePageID) ?? 0,ids=snapshot.note.pageIDs
                activePageID=ids[min(max(index-1,0),ids.count-1)];selectedElementID=nil
            }
            if recordUndo {
                let afterSelection=clampedSelection(activeTextSelection,in:receipt.snapshot)
                if joining == true,cursor == history.count,let last=history.last { history[cursor-1]=Action(before:last.before,after:receipt.snapshot,beforeSelection:last.beforeSelection,afterSelection:afterSelection) }
                else {
                    history=Array(history.prefix(cursor));history.append(Action(before:before,after:receipt.snapshot,beforeSelection:beforeSelection,afterSelection:afterSelection))
                    if history.count>100 { history.removeFirst(history.count-100) };cursor=history.count;if joining != nil { joining=true }
                }
            }
            didCommit?(receipt.snapshot)
        } catch {
            completion = .failure(error)
            errorMessage=error.localizedDescription
            for change in changes where drafts[change.pageID] != nil {
                drafts[change.pageID]?.state = (error as? NotebookError == .revisionConflict) ? .conflict : .failed(error.localizedDescription)
            }
            throw error
        }
    }
    func insert(templates: [TemplateInstance], after: UUID?) async throws {
        // A page inserted beside the current one continues its paper, ink, size and ruling instead of the model defaults.
        try await insert(contents:templates.map { var content=PageContent();content.template=$0;content.version=activeContent.version;content.style=activeContent.style;if !$0.supportsPaperRuling {content.style.ruling=nil};return content },after:after)
    }
    /// Returns the first of the inserted pages.
    @discardableResult func insert(contents: [PageContent], after: UUID?) async throws -> UUID? {
        try await flush();var anchor=after;var changes: [NoteChange]=[];var first: UUID?
        for content in contents {
            try content.validate()
            let id=UUID();changes.append(.insert(id:id,content:content,after:anchor));anchor=id;first=first ?? id
        }
        try await perform(changes)
        return first
    }
    func paste(content: PageContent, fonts: [FontVersion] = [],completingAssetToken: UUID? = nil) async throws {
        let anchor:UUID
        if let token=completingAssetToken {
            guard let page=pendingAssetWrites[token],assetWriteEpochs[token]==assetEpochs[page,default:0] else {throw NotebookError.revisionConflict};anchor=page
        } else {try await flush();anchor=activePageID}
        let service=PersonalFontService(assets:store.assets)
        for font in fonts { try await service.register(version:font) }
        for block in content.textBlocks { try TextBlockView(block:block,content:content,versions:versions+fonts).validateVisibleContent() }
        try await perform([.insert(id:UUID(),content:content,after:anchor)],importedFonts:fonts,completingAssetToken:completingAssetToken)
    }
    func importImage(completingAssetToken token: UUID,offset: Int=0,load: () async throws -> Data?) async throws {
        defer { endAssetWrite(token) }
        try Task.checkCancellation()
        if let data=try await load() { try Task.checkCancellation();try await importImage(data,completingAssetToken:token,offset:offset) }
    }
    /// Text typed while a picture file was written is saved first, as a step of undo of its own. The save counts the page's epoch up, so the own token is renewed.
    private func saveTyping(on pageID: UUID,token: UUID) async throws {
        // Text that outgrew its block goes on to new pages first, as commitText does it. Saved whole, its last rows lay beyond the block, cut off.
        if pagination == nil,let draft=drafts[pageID],draft.state != .saved,!draft.markedText,
           let block=try draft.content.textBlocks.first(where: {try paginationChunks(block:$0,content:draft.content,pageID:pageID).count>1}) {
            try await paginate(blockID:block.id,pageID:pageID,completingAssetToken:token)
            if pagination == nil {return try await saveTyping(on:pageID,token:token)}
        }
        while assetWriteEpochs[token] == assetEpochs[pageID,default:0],let draft=drafts[pageID],draft.state != .saved,!draft.markedText {
            try await perform([.update(pageID:pageID,content:draft.content,reason:.edit)],completingAssetToken:token)
            assetWriteEpochs[token]=assetEpochs[pageID,default:0]
        }
    }
    /// `offset` counts the pictures inserted together before this one; each steps down and right, so none hides the one before.
    func importImage(_ data: Data,completingAssetToken: UUID? = nil,offset: Int=0) async throws {
        let token=completingAssetToken ?? beginAssetWrite(pageID:activePageID)
        defer { if completingAssetToken == nil { endAssetWrite(token) } }
        guard let pageID=pendingAssetWrites[token],assetWriteEpochs[token] == assetEpochs[pageID,default:0] else { throw NotebookError.revisionConflict }
        let imported=try await ImageImportService(assets:store.assets).importData(data)
        try await saveTyping(on:pageID,token:token)
        guard assetWriteEpochs[token] == assetEpochs[pageID,default:0],var content=drafts[pageID]?.content else { throw NotebookError.revisionConflict }
        content.prepareForEditing()
        // A small picture keeps its size; blown up to the page width it would be a blur over the text.
        let shift=24*Double(min(max(offset,0),9)),scale=min(1,(608-shift)/Double(imported.width),(600-shift)/Double(imported.height))
        var image=ImageElement(frame:.init(x:56+shift,y:64+shift,width:Double(imported.width)*scale,height:Double(imported.height)*scale),zIndex:(content.textBlocks.map(\.zIndex)+content.images.map(\.zIndex)).max().map { $0+1 } ?? 0,assetHash:imported.assetHash,altText:"")
        image.previewAssetHash=imported.previewAssetHash;content.images.append(image)
        try await perform([.update(pageID:pageID,content:content,reason:.edit)],completingAssetToken:token)
    }
    /// One page edit puts a board's rendering on its page: the element that still shows `start` takes the new hashes and keeps frame, layer and alt text.
    /// Without one (a new board, or the element gone or changed meanwhile) the board goes on as a new picture, on the last page if its own is gone: a board is never dropped.
    @discardableResult func placeBoard(pageID: UUID,elementID: UUID?,start: String?,original: Data,preview: Data,completingAssetToken token: UUID) async throws -> UUID {
        let stagedOriginal=try await store.assets.stage(data:original),stagedPreview=try await store.assets.stage(data:preview)
        let originalHash=try await store.assets.finalize(stagedOriginal),previewHash=try await store.assets.finalize(stagedPreview)
        try await saveTyping(on:pageID,token:token)
        guard let page=drafts[pageID] != nil ? pageID : snapshot.note.pageIDs.last,var content=drafts[page]?.content else { throw NotebookError.notFound }
        content.prepareForEditing()
        let old=content.images.first { $0.id == elementID }
        var id: UUID
        if let index=content.images.firstIndex(where: { $0.id == elementID && $0.assetHash == start }) {
            content.images[index].assetHash=originalHash;content.images[index].previewAssetHash=previewHash;id=content.images[index].id
        } else {
            // Beside the element it came from, so both stay in sight.
            let frame=old.map { PageRect(x:min($0.frame.x+24,720-$0.frame.width),y:min($0.frame.y+24,1000-$0.frame.height),width:$0.frame.width,height:$0.frame.height) } ?? PageRect(x:80,y:80,width:560,height:400)
            var image=ImageElement(frame:frame,zIndex:(content.textBlocks.map(\.zIndex)+content.images.map(\.zIndex)).max().map { $0+1 } ?? 0,assetHash:originalHash,altText:old?.altText ?? "")
            image.previewAssetHash=previewHash;content.images.append(image);id=image.id
        }
        try await perform([.update(pageID:page,content:content,reason:.edit)],completingAssetToken:token)
        return id
    }
    /// One page edit turns a picture by `degrees` clockwise: both files are baked anew from the original it carries, with the look it has, and the frame becomes the turned box around the same centre.
    /// Saved first, so a move just made stays an undo step of its own. A board never turns. Each bake gives back the stored picture and the style its file names now, with the width the look is drawn for.
    @discardableResult func rotateImage(_ id: UUID,by degrees: Double) async throws -> (hash: String,style: PictureStyle)? { try await bakeImage(id) { try PictureRotation.bake($0,by:degrees,frame:$1,stretch:$2) } }
    /// One page edit gives a picture a frame line, corners, a shadow or an opacity as the board gives an image, baked the same way; the frame makes room for the shadow around the same centre.
    @discardableResult func formatImage(_ id: UUID,style: PictureStyle) async throws -> (hash: String,style: PictureStyle)? {
        do { return try await bakeImage(id) { try PictureRotation.bake($0,by:0,style:style,frame:$1,stretch:$2) } } catch PictureRotation.Refusal.tooLarge { throw PictureRotation.Refusal.tooLargeToFormat }
    }
    /// One page edit gives a picture the box a finger scaled it to and bakes its look anew at that size, so the frame line, corners and shadow have their size in points again, as on the board. The canvas asks for it only once a pull leaves `PictureRotation.lookBand`.
    @discardableResult func resizeImage(_ id: UUID,to frame: PageRect) async throws -> (hash: String,style: PictureStyle)? {
        do { return try await bakeImage(id,to:frame) { try PictureRotation.bake($0,by:0,frame:$1,stretch:$2) } } catch PictureRotation.Refusal.tooLarge { throw PictureRotation.Refusal.tooLargeToFormat }
    }
    /// `bake` gets the stored picture, the box to bake for in points and that box's width over the width the picture's look was drawn for.
    private func bakeImage(_ id: UUID,to wanted: PageRect?=nil,_ bake: @escaping @Sendable (Data,CGSize,Double) throws -> PictureRotation.Baked) async throws -> (hash: String,style: PictureStyle)? {
        // Taken before the flush awaits: a page turned meanwhile would be another page.
        let pageID=activePageID
        // A save that is running ends by itself; a move or a pull within the band leaves one behind half a second later.
        // So does another picture file being written, but a photo may load from iCloud for minutes: after five seconds the flush refuses it as before.
        var waits=500
        while busy || hasCurrentAssetWrites && waits>0 { if !busy { waits -= 1 };try await Task.sleep(for:.milliseconds(10)) }
        try await flush()
        let token=beginAssetWrite(pageID:pageID);defer { endAssetWrite(token) }
        guard let element=drafts[pageID]?.content.images.first(where: { $0.id == id }) else { return nil }
        let start=element.assetHash,box=wanted ?? element.frame,size=CGSize(width:box.width,height:box.height),png=try await store.assets.read(hash:start)
        guard BoardPNG.format(in:png) == nil else { return nil }
        // The shadow's share of the box counts from the width the look was drawn for: a pull within the band, or an older version, scaled the frame without a bake.
        let stretch=box.width/(PictureRotation.style(in:png)?.bw ?? element.frame.width)
        let baked=try await Task.detached { try bake(png,size,stretch) }.value
        guard wanted != nil || baked.angle != baked.from || baked.style != baked.was.look else { return nil }
        let original=try await store.assets.stage(data:baked.original),preview=try await store.assets.stage(data:baked.preview)
        let originalHash=try await store.assets.finalize(original),previewHash=try await store.assets.finalize(preview)
        try await saveTyping(on:pageID,token:token)
        guard assetWriteEpochs[token] == assetEpochs[pageID,default:0],var content=drafts[pageID]?.content else { throw NotebookError.revisionConflict }
        content.prepareForEditing()
        guard let index=content.images.firstIndex(where: { $0.id == id && $0.assetHash == start }) else { throw NotebookError.revisionConflict }
        let old=wanted ?? content.images[index].frame
        let frame=PictureRotation.frame(CGRect(x:old.x,y:old.y,width:old.width,height:old.height),size:baked.size,from:baked.from,to:baked.angle,padFrom:baked.padFrom,padTo:baked.style.padding)
        content.images[index].assetHash=originalHash;content.images[index].previewAssetHash=previewHash
        content.images[index].frame = .init(x:frame.minX,y:frame.minY,width:frame.width,height:frame.height)
        try await perform([.update(pageID:pageID,content:content,reason:.edit)],completingAssetToken:token)
        return (originalHash,PictureRotation.style(in:baked.preview) ?? baked.style)
    }
    func setAltText(_ text: String) {
        var content=activeContent
        guard text.utf8.count<=10000,let index=content.images.firstIndex(where: { $0.id == selectedElementID }) else { return }
        content.images[index].altText=text;setDraft(content,pageID:activePageID)
    }
    func removeSelectedImage() {
        var content=activeContent
        guard let id=selectedElementID,content.images.contains(where: { $0.id == id }) else { return }
        content.images.removeAll { $0.id == id };setDraft(content,pageID:activePageID);selectedElementID=nil
    }
    func remove(pageID: UUID) async throws { try await flush();try await perform([.remove(pageID:pageID)]) }
    /// The page takes the place of the target: before it when moved back, after it when moved forward. A target outside this note changes nothing.
    func move(pageID: UUID, to target: UUID) async throws {
        try await flush();let ids=snapshot.note.pageIDs
        guard pageID != target,let from=ids.firstIndex(of:pageID),let to=ids.firstIndex(of:target) else { return }
        try await perform([.move(pageID:pageID,after:from<to ? target : to == 0 ? nil : ids[to-1])])
    }
    func clear(pageID: UUID) async throws {
        try await flush();guard var content=drafts[pageID]?.content else { throw NotebookError.notFound }
        content.textBlocks=[];content.images=[];content.drawingAssetHash=nil
        try await perform([.update(pageID:pageID,content:content,reason:.clear)])
    }
    /// The page with the date as typed text on its first free line: the uppermost writing region, below a picture standing at its top.
    /// A block that begins on that line gets the date as a line of its own above its text, as long as the date keeps to one row there and the text still fits in the block; otherwise the date passes to the next line.
    /// A one-line field already written, or too narrow for the date, passes to the next region.
    /// Where pictures lie over every line, as on an imported PDF page, the date goes on the first line over the picture. Nil on a full page.
    func dated(_ page: PageContent,with date: String) -> PageContent? { dateLine(page,date:date,removing:false,overPictures:Self.pictured(page)) }
    /// The page without the date on the line "Add date" writes to, or nil when that line holds none. A date written anywhere else is the user's own text,
    /// except on a page that pictures fill: there the date may have been moved, and a block that begins with a date is the page's date.
    func undated(_ page: PageContent) -> PageContent? { dateLine(page,date:Date.now.formatted(date:.long,time:.omitted),removing:true,overPictures:Self.pictured(page)) }
    /// Whether pictures leave no line free, by the rule that keeps the date off a picture. A page with a free line never takes the date over a picture.
    static func pictured(_ page: PageContent) -> Bool {
        page.template.writingRegions.allSatisfy { region in region.baselines.allSatisfy { line in page.images.contains { $0.frame.x<region.frame.x+region.frame.width && $0.frame.x+$0.frame.width>region.frame.x && line>$0.frame.y && line<$0.frame.y+$0.frame.height+PageCanvasController.lineHeadroom } } }
    }
    private func dateLine(_ page: PageContent,date: String,removing: Bool,overPictures: Bool) -> PageContent? {
        var content=page;content.prepareForEditing()
        func without(_ index: Int) -> PageContent {
            let block=content.textBlocks[index],first=block.text.prefix { $0 != "\n" }
            if first.endIndex == block.text.endIndex {
                content.textBlocks.remove(at:index)
                // The blocks the date had cut short get their room back.
                for i in content.textBlocks.indices where content.textBlocks[i].writingRegionID == block.writingRegionID && abs(content.textBlocks[i].frame.y+content.textBlocks[i].frame.height-block.frame.y)<0.5 { content.textBlocks[i].frame.height += block.frame.height }
            } else { content.textBlocks[index].text=String(block.text[block.text.index(after:first.endIndex)...]) }
            return content
        }
        // On a page that pictures fill, a block that begins with a date is the page's date wherever a finger moved it since. Text a higher picture hides does not count.
        if overPictures,let index=content.textBlocks.indices.filter({ index in
            let block=content.textBlocks[index]
            return Self.isDate(block.text.prefix { $0 != "\n" }) && !content.images.contains { $0.zIndex>block.zIndex && $0.frame.x<block.frame.x+block.frame.width && $0.frame.x+$0.frame.width>block.frame.x && $0.frame.y<=block.frame.y && block.frame.y<$0.frame.y+$0.frame.height }
        }).min(by: { content.textBlocks[$0].frame.y<content.textBlocks[$1].frame.y }) { return removing ? without(index) : nil }
        for region in content.template.writingRegions.sorted(by: { $0.frame.y<$1.frame.y }) {
            let left=region.frame.x,right=left+region.frame.width,foot=region.frame.y+region.frame.height,origin=region.baselines.first ?? region.frame.y
            // The date block spans the whole region, so any picture across it counts, not only one near the left edge as for a tap.
            let pictures=content.images.filter { $0.frame.x<right && $0.frame.x+$0.frame.width>left }
            func covering(_ line: Int) -> [ImageElement] { pictures.filter { region.baselines[line]>$0.frame.y && region.baselines[line]<$0.frame.y+$0.frame.height+PageCanvasController.lineHeadroom } }
            // A block of an older page has no region and counts where it lies.
            let across=content.textBlocks.indices.filter { let block=content.textBlocks[$0];return block.writingRegionID.map { $0 == region.id } ?? (block.frame.x<right && block.frame.x+block.frame.width>left && block.frame.y<foot && block.frame.y+block.frame.height>region.frame.y) }
            func written(_ index: Int) -> Double { content.textBlocks[index].frame.y+Double(TextBlockView(block:content.textBlocks[index],content:content,versions:versions).usedHeight) }
            func fits(_ block: TextBlock) -> Bool { (try? TextBlockView.paginate(block:block,content:content,versions:versions).count) == 1 }
            // Over pictures the new block takes the top zIndex and is drawn above them.
            for line in region.baselines.indices where overPictures || covering(line).isEmpty {
                let y=region.frame.y+(region.baselines[line]-origin)
                if let index=across.filter({ abs(content.textBlocks[$0].frame.y-y)<0.5 }).min(by: { content.textBlocks[$0].frame.x<content.textBlocks[$1].frame.x }) {
                    let block=content.textBlocks[index],first=block.text.prefix { $0 != "\n" }
                    // Text a picture was laid over later is out of sight: it neither takes the date nor counts as one.
                    if covering(line).contains(where: { $0.zIndex>block.zIndex }) { continue }
                    if Self.isDate(first) {
                        return removing ? without(index) : nil
                    }
                    // A narrow block would wrap the date over several rows, and a full one would push its own text onto a new page.
                    var alone=block,prepended=block;alone.text=date;alone.frame.height=region.baselines[line]-block.frame.y+0.5;prepended.text=date+"\n"+block.text
                    guard fits(alone),fits(prepended) else { continue }
                    if removing { return nil }
                    content.textBlocks[index]=prepended;return content
                }
                // Text that begins higher up, under a picture laid over it later, may still reach down to this line.
                let above=across.filter { content.textBlocks[$0].frame.y<y && content.textBlocks[$0].frame.y+content.textBlocks[$0].frame.height>y }
                if above.contains(where: { written($0)>y+0.5 }) { continue }
                for index in above { content.textBlocks[index].frame.height=y-content.textBlocks[index].frame.y }
                var bottom=across.map { content.textBlocks[$0].frame.y }.filter { $0>y }.min() ?? foot
                if region.baselines[line]>bottom { bottom=foot }
                var block=TextBlock(text:date,frame:.init(x:left,y:y,width:region.frame.width,height:bottom-y),zIndex:(content.textBlocks.map(\.zIndex)+content.images.map(\.zIndex)).max().map { $0+1 } ?? 0,fontVersionID:selectedFontVersionID)
                block.fontSize=textDefaults.fontSize;block.ink=textDefaults.ink;block.fontCatalogID=textDefaults.fontCatalogID;block.writingRegionID=region.id;block.baselineIndex=line
                guard region.baselines.count>1 || fits(block) else { break }
                if removing { return nil }
                content.textBlocks.append(block);return content
            }
        }
        return nil
    }
    /// Only a line that formats back to itself counts, so a lenient parse never takes ordinary text for a date.
    static func isDate(_ line: Substring,locale: Locale = .autoupdatingCurrent) -> Bool {
        let style=Date.FormatStyle(date:.long,time:.omitted,locale:locale)
        return (try? style.parse(String(line))).map { $0.formatted(style) == line } ?? false
    }
    func insertDate(_ date: String) async throws { guard try datable() else { return };try await flush();if let content=dated(activeContent,with:date) { try await commitDate(content) } }
    func removeDate() async throws { guard try datable() else { return };try await flush();if let content=undated(activeContent) { try await commitDate(content) } }
    // An open composition would be saved half finished, and its view would write the old text back when it ends. On an unavailable page the date would show but never be saved.
    private func datable() throws -> Bool {
        guard !drafts.values.contains(where: \.markedText) else { throw NotebookError.revisionConflict }
        return !isUnavailable && !frozenPageIDs.contains(activePageID)
    }
    /// One undo step. The date line comes or goes above the caret, which keeps its place in the text below it instead of its old offset.
    /// The pending selection is set before the draft, so the canvas finds both on the refresh the draft brings.
    private func commitDate(_ content: PageContent) async throws {
        let before=clampedSelection(activeTextSelection,in:snapshot)
        if let selection=textSelection,selection.pageID == activePageID,let old=activeContent.textBlocks.first(where: { $0.id == selection.blockID })?.text.utf16.count {
            if let new=content.textBlocks.first(where: { $0.id == selection.blockID })?.text.utf16.count {
                let location=min(max(0,selection.range.location+new-old),new)
                textSelection=TextSelection(pageID:selection.pageID,blockID:selection.blockID,range:NSRange(location:location,length:min(selection.range.length,new-location)));pendingTextSelection=textSelection
            } else { textSelection=nil;if selectedElementID == selection.blockID {selectedElementID=nil} }
        }
        setDraft(content,pageID:activePageID);try await flush()
        // The step recorded the moved caret as its own; Undo puts back the caret as it stood before the date came or went.
        if cursor>0 { history[cursor-1].beforeSelection=before }
    }
    func duplicate(pageID: UUID) async throws {
        try await flush();guard let content=drafts[pageID]?.content else { throw NotebookError.notFound }
        try await perform([.insert(id:UUID(),content:Self.freshIDs(content),after:pageID)])
    }
    static func freshIDs(_ content: PageContent) -> PageContent {
        var copy=content;copy.textBlocks=content.textBlocks.map { TextBlockView.copy($0,id:UUID()) }
        copy.images=content.images.map { item in var image=ImageElement(frame:item.frame,zIndex:item.zIndex,assetHash:item.assetHash,altText:item.altText);image.previewAssetHash=item.previewAssetHash;return image };return copy
    }
    func preview(pageIDs: Set<UUID>, transform: (inout PageContent) throws -> Void, reason: RevisionReason = .fontApply) throws -> Preview {
        guard !pendingAssetWrites.contains(where: { pageIDs.contains($0.value) && assetWriteEpochs[$0.key] == assetEpochs[$0.value,default:0] }) else { throw EditorOperationError.inProgress }
        guard !pageIDs.isEmpty,pageIDs.isSubset(of:Set(snapshot.note.pageIDs)),
              pageIDs.allSatisfy({ drafts[$0]?.state == .saved }) else { throw NotebookError.revisionConflict }
        var contents: [UUID:PageContent]=[:]
        for page in snapshot.pages where pageIDs.contains(page.id) {
            var content=drafts[page.id]!.content;content.prepareForEditing();try transform(&content);try validateNativeContent(content);contents[page.id]=content
        }
        return Preview(snapshot:snapshot,contents:contents,reason:reason,generations:drafts.mapValues(\.generation))
    }
    private func validateNativeContent(_ content: PageContent) throws {
        try content.validate()
        for block in content.textBlocks { try TextBlockView(block:block,content:content,versions:versions).validateVisibleContent() }
    }
    func apply(_ preview: Preview) async throws {
        guard !busy,!pendingAssetWrites.contains(where: { preview.contents[$0.value] != nil && assetWriteEpochs[$0.key] == assetEpochs[$0.value,default:0] }) else { throw EditorOperationError.inProgress }
        guard preview.generations == drafts.mapValues(\.generation),!drafts.values.contains(where: \.markedText) else { throw NotebookError.revisionConflict }
        for content in preview.contents.values { try validateNativeContent(content) }
        frozenPageIDs.formUnion(preview.contents.keys);defer { frozenPageIDs.subtract(preview.contents.keys) }
        try await perform(preview.contents.map { .update(pageID:$0.key,content:$0.value,reason:preview.reason) },basis:preview.snapshot)
    }
    private func awaitCurrentOperationForTextCommit() async throws {
        while busy || hasCurrentAssetWrites {
            if hasCurrentAssetWrites {try await Task.sleep(for:.milliseconds(10));continue}
            let id=UUID()
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation {textCommitWaiters[id]=$0}
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.textCommitWaiters.removeValue(forKey:id)?.resume(throwing:CancellationError())
                }
            }
        }
        try Task.checkCancellation()
    }
    private func paginationChunks(block: TextBlock,content: PageContent,pageID: UUID) throws -> [TextBlock] {
        if let saved=snapshot.pages.first(where: {$0.id == pageID})?.content,
           saved.template == content.template,saved.style.fontSize == content.style.fontSize,saved.style.ruling == content.style.ruling,
           var previous=saved.textBlocks.first(where: {$0.id == block.id}) {
            previous.ink=block.ink;previous.zIndex=block.zIndex
            // A saved trailing newline already has its continuation; unrelated edits must not create another.
            if previous == block,previous.text.utf8.elementsEqual(block.text.utf8) {return []}
        }
        return try TextBlockView.paginate(block:block,content:content,versions:versions)
    }
    func commitText(blockID: UUID, pageID: UUID) async throws {
        while let task=textCommitTask {try await task.value}
        guard let draft=drafts[pageID],draft.state != .saved,!draft.markedText,let block=draft.content.textBlocks.first(where: {$0.id == blockID}),
              try pagination != nil || paginationChunks(block:block,content:draft.content,pageID:pageID).count>1 else {
            // A pagination that has stored nothing holds nothing. Left standing after its block was taken back, it refused every later save.
            if pagination?.blockID == blockID,pagination?.undoIndex == nil {pagination=nil}
            return
        }
        if let pending=pagination, pending.pageID != pageID || pending.blockID != blockID {return}
        let task=Task { @MainActor in
            defer {self.textCommitTask=nil}
            try await self.awaitCurrentOperationForTextCommit()
            try await self.paginate(blockID:blockID,pageID:pageID)
        }
        textCommitTask=task
        try await task.value
    }
    /// Splits an overflowing block onto continuation pages as one undo step. `token` is a picture file being written to this page, which then saves alongside.
    private func paginate(blockID: UUID,pageID: UUID,completingAssetToken token: UUID? = nil) async throws {
        while let draft=self.drafts[pageID],draft.state != .saved,!draft.markedText,
              let index=draft.content.textBlocks.firstIndex(where: {$0.id == blockID}) {
            if let pending=self.pagination,pending.pageID != pageID || pending.blockID != blockID {return}
            var chunks=try self.pagination == nil
                ? self.paginationChunks(block:draft.content.textBlocks[index],content:draft.content,pageID:pageID)
                : TextBlockView.paginate(block:draft.content.textBlocks[index],content:draft.content,versions:self.versions)
            guard self.pagination != nil || chunks.count>1 else {return}
            let pending=self.pagination ?? Pagination(pageID:pageID,blockID:blockID)
            self.pagination=pending
            var content=draft.content;content.textBlocks[index]=chunks[0]
            var changes: [NoteChange]=[.update(pageID:pageID,content:content,reason:.edit)],anchor=pageID,ids=[UUID]()
            for offset in 1..<chunks.count {
                var continuation=PageContent();continuation.version=2;continuation.template=content.template;continuation.style=content.style
                if offset<=pending.continuationIDs.count {
                    let id=pending.continuationIDs[offset-1]
                    if let old=self.drafts[id]?.content.textBlocks.first {chunks[offset]=TextBlockView.copy(chunks[offset],id:old.id)}
                    continuation.textBlocks=[chunks[offset]]
                    changes.append(.update(pageID:id,content:continuation,reason:.edit));anchor=id
                } else {
                    continuation.textBlocks=[chunks[offset]]
                    let id=UUID();changes.append(.insert(id:id,content:continuation,after:anchor));anchor=id
                }
                ids.append(anchor)
            }
            changes += pending.continuationIDs.dropFirst(ids.count).map { .remove(pageID:$0) }
            try await self.perform(changes,recordUndo:pending.undoIndex == nil,completingAssetToken:token,continuingPagination:true)
            if let token {self.assetWriteEpochs[token]=self.assetEpochs[pageID,default:0]}
            let undoIndex=pending.undoIndex ?? self.cursor-1
            let action=self.history[undoIndex]
            self.history[undoIndex]=Action(before:action.before,after:self.snapshot,beforeSelection:action.beforeSelection,afterSelection:self.clampedSelection(self.activeTextSelection,in:self.snapshot))
            self.pagination=Pagination(pageID:pageID,blockID:blockID,continuationIDs:ids,undoIndex:undoIndex)
            // New native edits still contain the complete source string; reconcile only our own continuation pages.
            if self.drafts[pageID]?.generation != draft.generation {continue}
            self.pagination=nil
            var afterSelection=self.activeTextSelection
            if self.activePageID == pageID,self.selectedElementID == blockID {
                var chunkIndex=chunks.count-1,range=NSRange(location:(chunks[chunkIndex].text as NSString).length,length:0)
                if let selection=self.textSelection,selection.pageID == pageID,selection.blockID == blockID {
                    var offset=selection.range.location
                    for (index,chunk) in chunks.enumerated() {
                        let length=(chunk.text as NSString).length
                        if offset<length || index==chunks.count-1 {
                            chunkIndex=index;let location=min(offset,length)
                            range=NSRange(location:location,length:min(selection.range.length,length-location));break
                        }
                        offset -= length
                    }
                }
                self.activePageID=([pageID]+ids)[chunkIndex];self.selectedElementID=chunks[chunkIndex].id
                self.pendingTextSelection=TextSelection(pageID:self.activePageID,blockID:chunks[chunkIndex].id,range:range)
                afterSelection=self.pendingTextSelection
            }
            self.history[undoIndex].afterSelection=self.clampedSelection(afterSelection,in:self.snapshot)
            return
        }
    }
    private func restore(_ desired: NoteSnapshot) async throws {
        // String equality is normalization-insensitive; immutable payload history is not.
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        guard !drafts.values.contains(where: { $0.state != .saved || $0.markedText }) else { throw NotebookError.revisionConflict }
        let wanted=Set(desired.note.pageIDs),current=Set(snapshot.note.pageIDs)
        var changes=snapshot.note.pageIDs.filter { !wanted.contains($0) }.map { NoteChange.remove(pageID:$0) }
        var anchor: UUID?,order=snapshot.note.pageIDs.filter(wanted.contains)
        // The pages before this one already stand as wanted, so its place is its offset; the store applies the changes in the same sequence.
        for (position,page) in desired.pages.enumerated() {
            if !current.contains(page.id) { changes.append(.restore(pageID:page.id,after:anchor));order.insert(page.id,at:position) }
            else {
                if order[position] != page.id { changes.append(.move(pageID:page.id,after:anchor));order.removeAll { $0 == page.id };order.insert(page.id,at:position) }
                if try encoder.encode(snapshot.pages.first(where: { $0.id == page.id })!.content) != encoder.encode(page.content) { changes.append(.update(pageID:page.id,content:page.content,reason:.recovery)) }
            }
            anchor=page.id
        }
        // A saved no-op still has a history cursor, but needs no empty store transaction.
        if !changes.isEmpty { try await perform(changes,recordUndo:false) }
    }
    private func clampedSelection(_ selection: TextSelection?,in snapshot: NoteSnapshot) -> TextSelection? {
        guard let selection,let block=snapshot.pages.first(where: {$0.id == selection.pageID})?.content.textBlocks.first(where: {$0.id == selection.blockID}) else {return nil}
        let text=block.text as NSString
        var location=min(max(0,selection.range.location),text.length)
        let length=min(max(0,selection.range.length),text.length-location)
        if length == 0,location<text.length {location=text.rangeOfComposedCharacterSequence(at:location).location}
        let range=length == 0 ? NSRange(location:location,length:0) : text.rangeOfComposedCharacterSequences(for:NSRange(location:location,length:length))
        return TextSelection(pageID:selection.pageID,blockID:selection.blockID,range:range)
    }
    private func restoreSelection(_ selection: TextSelection?) {
        guard let selection=clampedSelection(selection,in:snapshot) else {return}
        activePageID=selection.pageID;selectedElementID=selection.blockID;textSelection=selection;pendingTextSelection=selection
    }
    /// Everything `body` records is undone and redone in one step. Typing not saved yet is saved first, as a step of its own.
    /// A body given up with CancellationError leaves the page as it was: what it recorded is taken back, and no redo brings it again.
    func oneUndoStep(_ body: @MainActor () async throws -> Void) async throws {
        try await leave()
        joining=false;defer { joining=nil }
        do { try await body() } catch is CancellationError {
            // Only a step that recorded something has an entry of its own; without one, undo would take the user's last step.
            if joining == true { joining=nil;try await undo();history=Array(history.prefix(cursor)) }
            throw CancellationError()
        }
    }
    func undo() async throws { guard canUndo else { return };guard !hasCurrentAssetWrites else { throw EditorOperationError.inProgress };try await restore(history[cursor-1].before);cursor -= 1;restoreSelection(history[cursor].beforeSelection) }
    func redo() async throws { guard canRedo else { return };guard !hasCurrentAssetWrites else { throw EditorOperationError.inProgress };try await restore(history[cursor].after);restoreSelection(history[cursor].afterSelection);cursor += 1 }
    /// Explicit user action only. Saved revisions remain in store history; in-memory Undo is retired.
    func retireUndoHistoryAfterConsent() throws {
        guard leasedPageIDs.isEmpty,!busy,!strokeActive,pendingAssetWrites.isEmpty else {throw TransferError.unsavedWindows}
        history=[];cursor=0
    }
    private func markUnavailable() {
        isUnavailable=true;mode = .reading;erasing=false;autosave?.cancel()
        for id in leasedPageIDs {drafts[id]?.state = .conflict}
        errorMessage=NotebookError.notFound.localizedDescription
    }
    func refresh() async throws {
        let capture:(snapshot:NoteSnapshot,lease:StorageLease)
        do {capture=try await store.captureNote(id:snapshot.note.id)}
        catch NotebookError.notFound {store.protection.locked {markUnavailable()};return}
        withExtendedLifetime(capture.lease) {
            store.protection.locked {
                let fresh=capture.snapshot,protected=leasedPageIDs
                if !protected.isEmpty || busy || hasCurrentAssetWrites || !history.isEmpty {
                    // Input arriving during capture keeps its original revision bases for emergency recovery.
                    for id in protected where fresh.note.pageIDs != snapshot.note.pageIDs || fresh.pages.first(where:{$0.id==id})?.currentRevisionID != snapshot.pages.first(where:{$0.id==id})?.currentRevisionID {drafts[id]?.state = .conflict}
                    if !Set(snapshot.note.pageIDs).isSubset(of:Set(fresh.note.pageIDs)) {markUnavailable()}
                    return
                }
                snapshot=fresh
                drafts=Dictionary(uniqueKeysWithValues:fresh.pages.map {($0.id,Draft(content:$0.content))})
                retainedHeads=Dictionary(uniqueKeysWithValues:fresh.pages.map {($0.id,$0.currentRevisionID)})
                if !fresh.note.pageIDs.contains(activePageID) {
                    activePageID=fresh.pages[0].id;selectedElementID=nil;activeRegionID=nil;textSelection=nil;pendingTextSelection=nil
                } else {
                    if let id=selectedElementID,!activeContent.textBlocks.contains(where:{$0.id==id}),!activeContent.images.contains(where:{$0.id==id}) {selectedElementID=nil}
                    if let id=activeRegionID,!activeContent.template.writingRegions.contains(where:{$0.id==id}) {activeRegionID=nil}
                    textSelection=clampedSelection(activeTextSelection,in:fresh);pendingTextSelection=clampedSelection(pendingTextSelection,in:fresh)
                    if pendingTextSelection?.pageID != activePageID || pendingTextSelection?.blockID != selectedElementID {pendingTextSelection=nil}
                }
                if isUnavailable {errorMessage=nil};isUnavailable=false
            }
        }
    }
}

enum EditorOperationError: LocalizedError {
    case inProgress,lostDrawing
    var errorDescription: String? {
        switch self {
        case .inProgress: String(localized:"Saving")
        case .lostDrawing: String(localized:"The drawing on this page could not be read; its file is damaged. Merging a backup that contains it brings it back.")
        }
    }
}
