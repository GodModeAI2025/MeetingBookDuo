import SwiftUI

// Paket F: Formen, Formenbibliothek, Kombinieren, Stil. Payload, Darstellung, Format und Menüeinträge liegen hier, Tafel und Leiste bleiben unberührt.

struct ShapePayload: BoardPayload {
    /// `rectangle` und `oval` sind parametrisch, `custom` trägt einen eigenen Pfad aus dem Kombinieren.
    /// Die übrigen kommen aus Flussdiagramm und BPMN, auch sie sind reine Pfade im Rahmen. Alte Tafeln kennen nur die ersten drei.
    /// Stern und Blockpfeil sind Grundformen aus Freeform, mit einem eigenen Griff für die Zacken und die Spitze.
    enum Kind: String, Codable, Sendable, CaseIterable { case rectangle, oval, custom, capsule, diamond, parallelogram, document, cylinder, triangle, hexagon, star, arrow

        var label: String {
            switch self {
            case .rectangle: "Rechteck"
            case .oval: "Oval"
            case .custom: "Form"
            case .capsule: "Kapsel"
            case .diamond: "Raute"
            case .parallelogram: "Parallelogramm"
            case .document: "Dokument"
            case .cylinder: "Zylinder"
            case .triangle: "Dreieck"
            case .hexagon: "Sechseck"
            case .star: "Stern"
            case .arrow: "Blockpfeil"
            }
        }

        /// Ob der Umriss den Rahmen in allen vier Seitenmitten berührt. Bei den anderen sucht `LineGeometry.anchorPoint` die Kante.
        var touchesFrameSides: Bool {
            switch self {
            case .rectangle, .oval, .capsule, .diamond, .hexagon, .cylinder: true
            case .custom, .parallelogram, .document, .triangle, .star, .arrow: false
            }
        }
    }

    /// Ein Zeichen in der Form, für BPMN: X, Plus und Kreis im Gateway, der zweite Ring im Zwischenereignis.
    enum Mark: String, Codable, Sendable { case cross, plus, circle, ring }

    var kind = Kind.rectangle
    /// Text in der Form.
    var text: String?
    /// Nur beim Rechteck, nil ist eckig.
    var cornerRadius: Double?
    /// Schrift der Beschriftung. In der Payload, weil `ShapeItemView` sie sonst nicht bekäme, siehe `BoardTextStyle`.
    var textStyle: BoardTextStyle?
    /// Nur bei `.custom`: der Umriss, auf das Einheitsquadrat normiert, als `Path.description`. So überlebt er das Sichern und skaliert mit der Größe.
    var path: String?
    /// Was die Form bedeutet, aus der Bibliothek, etwa „Entscheidung“ oder „Spalte“. Wie `SymbolPayload.label` für VoiceOver und den Text ans Modell.
    var label: String?
    var mark: Mark?
    /// Nur beim Stern: wie viele Zacken (nil ist 5) und wie tief, als innerer Radius im Verhältnis zum äußeren (nil ist 0,45).
    var spikes: Int?
    var innerRadius: Double?
    /// Nur beim Blockpfeil: Länge der Spitze als Anteil der Breite (nil ist 0,4), Stärke des Schafts als Anteil der Höhe (nil ist 0,5).
    var headLength: Double?
    var shaftWidth: Double?

    var name: String { label ?? kind.label }

    /// Tiefe der Zacken (1 − innerer Radius), Länge der Spitze und Stärke des Schafts, mit Standard. Griff und Format setzen sie hier,
    /// so haben beide dieselben Grenzen: Ein Rest Zacke, Spitze und Schaft bleibt immer, ganz rund wird der Stern nie.
    var depth: Double { get { 1 - (innerRadius ?? 0.45) } set { innerRadius = min(max(1 - newValue, 0.1), 0.95) } }
    var head: Double { get { headLength ?? 0.4 } set { headLength = min(max(newValue, 0.05), 1) } }
    var shaft: Double { get { shaftWidth ?? 0.5 } set { shaftWidth = min(max(newValue, 0.05), 1) } }

