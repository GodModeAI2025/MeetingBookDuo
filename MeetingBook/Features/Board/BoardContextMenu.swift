import SwiftUI
import UIKit

// Das Kontextmenü am Objekt, wie in Freeform: langes Drücken mit dem Finger. Ein Baum aus `BoardMenuEntry` trägt das `UIMenu`
// und dieselben Aktionen für VoiceOver, die Tests lesen und drücken ihn direkt. Jede Änderung ist ein Schritt Rückgängig.

/// Ein Eintrag, ein Untermenü (mit `children`) oder ein Abschnitt (Untermenü ohne Titel).
struct BoardMenuEntry {
    var title: String
    var symbol: String?
    /// Die Farbe als Punkt vor dem Namen. Der Name steht immer dabei.
    var swatch: BoardColor?
    var checked = false
    var destructive = false
    var children: [BoardMenuEntry] = []
    var run: (() -> Void)?

    /// Die Aktionen flach mit dem Weg als Name, etwa „Füllung: Rot“, für VoiceOver.
    static func flat(_ entries: [BoardMenuEntry], _ path: [String] = []) -> [(name: String, run: () -> Void)] {
        entries.flatMap { entry -> [(name: String, run: () -> Void)] in
            let names = path + (entry.title.isEmpty ? [] : [entry.title])
            guard let run = entry.run else { return flat(entry.children, names) }
            return [(names.joined(separator: ": ") + (entry.checked ? ", gewählt" : ""), run)]
        }
    }
}

/// Derselbe Baum als SwiftUI-Menü, für das Kontextmenü einer Zelle beim Bearbeiten.
struct BoardMenuView: View {
    let entries: [BoardMenuEntry]

    var body: some View {
        ForEach(entries.indices, id: \.self) { index in
            let entry = entries[index]
            if let run = entry.run {
                // Ein Haken ersetzt das Zeichen, der Name sagt es VoiceOver mit.
                Button(role: entry.destructive ? .destructive : nil, action: run) {
                    if let symbol = entry.checked ? "checkmark" : entry.symbol { Label(entry.title, systemImage: symbol) } else { Text(entry.title) }
                }
                .accessibilityValue(entry.checked ? "gewählt" : "")
            } else if entry.title.isEmpty {
                Section { AnyView(BoardMenuView(entries: entry.children)) }
            } else {
                Menu { AnyView(BoardMenuView(entries: entry.children)) } label: {
                    if let symbol = entry.symbol { Label(entry.title, systemImage: symbol) } else { Text(entry.title) }
                }
            }
        }
    }
}

@MainActor
enum BoardContextMenu {
    /// Das Menü für das Objekt am Punkt. Wie beim Ziehen: Ein nicht gewähltes Objekt wird gewählt, ein gewähltes behält die ganze
    /// Auswahl, Gesperrtes und leere Fläche bekommen keins (dort startet Halten den Auswahlrahmen).
    static func menu(at point: CGPoint, in session: BoardSession) -> UIMenu? {
        let earlier = session.selection
        guard session.mode != .drawing, session.grab(at: point) else { return nil }
        // Wie ein Tipp: Das Schreiben endet, in einer Mindmap gilt das Menü dem Knoten unter dem Finger, nicht einem früher gewählten.
        // War sie schon allein gewählt, fangen ihre Knoten den Finger selbst, hier kommt nur freie Fläche an: Dann bleibt der gewählte.
        if session.editingID != nil { session.endEditing() }
        if let item = session.hit(at: point), session.selection == [item.id], earlier != [item.id] {
            item.content.payload.tapped(item, at: item.box.local(point), session: session)
        }
        pressedCell = nil
        if let item = session.hit(at: point), case .table = item.content,
           let cell = TableGeometry.cell(at: item.box.local(point), in: item) {
            pressedCell = (item.id, cell.row, cell.column)
        }
        return UIMenu(children: elements(entries(for: session)))
    }

    /// Die Zelle unter dem Finger beim letzten langen Drücken auf eine Tabelle. Das Menü und die VoiceOver-Aktionen der Tafel bieten
    /// dann Einfügen, Löschen und Format an dieser Stelle.
    static var pressedCell: (id: UUID, row: Int, column: Int)?

