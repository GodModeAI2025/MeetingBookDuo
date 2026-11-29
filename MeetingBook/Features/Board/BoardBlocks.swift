import SwiftUI

// Bausteine nach den Einsatzbereichen von miro.com/de/templates: die Elemente, aus denen Miros Vorlagen bestehen, nicht die Vorlagen.
// Bereiche, Namen und Reihenfolge folgen Miro, ein Baustein darf in mehreren stehen. Platzhalter sind generisch („Spalte 1“), nie Miro-Texte.
// Eine Struktur kommt über `BoardSession.insert` als eine Gruppe in die Mitte der Ansicht und ist danach frei bearbeitbar:
// Doppeltipp schreibt in ein Feld, ein zweiter Tipp wählt ein Mitglied allein, „Gruppe auflösen“ trennt sie.
// Spalten, Zeilen und die Folie sind Rahmen (`FramePayload`): Was man hineinlegt, wandert mit. Das Raster und die Matrix bleiben eine Gruppe aus Feldern.

extension ShapeLibrary {
    /// Die acht Einsatzbereiche, wörtlich und in Miros Reihenfolge.
    static let areas: [Category] = [
        Category(name: "Meetings & Workshops", entries: [Blocks.note, Blocks.columns, Blocks.grid, Blocks.votes, Blocks.star, Blocks.thumb, Blocks.heart, Blocks.check]),
        Category(name: "Ideenfindung & Brainstorming", entries: [Blocks.mindNode, Blocks.note, Blocks.cluster, Blocks.circleMap, Blocks.bubbleMap]),
        Category(name: "Agile", entries: [Blocks.columns, Blocks.lanes, Blocks.task, Blocks.note, Blocks.votes]),
        Category(name: "Research & Design", entries: [Blocks.grid, Blocks.journey, Blocks.matrix, Blocks.persona, Blocks.note, Blocks.star]),
        Category(name: "Strategie & Planung", entries: [Blocks.matrix, Blocks.grid, Blocks.timeline, Blocks.tree, Blocks.lanes]),
        Category(name: "Diagramme & Abbildungen", parts: [
            Part(title: "Flussdiagramm", entries: [Blocks.terminal, Blocks.process, Blocks.decision, Blocks.data, Blocks.document, Blocks.database]),
            Part(title: "BPMN", entries: [Blocks.startEvent, Blocks.middleEvent, Blocks.endEvent, Blocks.activity, Blocks.exclusive, Blocks.parallel, Blocks.inclusive]),
            Part(title: "Formen", entries: [Entry("rectangle", "Rechteck", kind: .rectangle), Blocks.rounded, Entry("circle", "Oval", kind: .oval), Blocks.triangle, Blocks.hexagon,
                                            Blocks.starShape, Blocks.blockArrow]),
            Part(title: "Verbinder", entries: [Blocks.arrow, Blocks.dashed, Blocks.dotted, Blocks.both]),
            Part(title: "Strukturen", entries: [Blocks.frame, Blocks.lanes, Blocks.tree, Blocks.mindNode, Blocks.venn]),
        ] + Notations.parts),
        Category(name: "Präsentationen & Folien", entries: [Blocks.frame, Blocks.slide, Blocks.heading, Blocks.text, Blocks.picture]),
        Category(name: "Wireframing & Prototypen", entries: [Blocks.phone, Blocks.browser, Blocks.flow, Blocks.button, Blocks.field, Blocks.picture, Blocks.list, Blocks.arrow]),
    ]

    /// Die Einträge, jeder einmal, damit die Suche Doppelte am Namen erkennt.
    private enum Blocks {
        typealias Kind = ShapePayload.Kind

        static func shape(_ icon: String, _ label: String, _ kind: Kind, _ width: CGFloat = 160, _ height: CGFloat = 100, radius: Double? = nil,
                          mark: ShapePayload.Mark? = nil, lineWidth: Double? = nil, keywords: String) -> Entry {
            let payload = ShapePayload(kind: kind, cornerRadius: radius, label: label, mark: mark)
            return Entry(icon, label, content: .shape(payload, size: CGSize(width: width, height: height), style: lineWidth.map { BoardStyle(lineWidth: $0) }), keywords: keywords)
        }

        static func block(_ icon: String, _ label: String, choices: [String] = [], subchoices: [String] = [], grouped: Bool = true, keywords: String,
                          build: @escaping @Sendable (Int, Int) -> [BoardItem]) -> Entry {
            Entry(icon, label, content: .items(choices: choices, subchoices: subchoices, grouped: grouped, build: build), keywords: keywords)
        }

        static let counts = (2...6).map { "\($0)" }
        static let colorNames = StickyPalette.colors.map(\.name)

