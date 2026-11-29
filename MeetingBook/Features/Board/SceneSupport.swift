import PencilKit
import SwiftUI

// Paket S: Szenen, Suche, Handschrift, Export. `Board.scenes` trägt die Szenen, hier hängt alles an der Tafel.
//
// Kern-Funde (nicht in Paket S behebbar, kleinster sauberer Weg hier gebaut, siehe Bericht):
//  1. Der Kern bewegt die Ansicht nur mit `showAll()` (alles) und `setZoom()` (auf die aktuelle Mitte). Für den Sprung
//     auf eine Szene oder ein Suchergebnis fehlt eine öffentliche „zeige diesen Bereich"-Methode. `BoardController.reveal`
//     setzt darum `canvas` wie das private `place`. Sauberer wäre `place` intern oder ein `BoardSession.reveal`.
//  2. Eine Erkennung der Handschrift gibt es nicht: MeetingBook liest keinen Text in Zeichnungen. Gesucht wird in
//     Namen, Inhalten, Tags und Kommentaren.
//  3. Der kleine Szenen-Navigator liegt in einem Sheet, nicht als dauerhafte Leiste unten: Paket S besitzt keine Stelle in
//     `BoardView`, an der eine Leiste hängen könnte. Das `.medium`-Detent der Tafel ist dieses „unten".

// MARK: - Szenen (reine Logik)

extension CGSize {
    /// Die Größe ohne einen Streifen am rechten Rand.
    func leaving(rightEdge margin: CGFloat) -> CGSize { CGSize(width: max(width - margin, 1), height: height) }
}

extension CGPoint {
    /// Die Mitte, wenn rechts ein Streifen frei bleibt: Die Ansicht rückt um die halbe Streifenbreite nach rechts.
    func shifted(rightEdge margin: CGFloat, zoom: CGFloat) -> CGPoint { CGPoint(x: x + margin / 2 / zoom, y: y) }
}

enum BoardScenes {
    /// Zusätzliche Bilder neben dem Gesamtbild: Bereich und ein eindeutiger, von `Freihand.jpg` verschiedener Dateiname,
    /// damit große Tafeln je Szene lesbar ans Modell gehen. Leer bleibende Szenen bleiben dabei, das Bild ist dann weiß.
    static func pictures(of board: Board) -> [(name: String, area: CGRect)] {
        let scenes = board.scenes.enumerated().map { index, scene in
            let trimmed = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return ("Szene \(index + 1)" + (trimmed.isEmpty ? "" : " – \(trimmed)") + ".jpg", scene.area)
        }
        // shortcut: Höchstens `maxFramePictures` Rahmenbilder, der Rest steckt im Gesamtbild; Auswahl oder Hintergrund-Rendern, wenn das fehlt.
        // Rahmen gehen wie Szenen als eigene Bilder, der Name sagt „Rahmen“, damit er nie mit einer Szene zusammenfällt.
        let frames = board.stops.dropFirst(board.scenes.count).prefix(BoardOutput.maxFramePictures).enumerated().map { index, stop in
            ("Rahmen \(index + 1) – \(stop.name).jpg".replacingOccurrences(of: "/", with: "-"), stop.area)
        }
        return scenes + frames
    }

    /// Der nächste freie Standardname „Szene N".
    static func defaultName(in scenes: [BoardScene]) -> String {
        let taken = Set(scenes.map(\.name))
        var number = scenes.count + 1
        while taken.contains("Szene \(number)") { number += 1 }
        return "Szene \(number)"
    }

    /// Zoom und Mitte, die den Bereich formatfüllend zeigen. Anders als `BoardGeometry.fit` ohne Deckel bei 100 %:
    /// Eine bei 200 % gerahmte Szene kommt bei 200 % zurück.
    static func viewport(for area: CGRect, in size: CGSize) -> (zoom: CGFloat, center: CGPoint) {
        let wanted = min(size.width / max(area.width, 1), size.height / max(area.height, 1))
        let zoom = min(max(wanted, BoardGeometry.zoomRange.lowerBound), BoardGeometry.zoomRange.upperBound)
        return (zoom, CGPoint(x: area.midX, y: area.midY))
    }