    static func entries(for session: BoardSession) -> [BoardMenuEntry] {
        let items = session.selectedItems
        guard !items.isEmpty else { return [] }
        let locked = session.hasLockedSelection, single = items.count == 1
        var sections: [[BoardMenuEntry]] = []
        if !locked { sections.append(styleEntries(items, session)) }
        var edit = [BoardMenuEntry]()
        if single, !locked {
            edit.append(action("Format …", "paintbrush") { session.present("format") { BoardInspector(session: session) } })
        }
        if !locked { edit.append(action("Ausschneiden", "scissors") { session.copySelection(); session.deleteSelection() }) }
        edit.append(action("Kopieren", "doc.on.doc") { session.copySelection() })
        edit.append(action("Duplizieren", "plus.square.on.square") { session.duplicateSelection() })
        edit.append(action("Als Bild teilen", "square.and.arrow.up") {
            if let png = BoardExport.png(session.board, only: session.selection, files: session.files, displayScale: UITraitCollection.current.displayScale, title: "Auswahl") {
                MediaShare.present(png, in: session)
            }
        })
        sections.append(edit)
        var arrange = [BoardMenuEntry]()
        if !locked {
            arrange.append(action("Nach vorn", "square.3.layers.3d.top.filled") { session.selectionToFront() })
            arrange.append(action("Nach hinten", "square.3.layers.3d.bottom.filled") { session.selectionToBack() })
            if items.count > 1 { arrange.append(action("Gruppieren", "square.on.square.dashed") { session.groupSelection() }) }
            if items.contains(where: { $0.groupID != nil }) { arrange.append(action("Gruppe auflösen", "square.dashed") { session.ungroupSelection() }) }
            arrange += arrangeEntries(for: session)
        }
        arrange.append(locked ? action("Entsperren", "lock.open") { session.toggleLock() } : action("Sperren", "lock") { session.toggleLock() })
        sections.append(arrange)
        var style = [BoardMenuEntry]()
        if single { style.append(action("Stil kopieren", "paintbrush.pointed") { session.copyStyle() }) }
        if !locked, BoardStyleTool.copied != nil { style.append(action("Stil einfügen", "paintbrush") { session.pasteStyle() }) }
        sections.append(style)
        if !locked {
            var delete = action("Löschen", "trash") { session.deleteSelection() }
            delete.destructive = true
            sections.append([delete])
        }
        sections.insert(MindMapMenu.entries(for: session), at: 0)
        return sections.filter { !$0.isEmpty }.map { BoardMenuEntry(title: "", children: $0) }
    }

    /// „Anordnen“ ab zwei Blöcken (Objekte oder ganze Gruppen): Ausrichten, ab drei Verteilen, ab zwei einzelnen Objekten mit Rahmen
    /// gleiche Größe. Auch im Menü „Mehr“, dort über `BoardMenuView`.
    static func arrangeEntries(for session: BoardSession) -> [BoardMenuEntry] {
        let units = session.arrangeUnits.count
        guard units > 1, !session.hasLockedSelection else { return [] }
        let edges: [(BoardGeometry.Alignment, String, String)] = [
            (.left, "Links ausrichten", "align.horizontal.left"), (.center, "Horizontal zentrieren", "align.horizontal.center"),
            (.right, "Rechts ausrichten", "align.horizontal.right"), (.top, "Oben ausrichten", "align.vertical.top"),
            (.middle, "Vertikal zentrieren", "align.vertical.center"), (.bottom, "Unten ausrichten", "align.vertical.bottom"),
        ]
        // Zwei Abschnitte statt vier: So passt das Untermenü mit allem auf das Außendisplay, die Zeichen zeigen die Richtung.
        var more = [BoardMenuEntry]()
        if units > 2 {
            more.append(action("Horizontal verteilen", "distribute.horizontal.center") { session.distribute(vertically: false) })
            more.append(action("Vertikal verteilen", "distribute.vertical.center") { session.distribute(vertically: true) })
        }
        if session.resizableSelection.count > 1 { more.append(action("Gleiche Größe", "square.resize") { session.matchSizes() }) }
        let align = BoardMenuEntry(title: "", children: edges.map { edge, title, symbol in action(title, symbol) { session.align(edge) } })
        return [submenu("Anordnen", "align.horizontal.left", [align] + (more.isEmpty ? [] : [BoardMenuEntry(title: "", children: more)]))]
    }

