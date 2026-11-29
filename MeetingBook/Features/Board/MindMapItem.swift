import SwiftUI
import UIKit

// Mindmaps nach dem Vorbild von MindNode: ein Objekt auf der Tafel, der Baum liegt als Daten in der Payload. `MindMapLayout` rechnet
// daraus rein und deterministisch die Lage: Mitte, Hauptäste links und rechts verteilt, gebogene Verbindungen vom Elternknoten, Astfarben
// je Hauptast, die die Unteräste erben. Gewählt trägt der Knoten einen Rahmen und außen einen Plus-Knopf (`MindMapLayer`), alles andere
// steht in „Mehr“, im Kontextmenü und beim Schreiben über der Tastatur. Dazu kommen Gliederung, Export nach Markdown und OPML und das
// Einfügen einer eingerückten Liste. Die alte Struktur „Mindmap“ aus Formen (`BoardBlocks.mindmap`) bleibt für alte Tafeln.

// MARK: Modell

struct MindMapNode: Codable, Hashable, Sendable, Identifiable {
    enum Side: String, Codable, Sendable { case left, right }

    var id = UUID()
    var text: String
    var children: [MindMapNode] = []
    var folded = false
    /// Eigene Astfarbe. Ohne sie erbt der Knoten die Farbe seines Astes, ein Hauptast nimmt die nächste aus `MindMapPalette`.
    var color: BoardColor?
    /// Nur an Hauptästen: links oder rechts der Mitte. nil verteilt das Layout auf die leichtere Seite.
    var side: Side?

    static var starter: MindMapNode { MindMapNode(text: "Thema") }

    /// Die Stellen von der Mitte zum Knoten, leer für die Mitte selbst.
    func path(of id: UUID) -> [Int]? {
        if self.id == id { return [] }
        for (index, child) in children.enumerated() {
            if let rest = child.path(of: id) { return [index] + rest }
        }
        return nil
    }

    subscript(at path: [Int]) -> MindMapNode {
        get { path.isEmpty ? self : children[path[0]][at: Array(path.dropFirst())] }
        set {
            if path.isEmpty { self = newValue } else { children[path[0]][at: Array(path.dropFirst())] = newValue }
        }
    }

    func node(_ id: UUID) -> MindMapNode? { path(of: id).map { self[at: $0] } }

    /// Für eine Kopie: derselbe Baum mit neuen Ids, so teilen sich zwei Mindmaps auf einer Tafel keinen Knoten.
    func withNewIDs() -> MindMapNode {
        var copy = self
        copy.id = UUID()
        copy.children = children.map { $0.withNewIDs() }
        return copy
    }

    mutating func update(_ id: UUID, _ body: (inout MindMapNode) -> Void) {
        if let path = path(of: id) { body(&self[at: path]) }
    }

    /// Alle Unterpunkte, auch eingeklappte.
    var descendants: Int { children.reduce(children.count) { $0 + $1.descendants } }

    var visibleChildren: [MindMapNode] { folded ? [] : children }

    /// Sichtbar ist ein Knoten, wenn kein Vorfahr eingeklappt ist.
    func isVisible(_ id: UUID) -> Bool {
        guard let path = path(of: id) else { return false }
        return !(0..<path.count).contains { self[at: Array(path.prefix($0))].folded }
    }

    // MARK: Bearbeiten

    /// Ein neuer Unterpunkt am Ende, ein eingeklappter Ast klappt dafür auf. Ein neuer Hauptast kommt auf die leichtere Seite und bekommt
    /// eine Farbe, die noch kein Hauptast trägt.
    @discardableResult
    mutating func addChild(to id: UUID, text: String = "") -> UUID? {
        guard let path = path(of: id) else { return nil }
        var child = MindMapNode(text: text)
        if path.isEmpty {
            child.side = MindMapLayout.lighterSide(of: self)
            child.color = freshBranchColor()
        }
        self[at: path].folded = false
        self[at: path].children.append(child)
        return child.id
    }

    /// Gleichrangig: direkt hinter dem Knoten, auf derselben Seite. An der Mitte wird daraus ein Hauptast.
    @discardableResult
    mutating func addSibling(of id: UUID, text: String = "") -> UUID? {
        guard let path = path(of: id) else { return nil }
        guard let last = path.last else { return addChild(to: id, text: text) }
        var sibling = MindMapNode(text: text)
        if path.count == 1 {
            keepBranchColors()
            sibling.side = MindMapLayout.sides(of: self)[id]
            sibling.color = freshBranchColor()
        }
        self[at: Array(path.dropLast())].children.insert(sibling, at: last + 1)
        return sibling.id
    }

    /// Hauptäste ohne eigene Farbe behalten ihre jetzige, bevor sich ihre Reihenfolge ändert. Sonst färbte jedes Einfügen die folgenden um.
    private mutating func keepBranchColors() {
        for index in children.indices where children[index].color == nil { children[index].color = MindMapPalette.color(index) }
    }

    /// Die erste Farbe der Palette, die noch kein Hauptast trägt.
    private func freshBranchColor() -> BoardColor {
        let used = children.indices.map { children[$0].color ?? MindMapPalette.color($0) }
        return MindMapPalette.colors.map(\.color).first { !used.contains($0) } ?? MindMapPalette.color(children.count)
    }

    /// Mit allen Unterpunkten, die Mitte bleibt. Danach gewählt ist der vorige Nachbar, sonst der nächste, sonst der Elternknoten.
    @discardableResult
    mutating func remove(_ id: UUID) -> UUID? {
        guard let path = path(of: id), let last = path.last else { return nil }
        if path.count == 1 { keepBranchColors() }
        let parent = Array(path.dropLast())
        self[at: parent].children.remove(at: last)
        let siblings = self[at: parent].children
        return siblings.isEmpty ? self[at: parent].id : siblings[max(last - 1, 0)].id
    }

    /// Umhängen unter einen anderen Elternknoten, am Ende oder an `index`. Nicht die Mitte, nicht unter sich selbst oder die eigenen Unterpunkte.
    @discardableResult
    mutating func move(_ id: UUID, to parentID: UUID, at index: Int? = nil, side: Side? = nil) -> Bool {
        guard let path = path(of: id), let last = path.last, node(id)?.node(parentID) == nil else { return false }
        let oldParent = Array(path.dropLast())
        if self[at: oldParent].id == parentID, index == nil { return false }
        if oldParent.isEmpty || parentID == self.id { keepBranchColors() }
        var moving = self[at: path]
        // Unter einem anderen Knoten gehört ein früherer Hauptast zu dessen Ast und nimmt dessen Farbe an.
        if oldParent.isEmpty, parentID != self.id { moving.color = nil }
        self[at: oldParent].children.remove(at: last)
        guard let target = self.path(of: parentID) else { return false }
        moving.side = target.isEmpty ? side ?? MindMapLayout.lighterSide(of: self) : nil
        if target.isEmpty, moving.color == nil { moving.color = freshBranchColor() }
        self[at: target].folded = false
        let count = self[at: target].children.count
        self[at: target].children.insert(moving, at: min(index ?? count, count))
        return true
    }

    /// Einrücken wie Tab in der Gliederung: Unterpunkt des vorigen Nachbarn.
    @discardableResult
    mutating func indent(_ id: UUID) -> Bool {
        guard let path = path(of: id), let last = path.last, last > 0 else { return false }
        return move(id, to: self[at: Array(path.dropLast())].children[last - 1].id)
    }

    /// Ausrücken: hinter den Elternknoten, eine Ebene höher. Ein neuer Hauptast bleibt auf der Seite seines alten.
    @discardableResult
    mutating func outdent(_ id: UUID) -> Bool {
        guard let path = path(of: id), path.count >= 2 else { return false }
        let parent = self[at: Array(path.dropLast())]
        return move(id, to: self[at: Array(path.dropLast(2))].id, at: path[path.count - 2] + 1, side: parent.side)
    }

    /// Die Mitte klappt nicht ein, ein Knoten ohne Unterpunkte auch nicht.
    @discardableResult
    mutating func toggleFold(_ id: UUID) -> Bool {
        guard id != self.id, node(id)?.children.isEmpty == false else { return false }
        update(id) { $0.folded.toggle() }
        return true
    }

    /// Die Farbe, in der Knoten und Verbindung gezeichnet werden: die eigene, sonst die des nächsten Vorfahren, sonst die des Hauptastes.
    func branchColor(of id: UUID) -> BoardColor {
        guard let path = path(of: id), let first = path.first else { return color ?? .ink }
        var node = children[first]
        var current = node.color ?? MindMapPalette.color(first)
        for index in path.dropFirst() {
            node = node.children[index]
            if let own = node.color { current = own }
        }
        return current
    }

    // MARK: Gliederung

    struct Row: Identifiable, Hashable {
        let id: UUID
        let depth: Int
        let text: String
        let count: Int
        let folded: Bool
    }

    /// Dieselbe Mindmap als eingerückte Liste, ohne die Unterpunkte eingeklappter Äste.
    var outline: [Row] { rows(depth: 0) }

    private func rows(depth: Int) -> [Row] {
        [Row(id: id, depth: depth, text: text, count: descendants, folded: folded)] + visibleChildren.flatMap { $0.rows(depth: depth + 1) }
    }

    // MARK: Export und Import

