import PDFKit
import UIKit
import XCTest
@testable import MeetingBook

/// PDF importieren: Seiten als Bilder in einem Schritt Rückgängig, hinten, in Lesereihenfolge, Grenzen, Kennwort, Text ans Modell.
/// Die PDFs entstehen im Test, nichts wird geladen.
final class PDFImportTests: XCTestCase {
    private func temporaryStore() -> BoardStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: "pdf-tests-\(UUID())", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return BoardStore(folder: folder)
    }

    /// `pages` Seiten, auf jeder ihr Text, wahlweise mit Kennwort.
    private func pdf(pages: Int, size: CGSize = CGSize(width: 595, height: 842), password: String? = nil,
                     text: (Int) -> String = { "Seite \($0)" }) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        if let password {
            format.documentInfo = [kCGPDFContextUserPassword as String: password, kCGPDFContextOwnerPassword as String: password]
        }
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format).pdfData { context in
            for number in 1...pages {
                context.beginPage()
                (text(number) as NSString).draw(in: CGRect(x: 30, y: 30, width: size.width - 60, height: size.height - 60),
                                                withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            }
        }
    }

    @MainActor private final class Steps { var seen: [Int] = [] }
    @MainActor private final class Job { var task: Task<[BoardItem]?, Never>? }

    /// Die Dateien im Bildordner der Tafel, nachdem alles Anstehende geschrieben oder gelöscht ist.
    private func files(in store: BoardStore) -> Set<String> {
        _ = try? store.load(nil) // wartet auf die Warteschlange
        let folder = store.imageFile("x", for: nil).deletingLastPathComponent()
        return Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []))
    }

    private func page(of item: BoardItem) -> ImagePayload? {
        if case .image(let payload) = item.content { return payload }
        return nil
    }

    // MARK: Seiten auf der Tafel

    @MainActor
    func testEveryPageBecomesAnImageInOneUndoStepAtTheBackInReadingOrder() async throws {
        let store = temporaryStore()
        let note = BoardItem(center: .zero, size: CGSize(width: 100, height: 100), content: .sticky(StickyPayload(text: "Notiz")))
        let session = BoardSession(board: Board(items: [note]), store: store, key: nil)
        let files = try XCTUnwrap(session.files)
        let steps = Steps()
        let result = await PDFImport.pages(of: pdf(pages: 5), password: "", name: "Bericht", count: 5, files: files, edge: 300) { steps.seen.append($0) }
        let items = try XCTUnwrap(result)
        XCTAssertEqual(steps.seen, [1, 2, 3, 4, 5], "Fortschritt je Seite")

        let ids = session.insert(items, toBack: true)
        XCTAssertEqual(session.board.items.count, 6)
        XCTAssertEqual(session.history.past.count, 1, "ein Schritt Rückgängig")
        let pages = Array(session.board.items.prefix(5))
        XCTAssertEqual(session.board.items.last?.id, note.id, "die Notiz liegt über den Seiten")
        XCTAssertEqual(pages.compactMap { page(of: $0)?.page }, [1, 2, 3, 4, 5])
        XCTAssertEqual(pages.compactMap { page(of: $0)?.pdf }, Array(repeating: "Bericht", count: 5))
        let original = try XCTUnwrap(page(of: pages[0])?.file, "das PDF hängt an der Seite")
        XCTAssertTrue(pages.allSatisfy { page(of: $0)?.file == original && page(of: $0)?.fileName == "Bericht.pdf" }, "alle Seiten teilen dieselbe Datei")
        XCTAssertEqual(session.selection, ids, "gemeinsam gewählt, zum Verschieben")
        XCTAssertTrue(pages.allSatisfy { $0.groupID == nil && !$0.locked }, "keine feste Gruppe")
        XCTAssertEqual(pages[0].size, CGSize(width: 595, height: 842), "so groß wie im PDF")

        // Lesereihenfolge: drei Spalten, in der Reihe von links nach rechts mit kleinem Abstand, dann die nächste Reihe darunter.
        XCTAssertEqual(pages[0].center.y, pages[2].center.y)
        XCTAssertEqual(pages[1].center.x - pages[0].center.x, 595 + PDFImport.gap, accuracy: 0.01)
        XCTAssertEqual(pages[3].center.y - pages[0].center.y, 842 + PDFImport.gap, accuracy: 0.01)
        XCTAssertEqual(pages[3].center.x, pages[0].center.x, accuracy: 0.01)
        XCTAssertEqual(pages.sorted { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }.map(\.id), pages.map(\.id),
                       "so sortiert auch der Text ans Modell")

        // Die Bilder liegen nach Hash im Speicher der Tafel, nicht als Bytes im Stand.
        for page in pages {
            let hash = try XCTUnwrap(self.page(of: page)?.hash)
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.imageFile(hash, for: nil).path(percentEncoded: false)))
        }
        session.undo()
        XCTAssertEqual(session.board.items.map(\.id), [note.id])
    }

    @MainActor
    func testLockedPagesComeInUnselectedAndAreSurface() async throws {
        let session = BoardSession(board: Board(), store: temporaryStore(), key: nil)
        let files = try XCTUnwrap(session.files)
        let result = await PDFImport.pages(of: pdf(pages: 2), password: "", name: "Plan", count: 2, locked: true, files: files, edge: 64) { _ in }
        session.insert(try XCTUnwrap(result), toBack: true)
        XCTAssertEqual(session.lockedItems.count, 2)
        XCTAssertTrue(session.selection.isEmpty, "gesperrte Seiten sind nicht gewählt")
        XCTAssertNil(session.hit(at: session.board.items[0].center))
    }

    /// Der Fall aus dem Review: Testseiten liegen in der Mitte, dann Lang.pdf. Ganz hinten in der Mitte lägen Seiten unter den alten.
    @MainActor
    func testASecondImportLandsBesideWhatIsThereNotUnderIt() async throws {
        let session = BoardSession(board: Board(), store: temporaryStore(), key: nil)
        let files = try XCTUnwrap(session.files)
        let first = await PDFImport.pages(of: pdf(pages: 3), password: "", name: "Testseiten", count: 3, files: files, edge: 48) { _ in }
        session.insert(try XCTUnwrap(first), toBack: true)
        session.add(.sticky(StickyPayload(text: "Notiz")), size: CGSize(width: 200, height: 200))
        let before = session.board.items

        let second = await PDFImport.pages(of: pdf(pages: 35), password: "", name: "Lang", count: 35, files: files, edge: 48) { _ in }
        let ids = session.insert(try XCTUnwrap(second), toBack: true)
        let pages = session.board.items.filter { ids.contains($0.id) }
        XCTAssertEqual(pages.count, 35)
        for page in pages {
            XCTAssertFalse(before.contains { BoardGeometry.intersects($0.box, BoardGeometry.bounds(page.box)) }, "Seite \(self.page(of: page)?.page ?? 0) liegt unter Altem")
        }
        XCTAssertEqual(pages.sorted { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }.compactMap { page(of: $0)?.page }, Array(1...35),
                       "weiter in Lesereihenfolge")
        XCTAssertEqual(Array(session.board.items.prefix(35)).map(\.id), pages.map(\.id), "weiter ganz hinten")

        // Auf leerer Fläche bleibt die Mitte die Mitte.
        let empty = BoardSession(board: Board(), store: temporaryStore(), key: nil)
        empty.insert(try XCTUnwrap(first), toBack: true)
        let area = try XCTUnwrap(BoardGeometry.bounds(empty.board.items.map(\.box)))
        XCTAssertEqual(area.midX, 0, accuracy: 0.01)
        XCTAssertEqual(area.midY, 0, accuracy: 0.01)
    }

    func testAPageRendersAtMost2400PixelsOnItsLongEdgeAndKeepsItsRotation() throws {
        // Die linke Hälfte rot. Seite 2 ist im PDF um 90° gedreht.
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 100)).pdfData { context in
            for _ in 0..<2 {
                context.beginPage()
                UIColor.red.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        document.page(at: 1)?.rotation = 90

        let flat = try XCTUnwrap(PDFImport.render(try XCTUnwrap(document.page(at: 0))))
        XCTAssertEqual(flat.size, CGSize(width: 200, height: 100))
        let flatImage = try XCTUnwrap(UIImage(data: flat.jpeg)?.cgImage)
        XCTAssertEqual([flatImage.width, flatImage.height], [2400, 1200])
        XCTAssertTrue(isRed(flatImage, at: CGPoint(x: 0.25, y: 0.5)))
        XCTAssertFalse(isRed(flatImage, at: CGPoint(x: 0.75, y: 0.5)), "rechts weiß, nicht durchsichtig")

        let turned = try XCTUnwrap(PDFImport.render(try XCTUnwrap(document.page(at: 1))))
        XCTAssertEqual(turned.size, CGSize(width: 100, height: 200), "gedreht hochkant auf der Tafel")
        let turnedImage = try XCTUnwrap(UIImage(data: turned.jpeg)?.cgImage)
        XCTAssertEqual([turnedImage.width, turnedImage.height], [1200, 2400])
        // 90° im Uhrzeigersinn: Die linke Hälfte liegt oben.
        XCTAssertTrue(isRed(turnedImage, at: CGPoint(x: 0.5, y: 0.25)))
        XCTAssertFalse(isRed(turnedImage, at: CGPoint(x: 0.5, y: 0.75)))
    }

    /// Ein Punkt in Einheiten des Bildes, oben links ist (0, 0).
    private func isRed(_ image: CGImage, at unit: CGPoint) -> Bool {
        guard let context = CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 10, height: 10))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let index = (Int(unit.y * 10) * 10 + Int(unit.x * 10)) * 4
        return pixels[index] > 200 && pixels[index + 1] < 90 && pixels[index + 2] < 90
    }

    // MARK: Grenzen

    func testThirtyPagesAskFirstAndAtMostAHundredComeOnTheBoard() async throws {
        XCTAssertFalse(PDFImport.asks(29))
        XCTAssertTrue(PDFImport.asks(30))
        XCTAssertTrue(PDFImport.asks(250))
        XCTAssertEqual(PDFImport.count(29), 29)
        XCTAssertEqual(PDFImport.count(100), 100)
        XCTAssertEqual(PDFImport.count(101), 100)

        let data = pdf(pages: 101)
        let total = try XCTUnwrap(PDFDocument(data: data)).pageCount
        XCTAssertEqual(total, 101)
        let result = await PDFImport.pages(of: data, password: "", name: "Lang", count: PDFImport.count(total), files: BoardFiles(store: temporaryStore(), key: nil), edge: 48) { _ in }
        let items = try XCTUnwrap(result)
        XCTAssertEqual(items.count, 100)
        XCTAssertEqual(page(of: items[99])?.page, 100)
    }

    func testCancellingStopsAndInsertsNothing() async {
        let data = pdf(pages: 3), files = BoardFiles(store: temporaryStore(), key: nil)
        let job = Task.detached { () -> [BoardItem]? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await PDFImport.pages(of: data, password: "", name: "X", count: 3, files: files, edge: 48) { _ in }
        }
        let result = await job.value
        XCTAssertNil(result)
    }

    /// Abgebrochen, während nach der letzten Seite noch die Dateien geschrieben werden: auch dann nichts auf die Tafel.
    @MainActor
    func testACancelAfterTheLastPageStillInsertsNothing() async {
        let data = pdf(pages: 2), files = BoardFiles(store: temporaryStore(), key: nil)
        let job = Job()
        job.task = Task.detached {
            await PDFImport.pages(of: data, password: "", name: "X", count: 2, files: files, edge: 48) { if $0 == 2 { job.task?.cancel() } }
        }
        let result = await job.task?.value
        XCTAssertNil(result ?? nil)
    }

    /// Ein abgebrochener Import, bei einem geschützten PDF entschlüsselt, bleibt nicht auf der Platte. Was ein Stand der Tafel
    /// noch zeigt, bleibt, auch eine Seite, die der Import als dieselbe Datei noch einmal schrieb.
    @MainActor
    func testACancelledImportLeavesNoPagesOnDiskButKeepsWhatAStateStillShows() async throws {
        let store = temporaryStore()
        let session = BoardSession(board: Board(), store: store, key: nil)
        let files = try XCTUnwrap(session.files)
        // 300 px, damit sich „Seite 2“ und „Seite 3“ im Bild unterscheiden; bei 48 px wären alle Seiten fast weiß und eine Datei.
        let placed = await PDFImport.pages(of: pdf(pages: 1, password: "geheim"), password: "geheim", name: "Vertrag", count: 1, files: files, edge: 300) { _ in }
        session.insert(try XCTUnwrap(placed), toBack: true)
        let kept = try XCTUnwrap(session.board.items.first.flatMap(page(of:))?.hash)
        let keptPDF = try XCTUnwrap(session.board.items.first.flatMap(page(of:))?.file)

        let job = Job(), data = pdf(pages: 6, password: "geheim")
        job.task = Task.detached {
            await PDFImport.pages(of: data, password: "geheim", name: "Vertrag", count: 6, files: files, edge: 300) { if $0 == 4 { job.task?.cancel() } }
        }
        let cancelled = await job.task?.value
        XCTAssertNil(cancelled ?? nil)
        XCTAssertEqual(self.files(in: store).count, 6, "Seiten 2 bis 4 und beide PDFs liegen schon, Seite 1 ist dieselbe Datei wie die auf der Tafel")
        session.removeUnusedImages()
        XCTAssertEqual(self.files(in: store), [kept, keptPDF], "nur die Seite auf der Tafel und ihr PDF bleiben, Seite 1 des Imports teilt ihre Datei")

        // Gelöscht bleibt die Seite, solange Rückgängig sie zurückholt. Nach einem Neustart kennt kein Stand sie mehr.
        session.selectAll()
        session.deleteSelection()
        session.settle()
        XCTAssertEqual(self.files(in: store), [kept, keptPDF])
        let restarted = BoardSession(board: try XCTUnwrap(store.load(nil)), store: store, key: nil)
        restarted.settle()
        XCTAssertTrue(self.files(in: store).isEmpty)
    }

    // MARK: Kennwort und Fehler

    func testALockedPDFNeedsItsPassword() async throws {
        let data = pdf(pages: 2, password: "geheim")
        let document = try PDFImport.open(data, name: "Vertrag.pdf")
        XCTAssertTrue(document.isLocked, "ohne Kennwort zu")
        XCTAssertFalse(document.unlock(withPassword: "falsch"))
        XCTAssertTrue(document.isLocked, "ein falsches Kennwort öffnet nichts")
        XCTAssertTrue(document.unlock(withPassword: "geheim"))
        XCTAssertEqual(document.pageCount, 2)

        let files = BoardFiles(store: temporaryStore(), key: nil)
        let wrong = await PDFImport.pages(of: data, password: "falsch", name: "Vertrag", count: 2, files: files, edge: 48) { _ in }
        XCTAssertNil(wrong)
        let right = await PDFImport.pages(of: data, password: "geheim", name: "Vertrag", count: 2, files: files, edge: 48) { _ in }
        XCTAssertEqual(right?.count, 2)
    }

    func testABrokenOrMissingFileSaysSo() async {
        XCTAssertThrowsError(try PDFImport.open(Data("kein PDF".utf8), name: "kaputt.pdf")) { error in
            XCTAssertEqual(error as? PDFImport.Failure, .broken("kaputt.pdf"))
            XCTAssertEqual(error.localizedDescription, "„kaputt.pdf“ ist kein lesbares PDF. Die Datei ist beschädigt oder hat ein anderes Format.")
        }
        do {
            _ = try await PDFImport.read(URL(filePath: "/gibt/es/nicht.pdf"))
            XCTFail("eine fehlende Datei liest sich nicht")
        } catch {
            XCTAssertEqual(error as? PDFImport.Failure, .unreadable("nicht.pdf"))
        }
    }

    func testTheFilePathDoesNotTakeAPDFForAPhoto() {
        XCTAssertNil(ImagePrep.jpegWithinLimits(pdf(pages: 1)), "„Datei“ führt ein PDF über das Importblatt Seite für Seite, nicht als ein Foto")
    }

    // MARK: Text ans Modell

    @MainActor
    func testThePageTextGoesToTheModelShortenedInOneLine() async throws {
        let long = (1...400).map { "Wort\($0)" }.joined(separator: " ")
        let data = pdf(pages: 2) { $0 == 1 ? "Überschrift\n\nErster Absatz " + long : "" }
        let result = await PDFImport.pages(of: data, password: "", name: "Bericht", count: 2, files: BoardFiles(store: temporaryStore(), key: nil), edge: 48) { _ in }
        let items = try XCTUnwrap(result)
        let board = Board(items: items)
        let first = try XCTUnwrap(items[0].content.payload.summary(in: board))
        let head = "PDF „Bericht“, Seite 1: "
        XCTAssertTrue(first.hasPrefix(head + "Überschrift Erster Absatz Wort1 Wort2"), first)
        XCTAssertFalse(first.contains("\n"), "eine Zeile, Leerraum zusammengezogen")
        XCTAssertEqual(first.count - head.count, PDFImport.textLimit, "gekürzt")
        XCTAssertTrue(first.hasSuffix("…"))
        XCTAssertEqual(items[1].content.payload.summary(in: board), "PDF „Bericht“, Seite 2", "eine leere Seite trägt nur ihren Namen")
        XCTAssertEqual(items[0].content.payload.name, "PDF-Seite")

        let words = BoardOutput.text(board)
        XCTAssertTrue(words.contains("- PDF „Bericht“, Seite 1: Überschrift"), words)
        XCTAssertTrue(words.contains("- PDF „Bericht“, Seite 2"))
    }

    /// 60 volle Seiten sind über 90.000 Zeichen. Gekürzt werden die Seiten, nicht die eigenen Notizen, Verbindungen und Tabellen darunter.
    @MainActor
    func testManyPagesOfTextLeaveRoomForNotesConnectionsAndTables() {
        let full = PDFImport.excerpt(String(repeating: "Vertragstext ", count: 200))
        let sizes = Array(repeating: CGSize(width: 595, height: 842), count: 60)
        var items = zip(PDFImport.arranged(sizes), 1...60).map { center, number in
            BoardItem(center: center, size: sizes[0], content: .image(ImagePayload(hash: "h\(number)", pdf: "Vertrag", page: number, text: full)))
        }
        let risk = BoardItem(center: CGPoint(x: 0, y: 9000), size: CGSize(width: 100, height: 100), content: .sticky(StickyPayload(text: "Risiko")))
        let action = BoardItem(center: CGPoint(x: 300, y: 9000), size: CGSize(width: 100, height: 100), content: .sticky(StickyPayload(text: "Maßnahme")))
        let arrow = BoardItem(center: CGPoint(x: 150, y: 9000), size: CGSize(width: 200, height: 10), content: .line(LinePayload(startItem: risk.id, endItem: action.id)))
        let table = BoardItem(center: CGPoint(x: 0, y: 9500), size: CGSize(width: 200, height: 100), content: .table(TablePayload(rows: [["Frist", "Wer"], ["30.11.", "Einkauf"]])))
        items += [risk, action, arrow, table]
        XCTAssertGreaterThan(items.compactMap { $0.content.payload.summary(in: Board(items: items))?.count }.reduce(0, +), 90_000)

        let words = BoardOutput.text(Board(items: items))
        XCTAssertLessThanOrEqual(words.count, BoardLimits.maxTextCharacters)
        XCTAssertFalse(words.contains("abgeschnitten"), "nichts fällt hinten weg")
        XCTAssertTrue(words.contains("- Notiz „Risiko“") && words.contains("- Notiz „Maßnahme“"), "die Notizen unter den Seiten")
        XCTAssertTrue(words.contains("Verbindungen:\n- Notiz „Risiko“ → Notiz „Maßnahme“"))
        XCTAssertTrue(words.contains("| Frist | Wer |"))
        XCTAssertTrue(words.contains("- PDF „Vertrag“, Seite 60: Vertragstext"), "jede Seite kommt, nur kürzer")
        XCTAssertEqual(BoardOutput.longest([5, 10, 100], fitting: 1000), .max, "was passt, bleibt ganz")
        XCTAssertEqual(BoardOutput.longest([5, 10, 100, 100], fitting: 115), 50, "die langen teilen sich, was die kurzen übrig lassen")
    }

    func testOldImagesKnowNothingOfPDFsAndPagesRoundTrip() throws {
        let old = try JSONDecoder().decode(ImagePayload.self, from: Data(#"{"hash":"x","caption":"Alt"}"#.utf8))
        XCTAssertNil(old.pdf)
        XCTAssertNil(old.page)
        XCTAssertNil(old.text)
        XCTAssertEqual(old.summary(in: Board()), "Bild „Alt“")
        let item = BoardItem(center: .zero, size: CGSize(width: 595, height: 842), locked: true,
                             content: .image(ImagePayload(hash: "y", pdf: "Plan", page: 2, text: "Text")))
        XCTAssertEqual(try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item)), item)
    }

    // MARK: Speicher beim Zeigen

    @MainActor
    func testTheViewDecodesOnlyThePixelsItShows() throws {
        let store = temporaryStore()
        let document = try XCTUnwrap(PDFDocument(data: pdf(pages: 1)))
        let rendered = try XCTUnwrap(PDFImport.render(try XCTUnwrap(document.page(at: 0))))
        let hash = store.addImage(rendered.jpeg, for: nil)
        _ = try? store.load(nil) // wartet, bis die asynchrone Schreibung liegt
        let files = BoardFiles(store: store, key: nil)
        func edge(_ image: UIImage) -> CGFloat { max(image.size.width, image.size.height) * image.scale }
        let small = try XCTUnwrap(BoardImages.image(hash, files: files, fitting: 300))
        XCTAssertLessThanOrEqual(edge(small), 512, "herausgezoomt nur eine kleine Stufe")
        // Eine A4-Seite (842 pt hoch) auf dem 3x-Schirm: bei 10 % Zoom gezeigt rund 250 px, bei 26 bis 50 % höchstens 1263 px.
        let far = try XCTUnwrap(BoardImages.image(hash, files: files, fitting: 842 * BoardGeometry.raster(zoom: 0.1) * 3))
        XCTAssertLessThanOrEqual(edge(far), 363, "ganz heraus nicht mehr 1024 px")
        let reading = try XCTUnwrap(BoardImages.image(hash, files: files, fitting: 842 * BoardGeometry.raster(zoom: 0.4) * 3))
        XCTAssertLessThanOrEqual(edge(reading), 1449, "bei 40 % nicht mehr die ganze Seite")
        XCTAssertGreaterThanOrEqual(edge(reading), 1263, "aber so scharf, wie sie gezeigt wird")
        let full = try XCTUnwrap(BoardImages.image(hash, files: files, fitting: 3000))
        XCTAssertEqual(edge(full), 2400, "nah dran die ganze Seite")
    }
}