    /// Was nur zu einer Art gehört: Füllung, Rahmen und Form für Formen, Rahmen, Maske, Schatten und Zuschnitt für Bilder, Schrift für
    /// Text und Notizen, Farbe für Notizen und Symbole, Enden und Strich für Linien, Stil und Größe für Tabellen, Farbe und Stärke für
    /// Zeichnungen. Bei Mehrfachauswahl wirkt jeder Eintrag auf alle Objekte, zu denen er passt; ein Haken steht, wenn alle passenden
    /// den Wert schon haben. Die allgemeinen Einträge danach sind für jede Art dieselben.
    private static func styleEntries(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        var entries = [BoardMenuEntry]()
        let shapes = items.filter { if case .shape = $0.content { true } else { false } }
        if !shapes.isEmpty {
            let fills = shapes.map(\.style.fill)
            entries.append(submenu("Füllung", "paintbrush.fill", [check(action("Keine", "slash.circle") { session.restyleSelection { if case .shape = $0.content { $0.style.fill = nil } } }, fills.allSatisfy { $0 == nil })]
                + palette(BoardPalette.swatches, current: fills) { color in session.restyleSelection { if case .shape = $0.content { $0.style.fill = color } } }))
        }
        // Formen und Bilder teilen sich den Rahmen, er liegt bei beiden in `item.style`.
        let framed = items.filter(\.isFramed)
        if !framed.isEmpty {
            let strokes = framed.map(\.style.stroke)
            let widths = framed.compactMap { $0.style.stroke == nil ? nil : $0.style.lineWidth }
            entries.append(submenu("Rahmen", "square", [
                BoardMenuEntry(title: "", children: [check(action("Kein Rahmen", "slash.circle") { session.restyleSelection { if $0.isFramed { $0.style.stroke = nil } } }, strokes.allSatisfy { $0 == nil })]
                    + palette(BoardPalette.swatches, current: strokes) { color in session.restyleSelection { if $0.isFramed { $0.style.stroke = color } } }),
                // Eine Stärke ohne Rahmen sähe man nicht: Sie bringt dann den Rahmen in Tinte mit.
                BoardMenuEntry(title: "", children: [1.0, 2, 4, 8].map { width in
                    check(action("\(Int(width)) pt", "lineweight") { session.restyleSelection {
                        guard $0.isFramed else { return }
                        $0.style.lineWidth = width
                        if $0.style.stroke == nil { $0.style.stroke = .ink }
                    } }, widths.count == framed.count && widths.allSatisfy { $0 == width })
                }),
            ] + imageDashes(items, session)))
        }
        if !shapes.isEmpty {
            let kinds = shapes.compactMap { item -> ShapePayload.Kind? in if case .shape(let p) = item.content { p.kind } else { nil } }
            entries.append(submenu("Form", "square.on.circle", ShapePayload.Kind.allCases.filter { $0 != .custom }.map { kind in
                check(action(kind.label) { session.restyleSelection { ShapePayload.setKind(kind, of: &$0) } }, kinds.allSatisfy { $0 == kind })
            }))
        }
        let stickies = items.compactMap { if case .sticky(let p) = $0.content { p } else { nil } }
        if !stickies.isEmpty {
            let current = stickies.map { $0.color ?? StickyItemView.classicYellow }
            entries.append(submenu("Papierfarbe", "note.text", palette(StickyPalette.colors, current: current) { color in
                session.restyleSelection { if case .sticky(var p) = $0.content { p.color = color; $0.content = .sticky(p) } }
            }))
        }
        let symbols = items.filter { if case .symbol = $0.content { true } else { false } }
        if !symbols.isEmpty {
            entries.append(submenu("Farbe", "paintpalette", palette(BoardPalette.swatches, current: symbols.map { $0.style.fill ?? .ink }) { color in
                session.restyleSelection { if case .symbol = $0.content { $0.style.fill = color } }
            }))
        }
        let lines = items.filter { if case .line = $0.content { true } else { false } }.map { $0.style.line ?? BoardLineStyle() }
        if !lines.isEmpty {
            let arrows: [(BoardLineStyle.Arrows, String)] = [(.none, "Linie"), (.end, "Pfeil am Ende"), (.start, "Pfeil am Anfang"), (.both, "Doppelpfeil")]
            entries.append(submenu("Enden", "arrow.right", arrows.map { value, title in
                check(action(title) { session.restyleLines { $0.arrows = value } }, lines.allSatisfy { $0.arrows == value })
            }))
            let dashes: [(BoardLineStyle.Dash, String)] = [(.solid, "Durchgezogen"), (.dashed, "Gestrichelt"), (.dotted, "Gepunktet")]
            entries.append(submenu("Strich", "line.diagonal", dashes.map { value, title in
                check(action(title) { session.restyleLines { $0.dash = value } }, lines.allSatisfy { $0.dash == value })
            }))
        }
        entries += imageEntries(items, session)
        entries += textEntries(items, session)
        entries += tableEntries(items, session)
        entries += drawingEntries(items, session)
        let cards = items.filter { if case .card = $0.content { true } else { false } }.map(\.id)
        if !cards.isEmpty {
            entries.append(action("In Bild umwandeln", "photo") { Task { await MediaImport.convertCards(Set(cards), in: session) } })
        }
        return entries
    }

