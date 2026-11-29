import SwiftUI

// Kommentare, Tags und Verweise an Objekten, Notiz-Stapel aus eingefügtem Text, Ordnen nach Farbe oder Tag, Minikarte.
// Alles liegt lokal in der Tafel (`BoardItem.comments`, `.tags`, `.link`), nichts davon verlässt das Gerät, außer als Text ans Modell.

struct BoardComment: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var text: String
    var date: Date
}

/// Wohin ein Objekt verweist: auf ein anderes Objekt (auch einen Rahmen) oder auf eine gesicherte Szene.
enum BoardLink: Codable, Hashable, Sendable {
    case item(UUID)
    case scene(UUID)
}

// MARK: - Tags

enum BoardTags {
    /// Tags sind frei. Die Farbe folgt dem Namen, damit derselbe Tag überall gleich aussieht.
    /// shortcut: Die Farbe lässt sich nicht wählen, nur aus acht Tönen ableiten; aufrüsten, wenn jemand sie anpassen will.
    static let palette: [BoardColor] = StickyPalette.colors.dropFirst().prefix(8).map(\.color)

    static func normalized(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#")))
        return name.isEmpty ? nil : String(name.prefix(30))
    }

    static func same(_ a: String, _ b: String) -> Bool { key(a) == key(b) }

    private static func key(_ tag: String) -> String { tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Stabil über Starts hinweg, anders als `hashValue`.
    static func color(of tag: String) -> BoardColor {
        let sum = key(tag).unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palette[Int(sum % UInt32(palette.count))]
    }

    /// Alle Tags der Tafel mit der Zahl ihrer Objekte, nach Name.
    static func all(in board: Board) -> [(tag: String, count: Int)] {
        var counts: [String: (tag: String, count: Int)] = [:]
        for tag in board.items.flatMap({ $0.tags ?? [] }) { counts[key(tag), default: (tag, 0)].count += 1 }
        return counts.values.sorted { $0.tag.localizedCaseInsensitiveCompare($1.tag) == .orderedAscending }
    }

    static func has(_ item: BoardItem, _ tag: String) -> Bool { item.tags?.contains { same($0, tag) } == true }
}

// MARK: - Notiz-Stapel

enum BoardStickyStack {
    static let side: CGFloat = 180
    static let gap: CGFloat = 20

    /// Die Zeilen eines eingefügten Textes, wenn daraus Notizen werden sollen: mindestens zwei, nicht viele, jede kurz.
    /// shortcut: Feste Grenzen (40 Zeilen zu je 100 Zeichen). Ein längerer Text bleibt ein Textfeld; aufrüsten, wenn jemand ganze Listen einfügt.
    static func lines(_ text: String) -> [String]? {
        let lines = text.split(whereSeparator: \.isNewline).map { line -> String in
            var line = line.trimmingCharacters(in: .whitespaces)
            for marker in ["- ", "• ", "* "] where line.hasPrefix(marker) { line = String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces) }
            return line
        }.filter { !$0.isEmpty }
        guard (2...40).contains(lines.count), lines.allSatisfy({ $0.count <= 100 }) else { return nil }
        return lines
    }

    /// Je Zeile eine Notiz, im Raster um (0,0), Zeile für Zeile von links nach rechts.
    static func items(_ lines: [String], style: BoardTextStyle?, color: BoardColor?) -> [BoardItem] {
        let columns = Int(ceil(Double(lines.count).squareRoot())), rows = (lines.count + columns - 1) / columns
        let step = side + gap
        return lines.enumerated().map { index, line in
            let x = (CGFloat(index % columns) - CGFloat(columns - 1) / 2) * step, y = (CGFloat(index / columns) - CGFloat(rows - 1) / 2) * step
            return BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: side, height: side), style: BoardStyle(fill: nil, stroke: nil),
                             content: .sticky(StickyPayload(text: line, style: style, color: color)))
        }
    }
}

