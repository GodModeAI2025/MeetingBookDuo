import XCTest
import PDFKit
import MeetingBookCore
@testable import MeetingBook

/// A board on a book page is one picture whose original carries the board. Every page operation keeps it whole, and a copy is a board of its own.
@MainActor final class BoardHostTests: XCTestCase {
    private func session(pages: Int=1) async throws -> EditorSession {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }
        let store=try await NotebookStore.open(root:root.appendingPathComponent("store"))
        return EditorSession(store:store,snapshot:try await store.createNote(title:"Board",contents:Array(repeating:PageContent(),count:pages)))
    }
    private func shape(_ x: CGFloat) -> BoardItem { BoardItem(center:CGPoint(x:x,y:0),size:CGSize(width:80,height:60),content:.shape(ShapePayload())) }
    private func picture(_ session: EditorSession,on page: UUID?=nil) -> ImageElement? { session.drafts[page ?? session.activePageID]?.content.images.last }
    private func items(_ session: EditorSession,_ hash: String) async throws -> Int? { BoardDocument.read(try await session.store.assets.read(hash:hash))?.board.items.count }
    private func edit(_ session: EditorSession,_ id: UUID,adding items: [BoardItem]) async throws {
        try await session.openBoard(id);session.board?.session.change { $0.items += items };try await session.closeBoard()
    }

    func testAnAddedBoardIsAPictureAndOneSessionIsOneUndoStep() async throws {
        let session=try await session()
        try await session.insertBoard()
        let added=try XCTUnwrap(picture(session))
        XCTAssertEqual(added.frame,PageRect(x:80,y:80,width:560,height:400),"a picture that never spans the page")
        let previewHash=try XCTUnwrap(added.previewAssetHash)
        let original=try await session.store.assets.read(hash:added.assetHash),preview=try await session.store.assets.read(hash:previewHash)
        XCTAssertEqual(BoardPNG.format(in:original),BoardDocument.format);XCTAssertEqual(BoardPNG.format(in:preview),BoardDocument.format,"either file says it is a board")
        XCTAssertNil(BoardPNG.payload(in:preview),"the preview carries no document");XCTAssertEqual(try BoardPNG.write(png:original,format:BoardDocument.format),preview)
        XCTAssertTrue(session.board?.session.fingerDraws == true,"a finger draws on the board as it does on the page")
        XCTAssertTrue(session.leasedPageIDs.contains(session.activePageID),"sync, restore and a book switch leave the page alone while it is open")
        let revision=session.snapshot.pages[0].currentRevisionID
        try await session.closeBoard()
        XCTAssertNil(session.board);XCTAssertEqual(session.snapshot.pages[0].currentRevisionID,revision,"an unchanged board writes nothing")
        var content=session.activeContent;content.images[0].altText="Plan";content.images[0].frame=PageRect(x:100,y:300,width:280,height:200);content.images[0].zIndex=7
        session.setDraft(content,pageID:session.activePageID);try await session.flush()
        let before=try XCTUnwrap(picture(session))
        try await edit(session,before.id,adding:[shape(0),shape(300)])
        let after=try XCTUnwrap(picture(session))
        XCTAssertEqual(session.activeContent.images.count,1);XCTAssertEqual(after.id,before.id);XCTAssertEqual(after.frame,before.frame);XCTAssertEqual(after.zIndex,7);XCTAssertEqual(after.altText,"Plan")
        XCTAssertNotEqual(after.assetHash,before.assetHash)
        let count=try await items(session,after.assetHash);XCTAssertEqual(count,2)
        let afterPreview=try XCTUnwrap(after.previewAssetHash),previewBytes=try await session.store.assets.read(hash:afterPreview)
        let source=try XCTUnwrap(CGImageSourceCreateWithData(previewBytes as CFData,nil))
        let properties=try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any]),width=try XCTUnwrap(properties[kCGImagePropertyPixelWidth] as? Int),height=try XCTUnwrap(properties[kCGImagePropertyPixelHeight] as? Int)
        XCTAssertLessThanOrEqual(max(width,height),2160,"at most three times the page width");XCTAssertEqual(Double(width)/Double(height),1.4,accuracy:0.02,"drawn at the picture's own aspect")
        try await session.undo()
        XCTAssertEqual(picture(session)?.assetHash,before.assetHash);XCTAssertEqual(picture(session)?.previewAssetHash,before.previewAssetHash,"one undo brings back the board before the session")
        BoardStore.writes.sync {}
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath:session.boardDrafts.path)) ?? [],[],"the draft goes once the board is on its page")
    }

    func testABoardWhosePictureChangedOrWentMeanwhileIsAddedBesideIt() async throws {
        let session=try await session()
        try await session.insertBoard()
        let first=try XCTUnwrap(picture(session))
        session.board?.session.change { $0.items.append(shape(0)) }
        // Another window or a sync replaced the picture while the board was open.
        var content=session.activeContent;content.images[0].assetHash=try XCTUnwrap(first.previewAssetHash);session.setDraft(content,pageID:session.activePageID)
        try await session.closeBoard()
        XCTAssertEqual(session.activeContent.images.count,2,"the other edit stays and the board goes beside it")
        XCTAssertEqual(session.activeContent.images[0].assetHash,first.previewAssetHash)
        let added=try XCTUnwrap(picture(session));XCTAssertNotEqual(added.id,first.id)
        var count=try await items(session,added.assetHash);XCTAssertEqual(count,1)
        try await session.openBoard(added.id);session.board?.session.change { $0.items.append(shape(300)) }
        content=session.activeContent;content.images.removeAll { $0.id == added.id };session.setDraft(content,pageID:session.activePageID)
        try await session.closeBoard()
        XCTAssertEqual(session.activeContent.images.count,2,"a removed picture never drops the open board")
        count=try await items(session,try XCTUnwrap(picture(session)).assetHash);XCTAssertEqual(count,2)
    }

    func testAPageChangedOnAnotherDeviceMeanwhileKeepsTheBoardAsADraft() async throws {
        let session=try await session()
        try await session.insertBoard()
        let id=try XCTUnwrap(session.board).elementID
        session.board?.session.change { $0.items.append(shape(0)) }
        // The other device's edit of the same page arrives while the board is open.
        let current=try await session.store.openPage(id:session.activePageID)
        var foreign=current.content;foreign.textBlocks=[TextBlock(text:"Other device")]
        _ = try await session.store.commit(PageEditTransaction(pageID:current.id,expectedRevisionID:current.currentRevisionID,content:foreign))
        do { try await session.closeBoard();XCTFail("saved over the other edit") } catch {}
        XCTAssertNotNil(session.board,"the board stays open and says why")
        session.leaveBoardKeepingDraft();XCTAssertNil(session.board)
        let fresh=EditorSession(store:session.store,snapshot:try await session.store.captureNote(id:session.snapshot.note.id).snapshot)
        await fresh.recoverBoards()
        try await fresh.openBoard(id);XCTAssertEqual(fresh.board?.session.board.items.count,1,"the draft comes back");try await fresh.closeBoard()
        XCTAssertEqual(fresh.activeContent.textBlocks.first?.text,"Other device","and the other edit stays")
        let count=try await items(fresh,try XCTUnwrap(picture(fresh)).assetHash);XCTAssertEqual(count,1)
    }

    func testADraftOfAnEarlierStateAsksBeforeTheBoardOpens() async throws {
        let session=try await session()
        try await session.insertBoard();session.board?.session.change { $0.items.append(shape(0)) };try await session.closeBoard()
        let id=try XCTUnwrap(picture(session)).id,edited=try XCTUnwrap(picture(session)).assetHash
        // Close and keep draft; then undo changes the board another way.
        try await session.openBoard(id);session.board?.session.change { $0.items.append(shape(300)) };session.leaveBoardKeepingDraft();BoardStore.writes.sync {}
        try await session.undo();let earlier=try XCTUnwrap(picture(session)).assetHash;XCTAssertNotEqual(earlier,edited)
        try await session.openBoard(id)
        XCTAssertNil(session.board,"nothing opens over the draft");XCTAssertEqual(session.boardChoice,id,"the user is asked")
        try await session.resolveBoardDrafts(of:id,keep:true);XCTAssertEqual(session.board?.session.board.items.count,0,"then the board opens as it is now")
        try await session.closeBoard()
        XCTAssertEqual(session.activeContent.images.count,2);XCTAssertEqual(session.activeContent.images[0].assetHash,earlier,"the newer board stays")
        let kept=try XCTUnwrap(picture(session)),count=try await items(session,kept.assetHash);XCTAssertEqual(count,2,"and the draft lies beside it")
        // Discarded, a draft of a board a sync replaced goes and the board opens as the sync left it.
        try await session.openBoard(kept.id);session.board?.session.change { $0.items.removeAll() };session.leaveBoardKeepingDraft();BoardStore.writes.sync {}
        var content=session.activeContent;content.images[1].assetHash=edited;session.setDraft(content,pageID:session.activePageID);try await session.flush()
        XCTAssertNil(session.boardChoice);try await session.openBoard(kept.id);XCTAssertEqual(session.boardChoice,kept.id)
        try await session.resolveBoardDrafts(of:kept.id,keep:false);XCTAssertEqual(session.board?.session.board.items.count,1)
        try await session.closeBoard();BoardStore.writes.sync {}
        XCTAssertEqual(session.activeContent.images.count,2);XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath:session.boardDrafts.path)) ?? [],[],"no draft is left behind")
    }

    func testTheBookUndoesAndRedoesNothingWhileABoardIsOpen() async throws {
        let session=try await session()
        try await session.insertBoard();session.board?.session.change { $0.items.append(shape(0)) };try await session.closeBoard()
        let id=try XCTUnwrap(picture(session)).id,edited=try XCTUnwrap(picture(session)).assetHash
        try await session.openBoard(id);XCTAssertFalse(session.canUndo)
        try await session.undo();XCTAssertEqual(picture(session)?.assetHash,edited,"undo leaves the page under the board alone")
        try await session.closeBoard();try await session.undo();XCTAssertNotEqual(picture(session)?.assetHash,edited,"and works again once it is closed")
        try await session.openBoard(id);XCTAssertFalse(session.canRedo)
        try await session.redo();XCTAssertNotEqual(picture(session)?.assetHash,edited,"so does redo")
        try await session.closeBoard();try await session.redo();XCTAssertEqual(picture(session)?.assetHash,edited)
    }

    func testADuplicatedOrPastedPageGetsItsOwnBoard() async throws {
        let session=try await session()
        try await session.insertBoard();session.board?.session.change { $0.items.append(shape(0)) };try await session.closeBoard()
        let source=try XCTUnwrap(picture(session)),original=session.activePageID
        try await session.duplicate(pageID:original)
        var assets: [String:Data]=[:]
        for hash in session.activeContent.assetHashes { assets[hash]=try await session.store.assets.read(hash:hash) }
        let clipboard=PageClipboard(content:session.activeContent,assets:assets,fonts:[]);try clipboard.validate()
        try await session.paste(content:EditorSession.freshIDs(clipboard.content))
        let copies=session.snapshot.note.pageIDs.filter { $0 != original }
        XCTAssertEqual(copies.count,2)
        for page in copies { XCTAssertEqual(picture(session,on:page)?.assetHash,source.assetHash,"the same bytes");XCTAssertNotEqual(picture(session,on:page)?.id,source.id) }
        session.select(pageID:copies[0])
        try await edit(session,try XCTUnwrap(picture(session)).id,adding:[shape(300)])
        XCTAssertNotEqual(picture(session,on:copies[0])?.assetHash,source.assetHash)
        XCTAssertEqual(picture(session,on:original)?.assetHash,source.assetHash,"an edit of the copy leaves the original");XCTAssertEqual(picture(session,on:copies[1])?.assetHash,source.assetHash)
        let count=try await items(session,source.assetHash);XCTAssertEqual(count,1)
    }

    func testRemovingThePictureOrThePageAndUndoAndRevisionsKeepTheBoard() async throws {
        let session=try await session(pages:2),page=session.activePageID
        try await session.insertBoard()
        let empty=try XCTUnwrap(picture(session)).assetHash
        session.board?.session.change { $0.items.append(shape(0)) };try await session.closeBoard()
        let edited=try XCTUnwrap(picture(session))
        let revisions=try await session.store.checkpoints(pageID:page)
        XCTAssertTrue(revisions.contains { $0.content.images.first?.assetHash == empty },"an earlier revision holds the board as it was")
        session.selectedElementID=edited.id;session.removeSelectedImage();try await session.flush()
        XCTAssertTrue(session.activeContent.images.isEmpty)
        try await session.undo();XCTAssertEqual(picture(session)?.assetHash,edited.assetHash)
        try await session.remove(pageID:page);XCTAssertFalse(session.snapshot.note.pageIDs.contains(page))
        try await session.undo();session.select(pageID:page)
        XCTAssertEqual(picture(session)?.assetHash,edited.assetHash)
        try await session.openBoard(edited.id);XCTAssertEqual(session.board?.session.board.items.count,1,"and it opens with its objects")
    }

    func testAPackageCarriesTheBoardAndItOpensInTheImportedBook() async throws {
        let session=try await session()
        try await session.insertBoard();session.board?.session.change { $0.items.append(shape(0)) };try await session.closeBoard()
        let edited=try XCTUnwrap(picture(session)),root=session.boardDrafts.deletingLastPathComponent()
        let url=try await NotebookPackage(root:root.appendingPathComponent("transfer")).create(store:session.store)
        let target=try await NotebookStore.open(root:root.appendingPathComponent("target"))
        let restore=RestoreService(store:target,root:root.appendingPathComponent("imports"))
        try await restore.restore(try await restore.inspectImport(url:url),policy:.replace)
        let imported=try await target.openPage(id:session.activePageID).content.images[0]
        let carried=try await target.assets.read(hash:imported.assetHash),kept=try await session.store.assets.read(hash:edited.assetHash)
        XCTAssertEqual(carried,kept,"the asset travels byte for byte")
        let other=EditorSession(store:target,snapshot:try await target.captureNote(id:session.snapshot.note.id).snapshot)
        try await other.openBoard(imported.id);XCTAssertEqual(other.board?.session.board.items.count,1)
    }

    func testAFormatOneBoardOpensAndANewerOneStaysShut() async throws {
        let session=try await session(),old=Board(items:[shape(0)])
        let envelope=["format":1,"board":try JSONSerialization.jsonObject(with:JSONEncoder().encode(old)),"files":[String:String]()] as [String:Any]
        let base=try XCTUnwrap(BoardDocument.picture(old,files:nil))
        let formatOne=try BoardPNG.write(png:base,format:1,payload:JSONSerialization.data(withJSONObject:envelope))
        let newer=try BoardPNG.write(png:base,format:BoardDocument.format+1,payload:JSONSerialization.data(withJSONObject:envelope))
        var content=try await BoardPNGTests.page((formatOne,try BoardPNG.write(png:formatOne,format:1)),in:session.store)
        content.images+=try await BoardPNGTests.page((newer,try BoardPNG.write(png:newer,format:BoardDocument.format+1)),in:session.store).images
        session.setDraft(content,pageID:session.activePageID);try await session.flush()
        let (first,second)=(session.activeContent.images[0],session.activeContent.images[1])
        do { try await session.openBoard(second.id);XCTFail("a newer board opened") } catch { XCTAssertEqual(error as? BoardHostError,.newer) }
        XCTAssertNil(session.board);XCTAssertEqual(session.activeContent.images[1],second,"and its picture stays as it is")
        try await session.openBoard(first.id);XCTAssertEqual(session.board?.session.board,old)
        session.board?.session.change { $0.items.append(shape(300)) };try await session.closeBoard()
        let saved=try await session.store.assets.read(hash:session.activeContent.images[0].assetHash)
        XCTAssertEqual(BoardPNG.format(in:saved),BoardDocument.format,"saved again in the current format")
    }

    func testABoardTooLargeToSaveSaysWhyAndKeepsItsDraft() async throws {
        let session=try await session()
        try await session.insertBoard()
        let start=try XCTUnwrap(picture(session)).assetHash
        session.board?.session.change { $0.items.append(BoardItem(center:.zero,size:CGSize(width:80,height:60),content:.text(TextPayload(text:String(repeating:"Tafel ",count:3_000_000))))) }
        do { try await session.closeBoard();XCTFail("saved") } catch {
            XCTAssertEqual(error as? BoardDocument.Failure,.tooLarge);XCTAssertFalse(error.localizedDescription.isEmpty,"there is a reason to show")
        }
        let open=try XCTUnwrap(session.board,"the board stays open")
        BoardStore.writes.sync {}
        XCTAssertEqual(try BoardStore(folder:open.folder).load(nil)?.items.count,1,"its draft stays")
        XCTAssertEqual(picture(session)?.assetHash,start);XCTAssertFalse(session.hasCurrentAssetWrites)
    }

    func testADraftLeftByACrashComesBack() async throws {
        let first=try await session()
        try await first.insertBoard()
        let id=try XCTUnwrap(first.board).elementID
        first.board?.session.change { $0.items.append(shape(0)) }
        // The process ends without closing the board.
        BoardStore.writes.sync {};OpenBoard.folders.remove(try XCTUnwrap(first.board).folder.lastPathComponent)
        let second=EditorSession(store:first.store,snapshot:first.snapshot)
        await second.recoverBoards()
        XCTAssertEqual(second.activeContent.images.count,1,"a draft whose picture is unchanged waits for its board to open")
        try await second.openBoard(id)
        XCTAssertEqual(second.board?.session.board.items.count,1);XCTAssertNotNil(second.boardNotice,"and says it was restored")
        second.board?.session.change { $0.items.append(shape(300)) }
        BoardStore.writes.sync {};OpenBoard.folders.remove(try XCTUnwrap(second.board).folder.lastPathComponent)
        // The picture went before the next launch: the draft comes back as a board of its own.
        let third=EditorSession(store:second.store,snapshot:second.snapshot)
        third.selectedElementID=id;third.removeSelectedImage();try await third.flush()
        await third.recoverBoards()
        let restored=try XCTUnwrap(picture(third))
        XCTAssertNotEqual(restored.id,id);XCTAssertNotNil(third.boardNotice)
        let count=try await items(third,restored.assetHash);XCTAssertEqual(count,2)
        BoardStore.writes.sync {}
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath:third.boardDrafts.path)) ?? [],[])
    }

    // Feedback from the Duo, Build 27: the board was white on the paper of the book. It takes the colour of its page, open and as its picture; its exports stay white.
    func testABoardHasThePaperOfItsPageAndItsExportsStayWhite() async throws {
        let session=try await session()
        var content=session.activeContent;content.style.paper="cream";session.setDraft(content,pageID:session.activePageID);try await session.flush()
        let paper=PageRenderer.paperColor(PageRenderer.paper(of:session.activeContent))
        XCTAssertNotEqual(paper,.white)
        try await session.insertBoard()
        XCTAssertEqual(session.board?.session.paper,paper,"the open board shows the paper of its page")
        session.board?.session.change { $0.items.append(self.shape(0)) }
        let files=try XCTUnwrap(session.board?.session.files),board=try XCTUnwrap(session.board?.session.board)
        try await session.closeBoard()
        func rgb(_ png: Data,_ x: Double,_ y: Double) throws -> [Int] {
            let image=try XCTUnwrap(UIImage(data:png)?.cgImage),pixels=try XCTUnwrap(BoardPNGTests.pixels(png)),at=(Int(Double(image.height)*y)*image.width+Int(Double(image.width)*x))*4
            return (0..<3).map { Int(pixels[at+$0]) }
        }
        func near(_ a: [Int],_ b: [Int],_ message: String) { XCTAssertTrue(zip(a,b).allSatisfy { abs($0-$1)<=2 },"\(message): \(a) for \(b)") }
        var r: CGFloat=0,g: CGFloat=0,b: CGFloat=0,alpha: CGFloat=0;paper.getRed(&r,green:&g,blue:&b,alpha:&alpha)
        let expected=[r,g,b].map { Int(($0*255).rounded()) }
        let original=try await session.store.assets.read(hash:try XCTUnwrap(picture(session)).assetHash)
        near(try rgb(original,0.05,0.05),expected,"the picture beside its content has the paper of the page")
        // On the page the board's empty corner and the bare paper beside it are one colour.
        let page=session.activeContent,shown=try PageRenderer.image(page,resources:try await PageRenderer.resources(for:page,store:session.store),scale:1).pngData()
        near(try rgb(try XCTUnwrap(shown),100/720,100/1000),try rgb(try XCTUnwrap(shown),20/720,20/1000),"the board on the page shows its paper, not white")
        let png=try XCTUnwrap(BoardExport.png(board,files:files,displayScale:1)),exported=try Data(contentsOf:png)
        near(try rgb(exported,0.02,0.02),[255,255,255],"a board exported as a picture stays on white")
    }
    // A board of Build 27 keeps its white picture, and a book can change its paper: opened and closed without a change, such a board takes the paper of its page once.
    func testABoardOnAnotherPaperThanItsPictureIsRenderedAnewWhenItCloses() async throws {
        let session=try await session()
        try await session.insertBoard();session.board?.session.change { $0.items.append(self.shape(0)) };try await session.closeBoard()
        let id=try XCTUnwrap(picture(session)).id,first=try XCTUnwrap(picture(session)).assetHash
        try await session.openBoard(id);try await session.closeBoard()
        XCTAssertEqual(picture(session)?.assetHash,first,"a board whose picture has the paper of its page writes nothing when nothing changed")
        var content=session.activeContent;content.style.paper="cream";session.setDraft(content,pageID:session.activePageID);try await session.flush()
        try await session.openBoard(id);try await session.closeBoard()
        let second=try XCTUnwrap(picture(session)).assetHash
        XCTAssertNotEqual(second,first,"the paper changed under the board, so its picture is rendered anew")
        let stored=try await session.store.assets.read(hash:second)
        XCTAssertEqual(BoardDocument.read(stored)?.paper,BoardDocument.hex(PageRenderer.paperColor("cream")))
        let count=try await items(session,second);XCTAssertEqual(count,1,"and the board itself is the same")
        try await session.openBoard(id);try await session.closeBoard()
        XCTAssertEqual(picture(session)?.assetHash,second,"once is enough")
    }
    func testPNGAndPDFExportCarryNoBoardData() async throws {
        let session=try await session()
        try await session.insertBoard()
        session.board?.session.change { $0.items.append(BoardItem(center:.zero,size:CGSize(width:200,height:60),content:.text(TextPayload(text:"Geheimtext")))) }
        try await session.closeBoard()
        let exporter=ExportService(store:session.store,root:session.boardDrafts.deletingLastPathComponent().appendingPathComponent("exports"))
        for format in [ExportRequest.Format.png,.pdf] {
            let artifact=try await exporter.export(.init(format:format,pages:[session.snapshot.pages[0]],fonts:[],unsaved:false))
            let data=try Data(contentsOf:artifact.urls[0])
            for type in ["mbBr","mbBd","mbBf"] { XCTAssertNil(data.range(of:Data(type.utf8)),"\(format) without \(type)") }
            if format == .pdf { XCTAssertFalse(PDFDocument(data:data)?.string?.contains("Geheimtext") == true,"the board's text is pixels in the PDF") }
        }
    }
}