    func summary(in board: Board) -> String? {
        guard let text, !text.isEmpty else { return name }
        return "\(name) „\(text)“"
    }

    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginEditing(item.id) }

    /// Der Eckenradius als Beispiel für einen eigenen Griff: 30 Fensterpunkte innen an der Ecke, so berührt sein Ziel das der Ecke nur,
    /// der Finger schiebt ihn entlang der oberen Kante. Nur beim echten Rechteck. Stern und Blockpfeil haben ihre Griffe in `formHandles`.
    func handles(of item: BoardItem, zoom: CGFloat) -> [BoardPayloadHandle] {
        // Höchstens ein Viertel der kurzen Seite, sonst träfen sich die Ränder in `grip`. Wo die Tafel Griffe zeigt (`handlesFromSide`), sind es 30 pt.
        if kind == .star || kind == .arrow { return formHandles(of: item, inset: min(30 / zoom, min(item.size.width, item.size.height) / 4)) }
        guard kind == .rectangle else { return [] }
        let inset = 30 / zoom, radius = cornerRadius ?? 0, left = -item.size.width / 2, top = -item.size.height / 2
        return [BoardPayloadHandle(id: "radius", label: "Griff Eckenradius", local: CGPoint(x: left + inset + radius, y: top + inset)) { item, pointer in
            guard case .shape(var payload) = item.content else { return }
            let limit = min(item.size.width, item.size.height) / 2
            payload.cornerRadius = min(max(pointer.x + item.size.width / 2 - inset, 0), limit)
            item.content = .shape(payload)
        }]
    }

    /// Ein Griff auf einer Ecke des Umrisses, wie der grüne Punkt in Freeform. Am Stern auf der ersten inneren Ecke: zur Mitte hin werden
    /// die Zacken tiefer, nach außen flacher. Am Blockpfeil am Ansatz der Spitze oben: waagerecht die Länge der Spitze, senkrecht die Stärke des Schafts.
    /// Nahe am Rand rückt der Griff nach innen, siehe `grip`.
    private func formHandles(of item: BoardItem, inset: CGFloat) -> [BoardPayloadHandle] {
        let frame = CGRect(x: -item.size.width / 2, y: -item.size.height / 2, width: item.size.width, height: item.size.height)
        if kind == .star {
            return [BoardPayloadHandle(id: "spikes", label: "Griff Zacken", local: Self.grip(starCorners(in: frame)[1], in: item.size, inset: inset)) { item, pointer in
                guard case .shape(var payload) = item.content else { return }
                let unit = payload.unitStar
                let corner = Self.grip(pointer, in: item.size, inset: inset, back: true)
                let inside = Self.map(corner, from: CGRect(x: -item.size.width / 2, y: -item.size.height / 2, width: item.size.width, height: item.size.height), to: unit.box)
                payload.depth = 1 - hypot(inside.x, inside.y)
                item.content = .shape(payload)
            }]
        }
        return [BoardPayloadHandle(id: "arrowhead", label: "Griff Pfeilspitze", local: Self.grip(arrowCorners(in: frame)[1], in: item.size, inset: inset)) { item, pointer in
            guard case .shape(var payload) = item.content else { return }
            let corner = Self.grip(pointer, in: item.size, inset: inset, back: true)
            payload.head = (item.size.width / 2 - corner.x) / item.size.width
            payload.shaft = -2 * corner.y / item.size.height
            item.content = .shape(payload)
        }]
    }

    /// Wo der Griff zu einer Ecke sitzt: auf ihr, nur in den äußeren `2 × inset` jeder Achse auf halbem Weg nach innen. So bleibt er
    /// `inset` vom Rand, neben den Rahmengriffen, die obenauf liegen und 8 pt nach innen reichen, und die Ecke kommt trotzdem bis an den Rand.
    /// `back` rechnet den Finger auf die Ecke zurück, so verstellt ein Griff nichts, den man an seinem Platz fasst.
    /// shortcut: am Rand zählt doppelt, wie weit neben der Mitte man den Griff fasst, weil `dragPayloadHandle` keinen Versatz kennt wie `dragHandle`. Aufrüsten mit einem Versatz im Kern, wenn das stört.
    private static func grip(_ point: CGPoint, in size: CGSize, inset: CGFloat, back: Bool = false) -> CGPoint {
        func axis(_ value: CGFloat, _ half: CGFloat) -> CGFloat {
            let edge = half - abs(value)
            guard edge < 2 * inset else { return value }
            return (half - (back ? 2 * (edge - inset) : inset + edge / 2)) * (value < 0 ? -1 : 1)
        }
        return CGPoint(x: axis(point.x, size.width / 2), y: axis(point.y, size.height / 2))
    }

    /// Die Ecken des Sterns, außen und innen im Wechsel, die erste Zacke oben. Auf `rect` gestreckt, so füllt er den Rahmen wie jede Form.
    func starCorners(in rect: CGRect) -> [CGPoint] {
        let unit = unitStar
        return unit.corners.map { Self.map($0, from: unit.box, to: rect) }
    }

    /// Der Blockpfeil nach rechts: Schaft, Ansatz der Spitze, Spitze. Die zweite Ecke ist der Ansatz oben, dort sitzt der Griff.
    func arrowCorners(in rect: CGRect) -> [CGPoint] {
        let neck = rect.maxX - rect.width * head, half = rect.height * shaft / 2
        return [CGPoint(x: rect.minX, y: rect.midY - half), CGPoint(x: neck, y: rect.midY - half), CGPoint(x: neck, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                CGPoint(x: neck, y: rect.maxY), CGPoint(x: neck, y: rect.midY + half), CGPoint(x: rect.minX, y: rect.midY + half)]
    }

    /// Der Stern im Einheitskreis und sein Rahmen dort. Der Rahmen hängt an der Tiefe, wenn innere Ecken über die äußeren hinausreichen.
    private var unitStar: (corners: [CGPoint], box: CGRect) {
        let count = max(spikes ?? 5, 3), inner = 1 - depth
        let corners = (0..<count * 2).map { index in
            let angle = -Double.pi / 2 + Double(index) * .pi / Double(count), radius = index.isMultiple(of: 2) ? 1 : inner
            return CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
        }
        return (corners, Path { $0.addLines(corners) }.boundingRect)
    }

    /// Ein Punkt von einem Rahmen in einen anderen, je Achse gestreckt.
    private static func map(_ point: CGPoint, from source: CGRect, to target: CGRect) -> CGPoint {
        CGPoint(x: target.minX + (point.x - source.minX) / source.width * target.width, y: target.minY + (point.y - source.minY) / source.height * target.height)
    }

    /// Die Umrisslinie in `rect`, geteilt von Darstellung und Kombinieren. `rect` darf jeden Ursprung haben.
    func outline(in rect: CGRect) -> Path {
        let (x0, x1, y0, y1, w, h) = (rect.minX, rect.maxX, rect.minY, rect.maxY, rect.width, rect.height)
        func polygon(_ points: [CGPoint]) -> Path { Path { $0.addLines(points); $0.closeSubpath() } }
        switch kind {
        case .rectangle: return Path(roundedRect: rect, cornerRadius: cornerRadius ?? 0)
        case .oval: return Path(ellipseIn: rect)
        case .capsule: return Path(roundedRect: rect, cornerRadius: min(w, h) / 2)
        case .diamond: return polygon([CGPoint(x: rect.midX, y: y0), CGPoint(x: x1, y: rect.midY), CGPoint(x: rect.midX, y: y1), CGPoint(x: x0, y: rect.midY)])
        case .parallelogram:
            let skew = min(w * 0.2, h)
            return polygon([CGPoint(x: x0 + skew, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1 - skew, y: y1), CGPoint(x: x0, y: y1)])
        case .triangle: return polygon([CGPoint(x: rect.midX, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)])
        case .hexagon:
            let tip = min(w / 4, h / 2)
            return polygon([CGPoint(x: x0, y: rect.midY), CGPoint(x: x0 + tip, y: y0), CGPoint(x: x1 - tip, y: y0),
                            CGPoint(x: x1, y: rect.midY), CGPoint(x: x1 - tip, y: y1), CGPoint(x: x0 + tip, y: y1)])
        case .document:
            // Die Welle unten: eine kubische Kurve mit Kontrollpunkten um 3,46 × den Ausschlag, so reicht sie genau bis an den Rahmen.
            let swing = h * 0.07, base = y1 - swing
            return Path { path in
                path.addLines([CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: base)])
                path.addCurve(to: CGPoint(x: x0, y: base), control1: CGPoint(x: x1 - w * 0.35, y: base - swing * 3.46), control2: CGPoint(x: x0 + w * 0.35, y: base + swing * 3.46))
                path.closeSubpath()
            }
        case .cylinder:
            let lid = Self.cylinderLid(rect)
            return Path(ellipseIn: lid)
                .union(Path(CGRect(x: x0, y: lid.midY, width: w, height: h - lid.height)))
                .union(Path(ellipseIn: lid.offsetBy(dx: 0, dy: h - lid.height)))
        case .star: return polygon(starCorners(in: rect))
        case .arrow: return polygon(arrowCorners(in: rect))
        case .custom:
            guard let path, let base = Path(path) else { return Path() }
            return base.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height))
        }
    }

    /// Was über die Füllung gestrichen wird: der vordere Rand des Zylinderdeckels und das BPMN-Zeichen. Nicht Teil des Umrisses, also auch nicht des Kombinierens.
    func decoration(in rect: CGRect) -> Path {
        var path = Path()
        if kind == .cylinder { path.addEllipse(in: Self.cylinderLid(rect)) }
        let reach = min(rect.width, rect.height) * 0.22, x = rect.midX, y = rect.midY
        switch mark {
        case .cross:
            path.move(to: CGPoint(x: x - reach, y: y - reach)); path.addLine(to: CGPoint(x: x + reach, y: y + reach))
            path.move(to: CGPoint(x: x + reach, y: y - reach)); path.addLine(to: CGPoint(x: x - reach, y: y + reach))
        case .plus:
            path.move(to: CGPoint(x: x, y: y - reach * 1.3)); path.addLine(to: CGPoint(x: x, y: y + reach * 1.3))
            path.move(to: CGPoint(x: x - reach * 1.3, y: y)); path.addLine(to: CGPoint(x: x + reach * 1.3, y: y))
        case .circle: path.addEllipse(in: CGRect(x: x - reach * 1.2, y: y - reach * 1.2, width: reach * 2.4, height: reach * 2.4))
        case .ring: path.addPath(outline(in: rect.insetBy(dx: 5, dy: 5)))
        case nil: break
        }
        return path
    }

    /// Die Form wechseln. „Entscheidung“ passt nicht mehr, wenn aus der Raute ein Rechteck wird, und das X des Gateways auch nicht.
    static func setKind(_ kind: Kind, of item: inout BoardItem) {
        guard case .shape(var p) = item.content, p.kind != kind else { return }
        p.kind = kind
        if kind != .custom { p.path = nil }
        p.label = nil
        p.mark = nil
        item.content = .shape(p)
    }

    private static func cylinderLid(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2 * min(rect.height * 0.15, rect.width * 0.3))
    }
}

