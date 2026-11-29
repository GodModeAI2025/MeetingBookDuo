import XCTest
import ImageIO
import UIKit
import MeetingBookCore
@testable import MeetingBook

final class BoardPNGTests: XCTestCase {
    /// A clean picture as the board writer makes one: pixels only, through the shared walker.
    static func picture(width: Int=560,height: Int=400) throws -> Data {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let image=UIGraphicsImageRenderer(size:CGSize(width:width,height:height),format:format).image { context in
            UIColor.white.setFill();context.fill(CGRect(x:0,y:0,width:width,height:height))
            UIColor.red.setFill();context.fill(CGRect(x:width/8,y:height/8,width:width/2,height:height/3))
        }
        return try BoardPNG.cleanPNG(image.cgImage!)
    }
    /// A cycle of 251 bytes, so a chunk of 1 MB put in the wrong place changes the result.
    static func payload(_ count: Int) -> Data {
        let cycle=Data((0..<251).map { UInt8($0) });var data=Data(capacity:count)
        while data.count<count { data.append(cycle.prefix(count-data.count)) }
        return data
    }
    /// A board as stage 1 stores one: the same pixels twice, the preview with the marker, the original with the document and its files as well.
    static func board(payload: Data,files: [Data]=[],width: Int=560,height: Int=400) throws -> (original: Data,preview: Data) {
        let base=try picture(width:width,height:height)
        return (try BoardPNG.write(png:base,format:1,payload:payload,files:files),try BoardPNG.write(png:base,format:1))
    }
    /// The largest board the writer allows, give or take the picture: a full document and files up to `assetLimit`.
    static func fullBoard(width: Int=560,height: Int=400) throws -> (original: Data,preview: Data) {
        try board(payload:payload(BoardPNG.payloadLimit),files:[payload(BoardPNG.assetLimit-BoardPNG.payloadLimit-1_000_000)],width:width,height:height)
    }
    static func page(_ board: (original: Data,preview: Data),in store: NotebookStore) async throws -> PageContent {
        let original=try await store.assets.stage(data:board.original),preview=try await store.assets.stage(data:board.preview)
        var image=ImageElement(frame:.init(x:80,y:80,width:560,height:400),assetHash:try await store.assets.finalize(original),altText:"Board")
        image.previewAssetHash=try await store.assets.finalize(preview)
        var content=PageContent();content.version=2;content.images=[image]
        return content
    }
    /// Fully decoded RGBA pixels; a property read alone would not prove that ImageIO accepts the file.
    static func pixels(_ png: Data) -> Data? {
        guard let source=CGImageSourceCreateWithData(png as CFData,nil),let image=CGImageSourceCreateImageAtIndex(source,0,nil),
              let context=CGContext(data:nil,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        return context.data.map { Data(bytes:$0,count:image.width*image.height*4) }
    }

    func testRoundTripKeepsLayoutAndPixels() throws {
        let base=try Self.picture(),expected=try XCTUnwrap(Self.pixels(base)),preview=try BoardPNG.write(png:base,format:1)
        XCTAssertNil(BoardPNG.format(in:base));XCTAssertNil(BoardPNG.payload(in:base))
        XCTAssertEqual(BoardPNG.format(in:preview),1);XCTAssertNil(BoardPNG.payload(in:preview))
        for size in [1_000,10_000_000,BoardPNG.payloadLimit] {
            let payload=Self.payload(size),original=try BoardPNG.write(png:base,format:1,payload:payload)
            let decoded=Self.pixels(original),shown=UIImage(data:original)?.preparingForDisplay() != nil
            print("BOARDPNG imageio planned layout payload=\(size) bytes=\(original.count) decoded=\(decoded != nil) samePixels=\(decoded == expected) uiimage=\(shown)")
            XCTAssertEqual(decoded,expected,"\(size)");XCTAssertTrue(shown,"\(size)")
            XCTAssertEqual(BoardPNG.payload(in:original),payload,"\(size)");XCTAssertEqual(BoardPNG.format(in:original),1)
            let types=try BoardPNG.chunks(in:original).map(\.type)
            XCTAssertEqual(Array(types.prefix(2)),["IHDR","mbBr"]);XCTAssertEqual(types.last,"IEND")
            XCTAssertLessThan(try XCTUnwrap(types.lastIndex(of:"IDAT")),try XCTUnwrap(types.firstIndex(of:"mbBd")))
            XCTAssertEqual(types.filter { $0 == "mbBd" }.count,(size+BoardPNG.chunkLimit-1)/BoardPNG.chunkLimit)
            XCTAssertTrue(try BoardPNG.chunks(in:original).filter { $0.type == "mbBd" }.allSatisfy { $0.body.count<=BoardPNG.chunkLimit })
            // The original differs from its preview only by the document chunks.
            XCTAssertEqual(try BoardPNG.write(png:original,format:1),preview)
        }
    }
    func testFilesTravelAsRawChunksAfterTheDocumentAndLeaveWithIt() throws {
        let base=try Self.picture(),preview=try BoardPNG.write(png:base,format:1)
        let files=[Self.payload(2_500_000),Data(),Self.payload(10)],original=try BoardPNG.write(png:base,format:1,payload:Self.payload(1_000),files:files)
        XCTAssertEqual(BoardPNG.payload(in:original),Self.payload(1_000))
        XCTAssertEqual(BoardPNG.payload(in:original,type:"mbBf"),files.reduce(Data(),+),"the raw bytes, in order")
        let types=try BoardPNG.chunks(in:original).map(\.type)
        XCTAssertEqual(types.filter { $0 == "mbBf" }.count,4)
        XCTAssertLessThan(try XCTUnwrap(types.lastIndex(of:"mbBd")),try XCTUnwrap(types.firstIndex(of:"mbBf")))
        XCTAssertEqual(try BoardPNG.write(png:original,format:1),preview,"the original without its document and files is the preview")
        XCTAssertEqual(Self.pixels(original),Self.pixels(base))
        XCTAssertThrowsError(try BoardPNG.write(png:base,format:1,files:files),"files without a document")
        XCTAssertThrowsError(try BoardPNG.write(png:base,format:1,payload:Self.payload(1_000),files:[Self.payload(BoardPNG.assetLimit)]),"past the asset limit")
        let full=try Self.fullBoard()
        XCTAssertGreaterThan(full.original.count,39_000_000);XCTAssertLessThanOrEqual(full.original.count,BoardPNG.assetLimit)
        XCTAssertNotNil(UIImage(data:full.original)?.preparingForDisplay())
    }
    func testWriterRefusesWhatTheReaderOrTheValidatorsWouldRefuse() throws {
        let base=try Self.picture(width:20,height:10)
        XCTAssertThrowsError(try BoardPNG.write(png:base,format:1,payload:Self.payload(BoardPNG.payloadLimit+1)))
        XCTAssertThrowsError(try BoardPNG.write(png:base,format:1,payload:Data()))
        XCTAssertThrowsError(try BoardPNG.write(png:base,format:0))
        XCTAssertThrowsError(try BoardPNG.write(png:Data("not a picture".utf8),format:1))
        XCTAssertThrowsError(try BoardPNG.write(png:Data(base.dropLast(12)),format:1))
        XCTAssertThrowsError(try BoardPNG.write(png:Self.picture(width:BoardPNG.edgeLimit+1,height:1),format:1))
        XCTAssertNoThrow(try BoardPNG.write(png:Self.picture(width:BoardPNG.edgeLimit,height:1),format:1))
    }
    func testDamagedChunksReadAsPlainPictureWithoutCrash() throws {
        let base=try Self.picture(width:20,height:10),original=try BoardPNG.write(png:base,format:1,payload:Self.payload(3_000_000))
        let first=try XCTUnwrap(BoardPNG.chunks(in:original).first { $0.type == "mbBd" }),marker=try XCTUnwrap(BoardPNG.chunks(in:original).first { $0.type == "mbBr" })
        XCTAssertNil(BoardPNG.payload(in:Data(original.prefix(first.body.lowerBound+500))))
        var flipped=original;flipped[first.body.lowerBound+7] ^= 1;XCTAssertNil(BoardPNG.payload(in:flipped))
        for length: [UInt8] in [[255,255,255,240],[127,255,255,255],[0,15,66,65]] {
            var broken=original;broken.replaceSubrange(first.whole.lowerBound..<first.whole.lowerBound+4,with:length)
            XCTAssertNil(BoardPNG.payload(in:broken))
        }
        var badMarker=original;badMarker[marker.body.lowerBound+3] ^= 2;XCTAssertNil(BoardPNG.format(in:badMarker))
        // A document above the limit, put together by hand because the writer refuses it.
        let end=try XCTUnwrap(BoardPNG.chunks(in:base).last).whole
        var oversized=Data(base[..<end.lowerBound])
        for _ in 0...BoardPNG.payloadLimit/BoardPNG.chunkLimit { oversized.append(BoardPNG.chunk("mbBd",Self.payload(BoardPNG.chunkLimit))) }
        oversized.append(base[end]);XCTAssertNil(BoardPNG.payload(in:oversized))
        for garbage in [Data(),Data(repeating:0,count:7),Data(repeating:255,count:64),Data(original.prefix(9))] { XCTAssertNil(BoardPNG.payload(in:garbage));XCTAssertNil(BoardPNG.format(in:garbage)) }
    }
    func testAFileOfEmptyChunksStopsAtTheChunkLimit() throws {
        let base=try BoardPNG.write(png:Self.picture(width:20,height:10),format:1,payload:Self.payload(1_000)),parts=try BoardPNG.chunks(in:base)
        let header=parts[0].whole,empty=BoardPNG.chunk("zzZz",Data())
        func padded(_ count: Int) -> Data { var data=Data(base[..<header.upperBound]);for _ in 0..<count { data.append(empty) };data.append(base[header.upperBound...]);return data }
        XCTAssertEqual(try BoardPNG.chunks(in:padded(BoardPNG.chunkCountLimit-parts.count)).count,BoardPNG.chunkCountLimit,"a file at the limit reads")
        XCTAssertEqual(BoardPNG.payload(in:padded(BoardPNG.chunkCountLimit-parts.count)),Self.payload(1_000))
        XCTAssertThrowsError(try BoardPNG.chunks(in:padded(BoardPNG.chunkCountLimit-parts.count+1)))
        // A million empty chunks in front of the pixels: the walk gives up after the limit, without a list of a million entries.
        let hostile=padded(1_000_000)
        XCTAssertNil(BoardPNG.payload(in:hostile));XCTAssertNil(BoardPNG.format(in:hostile));XCTAssertThrowsError(try BoardPNG.chunks(in:hostile))
    }
    /// Records whether ImageIO still decodes a file with one chunk of 9 MB. This informs the 1 MB layout and does not gate it.
    func testSingleNineMegabyteChunkProbe() throws {
        let base=try Self.picture(),preview=try BoardPNG.write(png:base,format:1),end=try XCTUnwrap(BoardPNG.chunks(in:preview).last).whole
        let payload=Self.payload(9_000_000),probe=Data(preview[..<end.lowerBound])+BoardPNG.chunk("mbBd",payload)+preview[end]
        let source=CGImageSourceCreateWithData(probe as CFData,[kCGImageSourceShouldCache:false] as CFDictionary)
        let properties=source.flatMap { CGImageSourceCopyPropertiesAtIndex($0,0,nil) } != nil
        let decoded=Self.pixels(probe),shown=UIImage(data:probe)?.preparingForDisplay() != nil
        print("BOARDPNG probe single 9MB chunk properties=\(properties) decoded=\(decoded != nil) samePixels=\(decoded == Self.pixels(base)) uiimage=\(shown)")
        XCTAssertEqual(BoardPNG.payload(in:probe),payload)
    }
}
