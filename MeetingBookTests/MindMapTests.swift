import XCTest
@testable import MeetingBook

/// Mindmaps nach MindNode: Layout, Bearbeiten mit Rückgängig, Astfarben, Gliederung, Export, Import, Text ans Modell.
final class MindMapTests: XCTestCase {
    /// Thema mit Ast A (A1, A2 mit A2a), Ast B, Ast C (C1).
    private func sample() -> MindMapNode {
        var root = MindMapNode(text: "Thema")
        let a = root.addChild(to: root.id, text: "A")!
        root.addChild(to: a, text: "A1")
        let a2 = root.addChild(to: a, text: "A2")!
        root.addChild(to: a2, text: "A2a")
        root.addChild(to: root.id, text: "B")
        let c = root.addChild(to: root.id, text: "C")!
        root.addChild(to: c, text: "C1")
        return root
    }

    private func id(_ root: MindMapNode, _ text: String) -> UUID {
        root.outline.first { $0.text == text }!.id
    }

    @MainActor
    private func session(_ root: MindMapNode) -> (BoardSession, UUID) {
        let item = MindMapPayload.item(root)
        let session = BoardSession(board: Board(items: [item]))
        session.select([item.id])
        MindMapFocus.shared.node = nil
        return (session, item.id)
    }

    @MainActor
    private func root(_ session: BoardSession, _ id: UUID) -> MindMapNode {
        guard case .mindMap(let payload) = session.board.item(id)?.content else { fatalError("keine Mindmap") }
        return payload.root
    }

    // MARK: Layout

    func testMainBranchesSpreadToBothSidesAndChildrenGoOutward() {
        let root = sample(), layout = MindMapLayout.layout(root)
        let center = layout.node(root.id)!.frame
        XCTAssertEqual(center.midX, 0, accuracy: 0.001)
        XCTAssertEqual(center.midY, 0, accuracy: 0.001)
        let sides = root.children.map { layout.node($0.id)!.side }
        XCTAssertTrue(sides.contains(.right) && sides.contains(.left), "Äste links und rechts: \(sides)")
        for node in layout.nodes where node.depth > 0 {
            if node.side == .right { XCTAssertGreaterThan(node.frame.minX, center.maxX) } else { XCTAssertLessThan(node.frame.maxX, center.minX) }
        }
        let a = layout.node(id(root, "A"))!, a1 = layout.node(id(root, "A1"))!
        XCTAssertEqual(a.side, a1.side, "Unterpunkte bleiben auf der Seite ihres Astes")
        XCTAssertGreaterThan(a.side == .right ? a1.frame.minX : -a1.frame.maxX, a.side == .right ? a.frame.maxX : -a.frame.minX, "weiter außen als der Elternknoten")
        XCTAssertEqual(layout.links.count, layout.nodes.count - 1, "jede Verbindung geht vom Elternknoten aus")
    }

    func testNoTwoNodesOverlapEvenInABigMap() {
        var root = MindMapNode(text: "Ein längeres Thema in der Mitte")
        var parents = [root.id]
        for index in 0..<60 {
            let parent = parents[(index * 7) % parents.count]
            parents.append(root.addChild(to: parent, text: index % 5 == 0 ? "Ein Punkt mit so viel Text, dass er umbricht, \(index)" : "Punkt \(index)")!)
        }
        let layout = MindMapLayout.layout(root)
        XCTAssertEqual(layout.nodes.count, 61)
        for (i, a) in layout.nodes.enumerated() {
            for b in layout.nodes[(i + 1)...] {
                XCTAssertFalse(a.frame.intersects(b.frame), "\(a.text) überdeckt \(b.text)")
            }
            XCTAssertTrue(layout.bounds.contains(a.frame))
        }
        XCTAssertEqual(MindMapLayout.layout(root).bounds, layout.bounds, "gleicher Baum, gleiches Layout")
    }

    func testFoldingHidesTheBranchAndShowsItsCount() {
        var root = sample()
        let a = id(root, "A")
        let open = MindMapLayout.layout(root)
        XCTAssertTrue(root.toggleFold(a))
        let folded = MindMapLayout.layout(root)
        XCTAssertEqual(folded.nodes.count, open.nodes.count - 3)
        XCTAssertNil(folded.node(id(sample(), "A1")))
        XCTAssertEqual(folded.node(a)?.hidden, 3, "der Zähler nennt alle verborgenen Unterpunkte")
        XCTAssertLessThan(folded.bounds.height, open.bounds.height + 0.001)
        let node = folded.node(a)!
        XCTAssertEqual(node.frame.size, open.node(a)!.frame.size, "der Zähler steht außen, der Knoten bleibt so breit wie sein Text")
        XCTAssertEqual(node.extent.width, node.frame.width + MindMapLayout.badge, accuracy: 0.001)
        XCTAssertTrue(folded.bounds.contains(node.extent), "der Zähler liegt im Objekt, auch im Bild für Export und Modell")
        let item = MindMapPayload.item(root), spot = MindMapPayload.localFrame(node.extent, layout: folded, size: item.size)
        let counter = CGPoint(x: node.side == .right ? spot.maxX - 11 : spot.minX + 11, y: spot.midY)
        XCTAssertEqual(MindMapPayload(root: root).node(at: counter, in: item), a, "ein Tipp auf den Zähler wählt seinen Knoten")
        XCTAssertFalse(root.toggleFold(root.id), "die Mitte klappt nicht ein")
        XCTAssertFalse(root.toggleFold(id(root, "B")), "ohne Unterpunkte nichts einzuklappen")
        XCTAssertEqual(root.outline.map(\.text), ["Thema", "A", "B", "C", "C1"])
    }

