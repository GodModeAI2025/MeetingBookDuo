import UIKit
import XCTest
@testable import MeetingBook

/// Import von draw.io-Bibliotheken mit einer selbst gebauten Bibliothek, alle Eintragsarten.
final class DrawioLibraryTests: XCTestCase {
    private let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='40' height='20' viewBox='0 0 40 20'><title>Rotes Feld</title><rect width='40' height='20' fill='red'/></svg>"
    private let svgPlain = "<svg xmlns='http://www.w3.org/2000/svg' width='10' height='10'><circle cx='5' cy='5' r='5'/></svg>"

    private func png() -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 8, height: 4), format: format).pngData { UIColor.blue.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 8, height: 4)) }
    }

    private func model(image: String) -> String { "<mxGraphModel><root><mxCell id=\"0\"/><mxCell id=\"1\" parent=\"0\"/><mxCell id=\"2\" value=\"\" style=\"shape=image;image=\(image);\" vertex=\"1\" parent=\"1\"><mxGeometry width=\"10\" height=\"10\" as=\"geometry\"/></mxCell></root></mxGraphModel>" }

    private func library() throws -> Data {
        let b64 = Data(svgPlain.utf8).base64EncodedString()
        let packed = try (Data(model(image: "data:image/svg+xml,\(Data(svg.utf8).base64EncodedString())").addingPercent().utf8) as NSData).compressed(using: .zlib) as Data
        let entries: [[String: Any]] = [
            ["data": "data:image/svg+xml;base64,\(b64)", "w": 10, "h": 10, "title": "Kreis"],
            ["data": "data:image/png;base64,\(png().base64EncodedString())", "w": 8, "h": 4],
            ["xml": model(image: "data:image/svg+xml,\(Data(svg.utf8).base64EncodedString())"), "w": 40, "h": 20],
            ["xml": packed.base64EncodedString(), "w": 40, "h": 20, "title": "Doppelt"],
            ["xml": model(image: "https://example.com/a.png"), "w": 1, "h": 1],
            ["xml": "<mxGraphModel><root><mxCell id=\"2\" style=\"rounded=1;\" vertex=\"1\"/></root></mxGraphModel>", "w": 1, "h": 1],
            ["data": "data:application/pdf;base64,AAAA", "w": 1, "h": 1],
            ["data": "data:image/svg+xml;base64,\(b64)", "w": 10, "h": 10, "title": "Kreis nochmal"],
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: entries), as: UTF8.self)
        let escaped = json.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        return Data("<mxlibrary>\(escaped)</mxlibrary>".utf8)
    }

    func testParseAllEntryKinds() throws {
        let parsed = try DrawioImport.parse(library(), name: "Test")
        XCTAssertEqual(parsed.items.map(\.title), ["Kreis", "Test 2", "Rotes Feld"])
        XCTAssertEqual(parsed.items.map(\.isSVG), [true, false, true])
        XCTAssertEqual(parsed.duplicates, 2, "komprimierte Fassung und Kreis nochmal")
        XCTAssertEqual(parsed.external, 1)
        XCTAssertEqual(parsed.geometry, 1)
        XCTAssertEqual(parsed.broken, 1)
    }

    func testCompressedModelRoundTrip() throws {
        let xml = model(image: "data:image/svg+xml,AAAA")
        let packed = try (Data(xml.addingPercent().utf8) as NSData).compressed(using: .zlib) as Data
        XCTAssertEqual(DrawioImport.modelXML(packed.base64EncodedString()), xml)
        XCTAssertEqual(DrawioImport.modelXML(xml), xml)
    }

    func testInflateRespectsLimit() throws {
        let big = Data(repeating: 65, count: 200_000)
        let packed = try (big as NSData).compressed(using: .zlib) as Data
        XCTAssertEqual(DrawioImport.inflate(packed)?.count, big.count)
        XCTAssertNil(DrawioImport.inflate(packed, limit: 100_000))
        XCTAssertNil(DrawioImport.modelXML(Data(repeating: 1, count: 20).base64EncodedString()))
    }

    @MainActor
    func testBlankSnapshotDetected() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let clear = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: format).image { _ in }
        let filled = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: format).image { c in
            UIColor.black.setFill(); c.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        XCTAssertTrue(SVGRasterizer.isBlank(clear))
        XCTAssertFalse(SVGRasterizer.isBlank(filled))
    }

    func testNotALibrary() {
        XCTAssertThrowsError(try DrawioImport.parse(Data("<html/>".utf8), name: "x"))
    }

    func testStoreSaveRenameDeleteSearch() throws {
        let folder = URL.temporaryDirectory.appending(path: "userlib-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = UserLibraryStore(folder: folder)
        let entry = UserLibrary.Entry(id: UUID(), title: "Server Rack", width: 10, height: 20)
        let library = UserLibrary(id: UUID(), name: "Netz", entries: [entry])
        try store.save(library, images: [entry.id: png()])
        XCTAssertEqual(store.list(), [library])
        XCTAssertEqual(UserLibraryStore.search([library], query: "rack netz").count, 1)
        XCTAssertEqual(UserLibraryStore.search([library], query: "rack cloud").count, 0)
        let umlaut = UserLibrary(id: UUID(), name: "Eigene", entries: [UserLibrary.Entry(id: UUID(), title: "Gebäude Rot", width: 1, height: 1)])
        XCTAssertEqual(UserLibraryStore.search([umlaut], query: "gebaeude").count, 1, "ä wie ae")
        XCTAssertEqual(UserLibraryStore.search([umlaut], query: "Gebäudes").count, 1, "Endung")
        store.rename(library.id, to: " Netzwerk ")
        XCTAssertEqual(store.list().first?.name, "Netzwerk")
        store.delete(library.id)
        XCTAssertTrue(store.list().isEmpty)
    }

    func testImporterEndToEnd() async throws {
        let folder = URL.temporaryDirectory.appending(path: "userlib-\(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "Meine Sammlung.xml")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try library().write(to: file)
        let store = UserLibraryStore(folder: folder.appending(path: "store"))
        let report = try await DrawioImporter.run(file, store: store) { _, _ in }
        XCTAssertEqual(report.library.name, "Meine Sammlung")
        XCTAssertEqual(report.library.entries.count, 3)
        let saved = try XCTUnwrap(store.list().first)
        let image = try XCTUnwrap(UIImage(contentsOfFile: store.imageFile(saved.id, saved.entries[2].id).path))
        XCTAssertEqual(max(image.size.width * image.scale, image.size.height * image.scale), 512, accuracy: 1)
        // Durchsichtig: die Ecke des Kreises ist ohne Farbe.
        let circle = try XCTUnwrap(UIImage(contentsOfFile: store.imageFile(saved.id, saved.entries[0].id).path)?.cgImage)
        let pixels = try XCTUnwrap(circle.dataProvider?.data as Data?)
        XCTAssertEqual(pixels[3], 0, "obere linke Ecke durchsichtig")
        XCTAssertTrue(DrawioLibraryTests.nonEmpty(pixels))
    }

    private static func nonEmpty(_ pixels: Data) -> Bool { pixels.contains { $0 != 0 } }
}

private extension String {
    func addingPercent() -> String { addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? self }
}