    /// Die Szene, deren Bereich die Mitte der Ansicht enthält, sonst die mit der nächsten Mitte. nil ohne Szenen.
    static func current(in scenes: [BoardScene], viewport: CGRect) -> Int? {
        guard !scenes.isEmpty else { return nil }
        let center = CGPoint(x: viewport.midX, y: viewport.midY)
        // Der kleinste Treffer: Ein Innenrahmen (oder ein Rahmen in einer Szene) zählt vor seinem Außenrahmen, sonst käme „Nächste“ nie darüber hinaus.
        let inside = scenes.indices.filter { scenes[$0].area.contains(center) }
        if let best = inside.min(by: { scenes[$0].area.width * scenes[$0].area.height < scenes[$1].area.width * scenes[$1].area.height }) { return best }
        return scenes.indices.min { squaredDistance(scenes[$0].area, center) < squaredDistance(scenes[$1].area, center) }
    }

    /// Die nächste oder vorige Szene von der Ansicht aus, am Rand stehenbleibend. nil ohne Szenen.
    static func step(in scenes: [BoardScene], from viewport: CGRect, forward: Bool) -> BoardScene? {
        guard let current = current(in: scenes, viewport: viewport) else { return nil }
        // Überblick: Zeigt die Ansicht mehrere Halte ganz und füllt keiner sie in Breite oder Höhe, beginnt die Vorführung am ersten (zurück: am letzten),
        // nicht an dem, dessen Mitte der Ansichtsmitte am nächsten liegt. shortcut: Eine hochkant gerahmte Spalte, die die Höhe füllt, gilt als „im Blick“.
        let area = scenes[current].area
        if area.width < 0.9 * viewport.width, area.height < 0.9 * viewport.height {
            let shown = scenes.indices.filter { viewport.contains(scenes[$0].area) }
            let outer = shown.filter { i in !shown.contains { scenes[$0].area != scenes[i].area && scenes[$0].area.contains(scenes[i].area) } }
            if outer.count > 1, let first = forward ? outer.first : outer.last { return scenes[first] }
        }
        return scenes[min(max(forward ? current + 1 : current - 1, 0), scenes.count - 1)]
    }

    private static func squaredDistance(_ area: CGRect, _ point: CGPoint) -> CGFloat {
        let dx = point.x - area.midX, dy = point.y - area.midY
        return dx * dx + dy * dy
    }
}

// MARK: - Suche

enum BoardSearch {
    /// Der durchsuchbare Text eines Objekts: Name, Inhalt (`summary`, also auch Zelltext als Markdown) und erkannte Handschrift.
    static func text(of item: BoardItem, in board: Board) -> String {
        ([item.content.payload.name, item.content.payload.summary(in: board)].compactMap { $0 } + (item.tags ?? []) + (item.comments ?? []).map(\.text)).joined(separator: "\n")
    }

    /// Alle Treffer in Z-Reihenfolge, Groß- und Kleinschreibung sowie Diakritika egal.
    static func matches(_ query: String, in board: Board) -> [BoardItem] {
        let needle = folded(query)
        guard !needle.isEmpty else { return [] }
        return board.items.filter { folded(text(of: $0, in: board)).contains(needle) }
    }

    /// Eine Zeile als Beschriftung des Treffers. Eine Tabelle beginnt im Text ans Modell mit ihrer Kopfzeile in Markdown, hier ohne Striche,
    /// sonst läse VoiceOver jeden einzelnen vor.
    static func label(of item: BoardItem, in board: Board) -> String {
        let payload = item.content.payload
        // Eine angebundene Linie hat keinen eigenen Text, sie heißt nach ihren Enden, in einer Zeile. Sonst hieße jeder Pfeil nur „Linie“.
        let summary = payload.summary(in: board)
            ?? payload.connection(in: board).map { "\(payload.name): " + $0.split(whereSeparator: \.isNewline).joined(separator: " ") }
            ?? payload.name
        let first = summary.split(separator: "\n").first.map(String.init) ?? payload.name
        guard case .table = item.content, first.hasPrefix("|") else { return first }
        let cells = first.trimmingCharacters(in: CharacterSet(charactersIn: "| ")).components(separatedBy: " | ").filter { !$0.isEmpty }
        return cells.isEmpty ? payload.name : "\(payload.name): " + cells.joined(separator: ", ")
    }

