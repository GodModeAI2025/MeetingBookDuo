import SwiftUI

// Paket D: Linien, Pfeile und Diagramme nach Apple Freeform. Nur diese Datei (plus Tests) gehört D;
// Board, Leiste, BoardItemView, BoardItemEditor und BoardInspector bleiben unberührt. Die reine Geometrie
// steht in `LineGeometry` und ist unit-getestet, die Enden und der Diagramm-Modus liegen in `LineSelectionLayer`.

/// Anschlusspunkte eines Objekts wie in Freeform: Mitte, oben, unten, Seiten. Der Wert ist stabil gespeichert,
/// er wird beim Verschieben nicht neu geraten, sonst zappelte die Linie.
enum LineAnchor: String, Codable, Hashable, Sendable, CaseIterable {
    case center, top, bottom, left, right

    /// Lage im Rahmen des Objekts, -0,5 bis 0,5, (0,0) ist die Mitte.
    var unit: CGPoint {
        switch self {
        case .center: CGPoint(x: 0, y: 0)
        case .top: CGPoint(x: 0, y: -0.5)
        case .bottom: CGPoint(x: 0, y: 0.5)
        case .left: CGPoint(x: -0.5, y: 0)
        case .right: CGPoint(x: 0.5, y: 0)
        }
    }

    var opposite: LineAnchor {
        switch self {
        case .center: .center
        case .top: .bottom
        case .bottom: .top
        case .left: .right
        case .right: .left
        }
    }

    /// Richtung nach außen, zum Setzen der Verbindungspfeile und der verteilten Formen.
    var outward: CGPoint {
        switch self {
        case .center: CGPoint(x: 0, y: 0)
        case .top: CGPoint(x: 0, y: -1)
        case .bottom: CGPoint(x: 0, y: 1)
        case .left: CGPoint(x: -1, y: 0)
        case .right: CGPoint(x: 1, y: 0)
        }
    }

    var label: String {
        switch self {
        case .center: "Mitte"
        case .top: "oben"
        case .bottom: "unten"
        case .left: "links"
        case .right: "rechts"
        }
    }

    /// Die vier Seiten als Verbindungspfeile. Die Mitte bekommt keinen Pfeil.
    static var sides: [LineAnchor] { [.top, .right, .bottom, .left] }
}

struct LinePayload: BoardPayload {
    /// Die Enden im Rahmen des Objekts, von 0 bis 1, sie wachsen also mit ihm.
    var start = CGPoint(x: 0, y: 0.5)
    var end = CGPoint(x: 1, y: 0.5)
    /// Woran die Enden hängen.
    var startItem: UUID?
    var endItem: UUID?
    /// Welcher Anschlusspunkt am verbundenen Objekt. nil bei einem freien Ende; neue Felder, alte Tafeln lesen sie als nil.
    var startAnchor: LineAnchor?
    var endAnchor: LineAnchor?
    /// Die Beschriftung auf der Linie, etwa „ja“ am Ausgang einer Entscheidung. nil bei alten Tafeln.
    var label: String?

    var name: String { "Linie" }
    /// Eine Linie hat nur ihre Enden, keinen Rahmen und kein Drehen: Die Enden zeichnet `LineSelectionLayer`.
    var hidesFrameHandles: Bool { true }

    /// Eine Verbindung steht schon im Abschnitt Verbindungen.
    func summary(in board: Board) -> String? {
        guard connection(in: board) == nil else { return nil }
        return label.map { "\(name) „\($0)“" } ?? name
    }

    func connection(in board: Board) -> String? {
        guard let from = startItem.flatMap(board.item), let to = endItem.flatMap(board.item) else { return nil }
        let names = [from, to].map { $0.content.payload.summary(in: board) ?? $0.content.payload.name }
        // Die Spitzen liegen im Stil des Objekts, den die Payload nicht kennt: ihr Objekt über die eigene Payload finden.
        let arrows = board.items.first { $0.content == .line(self) }?.style.line?.arrows
        let words = switch arrows {
        case .start: "\(names[1]) → \(names[0])"
        case .both: "\(names[0]) ↔ \(names[1])"
        default: "\(names[0]) → \(names[1])"
        }
        return words + (label.map { " „\($0)“" } ?? "")
    }