        // Meetings, Ideen, Agile
        static let note = block("note.text", "Notiz", choices: colorNames, subchoices: StickyPalette.sizes.map(\.name), keywords: "Haftnotiz Post-it Sticky Zettel") { color, size in
            [BoardBlocks.note(color: color, side: StickyPalette.sizes[size].side)]
        }
        static let cluster = block("square.grid.3x2", "Notizcluster", choices: colorNames, grouped: false, keywords: "Cluster Affinität Gruppieren Brainstorming") { color, _ in
            BoardBlocks.cluster(color: color)
        }
        static let frame = block("rectangle.dashed", "Rahmen", keywords: "Frame Bereich Container Area Gruppe Abschnitt Präsentation") { _, _ in [BoardBlocks.frame(0, 0, 480, 320)] }
        static let columns = block("rectangle.split.3x1", "Spalten", choices: counts.map { "\($0) Spalten" }, grouped: false, keywords: "Kanban Retrospektive Retro Sprint Start Stop Continue Lean Coffee") { count, _ in
            BoardBlocks.columns(count + 2)
        }
        static let lanes = block("rectangle.split.1x2", "Zeilen", choices: counts.map { "\($0) Bahnen" }, grouped: false, keywords: "Swimlanes Bahnen Lanes Pools Roadmap") { count, _ in
            BoardBlocks.lanes(count + 2)
        }
        static let grid = block("square.grid.3x3", "Raster", choices: counts.map { "\($0) Spalten" }, subchoices: counts.map { "\($0) Zeilen" },
                                keywords: "Canvas Felder Business Model Lean Canvas Empathy Map Matrix") { columns, rows in
            BoardBlocks.grid(columns + 2, rows + 2)
        }
        static let task = block("list.bullet.clipboard", "Aufgabenkarte", keywords: "Kanban Karte Task User Story Wer Fällig") { _, _ in [BoardBlocks.task] }
        static let votes = block("circle.fill", "Abstimmungspunkte", choices: BoardBlocks.dotColors.map(\.name), grouped: false, keywords: "Abstimmung Voting Dot Voting Priorisierung") { color, _ in
            BoardBlocks.votes(color: color)
        }
        static let star = sticker("star.fill", "Stern", BoardColor(red: 0.98, green: 0.72, blue: 0.1))
        static let thumb = sticker("hand.thumbsup.fill", "Daumen", BoardColor(red: 0.15, green: 0.45, blue: 0.85))
        static let heart = sticker("heart.fill", "Herz", BoardColor(red: 0.88, green: 0.2, blue: 0.3))
        static let check = sticker("checkmark.circle.fill", "Häkchen", BoardColor(red: 0.2, green: 0.62, blue: 0.3))

        static func sticker(_ symbol: String, _ name: String, _ color: BoardColor) -> Entry {
            block(symbol, "Sticker \(name)", keywords: "Sticker Reaktion Moment der Wahrheit") { _, _ in
                [BoardItem(center: .zero, size: CGSize(width: 64, height: 64), style: BoardStyle(fill: color, stroke: nil),
                           content: .symbol(SymbolPayload(systemName: symbol, label: "Sticker \(name)")))]
            }
        }

        /// Die Mindmap als eigenes Objekt nach MindNode (`MindMapItem.swift`). Die Struktur aus Formen, `BoardBlocks.mindmap`, bleibt für alte Tafeln.
        static let mindNode = block("point.3.filled.connected.trianglepath.dotted", "Mindmap", keywords: "Mind Map MindNode Brain Map Ideen Brainstorming Concept Map Gliederung") { _, _ in
            [MindMapPayload.item(.starter)]
        }
        static let circleMap = block("circle.circle", "Kreise", keywords: "Circle Map Thinking Maps Kontext") { _, _ in BoardBlocks.circleMap }
        static let bubbleMap = block("circle.hexagongrid", "Blasen", keywords: "Bubble Map Thinking Maps Spinnendiagramm Eigenschaften") { _, _ in BoardBlocks.bubbleMap }

        // Research, Strategie
        static let journey = block("tablecells", "Phasen × Zeilen", choices: (3...6).map { "\($0) Phasen" }, keywords: "Customer Journey Map Service Blueprint User Story Map Tabelle") { count, _ in
            [BoardBlocks.journey(phases: count + 3)]
        }
        static let matrix = block("square.grid.2x2", "Matrix 2 × 2", keywords: "SWOT Quadranten Prioritätsmatrix Eisenhower Impact Effort Risiko Entscheidungsmatrix") { _, _ in BoardBlocks.matrix }
        static let persona = block("person.crop.rectangle", "Persona", keywords: "Persona Nutzer UX Empathy") { _, _ in BoardBlocks.persona }
        static let timeline = block("timeline.selection", "Zeitachse", keywords: "Timeline Roadmap Meilensteine Gantt Planung Kalender") { _, _ in BoardBlocks.timeline }
        static let tree = block("rectangle.connected.to.line.below", "Baum", keywords: "Organigramm Hierarchie Entscheidungsbaum Projektstrukturplan Problembaum") { _, _ in BoardBlocks.tree }