// MARK: - Ordnen

enum BoardCluster {
    enum Key { case color, tag }

    /// Was zusammen steht. Linien, Striche, Mindmaps und Tabellen bleiben, wo sie sind, ebenso Gesperrtes und Gruppen.
    private static func eligible(_ item: BoardItem) -> Bool {
        guard !item.locked, item.groupID == nil else { return false }
        switch item.content {
        case .line, .drawing, .mindMap, .table: return false
        default: return true
        }
    }

    /// Reihenfolge und Name der Spalte. nil: Das Objekt hat keine Farbe (beim Tag: keinen Tag) und bleibt liegen.
    static func group(of item: BoardItem, by key: Key) -> (order: Int, label: String)? {
        switch key {
        case .tag:
            guard let tag = item.tags?.first else { return nil }
            return (0, tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil))
        case .color:
            let color: BoardColor?
            switch item.content {
            case .sticky(let payload): color = payload.color ?? StickyItemView.classicYellow
            case .shape, .symbol: color = item.style.fill
            default: color = nil
            }
            guard let color else { return nil }
            if let index = StickyPalette.colors.firstIndex(where: { $0.color == color }) { return (index, StickyPalette.colors[index].name) }
            return (99, "\(Int(color.red * 255)).\(Int(color.green * 255)).\(Int(color.blue * 255))")
        }
    }

    /// Neue Mitten: eine Spalte je Farbe oder Tag, von links nach rechts, ab der linken oberen Ecke dessen, was geordnet wird.
    /// Innerhalb der Spalte bleibt die Reihenfolge von oben nach unten.
    static func arranged(_ board: Board, ids: Set<UUID>, by key: Key) -> [UUID: CGPoint] {
        let picked = board.items.filter { ids.contains($0.id) && eligible($0) }.compactMap { item in group(of: item, by: key).map { (item, $0) } }
        guard let area = BoardGeometry.bounds(picked.map { $0.0.box }) else { return [:] }
        let columns = Dictionary(grouping: picked) { "\($0.1.order)|\($0.1.label)" }.values
            .sorted { ($0[0].1.order, $0[0].1.label) < ($1[0].1.order, $1[0].1.label) }
        let gap: CGFloat = 16
        // shortcut: Spalten stapeln unbegrenzt senkrecht, bei sehr vielen Objekten je Tag klemmt clampedToSurface; dann Spalten umbrechen.
        var result: [UUID: CGPoint] = [:], x = area.minX
        for column in columns {
            let items = column.map(\.0).sorted { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }
            let width = items.map { BoardGeometry.bounds($0.box).width }.max() ?? 0
            var y = area.minY
            for item in items {
                let size = BoardGeometry.bounds(item.box).size
                result[item.id] = CGPoint(x: x + width / 2, y: y + size.height / 2)
                y += size.height + gap
            }
            x += width + 2 * gap
        }
        return result
    }
}

// MARK: - Minikarte

/// Die Abbildung der Tafel auf die Minikarte: ganzer Inhalt samt Ansicht, eingepasst in `fit`.
struct BoardMinimapMap {
    let world: CGRect
    let scale: CGFloat

    init(content: CGRect?, viewport: CGRect, fit: CGSize) {
        world = (content.map { $0.union(viewport) } ?? viewport).insetBy(dx: -40, dy: -40)
        scale = min(fit.width / max(world.width, 1), fit.height / max(world.height, 1))
    }

    var size: CGSize { CGSize(width: world.width * scale, height: world.height * scale) }
    func point(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - world.minX) * scale, y: (p.y - world.minY) * scale) }
    func world(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / scale + world.minX, y: p.y / scale + world.minY) }
    func rect(_ r: CGRect) -> CGRect { CGRect(origin: point(r.origin), size: CGSize(width: r.width * scale, height: r.height * scale)) }
}

// MARK: - An der Sitzung

