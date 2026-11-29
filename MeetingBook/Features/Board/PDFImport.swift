import PDFKit
import SwiftUI

// „PDF importieren“ im Menü „Medien“: Jede Seite wird ein eigenes Bild (`ImagePayload` mit `pdf`, `page`, `text`) im Hash-Speicher
// wie die übrigen Bilder, in Lesereihenfolge in Reihen, in einem Schritt Rückgängig ganz hinten, damit Notizen und Zeichnungen
// darüber liegen. Der Weg „Datei“ öffnet für ein PDF dasselbe Blatt. Das PDF selbst hängt als `file` an jeder Seite.

enum PDFImport {
    /// Lange Kante einer Seite in Pixeln.
    static let maxEdge: CGFloat = 2400
    /// Ab so vielen Seiten fragt das Blatt nach. Mehr als `maxPages` kommen nicht auf die Tafel, das Blatt sagt es vorher.
    static let askFrom = 30
    static let maxPages = 100
    /// So viel Text je Seite geht in die Zeile ans Modell.
    static let textLimit = 1500
    /// Abstand zwischen den Seiten in Tafelpunkten.
    static let gap: CGFloat = 24

    enum Failure: LocalizedError, Equatable {
        case unreadable(String), tooLarge(String), broken(String), empty(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): "„\(name)“ lässt sich nicht lesen. Prüfe, ob die Datei auf dem Gerät geladen ist."
            case .tooLarge(let name): "„\(name)“ ist größer als \(ByteCountFormatter.string(fromByteCount: Int64(BoardLimits.maxFileBytes), countStyle: .file)) und passt nicht auf die Tafel."
            case .broken(let name): "„\(name)“ ist kein lesbares PDF. Die Datei ist beschädigt oder hat ein anderes Format."
            case .empty(let name): "„\(name)“ hat keine Seiten."
            }
        }
    }

    /// Wie viele Seiten auf die Tafel kommen.
    static func count(_ pages: Int) -> Int { min(pages, maxPages) }

    /// Ob das Blatt vor dem Import nachfragt.
    static func asks(_ pages: Int) -> Bool { count(pages) >= askFrom }

    /// Liest die Datei unter ihrer Freigabe, abseits des Hauptthreads, und sagt, ob sie zu groß oder unlesbar war.
    static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let name = url.lastPathComponent
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > BoardLimits.maxFileBytes { throw Failure.tooLarge(name) }
            guard let data = try? Data(contentsOf: url) else { throw Failure.unreadable(name) }
            guard data.count <= BoardLimits.maxFileBytes else { throw Failure.tooLarge(name) }
            return data
        }.value
    }

    /// Das Dokument, wie es ist. Ein gesperrtes nennt seine Seiten erst nach dem Kennwort.
    static func open(_ data: Data, name: String) throws -> PDFDocument {
        guard let document = PDFDocument(data: data) else { throw Failure.broken(name) }
        guard document.isLocked || document.pageCount > 0 else { throw Failure.empty(name) }
        return document
    }

    /// Eine Seite als JPEG mit der langen Kante `edge` in Pixeln, auf Weiß, gedreht wie im PDF, dazu ihre Größe in Punkten.
    /// So groß kommt sie auf die Tafel, ein A4-Blatt also mit 595 × 842.
    static func render(_ page: PDFPage, edge: CGFloat = maxEdge) -> (jpeg: Data, size: CGSize)? {
        let box = page.bounds(for: .cropBox)
        let size = (page.rotation / 90) % 2 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        guard size.width >= 1, size.height >= 1 else { return nil }
        let scale = edge / max(size.width, size.height)
        let pixels = CGSize(width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            // PDF zählt von unten, UIKit von oben. Die Drehung der Seite übernimmt `draw`.
            context.cgContext.translateBy(x: 0, y: pixels.height)
            context.cgContext.scaleBy(x: pixels.width / size.width, y: -pixels.height / size.height)
            page.draw(with: .cropBox, to: context.cgContext)
        }
        guard let cgImage = image.cgImage, let jpeg = ImagePrep.jpeg(cgImage) else { return nil }
        return (jpeg, size)
    }

    /// Der Text einer Seite in einer Zeile, Leerraum zusammengezogen, höchstens `textLimit` Zeichen.
    static func excerpt(_ text: String?) -> String {
        let flat = (text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > textLimit ? String(flat.prefix(textLimit - 1)) + "…" : flat
    }

    /// Mitten in Lesereihenfolge: Reihen von oben nach unten, in jeder Reihe von links nach rechts, etwa so viele Spalten wie Reihen.
    /// Eine Reihe teilt sich die Mitte in der Höhe, so ordnet auch der Text ans Modell die Seiten richtig (`BoardOutput.text`).
    static func arranged(_ sizes: [CGSize]) -> [CGPoint] {
        let columns = max(1, Int(Double(sizes.count).squareRoot().rounded(.up)))
        var centers: [CGPoint] = []
        var top: CGFloat = 0
        for start in stride(from: 0, to: sizes.count, by: columns) {
            let row = sizes[start..<min(start + columns, sizes.count)]
            let height = row.map(\.height).max() ?? 0
            var left: CGFloat = 0
            for size in row {
                centers.append(CGPoint(x: left + size.width / 2, y: top + height / 2))
                left += size.width + gap
            }
            top += height + gap
        }
        return centers
    }

    /// Rendert die ersten `count` Seiten, jede in ihrem eigenen autoreleasepool, damit der Speicher nicht mit jeder Seite wächst, und legt
    /// sie über `BoardStore.addImage` ab. `locked` ist „Seiten gleich sperren“. nil bei Abbruch oder falschem Kennwort. Abseits des Hauptthreads aufrufen.
    static func pages(of data: Data, password: String, name: String, count: Int, locked: Bool = false, files: BoardFiles, edge: CGFloat = maxEdge,
                      progress: @escaping @MainActor (Int) -> Void) async -> [BoardItem]? {
        guard let document = PDFDocument(data: data), !document.isLocked || document.unlock(withPassword: password) else { return nil }
        var items: [BoardItem] = []
        // Das PDF selbst hängt an jeder Seite, für „Original öffnen“ und „Teilen“. Der Hash-Speicher legt es nur einmal ab.
        let file = files.store.addImage(data, for: files.key)
        for index in 0..<min(count, document.pageCount) {
            guard !Task.isCancelled else { return nil }
            let item: BoardItem? = autoreleasepool {
                guard let page = document.page(at: index), let rendered = render(page, edge: edge) else { return nil }
                let payload = ImagePayload(hash: files.store.addImage(rendered.jpeg, for: files.key), pdf: name, page: index + 1, text: excerpt(page.string), file: file, fileName: name + ".pdf")
                return BoardItem(center: .zero, size: rendered.size, locked: locked, style: BoardStyle(fill: nil, stroke: nil), content: .image(payload))
            }
            if let item { items.append(item) }
            await progress(index + 1)
        }
        // Die Dateien schreibt die Warteschlange des Speichers. Erst wenn sie liegen, zeigt das Papier die Seiten statt Platzhaltern.
        BoardStore.writes.sync { }
        // Auch ein Abbruch nach der letzten Seite, während die Dateien noch geschrieben werden, bringt nichts mehr auf die Tafel.
        guard !Task.isCancelled else { return nil }
        for (index, center) in arranged(items.map(\.size)).enumerated() { items[index].center = center }
        return items
    }
}

