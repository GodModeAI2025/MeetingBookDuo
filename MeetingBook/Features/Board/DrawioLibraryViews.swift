import SwiftUI
import UniformTypeIdentifiers

// Oberfläche der eigenen Bibliotheken: ein Eintrag „Eigene Bibliotheken“ in der Formenbibliothek, bei einer Suche die Treffer daraus.

/// Wird in `ShapeLibrary` eingehängt. Ohne Suche der Weg zur Liste, mit Suche die Treffer wie bei den eingebauten Formen.
struct UserLibrarySections: View {
    let session: BoardSession
    let query: String
    /// Von `ShapeLibrary` beim Öffnen geladen: Hier, ganz unten in der Liste, käme `onAppear` erst nach dem Scrollen.
    let libraries: [UserLibrary]
    private let store = UserLibraryStore()

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                NavigationLink {
                    UserLibraryList(session: session)
                } label: {
                    Label(libraries.isEmpty ? "Eigene Bibliotheken" : "Eigene Bibliotheken (\(libraries.count))", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                let hits = UserLibraryStore.search(libraries, query: query)
                if !hits.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Eigene").font(.headline(17, relativeTo: .headline)).accessibilityAddTraits(.isHeader)
                        UserEntryGrid(session: session, store: store, items: hits.map { ($0.0.id, $0.1) })
                    }
                }
            }
        }
    }
}

struct UserEntryGrid: View {
    let session: BoardSession
    let store: UserLibraryStore
    let items: [(library: UUID, entry: UserLibrary.Entry)]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
            ForEach(items, id: \.entry.id) { item in
                Button { insert(item.library, item.entry) } label: { UserTile(url: store.imageFile(item.library, item.entry.id), title: item.entry.title) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.entry.title)
            }
        }
    }

    private func insert(_ library: UUID, _ entry: UserLibrary.Entry) {
        guard let files = session.files, let data = try? Data(contentsOf: store.imageFile(library, entry.id)), let image = UIImage(data: data) else { return }
        // PNG mit Durchsichtigkeit, daher nicht über `MediaImport.add`, das ein JPEG daraus macht.
        let hash = files.store.addImage(data, for: files.key)
        BoardImages.store(hash, image)
        let factor = 120 / max(entry.width, entry.height, 1)
        session.add(.image(ImagePayload(hash: hash, caption: entry.title)), size: CGSize(width: max(entry.width * factor, 24), height: max(entry.height * factor, 24)),
                    style: BoardStyle(fill: nil, stroke: nil))
        session.dismissSheet()
    }
}

private struct UserTile: View {
    let url: URL
    let title: String
    @State private var image: UIImage?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let listed = typeSize.isAccessibilitySize
        let layout = listed ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.clear }
            }
            .frame(width: listed ? 44 : nil, height: 38)
            // Weißer Grund wie bei den Notationen: draw.io-Icons sind oft dunkle Linien auf Durchsichtigem und verschwänden im Dunkelmodus.
            .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
            Text(title).font(.footnoteText).foregroundStyle(Palette.textPrimary)
                .lineLimit(listed ? nil : 2).multilineTextAlignment(listed ? .leading : .center)
        }
        .frame(maxWidth: .infinity, minHeight: listed ? 44 : 84, alignment: listed ? .leading : .center)
        .contentShape(Rectangle())
        .task { image = await Task.detached(priority: .utility) { UIImage(contentsOfFile: url.path(percentEncoded: false)) }.value }
    }
}

/// Die Bibliotheken: importieren, öffnen, umbenennen, löschen.
struct UserLibraryList: View {
    let session: BoardSession
    @State private var libraries: [UserLibrary] = []
    @State private var renaming: UserLibrary?
    @State private var name = ""
    @State private var deleting: UserLibrary?
    @State private var notice = false
    @State private var picking = false
    @State private var progress: (done: Int, total: Int)?
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    private let store = UserLibraryStore()

