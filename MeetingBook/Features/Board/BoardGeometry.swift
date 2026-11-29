import CoreGraphics
import Foundation

/// Die Rechnungen der Tafel ohne UI. Drei Koordinatensysteme: Tafel (0,0 in der Mitte, so speichern es die Objekte), Fläche (positiv, wie PencilKit
/// es braucht, 0...`side`) und Ansicht (Punkte im Fenster der Fläche, nach Zoom und Versatz).
enum BoardGeometry {
    static let side: CGFloat = 20_000
    static let zoomRange: ClosedRange<CGFloat> = 0.1...4
    /// Griffe sind in jedem Zoom so groß. Das Ziel sitzt nach außen versetzt, damit ein kleines Objekt in der Mitte greifbar bleibt.
    static let handleTarget: CGFloat = 44
    static let handleOutset: CGFloat = 14
    static let rotateDistance: CGFloat = 58
    static let minimumSide: CGFloat = 8
    /// So nah an 0°, 90°, 180°, 270° rastet das Drehen ein.
    static let rotationSnap = 3 * Double.pi / 180

    /// Ein gedrehtes Rechteck.
    struct Box: Hashable, Sendable {
        var center: CGPoint
        var size: CGSize
        var rotation: Double = 0

        /// Vom Objekt (0,0 in seiner Mitte, ungedreht) auf die Tafel.
        func world(_ local: CGPoint) -> CGPoint {
            let turned = BoardGeometry.turned(local, by: rotation)
            return CGPoint(x: center.x + turned.x, y: center.y + turned.y)
        }

        /// Von der Tafel ins Objekt.
        func local(_ world: CGPoint) -> CGPoint {
            BoardGeometry.turned(CGPoint(x: world.x - center.x, y: world.y - center.y), by: -rotation)
        }

        var corners: [CGPoint] {
            let x = size.width / 2, y = size.height / 2
            return [CGPoint(x: -x, y: -y), CGPoint(x: x, y: -y), CGPoint(x: x, y: y), CGPoint(x: -x, y: y)].map(world)
        }

        func contains(_ point: CGPoint, tolerance: CGFloat = 0) -> Bool {
            let inner = local(point)
            return abs(inner.x) <= size.width / 2 + tolerance && abs(inner.y) <= size.height / 2 + tolerance
        }
    }

    enum Handle: String, CaseIterable, Sendable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, rotate

        /// Die Lage im Rahmen, von -1 bis 1. Drehen hängt über der oberen Kante.
        var unit: CGPoint {
            switch self {
            case .topLeft: CGPoint(x: -1, y: -1)
            case .top, .rotate: CGPoint(x: 0, y: -1)
            case .topRight: CGPoint(x: 1, y: -1)
            case .right: CGPoint(x: 1, y: 0)
            case .bottomRight: CGPoint(x: 1, y: 1)
            case .bottom: CGPoint(x: 0, y: 1)
            case .bottomLeft: CGPoint(x: -1, y: 1)
            case .left: CGPoint(x: -1, y: 0)
            }
        }

        var isCorner: Bool { unit.x != 0 && unit.y != 0 }