        // Diagramme
        static let terminal = shape("capsule", "Start/Ende", .capsule, 160, 64, keywords: "Flussdiagramm Terminal Grenzstelle")
        static let process = shape("rectangle", "Prozess", .rectangle, keywords: "Flussdiagramm Prozessablauf Schritt")
        static let decision = shape("diamond", "Entscheidung", .diamond, 160, 120, keywords: "Flussdiagramm Verzweigung Raute")
        static let data = shape("skew", "Daten", .parallelogram, keywords: "Flussdiagramm Eingabe Ausgabe Parallelogramm")
        static let document = shape("doc", "Dokument", .document, 160, 110, keywords: "Flussdiagramm Beleg")
        static let database = shape("cylinder", "Datenbank", .cylinder, 120, 130, keywords: "Flussdiagramm Speicher Zylinder")
        static let startEvent = shape("circle", "Startereignis", .oval, 64, 64, keywords: "BPMN Ereignis Start")
        static let middleEvent = shape("circle.circle", "Zwischenereignis", .oval, 64, 64, mark: .ring, keywords: "BPMN Ereignis")
        static let endEvent = shape("circle.inset.filled", "Endereignis", .oval, 64, 64, lineWidth: 5, keywords: "BPMN Ereignis Ende")
        static let activity = shape("app", "Aktivität", .rectangle, 160, 100, radius: 14, keywords: "BPMN Aufgabe Task")
        static let exclusive = shape("xmark.diamond", "Gateway exklusiv", .diamond, 72, 72, mark: .cross, lineWidth: 3, keywords: "BPMN Gateway XOR Oder")
        static let parallel = shape("plus.diamond", "Gateway parallel", .diamond, 72, 72, mark: .plus, lineWidth: 3, keywords: "BPMN Gateway AND Und")
        static let inclusive = shape("diamond.circle", "Gateway inklusiv", .diamond, 72, 72, mark: .circle, lineWidth: 3, keywords: "BPMN Gateway OR")
        static let rounded = Entry("app", "Abgerundetes Rechteck", content: .shape(ShapePayload(kind: .rectangle, cornerRadius: 16), size: CGSize(width: 160, height: 120), style: nil), keywords: "Form")
        static let triangle = Entry("triangle", "Dreieck", kind: .triangle)
        static let hexagon = Entry("hexagon", "Sechseck", kind: .hexagon)
        // Echte Formen mit Rahmen, Text und Griff, anders als Stern und Pfeile unter „Symbole“. Der Stern fast quadratisch, wie er von sich aus ist.
        static let starShape = Entry("star", "Stern", content: .shape(ShapePayload(kind: .star), size: CGSize(width: 126, height: 120), style: nil), keywords: "Form Zacken")
        static let blockArrow = Entry("arrowshape.right", "Blockpfeil", kind: .arrow)
        static let arrow = connector("arrow.right", "Pfeil", BoardLineStyle(arrows: .end))
        static let dashed = connector("arrow.right.to.line", "Pfeil gestrichelt", BoardLineStyle(arrows: .end, dash: .dashed))
        static let dotted = connector("ellipsis", "Linie gepunktet", BoardLineStyle(dash: .dotted))
        static let both = connector("arrow.left.and.right", "Doppelpfeil", BoardLineStyle(arrows: .both))
        static let venn = block("circle.grid.2x1", "Venn", choices: ["2 Kreise", "3 Kreise"], keywords: "Venn Diagramm Mengen Schnittmenge") { count, _ in BoardBlocks.venn(count + 2) }

        static func connector(_ icon: String, _ label: String, _ line: BoardLineStyle) -> Entry {
            block(icon, label, keywords: "Verbinder Linie Pfeil Sequenzfluss Nachrichtenfluss Assoziation") { _, _ in
                [BoardBlocks.arrow(CGPoint(x: -110, y: 0), CGPoint(x: 110, y: 0), line: line)]
            }
        }

        // Präsentationen, Wireframes
        static let slide = block("rectangle.ratio.16.to.9", "Folie 16:9", keywords: "Präsentation Frame Slide Folienrahmen") { _, _ in [BoardBlocks.slide] }
        static let heading = block("textformat.size.larger", "Überschrift", keywords: "Titel Text Präsentation") { _, _ in [BoardBlocks.text("Überschrift", size: 32, bold: true)] }
        static let text = block("textformat", "Text", keywords: "Absatz Präsentation") { _, _ in [BoardBlocks.text("Text", size: 17, bold: false)] }
        static let picture = block("photo", "Bildplatzhalter", keywords: "Bild Foto Wireframe Platzhalter") { _, _ in [BoardBlocks.picture] }
        static let phone = block("iphone", "Telefon", keywords: "Bildschirm Wireframe Mobile App Prototyp") { _, _ in [BoardBlocks.phone("Bildschirm")] }
        static let browser = block("macwindow", "Browser", keywords: "Bildschirm Wireframe Website Landing Page Prototyp") { _, _ in BoardBlocks.browser(at: .zero) }
        static let flow = block("iphone.and.arrow.forward", "Bildschirmfolge", choices: ["Telefon", "Browser"], keywords: "Screenflow Nutzerfluss Prototyp Wireframe") { kind, _ in
            BoardBlocks.screenFlow(browser: kind == 1)
        }
        static let button = shape("button.horizontal", "Knopf", .capsule, 160, 48, keywords: "Wireframe Button UI")
        static let field = block("character.textbox", "Eingabefeld", keywords: "Wireframe Textfeld Formular UI") { _, _ in [BoardBlocks.input] }
        static let list = block("list.bullet", "Liste", keywords: "Wireframe Liste UI Aufzählung") { _, _ in [BoardBlocks.list] }
    }
}

