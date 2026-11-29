import SwiftUI

/// Die Tafel über dem Buch. „Schließen“ verliert nichts, jede Änderung liegt schon im Arbeitsordner; das Dokument schreibt der Gastgeber.
/// „Übernehmen“ in einen Chat, „Fragen“ und die Leiste eines Laufs gibt es in MeetingBook nicht.
struct BoardView: View {
    let session: BoardSession
    /// Das Schließen selbst macht die Elternansicht.
    let onFinish: () -> Void
    @State private var confirmingNew = false

    var body: some View {
        @Bindable var session = session
        NavigationStack {
            ZStack {
                BoardSurface(session: session)
                BoardHandleLayer(session: session)
                MindMapLayer(session: session)
                BoardMarkerLayer(session: session)
                LockedItemsLayer(session: session)
                BoardEditorLayer(session: session)
            }
            .coordinateSpace(name: BoardHandleLayer.space)
            .ignoresSafeArea()
            // Was frei zu sehen bleibt, ohne Leisten und Tastatur. Beim Schreiben in einer Mindmap rückt die Ansicht danach.
            .overlay {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .global), initial: true) { _, frame in session.openArea = frame }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background { FoldReader { session.fold = $0 } }
            .overlay(alignment: .bottomTrailing) { BoardMinimap(session: session) }
            .overlay(alignment: .topLeading) {
                HStack {
                    BoardZoomMenu(session: session)
                    LockedEditingBanner(session: session)
                    TagFilterBanner(session: session)
                    #if DEBUG
                    BoardTurnButton()
                    #endif
                }
                .padding(8)
            }
            // Ohne Titel: Er kostete auf dem Außendisplay 58 pt Fläche.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: $session.sheet) { sheet in
                sheet.content.presentationDetents([.medium, .large])
            }
            // Alert statt Dialog: Der Dialog wird auf breiten Displays zum Popover ohne „Abbrechen“ mitten auf der Tafel.
            .alert("Neue Tafel beginnen?", isPresented: $confirmingNew) {
                Button("Tafel leeren", role: .destructive) { session.reset() }
                Button("Abbrechen", role: .cancel) { }
            } message: {
                Text("Alles auf dieser Tafel geht verloren.")
            }
            .alert("Passt nicht auf die Tafel", isPresented: Binding(get: { session.refusal != nil }, set: { if !$0 { session.refusal = nil } })) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(session.refusal ?? "")
            }
        }
    }

    /// Das System setzt alles auf dem Duo an die Seite. Was nicht passt, wandert unter „Weitere“: zuerst, was am seltensten gebraucht wird, nie Schließen.
    /// „Weitere“ ist das einzige Mehr-Menü der Tafel. Außer beim Zeichnen und Auswählen steht es immer da, weil es `BoardMoreEntries` trägt,
    /// das Ausgeblendete setzt das System davor.
    /// Auf dem Außendisplay hochkant passen fünf Tasten (im Simulator gemessen): die vier mit hoher Priorität, Hinzufügen, Zeichnen, Rückgängig, Ansicht,
    /// und Text. Notiz und Tabelle stehen zusätzlich einzeln da, wo die Leiste Platz hat, sonst unter „Weitere“.
    /// Priorität und das Mehr-Menü des Systems gibt es erst ab iOS 27; davor steht die Leiste in fester Reihenfolge mit einem eigenen „Weitere“.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Schließen", systemImage: "xmark", action: close) }
        .boardPriority(.top)
        switch session.mode {
        case .drawing:
            ToolbarItem(placement: .primaryAction) { undoButton }.boardPriority(.high)
            ToolbarItem(placement: .primaryAction) { redoButton }
            ToolbarItem(placement: .primaryAction) {
                Toggle("Finger", systemImage: "hand.draw", isOn: Bindable(session).fingerDraws)
            }
            .boardPriority(.high)
            ToolbarItem(placement: .primaryAction) {
                Button("Fertig", systemImage: "checkmark.circle") { session.endDrawing() }
            }
            .boardPriority(.high)
        case .selecting:
            ToolbarItem(placement: .primaryAction) { undoButton }.boardPriority(.high)
            ToolbarItem(placement: .primaryAction) { redoButton }
            ToolbarItem(placement: .primaryAction) {
                Button("Auswahl beenden", systemImage: "checkmark.circle") { session.endSelecting() }
            }
            .boardPriority(.high)
        case .normal:
            ToolbarItem(placement: .primaryAction) { BoardInsertMenu(session: session) }.boardPriority(.high)
            ToolbarItem(placement: .primaryAction) { BoardInsertButton(kind: .text, session: session) }
            ToolbarItem(placement: .primaryAction) { BoardInsertButton(kind: .sticky, session: session) }
            ToolbarItem(placement: .primaryAction) { BoardInsertButton(kind: .table, session: session) }.boardPriority(.low)
            ToolbarItem(placement: .primaryAction) { DrawingToolbarEntry(session: session) }.boardPriority(.high)
            ToolbarItem(placement: .primaryAction) { undoButton }.boardPriority(.high)
            ToolbarItem(placement: .primaryAction) { redoButton }.boardPriority(.low)
            ToolbarItem(placement: .primaryAction) { BoardViewMenu(session: session) }.boardPriority(.high)
            if #available(iOS 27, *) {
                ToolbarOverflowMenu { BoardMoreEntries(session: session, confirmingNew: $confirmingNew) }
            } else {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Weitere", systemImage: "ellipsis.circle") { BoardMoreEntries(session: session, confirmingNew: $confirmingNew) }
                }
            }
        }
    }

    private func close() {
        session.settle()
        onFinish()
    }

    private var undoButton: some View {
        Button("Rückgängig", systemImage: "arrow.uturn.backward") { session.undo() }.disabled(!session.canUndo)
    }

    private var redoButton: some View {
        Button("Wiederholen", systemImage: "arrow.uturn.forward") { session.redo() }.disabled(!session.canRedo)
    }
}

