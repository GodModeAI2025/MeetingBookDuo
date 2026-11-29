import SwiftUI

// Gesperrtes gehört zur Fläche: Tippen, Ziehen und Pencil gehen hindurch, es fehlt in Rahmenauswahl und „Alles auswählen“
// (`BoardSession.hit` und `selectable`). Entsperrt wird nie am Objekt, sondern hier: im Blatt „Gesperrte Objekte“ je Objekt
// oder alle, oder im Modus „Gesperrte bearbeiten“, in dem Gesperrtes wählbar ist, bis „Fertig“.

extension BoardSession {
    var lockedItems: [BoardItem] { board.items.filter(\.locked) }

    /// Ein Schritt Rückgängig. Das Entsperrte ist danach gewählt: Man sieht, was frei wurde, und kann es gleich verschieben.
    func unlock(_ ids: Set<UUID>) {
        change { $0.setLocked(ids, false) }
        select(ids)
    }
}

/// Das Blatt hinter „Gesperrte Objekte“ im Menü „Ansicht“: Vorschau und Name je Objekt, oberstes zuerst.
struct LockedItemsSheet: View {
    let session: BoardSession
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let locked = session.lockedItems
        NavigationStack {
            List {
                if locked.isEmpty {
                    Text("Nichts mehr gesperrt.").foregroundStyle(.secondary)
                } else {
                    Section {
                        Button("Alle entsperren", systemImage: "lock.open") { session.unlock(Set(locked.map(\.id))) }
                            .frame(minHeight: 44)
                        Button("Gesperrte bearbeiten", systemImage: "hand.tap") {
                            session.dismissSheet()
                            session.editingLocked = true
                        }
                        .frame(minHeight: 44)
                    } footer: {
                        Text("Beim Bearbeiten lassen sich gesperrte Objekte auf der Tafel antippen und über „Weitere“ entsperren, bis du „Fertig“ tippst.")
                    }
                    Section(locked.count == 1 ? "1 gesperrtes Objekt" : "\(locked.count) gesperrte Objekte") {
                        ForEach(locked.reversed()) { row($0) }
                    }
                }
            }
            .navigationTitle("Gesperrte Objekte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig", systemImage: "checkmark") { session.dismissSheet() } }
            }
        }
    }

    private func row(_ item: BoardItem) -> some View {
        let name = Self.name(of: item, in: session.board)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 12) {
                preview(item)
                Text(name).lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), gesperrt")
            Spacer(minLength: 0)
            Button("Entsperren") { session.unlock([item.id]) }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityLabel("\(name) entsperren")
        }
    }

    /// Das Objekt selbst, eingepasst in 44 pt. Die Rasterstufe klein, damit Bilder und Striche klein dekodiert werden.
    private func preview(_ item: BoardItem) -> some View {
        BoardItemView(item: item)
            .scaleEffect(min(44 / max(item.size.width, 1), 44 / max(item.size.height, 1)))
            .frame(width: 44, height: 44)
            .clipped()
            .environment(\.boardFiles, session.files)
            .environment(\.boardRaster, 0.25)
            .environment(\.colorScheme, .light)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Der Anfang dessen, was ans Modell geht, kurz genug für die Zeile und für VoiceOver. Eine PDF-Seite trägt hier ihren Text mit.
    static func name(of item: BoardItem, in board: Board) -> String {
        let label = BoardSearch.label(of: item, in: board)
        return label.count > 80 ? String(label.prefix(79)) + "…" : label
    }
}

/// Solange „Gesperrte bearbeiten“ läuft, oben neben dem Zoom: was gerade gilt, und „Fertig“.
struct LockedEditingBanner: View {
    let session: BoardSession

    var body: some View {
        if session.editingLocked {
            // Bei großer Schrift passt der Satz nicht neben den Zoom, dann bleibt das Schloss. VoiceOver liest in beiden Fällen den Namen.
            ViewThatFits(in: .horizontal) {
                bar { Label("Gesperrte bearbeiten", systemImage: "lock.open").fixedSize() }
                bar { Image(systemName: "lock.open").accessibilityLabel("Gesperrte bearbeiten") }
            }
        }
    }

    private func bar(_ title: () -> some View) -> some View {
        HStack(spacing: 2) {
            title()
                .font(.footnoteText)
                .foregroundStyle(Palette.textPrimary)
                .padding(.leading, 12)
            Button("Fertig") { session.editingLocked = false }
                .font(.footnoteText.weight(.semibold))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .background(Palette.onComposer, in: Capsule())
    }
}

/// Beim Bearbeiten der Gesperrten: ein gestrichelter Rahmen mit Schloss um jedes gesperrte Objekt in der Ansicht. Nur Anzeige.
struct LockedItemsLayer: View {
    private static var accent: Color { Palette.boardAccent }
    let session: BoardSession

    var body: some View {
        if session.editingLocked {
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(session.visibleItems.filter(\.locked)) { item in
                    let corners = item.box.corners.map { BoardGeometry.view($0, zoom: session.zoom, offset: session.offset) }
                    Path { path in
                        path.addLines(corners)
                        path.closeSubpath()
                    }
                    .stroke(Self.accent, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(Self.accent).position(corners[1])
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