/// Ein SF Symbol, gefüllt, ohne Rahmen und ohne Formgriffe. Es behält beim Skalieren sein Seitenverhältnis.
struct SymbolPayload: BoardPayload {
    var systemName: String
    /// Der deutsche Name aus der Bibliothek, für VoiceOver und den Text ans Modell.
    var label: String?
    var name: String { "Symbol" }
    var keepsAspect: Bool { true }
    func summary(in board: Board) -> String? { label.map { "Symbol „\($0)“" } ?? name }
}

// MARK: Kombinieren und Aufteilen

/// Vereinen, Schnittmenge, Abziehen, Ausschließen, Aufteilen. Reine Geometrie über `SwiftUI.Path`, damit sie sich testen lässt.
enum ShapeCombine {
    enum Op: String, CaseIterable { case union, intersection, subtract, exclude

        var label: String {
            switch self { case .union: "Vereinen"; case .intersection: "Schnittmenge"; case .subtract: "Abziehen"; case .exclude: "Ausschließen" }
        }
        var symbol: String {
            switch self {
            case .union: "square.on.square"
            case .intersection: "square.on.square.intersection.dashed"
            case .subtract: "square.on.square.dashed"
            case .exclude: "square.on.square.squareshape.controlhandles"
            }
        }
    }

    /// Der Umriss eines Form-Objekts in Tafelkoordinaten, mit seiner Drehung.
    static func worldPath(of item: BoardItem) -> Path? {
        guard case .shape(let payload) = item.content else { return nil }
        let rect = CGRect(x: -item.size.width / 2, y: -item.size.height / 2, width: item.size.width, height: item.size.height)
        return payload.outline(in: rect).applying(CGAffineTransform(translationX: item.center.x, y: item.center.y).rotated(by: item.rotation))
    }

    /// Das Ergebnis als neues `.custom`-Objekt, oder nil, wenn nichts übrig bleibt (etwa eine leere Schnittmenge). Der Stil kommt vom ersten.
    static func combined(_ items: [BoardItem], _ op: Op) -> BoardItem? {
        let paths = items.compactMap(worldPath)
        guard paths.count >= 2 else { return nil }
        var result = paths[0]
        for other in paths.dropFirst() {
            switch op {
            case .union: result = result.union(other)
            case .intersection: result = result.intersection(other)
            case .subtract: result = result.subtracting(other)
            case .exclude: result = result.symmetricDifference(other)
            }
        }
        return object(from: result, style: items.first?.style ?? BoardStyle())
    }

