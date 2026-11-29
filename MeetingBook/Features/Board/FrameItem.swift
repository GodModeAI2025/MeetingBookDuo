import SwiftUI

// Rahmen: ein benannter Bereich, der Hineingelegtes mitnimmt. Wer zu einem Rahmen gehört, ergibt sich aus der Lage (ganz darin), nicht aus
// einer Liste: Hineinziehen und Herausziehen brauchen so keine eigene Geste, alte Tafeln und Rückgängig bleiben, wie sie sind.
// Rahmen sind zugleich Haltepunkte der Präsentation und Seiten des PDF-Exports (`Board.stops`).

struct FramePayload: BoardPayload {
    var title: String
    /// „Spalte“, „Bahn“ oder „Folie“ bei Rahmen aus Bausteinen; für VoiceOver und den Text ans Modell. nil heißt „Rahmen“.
    var label: String?

    var name: String { label ?? "Rahmen" }

    func summary(in board: Board) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? name : "\(name) „\(trimmed)“"
    }

    /// Umbenennen und Springen liegen im Blatt „Szenen und Rahmen“.
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) {
        session.present("szenen") { BoardScenesSheet(session: session) }
    }
}

struct FrameItemView: View {
    let payload: FramePayload
    let style: BoardStyle
    let size: CGSize
    @Environment(\.boardDark) private var dark

    var body: some View {
        let open = dark && style.fill == nil
        ZStack(alignment: .topLeading) {
            Rectangle().fill(style.fill?.color ?? .clear)
            Rectangle().strokeBorder(style.stroke?.onPaper(dark: open) ?? .clear, lineWidth: style.lineWidth)
            Text(payload.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(BoardColor.ink.onPaper(dark: open))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(width: size.width, height: FrameGeometry.bar, alignment: .leading)
        }
    }
}

enum FrameGeometry {
    /// Die Höhe der Titelleiste im Bild.
    static let bar: CGFloat = 40

    /// Ein Rahmen lässt sich nur an der Titelleiste greifen, sonst schwenkte man die Fläche nie, wo einer liegt, und Tippen darin wählte nie das Objekt darunter.
    /// Die Leiste ist auf dem Schirm mindestens 44 pt hoch. Andere Objekte bleiben, wie sie sind.
    static func grabbable(_ item: BoardItem, zoom: CGFloat) -> BoardItem {
        guard case .frame = item.content else { return item }
        var strip = item
        strip.size.height = min(item.size.height, max(bar, 44 / max(zoom, 0.01)))
        let shift = BoardGeometry.turned(CGPoint(x: 0, y: (strip.size.height - item.size.height) / 2), by: item.rotation)
        strip.center = CGPoint(x: item.center.x + shift.x, y: item.center.y + shift.y)
        return strip
    }
}

extension BoardContent {
    var isFrame: Bool { if case .frame = self { true } else { false } }

    /// Der Titel eines Rahmens, ohne Titel sein Name.
    var frameTitle: String {
        guard case .frame(let payload) = self else { return "" }
        let trimmed = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? payload.name : trimmed
    }
}

extension Board {
    /// Die Rahmen in Leserichtung: von oben nach unten, bei gleicher Höhe (40 pt Spiel) von links nach rechts.
    var frames: [BoardItem] {
        items.filter { $0.content.isFrame }.sorted { a, b in
            abs(a.box.corners.map(\.y).min()! - b.box.corners.map(\.y).min()!) < 40
                ? BoardGeometry.bounds(a.box).minX < BoardGeometry.bounds(b.box).minX
                : BoardGeometry.bounds(a.box).minY < BoardGeometry.bounds(b.box).minY
        }
    }

    /// Szenen, dann Rahmen: die Stationen der Präsentation. Die Szenen-Ids sind die der Szenen, die der Rahmen die der Objekte.
    var stops: [BoardScene] {
        scenes + frames.map { BoardScene(id: $0.id, name: $0.content.frameTitle, area: BoardGeometry.bounds($0.box)) }
    }

    /// Die Auswahl samt allem, was ganz in einem gewählten Rahmen liegt, in verschachtelten Rahmen auch deren Inhalt. Ein gesperrter Rahmen
    /// nimmt nichts mit, er ist Fläche. Zwei Rahmen gleicher Größe halten einander nicht.
    func withFrameMembers(_ ids: Set<UUID>) -> Set<UUID> {
        var result = ids
        var pending = items.filter { ids.contains($0.id) && $0.content.isFrame && !$0.locked }
        while let frame = pending.popLast() {
            let area = BoardGeometry.bounds(frame.box)
            let room = area.insetBy(dx: -1, dy: -1)
            for item in items where !result.contains(item.id) {
                let bounds = BoardGeometry.bounds(item.box)
                guard room.contains(bounds), !item.content.isFrame || bounds.width * bounds.height < area.width * area.height else { continue }
                result.insert(item.id)
                if item.content.isFrame, !item.locked { pending.append(item) }
            }
        }
        return result
    }
}

/// Format eines Rahmens: Füllung und Rand. Den Titel ändert man im Blatt „Szenen und Rahmen“ (Doppeltipp), dort wird er erst beim Abschluss ein Schritt Rückgängig.
struct FrameInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        BoardOptionalColorRow(title: "Füllung", color: color(\.fill))
        BoardOptionalColorRow(title: "Rand", color: color(\.stroke))
    }

    private func color(_ keyPath: WritableKeyPath<BoardStyle, BoardColor?>) -> Binding<BoardColor?> {
        Binding(get: { item.style[keyPath: keyPath] }, set: { new in session.edit(item.id) { $0.style[keyPath: keyPath] = new } })
    }
}
