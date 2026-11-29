import XCTest
@testable import MeetingBook

/// Rahmen als Container: Mitglieder aus der Lage, Verschieben, Kopieren, Löschen, Greifen, Haltepunkte und Export.
final class FrameTests: XCTestCase {
    private func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ title: String = "Rahmen") -> BoardItem {
        BoardBlocks.frame(x, y, w, h, title: title)
    }

    private func note(_ x: CGFloat, _ y: CGFloat) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: 50, height: 50), content: .shape(ShapePayload(kind: .rectangle)))
    }

    func testMembersAreWhatLiesWhollyInside() {
        let box = frame(0, 0, 400, 300), inside = note(10, 10), edge = note(190, 0), outside = note(500, 0)
        let board = Board(items: [box, inside, edge, outside])
        XCTAssertEqual(board.withFrameMembers([box.id]), [box.id, inside.id], "die Notiz am Rand ragt hinaus")
        XCTAssertEqual(board.withFrameMembers([inside.id]), [inside.id], "ein Mitglied allein nimmt nichts mit")
    }

    func testNestedFramesCarryTheirContentAndEqualFramesDoNot() {
        let outer = frame(0, 0, 600, 400), inner = frame(0, 0, 300, 200), card = note(0, 0), twin = frame(0, 0, 600, 400)
        let board = Board(items: [outer, inner, card, twin])
        XCTAssertEqual(board.withFrameMembers([outer.id]), [outer.id, inner.id, card.id])
        XCTAssertFalse(board.withFrameMembers([inner.id]).contains(outer.id))
        XCTAssertFalse(board.withFrameMembers([outer.id]).contains(twin.id), "gleich große Rahmen halten einander nicht")
    }

    func testMoveKeepsMembersInsideAtTheEdge() {
        let box = frame(0, 0, 400, 300), inside = note(150, 0)
        var board = Board(items: [box, inside])
        board.move([box.id], by: CGSize(width: 99_000, height: 0))
        XCTAssertEqual(board.items[1].center.x - board.items[0].center.x, 150)
        XCTAssertEqual(board.items[1].center.x, BoardGeometry.side / 2)
    }

    func testMoveWithoutMembersLeavesThemAlone() {
        let box = frame(0, 0, 400, 300), inside = note(10, 10)
        var board = Board(items: [box, inside])
        board.move([box.id], by: CGSize(width: 50, height: 0), carryingMembers: false)
        XCTAssertEqual(board.items[1].center.x, 10)
    }

    func testAFrameMovesCopiesAndDeletesItsMembers() {
        let box = frame(0, 0, 400, 300), inside = note(10, 10), outside = note(500, 0)
        var board = Board(items: [box, inside, outside])
        board.move([box.id], by: CGSize(width: 100, height: 0))
        XCTAssertEqual(board.item(inside.id)?.center.x, 110)
        XCTAssertEqual(board.item(outside.id)?.center.x, 500)

        let copies = board.copies(of: [box.id], offset: CGSize(width: 0, height: 700))
        XCTAssertEqual(copies.count, 2)
        XCTAssertTrue(Set(copies.map(\.id)).isDisjoint(with: [box.id, inside.id]))

        board.remove([box.id])
        XCTAssertEqual(board.items.map(\.id), [outside.id])
    }

    func testALockedFrameCarriesNothing() {
        var box = frame(0, 0, 400, 300)
        box.locked = true
        let inside = note(0, 0)
        var board = Board(items: [box, inside])
        board.move([box.id], by: CGSize(width: 50, height: 0))
        XCTAssertEqual(board.item(inside.id)?.center.x, 0)
    }

    @MainActor func testOnlyTheTitleBarGrabsAFrame() {
        let box = frame(0, 0, 400, 300), inside = note(0, 0)
        let session = BoardSession(board: Board(items: [box, inside]))
        session.viewportChanged(zoom: 1, offset: .zero, size: CGSize(width: 100, height: 100))
        XCTAssertEqual(session.hit(at: CGPoint(x: -150, y: -140))?.id, box.id, "Titelleiste")
        XCTAssertNil(session.hit(at: CGPoint(x: -150, y: 100)), "Fläche des Rahmens: Schwenken statt Greifen")
        XCTAssertEqual(session.hit(at: .zero)?.id, inside.id, "das Objekt darin bleibt greifbar")
    }

    @MainActor func testInsertPutsFramesBehindAndColumnsAreFrames() {
        let old = note(0, 0)
        let session = BoardSession(board: Board(items: [old]))
        session.viewportChanged(zoom: 1, offset: CGPoint(x: 9000, y: 9000), size: CGSize(width: 100, height: 100))
        let ids = session.insert(BoardBlocks.columns(3))
        XCTAssertEqual(session.board.items.last?.id, old.id, "Rahmen liegen unter allem, was schon da ist")
        XCTAssertEqual(session.board.frames.count, 3)
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(session.board.frames.map(\.content.frameTitle), ["Spalte 1", "Spalte 2", "Spalte 3"], "von links nach rechts")
        XCTAssertEqual(session.history.past.count, 1)
    }

    @MainActor func testFramesAreStopsPicturesAndPdfPages() {
        var board = Board(items: [frame(0, 300, 200, 100, "Unten"), frame(0, 0, 200, 100, "Oben"), frame(300, 0, 200, 100, "Rechts")])
        XCTAssertEqual(board.stops.map(\.name), ["Oben", "Rechts", "Unten"])
        XCTAssertEqual(BoardScenes.pictures(of: board).map(\.name), ["Rahmen 1 – Oben.jpg", "Rahmen 2 – Rechts.jpg", "Rahmen 3 – Unten.jpg"])
        XCTAssertEqual(BoardExport.pages(of: board).count, 3)
        board.scenes = [BoardScene(name: "A", area: CGRect(x: 0, y: 0, width: 10, height: 10))]
        XCTAssertEqual(board.stops.count, 4, "Szenen zuerst")
        XCTAssertEqual(BoardScenes.pictures(of: board).first?.name, "Szene 1 – A.jpg")
    }

    @MainActor func testFramesReachTheModelAndOldBoardsStayReadable() throws {
        let board = Board(items: [BoardBlocks.frame(0, 0, 200, 100, label: "Spalte", title: "Offen"), frame(0, 200, 200, 100, "")])
        let text = BoardOutput.text(board)
        XCTAssertTrue(text.contains("- Spalte „Offen“"), text)
        XCTAssertTrue(text.contains("- Rahmen"), text)
        let decoded = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(decoded, board)
    }
}
