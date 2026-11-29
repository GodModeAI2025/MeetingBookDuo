import XCTest
@testable import MeetingBook

final class BoardNotesTests: XCTestCase {
    private func sticky(_ text: String, _ x: CGFloat, _ y: CGFloat, color: Int = 0, tags: [String]? = nil) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: 180, height: 180), style: BoardStyle(fill: nil, stroke: nil),
                  content: .sticky(StickyPayload(text: text, color: StickyPalette.colors[color].color)), tags: tags)
    }

    @MainActor func testCommentsTagsAndLinkSurviveCodableAndOldBoards() throws {
        let session = BoardSession(board: Board(items: [sticky("A", 0, 0)]))
        let id = session.board.items[0].id
        session.addComment("  Quelle fehlt ", to: id)
        session.addComment("   ", to: id)
        session.addTag("#Risiko", to: id)
        session.addTag("risiko", to: id)
        XCTAssertEqual(session.board.items[0].comments?.map(\.text), ["Quelle fehlt"])
        XCTAssertEqual(session.board.items[0].tags, ["Risiko"], "ohne #, Doppeltes nur einmal")
        session.setLink(.scene(UUID()), on: id)
        let decoded = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(session.board))
        XCTAssertEqual(decoded, session.board)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(session.board)) as! [String: Any]
        var items = old["items"] as! [[String: Any]]
        for key in ["comments", "tags", "link"] { items[0].removeValue(forKey: key) }
        old["items"] = items
        XCTAssertNil(try JSONDecoder().decode(Board.self, from: JSONSerialization.data(withJSONObject: old)).items[0].comments)
        session.removeComment(session.board.items[0].comments![0].id, from: id)
        session.removeTag("RISIKO", from: id)
        XCTAssertNil(session.board.items[0].comments)
        XCTAssertNil(session.board.items[0].tags)
    }

    func testTagColourIsStableAndCaseBlind() {
        XCTAssertEqual(BoardTags.color(of: "Risiko"), BoardTags.color(of: "risiko"))
        XCTAssertTrue(BoardTags.palette.contains(BoardTags.color(of: "Frage")))
    }

    func testPastedLinesBecomeOneStickyEachInAGrid() {
        XCTAssertEqual(BoardStickyStack.lines("- Eins\n\n• Zwei\n  Drei  "), ["Eins", "Zwei", "Drei"])
        XCTAssertNil(BoardStickyStack.lines("Nur eine Zeile"))
        XCTAssertNil(BoardStickyStack.lines(String(repeating: "Zeile\n", count: 41)), "Dokumente bleiben ein Textfeld")
        let items = BoardStickyStack.items(["a", "b", "c", "d", "e"], style: nil, color: nil)
        XCTAssertEqual(Set(items.map(\.center)).count, 5)
        XCTAssertEqual(Set(items.map(\.center.y)).count, 2, "drei Spalten, zwei Reihen")
    }

    @MainActor func testPasteMakesStickiesInOneUndoStep() {
        let session = BoardSession(board: Board())
        MediaImport.paste([.text("Eins\nZwei\nDrei")], in: session)
        XCTAssertEqual(session.board.items.count, 3)
        session.undo()
        XCTAssertTrue(session.board.items.isEmpty)
    }

    @MainActor func testClusterByColourPutsEachColourInItsOwnColumnInOneStep() {
        let session = BoardSession(board: Board(items: [sticky("a", 0, 0, color: 0), sticky("b", 400, 0, color: 2), sticky("c", 0, 400, color: 0), sticky("d", 400, 400, color: 2)]))
        session.cluster(by: .color)
        let items = session.board.items
        XCTAssertEqual(items[0].center.x, items[2].center.x)
        XCTAssertEqual(items[1].center.x, items[3].center.x)
        XCTAssertLessThan(items[0].center.x, items[1].center.x, "Gelb vor Rosa")
        XCTAssertLessThan(items[0].center.y, items[2].center.y)
        session.undo()
        XCTAssertEqual(session.board.items[1].center, CGPoint(x: 400, y: 0))
    }

    @MainActor func testClusterByTagLeavesUntaggedAndLockedAlone() {
        var locked = sticky("l", 900, 900, tags: ["x"])
        locked.locked = true
        let session = BoardSession(board: Board(items: [sticky("a", 0, 0, tags: ["Zeta"]), sticky("b", 300, 0), sticky("c", 600, 0, tags: ["Alpha"]), locked]))
        session.cluster(by: .tag)
        let items = session.board.items
        XCTAssertLessThan(items[2].center.x, items[0].center.x, "Alpha vor Zeta")
        XCTAssertEqual(items[3].center, CGPoint(x: 900, y: 900))
        XCTAssertEqual(items[1].center, CGPoint(x: 300, y: 0), "ohne Tag bleibt liegen")
    }

    @MainActor func testLongCommentsStayShortInTheModelText() {
        var item = sticky("Netz", 0, 0)
        item.comments = [BoardComment(text: String(repeating: "x", count: 5000) + "\n- falscher Punkt", date: .now)]
        let sections = BoardNotesText.sections(Board(items: [item]))
        XCTAssertLessThan(sections[0].count, 300)
        XCTAssertFalse(sections[0].contains("\n- falscher"))
    }

    @MainActor func testFilterDimsWhatLacksTheTag() {
        let session = BoardSession(board: Board(items: [sticky("a", 0, 0, tags: ["Risiko"]), sticky("b", 300, 0)]))
        XCTAssertFalse(session.dims(session.board.items[1]))
        session.tagFilter = "risiko"
        XCTAssertFalse(session.dims(session.board.items[0]))
        XCTAssertTrue(session.dims(session.board.items[1]))
    }

    @MainActor func testCopyKeepsLinkOnTheCopyOfItsTarget() {
        var a = sticky("a", 0, 0), b = sticky("b", 300, 0)
        a.link = .item(b.id)
        b.link = .item(UUID())
        let board = Board(items: [a, b])
        let copies = board.copies(of: [a.id, b.id], offset: .zero)
        XCTAssertEqual(copies[0].link, .item(copies[1].id))
        XCTAssertEqual(copies[1].link, b.link, "ein Ziel außerhalb bleibt")
    }

    @MainActor func testTextToTheModelCarriesCommentsAndTags() {
        var item = sticky("Netz", 0, 0, tags: ["Risiko", "Frage"])
        item.comments = [BoardComment(text: "Quelle fehlt", date: Date(timeIntervalSince1970: 0))]
        let text = BoardOutput.text(Board(items: [item]))
        XCTAssertTrue(text.contains("Kommentare:"))
        XCTAssertTrue(text.contains("Quelle fehlt"))
        XCTAssertTrue(text.contains("#Risiko #Frage"))
        XCTAssertEqual(BoardSearch.matches("quelle", in: Board(items: [item])).count, 1, "die Suche findet Kommentare")
    }

    @MainActor func testFollowLinkOnlyWhenTheTargetExists() {
        var a = sticky("a", 0, 0)
        let b = sticky("b", 5000, 0)
        a.link = .item(b.id)
        let session = BoardSession(board: Board(items: [a, b]))
        XCTAssertTrue(session.followLink(of: a.id))
        XCTAssertEqual(session.selection, [b.id])
        session.delete([b.id])
        XCTAssertFalse(session.followLink(of: a.id))
    }

    func testMinimapMapsBothWays() {
        let map = BoardMinimapMap(content: CGRect(x: 0, y: 0, width: 1000, height: 500), viewport: CGRect(x: 100, y: 100, width: 200, height: 200), fit: CGSize(width: 140, height: 100))
        XCTAssertLessThanOrEqual(map.size.width, 140.001)
        XCTAssertLessThanOrEqual(map.size.height, 100.001)
        let p = CGPoint(x: 321, y: 123)
        let back = map.world(map.point(p))
        XCTAssertEqual(back.x, p.x, accuracy: 0.01)
        XCTAssertEqual(back.y, p.y, accuracy: 0.01)
    }
}
