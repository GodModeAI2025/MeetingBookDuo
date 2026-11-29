import XCTest
@testable import MeetingBook

/// Die Rechnungen der Tafel ohne UI.
final class BoardGeometryTests: XCTestCase {
    private typealias Box = BoardGeometry.Box
    private let eighth = Double.pi / 4

    private func assertEqual(_ a: CGPoint, _ b: CGPoint, accuracy: CGFloat = 0.001, _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(a.x, b.x, accuracy: accuracy, message, line: line)
        XCTAssertEqual(a.y, b.y, accuracy: accuracy, message, line: line)
    }

    private func item(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat = 100, _ h: CGFloat = 50, rotation: Double = 0) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: w, height: h), rotation: rotation, content: .shape(ShapePayload()))
    }

    // MARK: Koordinaten

    func testBoardOriginIsTheMiddleOfTheSurface() {
        assertEqual(BoardGeometry.surface(.zero), CGPoint(x: 10_000, y: 10_000))
        assertEqual(BoardGeometry.board(surface: CGPoint(x: 10_000, y: 10_000)), .zero)
    }

    func testContentAndViewCoordinatesRoundTripAtEveryZoom() {
        let point = CGPoint(x: -321, y: 87)
        for zoom in [0.1, 0.5, 1, 2.5, 4] as [CGFloat] {
            let offset = CGPoint(x: 1234, y: 987)
            let view = BoardGeometry.view(point, zoom: zoom, offset: offset)
            assertEqual(BoardGeometry.board(view: view, zoom: zoom, offset: offset), point)
            let content = CGPoint(x: view.x + offset.x, y: view.y + offset.y)
            assertEqual(BoardGeometry.board(content: content, zoom: zoom), point)
        }
    }

    func testViewScalesWithZoomLikeThePaperTransform() {
        // Das Papier skaliert um die Ecke der Fläche: 10 Punkte auf der Tafel sind bei 400 % 40 Punkte im Fenster.
        let a = BoardGeometry.view(.zero, zoom: 4, offset: CGPoint(x: 39_900, y: 39_900))
        let b = BoardGeometry.view(CGPoint(x: 10, y: 0), zoom: 4, offset: CGPoint(x: 39_900, y: 39_900))
        XCTAssertEqual(b.x - a.x, 40, accuracy: 0.001)
        assertEqual(a, CGPoint(x: 100, y: 100))
    }

    func testClampKeepsPointsOnTheSurface() {
        assertEqual(BoardGeometry.clampedToSurface(CGPoint(x: 99_000, y: -99_000)), CGPoint(x: 10_000, y: -10_000))
        assertEqual(BoardGeometry.clampedToSurface(CGPoint(x: 5, y: 6)), CGPoint(x: 5, y: 6))
    }

    func testVisibleRectAndOffsetAreInverse() {
        let size = CGSize(width: 466, height: 678)
        for zoom in [0.1, 1, 4] as [CGFloat] {
            let offset = BoardGeometry.offset(center: CGPoint(x: 120, y: -40), zoom: zoom, size: size)
            let rect = BoardGeometry.visibleRect(zoom: zoom, offset: offset, size: size)
            assertEqual(CGPoint(x: rect.midX, y: rect.midY), CGPoint(x: 120, y: -40), accuracy: 0.01)
            XCTAssertEqual(rect.width, size.width / zoom, accuracy: 0.001)
        }
    }

    func testOffsetStaysInsideTheSurface() {
        let size = CGSize(width: 466, height: 678)
        let far = BoardGeometry.offset(center: CGPoint(x: -99_000, y: 99_000), zoom: 1, size: size)
        XCTAssertEqual(far.x, 0)
        XCTAssertEqual(far.y, BoardGeometry.side - size.height)
    }

    // MARK: Box

    func testWorldAndLocalRoundTripInRotation() {
        let box = Box(center: CGPoint(x: 30, y: -20), size: CGSize(width: 100, height: 50), rotation: 0.7)
        let local = CGPoint(x: 12, y: -8)
        assertEqual(box.local(box.world(local)), local)
    }

    func testCornersOfARotatedBox() {
        let box = Box(center: .zero, size: CGSize(width: 2, height: 2), rotation: eighth)
        let root2 = CGFloat(2).squareRoot()
        assertEqual(box.corners[0], CGPoint(x: 0, y: -root2))
        assertEqual(box.corners[1], CGPoint(x: root2, y: 0))
    }

    func testContainsInARotatedBoxWithTolerance() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 20), rotation: eighth)
        let onLongAxis = BoardGeometry.turned(CGPoint(x: 45, y: 0), by: eighth)
        XCTAssertTrue(box.contains(onLongAxis))
        // Ungedreht läge dieser Punkt im Rechteck, gedreht nicht.
        XCTAssertFalse(box.contains(CGPoint(x: 45, y: 0)))
        let justOutside = BoardGeometry.turned(CGPoint(x: 0, y: 14), by: eighth)
        XCTAssertFalse(box.contains(justOutside))
        XCTAssertTrue(box.contains(justOutside, tolerance: 5))
    }

    func testTurnedQuarter() {
        assertEqual(BoardGeometry.turned(CGPoint(x: 1, y: 0), by: .pi / 2), CGPoint(x: 0, y: 1))
    }

    // MARK: Treffer

    func testHitTakesTheTopmostItem() {
        let under = item(0, 0), over = item(10, 0)
        XCTAssertEqual(BoardGeometry.hit([under, over], at: CGPoint(x: 5, y: 0))?.id, over.id)
        XCTAssertEqual(BoardGeometry.hit([over, under], at: CGPoint(x: 5, y: 0))?.id, under.id)
        XCTAssertNil(BoardGeometry.hit([under, over], at: CGPoint(x: 500, y: 0)))
    }

    func testHitRespectsRotation() {
        let turned = item(0, 0, 200, 20, rotation: .pi / 2)
        XCTAssertNotNil(BoardGeometry.hit([turned], at: CGPoint(x: 0, y: 90)))
        XCTAssertNil(BoardGeometry.hit([turned], at: CGPoint(x: 90, y: 0)))
    }

    func testHitToleranceForThinItems() {
        let thin = item(0, 0, 200, 2)
        XCTAssertNil(BoardGeometry.hit([thin], at: CGPoint(x: 0, y: 6)))
        XCTAssertNotNil(BoardGeometry.hit([thin], at: CGPoint(x: 0, y: 6), tolerance: 8))
    }

    // MARK: Rahmen

    func testBoundsOfARotatedBoxAndOfSeveral() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 100), rotation: eighth)
        let half = 50 * CGFloat(2).squareRoot()
        let bounds = BoardGeometry.bounds(box)
        XCTAssertEqual(bounds.minX, -half, accuracy: 0.001)
        XCTAssertEqual(bounds.height, 2 * half, accuracy: 0.001)
        let two = BoardGeometry.bounds([Box(center: .zero, size: CGSize(width: 10, height: 10)), Box(center: CGPoint(x: 100, y: 0), size: CGSize(width: 10, height: 10))])
        XCTAssertEqual(two, CGRect(x: -5, y: -5, width: 110, height: 10))
        XCTAssertNil(BoardGeometry.bounds([]))
    }

    func testBandTouchesARotatedBoxOnlyWhereItReallyLies() {
        let box = Box(center: .zero, size: CGSize(width: 200, height: 10), rotation: eighth)
        // Oben rechts vom Mittelpunkt, innerhalb des achsparallelen Rahmens, aber der Balken läuft nach unten rechts.
        let beside = CGRect(x: 40, y: -60, width: 20, height: 20)
        XCTAssertTrue(BoardGeometry.bounds(box).intersects(beside), "die einfache Prüfung fiele darauf herein")
        XCTAssertFalse(BoardGeometry.intersects(box, beside))
        XCTAssertTrue(BoardGeometry.intersects(box, CGRect(x: 40, y: 40, width: 20, height: 20)))
        XCTAssertTrue(BoardGeometry.intersects(box, CGRect(x: -500, y: -500, width: 1000, height: 1000)), "umschlossen zählt")
    }

    // MARK: Griffe

    func testHandleUnitsAndLabels() {
        for handle in BoardGeometry.Handle.allCases {
            XCTAssertFalse(handle.label.isEmpty)
            XCTAssertTrue(handle.label.hasPrefix("Griff"))
        }
        XCTAssertTrue(BoardGeometry.Handle.topLeft.isCorner)
        XCTAssertFalse(BoardGeometry.Handle.top.isCorner)
        XCTAssertFalse(BoardGeometry.Handle.rotate.isCorner)
    }

    func testVisibleHandlesFollowTheSizeOnScreen() {
        func handles(_ w: CGFloat, _ h: CGFloat, corners: Bool = false) -> Set<BoardGeometry.Handle> {
            Set(BoardGeometry.visibleHandles(screen: CGSize(width: w, height: h), cornersOnly: corners))
        }
        XCTAssertEqual(handles(200, 200).count, 9, "groß: alle acht und Drehen")
        XCTAssertEqual(handles(60, 60), [.rotate, .topLeft, .topRight, .bottomLeft, .bottomRight], "keine Kante zwischen den Ecken")
        XCTAssertEqual(handles(300, 20), [.rotate, .left, .right], "dünn: nur die langen Enden")
        XCTAssertEqual(handles(20, 300), [.rotate, .top, .bottom])
        XCTAssertEqual(handles(10, 10), [.rotate], "winzig: nur Drehen, das Objekt selbst bleibt greifbar")
        XCTAssertEqual(handles(200, 200, corners: true), [.rotate, .topLeft, .topRight, .bottomLeft, .bottomRight])
    }

    /// Griffe sind in jedem Zoom gleich groß, ihre Ziele überlappen sich nie.
    func testHandleTargetsNeverOverlapAtTheSmallestSizeWithCorners() {
        for screen in [CGSize(width: 30, height: 30), CGSize(width: 88, height: 88), CGSize(width: 300, height: 88), CGSize(width: 300, height: 20)] {
            let box = Box(center: .zero, size: screen)
            let handles = BoardGeometry.visibleHandles(screen: screen, cornersOnly: false)
            let targets = handles.map { BoardGeometry.handlePoints($0, box: box, zoom: 1, offset: .zero).target }
            for a in targets.indices {
                for b in targets.indices where a < b {
                    let apart = max(abs(targets[a].x - targets[b].x), abs(targets[a].y - targets[b].y))
                    XCTAssertGreaterThanOrEqual(apart, BoardGeometry.handleTarget, "\(handles[a]) und \(handles[b]) bei \(screen)")
                }
            }
        }
    }

    func testHandlePointsDoNotScaleWithZoom() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 100))
        for zoom in [0.5, 1, 4] as [CGFloat] {
            let offset = CGPoint(x: 10_000 * zoom - 200, y: 10_000 * zoom - 200)
            let points = BoardGeometry.handlePoints(.bottomRight, box: box, zoom: zoom, offset: offset)
            assertEqual(points.dot, CGPoint(x: 200 + 50 * zoom, y: 200 + 50 * zoom))
            XCTAssertEqual(points.target.x - points.dot.x, BoardGeometry.handleOutset, accuracy: 0.001, "der Versatz ist in Fensterpunkten")
            let rotate = BoardGeometry.handlePoints(.rotate, box: box, zoom: zoom, offset: offset)
            XCTAssertEqual(rotate.dot.y, 200 - 50 * zoom - BoardGeometry.rotateDistance, accuracy: 0.001)
            assertEqual(rotate.dot, rotate.target)
        }
    }

    func testHandleOutsetTurnsWithTheBox() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 100), rotation: .pi / 2)
        let points = BoardGeometry.handlePoints(.right, box: box, zoom: 1, offset: CGPoint(x: 10_000, y: 10_000))
        assertEqual(points.dot, CGPoint(x: 0, y: 50))
        assertEqual(points.target, CGPoint(x: 0, y: 50 + BoardGeometry.handleOutset))
    }

    // MARK: Skalieren

    func testResizeKeepsTheOppositeCornerInPlace() {
        let box = Box(center: CGPoint(x: 10, y: 20), size: CGSize(width: 100, height: 60))
        let new = BoardGeometry.resized(box, handle: .bottomRight, to: CGPoint(x: 110, y: 90))
        XCTAssertEqual(new.size, CGSize(width: 150, height: 100))
        assertEqual(new.center, CGPoint(x: 35, y: 40))
        assertEqual(new.corners[0], box.corners[0], "oben links bleibt")
    }

    func testEveryHandleKeepsItsOppositeEvenWhenRotated() {
        let box = Box(center: CGPoint(x: -40, y: 25), size: CGSize(width: 120, height: 70), rotation: 0.6)
        for handle in BoardGeometry.Handle.allCases where handle != .rotate {
            let local = CGPoint(x: handle.unit.x * (box.size.width / 2 + 17), y: handle.unit.y * (box.size.height / 2 + 9))
            let new = BoardGeometry.resized(box, handle: handle, to: box.world(local))
            let anchor = CGPoint(x: -handle.unit.x * box.size.width / 2, y: -handle.unit.y * box.size.height / 2)
            let newAnchor = CGPoint(x: -handle.unit.x * new.size.width / 2, y: -handle.unit.y * new.size.height / 2)
            assertEqual(new.world(newAnchor), box.world(anchor), "\(handle)")
            XCTAssertEqual(new.rotation, box.rotation)
            XCTAssertEqual(new.size.width, box.size.width + (handle.unit.x == 0 ? 0 : 17), accuracy: 0.001, "\(handle)")
            XCTAssertEqual(new.size.height, box.size.height + (handle.unit.y == 0 ? 0 : 9), accuracy: 0.001, "\(handle)")
        }
    }

    func testResizeStopsAtTheMinimumInsteadOfFlipping() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 100))
        let new = BoardGeometry.resized(box, handle: .bottomRight, to: CGPoint(x: -500, y: -500))
        XCTAssertEqual(new.size, CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide))
        assertEqual(new.corners[0], box.corners[0])
    }

    func testRotateHandleDoesNotResize() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 100))
        XCTAssertEqual(BoardGeometry.resized(box, handle: .rotate, to: CGPoint(x: 500, y: 500)), box)
    }

    func testKeepAspectFollowsTheLargerAxis() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 50), rotation: 0.3)
        let pointer = box.world(CGPoint(x: 50 + 100, y: 25))
        let new = BoardGeometry.resized(box, handle: .bottomRight, to: pointer, keepAspect: true)
        XCTAssertEqual(new.size.width, 200, accuracy: 0.001)
        XCTAssertEqual(new.size.height, 100, accuracy: 0.001)
        assertEqual(new.corners[0], box.corners[0])
    }

    func testKeepAspectStopsAtTheMinimum() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 50))
        let new = BoardGeometry.resized(box, handle: .bottomRight, to: CGPoint(x: -500, y: -500), keepAspect: true)
        XCTAssertEqual(new.size.height, BoardGeometry.minimumSide, accuracy: 0.001)
        XCTAssertEqual(new.size.width, BoardGeometry.minimumSide * 2, accuracy: 0.001)
    }

    func testKeepAspectOnlyAppliesToCorners() {
        let box = Box(center: .zero, size: CGSize(width: 100, height: 50))
        let new = BoardGeometry.resized(box, handle: .right, to: CGPoint(x: 100, y: 0), keepAspect: true)
        XCTAssertEqual(new.size, CGSize(width: 150, height: 50))
    }

    // MARK: Drehen

    func testRotationPointsTheHandleAtTheFinger() {
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: CGPoint(x: 0, y: -100)), 0, accuracy: 0.001, "oben ist null")
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: CGPoint(x: 100, y: 0)), .pi / 2, accuracy: 0.001)
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: CGPoint(x: 100, y: -100)), .pi / 4, accuracy: 0.001)
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: CGPoint(x: -100, y: 0)), -.pi / 2, accuracy: 0.001)
    }

    func testRotationSnapsOnlyNearQuarters() {
        let nearlyUp = BoardGeometry.turned(CGPoint(x: 0, y: -100), by: 2 * .pi / 180)
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: nearlyUp), 0, accuracy: 0.0001, "2° rasten ein")
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: nearlyUp, snap: false), 2 * .pi / 180, accuracy: 0.0001)
        let further = BoardGeometry.turned(CGPoint(x: 0, y: -100), by: 5 * .pi / 180)
        XCTAssertEqual(BoardGeometry.rotation(center: .zero, pointer: further), 5 * .pi / 180, accuracy: 0.0001, "5° nicht")
    }

    func testNormalizedAngles() {
        XCTAssertEqual(BoardGeometry.normalized(3 * .pi), .pi, accuracy: 0.0001)
        XCTAssertEqual(BoardGeometry.normalized(-3 * .pi / 2), .pi / 2, accuracy: 0.0001)
        XCTAssertEqual(BoardGeometry.normalized(.pi / 4), .pi / 4, accuracy: 0.0001)
    }

    // MARK: Mehrere

    func testGroupScaleMovesCentersAndSizesAroundTheAnchor() {
        let boxes = [Box(center: CGPoint(x: 10, y: 0), size: CGSize(width: 10, height: 20), rotation: 0.4), Box(center: CGPoint(x: 30, y: 40), size: CGSize(width: 40, height: 40))]
        let new = BoardGeometry.scaled(boxes, around: .zero, by: 2)
        assertEqual(new[0].center, CGPoint(x: 20, y: 0))
        XCTAssertEqual(new[0].size, CGSize(width: 20, height: 40))
        XCTAssertEqual(new[0].rotation, 0.4, "die Drehung bleibt")
        assertEqual(new[1].center, CGPoint(x: 60, y: 80))
    }

    func testGroupScaleStopsAtTheMinimum() {
        let boxes = [Box(center: .zero, size: CGSize(width: 16, height: 40))]
        XCTAssertEqual(BoardGeometry.scaled(boxes, around: .zero, by: 0.01)[0].size.width, BoardGeometry.minimumSide, accuracy: 0.001)
    }

    func testGroupScaleFromACorner() {
        let frame = Box(center: .zero, size: CGSize(width: 100, height: 100))
        let scale = BoardGeometry.scale(frame: frame, handle: .bottomRight, pointer: CGPoint(x: 150, y: 150))
        assertEqual(scale.anchor, CGPoint(x: -50, y: -50))
        XCTAssertEqual(scale.factor, 2, accuracy: 0.001)
    }

    func testGroupRotationOrbitsThePivot() {
        let boxes = [Box(center: CGPoint(x: 10, y: 0), size: CGSize(width: 4, height: 4), rotation: 0.1)]
        let new = BoardGeometry.rotated(boxes, around: .zero, by: .pi / 2)
        assertEqual(new[0].center, CGPoint(x: 0, y: 10))
        XCTAssertEqual(new[0].rotation, 0.1 + .pi / 2, accuracy: 0.0001)
    }

    // MARK: Anordnen

    /// Ein Rechteck 100 × 50 und ein um 45° gedrehtes Quadrat mit 100 pt Seite, dessen sichtbarer Rahmen 141,4 pt misst.
    private var alignFrames: [CGRect] {
        [BoardGeometry.bounds(Box(center: .zero, size: CGSize(width: 100, height: 50))),
         BoardGeometry.bounds(Box(center: CGPoint(x: 300, y: 100), size: CGSize(width: 100, height: 100), rotation: eighth))]
    }

    func testAlignBringsEveryFrameToTheSharedEdgeEvenWhenRotated() {
        let frames = alignFrames, half = 50 * 2.squareRoot()
        func moved(_ alignment: BoardGeometry.Alignment) -> [CGRect] {
            zip(frames, BoardGeometry.aligned(frames, alignment)).map { $0.offsetBy(dx: $1.width, dy: $1.height) }
        }
        XCTAssertEqual(moved(.left)[0].minX, -50, accuracy: 0.001)
        XCTAssertEqual(moved(.left)[1].minX, -50, accuracy: 0.001, "der gedrehte nach seinem sichtbaren Rand")
        XCTAssertEqual(moved(.right)[0].maxX, 300 + half, accuracy: 0.001)
        XCTAssertEqual(moved(.right)[1].maxX, 300 + half, accuracy: 0.001)
        XCTAssertEqual(moved(.center)[0].midX, moved(.center)[1].midX, accuracy: 0.001)
        XCTAssertEqual(moved(.center)[0].midX, (-50 + 300 + half) / 2, accuracy: 0.001, "die Mitte des gemeinsamen Rahmens")
        XCTAssertEqual(moved(.top)[1].minY, -25, accuracy: 0.001)
        XCTAssertEqual(moved(.bottom)[0].maxY, 100 + half, accuracy: 0.001)
        XCTAssertEqual(moved(.middle)[0].midY, moved(.middle)[1].midY, accuracy: 0.001)
        XCTAssertTrue(BoardGeometry.aligned(frames, .left).allSatisfy { $0.height == 0 }, "links ausrichten rückt nur waagerecht")
        XCTAssertTrue(BoardGeometry.aligned(frames, .bottom).allSatisfy { $0.width == 0 })
        XCTAssertEqual(BoardGeometry.aligned([], .left), [])
    }

    func testDistributeLeavesEqualGapsAndKeepsTheOuterOnes() {
        // In beliebiger Reihenfolge übergeben, geordnet wird nach der Mitte.
        let frames = [CGRect(x: 150, y: 0, width: 50, height: 10), CGRect(x: 400, y: 30, width: 100, height: 10), CGRect(x: 0, y: 90, width: 100, height: 10)]
        let deltas = BoardGeometry.distributed(frames, vertically: false)
        XCTAssertEqual(deltas, [CGSize(width: 75, height: 0), .zero, .zero], "500 pt Spanne, 250 pt Breite, zwei Lücken zu 125")
        let vertical = BoardGeometry.distributed(frames, vertically: true)
        XCTAssertEqual(vertical[1], CGSize(width: 0, height: 15), "die mittlere nach unten: Lücken zu 35 statt 20 und 50")
        XCTAssertEqual(vertical[0], .zero)
        XCTAssertEqual(vertical[2], .zero)
        XCTAssertEqual(BoardGeometry.distributed(Array(frames.prefix(2)), vertically: false), [.zero, .zero], "zwei haben nichts zu verteilen")
        let rotated = alignFrames + [BoardGeometry.bounds(Box(center: CGPoint(x: 900, y: 0), size: CGSize(width: 100, height: 50)))]
        let spaced = zip(rotated, BoardGeometry.distributed(rotated, vertically: false)).map { $0.offsetBy(dx: $1.width, dy: $1.height) }
        XCTAssertEqual(spaced[1].minX - spaced[0].maxX, spaced[2].minX - spaced[1].maxX, accuracy: 0.001, "auch der gedrehte nach seinem sichtbaren Rahmen")
    }

    func testMatchedTakesTheFirstSizeAndFitsWhatKeepsItsAspect() {
        let sizes = [CGSize(width: 200, height: 100), CGSize(width: 50, height: 50), CGSize(width: 60, height: 30), CGSize(width: 40, height: 80)]
        let matched = BoardGeometry.matched(sizes, keepsAspect: [false, false, true, true])
        XCTAssertEqual(matched[0], CGSize(width: 200, height: 100))
        XCTAssertEqual(matched[1], CGSize(width: 200, height: 100))
        XCTAssertEqual(matched[2].width, 200, accuracy: 0.001, "ein Bild im selben Verhältnis wird genau so groß")
        XCTAssertEqual(matched[2].height, 100, accuracy: 0.001)
        XCTAssertEqual(matched[3].width, 50, accuracy: 0.001, "ein hohes Bild passt sich in die Höhe ein, ohne zu verzerren")
        XCTAssertEqual(matched[3].height, 100, accuracy: 0.001)
        XCTAssertEqual(BoardGeometry.matched([], keepsAspect: []), [])
    }

    // MARK: Inhalt

    func testContentAreaHasItsMarginAndIsNilOnAnEmptyBoard() {
        XCTAssertNil(BoardGeometry.contentArea([], margin: 40))
        let area = BoardGeometry.contentArea([Box(center: .zero, size: CGSize(width: 100, height: 50))], margin: 40)
        XCTAssertEqual(area, CGRect(x: -90, y: -65, width: 180, height: 130))
    }

    func testFitShowsEverythingAndNeverEnlarges() {
        let size = CGSize(width: 466, height: 678)
        let small = BoardGeometry.fit(CGRect(x: 0, y: 0, width: 100, height: 100), in: size)
        XCTAssertEqual(small.zoom, 1, "kleine Skizzen bleiben in ihrer Größe")
        assertEqual(small.center, CGPoint(x: 50, y: 50))
        let wide = BoardGeometry.fit(CGRect(x: -932, y: 0, width: 1864, height: 100), in: size)
        XCTAssertEqual(wide.zoom, 0.25, accuracy: 0.001)
        let huge = BoardGeometry.fit(CGRect(x: 0, y: 0, width: 19_000, height: 100), in: size)
        XCTAssertEqual(huge.zoom, BoardGeometry.zoomRange.lowerBound, "nie unter 10 %")
    }

    func testRenderScaleIsTheDisplayUntilTheEdgeLimit() {
        XCTAssertEqual(BoardGeometry.renderScale(CGSize(width: 400, height: 300), displayScale: 3, maxEdge: 2576), 3)
        let scale = BoardGeometry.renderScale(CGSize(width: 5000, height: 300), displayScale: 3, maxEdge: 2576)
        XCTAssertEqual(5000 * scale, 2575, accuracy: 0.001)
        XCTAssertLessThan(BoardGeometry.renderScale(CGSize(width: 300, height: 20_000), displayScale: 3, maxEdge: 2576) * 20_000, 2576)
    }

    func testRasterLevels() {
        XCTAssertEqual(BoardGeometry.raster(zoom: 0.1), 0.125, "der kleinste Zoom hat seine eigene Stufe")
        XCTAssertEqual(BoardGeometry.raster(zoom: 0.2), 0.25)
        XCTAssertEqual(BoardGeometry.raster(zoom: 0.3), 0.5)
        XCTAssertEqual(BoardGeometry.raster(zoom: 1), 1)
        XCTAssertEqual(BoardGeometry.raster(zoom: 1.2), 2)
        XCTAssertEqual(BoardGeometry.raster(zoom: 4), 4)
    }
}