    /// Doppeltipp beschriftet die Linie, an Ort und Stelle wie eine Form.
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginEditing(item.id) }

    func remapped(_ ids: [UUID: UUID]) -> LinePayload {
        var copy = self
        copy.startItem = startItem.map { ids[$0] ?? $0 }
        copy.endItem = endItem.map { ids[$0] ?? $0 }
        return copy
    }

    /// Verbundene Linien folgen ihren Objekten. Läuft nach jeder Änderung der Tafel, auch beim Ziehen, also erst der billige Austritt.
    static func follow(in board: inout Board) {
        guard board.items.contains(where: {
            if case .line(let p) = $0.content { return p.startItem != nil || p.endItem != nil }
            return false
        }) else { return }
        for index in board.items.indices {
            guard case .line(var payload) = board.items[index].content, payload.startItem != nil || payload.endItem != nil else { continue }
            let box = board.items[index].box
            var head = box.world(LineGeometry.local(payload.start, in: box.size))
            var tail = box.world(LineGeometry.local(payload.end, in: box.size))
            if let id = payload.startItem {
                if let item = board.item(id) { head = LineGeometry.anchorPoint(of: item, payload.startAnchor ?? .center) }
                else { payload.startItem = nil; payload.startAnchor = nil } // gelöscht: das Ende löst sich und bleibt, wo es ist
            }
            if let id = payload.endItem {
                if let item = board.item(id) { tail = LineGeometry.anchorPoint(of: item, payload.endAnchor ?? .center) }
                else { payload.endItem = nil; payload.endAnchor = nil }
            }
            let frame = LineGeometry.frame(from: head, to: tail)
            payload.start = frame.start
            payload.end = frame.end
            board.items[index].center = frame.center
            board.items[index].size = frame.size
            board.items[index].rotation = 0
            board.items[index].content = .line(payload)
        }
    }
}

/// Enden (Pfeilspitze), Strichart und Führung. Liegt in `BoardStyle.line`, damit „Stil kopieren“ sie mitnimmt.
struct BoardLineStyle: Codable, Hashable, Sendable {
    /// `start` kam mit den Miro-Bausteinen dazu, alte Tafeln kennen nur die ersten drei.
    enum Arrows: String, Codable, Hashable, Sendable { case none, end, both, start }
    enum Dash: String, Codable, Hashable, Sendable { case solid, dashed, dotted }
    enum Routing: String, Codable, Hashable, Sendable { case straight, angled, curved }

    var arrows: Arrows = .none
    var dash: Dash = .solid
    var routing: Routing = .straight

    init(arrows: Arrows = .none, dash: Dash = .solid, routing: Routing = .straight) {
        self.arrows = arrows
        self.dash = dash
        self.routing = routing
    }

    /// Alte Tafeln kennen diese Felder nicht, ein leeres Objekt muss lesbar bleiben: `decodeIfPresent`, sonst der Standard.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        arrows = try container.decodeIfPresent(Arrows.self, forKey: .arrows) ?? .none
        dash = try container.decodeIfPresent(Dash.self, forKey: .dash) ?? .solid
        routing = try container.decodeIfPresent(Routing.self, forKey: .routing) ?? .straight
    }
}