    static func line(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }

    /// Die Mitte als Überschrift 1, die Hauptäste als Überschrift 2, alles darunter als eingerückte Liste.
    var markdown: String {
        var lines = ["# " + Self.line(text)]
        for branch in children {
            lines += ["", "## " + Self.line(branch.text)]
            lines += branch.children.flatMap { $0.listLines(level: 0, marksFolded: false) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Je Knoten eine Zeile „- Text“, zwei Leerzeichen je Ebene.
    func listLines(level: Int, marksFolded: Bool) -> [String] {
        let mark = marksFolded && folded && !children.isEmpty ? " (eingeklappt, \(descendants == 1 ? "1 Unterpunkt" : "\(descendants) Unterpunkte"))" : ""
        return [String(repeating: "  ", count: level) + "- " + Self.line(text) + mark] + children.flatMap { $0.listLines(level: level + 1, marksFolded: marksFolded) }
    }

    /// OPML 2.0, wie MindNode und Gliederungsprogramme es lesen.
    var opml: String {
        (["<?xml version=\"1.0\" encoding=\"UTF-8\"?>", "<opml version=\"2.0\">", "  <head>", "    <title>\(Self.xml(text))</title>", "  </head>", "  <body>"]
            + outlineXML(level: 2) + ["  </body>", "</opml>"]).joined(separator: "\n") + "\n"
    }

    private func outlineXML(level: Int) -> [String] {
        let pad = String(repeating: "  ", count: level), open = pad + "<outline text=\"\(Self.xml(text))\""
        guard !children.isEmpty else { return [open + "/>"] }
        return [open + ">"] + children.flatMap { $0.outlineXML(level: level + 1) } + [pad + "</outline>"]
    }

    static func xml(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "\n", with: "&#10;")
    }

    /// Eine eingerückte Liste oder Markdown, eine Zeile je Punkt. Überschriften geben die Ebene vor, darunter Einrückung (Tab gleich vier
    /// Leerzeichen); Listenzeichen wie „-“, „*“, „+“, „•“ und „1.“ fallen weg. Die obersten Punkte kommen zurück.
    static func parse(_ text: String) -> [MindMapNode] {
        var top = MindMapNode(text: "")
        var stack: [(key: Int, path: [Int])] = [(-1, [])]
        var heading = 0
        for raw in text.components(separatedBy: .newlines) {
            let expanded = raw.replacingOccurrences(of: "\t", with: "    ")
            let spaces = expanded.prefix { $0 == " " }.count
            var body = expanded.trimmingCharacters(in: .whitespaces)
            guard !body.isEmpty else { continue }
            let hashes = body.prefix { $0 == "#" }.count
            let key: Int
            if hashes > 0, body.dropFirst(hashes).first == " " {
                heading = hashes
                key = hashes * 1_000_000
                body = body.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
            } else {
                key = heading * 1_000_000 + 1000 + spaces
                body = strippedMarker(body)
            }
            while let last = stack.last, last.key >= key { stack.removeLast() }
            let parent = stack.last?.path ?? []
            top[at: parent].children.append(MindMapNode(text: body))
            stack.append((key, parent + [top[at: parent].children.count - 1]))
        }
        return top.children
    }

    private static func strippedMarker(_ line: String) -> String {
        for mark in ["- [ ] ", "- [x] ", "- ", "* ", "+ ", "• "] where line.hasPrefix(mark) { return String(line.dropFirst(mark.count)) }
        if let dot = line.firstIndex(where: { $0 == "." || $0 == ")" }), !line[..<dot].isEmpty, line[..<dot].allSatisfy(\.isNumber),
           line[line.index(after: dot)...].hasPrefix(" ") {
            return String(line[line.index(dot, offsetBy: 2)...])
        }
        return line
    }

    /// In die Mindmap: Eine Mitte ohne Äste wird zum einzigen importierten Punkt, sonst kommt alles unter den Knoten `id`.
    /// Gibt den ersten neuen Knoten zurück.
    @discardableResult
    mutating func importing(_ nodes: [MindMapNode], under id: UUID) -> UUID? {
        guard let first = nodes.first, let path = path(of: id) else { return nil }
        if path.isEmpty, children.isEmpty, nodes.count == 1 {
            self = first
            return first.id
        }
        for var node in nodes {
            if path.isEmpty {
                node.side = MindMapLayout.lighterSide(of: self)
                node.color = node.color ?? freshBranchColor()
            }
            self[at: path].children.append(node)
        }
        self[at: path].folded = false
        return first.id
    }

    /// Dieser Baum als neue Fassung von `old`, etwa wenn der Agent die ganze Gliederung neu schreibt: Punkte mit demselben Text unter demselben
    /// Elternpunkt bleiben dieselben Knoten mit Farbe und Seite. So überlebt, was jemand von Hand eingestellt hat, und `MindMapPayload.apply`
    /// hält die Hauptäste auf ihrer Seite. Eingeklapptes geht auf, sonst bliebe Neues darin verborgen.
    func replacing(_ old: MindMapNode) -> MindMapNode {
        var node = self, rest = old.children
        (node.id, node.color, node.side) = (old.id, old.color, old.side)
        node.children = children.map { child in
            guard let index = rest.firstIndex(where: { $0.text == child.text }) else { return child }
            return child.replacing(rest.remove(at: index))
        }
        return node
    }
}

/// Astfarben wie in MindNode, kräftig genug für dunkle Schrift daneben. Jede hat einen Namen, die Farbe steht nie allein.
enum MindMapPalette {
    static let colors: [(color: BoardColor, name: String)] = [
        (BoardColor(red: 0.89, green: 0.27, blue: 0.24), "Rot"),
        (BoardColor(red: 0.93, green: 0.53, blue: 0.1), "Orange"),
        (BoardColor(red: 0.3, green: 0.64, blue: 0.3), "Grün"),
        (BoardColor(red: 0.1, green: 0.6, blue: 0.66), "Türkis"),
        (BoardColor(red: 0.2, green: 0.45, blue: 0.86), "Blau"),
        (BoardColor(red: 0.55, green: 0.33, blue: 0.75), "Violett"),
        (BoardColor(red: 0.85, green: 0.3, blue: 0.56), "Pink"),
    ]

    static func color(_ branch: Int) -> BoardColor { colors[branch % colors.count].color }
}

// MARK: Layout

/// Die Lage aller sichtbaren Knoten, rein aus dem Baum. Die Mitte liegt bei (0,0), Hauptäste rechts und links, jeder Unterbaum belegt ein
/// eigenes waagerechtes Band so hoch wie er selbst: Knoten überlappen nie. Gemessen wird mit der Systemschrift wie in der Darstellung.
enum MindMapLayout {
    struct Node: Identifiable {
        let id: UUID
        let text: String
        let depth: Int
        let frame: CGRect
        let side: MindMapNode.Side
        let color: BoardColor
        /// Alle Unterpunkte, auch eingeklappte.
        let count: Int
        let folded: Bool
        var hidden: Int { folded ? count : 0 }
        /// Der Knoten samt Zähler, wenn er eingeklappt ist: so weit reicht er für Tippen, Auswahl und die Größe des Objekts.
        var extent: CGRect { hidden > 0 ? frame.union(frame.offsetBy(dx: side == .right ? MindMapLayout.badge : -MindMapLayout.badge, dy: 0)) : frame }
    }

    struct Link: Identifiable {
        let id: UUID
        let from: CGPoint
        let to: CGPoint
        let width: CGFloat
        /// Breite am Ansatz: ab Ebene 2 die des Unterstrichs des Elternknotens, von dort verjüngt sich der Ast zur eigenen Breite.
        var fromWidth: CGFloat? = nil
        let color: BoardColor
    }

    struct Result {
        let nodes: [Node]
        let links: [Link]
        /// Alles mit Rand, die Größe des Objekts.
        let bounds: CGRect

        func node(_ id: UUID) -> Node? { nodes.first { $0.id == id } }
    }

    /// Von der Außenkante eines Knotens bis zu seinen Unterpunkten, wie in MindNode. Darin sitzen der Plus-Knopf mit Luft zu beiden Seiten
    /// und der Zähler eines eingeklappten Astes.
    static let horizontalGap: CGFloat = 60
    static let margin: CGFloat = 24
    /// Der Zähler eines eingeklappten Astes steht außen vor dem Knoten, wo sonst seine Verbindung ansetzt: 6 pt Luft und sein Kreis.
    static let badge: CGFloat = 28

    static func fontSize(_ depth: Int) -> CGFloat { depth == 0 ? 20 : depth == 1 ? 17 : 15 }
    static func weight(_ depth: Int) -> UIFont.Weight { depth == 0 ? .bold : depth == 1 ? .semibold : .regular }
    static func font(_ depth: Int) -> Font { .system(size: fontSize(depth), weight: depth == 0 ? .bold : depth == 1 ? .semibold : .regular) }
    static func padding(_ depth: Int) -> CGSize { depth == 0 ? CGSize(width: 18, height: 12) : depth == 1 ? CGSize(width: 14, height: 8) : CGSize(width: 8, height: 6) }
    /// Abstand zwischen Geschwistern: Hauptäste als Gruppen weiter. Darunter so viel, dass sich die 44-pt-Ziele bei 100 % nicht überlappen.
    static func gap(_ depth: Int) -> CGFloat { depth <= 1 ? 24 : depth == 2 ? 16 : 14 }
    /// So breit wird der Text, dann bricht er um.
    static func measure(_ depth: Int) -> CGFloat { depth == 0 ? 240 : 200 }
    /// So breit ist ein Knoten auch leer: gut zu treffen, und die ersten Buchstaben lassen ihn nicht springen.
    static func minWidth(_ depth: Int) -> CGFloat { depth == 0 ? 120 : depth == 1 ? 80 : 56 }
    /// Die Verbindung zu einem Knoten dieser Ebene. Ab Ebene 2 ist der Unterstrich genauso breit, Ast und Strich sind ein Zug.
    static func lineWidth(_ depth: Int) -> CGFloat { depth <= 1 ? 4 : depth == 2 ? 3 : 2 }

    static func size(_ node: MindMapNode, depth: Int) -> CGSize {
        let pad = padding(depth), font = UIFont.systemFont(ofSize: fontSize(depth), weight: weight(depth))
        let text = (node.text.isEmpty ? " " : node.text) as NSString
        let rect = text.boundingRect(with: CGSize(width: measure(depth), height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                     attributes: [.font: font], context: nil)
        // Umgebrochen bleibt der Knoten so breit wie das Maß: Beim Tippen wird er nie schmaler, und Text und Nachbarn springen nicht zurück.
        let wrapped = rect.height > font.lineHeight * 1.5
        let width = max((wrapped ? measure(depth) : min(ceil(rect.width) + 2, measure(depth))) + 2 * pad.width, minWidth(depth))
        return CGSize(width: width, height: ceil(rect.height) + 2 * pad.height)
    }

    /// Wie hoch der Unterbaum ist: der Knoten selbst oder seine sichtbaren Unterpunkte übereinander, was höher ist.
    static func height(_ node: MindMapNode, depth: Int) -> CGFloat {
        let kids = node.visibleChildren
        return max(size(node, depth: depth).height, kids.isEmpty ? 0 : stack(kids, depth: depth + 1))
    }

    private static func stack(_ nodes: [MindMapNode], depth: Int) -> CGFloat {
        nodes.reduce(0) { $0 + height($1, depth: depth) } + gap(depth) * CGFloat(max(nodes.count - 1, 0))
    }

    /// Die Seite jedes Hauptastes. Ohne feste Seite geht ein Ast dorthin, wo bisher weniger hängt, gleich viel heißt rechts.
    static func sides(of root: MindMapNode) -> [UUID: MindMapNode.Side] { balance(root).sides }

    static func lighterSide(of root: MindMapNode) -> MindMapNode.Side {
        let load = balance(root)
        return load.right <= load.left ? .right : .left
    }

    private static func balance(_ root: MindMapNode) -> (sides: [UUID: MindMapNode.Side], right: CGFloat, left: CGFloat) {
        var sides: [UUID: MindMapNode.Side] = [:], right: CGFloat = 0, left: CGFloat = 0
        for branch in root.children {
            let side = branch.side ?? (right <= left ? .right : .left)
            let height = height(branch, depth: 1) + gap(1)
            if side == .right { right += height } else { left += height }
            sides[branch.id] = side
        }
        return (sides, right, left)
    }

    static func layout(_ root: MindMapNode) -> Result {
        var nodes: [Node] = [], links: [Link] = []
        let size = size(root, depth: 0)
        let center = Node(id: root.id, text: root.text, depth: 0, frame: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height),
                          side: .right, color: root.color ?? .ink, count: root.descendants, folded: root.folded)
        nodes.append(center)
        let sides = sides(of: root)
        for side in [MindMapNode.Side.right, .left] {
            let branches = root.visibleChildren.enumerated().filter { sides[$0.element.id] == side }
            var y = -stack(branches.map(\.element), depth: 1) / 2
            for (index, branch) in branches {
                let height = height(branch, depth: 1)
                place(branch, depth: 1, edge: side == .right ? center.frame.maxX + horizontalGap : center.frame.minX - horizontalGap, middle: y + height / 2,
                      side: side, color: branch.color ?? MindMapPalette.color(index), parent: center, nodes: &nodes, links: &links)
                y += height + gap(1)
            }
        }
        let bounds = nodes.reduce(CGRect.null) { $0.union($1.extent) }.insetBy(dx: -margin, dy: -margin)
        return Result(nodes: nodes, links: links, bounds: bounds)
    }

    private static func place(_ node: MindMapNode, depth: Int, edge: CGFloat, middle: CGFloat, side: MindMapNode.Side, color: BoardColor, parent: Node,
                              nodes: inout [Node], links: inout [Link]) {
        let size = size(node, depth: depth)
        let frame = CGRect(x: side == .right ? edge : edge - size.width, y: middle - size.height / 2, width: size.width, height: size.height)
        let placed = Node(id: node.id, text: node.text, depth: depth, frame: frame, side: side, color: color, count: node.descendants, folded: node.folded)
        nodes.append(placed)
        links.append(Link(id: node.id, from: anchor(parent, side, outgoing: true), to: anchor(placed, side, outgoing: false),
                          width: lineWidth(depth), fromWidth: parent.depth >= 2 ? lineWidth(parent.depth) : nil, color: color))
        let kids = node.visibleChildren
        var y = middle - stack(kids, depth: depth + 1) / 2
        for child in kids {
            let height = height(child, depth: depth + 1)
            place(child, depth: depth + 1, edge: side == .right ? frame.maxX + horizontalGap : frame.minX - horizontalGap, middle: y + height / 2,
                  side: side, color: child.color ?? color, parent: placed, nodes: &nodes, links: &links)
            y += height + gap(depth + 1)
        }
    }

    /// Wo eine Verbindung ansetzt: an der Seite zum Kind hin, ab Ebene 2 auf der Mittellinie des Unterstrichs wie in MindNode.
    private static func anchor(_ node: Node, _ side: MindMapNode.Side, outgoing: Bool) -> CGPoint {
        CGPoint(x: (side == .right) == outgoing ? node.frame.maxX : node.frame.minX,
                y: node.depth >= 2 ? node.frame.maxY - lineWidth(node.depth) / 2 : node.frame.midY)
    }
}

// MARK: Payload

struct MindMapPayload: BoardPayload {
    var root: MindMapNode

    var name: String { "Mindmap" }

    /// Die Größe folgt dem Layout, Strecken und Drehen gibt es nicht.
    var hidesFrameHandles: Bool { true }

    /// Für das Modell als eingerückte Liste, mit allen Ästen, eingeklappte sind markiert.
    func summary(in board: Board) -> String? {
        "Mindmap „\(MindMapNode.line(root.text))“:\n" + root.listLines(level: 0, marksFolded: true).joined(separator: "\n")
    }

    @MainActor func tapped(_ item: BoardItem, at local: CGPoint, session: BoardSession) {
        MindMapFocus.shared.node = node(at: local, in: item) ?? root.id
    }

    /// Allein gewählt, auch in einer Gruppe: Sonst fände die Leiste über der Tastatur die Mindmap nicht.
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) {
        session.selectAlone(item.id)
        session.beginEditing(item.id)
    }

    /// Ein Knotenrahmen in Objektkoordinaten, (0,0) ist die Mitte des Objekts. Hat eine Mehrfachauswahl die Mindmap gestreckt, streckt er mit.
    static func localFrame(_ frame: CGRect, layout: MindMapLayout.Result, size: CGSize) -> CGRect {
        let sx = size.width / layout.bounds.width, sy = size.height / layout.bounds.height
        return CGRect(x: (frame.minX - layout.bounds.midX) * sx, y: (frame.minY - layout.bounds.midY) * sy, width: frame.width * sx, height: frame.height * sy)
    }

    func node(at local: CGPoint, in item: BoardItem) -> UUID? {
        let layout = MindMapLayout.layout(root)
        return layout.nodes.last { Self.localFrame($0.extent, layout: layout, size: item.size).insetBy(dx: -4, dy: -4).contains(local) }?.id
    }

    static func item(_ root: MindMapNode, center: CGPoint = .zero) -> BoardItem {
        BoardItem(center: center, size: MindMapLayout.layout(root).bounds.size, style: BoardStyle(fill: nil, stroke: nil), content: .mindMap(MindMapPayload(root: root)))
    }

    /// Mindmaps von früher tragen die Größe aus einem Layout mit engeren Abständen, die Tafel zeigte sie bis zur ersten Änderung gestaucht.
    /// Beim Öffnen bekommen sie die Größe ihres Layouts, die Mitte bleibt, wo sie war. Gleichmäßig gestreckt (Mehrfachauswahl) bleibt nur,
    /// was schon mit diesem Layout gesichert wurde: Bei einer alten Mindmap lässt sich Strecken nicht vom alten Layout unterscheiden.
    static func refit(_ board: inout Board) {
        for index in board.items.indices {
            guard case .mindMap(let payload) = board.items[index].content else { continue }
            let bounds = MindMapLayout.layout(payload.root).bounds.size, size = board.items[index].size
            if abs(size.width / bounds.width - size.height / bounds.height) > 0.01 { apply(payload.root, to: &board.items[index]) }
        }
    }

    /// Ein neuer Baum ins Objekt: Größe aus dem Layout, die Mitte der Mindmap bleibt auf der Tafel, wo sie war.
    static func apply(_ root: MindMapNode, to item: inout BoardItem) {
        guard case .mindMap(let old) = item.content else { return }
        var root = root
        // Hauptäste ohne feste Seite behalten die, auf der sie gerade hängen. Sonst wechselte ein Ast die Seite, sobald ein anderer beim
        // Tippen eine Zeile dazubekommt.
        let sides = MindMapLayout.sides(of: old.root)
        for index in root.children.indices where root.children[index].side == nil { root.children[index].side = sides[root.children[index].id] }
        let before = MindMapLayout.layout(old.root), after = MindMapLayout.layout(root)
        let was = localFrame(before.nodes[0].frame, layout: before, size: item.size)
        let anchor = item.box.world(CGPoint(x: was.midX, y: was.midY))
        let offset = BoardGeometry.turned(CGPoint(x: after.nodes[0].frame.midX - after.bounds.midX, y: after.nodes[0].frame.midY - after.bounds.midY), by: item.rotation)
        item.content = .mindMap(MindMapPayload(root: root))
        item.size = after.bounds.size
        item.center = CGPoint(x: anchor.x - offset.x, y: anchor.y - offset.y)
    }
}

extension Transaction {
    /// Ein Tastendruck in einer Mindmap: Die Nachbarn gleiten, das Schreibfeld nicht, sonst liefe es dem Text hinterher.
    @Entry var mindMapTyping = false
}

/// Der Knoten, in den geschrieben wird, mit seiner Mindmap: Kopien von früher tragen dieselben Knoten-Ids.
struct MindMapEditing: Equatable {
    let item: UUID
    let node: UUID
}

/// Welcher Knoten gewählt ist. Nicht in der Payload: Ein Tipp ist kein Schritt Rückgängig.
@Observable @MainActor
final class MindMapFocus {
    static let shared = MindMapFocus()
    var node: UUID?
    /// Der Knoten, in den gerade geschrieben wird. Das Papier lässt ihn aus (`mindMapEditing`), das Schreibfeld zeichnet ihn an seiner Stelle.
    var editing: MindMapEditing?
    /// Ein Knoten wird zum Umhängen gezogen, der Finger in Fensterpunkten der Tafel.
    var drag: (id: UUID, location: CGPoint)?