    /// Eine zusammengesetzte Form in ihre Teilpfade. Jeder Teil wird ein eigenes Objekt.
    static func split(_ item: BoardItem) -> [BoardItem] {
        guard case .shape(let payload) = item.content, payload.kind == .custom, let world = worldPath(of: item) else { return [] }
        let parts = subpaths(of: world)
        guard parts.count > 1 else { return [] }
        return parts.compactMap { object(from: $0, style: item.style) }
    }

    /// Hat die Form mehrere Teile und lässt sich also aufteilen?
    static func canSplit(_ item: BoardItem) -> Bool {
        guard case .shape(let payload) = item.content, payload.kind == .custom, let world = worldPath(of: item) else { return false }
        return subpaths(of: world).count > 1
    }

    /// Neues `.custom`-Objekt aus einem Weltpfad: Rahmen gleich Umriss, Pfad auf das Einheitsquadrat normiert, Drehung 0, denn der Pfad trägt sie schon.
    private static func object(from world: Path, style: BoardStyle) -> BoardItem? {
        let bounds = world.boundingRect
        guard bounds.width > 0.5, bounds.height > 0.5 else { return nil }
        // Erst verschieben, dann skalieren: die Umkehrung von `outline(in:)`, das erst skaliert und dann verschiebt.
        let unit = world.applying(CGAffineTransform(scaleX: 1 / bounds.width, y: 1 / bounds.height).translatedBy(x: -bounds.minX, y: -bounds.minY))
        var payload = ShapePayload(kind: .custom)
        payload.path = unit.description
        return BoardItem(center: BoardGeometry.clampedToSurface(CGPoint(x: bounds.midX, y: bounds.midY)), size: bounds.size, style: style, content: .shape(payload))
    }

