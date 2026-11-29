import SwiftUI
import UIKit

// Paket T: Tabellen nach Apple Freeform. Nur diese Datei (plus Tests) gehört T;
// Board, Leiste, BoardItemView, BoardItemEditor und BoardInspector bleiben unberührt.
// Die Rechnungen ohne UI stehen in `TableGeometry` und sind unit-getestet.

// MARK: Modell

/// Kopfzeile, Zebrastreifen und Farbton der Tabelle. Sie liegt in der Payload, nicht in `BoardStyle`:
/// Die Fallunterscheidung `BoardItemView` reicht der Tabelle nur Payload und Größe, nicht den Stil (wie `BoardTextStyle`, Plan §6).
struct TableStyle: Codable, Hashable, Sendable {
    var headerRow = true
    var banding = true
    var tint = BoardColor.paleBlue

    init(headerRow: Bool = true, banding: Bool = true, tint: BoardColor = .paleBlue) {
        self.headerRow = headerRow
        self.banding = banding
        self.tint = tint
    }

    /// Alte Tafeln kennen diese Felder nicht: `decodeIfPresent`, sonst der Standard.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        headerRow = try c.decodeIfPresent(Bool.self, forKey: .headerRow) ?? true
        banding = try c.decodeIfPresent(Bool.self, forKey: .banding) ?? true
        tint = try c.decodeIfPresent(BoardColor.self, forKey: .tint) ?? .paleBlue
    }

    var headerFill: BoardColor { tint }
    var bandFill: BoardColor { BoardColor(red: tint.red, green: tint.green, blue: tint.blue, opacity: 0.3) }
}

struct TablePayload: BoardPayload {
    var rows: [[String]] = Array(repeating: Array(repeating: "", count: 3), count: 3)
    /// Spaltenbreiten und Zeilenhöhen in Punkten, die eigentliche Größe der Tabelle. nil bei alten Tafeln: dann gleich geteilt.
    var columnWidths: [Double]?
    var rowHeights: [Double]?
    /// Schrift der ganzen Tabelle. Einzelne Zellen können sie über `cellStyles` überschreiben.
    var textStyle: BoardTextStyle?
    /// Eigene Schrift je Zelle, parallel zu `rows`, nil folgt `textStyle`.
    var cellStyles: [[BoardTextStyle?]]?
    /// Eigene Füllfarbe je Zelle, parallel zu `rows`, nil folgt Kopfzeile und Streifen. nil bei alten Tafeln.
    var cellFills: [[BoardColor?]]?
    /// Schrift und Füllung je Zeile und je Spalte. Es gilt die Zelle vor der Zeile vor der Spalte vor dem Tabellenstil
    /// (`TableGeometry.cellStyle`, `cellFill`). Alle nil bei alten Tafeln.
    var rowStyles: [BoardTextStyle?]?
    var columnStyles: [BoardTextStyle?]?
    var rowFills: [BoardColor?]?
    var columnFills: [BoardColor?]?
    var style: TableStyle?

    var name: String { "Tabelle" }

    /// Die Spaltenzahl richtet sich nach der ersten Zeile. Alle Zeilen bleiben gleich lang, die Operationen halten das.
    var columns: Int { rows.first?.count ?? 0 }