/// Die Stufen, nach denen das System ab iOS 27 ausblendet. `top` steht für „höher als hoch“, also nie unter „Weitere“.
enum BoardToolbarPriority { case top, high, low }

extension ToolbarContent {
    @ToolbarContentBuilder func boardPriority(_ priority: BoardToolbarPriority) -> some ToolbarContent {
        if #available(iOS 27, *) {
            switch priority {
            case .top: visibilityPriority(ToolbarItemVisibilityPriority(higherThan: .high))
            case .high: visibilityPriority(.high)
            case .low: visibilityPriority(.low)
            }
        } else {
            self
        }
    }
}

/// Jede Art, die auf die Tafel kommt, in den Abschnitten von „Hinzufügen“. Das Menü wird daraus gebaut, die Tests prüfen den Aufbau.
enum BoardInsert: CaseIterable, Identifiable {
    case rectangle, oval, library, line, arrow, mindmap, text, sticky, table, photos, camera, scan, file, pdf

    /// Je eine Zeile kleiner Tasten (`ControlGroup`, höchstens drei), nur Datei und PDF als Zeilen: 13 Zeilen zu 42 pt brauchten auf dem
    /// Außendisplay 610 pt, ein Menü der Leiste beginnt dort aber erst unter der Statusleiste bei 174 pt und hätte gescrollt (im Simulator
    /// gemessen). Ab den Bedienungshilfe-Größen macht das System aus jeder Taste eine Zeile, dann scrollt jedes Menü.
    static let rows: [[BoardInsert]] = [[.rectangle, .oval, .library], [.line, .arrow, .mindmap], [.text, .sticky, .table], [.photos, .camera, .scan]]
    static let lists: [[BoardInsert]] = [[.file, .pdf]]
    static var sections: [[BoardInsert]] { rows + lists }

    var id: Self { self }

    var title: String {
        switch self {
        case .rectangle: "Rechteck"
        case .oval: "Oval"
        case .line: "Linie"
        case .arrow: "Pfeil"
        case .text: "Text"
        case .sticky: "Notiz"
        case .table: "Tabelle"
        case .mindmap: "Mindmap"
        case .photos: "Fotos"
        case .camera: "Kamera"
        case .scan: "Scannen"
        case .file: "Datei"
        case .pdf: "PDF importieren"
        case .library: "Bibliothek"
        }
    }

    var symbol: String {
        switch self {
        case .rectangle: "rectangle"
        case .oval: "circle"
        case .line: "line.diagonal"
        case .arrow: "arrow.right"
        case .text: "textformat"
        case .sticky: "note.text"
        case .table: "tablecells"
        case .mindmap: "point.3.filled.connected.trianglepath.dotted"
        case .photos: "photo.on.rectangle"
        case .camera: "camera"
        case .scan: "doc.viewfinder"
        case .file: "folder"
        case .pdf: "doc.richtext"
        case .library: "square.on.circle"
        }
    }