/// Die Strukturen als reine Rechnung: Objekte um (0,0), Linien hängen an den Ids der eigenen Objekte. `BoardSession.insert` legt sie hin.
enum BoardBlocks {
    static let soft = BoardColor(red: 0.96, green: 0.96, blue: 0.97)
    static let rule = BoardColor(red: 0.76, green: 0.78, blue: 0.82)
    static let tint = BoardColor(red: 0.8, green: 0.86, blue: 1)
    static let dotColors: [(color: BoardColor, name: String)] = [
        (BoardColor(red: 0.85, green: 0.12, blue: 0.12), "Rot"), (BoardColor(red: 0.15, green: 0.4, blue: 0.85), "Blau"),
        (BoardColor(red: 0.2, green: 0.6, blue: 0.3), "Grün"), (BoardColor(red: 0.5, green: 0.3, blue: 0.7), "Violett"),
    ]
    /// Ein Feld: heller Grund, dünner Rand, fette Überschrift oben links.
    static let field = BoardStyle(fill: soft, stroke: rule, lineWidth: 1)
    static let heading = BoardTextStyle(size: 20, bold: true, align: .leading, top: true)

    static func box(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ kind: ShapePayload.Kind = .rectangle, label: String,
                    text: String? = nil, textStyle: BoardTextStyle? = nil, radius: Double? = nil, style: BoardStyle = field) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: width, height: height), style: style,
                  content: .shape(ShapePayload(kind: kind, text: text, cornerRadius: radius, textStyle: textStyle, label: label)))
    }

    /// Ein Rahmen: Titel oben links, nimmt auf, was ganz in ihm liegt (`Board.withFrameMembers`).
    static func frame(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, label: String? = nil, title: String = "Rahmen", fill: BoardColor = soft) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: width, height: height), style: BoardStyle(fill: fill, stroke: rule, lineWidth: 1),
                  content: .frame(FramePayload(title: title, label: label)))
    }

    /// Eine Verbindung zwischen zwei Objekten, Lage und Größe setzt `LinePayload.follow` beim Einfügen.
    static func link(_ from: BoardItem, _ to: BoardItem, _ start: LineAnchor, _ end: LineAnchor, line: BoardLineStyle = BoardLineStyle(arrows: .end)) -> BoardItem {
        BoardItem(center: from.center, size: CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide), style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: line),
                  content: .line(LinePayload(startItem: from.id, endItem: to.id, startAnchor: start, endAnchor: end)))
    }

    /// Eine freie Linie von `head` nach `tail`.
    static func arrow(_ head: CGPoint, _ tail: CGPoint, line: BoardLineStyle = BoardLineStyle(arrows: .end)) -> BoardItem {
        let frame = LineGeometry.frame(from: head, to: tail)
        return BoardItem(center: frame.center, size: frame.size, style: BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: line),
                         content: .line(LinePayload(start: frame.start, end: frame.end)))
    }

    static func text(_ text: String, size: Double, bold: Bool, at center: CGPoint = .zero, width: CGFloat = 320, rotation: Double = 0) -> BoardItem {
        BoardItem(center: center, size: CGSize(width: width, height: size * 2.4), rotation: rotation, style: BoardStyle(fill: nil, stroke: nil),
                  content: .text(TextPayload(text: text, style: BoardTextStyle(size: size, bold: bold))))
    }

    // MARK: Notizen und Karten

    static func note(color: Int, side: CGFloat, at center: CGPoint = .zero) -> BoardItem {
        BoardItem(center: center, size: CGSize(width: side, height: side), style: BoardStyle(fill: nil, stroke: nil),
                  content: .sticky(StickyPayload(text: "Notiz", color: StickyPalette.colors[color].color)))
    }

    static func cluster(color: Int) -> [BoardItem] {
        (0..<6).map { note(color: color, side: 120, at: CGPoint(x: CGFloat($0 % 3) * 130, y: CGFloat($0 / 3) * 130)) }
    }

    static var task: BoardItem {
        BoardItem(center: .zero, size: CGSize(width: 240, height: 150), style: BoardStyle(fill: nil, stroke: nil),
                  content: .sticky(StickyPayload(text: "Aufgabe\nBeschreibung\nWer: Name\nFällig: Datum", style: BoardTextStyle(size: 15, align: .leading),
                                                 color: StickyPalette.colors[4].color, task: true)))
    }

    /// Fünf Punkte in einer Reihe, einzeln, damit jeder auf seine Notiz wandern kann.
    static func votes(color: Int) -> [BoardItem] {
        (0..<5).map { index in
            BoardItem(center: CGPoint(x: CGFloat(index) * 40, y: 0), size: CGSize(width: 28, height: 28), style: BoardStyle(fill: dotColors[color].color, stroke: nil),
                      content: .symbol(SymbolPayload(systemName: "circle.fill", label: "Abstimmungspunkt \(dotColors[color].name)")))
        }
    }

    // MARK: Spalten, Zeilen, Raster

    static func columns(_ count: Int) -> [BoardItem] {
        (0..<count).map { frame(CGFloat($0) * 280, 0, 260, 640, label: "Spalte", title: "Spalte \($0 + 1)") }
    }

    static func lanes(_ count: Int) -> [BoardItem] {
        (0..<count).map { frame(0, CGFloat($0) * 190, 1100, 190, label: "Bahn", title: "Bahn \($0 + 1)") }
    }

    static func grid(_ columns: Int, _ rows: Int) -> [BoardItem] {
        (0..<rows).flatMap { row in
            (0..<columns).map { column in
                box(CGFloat(column) * 300, CGFloat(row) * 220, 300, 220, label: "Feld", text: "Feld \(row * columns + column + 1)", textStyle: heading)
            }
        }
    }

    /// Vier Felder, darunter die waagerechte Achse, links die senkrechte mit stehender Schrift.
    static var matrix: [BoardItem] {
        let left: CGFloat = -180, bottom: CGFloat = 360
        return grid(2, 2) + [
            arrow(CGPoint(x: left, y: bottom), CGPoint(x: 460, y: bottom)),
            arrow(CGPoint(x: left, y: bottom), CGPoint(x: left, y: -120)),
            text("Achse 1", size: 17, bold: true, at: CGPoint(x: 150, y: bottom + 30), width: 240),
            text("Achse 2", size: 17, bold: true, at: CGPoint(x: left - 30, y: 110), width: 240, rotation: -.pi / 2),
        ]
    }

    /// Eine Karte mit Foto, Name und Stichpunkten.
    static var persona: [BoardItem] {
        let white = BoardStyle(fill: BoardColor(red: 1, green: 1, blue: 1), stroke: rule, lineWidth: 1)
        return [
            box(0, 0, 320, 400, label: "Persona", radius: 12, style: white),
            box(-90, -120, 100, 100, .oval, label: "Foto", text: "Foto", textStyle: BoardTextStyle(size: 13), style: BoardStyle(fill: soft, stroke: rule, lineWidth: 1)),
            BoardItem(center: CGPoint(x: 60, y: -120), size: CGSize(width: 160, height: 44), style: BoardStyle(fill: nil, stroke: nil),
                      content: .text(TextPayload(text: "Name", style: BoardTextStyle(size: 22, bold: true, align: .leading)))),
            BoardItem(center: CGPoint(x: 0, y: 70), size: CGSize(width: 280, height: 200), style: BoardStyle(fill: nil, stroke: nil),
                      content: .text(TextPayload(text: "Rolle\nZiele\nHürden", style: BoardTextStyle(align: .leading, list: true, top: true)))),
        ]
    }

    /// Phasen als Spalten, Zeilen als Bahnen, in einer Tabelle: Zellen lassen sich dort beschreiben, Spalten und Zeilen einfügen.
    static func journey(phases: Int) -> BoardItem {
        let rows = 3
        let cells = [[""] + (1...phases).map { "Phase \($0)" }] + (1...rows).map { ["Zeile \($0)"] + Array(repeating: "", count: phases) }
        var payload = TablePayload(rows: cells, columnWidths: [140] + Array(repeating: 200, count: phases), rowHeights: [48] + Array(repeating: 140, count: rows), style: TableStyle())
        payload.cellStyles = cells.indices.map { row in (0...phases).map { column in column == 0 || row == 0 ? BoardTextStyle(bold: true) : nil } }
        return BoardItem(center: .zero, size: TableGeometry.naturalSize(payload), style: BoardStyle(fill: nil, stroke: nil), content: .table(payload))
    }

    static var timeline: [BoardItem] {
        [arrow(CGPoint(x: -80, y: 0), CGPoint(x: 1060, y: 0))] + (0..<4).map { index in
            box(CGFloat(index) * 300 + 40, 0, 170, 44, .capsule, label: "Meilenstein", text: "Meilenstein \(index + 1)",
                textStyle: BoardTextStyle(size: 15, bold: true), style: BoardStyle(fill: tint, stroke: .ink, lineWidth: 2))
        }
    }

    // MARK: Bäume

    static let node = BoardStyle(fill: tint, stroke: .ink, lineWidth: 2)

    /// Mitte und vier Äste, je zwei links und rechts, die Verbinder liegen unten und laufen rechtwinklig.
    static var mindmap: [BoardItem] {
        let root = box(0, 0, 200, 64, .capsule, label: "Knoten", text: "Thema", textStyle: BoardTextStyle(size: 20, bold: true), style: node)
        let branches = [(300.0, -45.0), (300.0, 45.0), (-300.0, -45.0), (-300.0, 45.0)].enumerated().map { index, place in
            box(place.0, place.1, 160, 52, .capsule, label: "Knoten", text: "Ast \(index + 1)", style: BoardStyle(fill: soft, stroke: .ink, lineWidth: 2))
        }
        let lines = branches.map { link(root, $0, $0.center.x > 0 ? .right : .left, $0.center.x > 0 ? .left : .right, line: BoardLineStyle(routing: .angled)) }
        return lines + [root] + branches
    }

    /// Ein Oberpunkt und drei Unterpunkte darunter, wie ein Organigramm.
    static var tree: [BoardItem] {
        let root = box(0, 0, 200, 60, .rectangle, label: "Knoten", text: "Oberpunkt", textStyle: BoardTextStyle(bold: true), radius: 8, style: node)
        let children = (0..<3).map { index in
            box(CGFloat(index - 1) * 184, 136, 160, 52, .rectangle, label: "Knoten", text: "Unterpunkt \(index + 1)", radius: 8, style: BoardStyle(fill: soft, stroke: .ink, lineWidth: 2))
        }
        return children.map { link(root, $0, .bottom, .top, line: BoardLineStyle(routing: .angled)) } + [root] + children
    }

    /// Eine Gliederung als Baum von oben nach unten, etwa ein Organigramm: erst die Kästen, der oberste vorn, dann die gewinkelten Verbinder.
    /// Jeder Unterbaum ist so breit wie seine Endpunkte nebeneinander, der Elternkasten sitzt mittig über seinen Kindern: So überlappt nichts.
    /// Alle Kästen sind gleich groß: so breit wie das längste Wort, so hoch wie der längste Text. Mehrere oberste Punkte stehen nebeneinander.
    /// shortcut: Jede Ebene liegt in einer Reihe, 40 Endpunkte sind rund 8.000 Punkte breit; große Teams untereinander hängen, wenn
    /// Organigramme dieser Größe üblich werden.
    static func hierarchy(_ tops: [MindMapNode]) -> [BoardItem] {
        let gap: CGFloat = 24, rise: CGFloat = 80
        // „Name, Rolle“: die Rolle in die zweite Zeile. Nur am Komma mit Leerzeichen, „1,5 Mio.“ bleibt ganz.
        func label(_ node: MindMapNode) -> String {
            guard let comma = node.text.range(of: ", ") else { return node.text }
            return String(node.text[..<comma.lowerBound]) + "\n" + node.text[comma.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        func below(_ node: MindMapNode) -> [MindMapNode] { node.children.flatMap { [$0] + below($0) } }
        // 180 bis 260 Punkte: Ein langes Wort wie „Genehmigungsverfahren“ bräche im schmalen Kasten mitten im Wort um.
        let words = (tops + tops.flatMap(below)).flatMap { label($0).split(whereSeparator: \.isWhitespace) }
        let width = min(max((words.map { TableGeometry.measuredWidth(String($0), style: BoardTextStyle(bold: true)) }.max() ?? 0) + 2 * TableGeometry.padding + 2, 180), 260)
        func tall(_ node: MindMapNode, bold: Bool) -> CGFloat { TableGeometry.measuredHeight(label(node), width: width, style: BoardTextStyle(bold: bold)) }
        // Höchstens sechs Zeilen: Ein Absatz in einem Kasten machte sonst alle so hoch.
        let height = min(max((tops.map { tall($0, bold: true) } + tops.flatMap(below).map { tall($0, bold: false) }).max() ?? 0, 52), 140)
        func span(_ node: MindMapNode) -> CGFloat { node.children.isEmpty ? width : node.children.reduce(-gap) { $0 + span($1) + gap } }
        var links: [BoardItem] = []
        func place(_ node: MindMapNode, left: CGFloat, depth: Int) -> [BoardItem] {
            var x = left
            let children = node.children.map { child -> [BoardItem] in
                defer { x += span(child) + gap }
                return place(child, left: x, depth: depth + 1)
            }
            let middle = children.isEmpty ? left + width / 2 : ((children.first?[0].center.x ?? 0) + (children.last?[0].center.x ?? 0)) / 2
            let box = Self.box(middle, CGFloat(depth) * (height + rise), width, height, label: "Knoten", text: label(node), textStyle: depth == 0 ? BoardTextStyle(bold: true) : nil,
                               radius: 8, style: depth == 0 ? Self.node : BoardStyle(fill: soft, stroke: .ink, lineWidth: 2))
            links += children.map { link(box, $0[0], .bottom, .top, line: BoardLineStyle(routing: .angled)) }
            return [box] + children.flatMap { $0 }
        }
        var left: CGFloat = 0
        let boxes = tops.flatMap { top -> [BoardItem] in
            defer { left += span(top) + gap }
            return place(top, left: left, depth: 0)
        }
        return boxes + links
    }

    // MARK: Kreise

    static func venn(_ count: Int) -> [BoardItem] {
        let colors = [BoardColor(red: 0.3, green: 0.5, blue: 0.95, opacity: 0.35), BoardColor(red: 0.95, green: 0.45, blue: 0.3, opacity: 0.35), BoardColor(red: 0.35, green: 0.75, blue: 0.4, opacity: 0.35)]
        let places: [(CGFloat, CGFloat, BoardTextStyle.Align, Bool)] = count == 2
            ? [(-100, 0, .leading, false), (100, 0, .trailing, false)]
            : [(-100, 60, .leading, false), (100, 60, .trailing, false), (0, -110, .center, true)]
        return places.enumerated().map { index, place in
            box(place.0, place.1, 320, 320, .oval, label: "Menge", text: "Menge \(index + 1)",
                textStyle: BoardTextStyle(bold: true, align: place.2, top: place.3), style: BoardStyle(fill: colors[index], stroke: .ink, lineWidth: 2))
        }
    }

    static var circleMap: [BoardItem] {
        [box(0, 0, 440, 440, .oval, label: "Rahmen", text: "Umfeld", textStyle: BoardTextStyle(bold: true, top: true), style: BoardStyle(fill: soft, stroke: .ink, lineWidth: 2)),
         box(0, 20, 180, 180, .oval, label: "Thema", text: "Thema", textStyle: BoardTextStyle(size: 20, bold: true), style: node)]
    }

    /// Ein Thema, sechs Eigenschaften im Kreis darum. Die Verbinder liegen unter den Blasen und laufen von Mitte zu Mitte.
    static var bubbleMap: [BoardItem] {
        let root = box(0, 0, 150, 150, .oval, label: "Thema", text: "Thema", textStyle: BoardTextStyle(size: 20, bold: true), style: node)
        let bubbles = (0..<6).map { index in
            let angle = Double(index) * .pi / 3
            return box(CGFloat(cos(angle)) * 240, CGFloat(sin(angle)) * 240, 120, 120, .oval, label: "Eigenschaft", text: "Eigenschaft \(index + 1)",
                       textStyle: BoardTextStyle(size: 15), style: BoardStyle(fill: soft, stroke: .ink, lineWidth: 2))
        }
        return bubbles.map { link(root, $0, .center, .center, line: BoardLineStyle()) } + [root] + bubbles
    }

    // MARK: Folien und Bildschirme

    static var slide: BoardItem {
        frame(0, 0, 640, 360, label: "Folie", title: "Titel", fill: BoardColor(red: 1, green: 1, blue: 1))
    }

    static var picture: BoardItem {
        box(0, 0, 240, 160, label: "Bildplatzhalter", text: "Bild", textStyle: BoardTextStyle(color: BoardColor(red: 0.4, green: 0.42, blue: 0.48)),
            style: BoardStyle(fill: BoardColor(red: 0.9, green: 0.91, blue: 0.93), stroke: rule, lineWidth: 1))
    }

    static func phone(_ title: String, at x: CGFloat = 0) -> BoardItem {
        box(x, 0, 200, 400, label: "Telefon", text: title, textStyle: BoardTextStyle(size: 15, bold: true, top: true), radius: 32,
            style: BoardStyle(fill: BoardColor(red: 1, green: 1, blue: 1), stroke: .ink, lineWidth: 6))
    }

    /// Fenster und Adresszeile, als Gruppe.
    static func browser(at center: CGPoint, title: String = "Seite") -> [BoardItem] {
        [box(center.x, center.y, 480, 320, label: "Browser", text: title, textStyle: BoardTextStyle(size: 15, bold: true), radius: 8,
             style: BoardStyle(fill: BoardColor(red: 1, green: 1, blue: 1), stroke: .ink, lineWidth: 2)),
         box(center.x, center.y - 142, 480, 36, label: "Adresszeile", text: "Adresse", textStyle: BoardTextStyle(size: 13, align: .leading),
             style: BoardStyle(fill: BoardColor(red: 0.9, green: 0.91, blue: 0.93), stroke: .ink, lineWidth: 2))]
    }

    /// Drei Telefone oder zwei Browserfenster, mit Pfeilen von einem zum nächsten.
    static func screenFlow(browser: Bool) -> [BoardItem] {
        let screens = browser
            ? [self.browser(at: .zero, title: "Seite 1")[0], self.browser(at: CGPoint(x: 600, y: 0), title: "Seite 2")[0]]
            : (0..<3).map { phone("Bildschirm \($0 + 1)", at: CGFloat($0) * 320) }
        let bars = browser ? [self.browser(at: .zero)[1], self.browser(at: CGPoint(x: 600, y: 0))[1]] : []
        let arrows = zip(screens, screens.dropFirst()).map { link($0, $1, .right, .left) }
        return screens + bars + arrows
    }

    static var input: BoardItem {
        box(0, 0, 260, 44, label: "Eingabefeld", text: "Eingabe", textStyle: BoardTextStyle(color: BoardColor(red: 0.4, green: 0.42, blue: 0.48), align: .leading), radius: 8,
            style: BoardStyle(fill: BoardColor(red: 1, green: 1, blue: 1), stroke: rule, lineWidth: 1))
    }

    static var list: BoardItem {
        box(0, 0, 260, 150, label: "Liste", text: "Eintrag 1\nEintrag 2\nEintrag 3", textStyle: BoardTextStyle(align: .leading, list: true, top: true), radius: 8,
            style: BoardStyle(fill: BoardColor(red: 1, green: 1, blue: 1), stroke: rule, lineWidth: 1))
    }
}

/// Mindmap und Baum weiterbauen: ein Knoten neben (Zweig) oder unter (Unterpunkt) dem gewählten, mit angehängtem Verbinder, in seiner Gruppe.
/// Kein Auto-Layout: Der neue reiht sich unter oder neben seine Geschwister, nichts anderes rückt.
enum BoardGrowth {
    enum Way { case side, below }

    static func canGrow(_ item: BoardItem) -> Bool {
        switch item.content {
        case .shape, .sticky, .text: true
        default: false
        }
    }

    /// Neuer Knoten und Verbinder. Der Knoten sieht aus wie seine Geschwister, sonst wie der gewählte. Leer, wenn es den Knoten nicht gibt.
    static func grow(_ id: UUID, _ way: Way, in board: Board) -> [BoardItem] {
        guard let node = board.item(id) else { return [] }
        let lines = board.items.compactMap { item -> (item: BoardItem, payload: LinePayload)? in
            if case .line(let payload) = item.content { return (item, payload) } else { return nil }
        }
        let children = lines.filter { $0.payload.startItem == id }.compactMap { $0.payload.endItem.flatMap(board.item) }
        let gap: CGFloat = 80, spacing: CGFloat = 24
        let center: CGPoint, anchor: LineAnchor, model: BoardItem
        switch way {
        case .side:
            // Weg vom Elternknoten; die Mitte einer Mindmap füllt die Seite, auf der weniger hängt.
            let parent = lines.first { $0.payload.endItem == id }?.payload.startItem.flatMap(board.item)
            let right = parent.map { node.center.x >= $0.center.x }
                ?? (children.filter { $0.center.x > node.center.x }.count <= children.filter { $0.center.x < node.center.x }.count)
            let siblings = children.filter { right ? $0.center.x > node.center.x : $0.center.x < node.center.x }
            model = siblings.last ?? children.first ?? node
            let x = siblings.last?.center.x ?? node.center.x + (right ? 1 : -1) * (node.size.width / 2 + gap + model.size.width / 2)
            let y = siblings.map { $0.center.y + $0.size.height / 2 }.max().map { $0 + spacing + model.size.height / 2 } ?? node.center.y
            center = CGPoint(x: x, y: y)
            anchor = right ? .right : .left
        case .below:
            let siblings = children.filter { $0.center.y > node.center.y }
            model = siblings.last ?? children.first ?? node
            let y = siblings.last?.center.y ?? node.center.y + node.size.height / 2 + gap + model.size.height / 2
            let x = siblings.map { $0.center.x + $0.size.width / 2 }.max().map { $0 + spacing + model.size.width / 2 } ?? node.center.x
            center = CGPoint(x: x, y: y)
            anchor = .bottom
        }
        var child = model
        child.id = UUID()
        child.center = BoardGeometry.clampedToSurface(center)
        child.locked = false
        child.groupID = node.groupID
        child.content = relabeled(model.content, way == .side ? "Zweig" : "Unterpunkt")
        let neighbour = lines.first { $0.payload.startItem == id || $0.payload.endItem == id }?.item.style
        var line = BoardItem(center: child.center, size: CGSize(width: BoardGeometry.minimumSide, height: BoardGeometry.minimumSide),
                             style: neighbour ?? BoardStyle(fill: nil, stroke: .ink, lineWidth: 2, line: BoardLineStyle(routing: .angled)),
                             content: .line(LinePayload(startItem: id, endItem: child.id, startAnchor: anchor, endAnchor: anchor.opposite)))
        line.groupID = node.groupID
        return [child, line]
    }

    /// Dieselbe Art mit neuem Text. Was keinen Text trägt, wird ein Rechteck.
    private static func relabeled(_ content: BoardContent, _ text: String) -> BoardContent {
        switch content {
        case .shape(var payload): payload.text = text; return .shape(payload)
        case .sticky(var payload): payload.text = text; return .sticky(payload)
        case .text(var payload): payload.text = text; return .text(payload)
        default: return .shape(ShapePayload(kind: .rectangle, text: text))
        }
    }
}
