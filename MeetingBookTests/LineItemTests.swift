import SwiftUI
import XCTest
@testable import MeetingBook

/// Paket D: Linien, Pfeile, Verbindungen und Diagramme. Die reine Geometrie in `LineGeometry`, das Mitlaufen in `LinePayload.follow`,
/// die Serialisierung alter Daten und die Verbindungstexte.
@MainActor
final class LineItemTests: XCTestCase {
    private func shape(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 100, _ kind: ShapePayload.Kind = .rectangle, text: String? = nil, rotation: Double = 0) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h), rotation: rotation, content: .shape(ShapePayload(kind: kind, text: text)))
    }

    private func line(_ start: UUID? = nil, _ end: UUID? = nil, _ startAnchor: LineAnchor? = nil, _ endAnchor: LineAnchor? = nil, center: CGPoint = .zero, size: CGSize = CGSize(width: 200, height: 8)) -> BoardItem {
        BoardItem(center: center, size: size, content: .line(LinePayload(startItem: start, endItem: end, startAnchor: startAnchor, endAnchor: endAnchor)))
    }

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 0.001, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, message, line: line)
    }

    private func payload(of item: BoardItem, line: UInt = #line) -> LinePayload {
        guard case .line(let payload) = item.content else { XCTFail("keine Linie", line: line); return LinePayload() }
        return payload
    }

    // MARK: Treffer auf dem Strich

    @MainActor
    func testTapUnderDiagonalLineSelectsShapeAndStrokeSelectsLine() {
        // Die Linie läuft von links oben nach rechts unten, ihr Rahmen deckt die Form rechts oben zu.
        let box = shape(100, -100, 80, 80)
        let diagonal = BoardItem(center: .zero, size: CGSize(width: 400, height: 400), content: .line(LinePayload(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1, y: 1))))
        let session = BoardSession(board: Board(items: [box, diagonal]))
        session.tap(at: CGPoint(x: 100, y: -100))
        XCTAssertEqual(session.selection, [box.id], "im Rahmen der Linie, aber weit vom Strich: die Form darunter")
        session.tap(at: CGPoint(x: 60, y: 50))
        XCTAssertEqual(session.selection, [diagonal.id], "nah am Strich greift der Finger die Linie")
        session.tap(at: CGPoint(x: -150, y: 150))
        XCTAssertTrue(session.selection.isEmpty, "leere Ecke des Rahmens: nichts")
    }

    @MainActor
    func testAngledCurvedAndLabelledLinesAreHitOnTheirTrace() {
        func line(_ routing: BoardLineStyle.Routing, label: String? = nil) -> BoardItem {
            BoardItem(center: .zero, size: CGSize(width: 400, height: 400), style: BoardStyle(line: BoardLineStyle(routing: routing)),
                      content: .line(LinePayload(start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1, y: 1), label: label)))
        }
        // Gewinkelt: über die Mitte, also senkrecht bei x = 0. Die Diagonale selbst ist leer.
        let angled = BoardSession(board: Board(items: [line(.angled)]))
        XCTAssertNotNil(angled.hit(at: CGPoint(x: 0, y: 100)))
        XCTAssertNil(angled.hit(at: CGPoint(x: 100, y: 100)))
        // Bogen: Der Scheitel liegt ein Zehntel der Länge neben der Sehne.
        let curved = BoardSession(board: Board(items: [line(.curved)]))
        XCTAssertNotNil(curved.hit(at: CGPoint(x: -40, y: 40)))
        XCTAssertNil(curved.hit(at: CGPoint(x: 60, y: -60)))
        // Die Beschriftung steht auf der Mitte und ist breiter als der Strich.
        let labelled = BoardSession(board: Board(items: [line(.straight, label: "ja")]))
        XCTAssertNotNil(labelled.hit(at: CGPoint(x: 30, y: 0)))
    }

    @MainActor
    func testFlatLineStaysEasyToGrab() {
        let flat = line(center: .zero, size: CGSize(width: 200, height: 8))
        let session = BoardSession(board: Board(items: [flat]))
        XCTAssertNotNil(session.hit(at: CGPoint(x: 50, y: 14)))
        XCTAssertNil(session.hit(at: CGPoint(x: 50, y: 40)))
    }

    // MARK: Anschlusspunkte

    func testAnchorPointSitsOnEverySide() {
        let item = shape(0, 0, 100, 50)
        assertEqual(LineGeometry.anchorPoint(of: item, .center), CGPoint(x: 0, y: 0))
        assertEqual(LineGeometry.anchorPoint(of: item, .top), CGPoint(x: 0, y: -25))
        assertEqual(LineGeometry.anchorPoint(of: item, .bottom), CGPoint(x: 0, y: 25))
        assertEqual(LineGeometry.anchorPoint(of: item, .left), CGPoint(x: -50, y: 0))
        assertEqual(LineGeometry.anchorPoint(of: item, .right), CGPoint(x: 50, y: 0))
    }

    func testAnchorPointTurnsWithTheObject() {
        // 90° im Uhrzeigersinn: die rechte Seite wandert nach unten.
        let item = shape(0, 0, 100, 50, rotation: .pi / 2)
        assertEqual(LineGeometry.anchorPoint(of: item, .right), CGPoint(x: 0, y: 50))
        assertEqual(LineGeometry.anchorPoint(of: item, .top), CGPoint(x: 25, y: 0))
    }

    /// Dreieck, Parallelogramm, Dokument und Blockpfeil erreichen ihren Rahmen nicht in jeder Seitenmitte.
    /// Der Anschluss sitzt dann auf der sichtbaren Kante, auf der Mittellinie des Rahmens, nicht daneben.
    func testSideAnchorsSitOnTheVisibleEdge() {
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 100, .triangle), .left), CGPoint(x: -25, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 100, .triangle), .right), CGPoint(x: 25, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 50, .parallelogram), .left), CGPoint(x: -40, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 100, .document), .bottom), CGPoint(x: 0, y: 43), accuracy: 0.5)
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 100, .arrow), .top), CGPoint(x: 0, y: -25), accuracy: 0.01)
        // Verschoben und 90° im Uhrzeigersinn gedreht: die rechte Schräge des Dreiecks zeigt nach unten.
        assertEqual(LineGeometry.anchorPoint(of: shape(200, 80, 100, 100, .triangle, rotation: .pi / 2), .right), CGPoint(x: 200, y: 105), accuracy: 0.01)
        // Die Mitte bleibt die Mitte des Rahmens.
        assertEqual(LineGeometry.anchorPoint(of: shape(0, 0, 100, 100, .triangle), .center), .zero)
    }

    /// Jede Grundform, jede Seite, schief und gedreht: Der Anschluss liegt auf dem Umriss und auf der Mittellinie des Rahmens.
    /// Das deckt auch die Formen, die den Rahmen von sich aus in den Seitenmitten berühren.
    func testEverySideAnchorOfEveryShapeLiesOnItsOutline() {
        for kind in ShapePayload.Kind.allCases where kind != .custom {
            let item = shape(40, -30, 180, 110, kind, rotation: 0.4)
            guard case .shape(let payload) = item.content else { return XCTFail("keine Form") }
            let edge = payload.outline(in: CGRect(x: -90, y: -55, width: 180, height: 110)).strokedPath(StrokeStyle(lineWidth: 1))
            for side in LineAnchor.sides {
                let local = item.box.local(LineGeometry.anchorPoint(of: item, side))
                XCTAssertTrue(edge.contains(local), "\(kind) \(side): \(local) liegt nicht auf dem Umriss")
                XCTAssertEqual(side == .top || side == .bottom ? local.x : local.y, 0, accuracy: 0.01, "\(kind) \(side): neben der Mittellinie")
            }
        }
    }

    /// Eigene Umrisse: Ein Energiesymbol trifft seine Kante. Ein Umriss, den die Mittellinie nicht trifft, und einer ohne Pfad
    /// behalten die Seitenmitte des Rahmens, damit kein Ende ins Unendliche gerät.
    func testCustomOutlinesAnchorOnTheirEdgeOrFallBackToTheFrame() {
        guard case .shape(let windrad, let size, _)? = ShapeLibrary.categories[4].entries.first?.content else { return XCTFail("Windrad fehlt") }
        let item = BoardItem(center: .zero, size: size, content: .shape(windrad))
        let edge = windrad.outline(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)).strokedPath(StrokeStyle(lineWidth: 1))
        for side in LineAnchor.sides { XCTAssertTrue(edge.contains(LineGeometry.anchorPoint(of: item, side)), "Windrad \(side)") }
        XCTAssertGreaterThan(LineGeometry.anchorPoint(of: item, .left).x, -size.width / 2 + 1, "die Seitenmitte des Rahmens liegt neben dem Rad")

        var corner = ShapePayload(kind: .custom)
        corner.path = Path(CGRect(x: 0, y: 0, width: 0.2, height: 0.2)).description
        let side = CGSize(width: 100, height: 100)
        assertEqual(LineGeometry.anchorPoint(of: BoardItem(center: .zero, size: side, content: .shape(corner)), .left), CGPoint(x: -50, y: 0))
        assertEqual(LineGeometry.anchorPoint(of: BoardItem(center: .zero, size: side, content: .shape(ShapePayload(kind: .custom))), .bottom), CGPoint(x: 0, y: 50))
    }

    /// Eine Kante des Umrisses genau auf der Mittellinie zählt mit ihrem äußeren Ende, gleich auf welcher Seite die Fläche liegt.
    /// Sonst liefe der Verbinder ein Stück auf der Kante entlang bis zur inneren Ecke.
    func testAnEdgeOnTheMidlineEndsAtItsOuterCorner() {
        // Blockpfeil mit halber Spitze: Die Rückkante der Spitze liegt auf der senkrechten Mittellinie.
        var half = ShapePayload(kind: .arrow)
        half.headLength = 0.5
        let arrow = BoardItem(center: .zero, size: CGSize(width: 160, height: 120), content: .shape(half))
        assertEqual(LineGeometry.anchorPoint(of: arrow, .top), CGPoint(x: 0, y: -60), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: arrow, .bottom), CGPoint(x: 0, y: 60), accuracy: 0.01)

        // Umspannwerk: Die Oberkante des Sockels liegt auf der waagerechten Mittellinie, seine Ecken bei 0,2 und 0,8 der Breite.
        guard case .shape(let station, _, _)? = ShapeLibrary.categories[4].entries.first(where: { $0.label == "Umspannwerk" })?.content else { return XCTFail("Umspannwerk fehlt") }
        for size in [CGSize(width: 120, height: 120), CGSize(width: 97, height: 131)] {
            let item = BoardItem(center: .zero, size: size, content: .shape(station))
            assertEqual(LineGeometry.anchorPoint(of: item, .left), CGPoint(x: -0.3 * size.width, y: 0), accuracy: 0.01, "\(size)")
            assertEqual(LineGeometry.anchorPoint(of: item, .right), CGPoint(x: 0.3 * size.width, y: 0), accuracy: 0.01, "\(size)")
        }

        // Ein L aus halber Spalte und halber Zeile in allen vier Lagen: An jeder Seitenmitte des Rahmens liegt eine Ecke, dort endet der Verbinder.
        for (column, row) in [(0.0, 0.0), (0.0, 0.5), (0.5, 0.0), (0.5, 0.5)] {
            var corner = ShapePayload(kind: .custom)
            corner.path = Path(CGRect(x: column, y: 0, width: 0.5, height: 1)).union(Path(CGRect(x: 0, y: row, width: 1, height: 0.5))).description
            let item = BoardItem(center: .zero, size: CGSize(width: 200, height: 200), content: .shape(corner))
            for side in LineAnchor.sides {
                assertEqual(LineGeometry.anchorPoint(of: item, side), CGPoint(x: side.outward.x * 100, y: side.outward.y * 100), accuracy: 0.01, "L \(column) \(row) \(side)")
            }
        }

        // Die Grenze nach der anderen Seite: Eine Kante sichtbar neben der Mittellinie, hier 5 pt bei 4000 pt, zählt nicht mit.
        // Der Verbinder endet an der Wand dahinter, nicht an der Ecke der Lasche.
        var tab = ShapePayload(kind: .custom)
        tab.path = Path(CGRect(x: 0, y: 0, width: 0.75, height: 1)).union(Path(CGRect(x: 0.75, y: 0.5 + 5.0 / 4000, width: 0.25, height: 0.125))).description
        let wide = BoardItem(center: .zero, size: CGSize(width: 4000, height: 4000), content: .shape(tab))
        assertEqual(LineGeometry.anchorPoint(of: wide, .right), CGPoint(x: 1000, y: 0), accuracy: 0.05)
    }

    /// Getrennte Teile: Es zählt die äußerste Kante. Ein Bild in einer Maske nimmt den Umriss der Maske, ohne Maske den Rahmen.
    func testSeparatePartsUseTheOutermostEdgeAndAMaskedImageUsesItsMask() {
        var parts = ShapePayload(kind: .custom)
        parts.path = Path(CGRect(x: 0.1, y: 0.4, width: 0.1, height: 0.2)).union(Path(CGRect(x: 0.7, y: 0.4, width: 0.2, height: 0.2))).description
        let side = CGSize(width: 100, height: 100)
        let item = BoardItem(center: .zero, size: side, content: .shape(parts))
        assertEqual(LineGeometry.anchorPoint(of: item, .left), CGPoint(x: -40, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: item, .right), CGPoint(x: 40, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: item, .top), CGPoint(x: 0, y: -50), "die senkrechte Mittellinie trifft keinen Teil")

        let masked = BoardItem(center: .zero, size: side, content: .image(ImagePayload(hash: "x", mask: .triangle)))
        assertEqual(LineGeometry.anchorPoint(of: masked, .left), CGPoint(x: -25, y: 0), accuracy: 0.01)
        assertEqual(LineGeometry.anchorPoint(of: BoardItem(center: .zero, size: side, content: .image(ImagePayload(hash: "x"))), .left), CGPoint(x: -50, y: 0))
        // Kreis im nicht quadratischen Rahmen: Gezeichnet wird der Kreis im kürzeren Maß, dort endet der Verbinder.
        let round = BoardItem(center: .zero, size: CGSize(width: 300, height: 200), content: .image(ImagePayload(hash: "x", mask: .circle)))
        assertEqual(LineGeometry.anchorPoint(of: round, .right), CGPoint(x: 100, y: 0))
        assertEqual(LineGeometry.anchorPoint(of: round, .top), CGPoint(x: 0, y: -100))
    }

    /// Ein L, das weit draußen auf der Tafel vereint wurde, trägt Rauschen im Pfad, und das wächst beim Vergrößern mit.
    /// Die Kante auf der Mittellinie zählt trotzdem: Der Anschluss bleibt an der äußeren Ecke.
    func testACombinedOutlineFarOutKeepsItsOuterCornerWhenEnlarged() throws {
        let bar = shape(-7345.25, -7345.25, 120, 40), block = shape(-7375.25, -7305.25, 60, 40)
        var joined = try XCTUnwrap(ShapeCombine.combined([bar, block], .union))
        XCTAssertEqual(joined.size.width, 120, accuracy: 0.01)
        XCTAssertEqual(joined.size.height, 80, accuracy: 0.01)
        for factor in [1.0, 2, 10] {
            joined.size = CGSize(width: 120 * factor, height: 80 * factor)
            assertEqual(LineGeometry.anchorPoint(of: joined, .bottom), CGPoint(x: joined.center.x, y: joined.center.y + 40 * factor), accuracy: 0.05, "Faktor \(factor)")
        }

        // Starkes Rauschen: eine kleine Form am Rand der Fläche, aus der ein Viertel abgezogen wurde, hundertfach vergrößert.
        // Hält das Spiel fest: Mit einem Fünftel davon (0,0001 statt 0,0005) springt dieser Anschluss rechts an die innere Ecke.
        let whole = shape(-8836.21, 8988.06, 8.67, 8.66), bite = shape(-8836.21 + 8.67 / 2, 8988.06 + 8.66 / 2, 8.67, 8.66)
        var cut = try XCTUnwrap(ShapeCombine.combined([whole, bite], .subtract))
        cut.size = CGSize(width: cut.size.width * 100, height: cut.size.height * 100)
        XCTAssertEqual(LineGeometry.anchorPoint(of: cut, .right).x, cut.center.x + cut.size.width / 2, accuracy: 0.5)
        XCTAssertEqual(LineGeometry.anchorPoint(of: cut, .bottom).y, cut.center.y + cut.size.height / 2, accuracy: 0.5)
    }

    func testAnchorFacingChoosesTheSideTowardThePoint() {
        let box = shape(0, 0, 100, 50).box
        XCTAssertEqual(LineGeometry.anchorFacing(box, toward: CGPoint(x: 500, y: 0)), .right)
        XCTAssertEqual(LineGeometry.anchorFacing(box, toward: CGPoint(x: -500, y: 0)), .left)
        XCTAssertEqual(LineGeometry.anchorFacing(box, toward: CGPoint(x: 0, y: 500)), .bottom)
        XCTAssertEqual(LineGeometry.anchorFacing(box, toward: CGPoint(x: 0, y: -500)), .top)
        // Gedreht: Welt-unten liegt in den eigenen Koordinaten rechts.
        let turned = shape(0, 0, 100, 50, rotation: .pi / 2).box
        XCTAssertEqual(LineGeometry.anchorFacing(turned, toward: CGPoint(x: 0, y: 500)), .right)
    }

    /// Beim Loslassen eines Endes zählt der Finger, nicht die Lage des anderen Endes: Mitte und abgewandte Seiten sind wählbar.
    func testNearestAnchorLetsTheDropChooseTheMiddleOrAnySide() {
        let item = shape(0, 0, 160, 120)
        XCTAssertEqual(LineGeometry.nearestAnchor(item, to: CGPoint(x: 10, y: -8)), .center)
        XCTAssertEqual(LineGeometry.nearestAnchor(item, to: CGPoint(x: 70, y: 12)), .right)
        XCTAssertEqual(LineGeometry.nearestAnchor(item, to: CGPoint(x: -75, y: -20)), .left, "auch die Seite, die vom anderen Ende weg zeigt")
        XCTAssertEqual(LineGeometry.nearestAnchor(item, to: CGPoint(x: 20, y: -55)), .top)
        XCTAssertEqual(LineGeometry.nearestAnchor(item, to: CGPoint(x: -5, y: 64)), .bottom, "knapp außerhalb zählt noch")
        // Gedreht: Welt-unten ist die rechte Seite des Objekts.
        let turned = shape(0, 0, 100, 50, rotation: .pi / 2)
        XCTAssertEqual(LineGeometry.nearestAnchor(turned, to: CGPoint(x: 0, y: 45)), .right)
        XCTAssertEqual(LineGeometry.nearestAnchor(turned, to: CGPoint(x: 3, y: 4)), .center)
        // Am Dreieck zählt die sichtbare Kante: Wer auf der linken Schräge loslässt, bekommt links. Am Rahmen gemessen wäre die Mitte näher.
        XCTAssertEqual(LineGeometry.nearestAnchor(shape(0, 0, 100, 100, .triangle), to: CGPoint(x: -24, y: 2)), .left)
    }

    // MARK: Rahmen aus zwei Enden

    func testFrameSpansTheEndsAndRecoversThemExactly() {
        for (head, tail) in [(CGPoint(x: -30, y: -40), CGPoint(x: 70, y: 60)), (CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0)), (CGPoint(x: 10, y: -50), CGPoint(x: 10, y: 50))] {
            let frame = LineGeometry.frame(from: head, to: tail)
            let box = BoardGeometry.Box(center: frame.center, size: frame.size, rotation: 0)
            assertEqual(box.world(LineGeometry.local(frame.start, in: frame.size)), head, "Anfang zurückgerechnet")
            assertEqual(box.world(LineGeometry.local(frame.end, in: frame.size)), tail, "Ende zurückgerechnet")
            XCTAssertGreaterThanOrEqual(frame.size.width, BoardGeometry.minimumSide, "nie flacher als greifbar")
            XCTAssertGreaterThanOrEqual(frame.size.height, BoardGeometry.minimumSide)
        }
    }

    func testRouteAngledRunsThroughTheMiddle() {
        XCTAssertEqual(LineGeometry.route(from: .zero, to: CGPoint(x: 100, y: 40), routing: .straight).count, 2)
        let angled = LineGeometry.route(from: .zero, to: CGPoint(x: 100, y: 40), routing: .angled)
        XCTAssertEqual(angled, [CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 40), CGPoint(x: 100, y: 40)])
    }

    func testFanDistributesEquallyAlongTheArrow() {
        let points = LineGeometry.fan(from: shape(0, 0, 100, 100).box, side: .right, count: 3, reach: 240, spread: 170)
        XCTAssertEqual(points.count, 3)
        XCTAssertTrue(points.allSatisfy { abs($0.x - 290) < 0.001 }, "alle gleich weit nach außen")
        XCTAssertEqual(points.map(\.y), [-170, 0, 170], "um die Achse zentriert und gleich verteilt")
    }

    func testTargetSkipsLinesAndTheExcludedAndFindsTheShapeBelow() {
        let box = shape(0, 0, 100, 100)
        let ln = line(center: .zero, size: CGSize(width: 100, height: 100)) // liegt oben, sein Rahmen deckt (0,0)
        let board = Board(items: [box, ln])
        XCTAssertEqual(LineGeometry.target(in: board, at: .zero, tolerance: 8, excluding: [ln.id])?.id, box.id, "nicht die eigene Linie, die Form darunter")
        XCTAssertNil(LineGeometry.target(in: board, at: CGPoint(x: 800, y: 800), tolerance: 8, excluding: [ln.id]), "ins Leere trifft nichts")
        XCTAssertNil(LineGeometry.target(in: board, at: .zero, tolerance: 8, excluding: [ln.id, box.id]), "ein ausgeschlossenes Objekt zählt nicht")
    }

    // MARK: Verbindungstext

    func testConnectionReadsAToBAndSummaryStepsAside() {
        let from = shape(0, 0, text: "Antrag"), to = shape(0, 200, 100, 100, .oval, text: "Bescheid")
        let connected = line(from.id, to.id)
        let board = Board(items: [from, to, connected])
        XCTAssertEqual(payload(of: connected).connection(in: board), "Rechteck „Antrag“ → Oval „Bescheid“")
        XCTAssertNil(payload(of: connected).summary(in: board), "eine Verbindung steht im eigenen Abschnitt")
        let free = line()
        XCTAssertNil(payload(of: free).connection(in: Board()))
        XCTAssertEqual(payload(of: free).summary(in: Board()), "Linie")
    }

    /// Richtung aus den Spitzen, die Beschriftung dahinter. Die Spitzen liegen im Stil, die Payload findet ihr Objekt selbst.
    func testConnectionReadsTheArrowDirectionAndTheLabel() {
        let from = shape(0, 0, text: "A"), to = shape(300, 0, text: "B")
        func words(_ arrows: BoardLineStyle.Arrows, label: String? = nil) -> String? {
            let line = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), style: BoardStyle(line: BoardLineStyle(arrows: arrows)),
                                 content: .line(LinePayload(startItem: from.id, endItem: to.id, label: label)))
            return payload(of: line).connection(in: Board(items: [from, to, line]))
        }
        XCTAssertEqual(words(.end), "Rechteck „A“ → Rechteck „B“")
        XCTAssertEqual(words(.start), "Rechteck „B“ → Rechteck „A“", "die Spitze am Anfang dreht die Richtung")
        XCTAssertEqual(words(.both), "Rechteck „A“ ↔ Rechteck „B“")
        XCTAssertEqual(words(.end, label: "ja"), "Rechteck „A“ → Rechteck „B“ „ja“")
        XCTAssertEqual(LinePayload(label: "später").summary(in: Board()), "Linie „später“", "eine freie Linie trägt ihre Beschriftung selbst")
    }

    func testRouteAngledRunsDownFirstWhenTheLineLeavesAtTheBottom() {
        let route = LineGeometry.route(from: .zero, to: CGPoint(x: 100, y: 40), routing: .angled, vertical: true)
        XCTAssertEqual(route, [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 20), CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 40)])
    }

    func testStartArrowAndLabelSurviveCodingAndOldDataLeavesThemOut() throws {
        let style = BoardLineStyle(arrows: .start, dash: .dotted, routing: .angled)
        XCTAssertEqual(try JSONDecoder().decode(BoardLineStyle.self, from: JSONEncoder().encode(style)), style)
        let labelled = LinePayload(startItem: UUID(), label: "nein")
        XCTAssertEqual(try JSONDecoder().decode(LinePayload.self, from: JSONEncoder().encode(labelled)), labelled)
        XCTAssertNil(try JSONDecoder().decode(LinePayload.self, from: Data("{\"start\":[0,0.5],\"end\":[1,0.5]}".utf8)).label)
    }

    func testConnectionNeedsBothEnds() {
        let from = shape(0, 0)
        let half = line(from.id, UUID())
        XCTAssertNil(payload(of: half).connection(in: Board(items: [from])), "ein gelöschtes Ziel ist keine Verbindung")
    }

    // MARK: Mitlaufen

    func testAFreeLineDoesNotMoveWhenTheBoardChanges() {
        var board = Board(items: [line(), shape(0, 0)])
        let before = board
        LinePayload.follow(in: &board)
        XCTAssertEqual(board, before, "ohne Verbindung rührt follow nichts an")
    }

    func testAConnectedLineSitsOnTheAnchorsAndFollowsAMove() {
        let a = shape(0, 0), b = shape(300, 0)
        var board = Board(items: [a, b, line(a.id, b.id, .right, .left)])
        LinePayload.follow(in: &board)
        assertEqual(board.items[2].center, CGPoint(x: 150, y: 0))
        assertEqual(LineGeometry.anchorPoint(of: board.items[2], .center), CGPoint(x: 150, y: 0)) // Mitte der Spanne
        XCTAssertEqual(board.items[2].size, CGSize(width: 200, height: BoardGeometry.minimumSide))
        // Das Ende steckt auf dem rechten Rand von a und dem linken von b.
        let pl = payload(of: board.items[2])
        let box = board.items[2].box
        assertEqual(box.world(LineGeometry.local(pl.start, in: box.size)), CGPoint(x: 50, y: 0))
        assertEqual(box.world(LineGeometry.local(pl.end, in: box.size)), CGPoint(x: 250, y: 0))
        board.update(a.id) { $0.center = CGPoint(x: 0, y: 100) }
        LinePayload.follow(in: &board)
        let moved = board.items[2].box
        let movedPayload = payload(of: board.items[2])
        assertEqual(moved.world(LineGeometry.local(movedPayload.start, in: moved.size)), CGPoint(x: 50, y: 100), "der Anfang folgt a")
        assertEqual(moved.world(LineGeometry.local(movedPayload.end, in: moved.size)), CGPoint(x: 250, y: 0), "das Ende bleibt an b")
    }

    func testFollowIsIdempotent() {
        let a = shape(-120, 40), b = shape(90, -60)
        var once = Board(items: [a, b, line(a.id, b.id, .right, .top)])
        LinePayload.follow(in: &once)
        var twice = once
        LinePayload.follow(in: &twice)
        XCTAssertEqual(once, twice, "zweimal folgen ändert nichts mehr")
    }

    func testOnlyOneEndAttachedKeepsTheFreeEndInPlace() {
        let a = shape(0, 0)
        var board = Board(items: [a, line(a.id, nil, .right, nil, center: CGPoint(x: 150, y: 0), size: CGSize(width: 200, height: 8))])
        LinePayload.follow(in: &board)
        let box = board.items[1].box
        let pl = payload(of: board.items[1])
        assertEqual(box.world(LineGeometry.local(pl.end, in: box.size)), CGPoint(x: 250, y: 0), "das freie Ende bleibt, wo es lag")
        board.update(a.id) { $0.center = CGPoint(x: 0, y: 80) }
        LinePayload.follow(in: &board)
        let moved = board.items[1].box
        let movedPayload = payload(of: board.items[1])
        assertEqual(moved.world(LineGeometry.local(movedPayload.start, in: moved.size)), CGPoint(x: 50, y: 80))
        assertEqual(moved.world(LineGeometry.local(movedPayload.end, in: moved.size)), CGPoint(x: 250, y: 0), "das freie Ende rührt sich nicht")
    }

    func testDeletingAnObjectDetachesTheEndButKeepsTheLine() {
        let a = shape(0, 0), b = shape(300, 0)
        var board = Board(items: [a, b, line(a.id, b.id, .right, .left)])
        LinePayload.follow(in: &board)
        board.remove([b.id])
        LinePayload.follow(in: &board)
        let pl = payload(of: board.items.first { if case .line = $0.content { return true } else { return false } }!)
        XCTAssertNil(pl.endItem, "das Ende löst sich vom gelöschten Objekt")
        XCTAssertNil(pl.endAnchor)
        XCTAssertNotNil(pl.startItem, "das andere Ende bleibt verbunden")
    }

    func testBothEndsOnTheSameObjectDoesNotCrash() {
        let a = shape(10, 20)
        var board = Board(items: [a, line(a.id, a.id, .center, .center)])
        LinePayload.follow(in: &board)
        assertEqual(board.items[1].center, CGPoint(x: 10, y: 20))
        XCTAssertEqual(board.items[1].size, CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide))
    }

    @MainActor
    func testFollowRunsThroughTheSessionWhenAnObjectMoves() {
        let a = shape(0, 0), b = shape(300, 0)
        let connected = line(a.id, b.id, .right, .left)
        let session = BoardSession(board: Board(items: [a, b, connected]))
        session.select([a.id])
        session.previewMove(by: CGSize(width: 0, height: 120))
        session.commit()
        let moved = session.board.item(connected.id)!
        let pl = payload(of: moved)
        assertEqual(moved.box.world(LineGeometry.local(pl.start, in: moved.size)), CGPoint(x: 50, y: 120), "die Linie folgt dem verschobenen Objekt")
        XCTAssertEqual(session.history.past.count, 1, "ein Schritt Rückgängig, nicht zwei")
    }

    // MARK: Kopieren

    func testRemappedFollowsTheCopiedEndsAndKeepsTheAnchors() {
        let oldStart = UUID(), oldEnd = UUID(), newStart = UUID(), newEnd = UUID()
        var payload = LinePayload(startItem: oldStart, endItem: oldEnd, startAnchor: .right, endAnchor: .left)
        payload = payload.remapped([oldStart: newStart, oldEnd: newEnd])
        XCTAssertEqual(payload.startItem, newStart)
        XCTAssertEqual(payload.endItem, newEnd)
        XCTAssertEqual(payload.startAnchor, .right, "die Anschlusspunkte bleiben")
        XCTAssertEqual(payload.endAnchor, .left)
        // Ein nicht mitgenommenes Ende bleibt auf dem alten Objekt.
        let loose = LinePayload(startItem: oldStart, endItem: UUID()).remapped([oldStart: newStart])
        XCTAssertEqual(loose.startItem, newStart)
    }

    // MARK: Serialisierung alter Daten

    func testOldLineStyleStaysReadable() throws {
        let decoder = JSONDecoder()
        let empty = try decoder.decode(BoardLineStyle.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, BoardLineStyle(arrows: .none, dash: .solid, routing: .straight), "ein leeres Objekt sind die Standardwerte")
        let partial = try decoder.decode(BoardLineStyle.self, from: Data("{\"arrows\":\"end\"}".utf8))
        XCTAssertEqual(partial, BoardLineStyle(arrows: .end, dash: .solid, routing: .straight))
    }

    func testLineStyleRoundTrips() throws {
        let style = BoardLineStyle(arrows: .both, dash: .dashed, routing: .curved)
        let data = try JSONEncoder().encode(style)
        XCTAssertEqual(try JSONDecoder().decode(BoardLineStyle.self, from: data), style)
    }

    func testOldLinePayloadWithoutAnchorsDecodes() throws {
        let json = "{\"start\":[0,0.5],\"end\":[1,0.5]}"
        let payload = try JSONDecoder().decode(LinePayload.self, from: Data(json.utf8))
        XCTAssertNil(payload.startAnchor)
        XCTAssertNil(payload.endAnchor)
        XCTAssertNil(payload.startItem)
        assertEqual(payload.start, CGPoint(x: 0, y: 0.5))
    }

    func testAnOldBoardWithALineAndEmptyStyleStaysReadable() throws {
        let id = UUID().uuidString
        let json = """
        {"items":[{"id":"\(id)","center":[0,0],"size":[200,8],"rotation":0,"locked":false,"opacity":1,
         "style":{"lineWidth":2,"line":{}},"content":{"line":{"_0":{"start":[0,0.5],"end":[1,0.5]}}}}],
         "scenes":[],"settings":{"showsGrid":false,"snapsToGrid":false,"showsGuides":true,"darkSurface":false,"styleDefaults":{}}}
        """
        let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
        XCTAssertEqual(board.items[0].style.line, BoardLineStyle(), "das leere Linienstil-Objekt wird zum Standard")
        guard case .line(let payload) = board.items[0].content else { return XCTFail("keine Linie") }
        XCTAssertNil(payload.startItem)
    }

    // MARK: Griffe

    func testALineHidesItsFrameHandlesAndHasNoPayloadHandles() {
        let item = line()
        XCTAssertTrue(item.content.payload.hidesFrameHandles, "eine Linie hat nur ihre Enden")
        XCTAssertFalse(item.content.payload.keepsAspect)
        XCTAssertTrue(item.content.payload.handles(of: item, zoom: 1).isEmpty, "die Enden zeichnet die Auswahlebene, nicht die Griffebene")
    }
}