    /// Ans Modell als Markdown, die erste Zeile gilt als Kopf. `|` und Zeilenumbrüche in Zellen werden maskiert, sonst bricht die Tabelle.
    func summary(in board: Board) -> String? {
        let cols = columns
        guard cols > 0, rows.contains(where: { $0.contains { !$0.isEmpty } }) else { return name }
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>")
        }
        func row(_ cells: [String]) -> String {
            "| " + (0..<cols).map { cells.indices.contains($0) ? esc(cells[$0]) : "" }.joined(separator: " | ") + " |"
        }
        let separator = "| " + Array(repeating: "---", count: cols).joined(separator: " | ") + " |"
        return ([row(rows[0]), separator] + rows.dropFirst().map(row)).joined(separator: "\n")
    }

    /// Die Umkehrung von `summary`: eine Markdown-Tabelle als Zeilen gleicher Länge, die Trennzeile unter dem Kopf fällt weg. nil, wenn keine
    /// Zeile ein `|` trägt. Ein Durchgang von links, `\` maskiert `\` und `|`: Ersetzen in Schritten zerbräche an `\|` hinter `\\`.
    static func rows(markdown: String) -> [[String]]? {
        var rows: [[String]] = []
        for raw in markdown.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.contains("|") else { continue }
            var cells = [""], masked = false
            for character in line {
                let special = character == "\\" || character == "|"
                // Vor jedem anderen Zeichen ist `\` Text, etwa in einem Pfad.
                if masked, !special { cells[cells.count - 1].append("\\") }
                if masked || !special { cells[cells.count - 1].append(character) } else if character == "|" { cells.append("") }
                masked = !masked && character == "\\"
            }
            if masked { cells[cells.count - 1].append("\\") }
            // Die Striche am Rand öffnen und schließen die Zeile, sie sind keine leeren Zellen.
            if line.hasPrefix("|") { cells.removeFirst() }
            if cells.last == "", cells.count > 1 { cells.removeLast() }
            rows.append(cells.map { $0.trimmingCharacters(in: .whitespaces).replacing(#/<br\s*/?>/#.ignoresCase(), with: "\n") })
        }
        if rows.count > 1, rows[1].allSatisfy({ $0.contains("-") && $0.allSatisfy { "-:".contains($0) } }) { rows.remove(at: 1) }
        let columns = rows.map(\.count).max() ?? 0
        return rows.isEmpty ? nil : rows.map { $0 + Array(repeating: "", count: columns - $0.count) }
    }

    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginEditing(item.id) }

    /// Je Zellgrenze ein Griff: die inneren senkrechten für die Spaltenbreite, die waagerechten für die Zeilenhöhe.
    func handles(of item: BoardItem, zoom: CGFloat) -> [BoardPayloadHandle] { TableGeometry.borderHandles(of: item, zoom: zoom) }

    /// Ab 88 pt wie die Kantengriffe des Rahmens (`BoardGeometry.visibleHandles`). Die Zellgriffe sitzen 16 pt innen am oberen und linken
    /// Rand, ihre Ziele reichen 6 pt über die Kante und decken dort die Punkte von „Griff links“ und „Griff oben“; deshalb liegen die
    /// Rahmengriffe obenauf (`BoardHandleLayer`), und die Zellpunkte bleiben neben deren Zielen. Mit den 120 pt der Formen hatte eine
    /// Tabelle aus zwei Zeilen bei 100 % keinen Spaltengriff, die Standardtabelle unter 75 % keinen mehr (jetzt unter 55 %).
    var handlesFromSide: CGFloat { 88 }
}

// MARK: Geometrie und Operationen

/// Spalten, Zeilen, Zellgrenzen und das Einfügen und Löschen, alles ohne UI und unit-getestet.
/// Breiten und Höhen sind die Quelle der Wahrheit für die Größe; die Rahmengriffe des Kerns strecken die Tabelle,
/// jede Operation gleicht die gespeicherten Maße erst an `item.size` an und setzt danach `item.size` neu.
enum TableGeometry {
    static let minColumnWidth: CGFloat = 48
    static let minRowHeight: CGFloat = 36
    static let padding: CGFloat = 8
    static let newColumnWidth: CGFloat = 120
    static let newRowHeight: CGFloat = 44

    // MARK: Maße

    /// Spaltenbreiten, die genau `width` ergeben. nil oder falsche Länge: gleich geteilt.
    static func columnWidths(_ p: TablePayload, width: CGFloat) -> [CGFloat] {
        let n = max(p.columns, 1)
        let base: [CGFloat]
        if let w = p.columnWidths, w.count == n, w.allSatisfy({ $0 > 0 }) { base = w.map { CGFloat($0) } }
        else { base = Array(repeating: width / CGFloat(n), count: n) }
        return scaled(base, toSum: width)
    }

    /// Zeilenhöhen, die genau `height` ergeben. Autogrow steckt schon in den gespeicherten Höhen, hier wird nur gestreckt.
    static func rowHeights(_ p: TablePayload, height: CGFloat) -> [CGFloat] {
        let n = max(p.rows.count, 1)
        let base: [CGFloat]
        if let h = p.rowHeights, h.count == n, h.allSatisfy({ $0 > 0 }) { base = h.map { CGFloat($0) } }
        else { base = Array(repeating: height / CGFloat(n), count: n) }
        return scaled(base, toSum: height)
    }

    static func scaled(_ values: [CGFloat], toSum target: CGFloat) -> [CGFloat] {
        let sum = values.reduce(0, +)
        guard sum > 0, target > 0 else { return values.map { _ in target / CGFloat(max(values.count, 1)) } }
        return values.map { $0 / sum * target }
    }

    /// Die gespeicherten Maße an die aktuelle `item.size` angleichen (Rahmenstreckung einbacken), danach ist alles absolut.
    static func materialize(_ item: inout BoardItem) {
        guard case .table(var p) = item.content else { return }
        p.columnWidths = columnWidths(p, width: item.size.width).map(Double.init)
        p.rowHeights = rowHeights(p, height: item.size.height).map(Double.init)
        item.content = .table(p)
    }

    /// Die Größe aus den gespeicherten Maßen. Erwartet absolute Maße (nach `materialize`).
    static func naturalSize(_ p: TablePayload) -> CGSize {
        let widths = p.columnWidths?.map { CGFloat($0) } ?? [newColumnWidth]
        let heights = p.rowHeights?.map { CGFloat($0) } ?? [newRowHeight]
        return CGSize(width: widths.reduce(0, +), height: heights.reduce(0, +))
    }

