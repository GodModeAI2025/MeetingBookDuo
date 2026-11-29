import SwiftUI

/// Die Tafel als Wert. Rückgängig ist ein Stapel dieser Werte, Bilder liegen als Dateien nach Hash, ein Stand bleibt also klein.
/// Wer ein Feld ergänzt, macht es optional oder liest es mit `decodeIfPresent`: Die Tafeln auf der Platte kennen es noch nicht.
struct Board: Codable, Hashable, Sendable {
    /// In Z-Reihenfolge, das letzte liegt oben.
    var items: [BoardItem] = []
    var scenes: [BoardScene] = []
    var settings = BoardSettings()
}

/// Ein gesicherter Ausschnitt, Paket S.
struct BoardScene: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var area: CGRect
}

/// Raster, Hilfslinien und dunkle Fläche gehören Paket R, die gesicherten Standardstile Paket F.
struct BoardSettings: Codable, Hashable, Sendable {
    var showsGrid = false
    var snapsToGrid = false
    var showsGuides = true
    var darkSurface = false
    var styleDefaults: [String: BoardStyle] = [:]
}

struct BoardItem: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    /// Mitte in Tafelkoordinaten, (0,0) ist die Mitte der Fläche.
    var center: CGPoint
    var size: CGSize
    /// Im Bogenmaß, um die Mitte, im Uhrzeigersinn.
    var rotation: Double = 0
    var locked = false
    var groupID: UUID?
    var opacity: Double = 1
    var shadow: BoardShadow?
    var style = BoardStyle()
    var content: BoardContent
    /// Anmerkungen, alle optional: Tafeln auf der Platte kennen sie nicht (`BoardNotes.swift`).
    var tags: [String]?
    var comments: [BoardComment]?
    var link: BoardLink?

    var box: BoardGeometry.Box {
        get { BoardGeometry.Box(center: center, size: size, rotation: rotation) }
        set {
            center = newValue.center
            size = newValue.size
            rotation = newValue.rotation
        }
    }
}

/// Jeder Fall hat seine eigene Payload in der Datei seines Pakets: Ein Paket ändert nur seine Payload, nie diese Aufzählung.
enum BoardContent: Codable, Hashable, Sendable {
    case shape(ShapePayload)
    case symbol(SymbolPayload)
    case text(TextPayload)
    case sticky(StickyPayload)
    case line(LinePayload)
    case table(TablePayload)
    case image(ImagePayload)
    case drawing(DrawingPayload)
    case card(CardPayload)
    case mindMap(MindMapPayload)
    case frame(FramePayload)

    var payload: any BoardPayload {
        switch self {
        case .shape(let payload): payload
        case .symbol(let payload): payload
        case .text(let payload): payload
        case .sticky(let payload): payload
        case .line(let payload): payload
        case .table(let payload): payload
        case .image(let payload): payload
        case .drawing(let payload): payload
        case .card(let payload): payload
        case .mindMap(let payload): payload
        case .frame(let payload): payload
        }
    }

    /// Kopien tragen neue Ids, Verweise zwischen Objekten müssen folgen. Die Knoten einer Mindmap bekommen auch neue.
    func remapped(_ ids: [UUID: UUID]) -> BoardContent {
        switch self {
        case .line(let payload): .line(payload.remapped(ids))
        case .mindMap(let payload): .mindMap(MindMapPayload(root: payload.root.withNewIDs()))
        default: self
        }
    }
}

/// Was die Tafel von einer Payload wissen will. Alles außer `name` hat einen Standard.
protocol BoardPayload: Codable, Hashable, Sendable {
    /// Der Name für VoiceOver und für den Text ans Modell, etwa „Rechteck“.
    var name: String { get }
    /// Die Zeile im Text ans Modell. Eine mehrzeilige Antwort steht als eigener Block darunter, nil lässt das Objekt aus.
    func summary(in board: Board) -> String?
    /// „A → B“ für den Abschnitt Verbindungen.
    func connection(in board: Board) -> String?
    /// Griffe an den Ecken halten das Seitenverhältnis, die Griffe an den Kanten entfallen.
    var keepsAspect: Bool { get }
    /// Die Griffe an Rahmen und Drehung entfallen, etwa bei einer Linie, die nur ihre Enden hat.
    var hidesFrameHandles: Bool { get }
    /// Eigene Griffe, etwa für einen Eckenradius oder ein Linienende. Den Abstand zum Rand rechnen sie mit `zoom` in Fensterpunkten:
    /// Die Rahmengriffe liegen darüber und reichen 8 pt nach innen, ein Punkt dort wäre in keinem Zoom zu greifen.
    func handles(of item: BoardItem, zoom: CGFloat) -> [BoardPayloadHandle]
    /// Ab welcher kurzen Seite auf dem Schirm die eigenen Griffe erscheinen, damit neben ihnen und den Rahmengriffen genug vom Objekt zum Greifen bleibt.
    var handlesFromSide: CGFloat { get }
    /// Was ein Doppeltipp tut. Standard: nichts.
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession)
    /// Nach einem Tipp, der das Objekt gewählt hat, mit dem Punkt in Objektkoordinaten. Standard: nichts, die Mindmap wählt damit ihren Knoten.
    @MainActor func tapped(_ item: BoardItem, at local: CGPoint, session: BoardSession)
}

