import Compression
import CryptoKit
import Foundation
import UIKit
import WebKit

// draw.io-Bibliotheken (.xml mit <mxlibrary>) als eigene Formenbibliotheken. Jede Person baut sie sich auf dem Gerät selbst auf, nichts wird
// mitgeliefert. Gelesen werden Einträge mit `data` (data-URI) und mit `xml` (Klartext oder raw deflate, Base64, URL-kodiert), aus denen das
// Bild im Stil `image=data:...` gezogen wird. Webadressen und reine Geometrie werden nur gezählt. SVG wird einmal beim Import mit
// WKWebView zu PNG gerastert, die Tafel zeigt danach nur PNG.
// shortcut: Besteht ein Eintrag aus mehreren Bildern, zählt nur das erste. Aufrüsten, wenn Gruppen aus mehreren Teilen vorkommen.
// shortcut: Fehlende Titel kommen aus title, SVG-<title> oder Bibliotheksname plus Nummer, ein lokales Modell benennt nicht. Aufrüsten, wenn Apple Intelligence dafür freigegeben wird.

enum DrawioImport {
    struct Item: Equatable {
        var title: String
        var isSVG: Bool
        var data: Data
        var width: Double
        var height: Double
    }

    struct Parsed {
        var items: [Item] = []
        var duplicates = 0
        var external = 0
        var geometry = 0
        var broken = 0
    }

    enum Failure: LocalizedError {
        case notALibrary
        var errorDescription: String? { "Die Datei ist keine draw.io-Bibliothek. Erwartet wird eine .xml-Datei mit dem Element „mxlibrary“." }
    }

    static func parse(_ file: Data, name: String) throws -> Parsed {
        let json = libraryJSON(file)
        guard let entries = (try? JSONSerialization.jsonObject(with: json)) as? [[String: Any]] else { throw Failure.notALibrary }
        var parsed = Parsed()
        var seen = Set<String>()
        for entry in entries {
            switch found(in: entry) {
            case .external: parsed.external += 1
            case .geometry: parsed.geometry += 1
            case .broken: parsed.broken += 1
            case .image(let isSVG, let data):
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard seen.insert(hash).inserted else { parsed.duplicates += 1; continue }
                let width = (entry["w"] as? NSNumber)?.doubleValue ?? 0, height = (entry["h"] as? NSNumber)?.doubleValue ?? 0
                let given = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = [given, isSVG ? svgTitle(data) : nil].compactMap { $0 }.first { !$0.isEmpty } ?? "\(name) \(parsed.items.count + 1)"
                parsed.items.append(Item(title: title, isSVG: isSVG, data: data, width: width > 0 ? width : 100, height: height > 0 ? height : 100))
            }
        }
        return parsed
    }

    private enum Found { case image(isSVG: Bool, Data), external, geometry, broken }

    private static func found(in entry: [String: Any]) -> Found {
        if let uri = entry["data"] as? String, uri.hasPrefix("data:") { return decode(dataURI: uri) }
        guard let xml = entry["xml"] as? String, let model = modelXML(xml) else { return .geometry }
        if let range = model.range(of: #"image=data:[^;,"]*(?:;base64)?,[^;"\s]*"#, options: .regularExpression) {
            return decode(dataURI: String(model[range].dropFirst("image=".count)))
        }
        return model.range(of: #"image=https?://"#, options: .regularExpression) != nil ? .external : .geometry
    }

    /// `data:image/svg+xml;base64,...`, das Muster aus draw.io-Stilen ohne Semikolon (`data:image/svg+xml,<Base64>`) und die URL-kodierte Form.
    private static func decode(dataURI: String) -> Found {
        guard let comma = dataURI.firstIndex(of: ",") else { return .broken }
        let header = dataURI[dataURI.index(dataURI.startIndex, offsetBy: 5)..<comma].lowercased()
        let body = String(dataURI[dataURI.index(after: comma)...])
        let mime = header.split(separator: ";").first.map(String.init) ?? ""
        let isSVG = mime == "image/svg+xml"
        guard isSVG || ["image/png", "image/jpeg", "image/jpg", "image/gif"].contains(mime) else { return .broken }
        let plain = !header.contains("base64") && (body.contains("%") || body.contains("<"))
        let data: Data? = plain ? body.removingPercentEncoding?.data(using: .utf8) : base64(body)
        guard let data, !data.isEmpty else { return .broken }
        return .image(isSVG: isSVG, data)
    }

    private static func base64(_ text: String) -> Data? {
        var text = text.removingPercentEncoding ?? text
        text.removeAll { $0.isWhitespace }
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text)
    }

    /// Der mxGraphModel als Text: Klartext, oder Base64 mit raw deflate und URL-Kodierung dahinter.
    static func modelXML(_ field: String) -> String? {
        let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<") { return text }
        guard let packed = base64(text), let inflated = inflate(packed) else { return nil }
        let raw = String(decoding: inflated, as: UTF8.self)
        let decoded = raw.removingPercentEncoding ?? raw
        return decoded.hasPrefix("<") ? decoded : nil
    }

