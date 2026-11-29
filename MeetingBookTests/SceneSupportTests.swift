import PDFKit
import PencilKit
import SwiftUI
import XCTest
@testable import MeetingBook

/// Paket S: Szenen, Suche, Handschrift (Plumbing), Export. Die echte Handschrifterkennung läuft nur auf dem Gerät.
final class SceneSupportTests: XCTestCase {
    // MARK: Hilfen

    private func shape(_ x: CGFloat = 0, _ y: CGFloat = 0, text: String? = nil) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: 100, height: 50), content: .shape(ShapePayload(kind: .rectangle, text: text)))
    }

    private func stroke(_ from: CGPoint, _ to: CGPoint) -> PKStroke {
        let points = (0...40).map { step -> PKStrokePoint in
            let t = CGFloat(step) / 40
            return PKStrokePoint(location: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), timeOffset: TimeInterval(t),
                                 size: CGSize(width: 5, height: 5), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    private func drawing(recognized: String?) -> BoardItem {
        var payload = DrawingPayload(PKDrawing(strokes: [stroke(CGPoint(x: 10000, y: 10000), CGPoint(x: 10080, y: 10040))]))
        payload.recognizedText = recognized
        return BoardItem(center: .zero, size: CGSize(width: 50, height: 50), content: .drawing(payload))
    }

    private func scene(_ name: String, _ area: CGRect) -> BoardScene { BoardScene(name: name, area: area) }

    @MainActor private func viewing(_ board: Board, offset: CGPoint = CGPoint(x: 10000, y: 10000)) -> BoardSession {
        let session = BoardSession(board: board)
        session.viewportChanged(zoom: 1, offset: offset, size: CGSize(width: 400, height: 400))
        return session
    }

    // MARK: Szenen anlegen, ordnen, umbenennen, löschen

    @MainActor func testCreateReorderRenameDeleteScenes() {
        let session = viewing(Board(items: [shape()]))
        session.addScene()
        session.addScene()
        XCTAssertEqual(session.board.scenes.map(\.name), ["Szene 1", "Szene 2"])
        XCTAssertEqual(session.board.scenes[0].area, CGRect(x: 0, y: 0, width: 400, height: 400), "Szene hält den sichtbaren Ausschnitt fest")

        session.renameScene(session.board.scenes[0].id, to: "Antrag")
        XCTAssertEqual(session.board.scenes[0].name, "Antrag")

        session.moveScenes(IndexSet(integer: 0), to: 2)
        XCTAssertEqual(session.board.scenes.map(\.name), ["Szene 2", "Antrag"])

        session.removeScenes(IndexSet(integer: 0))
        XCTAssertEqual(session.board.scenes.map(\.name), ["Antrag"])
        XCTAssertTrue(session.canUndo, "jede Szenen-Änderung ist ein Rückgängig-Schritt und geht auf die Platte")
    }

    @MainActor func testReframeTakesTheCurrentView() {
        let session = viewing(Board(items: [shape()]))
        session.addScene()
        let id = session.board.scenes[0].id
        session.viewportChanged(zoom: 2, offset: CGPoint(x: 21000, y: 21000), size: CGSize(width: 400, height: 400))
        session.reframeScene(id)
        XCTAssertEqual(session.board.scenes[0].area, session.viewport)
        XCTAssertNotEqual(session.board.scenes[0].area, CGRect(x: 0, y: 0, width: 400, height: 400))
    }

    // MARK: Sprung

    func testStepMovesBetweenScenesAndStopsAtTheEdge() {
        let scenes = [scene("A", CGRect(x: 0, y: 0, width: 100, height: 100)), scene("B", CGRect(x: 200, y: 0, width: 100, height: 100))]
        let inA = CGRect(x: 0, y: 0, width: 100, height: 100)   // Mitte (50,50) liegt in A
        let inB = CGRect(x: 200, y: 0, width: 100, height: 100) // Mitte (250,50) liegt in B
        XCTAssertEqual(BoardScenes.current(in: scenes, viewport: inA), 0)
        XCTAssertEqual(BoardScenes.step(in: scenes, from: inA, forward: true)?.name, "B")
        XCTAssertEqual(BoardScenes.step(in: scenes, from: inA, forward: false)?.name, "A")
        XCTAssertEqual(BoardScenes.step(in: scenes, from: inB, forward: false)?.name, "A")
        XCTAssertEqual(BoardScenes.step(in: scenes, from: inB, forward: true)?.name, "B")
        XCTAssertNil(BoardScenes.step(in: [], from: inA, forward: true))
    }

    func testExportFileNameFollowsTheBoardTitle() {
        XCTAssertEqual(BoardExport.fileName("Wochenplan", "pdf"), "Wochenplan.pdf")
        XCTAssertEqual(BoardExport.fileName("A/B: neu", "png"), "A-B- neu.png")
        XCTAssertEqual(BoardExport.fileName(nil, "pdf"), "Tafel.pdf")
        XCTAssertEqual(BoardExport.fileName("  ", "pdf"), "Tafel.pdf")
        XCTAssertEqual(BoardExport.fileName("..", "pdf"), "Tafel.pdf")
    }

    func testStepFromOverviewStartsAtTheFirstAndEndsAtTheLastStop() {
        let columns = (0..<3).map { scene("S\($0 + 1)", CGRect(x: CGFloat($0) * 300, y: 0, width: 200, height: 300)) }
        let overview = CGRect(x: -50, y: -400, width: 900, height: 1100) // zeigt alle drei, Mitte liegt bei Spalte 2
        XCTAssertEqual(BoardScenes.current(in: columns, viewport: overview), 1)
        XCTAssertEqual(BoardScenes.step(in: columns, from: overview, forward: true)?.name, "S1")
        XCTAssertEqual(BoardScenes.step(in: columns, from: overview, forward: false)?.name, "S3")
        let onSecond = CGRect(x: 280, y: 0, width: 240, height: 300) // Spalte 2 füllt die Höhe: wie bisher weiter zu S3
        XCTAssertEqual(BoardScenes.step(in: columns, from: onSecond, forward: true)?.name, "S3")
    }

    func testStepInNestedFramesTakesTheInnermostAndAdvances() {
        let outer = scene("A", CGRect(x: 0, y: 0, width: 400, height: 400)), inner = scene("B", CGRect(x: 100, y: 100, width: 200, height: 200))
        let stops = [outer, inner, scene("C", CGRect(x: 1000, y: 0, width: 100, height: 100))]
        let inInner = CGRect(x: 100, y: 100, width: 200, height: 200)
        XCTAssertEqual(BoardScenes.current(in: stops, viewport: inInner), 1)
        XCTAssertEqual(BoardScenes.step(in: stops, from: inInner, forward: true)?.name, "C")
    }

    @MainActor func testPdfPagesKeepLooseObjectsBesideFrames() {
        let box = BoardBlocks.frame(0, 0, 400, 300, title: "R")
        var board = Board(items: [box, shape(10, 10)])
        XCTAssertEqual(BoardExport.pages(of: board).count, 1, "alles liegt im Rahmen")
        board.items.append(shape(2000, 0))
        XCTAssertEqual(BoardExport.pages(of: board).count, 2, "das Lose bekommt eine Seite")
    }

    func testViewportForAreaKeepsZoomAbove100Percent() {
        let (zoom, center) = BoardScenes.viewport(for: CGRect(x: 100, y: 200, width: 200, height: 100), in: CGSize(width: 400, height: 400))
        XCTAssertEqual(zoom, 2, accuracy: 0.0001, "formatfüllend, nicht bei 100 % gedeckelt")
        XCTAssertEqual(center, CGPoint(x: 200, y: 250))
        XCTAssertEqual(BoardScenes.viewport(for: CGRect(x: 0, y: 0, width: 50, height: 50), in: CGSize(width: 400, height: 400)).zoom, 4, accuracy: 0.0001, "Deckel bei 400 %")
    }

    // MARK: Je-Szene-Bild-Liste

    func testPicturesListNamesEachSceneUniquelyAndNotLikeTheMainImage() {
        let board = Board(items: [], scenes: [
            scene("Antrag", CGRect(x: 0, y: 0, width: 10, height: 10)),
            scene("", CGRect(x: 20, y: 0, width: 10, height: 10)),
            scene("Antrag", CGRect(x: 40, y: 0, width: 10, height: 10)),
        ])
        let pictures = BoardScenes.pictures(of: board)
        XCTAssertEqual(pictures.map(\.name), ["Szene 1 – Antrag.jpg", "Szene 2.jpg", "Szene 3 – Antrag.jpg"])
        XCTAssertEqual(Set(pictures.map(\.name)).count, 3, "eindeutig trotz gleichem Szenennamen")
        XCTAssertFalse(pictures.map(\.name).contains("Freihand.jpg"), "nie wie das Gesamtbild (isFreehand)")
        XCTAssertEqual(pictures.map(\.area), board.scenes.map(\.area))
    }

    // MARK: Suche

    func testSearchFindsByLabelCellTextAndHandwriting() {
        let board = Board(items: [
            shape(0, 0, text: "Projektplan"),
            BoardItem(center: CGPoint(x: 0, y: 100), size: CGSize(width: 100, height: 100), content: .table(TablePayload(rows: [["Budget", "offen"]]))),
            drawing(recognized: "Meilenstein"),
        ])
        XCTAssertEqual(BoardSearch.matches("projekt", in: board).count, 1)
        XCTAssertEqual(BoardSearch.matches("PROJEKT", in: board).count, 1, "Groß- und Kleinschreibung egal")
        XCTAssertTrue(BoardSearch.matches("budget", in: board).contains { if case .table = $0.content { return true } else { return false } }, "Zelltext")
        XCTAssertTrue(BoardSearch.matches("meilenstein", in: board).contains { if case .drawing = $0.content { return true } else { return false } }, "erkannte Handschrift")
        XCTAssertEqual(BoardSearch.matches("gibtsnicht", in: board).count, 0)
        XCTAssertEqual(BoardSearch.matches("   ", in: board).count, 0)
    }

    // MARK: Objektliste

    /// Ganz hinten etwas Gesperrtes, wie eine PDF-Seite, darüber drei freie Objekte.
    private var listBoard: (board: Board, page: BoardItem, a: BoardItem, b: BoardItem, c: BoardItem) {
        var page = shape(0, 0, text: "Seite")
        page.locked = true
        let a = shape(0, 100, text: "A"), b = shape(0, 200, text: "B"), c = shape(0, 300, text: "C")
        return (Board(items: [page, a, b, c]), page, a, b, c)
    }

    func testATableIsNamedByItsHeaderWithoutMarkdown() {
        let table = BoardItem(center: .zero, size: CGSize(width: 100, height: 100), content: .table(TablePayload(rows: [["Phase", "", "Wer"], ["Start", "", "Anna"]])))
        XCTAssertEqual(BoardSearch.label(of: table, in: Board(items: [table])), "Tabelle: Phase, Wer", "VoiceOver liest keine Striche vor")
        let headless = BoardItem(center: .zero, size: CGSize(width: 100, height: 100), content: .table(TablePayload(rows: [["", ""], ["Start", "Anna"]])))
        XCTAssertEqual(BoardSearch.label(of: headless, in: Board(items: [headless])), "Tabelle", "ohne Kopfzeile nur die Art")
        XCTAssertEqual(BoardSearch.label(of: shape(text: "Plan"), in: Board()), "Rechteck „Plan“")
    }

    /// Ein Flussdiagramm: Jeder Pfeil heißt nach seinen Enden, sonst hörte VoiceOver in der Objektliste nur „Linie, Linie, Linie“.
    func testAnAttachedLineIsNamedByItsEnds() {
        let check = shape(0, 0, text: "Antrag\nprüfen"), store = shape(0, 200, text: "Ablage"), ask = shape(200, 0, text: "Rückfrage")
        func link(_ from: BoardItem, _ to: BoardItem, _ label: String) -> BoardItem {
            BoardItem(center: .zero, size: CGSize(width: 8, height: 8), content: .line(LinePayload(startItem: from.id, endItem: to.id, label: label)))
        }
        let yes = link(check, store, "ja"), no = link(check, ask, "nein")
        let loose = BoardItem(center: .zero, size: CGSize(width: 8, height: 8), content: .line(LinePayload(label: "offen")))
        let board = Board(items: [check, store, ask, yes, no, loose])
        XCTAssertEqual(BoardSearch.label(of: yes, in: board), "Linie: Rechteck „Antrag prüfen“ → Rechteck „Ablage“ „ja“", "Text über zwei Zeilen bleibt in einer")
        XCTAssertEqual(BoardSearch.label(of: no, in: board), "Linie: Rechteck „Antrag prüfen“ → Rechteck „Rückfrage“ „nein“")
        XCTAssertEqual(BoardSearch.label(of: loose, in: board), "Linie „offen“", "eine freie Linie wie bisher")
    }

    func testTheListShowsWhatCanBeSelectedTopFirst() {
        let (board, page, a, b, c) = listBoard
        XCTAssertEqual(BoardSearch.listed(in: board).map(\.id), [c.id, b.id, a.id], "oberstes zuerst, Gesperrtes nicht")
        XCTAssertFalse(BoardSearch.listed(in: board).contains { $0.id == page.id }, "auch nicht beim Bearbeiten der Gesperrten, seine Ebene bleibt")
    }

    func testReorderingTheListLeavesUnlistedItemsInTheirPlace() {
        let (board, page, a, b, c) = listBoard
        let reordered = BoardSearch.reordered(board.items, topFirst: [b.id, a.id, c.id])
        XCTAssertEqual(reordered.map(\.id), [page.id, c.id, a.id, b.id], "C ganz nach hinten, die Seite bleibt darunter")
        XCTAssertEqual(BoardSearch.reordered(board.items, topFirst: [b.id, a.id]).map(\.id), board.items.map(\.id), "fehlt eins, bleibt alles")
        XCTAssertEqual(BoardSearch.reordered(board.items, topFirst: [b.id, b.id, a.id]).map(\.id), board.items.map(\.id), "doppelt ebenso")
    }

    @MainActor func testListChangesAreOneUndoStepEach() {
        let (board, page, a, b, c) = listBoard
        let session = BoardSession(board: board)
        session.editingLocked = true
        XCTAssertEqual(session.listedItems.count, 3, "Gesperrtes steht im eigenen Blatt")
        session.reorderListed([a.id, c.id, b.id])
        XCTAssertEqual(session.listedItems.map(\.id), [a.id, c.id, b.id])
        session.delete([c.id, page.id])
        XCTAssertEqual(session.board.items.map(\.id), [page.id, b.id, a.id], "Gesperrtes lässt sich hier nicht löschen")
        XCTAssertEqual(session.history.past.count, 2)
        session.undo()
        session.undo()
        XCTAssertEqual(session.board, board)
    }

    // MARK: Handschrift (Plumbing, nicht der Erkenner)

    @MainActor func testRecognizedTextReachesSummaryAndModelText() {
        let item = drawing(recognized: "Skizze Idee")
        XCTAssertEqual(item.content.payload.summary(in: Board()), "Zeichnung: Skizze Idee")
        XCTAssertTrue(BoardOutput.text(Board(items: [item])).contains("Zeichnung: Skizze Idee"), "geht ans Modell")
    }

    func testRecognizedTextIsOptionalAndSurvivesCoding() throws {
        var payload = DrawingPayload(PKDrawing(strokes: [stroke(CGPoint(x: 10000, y: 10000), CGPoint(x: 10080, y: 10040))]))
        XCTAssertNil(payload.recognizedText)
        XCTAssertEqual(payload.summary(in: Board()), "Zeichnung", "ohne Erkennung nur der Name")
        let bare = try JSONEncoder().encode(payload)
        XCTAssertFalse(String(data: bare, encoding: .utf8)!.contains("recognizedText"), "alte Tafeln kennen das Feld nicht")
        XCTAssertNil(try JSONDecoder().decode(DrawingPayload.self, from: bare).recognizedText)
        payload.recognizedText = "Hallo"
        XCTAssertEqual(try JSONDecoder().decode(DrawingPayload.self, from: JSONEncoder().encode(payload)).recognizedText, "Hallo")
    }

    // MARK: Export

    @MainActor func testPdfPageCountMatchesScenesElseOne() {
        XCTAssertEqual(BoardExport.pages(of: Board()), [])
        XCTAssertNil(BoardExport.pdf(Board(), files: nil, displayScale: 2), "leere Tafel, kein PDF")

        let one = Board(items: [shape(0, 0, text: "A")])
        XCTAssertEqual(BoardExport.pages(of: one).count, 1)

        let sizes = [CGSize(width: 100, height: 100), CGSize(width: 300, height: 200), CGSize(width: 150, height: 400)]
        let many = Board(items: [shape(50, 50, text: "A")], scenes: sizes.enumerated().map {
            scene("\($0.offset + 1)", CGRect(origin: CGPoint(x: CGFloat($0.offset) * 50, y: 0), size: $0.element))
        })
        XCTAssertEqual(BoardExport.pages(of: many).count, 3)

        guard let manyURL = BoardExport.pdf(many, files: nil, displayScale: 2), let doc = PDFDocument(url: manyURL) else { return XCTFail("PDF mit Szenen nicht erzeugt") }
        XCTAssertEqual(doc.pageCount, 3, "je Szene eine Seite")
        // Jede Seite trägt die Größe ihrer Szene: die per-Seite-MediaBox wird wirklich gesetzt.
        for (index, size) in sizes.enumerated() {
            let box = doc.page(at: index)?.bounds(for: .mediaBox).size ?? .zero
            XCTAssertEqual(box.width, size.width, accuracy: 1, "Seite \(index + 1) Breite")
            XCTAssertEqual(box.height, size.height, accuracy: 1, "Seite \(index + 1) Höhe")
        }
        TemporaryFiles.remove(manyURL)

        guard let oneURL = BoardExport.pdf(one, files: nil, displayScale: 2) else { return XCTFail("PDF ohne Szenen nicht erzeugt") }
        XCTAssertEqual(PDFDocument(url: oneURL)?.pageCount, 1, "ohne Szenen eine Seite")
        TemporaryFiles.remove(oneURL)
    }

    @MainActor func testPngWritesAFileForContentAndNilWhenEmpty() {
        XCTAssertNil(BoardExport.png(Board(), files: nil, displayScale: 2))
        guard let url = BoardExport.png(Board(items: [shape(0, 0, text: "A")]), files: nil, displayScale: 2) else { return XCTFail("PNG nicht erzeugt") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        XCTAssertNotNil(UIImage(contentsOfFile: url.path(percentEncoded: false)))
        TemporaryFiles.remove(url)
    }

    func testInkTurnsLightOnlyOnTheDarkSurface() {
        XCTAssertEqual(BoardColor.ink.onPaper(dark: false), BoardColor.ink.color)
        XCTAssertNotEqual(BoardColor.ink.onPaper(dark: true), BoardColor.ink.color)
        XCTAssertEqual(BoardColor.paleBlue.onPaper(dark: true), BoardColor.paleBlue.color, "eine gewählte Farbe bleibt")
        let frame = BoardItem(center: .zero, size: CGSize(width: 600, height: 400), style: BoardStyle(fill: .paleBlue), content: .frame(FramePayload(title: "Plan")))
        let open = BoardItem(center: CGPoint(x: 2000, y: 0), size: CGSize(width: 600, height: 400), style: BoardStyle(fill: nil), content: .frame(FramePayload(title: "Offen")))
        let inside = shape(0, 0), across = shape(300, 0), inOpen = shape(2000, 0), below = shape(0, 50)
        XCTAssertEqual([below, frame, open, inside, across, inOpen].onPaper, [below.id, frame.id, open.id, across.id, inOpen.id],
                       "nur was ganz auf einer tieferen Fläche liegt, steht nicht auf dem Papier")
    }

    @MainActor func testPngOfASelectionShowsOnlyItAndWhatLiesInAChosenFrame() throws {
        let near = shape(0, 0), far = shape(3000, 0)
        let frame = BoardItem(center: CGPoint(x: 0, y: 1000), size: CGSize(width: 600, height: 400), content: .frame(FramePayload(title: "Plan")))
        let inside = shape(0, 1000)
        let board = Board(items: [near, far, frame, inside])
        func width(_ only: Set<UUID>?) throws -> CGFloat {
            let url = try XCTUnwrap(BoardExport.png(board, only: only, files: nil, displayScale: 1, title: "Auswahl"))
            defer { TemporaryFiles.remove(url) }
            return try XCTUnwrap(UIImage(contentsOfFile: url.path(percentEncoded: false))).size.width
        }
        XCTAssertEqual(try width([near.id]), near.size.width + 2 * BoardOutput.margin, accuracy: 2, "nur die Form, nicht die 3000 Punkte bis zur anderen")
        XCTAssertEqual(try width([frame.id]), 600, accuracy: 2, "ein einzelner Rahmen: beschnitten auf ihn, ohne Rand")
        XCTAssertEqual(try width([frame.id, near.id]), 600 + 2 * BoardOutput.margin, accuracy: 2, "mit anderem zusammen bleibt der Rahmen im Bild")
        let named = try XCTUnwrap(BoardExport.png(board, only: [frame.id], files: nil, displayScale: 1, title: "Auswahl"))
        XCTAssertEqual(named.lastPathComponent, "Plan.png")
        TemporaryFiles.remove(named)
        let empty = BoardItem(center: CGPoint(x: 0, y: 5000), size: CGSize(width: 600, height: 400), content: .frame(FramePayload(title: "Leer")))
        XCTAssertNil(BoardExport.png(Board(items: [empty]), only: [empty.id], files: nil, displayScale: 1), "ein leerer Rahmen ergibt kein weißes Bild")
        XCTAssertGreaterThan(try width(nil), 3000)
        XCTAssertNil(BoardExport.png(board, only: [], files: nil, displayScale: 1))
        XCTAssertEqual(board.withFrameMembers([frame.id]), [frame.id, inside.id], "der Inhalt des Rahmens kommt mit ins Bild")
    }
}