/// Die Rechnungen der Linie ohne UI: Anschlusspunkte, Rahmen aus zwei Enden, Führung und die verteilten Formen.
enum LineGeometry {
    /// Vom normierten Ende (0 bis 1) in die Rahmenkoordinaten (0,0 in der Mitte).
    static func local(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: (normalized.x - 0.5) * size.width, y: (normalized.y - 0.5) * size.height)
    }

    static func anchorPoint(on box: BoardGeometry.Box, _ anchor: LineAnchor) -> CGPoint {
        box.world(CGPoint(x: anchor.unit.x * box.size.width, y: anchor.unit.y * box.size.height))
    }

    /// Der Anschluss am Objekt. Erreicht der Umriss die Seitenmitte des Rahmens nicht (Dreieck, Parallelogramm, Stern, Blockpfeil,
    /// Dokument, eigene Umrisse, Bilder in einer solchen Maske), rückt er auf der Mittellinie nach innen bis auf die sichtbare Kante.
    /// Nicht auf den nächsten Punkt des Umrisses: So bleibt eine Verbindung so gerade wie am Rahmen.
    static func anchorPoint(of item: BoardItem, _ anchor: LineAnchor) -> CGPoint {
        // Die Kreismaske zeichnet ihren Kreis im kürzeren Maß, auch wenn der Rahmen nach Zuschneiden oder Ersetzen nicht mehr quadratisch ist.
        if case .image(let image) = item.content, image.mask == .circle {
            let diameter = min(item.size.width, item.size.height)
            return item.box.world(CGPoint(x: anchor.unit.x * diameter, y: anchor.unit.y * diameter))
        }
        guard anchor != .center, let payload = edgeShape(of: item), !payload.kind.touchesFrameSides else { return anchorPoint(on: item.box, anchor) }
        let size = item.size, vertical = anchor.outward.x == 0
        // Wo der Umriss die Mittellinie kreuzt, berührt oder auf ihr liegt, als Lage längs der Linie. In geraden Stücken abgelaufen statt mit
        // `Path.lineIntersection`: Das zählt eine Kante auf der Linie nur mit, wenn die Fläche auf einer bestimmten Seite liegt.
        // Als auf der Linie gilt eine Kante bis 0,05 pt daneben, bei großen Objekten bis ein halbes Promille des Maßes quer zur Linie.
        // So weit, weil `ShapeCombine` in Tafelkoordinaten rechnet: Ein kombinierter Umriss liegt im Einheitsquadrat neben seinem Maß, umso
        // mehr, je weiter draußen er entstand (gemessen an Formen von 8 bis 10 pt: 1e-6 am Ursprung, 2e-4 am Rand der Fläche), und das
        // wächst beim Vergrößern mit. Enger gestellt spränge der Anschluss dann an die innere Ecke.
        // shortcut: Bei Formen über etwa 2000 pt zählt so auch eine Kante mit, die 1 bis 2 pt neben der Mittellinie liegt, der Verbinder
        // endet an ihrer Ecke statt an der Wand dahinter. Noch kleinere Ergebnisse aus mehrfachem Abziehen können mehr Rauschen tragen
        // als gemessen. Aufrüsten, falls eins von beiden auffällt: in `ShapeCombine` um den Ursprung kombinieren, dann das Spiel senken.
        var hits: [CGFloat] = [], start = CGPoint.zero, last = CGPoint.zero
        let near = max(0.05, 0.0005 * (vertical ? size.width : size.height))
        func cross(_ a: CGPoint, _ b: CGPoint) {
            let (a0, b0, a1, b1) = vertical ? (a.x, b.x, a.y, b.y) : (a.y, b.y, a.x, b.x) // 0 quer zur Mittellinie, 1 längs
            if abs(a0) <= near { hits.append(a1) }
            if abs(b0) <= near { hits.append(b1) }
            if (a0 < -near && b0 > near) || (a0 > near && b0 < -near) { hits.append(a1 + a0 / (a0 - b0) * (b1 - a1)) }
        }
        let outline = payload.outline(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        Path(outline.cgPath.flattened(threshold: 0.1)).forEach { element in
            switch element {
            case .move(let to): start = to; last = to
            case .line(let to): cross(last, to); last = to
            case .closeSubpath: cross(last, start); last = start
            default: break // nach dem Glätten gibt es nur gerade Stücke
            }
        }
        // Trifft die Mittellinie den Umriss nirgends (auch: kein Pfad), bleibt es bei der Seitenmitte.
        guard let hit = anchor == .top || anchor == .left ? hits.min() : hits.max() else { return anchorPoint(on: item.box, anchor) }
        return item.box.world(vertical ? CGPoint(x: 0, y: hit) : CGPoint(x: hit, y: 0))
    }

    /// Die Form, deren Umriss die sichtbare Kante ist: die Form selbst oder die Maske eines Bildes. nil, wo der Rahmen als Kante gilt.
    /// shortcut: Symbole, Zeichnungen und Bilder ohne Maske (auch Einträge aus draw.io-Bibliotheken) haben keinen Umriss als Pfad und
    /// bleiben am Rahmen, der Verbinder endet dort vor dem Zeichen. Bei einem freigestellten Bild zählt höchstens seine Maske, nicht die
    /// Silhouette. Aufrüsten, wenn Verbinder an Symbolen oder Bibliotheksbildern gebraucht werden: die sichtbare Ausdehnung je Zeichen
    /// einmal messen und merken.
    private static func edgeShape(of item: BoardItem) -> ShapePayload? {
        switch item.content {
        case .shape(let payload): payload
        case .image(let payload): payload.mask.map { ShapePayload(kind: $0.kind) }
        default: nil
        }
    }

    /// Das oberste Objekt am Punkt, das sich verbinden lässt. Linien zählen nie mit, auch nicht die gezogene selbst,
    /// sonst fände `BoardGeometry.hit` die eigene Linie (sie liegt oben, und ihr Ende sitzt auf ihrem Rahmen) statt der Form darunter.
    /// Gesperrtes ist Fläche: Ein Pfeil auf eine gesperrte PDF-Seite endet dort, wo man ihn loslässt.
    static func target(in board: Board, at point: CGPoint, tolerance: CGFloat, excluding ids: Set<UUID>) -> BoardItem? {
        BoardGeometry.hit(board.items.filter { item in
            if ids.contains(item.id) || item.locked { return false }
            // Rahmen sind Fläche: Ein Pfeil, der in einem endet, hängt sich nicht an ihn, sondern an das Objekt darin oder bleibt frei.
            if case .line = item.content { return false }
            return !item.content.isFrame
        }, at: point, tolerance: tolerance)
    }

    /// Der Anschlusspunkt, der dem Punkt am nächsten liegt, die Mitte eingeschlossen. So wählt, wer ein Linienende loslässt, den Anschluss selbst.
    /// Gemessen wird am Anschluss, wie die Linie ihn nimmt: Wer am Dreieck auf der Schräge loslässt, bekommt die Seite, nicht die Mitte.
    static func nearestAnchor(_ item: BoardItem, to point: CGPoint) -> LineAnchor {
        let distances = LineAnchor.allCases.map { anchor -> (anchor: LineAnchor, distance: CGFloat) in
            let spot = anchorPoint(of: item, anchor)
            return (anchor, hypot(spot.x - point.x, spot.y - point.y))
        }
        return distances.min { $0.distance < $1.distance }?.anchor ?? .center
    }

    /// Welche Seite eines Objekts dem Punkt zugewandt ist, in seinen eigenen (entdrehten) Koordinaten gemessen.
    static func anchorFacing(_ box: BoardGeometry.Box, toward point: CGPoint) -> LineAnchor {
        let inner = box.local(point)
        let nx = inner.x / max(box.size.width, 1), ny = inner.y / max(box.size.height, 1)
        if abs(nx) >= abs(ny) { return nx >= 0 ? .right : .left }
        return ny >= 0 ? .bottom : .top
    }

    /// Ein achsparalleler Rahmen, der genau von `head` bis `tail` reicht, mit den Enden als Bruch darin.
    /// Aufgefüllt auf `minimumSide`, damit eine waagerechte oder senkrechte Verbindung kein 0-Punkt-Rahmen wird und greifbar bleibt.
    static func frame(from head: CGPoint, to tail: CGPoint) -> (center: CGPoint, size: CGSize, start: CGPoint, end: CGPoint) {
        let center = CGPoint(x: (head.x + tail.x) / 2, y: (head.y + tail.y) / 2)
        let width = max(abs(head.x - tail.x), BoardGeometry.minimumSide)
        let height = max(abs(head.y - tail.y), BoardGeometry.minimumSide)
        func fraction(_ point: CGPoint) -> CGPoint {
            CGPoint(x: 0.5 + (point.x - center.x) / width, y: 0.5 + (point.y - center.y) / height)
        }
        return (center, CGSize(width: width, height: height), fraction(head), fraction(tail))
    }

    /// Die Stützpunkte des Strichs im Rahmen. Gerade: zwei Punkte. Gewinkelt: über die Mitte, erst quer, dann längs, dann quer;
    /// `vertical` (die Linie verlässt ihr Objekt oben oder unten, etwa im Organigramm) erst längs, dann quer, dann längs.
    static func route(from head: CGPoint, to tail: CGPoint, routing: BoardLineStyle.Routing, vertical: Bool = false) -> [CGPoint] {
        guard routing == .angled else { return [head, tail] }
        if vertical {
            let midY = (head.y + tail.y) / 2
            return [head, CGPoint(x: head.x, y: midY), CGPoint(x: tail.x, y: midY), tail]
        }
        let midX = (head.x + tail.x) / 2
        return [head, CGPoint(x: midX, y: head.y), CGPoint(x: midX, y: tail.y), tail]
    }

    /// Der Bogen beult senkrecht zur Verbindung aus, ein Fünftel der Länge.
    static func curveControl(_ head: CGPoint, _ tail: CGPoint) -> CGPoint {
        let mid = CGPoint(x: (head.x + tail.x) / 2, y: (head.y + tail.y) / 2)
        let dx = tail.x - head.x, dy = tail.y - head.y
        return CGPoint(x: mid.x - dy * 0.2, y: mid.y + dx * 0.2)
    }

    /// Die Mitte des Strichs: beim Bogen sein Scheitel, sonst die Mitte des mittleren Stücks.
    static func labelPoint(_ points: [CGPoint], head: CGPoint, tail: CGPoint, curved: Bool) -> CGPoint {
        if curved {
            let control = curveControl(head, tail)
            return CGPoint(x: (head.x + 2 * control.x + tail.x) / 4, y: (head.y + 2 * control.y + tail.y) / 4)
        }
        let a = points[points.count / 2 - 1], b = points[points.count / 2]
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    /// Ob der Punkt (Weltkoordinaten) den Strich trifft, nicht bloß seinen Rahmen: Eine schräge Linie fing sonst jeden Tipp in ihrem
    /// Rechteck, auch den auf die Form darunter. `reach` ist das Spiel um den Strich; die Beschriftung zählt als Fläche auf ihrer Mitte.
    /// Dieselbe Spur wie in `LineItemView`, der Bogen in 16 Stücken.
    static func touches(_ item: BoardItem, _ payload: LinePayload, at point: CGPoint, reach: CGFloat) -> Bool {
        let local = item.box.local(point), spot = CGPoint(x: local.x + item.size.width / 2, y: local.y + item.size.height / 2)
        let head = CGPoint(x: payload.start.x * item.size.width, y: payload.start.y * item.size.height)
        let tail = CGPoint(x: payload.end.x * item.size.width, y: payload.end.y * item.size.height)
        let routing = (item.style.line ?? BoardLineStyle()).routing
        var points = route(from: head, to: tail, routing: routing, vertical: payload.startAnchor == .top || payload.startAnchor == .bottom)
        if let label = payload.label, !label.isEmpty {
            let middle = labelPoint(points, head: head, tail: tail, curved: routing == .curved)
            if abs(spot.x - middle.x) <= 60 + reach, abs(spot.y - middle.y) <= 14 + reach { return true }
        }
        if routing == .curved {
            let control = curveControl(head, tail)
            points = (0...16).map { step in
                let t = CGFloat(step) / 16, u = 1 - t
                return CGPoint(x: u * u * head.x + 2 * u * t * control.x + t * t * tail.x, y: u * u * head.y + 2 * u * t * control.y + t * t * tail.y)
            }
        }
        let limit = reach + item.style.lineWidth / 2
        return zip(points, points.dropFirst()).contains { a, b in
            let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            let t = length == 0 ? 0 : min(max(((spot.x - a.x) * dx + (spot.y - a.y) * dy) / length, 0), 1)
            return hypot(spot.x - (a.x + t * dx), spot.y - (a.y + t * dy)) <= limit
        }
    }

    /// Mehrere gleich verteilte Formen an einem Verbindungspfeil (Freeform-Tipp): auf einer Linie nach außen, quer zum Pfeil verteilt.
    static func fan(from box: BoardGeometry.Box, side: LineAnchor, count: Int, reach: CGFloat = 240, spread: CGFloat = 170) -> [CGPoint] {
        guard count > 0 else { return [] }
        let edge = anchorPoint(on: box, side)
        let out = side.outward
        let perpendicular = CGPoint(x: -out.y, y: out.x)
        return (0..<count).map { index in
            let offset = (CGFloat(index) - CGFloat(count - 1) / 2) * spread
            return CGPoint(x: edge.x + out.x * reach + perpendicular.x * offset,
                           y: edge.y + out.y * reach + perpendicular.y * offset)
        }
    }
}

// MARK: Darstellung

struct LineItemView: View {
    let payload: LinePayload
    let style: BoardStyle
    @Environment(\.boardDark) private var dark

    private var line: BoardLineStyle { style.line ?? BoardLineStyle() }

    var body: some View {
        GeometryReader { proxy in
            let head = CGPoint(x: payload.start.x * proxy.size.width, y: payload.start.y * proxy.size.height)
            let tail = CGPoint(x: payload.end.x * proxy.size.width, y: payload.end.y * proxy.size.height)
            let points = LineGeometry.route(from: head, to: tail, routing: line.routing, vertical: payload.startAnchor == .top || payload.startAnchor == .bottom)
            let color = (style.stroke ?? .ink).onPaper(dark: dark)
            ZStack {
                strokePath(points, head: head, tail: tail)
                    .stroke(color, style: StrokeStyle(lineWidth: style.lineWidth, lineCap: .round, lineJoin: .round, dash: dashPattern))
                if line.arrows == .end || line.arrows == .both {
                    arrowHead(tip: points[points.count - 1], from: points[points.count - 2], color: color)
                }
                if line.arrows == .start || line.arrows == .both {
                    arrowHead(tip: points[0], from: points[1], color: color)
                }
                if let label = payload.label, !label.isEmpty {
                    BoardCrisp(size: CGSize(width: 240, height: 90)) { factor in
                        Text(label)
                            .font(BoardTextStyle.Family.system.font(15 * factor, bold: false))
                            .foregroundStyle(BoardColor.ink.color)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 6 * factor)
                            .padding(.vertical, 2 * factor)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 4 * factor))
                    }
                    .position(labelPoint(points, head: head, tail: tail))
                }
            }
        }
    }

    private func labelPoint(_ points: [CGPoint], head: CGPoint, tail: CGPoint) -> CGPoint {
        LineGeometry.labelPoint(points, head: head, tail: tail, curved: line.routing == .curved)
    }

    private func strokePath(_ points: [CGPoint], head: CGPoint, tail: CGPoint) -> Path {
        Path { path in
            if line.routing == .curved {
                path.move(to: head)
                path.addQuadCurve(to: tail, control: curveControl(head, tail))
            } else {
                path.addLines(points)
            }
        }
    }

    private func curveControl(_ head: CGPoint, _ tail: CGPoint) -> CGPoint { LineGeometry.curveControl(head, tail) }

    private var dashPattern: [CGFloat] {
        switch line.dash {
        case .solid: []
        case .dashed: [style.lineWidth * 4, style.lineWidth * 3]
        case .dotted: [0.1, style.lineWidth * 2.2]
        }
    }

    private func arrowHead(tip: CGPoint, from base: CGPoint, color: Color) -> some View {
        let size = 6 + style.lineWidth * 2.2
        let angle = atan2(tip.y - base.y, tip.x - base.x)
        let wing = Double.pi / 7
        return Path { path in
            path.move(to: tip)
            path.addLine(to: CGPoint(x: tip.x - size * cos(angle - wing), y: tip.y - size * sin(angle - wing)))
            path.addLine(to: CGPoint(x: tip.x - size * cos(angle + wing), y: tip.y - size * sin(angle + wing)))
            path.closeSubpath()
        }
        .fill(color)
    }
}

