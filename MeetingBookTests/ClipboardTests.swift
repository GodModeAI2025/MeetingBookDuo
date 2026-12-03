import XCTest
import MeetingBookCore
import UniformTypeIdentifiers
@testable import MeetingBook
@MainActor final class ClipboardTests: XCTestCase {
    func testRejectsUnsupportedAndMissingAssets() throws {
        var content=PageContent();content.images=[ImageElement(frame:.init(x:56,y:64,width:100,height:100),assetHash:String(repeating:"a",count:64),altText:"alt")]
        let payload=PageClipboard(content:content,assets:[:],fonts:[])
        XCTAssertThrowsError(try payload.validate())
        var unsupported=PageClipboard(content:PageContent(),assets:[:],fonts:[]);unsupported.version=2
        XCTAssertThrowsError(try unsupported.validate())
    }
}

extension ClipboardTests {
    func testRejectsHashValidButInvalidDrawingBytes() throws {
        let bytes=Data("not PencilKit".utf8),hash=AssetStore.hash(Data("not PencilKit".utf8))
        var content=PageContent();content.drawingAssetHash=hash
        XCTAssertThrowsError(try PageClipboard(content:content,assets:[hash:bytes],fonts:[]).validate())
    }
}

extension ClipboardTests {
    func testBoardPicturePassesValidationAndCopiesByteForByte() throws {
        let board=try BoardPNGTests.fullBoard(width:2160,height:1543)
        var image=ImageElement(frame:.init(x:80,y:80,width:560,height:400),assetHash:AssetStore.hash(board.original),altText:"Board");image.previewAssetHash=AssetStore.hash(board.preview)
        var content=PageContent();content.version=2;content.images=[image]
        let payload=PageClipboard(content:content,assets:[image.assetHash:board.original,image.previewAssetHash!:board.preview],fonts:[]);try payload.validate()
        let encoded=try JSONEncoder().encode(payload);XCTAssertLessThanOrEqual(encoded.count,140_000_000)
        let pasted=try JSONDecoder().decode(PageClipboard.self,from:encoded);try pasted.validate()
        XCTAssertEqual(pasted.assets,payload.assets);XCTAssertEqual(BoardPNG.payload(in:pasted.assets[image.assetHash]!),BoardPNGTests.payload(BoardPNG.payloadLimit))
        XCTAssertEqual(BoardPNG.format(in:pasted.assets[image.previewAssetHash!]!),1)
        // Package import and sync activation check each hash of a picture on its own, the preview with its 4096 px limit.
        for hash in [image.assetHash,image.previewAssetHash!] {
            var item=ImageElement(frame:image.frame,assetHash:hash,altText:image.altText);if hash == image.previewAssetHash { item.previewAssetHash=hash }
            var isolated=PageContent();isolated.version=2;isolated.images=[item]
            try PageClipboard(content:isolated,assets:[hash:payload.assets[hash]!],fonts:[]).validate()
        }
    }
}