    /// Die Strichart des Bildrahmens als dritter Abschnitt unter „Rahmen“, wie „Strich“ bei Linien.
    private static func imageDashes(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        let images = items.filter { if case .image = $0.content { true } else { false } }
        guard !images.isEmpty else { return [] }
        return [BoardMenuEntry(title: "", children: MediaStyle.dashes.map { value, title in
            check(action(title) { session.restyleSelection {
                MediaStyle.setDash(value, of: &$0)
                if case .image = $0.content, $0.style.stroke == nil { $0.style.stroke = .ink }
            } }, images.allSatisfy { ($0.style.line?.dash ?? .solid) == value && $0.style.stroke != nil })
        })]
    }

    /// Bilder aller Herkunft gleich: Maske, Schatten, Deckkraft; an einem einzelnen Bild Zuschnitt, Hintergrund und das Original.
    private static func imageEntries(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        let images = items.compactMap { item -> (BoardItem, ImagePayload)? in if case .image(let p) = item.content { (item, p) } else { nil } }
        guard !images.isEmpty else { return [] }
        let payloads = images.map(\.1)
        let rounded: (ImagePayload) -> Bool = { $0.mask == nil && ($0.cornerRadius ?? 0) > 0 }
        var masks = [
            check(action("Rechteck") { session.restyleSelection { MediaStyle.setMask(nil, cornerRadius: 0, of: &$0) } },
                  payloads.allSatisfy { $0.mask == nil && !rounded($0) }),
            check(action("Abgerundet") { session.restyleSelection { MediaStyle.setMask(nil, cornerRadius: 16, of: &$0) } },
                  payloads.allSatisfy(rounded)),
        ]
        masks += ImageMask.allCases.map { mask in
            check(action(mask.label) { session.restyleSelection { MediaStyle.setMask(mask, of: &$0) } }, payloads.allSatisfy { $0.mask == mask })
        }
        var entries = [submenu("Maske", "circle.square", masks)]
        entries.append(submenu("Schatten", "shadow", MediaStyle.shadows.map { level in
            check(action(level.name) { session.restyleSelection { if case .image = $0.content { $0.shadow = level.shadow } } }, images.allSatisfy { $0.0.shadow == level.shadow })
        }))
        entries.append(submenu("Deckkraft", "circle.lefthalf.filled", MediaStyle.opacities.map { value in
            check(action("\(Int(value * 100)) %") { session.restyleSelection { if case .image = $0.content { $0.opacity = value } } }, images.allSatisfy { $0.0.opacity == value })
        }))
        guard images.count == 1, let (item, payload) = images.first else { return entries }
        entries.append(action("Zuschneiden …", "crop") { session.present("format") { BoardInspector(session: session) } })
        if payload.crop != nil {
            entries.append(action("Zuschnitt zurücksetzen", "crop.rotate") { session.edit(item.id) { MediaImport.resetCrop(of: &$0, files: session.files) } })
        }
        if MediaImport.removesBackground {
            entries.append(action("Hintergrund entfernen", "person.crop.rectangle.badge.xmark") { Task { await MediaImport.removeBackground(item.id, payload, in: session) } })
        }
        if let file = payload.file {
            let name = payload.fileName ?? "Datei"
            entries.append(action("Original öffnen", "doc.viewfinder") { MediaPreview.present(hash: file, name: name, in: session) })
            entries.append(action("Teilen", "square.and.arrow.up") { MediaShare.present(hash: file, name: name, in: session) })
        }
        return entries
    }