    /// Fotos, Kamera, Scannen und Datei öffnen eine Auswahl des Systems, alles andere legt gleich etwas hin oder öffnet ein Blatt der Tafel.
    var media: MediaSource? {
        switch self {
        case .photos: .photos
        case .camera: .camera
        case .scan: .scanner
        case .file: .files
        default: nil
        }
    }

    @MainActor func isAvailable(in session: BoardSession) -> Bool {
        if let media { return media.isAvailable }
        // Ein PDF wird Bilder, und die brauchen den Speicher der Tafel.
        return self != .pdf || session.files != nil
    }

    /// Für alles außer den Auswahlen des Systems, die braucht `BoardInsertMenu`.
    @MainActor func add(to session: BoardSession) {
        switch self {
        case .rectangle: session.addShape(.rectangle)
        case .oval: session.addShape(.oval)
        case .line: session.addLine(arrows: .none)
        case .arrow: session.addLine(arrows: .end)
        case .text: session.addText()
        case .sticky: session.addSticky()
        case .table: session.addTable()
        case .mindmap: session.addMindMap()
        // Ein Blatt der Tafel, keine zweite Auswahl: Es trägt Kennwort, Seitenzahl und Fortschritt.
        case .pdf: session.present("pdf") { PDFImportSheet(session: session) }
        case .library: session.present("formenbibliothek") { ShapeLibrary(session: session) }
        case .photos, .camera, .scan, .file: break
        }
    }
}

/// „Hinzufügen“: jede Art in zwei Tipps. Die Auswahlflächen hängen hier an der Taste, siehe `MediaPickers`.
struct BoardInsertMenu: View {
    let session: BoardSession
    @State private var source: MediaSource?

    var body: some View {
        Menu("Hinzufügen", systemImage: "plus") {
            ForEach(BoardInsert.rows, id: \.self) { row in ControlGroup { buttons(row) } }
            ForEach(BoardInsert.lists, id: \.self) { list in Section { buttons(list) } }
        }
        .modifier(MediaPickers(session: session, source: $source))
    }

    private func buttons(_ kinds: [BoardInsert]) -> some View {
        ForEach(kinds) { kind in
            Button(kind.title, systemImage: kind.symbol) {
                if let media = kind.media { source = media } else { kind.add(to: session) }
            }
            .disabled(!kind.isAvailable(in: session))
        }
    }
}

/// Text, Notiz und Tabelle einzeln in der Leiste, für die Displays, auf denen Platz ist.
struct BoardInsertButton: View {
    let kind: BoardInsert
    let session: BoardSession

    var body: some View {
        Button(kind.title, systemImage: kind.symbol) { kind.add(to: session) }
    }
}

/// „Ansicht“: Raster, Hilfslinien, Szenen und Export, die Objektliste mit Suche, die gesperrten Objekte. Was sich auf die ganze Tafel bezieht und nichts ändert,
/// was man gewählt hat.
struct BoardViewMenu: View {
    let session: BoardSession

    var body: some View {
        Menu("Ansicht", systemImage: "eye") {
            GridMenuEntries(session: session)
            SceneMenuEntries(session: session)
            // Die Blätter der Tafel als eine Zeile kleiner Tasten, als Zeilen reichte das Menü auf dem Außendisplay nicht ohne Scrollen.
            ControlGroup {
                Button("Szenen, Rahmen und Export", systemImage: "rectangle.3.group") { session.present("szenen") { BoardScenesSheet(session: session) } }
                Button("Objekte", systemImage: "list.bullet.rectangle") { session.present("suche") { BoardSearchSheet(session: session) } }.disabled(session.isEmpty)
                Button("Gesperrte Objekte", systemImage: "lock.rectangle.stack") { session.present("gesperrt") { LockedItemsSheet(session: session) } }.disabled(session.lockedItems.isEmpty)
            }
        }
        .menuActionDismissBehavior(.enabled)
    }
}

/// Im Menü „Weitere“ des Systems: was sich auf die Auswahl bezieht, dazu Alles zeigen, Diagrammverbindungen und Neue Tafel.
struct BoardMoreEntries: View {
    let session: BoardSession
    @Binding var confirmingNew: Bool
    /// Das Menü baut seinen Inhalt nicht beim Öffnen, sondern mit der Ansicht (im Simulator geprüft). Zurück aus einer anderen App,
    /// wo Neueres kopiert sein kann, baut es neu. shortcut: Eine App daneben auf demselben Schirm erreicht das erst mit der nächsten Änderung an der Tafel.
    @Environment(\.scenePhase) private var scenePhase
    /// Was diese App selbst kopiert, etwa den Markdown der Mindmap, meldet das System, auch während die Tafel offen bleibt.
    @State private var pasteboardChanges = 0

