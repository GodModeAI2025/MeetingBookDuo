import UIKit
import XCTest
@testable import MeetingBook

/// Die Tafel auf dem Außendisplay: was „Hinzufügen“ trägt, ab wann Tabellen ihre Griffe zeigen und wie ihr Stil wandert.
@MainActor
final class BoardLeisteTests: XCTestCase {

    // MARK: Hinzufügen

    func testEveryKindStandsExactlyOnceInMenuOrder() {
        XCTAssertEqual(BoardInsert.sections.flatMap { $0 }, BoardInsert.allCases, "jede Art genau einmal, in der Reihenfolge des Menüs")
        XCTAssertEqual(BoardInsert.sections.map { $0.map(\.title) }, [
            ["Rechteck", "Oval", "Bibliothek"], ["Linie", "Pfeil", "Mindmap"], ["Text", "Notiz", "Tabelle"], ["Fotos", "Kamera", "Scannen"], ["Datei", "PDF importieren"],
        ])
    }

    func testTileRowsHoldAtMostThreeAndTitlesAreUnambiguous() {
        XCTAssertTrue(BoardInsert.rows.allSatisfy { (1...3).contains($0.count) }, "mehr als drei kleine Tasten bricht das System in eine eigene Zeile um")
        let titles = BoardInsert.allCases.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertFalse(titles.contains { ["Einfügen", "Einsetzen"].contains($0) }, "„Einsetzen“ in „Weitere“ holt aus der Zwischenablage, wie der Knopf des Systems")
        for kind in BoardInsert.allCases { XCTAssertNotNil(UIImage(systemName: kind.symbol), "\(kind.symbol) fehlt") }
    }

    func testOnlyTheSystemPickersAreMedia() {
        XCTAssertEqual(BoardInsert.allCases.filter { $0.media != nil }, [.photos, .camera, .scan, .file])
        XCTAssertEqual(BoardInsert.allCases.compactMap(\.media), [.photos, .camera, .scanner, .files])
    }

    @MainActor
    func testEachKindPutsItsObjectOnTheBoardOrOpensItsSheet() {
        let session = BoardSession()
        let names: [(BoardInsert, String)] = [(.rectangle, "Rechteck"), (.oval, "Oval"), (.line, "Linie"), (.arrow, "Linie"), (.text, "Text"), (.sticky, "Notiz"), (.table, "Tabelle"), (.mindmap, "Mindmap")]
        for (kind, name) in names {
            kind.add(to: session)
            XCTAssertEqual(session.selectedItems.map { $0.content.payload.name }, [name], "\(kind) legt sein Objekt hin und wählt es")
        }
        XCTAssertEqual(session.board.items.count, names.count)
        XCTAssertEqual(session.board.items[3].style.line?.arrows, .end, "Pfeil hat die Spitze am Ende")
        BoardInsert.library.add(to: session)
        XCTAssertEqual(session.sheet?.id, "formenbibliothek")
        BoardInsert.pdf.add(to: session)
        XCTAssertEqual(session.sheet?.id, "pdf")
    }