    /// Schrift, Farbe und Ausrichtung für Text und Notizen.
    private static func textEntries(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        let styles = items.compactMap(\.ownTextStyle)
        guard !styles.isEmpty else { return [] }
        return [
            submenu("Schrift", "textformat", [BoardMenuEntry(title: "", children: BoardTextStyle.Family.allCases.map { family in
                check(action(family.label) { session.restyleText { $0.family = family } }, styles.allSatisfy { $0.family == family })
            }), BoardMenuEntry(title: "", children: [check(action("Fett", "bold") { let bold = !styles.allSatisfy(\.bold); session.restyleText { $0.bold = bold } }, styles.allSatisfy(\.bold))])]),
            submenu("Textfarbe", "character", palette(BoardPalette.swatches, current: styles.map(\.color)) { color in session.restyleText { $0.color = color } }),
            submenu("Ausrichtung", "text.aligncenter", BoardTextStyle.Align.allCases.map { align in
                check(action(align.label, align.symbol) { session.restyleText { $0.align = align } }, styles.allSatisfy { $0.align == align })
            }),
        ]
    }

    /// Kopfzeile, Streifen und Farbe. Kennt das Menü die Zelle unter dem Finger, folgen Einfügen, Löschen und Format an dieser Stelle,
    /// sonst Zeilen und Spalten am Ende, etwa bei Mehrfachauswahl.
    private static func tableEntries(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        let tables = items.compactMap { if case .table(let p) = $0.content { p } else { nil } }
        guard !tables.isEmpty else { return [] }
        let styles = tables.map { $0.style ?? TableStyle() }
        func flag(_ title: String, _ key: WritableKeyPath<TableStyle, Bool>) -> BoardMenuEntry {
            let on = styles.allSatisfy { $0[keyPath: key] }
            return check(action(title) { session.restyleTables { $0[keyPath: key] = !on } }, on)
        }
        let style = submenu("Tabellenstil", "tablecells", [BoardMenuEntry(title: "", children: [flag("Kopfzeile", \.headerRow), flag("Zebrastreifen", \.banding)]),
                                                           BoardMenuEntry(title: "", children: palette(BoardPalette.swatches, current: styles.map(\.tint)) { color in session.restyleTables { $0.tint = color } })])
        if items.count == 1, let item = items.first, case .table(let p) = item.content, let cell = pressedCell, cell.id == item.id,
           p.rows.indices.contains(cell.row), (0..<p.columns).contains(cell.column) {
            return [style] + tableCellEntries(item.id, p, row: cell.row, column: cell.column, session: session)
        }
        return [
            style,
            submenu("Zeilen und Spalten", "squareshape.split.3x3", [
                action("Zeile anfügen", "plus") { session.restyleSelection { item in TableGeometry.insertRow(&item, at: Int.max) } },
                action("Letzte Zeile löschen", "minus") { session.restyleSelection { item in if case .table(let p) = item.content { TableGeometry.removeRow(&item, at: p.rows.count - 1) } } },
                action("Spalte anfügen", "plus") { session.restyleSelection { item in TableGeometry.insertColumn(&item, at: Int.max) } },
                action("Letzte Spalte löschen", "minus") { session.restyleSelection { item in if case .table(let p) = item.content { TableGeometry.removeColumn(&item, at: p.columns - 1) } } },
            ]),
        ]
    }

