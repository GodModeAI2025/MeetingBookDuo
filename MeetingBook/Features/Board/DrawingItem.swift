import PencilKit
import SwiftUI

// Paket K, Trennen und Zusammenführen im Kontextmenü (`BoardContextMenu.drawingEntries`), erkannte Handschrift von Paket S als optionales Feld.

/// Ein Strichsatz als Objekt. Im Zeichnen zeigt ihn der Canvas, sonst das Papier als Bild.
struct DrawingPayload: BoardPayload {
    /// `PKDrawing.dataRepresentation()`.
    var data: Data
    /// `PKDrawing.bounds` beim Entstehen: der Ausschnitt, der die Objektgröße füllt, in den Koordinaten der Striche.
    var base: CGRect
    /// Neu mit jeder Änderung, der Schlüssel für die gerasterten Bilder. Die Daten zu hashen wäre teurer und `Data` hasht nur den Anfang.
    var revision = UUID()
    /// Erkannte Handschrift (Paket S). Optional: alte Tafeln kennen das Feld nicht; `init(_:)` lässt es bei nil, jede
    /// Strichänderung macht es wieder nil, damit die Erkennung nicht veraltet. Geht über `summary` ans Modell und in die Suche.
    var recognizedText: String?

    var name: String { "Zeichnung" }
    var keepsAspect: Bool { true }
    func summary(in board: Board) -> String? {
        guard let recognizedText, !recognizedText.isEmpty else { return name }
        return "\(name): \(recognizedText)"
    }

    init(_ drawing: PKDrawing) {
        data = drawing.dataRepresentation()
        base = drawing.bounds
    }

    var drawing: PKDrawing { (try? PKDrawing(data: data)) ?? PKDrawing() }

    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginDrawing(editing: item.id) }
}

extension DrawingPayload {
    /// Alle Striche in einer Farbe, die Art der Tinte bleibt. Erkannter Text bleibt, die Form der Striche ändert sich nicht.
    static func recolor(_ item: inout BoardItem, _ color: BoardColor) {
        restroke(&item) { stroke in
            var stroke = stroke
            stroke.ink = PKInk(stroke.ink.inkType, color: UIColor(color.color))
            return stroke
        }
    }

    /// Jeder Strich um `factor` breiter oder schmaler. `base` bleibt, sonst spränge das Objekt; sehr dicke Striche am Rand schneidet es ab.
    static func scaleWidth(_ item: inout BoardItem, by factor: CGFloat) {
        restroke(&item) { stroke in
            var stroke = stroke
            let points = stroke.path.map { point in
                PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                              size: CGSize(width: point.size.width * factor, height: point.size.height * factor),
                              opacity: point.opacity, force: point.force, azimuth: point.azimuth, altitude: point.altitude)
            }
            stroke.path = PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate)
            return stroke
        }
    }

    private static func restroke(_ item: inout BoardItem, _ change: (PKStroke) -> PKStroke) {
        guard case .drawing(var payload) = item.content else { return }
        var drawing = payload.drawing
        drawing.strokes = drawing.strokes.map(change)
        payload.data = drawing.dataRepresentation()
        payload.revision = UUID()
        item.content = .drawing(payload)
    }

    /// Zusammenführen: alle Striche in ein Objekt, so wie sie gerade liegen, unten zuerst. Es nimmt Id und Gruppe der obersten Zeichnung,
    /// so bleiben Linien an ihr hängen. Erkannter Text fällt weg, die Erkennung läuft neu. nil bei weniger als zwei Zeichnungen.
    static func merged(_ items: [BoardItem]) -> BoardItem? {
        let drawings = items.filter { if case .drawing = $0.content { true } else { false } }
        guard drawings.count > 1, let top = drawings.last else { return nil }
        var ink = PKDrawing()
        for item in drawings { if let strokes = item.inkOnCanvas { ink.append(strokes) } }
        var merged = BoardItem(id: top.id, ink: ink)
        merged.groupID = top.groupID
        return merged
    }

    /// Trennen: je Gruppe aus `groups` ein neues Objekt, dort, wo seine Striche liegen, in der Gruppe des Ganzen. Leer, wenn alles zusammenhängt.
    static func parts(of item: BoardItem) -> [BoardItem] {
        guard let ink = item.inkOnCanvas else { return [] }
        let groups = groups(ink.strokes)
        guard groups.count > 1 else { return [] }
        return groups.map { strokes in
            var part = BoardItem(id: UUID(), ink: PKDrawing(strokes: strokes))
            part.groupID = item.groupID
            return part
        }
    }

    /// Die Striche, die man als ein Teil sieht: Rahmen, die sich berühren oder bis auf 8 Punkte nahekommen, gehören zusammen, auch über
    /// andere Striche hinweg. So bleiben Buchstaben eines Worts beisammen. Die Teile in der Reihenfolge ihres ersten Strichs.
    /// shortcut: nach dem Rahmen jedes Strichs, nicht nach seinem Verlauf, ein Kreis um ein Wort bleibt also mit dem Wort zusammen.
    /// Aufrüsten auf den Abstand der Strichpfade, wenn Trennen das auseinandernehmen soll.
    static func groups(_ strokes: [PKStroke]) -> [[PKStroke]] {
        let bounds = strokes.map { $0.renderBounds.insetBy(dx: -4, dy: -4) }
        var root = Array(strokes.indices)
        func find(_ index: Int) -> Int {
            var index = index
            while root[index] != index { index = root[index] }
            return index
        }
        for a in strokes.indices {
            for b in strokes.indices where b > a && bounds[a].intersects(bounds[b]) {
                let (ra, rb) = (find(a), find(b))
                root[rb] = ra
            }
        }
        return Dictionary(grouping: strokes.indices, by: find).values.sorted { $0[0] < $1[0] }.map { $0.map { strokes[$0] } }
    }
}