struct LineInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        if case .line = item.content {
            let style = item.style.line ?? BoardLineStyle()
            Button("Beschriftung bearbeiten", systemImage: "character.cursor.ibeam") {
                session.dismissSheet()
                session.beginEditing(item.id)
            }
            Picker("Enden", selection: binding(style, \.arrows)) {
                Text("Linie").tag(BoardLineStyle.Arrows.none)
                Text("Pfeil am Ende").tag(BoardLineStyle.Arrows.end)
                Text("Pfeil am Anfang").tag(BoardLineStyle.Arrows.start)
                Text("Doppelpfeil").tag(BoardLineStyle.Arrows.both)
            }
            Picker("Strich", selection: binding(style, \.dash)) {
                Text("Durchgezogen").tag(BoardLineStyle.Dash.solid)
                Text("Gestrichelt").tag(BoardLineStyle.Dash.dashed)
                Text("Gepunktet").tag(BoardLineStyle.Dash.dotted)
            }
            Picker("Führung", selection: binding(style, \.routing)) {
                Text("Gerade").tag(BoardLineStyle.Routing.straight)
                Text("Gewinkelt").tag(BoardLineStyle.Routing.angled)
                Text("Gebogen").tag(BoardLineStyle.Routing.curved)
            }
        }
    }

    private func binding<Value>(_ style: BoardLineStyle, _ keyPath: WritableKeyPath<BoardLineStyle, Value>) -> Binding<Value> {
        Binding(get: { style[keyPath: keyPath] }, set: { value in
            var new = style
            new[keyPath: keyPath] = value
            session.edit(item.id) { $0.style.line = new }
        })
    }
}