    /// Einfügen und Löschen an einer Zelle, dazu „Zelle“, „Zeile“ und „Spalte“ mit Füllfarbe, Textfarbe, Schrift und Ausrichtung. Dieselben
    /// Einträge im Kontextmenü der Tafel und in dem der Zelle beim Bearbeiten. Die letzte Zeile und Spalte lassen sich nicht löschen.
    static func tableCellEntries(_ id: UUID, _ p: TablePayload, row r: Int, column c: Int, session: BoardSession) -> [BoardMenuEntry] {
        func structure(_ change: @escaping (inout BoardItem) -> Void) -> () -> Void { { session.edit(id, change) } }
        var rows = [action("Zeile oben einfügen", "arrow.up.to.line", run: structure { TableGeometry.insertRow(&$0, at: r) }),
                    action("Zeile unten einfügen", "arrow.down.to.line", run: structure { TableGeometry.insertRow(&$0, at: r + 1) })]
        if p.rows.count > 1 {
            var delete = action("Zeile löschen", "trash", run: structure { TableGeometry.removeRow(&$0, at: r) })
            delete.destructive = true
            rows.append(delete)
        }
        var columns = [action("Spalte links einfügen", "arrow.left.to.line", run: structure { TableGeometry.insertColumn(&$0, at: c) }),
                       action("Spalte rechts einfügen", "arrow.right.to.line", run: structure { TableGeometry.insertColumn(&$0, at: c + 1) })]
        if p.columns > 1 {
            var delete = action("Spalte löschen", "trash", run: structure { TableGeometry.removeColumn(&$0, at: c) })
            delete.destructive = true
            columns.append(delete)
        }
        return [
            submenu("Zeilen und Spalten", "squareshape.split.3x3", [BoardMenuEntry(title: "", children: rows), BoardMenuEntry(title: "", children: columns)]),
            tableFormat("Zelle", "square", .cell(r, c), id, p, session),
            tableFormat("Zeile", "rectangle.split.1x2", .row(r), id, p, session),
            tableFormat("Spalte", "rectangle.split.2x1", .column(c), id, p, session),
        ]
    }

    private static func tableFormat(_ title: String, _ symbol: String, _ scope: TableGeometry.Scope, _ id: UUID, _ p: TablePayload, _ session: BoardSession) -> BoardMenuEntry {
        let cells = TableGeometry.cells(scope, p)
        let styles = cells.map { TableGeometry.cellStyle(p, $0.row, $0.column) }
        let fills = cells.map { TableGeometry.cellFill(p, $0.row, $0.column) }
        func text(_ change: @escaping (inout BoardTextStyle) -> Void) -> () -> Void { { session.edit(id) { TableGeometry.format(&$0, scope: scope, text: change) } } }
        func fill(_ color: BoardColor?) { session.edit(id) { TableGeometry.format(&$0, scope: scope, fill: .some(color)) } }
        let bold = !styles.allSatisfy(\.bold)
        return submenu(title, symbol, [
            submenu("Füllfarbe", "paintbrush.fill", [check(action("Keine", "slash.circle") { fill(nil) }, fills.allSatisfy { $0 == nil })]
                + palette(BoardPalette.swatches, current: fills) { fill($0) }),
            submenu("Textfarbe", "character", palette(BoardPalette.swatches, current: styles.map(\.color)) { color in text { $0.color = color }() }),
            submenu("Schrift", "textformat", [
                check(action("Fett", "bold", run: text { $0.bold = bold }), styles.allSatisfy(\.bold)),
                action("Größer", "textformat.size.larger", run: text { $0.size = min($0.size + 2, 96) }),
                action("Kleiner", "textformat.size.smaller", run: text { $0.size = max($0.size - 2, 8) }),
                action("Schrift …", "textformat.alt") { session.presentTableFormat(id, scope) },
            ]),
            submenu("Ausrichtung", "text.aligncenter", BoardTextStyle.Align.allCases.map { align in
                check(action(align.label, align.symbol, run: text { $0.align = align }), styles.allSatisfy { $0.align == align })
            }),
        ])
    }