    /// Der gewählte Knoten, solange er sichtbar in diesem Baum liegt, sonst die Mitte.
    func node(in root: MindMapNode) -> UUID { node.flatMap { root.isVisible($0) ? $0 : nil } ?? root.id }
}

// MARK: Bedienen

extension BoardSession {
    /// Die eine gewählte, freie Mindmap.
    var selectedMindMap: (item: BoardItem, payload: MindMapPayload)? {
        guard selection.count == 1, let item = selectedItems.first, !item.locked, case .mindMap(let payload) = item.content else { return nil }
        return (item, payload)
    }

    /// Umbauen gleitet kurz an den neuen Platz, ohne Nachfedern. Mit „Bewegung reduzieren“ steht alles sofort da.
    static func mindMapMotion(_ duration: Double) -> Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .smooth(duration: duration) }

    /// Ein Schritt Rückgängig am Baum. `body` sagt, welcher Knoten danach gewählt ist.
    func changeMindMap(_ id: UUID, _ body: (inout MindMapNode) -> UUID?) {
        withAnimation(Self.mindMapMotion(0.25)) {
            var focus: UUID?
            edit(id) { item in
                guard case .mindMap(let payload) = item.content else { return }
                var root = payload.root
                focus = body(&root)
                MindMapPayload.apply(root, to: &item)
            }
            if let focus { MindMapFocus.shared.node = focus }
        }
    }

