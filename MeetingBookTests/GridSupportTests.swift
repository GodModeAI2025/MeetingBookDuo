import CoreGraphics
import XCTest
@testable import MeetingBook

/// Paket R: Raster-Geometrie, Einrasten beim Verschieben und Skalieren, Hilfslinien-Berechnung. Alles rein, ohne UI.
final class GridSupportTests: XCTestCase {
    private typealias Box = BoardGeometry.Box
    private let base = CGRect(x: 0, y: 0, width: 100, height: 50) // minX0 midX50 maxX100, minY0 midY25 maxY50

    // MARK: Rastergeometrie

    func testNearestGridLandsOnTheDotsAndIsIdempotent() {
        // Die Punkte liegen auf der Kachelmitte: ..., -10, 10, 30, 50, ...
        XCTAssertEqual(BoardSnap.nearestGrid(10), 10, accuracy: 0.001)
        XCTAssertEqual(BoardSnap.nearestGrid(11), 10, accuracy: 0.001)
        XCTAssertEqual(BoardSnap.nearestGrid(25), 30, accuracy: 0.001)
        XCTAssertEqual(BoardSnap.nearestGrid(-5), -10, accuracy: 0.001)
        for value in [0.0, 7.0, 33.0, -41.0] as [CGFloat] {
            XCTAssertEqual(BoardSnap.nearestGrid(BoardSnap.nearestGrid(value)), BoardSnap.nearestGrid(value), accuracy: 0.001)
        }
    }

    // MARK: Verschieben

    func testMoveWithoutGridOrGuidesKeepsTheDelta() {
        let delta = CGSize(width: 7, height: 3)
        XCTAssertEqual(BoardSnap.snappedDelta(delta, selection: base, targets: [], grid: false, magnetKinds: []), delta)
    }

    func testGridMoveSnapsAReferenceOntoThePattern() {
        let result = BoardSnap.snappedDelta(CGSize(width: 1, height: 1), selection: CGRect(x: 2, y: 2, width: 64, height: 44), targets: [], grid: true, magnetKinds: [])
        let moved = CGRect(x: 2, y: 2, width: 64, height: 44).offsetBy(dx: result.width, dy: result.height)
        XCTAssertTrue([moved.minX, moved.midX, moved.maxX].contains { abs(BoardSnap.nearestGrid($0) - $0) < 0.001 }, "eine x-Bezugslinie sitzt auf dem Raster")
        XCTAssertTrue([moved.minY, moved.midY, moved.maxY].contains { abs(BoardSnap.nearestGrid($0) - $0) < 0.001 }, "eine y-Bezugslinie sitzt auf dem Raster")
    }

    func testEdgeMagnetPullsToANeighbourEdge() {
        let target = CGRect(x: 105, y: 0, width: 100, height: 50) // minX 105
        // maxX 100 + Zug 3 = 103, zwei Punkte von der Nachbarkante 105 entfernt: Magnet zieht an.
        let result = BoardSnap.snappedDelta(CGSize(width: 3, height: 0), selection: base, targets: [target], grid: false, magnetKinds: [.edge])
        XCTAssertEqual(result.width, 5, accuracy: 0.001, "maxX rastet auf 105")
    }

    func testCenterMagnetAlignsTheCentres() {
        let target = CGRect(x: -2, y: 400, width: 100, height: 50) // midX 48, weit weg in y
        let result = BoardSnap.snappedDelta(.zero, selection: base, targets: [target], grid: false, magnetKinds: [.center])
        XCTAssertEqual(result.width, -2, accuracy: 0.001, "Mitte 50 rastet auf 48, unabhängig vom y-Abstand")
    }

    func testCenterKindDoesNotMagnetiseEdges() {
        let target = CGRect(x: 105, y: 0, width: 100, height: 50)
        XCTAssertEqual(BoardSnap.snappedDelta(CGSize(width: 3, height: 0), selection: base, targets: [target], grid: false, magnetKinds: [.center]).width, 3, accuracy: 0.001)
    }

    func testTheNearerOfGridAndMagnetWins() {
        let selection = CGRect(x: 1, y: 0, width: 100, height: 50) // midX 51, maxX 101
        let gridOnly = BoardSnap.snappedDelta(.zero, selection: selection, targets: [], grid: true, magnetKinds: [])
        XCTAssertEqual(gridOnly.width, -1, accuracy: 0.001, "ohne Nachbar rastet die Mitte 51 aufs Raster 50")
        let target = CGRect(x: 101, y: 0, width: 50, height: 50) // minX 101 == maxX der Auswahl
        let both = BoardSnap.snappedDelta(.zero, selection: selection, targets: [target], grid: true, magnetKinds: [.edge])
        XCTAssertEqual(both.width, 0, accuracy: 0.001, "die Kante liegt schon am Nachbarn, näher als das Raster")
    }

    // MARK: Skalieren

    func testResizeSnapsTheMovingEdgeAndKeepsTheAnchor() {
        let box = Box(center: CGPoint(x: 49, y: 110), size: CGSize(width: 90, height: 48)) // minX4 maxX94, minY86 maxY134
        let result = BoardSnap.snappedResize(box, handle: .bottomRight)
        XCTAssertEqual(result.size.width, 86, accuracy: 0.001, "maxX 94 rastet auf 90")
        XCTAssertEqual(result.size.height, 44, accuracy: 0.001, "maxY 134 rastet auf 130")
        XCTAssertEqual(result.center.x - result.size.width / 2, 4, accuracy: 0.001, "linke Kante bleibt stehen")
        XCTAssertEqual(result.center.y - result.size.height / 2, 86, accuracy: 0.001, "obere Kante bleibt stehen")
    }

