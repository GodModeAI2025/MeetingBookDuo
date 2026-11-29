import CoreImage
import ImageIO
import PencilKit
import PhotosUI
import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import Vision
import VisionKit

// Paket M: Bilder und Dateikarten nach Apple Freeform. Nur diese Datei (plus Tests) gehört M;
// Board, Leiste, BoardItemView, BoardItemEditor und BoardInspector bleiben unberührt.
// Die Bytes liegen über `BoardStore.addImage` als Datei nach Hash, die Payload trägt nur den Hash,
// so bleiben die Stände der Tafel und das Rückgängig klein.

// MARK: Payload

/// Ein Bild auf der Tafel. Zuschnitt, Maske und Eckenradius wirken ohne die Datei zu ändern (zerstörungsfrei),
/// das Original bleibt also erhalten und das Zurücknehmen kostet nichts.
struct ImagePayload: BoardPayload {
    var hash: String
    /// Die Beschreibung, die auch ans Modell geht.
    var caption: String?
    /// Der sichtbare Ausschnitt in Einheitskoordinaten des Bildes (0 bis 1), nil ist das ganze Bild.
    var crop: CGRect?
    /// Eckenradius in Punkten beim Rechteck, nil ist eckig.
    var cornerRadius: Double?
    /// Die Form, in die das Bild gelegt wird, nil ist das Rechteck.
    var mask: ImageMask?
    /// Eine Seite aus „PDF importieren“: Dateiname ohne Endung, Seitennummer ab 1 und der Text der Seite in einer Zeile, gekürzt
    /// (`PDFImport.excerpt`). nil bei Fotos und auf älteren Tafeln.
    var pdf: String?
    var page: Int?
    var text: String?
    /// Die Originaldatei hinter der Vorschau im selben Hash-Speicher, mit ihrem Namen samt Endung, für „Original öffnen“ und „Teilen“.
    /// Bei Datei-Importen und PDF-Seiten, nil bei Fotos und auf älteren Tafeln.
    var file: String?
    var fileName: String?
    /// Der Mermaid-Quelltext, aus dem das Modell das Bild gezeichnet hat (`board_add` mit kind mermaid). nil bei allen anderen Bildern.
    var mermaid: String?

    var name: String { mermaid.map(MermaidWidget.kindName) ?? (page != nil ? "PDF-Seite" : file != nil ? "Datei" : "Bild") }
    var keepsAspect: Bool { true }

    /// Bei einer PDF-Seite und einer Datei steht der Text mit in der Zeile, so liest das Modell ihn, ohne das Bild entziffern zu müssen.
    func summary(in board: Board) -> String? {
        let caption = caption?.isEmpty == false ? caption : nil
        let title: String
        if mermaid != nil {
            return name + (caption.map { " „\($0)“" } ?? "")
        } else if let pdf, let page {
            title = "PDF „\(pdf)“, Seite \(page)" + (caption.map { " „\($0)“" } ?? "")
        } else if let fileName {
            title = "Datei „\(fileName)“" + (caption.map { " „\($0)“" } ?? "")
        } else {
            return caption.map { "Bild „\($0)“" } ?? name
        }
        guard let text, !text.isEmpty else { return title }
        return "\(title): \(text)"
    }

    /// Mit Original zeigt die Vorschau die Datei selbst, sonst das Bild.
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) {
        if let file { return MediaPreview.present(hash: file, name: fileName ?? "Datei", in: session) }
        MediaPreview.present(hash: hash, name: (caption?.isEmpty == false ? caption! : "Bild") + ".jpg", in: session)
    }

    /// Der Umriss, in den das Bild geschnitten wird. Die Formen leiht die Maske sich von `ShapePayload.outline`, damit Bild und Form gleich aussehen.
    var clip: AnyShape {
        switch mask {
        case .none: AnyShape(RoundedRectangle(cornerRadius: cornerRadius ?? 0))
        case .circle: AnyShape(Circle())
        case .some(let mask): AnyShape(MaskOutline(kind: mask.kind))
        }
    }
}

/// Die Formen für die Maske. Rechteck und abgerundetes Rechteck sind `nil` mit Eckenradius, die übrigen folgen den Formen der Tafel,
/// ohne die kombinierte. Der Kreis liegt mittig im kürzeren Maß.
enum ImageMask: String, Codable, Hashable, Sendable, CaseIterable {
    case oval, circle, capsule, diamond, parallelogram, document, cylinder, triangle, hexagon

    var label: String { self == .circle ? "Kreis" : kind.label }
    var kind: ShapePayload.Kind { ShapePayload.Kind(rawValue: rawValue) ?? .oval }
}

private struct MaskOutline: Shape {
    let kind: ShapePayload.Kind
    func path(in rect: CGRect) -> Path { ShapePayload(kind: kind).outline(in: rect) }
}

extension BoardShadow {
    /// Die beiden Stufen für Bilder, im Menü und im Format-Blatt dieselben. Die starke bleibt innerhalb von `BoardOutput.margin`.
    static let soft = BoardShadow()
    static let strong = BoardShadow(radius: 16, x: 0, y: 8, opacity: 0.45)
}

/// Video, Audio und andere Dateien, die kein Bild sind: eine Karte mit Symbol und Name, Vorschau per Doppeltipp.
struct CardPayload: BoardPayload {
    var title: String
    /// Die Bytes der Datei im selben Hash-Speicher wie die Bilder, für die Vorschau. nil bei alten Tafeln.
    var hash: String?
    /// Der ursprüngliche Dateiname mit Endung, für Symbol und Vorschau.
    var fileName: String?

    var name: String { "Karte" }
    func summary(in board: Board) -> String? { "Datei „\(title)“" }

    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) {
        guard let hash else { return }
        MediaPreview.present(hash: hash, name: fileName ?? title, in: session)
    }

    /// Ein Symbol nach Art der Datei: Film, Ton, PDF, sonst ein Blatt.
    var icon: String {
        guard let ext = fileName.map({ ($0 as NSString).pathExtension }), !ext.isEmpty,
              let type = UTType(filenameExtension: ext) else { return "doc" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        return "doc"
    }
}

// MARK: Bilder im Speicher