    /// Neue Größe setzen und die linke obere Ecke stehen lassen, auch in Drehung.
    static func resize(_ item: inout BoardItem, to size: CGSize) {
        let shift = BoardGeometry.turned(CGPoint(x: (size.width - item.size.width) / 2, y: (size.height - item.size.height) / 2), by: item.rotation)
        item.center = CGPoint(x: item.center.x + shift.x, y: item.center.y + shift.y)
        item.size = size
    }

    /// Angleichen, ändern, Größe neu setzen: der gemeinsame Rahmen jeder maßverändernden Operation.
    static func mutate(_ item: inout BoardItem, _ body: (inout TablePayload) -> Void) {
        materialize(&item)
        guard case .table(var p) = item.content else { return }
        body(&p)
        item.content = .table(p)
        resize(&item, to: naturalSize(p))
    }

    // MARK: Zellen

    static func cellText(_ p: TablePayload, _ r: Int, _ c: Int) -> String {
        p.rows.indices.contains(r) && p.rows[r].indices.contains(c) ? p.rows[r][c] : ""
    }

    /// Die Schrift einer Zelle: eigene Zelle, sonst Zeile, sonst Spalte, sonst die Tabelle.
    static func cellStyle(_ p: TablePayload, _ r: Int, _ c: Int) -> BoardTextStyle {
        if let cs = p.cellStyles, cs.indices.contains(r), cs[r].indices.contains(c), let s = cs[r][c] { return s }
        return p.rowStyles?[safe: r].flatMap { $0 } ?? p.columnStyles?[safe: c].flatMap { $0 } ?? p.textStyle ?? BoardTextStyle()
    }

    /// Die Schrift, die ein Bereich selbst trägt oder erbt, ohne die Zellen darin: Ausgang für eine Änderung an diesem Bereich.
    static func scopeStyle(_ p: TablePayload, _ scope: Scope) -> BoardTextStyle {
        switch scope {
        case .cell(let r, let c): return cellStyle(p, r, c)
        case .row(let r): return p.rowStyles?[safe: r].flatMap { $0 } ?? p.textStyle ?? BoardTextStyle()
        case .column(let c): return p.columnStyles?[safe: c].flatMap { $0 } ?? p.textStyle ?? BoardTextStyle()
        case .table: return p.textStyle ?? BoardTextStyle()
        }
    }

    /// Die eigene Füllung einer Zelle: Zelle, sonst Zeile, sonst Spalte. nil folgt Kopfzeile und Streifen.
    static func cellFill(_ p: TablePayload, _ r: Int, _ c: Int) -> BoardColor? {
        if let fills = p.cellFills, fills.indices.contains(r), fills[r].indices.contains(c), let fill = fills[r][c] { return fill }
        return p.rowFills?[safe: r].flatMap { $0 } ?? p.columnFills?[safe: c].flatMap { $0 }
    }

    /// Welche Zelle an einem Punkt in Objektkoordinaten (0,0 in der Mitte) liegt, nil außerhalb.
    static func cell(at local: CGPoint, in item: BoardItem) -> (row: Int, column: Int)? {
        guard case .table(let p) = item.content else { return nil }
        let x = local.x + item.size.width / 2, y = local.y + item.size.height / 2
        guard x >= 0, x <= item.size.width, y >= 0, y <= item.size.height else { return nil }
        let widths = columnWidths(p, width: item.size.width), heights = rowHeights(p, height: item.size.height)
        return (index(of: y, in: heights), index(of: x, in: widths))
    }

    private static func index(of value: CGFloat, in sizes: [CGFloat]) -> Int {
        var edge: CGFloat = 0
        for (i, size) in sizes.enumerated() { edge += size; if value < edge { return i } }
        return max(sizes.count - 1, 0)
    }

    // MARK: Struktur

    static func insertRow(_ item: inout BoardItem, at index: Int) {
        mutate(&item) { p in
            let cols = max(p.columns, 1)
            let i = min(max(index, 0), p.rows.count)
            p.rows.insert(Array(repeating: "", count: cols), at: i)
            if (p.rowHeights?.count ?? 0) >= i { p.rowHeights?.insert(Double(newRowHeight), at: i) }
            if p.cellStyles != nil { p.cellStyles?.insert(Array(repeating: nil, count: cols), at: i) }
            if let n = p.cellFills?.count, n >= i { p.cellFills?.insert(Array(repeating: nil, count: cols), at: i) }
            if let n = p.rowStyles?.count, n >= i { p.rowStyles?.insert(nil, at: i) }
            if let n = p.rowFills?.count, n >= i { p.rowFills?.insert(nil, at: i) }
        }
    }