    func testResizeKeepsTheBoxWhenSnappingWouldFallBelowTheMinimum() {
        let tiny = Box(center: CGPoint(x: 9, y: 0), size: CGSize(width: 10, height: 40)) // maxX 14 -> Raster 10, Rest 6 < minimumSide
        XCTAssertEqual(BoardSnap.snappedResize(tiny, handle: .right).size.width, 10, accuracy: 0.001)
    }

    func testResizeLeavesRotatedBoxesAlone() {
        let turned = Box(center: .zero, size: CGSize(width: 90, height: 48), rotation: 0.3)
        XCTAssertEqual(BoardSnap.snappedResize(turned, handle: .bottomRight), turned)
    }

    // MARK: Hilfslinien

    func testCenterAlignmentGivesACenterGuide() {
        let target = CGRect(x: 0, y: 200, width: 100, height: 50) // gleiche midX, gleiche Kanten
        let guides = BoardGuides.guides(selection: base, targets: [target], kinds: [.center, .edge, .distance])
        XCTAssertEqual(guides.filter { $0.kind == .center }.count, 1)
        XCTAssertTrue(guides.contains { $0.kind == .center && abs($0.from.x - 50) < 0.001 && abs($0.to.x - 50) < 0.001 })
        XCTAssertEqual(guides.filter { $0.kind == .edge }.count, 2, "beide Kanten decken sich auch")
    }

    func testGuideKindsGateWhichLinesAppear() {
        let target = CGRect(x: 0, y: 200, width: 100, height: 50)
        XCTAssertEqual(BoardGuides.guides(selection: base, targets: [target], kinds: [.center]).map(\.kind), [.center])
        XCTAssertTrue(BoardGuides.guides(selection: base, targets: [target], kinds: [.edge]).allSatisfy { $0.kind == .edge })
        XCTAssertEqual(BoardGuides.guides(selection: base, targets: [target], kinds: [.edge]).count, 2)
    }

    func testNoAlignmentGivesNoGuides() {
        let apart = CGRect(x: 1000, y: 1000, width: 100, height: 50)
        XCTAssertTrue(BoardGuides.guides(selection: base, targets: [apart], kinds: [.center, .edge, .distance]).isEmpty)
    }

    func testEqualGapsGiveTwoDistanceGuides() {
        let left = CGRect(x: -100, y: 0, width: 50, height: 50) // maxX -50, Lücke 50
        let right = CGRect(x: 150, y: 0, width: 50, height: 50) // minX 150, Lücke 50
        let guides = BoardGuides.guides(selection: base, targets: [left, right], kinds: [.distance])
        XCTAssertEqual(guides.count, 2)
        XCTAssertTrue(guides.allSatisfy { $0.kind == .distance })
    }

    func testUnequalGapsGiveNoDistanceGuide() {
        let left = CGRect(x: -100, y: 0, width: 50, height: 50) // Lücke 50
        let right = CGRect(x: 160, y: 0, width: 50, height: 50) // Lücke 60
        XCTAssertTrue(BoardGuides.guides(selection: base, targets: [left, right], kinds: [.distance]).isEmpty)
    }

    // MARK: Schalter der Arten

    func testGuideKindsDefaultOnAndRespectStoredFlags() {
        let name = "tafel-raster-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(GuideKinds.enabled(defaults), [.center, .edge, .distance], "fehlender Schlüssel heißt an")
        defaults.set(false, forKey: GuideKinds.centerKey)
        XCTAssertEqual(GuideKinds.enabled(defaults), [.edge, .distance])
        defaults.set(true, forKey: GuideKinds.centerKey)
        defaults.set(false, forKey: GuideKinds.edgeKey)
        defaults.set(false, forKey: GuideKinds.distanceKey)
        XCTAssertEqual(GuideKinds.enabled(defaults), [.center])
    }

    // MARK: Nahtstelle zum Kern

    @MainActor
    func testWiredMoveRespectsTheSettings() {
        var board = Board(items: [BoardItem(center: .zero, size: CGSize(width: 100, height: 50), content: .shape(ShapePayload()))])
        let boxes = board.items.map(\.box)
        board.settings.snapsToGrid = false
        board.settings.showsGuides = false
        XCTAssertEqual(BoardSnap.move(CGSize(width: 7, height: 0), boxes: boxes, in: board).width, 7, accuracy: 0.001, "ohne Schalter kein Einrasten")
        board.settings.snapsToGrid = true
        let snapped = BoardSnap.move(CGSize(width: 7, height: 0), boxes: boxes, in: board)
        let moved = CGRect(x: -50, y: -25, width: 100, height: 50).offsetBy(dx: snapped.width, dy: 0)
        XCTAssertTrue([moved.minX, moved.midX, moved.maxX].contains { abs(BoardSnap.nearestGrid($0) - $0) < 0.001 }, "mit Rasterschalter rastet eine Kante ein")
    }

    @MainActor
    func testLinesAreNotMagnetTargets() {
        // Eine Linie liegt mit ihrer Kante genau auf der rechten Kante des Objekts (so hängt ein Verbinder). Zählte sie
        // als Ziel, würde das Objekt beim Ziehen an ihr kleben; sie muss ausgenommen sein.
        let shape = BoardItem(center: .zero, size: CGSize(width: 100, height: 50), content: .shape(ShapePayload()))
        let line = BoardItem(center: CGPoint(x: 100, y: 0), size: CGSize(width: 100, height: 8), content: .line(LinePayload()))
        var board = Board(items: [shape, line])
        board.settings.showsGuides = true
        board.settings.snapsToGrid = false
        XCTAssertEqual(BoardSnap.move(CGSize(width: 3, height: 0), boxes: [shape.box], in: board).width, 3, accuracy: 0.001,
                       "die Linie darf das Objekt nicht festhalten")
    }
}