    static let maxInflated = 8 * 1024 * 1024

    /// Raw deflate mit Obergrenze für die entpackte Größe, damit ein gepackter Eintrag den Speicher nicht sprengt. Darüber: nil, der Eintrag zählt als defekt.
    static func inflate(_ packed: Data, limit: Int = maxInflated) -> Data? {
        var offset = 0
        guard let filter = try? InputFilter(.decompress, using: .zlib, readingFrom: { size in
            defer { offset = min(offset + size, packed.count) }
            return packed.subdata(in: offset..<min(offset + size, packed.count))
        }) else { return nil }
        var out = Data()
        do {
            while let chunk = try filter.readData(ofLength: 64 * 1024), !chunk.isEmpty {
                out.append(chunk)
                if out.count > limit { return nil }
            }
        } catch { return nil }
        return out
    }

    /// Der Text der mxlibrary als JSON. Eine Datei, die schon reines JSON ist, geht auch.
    private static func libraryJSON(_ file: Data) -> Data {
        let reader = TextReader()
        let parser = XMLParser(data: file)
        parser.delegate = reader
        parser.parse()
        return reader.text.isEmpty ? file : Data(reader.text.utf8)
    }

    private final class TextReader: NSObject, XMLParserDelegate {
        var text = ""
        private var inside = false
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if name == "mxlibrary" { inside = true }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "mxlibrary" { inside = false }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inside { text += string } }
    }

    static func svgTitle(_ svg: Data) -> String? {
        let text = String(decoding: svg.prefix(64_000), as: UTF8.self)
        guard let range = text.range(of: #"<title[^>]*>[^<]*</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var title = String(text[range])
        title = String(title[title.firstIndex(of: ">")!...].dropFirst().dropLast("</title>".count))
        for (entity, char) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] { title = title.replacingOccurrences(of: entity, with: char) }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }
}

// MARK: Ablage

struct UserLibrary: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var entries: [Entry]

    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id: UUID
        var title: String
        var width: Double
        var height: Double
    }
}

/// Je Bibliothek ein Ordner mit `library.json` und `<Eintrag-id>.png`. Gilt für alle Tafeln, nicht für eine.
struct UserLibraryStore: Sendable {
    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "BoardShapeLibraries", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    private func root(_ id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    private func metaFile(_ id: UUID) -> URL { root(id).appending(path: "library.json") }
    func imageFile(_ library: UUID, _ entry: UUID) -> URL { root(library).appending(path: "\(entry.uuidString).png") }

    func list() -> [UserLibrary] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { try? JSONDecoder().decode(UserLibrary.self, from: Data(contentsOf: $0.appending(path: "library.json"))) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Schreibt Bilder zuerst und die Beschreibung zuletzt, ein Abbruch dazwischen hinterlässt keine halbe Bibliothek in der Liste.
    func save(_ library: UserLibrary, images: [UUID: Data]) throws {
        try FileManager.default.createDirectory(at: root(library.id), withIntermediateDirectories: true)
        for (entry, data) in images { try data.write(to: imageFile(library.id, entry), options: BoardStore.schutz) }
        try JSONEncoder().encode(library).write(to: metaFile(library.id), options: BoardStore.schutz)
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, var library = list().first(where: { $0.id == id }) else { return }
        library.name = name
        try? save(library, images: [:])
    }

    func delete(_ id: UUID) { try? FileManager.default.removeItem(at: root(id)) }

    func remove(entry: UUID, from id: UUID) {
        guard var library = list().first(where: { $0.id == id }) else { return }
        library.entries.removeAll { $0.id == entry }
        try? save(library, images: [:])
        try? FileManager.default.removeItem(at: imageFile(id, entry))
    }

    /// Alle Treffer über alle Bibliotheken, der beste zuerst: jedes Suchwort muss im Titel oder im Bibliotheksnamen stehen, mit den Regeln
    /// der Formenbibliothek (ä/ae, Mehrzahl, Synonyme, Tippfehler).
    static func search(_ libraries: [UserLibrary], query: String) -> [(UserLibrary, UserLibrary.Entry)] {
        let tokens = LibrarySearch.words(query)
        guard !tokens.isEmpty else { return [] }
        let found = libraries.flatMap { library in
            library.entries.compactMap { entry -> (UserLibrary, UserLibrary.Entry, Int)? in
                LibrarySearch.score(.init(title: entry.title, tags: [], context: [library.name]), tokens: tokens).map { (library, entry, $0) }
            }
        }
        return found.enumerated().sorted { ($0.element.2, $1.offset) > ($1.element.2, $0.offset) }.map { ($0.element.0, $0.element.1) }
    }
}

// MARK: Rastern und Import

/// Rastert SVG über eine WKWebView ohne Fenster, auf durchsichtigem Grund. Ohne JavaScript der Seite, das SVG steckt in einem `<img>`
/// und kann so weder Skripte ausführen noch etwas nachladen.
@MainActor
final class SVGRasterizer: NSObject, WKNavigationDelegate {
    nonisolated static let edge: CGFloat = 512
    private var loaded: (() -> Void)?

    func png(svg: Data, width: Double, height: Double) async -> Data? {
        let factor = Self.edge / CGFloat(max(width, height, 1))
        let size = CGSize(width: max((width * factor).rounded(), 1), height: max((height * factor).rounded(), 1))
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.navigationDelegate = self
        let html = "<html><body style=\"margin:0;background:transparent\"><img src=\"data:image/svg+xml;base64,\(svg.base64EncodedString())\" style=\"width:\(Int(size.width))px;height:\(Int(size.height))px;display:block\"></body></html>"
        // Das Laden meldet sich, oder nach 10 Sekunden gilt der Eintrag als nicht lesbar.
        let finished: Bool = await withCheckedContinuation { continuation in
            var done = false
            let finish: (Bool) -> Void = { ok in
                guard !done else { return }
                done = true
                continuation.resume(returning: ok)
            }
            loaded = { finish(true) }
            view.loadHTMLString(html, baseURL: nil)
            Task { try? await Task.sleep(for: .seconds(10)); finish(false) }
        }
        loaded = nil
        guard finished else { return nil }
        // Das Bild entschlüsselt sich nach dem Laden der Seite, ein kurzer Moment, bevor der Schnappschuss etwas zeigt.
        // Bleibt der Schnappschuss durchsichtig, wird mit längerer Pause wiederholt, danach zählt der Eintrag als defekt.
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = CGRect(origin: .zero, size: size)
        snapshot.snapshotWidth = NSNumber(value: Double(size.width))
        var shot: UIImage?
        for pause in [60, 250, 800] {
            try? await Task.sleep(for: .milliseconds(pause))
            if let image = try? await view.takeSnapshot(configuration: snapshot), !Self.isBlank(image) { shot = image; break }
        }
        guard let image = shot else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Wahr, wenn kein Pixel sichtbar ist. Prüft auf 32x32 verkleinert, ein einzelner feiner Strich bleibt dabei meist sichtbar.
    nonisolated static func isBlank(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return true }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return true }
        return stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 0 }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { Task { @MainActor in loaded?() } }
    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Task { @MainActor in loaded?() } }
}