    private var overview: some View {
        Section {
            Button("Objekte auswählen", systemImage: "checkmark.circle") { session.beginSelecting() }.disabled(session.isEmpty)
            Button("Alles auswählen", systemImage: "selection.pin.in.out") { session.selectAll() }.disabled(session.isEmpty)
            Button("Alles zeigen", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.showAll() }.disabled(session.isEmpty)
            Button(session.showsMinimap ? "Minikarte ausblenden" : "Minikarte zeigen", systemImage: "map") { session.showsMinimap.toggle() }.disabled(session.isEmpty)
            Button("Alle Kommentare und Tags", systemImage: "tag") { session.present("tags") { BoardNotesSheet(session: session) } }.disabled(session.isEmpty)
        }
    }

    var body: some View {
        let selected = !session.selection.isEmpty, locked = session.hasLockedSelection
        let _ = (scenePhase, pasteboardChanges)
        Group {
            // Ohne Auswahl stehen die Einträge ohne Auswahl vorn: alles Weitere darunter wäre ausgegraut.
            if !selected { overview }
            MindMapMenuEntries(session: session)
            // Gesperrtes, wählbar nur in „Gesperrte bearbeiten“, lässt sich hier entsperren, kopieren und duplizieren, aber nicht ändern.
            // „Entsperren“ steht dann vorn: Das System setzt das Ausgeblendete davor, am Platz von „Sperren“ läge es hochkant unter dem Rand.
            if locked {
                Section { Button("Entsperren", systemImage: "lock.open") { session.toggleLock() } }
            }
            Section {
                Button("Kommentare und Tags", systemImage: "text.bubble") { if let id = session.selectedItems.first?.id { session.present("anmerkungen") { ItemNotesSheet(session: session, id: id) } } }.disabled(session.selection.count != 1)
                Button("Format", systemImage: "paintbrush") { session.present("format") { BoardInspector(session: session) } }.disabled(session.selection.count != 1 || locked)
                Button("Kopieren", systemImage: "doc.on.doc") { session.copySelection() }.disabled(!selected)
                // „Einsetzen“ wie der Knopf des Systems, der die Zwischenablage liest, ohne dass iOS nachfragt.
                if session.pastesOwnCopy {
                    Button("Einsetzen", systemImage: "doc.on.clipboard") { session.paste() }
                } else {
                    PasteButton(payloadType: BoardPasted.self) { MediaImport.paste($0, in: session) }
                }
                Button("Duplizieren", systemImage: "plus.square.on.square") { session.duplicateSelection() }.disabled(!selected)
                Button("Löschen", systemImage: "trash", role: .destructive) { session.deleteSelection() }.disabled(!selected || locked)
            }
            Section {
                Button("Nach vorn", systemImage: "square.3.layers.3d.top.filled") { session.selectionToFront() }.disabled(!selected || locked)
                Button("Nach hinten", systemImage: "square.3.layers.3d.bottom.filled") { session.selectionToBack() }.disabled(!selected || locked)
                Button("Gruppieren", systemImage: "square.on.square.dashed") { session.groupSelection() }.disabled(session.selection.count < 2 || locked)
                Button("Gruppe auflösen", systemImage: "square.dashed") { session.ungroupSelection() }.disabled(!session.selectedItems.contains { $0.groupID != nil } || locked)
                BoardMenuView(entries: BoardContextMenu.arrangeEntries(for: session))
                if !locked { Button("Sperren", systemImage: "lock") { session.toggleLock() }.disabled(!selected) }
            }
            if selected { overview }
            // Stil, Kombinieren, Aufteilen und Hintergrund entfernen ändern das Gewählte.
            if !locked { ShapeMenuEntries(session: session) }
            LineMenuEntries(session: session)
            TableMenuEntries(session: session)
            if !locked { MediaMenuEntries(session: session) }
            Button("Neue Tafel", systemImage: "square.dashed.inset.filled", role: .destructive) { confirmingNew = true }.disabled(session.isEmpty && !session.canUndo)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in pasteboardChanges += 1 }
    }
}