    static func removeRow(_ item: inout BoardItem, at index: Int) {
        mutate(&item) { p in
            guard p.rows.count > 1, p.rows.indices.contains(index) else { return }
            p.rows.remove(at: index)
            if (p.rowHeights?.count ?? 0) > index { p.rowHeights?.remove(at: index) }
            if (p.cellStyles?.count ?? 0) > index { p.cellStyles?.remove(at: index) }
            if (p.cellFills?.count ?? 0) > index { p.cellFills?.remove(at: index) }
            if (p.rowStyles?.count ?? 0) > index { p.rowStyles?.remove(at: index) }
            if (p.rowFills?.count ?? 0) > index { p.rowFills?.remove(at: index) }
        }
    }

    static func insertColumn(_ item: inout BoardItem, at index: Int) {
        mutate(&item) { p in
            let i = min(max(index, 0), p.columns)
            for r in p.rows.indices { p.rows[r].insert("", at: min(i, p.rows[r].count)) }
            if (p.columnWidths?.count ?? 0) >= i { p.columnWidths?.insert(Double(newColumnWidth), at: i) }
            if p.cellStyles != nil {
                for r in p.cellStyles!.indices { p.cellStyles![r].insert(nil, at: min(i, p.cellStyles![r].count)) }
            }
            if p.cellFills != nil {
                for r in p.cellFills!.indices { p.cellFills![r].insert(nil, at: min(i, p.cellFills![r].count)) }
            }
            if let n = p.columnStyles?.count, n >= i { p.columnStyles?.insert(nil, at: i) }
            if let n = p.columnFills?.count, n >= i { p.columnFills?.insert(nil, at: i) }
        }
    }

    static func removeColumn(_ item: inout BoardItem, at index: Int) {
        mutate(&item) { p in
            guard p.columns > 1 else { return }
            for r in p.rows.indices where p.rows[r].indices.contains(index) { p.rows[r].remove(at: index) }
            if (p.columnWidths?.count ?? 0) > index { p.columnWidths?.remove(at: index) }
            if p.cellStyles != nil {
                for r in p.cellStyles!.indices where p.cellStyles![r].indices.contains(index) { p.cellStyles![r].remove(at: index) }
            }
            if p.cellFills != nil {
                for r in p.cellFills!.indices where p.cellFills![r].indices.contains(index) { p.cellFills![r].remove(at: index) }
            }
            if (p.columnStyles?.count ?? 0) > index { p.columnStyles?.remove(at: index) }
            if (p.columnFills?.count ?? 0) > index { p.columnFills?.remove(at: index) }
        }
    }

    static func setColumnCount(_ item: inout BoardItem, _ count: Int) {
        let target = max(count, 1)
        while columnsOf(item) < target { insertColumn(&item, at: columnsOf(item)) }
        while columnsOf(item) > target { removeColumn(&item, at: columnsOf(item) - 1) }
    }

    static func setRowCount(_ item: inout BoardItem, _ count: Int) {
        let target = max(count, 1)
        while rowsOf(item) < target { insertRow(&item, at: rowsOf(item)) }
        while rowsOf(item) > target { removeRow(&item, at: rowsOf(item) - 1) }
    }

    private static func columnsOf(_ item: BoardItem) -> Int { if case .table(let p) = item.content { return p.columns }; return 0 }
    private static func rowsOf(_ item: BoardItem) -> Int { if case .table(let p) = item.content { return p.rows.count }; return 0 }

    /// Eine neue Tabelle aus fertigen Zellen, etwa vom Agenten: jede Spalte so breit wie ihr längster Eintrag (80 bis 260 Punkte, darüber
    /// bricht der Text um), jede Zeile so hoch wie ihr Text. Die Mitte setzt, wer sie auf die Tafel legt.
    static func item(rows: [[String]]) -> BoardItem {
        let widths = (0..<(rows.first?.count ?? 0)).map { column in
            let longest = rows.map { measuredWidth($0[safe: column] ?? "", style: BoardTextStyle()) }.max() ?? 0
            return Double(min(max(longest + 2 * padding + 2, 80), 260))
        }
        let payload = TablePayload(rows: rows, columnWidths: widths, rowHeights: Array(repeating: Double(newRowHeight), count: rows.count), style: TableStyle())
        var item = BoardItem(center: .zero, size: naturalSize(payload), style: BoardStyle(fill: nil, stroke: nil), content: .table(payload))
        for row in rows.indices { autogrow(&item, row: row) }
        return item
    }

    /// Alle Zellen ersetzen, etwa durch den Agenten. Zeilen und Spalten kommen am Ende dazu oder fallen dort weg, Breiten, Schrift und
    /// Füllung der übrigen bleiben; jede Zeile wächst auf die Höhe ihres Textes.
    static func setCells(_ item: inout BoardItem, _ rows: [[String]]) {
        guard !rows.isEmpty else { return }
        setColumnCount(&item, rows[0].count)
        setRowCount(&item, rows.count)
        guard case .table(var p) = item.content else { return }
        p.rows = rows
        item.content = .table(p)
        for row in rows.indices { autogrow(&item, row: row) }
    }

