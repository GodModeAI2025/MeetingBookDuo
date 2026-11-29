import SwiftUI

// Die Oberfläche zu `BoardNotes.swift`: Marker am Objekt, Blatt je Objekt, Blatt für die ganze Tafel, Minikarte, Filteranzeige.

/// Ein kleiner Marker an der Ecke jedes Objekts mit Kommentar, Tag oder Verweis. Tippen öffnet das Blatt des Objekts.
/// Gewählte Objekte haben keinen: An ihren Ecken sitzen die Griffe, ihr Blatt steht unter „Weitere“.
struct BoardMarkerLayer: View {
    let session: BoardSession

    var body: some View {
        if session.mode != .drawing, session.editingID == nil {
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false).accessibilityHidden(true)
                ForEach(session.visibleItems.filter { !session.dims($0) && ($0.comments != nil || $0.tags != nil || $0.link != nil) && !session.selection.contains($0.id) }) { item in
                    let corner = BoardGeometry.view(item.box.corners[1], zoom: session.zoom, offset: session.offset)
                    // Nach innen versetzt, die Ecke bleibt frei für Griff und Nachbarn.
                    marker(item).position(x: corner.x - 22, y: corner.y + 22)
                }
            }
        }
    }

    private func marker(_ item: BoardItem) -> some View {
        let comments = item.comments?.count ?? 0
        return Button {
            session.present("anmerkungen") { ItemNotesSheet(session: session, id: item.id) }
        } label: {
            HStack(spacing: 3) {
                if comments > 0 { Image(systemName: "text.bubble.fill"); Text("\(comments)").monospacedDigit() }
                if let tag = item.tags?.first { Image(systemName: "tag.fill").foregroundStyle(BoardTags.color(of: tag).color) }
                if item.link != nil { Image(systemName: "link") }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.textPrimary)
            .padding(.horizontal, 6)
            .frame(minHeight: 24)
            .background(Palette.onComposer, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(BoardMarkerLayer.spoken(item))
        .accessibilityHint("Öffnet Kommentare, Tags und Verweis")
    }

    static func spoken(_ item: BoardItem) -> String {
        var parts: [String] = []
        if let count = item.comments?.count { parts.append(count == 1 ? "1 Kommentar" : "\(count) Kommentare") }
        if let tags = item.tags { parts.append("Tags " + tags.joined(separator: ", ")) }
        if item.link != nil { parts.append("Verweis") }
        return "\(item.content.payload.name): " + parts.joined(separator: ", ")
    }
}

/// Die Minikarte unten rechts: der ganze Inhalt klein, die Ansicht als Rahmen. Tippen und Ziehen schwenkt.
/// Für VoiceOver verborgen, die Objektliste unter „Ansicht“ ist der Weg zu jedem Objekt.
/// Sie sitzt am rechten Rand und hat auf dem aufgeklappten Duo mit dem Falz in der Mitte nichts zu tun.
struct BoardMinimap: View {
    let session: BoardSession
    static let fit = CGSize(width: 140, height: 100)
    /// Die Abbildung, solange der Finger zieht: Sonst wächst sie mit dem Rahmen und verschiebt sich unter dem Finger.
    @State private var frozen: BoardMinimapMap?

    var body: some View {
        if session.showsMinimap, session.editingID == nil, session.mode != .drawing {
            let map = frozen ?? BoardMinimapMap(content: BoardGeometry.bounds(session.board.items.map(\.box)), viewport: session.viewport, fit: Self.fit)
            let items = session.board.items.map { BoardGeometry.bounds($0.box) }
            Canvas { context, _ in
                for rect in items { context.fill(Path(map.rect(rect)), with: .color(Palette.textSecondary.opacity(0.6))) }
                context.stroke(Path(map.rect(session.viewport)), with: .color(Palette.accent), lineWidth: 2)
            }
            .frame(width: map.size.width, height: map.size.height)
            .background(Palette.onComposer.opacity(0.92), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.textSecondary.opacity(0.4)))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { frozen = map; session.pan(to: map.world($0.location)) }
                .onEnded { _ in frozen = nil })
            .padding(8)
            .accessibilityHidden(true)
        }
    }
}