/// Das Importblatt: Auswahl, Kennwort, Seitenzahl, „Seiten gleich sperren“ und der Fortschritt mit Abbrechen.
struct PDFImportSheet: View {
    let session: BoardSession
    /// Nur die Demo-Route für den UI-Test gibt die Datei vor, sonst öffnet das Blatt gleich die Auswahl.
    var url: URL?
    @State private var picking = false
    @State private var loading = false
    @State private var name = ""
    @State private var data: Data?
    @State private var document: PDFDocument?
    /// Die Seiten des offenen Dokuments, nil, solange es gesperrt ist.
    @State private var total: Int?
    @State private var password = ""
    @State private var wrongPassword = false
    @State private var failure: String?
    @State private var lockPages = false
    @State private var asking = false
    /// Fertige Seiten, nil vor dem Import.
    @State private var done: Int?
    @State private var work: Task<[BoardItem]?, Never>?

    private var count: Int { PDFImport.count(total ?? 0) }

    var body: some View {
        NavigationStack {
            Form { content }
                // Unten fest wie beim Umwandeln in Markdown: Auch bei großer Schrift bleibt die Hauptaktion im halben Blatt sichtbar.
                .safeAreaBar(edge: .bottom) { importBar }
                .navigationTitle("PDF importieren")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark", action: cancel) }
                }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { Task { await load(url) } }
            case .failure(let error): failure = error.localizedDescription
            }
        } onCancellation: {
            if data == nil, failure == nil { session.dismissSheet() }
        }
        .interactiveDismissDisabled(done != nil)
        .task {
            if let url { await load(url) } else { picking = true }
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private var content: some View {
        if loading {
            ProgressView("PDF wird gelesen …")
        } else if let failure {
            Section { Label(failure, systemImage: "exclamationmark.triangle") }
            Section { Button("Anderes PDF wählen", systemImage: "doc.badge.plus") { picking = true }.frame(minHeight: 44) }
        } else if document != nil, total == nil {
            Section {
                SecureField("Kennwort", text: $password)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .onSubmit(unlock)
                    .frame(minHeight: 44)
                Button("Entsperren", systemImage: "lock.open", action: unlock).disabled(password.isEmpty).frame(minHeight: 44)
            } header: {
                Text("„\(name)“ ist mit einem Kennwort geschützt.")
            } footer: {
                if wrongPassword { Label("Das Kennwort stimmt nicht.", systemImage: "xmark.circle") }
            }
        } else if let total {
            Section {
                LabeledContent(name, value: total == 1 ? "1 Seite" : "\(total) Seiten")
                Toggle("Seiten gleich sperren", isOn: $lockPages).disabled(done != nil).frame(minHeight: 44)
            } footer: {
                Text(total > count ? "Auf die Tafel kommen die ersten \(count) von \(total) Seiten." : "Jede Seite wird ein eigenes Bild, ganz hinten, damit Notizen und Zeichnungen darüber liegen.")
            }
        } else {
            Section { Button("PDF wählen", systemImage: "doc.badge.plus") { picking = true }.frame(minHeight: 44) }
        }
    }

    /// Importieren mit der Rückfrage ab 30 Seiten, danach der Fortschritt.
    @ViewBuilder private var importBar: some View {
        if failure == nil, !loading, total != nil {
            Group {
                if let done {
                    ProgressView(value: Double(done), total: Double(max(count, 1))) { Text("Seite \(done) von \(count)") }
                } else {
                    Button {
                        if PDFImport.asks(count) { asking = true } else { start() }
                    } label: {
                        Text(count == 1 ? "1 Seite importieren" : "\(count) Seiten importieren").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .confirmationDialog("\(count) Seiten importieren?", isPresented: $asking, titleVisibility: .visible) {
                        Button("\(count) Seiten importieren", action: start)
                        Button("Abbrechen", role: .cancel) { }
                    } message: {
                        Text("Jede Seite wird ein eigenes Bild auf der Tafel, das dauert einen Moment.")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func load(_ url: URL) async {
        let file = url.lastPathComponent
        name = url.deletingPathExtension().lastPathComponent
        failure = nil
        document = nil
        data = nil
        total = nil
        password = ""
        wrongPassword = false
        loading = true
        defer { loading = false }
        do {
            let bytes = try await PDFImport.read(url)
            let opened = try PDFImport.open(bytes, name: file)
            data = bytes
            document = opened
            if !opened.isLocked { total = opened.pageCount }
        } catch {
            failure = error.localizedDescription
        }
    }

    /// Das Kennwort tippt die Person selbst, es bleibt nur im Speicher dieses Blatts.
    private func unlock() {
        guard let document, !password.isEmpty else { return }
        guard document.unlock(withPassword: password) else {
            wrongPassword = true
            // Der Fokus bleibt auf „Entsperren“, die Fußzeile allein hörte VoiceOver erst beim Weiterwischen.
            AccessibilityNotification.Announcement("Das Kennwort stimmt nicht.").post()
            return
        }
        wrongPassword = false
        if document.pageCount == 0 { failure = PDFImport.Failure.empty(name).errorDescription } else { total = document.pageCount }
    }

    private func start() {
        guard let data, let files = session.files, done == nil else { return }
        let password = password, name = name, count = count, lock = lockPages
        done = 0
        let job = Task.detached(priority: .userInitiated) {
            await PDFImport.pages(of: data, password: password, name: name, count: count, locked: lock, files: files) { done = $0 }
        }
        work = job
        Task {
            // Abgebrochen, das Blatt ist schon zu. Auch ein Abbruch nach der letzten Seite fügt nichts mehr ein, und die schon
            // geschriebenen Seiten, bei einem geschützten PDF entschlüsselt, gehen wieder von der Platte.
            guard let items = await job.value, !job.isCancelled else {
                session.removeUnusedImages()
                return
            }
            guard !items.isEmpty else {
                done = nil
                failure = PDFImport.Failure.broken(name).errorDescription
                return
            }
            session.dismissSheet()
            // Gesperrte Seiten bleiben dabei ungewählt, freie sind gemeinsam gewählt und lassen sich zusammen verschieben.
            session.insert(items, toBack: true)
        }
    }

    private func cancel() {
        work?.cancel()
        session.dismissSheet()
    }

    /// `-demo tafel-pdf`: das Blatt mit `Documents/Testseiten.pdf` statt der Auswahl des Systems. Die Datei legt der UI-Test hinein.
    static func demo(in session: BoardSession) {
        let url = URL.documentsDirectory.appending(path: "Testseiten.pdf")
        session.present("pdf") { PDFImportSheet(session: session, url: url) }
    }
}