/// Die geladenen Bilder je Hash. Fängt zwei Dinge ab: das Bild liegt beim Einfügen noch nicht auf der Platte
/// (der Schreibvorgang läuft asynchron), und das Papier würde sonst bei jedem Neuzeichnen die JPEG-Datei neu dekodieren.
/// Der Hash ist der Inhalt, dieselben Bytes ergeben überall dasselbe Bild, der Cache darf also über Tafeln hinweg greifen.
@MainActor
enum BoardImages {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    static func image(_ hash: String, files: BoardFiles?) -> UIImage? {
        if let image = cache.object(forKey: hash as NSString) { return image }
        guard let url = files?.imageFile(hash), let image = UIImage(contentsOfFile: url.path(percentEncoded: false)) else { return nil }
        store(hash, image)
        return image
    }

    /// Beim Einfügen das schon dekodierte Bild ablegen, damit es sofort erscheint, auch bevor es auf der Platte liegt.
    static func store(_ hash: String, _ image: UIImage) {
        cache.setObject(image, forKey: hash as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
    }

    /// Nur so viele Pixel, wie die Ansicht zeigt, auf halbe Zweierpotenzen aufgerundet: höchstens 1,42-mal so lang wie verlangt, und Ziehen
    /// an der Größe dekodiert nur an den Stufen neu. Sonst hielte eine Lesestufe über viele PDF-Seiten jede in voller Auflösung im Speicher,
    /// denn die Ansichten halten ihre Bilder. Das ganze Bild erst ab der längsten Kante, die auf die Tafel kommt, und solange die Datei noch nicht liegt.
    static func image(_ hash: String, files: BoardFiles?, fitting pixels: CGFloat) -> UIImage? {
        let edge = pow(2, (log2(max(pixels, 64)) * 2).rounded(.up) / 2).rounded(.up)
        guard edge < CGFloat(BoardLimits.maxImageEdge), let url = files?.imageFile(hash) else { return image(hash, files: files) }
        let key = "\(hash)@\(Int(edge))" as NSString
        if let image = cache.object(forKey: key) { return image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: edge] as CFDictionary)
        else { return image(hash, files: files) }
        let image = UIImage(cgImage: small)
        cache.setObject(image, forKey: key, cost: small.width * small.height * 4)
        return image
    }
}

// MARK: Darstellung

struct ImageItemView: View {
    let payload: ImagePayload
    var style = BoardStyle(fill: nil, stroke: nil)
    @Environment(\.boardFiles) private var files
    @Environment(\.boardRaster) private var raster
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let crop = payload.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            let shown = CGSize(width: geo.size.width / crop.width, height: geo.size.height / crop.height)
            if let image = BoardImages.image(payload.hash, files: files, fitting: max(shown.width, shown.height) * raster * displayScale) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: shown.width, height: shown.height)
                    .offset(x: -crop.minX * shown.width, y: -crop.minY * shown.height)
            } else {
                Color(.sRGB, white: 0.9).overlay { Image(systemName: "photo").foregroundStyle(Color(.sRGB, white: 0.6)) }
            }
        }
        .clipShape(payload.clip)
        // Doppelt so breit gestrichen und mit dem Bild beschnitten: Der Rahmen liegt ganz innen und folgt jeder Maske.
        // Die Strichart kommt aus `style.line` wie bei Linien, mit denselben Längen auf der sichtbaren Breite.
        .overlay {
            if let stroke = style.stroke {
                payload.clip.stroke(stroke.color, style: StrokeStyle(lineWidth: style.lineWidth * 2, lineCap: style.line?.dash == .dotted ? .round : .butt,
                                                                     dash: MediaStyle.dash(style.line?.dash ?? .solid, width: style.lineWidth)))
                    .clipShape(payload.clip)
            }
        }
    }
}

struct CardItemView: View {
    let payload: CardPayload
    let size: CGSize

    var body: some View {
        RoundedRectangle(cornerRadius: 12).fill(Color(.sRGB, white: 0.95))
            .overlay {
                VStack(spacing: 8) {
                    Image(systemName: payload.icon).font(.system(size: min(size.width, size.height) * 0.28))
                        .foregroundStyle(Color(.sRGB, red: 0, green: 0, blue: 0.6))
                    BoardText(payload.title, size: CGSize(width: size.width, height: size.height * 0.4),
                              style: BoardTextStyle(size: 13, align: .center))
                }
                .padding(8)
            }
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Color(.sRGB, white: 0.8), lineWidth: 1) }
    }
}

// MARK: Format

struct MediaInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        switch item.content {
        case .image(let payload): ImageControls(item: item, payload: payload, session: session)
        case .card(let payload): CardControls(item: item, payload: payload, session: session)
        default: EmptyView()
        }
    }
}

/// Zuschneiden, Maske, Ecken, Beschreibung, Schatten und Ersetzen eines Bildes.
private struct ImageControls: View {
    let item: BoardItem
    let payload: ImagePayload
    let session: BoardSession
    @State private var replacing: [PhotosPickerItem] = []