    /// Farbe und Stärke der Striche einer Zeichnung. Ab zwei Zeichnungen „Zusammenführen“, bei einer aus getrennten Teilen „Trennen“.
    private static func drawingEntries(_ items: [BoardItem], _ session: BoardSession) -> [BoardMenuEntry] {
        let drawings = items.filter { if case .drawing = $0.content { true } else { false } }
        guard !drawings.isEmpty else { return [] }
        var entries = [
            submenu("Strichfarbe", "paintpalette", palette(BoardPalette.swatches, current: []) { color in session.restyleSelection { DrawingPayload.recolor(&$0, color) } }),
            submenu("Strichstärke", "lineweight", [
                action("Dünner", "minus") { session.restyleSelection { DrawingPayload.scaleWidth(&$0, by: 0.7) } },
                action("Dicker", "plus") { session.restyleSelection { DrawingPayload.scaleWidth(&$0, by: 1.4) } },
            ]),
        ]
        if drawings.count > 1 { entries.append(action("Zusammenführen", "arrow.triangle.merge") { session.mergeDrawings() }) }
        if drawings.contains(where: { DrawingPayload.groups($0.inkOnCanvas?.strokes ?? []).count > 1 }) {
            entries.append(action("Trennen", "square.split.2x1") { session.splitDrawings() })
        }
        return entries
    }

    static func action(_ title: String, _ symbol: String? = nil, run: @escaping () -> Void) -> BoardMenuEntry {
        BoardMenuEntry(title: title, symbol: symbol, run: run)
    }

    static func submenu(_ title: String, _ symbol: String, _ children: [BoardMenuEntry]) -> BoardMenuEntry {
        BoardMenuEntry(title: title, symbol: symbol, children: children)
    }

    static func check(_ entry: BoardMenuEntry, _ on: Bool) -> BoardMenuEntry {
        var entry = entry
        entry.checked = on
        return entry
    }

    /// A palette names its colours in the board's German words; the catalog holds each in both languages, so the menus of an English app do not read German.
    static func palette(_ swatches: [(color: BoardColor, name: String)], current: [BoardColor?], pick: @escaping (BoardColor) -> Void) -> [BoardMenuEntry] {
        swatches.map { swatch in
            var entry = check(action(String(localized: String.LocalizationValue(swatch.name))) { pick(swatch.color) }, current.allSatisfy { $0 == swatch.color })
            entry.swatch = swatch.color
            return entry
        }
    }

    // MARK: Darstellung

    static func elements(_ entries: [BoardMenuEntry]) -> [UIMenuElement] {
        entries.map { entry in
            if let run = entry.run {
                let action = UIAction(title: entry.title, image: image(entry), attributes: entry.destructive ? .destructive : []) { _ in run() }
                action.state = entry.checked ? .on : .off
                return action
            }
            return UIMenu(title: entry.title, image: image(entry), options: entry.title.isEmpty ? .displayInline : [], children: elements(entry.children))
        }
    }

    private static func image(_ entry: BoardMenuEntry) -> UIImage? {
        // Ein grauer Ring um den Punkt, sonst verschwände Weiß im hellen Menü.
        if let swatch = entry.swatch {
            return UIImage(systemName: "circle.inset.filled", withConfiguration: UIImage.SymbolConfiguration(paletteColors: [UIColor(swatch.color), .systemGray]))
        }
        return entry.symbol.flatMap { UIImage(systemName: $0) }
    }

    /// Dieselben Aktionen für VoiceOver, flach mit dem Weg als Name, etwa „Füllung: Rot“. Sie hängen an der Tafel, dem einzigen
    /// Element der Fläche, und wirken auf die Auswahl.
    static func accessibilityActions(for session: BoardSession) -> [UIAccessibilityCustomAction] {
        BoardMenuEntry.flat(entries(for: session)).map { action in UIAccessibilityCustomAction(name: action.name) { _ in action.run(); return true } }
    }
}

extension BoardSession {
    /// Auf jedes gewählte Objekt, alle zusammen ein Schritt Rückgängig. Was nicht passt, lässt `body` liegen.
    func restyleSelection(_ body: (inout BoardItem) -> Void) {
        let ids = selection
        change { board in for id in ids { board.update(id, body) } }
    }

    /// Enden und Strich der gewählten Linien.
    func restyleLines(_ body: (inout BoardLineStyle) -> Void) {
        restyleSelection { item in
            guard case .line = item.content else { return }
            var line = item.style.line ?? BoardLineStyle()
            body(&line)
            item.style.line = line
        }
    }

