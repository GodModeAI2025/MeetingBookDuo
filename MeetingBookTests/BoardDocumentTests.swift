import PencilKit
import XCTest
@testable import MeetingBook

@MainActor
final class BoardDocumentTests: XCTestCase {
    private func store() -> BoardStore {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("board-document-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at:folder) }
        return BoardStore(folder:folder)
    }
    private func ink() -> PKDrawing {
        let points=(0...10).map { PKStrokePoint(location:CGPoint(x:$0*10,y:$0*5),timeOffset:TimeInterval($0),size:CGSize(width:4,height:4),opacity:1,force:1,azimuth:0,altitude:.pi/2) }
        return PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:points,creationDate:Date()))])
    }
    private func item(_ content: BoardContent,_ x: CGFloat) -> BoardItem { BoardItem(center:CGPoint(x:x,y:0),size:CGSize(width:80,height:60),content:content) }

    func testEveryKindAndItsFilesComeBackFromOneDocument() throws {
        let store=store(),files=BoardFiles(store:store,key:nil)
        let photo=try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:40,height:30)).image { UIColor.orange.setFill();$0.fill(CGRect(x:0,y:0,width:40,height:30)) }.jpegData(compressionQuality:0.9))
        let pdf=Data("%PDF-1.4 card".utf8)
        let photoHash=store.addImage(photo,for:nil),cardHash=store.addImage(pdf,for:nil)
        var board=Board(items:[item(.shape(ShapePayload()),0),item(.symbol(SymbolPayload(systemName:"star")),100),item(.text(TextPayload(text:"Hallo")),200),
                               item(.sticky(StickyPayload(text:"Notiz")),300),item(.line(LinePayload()),400),item(.table(TablePayload()),500),
                               item(.image(ImagePayload(hash:photoHash,caption:"Foto")),600),BoardItem(id:UUID(),ink:ink()),
                               item(.card(CardPayload(title:"a.pdf",hash:cardHash,fileName:"a.pdf")),700),item(.mindMap(MindMapPayload(root:MindMapNode(text:"Mitte",children:[MindMapNode(text:"Ast")]))),800),
                               item(.frame(FramePayload(title:"Rahmen")),900)])
        board.scenes=[BoardScene(name:"Szene 1",area:CGRect(x:-100,y:-100,width:400,height:300))]
        board.items[0].groupID=UUID();board.items[1].groupID=board.items[0].groupID;board.items[2].locked=true
        let kinds=Set(board.items.map { "\($0.content)".prefix { $0 != "(" } })
        XCTAssertEqual(kinds.count,11,"one item of every kind")

        let document=try BoardDocument.write(board,files:files)
        XCTAssertNotNil(UIImage(data:document),"a page shows the document as an ordinary picture")
        XCTAssertEqual(BoardPNG.format(in:document),BoardDocument.format)
        let read=try XCTUnwrap(BoardDocument.read(document))
        XCTAssertEqual(read.board,board)
        XCTAssertEqual(read.files,[photoHash:photo,cardHash:pdf])
    }

    func testAnEmptyBoardIsAWhiteSheetThatReadsBackEmpty() throws {
        let document=try BoardDocument.write(Board(),files:BoardFiles(store:store(),key:nil))
        XCTAssertEqual(BoardDocument.read(document)?.board,Board())
    }

    func testAPlainPictureAndADamagedDocumentAreNoBoard() throws {
        let document=try BoardDocument.write(Board(items:[item(.shape(ShapePayload()),0)]),files:BoardFiles(store:store(),key:nil))
        XCTAssertNil(BoardDocument.read(try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:4,height:4)).image { _ in }.pngData())))
        var broken=document
        let middle=try XCTUnwrap(BoardPNG.chunks(in:document).first { $0.type == "mbBd" }).body.lowerBound+2
        broken[middle]^=0xff
        XCTAssertNil(BoardDocument.read(broken),"a wrong checksum")
        XCTAssertNil(BoardDocument.read(try BoardPNG.write(png:document,format:BoardDocument.format+1,payload:BoardPNG.payload(in:document))),"a newer format")
        // Correct chunks around a payload that is wrong: the reader, not the checksum, has to refuse these. Ink that does not decode is the third case, in the ink test.
        XCTAssertNil(BoardDocument.read(try BoardPNG.write(png:document,format:BoardDocument.format,payload:Data("not JSON at all".utf8))),"not JSON")
        XCTAssertNil(BoardDocument.read(try BoardPNG.write(png:document,format:BoardDocument.format,payload:Data(#"{"format":2,"board":{"items":"none"},"parts":[]}"#.utf8))),"JSON of the wrong shape")
        let empty=try JSONEncoder().encode(Board()),hash=AssetStore.hash(Data("five!".utf8))
        func envelope(_ parts: String) -> Data { Data(#"{"format":2,"board":"#.utf8)+empty+Data(#","parts":\#(parts)}"#.utf8) }
        XCTAssertNotNil(BoardDocument.read(try BoardPNG.write(png:document,format:BoardDocument.format,payload:envelope("[]"))),"the same envelope without parts reads")
        XCTAssertNil(BoardDocument.read(try BoardPNG.write(png:document,format:BoardDocument.format,payload:envelope(#"[{"hash":"\#(hash)","size":5}]"#))),"parts without their bytes")
    }

    /// A document put together by hand, the way a hostile sender would, so `write` cannot refuse it first. Format 1 carries the files as
    /// base64 in the JSON, format 2 lists them in `parts` and carries their bytes in `mbBf`.
    private func document(_ board: Board,files: [String:Data]=[:],format: Int=BoardDocument.format) throws -> Data {
        struct Part: Encodable { var hash: String;var size: Int }
        struct One: Encodable { var format: Int;var board: Board;var files: [String:Data] }
        struct Two: Encodable { var format: Int;var board: Board;var parts: [Part] }
        let order=files.keys.sorted(),picture=try BoardPNGTests.picture(width:20,height:10)
        if format == 1 { return try BoardPNG.write(png:picture,format:1,payload:JSONEncoder().encode(One(format:1,board:board,files:files))) }
        return try BoardPNG.write(png:picture,format:format,payload:JSONEncoder().encode(Two(format:format,board:board,parts:order.map { Part(hash:$0,size:files[$0]!.count) })),files:order.map { files[$0]! })
    }
    func testAHashThatIsNoSHA256OfItsBytesIsNoBoard() throws {
        let bytes=Data("photo".utf8),hash=AssetStore.hash(bytes),hostile="../../../../Library/Preferences/x.plist"
        for format in 1...BoardDocument.format {
            XCTAssertNotNil(BoardDocument.read(try document(Board(items:[item(.image(ImagePayload(hash:hash)),0)]),files:[hash:bytes],format:format)),"the same document with an honest hash reads, format \(format)")
            XCTAssertNil(BoardDocument.read(try document(Board(items:[item(.image(ImagePayload(hash:hostile)),0)]),format:format)),"an image hash")
            XCTAssertNil(BoardDocument.read(try document(Board(items:[item(.image(ImagePayload(hash:hash,file:hostile)),0)]),files:[hash:bytes],format:format)),"an image's original")
            XCTAssertNil(BoardDocument.read(try document(Board(items:[item(.card(CardPayload(title:"a",hash:hostile)),0)]),format:format)),"a card hash")
            XCTAssertNil(BoardDocument.read(try document(Board(),files:[hostile:bytes],format:format)),"a file key")
            XCTAssertNil(BoardDocument.read(try document(Board(),files:[hash.uppercased():bytes],format:format)),"upper case hex")
            XCTAssertNil(BoardDocument.read(try document(Board(),files:[AssetStore.hash(Data("other".utf8)):bytes],format:format)),"a key that is not the hash of its bytes")
        }
    }

    func testGeometryOutsideTheSurfaceOrNotFiniteIsNoBoard() throws {
        var board=Board(items:[item(.shape(ShapePayload()),0)]);board.items[0].comments=[BoardComment(text:"Heute",date:Date())]
        for format in 1...BoardDocument.format { XCTAssertEqual(BoardDocument.read(try document(board,format:format))?.board,board,"a comment's date is no geometry, format \(format)") }
        var table=TablePayload();table.columnWidths=[1e8]
        let hostile: [(String,(inout Board) -> Void)]=[("a far centre",{ $0.items[0].center.x=1e9 }),("a negative size",{ $0.items[0].size.height = -1 }),("a huge rotation",{ $0.items[0].rotation=1e300 }),
            ("a huge scene",{ $0.scenes=[BoardScene(name:"S",area:CGRect(x:0,y:0,width:1e7,height:1))] }),("a huge column",{ $0.items[0].content = .table(table) }),("a huge line width",{ $0.items[0].style.lineWidth=1e6 })]
        for (name,change) in hostile { var changed=board;change(&changed);XCTAssertNil(BoardDocument.read(try document(changed)),name) }
        let text=String(decoding:try JSONEncoder().encode(board),as:UTF8.self).replacingOccurrences(of:#""rotation":0"#,with:#""rotation":1e999"#)
        XCTAssertTrue(text.contains("1e999"))
        XCTAssertNil(BoardDocument.read(try BoardPNG.write(png:BoardPNGTests.picture(width:20,height:10),format:BoardDocument.format,payload:Data(#"{"format":2,"parts":[],"board":\#(text)}"#.utf8))),"a number no Double holds")
    }

    func testInkThatDoesNotReadKeepsTheBoardShutAndTheCanvasDrawsForIOS26() throws {
        var unreadable=DrawingPayload(ink());unreadable.data=Data("ink from a newer system".utf8)
        XCTAssertNotNil(BoardDocument.read(try document(Board(items:[BoardItem(id:UUID(),ink:ink())]))),"readable ink opens")
        XCTAssertNil(BoardDocument.read(try document(Board(items:[BoardItem(id:UUID(),ink:ink()),item(.drawing(unreadable),100)]))),"one unreadable drawing keeps the whole board shut")
        let controller=BoardController(session:BoardSession())
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.canvas.maximumSupportedContentVersion,.version4)
        XCTAssertEqual(controller.picker.maximumSupportedContentVersion,.version4)
    }

    func testABoardWhoseFilesPassTheLimitIsNotWritten() {
        let store=store()
        let hash=store.addImage(Data(count:BoardPNG.assetLimit),for:nil)
        XCTAssertThrowsError(try BoardDocument.write(Board(items:[item(.card(CardPayload(title:"big",hash:hash,fileName:"big.bin")),0)]),files:BoardFiles(store:store,key:nil))) {
            XCTAssertEqual($0 as? BoardDocument.Failure,.tooLarge);XCTAssertFalse($0.localizedDescription.isEmpty,"the caller has a message to show")
        }
    }

    /// A picture that decodes, padded with bytes that do not compress, so its file has the size asked for.
    private func photo(_ size: Int,_ color: UIColor) throws -> Data {
        var data=try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:64,height:48)).image { color.setFill();$0.fill(CGRect(x:0,y:0,width:64,height:48)) }.jpegData(compressionQuality:0.9))
        var padding=Data(count:size-data.count);padding.withUnsafeMutableBytes { arc4random_buf($0.baseAddress,$0.count) };data.append(padding)
        return data
    }
    func testABoardWithThirtyMegabytesOfPicturesRoundTrips() throws {
        let store=store(),files=BoardFiles(store:store,key:nil)
        let photos=try [UIColor.red,.green,.blue].map { try photo(BoardLimits.maxFileBytes/3,$0) }
        let board=Board(items:photos.enumerated().map { item(.image(ImagePayload(hash:store.addImage($1,for:nil))),CGFloat($0)*100) })
        let document=try BoardDocument.write(board,files:files)
        XCTAssertLessThanOrEqual(document.count,BoardPNG.assetLimit)
        XCTAssertNotNil(UIImage(data:document)?.preparingForDisplay())
        let read=try XCTUnwrap(BoardDocument.read(document))
        XCTAssertEqual(read.board,board);XCTAssertEqual(read.files,Dictionary(uniqueKeysWithValues:photos.map { (AssetStore.hash($0),$0) }))
    }
    func testAMissingFileLeavesItsPlaceholderAndTheRestOfTheBoardSaves() throws {
        let store=store(),files=BoardFiles(store:store,key:nil),kept=Data("kept".utf8),gone=AssetStore.hash(Data("gone".utf8))
        let board=Board(items:[item(.image(ImagePayload(hash:gone)),0),item(.card(CardPayload(title:"a",hash:store.addImage(kept,for:nil))),100),item(.text(TextPayload(text:"Hallo")),200)])
        let read=try XCTUnwrap(BoardDocument.read(BoardDocument.write(board,files:files)))
        XCTAssertEqual(read.board,board,"the item without its file stays");XCTAssertEqual(read.files,[AssetStore.hash(kept):kept])
    }
    func testAFormatOneDocumentStillReads() throws {
        let bytes=Data("photo".utf8),board=Board(items:[item(.image(ImagePayload(hash:AssetStore.hash(bytes))),0),BoardItem(id:UUID(),ink:ink())])
        let read=try XCTUnwrap(BoardDocument.read(document(board,files:[AssetStore.hash(bytes):bytes],format:1)))
        XCTAssertEqual(read.board,board);XCTAssertEqual(read.files,[AssetStore.hash(bytes):bytes])
    }
    func testPasteOnAnotherBoardBringsTheBytesAlong() throws {
        let source=store(),target=store(),bytes=try photo(10_000,.orange),hash=source.addImage(bytes,for:nil)
        let from=BoardSession(board:Board(items:[item(.image(ImagePayload(hash:hash)),0)]),store:source)
        from.selectAll();from.copySelection()
        defer {BoardSession.clipboard=[];BoardSession.clipboardFiles=nil}
        let to=BoardSession(store:target);to.paste()
        XCTAssertEqual(to.board.items.count,1)
        XCTAssertEqual(try BoardDocument.read(BoardDocument.write(to.board,files:XCTUnwrap(to.files)))?.files,[hash:bytes])
    }
    func testAnImportPastWhatTheDocumentHoldsIsRefusedWithAMessage() throws {
        let store=store(),session=BoardSession(store:store)
        let first=try photo(BoardLimits.maxFileBytes*2/3,.red),second=try photo(BoardLimits.maxFileBytes/2,.blue)
        session.add(.image(ImagePayload(hash:store.addImage(first,for:nil))),size:CGSize(width:80,height:60))
        XCTAssertEqual(session.board.items.count,1);XCTAssertNil(session.refusal)
        session.add(.image(ImagePayload(hash:store.addImage(second,for:nil))),size:CGSize(width:80,height:60))
        XCTAssertEqual(session.board.items.count,1,"the second picture would make the board too big to save")
        XCTAssertEqual(session.history.past.count,1)
        XCTAssertNotNil(session.refusal,"the board says why")
        XCTAssertNoThrow(try BoardDocument.write(session.board,files:XCTUnwrap(session.files)))
    }
}