    var body: some View {
        List {
            Section {
                ForEach(libraries) { library in
                    NavigationLink { UserLibraryGrid(session: session, library: library, store: store) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(library.name).foregroundStyle(Palette.textPrimary)
                            Text("\(library.entries.count) Formen").font(.footnoteText).foregroundStyle(Palette.textSecondary)
                        }
                        .frame(minHeight: 44, alignment: .leading)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Löschen", systemImage: "trash", role: .destructive) { deleting = library }
                        Button("Umbenennen", systemImage: "pencil") { name = library.name; renaming = library }.tint(Palette.accent)
                    }
                    .accessibilityActions {
                        Button("Umbenennen") { name = library.name; renaming = library }
                        Button("Löschen") { deleting = library }
                    }
                }
                if libraries.isEmpty { Text("Noch keine Bibliothek. Importiere eine draw.io-Bibliothek aus einer .xml-Datei.").foregroundStyle(Palette.textSecondary) }
            } footer: {
                Text("Die Formen bleiben auf diesem Gerät. Marken und Lizenzen der Inhalte liegen bei dir.")
            }
            if let progress {
                Section {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) { Text("Importiere \(progress.done) von \(progress.total)") }
                    Button("Abbrechen", role: .cancel) { task?.cancel() }.frame(minHeight: 44)
                }
            }
            if let message { Section { Text(message) } }
        }
        .navigationTitle("Eigene Bibliotheken")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Importieren", systemImage: "square.and.arrow.down") { notice = true }.disabled(progress != nil) } }
        .onAppear { libraries = store.list() }
        .alert("Vor dem Import", isPresented: $notice) {
            Button("Abbrechen", role: .cancel) { }
            Button("Datei wählen") { picking = true }
        } message: {
            Text("Marken, Logos und Lizenzen der Formen gehören den jeweiligen Urhebern. Prüfe, ob du sie verwenden darfst. Formen mit Webadresse und reine draw.io-Zeichnungen werden nicht geladen.")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { start(url) }
        }
        .alert("Bibliothek umbenennen", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Abbrechen", role: .cancel) { }
            Button("Sichern") { if let renaming { store.rename(renaming.id, to: name); libraries = store.list() } }
        }
        .confirmationDialog("Bibliothek löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { library in
            Button("„\(library.name)“ löschen", role: .destructive) { store.delete(library.id); libraries = store.list() }
            Button("Abbrechen", role: .cancel) { }
        } message: { _ in
            Text("Formen, die schon auf einer Tafel liegen, bleiben dort.")
        }
    }

    private func start(_ url: URL) {
        message = nil
        progress = (0, 1)
        task = Task {
            do {
                let report = try await DrawioImporter.run(url, store: store) { progress = ($0, $1) }
                message = Self.summary(report)
            } catch is CancellationError {
                message = "Import abgebrochen. Es wurde nichts angelegt."
            } catch {
                message = error.localizedDescription
            }
            progress = nil
            libraries = store.list()
        }
    }

    static func summary(_ report: DrawioImporter.Report) -> String {
        var parts = ["\(report.library.entries.count) Formen in „\(report.library.name)“ übernommen."]
        if report.duplicates > 0 { parts.append("\(report.duplicates) doppelte zusammengefasst.") }
        if report.external > 0 { parts.append("\(report.external) mit Webadresse nicht geladen.") }
        if report.geometry > 0 { parts.append("\(report.geometry) reine Zeichnungen ohne Bild übersprungen.") }
        if report.broken > 0 { parts.append("\(report.broken) nicht lesbar.") }
        return parts.joined(separator: " ")
    }
}

private struct UserLibraryGrid: View {
    let session: BoardSession
    let library: UserLibrary
    let store: UserLibraryStore
    @State private var query = ""

    var body: some View {
        let entries = query.isEmpty ? library.entries : UserLibraryStore.search([library], query: query).map(\.1)
        ScrollView {
            UserEntryGrid(session: session, store: store, items: entries.map { (library.id, $0) }).padding()
        }
        .navigationTitle(library.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "In dieser Bibliothek suchen")
    }
}
