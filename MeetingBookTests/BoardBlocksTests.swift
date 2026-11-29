import SwiftUI
import XCTest
@testable import MeetingBook

/// Bausteine nach Miro: Mehrfach-Einfügen im Kern, Strukturen, Mindmap und Baum weiterbauen, die Bibliothek und ihre Suche.
@MainActor
final class BoardBlocksTests: XCTestCase {
    private func shape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 50) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h), content: .shape(ShapePayload(kind: .rectangle)))
    }

    private func lines(_ items: [BoardItem]) -> [LinePayload] {
        items.compactMap { if case .line(let payload) = $0.content { payload } else { nil } }
    }

    private func text(_ item: BoardItem) -> String? {
        switch item.content {
        case .shape(let payload): payload.text
        case .sticky(let payload): payload.text
        case .text(let payload): payload.text
        case .frame(let payload): payload.title
        default: nil
        }
    }

    // MARK: Einfügen

    @MainActor
    func testInsertAddsAGroupInOneUndoStepInTheMiddleOfTheView() {
        let old = shape(0, 0)
        let session = BoardSession(board: Board(items: [old]))
        session.viewportChanged(zoom: 1, offset: CGPoint(x: 9000, y: 9000), size: CGSize(width: 100, height: 100))
        let structure = BoardBlocks.columns(4)
        let ids = session.insert(structure, grouped: true)
        XCTAssertEqual(ids.count, 4)
        XCTAssertEqual(session.board.items.count, 5)
        XCTAssertEqual(session.history.past.count, 1, "ein Schritt Rückgängig für alle")
        let placed = session.board.items.filter { ids.contains($0.id) }
        XCTAssertEqual(Set(placed.compactMap(\.groupID)).count, 1, "eine gemeinsame Gruppe")
        XCTAssertEqual(placed.filter { $0.groupID == nil }.count, 0)
        XCTAssertNil(session.board.item(old.id)?.groupID, "was schon lag, bleibt außen vor")
        XCTAssertEqual(session.selection, ids)
        let area = BoardGeometry.bounds(placed.map(\.box))!
        XCTAssertEqual(area.midX, -950, accuracy: 0.001, "die Mitte der Struktur liegt in der Mitte der Ansicht")
        XCTAssertEqual(area.midY, -950, accuracy: 0.001)
        XCTAssertEqual(placed.map(\.center.x), structure.map { $0.center.x + placed[0].center.x - structure[0].center.x }, "die Lage zueinander bleibt")
        session.undo()
        XCTAssertEqual(session.board.items, [old], "Rückgängig nimmt alle auf einmal")
    }

    @MainActor
    func testInsertCanStayUngroupedAndGoToTheBack() {
        let old = shape(0, 0)
        let session = BoardSession(board: Board(items: [old]))
        let ids = session.insert([shape(0, 0), shape(200, 0)], toBack: true)
        XCTAssertEqual(session.board.items.count, 3)
        XCTAssertEqual(Set(session.board.items.prefix(2).map(\.id)), ids, "ganz nach hinten, unter alles")
        XCTAssertEqual(session.board.items.last, old)
        XCTAssertTrue(session.board.items.allSatisfy { $0.groupID == nil }, "ohne Gruppe")
        XCTAssertTrue(session.insert([]).isEmpty, "nichts einfügen ist kein Schritt")
        XCTAssertEqual(session.history.past.count, 1)
    }

    @MainActor
    func testInsertTwiceDoesNotLandExactlyOnTheFirst() {
        let session = BoardSession()
        let first = session.insert(BoardBlocks.grid(2, 2), grouped: true)
        let second = session.insert(BoardBlocks.grid(2, 2), grouped: true)
        let a = session.board.items.filter { first.contains($0.id) }.map(\.center)
        let b = session.board.items.filter { second.contains($0.id) }.map(\.center)
        XCTAssertTrue(Set(a).isDisjoint(with: Set(b)), "versetzt, sonst sähe man das zweite nicht")
        XCTAssertNotEqual(session.board.items.first { first.contains($0.id) }?.groupID, session.board.items.first { second.contains($0.id) }?.groupID, "je Einfügen eine eigene Gruppe")
    }

    @MainActor
    func testLinesInAStructureSitOnTheirNodesAfterInsert() {
        let session = BoardSession()
        let ids = session.insert(BoardBlocks.mindmap, grouped: true)
        let board = session.board
        for item in board.items where ids.contains(item.id) {
            guard case .line(let payload) = item.content, let from = payload.startItem.flatMap(board.item), let anchor = payload.startAnchor else { continue }
            let head = item.box.world(LineGeometry.local(payload.start, in: item.size))
            let expected = LineGeometry.anchorPoint(of: from, anchor)
            XCTAssertEqual(head.x, expected.x, accuracy: 0.01)
            XCTAssertEqual(head.y, expected.y, accuracy: 0.01)
        }
    }

    // MARK: Gruppen

    @MainActor
    func testASecondTapOnAGroupSelectsTheMemberAlone() {
        let a = shape(0, 0), b = shape(0, 200)
        let session = BoardSession(board: Board(items: [a, b, shape(0, 600)]))
        session.select([a.id, b.id])
        session.groupSelection()
        session.select([])
        session.tap(at: .zero)
        XCTAssertEqual(session.selection, [a.id, b.id], "der erste Tipp wählt die Gruppe")
        session.tap(at: CGPoint(x: 0, y: 200))
        XCTAssertEqual(session.selection, [b.id], "der zweite das getroffene Mitglied")
        session.tap(at: CGPoint(x: 0, y: 200))
        XCTAssertEqual(session.selection, [a.id, b.id], "der nächste wieder die Gruppe")
        session.tap(at: CGPoint(x: 0, y: 600))
        XCTAssertEqual(session.selection.count, 1, "ein Objekt ohne Gruppe wie bisher")
    }

    // MARK: Strukturen

    func testStructuresHaveTheRequestedCounts() {
        XCTAssertEqual(BoardBlocks.columns(2).count, 2)
        XCTAssertEqual(BoardBlocks.columns(6).count, 6)
        XCTAssertEqual(BoardBlocks.lanes(5).count, 5)
        XCTAssertEqual(BoardBlocks.grid(3, 4).count, 12)
        XCTAssertEqual(BoardBlocks.venn(2).count, 2)
        XCTAssertEqual(BoardBlocks.venn(3).count, 3)
        XCTAssertEqual(BoardBlocks.votes(color: 1).count, 5)
        XCTAssertEqual(BoardBlocks.columns(3).compactMap(text), ["Spalte 1", "Spalte 2", "Spalte 3"], "generische Platzhalter")
        XCTAssertEqual(BoardBlocks.grid(2, 2).compactMap(text), ["Feld 1", "Feld 2", "Feld 3", "Feld 4"])
        guard case .table(let table) = BoardBlocks.journey(phases: 4).content else { return XCTFail("keine Tabelle") }
        XCTAssertEqual(table.rows.first, ["", "Phase 1", "Phase 2", "Phase 3", "Phase 4"])
        XCTAssertEqual(table.rows.map { $0[0] }, ["", "Zeile 1", "Zeile 2", "Zeile 3"])
        XCTAssertEqual(lines(BoardBlocks.mindmap).count, 4, "vier Äste mit Verbindern")
        XCTAssertEqual(lines(BoardBlocks.tree).count, 3)
        XCTAssertEqual(lines(BoardBlocks.screenFlow(browser: false)).count, 2, "drei Bildschirme, zwei Pfeile")
        XCTAssertEqual(lines(BoardBlocks.screenFlow(browser: true)).count, 1)
        XCTAssertEqual(BoardBlocks.slide.size.width / BoardBlocks.slide.size.height, 16.0 / 9.0, accuracy: 0.001)
        if case .shape(let circle) = BoardBlocks.venn(2)[0].content { XCTAssertEqual(circle.kind, .oval) }
        XCTAssertLessThan(BoardBlocks.venn(2)[0].style.fill?.opacity ?? 1, 1, "halb durchsichtig")
    }

    /// Jede Wahl jedes Bausteins: Ids eindeutig, Linien hängen nur an eigenen Objekten, jedes Objekt hat einen Text fürs Modell.
    func testEveryBlockBuildsConsistentItems() {
        for entry in ShapeLibrary.areas.flatMap(\.entries) {
            guard case .items(let choices, let subchoices, _, let build) = entry.content else { continue }
            for first in 0..<max(choices.count, 1) {
                for second in 0..<max(subchoices.count, 1) {
                    let items = build(first, second)
                    XCTAssertFalse(items.isEmpty, entry.label)
                    let ids = Set(items.map(\.id))
                    XCTAssertEqual(ids.count, items.count, "\(entry.label): Ids doppelt")
                    for line in lines(items) {
                        for end in [line.startItem, line.endItem].compactMap({ $0 }) { XCTAssertTrue(ids.contains(end), "\(entry.label): Linie hängt ins Leere") }
                    }
                    let board = Board(items: items)
                    for item in items where lines([item]).isEmpty {
                        XCTAssertNotNil(item.content.payload.summary(in: board), "\(entry.label): \(item.content.payload.name) ohne Text fürs Modell")
                    }
                }
            }
        }
    }

    @MainActor
    func testStructuresReachTheModelWithMeaningfulNames() {
        var board = Board(items: BoardBlocks.columns(2) + BoardBlocks.tree)
        LinePayload.follow(in: &board)
        let words = BoardOutput.text(board)
        XCTAssertTrue(words.contains("- Spalte „Spalte 1“"), words)
        XCTAssertTrue(words.contains("- Knoten „Oberpunkt“"), words)
        XCTAssertTrue(words.contains("Knoten „Oberpunkt“ → Knoten „Unterpunkt 2“"), "der Baum als Verbindungen")
        XCTAssertTrue(BoardOutput.text(Board(items: BoardBlocks.votes(color: 0))).contains("Symbol „Abstimmungspunkt Rot“, 5-mal"))
        XCTAssertTrue(BoardOutput.text(Board(items: [BoardBlocks.task])).contains("Aufgabenkarte „Aufgabe“: Beschreibung; Wer: Name; Fällig: Datum"))
    }

    // MARK: Weiterbauen

    func testABranchGoesOutwardBelowItsSiblingsInTheSameGroup() {
        var board = Board(items: BoardBlocks.mindmap)
        let group = UUID()
        for index in board.items.indices { board.items[index].groupID = group }
        LinePayload.follow(in: &board)
        let root = board.items.first { text($0) == "Thema" }!
        let added = BoardGrowth.grow(root.id, .side, in: board)
        XCTAssertEqual(added.count, 2)
        let node = added[0], line = lines([added[1]])[0]
        XCTAssertEqual(line.startItem, root.id)
        XCTAssertEqual(line.endItem, node.id)
        XCTAssertEqual(line.startAnchor, .right, "gleich viele Äste links und rechts: rechts")
        XCTAssertEqual(line.endAnchor, .left)
        XCTAssertEqual(node.groupID, group, "in die Gruppe")
        XCTAssertEqual(added[1].groupID, group, "der Verbinder auch")
        XCTAssertEqual(text(node), "Zweig")
        let right = board.items.filter { text($0)?.hasPrefix("Ast") == true && $0.center.x > 0 }
        XCTAssertEqual(node.center.x, right[0].center.x, "unter den Geschwistern")
        XCTAssertGreaterThan(node.center.y - node.size.height / 2, right.map { $0.center.y + $0.size.height / 2 }.max()!, "darunter, nicht darauf")
        XCTAssertEqual(node.size, right[0].size, "sieht aus wie seine Geschwister")

        // Ein Ast links wächst weiter nach links.
        let leftBranch = board.items.first { text($0) == "Ast 3" }!
        let further = BoardGrowth.grow(leftBranch.id, .side, in: board)
        XCTAssertLessThan(further[0].center.x, leftBranch.center.x)
        XCTAssertEqual(lines([further[1]])[0].startAnchor, .left)
    }

    func testAChildGoesBelowBesideItsSiblings() {
        let tree = BoardBlocks.tree
        let board = Board(items: tree)
        let root = tree.first { text($0) == "Oberpunkt" }!
        let added = BoardGrowth.grow(root.id, .below, in: board)
        let children = tree.filter { text($0)?.hasPrefix("Unterpunkt") == true }
        XCTAssertEqual(added[0].center.y, children[0].center.y, "auf der Höhe der anderen Unterpunkte")
        XCTAssertGreaterThan(added[0].center.x - added[0].size.width / 2, children.map { $0.center.x + $0.size.width / 2 }.max()!, "rechts daneben")
        XCTAssertEqual(lines([added[1]])[0].startAnchor, .bottom)
        XCTAssertEqual(lines([added[1]])[0].endAnchor, .top)
        XCTAssertEqual(text(added[0]), "Unterpunkt")
        XCTAssertNil(added[0].groupID, "ohne Gruppe bleibt es ohne")
        XCTAssertTrue(BoardGrowth.grow(UUID(), .below, in: board).isEmpty)
    }

    func testALoneShapeGrowsAChildWithADefaultConnector() {
        let lone = shape(0, 0)
        let added = BoardGrowth.grow(lone.id, .below, in: Board(items: [lone]))
        XCTAssertEqual(added[0].center.x, 0)
        XCTAssertGreaterThan(added[0].center.y, 25)
        XCTAssertEqual(added[1].style.line?.routing, .angled)
        XCTAssertTrue(BoardGrowth.canGrow(lone))
        XCTAssertFalse(BoardGrowth.canGrow(BoardBlocks.arrow(.zero, CGPoint(x: 10, y: 0))))
    }

    @MainActor
    func testGrowingThroughTheSessionIsOneStepAndKeepsTheNodeSelected() {
        let session = BoardSession()
        session.insert(BoardBlocks.tree, grouped: true)
        let root = session.board.items.first { text($0) == "Oberpunkt" }!
        XCTAssertEqual(session.selection.count, 7, "nach dem Einfügen ist die Gruppe gewählt")
        session.tap(at: root.center)
        XCTAssertEqual(session.selection, [root.id], "ein Tipp darauf wählt den Knoten allein")
        let before = session.history.past.count
        session.change { $0.items += BoardGrowth.grow(root.id, .below, in: $0) }
        XCTAssertEqual(session.history.past.count, before + 1)
        XCTAssertEqual(session.selection, [root.id], "gewählt bleibt der Knoten, der nächste Druck setzt den nächsten Unterpunkt")
        XCTAssertEqual(session.board.withGroups([root.id]).count, 9, "4 Knoten, 3 Verbinder und der neue Unterpunkt mit Verbinder")
    }

    // MARK: Bibliothek

    func testTheAreasFollowMiroInNameAndOrder() {
        XCTAssertEqual(ShapeLibrary.areas.map(\.name), [
            "Meetings & Workshops", "Ideenfindung & Brainstorming", "Agile", "Research & Design",
            "Strategie & Planung", "Diagramme & Abbildungen", "Präsentationen & Folien", "Wireframing & Prototypen",
        ])
        XCTAssertTrue(ShapeLibrary.areas.allSatisfy { !$0.entries.isEmpty })
        XCTAssertEqual(ShapeLibrary.areas[5].parts.map(\.title), ["Flussdiagramm", "BPMN", "Formen", "Verbinder", "Strukturen", "C4-Modell", "Datenfluss", "Integrationsmuster", "Pipeline", "Netzwerk"])
        for area in ShapeLibrary.areas {
            for part in area.parts { XCTAssertEqual(Set(part.entries.map(\.id)).count, part.entries.count, "\(area.name): doppelt") }
        }
    }

    func testEveryBlockSymbolResolves() {
        for entry in ShapeLibrary.areas.flatMap(\.entries) {
            XCTAssertNotNil(UIImage(systemName: entry.systemName), "SF Symbol fehlt: \(entry.systemName) für \(entry.label)")
        }
    }

    func testSearchFindsBlocksByKeywordSectionAndAreaAndShowsEachOnce() {
        let all = ShapeLibrary.areas + ShapeLibrary.categories
        func labels(_ query: String) -> [String] { ShapeLibrary.filter(all, query: query).flatMap(\.entries).map(\.label) }
        XCTAssertTrue(labels("kanban").contains("Spalten"), "über das Suchwort")
        XCTAssertTrue(labels("SWOT").contains("Matrix 2 × 2"))
        XCTAssertEqual(labels("BPMN").count, 7, "der ganze Abschnitt BPMN")
        XCTAssertEqual(labels("Spalten").filter { $0 == "Spalten" }.count, 1, "steht in zwei Bereichen, kommt einmal")
        XCTAssertTrue(labels("Stern").contains("Stern"), "die Symbole bleiben erreichbar")
        XCTAssertTrue(labels("Stern").contains("Sticker Stern"))
        XCTAssertTrue(labels("Entscheidung").contains("Entscheidung"))
        XCTAssertTrue(labels("Wireframing").contains("Telefon"), "über den Bereich")
        XCTAssertEqual(ShapeLibrary.filter(all, query: "Spalten").first?.name, "Meetings & Workshops", "unter dem ersten Bereich")
        XCTAssertTrue(labels("gibtsnicht").isEmpty)
    }

    func testDiagramShapesComeAsRealShapesWithTheirMeaning() {
        let diagram = ShapeLibrary.areas[5]
        for entry in diagram.parts[0].entries + diagram.parts[1].entries {
            guard case .shape(let payload, _, _) = entry.content else { return XCTFail("\(entry.label) ist keine Form") }
            XCTAssertEqual(payload.label, entry.label, "der Name geht ans Modell")
        }
        let marks = diagram.parts[1].entries.compactMap { entry -> ShapePayload.Mark? in if case .shape(let p, _, _) = entry.content { p.mark } else { nil } }
        XCTAssertEqual(marks, [.ring, .cross, .plus, .circle])
    }
}