    // MARK: Bearbeiten

    @MainActor
    func testChildSiblingMoveAndDeleteEachAreOneUndoStep() {
        let (session, item) = session(sample())
        let start = root(session, item)
        MindMapFocus.shared.node = id(start, "A1")
        session.addMindMapChild()
        XCTAssertEqual(session.editingID, item, "der neue Unterpunkt ist gleich zum Schreiben offen")
        session.setMindMapText(item, node: MindMapFocus.shared.node!, "A1x")
        session.endEditing()
        XCTAssertEqual(session.history.past.count, 2, "Anlegen und Schreiben, je ein Schritt")
        var now = root(session, item)
        XCTAssertEqual(now.node(id(now, "A1"))?.children.map(\.text), ["A1x"])

        MindMapFocus.shared.node = id(now, "A1")
        session.addMindMapSibling()
        session.endEditing()
        now = root(session, item)
        XCTAssertEqual(now.node(id(now, "A"))?.children.map(\.text), ["A1", "", "A2"], "gleichrangig direkt dahinter")

        session.changeMindMap(item) { $0.move(self.id($0, "A2"), to: self.id($0, "B")) ? nil : nil }
        now = root(session, item)
        XCTAssertEqual(now.node(id(now, "B"))?.children.map(\.text), ["A2"])
        XCTAssertEqual(now.node(id(now, "A2"))?.children.map(\.text), ["A2a"], "umgehängt mit Unterpunkten")
        var copy = now
        XCTAssertFalse(copy.move(id(now, "B"), to: id(now, "A2a")), "nicht unter die eigenen Unterpunkte")
        XCTAssertFalse(copy.move(now.id, to: id(now, "B")), "die Mitte hängt nirgends")

        MindMapFocus.shared.node = id(now, "B")
        session.deleteMindMapNode()
        now = root(session, item)
        XCTAssertNil(now.node(id(start, "A2a")), "Löschen nimmt die Unterpunkte mit")
        XCTAssertEqual(now.children.map(\.text), ["A", "C"])
        XCTAssertEqual(MindMapFocus.shared.node, id(now, "A"), "danach ist der vorige Nachbar gewählt")

        session.undo()
        XCTAssertEqual(root(session, item).children.map(\.text), ["A", "B", "C"])
        session.undo(); session.undo(); session.undo(); session.undo()
        XCTAssertEqual(root(session, item), start, "Rückgängig führt ganz zurück")
    }

    @MainActor
    func testTheCenterStaysPutWhileTheMapGrows() {
        let (session, item) = session(sample())
        session.edit(item) { $0.center = CGPoint(x: 300, y: -120) }
        let before = session.board.item(item)!
        for _ in 0..<4 { session.addMindMapChild(); session.endEditing() }
        let after = session.board.item(item)!
        XCTAssertGreaterThan(after.size.height, before.size.height - 0.001)
        let world = { (item: BoardItem) -> CGPoint in
            guard case .mindMap(let p) = item.content else { return .zero }
            let layout = MindMapLayout.layout(p.root), frame = MindMapPayload.localFrame(layout.nodes[0].frame, layout: layout, size: item.size)
            return CGPoint(x: item.center.x + frame.midX, y: item.center.y + frame.midY)
        }
        XCTAssertEqual(world(after).x, world(before).x, accuracy: 0.01)
        XCTAssertEqual(world(after).y, world(before).y, accuracy: 0.01)
        XCTAssertEqual(after.size, MindMapLayout.layout(root(session, item)).bounds.size, "die Größe folgt dem Layout")
    }

    @MainActor
    func testTappingPicksTheNodeUnderTheFinger() {
        let (session, item) = session(sample())
        session.select([])
        let placed = session.board.item(item)!, layout = MindMapLayout.layout(root(session, item))
        let c1 = layout.node(id(root(session, item), "C1"))!
        let local = MindMapPayload.localFrame(c1.frame, layout: layout, size: placed.size)
        session.tap(at: CGPoint(x: placed.center.x + local.midX, y: placed.center.y + local.midY))
        XCTAssertEqual(session.selection, [item])
        XCTAssertEqual(MindMapFocus.shared.node, c1.id)
    }

    func testBranchColorsAreInheritedAndCanBeSet() {
        var root = sample()
        let a = id(root, "A"), b = id(root, "B"), a2a = id(root, "A2a")
        XCTAssertNotEqual(root.branchColor(of: a), root.branchColor(of: b), "jeder Hauptast eine eigene Farbe")
        XCTAssertEqual(root.branchColor(of: a2a), root.branchColor(of: a), "Unteräste erben")
        let blue = MindMapPalette.colors[4].color
        root.update(a) { $0.color = blue }
        XCTAssertEqual(root.branchColor(of: a2a), blue)
        let pink = MindMapPalette.colors[6].color
        root.update(id(root, "A2")) { $0.color = pink }
        XCTAssertEqual(root.branchColor(of: a2a), pink, "eine eigene Farbe weiter innen gilt für ihren Unterbaum")
        XCTAssertEqual(root.branchColor(of: id(root, "A1")), blue)
        XCTAssertEqual(MindMapLayout.layout(root).node(a2a)?.color, pink, "das Layout zeichnet dieselbe Farbe")
    }

    // MARK: Gliederung