    /// Nach Teilpfaden trennen: ein neuer Pfad bei jedem `move`.
    /// shortcut: ein Loch (etwa der Ring aus „Abziehen“) wird ein eigener Teil, keine Lochlogik. Aufrüsten, falls Freeform-genaues Aufteilen nötig wird.
    private static func subpaths(of path: Path) -> [Path] {
        var result: [Path] = []
        var current = Path()
        path.forEach { element in
            switch element {
            case .move(let to):
                if !current.isEmpty { result.append(current) }
                current = Path()
                current.move(to: to)
            case .line(let to): current.addLine(to: to)
            case .quadCurve(let to, let control): current.addQuadCurve(to: to, control: control)
            case .curve(let to, let control1, let control2): current.addCurve(to: to, control1: control1, control2: control2)
            case .closeSubpath: current.closeSubpath()
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}

// MARK: Darstellung

struct ShapeItemView: View {
    let payload: ShapePayload
    let style: BoardStyle
    let size: CGSize
    @Environment(\.boardDark) private var dark

    var body: some View {
        // Ohne Füllung stehen Umriss und Text auf dem Papier.
        let open = dark && style.fill == nil
        ShapeOutline(payload: payload)
            .fill(style.fill?.color ?? .clear)
            .overlay {
                if let stroke = style.stroke { ShapeOutline(payload: payload).stroke(stroke.onPaper(dark: open), lineWidth: style.lineWidth) }
            }
            .overlay {
                if payload.kind == .cylinder || payload.mark != nil {
                    ShapeOutline(payload: payload, decoration: true).stroke((style.stroke ?? .ink).onPaper(dark: open), lineWidth: style.lineWidth)
                }
            }
            .overlay {
                if let text = payload.text, !text.isEmpty { BoardText(text, size: size, style: payload.textStyle ?? BoardTextStyle(), onPaper: style.fill == nil) }
            }
    }
}

private struct ShapeOutline: Shape {
    let payload: ShapePayload
    var decoration = false
    func path(in rect: CGRect) -> Path { decoration ? payload.decoration(in: rect) : payload.outline(in: rect) }
}

struct SymbolItemView: View {
    let payload: SymbolPayload
    let style: BoardStyle
    @Environment(\.boardDark) private var dark

    var body: some View {
        Image(systemName: payload.systemName).resizable().scaledToFit().foregroundStyle((style.fill ?? .ink).onPaper(dark: dark))
    }
}

// MARK: Format

struct ShapeInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        switch item.content {
        case .shape(let payload): shape(payload)
        case .symbol: BoardColorRow(title: "Farbe", color: symbolColor)
        default: EmptyView()
        }
    }

    @ViewBuilder private func shape(_ payload: ShapePayload) -> some View {
        Picker("Form", selection: kind(payload)) {
            ForEach(ShapePayload.Kind.allCases.filter { $0 != .custom || payload.kind == .custom }, id: \.self) { kind in
                Text(kind == .custom ? "Kombiniert" : kind.label).tag(kind)
            }
        }
        BoardOptionalColorRow(title: "Füllung", color: color(\.fill))
        BoardOptionalColorRow(title: "Rahmen", color: color(\.stroke))
        if item.style.stroke != nil {
            Stepper("Rahmenstärke \(Int(item.style.lineWidth)) pt", value: lineWidth, in: 1...20, step: 1)
        }
        // Die Zahl der Zacken wählt man hier, wie mit dem Regler in Freeform. Tiefe, Spitze und Schaft zieht man am Griff oder stellt sie
        // hier in Schritten ein, so kommt auch VoiceOver an sie heran: Der Griff lässt sich nur ziehen.
        if payload.kind == .star {
            Stepper("\(payload.spikes ?? 5) Zacken", value: spikes(payload), in: 3...20)
            share("Tiefe der Zacken", \.depth, payload, in: 0.05...0.9)
        }
        if payload.kind == .arrow {
            share("Länge der Spitze", \.head, payload, in: 0.05...1)
            share("Stärke des Schafts", \.shaft, payload, in: 0.05...1)
        }
        if payload.text != nil {
            TextStyleControls(style: shapeTextStyle)
        }
    }

    private func kind(_ payload: ShapePayload) -> Binding<ShapePayload.Kind> {
        Binding(
            get: { payload.kind },
            set: { new in session.edit(item.id) { ShapePayload.setKind(new, of: &$0) } }
        )
    }

    private func color(_ keyPath: WritableKeyPath<BoardStyle, BoardColor?>) -> Binding<BoardColor?> {
        Binding(get: { item.style[keyPath: keyPath] }, set: { new in session.edit(item.id) { $0.style[keyPath: keyPath] = new } })
    }

    private var lineWidth: Binding<Double> {
        Binding(get: { item.style.lineWidth }, set: { new in session.edit(item.id) { $0.style.lineWidth = new } })
    }

    private func spikes(_ payload: ShapePayload) -> Binding<Int> {
        Binding(get: { payload.spikes ?? 5 }, set: { new in session.edit(item.id) { if case .shape(var p) = $0.content { p.spikes = new; $0.content = .shape(p) } } })
    }

    /// Ein Anteil in Schritten von 5 %. VoiceOver hört den Wert in Prozent, sonst läse es den Bruch („0,5“).
    private func share(_ title: String, _ keyPath: WritableKeyPath<ShapePayload, Double>, _ payload: ShapePayload, in range: ClosedRange<Double>) -> some View {
        let percent = "\(Int((payload[keyPath: keyPath] * 100).rounded())) %"
        let value = Binding(get: { payload[keyPath: keyPath] }, set: { new in session.edit(item.id) { if case .shape(var p) = $0.content { p[keyPath: keyPath] = new; $0.content = .shape(p) } } })
        return Stepper("\(title) \(percent)", value: value, in: range, step: 0.05).accessibilityValue(percent)
    }

    private var symbolColor: Binding<BoardColor> {
        Binding(get: { item.style.fill ?? .ink }, set: { new in session.edit(item.id) { $0.style.fill = new } })
    }

    private var shapeTextStyle: Binding<BoardTextStyle> {
        Binding(
            get: { if case .shape(let p) = item.content { p.textStyle ?? BoardTextStyle() } else { BoardTextStyle() } },
            set: { new in session.edit(item.id) { if case .shape(var p) = $0.content { p.textStyle = new; $0.content = .shape(p) } } }
        )
    }
}

// MARK: Leiste und Bibliothek

extension BoardSession {
    /// Rechteck und Oval aus „Hinzufügen“, im gesicherten Standardstil.
    func addShape(_ kind: ShapePayload.Kind) {
        add(.shape(ShapePayload(kind: kind)), size: CGSize(width: 160, height: 120), style: BoardStyleTool.defaultStyle(for: "shape", in: self) ?? BoardStyle())
    }
}

/// Die Bibliothek als Sheet, in zwei Ansichten: „Bausteine“ nach den Einsatzbereichen von Miro (`areas`, in `BoardBlocks.swift`)
/// und „Symbole“ mit den Kategorien nach Freeform. Die Suche geht über beide.
/// In den Symbolen werden die Grundformen echte `.shape`-Objekte, alle anderen ein gefülltes `.symbol` ohne Rahmen und ohne Formgriffe.
struct ShapeLibrary: View {
    let session: BoardSession
    @State private var query = Self.demoArgument("-bibliothekSuche") ?? ""
    @State private var showsSymbols = Self.demoArgument("-bibliothekSymbole") != nil
    @State private var memory = LibraryMemory.load()
    @State private var userLibraries: [UserLibrary] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Nur für die Bildschirmfotos der Demo (`-demo tafel-bibliothek`): Startwerte aus den Startargumenten, im Release immer nil.
    private static func demoArgument(_ name: String) -> String? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name) else { return nil }
        return index + 1 < arguments.count ? arguments[index + 1] : ""
        #else
        nil
        #endif
    }

    /// Ab den Bedienungshilfe-Größen eine Liste statt Kacheln, sonst schnitte AX5 Namen wie „Abstimmungspunkte“ ab.
    private var listed: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if query.isEmpty {
                        Picker("Ansicht", selection: $showsSymbols) {
                            Text("Bausteine").tag(false)
                            Text("Symbole").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                    ForEach(query.isEmpty ? remembered : []) { category in section(category, countsHits: false) }
                    // Treffer aus eigenen Bibliotheken vor den eingebauten, ohne Suche der Weg zur Liste ganz unten.
                    if !query.isEmpty { UserLibrarySections(session: session, query: query, libraries: userLibraries) }
                    ForEach(filtered) { category in section(category, countsHits: !query.isEmpty) }
                    if query.isEmpty { UserLibrarySections(session: session, query: query, libraries: userLibraries) }
                    if filtered.isEmpty && userHits.isEmpty {
                        Text("Nichts gefunden").foregroundStyle(Palette.textMuted).frame(maxWidth: .infinity).padding(.top, 40)
                        let near = Self.similar(to: query, in: Self.areas + Self.categories)
                        if !near.isEmpty { section(Category(name: "Ähnliches", entries: near), countsHits: false) }
                    }
                }
                .padding()
            }
            .navigationTitle("Bibliothek")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Bausteine und Formen suchen")
            .task { userLibraries = UserLibraryStore().list() }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } }
            }
        }
        // Deckend, damit die hell erzwungene Tafel nicht durchscheint und den Kontrast im Dunkelmodus senkt.
        .presentationBackground(Palette.background)
    }

    /// Favoriten und Zuletzt verwendet, über allen Bereichen, solange nicht gesucht wird.
    private var remembered: [Category] {
        let all = Dictionary(Self.allEntries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return [("Favoriten", memory.favorites), ("Zuletzt verwendet", memory.recents)].compactMap { name, ids in
            let entries = ids.compactMap { all[$0] }
            return entries.isEmpty ? nil : Category(name: name, entries: entries)
        }
    }

    /// Jeder Eintrag einmal, über Bausteine und Symbole.
    static let allEntries: [Entry] = {
        var seen = Set<String>()
        return (areas + categories).flatMap(\.entries).filter { seen.insert($0.id).inserted }
    }()

    private func section(_ category: Category, countsHits: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(countsHits ? "\(category.name) · \(category.entries.count)" : category.name)
                .font(.headline(17, relativeTo: .headline)).accessibilityAddTraits(.isHeader)

            ForEach(category.parts) { part in
                if let title = part.title {
                    Text(title).font(.footnoteText).foregroundStyle(Palette.textMuted).accessibilityAddTraits(.isHeader)
                }
                LazyVGrid(columns: listed ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                    ForEach(part.entries) { entry in cell(entry) }
                }
            }
        }
    }

    private var userHits: [(UserLibrary, UserLibrary.Entry)] { UserLibraryStore.search(userLibraries, query: query) }

    private var filtered: [Category] {
        query.isEmpty ? (showsSymbols ? Self.categories : Self.areas) : Self.filter(Self.areas + Self.categories, query: query)
    }

    /// Rangfolge und Regeln stehen in `LibrarySearch`. Leere Suche zeigt alles. Ein Baustein, der in mehreren Bereichen steht, kommt nur einmal,
    /// unter dem ersten. Innerhalb eines Abschnitts und zwischen Bereichen steht das beste Ergebnis vorn.
    static func filter(_ categories: [Category], query: String) -> [Category] {
        let tokens = LibrarySearch.words(query)
        guard !tokens.isEmpty else { return categories }
        var seen = Set<String>()
        let found: [(category: Category, score: Int)] = categories.compactMap { category in
            let parts = category.parts.compactMap { part -> (part: Part, score: Int)? in
                let hits = part.entries.compactMap { entry -> (entry: Entry, score: Int)? in
                    guard let points = LibrarySearch.score(entry.document(category: category.name, part: part.title), tokens: tokens),
                          seen.insert(entry.id).inserted else { return nil }
                    return (entry, points)
                }
                guard let top = hits.map(\.score).max() else { return nil }
                return (Part(title: part.title, entries: hits.sorted { $0.score > $1.score }.map(\.entry)), top)
            }
            guard let top = parts.map(\.score).max() else { return nil }
            return (Category(name: category.name, parts: parts.sorted { $0.score > $1.score }.map(\.part)), top)
        }
        return found.sorted { $0.score > $1.score }.map(\.category)
    }

    /// Bei null Treffern: Einträge, deren Name der Anfrage nahe kommt, höchstens sechs.
    static func similar(to query: String, in categories: [Category]) -> [Entry] {
        let term = LibrarySearch.normalize(query).trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return [] }
        var seen = Set<String>()
        let limit = max(2, term.count / 3)
        return categories.flatMap(\.entries)
            .compactMap { entry -> (entry: Entry, distance: Int)? in
                let title = LibrarySearch.normalize(entry.label)
                let d = ([title] + LibrarySearch.words(entry.label)).map { LibrarySearch.distance($0, term) }.min() ?? limit + 1
                return d <= limit && seen.insert(entry.id).inserted ? (entry, d) : nil
            }
            .sorted { $0.distance < $1.distance }.prefix(6).map(\.entry)
    }

    /// Ein Eintrag mit Wahl (Anzahl, Farbe, Größe) öffnet ein Menü, eine zweite Stufe ein Untermenü. Alles andere setzt sofort ein.
    @ViewBuilder private func cell(_ entry: Entry) -> some View {
        if case .items(let choices, let subchoices, _, _) = entry.content, !choices.isEmpty {
            Menu {
                ForEach(choices.indices, id: \.self) { first in
                    if subchoices.isEmpty {
                        Button(choices[first]) { insert(entry, first, 0) }
                    } else {
                        Menu(choices[first]) {
                            ForEach(subchoices.indices, id: \.self) { second in Button(subchoices[second]) { insert(entry, first, second) } }
                        }
                    }
                }
            } label: { tile(entry) }
            .accessibilityLabel(entry.label)
        } else {
            Button { insert(entry, 0, 0) } label: { tile(entry) }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.label)
        }
    }

    private func tile(_ entry: Entry) -> some View {
        let layout = listed ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return layout {
            preview(entry).frame(width: listed ? 44 : nil, height: 38)
            Text(entry.label).font(.footnoteText).foregroundStyle(Palette.textPrimary)
                .lineLimit(listed ? nil : 2).multilineTextAlignment(listed ? .leading : .center).minimumScaleFactor(listed ? 1 : 0.8)
        }
        .frame(maxWidth: .infinity, minHeight: listed ? 44 : 84, alignment: listed ? .leading : .center)
        .contentShape(Rectangle())
        .contextMenu { favoriteButton(entry) }
        .accessibilityAction(named: memory.isFavorite(entry.id) ? "Aus Favoriten entfernen" : "Zu Favoriten") { memory.toggleFavorite(entry.id) }
    }

    /// Formen mit eigenem Stil (Notationen, Energiesymbole) zeigen die echte Zeichnung, die anderen ihr SF Symbol. Das Label am Knopf nennt den Titel.
    @ViewBuilder private func preview(_ entry: Entry) -> some View {
        if case .shape(let payload, let size, let style?) = entry.content {
            // Dieselbe Zeichnung wie auf der Tafel, mit dem Rahmen in voller Größe und dann verkleinert.
            Color.clear.aspectRatio(size, contentMode: .fit).padding(2)
                .overlay { GeometryReader { box in
                    ShapeItemView(payload: payload, style: style, size: size).frame(width: size.width, height: size.height)
                        .scaleEffect(min(box.size.width / size.width, box.size.height / size.height), anchor: .topLeading)
                } }
                .background(Color.white, in: RoundedRectangle(cornerRadius: 6)) // wie die Tafel, auch im Dunkelmodus
                .accessibilityHidden(true)
        } else {
            Image(systemName: entry.systemName).font(.system(size: 30)).foregroundStyle(Palette.textPrimary)
        }
    }

    private func favoriteButton(_ entry: Entry) -> some View {
        let isFavorite = memory.isFavorite(entry.id)
        return Button(isFavorite ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: isFavorite ? "star.slash" : "star") { memory.toggleFavorite(entry.id) }
    }

    private func insert(_ entry: Entry, _ first: Int, _ second: Int) {
        memory.used(entry.id)
        switch entry.content {
        case .shape(let payload, let size, let style):
            session.add(.shape(payload), size: size, style: style ?? BoardStyleTool.defaultStyle(for: "shape", in: session) ?? BoardStyle())
        case .symbol:
            session.add(.symbol(SymbolPayload(systemName: entry.systemName, label: entry.label)), size: CGSize(width: 120, height: 120),
                        style: BoardStyleTool.defaultStyle(for: "symbol", in: session) ?? BoardStyle(fill: .ink, stroke: nil))
        case .items(_, _, let grouped, let build):
            session.insert(build(first, second), grouped: grouped)
        }
        session.dismissSheet()
    }

    struct Category: Identifiable, Sendable {
        let name: String
        let parts: [Part]
        var id: String { name }
        var entries: [Entry] { parts.flatMap(\.entries) }
        init(name: String, entries: [Entry]) { self.init(name: name, parts: [Part(title: nil, entries: entries)]) }
        init(name: String, parts: [Part]) {
            self.name = name
            self.parts = parts
        }
    }

    /// Ein Abschnitt in einem Bereich, etwa „BPMN“ in „Diagramme & Abbildungen“. Ohne Titel, wenn der Bereich nur einen hat.
    struct Part: Identifiable, Sendable { let title: String?; let entries: [Entry]; var id: String { title ?? "" } }

    struct Entry: Identifiable, Sendable {
        let systemName: String
        let label: String
        let content: Content
        /// Weitere Wörter für die Suche, etwa die Vorlagen, in denen der Baustein vorkommt.
        var keywords = ""
        var id: String { systemName + label }

        enum Content: Sendable {
            /// Eine Form. Ohne eigenen Stil nimmt sie den gesicherten Standard wie Rechteck und Oval.
            case shape(ShapePayload, size: CGSize, style: BoardStyle?)
            /// Ein gefülltes SF Symbol, das Zeichen ist `systemName`.
            case symbol
            /// Objekte um (0,0), mehrere als ein Schritt Rückgängig. `choices` und `subchoices` fragen nach Anzahl, Farbe oder Größe, `build` bekommt die gewählten Stellen.
            case items(choices: [String], subchoices: [String], grouped: Bool, build: @Sendable (Int, Int) -> [BoardItem])
        }

        /// Wie bisher in den Symbolen: eine Grundform oder ein Symbol.
        init(_ systemName: String, _ label: String, kind: ShapePayload.Kind? = nil) {
            self.init(systemName, label, content: kind.map { .shape(ShapePayload(kind: $0), size: CGSize(width: 160, height: 120), style: nil) } ?? .symbol)
        }

        init(_ systemName: String, _ label: String, content: Content, keywords: String = "") {
            self.systemName = systemName
            self.label = label
            self.content = content
            self.keywords = keywords
        }

        /// Was die Suche sieht: Titel, Suchwörter samt SF-Name, Bereich und Abschnitt.
        func document(category: String, part: String?) -> LibrarySearch.Document {
            LibrarySearch.Document(title: label, tags: [keywords, systemName], context: [category, part ?? ""])
        }

        /// Die Form, die der Eintrag setzt, nil bei Symbol und Baustein.
        var kind: ShapePayload.Kind? { if case .shape(let payload, _, _) = content { payload.kind } else { nil } }
    }
}