    // MARK: Griffe an den Zellgrenzen

    /// 16 Fensterpunkte innen am Rand, in jedem Zoom: Die Ziele der Rahmengriffe reichen 8 pt nach innen, ein Punkt von 7 pt Radius bleibt daneben.
    static func borderHandles(of item: BoardItem, zoom: CGFloat) -> [BoardPayloadHandle] {
        guard case .table(let p) = item.content else { return [] }
        let w = item.size.width, h = item.size.height, inset = 16 / zoom
        let widths = columnWidths(p, width: w), heights = rowHeights(p, height: h)
        var handles: [BoardPayloadHandle] = []
        var x = -w / 2
        for i in 0..<max(widths.count - 1, 0) {
            x += widths[i]
            let at = x
            handles.append(BoardPayloadHandle(id: "col\(i)", label: "Griff Spaltenbreite \(i + 1)", local: CGPoint(x: at, y: -h / 2 + min(inset, h / 4))) { item, pointer in
                resizeColumn(&item, border: i, toLocalX: pointer.x)
            })
        }
        var y = -h / 2
        for j in 0..<max(heights.count - 1, 0) {
            y += heights[j]
            let at = y
            handles.append(BoardPayloadHandle(id: "row\(j)", label: "Griff Zeilenhöhe \(j + 1)", local: CGPoint(x: -w / 2 + min(inset, w / 4), y: at)) { item, pointer in
                resizeRow(&item, border: j, toLocalY: pointer.y)
            })
        }
        return handles
    }

    static func resizeColumn(_ item: inout BoardItem, border i: Int, toLocalX x: CGFloat) {
        let width = item.size.width
        mutate(&item) { p in
            guard var widths = p.columnWidths, widths.indices.contains(i) else { return }
            let before = CGFloat(widths[0..<i].reduce(0, +))
            widths[i] = Double(max(x + width / 2 - before, minColumnWidth))
            p.columnWidths = widths
        }
    }

    static func resizeRow(_ item: inout BoardItem, border j: Int, toLocalY y: CGFloat) {
        let height = item.size.height
        mutate(&item) { p in
            guard var heights = p.rowHeights, heights.indices.contains(j) else { return }
            let before = CGFloat(heights[0..<j].reduce(0, +))
            heights[j] = Double(max(y + height / 2 - before, minRowHeight))
            p.rowHeights = heights
        }
    }

    // MARK: Autogrow

    /// Die Höhe der getippten Zeile an ihren Inhalt anpassen, nur wachsend. shortcut: schrumpft beim Löschen nicht
    /// von selbst zurück, die Zellgrenze zieht man dann herunter; ein Rückgrow bräuchte eine getrennte Mindesthöhe je Zeile.
    static func autogrow(_ item: inout BoardItem, row r: Int) {
        mutate(&item) { p in
            guard var heights = p.rowHeights, heights.indices.contains(r), let widths = p.columnWidths else { return }
            let needed = (0..<widths.count).map { c in
                measuredHeight(cellText(p, r, c), width: CGFloat(widths[c]), style: cellStyle(p, r, c))
            }.max() ?? minRowHeight
            heights[r] = Double(max(CGFloat(heights[r]), needed))
            p.rowHeights = heights
        }
    }

    /// Die Höhe, die ein Text in einer Spalte braucht. Reine Rechnung mit `UIFont`, auch im `ImageRenderer` nutzbar.
    static func measuredHeight(_ text: String, width: CGFloat, style: BoardTextStyle) -> CGFloat {
        let shown = BoardText.withList(text, list: style.list)
        let usable = max(width - 2 * padding, 1)
        let rect = (shown as NSString).boundingRect(
            with: CGSize(width: usable, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: style.uiFont], context: nil)
        return max(ceil(rect.height) + 2 * padding, minRowHeight)
    }