extension BoardSession {
    /// Linie und Pfeil aus „Hinzufügen“ als eigenständige Objekte.
    func addLine(arrows: BoardLineStyle.Arrows) {
        add(.line(LinePayload()), size: CGSize(width: 220, height: BoardGeometry.minimumSide),
            style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: BoardLineStyle(arrows: arrows)))
    }
}

/// Die Beschriftung einer Linie, nach Doppeltipp in der Ebene über dem Papier. Der Rahmen einer flachen Linie ist nur 8 pt hoch,
/// das Feld ragt mittig darüber hinaus. Tippen läuft wie bei Text über `session.previewEdit`, leer heißt keine Beschriftung.
struct LineItemEditor: View {
    let payload: LinePayload
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        TextItemEditor(text: payload.label ?? "") { text in
            var new = payload
            new.label = text.isEmpty ? nil : text
            session.previewEdit(item.id) { $0.content = .line(new) }
        }
        .frame(width: max(item.size.width, 200), height: 56)
    }
}

/// Einträge im Menü „Weitere“: der Schalter für den Diagramm-Modus. Er liegt in den Einstellungen des Geräts
/// (`@AppStorage`), weil `BoardSettings` dem Kern gehört; so lässt er sich auch per Startargument vorwählen.
/// Nicht in „Ansicht“: Dort schöbe er auf dem Außendisplay Szenen, Suchen und Gesperrte Objekte unter den Rand (gemessen, Plan Abschnitt 11).
struct LineMenuEntries: View {
    @AppStorage("mb.board.tafelDiagramm") private var diagram = false
    let session: BoardSession