// MARK: Menü „Weitere“

/// Weiterbauen, Stil, Kombinieren und Aufteilen, alles auf der Auswahl.
struct ShapeMenuEntries: View {
    let session: BoardSession

    var body: some View {
        if !session.selection.isEmpty {
            // Mindmap und Baum weiterbauen, vorn, weil es am Knoten die häufigste Aktion ist. In einer Gruppe wählt ein zweiter Tipp
            // den Knoten allein, siehe `BoardSession.tap`.
            if session.selectedItems.count == 1, let node = session.selectedItems.first, !node.locked, BoardGrowth.canGrow(node) {
                Section {
                    Button("Zweig hinzufügen", systemImage: "arrow.right.circle") { grow(node, .side) }
                    Button("Unterpunkt hinzufügen", systemImage: "arrow.down.circle") { grow(node, .below) }
                }
            }
            Section {
                Button("Stil kopieren", systemImage: "paintbrush.pointed") { session.copyStyle() }.disabled(session.selection.count != 1)
                Button("Stil einfügen", systemImage: "paintbrush") { session.pasteStyle() }.disabled(BoardStyleTool.copied == nil)
                Button("Als Standard sichern", systemImage: "square.and.arrow.down") { saveDefault() }.disabled(session.selection.count != 1)
            }
            let shapes = session.selectedItems.filter { if case .shape = $0.content { true } else { false } }
            if shapes.count >= 2 {
                Section {
                    ForEach(ShapeCombine.Op.allCases, id: \.self) { op in
                        Button(op.label, systemImage: op.symbol) { combine(op, shapes) }
                    }
                }
            }
            if session.selectedItems.count == 1, let item = session.selectedItems.first, ShapeCombine.canSplit(item) {
                Section { Button("Aufteilen", systemImage: "square.split.2x1") { split(item) } }
            }
        }
    }