    var body: some View {
        Section("Beschreibung") {
            MediaCaptionField(item: item, session: session)
        }
        Section("Form") {
            Picker("Maske", selection: maskBinding) {
                Text("Rechteck").tag(ImageMask?.none)
                ForEach(ImageMask.allCases, id: \.self) { Text($0.label).tag(ImageMask?.some($0)) }
            }
            if payload.mask == nil {
                Stepper("Ecken \(Int(payload.cornerRadius ?? 0)) pt", value: cornerBinding, in: 0...200, step: 4)
            }
        }
        Section("Rahmen und Schatten") {
            BoardOptionalColorRow(title: "Rahmen", color: strokeBinding)
            if item.style.stroke != nil {
                Stepper("Rahmenstärke \(Int(item.style.lineWidth)) pt", value: lineWidthBinding, in: 1...20, step: 1)
                Picker("Rahmenlinie", selection: dashBinding) {
                    ForEach(MediaStyle.dashes, id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            Picker("Schatten", selection: shadowBinding) {
                ForEach(MediaStyle.shadows, id: \.name) { Text($0.name).tag($0.shadow) }
            }
            Picker("Deckkraft", selection: opacityBinding) {
                ForEach(MediaStyle.opacities, id: \.self) { Text("\(Int($0 * 100)) %").tag($0) }
            }
        }
        Section("Zuschnitt") {
            MediaCropControls(item: item, session: session)
        }
        Section {
            if MediaImport.removesBackground {
                Button("Hintergrund entfernen", systemImage: "person.crop.rectangle.badge.xmark") {
                    Task { await MediaImport.removeBackground(item.id, payload, in: session) }
                }
            }
            if let file = payload.file {
                Button("Original öffnen", systemImage: "doc.viewfinder") { MediaPreview.present(hash: file, name: payload.fileName ?? "Datei", in: session) }
                Button("Teilen", systemImage: "square.and.arrow.up") { MediaShare.present(hash: file, name: payload.fileName ?? "Datei", in: session) }
            }
            PhotosPicker("Ersetzen", selection: $replacing, maxSelectionCount: 1, matching: .images)
        }
        .onChange(of: replacing) { _, items in
            guard let pick = items.first else { return }
            replacing = []
            Task { await MediaImport.replace(item.id, with: pick, in: session) }
        }
    }

    private var maskBinding: Binding<ImageMask?> {
        Binding(get: { payload.mask }, set: { new in session.edit(item.id) { MediaStyle.setMask(new, of: &$0) } })
    }

    private var strokeBinding: Binding<BoardColor?> {
        Binding(get: { item.style.stroke }, set: { new in session.edit(item.id) { $0.style.stroke = new } })
    }

    private var lineWidthBinding: Binding<Double> {
        Binding(get: { item.style.lineWidth }, set: { new in session.edit(item.id) { $0.style.lineWidth = new } })
    }

    private var dashBinding: Binding<BoardLineStyle.Dash> {
        Binding(get: { item.style.line?.dash ?? .solid }, set: { new in session.edit(item.id) { MediaStyle.setDash(new, of: &$0) } })
    }

    private var opacityBinding: Binding<Double> {
        Binding(get: { MediaStyle.opacities.min { abs($0 - item.opacity) < abs($1 - item.opacity) } ?? 1 },
                set: { new in session.edit(item.id) { $0.opacity = new } })
    }

    private var cornerBinding: Binding<Double> {
        Binding(get: { payload.cornerRadius ?? 0 }, set: { new in
            session.edit(item.id) { if case .image(var p) = $0.content { p.cornerRadius = new > 0 ? new : nil; $0.content = .image(p) } }
        })
    }

    private var shadowBinding: Binding<BoardShadow?> {
        Binding(get: { item.shadow }, set: { new in session.edit(item.id) { $0.shadow = new } })
    }
}

/// Was Kontextmenü und Format-Blatt an einem Bild gleich einstellen: Maske, Schatten, Deckkraft.
enum MediaStyle {
    static let shadows: [(name: String, shadow: BoardShadow?)] = [("Kein", nil), ("Leicht", .soft), ("Stark", .strong)]
    static let opacities: [Double] = [1, 0.75, 0.5, 0.25]
    static let dashes: [(BoardLineStyle.Dash, String)] = [(.solid, "Durchgezogen"), (.dashed, "Gestrichelt"), (.dotted, "Gepunktet")]

    /// Die Längen der Linien (`LineItemView`). Der Rahmen wird doppelt so breit gestrichen, ein Punkt ist also doppelt so groß,
    /// darum der doppelte Abstand der Punkte.
    static func dash(_ dash: BoardLineStyle.Dash, width: Double) -> [CGFloat] {
        switch dash {
        case .solid: []
        case .dashed: [width * 4, width * 3]
        case .dotted: [0.1, width * 4.4]
        }
    }

    /// Die Strichart des Rahmens, nur an Bildern. Die Form zeichnet ihren Rahmen durchgezogen.
    static func setDash(_ dash: BoardLineStyle.Dash, of item: inout BoardItem) {
        guard case .image = item.content else { return }
        var line = item.style.line ?? BoardLineStyle()
        line.dash = dash
        item.style.line = line
    }

    /// Die Maske setzen. „Abgerundet“ ist das Rechteck mit Radius. Der Kreis schneidet die Mitte quadratisch zu und macht den Rahmen
    /// quadratisch, sonst bliebe neben ihm leere Fläche wählbar. Der Rahmen steht schon im Seitenverhältnis des Ausschnitts, das reicht zum Rechnen.
    static func setMask(_ mask: ImageMask?, cornerRadius: Double? = nil, of item: inout BoardItem) {
        guard case .image(var p) = item.content else { return }
        p.mask = mask
        if mask == nil, let cornerRadius { p.cornerRadius = cornerRadius > 0 ? cornerRadius : nil }
        let (w, h) = (item.size.width, item.size.height)
        if mask == .circle, abs(w - h) > 0.5, w > 0, h > 0 {
            var crop = p.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            if w > h {
                let width = crop.width * h / w
                crop = CGRect(x: crop.midX - width / 2, y: crop.minY, width: width, height: crop.height)
            } else {
                let height = crop.height * w / h
                crop = CGRect(x: crop.minX, y: crop.midY - height / 2, width: crop.width, height: height)
            }
            p.crop = crop
            item.size = CGSize(width: min(w, h), height: min(w, h))
        }
        item.content = .image(p)
    }
}

/// Die vier Ränder des Zuschnitts als Schieber in Prozent. Schieber sind barrierefrei, 44 pt hoch und im UI-Test fahrbar.
/// Während des Ziehens `preview`, am Ende `commit`: ein Schritt Rückgängig je Zuschnitt. Das Seitenverhältnis des
/// Rahmens zieht mit dem Ausschnitt mit, sonst stauchte das Bild.
private struct MediaCropControls: View {
    let item: BoardItem
    let session: BoardSession

    private enum Edge: String, CaseIterable, Identifiable {
        case left, right, top, bottom
        var id: String { rawValue }
        var title: String { switch self { case .left: "Links"; case .right: "Rechts"; case .top: "Oben"; case .bottom: "Unten" } }
    }

    private static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    var body: some View {
        ForEach(Edge.allCases) { slider($0) }
        if crop != Self.full { Button("Zuschnitt zurücksetzen") { apply(Self.full, commit: true) } }
    }

    private var crop: CGRect {
        if case .image(let p) = item.content { return p.crop ?? Self.full }
        return Self.full
    }

    /// Der eingestellte Rand (Anteil, der wegfällt) für eine Seite.
    private func inset(_ edge: Edge) -> CGFloat {
        switch edge {
        case .left: crop.minX
        case .right: 1 - crop.maxX
        case .top: crop.minY
        case .bottom: 1 - crop.maxY
        }
    }

    /// Der neue Ausschnitt, wenn ein Rand gesetzt wird, mindestens 5 % breit und hoch, damit nichts umklappt.
    private func rect(setting value: CGFloat, for edge: Edge) -> CGRect {
        var r = crop
        let minSize: CGFloat = 0.05
        switch edge {
        case .left: let x = min(max(value, 0), r.maxX - minSize); r = CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)
        case .right: let maxX = min(max(1 - value, r.minX + minSize), 1); r = CGRect(x: r.minX, y: r.minY, width: maxX - r.minX, height: r.height)
        case .top: let y = min(max(value, 0), r.maxY - minSize); r = CGRect(x: r.minX, y: y, width: r.width, height: r.maxY - y)
        case .bottom: let maxY = min(max(1 - value, r.minY + minSize), 1); r = CGRect(x: r.minX, y: r.minY, width: r.width, height: maxY - r.minY)
        }
        return r
    }

    private func slider(_ edge: Edge) -> some View {
        let value = Binding<Double>(
            get: { Double(inset(edge)) },
            set: { apply(rect(setting: CGFloat($0), for: edge), commit: false) }
        )
        return VStack(alignment: .leading, spacing: 2) {
            Text(edge.title).font(.footnoteText)
            Slider(value: value, in: 0...1) { editing in if !editing { session.commit() } }
                .accessibilityLabel("Zuschnitt \(edge.title)")
        }
    }

    private func apply(_ rect: CGRect, commit: Bool) {
        let isFull = rect == Self.full
        let pixels = BoardImages.image(imageHash, files: session.files)?.size
        session.preview { board in
            board.update(item.id) {
                guard case .image(var p) = $0.content else { return }
                p.crop = isFull ? nil : rect
                $0.content = .image(p)
                // Das Seitenverhältnis des Rahmens auf den Ausschnitt bringen, Breite bleibt.
                if let pixels { $0.size.height = MediaImport.croppedHeight(width: $0.size.width, crop: rect, pixels: pixels) }
            }
        }
        if commit { session.commit() }
    }

    private var imageHash: String {
        if case .image(let p) = item.content { return p.hash }
        return ""
    }
}

/// Name der Karte und Schatten.
private struct CardControls: View {
    let item: BoardItem
    let payload: CardPayload
    let session: BoardSession
    @State private var showFiles = false

    var body: some View {
        Section("Name") {
            MediaCaptionField(item: item, session: session)
        }
        Section {
            Toggle("Schatten", isOn: shadowBinding)
            Button("In Bild umwandeln", systemImage: "photo") { Task { await MediaImport.convertCards([item.id], in: session) } }
            Button("Ersetzen") { showFiles = true }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            Task { await MediaImport.replaceCard(item.id, with: url, in: session) }
        }
    }

    private var shadowBinding: Binding<Bool> {
        Binding(get: { item.shadow != nil }, set: { on in session.edit(item.id) { $0.shadow = on ? BoardShadow() : nil } })
    }
}

/// Beschreibung (Bild) oder Name (Karte). Ein eigener Entwurf, erst beim Abschließen ein Schritt Rückgängig,
/// sonst wäre jeder Buchstabe ein eigener.
private struct MediaCaptionField: View {
    let item: BoardItem
    let session: BoardSession
    @State private var draft: String

    init(item: BoardItem, session: BoardSession) {
        self.item = item
        self.session = session
        _draft = State(initialValue: Self.current(item))
    }

    var body: some View {
        TextField(prompt, text: $draft, axis: .vertical)
            .lineLimit(1...4)
            .onSubmit(commit)
            .onDisappear(perform: commit)
            .accessibilityLabel(prompt)
    }

    private var prompt: String { if case .card = item.content { "Name" } else { "Beschreibung" } }

    private static func current(_ item: BoardItem) -> String {
        switch item.content {
        case .image(let p): p.caption ?? ""
        case .card(let p): p.title
        default: ""
        }
    }

    private func commit() {
        session.edit(item.id) {
            switch $0.content {
            case .image(var p): p.caption = draft.isEmpty ? nil : draft; $0.content = .image(p)
            case .card(var p): p.title = draft; $0.content = .card(p)
            default: break
            }
        }
    }
}

// MARK: Auswahlflächen für „Hinzufügen“

/// Woher ein Bild kommt. Die Taste „Hinzufügen“ setzt es, `MediaPickers` öffnet die passende Auswahl.
enum MediaSource: Hashable {
    case photos, camera, scanner, files

    /// Kamera und Scanner gibt es im Simulator nicht, dann ist der Eintrag aus statt stumm. Ohne Kameratext in der Info.plist auch.
    @MainActor var isAvailable: Bool {
        switch self {
        case .camera: BoardCamera.allowed && UIImagePickerController.isSourceTypeAvailable(.camera)
        case .scanner: BoardCamera.allowed && VNDocumentCameraViewController.isSupported
        default: true
        }
    }
}

/// Die Auswahlflächen (Fotos, Datei, Kamera, Scannen). Image Playground gibt es in MeetingBook nicht. Sie hängen an der Taste „Hinzufügen“ selbst, nicht an
/// ihren Menüeinträgen: In einem Menü laufen keine Auswahlflächen, an einem Leisteneintrag schon, auch wenn das System ihn
/// unter „Weitere“ legt (im Simulator auf dem Außendisplay geprüft), wie `AttachmentMenu` es vormacht.
struct MediaPickers: ViewModifier {
    let session: BoardSession
    @Binding var source: MediaSource?
    @Environment(\.displayScale) private var displayScale
    @State private var photos: [PhotosPickerItem] = []
    @State private var tooBig = false
    /// Ein PDF aus „Datei“ wartet hier, bis die Dateiauswahl ganz zu ist. Ein Blatt, das SwiftUI während des Schließens zeigen soll, verwirft es.
    @State private var pendingPDF: URL?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: shows(.photos), selection: $photos, maxSelectionCount: 4, matching: .images)
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                photos = []
                Task { await MediaImport.add(items, in: session) }
            }
            .fileImporter(isPresented: shows(.files), allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                // shortcut: bei mehreren PDFs auf einmal öffnet nur das letzte das Blatt; nachrüsten, wenn mehrere PDFs am Stück gebraucht werden.
                pendingPDF = urls.last(where: MediaImport.isPDF)
                openPendingPDF()
                Task {
                    let any = await MediaImport.add(files: urls.filter { !MediaImport.isPDF($0) }, in: session)
                    if !any { tooBig = true }
                }
            }
            .onChange(of: source) { openPendingPDF() }
            .fullScreenCover(isPresented: shows(.camera)) {
                MediaCamera { data in
                    source = nil
                    if let data { MediaImport.add(data: data, in: session) }
                }
            }
            .fullScreenCover(isPresented: shows(.scanner)) {
                ScannerView { pages in
                    source = nil
                    MediaImport.add(scans: pages, in: session)
                }
            }
            .alert("Datei zu groß", isPresented: $tooBig) {
                Button("OK", role: .cancel) { }
            } message: {
                Text("Eine Datei über \(ByteCountFormatter.string(fromByteCount: Int64(BoardLimits.maxFileBytes), countStyle: .file)) passt nicht auf die Tafel.")
            }
            .modifier(MediaDemoAutostart(session: session, displayScale: displayScale))
    }

    /// Erst wenn die Dateiauswahl zu ist: Die Antwort kann vor oder nach dem Schließen kommen, darum fragen beide Stellen.
    private func openPendingPDF() {
        guard source != .files, let url = pendingPDF else { return }
        pendingPDF = nil
        session.present("pdf") { PDFImportSheet(session: session, url: url) }
    }

    /// Schließt nur, was diese Fläche selbst zeigt, sonst nähme das Schließen einer Fläche die nächste mit.
    private func shows(_ wanted: MediaSource...) -> Binding<Bool> {
        Binding(get: { source.map(wanted.contains) ?? false }, set: { if !$0, let shown = source, wanted.contains(shown) { source = nil } })
    }
}