    /// Am gewählten Knoten der gewählten Mindmap.
    func changeFocusedNode(_ body: (inout MindMapNode, UUID) -> UUID?) {
        guard let picked = selectedMindMap else { return }
        let node = MindMapFocus.shared.node(in: picked.payload.root)
        changeMindMap(picked.item.id) { body(&$0, node) }
    }

    /// Unterpunkt und Gleichrangig schreiben gleich in den neuen Knoten, wie in MindNode. Das Schreibfeld bleibt dabei offen, die Tastatur auch.
    func addMindMapChild() { addMindMapNode(sibling: false) }
    func addMindMapSibling() { addMindMapNode(sibling: true) }

    private func addMindMapNode(sibling: Bool) {
        changeFocusedNode { sibling ? $0.addSibling(of: $1) : $0.addChild(to: $1) }
        guard let picked = selectedMindMap else { return }
        beginEditing(picked.item.id)
        revealMindMapFocus()
        let root = picked.payload.root
        if let path = root.path(of: MindMapFocus.shared.node(in: root)), !path.isEmpty {
            let parent = MindMapNode.line(root[at: Array(path.dropLast())].text)
            AccessibilityNotification.Announcement(parent.isEmpty ? "Neuer Punkt" : "Neuer Punkt unter „\(parent)“").post()
        }
    }

    /// Der Falz des aufgeklappten Duo in Fensterpunkten der Tafel, nil ohne.
    var foldInView: CGRect? { fold.flatMap { fold in controller.map { $0.view.convert(fold, from: nil) } } }

    /// Wo auf der Tafel nichts darüberliegt, in ihren Fensterpunkten: ohne Leisten, Tastatur und die Zeile mit der Zoomanzeige.
    var mindMapRoom: CGRect? {
        guard let controller else { return nil }
        let open = openArea.map { controller.view.convert($0, from: nil) } ?? controller.view.bounds
        let bottom = min(open.maxY, keyboard?.minY ?? .infinity)
        return CGRect(x: open.minX, y: open.minY + 52, width: open.width, height: max(bottom - open.minY - 52, 0))
    }

    /// Ein Knotenrahmen in Fensterpunkten der Tafel, mit `extent` samt Zähler eines eingeklappten Astes.
    func viewFrame(of node: MindMapLayout.Node, in layout: MindMapLayout.Result, item: BoardItem, extent: Bool = false) -> CGRect {
        let local = MindMapPayload.localFrame(extent ? node.extent : node.frame, layout: layout, size: item.size)
        let center = BoardGeometry.view(item.box.world(CGPoint(x: local.midX, y: local.midY)), zoom: zoom, offset: offset)
        return CGRect(x: center.x - local.width * zoom / 2, y: center.y - local.height * zoom / 2, width: local.width * zoom, height: local.height * zoom)
    }

    /// Wie in MindNode bleibt der gewählte Knoten ganz zu sehen: unter der Zoomanzeige, über Tastatur und Leiste und auf einer Seite des
    /// Falzes, mit 16 pt Luft um den Rahmen der Auswahl. Wo es passt, kommen der Plus-Knopf, der Elternknoten und die Nachbarn auf
    /// derselben Seite mit in die Ansicht. Sie rückt nur so weit wie nötig und behält den Zoom. Nur zu Beginn des Schreibens
    /// (`zoomingIn`) geht sie wie in MindNode an den Knoten heran, wenn seine Schrift sonst unter 11 pt wäre.
    func revealMindMapFocus(zoomingIn: Bool = false) {
        guard let picked = selectedMindMap, let controller, var free = mindMapRoom, viewSize != .zero else { return }
        let root = picked.payload.root, layout = MindMapLayout.layout(root), id = MindMapFocus.shared.node(in: root)
        guard let node = layout.node(id) else { return }
        if zoomingIn, MindMapLayout.fontSize(node.depth) * zoom < 11 {
            let local = MindMapPayload.localFrame(node.frame, layout: layout, size: picked.item.size)
            controller.reveal(local.offsetBy(dx: picked.item.center.x, dy: picked.item.center.y).insetBy(dx: -60, dy: -60), maxZoom: 1)
        }
        // Samt Zähler: Ein eingeklappter Ast zeigt ihn außen, er gehört mit in die Ansicht.
        let frame = { (node: MindMapLayout.Node) in self.viewFrame(of: node, in: layout, item: picked.item, extent: true) }
        let own = frame(node)
        // Die Hälfte neben dem Falz, in der der Knoten liegt. Plus-Knopf und Nachbarn kommen danach nur dazu, wo sie darin Platz haben.
        if let fold = foldInView { free = Self.half(of: free, beside: fold, near: own) }
        let fits = { (area: CGRect) in area.width <= free.width && area.height <= free.height }
        // Der Rahmen der Auswahl reicht 6 pt über den Knoten hinaus.
        var target = own.insetBy(dx: -22, dy: -22)
        // Der Plus-Knopf außen mit Luft: So steht er nach dem Schreiben gleich da, und die Verbindungen zu den Unterpunkten liegen frei.
        let well = target.union(MindMapControls.wellReach(node, own, root: root).insetBy(dx: -16, dy: -16))
        if fits(well) { target = well }
        // Mit dem Elternknoten, dann den Nachbarn darüber und darunter auf derselben Seite, wenn sie mit hineinpassen: So sieht man beim
        // Schreiben, woran der Knoten hängt und wo man ist.
        if let path = root.path(of: id), !path.isEmpty {
            let siblings = root[at: Array(path.dropLast())].children.compactMap { layout.node($0.id) }.filter { $0.side == node.side }
            let neighbours = siblings.firstIndex(where: { $0.id == id }).map { index in [index - 1, index + 1].filter(siblings.indices.contains).map { frame(siblings[$0]) } } ?? []
            target = Self.widened(target, parent: layout.node(root[at: Array(path.dropLast())].id).map(frame), neighbours: neighbours, within: free)
        }
        let dx = Self.shift(target.minX, target.maxX, into: free.minX, free.maxX)
        // Beim Schreiben zeigt ein Knoten, der nicht ganz hineinpasst, sein Ende: Dort steht der Cursor, sonst läge er unter der Tastatur.
        let dy = editingID != nil && target.height > free.height ? target.maxY - free.maxY : Self.shift(target.minY, target.maxY, into: free.minY, free.maxY)
        if abs(dx) > 0.5 || abs(dy) > 0.5 { controller.pan(by: CGSize(width: dx, height: dy), animated: !UIAccessibility.isReduceMotionEnabled) }
    }