    /// Ein Schritt Rückgängig. Der Knoten bleibt gewählt, so setzt ein zweiter Druck den nächsten Zweig darunter.
    private func grow(_ node: BoardItem, _ way: BoardGrowth.Way) {
        session.change { $0.items += BoardGrowth.grow(node.id, way, in: $0) }
    }


    private func saveDefault() {
        guard let item = session.selectedItems.first else { return }
        let key = BoardStyleTool.key(for: item.content)
        guard !key.isEmpty else { return }
        let style = BoardStyleTool.style(of: item)
        session.change { $0.settings.styleDefaults[key] = style }
    }

    private func combine(_ op: ShapeCombine.Op, _ shapes: [BoardItem]) {
        guard let new = ShapeCombine.combined(shapes, op) else { return }
        let ids = Set(shapes.map(\.id))
        session.change { board in
            board.items.removeAll { ids.contains($0.id) }
            board.items.append(new)
        }
        session.select([new.id])
    }

    private func split(_ item: BoardItem) {
        let parts = ShapeCombine.split(item)
        guard parts.count > 1 else { return }
        session.change { board in
            board.items.removeAll { $0.id == item.id }
            board.items.append(contentsOf: parts)
        }
        session.select(Set(parts.map(\.id)))
    }
}

/// Stil kopieren, einfügen, als Standard sichern. Der Stil steckt teils im `BoardStyle`, teils in der Payload (Schrift, Papierfarbe), hier an einer Stelle vereint.
@MainActor
enum BoardStyleTool {
    static var copied: BoardStyle?