    /// Die Objektliste: alles Freie, oberstes zuerst. Gesperrtes nie, auch nicht beim Bearbeiten der Gesperrten: Seine Ebene ändert
    /// sich nicht, und es hat sein eigenes Blatt „Gesperrte Objekte“.
    static func listed(in board: Board) -> [BoardItem] {
        board.items.filter { !$0.locked }.reversed()
    }

    /// Die Ebenen in der Reihenfolge der Liste, oberstes zuerst. Was die Liste nicht zeigt, bleibt auf seiner Stelle, etwa gesperrte
    /// PDF-Seiten ganz hinten. Passt die Reihenfolge nicht zu den Objekten an diesen Stellen, bleibt alles, wie es ist.
    static func reordered(_ items: [BoardItem], topFirst ids: [UUID]) -> [BoardItem] {
        let order = Array(ids.reversed()), wanted = Set(ids)
        let slots = items.indices.filter { wanted.contains(items[$0].id) }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard wanted.count == order.count, slots.count == order.count else { return items }
        var result = items
        for (slot, id) in zip(slots, order) { result[slot] = byID[id] ?? result[slot] }
        return result
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Export

enum BoardExport {
    /// Die Seiten des PDFs: je Szene und je Rahmen eine, dazu eine letzte für alles, was in keiner davon liegt; sonst der Inhaltsbereich
    /// mit Rand; leer ohne Inhalt.
    @MainActor static func pages(of board: Board) -> [CGRect] {
        let stops = board.stops.map(\.area)
        if !stops.isEmpty {
            let loose = board.items.filter { item in
                let bounds = BoardGeometry.bounds(item.box)
                return !stops.contains { $0.insetBy(dx: -1, dy: -1).contains(bounds) }
            }
            return stops + (BoardGeometry.contentArea(loose.map(\.box), margin: BoardOutput.margin).map { [$0] } ?? [])
        }
        return BoardGeometry.contentArea(board.items.map(\.box), margin: BoardOutput.margin).map { [$0] } ?? []
    }

    /// Ein mehrseitiges PDF, Formen und Text als Vektor, Striche als Bild (`InkImages`). nil ohne Inhalt.
    @MainActor static func pdf(_ board: Board, files: BoardFiles?, displayScale: CGFloat, title: String? = nil) -> URL? {
        let pages = pages(of: board)
        guard !pages.isEmpty, let url = try? TemporaryFiles.fileURL(named: fileName(title, "pdf")), let consumer = CGDataConsumer(url: url as CFURL) else { return nil }
        var media = CGRect(origin: .zero, size: pages[0].size)
        guard let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { return nil }
        for area in pages {
            let renderer = ImageRenderer(content: BoardPicture(items: board.items, area: area, scale: displayScale, files: files))
            renderer.proposedSize = ProposedViewSize(area.size)
            renderer.render { size, draw in
                let box = CGRect(origin: .zero, size: size)
                let info = withUnsafeBytes(of: box) { Data($0) }
                context.beginPDFPage([kCGPDFContextMediaBox: info] as CFDictionary)
                draw(context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        return url
    }

    /// Der Dateiname aus dem Titel der Tafel, damit mehrere Exporte auseinanderzuhalten sind. Ohne Titel „Tafel“.
    static func fileName(_ title: String?, _ ext: String) -> String {
        let clean = (title ?? "").components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return (clean.isEmpty || clean.hasPrefix(".") ? "Tafel" : clean) + "." + ext
    }

    /// Die ganze Tafel als PNG auf weißem Grund, mit `only` nur diese Objekte samt dem, was in einem gewählten Rahmen liegt.
    /// Ein einzelner Rahmen wird zum Bild seines Inhalts: beschnitten auf den Rahmen, ohne Titel und Umriss, benannt nach ihm.
    /// nil auf leerer Tafel und bei leerer Auswahl.
    @MainActor static func png(_ board: Board, only: Set<UUID>? = nil, files: BoardFiles?, displayScale: CGFloat, title: String? = nil) -> URL? {
        let shown = only.map { board.withFrameMembers($0) }
        var items = board.items.filter { shown?.contains($0.id) ?? true }, area = BoardGeometry.contentArea(items.map(\.box), margin: BoardOutput.margin), title = title
        if only?.count == 1, let frame = items.first(where: { only?.contains($0.id) == true && $0.content.isFrame && !$0.locked }) {
            items.removeAll { $0.id == frame.id }
            (area, title) = (items.isEmpty ? nil : BoardGeometry.bounds(frame.box), frame.content.frameTitle)
        }
        guard let area else { return nil }
        let scale = BoardGeometry.renderScale(area.size, displayScale: displayScale, maxEdge: 4096)
        let renderer = ImageRenderer(content: BoardPicture(items: items, area: area, scale: scale, files: files))
        renderer.proposedSize = ProposedViewSize(area.size)
        renderer.scale = scale
        guard let image = renderer.uiImage, let data = image.pngData(), let url = try? TemporaryFiles.fileURL(named: fileName(title, "png")) else { return nil }
        try? data.write(to: url)
        return url
    }
}

// MARK: - Ansicht bewegen und Szenen ändern (Kern-Fund 1)

extension BoardController {
    /// Bringt einen Tafelbereich in die Ansicht, wie das private `place`, mit optionalem Deckel (die Suche zoomt nie hinein).
    func reveal(_ area: CGRect, maxZoom: CGFloat? = nil) {
        guard !canvas.bounds.isEmpty else { return }
        var target = BoardScenes.viewport(for: area, in: canvas.bounds.size.leaving(rightEdge: barMargin))
        if let maxZoom { target.zoom = min(target.zoom, maxZoom) }
        target.center = target.center.shifted(rightEdge: barMargin, zoom: target.zoom)
        canvas.zoomScale = target.zoom
        canvas.contentOffset = BoardGeometry.offset(center: target.center, zoom: target.zoom, size: canvas.bounds.size)
        scrollViewDidZoom(canvas) // = das private follow(): Papier-Transform und viewportChanged
        session.zoomEnded()
    }
}

extension BoardSession {
    /// Der sichtbare Ausschnitt auf der Tafel, in Tafelkoordinaten.
    var viewport: CGRect { BoardGeometry.visibleRect(zoom: zoom, offset: offset, size: viewSize) }

    func addScene() {
        let area = viewport
        guard area.width > 0, area.height > 0 else { return }
        change { $0.scenes.append(BoardScene(name: BoardScenes.defaultName(in: $0.scenes), area: area)) }
    }

    func reframeScene(_ id: UUID) {
        let area = viewport
        guard area.width > 0, area.height > 0 else { return }
        change { board in
            guard let index = board.scenes.firstIndex(where: { $0.id == id }) else { return }
            board.scenes[index].area = area
        }
    }

    func renameScene(_ id: UUID, to name: String) {
        change { board in
            guard let index = board.scenes.firstIndex(where: { $0.id == id }) else { return }
            board.scenes[index].name = name
        }
    }

    func removeScenes(_ offsets: IndexSet) { change { $0.scenes.remove(atOffsets: offsets) } }
    func moveScenes(_ offsets: IndexSet, to destination: Int) { change { $0.scenes.move(fromOffsets: offsets, toOffset: destination) } }

    func jump(to scene: BoardScene) { controller?.reveal(scene.area) }

    func stepScene(forward: Bool) {
        guard let scene = BoardScenes.step(in: board.stops, from: viewport, forward: forward) else { return }
        controller?.reveal(scene.area)
    }

    /// Suchtreffer: auswählen und in die Ansicht holen, ohne weiter hineinzuzoomen.
    func jump(to item: BoardItem) {
        select([item.id])
        controller?.reveal(BoardGeometry.bounds(item.box).insetBy(dx: -BoardOutput.margin, dy: -BoardOutput.margin), maxZoom: zoom)
    }

    var listedItems: [BoardItem] { BoardSearch.listed(in: board) }

    /// Ein Schritt Rückgängig, Gesperrtes bleibt (`Board.remove`).
    func delete(_ ids: Set<UUID>) { change { $0.remove(ids) } }

    func reorderListed(_ topFirst: [UUID]) { change { $0.items = BoardSearch.reordered($0.items, topFirst: topFirst) } }
}

// MARK: - Leiste und Sheets

/// Die Einträge im Menü „Ansicht“: Szene sichern und springen, als eine Zeile kleiner Tasten. Die Blätter mit Navigator, Export
/// und Suche öffnet `BoardViewMenu` daneben.
struct SceneMenuEntries: View {
    let session: BoardSession

    var body: some View {
        ControlGroup {
            Button("Voriger Rahmen oder Szene", systemImage: "chevron.backward") { session.stepScene(forward: false) }.disabled(session.board.stops.isEmpty)
            Button("Szene sichern", systemImage: "plus.rectangle.on.rectangle") { session.addScene() }.disabled(session.isEmpty)
            Button("Nächster Rahmen oder Szene", systemImage: "chevron.forward") { session.stepScene(forward: true) }.disabled(session.board.stops.isEmpty)
        }
    }
}

/// Der Szenen-Navigator plus Export, als Sheet (Kern-Fund 3). Ordnen über `onMove`, löschen über `onDelete`, umbenennen im Feld.
struct BoardScenesSheet: View {
    let session: BoardSession
    @Environment(\.displayScale) private var displayScale
    @State private var pdf: URL?
    @State private var png: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Szene hier sichern", systemImage: "plus.rectangle.on.rectangle") { session.addScene() }
                        .frame(minHeight: 44)
                }
                if session.board.scenes.isEmpty {
                    Section {
                        Text("Noch keine Szenen. „Szene hier sichern“ hält den aktuellen Ausschnitt fest.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section("Szenen") {
                        ForEach(session.board.scenes) { scene in SceneRow(session: session, scene: scene) }
                            .onMove { session.moveScenes($0, to: $1) }
                            .onDelete { session.removeScenes($0) }
                    }
                }
                if !session.board.frames.isEmpty {
                    Section("Rahmen") { ForEach(session.board.frames) { FrameRow(session: session, frame: $0) } }
                }
                Section("Export") { BoardExportLinks(pdf: pdf, png: png) }
            }
            .navigationTitle("Szenen und Rahmen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } }
            }
            .task(id: session.board) {
                pdf = BoardExport.pdf(session.board, files: session.files, displayScale: displayScale)
                png = BoardExport.png(session.board, files: session.files, displayScale: displayScale)
            }
        }
    }
}

/// Teilen als PDF und PNG, in den Szenen der Tafel und in der Bibliothek.
struct BoardExportLinks: View {
    let pdf: URL?
    let png: URL?

    var body: some View {
        if let pdf {
            ShareLink("Als PDF teilen", item: pdf, preview: SharePreview(pdf.lastPathComponent))
                .frame(minHeight: 44)
        }
        if let png {
            ShareLink("Als PNG teilen", item: png, preview: SharePreview(png.lastPathComponent))
                .frame(minHeight: 44)
        }
        if pdf == nil, png == nil {
            Text("Kein Inhalt zum Exportieren.").foregroundStyle(.secondary)
        }
    }
}

/// Ein Rahmen im Navigator: springen und umbenennen, wie bei einer Szene.
private struct FrameRow: View {
    let session: BoardSession
    let frame: BoardItem
    @State private var title = ""
    @FocusState private var focused: Bool

    private var current: String { if case .frame(let payload) = frame.content { payload.title } else { "" } }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                session.jump(to: BoardScene(id: frame.id, name: current, area: BoardGeometry.bounds(frame.box)))
                session.dismissSheet()
            } label: {
                Image(systemName: "rectangle.dashed").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Zum Rahmen \(current) springen")

            TextField("Name des Rahmens", text: $title)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(commit)
        }
        .onAppear { title = current }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != current else { return }
        session.edit(frame.id) { item in
            guard case .frame(var payload) = item.content else { return }
            payload.title = trimmed
            item.content = .frame(payload)
        }
    }
}