    var body: some View {
        Section {
            Toggle(isOn: $diagram) { Label("Diagrammverbindungen", systemImage: "arrow.triangle.branch") }
        }
    }
}

// MARK: Enden und Diagramm-Modus über der Tinte

/// Über der Tinte, in Fensterpunkten: die Griffe der gewählten Linie und, im Diagramm-Modus, die Verbindungspfeile am gewählten Objekt.
/// 44 pt bei jedem Zoom, weil sie wie die Rahmengriffe in der Ansicht rechnen.
struct LineSelectionLayer: View {
    @AppStorage("mb.board.tafelDiagramm") private var diagram = false
    let session: BoardSession

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            if session.mode != .drawing, session.editingID == nil {
                if let line = Self.grippedLine(session) { LineGrips(session: session, lineID: line.id) }
                if diagram, let item = connectableItem { DiagramArrows(session: session, item: item) }
            }
        }
    }

    /// Die Linie, deren Enden Griffe bekommen: jede einzeln gewählte, ungesperrte Linie, unabhängig von Größe und Zoom.
    static func grippedLine(_ session: BoardSession) -> BoardItem? {
        let items = session.selectedItems
        guard items.count == 1, case .line = items[0].content, !items[0].locked else { return nil }
        return items[0]
    }

    private var connectableItem: BoardItem? {
        let items = session.selectedItems
        guard items.count == 1, !items[0].locked else { return nil }
        if case .line = items[0].content { return nil }
        return items[0]
    }
}

private enum LineEnd { case start, end }