extension BoardSession {
    func addComment(_ text: String, to id: UUID, date: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        edit(id) { $0.comments = ($0.comments ?? []) + [BoardComment(text: text, date: date)] }
    }

    func removeComment(_ commentID: UUID, from id: UUID) {
        edit(id) { item in
            item.comments?.removeAll { $0.id == commentID }
            if item.comments?.isEmpty == true { item.comments = nil }
        }
    }

    func addTag(_ raw: String, to id: UUID) {
        guard let tag = BoardTags.normalized(raw), let item = board.item(id), !BoardTags.has(item, tag) else { return }
        edit(id) { $0.tags = ($0.tags ?? []) + [tag] }
    }

    func removeTag(_ tag: String, from id: UUID) {
        edit(id) { item in
            item.tags?.removeAll { BoardTags.same($0, tag) }
            if item.tags?.isEmpty == true { item.tags = nil }
        }
    }

    func setLink(_ link: BoardLink?, on id: UUID) { edit(id) { $0.link = link } }

    /// Springt zum Ziel des Verweises. false, wenn es das Ziel nicht mehr gibt.
    @discardableResult
    func followLink(of id: UUID) -> Bool {
        switch board.item(id)?.link {
        case .item(let target)?:
            guard let item = board.item(target) else { return false }
            jump(to: item)
        case .scene(let target)?:
            guard let scene = board.scenes.first(where: { $0.id == target }) else { return false }
            jump(to: scene)
        case nil: return false
        }
        return true
    }

    /// Ein Schritt Rückgängig. Gewählt wird die Auswahl, ohne mindestens zwei Gewählte alles.
    func cluster(by key: BoardCluster.Key) {
        let ids = selection.count > 1 ? selection : Set(board.items.map(\.id))
        let moves = BoardCluster.arranged(board, ids: ids, by: key)
        guard !moves.isEmpty else { return }
        change { board in
            for (id, center) in moves { board.update(id) { $0.center = BoardGeometry.clampedToSurface(center) } }
        }
    }

    /// Verdunkelt, was beim Filtern nicht passt.
    func dims(_ item: BoardItem) -> Bool { tagFilter.map { !BoardTags.has(item, $0) } ?? false }

    /// Die Ansicht auf diesen Punkt, im gleichen Zoom.
    func pan(to point: CGPoint) {
        let area = viewport, target = BoardGeometry.clampedToSurface(point)
        controller?.reveal(CGRect(x: target.x - area.width / 2, y: target.y - area.height / 2, width: area.width, height: area.height))
    }
}

// MARK: - Text ans Modell

enum BoardNotesText {
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "d.M. HH:mm"
        return formatter
    }()

    static func short(_ date: Date) -> String { stamp.string(from: date) }

    /// Die Abschnitte „Kommentare“ und „Tags“ für den Text ans Modell, leer ohne beides.
    static func sections(_ board: Board) -> [String] {
        // Ein Kommentar zählt höchstens 200 Zeichen in einer Zeile, der Abschnitt höchstens 2000, damit die Objektzeilen Vorrang behalten.
        func flat(_ text: String) -> String {
            let one = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return one.count > 200 ? String(one.prefix(199)) + "…" : one
        }
        func name(_ item: BoardItem) -> String {
            let label = BoardSearch.label(of: item, in: board)
            return label.count > 40 ? String(label.prefix(39)) + "…" : label
        }
        let sorted = board.items.sorted { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }
        let comments = sorted.flatMap { item in (item.comments ?? []).map { "- \(name(item)): \(flat($0.text)) (\(short($0.date)))" } }
        let tags = sorted.compactMap { item in item.tags.map { "- \(name(item)): " + $0.map { "#\($0)" }.joined(separator: " ") } }
        return (comments.isEmpty ? [] : ["Kommentare:\n" + String(comments.joined(separator: "\n").prefix(2000))]) + (tags.isEmpty ? [] : ["Tags:\n" + tags.joined(separator: "\n")])
    }
}
