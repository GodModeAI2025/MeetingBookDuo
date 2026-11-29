import SwiftUI

// MeetingBook has no chat attachment, no board marker and no model instruction. The text summary stays for the Private Cloud Compute step.

@MainActor
enum BoardOutput {
    /// Der Rand um den Inhalt im Bild.
    static let margin: CGFloat = 40

    /// So viele Rahmen gehen als eigene Bilder ans Modell, die Bausteine legen schnell viele an.
    nonisolated static let maxFramePictures = 4

    /// Der Inhaltsbereich mit Rand auf weißem Grund, nie die ganze Fläche. nil auf leerer Tafel.
    static func jpeg(_ board: Board, displayScale: CGFloat, files: BoardFiles? = nil) -> Data? {
        guard let area = BoardGeometry.contentArea(board.items.map(\.box), margin: margin) else { return nil }
        return jpeg(board, area: area, displayScale: displayScale, files: files)
    }

    /// Das kleine Bild für die Bibliothek. nil auf leerer Tafel.
    static func preview(_ board: Board, files: BoardFiles?) -> Data? {
        guard let area = BoardGeometry.contentArea(board.items.map(\.box), margin: margin) else { return nil }
        return jpeg(board, area: area, displayScale: 2, files: files, maxEdge: 480)
    }

    private static func jpeg(_ board: Board, area: CGRect, displayScale: CGFloat, files: BoardFiles?, maxEdge: Int = BoardLimits.maxImageEdge) -> Data? {
        let scale = BoardGeometry.renderScale(area.size, displayScale: displayScale, maxEdge: maxEdge)
        let renderer = ImageRenderer(content: BoardPicture(items: board.items, area: area, scale: scale, files: files))
        renderer.proposedSize = ProposedViewSize(area.size)
        renderer.scale = scale
        renderer.colorMode = .nonLinear
        guard let rendered = renderer.cgImage else { return nil }
        // Auf weißen Grund derselben Pixelgröße gelegt: Der Rand, den ImageRenderer bei krummer Skalierung nicht deckt, bliebe sonst
        // als grüner Streifen im JPEG und ginge so ans Modell.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let size = CGSize(width: rendered.width, height: rendered.height)
        let white = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: rendered).draw(in: CGRect(origin: .zero, size: size))
        }
        return white.jpegData(compressionQuality: 0.9)
    }

    /// Was das Modell nicht aus dem Bild lesen muss: Objekte von oben nach unten, gleiche zusammengefasst, Verbindungen, Blöcke wie Tabellen. Leer, wenn es nichts Eigenes gibt.
    static func text(_ board: Board) -> String {
        let sorted = board.items.sorted { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }
        var lines: [String] = [], counts: [String: Int] = [:], blocks: [String] = []
        for item in sorted {
            guard let summary = item.content.payload.summary(in: board) else { continue }
            if summary.contains("\n") {
                blocks.append(summary)
            } else {
                if counts[summary] == nil { lines.append(summary) }
                counts[summary, default: 0] += 1
            }
        }
        let connections = sorted.compactMap { $0.content.payload.connection(in: board) }
        var rest: [String] = []
        if !connections.isEmpty { rest.append("Verbindungen:\n" + connections.map { "- \($0)" }.joined(separator: "\n")) }
        rest += BoardNotesText.sections(board)
        rest += blocks
        guard !lines.isEmpty else { return BoardLimits.shortened(rest.joined(separator: "\n\n")) }
        // Passt nicht alles unter die Grenze, werden zuerst die längsten Zeilen gekürzt, etwa der Text vieler PDF-Seiten. Sonst schnitte
        // `shortened` hinten ab, und die eigenen Notizen, Verbindungen und Tabellen kämen nie ans Modell.
        let head = "Auf der Tafel, von oben nach unten:\n"
        let suffixes = lines.map { counts[$0] == 1 ? "" : ", \(counts[$0] ?? 0)-mal" }
        let fixed = head.count + rest.reduce(0) { $0 + $1.count + 2 } + suffixes.reduce(0) { $0 + $1.count + 3 }
        let cap = longest(lines.map(\.count), fitting: BoardLimits.maxTextCharacters - fixed)
        let entries = zip(lines, suffixes).map { line, suffix in "- " + (line.count > cap ? String(line.prefix(max(cap - 1, 0))) + "…" : line) + suffix }
        return BoardLimits.shortened(([head + entries.joined(separator: "\n")] + rest).joined(separator: "\n\n"))
    }

    /// Die Länge, auf die man die längsten Zeilen kürzen muss, damit alle zusammen in `room` passen; kürzere bleiben ganz. Int.max, wenn alles passt.
    static func longest(_ lengths: [Int], fitting room: Int) -> Int {
        var left = room
        for (index, length) in lengths.sorted().enumerated() {
            let share = left / (lengths.count - index)
            if length > share { return share }
            left -= length
        }
        return .max
    }
}

/// Die Objekte für `ImageRenderer`: hell, ohne Raster und ohne die Griffe. Auf Weiß, nur das Bild auf der Seite trägt deren Papier.
struct BoardPicture: View {
    let items: [BoardItem]
    let area: CGRect
    let scale: CGFloat
    let files: BoardFiles?
    var paper = Color.white

    var body: some View {
        ZStack(alignment: .topLeading) {
            paper
            ForEach(items) { item in
                BoardItemView(item: item).position(x: item.center.x - area.minX, y: item.center.y - area.minY)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .light)
        .environment(\.displayScale, scale)
        .environment(\.boardRaster, 1)
        .environment(\.boardFiles, files)
    }
}