// Build 32 on the Duo: "Seite oder Bild einsetzen" answered with "Diese Datei ist ungültig oder zu groß." for whatever the clipboard held.
extension ClipboardTests {
    private func session() async throws -> EditorSession {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        return EditorSession(store:store,snapshot:try await store.createNote(title:"Paste",contents:[PageContent()]))
    }
    private func gif(frames: Int) throws -> Data {
        let data=NSMutableData(),destination=try XCTUnwrap(CGImageDestinationCreateWithData(data,UTType.gif.identifier as CFString,frames,nil))
        for color in [UIColor.systemTeal,.systemOrange].prefix(frames) {
            let format=UIGraphicsImageRendererFormat();format.scale=1
            let image=UIGraphicsImageRenderer(size:CGSize(width:40,height:30),format:format).image { color.setFill();$0.fill(CGRect(x:0,y:0,width:40,height:30)) }
            CGImageDestinationAddImage(destination,try XCTUnwrap(image.cgImage),nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination));return data as Data
    }
    func testAnyPictureOnTheClipboardIsPasted() async throws {
        let board=UIPasteboard.withUniqueName();defer { UIPasteboard.remove(withName:board.name) }
        XCTAssertFalse(PageClipboard.offers(board),"An empty clipboard offers nothing")
        board.setData(try gif(frames:2),forPasteboardType:UTType.gif.identifier)
        XCTAssertTrue(PageClipboard.offers(board),"A picture is seen by its type, without reading it")
        let session=try await session();try await PageClipboard.paste(into:session,from:board)
        XCTAssertEqual(session.activeContent.images.count,1,"A GIF of two frames comes in as its first picture")
        XCTAssertEqual(session.activeContent.images.first?.frame.width ?? 0,40,accuracy:0.01)
    }
    // The picture is converted off the main actor, so the page can be turned meanwhile. It still lands where Paste was asked for.
    func testAPictureConvertedWhileThePageTurnsStaysOnItsPage() async throws {
        let board=UIPasteboard.withUniqueName();defer { UIPasteboard.remove(withName:board.name) }
        board.setData(try gif(frames:2),forPasteboardType:UTType.gif.identifier)
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Paste",contents:[PageContent(),PageContent()]),session=EditorSession(store:store,snapshot:note)
        let paste=Task { try await PageClipboard.paste(into:session,from:board) }
        await Task.yield();session.select(pageID:note.pages[1].id)
        try await paste.value
        XCTAssertEqual(session.drafts[note.pages[0].id]?.content.images.count,1);XCTAssertTrue(session.activeContent.images.isEmpty);XCTAssertTrue(session.pendingAssetWrites.isEmpty)
    }
    // A library photo the import would refuse is asked from Photos as a still picture; this is how the two are told apart.
    func testAPictureTheImportRefusesIsToldFromOneItTakes() async throws {
        XCTAssertTrue(ImageImportService.needsStill(try gif(frames:2)),"An animation");XCTAssertFalse(ImageImportService.needsStill(try gif(frames:1)),"One picture goes in as it is")
        XCTAssertTrue(ImageImportService.needsStill(Data(count:25_000_001)),"Above the limit of the import");XCTAssertFalse(ImageImportService.needsStill(Data("no picture".utf8)),"What cannot be read is left to the import to refuse")
        // The system picker hands over the raw file, so its still picture is made here.
        let bytes=try gif(frames:2),item=NSItemProvider()
        item.registerDataRepresentation(forTypeIdentifier:UTType.gif.identifier,visibility:.all) { done in done(bytes,nil);return nil }
        let picked=try await SourcesSheet.pictureData(.picked(item)),data=try XCTUnwrap(picked)
        XCTAssertFalse(ImageImportService.needsStill(data),"A picked GIF comes in as its first picture");XCTAssertEqual(UIImage(data:data)?.size,CGSize(width:40,height:30))
    }
    func testAClipboardWithoutPageOrPictureSaysSo() async throws {
        let board=UIPasteboard.withUniqueName();defer { UIPasteboard.remove(withName:board.name) }
        let session=try await session()
        // The entry is always open, so an empty clipboard and one with text alone both have to answer in words.
        do { try await PageClipboard.paste(into:session,from:board);XCTFail("Nothing to paste") }
        catch { XCTAssertEqual(error.localizedDescription,String(localized:"The clipboard holds no page and no picture.")) }
        board.string="Milk";XCTAssertFalse(PageClipboard.offers(board),"Text is no page and no picture, so Paste reads nothing of it")
        do { try await PageClipboard.paste(into:session,from:board);XCTFail("Nothing to paste") }
        catch { XCTAssertFalse(error is NotebookError,"not the file error: \(error)");XCTAssertEqual(error.localizedDescription,String(localized:"The clipboard holds no page and no picture.")) }
        // A picture that says it is a PNG and is none is named as a picture nobody can read, not as an empty clipboard.
        board.setData(Data("not a picture".utf8),forPasteboardType:UTType.png.identifier);XCTAssertTrue(PageClipboard.offers(board))
        do { try await PageClipboard.paste(into:session,from:board);XCTFail("Nothing usable to paste") }
        catch { XCTAssertEqual(error.localizedDescription,String(localized:"The picture on the clipboard cannot be read or is too large.")) }
        XCTAssertTrue(session.activeContent.images.isEmpty)
    }
}