/// Eine Zeile im Navigator: springen, umbenennen (erst beim Abschluss ein Rückgängig-Schritt), neu rahmen.
private struct SceneRow: View {
    let session: BoardSession
    let scene: BoardScene
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Button {
                session.jump(to: scene)
                session.dismissSheet()
            } label: {
                // 44 pt am Label, nicht am Button: bei `.plain` ist nur das Label die Trefferfläche.
                Image(systemName: "dot.viewfinder").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Zur Szene \(scene.name) springen")

            TextField("Name der Szene", text: $name)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(commit)

            Button {
                session.reframeScene(scene.id)
            } label: {
                Image(systemName: "viewfinder.rectangular").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Szene \(scene.name) neu rahmen")
        }
        .onAppear { name = scene.name }
        .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != scene.name else {
            if trimmed.isEmpty { name = scene.name }
            return
        }
        session.renameScene(scene.id, to: trimmed)
    }
}

/// Die Objektliste mit Suche. Das Papier ist für VoiceOver verborgen, hier liegt der Weg zu jedem Objekt. Ohne Suchwort steht alles
/// Freie da, oberstes zuerst: Tippen wählt und holt es in die Ansicht, Wischen löscht, Ziehen ordnet die Ebenen. VoiceOver hat je Zeile
/// dazu „Zur Auswahl hinzufügen“, so entsteht ohne Gesten eine Auswahl für „Anordnen“. Umbenennen fehlt: Der Name ist der Inhalt, den auch das Modell liest.
struct BoardSearchSheet: View {
    let session: BoardSession
    @State private var query = ""

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var rows: [BoardItem] { searching ? BoardSearch.matches(query, in: session.board) : session.listedItems }