/// Die zwei Griffe an den Enden einer gewählten Linie. Ziehen verschiebt das Ende, über einem anderen Objekt hängt es sich an den
/// Anschlusspunkt nächst dem Finger: Mitte oder eine der vier Seiten. Das Ende springt schon beim Ziehen dorthin, so sieht man die Wahl.
private struct LineGrips: View {
    let session: BoardSession
    let lineID: UUID

    var body: some View {
        if let item = session.board.item(lineID), case .line(let payload) = item.content {
            let head = BoardGeometry.view(item.box.world(LineGeometry.local(payload.start, in: item.size)), zoom: session.zoom, offset: session.offset)
            let tail = BoardGeometry.view(item.box.world(LineGeometry.local(payload.end, in: item.size)), zoom: session.zoom, offset: session.offset)
            grip(at: head, end: .start, label: "Griff Anfang")
            grip(at: tail, end: .end, label: "Griff Ende")
        }
    }

    private func grip(at point: CGPoint, end: LineEnd, label: String) -> some View {
        LineDot(point: point)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(BoardHandleLayer.space))
                .onChanged { move(end, to: $0.location) }
                .onEnded { _ in session.commit() })
            .accessibilityLabel(label)
    }

    /// Das gezogene Ende folgt dem Finger; `LinePayload.follow` setzt ein angehängtes Ende danach auf den Anschlusspunkt.
    private func move(_ end: LineEnd, to location: CGPoint) {
        let pointer = BoardGeometry.board(view: location, zoom: session.zoom, offset: session.offset)
        let target = LineGeometry.target(in: session.board, at: pointer, tolerance: 8 / session.zoom, excluding: [lineID])
        session.preview { board in
            guard let index = board.items.firstIndex(where: { $0.id == lineID }), case .line(var payload) = board.items[index].content else { return }
            let box = board.items[index].box
            var head = box.world(LineGeometry.local(payload.start, in: box.size))
            var tail = box.world(LineGeometry.local(payload.end, in: box.size))
            switch end {
            case .start:
                if let target { payload.startItem = target.id; payload.startAnchor = LineGeometry.nearestAnchor(target, to: pointer) }
                else { payload.startItem = nil; payload.startAnchor = nil; head = pointer }
            case .end:
                if let target { payload.endItem = target.id; payload.endAnchor = LineGeometry.nearestAnchor(target, to: pointer) }
                else { payload.endItem = nil; payload.endAnchor = nil; tail = pointer }
            }
            let frame = LineGeometry.frame(from: head, to: tail)
            payload.start = frame.start
            payload.end = frame.end
            board.items[index].center = frame.center
            board.items[index].size = frame.size
            board.items[index].rotation = 0
            board.items[index].content = .line(payload)
        }
    }
}

/// Die Verbindungspfeile an den vier Seiten des gewählten Objekts. Ziehen auf ein Objekt verbindet, ins Leere öffnet ein Formmenü
/// und legt eine angebundene Form an. Halten legt mehrere gleich verteilte, verbundene Formen an.
private struct DiagramArrows: View {
    let session: BoardSession
    let item: BoardItem

    @State private var active: (anchor: LineAnchor, point: CGPoint)?
    @State private var pressStart: Date?
    @State private var drop: Drop?
    @State private var fan: Fan?

    private struct Drop: Identifiable { let id = UUID(); let anchor: LineAnchor; let point: CGPoint }
    private struct Fan: Identifiable { let id = UUID(); let anchor: LineAnchor }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let active {
                let from = BoardGeometry.view(LineGeometry.anchorPoint(of: item, active.anchor), zoom: session.zoom, offset: session.offset)
                Path { $0.move(to: from); $0.addLine(to: active.point) }
                    .stroke(Self.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            ForEach(LineAnchor.sides, id: \.self) { side in arrow(side) }
        }
        .confirmationDialog("Verbundene Form", isPresented: Binding(get: { drop != nil }, set: { if !$0 { drop = nil } }), presenting: drop) { drop in
            Button("Rechteck") { create(drop.anchor, at: drop.point, content: .shape(ShapePayload(kind: .rectangle))) }
            Button("Oval") { create(drop.anchor, at: drop.point, content: .shape(ShapePayload(kind: .oval))) }
            Button("Notiz") { create(drop.anchor, at: drop.point, content: .sticky(StickyPayload())) }
            Button("Abbrechen", role: .cancel) { }
        }
        .confirmationDialog("Mehrere Formen", isPresented: Binding(get: { fan != nil }, set: { if !$0 { fan = nil } }), presenting: fan) { fan in
            ForEach([2, 3, 4], id: \.self) { count in Button("\(count) Formen") { createFan(fan.anchor, count: count) } }
            Button("Abbrechen", role: .cancel) { }
        }
    }

    private static var accent: Color { Palette.boardAccent }