    /// Erst der Elternknoten, dann die Nachbarn darüber und darunter: jeweils nur, wenn alles samt 16 pt Luft noch in `free` passt.
    static func widened(_ target: CGRect, parent: CGRect?, neighbours: [CGRect], within free: CGRect) -> CGRect {
        let fits = { (area: CGRect) in area.width <= free.width && area.height <= free.height }
        var target = target
        if let parent, fits(target.union(parent.insetBy(dx: -16, dy: -16))) { target = target.union(parent.insetBy(dx: -16, dy: -16)) }
        let wide = neighbours.reduce(target) { $0.union($1.insetBy(dx: -16, dy: -16)) }
        return fits(wide) ? wide : target
    }

    /// Die Hälfte von `free` neben dem Falz, in der `own` liegt. Was Falz und Tastatur ganz verdecken, zählt nicht: Reicht die Tastatur
    /// in den Falz, bleibt darunter nichts, und ein Streifen mit negativer Höhe wäre nach `CGRect` sonst einer im Falz.
    static func half(of free: CGRect, beside fold: CGRect, near own: CGRect) -> CGRect {
        guard fold.intersects(free) else { return free }
        let parts = fold.height > fold.width
            ? [CGRect(x: free.minX, y: free.minY, width: max(fold.minX - free.minX, 0), height: free.height),
               CGRect(x: fold.maxX, y: free.minY, width: max(free.maxX - fold.maxX, 0), height: free.height)]
            : [CGRect(x: free.minX, y: free.minY, width: free.width, height: max(fold.minY - free.minY, 0)),
               CGRect(x: free.minX, y: fold.maxY, width: free.width, height: max(free.maxY - fold.maxY, 0))]
        let distance = { (part: CGRect) in hypot(part.midX - own.midX, part.midY - own.midY) }
        return parts.filter { $0.width > 0 && $0.height > 0 }.min { distance($0) < distance($1) } ?? free
    }

    /// Wie weit die Ansicht rücken muss, damit `low...high` in `from...to` liegt. Was nicht ganz hineinpasst, zeigt seinen Anfang.
    private static func shift(_ low: CGFloat, _ high: CGFloat, into from: CGFloat, _ to: CGFloat) -> CGFloat {
        high - low > to - from || low < from ? low - from : max(high - to, 0)
    }

    func toggleMindMapFold() { changeFocusedNode { root, id in root.toggleFold(id) ? id : nil } }
    /// Beim Schreiben erst beenden: Sonst spränge das Schreibfeld in den Nachbarn und markierte dessen Text.
    func deleteMindMapNode() {
        if editingID != nil { endEditing() }
        changeFocusedNode { $0.remove($1) }
    }
    func setMindMapColor(_ color: BoardColor?) { changeFocusedNode { root, id in root.update(id) { $0.color = color }; return id } }

    /// Tippen: auf der Platte, ein Schritt Rückgängig erst mit `endEditing` oder `commit`. Die Nachbarn rücken kurz gleitend nach, das
    /// Schreibfeld steht immer genau am Text, und die Ansicht folgt dem Knoten.
    func setMindMapText(_ itemID: UUID, node: UUID, _ text: String) {
        var typing = Transaction(animation: Self.mindMapMotion(0.15))
        typing.mindMapTyping = true
        withTransaction(typing) {
            previewEdit(itemID) { item in
                guard case .mindMap(let payload) = item.content else { return }
                var root = payload.root
                root.update(node) { $0.text = text }
                MindMapPayload.apply(root, to: &item)
            }
        }
        if editingID == itemID { revealMindMapFocus() }
    }

    /// „Hinzufügen“, „Mindmap“: nur die Mitte, gleich zum Schreiben offen. Nicht auf eine andere Mindmap, zwei übereinander sähen aus wie
    /// eine mit falschem Rahmen: dann darunter.
    func addMindMap() {
        let item = MindMapPayload.item(.starter), start = center ?? .zero
        let maps = board.items.filter { if case .mindMap = $0.content { true } else { false } }.map { BoardGeometry.bounds($0.box) }
        var spot = CGRect(x: start.x - item.size.width / 2, y: start.y - item.size.height / 2, width: item.size.width, height: item.size.height)
        while let map = maps.first(where: { $0.intersects(spot) }) { spot.origin.y = map.maxY + 24 }
        let id = add(item.content, size: item.size, style: item.style, at: CGPoint(x: spot.midX, y: spot.midY))
        MindMapFocus.shared.node = nil
        beginEditing(id)
    }

    /// Beim Schreiben erst beenden: Das Feld hinter dem Blatt schriebe sonst seinen alten Text über eine Änderung in der Gliederung.
    func presentMindMapOutline(_ itemID: UUID) {
        if editingID != nil { endEditing() }
        present("gliederung") { MindMapOutlineSheet(itemID: itemID, session: self) }
    }

    func presentMindMapExport(_ itemID: UUID, _ format: MindMapExportView.Format) {
        if editingID != nil { endEditing() }
        present("mindmap-export") {
            NavigationStack {
                MindMapExportView(itemID: itemID, session: self, format: format)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { self.dismissSheet() } } }
            }
        }
    }
}

/// Die Einträge fürs Kontextmenü. Einhängen in `BoardContextMenu.entries(for:)` vor den anderen Abschnitten:
/// `sections.insert(MindMapMenu.entries(for: session), at: 0)`. Leer, wenn keine einzelne freie Mindmap gewählt ist.
@MainActor
enum MindMapMenu {
    static func entries(for session: BoardSession) -> [BoardMenuEntry] {
        guard let picked = session.selectedMindMap else { return [] }
        let root = picked.payload.root, id = MindMapFocus.shared.node(in: root), itemID = picked.item.id
        var entries = [BoardMenuEntry(title: "Unterpunkt", symbol: "plus.circle", run: { session.addMindMapChild() })]
        if id != root.id {
            entries.append(BoardMenuEntry(title: "Gleichrangig", symbol: "rectangle.stack.badge.plus", run: { session.addMindMapSibling() }))
            if let node = root.node(id), !node.children.isEmpty {
                entries.append(BoardMenuEntry(title: node.folded ? "Ausklappen" : "Einklappen", symbol: node.folded ? "chevron.right.circle" : "chevron.down.circle",
                                              run: { session.toggleMindMapFold() }))
            }
        }
        let current = root.branchColor(of: id)
        entries.append(BoardMenuEntry(title: "Astfarbe", symbol: "paintpalette", children: MindMapPalette.colors.map { swatch in
            BoardMenuEntry(title: String(localized: String.LocalizationValue(swatch.name)), swatch: swatch.color, checked: current == swatch.color, run: { session.setMindMapColor(swatch.color) })
        }))
        entries.append(BoardMenuEntry(title: "Gliederung", symbol: "list.bullet.indent", run: { session.presentMindMapOutline(itemID) }))
        entries.append(BoardMenuEntry(title: "Exportieren", symbol: "square.and.arrow.up", children: MindMapExportView.Format.allCases.map { format in
            BoardMenuEntry(title: format.rawValue, run: { session.presentMindMapExport(itemID, format) })
        }))
        if id != root.id {
            entries.append(BoardMenuEntry(title: "Punkt löschen", symbol: "trash", destructive: true, run: { session.deleteMindMapNode() }))
        }
        return entries
    }
}

/// Dieselben Einträge in „Mehr“, solange eine Mindmap gewählt ist. Am Knoten selbst sitzt nur der Plus-Knopf.
struct MindMapMenuEntries: View {
    let session: BoardSession

    var body: some View {
        let entries = MindMapMenu.entries(for: session)
        if !entries.isEmpty { Section { BoardMenuView(entries: entries) } }
    }
}

// MARK: Darstellung

struct MindMapItemView: View {
    let payload: MindMapPayload
    let size: CGSize
    let item: UUID
    @Environment(\.mindMapEditing) private var editing
    @Environment(\.boardDark) private var dark