    @MainActor
    func testOutlineAndMapAreTheSameData() {
        let (session, item) = session(sample())
        var now = root(session, item)
        XCTAssertEqual(now.outline.map { "\($0.depth) \($0.text)" }, ["0 Thema", "1 A", "2 A1", "2 A2", "3 A2a", "1 B", "1 C", "2 C1"])
        session.changeMindMap(item) { $0.indent(self.id($0, "B")) ? nil : nil }
        now = root(session, item)
        XCTAssertEqual(now.node(id(now, "A"))?.children.map(\.text), ["A1", "A2", "B"], "Einrücken hängt unter den vorigen Nachbarn")
        XCTAssertEqual(MindMapLayout.layout(now).node(id(now, "B"))?.depth, 2, "die Tafel zeigt es sofort")
        session.changeMindMap(item) { $0.outdent(self.id($0, "A2a")) ? nil : nil }
        now = root(session, item)
        XCTAssertEqual(now.node(id(now, "A"))?.children.map(\.text), ["A1", "A2", "A2a", "B"], "Ausrücken: hinter den Elternknoten")
        session.changeMindMap(item) { $0.outdent(self.id($0, "A1")) ? nil : nil }
        now = root(session, item)
        XCTAssertEqual(now.children.map(\.text), ["A", "A1", "C"])
        XCTAssertEqual(MindMapLayout.sides(of: now)[id(now, "A1")], MindMapLayout.sides(of: now)[id(now, "A")], "ein ausgerückter Hauptast bleibt auf der Seite")
        session.setMindMapText(item, node: id(now, "C1"), "C eins")
        session.commit()
        XCTAssertEqual(root(session, item).outline.last?.text, "C eins")
        XCTAssertTrue(BoardOutput.text(session.board).contains("- C eins"), "Tippen in der Gliederung erreicht auch den Text ans Modell")
    }

    // MARK: Export und Import

    func testMarkdownExportUsesHeadingsThenLists() {
        XCTAssertEqual(sample().markdown, """
        # Thema

        ## A
        - A1
        - A2
          - A2a

        ## B

        ## C
        - C1

        """)
    }

    func testOPMLExportEscapesAndNests() {
        var root = MindMapNode(text: "Strom & \"Netz\"")
        root.addChild(to: root.id, text: "<Kunden>")
        XCTAssertEqual(root.opml, """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>Strom &amp; &quot;Netz&quot;</title>
          </head>
          <body>
            <outline text="Strom &amp; &quot;Netz&quot;">
              <outline text="&lt;Kunden&gt;"/>
            </outline>
          </body>
        </opml>

        """)
    }

