import PencilKit
import XCTest
@testable import MeetingBook

/// Gesperrtes gehört zur Fläche: nicht treffbar, nicht wählbar, Zeichnen geht darüber, entsperrt wird über das Blatt oder den Modus.
final class BoardLockTests: XCTestCase {
    private func item(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 100, _ height: CGFloat = 50, locked: Bool = false) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: width, height: height), locked: locked, content: .shape(ShapePayload(kind: .rectangle)))
    }

    /// Eine gesperrte Seite, oben darauf eine Notiz, daneben ein freies Objekt.
    @MainActor
    private func pageWithNote() -> (session: BoardSession, page: BoardItem, note: BoardItem, free: BoardItem) {
        let page = item(0, 0, 600, 800, locked: true), note = item(0, -300), free = item(900, 0)
        return (BoardSession(board: Board(items: [page, note, free])), page, note, free)
    }

    private func ink(at point: CGPoint) -> PKDrawing {
        let start = BoardGeometry.surface(point)
        let points = (0...20).map { step -> PKStrokePoint in
            let t = CGFloat(step) / 20
            return PKStrokePoint(location: CGPoint(x: start.x + 80 * t, y: start.y + 40 * t), timeOffset: TimeInterval(t),
                                 size: CGSize(width: 5, height: 5), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))])
    }

    @MainActor
    func testTapDragAndDoubleTapGoThroughALockedItem() {
        let (session, page, note, _) = pageWithNote()
        XCTAssertNil(session.hit(at: .zero), "die Seite ist Fläche")
        session.tap(at: .zero)
        XCTAssertTrue(session.selection.isEmpty, "Tippen wählt sie nicht")
        XCTAssertFalse(session.grab(at: .zero), "Ziehen schwenkt dort die Fläche")
        session.doubleTap(at: .zero)
        XCTAssertNil(session.editingID)
        session.tap(at: CGPoint(x: 0, y: -300))
        XCTAssertEqual(session.selection, [note.id], "was darauf liegt, wählt man wie sonst")
        XCTAssertTrue(session.grab(at: CGPoint(x: 0, y: -300)))
        session.previewMove(by: CGSize(width: 10, height: 0))
        session.commit()
        XCTAssertEqual(session.board.item(note.id)?.center, CGPoint(x: 10, y: -300))
        XCTAssertEqual(session.board.item(page.id)?.center, .zero, "die Seite bleibt liegen")
    }

    @MainActor
    func testLockedItemsStayOutOfBandSelectAllAndTheSelectingMode() {
        let (session, page, note, free) = pageWithNote()
        session.updateBand(from: CGPoint(x: -2000, y: -2000), to: CGPoint(x: 2000, y: 2000))
        session.endBand()
        XCTAssertEqual(session.selection, [note.id, free.id], "der Rahmen wählt die Seite nicht mit")
        session.select([])
        session.selectAll()
        XCTAssertEqual(session.selection, [note.id, free.id], "„Alles auswählen“ auch nicht")
        session.select([page.id])
        XCTAssertTrue(session.selection.isEmpty, "und auch nicht direkt")
        session.beginSelecting()
        session.tap(at: CGPoint(x: 0, y: 200))
        XCTAssertTrue(session.selection.isEmpty, "im Modus „Objekte auswählen“ geht der Tipp ebenso durch")
    }

    @MainActor
    func testAGroupWithALockedMemberSelectsOnlyTheFreeOnes() {
        let group = UUID()
        var a = item(0, 0), b = item(0, 200, locked: true)
        a.groupID = group
        b.groupID = group
        let session = BoardSession(board: Board(items: [a, b]))
        session.tap(at: .zero)
        XCTAssertEqual(session.selection, [a.id])
    }

    @MainActor
    func testLockingDeselectsAndUndoBringsTheObjectBack() {
        let a = item(0, 0)
        let session = BoardSession(board: Board(items: [a]))
        session.select([a.id])
        session.toggleLock()
        XCTAssertTrue(session.board.items[0].locked)
        XCTAssertTrue(session.selection.isEmpty, "gesperrt verschmilzt es sofort mit der Fläche")
        XCTAssertNil(session.hit(at: .zero))
        session.undo()
        XCTAssertFalse(session.board.items[0].locked)
        XCTAssertEqual(session.hit(at: .zero)?.id, a.id)
    }

    @MainActor
    func testDrawingOverALockedPageMakesANewStrokeOnTop() {
        let (session, page, _, _) = pageWithNote()
        session.beginDrawing()
        session.inkChanged(ink(at: CGPoint(x: 100, y: 100)))
        session.endDrawing()
        XCTAssertEqual(session.board.items.count, 4)
        guard case .drawing = session.board.items.last?.content else { return XCTFail("kein Strich oben") }
        XCTAssertEqual(session.board.item(page.id), page, "die Seite bleibt, wie sie war")
    }

    @MainActor
    func testLockedStrokesNeverComeOnTheCanvas() {
        var drawing = BoardItem(id: UUID(), ink: ink(at: .zero))
        drawing.locked = true
        let session = BoardSession(board: Board(items: [drawing]))
        session.beginDrawing(editing: drawing.id)
        XCTAssertTrue(session.ink.strokes.isEmpty, "das Lasso erreicht gesperrte Striche nicht")
        session.inkChanged(ink(at: CGPoint(x: 300, y: 0)))
        XCTAssertEqual(session.board.items.count, 2, "Zeichnen darüber ist ein neues Objekt")
        XCTAssertEqual(session.board.items[0], drawing)
    }

    @MainActor
    func testLinesDoNotAttachToLockedItems() {
        let page = item(0, 0, 600, 800, locked: true), shape = item(0, 0)
        XCTAssertNil(LineGeometry.target(in: Board(items: [page]), at: .zero, tolerance: 0, excluding: []))
        XCTAssertEqual(LineGeometry.target(in: Board(items: [page, shape]), at: .zero, tolerance: 0, excluding: [])?.id, shape.id)
    }

    @MainActor
    func testUnlockThroughTheSheetOneAndAll() {
        let (session, page, _, _) = pageWithNote()
        let second = item(0, 900, locked: true)
        session.change { $0.items.append(second) }
        XCTAssertEqual(session.lockedItems.map(\.id), [page.id, second.id])
        let steps = session.history.past.count
        session.unlock([page.id])
        XCTAssertEqual(session.board.item(page.id)?.locked, false)
        XCTAssertEqual(session.history.past.count, steps + 1, "ein Schritt Rückgängig")
        XCTAssertEqual(session.selection, [page.id], "das Entsperrte ist gewählt und lässt sich gleich verschieben")
        XCTAssertTrue(session.grab(at: .zero))
        session.unlock(Set(session.lockedItems.map(\.id)))
        XCTAssertTrue(session.lockedItems.isEmpty, "„Alle entsperren“")
        session.undo()
        XCTAssertEqual(session.lockedItems.map(\.id), [second.id])
    }

    @MainActor
    func testTheEditingModeMakesLockedItemsSelectableUntilDone() {
        let (session, page, _, _) = pageWithNote()
        session.editingLocked = true
        XCTAssertEqual(session.hit(at: .zero)?.id, page.id)
        session.tap(at: .zero)
        XCTAssertEqual(session.selection, [page.id])
        XCTAssertTrue(session.frameHandles.isEmpty, "gesperrt bleibt ohne Griffe")
        XCTAssertFalse(session.grab(at: .zero), "und lässt sich nicht ziehen")
        XCTAssertTrue(session.spokenState.contains("Gesperrte bearbeiten"))
        session.editingLocked = false
        XCTAssertTrue(session.selection.isEmpty, "nach „Fertig“ ist Gesperrtes wieder Fläche")

        // Entsperren im Modus, über „Weitere“, danach bleibt es gewählt.
        session.editingLocked = true
        session.tap(at: .zero)
        session.toggleLock()
        session.editingLocked = false
        XCTAssertEqual(session.board.item(page.id)?.locked, false)
        XCTAssertEqual(session.selection, [page.id])
        XCTAssertTrue(session.grab(at: .zero))
    }

    @MainActor
    func testLeavingTheBoardEndsTheEditingMode() {
        let (session, _, _, _) = pageWithNote()
        session.editingLocked = true
        session.settle()
        XCTAssertFalse(session.editingLocked)
        session.editingLocked = true
        session.reset()
        XCTAssertFalse(session.editingLocked, "„Neue Tafel“ lässt kein Band über einer leeren Tafel")
    }

    @MainActor
    func testOldBoardsWithLockedItemsStayValid() throws {
        let id = UUID().uuidString
        let json = """
        {"items":[{"id":"\(id)","center":[0,0],"size":[100,50],"rotation":0,"locked":true,"opacity":1,"style":{"lineWidth":2},"content":{"shape":{"_0":{"kind":"rectangle"}}}}],
         "scenes":[],"settings":{"showsGrid":false,"snapsToGrid":false,"showsGuides":true,"darkSurface":false,"styleDefaults":{}}}
        """
        let session = BoardSession(board: try JSONDecoder().decode(Board.self, from: Data(json.utf8)))
        XCTAssertEqual(session.lockedItems.map(\.id.uuidString), [id])
        XCTAssertNil(session.hit(at: .zero))
        XCTAssertEqual(session.spokenState, "Zoom 100 %, 1 Objekt, 1 gesperrt", "VoiceOver hört, dass etwas gesperrt ist")
    }

    @MainActor
    func testTheSheetNamesAnItemByTheStartOfItsSummary() {
        let page = BoardItem(center: .zero, size: CGSize(width: 595, height: 842),
                             content: .image(ImagePayload(hash: "x", pdf: "Vertrag", page: 3, text: String(repeating: "Klausel ", count: 40))))
        let name = LockedItemsSheet.name(of: page, in: Board(items: [page]))
        XCTAssertTrue(name.hasPrefix("PDF „Vertrag“, Seite 3: Klausel"))
        XCTAssertEqual(name.count, 80)
        XCTAssertTrue(name.hasSuffix("…"))
        XCTAssertEqual(LockedItemsSheet.name(of: item(0, 0), in: Board()), "Rechteck")
    }
}