/// Die genaue Zoomstufe als Anzeige und Wahl.
struct BoardZoomMenu: View {
    let session: BoardSession

    var body: some View {
        Menu {
            Button("Alles zeigen", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.showAll() }
            ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { (level: Double) in
                Button("\(Int(level * 100)) %") { session.setZoom(level) }
            }
        } label: {
            Text("\(Int((session.zoom * 100).rounded())) %")
                .font(.footnoteText)
                .monospacedDigit()
                .foregroundStyle(Palette.textPrimary)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(Palette.onComposer, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .menuActionDismissBehavior(.enabled)
        .accessibilityLabel("Zoom")
        .accessibilityValue("\(Int((session.zoom * 100).rounded())) Prozent")
    }
}

/// Rahmen und Griffe über der Tinte, in Fensterpunkten, damit sie in jedem Zoom gleich groß sind. Nur die Griffe nehmen Finger an, alles andere fällt auf die Fläche durch.
struct BoardHandleLayer: View {
    static let space = "tafel"
    private static var accent: Color { Palette.boardAccent }
    let session: BoardSession

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            // An einer gewählten Mindmap zeigt nur der Rahmen am Knoten, was gewählt ist. Griffe hat sie keine. Den Rahmen am Knoten gibt
            // es nur im normalen Modus, in „Objekte auswählen“ zeigt die Mindmap ihre Umrandung wie jedes Objekt.
            if session.mode != .drawing, let frame = session.selectionFrame, session.selectedMindMap == nil || session.mode != .normal {
                outline(frame)
                // Die eigenen Griffe zuerst: Ihre Ziele reichen über die Kante, darüber behalten die Rahmengriffe ihr ganzes Ziel.
                ForEach(session.payloadHandles) { handle in
                    payloadHandleView(handle)
                }
                ForEach(session.frameHandles, id: \.self) { handle in
                    handleView(handle, frame: frame)
                }
                // Warum es keine Griffe gibt: nicht nur am Fehlen sichtbar.
                if session.hasLockedSelection {
                    let corner = BoardGeometry.view(frame.world(CGPoint(x: frame.size.width / 2, y: -frame.size.height / 2)), zoom: session.zoom, offset: session.offset)
                    Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(Self.accent).position(corner).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            if let band = session.band { bandView(band) }
            GuideLayer(session: session)
            LineSelectionLayer(session: session)
        }
        .allowsHitTesting(session.mode != .drawing)
    }

    private func outline(_ frame: BoardGeometry.Box) -> some View {
        Path { path in
            let corners = frame.corners.map { BoardGeometry.view($0, zoom: session.zoom, offset: session.offset) }
            path.addLines(corners)
            path.closeSubpath()
            // Der Stiel zeigt, dass der Griff zum Drehen zum Rahmen gehört.
            if session.frameHandles.contains(.rotate) {
                let middle = BoardGeometry.view(frame.world(CGPoint(x: 0, y: -frame.size.height / 2)), zoom: session.zoom, offset: session.offset)
                path.move(to: middle)
                path.addLine(to: BoardGeometry.handlePoints(.rotate, box: frame, zoom: session.zoom, offset: session.offset).dot)
            }
        }
        .stroke(Self.accent, lineWidth: 1.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func dot(at center: CGPoint, in target: CGPoint, turning: Bool = false) -> some View {
        Circle().fill(.white).overlay(Circle().stroke(Self.accent, lineWidth: 2))
            .overlay {
                if turning { Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .bold)).foregroundStyle(Self.accent) }
            }
            .frame(width: turning ? 22 : 14, height: turning ? 22 : 14)
            .offset(x: center.x - target.x, y: center.y - target.y)
            .frame(width: BoardGeometry.handleTarget, height: BoardGeometry.handleTarget)
            .contentShape(Rectangle())
            .position(target)
    }

    private func handleView(_ handle: BoardGeometry.Handle, frame: BoardGeometry.Box) -> some View {
        let points = BoardGeometry.handlePoints(handle, box: frame, zoom: session.zoom, offset: session.offset)
        return dot(at: points.dot, in: points.target, turning: handle == .rotate)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { session.dragHandle(handle, start: $0.startLocation, location: $0.location) }
                .onEnded { _ in session.endHandleDrag() })
            .accessibilityLabel(handle.label)
    }

    private func payloadHandleView(_ handle: BoardPayloadHandle) -> some View {
        let world = session.selectedItems.first?.box.world(handle.local) ?? .zero
        let point = BoardGeometry.view(world, zoom: session.zoom, offset: session.offset)
        return dot(at: point, in: point)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { session.dragPayloadHandle(handle, location: $0.location) }
                .onEnded { _ in session.endHandleDrag() })
            .accessibilityLabel(handle.label)
    }