    func testImportReadsIndentedListsAndMarkdown() {
        let list = MindMapNode.parse("Thema\n\tA\n\t\tA1\n    B\n  \n")
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].outline.map { "\($0.depth) \($0.text)" }, ["0 Thema", "1 A", "2 A1", "1 B"])
        let markdown = MindMapNode.parse("# Thema\n## A\n- A1\n  * A1a\n1. A2\n## B\n+ B1")
        XCTAssertEqual(markdown[0].outline.map { "\($0.depth) \($0.text)" }, ["0 Thema", "1 A", "2 A1", "3 A1a", "2 A2", "1 B", "2 B1"])
        XCTAssertEqual(MindMapNode.parse(sample().markdown)[0].outline.map(\.text), sample().outline.map(\.text), "Export und Import passen zusammen")
        XCTAssertEqual(MindMapNode.parse("- eins\n- zwei").map(\.text), ["eins", "zwei"])
        XCTAssertTrue(MindMapNode.parse(" \n\n").isEmpty)
    }

    @MainActor
    func testImportFillsAFreshMapOrHangsUnderTheFocusedNode() {
        let (session, item) = session(.starter)
        session.changeMindMap(item) { $0.importing(MindMapNode.parse("Plan\n  Ziel\n  Weg"), under: $0.id) }
        XCTAssertEqual(root(session, item).outline.map(\.text), ["Plan", "Ziel", "Weg"], "eine leere Mitte wird zur Liste")
        let ziel = id(root(session, item), "Ziel")
        session.changeMindMap(item) { $0.importing(MindMapNode.parse("- a\n- b"), under: ziel) }
        XCTAssertEqual(root(session, item).node(ziel)?.children.map(\.text), ["a", "b"])
        session.undo()
        XCTAssertEqual(root(session, item).node(ziel)?.children.count, 0)
    }

    // MARK: Modell, Speicher, Menü

    @MainActor
    func testSummaryIsAnIndentedListForTheModel() {
        var root = sample()
        root.toggleFold(id(root, "A2"))
        let summary = MindMapPayload(root: root).summary(in: Board())
        XCTAssertEqual(summary, """
        Mindmap „Thema“:
        - Thema
          - A
            - A1
            - A2 (eingeklappt, 1 Unterpunkt)
              - A2a
          - B
          - C
            - C1
        """)
        let board = Board(items: [MindMapPayload.item(root)])
        XCTAssertTrue(BoardOutput.text(board).contains("    - A2a"), "der Agent liest auch eingeklappte Äste")
    }

    func testBoardWithAMindMapSurvivesCoding() throws {
        var root = sample()
        root.toggleFold(id(root, "A"))
        root.update(id(root, "B")) { $0.color = MindMapPalette.colors[3].color }
        let board = Board(items: [MindMapPayload.item(root, center: CGPoint(x: 40, y: 50))])
        let decoded = try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board))
        XCTAssertEqual(decoded, board)
    }

    @MainActor
    func testMenuEntriesWorkOnTheFocusedNode() {
        let (session, item) = session(sample())
        XCTAssertEqual(MindMapMenu.entries(for: session).map(\.title), ["Unterpunkt", "Astfarbe", "Gliederung", "Exportieren"], "an der Mitte kein Gleichrangig, kein Einklappen")
        MindMapFocus.shared.node = id(root(session, item), "A")
        let entries = MindMapMenu.entries(for: session)
        XCTAssertEqual(entries.map(\.title), ["Unterpunkt", "Gleichrangig", "Einklappen", "Astfarbe", "Gliederung", "Exportieren", "Punkt löschen"])
        XCTAssertTrue(entries[6].destructive, "Löschen ist rot, am Knoten gibt es dafür keinen Knopf mehr")
        XCTAssertEqual(entries[3].children.map(\.title), MindMapPalette.colors.map(\.name), "jede Farbe mit Namen")
        XCTAssertEqual(entries[3].children.filter(\.checked).count, 1)
        entries[2].run?()
        XCTAssertTrue(root(session, item).node(id(root(session, item), "A"))!.folded)
        entries[3].children[5].run?()
        let a1 = root(session, item).children[0].children[0].id
        XCTAssertEqual(root(session, item).branchColor(of: a1), MindMapPalette.colors[5].color, "auch der eingeklappte Unterpunkt erbt")
        entries[5].children[1].run?()
        XCTAssertEqual(session.sheet?.id, "mindmap-export")
        entries[6].run?()
        XCTAssertEqual(root(session, item).children.map(\.text), ["B", "C"], "Punkt löschen nimmt nur den Knoten, nicht die Mindmap")
        session.select([])
        XCTAssertTrue(MindMapMenu.entries(for: session).isEmpty)
    }

    @MainActor
    func testTheLongPressMenuActsOnThePressedNode() {
        let (session, item) = session(sample())
        MindMapFocus.shared.node = id(root(session, item), "A")
        session.select([])
        let placed = session.board.item(item)!, layout = MindMapLayout.layout(root(session, item))
        let b = layout.node(id(root(session, item), "B"))!, local = MindMapPayload.localFrame(b.frame, layout: layout, size: placed.size)
        XCTAssertNotNil(BoardContextMenu.menu(at: CGPoint(x: placed.center.x + local.midX, y: placed.center.y + local.midY), in: session))
        XCTAssertEqual(MindMapFocus.shared.node, b.id, "das Menü gilt dem gedrückten Knoten, nicht dem früher gewählten")
        // Ist die Mindmap schon gewählt, kommt nur freie Fläche beim Menü an, ihre Knoten fangen den Finger selbst.
        let corner = CGPoint(x: placed.center.x + placed.size.width / 2 - 4, y: placed.center.y + placed.size.height / 2 - 4)
        XCTAssertNotNil(BoardContextMenu.menu(at: corner, in: session))
        XCTAssertEqual(MindMapFocus.shared.node, b.id, "freie Fläche in der gewählten Mindmap lässt den gewählten Knoten")
        MindMapMenu.entries(for: session).first { $0.title == "Punkt löschen" }?.run?()
        XCTAssertEqual(root(session, item).children.map(\.text), ["A", "C"])
    }

    /// Nur das Papier lässt den Knoten aus, in den gerade geschrieben wird. Ein Bild für Export oder Modell zeigt ihn, auch mitten im Schreiben.
    @MainActor
    func testPicturesShowTheNodeThatIsBeingEdited() throws {
        let root = sample(), board = Board(items: [MindMapPayload.item(root)])
        MindMapFocus.shared.editing = nil
        let plain = try Data(contentsOf: XCTUnwrap(BoardExport.png(board, files: nil, displayScale: 1)))
        MindMapFocus.shared.editing = MindMapEditing(item: board.items[0].id, node: id(root, "A"))
        defer { MindMapFocus.shared.editing = nil }
        let typing = try Data(contentsOf: XCTUnwrap(BoardExport.png(board, files: nil, displayScale: 1)))
        XCTAssertEqual(plain, typing, "das Bild zeigt auch den Knoten, in den gerade geschrieben wird")
    }

    /// Der Zeilenschalter der Bildschirmtastatur kommt als Zeichen: Er beendet, ohne den markierten Text zu löschen.
    @MainActor
    func testReturnFinishesAndKeepsTheText() {
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Idee", "Idee\n"), "Idee")
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Kühlung", "Küh\nlung"), "Kühlung", "der Cursor stand mitten im Wort")
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Kühlung", "\n"), "Kühlung", "der markierte Text bleibt")
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Netz", "Netzausbau\n"), "Netzausbau", "die Korrektur kam mit dem Zeilenschalter")
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Kabeltrrasse", "Kabeltrasse\n"), "Kabeltrasse", "auch eine kürzere Korrektur gilt")
        XCTAssertEqual(MindMapItemEditor.textAfterReturn("Kühlung", "Küh\n"), "Kühlung", "ein markierter Teil bleibt stehen")
        XCTAssertNil(MindMapItemEditor.textAfterReturn("Idee", "Idee eins\nzwei\n"), "eingefügte Zeilen beenden nicht")
        XCTAssertNil(MindMapItemEditor.textAfterReturn("Idee", "Ideen"))
    }

    /// Wer beim Schreiben in einem Knoten die Mindmap verschiebt, behält den Text: Schreiben und Verschieben sind je ein Schritt.
    @MainActor
    func testMovingTheMapWhileTypingKeepsTheText() {
        let (session, item) = session(sample())
        let a = id(root(session, item), "A")
        MindMapFocus.shared.node = a
        session.beginEditing(item)
        session.setMindMapText(item, node: a, "X")
        session.previewMove(by: CGSize(width: 40, height: 30))
        XCTAssertNil(session.editingID, "Verschieben beendet das Schreiben")
        session.commit()
        session.endEditing()
        XCTAssertEqual(root(session, item).node(a)?.text, "X", "der getippte Text bleibt")
        XCTAssertEqual(session.history.past.count, 2, "Schreiben und Verschieben, je ein Schritt")
        session.undo()
        XCTAssertEqual(root(session, item).node(a)?.text, "X", "Rückgängig nimmt erst das Verschieben zurück")
    }

    /// Ein Knoten, der beim Schreiben gezogen und umgehängt wird: Das Schreiben endet zuerst, der Text bleibt, das Feld springt nicht weiter.
    @MainActor
    func testDraggingANodeWhileTypingKeepsTheTextAndEndsTheTyping() {
        let (session, item) = session(sample())
        let a1 = id(root(session, item), "A1"), b = id(root(session, item), "B")
        MindMapFocus.shared.node = a1
        session.beginEditing(item)
        session.setMindMapText(item, node: a1, "A1x")
        // Wie die Ziehgeste: erst Schreiben beenden, beim Loslassen umhängen.
        session.endEditing()
        session.changeMindMap(item) { $0.move(a1, to: b) ? a1 : nil }
        XCTAssertNil(session.editingID)
        XCTAssertNil(MindMapFocus.shared.editing)
        XCTAssertEqual(MindMapFocus.shared.node, a1, "der gezogene Knoten bleibt gewählt")
        let moved = root(session, item)
        XCTAssertEqual(moved.node(a1)?.text, "A1x", "der getippte Text bleibt")
        XCTAssertEqual(moved.node(b)?.children.map(\.text), ["A1x"])
        XCTAssertEqual(session.history.past.count, 2, "Schreiben und Umhängen, je ein Schritt")
    }

    /// Ein Tipp auf einen Knoten einer gruppierten Mindmap wählt nur die Mindmap, nicht die Gruppe.
    @MainActor
    func testPickingANodeInAGroupedMapSelectsOnlyTheMap() {
        let map = MindMapPayload.item(sample())
        var other = map
        other.id = UUID()
        let session = BoardSession(board: Board(items: [map, other]))
        session.select([map.id, other.id])
        session.groupSelection()
        XCTAssertEqual(session.selection, [map.id, other.id])
        session.selectAlone(map.id)
        XCTAssertEqual(session.selection, [map.id])
        XCTAssertEqual(session.selectedMindMap?.item.id, map.id, "so findet die Leiste über der Tastatur ihre Mindmap")
    }

    /// Die Ansicht nimmt den Elternknoten und die Nachbarn nur mit, wenn alles samt Luft in den freien Bereich passt.
    @MainActor
    func testTheViewWidensToParentAndNeighboursOnlyWhereTheyFit() {
        let free = CGRect(x: 0, y: 52, width: 400, height: 500)
        let target = CGRect(x: 200, y: 300, width: 80, height: 30)
        let parent = CGRect(x: 60, y: 300, width: 80, height: 30)
        let above = CGRect(x: 200, y: 250, width: 80, height: 30), below = CGRect(x: 200, y: 350, width: 80, height: 30)
        let withParent = target.union(parent.insetBy(dx: -16, dy: -16))
        XCTAssertEqual(BoardSession.widened(target, parent: parent, neighbours: [], within: free), withParent)
        XCTAssertEqual(BoardSession.widened(target, parent: parent, neighbours: [above, below], within: free),
                       withParent.union(above.insetBy(dx: -16, dy: -16)).union(below.insetBy(dx: -16, dy: -16)), "mit Eltern und beiden Nachbarn")
        XCTAssertEqual(BoardSession.widened(target, parent: nil, neighbours: [above], within: free), target.union(above.insetBy(dx: -16, dy: -16)))
        let far = CGRect(x: 800, y: 300, width: 80, height: 30)
        XCTAssertEqual(BoardSession.widened(target, parent: far, neighbours: [], within: free), target, "ein zu weit entfernter Elternknoten bleibt draußen")
        let tall = CGRect(x: 200, y: 700, width: 80, height: 30)
        XCTAssertEqual(BoardSession.widened(target, parent: parent, neighbours: [above, tall], within: free), withParent, "Nachbarn nur alle oder keiner")
    }

    /// Löschen und Gliederung beenden das Schreiben zuerst. Sonst spränge das Schreibfeld in den Nachbarn und markierte dessen Text, oder
    /// es schriebe nach dem Blatt seinen alten Text über die Änderung.
    @MainActor
    func testDeletingOrOpeningTheOutlineEndsTheTyping() {
        let (session, item) = session(sample())
        MindMapFocus.shared.node = id(root(session, item), "A2")
        session.beginEditing(item)
        session.setMindMapText(item, node: MindMapFocus.shared.node!, "A2x")
        session.presentMindMapOutline(item)
        XCTAssertNil(session.editingID, "die Gliederung beendet das Schreiben")
        XCTAssertEqual(session.sheet?.id, "gliederung")
        session.dismissSheet()
        session.beginEditing(item)
        session.deleteMindMapNode()
        XCTAssertNil(session.editingID, "Löschen beendet das Schreiben")
        XCTAssertEqual(root(session, item).node(id(root(session, item), "A"))?.children.map(\.text), ["A1"])
        XCTAssertEqual(session.history.past.count, 2, "Schreiben und Löschen, je ein Schritt")
    }

    /// Eine Mindmap in einer Gruppe: Ein Doppeltipp schreibt in ihr, sie ist dabei allein gewählt, und die Leiste über der Tastatur wirkt.
    @MainActor
    func testAGroupedMindMapCanBeTypedIn() {
        var map = MindMapPayload.item(sample()), note = BoardItem(center: CGPoint(x: 900, y: 0), size: CGSize(width: 100, height: 100), content: .sticky(StickyPayload(text: "a")))
        let group = UUID()
        map.groupID = group
        note.groupID = group
        let session = BoardSession(board: Board(items: [map, note]))
        session.select([map.id])
        XCTAssertEqual(session.selection.count, 2, "ein Tipp wählt die Gruppe")
        guard let placed = session.board.item(map.id), case .mindMap(let payload) = placed.content else { return XCTFail("keine Mindmap") }
        let a = id(payload.root, "A")
        MindMapFocus.shared.node = a
        payload.doubleTapped(placed, session: session)
        XCTAssertEqual(session.selection, [map.id], "beim Schreiben ist die Mindmap allein gewählt")
        session.addMindMapChild()
        XCTAssertEqual(root(session, map.id).node(a)?.children.count, 3, "„Unterpunkt“ über der Tastatur wirkt")
        XCTAssertEqual(session.editingID, map.id, "und es geht gleich im neuen Knoten weiter")
    }

    /// Auf dem aufgeklappten Duo rückt die Ansicht in die Hälfte neben dem Falz, in der der Knoten liegt. Das Innendisplay zeigt der
    /// Simulator nicht, darum hier gerechnet.
    @MainActor
    func testTheViewStaysOnTheSideOfTheFoldWhereTheNodeIs() {
        let upright = CGRect(x: 330, y: 0, width: 9, height: 951), free = CGRect(x: 0, y: 52, width: 669, height: 600)
        XCTAssertEqual(BoardSession.half(of: free, beside: upright, near: CGRect(x: 400, y: 300, width: 80, height: 30)), CGRect(x: 339, y: 52, width: 330, height: 600))
        XCTAssertEqual(BoardSession.half(of: free, beside: upright, near: CGRect(x: 100, y: 300, width: 80, height: 30)), CGRect(x: 0, y: 52, width: 330, height: 600))
        // Quer, die Tastatur reicht bis in den Falz: Darunter bleibt nichts, der Knoten gehört nach oben und nicht in den Streifen im Falz.
        let lying = CGRect(x: 0, y: 330, width: 951, height: 9), aboveKeys = CGRect(x: 0, y: 52, width: 951, height: 283)
        XCTAssertEqual(BoardSession.half(of: aboveKeys, beside: lying, near: CGRect(x: 400, y: 334, width: 80, height: 30)), CGRect(x: 0, y: 52, width: 951, height: 278))
        XCTAssertEqual(BoardSession.half(of: free, beside: CGRect(x: 0, y: 700, width: 669, height: 9), near: .zero), free, "ein Falz außerhalb ändert nichts")
    }

    /// Duplizieren und Einfügen geben den Knoten der Kopie neue Ids: Schreiben in der einen Mindmap lässt die andere in Ruhe.
    @MainActor
    func testACopiedMindMapHasItsOwnNodes() {
        let (session, item) = session(sample())
        session.duplicateSelection()
        let copy = session.board.items.first { $0.id != item }!
        guard case .mindMap(let payload) = copy.content else { return XCTFail("keine Mindmap") }
        let original = root(session, item)
        XCTAssertEqual(payload.root.outline.map(\.text), original.outline.map(\.text))
        XCTAssertTrue(Set(payload.root.outline.map(\.id)).isDisjoint(with: original.outline.map(\.id)))
    }

    // MARK: Nichts liegt aufeinander

    /// Zufällige Bäume mit leeren, kurzen und umbrechenden Texten, Ästen auf beiden Seiten, mit und ohne feste Seite, und eingeklappten
    /// Ästen: Kein Knoten überdeckt einen anderen, Geschwister halten ihren Abstand, der Rahmen umfasst alles, die Mitte liegt bei (0,0).
    func testRandomTreesNeverOverlap() {
        var random = SplitMix(seed: 2026)
        for _ in 0..<60 {
            var root = MindMapNode(text: Self.texts.randomElement(using: &random)!)
            var ids = [root.id]
            for _ in 0..<Int.random(in: 1...45, using: &random) {
                ids.append(root.addChild(to: ids.randomElement(using: &random)!, text: Self.texts.randomElement(using: &random)!)!)
            }
            for index in root.children.indices where Bool.random(using: &random) { root.children[index].side = nil }
            for id in ids.shuffled(using: &random).prefix(3) { root.toggleFold(id) }
            assertTidy(root)
        }
    }

    /// Tippen in einen Knoten, Zeichen für Zeichen bis über drei Zeilen: Der Knoten wird nie schmaler oder niedriger, seine Geschwister
    /// rücken nur weiter weg, die Mitte bleibt, und nach keinem Zeichen liegt etwas aufeinander.
    func testTypingOnlyEverPushesNeighboursAway() {
        for name in ["A1", "A", "B", "Thema"] {
            var root = sample()
            let edited = id(root, name)
            root.update(edited) { $0.text = "" }
            var before = MindMapLayout.layout(root)
            let center = before.nodes[0].frame
            for count in 1...Self.sentence.count {
                root.update(edited) { $0.text = String(Self.sentence.prefix(count)) }
                let after = MindMapLayout.layout(root)
                let old = before.node(edited)!.frame, new = after.node(edited)!.frame
                XCTAssertGreaterThanOrEqual(new.width, old.width - 0.001, "\(name) nach \(count) Zeichen schmaler")
                XCTAssertGreaterThanOrEqual(new.height, old.height - 0.001, "\(name) nach \(count) Zeichen niedriger")
                if name != "Thema" { XCTAssertEqual(after.nodes[0].frame, center, "die Mitte bleibt") }
                for sibling in siblings(of: edited, in: root) {
                    XCTAssertGreaterThanOrEqual(gap(new, after.node(sibling)!.frame), gap(old, before.node(sibling)!.frame) - 0.001, "\(name) rückt an einen Nachbarn heran")
                }
                assertTidy(root)
                before = after
            }
            XCTAssertGreaterThan(before.node(edited)!.frame.height, 3 * MindMapLayout.fontSize(1), "der Satz bricht um")
        }
        let empty = MindMapLayout.size(MindMapNode(text: ""), depth: 1), first = MindMapLayout.size(MindMapNode(text: "T"), depth: 1)
        XCTAssertEqual(empty, first, "der erste Buchstabe lässt den leeren Knoten nicht springen")
    }

    @MainActor
    func testTypingKeepsTheCenterOnTheBoardAndTheFrameFollows() {
        let (session, item) = session(sample())
        session.edit(item) { $0.center = CGPoint(x: 300, y: -120) }
        let start = centerOnBoard(session.board.item(item)!), a2a = id(root(session, item), "A2a")
        session.beginEditing(item)
        for count in 1...Self.sentence.count {
            session.setMindMapText(item, node: a2a, String(Self.sentence.prefix(count)))
            let now = session.board.item(item)!
            XCTAssertEqual(centerOnBoard(now).x, start.x, accuracy: 0.01)
            XCTAssertEqual(centerOnBoard(now).y, start.y, accuracy: 0.01)
            XCTAssertEqual(now.size, MindMapLayout.layout(root(session, item)).bounds.size, "Größe und Auswahlrahmen folgen dem Layout")
        }
        session.endEditing()
        XCTAssertEqual(session.history.past.count, 2, "Verschieben und Schreiben, je ein Schritt")
    }

    @MainActor
    func testBranchesKeepTheirSideWhileAnotherOneGrows() {
        // Wie eine eingefügte Liste oder eine Beispieltafel: ohne feste Seiten.
        let start = MindMapNode.parse("Thema\n  A\n  B\n  C\n  D\n  E")[0]
        let (session, item) = session(start)
        let sides = MindMapLayout.sides(of: start)
        XCTAssertEqual(Set(sides.values), [.left, .right])
        session.setMindMapText(item, node: id(start, "A"), Self.sentence + " " + Self.sentence)
        session.commit()
        let now = root(session, item)
        XCTAssertEqual(MindMapLayout.sides(of: now), sides, "kein Ast wechselt die Seite, weil einer wächst")
        XCTAssertTrue(now.children.allSatisfy { $0.side != nil }, "die Seiten stehen jetzt fest")
    }

    func testInsertingOrRemovingABranchKeepsTheOtherColours() {
        // Ohne eigene Farben wie in älteren Mindmaps und eingefügten Listen.
        var root = MindMapNode.parse("Thema\n  A\n  B\n  C")[0]
        let branches = root.children.map(\.id), colours = branches.map { root.branchColor(of: $0) }
        let new = root.addSibling(of: branches[0])!
        XCTAssertEqual(branches.map { root.branchColor(of: $0) }, colours, "ein Gleichrangiger hinter A färbt B und C nicht um")
        XCTAssertFalse(colours.contains(root.branchColor(of: new)), "der neue Ast bekommt eine eigene Farbe")
        root.remove(branches[0])
        XCTAssertEqual(branches.dropFirst().map { root.branchColor(of: $0) }, Array(colours.dropFirst()), "Löschen färbt die folgenden nicht um")
        XCTAssertTrue(root.move(branches[2], to: branches[1]))
        XCTAssertEqual(root.branchColor(of: branches[2]), root.branchColor(of: branches[1]), "unter einem anderen Ast nimmt er dessen Farbe an")
        let extra = root.addChild(to: root.id)!
        XCTAssertEqual(Set(root.children.map { root.branchColor(of: $0.id) }).count, root.children.count, "jeder Hauptast in einer eigenen Farbe")
        XCTAssertNotNil(root.node(extra)?.color)
    }

    @MainActor
    func testANewMindMapDoesNotLandOnAnother() {
        let session = BoardSession()
        session.addMindMap()
        session.endEditing()
        for _ in 0..<5 { session.addMindMapChild(); session.endEditing() }
        session.addMindMap()
        session.endEditing()
        let boxes = session.board.items.map { BoardGeometry.bounds($0.box) }
        XCTAssertEqual(boxes.count, 2)
        XCTAssertFalse(boxes[0].intersects(boxes[1]), "die zweite Mindmap liegt neben der ersten, nicht darauf")
    }

    /// So hat die App vor diesem Layout gespeichert: Seiten an den Hauptästen, keine Farben, die Größe aus den engeren Abständen.
    @MainActor
    func testAMindMapSavedEarlierStillOpensAndKeepsItsPlace() throws {
        let json = """
        {"items":[{"id":"6A1F5E54-3C0E-4C4B-9C59-2D1A4C3E0001","center":[120,40],"size":[371.5,173],"rotation":0,"locked":false,"opacity":1,"style":{"lineWidth":2},
        "content":{"mindMap":{"_0":{"root":{"id":"6A1F5E54-3C0E-4C4B-9C59-2D1A4C3E0002","text":"Thema","folded":false,"children":[
        {"id":"6A1F5E54-3C0E-4C4B-9C59-2D1A4C3E0003","text":"Test2","folded":false,"side":"right","children":[
        {"id":"6A1F5E54-3C0E-4C4B-9C59-2D1A4C3E0004","text":"Test3","folded":false,"children":[]}]},
        {"id":"6A1F5E54-3C0E-4C4B-9C59-2D1A4C3E0005","text":"Test4","folded":false,"side":"right","children":[]}]}}}}}],
        "scenes":[],"settings":{"showsGrid":false,"snapsToGrid":false,"showsGuides":true,"darkSurface":false,"styleDefaults":{}}}
        """
        let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
        guard case .mindMap(let payload) = board.items[0].content else { return XCTFail("keine Mindmap") }
        XCTAssertEqual(payload.root.outline.map(\.text), ["Thema", "Test2", "Test3", "Test4"])
        let session = BoardSession(board: board)
        let opened = session.board.item(board.items[0].id)!
        XCTAssertEqual(opened.size, MindMapLayout.layout(payload.root).bounds.size, "die Größe kommt aus dem neuen Layout, nichts ist gestaucht")
        XCTAssertEqual(centerOnBoard(opened).x, centerOnBoard(board.items[0]).x, accuracy: 0.01, "die Mitte bleibt, wo sie gezeichnet war")
        XCTAssertEqual(centerOnBoard(opened).y, centerOnBoard(board.items[0]).y, accuracy: 0.01)
        XCTAssertEqual(try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(session.board)), session.board, "und lässt sich wieder sichern")
        XCTAssertEqual(MindMapLayout.layout(payload.root).node(payload.root.children[1].id)?.color, MindMapPalette.color(1), "ohne Farbe zählt die Stelle")
    }

    // MARK: Hilfen

    private static let texts = ["", "A", "Punkt", "Kurz und gut", "Wort\nmit Umbruch",
                                "Ein Punkt mit so viel Text, dass er sicher in mehrere Zeilen umbricht und dann noch weiter geht"]
    private static let sentence = "Netzanschluss beim Verteilnetzbetreiber anfragen und die Fristen im Blick behalten"

    /// Wo die Mitte der Mindmap auf der Tafel liegt.
    private func centerOnBoard(_ item: BoardItem) -> CGPoint {
        guard case .mindMap(let payload) = item.content else { return .zero }
        let layout = MindMapLayout.layout(payload.root), frame = MindMapPayload.localFrame(layout.nodes[0].frame, layout: layout, size: item.size)
        return CGPoint(x: item.center.x + frame.midX, y: item.center.y + frame.midY)
    }

    /// Die anderen Kinder desselben Elternknotens, an der Mitte nur die auf derselben Seite.
    private func siblings(of id: UUID, in root: MindMapNode) -> [UUID] {
        guard let path = root.path(of: id), !path.isEmpty else { return [] }
        let side = MindMapLayout.sides(of: root)[id]
        return root[at: Array(path.dropLast())].children.filter { $0.id != id && (path.count > 1 || MindMapLayout.sides(of: root)[$0.id] == side) }.map(\.id)
    }

    /// Senkrechter Abstand zweier Rahmen übereinander.
    private func gap(_ a: CGRect, _ b: CGRect) -> CGFloat { max(b.minY - a.maxY, a.minY - b.maxY) }

    private func assertTidy(_ root: MindMapNode, file: StaticString = #filePath, line: UInt = #line) {
        let layout = MindMapLayout.layout(root)
        XCTAssertEqual(layout.nodes[0].frame.midX, 0, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(layout.nodes[0].frame.midY, 0, accuracy: 0.001, file: file, line: line)
        for (index, a) in layout.nodes.enumerated() {
            XCTAssertTrue(layout.bounds.insetBy(dx: MindMapLayout.margin - 0.001, dy: MindMapLayout.margin - 0.001).contains(a.frame), "\(a.text) liegt nicht im Rahmen", file: file, line: line)
            // Samt Zähler eingeklappter Äste: Auch er liegt auf keinem anderen Knoten.
            for b in layout.nodes[(index + 1)...] where a.extent.intersects(b.extent) {
                XCTFail("„\(a.text)“ überdeckt „\(b.text)“", file: file, line: line)
            }
        }
        for node in layout.nodes {
            let ids = siblings(of: node.id, in: root).compactMap { layout.node($0) }
            for other in ids {
                XCTAssertGreaterThanOrEqual(gap(node.frame, other.frame), MindMapLayout.gap(node.depth) - 0.001, "„\(node.text)“ zu nah an „\(other.text)“", file: file, line: line)
            }
        }
        // Ab Ebene 2 kommt die Verbindung so breit wie der Unterstrich auf dessen Mittellinie an, und die zu den Unterpunkten geht dort ab.
        for node in layout.nodes where node.depth >= 2 {
            let centre = node.frame.maxY - MindMapLayout.lineWidth(node.depth) / 2
            let incoming = layout.links.first { $0.id == node.id }
            XCTAssertEqual(incoming?.to.y ?? .nan, centre, accuracy: 0.001, "„\(node.text)“: Ast und Unterstrich versetzt", file: file, line: line)
            XCTAssertEqual(incoming?.width, MindMapLayout.lineWidth(node.depth), "„\(node.text)“: Ast und Unterstrich verschieden breit", file: file, line: line)
            for child in root.node(node.id)?.visibleChildren ?? [] {
                let outgoing = layout.links.first { $0.id == child.id }
                XCTAssertEqual(outgoing?.from.y ?? .nan, centre, accuracy: 0.001, "„\(child.text)“ geht neben dem Unterstrich ab", file: file, line: line)
                XCTAssertEqual(outgoing?.fromWidth, MindMapLayout.lineWidth(node.depth), "„\(child.text)“ beginnt nicht so breit wie der Unterstrich", file: file, line: line)
            }
        }
    }
}

/// Zufall mit festem Startwert, damit ein Fehlschlag sich wiederholen lässt.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