    /// Die Breite, die ein Text ohne Umbruch braucht, bei mehreren Zeilen die der längsten.
    static func measuredWidth(_ text: String, style: BoardTextStyle) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: style.uiFont]).width)
    }

    // MARK: Stil je Bereich

    enum Scope: Hashable { case cell(Int, Int), row(Int), column(Int), table }

    /// Die Schrift an genau dem Bereich setzen. Zeile und Spalte haben eigene Werte, eine Zelle mit eigener Schrift behält sie.
    static func applyStyle(_ item: inout BoardItem, _ new: BoardTextStyle, scope: Scope) {
        guard case .table(var p) = item.content else { return }
        switch scope {
        case .table: p.textStyle = new; item.content = .table(p); return
        case .row(let r): p.rowStyles = placed(new, at: r, in: p.rowStyles, count: p.rows.count); item.content = .table(p); return
        case .column(let c): p.columnStyles = placed(new, at: c, in: p.columnStyles, count: p.columns); item.content = .table(p); return
        case .cell: break
        }
        var grid = p.cellStyles ?? p.rows.map { $0.map { _ in Optional<BoardTextStyle>.none } }
        // Auf die Zeilen- und Spaltenzahl bringen, falls die Tafel das Raster noch nicht kennt.
        while grid.count < p.rows.count { grid.append(Array(repeating: nil, count: p.columns)) }
        for r in grid.indices { while grid[r].count < p.columns { grid[r].append(nil) } }
        switch scope {
        case .cell(let r, let c): if grid.indices.contains(r), grid[r].indices.contains(c) { grid[r][c] = new }
        case .row(let r): if grid.indices.contains(r) { for c in grid[r].indices { grid[r][c] = new } }
        case .column(let c): for r in grid.indices where grid[r].indices.contains(c) { grid[r][c] = new }
        case .table: break
        }
        p.cellStyles = grid
        item.content = .table(p)
    }

    /// Ein Wert an einer Stelle einer Liste, die so lang ist wie die Zeilen oder Spalten. Nur nil darin gibt nil, so bleibt der Stand alter Tafeln gleich.
    private static func placed<T>(_ value: T?, at index: Int, in list: [T?]?, count: Int) -> [T?]? {
        guard (0..<count).contains(index) else { return list }
        var list = list ?? []
        while list.count < count { list.append(nil) }
        list[index] = value
        return list.allSatisfy { $0 == nil } ? nil : list
    }

    /// Die Zellen eines Bereichs, Zeile für Zeile.
    static func cells(_ scope: Scope, _ p: TablePayload) -> [(row: Int, column: Int)] {
        let all = p.rows.indices.flatMap { r in (0..<p.columns).map { (row: r, column: $0) } }
        switch scope {
        case .cell(let r, let c): return all.filter { $0.row == r && $0.column == c }
        case .row(let r): return all.filter { $0.row == r }
        case .column(let c): return all.filter { $0.column == c }
        case .table: return all
        }
    }

    /// Schrift und Füllung eines Bereichs, an genau diesem Bereich (Vorrang siehe `cellStyle`). `fill` nil lässt die Füllung, `.some(nil)` nimmt sie
    /// weg; an Zeile, Spalte oder Tabelle auch die eigenen Füllungen der Zellen darin, sonst bliebe „Keine“ dort unsichtbar. Größere Schrift lässt die Zeilen wachsen.
    static func format(_ item: inout BoardItem, scope: Scope, text: ((inout BoardTextStyle) -> Void)? = nil, fill: BoardColor?? = nil) {
        guard case .table(var p) = item.content else { return }
        if let fill {
            switch scope {
            case .cell(let r, let c):
                var grid = p.cellFills ?? []
                while grid.count < p.rows.count { grid.append([]) }
                for row in grid.indices { while grid[row].count < p.columns { grid[row].append(nil) } }
                if grid.indices.contains(r), grid[r].indices.contains(c) { grid[r][c] = fill }
                p.cellFills = grid.allSatisfy { $0.allSatisfy { $0 == nil } } ? nil : grid
            case .row(let r): p.rowFills = placed(fill, at: r, in: p.rowFills, count: p.rows.count)
            case .column(let c): p.columnFills = placed(fill, at: c, in: p.columnFills, count: p.columns)
            case .table: p.rowFills = nil; p.columnFills = nil
            }
            var isCell = false
            if case .cell = scope { isCell = true }
            if fill == nil, !isCell {
                for cell in cells(scope, p) where p.cellFills?[safe: cell.row]?[safe: cell.column] != nil { p.cellFills?[cell.row][cell.column] = nil }
                if p.cellFills?.allSatisfy({ $0.allSatisfy { $0 == nil } }) == true { p.cellFills = nil }
            }
        }
        item.content = .table(p)
        guard let text else { return }
        var style = scopeStyle(p, scope)
        text(&style)
        applyStyle(&item, style, scope: scope)
        guard case .table(let next) = item.content else { return }
        for row in Set(cells(scope, next).map(\.row)) { autogrow(&item, row: row) }
    }

}

extension BoardTextStyle {
    /// `UIFont` zum Messen der Zellhöhe.
    var uiFont: UIFont {
        switch family {
        case .system: return .systemFont(ofSize: size, weight: bold ? .bold : .regular)
        case .serif: return systemFont(.serif)
        case .rounded: return systemFont(.rounded)
        case .mono: return systemFont(.monospaced)
        }
    }

    private func systemFont(_ design: UIFontDescriptor.SystemDesign) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}