    /// Die Schrift von Text und Notizen.
    func restyleText(_ body: (inout BoardTextStyle) -> Void) {
        restyleSelection { item in
            switch item.content {
            case .text(var p): var style = p.style ?? BoardTextStyle(); body(&style); p.style = style; item.content = .text(p)
            case .sticky(var p): var style = p.style ?? BoardTextStyle(); body(&style); p.style = style; item.content = .sticky(p)
            default: break
            }
        }
    }

    /// Kopfzeile, Streifen und Farbe der gewählten Tabellen.
    func restyleTables(_ body: (inout TableStyle) -> Void) {
        restyleSelection { item in
            guard case .table(var p) = item.content else { return }
            var style = p.style ?? TableStyle()
            body(&style)
            p.style = style
            item.content = .table(p)
        }
    }

    func copyStyle() {
        guard let item = selectedItems.first else { return }
        BoardStyleTool.copied = BoardStyleTool.style(of: item)
    }

    // MARK: Anordnen

    /// Was Ausrichten und Verteilen bewegen: je Gruppe ein Block, sonst je Objekt, sonst zögen sie Strukturen wie Spalten auseinander.
    /// Angebundene Linien fehlen, sie folgen ihren Objekten (`LinePayload.follow`).
    var arrangeUnits: [[BoardItem]] {
        var units: [[BoardItem]] = [], groups: [UUID: Int] = [:]
        for item in selectedItems {
            if case .line(let p) = item.content, p.startItem != nil || p.endItem != nil { continue }
            if let group = item.groupID, let index = groups[group] {
                units[index].append(item)
            } else {
                if let group = item.groupID { groups[group] = units.count }
                units.append([item])
            }
        }
        return units
    }

    /// Was „Gleiche Größe“ ändert: einzelne Objekte mit Rahmen. Gruppen behalten ihre Maße, Linien und Mindmaps haben keinen Rahmen zum Ziehen.
    var resizableSelection: [BoardItem] {
        selectedItems.filter { $0.groupID == nil && !$0.content.payload.hidesFrameHandles }
    }

    func align(_ alignment: BoardGeometry.Alignment) { arrange { BoardGeometry.aligned($0, alignment) } }
    func distribute(vertically: Bool) { arrange { BoardGeometry.distributed($0, vertically: vertically) } }

    /// Ein Schritt Rückgängig, jeder Block rückt als Ganzes.
    private func arrange(_ deltas: ([CGRect]) -> [CGSize]) {
        let units = arrangeUnits
        let moves = deltas(units.compactMap { BoardGeometry.bounds($0.map(\.box)) })
        let chosen = selection
        change { board in
            // Mitglieder eines gewählten Rahmens, die selbst nicht gewählt sind, ziehen mit; gewählte rücken nach ihrem eigenen Delta.
            for (unit, delta) in zip(units, moves) {
                let ids = Set(unit.map(\.id))
                board.move(ids.union(board.withFrameMembers(ids).subtracting(chosen)), by: delta, carryingMembers: false)
            }
        }
    }

    /// Alle so groß wie das unterste gewählte, Mitte und Drehung bleiben. Die Auswahl ist eine Menge ohne Reihenfolge; das unterste
    /// liegt am längsten auf der Tafel, meist die Vorlage, nach der sich neuere richten sollen.
    func matchSizes() {
        let items = resizableSelection
        let sizes = BoardGeometry.matched(items.map(\.size), keepsAspect: items.map { $0.content.payload.keepsAspect })
        change { board in
            for (item, size) in zip(items, sizes) { board.update(item.id) { $0.size = size } }
        }
    }

    func pasteStyle() {
        guard let style = BoardStyleTool.copied else { return }
        restyleSelection { BoardStyleTool.apply(style, to: &$0) }
    }
}

extension BoardItem {
    /// Trägt einen Rahmen in `style.stroke`: Formen und Bilder.
    var isFramed: Bool {
        switch content { case .shape, .image: true; default: false }
    }

    /// Die Schrift von Text und Notiz, nil bei anderen Arten.
    var ownTextStyle: BoardTextStyle? {
        switch content {
        case .text(let p): p.style ?? BoardTextStyle()
        case .sticky(let p): p.style ?? BoardTextStyle()
        default: nil
        }
    }
}