    private func bandView(_ band: CGRect) -> some View {
        let origin = BoardGeometry.view(band.origin, zoom: session.zoom, offset: session.offset)
        return Rectangle()
            .strokeBorder(Self.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .background(Self.accent.opacity(0.08))
            .frame(width: band.width * session.zoom, height: band.height * session.zoom)
            .position(x: origin.x + band.width * session.zoom / 2, y: origin.y + band.height * session.zoom / 2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Die Ebene für Texteingaben, über dem inerten Papier. Sie sitzt auf dem Objekt, solange es bearbeitet wird.
struct BoardEditorLayer: View {
    let session: BoardSession

    var body: some View {
        if let id = session.editingID, let item = session.board.item(id) {
            let place = BoardGeometry.view(item.center, zoom: session.zoom, offset: session.offset)
            BoardItemEditor(item: item, session: session)
                .frame(width: item.size.width, height: item.size.height)
                .rotationEffect(.radians(item.rotation))
                .scaleEffect(session.zoom)
                .position(place)
                // Beim Tippen steht das Feld genau am Text. Legt man einen Knoten an, gleitet es mit der Mindmap an seinen Platz.
                .transaction { if $0.mindMapTyping { $0.animation = nil } }
        }
    }
}

/// Welche Eingabe zu welchem Objekt gehört. Die Eingaben liegen in den Dateien der Pakete, Tippen läuft über `session.previewEdit`.
struct BoardItemEditor: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        switch item.content {
        case .text(let payload):
            // Nur den Text setzen, sonst verliert ein Zeichen den Stil, den die Leiste oder eine frühere Bearbeitung gesetzt hat.
            TextItemEditor(text: payload.text) { text in
                var new = payload
                new.text = text
                session.previewEdit(item.id) { $0.content = .text(new) }
            }
        case .sticky(let payload):
            TextItemEditor(text: payload.text) { text in
                var new = payload
                new.text = text
                session.previewEdit(item.id) { $0.content = .sticky(new) }
            }
        case .shape(let payload):
            TextItemEditor(text: payload.text ?? "") { text in
                var new = payload
                new.text = text
                session.previewEdit(item.id) { $0.content = .shape(new) }
            }
        case .line(let payload): LineItemEditor(payload: payload, item: item, session: session)
        case .table(let payload): TableItemEditor(payload: payload, item: item, session: session)
        case .mindMap: MindMapItemEditor(item: item, session: session)
        case .symbol, .image, .drawing, .card, .frame: EmptyView()
        }
    }
}

/// Format des gewählten Objekts. Jede Art bringt ihren Inspector mit.
struct BoardInspector: View {
    let session: BoardSession

    var body: some View {
        NavigationStack {
            Form {
                if let item = session.selectedItems.first {
                    switch item.content {
                    case .shape, .symbol: ShapeInspector(item: item, session: session)
                    case .text, .sticky: TextInspector(item: item, session: session)
                    case .line: LineInspector(item: item, session: session)
                    case .table: TableInspector(item: item, session: session)
                    case .image, .card: MediaInspector(item: item, session: session)
                    case .drawing: DrawingInspector(item: item, session: session)
                    case .mindMap: MindMapOutlineRows(itemID: item.id, session: session)
                    case .frame: FrameInspector(item: item, session: session)
                    }
                }
            }
            .navigationTitle("Format")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", systemImage: "checkmark") { session.dismissSheet() }
                }
            }
        }
    }
}

#if DEBUG
/// `-tafelDrehen` für UI-Tests: `XCUIDevice` dreht das Duo-Profil im Simulator nicht.
private struct BoardTurnButton: View {
    var body: some View {
        if ProcessInfo.processInfo.arguments.contains("-tafelDrehen") {
            Button("Drehen") {
                let scene = UIApplication.shared.connectedScenes.first { $0.activationState == .foregroundActive } as? UIWindowScene
                let upright = scene?.effectiveGeometry.interfaceOrientation.isPortrait != false
                scene?.requestGeometryUpdate(.iOS(interfaceOrientations: upright ? .landscapeLeft : .portrait))
            }
            .frame(minHeight: 44)
        }
    }
}
#endif