// MARK: Darstellung

struct TableItemView: View {
    let payload: TablePayload
    let size: CGSize

    var body: some View {
        let widths = TableGeometry.columnWidths(payload, width: size.width)
        let heights = TableGeometry.rowHeights(payload, height: size.height)
        let style = payload.style ?? TableStyle()
        ZStack(alignment: .topLeading) {
            Color.white
            VStack(spacing: 0) {
                ForEach(payload.rows.indices, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(0..<widths.count, id: \.self) { c in
                            BoardText(TableGeometry.cellText(payload, r, c), size: CGSize(width: widths[c], height: heights[safe: r] ?? TableGeometry.minRowHeight), style: TableGeometry.cellStyle(payload, r, c))
                                .frame(width: widths[c], height: heights[safe: r] ?? TableGeometry.minRowHeight)
                                .background(TableGeometry.cellFill(payload, r, c)?.color ?? Self.fill(row: r, style: style))
                        }
                    }
                }
            }
            TableGrid(widths: widths, heights: heights, size: size)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    static func fill(row r: Int, style: TableStyle) -> Color {
        if style.headerRow, r == 0 { return style.headerFill.color }
        if style.banding, r % 2 == (style.headerRow ? 0 : 1) { return style.bandFill.color }
        return .white
    }
}

/// Die Gitterlinien als ein Pfad über den Zellen, deckungsgleich mit ihren Rahmen.
struct TableGrid: View {
    let widths: [CGFloat]
    let heights: [CGFloat]
    let size: CGSize