enum DrawioImporter {
    struct Report: Equatable {
        var library: UserLibrary
        var duplicates = 0, external = 0, geometry = 0, broken = 0
    }

    static let maxBytes = 64 * 1024 * 1024

    /// Liest die Datei, rastert und legt eine neue Bibliothek an. `progress` bekommt (fertig, gesamt). Bricht ab, wenn die Aufgabe abgebrochen wird.
    @MainActor
    static func run(_ url: URL, store: UserLibraryStore, progress: @escaping (Int, Int) -> Void) async throws -> Report {
        let name = url.deletingPathExtension().lastPathComponent
        let parsed = try await Task.detached(priority: .userInitiated) { () -> DrawioImport.Parsed in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes { throw CocoaError(.fileReadTooLarge) }
            return try DrawioImport.parse(try Data(contentsOf: url), name: name)
        }.value
        let rasterizer = SVGRasterizer()
        var entries: [UserLibrary.Entry] = [], images: [UUID: Data] = [:]
        var report = Report(library: UserLibrary(id: UUID(), name: name, entries: []), duplicates: parsed.duplicates, external: parsed.external,
                            geometry: parsed.geometry, broken: parsed.broken)
        for (index, item) in parsed.items.enumerated() {
            try Task.checkCancellation()
            progress(index, parsed.items.count)
            let png = item.isSVG ? await rasterizerPNG(rasterizer, item) : await Task.detached(priority: .userInitiated) { rasterPNG(item.data) }.value
            guard let png else { report.broken += 1; continue }
            let id = UUID()
            images[id] = png
            entries.append(.init(id: id, title: item.title, width: item.width, height: item.height))
        }
        report.library.entries = entries
        guard !entries.isEmpty else { return report }
        let library = report.library, saved = images
        try await Task.detached { try store.save(library, images: saved) }.value
        progress(parsed.items.count, parsed.items.count)
        return report
    }

    @MainActor
    private static func rasterizerPNG(_ rasterizer: SVGRasterizer, _ item: DrawioImport.Item) async -> Data? {
        await rasterizer.png(svg: item.data, width: item.width, height: item.height)
    }

    /// PNG, JPEG und GIF: auf höchstens 512 Pixel lange Kante, als PNG.
    static func rasterPNG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let longest = max(image.size.width, image.size.height) * image.scale
        let factor = min(1, SVGRasterizer.edge / max(longest, 1))
        let size = CGSize(width: max((image.size.width * image.scale * factor).rounded(), 1), height: max((image.size.height * image.scale * factor).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
