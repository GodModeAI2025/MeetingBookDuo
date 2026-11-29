import Observation
import SwiftUI
import UIKit
import Vision
import XCTest
@testable import MeetingBook

/// Paket M: Bild- und Kartenpayload, Serialisierung, Maske, Zuschnitt, Kartenname, Datei-Ablage und das Tafel-JPEG mit Bild.
final class MediaItemTests: XCTestCase {
    private func temporaryStore() -> BoardStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: "media-tests-\(UUID())", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return BoardStore(folder: folder)
    }

    private func sampleJPEG(_ size: CGSize = CGSize(width: 480, height: 320)) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return image.jpegData(compressionQuality: 0.9)!
    }

    // MARK: Payload und Namen

    func testImageNameAndSummary() {
        XCTAssertEqual(ImagePayload(hash: "abc").name, "Bild")
        XCTAssertTrue(ImagePayload(hash: "abc").keepsAspect)
        XCTAssertEqual(ImagePayload(hash: "abc").summary(in: Board()), "Bild")
        XCTAssertEqual(ImagePayload(hash: "abc", caption: "Gartenhaus").summary(in: Board()), "Bild „Gartenhaus“")
    }

    func testCardNameAndSummary() {
        XCTAssertEqual(CardPayload(title: "Clip.mov").name, "Karte")
        XCTAssertEqual(CardPayload(title: "Clip.mov").summary(in: Board()), "Datei „Clip.mov“")
    }

    func testCardIconByType() {
        XCTAssertEqual(CardPayload(title: "x", fileName: "Clip.mov").icon, "film")
        XCTAssertEqual(CardPayload(title: "x", fileName: "Ton.mp3").icon, "waveform")
        XCTAssertEqual(CardPayload(title: "x", fileName: "Konzept.pdf").icon, "doc.richtext")
        XCTAssertEqual(CardPayload(title: "x", fileName: "paket.zip").icon, "doc.zipper")
        XCTAssertEqual(CardPayload(title: "x", fileName: "daten.xyz").icon, "doc", "unbekannte Endung bleibt das Blatt")
        XCTAssertEqual(CardPayload(title: "x", fileName: nil).icon, "doc")
    }

    // MARK: Maske

    func testMaskClipsToOvalRectangleKeepsCorners() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let corner = CGPoint(x: 2, y: 2)
        XCTAssertTrue(ImagePayload(hash: "x").clip.path(in: rect).contains(corner), "ohne Maske bleibt die Ecke")
        XCTAssertFalse(ImagePayload(hash: "x", mask: .oval).clip.path(in: rect).contains(corner), "das Oval schneidet die Ecke ab")
    }

    func testCornerRadiusRoundsRectangle() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        let corner = CGPoint(x: 1, y: 1)
        XCTAssertTrue(ImagePayload(hash: "x", cornerRadius: 0).clip.path(in: rect).contains(corner))
        XCTAssertFalse(ImagePayload(hash: "x", cornerRadius: 30).clip.path(in: rect).contains(corner), "runde Ecken lassen die Spitze weg")
    }

    // MARK: Zuschnitt und Größe

    func testPlaceSizeKeepsImageAspect() {
        let size = MediaImport.size(for: CGSize(width: 1000, height: 500))
        XCTAssertEqual(size.width / size.height, 2, accuracy: 0.01)
        XCTAssertEqual(max(size.width, size.height), MediaImport.placeEdge, accuracy: 0.5)
    }

    func testCroppedHeightMatchesCropAspect() {
        let pixels = CGSize(width: 480, height: 320)
        // Voller Ausschnitt: Höhe folgt dem Bild-Seitenverhältnis.
        XCTAssertEqual(MediaImport.croppedHeight(width: 240, crop: CGRect(x: 0, y: 0, width: 1, height: 1), pixels: pixels), 160, accuracy: 0.5)
        // Halbe Höhe abgeschnitten: der Rahmen wird halb so hoch.
        XCTAssertEqual(MediaImport.croppedHeight(width: 240, crop: CGRect(x: 0, y: 0, width: 1, height: 0.5), pixels: pixels), 80, accuracy: 0.5)
        // Schmaler Streifen: hochkant.
        XCTAssertEqual(MediaImport.croppedHeight(width: 100, crop: CGRect(x: 0, y: 0, width: 0.25, height: 1), pixels: pixels), 100 * (320 / 120), accuracy: 0.5)
    }

    // MARK: Serialisierung, alte Tafeln

    func testImagePayloadRoundTrips() throws {
        var payload = ImagePayload(hash: "deadbeef")
        payload.caption = "Skizze"
        payload.crop = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
        payload.cornerRadius = 24
        payload.mask = .oval
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .image(payload))
        let back = try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back, item)
    }

    func testCardPayloadRoundTrips() throws {
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .card(CardPayload(title: "Clip.mov", hash: "abc", fileName: "Clip.mov")))
        let back = try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back, item)
    }

    func testOldImageDataLeavesNewFieldsNil() throws {
        let payload = try JSONDecoder().decode(ImagePayload.self, from: Data(#"{"hash":"x"}"#.utf8))
        XCTAssertEqual(payload.hash, "x")
        XCTAssertNil(payload.caption)
        XCTAssertNil(payload.crop)
        XCTAssertNil(payload.cornerRadius)
        XCTAssertNil(payload.mask)
        XCTAssertNil(payload.file)
        XCTAssertNil(payload.fileName)
    }

    func testOldImageOnABoardLoadsWithoutFrame() throws {
        let json = #"[{"id":"\#(UUID().uuidString)","center":[0,0],"size":[100,50],"rotation":0,"locked":false,"opacity":1,"style":{"lineWidth":2},"content":{"image":{"_0":{"hash":"x","mask":"oval"}}}}]"#
        let board = Board(items: try JSONDecoder().decode([BoardItem].self, from: Data(json.utf8)))
        guard case .image(let payload)? = board.items.first?.content else { return XCTFail("kein Bild") }
        XCTAssertEqual(payload.mask, .oval, "die alte Maske bleibt")
        XCTAssertNil(board.items.first?.style.stroke, "kein Rahmen")
        XCTAssertNil(board.items.first?.shadow)
    }

    func testOldCardDataLeavesNewFieldsNil() throws {
        let payload = try JSONDecoder().decode(CardPayload.self, from: Data(#"{"title":"Alt.mov"}"#.utf8))
        XCTAssertEqual(payload.title, "Alt.mov")
        XCTAssertNil(payload.hash)
        XCTAssertNil(payload.fileName)
    }

    // MARK: Datei-Ablage über den Kern

    @MainActor
    func testAddImageStoresFileAndAddsItem() {
        let store = temporaryStore()
        let session = BoardSession(board: Board(), store: store, key: nil)
        MediaImport.add(data: sampleJPEG(), in: session)
        XCTAssertEqual(session.board.items.count, 1)
        guard case .image(let payload) = session.board.items.first?.content else { return XCTFail("kein Bild") }
        XCTAssertFalse(payload.hash.isEmpty)
        XCTAssertNotNil(BoardImages.image(payload.hash, files: session.files), "das Bild liegt im Cache und erscheint sofort")
        // Die Bytes landen als Datei nach Hash, nicht im Board-JSON.
        _ = try? store.load(nil) // wartet, bis die asynchrone Schreibung liegt
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.imageFile(payload.hash, for: nil).path(percentEncoded: false)))
        XCTAssertFalse(String(data: try! JSONEncoder().encode(session.board), encoding: .utf8)!.contains("base64"))
    }

    @MainActor
    func testFilePreviewKeepsOriginalAndText() throws {
        let store = temporaryStore()
        let session = BoardSession(board: Board(), store: store, key: nil)
        let original = Data("Budget 42000".utf8)
        MediaImport.addPreview(image: MediaImport.placeholder("Notiz.txt"), original: original, name: "Notiz.txt", text: "Budget\n  42000", in: session)
        guard case .image(let payload)? = session.board.items.first?.content else { return XCTFail("kein Bild") }
        XCTAssertEqual(payload.name, "Datei")
        XCTAssertEqual(payload.fileName, "Notiz.txt")
        XCTAssertEqual(payload.summary(in: session.board), "Datei „Notiz.txt“: Budget 42000", "der Text geht in einer Zeile ans Modell")
        let file = try XCTUnwrap(payload.file)
        _ = try? store.load(nil)
        XCTAssertEqual(try Data(contentsOf: store.imageFile(file, for: nil)), original, "das Original liegt im Hash-Speicher")
        session.settle()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.imageFile(file, for: nil).path(percentEncoded: false)), "Aufräumen lässt das Original liegen")
    }

    @MainActor
    func testAddFileMakesAnImageNotACard() async throws {
        let store = temporaryStore()
        let session = BoardSession(board: Board(), store: store, key: nil)
        await MediaImport.addFile(data: Data("Budget 42000 für das Gartenhaus".utf8), name: "Notiz.txt", in: session)
        XCTAssertEqual(session.board.items.count, 1)
        guard case .image(let payload)? = session.board.items.first?.content else { return XCTFail("eine Datei wird ein Bild, keine Karte") }
        XCTAssertNotNil(payload.file)
        XCTAssertEqual(payload.fileName, "Notiz.txt")
        XCTAssertNil(payload.text, "MeetingBook liest keinen Text aus einer Datei")
        XCTAssertNotNil(BoardImages.image(payload.hash, files: session.files))
    }

    @MainActor
    func testOldCardLoadsAndTurnsIntoAnImage() async throws {
        let store = temporaryStore()
        let original = Data("Alte Notiz".utf8)
        let hash = store.addImage(original, for: nil)
        _ = try? store.load(nil) // wartet, bis die Datei liegt
        let json = #"[{"id":"\#(UUID().uuidString)","center":[10,20],"size":[180,130],"rotation":0,"locked":false,"opacity":1,"style":{"lineWidth":2},"content":{"card":{"_0":{"title":"Notiz.txt","hash":"\#(hash)","fileName":"Notiz.txt"}}}},{"id":"\#(UUID().uuidString)","center":[400,0],"size":[180,130],"rotation":0,"locked":false,"opacity":1,"style":{"lineWidth":2},"content":{"card":{"_0":{"title":"Uralt.mov"}}}}]"#
        let board = Board(items: try JSONDecoder().decode([BoardItem].self, from: Data(json.utf8)))
        let session = BoardSession(board: board, store: store, key: nil)
        let before = session.board
        await MediaImport.convertCards(Set(board.items.map(\.id)), in: session)
        guard case .image(let first) = session.board.items[0].content, case .image(let second) = session.board.items[1].content else {
            return XCTFail("beide Karten sind Bilder")
        }
        XCTAssertEqual(first.file, hash, "das Original bleibt dieselbe Datei")
        XCTAssertEqual(first.fileName, "Notiz.txt")
        XCTAssertEqual(session.board.items[0].center, CGPoint(x: 10, y: 20))
        XCTAssertEqual(session.board.items[0].size.width, 180, "die Breite bleibt")
        XCTAssertNil(second.file, "eine Karte ohne Datei bekommt nur ihr Symbolbild")
        session.undo()
        XCTAssertEqual(session.board, before, "ein Schritt Rückgängig")
    }

    @MainActor
    func testCircleMaskSquaresTheFrameAndCropsTheMiddle() {
        var item = BoardItem(center: .zero, size: CGSize(width: 200, height: 100), style: BoardStyle(fill: nil, stroke: nil), content: .image(ImagePayload(hash: "x")))
        MediaStyle.setMask(.circle, of: &item)
        XCTAssertEqual(item.size, CGSize(width: 100, height: 100))
        guard case .image(let payload) = item.content else { return XCTFail() }
        XCTAssertEqual(payload.mask, .circle)
        XCTAssertEqual(payload.crop, CGRect(x: 0.25, y: 0, width: 0.5, height: 1), "die Mitte, nicht gestaucht")
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertFalse(payload.clip.path(in: rect).contains(CGPoint(x: 3, y: 3)))
        XCTAssertTrue(payload.clip.path(in: rect).contains(CGPoint(x: 50, y: 50)))
    }

    func testEveryMaskHasAnOutline() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        for mask in ImageMask.allCases {
            XCTAssertFalse(ImagePayload(hash: "x", mask: mask).clip.path(in: rect).isEmpty, mask.label)
            XCTAssertTrue(ImagePayload(hash: "x", mask: mask).clip.path(in: rect).contains(CGPoint(x: 50, y: 55)), mask.label)
        }
    }

    // MARK: Einfügen aus der Zwischenablage des Systems

    func testPastedContentComesAsImageAddressOrText() async throws {
        guard case .text(let text) = try await BoardPasted(importing: Data("Hallo Tafel".utf8), contentType: .utf8PlainText) else { return XCTFail("Text") }
        XCTAssertEqual(text, "Hallo Tafel")
        // Der Knopf des Systems nimmt auch JPEG und PNG als Bild (im Simulator mit einer Probe geprüft), dieser Weg nur den Typ selbst.
        guard case .image(let data) = try await BoardPasted(importing: sampleJPEG(), contentType: .image) else { return XCTFail("Bild") }
        XCTAssertEqual(data, sampleJPEG())
    }

    @MainActor
    func testPastedTextBecomesATextFieldThatShowsAllOfIt() throws {
        let session = BoardSession(board: Board()) // Text braucht keinen Speicher
        MediaImport.paste([.text("  Hallo Tafel\n")], in: session)
        let short = try XCTUnwrap(session.board.items.last)
        guard case .text(let payload) = short.content else { return XCTFail("ein Textfeld") }
        XCTAssertEqual(payload.text, "Hallo Tafel", "ohne Leerraum am Rand")
        XCTAssertLessThan(short.size.width, 320, "so breit wie der Text")
        XCTAssertGreaterThanOrEqual(short.size.height, TableGeometry.minRowHeight)
        XCTAssertEqual(session.selection, [short.id], "gewählt wie alles Neue")
        let long = String(repeating: "Netzanschluss für das Gartenhaus ", count: 20)
        MediaImport.paste([.text(long)], in: session)
        let wide = try XCTUnwrap(session.board.items.last)
        XCTAssertEqual(wide.size.width, 320, "langer Text bricht um")
        XCTAssertEqual(wide.size.height, TableGeometry.measuredHeight(long.trimmingCharacters(in: .whitespaces), width: 320, style: BoardTextStyle()), "und ist so hoch, dass nichts fehlt")
        XCTAssertGreaterThan(wide.size.height, short.size.height * 4)
        MediaImport.paste([.text(" \n ")], in: session)
        XCTAssertEqual(session.board.items.count, 2, "Leerraum allein bringt nichts")
        MediaImport.paste([.text(String(repeating: "Zeile\n", count: 3000))], in: session)
        let document = try XCTUnwrap(session.board.items.last)
        XCTAssertEqual(document.size.height, BoardGeometry.side / 10, "ein ganzes Dokument hängt nicht über den Rand der Fläche, der Rest wird abgeschnitten")
    }

    @MainActor
    func testAPastedWebAddressBecomesTextOtherAddressesNot() throws {
        let session = BoardSession(board: Board())
        MediaImport.paste([.link(URL(string: "https://example.com/strom")!), .link(URL(fileURLWithPath: "/tmp/Bericht.pdf")), .link(URL(string: "mailto:a@b.de")!)], in: session)
        XCTAssertEqual(session.board.items.count, 1, "nur die Webadresse, ein Pfad im Gerät hülfe dem Modell nicht")
        guard case .text(let payload) = session.board.items.first?.content else { return XCTFail("die Adresse als Text") }
        XCTAssertEqual(payload.text, "https://example.com/strom")
        XCTAssertTrue(BoardOutput.text(session.board).contains("https://example.com/strom"), "das Modell liest die Adresse")
    }

    @MainActor
    func testAPastedImageLandsLikeAPhoto() {
        let session = BoardSession(board: Board(), store: temporaryStore(), key: nil)
        MediaImport.paste([.image(sampleJPEG())], in: session)
        guard case .image? = session.board.items.first?.content else { return XCTFail("ein Bild") }
        let bare = BoardSession(board: Board())
        MediaImport.paste([.image(sampleJPEG())], in: bare)
        XCTAssertTrue(bare.board.items.isEmpty, "ohne Speicher wie bei „Fotos“ nichts")
    }

    @MainActor
    func testOwnCopyWinsUntilSomethingNewerIsCopiedElsewhere() {
        let shape = BoardItem(center: .zero, size: CGSize(width: 80, height: 40), content: .shape(ShapePayload()))
        let session = BoardSession(board: Board(items: [shape]))
        session.select([shape.id])
        session.copySelection()
        XCTAssertTrue(session.pastesOwnCopy, "gleich nach dem Kopieren die eigene Kopie")
        UIPasteboard.general.string = "anderswo kopiert"
        XCTAssertFalse(session.pastesOwnCopy, "danach geht die Zwischenablage des Systems vor")
        session.copySelection()
        XCTAssertTrue(session.pastesOwnCopy)
        BoardSession.clipboard = []
    }

    /// „Mehr“ wählt zwischen dem eigenen Knopf und dem des Systems, wenn es gebaut wird, nicht beim Öffnen. Also muss jede neue Kopie es neu bauen.
    @MainActor
    func testEveryNewCopyRebuildsMehr() {
        let a = BoardItem(center: .zero, size: CGSize(width: 80, height: 40), content: .shape(ShapePayload()))
        let b = BoardItem(center: CGPoint(x: 200, y: 0), size: CGSize(width: 80, height: 40), content: .shape(ShapePayload()))
        let session = BoardSession(board: Board(items: [a, b]))
        session.select([a.id])
        session.copySelection()
        UIPasteboard.general.string = "in Safari kopiert"
        session.select([b.id])
        let rebuilt = expectation(description: "B kopiert: neu bauen, obwohl Einsetzen schon an war")
        withObservationTracking { _ = session.pastesOwnCopy } onChange: { rebuilt.fulfill() }
        session.copySelection()
        wait(for: [rebuilt], timeout: 1)
        XCTAssertTrue(session.pastesOwnCopy)
        // Kopiert die App selbst etwas, etwa den Markdown der Mindmap, meldet das System es. Darauf hört `BoardMoreMenu`.
        expectation(forNotification: UIPasteboard.changedNotification, object: nil)
        UIPasteboard.general.string = "Markdown der Mindmap"
        waitForExpectations(timeout: 1)
        XCTAssertFalse(session.pastesOwnCopy)
        BoardSession.clipboard = []
    }

    @MainActor
    func testWithoutStoreNothingIsAdded() {
        let session = BoardSession(board: Board()) // kein Speicher, reiner Demo-Fall
        MediaImport.add(data: sampleJPEG(), in: session)
        XCTAssertTrue(session.board.items.isEmpty, "ohne Speicherort kommt kein Bild auf die Tafel")
    }

    // MARK: Tafel-JPEG mit Bild (K5 für Medien)

    @MainActor
    func testRenderedBoardJPEGContainsTheImage() throws {
        let store = temporaryStore()
        let files = BoardFiles(store: store, key: nil)
        let jpeg = sampleJPEG()
        let hash = store.addImage(jpeg, for: nil)
        BoardImages.store(hash, UIImage(data: jpeg)!) // deterministisch aus dem Cache, nicht aus der asynchronen Datei
        let board = Board(items: [BoardItem(center: .zero, size: CGSize(width: 240, height: 160), style: BoardStyle(fill: nil, stroke: nil), content: .image(ImagePayload(hash: hash)))])

        guard let rendered = BoardOutput.jpeg(board, displayScale: 2, files: files) else {
            throw XCTSkip("ImageRenderer liefert ohne App-Host kein Bild")
        }
        let average = try XCTUnwrap(averageColor(rendered))
        // Ein leeres (weißes) Bild hätte alle Kanäle nahe 255. Das blaue Beispielbild zieht sie klar darunter.
        XCTAssertLessThan(min(average.r, average.g, average.b), 235, "das Bild erscheint im Tafel-JPEG, der Grund ist nicht nur weiß")
    }

    /// Rahmen und Schatten kommen ins Bild ans Modell, so wie das Papier sie zeigt.
    @MainActor
    func testRenderedBoardShowsFrameAndShadow() throws {
        let store = temporaryStore()
        let files = BoardFiles(store: store, key: nil)
        let jpeg = sampleJPEG()
        let hash = store.addImage(jpeg, for: nil)
        BoardImages.store(hash, UIImage(data: jpeg)!)
        var item = BoardItem(center: .zero, size: CGSize(width: 240, height: 160), style: BoardStyle(fill: nil, stroke: BoardPalette.swatches[2].color, lineWidth: 8),
                             content: .image(ImagePayload(hash: hash, pdf: "Bericht", page: 1)))
        item.shadow = .strong
        guard let framed = BoardOutput.jpeg(Board(items: [item]), displayScale: 1, files: files) else { throw XCTSkip("ImageRenderer liefert ohne App-Host kein Bild") }
        item.style.stroke = nil
        item.shadow = nil
        let plain = try XCTUnwrap(BoardOutput.jpeg(Board(items: [item]), displayScale: 1, files: files))
        // Das Bild liegt mit 40 pt Rand im JPEG: links innen im Rahmen, und unter der Unterkante im Schatten.
        let edge = try XCTUnwrap(pixel(framed, at: CGPoint(x: 43, y: 120)))
        XCTAssertGreaterThan(edge.r, 150, "der rote Rahmen")
        XCTAssertLessThan(edge.b, 100)
        let plainEdge = try XCTUnwrap(pixel(plain, at: CGPoint(x: 43, y: 120)))
        XCTAssertGreaterThan(plainEdge.b, 150, "ohne Rahmen bleibt dort das blaue Bild")
        let below = try XCTUnwrap(pixel(framed, at: CGPoint(x: 160, y: 208)))
        let plainBelow = try XCTUnwrap(pixel(plain, at: CGPoint(x: 160, y: 208)))
        XCTAssertLessThan(below.r, 235, "der Schatten unter dem Bild")
        XCTAssertGreaterThan(plainBelow.r, 245, "ohne Schatten ist es dort weiß")
    }

    /// Der Rahmen folgt der Maske und kennt die Strichart: Am Kreis bleibt die Ecke des Rahmens weiß, gestrichelt hat Lücken.
    @MainActor
    func testFrameFollowsTheMaskAndKnowsItsDash() throws {
        let store = temporaryStore()
        let files = BoardFiles(store: store, key: nil)
        let jpeg = sampleJPEG()
        let hash = store.addImage(jpeg, for: nil)
        BoardImages.store(hash, UIImage(data: jpeg)!)
        let red = BoardPalette.swatches[2].color
        var item = BoardItem(center: .zero, size: CGSize(width: 240, height: 160), style: BoardStyle(fill: nil, stroke: red, lineWidth: 6),
                             content: .image(ImagePayload(hash: hash, mask: .oval)))
        guard let oval = BoardOutput.jpeg(Board(items: [item]), displayScale: 1, files: files) else { throw XCTSkip("ImageRenderer liefert ohne App-Host kein Bild") }
        let corner = try XCTUnwrap(pixel(oval, at: CGPoint(x: 43, y: 43)))
        XCTAssertGreaterThan(corner.b, 240, "die Ecke liegt außerhalb des Ovals, dort ist kein Rahmen")
        let side = try XCTUnwrap(pixel(oval, at: CGPoint(x: 42, y: 120)))
        XCTAssertGreaterThan(side.r, 150, "links auf dem Oval liegt der rote Rahmen")
        XCTAssertLessThan(side.b, 100)

        // Gestrichelt: Entlang der oberen Kante wechseln Rot und Bild, durchgezogen ist alles rot.
        item.content = .image(ImagePayload(hash: hash))
        func redShare(_ dash: BoardLineStyle.Dash) throws -> Double {
            item.style.line = BoardLineStyle(dash: dash)
            let data = try XCTUnwrap(BoardOutput.jpeg(Board(items: [item]), displayScale: 1, files: files))
            let samples = try stride(from: 60.0, to: 260.0, by: 2.0).map { try XCTUnwrap(pixel(data, at: CGPoint(x: $0, y: 42))) }
            return Double(samples.filter { $0.r > 150 && $0.b < 120 }.count) / Double(samples.count)
        }
        XCTAssertGreaterThan(try redShare(.solid), 0.95)
        let dashed = try redShare(.dashed)
        XCTAssertGreaterThan(dashed, 0.3)
        XCTAssertLessThan(dashed, 0.8, "gestrichelt hat Lücken")
        XCTAssertLessThan(try redShare(.dotted), dashed, "gepunktet noch mehr")
    }

    func testOldImageStyleWithoutLineIsSolid() throws {
        let style = try JSONDecoder().decode(BoardStyle.self, from: Data(#"{"lineWidth":2,"stroke":{"red":1,"green":0,"blue":0,"opacity":1}}"#.utf8))
        XCTAssertNil(style.line, "alte Bilder haben keine Strichart, sie zeichnen durchgezogen")
        XCTAssertEqual(MediaStyle.dash(style.line?.dash ?? .solid, width: 2), [])
    }

    /// Ein Pixel in Punkten des JPEGs, umgerechnet auf seine Pixel.
    @MainActor private func pixel(_ data: Data, at point: CGPoint) -> (r: Double, g: Double, b: Double)? {
        guard let cg = UIImage(data: data)?.cgImage else { return nil }
        let scale = CGFloat(cg.width) / (240 + 2 * BoardOutput.margin)
        guard let cropped = cg.cropping(to: CGRect(x: (point.x * scale).rounded(), y: (point.y * scale).rounded(), width: 1, height: 1)) else { return nil }
        var value = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &value, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(value[0]), Double(value[1]), Double(value[2]))
    }

    private func averageColor(_ data: Data) -> (r: Double, g: Double, b: Double)? {
        guard let cg = UIImage(data: data)?.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Double(pixel[0]), Double(pixel[1]), Double(pixel[2]))
    }

    // MARK: Hintergrund entfernen (nur mit Apple-Neural-Engine, im Simulator meist nicht)

    func testForegroundMaskAvailability() throws {
        let data = sampleJPEG()
        guard let cg = UIImage(data: data)?.cgImage else { return XCTFail("kein Bild") }
        let handler = VNImageRequestHandler(cgImage: cg)
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
        } catch {
            throw XCTSkip("Hintergrund entfernen braucht Apple Intelligence, im Simulator nicht prüfbar: \(error.localizedDescription)")
        }
        guard let result = request.results?.first else {
            throw XCTSkip("Vision findet im Simulator keinen Vordergrund im Testbild")
        }
        XCTAssertFalse(result.allInstances.isEmpty)
    }
}