    var body: some View {
        let layout = MindMapLayout.layout(payload.root), bounds = layout.bounds
        ZStack(alignment: .topLeading) {
            ForEach(layout.links) { link in
                MindMapBranch(from: CGPoint(x: link.from.x - bounds.minX, y: link.from.y - bounds.minY), to: CGPoint(x: link.to.x - bounds.minX, y: link.to.y - bounds.minY),
                              fromWidth: link.fromWidth ?? link.width, toWidth: link.width)
                    .fill(link.color.onPaper(dark: dark))
            }
            ForEach(layout.nodes) { node in
                MindMapNodeView(node: node)
                    .frame(width: node.frame.width, height: node.frame.height)
                    .opacity(editing == MindMapEditing(item: item, node: node.id) ? 0 : 1)
                    .position(x: node.frame.midX - bounds.minX, y: node.frame.midY - bounds.minY)
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
        .scaleEffect(x: size.width / bounds.width, y: size.height / bounds.height, anchor: .topLeading)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// Eine Verbindung als weiche Kurve, MindNodes „Rounded“. Ihre Enden gleiten mit, wenn die Knoten umziehen.
struct MindMapBranch: Shape {
    var from: CGPoint
    var to: CGPoint
    var fromWidth: CGFloat
    var toWidth: CGFloat

    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { AnimatablePair(from.animatableData, to.animatableData) }
        set { (from.animatableData, to.animatableData) = (newValue.first, newValue.second) }
    }

    /// Gefülltes Band statt Strich, damit die Breite vom Eltern-Unterstrich zum Kind hin stetig abnimmt.
    func path(in rect: CGRect) -> Path {
        let middle = (from.x + to.x) / 2
        let c1 = CGPoint(x: middle, y: from.y), c2 = CGPoint(x: middle, y: to.y)
        let steps = 24
        var upper: [CGPoint] = [], lower: [CGPoint] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps), u = 1 - t
            let point = CGPoint(x: u * u * u * from.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * to.x,
                                y: u * u * u * from.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * to.y)
            let slope = CGPoint(x: 3 * u * u * (c1.x - from.x) + 6 * u * t * (c2.x - c1.x) + 3 * t * t * (to.x - c2.x),
                                y: 3 * u * u * (c1.y - from.y) + 6 * u * t * (c2.y - c1.y) + 3 * t * t * (to.y - c2.y))
            let length = max(hypot(slope.x, slope.y), 0.0001)
            let half = (fromWidth + (toWidth - fromWidth) * t) / 2
            upper.append(CGPoint(x: point.x - slope.y / length * half, y: point.y + slope.x / length * half))
            lower.append(CGPoint(x: point.x + slope.y / length * half, y: point.y - slope.x / length * half))
        }
        var path = Path()
        path.addLines(upper + lower.reversed())
        path.closeSubpath()
        // Runde Enden wie beim Strich.
        path.addEllipse(in: CGRect(x: from.x - fromWidth / 2, y: from.y - fromWidth / 2, width: fromWidth, height: fromWidth))
        path.addEllipse(in: CGRect(x: to.x - toWidth / 2, y: to.y - toWidth / 2, width: toWidth, height: toWidth))
        return path
    }
}

/// Mitte als Rahmen in Weiß, Hauptäste getönt in ihrer Farbe, darunter Text auf einem Unterstrich. Eingeklappt: der Zähler außen.
struct MindMapNodeView: View {
    let node: MindMapLayout.Node

    var body: some View {
        let pad = MindMapLayout.padding(node.depth)
        Text(node.text)
            .font(MindMapLayout.font(node.depth))
            .foregroundStyle(BoardColor.ink.color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, pad.width)
            .padding(.vertical, pad.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { MindMapNodeShape(depth: node.depth, color: node.color) }
            .overlay { Self.counter(node) }
    }

    /// Der Zähler eines eingeklappten Astes außen vor dem Knoten, auf der Seite seiner Unterpunkte und mittig wie der Plus-Knopf. Der
    /// Knoten bleibt so breit wie sein Text. Das Schreibfeld zeigt ihn an derselben Stelle.
    @ViewBuilder static func counter(_ node: MindMapLayout.Node) -> some View {
        if node.hidden > 0 {
            let right = node.side == .right
            Text("\(node.hidden)")
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(BoardColor.ink.color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(3)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.white).overlay(Circle().strokeBorder(node.color.color, lineWidth: 2)))
                .offset(x: right ? MindMapLayout.badge : -MindMapLayout.badge)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: right ? .trailing : .leading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Die Form eines Knotens, auf dem Papier und unter dem Schreibfeld dieselbe.
struct MindMapNodeShape: View {
    let depth: Int
    let color: BoardColor

    static func radius(_ depth: Int) -> CGFloat { depth == 0 ? 14 : depth == 1 ? 10 : 4 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius(depth))
        switch depth {
        case 0:
            shape.fill(.white).overlay(shape.stroke(color.color, lineWidth: 3))
        case 1:
            shape.fill(.white).overlay(shape.fill(color.color.opacity(0.16))).overlay(shape.stroke(color.color, lineWidth: 2))
        default:
            shape.fill(.white.opacity(0.85)).overlay(alignment: .bottom) { Rectangle().fill(color.color).frame(height: MindMapLayout.lineWidth(depth)) }
        }
    }
}

// MARK: Bedienen am Knoten

/// Über der Fläche: Jeder Knoten jeder sichtbaren Mindmap ist ein Element für VoiceOver. Bei der gewählten Mindmap nehmen die Knoten auch
/// Finger an: Tippen wählt einen Knoten, ein zweiter Tipp schreibt hinein, Ziehen hängt ihn an einen anderen Knoten (die Mitte verschiebt
/// die ganze Mindmap). Am gewählten Knoten sitzt wie in MindNode nur der Plus-Knopf für einen Unterpunkt. Alles andere steht in „Mehr“,
/// im Kontextmenü und beim Schreiben über der Tastatur, so liegt nie etwas auf einem Knoten.
struct MindMapLayer: View {
    let session: BoardSession

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            if session.mode == .normal {
                let selected = session.selectedMindMap?.item.id
                ForEach(session.visibleItems.filter { if case .mindMap = $0.content { !$0.locked } else { false } }) { item in
                    if case .mindMap(let payload) = item.content {
                        MindMapControls(item: item, payload: payload, session: session, active: item.id == selected)
                    }
                }
            }
        }
    }
}

private struct MindMapControls: View {
    static let accent = Color(.sRGB, red: 0, green: 0, blue: 0.6)
    let item: BoardItem
    let payload: MindMapPayload
    let session: BoardSession
    let active: Bool

    private var focus: MindMapFocus { .shared }

    var body: some View {
        let layout = MindMapLayout.layout(payload.root)
        let focused = active ? focus.node(in: payload.root) : nil
        let editing = session.editingID == item.id
        ZStack(alignment: .topLeading) {
            ForEach(layout.nodes) { node in
                target(node, layout: layout, focused: node.id == focused, editing: editing)
            }
            if active, !editing, let id = focused, let node = layout.node(id) {
                well(node, layout: layout)
            }
            if active, let drag = focus.drag, let node = layout.node(drag.id) {
                Text(node.text.isEmpty ? " " : node.text)
                    .font(.body)
                    .foregroundStyle(BoardColor.ink.color)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white)).overlay(Capsule().stroke(Self.accent, lineWidth: 2))
                    .position(drag.location)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func viewFrame(_ node: MindMapLayout.Node, _ layout: MindMapLayout.Result, extent: Bool = false) -> CGRect {
        session.viewFrame(of: node, in: layout, item: item, extent: extent)
    }

    private func target(_ node: MindMapLayout.Node, layout: MindMapLayout.Result, focused: Bool, editing: Bool) -> some View {
        let frame = viewFrame(node, layout), ring = MindMapNodeShape.radius(node.depth) * session.zoom + 5
        let outline = viewFrame(node, layout, extent: true)
        // Fast durchsichtig statt `Color.clear`: Das wäre für VoiceOver kein Element.
        let hit = Rectangle().fill(Color.white.opacity(0.001))
            .frame(width: max(frame.width, 44), height: max(frame.height, 44))
            .contentShape(Rectangle())
            .overlay {
                // Ein Rahmen in der Form des Knotens, 5 pt außen, so bleibt Luft zum Rand des Knotens. Um den Zähler eines eingeklappten
                // Astes geht er mit herum, sonst berührte er ihn bei kleinem Zoom. Beim Schreiben zeichnet ihn das Schreibfeld.
                if focused, !editing {
                    RoundedRectangle(cornerRadius: ring).stroke(Self.accent, lineWidth: 2)
                        .frame(width: outline.width + 10, height: outline.height + 10)
                        .offset(x: outline.midX - frame.midX)
                        .allowsHitTesting(false)
                }
            }
            // Ein Tipp gilt dem Knoten am Finger, nicht dem zuletzt gezeichneten Ziel: Bei kleinem Zoom überlappen sich die 44-pt-Ziele.
            .onTapGesture(coordinateSpace: .named(BoardHandleLayer.space)) { location in tap(nearest(location, layout) ?? node) }
            .gesture(drag(node, layout: layout))
            .allowsHitTesting(active)
        return spoken(hit, node, focused: focused).position(x: frame.midX, y: frame.midY)
    }

    private func spoken(_ view: some View, _ node: MindMapLayout.Node, focused: Bool) -> some View {
        view
            .accessibilityElement()
            .accessibilityLabel(node.text.isEmpty ? "Leerer Knoten" : node.text)
            .accessibilityValue(spoken(node, focused: focused))
            .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { tap(node) }
            .accessibilityAction(named: "Unterpunkt") { pick(node); session.addMindMapChild() }
            .accessibilityAction(named: "Gleichrangig") { pick(node); session.addMindMapSibling() }
            .accessibilityAction(named: node.folded ? "Ausklappen" : "Einklappen") { pick(node); session.toggleMindMapFold() }
            .accessibilityAction(named: "Text bearbeiten") { pick(node); session.beginEditing(item.id) }
            .accessibilityAction(named: "Löschen") { pick(node); session.deleteMindMapNode() }
    }

    /// Der Knoten unter dem Finger, sonst der nächste.
    private func nearest(_ point: CGPoint, _ layout: MindMapLayout.Result) -> MindMapLayout.Node? {
        func distance(_ node: MindMapLayout.Node) -> CGFloat {
            let frame = viewFrame(node, layout)
            return hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return layout.nodes.min { distance($0) < distance($1) }
    }

    /// „Ebene 2, eingeklappt, 3 Unterpunkte, gewählt“.
    private func spoken(_ node: MindMapLayout.Node, focused: Bool) -> String {
        var parts = [node.depth == 0 ? "Mitte" : "Ebene \(node.depth)"]
        if node.count > 0 { parts.append((node.folded ? "eingeklappt, " : "") + (node.count == 1 ? "1 Unterpunkt" : "\(node.count) Unterpunkte")) }
        if focused { parts.append("gewählt") }
        return parts.joined(separator: ", ")
    }

    /// Wählt Mindmap und Knoten, auch für VoiceOver, wo die Mindmap noch nicht gewählt ist. Die Mindmap allein, auch in einer Gruppe:
    /// Mit der Gruppe fände die Leiste über der Tastatur ihre Mindmap nicht.
    private func pick(_ node: MindMapLayout.Node) {
        if session.editingID != nil { session.endEditing() }
        session.selectAlone(item.id)
        focus.node = node.id
    }

    private func tap(_ node: MindMapLayout.Node) {
        let again = active && focus.node(in: payload.root) == node.id && session.editingID == nil
        pick(node)
        if again { session.beginEditing(item.id) }
    }

    private func drag(_ node: MindMapLayout.Node, layout: MindMapLayout.Result) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named(BoardHandleLayer.space))
            .onChanged { value in
                // Erst das Schreiben beenden, sonst wanderte das Schreibfeld danach in den umgehängten Knoten.
                if session.editingID != nil { session.endEditing() }
                if node.depth == 0 {
                    session.previewMove(by: CGSize(width: value.translation.width / session.zoom, height: value.translation.height / session.zoom))
                } else {
                    focus.drag = (node.id, value.location)
                }
            }
            .onEnded { value in
                guard node.depth > 0 else { return session.commit() }
                focus.drag = nil
                guard let target = layout.nodes.last(where: { $0.id != node.id && viewFrame($0, layout).contains(value.location) }) else { return }
                session.changeMindMap(item.id) { $0.move(node.id, to: target.id) ? node.id : nil }
            }
    }