/// Füllt per `-tafelMedien` die Tafel beim Start ohne Menü, nur Debug. Hängt an der Taste „Hinzufügen“, die beim Öffnen der
/// Tafel entsteht; der UI-Test braucht dann keine Menünavigation.
private struct MediaDemoAutostart: ViewModifier {
    let session: BoardSession
    let displayScale: CGFloat

    func body(content: Content) -> some View {
        #if DEBUG
        content.task {
            guard ProcessInfo.processInfo.arguments.contains("-tafelMedien"), session.files != nil, session.board.items.isEmpty else { return }
            MediaDemo.addImage(to: session)
            MediaDemo.addCard(to: session)
            MediaDemo.saveJPEG(session.board, displayScale: displayScale, files: session.files)
        }
        #else
        content
        #endif
    }
}

/// Einträge im Menü „Weitere“. In einem Menü laufen keine Auswahlflächen, hier stehen nur Aktionen über `session`:
/// Hintergrund entfernen und die Vorschau.
struct MediaMenuEntries: View {
    let session: BoardSession

    var body: some View {
        if let item = session.selectedItems.first, session.selection.count == 1 {
            switch item.content {
            case .image(let payload):
                Section {
                    if MediaImport.removesBackground {
                        Button("Hintergrund entfernen", systemImage: "person.crop.rectangle.badge.xmark") {
                            Task { await MediaImport.removeBackground(item.id, payload, in: session) }
                        }
                    }
                    Button("Vorschau", systemImage: "eye") { payload.doubleTapped(item, session: session) }
                }
            case .card(let payload) where payload.hash != nil:
                Section { Button("Vorschau", systemImage: "eye") { payload.doubleTapped(item, session: session) } }
            default: EmptyView()
            }
        }
    }
}