extension BoardPayload {
    func summary(in board: Board) -> String? { name }
    func connection(in board: Board) -> String? { nil }
    var keepsAspect: Bool { false }
    var hidesFrameHandles: Bool { false }
    func handles(of item: BoardItem, zoom: CGFloat) -> [BoardPayloadHandle] { [] }
    var handlesFromSide: CGFloat { 120 }
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { }
    @MainActor func tapped(_ item: BoardItem, at local: CGPoint, session: BoardSession) { }
}

/// Ein eigener Griff einer Payload. Größe, Darstellung und Geste gehören der Griffebene.
struct BoardPayloadHandle: Identifiable {
    let id: String
    let label: String
    /// Lage im Objekt, (0,0) ist seine Mitte, in Punkten und ungedreht.
    let local: CGPoint
    /// Beim Ziehen, mit dem Finger in denselben Koordinaten.
    let drag: (inout BoardItem, CGPoint) -> Void
}

struct BoardShadow: Codable, Hashable, Sendable {
    var radius: Double = 8
    var x: Double = 0
    var y: Double = 4
    var opacity: Double = 0.3
}

struct BoardColor: Codable, Hashable, Sendable {
    var red: Double
    var green: Double
    var blue: Double
    var opacity: Double = 1

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }

    static let ink = BoardColor(red: 0.12, green: 0.14, blue: 0.22)
    static let paleBlue = BoardColor(red: 0.84, green: 0.89, blue: 1)

    /// Was direkt auf dem Papier steht: Auf der dunklen Fläche wäre Tinte unsichtbar, dort zeichnet die Tafel sie hell.
    /// Nur die Anzeige. Gespeichert bleibt Tinte, und Bilder für Export und Modell haben weißes Papier.
    func onPaper(dark: Bool) -> Color { dark && self == .ink ? Color(white: 0.92) : color }
}

extension Array where Element == BoardItem {
    /// Was direkt auf dem Papier steht, in der Reihenfolge der Ebenen gelesen. Wer ganz auf einem tiefer liegenden Objekt mit
    /// eigener Fläche liegt (Rahmen oder Form mit Füllung, Notiz, Bild, Tabelle, Karte), steht auf dessen Grund und behält seine Tinte.
    var onPaper: Set<UUID> {
        var grounds = [CGRect](), result = Set<UUID>()
        for item in self {
            let bounds = BoardGeometry.bounds(item.box)
            if !grounds.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(bounds) }) { result.insert(item.id) }
            switch item.content {
            case .frame, .shape: if item.style.fill != nil { grounds.append(bounds) }
            case .sticky, .image, .table, .card: grounds.append(bounds)
            default: break
            }
        }
        return result
    }
}

/// Füllung und Rahmen. Was Schrift, Linien und Tabellen sonst noch können, liegt in den Typen der Pakete F, D und T.
struct BoardStyle: Codable, Hashable, Sendable {
    var fill: BoardColor? = .paleBlue
    var stroke: BoardColor? = .ink
    var lineWidth: Double = 2
    var text: BoardTextStyle?
    var line: BoardLineStyle?
    /// Nur im kopierten oder gesicherten Stil einer Tabelle, die Tabelle selbst trägt ihn in der Payload (`BoardStyleTool`).
    var table: TableStyle?
}

// MARK: Bearbeiten

extension Board {
    func item(_ id: UUID) -> BoardItem? { items.first { $0.id == id } }