    /// Wo das 44-pt-Ziel des Plus-Knopfes liegt, in Fensterpunkten: auf der Seite, wo der neue Unterpunkt erscheint, mittig neben dem
    /// Knoten samt Zähler (`frame` mit `extent`), sein Kreis mit 12 pt Luft. Die Ansicht hält diesen Platz beim Schreiben frei. Ab Ebene 2
    /// mit Absicht mittig und nicht auf dem Unterstrich: Dort reichte das Ziel bis an einen breiteren Nachbarn darunter, und er fehlte.
    static func wellReach(_ node: MindMapLayout.Node, _ frame: CGRect, root: MindMapNode) -> CGRect {
        let right = (node.depth == 0 ? MindMapLayout.lighterSide(of: root) : node.side) == .right
        return CGRect(x: right ? frame.maxX + 5 : frame.minX - 49, y: frame.midY - 22, width: 44, height: 44)
    }

    /// Der Plus-Knopf, MindNodes „node well“. Läge sein Ziel auf einem anderen Knoten, im Falz oder unter einer Leiste, etwa bei kleinem
    /// Zoom oder am Rand, fehlt er. Dann bleiben „Mehr“, das Kontextmenü, der zweite Tipp zum Schreiben und dort die Leiste über der Tastatur.
    @ViewBuilder private func well(_ node: MindMapLayout.Node, layout: MindMapLayout.Result) -> some View {
        let reach = Self.wellReach(node, viewFrame(node, layout, extent: true), root: payload.root)
        let blocked = layout.nodes.contains { $0.id != node.id && viewFrame($0, layout, extent: true).intersects(reach) } || session.foldInView?.intersects(reach) == true
            || session.mindMapRoom?.contains(reach) == false
        if !blocked {
            Button { session.addMindMapChild() } label: {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Self.accent))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Unterpunkt hinzufügen")
            .position(x: reach.midX, y: reach.midY)
        }
    }
}

/// Schreiben im Knoten selbst, wie in MindNode: Das Feld hat Rahmen, Form, Schrift und Innenabstand des Knotens, das Papier lässt ihn so
/// lange aus. Er wächst mit dem Text bis zum Maß und bricht dann um, die Nachbarn rücken nach. Zeilenschalter, Esc und „Fertig“ beenden
/// das Schreiben, Tab legt einen Unterpunkt an, Umschalt-Tab rückt aus. „Gleichrangig“ und „Unterpunkt“ über der Tastatur schreiben gleich
/// im neuen Knoten weiter, die Tastatur bleibt dabei stehen.
struct MindMapItemEditor: View {
    let item: BoardItem
    let session: BoardSession
    @FocusState private var typing: Bool
    /// VoiceOver springt mit ins Feld, auch wenn „Gleichrangig“ oder „Unterpunkt“ dasselbe Feld an einen neuen Knoten setzt.
    @AccessibilityFocusState private var spoken: Bool
    /// Der Text gehört beim Tippen dem Feld, wie in `TextItemEditor`. Las es ihn aus der Tafel zurück, überschrieb ein alter Stand bei
    /// schnellem Tippen die letzten Zeichen.
    @State private var draft = ""

    var body: some View {
        if let live = session.board.item(item.id), case .mindMap(let payload) = live.content {
            let layout = MindMapLayout.layout(payload.root), id = MindMapFocus.shared.node(in: payload.root)
            if let node = layout.node(id) {
                let local = MindMapPayload.localFrame(node.frame, layout: layout, size: live.size)
                let pad = MindMapLayout.padding(node.depth)
                // Der Text des Elternknotens für VoiceOver, nil an der Mitte und unter einem leeren Knoten.
                let parent = payload.root.path(of: id).flatMap { $0.isEmpty ? nil : MindMapNode.line(payload.root[at: Array($0.dropLast())].text) }.flatMap { $0.isEmpty ? nil : $0 }
                // Ohne Platzhalter wie in MindNode: Im mehrzeiligen Feld stünde der Cursor mitten darin.
                TextField("", text: $draft, axis: .vertical)
                    .font(MindMapLayout.font(node.depth))
                    .foregroundStyle(BoardColor.ink.color)
                    .multilineTextAlignment(.center)
                    .submitLabel(.done)
                    .padding(.horizontal, pad.width)
                    .padding(.vertical, pad.height)
                    .frame(width: local.width, height: local.height)
                    .background { MindMapNodeShape(depth: node.depth, color: node.color) }
                    // Eingeklappt steht der Zähler außen wie auf dem Papier, im Feld bleibt nur der Text.
                    .overlay { MindMapNodeView.counter(node) }
                    .overlay {
                        // Der Rahmen der Auswahl wie am gewählten Knoten, auf dem Schirm 2 pt breit und 5 pt außen, um einen Zähler mit herum.
                        // Hier gleitet er mit dem Feld.
                        let out = 5 / session.zoom
                        RoundedRectangle(cornerRadius: MindMapNodeShape.radius(node.depth) + out).stroke(MindMapControls.accent, lineWidth: 2 / session.zoom)
                            .padding(-out)
                            .padding(node.side == .left ? .leading : .trailing, node.hidden > 0 ? -MindMapLayout.badge : 0)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    .position(x: local.midX + live.size.width / 2, y: local.midY + live.size.height / 2)
                    .focused($typing)
                    .accessibilityFocused($spoken)
                    // Gleich beim Wechsel, nicht erst in `task`: Sonst zeigte das Feld einen Augenblick den Text des vorigen Knotens.
                    .onChange(of: id, initial: true) {
                        draft = payload.root.node(id)?.text ?? ""
                        MindMapFocus.shared.editing = MindMapEditing(item: item.id, node: id)
                    }
                    .task(id: id) {
                        let text = payload.root.node(id)?.text ?? ""
                        typing = true
                        spoken = true
                        session.revealMindMapFocus(zoomingIn: true)
                        // Wie in MindNode ist vorhandener Text markiert, Tippen ersetzt ihn. Erst nach dem Fokus, der setzt den Cursor ans Ende;
                        // wann das Feld ihn hat, meldet es nicht, darum ein zweites Mal etwas später, aber nur, wenn das Feld den ersten
                        // Versuch nicht bekam: Sonst markierte es alles neu, nachdem man den Cursor gesetzt hat. Das Feld markiert selbst:
                        // `TextSelection` verfehlte im mehrzeiligen Feld bei Umlauten die Grenzen („Kühlung“ blieb unmarkiert, im Simulator gemessen).
                        for wait in [150, 450] {
                            try? await Task.sleep(for: .milliseconds(wait))
                            guard !Task.isCancelled, !text.isEmpty, draft == text else { break }
                            if UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) { break }
                        }
                    }
                    .onDisappear { if MindMapFocus.shared.editing?.node == id { MindMapFocus.shared.editing = nil } }
                    .onChange(of: draft) { old, new in
                        // Steht schon so im Knoten, etwa gleich nach dem Wechsel an einen anderen Knoten, gibt es nichts zu tun.
                        guard new != payload.root.node(id)?.text else { return }
                        if let text = Self.textAfterReturn(old, new) {
                            finish(id, text)
                        } else if new.contains(where: \.isNewline) {
                            draft = String(new.map { $0.isNewline ? " " : $0 })
                        } else {
                            session.setMindMapText(item.id, node: id, new)
                        }
                    }
                    .onSubmit { finish(id, draft) }
                    .onKeyPress(keys: [.return, .tab, .escape], phases: .down) { press in key(press, id: id, depth: node.depth) }
                    .environment(\.colorScheme, .light)
                    .dynamicTypeSize(.large) // Die Schrift gehört zum Objekt und zoomt mit, wie in Tabellenzellen.
                    .accessibilityLabel(node.depth == 0 ? "Mitte" : "Ebene \(node.depth)" + (parent.map { ", unter „\($0)“" } ?? ""))
                    .toolbar {
                        ToolbarItemGroup(placement: .keyboard) {
                            if node.depth > 0 { Button("Gleichrangig") { session.addMindMapSibling() } }
                            Button("Unterpunkt") { session.addMindMapChild() }
                            Spacer()
                            Button("Fertig") { finish(id, draft) }.fontWeight(.semibold)
                        }
                    }
            }
        }
    }

