import CryptoKit
import Foundation

/// Was die Bibliothek von einer Tafel zeigt. Das Datum ist das von `board.json`, der Titel liegt daneben in `info.json`.
struct BoardInfo: Identifiable, Hashable, Sendable {
    let id: UUID
    var title: String
    var modified: Date
    /// Liegt erst, wenn die Tafel einmal geschlossen wurde.
    var preview: URL?
}

/// Je Tafel ein Ordner `<Tafel-id>` mit `board.json`, `info.json`, `preview.jpg` und `images/`. In MeetingBook ist das nur der
/// Arbeitsordner einer offenen Tafel; was bleibt, ist das Dokument aus `BoardDocument`.
struct BoardStore: Sendable {
    private struct Meta: Codable { var title: String }
    let folder: URL
    /// Every write goes through this queue, so a read after `writes.sync {}` sees everything written before.
    static let writes = DispatchQueue(label: "board.store")

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func root(_ id: UUID?) -> URL { folder.appending(path: id?.uuidString ?? "new", directoryHint: .isDirectory) }
    private func file(_ id: UUID?) -> URL { root(id).appending(path: "board.json") }

    /// Klasse C wie die Chats: Ein Auftrag unter Sperre liest die Tafel. Mit Klasse B war sie dort zu und wurde leer überschrieben.
    static let schutz: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    /// Die Datei liegt, lässt sich aber gerade nicht lesen (Gerät seit dem Neustart gesperrt). Nie als leere Tafel weiterverwenden.
    struct Unlesbar: Error {}

    /// Blockiert, bis alles Geschriebene liegt, also nicht auf dem Hauptthread rufen. nil heißt: keine Datei. Kaputter Inhalt wird
    /// beiseitegelegt, das nächste Sichern überschriebe ihn sonst. Eine Datei, die sich gerade nicht öffnen lässt, wirft `Unlesbar`.
    func load(_ id: UUID?) throws -> Board? {
        Self.writes.sync { }
        let file = file(id)
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return nil }
        guard let data = try? Data(contentsOf: file) else { throw Unlesbar() }
        if let board = try? JSONDecoder().decode(Board.self, from: data) { return board }
        let aside = root(id).appending(path: "board-unlesbar-\(UUID().uuidString).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        return nil
    }

    func save(_ board: Board, for id: UUID?) {
        let root = root(id), file = file(id)
        Self.writes.async {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? JSONEncoder().encode(board).write(to: file, options: Self.schutz)
        }
    }

    func delete(_ id: UUID?) {
        let root = root(id)
        Self.writes.async {
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func metaFile(_ id: UUID) -> URL { root(id).appending(path: "info.json") }
    func previewFile(_ id: UUID) -> URL { root(id).appending(path: "preview.jpg") }

    func setTitle(_ title: String, for id: UUID) {
        let root = root(id), file = metaFile(id)
        Self.writes.async {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? JSONEncoder().encode(Meta(title: title)).write(to: file, options: Self.schutz)
        }
    }

    func savePreview(_ jpeg: Data, for id: UUID) {
        let root = root(id), file = previewFile(id)
        Self.writes.async {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? jpeg.write(to: file, options: Self.schutz)
        }
    }

    /// Der ganze Ordner samt Bildern und Vorschau, mit neuem Titel. Ohne Datei bleibt die Kopie leer, aber mit Titel.
    func duplicate(_ id: UUID, as copy: UUID, title: String) {
        let source = root(id), target = root(copy)
        Self.writes.async { try? FileManager.default.copyItem(at: source, to: target) }
        setTitle(title, for: copy)
    }

    /// Alle Tafeln mit Titel, neueste zuerst. Blockiert wie `load`, also nicht auf dem Hauptthread rufen.
    func list() -> [BoardInfo] {
        Self.writes.sync { }
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url -> BoardInfo? in
            guard let id = UUID(uuidString: url.lastPathComponent),
                  let data = try? Data(contentsOf: metaFile(id)), let meta = try? JSONDecoder().decode(Meta.self, from: data) else { return nil }
            let board = file(id)
            let modified = (try? board.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? (try? metaFile(id).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let preview = previewFile(id)
            return BoardInfo(id: id, title: meta.title, modified: modified,
                             preview: FileManager.default.fileExists(atPath: preview.path(percentEncoded: false)) ? preview : nil)
        }
        .sorted { $0.modified > $1.modified }
    }

    /// Bilder liegen nach Hash, damit die Stände der Tafel klein bleiben. Für Paket M.
    @discardableResult
    func addImage(_ data: Data, for id: UUID?) -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let target = imageFile(hash, for: id)
        Self.writes.async {
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: target.path(percentEncoded: false)) {
                try? data.write(to: target, options: Self.schutz)
            }
        }
        return hash
    }

    func imageFile(_ hash: String, for id: UUID?) -> URL {
        root(id).appending(path: "images", directoryHint: .isDirectory).appending(path: hash)
    }

    /// Löscht im Bildordner alles außer `used`. In der Warteschlange, also erst nach allem, was schon zum Schreiben ansteht.
    /// Nie nur „was ein Import schrieb“: Dieselben Bytes teilen sich eine Datei, eine Seite kann also schon auf der Tafel liegen.
    func removeImages(except used: Set<String>, for id: UUID?) {
        let folder = root(id).appending(path: "images", directoryHint: .isDirectory)
        Self.writes.async {
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where !used.contains(file.lastPathComponent) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

/// Der Weg einer Ansicht zu den Bildern ihrer Tafel. nil im Demo-Modus.
struct BoardFiles: Sendable {
    let store: BoardStore
    let key: UUID?

    func imageFile(_ hash: String) -> URL { store.imageFile(hash, for: key) }
}