        var label: String {
            switch self {
            case .topLeft: "Griff oben links"
            case .top: "Griff oben"
            case .topRight: "Griff oben rechts"
            case .right: "Griff rechts"
            case .bottomRight: "Griff unten rechts"
            case .bottom: "Griff unten"
            case .bottomLeft: "Griff unten links"
            case .left: "Griff links"
            case .rotate: "Griff Drehen"
            }
        }
    }

    static func turned(_ point: CGPoint, by angle: Double) -> CGPoint {
        let c = CGFloat(cos(angle)), s = CGFloat(sin(angle))
        return CGPoint(x: point.x * c - point.y * s, y: point.x * s + point.y * c)
    }

    // MARK: Koordinaten

    static func surface(_ board: CGPoint) -> CGPoint { CGPoint(x: board.x + side / 2, y: board.y + side / 2) }
    static func board(surface: CGPoint) -> CGPoint { CGPoint(x: surface.x - side / 2, y: surface.y - side / 2) }

    /// `location(in: canvas)` liefert Inhaltskoordinaten, also die Fläche mal Zoom.
    static func board(content: CGPoint, zoom: CGFloat) -> CGPoint {
        board(surface: CGPoint(x: content.x / zoom, y: content.y / zoom))
    }

    static func view(_ board: CGPoint, zoom: CGFloat, offset: CGPoint) -> CGPoint {
        let point = surface(board)
        return CGPoint(x: point.x * zoom - offset.x, y: point.y * zoom - offset.y)
    }

    static func board(view: CGPoint, zoom: CGFloat, offset: CGPoint) -> CGPoint {
        board(content: CGPoint(x: view.x + offset.x, y: view.y + offset.y), zoom: zoom)
    }

    static func clampedToSurface(_ board: CGPoint) -> CGPoint {
        CGPoint(x: min(max(board.x, -side / 2), side / 2), y: min(max(board.y, -side / 2), side / 2))
    }

    /// Der sichtbare Ausschnitt auf der Tafel.
    static func visibleRect(zoom: CGFloat, offset: CGPoint, size: CGSize) -> CGRect {
        let origin = board(content: offset, zoom: zoom)
        return CGRect(origin: origin, size: CGSize(width: size.width / zoom, height: size.height / zoom))
    }

    /// Der Versatz, der diesen Tafelpunkt in die Mitte der Ansicht bringt, soweit die Fläche reicht.
    static func offset(center: CGPoint, zoom: CGFloat, size: CGSize) -> CGPoint {
        let point = surface(center)
        let x = point.x * zoom - size.width / 2, y = point.y * zoom - size.height / 2
        return CGPoint(x: min(max(x, 0), max(side * zoom - size.width, 0)), y: min(max(y, 0), max(side * zoom - size.height, 0)))
    }

    // MARK: Treffer und Rahmen

    /// Von oben nach unten: das oberste Objekt, das den Punkt enthält.
    static func hit(_ items: [BoardItem], at point: CGPoint, tolerance: CGFloat = 0) -> BoardItem? {
        items.last { $0.box.contains(point, tolerance: tolerance) }
    }

    static func bounds(_ box: Box) -> CGRect {
        let corners = box.corners
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    static func bounds(_ boxes: [Box]) -> CGRect? {
        boxes.map(bounds).reduce(nil) { $0?.union($1) ?? $1 }
    }

    /// Für den Auswahlrahmen: Berührt das gedrehte Rechteck das achsparallele? Trennende Achsen.
    static func intersects(_ box: Box, _ rect: CGRect) -> Bool {
        let corners = box.corners
        let area = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let axes = [CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), turned(CGPoint(x: 1, y: 0), by: box.rotation), turned(CGPoint(x: 0, y: 1), by: box.rotation)]
        return axes.allSatisfy { axis in
            let one = corners.map { $0.x * axis.x + $0.y * axis.y }, two = area.map { $0.x * axis.x + $0.y * axis.y }
            return (one.max() ?? 0) >= (two.min() ?? 0) && (two.max() ?? 0) >= (one.min() ?? 0)
        }
    }

    // MARK: Griffe

    /// Welche Griffe zu diesem Rahmen passen, in Fensterpunkten gemessen. Ziele dürfen sich nie überlappen und das Objekt muss greifbar bleiben.
    static func visibleHandles(screen: CGSize, cornersOnly: Bool) -> [Handle] {
        let wide = screen.width >= 30, tall = screen.height >= 30
        var handles: [Handle] = [.rotate]
        if wide, tall { handles += [.topLeft, .topRight, .bottomRight, .bottomLeft] }
        guard !cornersOnly else { return handles }
        if wide, screen.height >= 88 || !tall { handles += [.left, .right] }
        if tall, screen.width >= 88 || !wide { handles += [.top, .bottom] }
        return handles
    }

    /// Wo ein Griff sitzt: der Punkt, den man sieht, und die Mitte seines 44-pt-Ziels, in der Ansicht.
    static func handlePoints(_ handle: Handle, box: Box, zoom: CGFloat, offset: CGPoint) -> (dot: CGPoint, target: CGPoint) {
        let local = CGPoint(x: handle.unit.x * box.size.width / 2, y: handle.unit.y * box.size.height / 2)
        let edge = view(box.world(local), zoom: zoom, offset: offset)
        let shift = handle == .rotate ? CGPoint(x: 0, y: -rotateDistance) : CGPoint(x: handle.unit.x * handleOutset, y: handle.unit.y * handleOutset)
        let turnedShift = turned(shift, by: box.rotation)
        let target = CGPoint(x: edge.x + turnedShift.x, y: edge.y + turnedShift.y)
        return (handle == .rotate ? target : edge, target)
    }

    /// Der Griff folgt dem Finger, die gegenüberliegende Ecke oder Kante bleibt in jeder Drehung stehen.
    static func resized(_ box: Box, handle: Handle, to pointer: CGPoint, keepAspect: Bool = false) -> Box {
        let unit = handle.unit
        guard handle != .rotate else { return box }
        let inner = box.local(pointer)
        let anchor = CGPoint(x: -unit.x * box.size.width / 2, y: -unit.y * box.size.height / 2)
        var width = box.size.width, height = box.size.height
        if unit.x != 0 { width = max((inner.x - anchor.x) * unit.x, minimumSide) }
        if unit.y != 0 { height = max((inner.y - anchor.y) * unit.y, minimumSide) }
        if keepAspect, handle.isCorner {
            let factor = aspectFactor(box.size, width: width, height: height)
            width = box.size.width * factor
            height = box.size.height * factor
        }
        let middle = CGPoint(x: anchor.x + unit.x * width / 2, y: anchor.y + unit.y * height / 2)
        return Box(center: box.world(middle), size: CGSize(width: width, height: height), rotation: box.rotation)
    }

    private static func aspectFactor(_ size: CGSize, width: CGFloat, height: CGFloat) -> CGFloat {
        let wanted = max(width / max(size.width, 1), height / max(size.height, 1))
        return max(wanted, minimumSide / max(min(size.width, size.height), 1))
    }

    /// Der Winkel, in dem der Griff oberhalb der Mitte auf den Finger zeigt, eingerastet nahe den Vierteln.
    static func rotation(center: CGPoint, pointer: CGPoint, snap: Bool = true) -> Double {
        let angle = normalized(atan2(Double(pointer.y - center.y), Double(pointer.x - center.x)) + .pi / 2)
        guard snap else { return angle }
        let quarter = (angle / (.pi / 2)).rounded() * (.pi / 2)
        return abs(angle - quarter) <= rotationSnap ? normalized(quarter) : angle
    }

    /// In (-π, π].
    static func normalized(_ angle: Double) -> Double {
        var result = angle.truncatingRemainder(dividingBy: 2 * .pi)
        if result <= -.pi { result += 2 * .pi }
        if result > .pi { result -= 2 * .pi }
        return result
    }

    /// Mehrere Objekte skalieren gleichmäßig um den festen Punkt, so bleibt auch Gedrehtes ein Rechteck.
    static func scaled(_ boxes: [Box], around anchor: CGPoint, by factor: CGFloat) -> [Box] {
        let smallest = boxes.map { min($0.size.width, $0.size.height) }.min() ?? 1
        let factor = max(factor, minimumSide / max(smallest, 1))
        return boxes.map { box in
            let center = CGPoint(x: anchor.x + (box.center.x - anchor.x) * factor, y: anchor.y + (box.center.y - anchor.y) * factor)
            return Box(center: center, size: CGSize(width: box.size.width * factor, height: box.size.height * factor), rotation: box.rotation)
        }
    }

    /// Der feste Punkt und der Faktor, wenn eine Ecke des gemeinsamen Rahmens zum Finger geht.
    static func scale(frame: Box, handle: Handle, pointer: CGPoint) -> (anchor: CGPoint, factor: CGFloat) {
        let anchor = frame.world(CGPoint(x: -handle.unit.x * frame.size.width / 2, y: -handle.unit.y * frame.size.height / 2))
        let new = resized(frame, handle: handle, to: pointer, keepAspect: true)
        return (anchor, new.size.width / max(frame.size.width, 1))
    }

    static func rotated(_ boxes: [Box], around pivot: CGPoint, by angle: Double) -> [Box] {
        boxes.map { box in
            let moved = turned(CGPoint(x: box.center.x - pivot.x, y: box.center.y - pivot.y), by: angle)
            return Box(center: CGPoint(x: pivot.x + moved.x, y: pivot.y + moved.y), size: box.size, rotation: normalized(box.rotation + angle))
        }
    }

    // MARK: Anordnen

    enum Alignment: CaseIterable, Sendable { case left, center, right, top, middle, bottom }

    /// Wie weit jeder Rahmen rückt, damit alle an derselben Kante oder Mitte ihres gemeinsamen Rahmens stehen. Ein Rahmen ist der
    /// achsparallele eines Objekts oder einer Gruppe, `bounds`: So richtet sich Gedrehtes nach dem aus, was man sieht.
    static func aligned(_ frames: [CGRect], _ alignment: Alignment) -> [CGSize] {
        guard let all = frames.reduce(nil, { $0?.union($1) ?? $1 }) else { return [] }
        return frames.map { frame in
            switch alignment {
            case .left: CGSize(width: all.minX - frame.minX, height: 0)
            case .center: CGSize(width: all.midX - frame.midX, height: 0)
            case .right: CGSize(width: all.maxX - frame.maxX, height: 0)
            case .top: CGSize(width: 0, height: all.minY - frame.minY)
            case .middle: CGSize(width: 0, height: all.midY - frame.midY)
            case .bottom: CGSize(width: 0, height: all.maxY - frame.maxY)
            }
        }
    }

    /// Gleiche Abstände zwischen den Rahmen, nach ihrer Mitte geordnet. Der erste und der letzte bleiben stehen, erst ab drei rückt etwas.
    static func distributed(_ frames: [CGRect], vertically: Bool) -> [CGSize] {
        var deltas = frames.map { _ in CGSize.zero }
        let order = frames.indices.sorted { vertically ? frames[$0].midY < frames[$1].midY : frames[$0].midX < frames[$1].midX }
        guard let first = order.first, let last = order.last, order.count > 2 else { return deltas }
        let length = { (frame: CGRect) in vertically ? frame.height : frame.width }
        let start = { (frame: CGRect) in vertically ? frame.minY : frame.minX }
        let span = (vertically ? frames[last].maxY : frames[last].maxX) - start(frames[first])
        let gap = (span - frames.map(length).reduce(0, +)) / CGFloat(order.count - 1)
        var position = start(frames[first])
        for index in order {
            let shift = position - start(frames[index])
            deltas[index] = vertically ? CGSize(width: 0, height: shift) : CGSize(width: shift, height: 0)
            position += length(frames[index]) + gap
        }
        return deltas
    }

    /// Alle so groß wie der erste. Was sein Seitenverhältnis hält, passt sich in dessen Maße ein, statt zu verzerren.
    static func matched(_ sizes: [CGSize], keepsAspect: [Bool]) -> [CGSize] {
        guard let target = sizes.first else { return [] }
        return zip(sizes, keepsAspect).map { size, keeps in
            guard keeps else { return target }
            let factor = max(min(target.width / max(size.width, 1), target.height / max(size.height, 1)), minimumSide / max(min(size.width, size.height), 1))
            return CGSize(width: size.width * factor, height: size.height * factor)
        }
    }

    // MARK: Inhalt

    /// Der Bereich aller Objekte mit Rand, nil auf leerer Tafel.
    static func contentArea(_ boxes: [Box], margin: CGFloat) -> CGRect? {
        bounds(boxes)?.insetBy(dx: -margin, dy: -margin)
    }

    /// Zoom und Mitte für „Alles zeigen“. Vergrößert wird nie über 100 %, eine kleine Skizze bleibt so groß, wie sie gezeichnet ist.
    static func fit(_ area: CGRect, in size: CGSize) -> (zoom: CGFloat, center: CGPoint) {
        let wanted = min(size.width / max(area.width, 1), size.height / max(area.height, 1), 1)
        return (min(max(wanted, zoomRange.lowerBound), zoomRange.upperBound), CGPoint(x: area.midX, y: area.midY))
    }

    /// Der Maßstab fürs Bild: so scharf wie auf dem Schirm, aber unter der Grenze der API.
    static func renderScale(_ area: CGSize, displayScale: CGFloat, maxEdge: Int) -> CGFloat {
        min(displayScale, CGFloat(maxEdge - 1) / max(area.width, area.height, 1))
    }

    /// Stufe, in der Tinte, Text und Bilder gerastert werden: Das Papier skaliert per Transform, ohne das würde es bei 400 % weich.
    /// Die unterste Stufe deckt den kleinsten Zoom (10 %), sonst dekodierte „Alles zeigen“ jede Seite zweieinhalbmal so lang wie gezeigt.
    static func raster(zoom: CGFloat) -> CGFloat {
        min(max(pow(2, ceil(log2(zoom))), 0.125), 4)
    }
}