    private func finish(_ id: UUID, _ text: String) {
        session.setMindMapText(item.id, node: id, text)
        session.endEditing()
    }

    /// Der Zeilenschalter der Bildschirmtastatur kommt im mehrzeiligen Feld als Zeichen an. Ein einzelner neuer beendet das Schreiben,
    /// das Ergebnis ist der Text, der bleibt. Hat er eine Markierung ersetzt, etwa den beim Start markierten Text, stehen davor und dahinter
    /// noch Anfang und Ende des alten: Dann bleibt der alte ganz. Sonst gilt, was jetzt dasteht, auch eine Korrektur, die mitkam.
    /// nil, wenn kein neuer dazukam oder mehrere eingefügt wurden; die werden zu Leerzeichen.
    /// shortcut: Eingefügter Text mit genau einem Zeilenschalter beendet auch und verliert ihn, erst trennen, wenn das jemand braucht.
    static func textAfterReturn(_ old: String, _ new: String) -> String? {
        guard !old.contains(where: \.isNewline), new.filter(\.isNewline).count == 1, let cut = new.firstIndex(where: \.isNewline) else { return nil }
        let before = new[..<cut], after = new[new.index(after: cut)...]
        let replaced = old.hasPrefix(before) && old.hasSuffix(after) && before.count + after.count < old.count
        return replaced ? old : String(before + after)
    }

    /// Mit Tastatur wie in MindNode: Zeilenschalter und Esc beenden, Tab legt einen Unterpunkt an, Umschalt-Tab rückt aus.
    private func key(_ press: KeyPress, id: UUID, depth: Int) -> KeyPress.Result {
        switch press.key {
        case .tab where press.modifiers.contains(.shift):
            if depth >= 2 {
                session.changeMindMap(item.id) { $0.outdent(id) ? id : nil }
                session.revealMindMapFocus()
            }
        case .tab: session.addMindMapChild()
        case .escape: session.endEditing()
        default: finish(id, draft)
        }
        return .handled
    }
}

// MARK: Gliederung

/// Dieselbe Mindmap als Liste. Jede Änderung geht an die Payload, die Tafel zeigt sie sofort.
struct MindMapOutlineSheet: View {
    let itemID: UUID
    let session: BoardSession

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { MindMapExportView(itemID: itemID, session: session, format: .markdown) } label: { Label("Exportieren", systemImage: "square.and.arrow.up") }
                    NavigationLink { MindMapImportView(itemID: itemID, session: session) } label: { Label("Liste einfügen", systemImage: "text.badge.plus") }
                }
                Section { MindMapOutlineRows(itemID: itemID, session: session) }
            }
            .navigationTitle("Gliederung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", systemImage: "checkmark") { session.commit(); session.dismissSheet() }
                }
            }
        }
        .onDisappear { session.commit() }
    }
}

/// Die Zeilen der Gliederung, auch im Format-Blatt. Einrücken und Ausrücken hängen um wie Tab und Umschalt-Tab.
struct MindMapOutlineRows: View {
    let itemID: UUID
    let session: BoardSession

    var body: some View {
        if case .mindMap(let payload) = session.board.item(itemID)?.content {
            ForEach(payload.root.outline) { row in
                line(row, root: payload.root)
            }
        }
    }

    private func line(_ row: MindMapNode.Row, root: MindMapNode) -> some View {
        HStack(spacing: 4) {
            if row.depth > 0, row.count > 0 {
                Button {
                    change { $0.toggleFold(row.id) ? row.id : nil }
                } label: {
                    Image(systemName: row.folded ? "chevron.right" : "chevron.down").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(row.folded ? "Ausklappen" : "Einklappen")
                .accessibilityValue(row.folded ? "\(row.count) Unterpunkte verborgen" : "")
            } else {
                Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
            }
            TextField(row.depth == 0 ? "Thema" : "Punkt", text: Binding(
                get: { root.node(row.id)?.text ?? "" },
                set: { session.setMindMapText(itemID, node: row.id, $0) }))
                .font(row.depth == 0 ? .headline : .body)
                .onSubmit { session.commit() }
                .accessibilityLabel(row.depth == 0 ? "Mitte" : "Ebene \(row.depth)")
            if row.folded, row.count > 0 {
                Text("\(row.count)").font(.footnote).monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Menu { actions(row) } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Aktionen")
        }
        .padding(.leading, CGFloat(min(row.depth, 6)) * 14)
        .swipeActions {
            if row.depth > 0 { Button("Löschen", systemImage: "trash", role: .destructive) { change { $0.remove(row.id) } } }
        }
    }

    @ViewBuilder private func actions(_ row: MindMapNode.Row) -> some View {
        Button("Unterpunkt", systemImage: "plus.circle") { change { $0.addChild(to: row.id, text: "Neuer Punkt") } }
        if row.depth > 0 {
            Button("Gleichrangig", systemImage: "rectangle.stack.badge.plus") { change { $0.addSibling(of: row.id, text: "Neuer Punkt") } }
            Button("Einrücken", systemImage: "increase.indent") { change { $0.indent(row.id) ? row.id : nil } }
            Button("Ausrücken", systemImage: "decrease.indent") { change { $0.outdent(row.id) ? row.id : nil } }
            Button("Löschen", systemImage: "trash", role: .destructive) { change { $0.remove(row.id) } }
        }
    }

    private func change(_ body: (inout MindMapNode) -> UUID?) { session.changeMindMap(itemID, body) }
}

// MARK: Export und Import

struct MindMapExportView: View {
    enum Format: String, CaseIterable { case markdown = "Markdown", opml = "OPML" }

    let itemID: UUID
    let session: BoardSession
    @State private var format: Format

    init(itemID: UUID, session: BoardSession, format: Format) {
        self.itemID = itemID
        self.session = session
        _format = State(initialValue: format)
    }

    var body: some View {
        Form {
            if case .mindMap(let payload) = session.board.item(itemID)?.content {
                let text = format == .markdown ? payload.root.markdown : payload.root.opml
                Picker("Format", selection: $format) {
                    ForEach(Format.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Section {
                    ShareLink(item: Self.file(text, title: payload.root.text, format: format)) { Label("Teilen", systemImage: "square.and.arrow.up") }
                    Button("Kopieren", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                }
                Section("Vorschau") {
                    Text(text).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Exportieren")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Die Datei zum Teilen, benannt nach der Mitte. shortcut: wird bei jedem Zeichnen neu geschrieben, klein genug, dass es nicht zählt.
    static func file(_ text: String, title: String, format: Format) -> URL {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/:\\\n")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appending(path: (name.isEmpty ? "Mindmap" : name) + (format == .markdown ? ".md" : ".opml"))
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// Eine eingerückte Liste oder Markdown unter den gewählten Knoten. Eine Mindmap, die nur ihre Mitte hat, wird zur eingefügten Liste.
struct MindMapImportView: View {
    let itemID: UUID
    let session: BoardSession
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 180)
                    .accessibilityLabel("Liste")
            } footer: {
                Text("Eine Zeile je Punkt. Einrückung, Listenzeichen wie „-“ oder „1.“ und Markdown-Überschriften geben die Ebene vor.")
            }
            Button("Einfügen", systemImage: "text.badge.plus") {
                let nodes = MindMapNode.parse(text)
                session.changeMindMap(itemID) { root in root.importing(nodes, under: MindMapFocus.shared.node(in: root)) }
                dismiss()
            }
            .disabled(MindMapNode.parse(text).isEmpty)
        }
        .navigationTitle("Liste einfügen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
