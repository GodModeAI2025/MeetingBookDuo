import PencilKit
import UIKit
import XCTest
@testable import MeetingBook

/// Das Kontextmenü am Objekt: Einträge je Art, Wirkung auf Einzel- und Mehrfachauswahl, Rückgängig, kein Menü für Gesperrtes.
@MainActor
final class BoardContextMenuTests: XCTestCase {
    private func shape(_ x: CGFloat, _ kind: ShapePayload.Kind = .rectangle, locked: Bool = false) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: 0), size: CGSize(width: 100, height: 60), locked: locked, content: .shape(ShapePayload(kind: kind)))
    }

    private func item(_ x: CGFloat, _ content: BoardContent) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: 0), size: CGSize(width: 100, height: 60), content: content)
    }

    /// Die Titel der obersten Ebene, Abschnitte aufgelöst.
    private func titles(_ session: BoardSession) -> [String] {
        BoardContextMenu.entries(for: session).flatMap { $0.title.isEmpty ? $0.children.map(\.title) : [$0.title] }
    }

    /// Ein Eintrag über seinen Weg, Abschnitte ohne Titel zählen nicht mit.
    private func entry(_ path: [String], in session: BoardSession) -> BoardMenuEntry? {
        func find(_ entries: [BoardMenuEntry], _ path: ArraySlice<String>) -> BoardMenuEntry? {
            for entry in entries {
                if entry.title.isEmpty, let hit = find(entry.children, path) { return hit }
                if entry.title == path.first {
                    return path.count == 1 ? entry : find(entry.children, path.dropFirst())
                }
            }
            return nil
        }
        return find(BoardContextMenu.entries(for: session), path[...])
    }

    private func press(_ path: String..., in session: BoardSession) {
        guard let run = entry(path, in: session)?.run else { return XCTFail("kein Eintrag \(path)") }
        run()
    }

    func testEntriesForAShape() {
        let session = BoardSession(board: Board(items: [shape(0)]))
        XCTAssertNotNil(BoardContextMenu.menu(at: .zero, in: session))
        XCTAssertEqual(session.selection.count, 1, "das Objekt ist beim Öffnen gewählt")
        XCTAssertEqual(titles(session), ["Füllung", "Rahmen", "Form", "Format …", "Ausschneiden", "Kopieren", "Duplizieren", "Als Bild teilen",
                                         "Nach vorn", "Nach hinten", "Sperren", "Stil kopieren", "Löschen"])
        XCTAssertEqual(entry(["Füllung"], in: session)?.children.map(\.title), ["Keine"] + BoardPalette.swatches.map(\.name))
        XCTAssertEqual(entry(["Rahmen"], in: session)?.children.flatMap { $0.children.map(\.title) },
                       ["Kein Rahmen"] + BoardPalette.swatches.map(\.name) + ["1 pt", "2 pt", "4 pt", "8 pt"])
        let forms = entry(["Form"], in: session)?.children.map(\.title) ?? []
        XCTAssertFalse(forms.contains("Form"), "„Kombiniert“ steht nicht zur Wahl")
        XCTAssertEqual(forms.count, ShapePayload.Kind.allCases.count - 1)
        XCTAssertEqual(entry(["Form", "Rechteck"], in: session)?.checked, true)
        XCTAssertEqual(entry(["Löschen"], in: session)?.destructive, true)
    }

    func testEntriesForStickySymbolAndLine() {
        let sticky = item(0, .sticky(StickyPayload())), symbol = item(300, .symbol(SymbolPayload(systemName: "star.fill", label: "Stern")))
        let line = item(600, .line(LinePayload()))
        let session = BoardSession(board: Board(items: [sticky, symbol, line]))
        session.select([sticky.id])
        XCTAssertEqual(titles(session).first, "Papierfarbe")
        XCTAssertFalse(titles(session).contains("Füllung"))
        XCTAssertEqual(entry(["Papierfarbe"], in: session)?.children.map(\.title), StickyPalette.colors.map(\.name))
        session.select([symbol.id])
        XCTAssertEqual(titles(session).first, "Farbe")
        session.select([line.id])
        XCTAssertEqual(Array(titles(session).prefix(2)), ["Enden", "Strich"])
        press("Enden", "Doppelpfeil", in: session)
        press("Strich", "Gestrichelt", in: session)
        XCTAssertEqual(session.board.item(line.id)?.style.line?.arrows, .both)
        XCTAssertEqual(session.board.item(line.id)?.style.line?.dash, .dashed)
    }

    func testFillStrokeAndFormOnASingleShapeAreOneUndoStepEach() {
        let first = shape(0)
        let session = BoardSession(board: Board(items: [first]))
        _ = BoardContextMenu.menu(at: .zero, in: session)
        let red = BoardPalette.swatches[2]
        press("Füllung", red.name, in: session)
        XCTAssertEqual(session.board.item(first.id)?.style.fill, red.color)
        XCTAssertEqual(entry(["Füllung", red.name], in: session)?.checked, true)
        press("Rahmen", "Kein Rahmen", in: session)
        XCTAssertNil(session.board.item(first.id)?.style.stroke)
        press("Rahmen", "8 pt", in: session)
        XCTAssertEqual(session.board.item(first.id)?.style.lineWidth, 8)
        XCTAssertEqual(session.board.item(first.id)?.style.stroke, .ink, "eine Stärke bringt den Rahmen zurück")
        press("Form", "Raute", in: session)
        guard case .shape(let payload)? = session.board.item(first.id)?.content else { return XCTFail() }
        XCTAssertEqual(payload.kind, .diamond)
        session.undo()
        session.undo()
        session.undo()
        XCTAssertEqual(session.board.item(first.id)?.style.stroke, .ink)
        XCTAssertEqual(session.board.item(first.id)?.style.lineWidth, 2)
        XCTAssertEqual(session.board.item(first.id)?.style.fill, red.color)
        session.undo()
        XCTAssertEqual(session.board.item(first.id)?.style.fill, BoardStyle().fill)
    }

    func testMultipleSelectionChangesEveryMatchingItemInOneStep() {
        let a = shape(0), b = shape(300, .oval), note = item(600, .sticky(StickyPayload()))
        let session = BoardSession(board: Board(items: [a, b, note]))
        session.select([a.id, b.id, note.id])
        XCTAssertNotNil(BoardContextMenu.menu(at: .zero, in: session))
        XCTAssertEqual(session.selection.count, 3, "Langes Drücken auf ein gewähltes Objekt behält die Auswahl")
        XCTAssertTrue(titles(session).contains("Papierfarbe"))
        XCTAssertTrue(titles(session).contains("Gruppieren"))
        XCTAssertFalse(titles(session).contains("Format …"), "das Blatt kennt nur ein Objekt")
        let green = BoardPalette.swatches[5]
        press("Füllung", green.name, in: session)
        XCTAssertEqual(session.board.item(a.id)?.style.fill, green.color)
        XCTAssertEqual(session.board.item(b.id)?.style.fill, green.color)
        XCTAssertEqual(session.board.item(note.id)?.style, note.style, "die Notiz hat keine Füllung")
        press("Form", "Sechseck", in: session)
        for id in [a.id, b.id] {
            guard case .shape(let payload)? = session.board.item(id)?.content else { return XCTFail() }
            XCTAssertEqual(payload.kind, .hexagon)
        }
        session.undo()
        session.undo()
        XCTAssertEqual(session.board, Board(items: [a, b, note]), "zwei Schritte für zwei Änderungen an drei Objekten")
    }

    func testLockedItemsAndEmptySpaceGetNoMenu() {
        let locked = shape(0, locked: true)
        let session = BoardSession(board: Board(items: [locked]))
        XCTAssertNil(BoardContextMenu.menu(at: .zero, in: session))
        session.editingLocked = true
        XCTAssertNil(BoardContextMenu.menu(at: .zero, in: session), "auch nicht beim Bearbeiten der Gesperrten")
        XCTAssertNil(BoardContextMenu.menu(at: CGPoint(x: 900, y: 900), in: session), "leere Fläche bleibt dem Auswahlrahmen")
        XCTAssertTrue(session.selection.isEmpty)
    }

    func testCutAndVoiceOverActions() {
        let first = shape(0)
        let session = BoardSession(board: Board(items: [first]))
        session.select([first.id])
        let names = BoardContextMenu.accessibilityActions(for: session).map(\.name)
        XCTAssertTrue(names.contains("Füllung: Rot"))
        XCTAssertTrue(names.contains("Rahmen: 2 pt, gewählt"))
        XCTAssertTrue(names.contains("Löschen"))
        press("Ausschneiden", in: session)
        XCTAssertTrue(session.board.items.isEmpty)
        XCTAssertTrue(session.canPaste)
        session.undo()
        XCTAssertEqual(session.board.items.count, 1, "Ausschneiden ist ein Schritt")
    }

    // MARK: Alle Arten

    /// Je Art ein gewähltes Objekt: Text, Notiz, Form, Symbol, Linie, Tabelle, Bild, Zeichnung und eine alte Dateikarte.
    private var everyKind: [(String, BoardContent)] {
        [("Text", .text(TextPayload(text: "Hallo"))), ("Notiz", .sticky(StickyPayload())), ("Form", .shape(ShapePayload())),
         ("Symbol", .symbol(SymbolPayload(systemName: "star.fill", label: "Stern"))), ("Linie", .line(LinePayload())),
         ("Tabelle", .table(TablePayload())), ("Bild", .image(ImagePayload(hash: "x"))),
         ("Zeichnung", .drawing(DrawingPayload(PKDrawing()))), ("Karte", .card(CardPayload(title: "Alt.mov")))]
    }

    func testEveryKindGetsItsOwnEntriesAndTheSameCommonOnesInTheSameOrder() {
        BoardStyleTool.copied = nil
        let common = ["Format …", "Ausschneiden", "Kopieren", "Duplizieren", "Als Bild teilen", "Nach vorn", "Nach hinten", "Sperren", "Stil kopieren", "Löschen"]
        let own: [String: [String]] = [
            "Text": ["Schrift", "Textfarbe", "Ausrichtung"], "Notiz": ["Papierfarbe", "Schrift", "Textfarbe", "Ausrichtung"],
            "Form": ["Füllung", "Rahmen", "Form"], "Symbol": ["Farbe"], "Linie": ["Enden", "Strich"],
            "Tabelle": ["Tabellenstil", "Zeilen und Spalten", "Zelle", "Zeile", "Spalte"],
            "Bild": ["Rahmen", "Maske", "Schatten", "Deckkraft", "Zuschneiden …"] + (MediaImport.removesBackground ? ["Hintergrund entfernen"] : []),
            "Zeichnung": ["Strichfarbe", "Strichstärke"], "Karte": ["In Bild umwandeln"],
        ]
        for (kind, content) in everyKind {
            let thing = item(0, content)
            let session = BoardSession(board: Board(items: [thing]))
            XCTAssertNotNil(BoardContextMenu.menu(at: .zero, in: session), kind)
            XCTAssertEqual(titles(session), (own[kind] ?? []) + common, kind)
            XCTAssertEqual(BoardContextMenu.accessibilityActions(for: session).last?.name, "Löschen", "VoiceOver hat dieselben Einträge, \(kind)")
        }
    }

    func testCommonEntriesKeepTheirOrderForAMixedSelection() {
        BoardStyleTool.copied = nil
        let items = everyKind.enumerated().map { item(CGFloat($0.offset) * 300, $0.element.1) }
        let session = BoardSession(board: Board(items: items))
        session.select(Set(items.map(\.id)))
        let all = titles(session)
        XCTAssertEqual(Array(all.suffix(10)), ["Ausschneiden", "Kopieren", "Duplizieren", "Als Bild teilen", "Nach vorn", "Nach hinten", "Gruppieren", "Anordnen", "Sperren", "Löschen"])
    }

    // MARK: Anordnen

    func testArrangeMovesAGroupAsAWholeInOneStepAndLinesFollow() throws {
        let group = UUID()
        var left = shape(0), right = shape(200)
        left.groupID = group
        right.groupID = group
        let single = BoardItem(center: CGPoint(x: 600, y: 300), size: CGSize(width: 80, height: 40), content: .shape(ShapePayload()))
        let link = item(300, .line(LinePayload(startItem: right.id, endItem: single.id, startAnchor: .right, endAnchor: .left)))
        var board = Board(items: [left, right, single, link])
        LinePayload.follow(in: &board)
        let session = BoardSession(board: board)
        session.selectAll()
        XCTAssertEqual(session.arrangeUnits.map(\.count), [2, 1], "die Gruppe ist ein Block, die angebundene Linie keiner")
        XCTAssertNil(entry(["Anordnen", "Horizontal verteilen"], in: session), "zwei Blöcke haben nichts zu verteilen")
        XCTAssertNil(entry(["Anordnen", "Gleiche Größe"], in: session), "Gruppen behalten ihre Maße, es bleibt ein einzelnes Objekt")
        press("Anordnen", "Oben ausrichten", in: session)
        XCTAssertEqual(session.board.item(left.id)?.center, CGPoint(x: 0, y: 0), "der obere Block bleibt")
        XCTAssertEqual(session.board.item(right.id)?.center, CGPoint(x: 200, y: 0), "die Gruppe behält ihre Form")
        XCTAssertEqual(session.board.item(single.id)?.center, CGPoint(x: 600, y: -10), "oben bündig mit der Gruppe bei -30")
        let moved = try XCTUnwrap(session.board.item(link.id))
        XCTAssertEqual(moved.box.world(LineGeometry.local(lineEnd(moved), in: moved.size)).y, -10, accuracy: 0.001, "die Linie hängt weiter am Objekt")
        XCTAssertEqual(session.history.past.count, 1)
        session.undo()
        XCTAssertEqual(session.board.item(single.id)?.center, single.center, "ein Schritt zurück")
    }

    private func lineEnd(_ item: BoardItem) -> CGPoint {
        if case .line(let payload) = item.content { return payload.end }
        return .zero
    }

    func testDistributeFromThreeAndSameSizeFromTwoSingleItems() {
        let first = BoardItem(center: CGPoint(x: 0, y: 0), size: CGSize(width: 120, height: 80), content: .shape(ShapePayload()))
        let second = item(150, .sticky(StickyPayload()))
        let photo = BoardItem(center: CGPoint(x: 600, y: 0), size: CGSize(width: 60, height: 30), content: .image(ImagePayload(hash: "x")))
        let session = BoardSession(board: Board(items: [first, second, photo]))
        session.selectAll()
        XCTAssertNotNil(entry(["Anordnen", "Vertikal verteilen"], in: session))
        press("Anordnen", "Horizontal verteilen", in: session)
        XCTAssertEqual(session.board.item(second.id)?.center.x ?? 0, 315, accuracy: 0.001, "zwei Lücken zu 205 zwischen 60 und 570")
        press("Anordnen", "Gleiche Größe", in: session)
        XCTAssertEqual(session.board.item(second.id)?.size, first.size, "alle wie das unterste")
        XCTAssertEqual(session.board.item(photo.id)?.size.width ?? 0, 120, accuracy: 0.001, "ein Bild wächst ohne Verzerrung")
        XCTAssertEqual(session.board.item(photo.id)?.size.height ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(session.board.item(photo.id)?.center, CGPoint(x: 570 + 30, y: 0), "die Mitte bleibt")
        XCTAssertEqual(session.history.past.count, 2)
        let names = BoardContextMenu.accessibilityActions(for: session).map(\.name)
        XCTAssertTrue(names.contains("Anordnen: Links ausrichten"), "VoiceOver hat dieselben Einträge")
        let symbols = entry(["Anordnen"], in: session)?.children.flatMap(\.children).compactMap(\.symbol) ?? []
        XCTAssertEqual(symbols.count, 9)
        for symbol in symbols { XCTAssertNotNil(UIImage(systemName: symbol), "\(symbol) fehlt") }
    }

    func testNoArrangingForOneItemOrALockedSelection() {
        let a = shape(0), b = shape(300, locked: true)
        let session = BoardSession(board: Board(items: [a, b]))
        session.select([a.id])
        XCTAssertNil(entry(["Anordnen"], in: session), "ein Objekt hat nichts, woran es sich ausrichtet")
        session.editingLocked = true
        session.selectAll()
        XCTAssertEqual(session.selection.count, 2)
        XCTAssertNil(entry(["Anordnen"], in: session), "Gesperrtes bleibt, wo es ist")
    }

    func testImageFrameShadowMaskAndOpacityWorkTheSameForPhotoPDFPageAndFilePreview() {
        let sources: [(String, ImagePayload)] = [
            ("Foto", ImagePayload(hash: "a")),
            ("PDF-Seite", ImagePayload(hash: "b", pdf: "Bericht", page: 2, text: "Seite zwei", file: "pdf", fileName: "Bericht.pdf")),
            ("Datei-Vorschau", ImagePayload(hash: "c", text: "Budget", file: "doc", fileName: "Budget.docx")),
        ]
        for (name, payload) in sources {
            let picture = BoardItem(center: .zero, size: CGSize(width: 200, height: 100), style: BoardStyle(fill: nil, stroke: nil), content: .image(payload))
            let session = BoardSession(board: Board(items: [picture]))
            _ = BoardContextMenu.menu(at: .zero, in: session)
            XCTAssertEqual(entry(["Rahmen", "Kein Rahmen"], in: session)?.checked, true, name)
            XCTAssertEqual(entry(["Maske", "Rechteck"], in: session)?.checked, true, name)
            XCTAssertEqual(entry(["Schatten", "Kein"], in: session)?.checked, true, name)
            let red = BoardPalette.swatches[2]
            press("Rahmen", red.name, in: session)
            press("Rahmen", "4 pt", in: session)
            press("Schatten", "Stark", in: session)
            press("Maske", "Kreis", in: session)
            press("Deckkraft", "75 %", in: session)
            press("Rahmen", "Gestrichelt", in: session)
            XCTAssertEqual(entry(["Rahmen", "Gestrichelt"], in: session)?.checked, true, name)
            let after = session.board.item(picture.id)
            XCTAssertEqual(after?.style.stroke, red.color, name)
            XCTAssertEqual(after?.style.lineWidth, 4, name)
            XCTAssertEqual(after?.shadow, .strong, name)
            XCTAssertEqual(after?.opacity, 0.75, name)
            XCTAssertEqual(after?.style.line?.dash, .dashed, name)
            XCTAssertEqual(after?.size, CGSize(width: 100, height: 100), "\(name): der Kreis ist rund")
            guard case .image(let changed)? = after?.content else { return XCTFail(name) }
            XCTAssertEqual(changed.mask, .circle, name)
            XCTAssertEqual(changed.crop, CGRect(x: 0.25, y: 0, width: 0.5, height: 1), name)
            XCTAssertEqual(changed.text, payload.text, "\(name): der Text ans Modell bleibt")
            XCTAssertEqual(entry(["Maske", "Kreis"], in: session)?.checked, true, name)
            XCTAssertNotNil(entry(["Zuschnitt zurücksetzen"], in: session), name)
            press("Zuschnitt zurücksetzen", in: session)
            guard case .image(let reset)? = session.board.item(picture.id)?.content else { return XCTFail(name) }
            XCTAssertNil(reset.crop, name)
            press("Maske", "Abgerundet", in: session)
            guard case .image(let rounded)? = session.board.item(picture.id)?.content else { return XCTFail(name) }
            XCTAssertNil(rounded.mask, name)
            XCTAssertEqual(rounded.cornerRadius, 16, name)
            XCTAssertEqual(entry(["Original öffnen"], in: session) != nil, payload.file != nil, "\(name): Original nur, wo eins hängt")
            XCTAssertEqual(entry(["Teilen"], in: session) != nil, payload.file != nil, name)
            for _ in 0..<8 { session.undo() }
            XCTAssertEqual(session.board.item(picture.id), picture, "\(name): jeder Eintrag ein Schritt Rückgängig")
        }
    }

    func testImageFrameOffersColorWidthAndDashShapesDoNot() {
        let picture = item(0, .image(ImagePayload(hash: "x"))), box = shape(300)
        let session = BoardSession(board: Board(items: [picture, box]))
        session.select([picture.id])
        XCTAssertEqual(entry(["Rahmen"], in: session)?.children.flatMap { $0.children.map(\.title) },
                       ["Kein Rahmen"] + BoardPalette.swatches.map(\.name) + ["1 pt", "2 pt", "4 pt", "8 pt", "Durchgezogen", "Gestrichelt", "Gepunktet"])
        press("Rahmen", "Gepunktet", in: session)
        XCTAssertEqual(session.board.item(picture.id)?.style.stroke, .ink, "eine Strichart ohne Rahmen bringt den Rahmen in Tinte mit")
        XCTAssertEqual(session.board.item(picture.id)?.style.line?.dash, .dotted)
        session.select([box.id])
        XCTAssertEqual(entry(["Rahmen"], in: session)?.children.count, 2, "Formen zeichnen ihren Rahmen durchgezogen, ohne Strichart")
    }

    func testTextTableAndDrawingEntriesChangeTheirObjects() {
        let text = item(0, .text(TextPayload(text: "Hallo"))), table = item(300, .table(TablePayload()))
        var ink = PKDrawing()
        ink.strokes = [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: [
            PKStrokePoint(location: .zero, timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 50, y: 50), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
        ], creationDate: Date()))]
        let drawing = item(600, .drawing(DrawingPayload(ink)))
        let session = BoardSession(board: Board(items: [text, table, drawing]))

        session.select([text.id])
        press("Schrift", "Serifen", in: session)
        press("Schrift", "Fett", in: session)
        press("Textfarbe", BoardPalette.swatches[2].name, in: session)
        press("Ausrichtung", "Linksbündig", in: session)
        guard case .text(let p)? = session.board.item(text.id)?.content, let style = p.style else { return XCTFail() }
        XCTAssertEqual(style.family, .serif)
        XCTAssertTrue(style.bold)
        XCTAssertEqual(style.color, BoardPalette.swatches[2].color)
        XCTAssertEqual(style.align, .leading)
        XCTAssertEqual(entry(["Schrift", "Fett"], in: session)?.checked, true)

        session.select([table.id])
        press("Tabellenstil", "Kopfzeile", in: session)
        press("Zeilen und Spalten", "Zeile anfügen", in: session)
        press("Zeilen und Spalten", "Letzte Spalte löschen", in: session)
        guard case .table(let t)? = session.board.item(table.id)?.content else { return XCTFail() }
        XCTAssertEqual(t.style?.headerRow, false)
        XCTAssertEqual(t.rows.count, 4)
        XCTAssertEqual(t.columns, 2)

        session.select([drawing.id])
        press("Strichfarbe", BoardPalette.swatches[2].name, in: session)
        press("Strichstärke", "Dicker", in: session)
        guard case .drawing(let d)? = session.board.item(drawing.id)?.content else { return XCTFail() }
        let stroke = try? XCTUnwrap(d.drawing.strokes.first)
        XCTAssertEqual(stroke?.path.first?.size.width ?? 0, 5.6, accuracy: 0.01)
        var red: CGFloat = 0
        stroke?.ink.color.getRed(&red, green: nil, blue: nil, alpha: nil)
        XCTAssertEqual(red, 0.85, accuracy: 0.05)
        XCTAssertEqual(d.base, DrawingPayload(ink).base, "der Ausschnitt bleibt, das Objekt springt nicht")
        let names = BoardContextMenu.accessibilityActions(for: session).map(\.name)
        XCTAssertTrue(names.contains("Strichstärke: Dicker"))
    }

    /// Eine Zeichnung aus einem Strich an `x`, in den Koordinaten des Canvas wie aus dem Zeichnen.
    private func sketch(_ x: CGFloat) -> BoardItem {
        let start = BoardGeometry.surface(CGPoint(x: x, y: 0))
        let points = [start, CGPoint(x: start.x + 80, y: start.y + 40)].enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: Double(index), size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return BoardItem(id: UUID(), ink: PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))]))
    }

    func testDrawingsMergeAndSplitFromTheMenuInOneStepEach() {
        let left = sketch(-300), box = shape(0), right = sketch(300)
        let session = BoardSession(board: Board(items: [left, box, right]))
        session.select([left.id])
        XCTAssertFalse(titles(session).contains("Zusammenführen"), "eine Zeichnung allein")
        XCTAssertFalse(titles(session).contains("Trennen"), "ein Strich ist ein Teil")

        session.select([left.id, box.id, right.id])
        XCTAssertTrue(BoardContextMenu.accessibilityActions(for: session).map(\.name).contains("Zusammenführen"), "auch für VoiceOver")
        press("Zusammenführen", in: session)
        XCTAssertEqual(session.board.items.map(\.id), [box.id, right.id], "am Platz der obersten, die Form bleibt")
        XCTAssertEqual(session.selection, [box.id, right.id], "gewählt bleibt, was nicht aufgeht")
        guard case .drawing(let merged)? = session.board.item(right.id)?.content else { return XCTFail("keine Zeichnung") }
        XCTAssertEqual(merged.drawing.strokes.count, 2)

        session.select([right.id])
        XCTAssertFalse(titles(session).contains("Zusammenführen"))
        press("Trennen", in: session)
        XCTAssertEqual(session.board.items.count, 3)
        XCTAssertEqual(session.board.items.first?.id, box.id, "die Teile liegen in den Ebenen, wo das Ganze lag")
        XCTAssertEqual(session.selection.count, 2, "die Teile sind gewählt")
        XCTAssertFalse(titles(session).contains("Trennen"), "jedes Teil ist eins")

        session.undo()
        XCTAssertEqual(session.board.items.map(\.id), [box.id, right.id])
        session.undo()
        XCTAssertEqual(session.board.items, [left, box, right], "jeder Eintrag ein Schritt Rückgängig")
    }

    func testLongPressOnATableKnowsTheCellAndChangesItInPlace() throws {
        // Drei Spalten zu 100 und drei Zeilen zu 40 um die Mitte: Der Punkt (110, 0) liegt in Zeile 2, Spalte 3.
        let rows = [["a", "b", "c"], ["d", "e", "f"], ["g", "h", "i"]]
        let sheet = BoardItem(center: .zero, size: CGSize(width: 300, height: 120), style: BoardStyle(fill: nil, stroke: nil),
                              content: .table(TablePayload(rows: rows, columnWidths: [100, 100, 100], rowHeights: [40, 40, 40])))
        let session = BoardSession(board: Board(items: [sheet]))
        XCTAssertNotNil(BoardContextMenu.menu(at: CGPoint(x: 110, y: 0), in: session))
        XCTAssertEqual(BoardContextMenu.pressedCell?.row, 1)
        XCTAssertEqual(BoardContextMenu.pressedCell?.column, 2)
        XCTAssertEqual(entry(["Zeilen und Spalten"], in: session)?.children.flatMap { $0.children.map(\.title) },
                       ["Zeile oben einfügen", "Zeile unten einfügen", "Zeile löschen", "Spalte links einfügen", "Spalte rechts einfügen", "Spalte löschen"])
        XCTAssertEqual(entry(["Zelle"], in: session)?.children.map(\.title), ["Füllfarbe", "Textfarbe", "Schrift", "Ausrichtung"])

        let red = BoardPalette.swatches[2]
        press("Zelle", "Füllfarbe", red.name, in: session)
        press("Zeile", "Schrift", "Fett", in: session)
        press("Spalte", "Ausrichtung", "Rechtsbündig", in: session)
        press("Zeilen und Spalten", "Spalte links einfügen", in: session)
        guard case .table(let p)? = session.board.item(sheet.id)?.content else { return XCTFail() }
        XCTAssertEqual(p.rows[1], ["d", "e", "", "f"], "die neue Spalte steht links der gedrückten")
        XCTAssertEqual(TableGeometry.cellFill(p, 1, 3), red.color, "die Füllung bleibt an ihrer Zelle")
        XCTAssertTrue(TableGeometry.cellStyle(p, 1, 0).bold)
        XCTAssertTrue(TableGeometry.cellStyle(p, 1, 2).bold, "auch die neue Zelle der Zeile")
        XCTAssertFalse(TableGeometry.cellStyle(p, 0, 0).bold)
        XCTAssertEqual(TableGeometry.cellStyle(p, 2, 3).align, .trailing, "die Spalte rückt mit nach rechts")
        XCTAssertEqual(TableGeometry.cellStyle(p, 2, 2).align, .center)
        XCTAssertEqual(p.columnWidths?.count, 4)
        let names = BoardContextMenu.accessibilityActions(for: session).map(\.name)
        XCTAssertTrue(names.contains("Zelle: Füllfarbe: \(red.name)"), "VoiceOver hat die Einträge der Zelle")
        for _ in 0..<4 { session.undo() }
        XCTAssertEqual(session.board.item(sheet.id), sheet, "jede Änderung ein Schritt Rückgängig")

        // Eine Tabelle aus einer Zeile und Spalte: Löschen fehlt.
        let single = BoardItem(center: CGPoint(x: 0, y: 400), size: CGSize(width: 100, height: 40), content: .table(TablePayload(rows: [["x"]])))
        session.change { $0.items.append(single) }
        _ = BoardContextMenu.menu(at: CGPoint(x: 0, y: 400), in: session)
        XCTAssertEqual(entry(["Zeilen und Spalten"], in: session)?.children.flatMap { $0.children.map(\.title) },
                       ["Zeile oben einfügen", "Zeile unten einfügen", "Spalte links einfügen", "Spalte rechts einfügen"])
    }

    func testCardTurnsIntoImageFromTheMenu() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "menu-tests-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = BoardStore(folder: folder)
        let card = item(0, .card(CardPayload(title: "Alt.mov")))
        let session = BoardSession(board: Board(items: [card]), store: store, key: nil)
        session.select([card.id])
        await MediaImport.convertCards([card.id], in: session)
        guard case .image? = session.board.item(card.id)?.content else { return XCTFail("die Karte ist ein Bild") }
        XCTAssertTrue(titles(session).contains("Maske"), "danach hat sie das Bildmenü")
    }
}