/// Solange ein Tag filtert: oben neben dem Zoom, mit „Beenden“.
struct TagFilterBanner: View {
    let session: BoardSession

    var body: some View {
        if let tag = session.tagFilter {
            HStack(spacing: 2) {
                Text("#\(tag)").font(.footnoteText).foregroundStyle(Palette.textPrimary).lineLimit(1).padding(.leading, 12)
                Button("Beenden") { session.tagFilter = nil }
                    .font(.footnoteText.weight(.semibold))
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Filter \(tag) beenden")
            }
            .background(Palette.onComposer, in: Capsule())
            .accessibilityElement(children: .contain)
        }
    }
}

/// Kommentare, Tags und Verweis eines Objekts.
struct ItemNotesSheet: View {
    let session: BoardSession
    let id: UUID
    @State private var comment = ""
    @State private var tag = ""

    var body: some View {
        NavigationStack {
            Form {
                if let item = session.board.item(id) {
                    commentsSection(item)
                    tagsSection(item)
                    linkSection(item)
                } else {
                    Text("Das Objekt gibt es nicht mehr.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Kommentare und Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } } }
        }
        // Return setzt im Kommentarfeld nur einen Umbruch: Was noch dort steht, geht beim Schließen nicht verloren.
        .onDisappear { if !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { session.addComment(comment, to: id) } }
    }

    private func commentsSection(_ item: BoardItem) -> some View {
        Section("Kommentare") {
            ForEach(item.comments ?? []) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.text)
                    Text(BoardNotesText.short(entry.date)).font(.footnoteText).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44, alignment: .leading)
                .accessibilityElement(children: .combine)
                .swipeActions { Button("Löschen", systemImage: "trash", role: .destructive) { session.removeComment(entry.id, from: id) } }
            }
            HStack {
                TextField("Kommentar schreiben", text: $comment, axis: .vertical)
                Button("Hinzufügen", systemImage: "arrow.up.circle.fill") {
                    session.addComment(comment, to: id)
                    comment = ""
                }
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func tagsSection(_ item: BoardItem) -> some View {
        let others = BoardTags.all(in: session.board).filter { entry in !BoardTags.has(item, entry.tag) }
        return Section("Tags") {
            ForEach(item.tags ?? [], id: \.self) { name in
                HStack {
                    Circle().fill(BoardTags.color(of: name).color).frame(width: 14, height: 14).accessibilityHidden(true)
                    Text(name)
                    Spacer()
                    Button("Tag \(name) entfernen", systemImage: "minus.circle") { session.removeTag(name, from: id) }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
            HStack {
                TextField("Neuer Tag", text: $tag).onSubmit(addTag)
                Button("Tag hinzufügen", systemImage: "plus.circle.fill", action: addTag)
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(BoardTags.normalized(tag) == nil)
            }
            ForEach(others, id: \.tag) { entry in
                Button { session.addTag(entry.tag, to: id) } label: {
                    Label(entry.tag, systemImage: "tag").foregroundStyle(BoardTags.color(of: entry.tag).color)
                }
                .frame(minHeight: 44)
                .accessibilityLabel("Tag \(entry.tag) hinzufügen")
            }
        }
    }

    private func addTag() {
        session.addTag(tag, to: id)
        tag = ""
    }

    private func linkSection(_ item: BoardItem) -> some View {
        Section {
            if let link = item.link {
                Button("Springen: \(Self.name(of: link, in: session.board))", systemImage: "arrow.right.circle") {
                    if session.followLink(of: id) { session.dismissSheet() }
                }
                .frame(minHeight: 44)
                Button("Verweis entfernen", systemImage: "link.badge.minus", role: .destructive) { session.setLink(nil, on: id) }
                    .frame(minHeight: 44)
            }
            NavigationLink(item.link == nil ? "Verweis setzen" : "Anderes Ziel") { LinkTargetList(session: session, id: id) }
                .frame(minHeight: 44)
        } header: {
            Text("Verweis")
        } footer: {
            Text("Ein Tipp auf „Springen“ holt das Ziel in die Ansicht.")
        }
    }

    static func name(of link: BoardLink, in board: Board) -> String {
        switch link {
        case .item(let target): board.item(target).map { LockedItemsSheet.name(of: $0, in: board) } ?? "Ziel fehlt"
        case .scene(let target): board.scenes.first { $0.id == target }?.name ?? "Ziel fehlt"
        }
    }
}

/// Das Ziel eines Verweises: eine Szene oder ein anderes Objekt.
private struct LinkTargetList: View {
    let session: BoardSession
    let id: UUID
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if !session.board.scenes.isEmpty {
                Section("Szenen") {
                    ForEach(session.board.scenes) { scene in pick(.scene(scene.id), scene.name) }
                }
            }
            Section("Objekte") {
                ForEach(session.board.items.reversed().filter { $0.id != id }) { item in
                    pick(.item(item.id), LockedItemsSheet.name(of: item, in: session.board))
                }
            }
        }
        .navigationTitle("Verweisen auf")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func pick(_ link: BoardLink, _ name: String) -> some View {
        Button(name) {
            session.setLink(link, on: id)
            dismiss()
        }
        .frame(minHeight: 44)
    }
}

/// Alle Kommentare der Tafel, die Tags zum Filtern und das Ordnen nach Farbe oder Tag.
struct BoardNotesSheet: View {
    let session: BoardSession

    var body: some View {
        let board = session.board
        let commented = board.items.filter { $0.comments != nil }
        let tags = BoardTags.all(in: board)
        NavigationStack {
            List {
                Section("Kommentare") {
                    if commented.isEmpty { Text("Noch keine Kommentare.").foregroundStyle(.secondary) }
                    ForEach(commented) { item in
                        ForEach(item.comments ?? []) { entry in
                            Button {
                                session.jump(to: item)
                                session.dismissSheet()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.text)
                                    Text("\(LockedItemsSheet.name(of: item, in: board)), \(BoardNotesText.short(entry.date))")
                                        .font(.footnoteText).foregroundStyle(.secondary)
                                }
                                .frame(minHeight: 44, alignment: .leading)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Section {
                    if tags.isEmpty { Text("Noch keine Tags.").foregroundStyle(.secondary) }
                    ForEach(tags, id: \.tag) { entry in
                        let active = session.tagFilter.map { BoardTags.same($0, entry.tag) } == true
                        Button {
                            session.tagFilter = active ? nil : entry.tag
                            session.dismissSheet()
                        } label: {
                            HStack {
                                Circle().fill(BoardTags.color(of: entry.tag).color).frame(width: 14, height: 14).accessibilityHidden(true)
                                Text(entry.tag)
                                Spacer()
                                Text("\(entry.count)").foregroundStyle(.secondary)
                                if active { Image(systemName: "checkmark") }
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityLabel("Tag \(entry.tag), \(entry.count) Objekte")
                        .accessibilityValue(active ? "Filter an" : "")
                        .accessibilityHint(active ? "Beendet den Filter" : "Blendet alles andere ab")
                    }
                } header: {
                    Text("Tags")
                } footer: {
                    Text("Ein Tipp filtert: Was den Tag nicht trägt, wird blass.")
                }
                Section {
                    Button("Nach Farbe ordnen", systemImage: "paintpalette") { order(.color) }.frame(minHeight: 44)
                    Button("Nach Tag ordnen", systemImage: "tag") { order(.tag) }.frame(minHeight: 44)
                } header: {
                    Text("Ordnen")
                } footer: {
                    Text("Eine Spalte je Farbe oder Tag. Geordnet wird die Auswahl, ohne Auswahl alles. Ein Schritt Rückgängig.")
                }
            }
            .navigationTitle("Alle Kommentare und Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } } }
        }
    }

    private func order(_ key: BoardCluster.Key) {
        session.cluster(by: key)
        session.dismissSheet()
        session.showAll()
    }
}