// MARK: Einfügen, Ersetzen, Hintergrund

/// Aus der Zwischenablage des Systems, in dieser Reihenfolge: Bild, Adresse, Text. Ein Link aus Safari trägt Adresse und Text, er kommt als Adresse.
enum BoardPasted: Transferable {
    case image(Data), link(URL), text(String)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { BoardPasted.image($0) }
        ProxyRepresentation(importing: { (url: URL) in BoardPasted.link(url) })
        ProxyRepresentation(importing: { (text: String) in BoardPasted.text(text) })
    }
}

/// Bilder und Dateien auf die Tafel bringen. Die Bytes gehen über `BoardStore.addImage` (den Weg, den der Kern
/// anbietet: `BoardFiles` trägt Speicher und Schlüssel). Ohne Speicher (reiner Demo-Modus) geht nichts, dann fehlt der Ort.
@MainActor
enum MediaImport {
    /// Längste Kante beim Anlegen, damit ein Foto die Ansicht nicht sprengt.
    nonisolated static let placeEdge: CGFloat = 260

    static func add(_ items: [PhotosPickerItem], in session: BoardSession) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            add(data: data, in: session)
        }
    }

    static func add(data: Data, in session: BoardSession) {
        guard let files = session.files, let jpeg = ImagePrep.jpegWithinLimits(data), let image = UIImage(data: jpeg) else { return }
        let hash = files.store.addImage(jpeg, for: files.key)
        BoardImages.store(hash, image)
        session.add(.image(ImagePayload(hash: hash)), size: size(for: image.size), style: BoardStyle(fill: nil, stroke: nil))
    }

    /// Was der Knopf „Einsetzen“ des Systems liefert: Bilder wie aus „Fotos“, eine Webadresse und Text als Textfeld.
    /// shortcut: Ein Link wird ein Textfeld mit der Adresse, keine Karte mit Titel und Vorschau. Das Modell braucht nur die Adresse, und
    /// `LPMetadataProvider` riefe jede eingefügte Adresse gleich ab, auch Einmal-Links. Nachrüsten, wenn Links auf der Tafel aufgehen sollen.
    static func paste(_ items: [BoardPasted], in session: BoardSession) {
        for item in items {
            switch item {
            case .image(let data): add(data: data, in: session)
            // Eine Dateiadresse aus „Dateien“ zeigte nur einen Pfad im Gerät, die Datei selbst kommt so nicht mit.
            case .link(let url): if ["http", "https"].contains(url.scheme?.lowercased()) { add(text: url.absoluteString, in: session) }
            case .text(let text):
                if let lines = BoardStickyStack.lines(text) {
                    let saved = BoardStyleTool.defaultStyle(for: "sticky", in: session)
                    session.insert(BoardStickyStack.items(lines, style: saved?.text, color: saved?.fill))
                } else {
                    add(text: text, in: session)
                }
            }
        }
    }

    /// Ein Textfeld im gesicherten Standardstil wie „Text“, so breit wie der Text, höchstens 320 pt, und so hoch, dass nichts abgeschnitten wird.
    /// Höchstens aber ein Zehntel der Fläche: Ein ganzes Dokument hinge sonst über ihren Rand hinaus, wohin die Ansicht nicht kommt. Der Rest
    /// wird dann abgeschnitten wie in einem Feld, das man von Hand kleiner zieht. Im Objekt bleibt der ganze Text.
    static func add(text: String, in session: BoardSession) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let saved = BoardStyleTool.defaultStyle(for: "text", in: session)?.text, style = saved ?? BoardTextStyle()
        let line = (BoardText.withList(text, list: style.list) as NSString).boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: style.uiFont], context: nil).width
        let width = min(max(ceil(line) + 2 * TableGeometry.padding + 2, 40), 320)
        let size = CGSize(width: width, height: min(TableGeometry.measuredHeight(text, width: width, style: style), BoardGeometry.side / 10))
        session.add(.text(TextPayload(text: text, style: saved)), size: size, style: BoardStyle(fill: nil, stroke: nil))
    }

    static func add(scans pages: [Data], in session: BoardSession) {
        for jpeg in pages { add(data: jpeg, in: session) }
    }

    /// PDFs gehen nicht hierher, sondern Seite für Seite über das Importblatt (`MediaPickers`).
    nonisolated static func isPDF(_ url: URL) -> Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true }

    /// Dateien kommen immer als Bild: ein lesbares Bild direkt, alles andere als Bild seiner Vorschau mit dem Original daran.
    /// Liefert false, wenn etwas zu groß war.
    @discardableResult
    static func add(files urls: [URL], in session: BoardSession) async -> Bool {
        var ok = true
        for url in urls {
            guard let (data, name) = await read(url) else { ok = false; continue }
            if ImagePrep.jpegWithinLimits(data) != nil {
                add(data: data, in: session)
            } else {
                await addFile(data: data, name: name, in: session)
            }
        }
        return ok
    }

    /// Eine Datei, die kein Bild ist, als Bild ihrer Vorschau.
    static func addFile(data: Data, name: String, in session: BoardSession) async {
        guard session.files != nil else { return }
        let (image, text) = await preview(of: data, name: name)
        addPreview(image: image, original: data, name: name, text: text, in: session)
    }

    /// Der feste Kern ohne Quick Look, den die Tests treiben: Vorschau als Bild, Original und Text am Bild.
    @discardableResult
    static func addPreview(image: UIImage, original: Data?, name: String, text: String?, in session: BoardSession) -> UUID? {
        guard let files = session.files, let payload = previewPayload(image: image, original: original, name: name, text: text, files: files) else { return nil }
        return session.add(.image(payload), size: size(for: image.size), style: BoardStyle(fill: nil, stroke: nil))
    }

    static func previewPayload(image: UIImage, original: Data?, name: String, text: String?, files: BoardFiles) -> ImagePayload? {
        // Auf Weiß als JPEG: Symbole kommen mit Transparenz, die Tafel und das Bild ans Modell sind hell.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let flat = UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            image.draw(in: CGRect(origin: .zero, size: pixels))
        }
        guard let jpeg = flat.jpegData(compressionQuality: 0.9) else { return nil }
        let hash = files.store.addImage(jpeg, for: files.key)
        BoardImages.store(hash, flat)
        let file = original.map { files.store.addImage($0, for: files.key) }
        let text = text.map(PDFImport.excerpt).flatMap { $0.isEmpty ? nil : $0 }
        return ImagePayload(hash: hash, text: text, file: file, fileName: file == nil ? nil : name)
    }

    /// Alte Dateikarten werden Bilder ihrer Vorschau, in einem Schritt Rückgängig. Breite und Mitte bleiben, die Höhe folgt dem Bild.
    /// Eine Karte ohne Datei (sehr alte Tafeln) bekommt das Symbolbild mit ihrem Namen.
    static func convertCards(_ ids: Set<UUID>, in session: BoardSession) async {
        guard let files = session.files else { return }
        var converted: [UUID: (ImagePayload, CGSize)] = [:]
        for item in session.board.items where ids.contains(item.id) {
            guard case .card(let card) = item.content else { continue }
            let name = card.fileName ?? card.title
            let data = card.hash.flatMap { try? Data(contentsOf: files.imageFile($0)) }
            let (image, text) = data != nil ? await preview(of: data!, name: name) : (placeholder(name), nil)
            guard var payload = previewPayload(image: image, original: data, name: name, text: text, files: files) else { continue }
            if card.title != name, !card.title.isEmpty { payload.caption = card.title }
            converted[item.id] = (payload, size(for: image.size, width: item.size.width))
        }
        guard !converted.isEmpty else { return }
        session.change { board in
            for (id, (payload, size)) in converted {
                board.update(id) { $0.content = .image(payload); $0.size = size }
            }
        }
    }

    /// Das Bild einer Datei über Quick Look in Seitengröße wie bei PDF-Seiten. Quick Look braucht die Endung, darum eine Kopie mit dem
    /// Namen, die danach wieder geht. Ohne Vorschau ein Symbol mit Namen, so wird jede Datei ein Bild. Den Text einer Datei liest MeetingBook nicht: Das bräuchte eine
    /// Anhang-Umwandlung, die es hier nicht gibt, also kommt hier keiner mit.
    static func preview(of data: Data, name: String) async -> (UIImage, String?) {
        guard let url = try? TemporaryFiles.fileURL(named: name), (try? data.write(to: url)) != nil else { return (placeholder(name), nil) }
        defer { TemporaryFiles.remove(url) }
        let edge = PDFImport.maxEdge / 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: edge, height: edge), scale: 2, representationTypes: .thumbnail)
        let image = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request))?.uiImage
        return (image ?? placeholder(name), nil)
    }

    /// Ein Blatt mit dem Symbol der Dateiart und dem Namen, wie früher die Karte.
    static func placeholder(_ name: String) -> UIImage {
        let size = CGSize(width: 480, height: 340)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.95, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let symbol = UIImage(systemName: CardPayload(title: name, fileName: name).icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 110))?
                .withTintColor(UIColor(red: 0, green: 0, blue: 0.6, alpha: 1), renderingMode: .alwaysOriginal)
            if let symbol { symbol.draw(at: CGPoint(x: (size.width - symbol.size.width) / 2, y: 50)) }
            let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineBreakMode = .byTruncatingMiddle
            (name as NSString).draw(in: CGRect(x: 20, y: 240, width: size.width - 40, height: 60),
                                    withAttributes: [.font: UIFont.systemFont(ofSize: 30, weight: .medium), .foregroundColor: UIColor.black, .paragraphStyle: style])
        }
    }

    static func replace(_ id: UUID, with pick: PhotosPickerItem, in session: BoardSession) async {
        guard session.files != nil, let data = try? await pick.loadTransferable(type: Data.self) else { return }
        replace(id, with: data, in: session)
    }

    static func replace(_ id: UUID, with data: Data, in session: BoardSession) {
        guard let files = session.files, let jpeg = ImagePrep.jpegWithinLimits(data), let image = UIImage(data: jpeg) else { return }
        let hash = files.store.addImage(jpeg, for: files.key)
        BoardImages.store(hash, image)
        session.edit(id) {
            guard case .image(var p) = $0.content else { return }
            p.hash = hash
            p.crop = nil
            p.mermaid = nil
            $0.content = .image(p)
            $0.size = size(for: image.size, width: $0.size.width)
        }
    }

    static func replaceCard(_ id: UUID, with url: URL, in session: BoardSession) async {
        guard let files = session.files, let (data, name) = await read(url) else { return }
        let hash = files.store.addImage(data, for: files.key)
        session.edit(id) {
            guard case .card(var p) = $0.content else { return }
            p.hash = hash
            p.fileName = name
            p.title = name
            $0.content = .card(p)
        }
    }

    /// Off: background removal runs an on-device Vision model, and the owner allows AI only through Private Cloud Compute and has not
    /// ruled on this one yet. `true` brings back the entries in the format sheet, the "Weitere" menu and the context menu.
    static let removesBackground = false

    /// Hintergrund entfernen über Vision. Läuft abseits des Hauptthreads; das Ergebnis liegt als PNG (mit Transparenz)
    /// im selben Hash-Speicher, der Stand zeigt danach das neue Bild. Das alte bleibt liegen, weil das Rückgängig es noch braucht.
    static func removeBackground(_ id: UUID, _ payload: ImagePayload, in session: BoardSession) async {
        guard let files = session.files, let cg = BoardImages.image(payload.hash, files: files)?.cgImage else { return }
        let png: Data? = await Task.detached {
            let handler = VNImageRequestHandler(cgImage: cg)
            let request = VNGenerateForegroundInstanceMaskRequest()
            guard (try? handler.perform([request])) != nil, let result = request.results?.first,
                  let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false) else { return nil }
            let ciImage = CIImage(cvPixelBuffer: buffer)
            guard let out = CIContext().createCGImage(ciImage, from: ciImage.extent) else { return nil }
            return UIImage(cgImage: out).pngData()
        }.value
        guard let png, let image = UIImage(data: png) else { return }
        let hash = files.store.addImage(png, for: files.key)
        BoardImages.store(hash, image)
        session.edit(id) {
            guard case .image(var p) = $0.content else { return }
            p.hash = hash
            $0.content = .image(p)
        }
    }

    /// Das ganze Bild zurück, die Breite bleibt, die Höhe folgt dem Bild.
    static func resetCrop(of item: inout BoardItem, files: BoardFiles?) {
        guard case .image(var p) = item.content else { return }
        p.crop = nil
        item.content = .image(p)
        if let pixels = BoardImages.image(p.hash, files: files)?.size { item.size = size(for: pixels, width: item.size.width) }
    }

    /// Größe beim Anlegen: das Seitenverhältnis des Bildes, längste Kante `placeEdge`. Mit `width` bleibt die Breite stehen (Ersetzen).
    nonisolated static func size(for pixels: CGSize, width: CGFloat? = nil) -> CGSize {
        let aspect = pixels.height / max(pixels.width, 1)
        if let width { return CGSize(width: width, height: width * aspect) }
        let factor = placeEdge / max(pixels.width, pixels.height, 1)
        return CGSize(width: max(pixels.width * factor, 40), height: max(pixels.height * factor, 40))
    }

    /// Die Rahmenhöhe zu einer Breite, damit der zugeschnittene Ausschnitt in seinem Pixel-Seitenverhältnis steht und nicht staucht.
    nonisolated static func croppedHeight(width: CGFloat, crop: CGRect, pixels: CGSize) -> CGFloat {
        let w = crop.width * pixels.width, h = crop.height * pixels.height
        return width * (h / max(w, 1))
    }

    /// Die Datei liegt außerhalb der App, der Zugriff ist geschützt. Lesen abseits des Hauptthreads, Größe begrenzt.
    private static func read(_ url: URL) async -> (Data, String)? {
        await Task.detached {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= BoardLimits.maxFileBytes else { return nil }
            return (Data(data), url.lastPathComponent)
        }.value
    }
}