    @MainActor
    func testPDFNeedsAStoreForItsPages() {
        XCTAssertFalse(BoardInsert.pdf.isAvailable(in: BoardSession()), "ohne Speicher hätten die Seiten keinen Ort")
        let folder = FileManager.default.temporaryDirectory.appending(path: "leiste-tests-\(UUID())", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(BoardInsert.pdf.isAvailable(in: BoardSession(store: BoardStore(folder: folder))))
        XCTAssertTrue(BoardInsert.table.isAvailable(in: BoardSession()))
    }

    // MARK: Griffe je Art

    @MainActor
    private func selected(_ item: BoardItem, zoom: CGFloat) -> BoardSession {
        let session = BoardSession(board: Board(items: [item]))
        session.viewportChanged(zoom: zoom, offset: .zero, size: CGSize(width: 466, height: 678))
        session.select([item.id])
        return session
    }

    @MainActor
    func testATwoRowTableHasItsGripsAtFullSizeWhereAShapeWouldNot() {
        let payload = TablePayload(rows: [["a", "b"], ["c", "d"]], columnWidths: [120, 120], rowHeights: [44, 44])
        let table = BoardItem(center: .zero, size: CGSize(width: 240, height: 88), content: .table(payload))
        XCTAssertEqual(selected(table, zoom: 1).payloadHandles.map(\.label), ["Griff Spaltenbreite 1", "Griff Zeilenhöhe 1"], "88 pt hoch reicht bei 100 %")
        XCTAssertTrue(selected(table, zoom: 0.9).payloadHandles.isEmpty, "79 pt: Die Griffe verdeckten die Tabelle")
        let shape = BoardItem(center: .zero, size: CGSize(width: 240, height: 88), content: .shape(ShapePayload(kind: .rectangle)))
        XCTAssertTrue(selected(shape, zoom: 1).payloadHandles.isEmpty, "der Eckenradius bleibt bei 120 pt")
        XCTAssertEqual(selected(shape, zoom: 1.4).payloadHandles.map(\.label), ["Griff Eckenradius"])
    }

    @MainActor
    func testTheDefaultTableKeepsItsGripsWhenZoomedOut() {
        let table = BoardItem(center: .zero, size: CGSize(width: 320, height: 160), content: .table(TablePayload(style: TableStyle())))
        XCTAssertEqual(selected(table, zoom: 0.6).payloadHandles.count, 4, "zwei Spalten- und zwei Zeilengrenzen, mit 120 pt erst ab 75 %")
        XCTAssertTrue(selected(table, zoom: 0.5).payloadHandles.isEmpty)
    }

    /// Gegenstück zu `testHandleTargetsNeverOverlapAtTheSmallestSizeWithCorners`: Die Ziele eigener Griffe reichen über die Kante in die
    /// der Rahmengriffe, die darum obenauf liegen (`BoardHandleLayer`). Greifbar bleibt ein eigener Griff also nur, wenn sein Punkt neben
    /// jedem Rahmenziel liegt, in jedem Zoom ab der Schwelle, auch bei großen Objekten weit herausgezoomt.
    @MainActor
    func testPayloadDotsStayOutsideEveryFrameTarget() {
        func grid(_ rows: Int, _ columns: Int, _ size: CGSize) -> BoardItem {
            BoardItem(center: .zero, size: size, content: .table(TablePayload(rows: Array(repeating: Array(repeating: "", count: columns), count: rows))))
        }
        func square(_ side: CGFloat) -> BoardItem {
            BoardItem(center: .zero, size: CGSize(width: side, height: side), content: .shape(ShapePayload(kind: .rectangle)))
        }
        let cases: [(BoardItem, [CGFloat])] = [
            (grid(2, 2, CGSize(width: 240, height: 88)), [1, 2, 4]),
            (grid(3, 3, CGSize(width: 320, height: 160)), [0.55, 0.6, 1, 4]),
            (grid(3, 5, CGSize(width: 1000, height: 600)), [0.15, 0.3, 1]),
            (square(200), [0.6, 1, 4]),
            (square(600), [0.2, 0.5, 1]),
        ]
        for (item, zooms) in cases {
            for zoom in zooms {
                let session = selected(item, zoom: zoom)
                let dots = session.payloadHandles.map { BoardGeometry.view(item.box.world($0.local), zoom: zoom, offset: session.offset) }
                let place = "\(item.content.payload.name) \(Int(item.size.width)) × \(Int(item.size.height)) bei \(zoom)"
                XCTAssertFalse(dots.isEmpty, "\(place) zeigt seine Griffe")
                XCTAssertEqual(session.frameHandles.count, 9, "\(place): alle Rahmengriffe")
                for handle in session.frameHandles {
                    let target = BoardGeometry.handlePoints(handle, box: item.box, zoom: zoom, offset: session.offset).target
                    for dot in dots {
                        XCTAssertGreaterThan(max(abs(dot.x - target.x), abs(dot.y - target.y)), BoardGeometry.handleTarget / 2, "\(place): ein Punkt liegt unter \(handle.label)")
                    }
                }
            }
        }
    }

    /// Eine flache Linie ist 8 pt hoch und erreicht die Schwelle in keinem Zoom. Sie hängt trotzdem nicht daran: Ihre Enden sind keine eigenen
    /// Griffe der Payload, die zeichnet `LineSelectionLayer` für jede einzeln gewählte Linie. Lägen sie in `handles(of:zoom:)`, blendete die
    /// Schwelle sie aus, und dieser Test schlüge an.
    @MainActor
    func testALineIsNotHeldBackByTheThreshold() {
        let line = BoardItem(center: .zero, size: CGSize(width: 220, height: BoardGeometry.minimumSide),
                             style: BoardStyle(fill: nil, stroke: .ink, line: BoardLineStyle()), content: .line(LinePayload()))
        for zoom in [0.25, 1, 4] as [CGFloat] {
            let session = selected(line, zoom: zoom)
            XCTAssertEqual(session.selectedItems.map(\.id), [line.id])
            XCTAssertTrue(line.content.payload.handles(of: line, zoom: zoom).isEmpty, "Enden hinter der Schwelle wären bei \(zoom) nicht zu greifen")
            XCTAssertTrue(session.frameHandles.isEmpty, "keine Rahmengriffe, die den Enden im Weg stünden")
            XCTAssertEqual(LineSelectionLayer.grippedLine(session)?.id, line.id, "die Enden bekommen bei \(zoom) ihre Griffe")
        }
    }

    // MARK: Stil der Tabelle

    private let red = BoardColor(red: 0.85, green: 0.12, blue: 0.12)

    private func table(_ style: TableStyle = TableStyle(), text: BoardTextStyle? = nil) -> BoardItem {
        BoardItem(center: .zero, size: CGSize(width: 320, height: 160), style: BoardStyle(fill: nil, stroke: nil), content: .table(TablePayload(textStyle: text, style: style)))
    }

    private func tableStyle(_ item: BoardItem, line: UInt = #line) -> (TableStyle?, BoardTextStyle?) {
        guard case .table(let p) = item.content else { XCTFail("keine Tabelle", line: line); return (nil, nil) }
        return (p.style, p.textStyle)
    }

    func testATableStyleCarriesHeaderBandingTintAndFontToAnotherTable() {
        let source = table(TableStyle(headerRow: false, banding: false, tint: red), text: BoardTextStyle(size: 22))
        var target = table()
        BoardStyleTool.apply(BoardStyleTool.style(of: source), to: &target)
        let (style, text) = tableStyle(target)
        XCTAssertEqual(style, TableStyle(headerRow: false, banding: false, tint: red))
        XCTAssertEqual(text?.size, 22)
    }

    func testAShapeStyleTintsTheTableAndLeavesHeaderAndBanding() {
        let shape = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), style: BoardStyle(fill: red), content: .shape(ShapePayload()))
        var target = table(TableStyle(headerRow: false))
        BoardStyleTool.apply(BoardStyleTool.style(of: shape), to: &target)
        XCTAssertEqual(tableStyle(target).0, TableStyle(headerRow: false, banding: true, tint: red))
    }

    /// Eine Linie oder ein Bild hat weder Füllung noch Schrift, ihr Stil lässt die Tabelle, wie sie ist. Ein Text bringt seine Schrift mit,
    /// eine Tabelle in Standardschrift setzt sie zurück.
    func testOnlyAStyleWithAFontChangesTheFontOfATable() {
        let font = BoardTextStyle(size: 22, bold: true)
        let line = BoardItem(center: .zero, size: CGSize(width: 220, height: BoardGeometry.minimumSide),
                             style: BoardStyle(fill: nil, stroke: .ink, line: BoardLineStyle()), content: .line(LinePayload()))
        var target = table(TableStyle(tint: red), text: font)
        BoardStyleTool.apply(BoardStyleTool.style(of: line), to: &target)
        XCTAssertEqual(tableStyle(target).0, TableStyle(tint: red))
        XCTAssertEqual(tableStyle(target).1, font, "die Linie hat keine Schrift, die Tabelle behält ihre")
        let text = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload(text: "a", style: BoardTextStyle(size: 30))))
        BoardStyleTool.apply(BoardStyleTool.style(of: text), to: &target)
        XCTAssertEqual(tableStyle(target).1?.size, 30)
        // Text und Form in Standardschrift setzen die Schrift der Tabelle zurück, wie auf jeder anderen Art.
        var plain = table(text: font)
        let plainText = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload()))
        BoardStyleTool.apply(BoardStyleTool.style(of: plainText), to: &plain)
        XCTAssertEqual(tableStyle(plain).1, BoardTextStyle(), "Standardschrift eines Textes")
        plain = table(text: font)
        let plainShape = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .shape(ShapePayload(kind: .rectangle)))
        BoardStyleTool.apply(BoardStyleTool.style(of: plainShape), to: &plain)
        XCTAssertEqual(tableStyle(plain).1, BoardTextStyle(), "Standardschrift einer Form")
        BoardStyleTool.apply(BoardStyleTool.style(of: table()), to: &target)
        XCTAssertNil(tableStyle(target).1, "von Tabelle zu Tabelle wandert auch die Standardschrift")
    }

    func testATableStyleOnAShapeLooksLikeTheTable() {
        var shape = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .shape(ShapePayload()))
        BoardStyleTool.apply(BoardStyleTool.style(of: table(TableStyle(tint: red))), to: &shape)
        XCTAssertEqual(shape.style.fill, red, "der Farbton wird die Füllung")
        XCTAssertEqual(shape.style.stroke, .ink, "das Raster der Tabelle wird der Rahmen")
        XCTAssertNil(shape.style.table, "eine Form trägt keinen Tabellenstil")
    }

    /// „Als Standard sichern“ wie in `ShapeMenuEntries`, danach legt „Hinzufügen“ die nächste Tabelle in diesem Stil an.
    @MainActor
    func testASavedTableDefaultSeedsTheNextTable() throws {
        let session = BoardSession()
        let styled = table(TableStyle(headerRow: false, banding: false, tint: .ink), text: BoardTextStyle(size: 30))
        let key = BoardStyleTool.key(for: styled.content)
        XCTAssertEqual(key, "table")
        session.change { $0.settings.styleDefaults[key] = BoardStyleTool.style(of: styled) }
        session.addTable()
        let (style, text) = tableStyle(try XCTUnwrap(session.selectedItems.first))
        XCTAssertEqual(style, TableStyle(headerRow: false, banding: false, tint: .ink))
        XCTAssertEqual(text?.size, 30)
    }

    func testOldStylesWithoutTableStayReadable() throws {
        let style = try JSONDecoder().decode(BoardStyle.self, from: Data(#"{"lineWidth":3}"#.utf8))
        XCTAssertNil(style.table)
        XCTAssertEqual(style.lineWidth, 3)
    }
}