    var body: some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            var x: CGFloat = 0
            for w in widths.dropLast() { x += w; path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            var y: CGFloat = 0
            for h in heights.dropLast() { y += h; path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
        }
        .stroke(BoardColor.ink.color, lineWidth: 1)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: Einstellungen

struct TableInspector: View {
    let item: BoardItem
    let session: BoardSession

    private var payload: TablePayload? { if case .table(let p) = item.content { return p }; return nil }

    var body: some View {
        if let payload {
            Button("Zellen bearbeiten", systemImage: "character.cursor.ibeam") {
                session.dismissSheet()
                session.beginEditing(item.id)
            }
            Stepper("Spalten: \(payload.columns)", value: columnCount, in: 1...12)
            Stepper("Zeilen: \(payload.rows.count)", value: rowCount, in: 1...50)
            Toggle("Kopfzeile", isOn: styleFlag(\.headerRow))
            Toggle("Zebrastreifen", isOn: styleFlag(\.banding))
            BoardColorRow(title: "Tabellenfarbe", color: tint)
            TextStyleControls(style: tableTextStyle)
        }
    }

    private var columnCount: Binding<Int> {
        Binding(get: { payload?.columns ?? 1 }, set: { new in session.edit(item.id) { TableGeometry.setColumnCount(&$0, new) } })
    }
    private var rowCount: Binding<Int> {
        Binding(get: { payload?.rows.count ?? 1 }, set: { new in session.edit(item.id) { TableGeometry.setRowCount(&$0, new) } })
    }
    private func styleFlag(_ keyPath: WritableKeyPath<TableStyle, Bool>) -> Binding<Bool> {
        Binding(
            get: { (payload?.style ?? TableStyle())[keyPath: keyPath] },
            set: { value in session.edit(item.id) { if case .table(var p) = $0.content { var s = p.style ?? TableStyle(); s[keyPath: keyPath] = value; p.style = s; $0.content = .table(p) } } })
    }
    private var tint: Binding<BoardColor> {
        Binding(
            get: { (payload?.style ?? TableStyle()).tint },
            set: { value in session.edit(item.id) { if case .table(var p) = $0.content { var s = p.style ?? TableStyle(); s.tint = value; p.style = s; $0.content = .table(p) } } })
    }
    private var tableTextStyle: Binding<BoardTextStyle> {
        Binding(
            get: { payload?.textStyle ?? BoardTextStyle() },
            set: { value in session.edit(item.id) { if case .table(var p) = $0.content { p.textStyle = value; $0.content = .table(p) } } })
    }
}

extension BoardSession {
    /// Tabelle aus „Hinzufügen“: Kopfzeile, Streifen, Farbe und Schrift aus „Als Standard sichern“, sonst der Standard.
    func addTable() {
        let saved = BoardStyleTool.defaultStyle(for: "table", in: self)
        add(.table(TablePayload(textStyle: saved?.text, style: saved?.table ?? TableStyle())), size: CGSize(width: 320, height: 160), style: BoardStyle(fill: nil, stroke: nil))
    }
}

/// Einträge im Menü „Weitere“. Tabellen brauchen keine, Einfügen, Löschen und Stil laufen über Format und das Kontextmenü der Zelle.
struct TableMenuEntries: View {
    let session: BoardSession
    var body: some View { EmptyView() }
}

// MARK: Bearbeiten

/// Das Zellraster über dem inerten Papier, siehe `BoardItemEditor`. Jede Zelle ist ein Textfeld direkt an der Payload,
/// ohne eigenen Entwurf, sonst verschiebt ein Einfügen mitten im Tippen die Zuordnung. Tippen läuft über `session.previewEdit`.
struct TableItemEditor: View {
    let payload: TablePayload
    let item: BoardItem
    let session: BoardSession
    @FocusState private var focused: TableGeometry.Scope?

    /// Immer den aktuellen Stand lesen, nicht die beim Aufbau mitgegebene Kopie.
    private var live: BoardItem { session.board.item(item.id) ?? item }

    var body: some View {
        if case .table(let p) = live.content {
            let size = live.size
            let widths = TableGeometry.columnWidths(p, width: size.width)
            let heights = TableGeometry.rowHeights(p, height: size.height)
            ZStack(alignment: .topLeading) {
                Color.white
                VStack(spacing: 0) {
                    ForEach(p.rows.indices, id: \.self) { r in
                        HStack(spacing: 0) {
                            ForEach(0..<widths.count, id: \.self) { c in
                                cell(p, r, c, width: widths[c], height: heights[r])
                            }
                        }
                    }
                }
                TableGrid(widths: widths, heights: heights, size: size)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .dynamicTypeSize(.large) // Zelltext hat feste Größe wie das Objekt, sonst zerbricht AX5 das Raster.
        }
    }

    private func cell(_ p: TablePayload, _ r: Int, _ c: Int, width: CGFloat, height: CGFloat) -> some View {
        let style = TableGeometry.cellStyle(p, r, c)
        return TextField("", text: text(r, c), axis: .vertical)
            .font(style.family.font(style.size, bold: style.bold))
            .foregroundStyle(style.color.color)
            .multilineTextAlignment(style.align.text)
            .tint(BoardColor.ink.color)
            .padding(TableGeometry.padding)
            .frame(width: width, height: height, alignment: style.align.frame)
            .background((TableGeometry.cellFill(p, r, c)?.color ?? TableItemView.fill(row: r, style: p.style ?? TableStyle())).opacity(0.4))
            .focused($focused, equals: .cell(r, c))
            .accessibilityLabel("Zelle Zeile \(r + 1) Spalte \(c + 1)")
            // Dieselben Einträge wie das Kontextmenü der Tafel an dieser Zelle, für VoiceOver flach mit dem Weg als Name.
            .accessibilityActions {
                ForEach(Array(BoardMenuEntry.flat(cellEntries(p, r, c)).enumerated()), id: \.offset) { _, action in Button(action.name, action: action.run) }
            }
            .contextMenu { BoardMenuView(entries: cellEntries(p, r, c)) }
    }

    private func cellEntries(_ p: TablePayload, _ r: Int, _ c: Int) -> [BoardMenuEntry] {
        BoardContextMenu.tableCellEntries(item.id, p, row: r, column: c, session: session)
    }

    private func text(_ r: Int, _ c: Int) -> Binding<String> {
        Binding(
            get: { if case .table(let p) = session.board.item(item.id)?.content { return TableGeometry.cellText(p, r, c) }; return "" },
            set: { new in
                session.previewEdit(item.id) {
                    guard case .table(var p) = $0.content, p.rows.indices.contains(r), p.rows[r].indices.contains(c) else { return }
                    p.rows[r][c] = new
                    $0.content = .table(p)
                    TableGeometry.autogrow(&$0, row: r)
                }
            })
    }
}

extension BoardSession {
    /// Das Blatt mit allen Schrifteinstellungen für eine Zelle, Zeile oder Spalte, aus dem Kontextmenü der Tafel und dem der Zelle.
    func presentTableFormat(_ id: UUID, _ scope: TableGeometry.Scope) {
        present("zellenformat") {
            NavigationStack {
                Form { TextStyleControls(style: tableStyle(id, scope)) }
                    .navigationTitle(Self.label(scope))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { self.dismissSheet() } } }
            }
        }
    }

    private static func label(_ scope: TableGeometry.Scope) -> String {
        switch scope {
        case .cell(let r, let c): "Zelle \(r + 1)/\(c + 1)"
        case .row(let r): "Zeile \(r + 1)"
        case .column(let c): "Spalte \(c + 1)"
        case .table: "Tabelle"
        }
    }

    private func tableStyle(_ id: UUID, _ scope: TableGeometry.Scope) -> Binding<BoardTextStyle> {
        Binding(
            get: {
                guard case .table(let p) = self.board.item(id)?.content else { return BoardTextStyle() }
                return TableGeometry.scopeStyle(p, scope)
            },
            set: { new in self.edit(id) { TableGeometry.applyStyle(&$0, new, scope: scope) } })
    }
}