// MARK: Teilen

/// Das Original teilen. Wie bei der Vorschau eine Kopie mit dem echten Namen, die beim Schließen wieder geht.
@MainActor
enum MediaShare {
    static func present(hash: String, name: String, in session: BoardSession) {
        guard let source = session.files?.imageFile(hash), let copy = try? TemporaryFiles.fileURL(named: name),
              (try? FileManager.default.copyItem(at: source, to: copy)) != nil else { return }
        present(copy, in: session)
    }

    /// Eine fertige Datei im Temp-Ordner teilen, sie geht beim Schließen wieder.
    static func present(_ file: URL, in session: BoardSession) {
        session.present("teilen") { MediaActivity(url: file) { session.dismissSheet() } }
    }
}

private struct MediaActivity: UIViewControllerRepresentable {
    let url: URL
    let done: () -> Void

    func makeCoordinator() -> URL { url }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in done() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: URL) {
        TemporaryFiles.remove(coordinator)
    }
}

// MARK: Vorschau (QuickLook)

/// Vorschau einer Datei. Die Bytes liegen als nackter Hash, QuickLook braucht aber eine Endung; darum eine Kopie
/// mit richtigem Namen in den Temp-Ordner, die beim Schließen wieder verschwindet.
@MainActor
enum MediaPreview {
    static func present(hash: String, name: String, in session: BoardSession) {
        guard let source = session.files?.imageFile(hash) else { return }
        session.present("vorschau") { MediaQuickLook(source: source, name: name) }
    }
}

