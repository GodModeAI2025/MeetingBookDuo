import SwiftUI
import XCTest
@testable import MeetingBook

/// Paket T: Tabellen. Die reine Geometrie und die Operationen in `TableGeometry`, der Markdown ans Modell,
/// das Angleichen der Maße (Rahmen, Zellgrenze, Autogrow) und die Serialisierung alter Daten.
final class TableItemTests: XCTestCase {
    private func table(_ rows: [[String]], size: CGSize = CGSize(width: 300, height: 150), rotation: Double = 0, center: CGPoint = .zero) -> BoardItem {
        BoardItem(center: center, size: size, rotation: rotation, content: .table(TablePayload(rows: rows)))
    }

    private func grid(_ r: Int, _ c: Int) -> [[String]] {
        (0..<r).map { row in (0..<c).map { "z\(row)s\($0)" } }
    }

    private func topLeft(_ item: BoardItem) -> CGPoint {
        item.box.world(CGPoint(x: -item.size.width / 2, y: -item.size.height / 2))
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 0.01, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, message, line: line)
    }

    private func table(from item: BoardItem, line: UInt = #line) -> TablePayload {
        guard case .table(let p) = item.content else { XCTFail("keine Tabelle", line: line); return TablePayload() }
        return p
    }

    // MARK: Füllung und Format je Zelle, Zeile, Spalte

    func testFillsFollowInsertAndRemoveAtAPosition() {
        var item = table(grid(3, 3))
        TableGeometry.format(&item, scope: .cell(1, 1), fill: .some(.ink))
        TableGeometry.insertColumn(&item, at: 1)
        TableGeometry.insertRow(&item, at: 0)
        var p = table(from: item)
        XCTAssertEqual(p.columns, 4)
        XCTAssertEqual(p.rows[2], ["z1s0", "", "z1s1", "z1s2"], "Inhalt rückt mit")
        XCTAssertEqual(TableGeometry.cellFill(p, 2, 2), .ink, "die Füllung wandert mit ihrer Zelle")
        XCTAssertNil(TableGeometry.cellFill(p, 2, 1))
        XCTAssertEqual(p.columnWidths?.count, 4)
        XCTAssertEqual(p.columnWidths?[1] ?? 0, Double(TableGeometry.newColumnWidth), accuracy: 0.01, "die neue Spalte hat die Standardbreite")
        TableGeometry.removeRow(&item, at: 0)
        TableGeometry.removeColumn(&item, at: 1)
        p = table(from: item)
        XCTAssertEqual(p.rows, grid(3, 3), "zurück wie vorher")
        XCTAssertEqual(TableGeometry.cellFill(p, 1, 1), .ink)
        XCTAssertEqual(p.cellFills?.count, 3)
        XCTAssertTrue(p.cellFills?.allSatisfy { $0.count == 3 } == true)
    }

    func testCellBeatsRowBeatsColumnBeatsTable() {
        var item = table(grid(3, 3))
        let red = BoardPalette.swatches[2].color, green = BoardPalette.swatches[5].color, blue = BoardPalette.swatches[7].color
        TableGeometry.format(&item, scope: .table, text: { $0.size = 12 })
        TableGeometry.format(&item, scope: .row(0), text: { $0.bold = true }, fill: .some(red))
        TableGeometry.format(&item, scope: .column(2), text: { $0.align = .trailing }, fill: .some(green))
        TableGeometry.format(&item, scope: .cell(1, 0), fill: .some(blue))
        var p = table(from: item)
        XCTAssertEqual((0..<3).map { TableGeometry.cellFill(p, 0, $0) }, [red, red, red], "die Zeile geht vor der Spalte, auch wenn die Spalte später kam")
        XCTAssertEqual((0..<3).map { TableGeometry.cellFill(p, 1, $0) }, [blue, nil, green], "die Zelle geht vor allem")
        XCTAssertTrue(TableGeometry.cellStyle(p, 0, 2).bold, "die Schrift der Zeile, nicht die der Spalte")
        XCTAssertEqual(TableGeometry.cellStyle(p, 0, 2).align, .center)
        XCTAssertEqual(TableGeometry.cellStyle(p, 1, 2).align, .trailing, "darunter gilt die Spalte")
        XCTAssertEqual(TableGeometry.cellStyle(p, 1, 1).size, 12, "sonst der Tabellenstil")
        XCTAssertNil(p.cellStyles, "Zeile und Spalte schreiben nicht in die Zellen")

        // Eine Zeile mit eigener Zelle: Die Zeile ändert sich, die Zelle behält ihren Wert.
        TableGeometry.format(&item, scope: .cell(0, 0), text: { $0.align = .leading })
        TableGeometry.format(&item, scope: .row(0), text: { $0.size = 20 })
        p = table(from: item)
        XCTAssertEqual(TableGeometry.cellStyle(p, 0, 1).size, 20)
        XCTAssertEqual(TableGeometry.cellStyle(p, 0, 0).align, .leading)

        // „Keine“ an der Zeile nimmt auch die Füllungen der Zellen darin weg, an der Tabelle alles.
        TableGeometry.format(&item, scope: .cell(0, 1), fill: .some(blue))
        TableGeometry.format(&item, scope: .row(0), fill: .some(nil))
        p = table(from: item)
        XCTAssertEqual((0..<3).map { TableGeometry.cellFill(p, 0, $0) }, [nil, nil, green], "darunter kommt die Spalte durch")
        TableGeometry.format(&item, scope: .table, fill: .some(nil))
        p = table(from: item)
        XCTAssertNil(p.cellFills)
        XCTAssertNil(p.rowFills)
        XCTAssertNil(p.columnFills)
    }

    func testRowAndColumnFormatsMoveWithInsertAndRemove() {
        var item = table(grid(3, 3))
        TableGeometry.format(&item, scope: .row(1), fill: .some(.ink))
        TableGeometry.format(&item, scope: .column(1), text: { $0.bold = true })
        TableGeometry.insertRow(&item, at: 0)
        TableGeometry.insertColumn(&item, at: 0)
        var p = table(from: item)
        XCTAssertEqual(p.rowFills?.count, 4)
        XCTAssertEqual(TableGeometry.cellFill(p, 2, 0), .ink, "die Zeile rückt mit nach unten")
        XCTAssertNil(TableGeometry.cellFill(p, 1, 0))
        XCTAssertTrue(TableGeometry.cellStyle(p, 0, 2).bold, "die Spalte rückt mit nach rechts")
        XCTAssertFalse(TableGeometry.cellStyle(p, 0, 1).bold)
        TableGeometry.removeRow(&item, at: 2)
        TableGeometry.removeColumn(&item, at: 2)
        p = table(from: item)
        XCTAssertEqual(p.rows.count, 3)
        XCTAssertFalse((0..<3).contains { TableGeometry.cellFill(p, $0, 0) == .ink })
        XCTAssertFalse((0..<3).contains { TableGeometry.cellStyle(p, 0, $0).bold })
    }

    func testOldTableWithoutFillsDecodesAndFillsRoundTrip() throws {
        let old = try JSONDecoder().decode(TablePayload.self, from: Data(#"{"rows":[["a","b"]],"cellStyles":[[null,null]]}"#.utf8))
        XCTAssertNil(old.cellFills)
        XCTAssertNil(old.rowStyles)
        XCTAssertNil(old.columnFills)
        var item = table([["a", "b"]])
        TableGeometry.format(&item, scope: .cell(0, 1), fill: .some(.paleBlue))
        TableGeometry.format(&item, scope: .row(0), text: { $0.bold = true }, fill: .some(.ink))
        TableGeometry.format(&item, scope: .column(0), text: { $0.align = .leading }, fill: .some(.ink))
        let back = try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back, item)
    }

    // MARK: Struktur

    func testInsertRowInTheMiddleKeepsRowsAndSizesInStep() {
        var item = table(grid(3, 3))
        TableGeometry.insertRow(&item, at: 1)
        let p = table(from: item)
        XCTAssertEqual(p.rows.count, 4)
        XCTAssertEqual(p.columns, 3, "die Spaltenzahl bleibt")
        XCTAssertTrue(p.rows.allSatisfy { $0.count == 3 }, "jede Zeile gleich lang")
        XCTAssertEqual(p.rows[1], ["", "", ""], "die neue Zeile ist leer")
        XCTAssertEqual(p.rows[2], ["z1s0", "z1s1", "z1s2"], "die alte Zeile 1 rückt nach unten")
        XCTAssertEqual(p.rowHeights?.count, 4, "die Höhen wachsen mit")
        XCTAssertEqual(item.size.height, CGFloat(p.rowHeights!.reduce(0, +)), accuracy: 0.01, "die Größe folgt den Höhen")
    }

    func testInsertColumnAtTheEndAndSizesStayConsistent() {
        var item = table(grid(2, 2))
        TableGeometry.insertColumn(&item, at: 2)
        let p = table(from: item)
        XCTAssertEqual(p.columns, 3)
        XCTAssertTrue(p.rows.allSatisfy { $0.count == 3 })
        XCTAssertEqual(p.columnWidths?.count, 3)
        XCTAssertEqual(item.size.width, CGFloat(p.columnWidths!.reduce(0, +)), accuracy: 0.01)
    }

    func testDeleteKeepsAtLeastOneRowAndColumn() {
        var item = table([["x"]])
        TableGeometry.removeRow(&item, at: 0)
        TableGeometry.removeColumn(&item, at: 0)
        let p = table(from: item)
        XCTAssertEqual(p.rows.count, 1, "die letzte Zeile bleibt")
        XCTAssertEqual(p.columns, 1, "die letzte Spalte bleibt")
    }

    func testRemoveColumnDropsTheRightCellInEveryRow() {
        var item = table(grid(2, 3))
        TableGeometry.removeColumn(&item, at: 1)
        let p = table(from: item)
        XCTAssertEqual(p.rows[0], ["z0s0", "z0s2"])
        XCTAssertEqual(p.rows[1], ["z1s0", "z1s2"])
    }

    func testSetCountGrowsAndShrinksToTarget() {
        var item = table(grid(3, 3))
        TableGeometry.setColumnCount(&item, 5)
        TableGeometry.setRowCount(&item, 2)
        let p = table(from: item)
        XCTAssertEqual(p.columns, 5)
        XCTAssertEqual(p.rows.count, 2)
        XCTAssertTrue(p.rows.allSatisfy { $0.count == 5 }, "rechteckig geblieben")
        TableGeometry.setColumnCount(&item, 1)
        XCTAssertEqual(table(from: item).columns, 1)
    }

    func testCellStylesFollowAnInsertedRow() {
        var item = table(grid(3, 3))
        let marked = BoardTextStyle(size: 42, bold: true)
        TableGeometry.applyStyle(&item, marked, scope: .cell(1, 1))
        TableGeometry.insertRow(&item, at: 1)
        let p = table(from: item)
        XCTAssertEqual(TableGeometry.cellStyle(p, 2, 1), marked, "der eigene Stil wandert mit der Zeile nach unten")
        XCTAssertEqual(TableGeometry.cellStyle(p, 1, 1), p.textStyle ?? BoardTextStyle(), "die neue Zeile folgt dem Tabellenstil")
        XCTAssertEqual(p.cellStyles?.count, 4, "das Stilraster bleibt parallel zu den Zeilen")
    }

    // MARK: Stil je Bereich

    func testApplyStyleReachesCellRowColumnAndTable() {
        let marked = BoardTextStyle(size: 30, bold: true)
        var item = table(grid(3, 3))
        TableGeometry.applyStyle(&item, marked, scope: .row(0))
        var p = table(from: item)
        XCTAssertTrue((0..<3).allSatisfy { TableGeometry.cellStyle(p, 0, $0) == marked }, "die ganze Zeile trägt den Stil")
        XCTAssertNotEqual(TableGeometry.cellStyle(p, 1, 0), marked, "andere Zeilen nicht")

        item = table(grid(3, 3))
        TableGeometry.applyStyle(&item, marked, scope: .column(2))
        p = table(from: item)
        XCTAssertTrue((0..<3).allSatisfy { TableGeometry.cellStyle(p, $0, 2) == marked }, "die ganze Spalte trägt den Stil")

        item = table(grid(2, 2))
        TableGeometry.applyStyle(&item, marked, scope: .table)
        p = table(from: item)
        XCTAssertEqual(p.textStyle, marked, "der Tabellenstil sitzt in textStyle, nicht je Zelle")
        XCTAssertNil(p.cellStyles)
    }

    // MARK: Maße, Zellgrenze, Autogrow

    func testBorderDragWidensOneColumnAndKeepsTheTopLeftInPlace() {
        var item = table(grid(3, 3), size: CGSize(width: 300, height: 150))
        let corner = topLeft(item)
        TableGeometry.resizeColumn(&item, border: 0, toLocalX: 0) // Grenze 0 in die Mitte: Spalte 0 = 150 pt
        let p = table(from: item)
        XCTAssertEqual(p.columnWidths![0], 150, accuracy: 0.5, "die erste Spalte wird breiter")
        XCTAssertEqual(item.size.width, CGFloat(p.columnWidths!.reduce(0, +)), accuracy: 0.01, "die Größe folgt den Spalten")
        assertEqual(topLeft(item), corner, "die linke obere Ecke bleibt stehen")
    }

    func testBorderDragClampsToTheMinimumWidth() {
        var item = table(grid(2, 2), size: CGSize(width: 300, height: 100))
        TableGeometry.resizeColumn(&item, border: 0, toLocalX: -200) // weit nach links
        XCTAssertEqual(table(from: item).columnWidths![0], Double(TableGeometry.minColumnWidth), accuracy: 0.01)
    }

    func testSizeInvariantSurvivesFrameResizeThenBorderDragThenAutogrowWhileRotated() {
        var item = table(grid(3, 3), size: CGSize(width: 300, height: 150), rotation: .pi / 6, center: CGPoint(x: 40, y: -30))
        // Rahmen-Griff des Kerns: die Größe springt, die gespeicherten Maße noch nicht.
        TableGeometry.resize(&item, to: CGSize(width: 420, height: 210))
        let corner = topLeft(item)
        TableGeometry.resizeColumn(&item, border: 1, toLocalX: 40)
        TableGeometry.autogrow(&item, row: 0)
        let p = table(from: item)
        XCTAssertEqual(item.size.width, CGFloat(p.columnWidths!.reduce(0, +)), accuracy: 0.05, "Breite gleich Summe der Spalten")
        XCTAssertEqual(item.size.height, CGFloat(p.rowHeights!.reduce(0, +)), accuracy: 0.05, "Höhe gleich Summe der Zeilen")
        assertEqual(topLeft(item), corner, accuracy: 0.05, "die linke obere Ecke bleibt auch gedreht stehen")
    }

    func testAutogrowRaisesTheRowForLongTextAndNeverShrinksOnItsOwn() {
        var item = table([["Dies ist ein langer Text, der in einer schmalen Spalte über mehrere Zeilen umbricht und mehr Höhe braucht.", "", ""]], size: CGSize(width: 240, height: 44))
        let before = item.size.height
        TableGeometry.autogrow(&item, row: 0)
        XCTAssertGreaterThan(item.size.height, before, "die Zeile wächst mit dem Inhalt")
        let grown = item.size.height
        // Leeren, erneut Autogrow: die Höhe bleibt (shortcut: kein Rückgrow).
        if case .table(var p) = item.content { p.rows[0][0] = ""; item.content = .table(p) }
        TableGeometry.autogrow(&item, row: 0)
        XCTAssertEqual(item.size.height, grown, accuracy: 0.01, "ohne Zellgrenze zieht sie sich nicht von selbst zusammen")
    }

    // MARK: Auswahlgeometrie

    func testCellAtPointFindsRowAndColumnAndRejectsOutside() {
        let item = table(grid(3, 3), size: CGSize(width: 300, height: 150)) // 100 x 50 je Zelle
        XCTAssertEqual(cellTuple(TableGeometry.cell(at: CGPoint(x: -100, y: -50), in: item)), [0, 0], "oben links")
        XCTAssertEqual(cellTuple(TableGeometry.cell(at: CGPoint(x: 10, y: 10), in: item)), [1, 1], "die Mitte")
        XCTAssertEqual(cellTuple(TableGeometry.cell(at: CGPoint(x: 140, y: 70), in: item)), [2, 2], "unten rechts")
        XCTAssertNil(TableGeometry.cell(at: CGPoint(x: 200, y: 0), in: item), "außerhalb trifft nichts")
    }

    func testCellBoundaryBelongsToTheRightCell() {
        let item = table(grid(2, 2), size: CGSize(width: 200, height: 100)) // Grenze bei lokal x=0
        XCTAssertEqual(cellTuple(TableGeometry.cell(at: CGPoint(x: 0, y: 0), in: item)), [1, 1], "die Grenze gehört zur folgenden Zelle")
    }

    private func cellTuple(_ cell: (row: Int, column: Int)?) -> [Int]? { cell.map { [$0.row, $0.column] } }

    // MARK: Markdown ans Modell

    func testMarkdownEscapesPipesAndNewlinesAndKeepsAHeader() {
        let item = table([["a|b", "c"], ["d", "e\nf"]])
        let md = table(from: item).summary(in: Board())
        XCTAssertEqual(md, "| a\\|b | c |\n| --- | --- |\n| d | e<br>f |")
        XCTAssertTrue(md?.contains("\n") == true, "mehrzeilig, damit BoardOutput daraus einen eigenen Block macht")
    }

    func testEmptyTableKeepsItsName() {
        XCTAssertEqual(table(from: table(grid(2, 2).map { $0.map { _ in "" } })).summary(in: Board()), "Tabelle")
    }

    @MainActor
    func testMarkdownReachesTheModelTextAsABlock() {
        let item = table([["Name", "Wert"], ["A", "1"]])
        let text = BoardOutput.text(Board(items: [item]))
        XCTAssertTrue(text.contains("| Name | Wert |"), "die Tabelle steht als Markdown im Text ans Modell")
        XCTAssertTrue(text.contains("| --- | --- |"))
    }

    // MARK: Serialisierung alter Daten

    func testOldTablePayloadWithOnlyRowsDecodes() throws {
        let p = try JSONDecoder().decode(TablePayload.self, from: Data("{\"rows\":[[\"a\",\"b\"]]}".utf8))
        XCTAssertEqual(p.rows, [["a", "b"]])
        XCTAssertNil(p.columnWidths)
        XCTAssertNil(p.rowHeights)
        XCTAssertNil(p.style)
        XCTAssertNil(p.cellStyles)
    }

    func testAnOldBoardWithATableStaysReadable() throws {
        let id = UUID().uuidString
        let json = """
        {"items":[{"id":"\(id)","center":[0,0],"size":[300,150],"rotation":0,"locked":false,"opacity":1,
         "style":{"lineWidth":2},"content":{"table":{"_0":{"rows":[["x","y"],["1","2"]]}}}}],
         "scenes":[],"settings":{"showsGrid":false,"snapsToGrid":false,"showsGuides":true,"darkSurface":false,"styleDefaults":{}}}
        """
        let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
        guard case .table(let p) = board.items[0].content else { return XCTFail("keine Tabelle") }
        XCTAssertEqual(p.rows, [["x", "y"], ["1", "2"]])
        XCTAssertNil(p.style, "der Tabellenstil fehlt in alten Daten und wird zum Standard gelesen")
    }

    func testTablePayloadRoundTrips() throws {
        var payload = TablePayload(rows: [["a", "b"]], columnWidths: [120, 80], rowHeights: [50], style: TableStyle(headerRow: false, banding: true, tint: .ink))
        payload.cellStyles = [[BoardTextStyle(bold: true), nil]]
        let data = try JSONEncoder().encode(payload)
        XCTAssertEqual(try JSONDecoder().decode(TablePayload.self, from: data), payload)
    }

    // MARK: Griffe und Eingabe über die Session

    func testTableExposesOneHandlePerInteriorBorder() {
        let item = table(grid(3, 4), size: CGSize(width: 400, height: 150))
        let handles = item.content.payload.handles(of: item, zoom: 1)
        XCTAssertEqual(handles.count, 3 + 2, "drei Spaltengrenzen und zwei Zeilengrenzen")
        XCTAssertFalse(item.content.payload.hidesFrameHandles, "der Rahmen skaliert die ganze Tabelle")
    }

    @MainActor
    func testTypingSeveralLettersIsOneUndoStep() {
        let item = table(grid(2, 2))
        let session = BoardSession(board: Board(items: [item]))
        session.beginEditing(item.id)
        for text in ["H", "He", "Hey"] {
            session.previewEdit(item.id) {
                guard case .table(var p) = $0.content else { return }
                p.rows[0][0] = text
                $0.content = .table(p)
                TableGeometry.autogrow(&$0, row: 0)
            }
        }
        session.endEditing()
        XCTAssertEqual(session.history.past.count, 1, "mehrere Buchstaben sind ein Schritt Rückgängig")
        guard case .table(let p) = session.board.item(item.id)?.content else { return XCTFail("keine Tabelle") }
        XCTAssertEqual(p.rows[0][0], "Hey", "der Text steht in der Zelle")
    }
}