    private func arrow(_ side: LineAnchor) -> some View {
        // Am Rahmen, nicht am Anschluss auf der Kante: Die Pfeile stehen außen neben den Rahmengriffen, von der Kante aus rückten sie in den Rahmen und auf die Griffe.
        let edge = BoardGeometry.view(LineGeometry.anchorPoint(on: item.box, side), zoom: session.zoom, offset: session.offset)
        let place = CGPoint(x: edge.x + side.outward.x * (BoardGeometry.handleOutset + 10), y: edge.y + side.outward.y * (BoardGeometry.handleOutset + 10))
        return Image(systemName: "arrow.right.circle.fill")
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white, Self.accent)
            .rotationEffect(.radians(atan2(side.outward.y, side.outward.x)))
            .frame(width: BoardGeometry.handleTarget, height: BoardGeometry.handleTarget)
            .contentShape(Rectangle())
            .position(place)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(BoardHandleLayer.space))
                .onChanged { value in
                    if pressStart == nil { pressStart = Date() }
                    active = (side, value.location)
                }
                .onEnded { value in finish(side, value) })
            .accessibilityLabel("Verbindung \(side.label)")
            .accessibilityAction(named: "Verbundene Form anlegen") {
                drop = Drop(anchor: side, point: LineGeometry.fan(from: item.box, side: side, count: 1)[0])
            }
    }

    private func finish(_ side: LineAnchor, _ value: DragGesture.Value) {
        let held = Date().timeIntervalSince(pressStart ?? Date()) > 0.5
        active = nil
        pressStart = nil
        let pointer = BoardGeometry.board(view: value.location, zoom: session.zoom, offset: session.offset)
        if hypot(value.translation.width, value.translation.height) > 24 {
            if let target = LineGeometry.target(in: session.board, at: pointer, tolerance: 8 / session.zoom, excluding: [item.id]) {
                connect(side, to: target)
            } else {
                drop = Drop(anchor: side, point: BoardGeometry.clampedToSurface(pointer))
            }
        } else if held {
            fan = Fan(anchor: side)
        }
    }

    /// Eine Verbindung zu einem vorhandenen Objekt, Pfeil zum Ziel hin.
    /// shortcut: Das Ziel bekommt die zugewandte Seite, einen anderen Anschluss wählt man danach am Griff des Endes. Aufrüsten, wenn
    /// schon dieses Ziehen die Anschlusspunkte des Ziels zeigen soll.
    private func connect(_ side: LineAnchor, to target: BoardItem) {
        let facing = LineGeometry.anchorFacing(target.box, toward: item.center)
        let line = BoardItem(center: item.center, size: CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide),
                             style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: BoardLineStyle(arrows: .end)),
                             content: .line(LinePayload(startItem: item.id, endItem: target.id, startAnchor: side, endAnchor: facing)))
        session.change { $0.items.append(line) }
        session.select([line.id])
    }

    /// Eine neue, angebundene Form an der Loslass-Stelle.
    private func create(_ side: LineAnchor, at point: CGPoint, content: BoardContent) {
        let size = sizeFor(content)
        let shape = BoardItem(center: point, size: size, style: item.style, content: content)
        let line = BoardItem(center: point, size: CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide),
                             style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: BoardLineStyle(arrows: .end)),
                             content: .line(LinePayload(startItem: item.id, endItem: shape.id, startAnchor: side, endAnchor: side.opposite)))
        session.change { $0.items.append(shape); $0.items.append(line) }
        session.select([shape.id])
    }

    /// Mehrere gleich verteilte, verbundene Formen, ein Schritt Rückgängig.
    private func createFan(_ side: LineAnchor, count: Int) {
        let centers = LineGeometry.fan(from: item.box, side: side, count: count)
        var shapes: [BoardItem] = [], lines: [BoardItem] = []
        for center in centers {
            let shape = BoardItem(center: BoardGeometry.clampedToSurface(center), size: CGSize(width: 160, height: 120), style: item.style, content: .shape(ShapePayload(kind: .rectangle)))
            shapes.append(shape)
            lines.append(BoardItem(center: shape.center, size: CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide),
                                   style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: BoardLineStyle(arrows: .end)),
                                   content: .line(LinePayload(startItem: item.id, endItem: shape.id, startAnchor: side, endAnchor: side.opposite))))
        }
        session.change { $0.items += shapes + lines }
        session.select(Set(shapes.map(\.id)))
    }

    private func sizeFor(_ content: BoardContent) -> CGSize {
        if case .sticky = content { return CGSize(width: 180, height: 180) }
        return CGSize(width: 160, height: 120)
    }
}

/// Der Punkt eines Griffs: weiß mit blauem Rand, 14 pt sichtbar in einem 44-pt-Ziel, wie die Rahmengriffe.
private struct LineDot: View {
    let point: CGPoint
    private static var accent: Color { Palette.boardAccent }

    var body: some View {
        Circle().fill(.white).overlay(Circle().stroke(Self.accent, lineWidth: 2))
            .frame(width: 14, height: 14)
            .frame(width: BoardGeometry.handleTarget, height: BoardGeometry.handleTarget)
            .contentShape(Rectangle())
            .position(point)
    }
}