private struct MediaQuickLook: UIViewControllerRepresentable {
    let source: URL
    let name: String

    func makeCoordinator() -> Coordinator { Coordinator(source: source, name: name) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    static func dismantleUIViewController(_ controller: QLPreviewController, coordinator: Coordinator) {
        coordinator.cleanup()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        private let copy: URL?

        init(source: URL, name: String) {
            // Eine Kopie mit der Endung des Originals, sonst erkennt QuickLook den Typ nicht.
            if let target = try? TemporaryFiles.fileURL(named: name), (try? FileManager.default.copyItem(at: source, to: target)) != nil {
                copy = target
            } else {
                copy = nil
            }
        }

        func cleanup() { if let copy { TemporaryFiles.remove(copy) } }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { copy == nil ? 0 : 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { (copy ?? URL(fileURLWithPath: "")) as NSURL }
    }
}

// MARK: Kamera

/// Ein Foto mit der Kamera. Im Simulator gibt es keine Kamera, die Taste ist dort aus.
private struct MediaCamera: UIViewControllerRepresentable {
    let onFinish: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onFinish: (Data?) -> Void
        init(onFinish: @escaping (Data?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}

// MARK: Demo für den UI-Test

#if DEBUG
/// Bringt per `-tafelMedien` zwei Bilder (eins mit runden Ecken und Zuschnitt, eins in ein Oval gelegt) und eine
/// Dateikarte ohne die Systemauswahl auf die Tafel und sichert das Tafel-JPEG, damit ein Wegwerf-UI-Test die Medien
/// prüfen kann. Nur im Debug-Build. Die Objekte liegen nah am Ursprung, wo die leere Tafel startet.
@MainActor
enum MediaDemo {
    static func addImage(to session: BoardSession) {
        guard let files = session.files else { return }
        let rounded = imageItem(.systemBlue, in: files, center: CGPoint(x: -95, y: -40)) {
            $0.cornerRadius = 24
            $0.crop = CGRect(x: 0.12, y: 0.12, width: 0.76, height: 0.76)
            $0.caption = "Gartenhaus"
        }
        let oval = imageItem(.systemOrange, in: files, center: CGPoint(x: 95, y: -40)) { $0.mask = .oval }
        session.change { board in [rounded, oval].compactMap { $0 }.forEach { board.items.append($0) } }
        if let rounded { session.select([rounded.id]) }
    }

    /// Für `-demo tafel-bilder`: dieselben Bilder, das linke mit rotem Rahmen, starkem Schatten und als Kreis, das Oval gestrichelt gerahmt, danach ohne Auswahl.
    static func addFramedImages(to session: BoardSession) {
        addImage(to: session)
        session.change { board in
            guard let index = board.items.firstIndex(where: { if case .image(let p) = $0.content { p.caption == "Gartenhaus" } else { false } }) else { return }
            board.items[index].style = BoardStyle(fill: nil, stroke: BoardPalette.swatches[2].color, lineWidth: 6)
            board.items[index].shadow = .strong
            MediaStyle.setMask(.circle, of: &board.items[index])
            // Das Oval daneben mit gestricheltem Rahmen in Tinte.
            if let oval = board.items.firstIndex(where: { if case .image(let p) = $0.content { p.mask == .oval } else { false } }) {
                board.items[oval].style = BoardStyle(fill: nil, stroke: .ink, lineWidth: 4, line: BoardLineStyle(dash: .dashed))
            }
        }
        session.select([])
    }

    static func addCard(to session: BoardSession) {
        guard let files = session.files else { return }
        let hash = files.store.addImage(samplePDF(), for: files.key)
        let card = BoardItem(center: CGPoint(x: 0, y: 150), size: CGSize(width: 170, height: 120), style: BoardStyle(fill: nil, stroke: nil),
                             content: .card(CardPayload(title: "Notiz.pdf", hash: hash, fileName: "Notiz.pdf")))
        session.change { $0.items.append(card) }
    }

    static func saveJPEG(_ board: Board, displayScale: CGFloat, files: BoardFiles?) {
        guard let jpeg = BoardOutput.jpeg(board, displayScale: displayScale, files: files) else { return }
        try? jpeg.write(to: FileManager.default.temporaryDirectory.appending(path: "tafel-medien.jpg"))
    }

    private static func imageItem(_ color: UIColor, in files: BoardFiles, center: CGPoint, edit: (inout ImagePayload) -> Void) -> BoardItem? {
        let image = sampleImage(color)
        guard let jpeg = image.jpegData(compressionQuality: 0.9) else { return nil }
        let hash = files.store.addImage(jpeg, for: files.key)
        BoardImages.store(hash, image)
        var payload = ImagePayload(hash: hash)
        edit(&payload)
        var size = CGSize(width: 150, height: 150 * image.size.height / image.size.width)
        if let crop = payload.crop { size.height = MediaImport.croppedHeight(width: size.width, crop: crop, pixels: image.size) }
        return BoardItem(center: center, size: size, style: BoardStyle(fill: nil, stroke: nil), content: .image(payload))
    }

    /// Ein buntes Beispielbild mit erkennbarem Motiv, damit sich im Tafel-JPEG farbige von weißen Flächen trennen lassen.
    private static func sampleImage(_ base: UIColor) -> UIImage {
        let size = CGSize(width: 300, height: 220)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            base.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.white.withAlphaComponent(0.85).setFill()
            context.fill(CGRect(x: 60, y: 60, width: 180, height: 100))
        }
    }

    private static func samplePDF() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 200)).pdfData { context in
            context.beginPage()
            ("Demo" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
    }
}
#endif