    var body: some View {
        let shown = rows
        NavigationStack {
            List {
                if shown.isEmpty {
                    Text(searching ? "Nichts gefunden." : "Nichts zum Wählen. Gesperrtes steht unter „Gesperrte Objekte“.").foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                            // Die Suche findet auch Gesperrtes, etwa Text auf einer PDF-Seite. Löschen lässt es sich nicht (`Board.remove`).
                            row(item, at: index, of: shown).moveDisabled(searching).deleteDisabled(item.locked)
                        }
                        .onDelete { offsets in session.delete(Set(offsets.map { shown[$0].id })) }
                        .onMove { offsets, destination in
                            var ids = shown.map(\.id)
                            ids.move(fromOffsets: offsets, toOffset: destination)
                            session.reorderListed(ids)
                        }
                    } header: {
                        if !searching { Text(shown.count == 1 ? "1 Objekt, oberstes zuerst" : "\(shown.count) Objekte, oberstes zuerst") }
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "In der Tafel suchen")
            .navigationTitle("Objekte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } }
            }
            .onSubmit(of: .search) {
                guard let first = shown.first else { return }
                session.jump(to: first)
                session.dismissSheet()
            }
        }
    }

    private func row(_ item: BoardItem, at index: Int, of rows: [BoardItem]) -> some View {
        let chosen = session.selection.contains(item.id), name = LockedItemsSheet.name(of: item, in: session.board)
        return Button {
            session.jump(to: item)
            session.dismissSheet()
        } label: {
            Label(name, systemImage: chosen ? "checkmark.circle.fill" : item.locked ? "lock" : "arrow.right.circle")
        }
        .frame(minHeight: 44)
        .accessibilityLabel(item.locked ? "\(name), gesperrt" : name)
        .accessibilityValue(chosen ? "gewählt" : "")
        // Ziehen in der Liste geht mit VoiceOver nur mühsam, darum je Zeile ein Schritt nach vorn oder hinten.
        .accessibilityActions {
            // Gesperrtes lässt sich nur in „Gesperrte bearbeiten“ wählen (`selectable`).
            if !item.locked || session.editingLocked {
                Button(chosen ? "Aus der Auswahl nehmen" : "Zur Auswahl hinzufügen") { session.toggle(item.id) }
            }
            if !searching, index > 0 { Button("Eine Ebene nach vorn") { step(index, to: index - 1, in: rows) } }
            if !searching, index < rows.count - 1 { Button("Eine Ebene nach hinten") { step(index, to: index + 1, in: rows) } }
        }
    }

    private func step(_ index: Int, to other: Int, in rows: [BoardItem]) {
        var ids = rows.map(\.id)
        ids.swapAt(index, other)
        session.reorderListed(ids)
    }
}