extension BoardSession {
    /// Die gewählten Zeichnungen als eine, am Platz der obersten. Ein Schritt Rückgängig. Gewählt bleibt, was nicht in ihr aufgeht.
    func mergeDrawings() {
        let drawings = selectedItems.filter { if case .drawing = $0.content { true } else { false } }
        guard let merged = DrawingPayload.merged(drawings) else { return }
        let absorbed = Set(drawings.map(\.id)).subtracting([merged.id])
        change { board in
            board.items.removeAll { absorbed.contains($0.id) }
            board.update(merged.id) { $0 = merged }
        }
    }

    /// Jede gewählte Zeichnung aus getrennten Teilen wird zu diesen Teilen, an ihrem Platz in der Reihenfolge der Ebenen. Ein Schritt Rückgängig,
    /// danach sind die Teile gewählt.
    func splitDrawings() {
        var parts: [UUID: [BoardItem]] = [:]
        for item in selectedItems {
            let split = DrawingPayload.parts(of: item)
            if !split.isEmpty { parts[item.id] = split }
        }
        guard !parts.isEmpty else { return }
        change { board in board.items = board.items.flatMap { parts[$0.id] ?? [$0] } }
        select(selection.union(parts.values.flatMap { $0.map(\.id) }))
    }
}

extension BoardItem {
    /// Ein Objekt aus den Strichen des Canvas: Dort, wo sie liegen, ungedreht.
    init(id: UUID, ink: PKDrawing) {
        let payload = DrawingPayload(ink)
        self.init(id: id, center: BoardGeometry.board(surface: CGPoint(x: payload.base.midX, y: payload.base.midY)), size: payload.base.size, style: BoardStyle(fill: nil, stroke: nil), content: .drawing(payload))
    }

    /// Die Striche so, wie das Objekt sie jetzt zeigt, in den Koordinaten des Canvas. Verschieben, Skalieren und Drehen stecken bis dahin nur im Rahmen.
    var inkOnCanvas: PKDrawing? {
        guard case .drawing(let payload) = content else { return nil }
        let middle = BoardGeometry.surface(center)
        let transform = CGAffineTransform(translationX: -payload.base.midX, y: -payload.base.midY)
            .concatenating(CGAffineTransform(scaleX: size.width / max(payload.base.width, 1), y: size.height / max(payload.base.height, 1)))
            .concatenating(CGAffineTransform(rotationAngle: rotation))
            .concatenating(CGAffineTransform(translationX: middle.x, y: middle.y))
        return payload.drawing.transformed(using: transform)
    }
}

/// Die gerasterten Striche je Stand und Stufe. Nur der Hauptthread fragt, Rastern kostet und passiert also so selten wie möglich.
@MainActor
enum InkImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 128 * 1024 * 1024
        return cache
    }()
    private static let maxEdge: CGFloat = 4096

    static func image(_ payload: DrawingPayload, scale: CGFloat, dark: Bool = false) -> UIImage? {
        let scale = min(scale, maxEdge / max(payload.base.width, payload.base.height, 1))
        guard scale > 0 else { return nil }
        let key = "\(payload.revision)-\(scale)-\(dark)" as NSString
        if let image = cache.object(forKey: key) { return image }
        var image: UIImage?
        // Das Papier ist hell. Im Dunkelmodus käme schwarze Tinte sonst weiß. Auf der dunklen Fläche ist genau das gewollt.
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent { image = payload.drawing.image(from: payload.base, scale: scale) }
        if let image { cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
        return image
    }
}

struct DrawingItemView: View {
    let payload: DrawingPayload
    let size: CGSize
    @Environment(\.displayScale) private var displayScale
    @Environment(\.boardRaster) private var raster
    @Environment(\.boardDark) private var dark

    var body: some View {
        // In Zweierpotenzen, damit Ziehen an einem Griff nicht jedes Bild neu rastert.
        let stretch = pow(2, ceil(log2(max(max(size.width / max(payload.base.width, 1), size.height / max(payload.base.height, 1)), 0.25))))
        if let image = InkImages.image(payload, scale: displayScale * raster * stretch, dark: dark) {
            Image(uiImage: image).resizable()
        }
    }
}

struct DrawingInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        Button("Striche bearbeiten", systemImage: "pencil.tip") {
            session.dismissSheet()
            session.beginDrawing(editing: item.id)
        }
    }
}

struct DrawingToolbarEntry: View {
    let session: BoardSession

    var body: some View {
        Button("Zeichnen", systemImage: "pencil.tip") { session.beginDrawing() }
    }
}
