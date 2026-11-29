import SwiftUI
import XCTest
@testable import MeetingBook

/// Paket F: Formen, Pfad-Kombination, Bibliothek, Stil, Serialisierung.
@MainActor
final class ShapeItemTests: XCTestCase {
    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: Double? = nil, rotation: Double = 0) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h), rotation: rotation, content: .shape(ShapePayload(kind: .rectangle, cornerRadius: radius)))
    }

    // MARK: Payload

    func testNamesAndSummary() {
        XCTAssertEqual(ShapePayload(kind: .rectangle).name, "Rechteck")
        XCTAssertEqual(ShapePayload(kind: .oval).name, "Oval")
        XCTAssertEqual(ShapePayload(kind: .custom).name, "Form")
        XCTAssertEqual(ShapePayload(kind: .rectangle, text: "Hallo").summary(in: Board()), "Rechteck „Hallo“")
        XCTAssertEqual(ShapePayload(kind: .oval).summary(in: Board()), "Oval")
    }

    func testSymbolIsSquareAndNamed() {
        XCTAssertTrue(SymbolPayload(systemName: "star").keepsAspect, "Symbole behalten das Seitenverhältnis")
        XCTAssertEqual(SymbolPayload(systemName: "star").summary(in: Board()), "Symbol")
        XCTAssertEqual(SymbolPayload(systemName: "star.fill", label: "Stern").summary(in: Board()), "Symbol „Stern“")
    }

    func testCustomShapeHasNoFormHandles() {
        let item = BoardItem(center: .zero, size: CGSize(width: 200, height: 200), content: .shape(ShapePayload(kind: .custom, path: "")))
        XCTAssertTrue(item.content.payload.handles(of: item, zoom: 1).isEmpty, "ein kombinierter Pfad hat keinen Formgriff")
    }

    // MARK: Stern und Blockpfeil

    private func handle(of item: BoardItem, zoom: CGFloat = 1) -> BoardPayloadHandle? { item.content.payload.handles(of: item, zoom: zoom).first }

    private func payload(_ item: BoardItem) -> ShapePayload? { if case .shape(let p) = item.content { p } else { nil } }

    func testTheStarHasItsSpikesAndOneHandleOnAnInnerCorner() throws {
        let star = BoardItem(center: .zero, size: CGSize(width: 126, height: 120), content: .shape(ShapePayload(kind: .star)))
        let frame = CGRect(x: -63, y: -60, width: 126, height: 120)
        XCTAssertEqual(ShapePayload(kind: .star).starCorners(in: frame).count, 10, "fünf Zacken, außen und innen")
        XCTAssertEqual(ShapePayload(kind: .star, spikes: 8).starCorners(in: frame).count, 16)
        XCTAssertEqual(ShapePayload(kind: .star).starCorners(in: frame)[0].y, frame.minY, accuracy: 0.001, "die erste Zacke oben")
        // Bei 200 % liegt die innere Ecke weit genug vom Rand, der Griff sitzt genau auf ihr.
        let grip = try XCTUnwrap(handle(of: star, zoom: 2))
        XCTAssertEqual(grip.label, "Griff Zacken")
        XCTAssertEqual(grip.local, ShapePayload(kind: .star).starCorners(in: frame)[1], "auf der ersten inneren Ecke")

        var same = star
        grip.drag(&same, grip.local)
        XCTAssertEqual(payload(same)?.innerRadius ?? 0, 0.45, accuracy: 0.001, "der Griff an seinem Platz ändert nichts")
        var deeper = star
        grip.drag(&deeper, .zero)
        XCTAssertEqual(payload(deeper)?.innerRadius, 0.1, "zur Mitte hin tiefer, nie ganz bis zur Mitte")
        var flat = star
        grip.drag(&flat, CGPoint(x: 400, y: -400))
        XCTAssertEqual(payload(flat)?.innerRadius, 0.95, "nach außen flacher, nie ganz rund")
        let moved = try XCTUnwrap(handle(of: flat, zoom: 2))
        XCTAssertGreaterThan(hypot(moved.local.x, moved.local.y), hypot(grip.local.x, grip.local.y), "der Griff wandert mit nach außen")
    }

    func testTheArrowHandleSetsHeadAndShaftAndLandsUnderTheFinger() throws {
        let arrow = BoardItem(center: .zero, size: CGSize(width: 160, height: 120), content: .shape(ShapePayload(kind: .arrow)))
        XCTAssertEqual(try XCTUnwrap(handle(of: arrow, zoom: 2)).local, CGPoint(x: 16, y: -30), "am Ansatz der Spitze: 40 % der Breite, Schaft halb so hoch")
        // Bei 100 % liegt der Ansatz nur 30 pt unter der Kante, der Griff rückt auf halbem Weg nach innen.
        let grip = try XCTUnwrap(handle(of: arrow))
        XCTAssertEqual(grip.label, "Griff Pfeilspitze")
        XCTAssertEqual(grip.local, CGPoint(x: 16, y: -15))
        var changed = arrow
        grip.drag(&changed, CGPoint(x: -40, y: -25))
        XCTAssertEqual(payload(changed)?.headLength ?? 0, 0.875, accuracy: 0.001)
        XCTAssertEqual(payload(changed)?.shaftWidth ?? 0, 100.0 / 120, accuracy: 0.001)
        let under = try XCTUnwrap(handle(of: changed)?.local)
        XCTAssertEqual(under.x, -40, accuracy: 0.001, "der Griff sitzt danach unter dem Finger")
        XCTAssertEqual(under.y, -25, accuracy: 0.001)
        var squeezed = arrow
        grip.drag(&squeezed, CGPoint(x: 500, y: 500))
        XCTAssertEqual(payload(squeezed)?.headLength, 0.05, "ein Rest Spitze bleibt")
        XCTAssertEqual(payload(squeezed)?.shaftWidth, 0.05, "ein Rest Schaft bleibt")
        let path = try XCTUnwrap(ShapeCombine.worldPath(of: changed))
        XCTAssertTrue(path.contains(CGPoint(x: 70, y: 0)), "die Spitze ist gefüllt")
        XCTAssertFalse(path.contains(CGPoint(x: -70, y: -55)), "über dem Schaft ist frei")
    }

    /// Die Rahmengriffe liegen obenauf und reichen 8 pt nach innen. Ein Formgriff bleibt darum in jedem Zoom 30 Fensterpunkte vom Rand,
    /// auch an den Grenzen der Werte, und wer ihn dort fasst, verstellt nichts.
    func testFormHandlesStayClearOfTheFrameHandlesAndDoNotJumpWhenGrabbed() throws {
        var shapes: [ShapePayload] = []
        for spikes in 3...20 { for inner in [0.1, 0.95] { shapes.append(ShapePayload(kind: .star, spikes: spikes, innerRadius: inner)) } }
        for head in [0.05, 1] { for shaft in [0.05, 1] { shapes.append(ShapePayload(kind: .arrow, headLength: head, shaftWidth: shaft)) } }
        for zoom: CGFloat in [1, 2] {
            for shape in shapes {
                let size = shape.kind == .star ? CGSize(width: 126, height: 120) : CGSize(width: 160, height: 120)
                let item = BoardItem(center: .zero, size: size, content: .shape(shape))
                let grip = try XCTUnwrap(handle(of: item, zoom: zoom)), name = "\(shape.kind) \(shape.spikes ?? 0) bei \(zoom)"
                XCTAssertLessThanOrEqual(abs(grip.local.x), size.width / 2 - 30 / zoom + 0.001, name)
                XCTAssertLessThanOrEqual(abs(grip.local.y), size.height / 2 - 30 / zoom + 0.001, name)
                var same = item
                grip.drag(&same, grip.local)
                XCTAssertEqual(payload(same)?.depth ?? 0, shape.depth, accuracy: 0.001, "der Griff an seinem Platz ändert nichts, \(name)")
                XCTAssertEqual(payload(same)?.head ?? 0, shape.head, accuracy: 0.001, name)
                XCTAssertEqual(payload(same)?.shaft ?? 0, shape.shaft, accuracy: 0.001, name)
            }
        }
        // Der Ansatz der Spitze über die obere Kante gezogen: Der Schaft wird voll, der Griff bleibt 30 pt unter der Kante statt unter dem Rahmengriff.
        let arrow = BoardItem(center: .zero, size: CGSize(width: 160, height: 120), content: .shape(ShapePayload(kind: .arrow)))
        var full = arrow
        try XCTUnwrap(handle(of: arrow)).drag(&full, CGPoint(x: 0, y: -70))
        XCTAssertEqual(payload(full)?.shaftWidth, 1)
        XCTAssertEqual(payload(full)?.headLength ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(handle(of: full)).local, CGPoint(x: 0, y: -30))
    }

    /// Format und Griff teilen Standard und Grenzen, so hört ein Schritt im Format da auf, wo auch der Griff aufhört.
    func testFormatAndHandleShareDefaultsAndLimits() {
        var shape = ShapePayload(kind: .star)
        XCTAssertEqual(shape.depth, 0.55, accuracy: 0.001)
        XCTAssertEqual(shape.head, 0.4)
        XCTAssertEqual(shape.shaft, 0.5)
        shape.depth = 1
        shape.head = 0
        shape.shaft = 2
        XCTAssertEqual(shape.innerRadius, 0.1, "nie ganz bis zur Mitte")
        XCTAssertEqual(shape.headLength, 0.05)
        XCTAssertEqual(shape.shaftWidth, 1)
        shape.depth = 0
        XCTAssertEqual(shape.innerRadius, 0.95, "nie ganz rund")
    }

    func testStarAndArrowParametersSurviveCodingAndOldDataLeavesThemNil() throws {
        let old = try JSONDecoder().decode(ShapePayload.self, from: Data(#"{"kind":"star"}"#.utf8))
        XCTAssertNil(old.spikes)
        XCTAssertNil(old.innerRadius)
        XCTAssertNil(old.headLength)
        XCTAssertNil(old.shaftWidth)
        let shaped = ShapePayload(kind: .arrow, spikes: 7, innerRadius: 0.3, headLength: 0.6, shaftWidth: 0.2)
        XCTAssertEqual(try JSONDecoder().decode(ShapePayload.self, from: JSONEncoder().encode(shaped)), shaped)
        XCTAssertEqual(ShapePayload(kind: .star).name, "Stern")
        XCTAssertEqual(ShapePayload(kind: .arrow, text: "Weiter").summary(in: Board()), "Blockpfeil „Weiter“")
        let star = BoardItem(center: .zero, size: CGSize(width: 120, height: 120), content: .shape(ShapePayload(kind: .star)))
        XCTAssertNotNil(ShapeCombine.combined([star, rect(60, 0, 80, 80)], .union), "Stern und Blockpfeil kombinieren wie alle Formen")
    }

    func testStarAndArrowComeFromTheShapesInTheLibrary() {
        let shapes = ShapeLibrary.areas[5].parts[2].entries
        XCTAssertEqual(shapes.first { $0.label == "Stern" }?.kind, .star)
        XCTAssertEqual(shapes.first { $0.label == "Blockpfeil" }?.kind, .arrow)
    }

    // MARK: Pfad serialisiert sich selbst

    /// Load-bearing: der kombinierte Pfad wird als `Path.description` gesichert. Parst er sich mit Kurven wieder zurück?
    func testPathDescriptionRoundTrips() {
        let samples = [
            Path(roundedRect: CGRect(x: 5, y: 7, width: 40, height: 30), cornerRadius: 6),
            Path(ellipseIn: CGRect(x: -10, y: -10, width: 50, height: 20)),
        ]
        for original in samples {
            let reparsed = Path(original.description)
            XCTAssertNotNil(reparsed, "Path ließ sich nicht aus seiner Beschreibung lesen: \(original.description)")
            XCTAssertEqual(reparsed?.boundingRect.width ?? 0, original.boundingRect.width, accuracy: 0.5)
            XCTAssertEqual(reparsed?.boundingRect.height ?? 0, original.boundingRect.height, accuracy: 0.5)
        }
    }

    // MARK: Kombinieren

    func testUnionCoversBothAndFitsTheBounds() {
        let a = rect(0, 0, 100, 100), b = rect(40, 0, 100, 100)
        let united = ShapeCombine.combined([a, b], .union)
        let path = united.flatMap(ShapeCombine.worldPath)
        XCTAssertNotNil(path)
        XCTAssertTrue(path?.contains(CGPoint(x: -40, y: 0)) ?? false, "nur in A")
        XCTAssertTrue(path?.contains(CGPoint(x: 80, y: 0)) ?? false, "nur in B")
        XCTAssertEqual(united?.size.width ?? 0, 140, accuracy: 1)
        XCTAssertEqual(united?.size.height ?? 0, 100, accuracy: 1)
        if case .shape(let payload)? = united?.content { XCTAssertEqual(payload.kind, .custom) } else { XCTFail("keine Form") }
    }

    func testIntersectionKeepsOnlyTheOverlap() {
        let a = rect(0, 0, 100, 100), b = rect(40, 0, 100, 100)
        let cut = ShapeCombine.combined([a, b], .intersection)
        let path = cut.flatMap(ShapeCombine.worldPath)
        XCTAssertTrue(path?.contains(CGPoint(x: 20, y: 0)) ?? false, "in der Überlappung")
        XCTAssertFalse(path?.contains(CGPoint(x: -40, y: 0)) ?? true, "nur in A, fällt weg")
        XCTAssertEqual(cut?.size.width ?? 0, 60, accuracy: 1)
    }

    func testSubtractRemovesTheOverlap() {
        let a = rect(0, 0, 100, 100), b = rect(40, 0, 100, 100)
        let path = ShapeCombine.combined([a, b], .subtract).flatMap(ShapeCombine.worldPath)
        XCTAssertTrue(path?.contains(CGPoint(x: -40, y: 0)) ?? false, "bleibt in A")
        XCTAssertFalse(path?.contains(CGPoint(x: 20, y: 0)) ?? true, "Überlappung ist abgezogen")
    }

    func testCombineNeedsTwoShapes() {
        XCTAssertNil(ShapeCombine.combined([rect(0, 0, 10, 10)], .union))
        let text = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload()))
        XCTAssertNil(ShapeCombine.combined([rect(0, 0, 10, 10), text], .union), "nur Formen zählen")
    }

    func testEmptyIntersectionGivesNothing() {
        let a = rect(0, 0, 20, 20), b = rect(200, 0, 20, 20)
        XCTAssertNil(ShapeCombine.combined([a, b], .intersection), "getrennte Formen haben keine Schnittmenge")
    }

    // MARK: Aufteilen

    func testSplitBreaksAUnionOfTwoDisjointShapes() {
        let a = rect(0, 0, 40, 40), c = rect(100, 0, 40, 40)
        let united = ShapeCombine.combined([a, c], .union)
        XCTAssertNotNil(united)
        XCTAssertTrue(united.map(ShapeCombine.canSplit) ?? false)
        let parts = united.map(ShapeCombine.split) ?? []
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts.allSatisfy { if case .shape(let p) = $0.content { p.kind == .custom } else { false } })
    }

    func testSplitRefusesPlainAndSinglePieceShapes() {
        XCTAssertFalse(ShapeCombine.canSplit(rect(0, 0, 40, 40)), "ein echtes Rechteck ist kein Kombinat")
        let a = rect(0, 0, 100, 100), b = rect(20, 0, 100, 100)
        let united = ShapeCombine.combined([a, b], .union) // überlappend, ein Stück
        XCTAssertEqual(united.map(ShapeCombine.canSplit), false)
        XCTAssertTrue((united.map(ShapeCombine.split) ?? [BoardItem]()).isEmpty)
    }

    func testCombineKeepsRotationInThePath() {
        // Ein um 90 Grad gedrehtes schmales Rechteck: der Umriss im Ergebnis trägt die Drehung, der Rahmen ist hochkant.
        let wide = rect(0, 0, 200, 40, rotation: .pi / 2)
        let small = rect(0, 0, 20, 20)
        let united = ShapeCombine.combined([wide, small], .union)
        XCTAssertEqual(united?.size.height ?? 0, 200, accuracy: 2, "die lange Seite steht nach der Drehung senkrecht")
        XCTAssertEqual(united?.size.width ?? 0, 40, accuracy: 2)
    }

    // MARK: Bibliothek

    func testEverySymbolResolves() {
        for category in ShapeLibrary.categories {
            for entry in category.entries {
                XCTAssertNotNil(UIImage(systemName: entry.systemName), "SF Symbol fehlt: \(entry.systemName)")
            }
        }
    }

    func testNotationsAreShapesTheRestSymbolsOrVectors() {
        XCTAssertEqual(ShapeLibrary.areas[5].parts.last?.title, "Netzwerk")
        XCTAssertTrue(ShapeLibrary.Notations.parts.flatMap(\.entries).allSatisfy { $0.kind != nil })
        XCTAssertEqual(ShapeLibrary.categories.count, 11)
    }

    func testSearchIsCaseInsensitiveAndByGermanName() {
        let stern = ShapeLibrary.filter(ShapeLibrary.categories, query: "STERN")
        XCTAssertEqual(stern.flatMap(\.entries).first?.systemName, "star.fill")
        XCTAssertFalse(ShapeLibrary.filter(ShapeLibrary.categories, query: "haus").isEmpty)
        XCTAssertTrue(ShapeLibrary.filter(ShapeLibrary.categories, query: "gibtsnicht").isEmpty)
        XCTAssertEqual(ShapeLibrary.filter(ShapeLibrary.categories, query: "  ").count, ShapeLibrary.categories.count, "leere Suche zeigt alles")
    }

    // MARK: Stil

    func testStyleIsGatheredAndAppliedAcrossKinds() {
        let shape = BoardItem(center: .zero, size: CGSize(width: 10, height: 10),
                              style: BoardStyle(fill: .ink, stroke: .paleBlue, lineWidth: 5),
                              content: .shape(ShapePayload(kind: .rectangle, textStyle: BoardTextStyle(size: 22))))
        let style = BoardStyleTool.style(of: shape)
        XCTAssertEqual(style.fill, .ink)
        XCTAssertEqual(style.stroke, .paleBlue)
        XCTAssertEqual(style.lineWidth, 5)
        XCTAssertEqual(style.text?.size, 22)

        var text = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload(text: "x")))
        BoardStyleTool.apply(style, to: &text)
        guard case .text(let payload) = text.content else { return XCTFail("kein Text") }
        XCTAssertEqual(payload.style?.size, 22, "die Schrift wandert mit")

        var sticky = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .sticky(StickyPayload(text: "x")))
        BoardStyleTool.apply(BoardStyleTool.style(of: BoardItem(center: .zero, size: .zero, content: .sticky(StickyPayload(color: .paleBlue)))), to: &sticky)
        guard case .sticky(let note) = sticky.content else { return XCTFail("keine Notiz") }
        XCTAssertEqual(note.color, .paleBlue, "die Papierfarbe wandert mit")
    }

    func testStyleKeys() {
        XCTAssertEqual(BoardStyleTool.key(for: .shape(ShapePayload())), "shape")
        XCTAssertEqual(BoardStyleTool.key(for: .symbol(SymbolPayload(systemName: "star"))), "symbol")
        XCTAssertEqual(BoardStyleTool.key(for: .text(TextPayload())), "text")
        XCTAssertEqual(BoardStyleTool.key(for: .sticky(StickyPayload())), "sticky")
        XCTAssertEqual(BoardStyleTool.key(for: .table(TablePayload())), "table")
    }

    // MARK: Serialisierung

    func testCustomShapeAndNewFieldsSurviveCoding() throws {
        var payload = ShapePayload(kind: .custom)
        payload.path = Path(roundedRect: CGRect(x: 0, y: 0, width: 1, height: 1), cornerRadius: 0.1).description
        payload.textStyle = BoardTextStyle(bold: true)
        payload.text = "A"
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .shape(payload))
        let back = try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(back, item)
    }

    func testOldShapeDataLeavesNewFieldsNil() throws {
        let payload = try JSONDecoder().decode(ShapePayload.self, from: Data(#"{"kind":"rectangle"}"#.utf8))
        XCTAssertNil(payload.path)
        XCTAssertNil(payload.textStyle)
        XCTAssertNil(payload.text)
        XCTAssertNil(payload.cornerRadius)
    }

    // MARK: Diagrammformen

    func testOldShapeKindsStillDecodeAndNewOnesRoundTrip() throws {
        for kind in ["rectangle", "oval", "custom"] {
            let payload = try JSONDecoder().decode(ShapePayload.self, from: Data(#"{"kind":"\#(kind)"}"#.utf8))
            XCTAssertEqual(payload.kind.rawValue, kind)
            XCTAssertNil(payload.label, "alte Tafeln kennen keine Bedeutung")
            XCTAssertNil(payload.mark)
        }
        for kind in ShapePayload.Kind.allCases {
            let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10),
                                 content: .shape(ShapePayload(kind: kind, text: "x", textStyle: BoardTextStyle(top: true), label: "Bedeutung", mark: .cross)))
            XCTAssertEqual(try JSONDecoder().decode(BoardItem.self, from: JSONEncoder().encode(item)), item, kind.rawValue)
        }
    }

    func testTheLabelNamesTheShapeForTheModelAndAKindChangeDropsIt() {
        XCTAssertEqual(ShapePayload(kind: .diamond).name, "Raute")
        XCTAssertEqual(ShapePayload(kind: .diamond, label: "Entscheidung").summary(in: Board()), "Entscheidung")
        XCTAssertEqual(ShapePayload(kind: .diamond, text: "Vollständig?", label: "Entscheidung").summary(in: Board()), "Entscheidung „Vollständig?“")
        XCTAssertTrue(ShapePayload.Kind.allCases.allSatisfy { !$0.label.isEmpty })
    }

    /// Jede Form füllt ihren Rahmen und bleibt darin, auch verschoben; das Kombinieren nimmt sie über denselben Umriss.
    func testEveryOutlineFillsItsFrame() {
        let frame = CGRect(x: 10, y: 20, width: 160, height: 100)
        for kind in ShapePayload.Kind.allCases where kind != .custom {
            let bounds = ShapePayload(kind: kind).outline(in: frame).cgPath.boundingBoxOfPath
            XCTAssertEqual(bounds.minX, frame.minX, accuracy: 0.5, kind.rawValue)
            XCTAssertEqual(bounds.maxX, frame.maxX, accuracy: 0.5, kind.rawValue)
            XCTAssertEqual(bounds.minY, frame.minY, accuracy: 0.5, kind.rawValue)
            XCTAssertEqual(bounds.maxY, frame.maxY, accuracy: 1, kind.rawValue)
            XCTAssertTrue(ShapePayload(kind: kind).outline(in: frame).contains(CGPoint(x: frame.midX, y: frame.midY)), "\(kind.rawValue): die Mitte liegt innen")
        }
        let diamond = rect(0, 0, 100, 100)
        var decision = diamond
        decision.content = .shape(ShapePayload(kind: .diamond))
        XCTAssertFalse(ShapeCombine.worldPath(of: decision)?.contains(CGPoint(x: 45, y: 45)) ?? true, "die Ecke einer Raute ist leer")
        XCTAssertNotNil(ShapeCombine.combined([decision, rect(30, 0, 100, 100)], .union), "neue Formen kombinieren wie die alten")
    }

    func testMarksAndTheCylinderLipAreDrawnButNotPartOfTheOutline() {
        let frame = CGRect(x: 0, y: 0, width: 72, height: 72)
        XCTAssertTrue(ShapePayload(kind: .diamond).decoration(in: frame).isEmpty)
        XCTAssertFalse(ShapePayload(kind: .diamond, mark: .cross).decoration(in: frame).isEmpty)
        XCTAssertFalse(ShapePayload(kind: .cylinder).decoration(in: frame).isEmpty, "der vordere Rand des Deckels")
        let ring = ShapePayload(kind: .oval, mark: .ring).decoration(in: frame).cgPath.boundingBoxOfPath
        XCTAssertEqual(ring.width, 62, accuracy: 0.5, "der zweite Ring sitzt innen")
        XCTAssertEqual(ShapePayload(kind: .diamond, mark: .plus).outline(in: frame), ShapePayload(kind: .diamond).outline(in: frame))
    }

    func testOldSymbolDataLeavesLabelNil() throws {
        let payload = try JSONDecoder().decode(SymbolPayload.self, from: Data(#"{"systemName":"star"}"#.utf8))
        XCTAssertNil(payload.label)
        XCTAssertEqual(payload.systemName, "star")
    }
}