    mutating func update(_ id: UUID, _ change: (inout BoardItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    /// Wer ein Mitglied wählt, wählt die ganze Gruppe.
    func withGroups(_ ids: Set<UUID>) -> Set<UUID> {
        let groups = Set(items.filter { ids.contains($0.id) }.compactMap(\.groupID))
        return Set(items.filter { item in ids.contains(item.id) || item.groupID.map(groups.contains) == true }.map(\.id))
    }

    /// Gesperrtes bleibt, wo es ist. Nichts verlässt die Fläche, sonst läge es außer Reichweite.
    /// Alle bewegten Objekte teilen ein Delta, am Rand der Fläche wird es für alle zusammen gekürzt, damit Mitglieder im Rahmen bleiben.
    /// `carryingMembers: false` bewegt nur die genannten, wenn der Aufrufer die Mitglieder selbst führt (Ausrichten).
    mutating func move(_ ids: Set<UUID>, by delta: CGSize, carryingMembers: Bool = true) {
        let ids = carryingMembers ? withFrameMembers(ids) : ids
        let moving = items.indices.filter { ids.contains(items[$0].id) && !items[$0].locked }
        guard !moving.isEmpty else { return }
        let half = BoardGeometry.side / 2
        let xs = moving.map { items[$0].center.x }, ys = moving.map { items[$0].center.y }
        let dx = min(max(delta.width, -half - xs.min()!), half - xs.max()!)
        let dy = min(max(delta.height, -half - ys.min()!), half - ys.max()!)
        for index in moving { items[index].center = CGPoint(x: items[index].center.x + dx, y: items[index].center.y + dy) }
    }

    mutating func remove(_ ids: Set<UUID>) {
        let ids = withFrameMembers(ids)
        items.removeAll { ids.contains($0.id) && !$0.locked }
    }

    mutating func toFront(_ ids: Set<UUID>) {
        items = items.filter { !ids.contains($0.id) } + items.filter { ids.contains($0.id) }
    }

    mutating func toBack(_ ids: Set<UUID>) {
        items = items.filter { ids.contains($0.id) } + items.filter { !ids.contains($0.id) }
    }

    mutating func group(_ ids: Set<UUID>) {
        guard ids.count > 1 else { return }
        let group = UUID()
        for index in items.indices where ids.contains(items[index].id) { items[index].groupID = group }
    }

    mutating func ungroup(_ ids: Set<UUID>) {
        for index in items.indices where ids.contains(items[index].id) { items[index].groupID = nil }
    }

    mutating func setLocked(_ ids: Set<UUID>, _ locked: Bool) {
        for index in items.indices where ids.contains(items[index].id) { items[index].locked = locked }
    }

    /// Neue Ids, je Quellgruppe eine neue Gruppe, in der Z-Reihenfolge. Eine Kopie ist nie gesperrt: Man legt sie ja erst noch hin.
    func copies(of ids: Set<UUID>, offset: CGSize) -> [BoardItem] {
        let ids = withFrameMembers(ids)
        var map: [UUID: UUID] = [:], groups: [UUID: UUID] = [:]
        let picked = items.filter { ids.contains($0.id) }
        for item in picked {
            map[item.id] = UUID()
            if let group = item.groupID, groups[group] == nil { groups[group] = UUID() }
        }
        return picked.map { item in
            var copy = item
            copy.id = map[item.id] ?? UUID()
            copy.groupID = item.groupID.flatMap { groups[$0] }
            copy.locked = false
            copy.center = BoardGeometry.clampedToSurface(CGPoint(x: item.center.x + offset.width, y: item.center.y + offset.height))
            copy.content = item.content.remapped(map)
            if case .item(let target)? = item.link, let moved = map[target] { copy.link = .item(moved) }
            return copy
        }
    }
}

/// Rückgängig und Wiederholen als Stapel von Tafelständen.
struct BoardHistory: Hashable, Sendable {
    static let limit = 100
    private(set) var past: [Board] = []
    private(set) var future: [Board] = []
    /// Wie oft `record` lief, auch wenn die Grenze Alte verwirft: So erkennt man, ob seit einem Schritt etwas dazukam.
    private(set) var recorded = 0

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Der Stand vor einer Änderung. Eine neue Änderung beendet das Wiederholen.
    mutating func record(_ before: Board) {
        past.append(before)
        recorded += 1
        if past.count > Self.limit { past.removeFirst() }
        future.removeAll()
    }

    /// Der letzte Schritt geht im vorigen auf: `record` ist gerade gelaufen, der Stand davor bleibt der des älteren Schritts.
    mutating func mergeLast() { if past.count > 1 { past.removeLast() } }

    mutating func undo(from current: Board) -> Board? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    mutating func redo(from current: Board) -> Board? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }
}