    static func key(for content: BoardContent) -> String {
        switch content { case .shape: "shape"; case .symbol: "symbol"; case .text: "text"; case .sticky: "sticky"; case .table: "table"; default: "" }
    }

    @MainActor static func defaultStyle(for key: String, in session: BoardSession) -> BoardStyle? {
        session.board.settings.styleDefaults[key]
    }

    /// Der sichtbare Stil eines Objekts, über alle Arten gesammelt.
    static func style(of item: BoardItem) -> BoardStyle {
        switch item.content {
        // Arten mit Text tragen ihre Schrift immer mit, auch die Standardschrift: nil hieße sonst „keine Schrift“ (Linie, Bild).
        case .shape(let p): var style = item.style; style.text = p.textStyle ?? BoardTextStyle(); return style
        case .text(let p): return BoardStyle(fill: nil, stroke: nil, text: p.style ?? BoardTextStyle())
        case .sticky(let p): return BoardStyle(fill: p.color, stroke: nil, text: p.style ?? BoardTextStyle())
        // Farbton als Füllung und das Raster als dünner Rahmen, damit eine Form, die den Stil bekommt, aussieht wie die Tabelle.
        case .table(let p): let table = p.style ?? TableStyle(); return BoardStyle(fill: table.tint, stroke: .ink, lineWidth: 1, text: p.textStyle, table: table)
        default: return item.style
        }
    }

    /// Den Stil auf ein Objekt legen. shortcut: zwischen verschiedenen Arten greift nur, was passt (etwa die Schrift), eine Füllung aus Text kann eine Form entleeren.
    static func apply(_ style: BoardStyle, to item: inout BoardItem) {
        switch item.content {
        case .shape(var p):
            p.textStyle = style.text
            item.content = .shape(p)
            item.style = BoardStyle(fill: style.fill, stroke: style.stroke, lineWidth: style.lineWidth)
        case .symbol:
            if let fill = style.fill { item.style.fill = fill }
        case .text(var p):
            p.style = style.text
            item.content = .text(p)
        case .sticky(var p):
            p.style = style.text
            p.color = style.fill
            item.content = .sticky(p)
        case .table(var p):
            // Von einer anderen Art kommen die Füllung als Farbton und eine Schrift, wenn der Stil sie hat; Kopfzeile und Streifen bleiben.
            // Der Stil einer Linie oder eines Bildes hat keins von beiden und lässt die Tabelle, wie sie ist.
            var table = style.table ?? p.style ?? TableStyle()
            if style.table == nil, let fill = style.fill { table.tint = fill }
            p.style = table
            if style.table != nil || style.text != nil { p.textStyle = style.text }
            item.content = .table(p)
        default:
            item.style = style
        }
    }
}

// MARK: Farbauswahl (geteilt mit TextItem)

/// Die Palette der Füll-, Rahmen- und Textfarben. Deutsche Namen für VoiceOver.
enum BoardPalette {
    static let swatches: [(color: BoardColor, name: String)] = [
        (.ink, "Tinte"),
        (BoardColor(red: 1, green: 1, blue: 1), "Weiß"),
        (BoardColor(red: 0.85, green: 0.12, blue: 0.12), "Rot"),
        (BoardColor(red: 0.96, green: 0.56, blue: 0.07), "Orange"),
        (BoardColor(red: 0.98, green: 0.78, blue: 0.23), "Gelb"),
        (BoardColor(red: 0.29, green: 0.64, blue: 0.3), "Grün"),
        (.paleBlue, "Hellblau"),
        (BoardColor(red: 0, green: 0, blue: 0.6), "Blau"),
        (BoardColor(red: 0.5, green: 0.3, blue: 0.7), "Violett"),
        (BoardColor(red: 0.55, green: 0.55, blue: 0.6), "Grau"),
    ]
}

struct BoardColorRow: View {
    let title: String
    @Binding var color: BoardColor
    /// Die Notiz bringt ihre eigenen Farben mit, siehe `StickyPalette`.
    var swatches = BoardPalette.swatches

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnoteText).foregroundStyle(Palette.textPrimary)
            SwatchRow(selected: color, allowsNone: false, swatches: swatches) { if let new = $0 { color = new } }
        }
    }
}

struct BoardOptionalColorRow: View {
    let title: String
    @Binding var color: BoardColor?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.footnoteText).foregroundStyle(Palette.textPrimary)
            SwatchRow(selected: color, allowsNone: true) { color = $0 }
        }
    }
}

private struct SwatchRow: View {
    let selected: BoardColor?
    let allowsNone: Bool
    var swatches = BoardPalette.swatches
    let onPick: (BoardColor?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if allowsNone { swatch(nil, name: "Keine") }
                ForEach(swatches, id: \.name) { swatch($0.color, name: $0.name) }
            }
            .padding(.vertical, 2)
        }
    }

    private func swatch(_ color: BoardColor?, name: String) -> some View {
        let isSelected = color == selected
        return Button { onPick(color) } label: {
            ZStack {
                Circle().fill(color?.color ?? Color.white)
                if color == nil { Image(systemName: "slash.circle").foregroundStyle(Palette.textMuted) }
            }
            .frame(width: 28, height: 28)
            .overlay(Circle().stroke(isSelected ? Palette.textPrimary : Palette.border, lineWidth: isSelected ? 3 : 1))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
