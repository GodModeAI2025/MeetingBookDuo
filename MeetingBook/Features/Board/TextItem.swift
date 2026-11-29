import SwiftUI

// Paket F: Textfeld, Notizzettel und der gemeinsame Schriftstil.

/// Schrift, Größe, Farbe, Ausrichtung, Liste. Sie liegt in der Payload, nicht in `BoardStyle`:
/// Die Fallunterscheidung `BoardItemView` reicht Text- und Notizansichten nur Payload und Größe, nicht den Stil.
/// „Stil kopieren“ nimmt sie trotzdem mit, siehe `BoardStyleTool` in `ShapeItem.swift`.
struct BoardTextStyle: Codable, Hashable, Sendable {
    enum Family: String, Codable, Sendable, CaseIterable, Identifiable { case system, serif, rounded, mono; var id: String { rawValue } }
    enum Align: String, Codable, Sendable, CaseIterable, Identifiable { case leading, center, trailing; var id: String { rawValue } }

    var family = Family.system
    var size: Double = 17
    var bold = false
    var color = BoardColor.ink
    var align = Align.center
    /// Eine einfache Aufzählung: je Zeile ein Punkt. Kein Rich-Text, der Text selbst bleibt roh.
    var list = false
    /// Oben statt in der Mitte, für Überschriften von Spalten, Feldern und Folien. nil bei alten Tafeln.
    var top: Bool?
}

extension BoardTextStyle.Family {
    var label: String {
        switch self {
        case .system: "System"
        case .serif: "Serifen"
        case .rounded: "Rund"
        case .mono: "Monospace"
        }
    }

    func font(_ size: CGFloat, bold: Bool) -> Font {
        switch self {
        case .system: .system(size: size, weight: bold ? .bold : .regular)
        case .serif: .system(size: size, weight: bold ? .bold : .regular, design: .serif)
        case .rounded: .system(size: size, weight: bold ? .bold : .regular, design: .rounded)
        case .mono: .system(size: size, weight: bold ? .bold : .regular, design: .monospaced)
        }
    }
}

extension BoardTextStyle.Align {
    var text: TextAlignment {
        switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
    var frame: Alignment {
        switch self { case .leading: .leading; case .center: .center; case .trailing: .trailing }
    }
    var label: String {
        switch self { case .leading: "Linksbündig"; case .center: "Zentriert"; case .trailing: "Rechtsbündig" }
    }
    var symbol: String {
        switch self { case .leading: "text.alignleft"; case .center: "text.aligncenter"; case .trailing: "text.alignright" }
    }
}

struct TextPayload: BoardPayload {
    var text = ""
    var style: BoardTextStyle?
    var name: String { "Text" }
    func summary(in board: Board) -> String? { text.isEmpty ? nil : "Text „\(text)“" }
    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginEditing(item.id) }
}

struct StickyPayload: BoardPayload {
    var text = ""
    var style: BoardTextStyle?
    /// Die Papierfarbe, nil ist das klassische Gelb.
    var color: BoardColor?
    /// Aufgabenkarte für Kanban: eine Notiz mit Titelzeile, die erste Zeile ist der Titel, darunter Text, Wer und Fällig als Zeilen.
    /// Bewusst keine eigene Payload, `CardPayload` ist die Dateikarte. shortcut: Wer und Fällig sind Freitext, kein Datum;
    /// aufrüsten, wenn nach Fälligkeit sortiert oder erinnert werden soll.
    var task: Bool?

    var name: String { task == true ? "Aufgabenkarte" : "Notiz" }

    func summary(in board: Board) -> String? {
        guard task == true else { return text.isEmpty ? name : "Notiz „\(text)“" }
        let lines = text.split(separator: "\n").map(String.init)
        guard let title = lines.first else { return name }
        return "\(name) „\(title)“" + (lines.count > 1 ? ": " + lines.dropFirst().joined(separator: "; ") : "")
    }

    @MainActor func doubleTapped(_ item: BoardItem, session: BoardSession) { session.beginEditing(item.id) }
}

/// Notizfarben nach Miro und drei Größen, mit deutschen Namen für VoiceOver und die Bibliothek.
enum StickyPalette {
    static let colors: [(color: BoardColor, name: String)] = [
        (StickyItemView.classicYellow, "Gelb"),
        (BoardColor(red: 1, green: 0.75, blue: 0.47), "Orange"),
        (BoardColor(red: 1, green: 0.8, blue: 0.87), "Rosa"),
        (BoardColor(red: 0.86, green: 0.77, blue: 0.96), "Violett"),
        (BoardColor(red: 0.7, green: 0.85, blue: 1), "Hellblau"),
        (BoardColor(red: 0.62, green: 0.89, blue: 0.86), "Türkis"),
        (BoardColor(red: 0.84, green: 0.96, blue: 0.6), "Hellgrün"),
        (BoardColor(red: 0.65, green: 0.86, blue: 0.53), "Grün"),
        (BoardColor(red: 0.9, green: 0.9, blue: 0.91), "Grau"),
    ]
    static let sizes: [(side: CGFloat, name: String)] = [(120, "Klein"), (180, "Mittel"), (260, "Groß")]
}

/// Schärfe bei hohem Zoom: Das Papier skaliert nur per Transform, und im Spike rasterte weder `scaleEffect` noch `displayScale` Text neu.
/// Scharf wird er nur, wenn er in der Rasterstufe gesetzt und wieder verkleinert wird. Der Inhalt bekommt den Faktor für Schriftgröße und Abstände.
struct BoardCrisp<Content: View>: View {
    @Environment(\.boardRaster) private var raster
    let size: CGSize
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        let factor = max(raster, 1)
        content(factor)
            .frame(width: size.width * factor, height: size.height * factor)
            .scaleEffect(1 / factor)
            .frame(width: size.width, height: size.height)
    }
}

/// Text auf der Tafel. Feste Größe statt Dynamic Type: Er gehört zum Objekt wie seine Maße und soll im Bild ans Modell gleich stehen.
struct BoardText: View {
    let text: String
    let size: CGSize
    var style = BoardTextStyle()
    /// Ohne Füllung darunter, siehe `BoardColor.onPaper`.
    var onPaper = false
    @Environment(\.boardDark) private var dark

    init(_ text: String, size: CGSize, style: BoardTextStyle = BoardTextStyle(), onPaper: Bool = false) {
        self.text = text
        self.size = size
        self.style = style
        self.onPaper = onPaper
    }

    private var shown: String { Self.withList(text, list: style.list) }

    /// Eine einfache Aufzählung: je Zeile ein Punkt. Kein Rich-Text.
    nonisolated static func withList(_ text: String, list: Bool) -> String {
        guard list else { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { "•\u{00A0}\($0)" }.joined(separator: "\n")
    }

    var body: some View {
        BoardCrisp(size: size) { factor in
            Text(shown)
                .font(style.family.font(style.size * factor, bold: style.bold))
                .foregroundStyle(style.color.onPaper(dark: onPaper && dark))
                .multilineTextAlignment(style.align.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: style.align.frame.horizontal, vertical: style.top == true ? .top : .center))
                .padding(8 * factor)
        }
    }
}

extension BoardItem {
    /// Die Höhe, die `text` in dieser Breite braucht, mindestens `atLeast` und höchstens 2000 wie jede Größe aus dem Werkzeug.
    static func textHeight(_ text: String, width: CGFloat, style: BoardTextStyle, atLeast: CGFloat) -> CGFloat {
        text.isEmpty ? atLeast : min(max(atLeast, TableGeometry.measuredHeight(text, width: width, style: style)), max(atLeast, 2000))
    }

    /// Die Größe folgt dem Text: Form, Notiz und Textfeld wachsen nach unten, bis nichts mehr abgeschnitten ist. Nie kleiner, sonst
    /// spränge eine von Hand gesetzte Größe. Mitglieder einer Gruppe bleiben, wie sie sind: In Bausteinen und Bäumen verschöbe Wachsen
    /// die Anordnung. Ja, wenn sich etwas geändert hat.
    /// shortcut: gemessen wird am ganzen Rahmen, in Oval und Raute hat der Text weniger Platz und ragt weiter über den Umriss;
    /// die Innenbreite je Umriss erst, wenn das stört.
    @discardableResult mutating func growToText() -> Bool {
        guard groupID == nil else { return false }
        let text: String, style: BoardTextStyle
        switch content {
        case .shape(let payload): (text, style) = (payload.text ?? "", payload.textStyle ?? BoardTextStyle())
        case .sticky(let payload) where payload.task != true: (text, style) = (payload.text, payload.style ?? BoardTextStyle())
        case .text(let payload): (text, style) = (payload.text, payload.style ?? BoardTextStyle())
        default: return false
        }
        let grown = Self.textHeight(text, width: size.width, style: style, atLeast: size.height)
        guard grown > size.height else { return false }
        // Die Oberkante bleibt stehen, auch gedreht.
        let shift = BoardGeometry.turned(CGPoint(x: 0, y: (grown - size.height) / 2), by: rotation)
        center = CGPoint(x: center.x + shift.x, y: center.y + shift.y)
        size.height = grown
        return true
    }
}

struct TextItemView: View {
    let payload: TextPayload
    let size: CGSize

    var body: some View { BoardText(payload.text, size: size, style: payload.style ?? BoardTextStyle(), onPaper: true) }
}

struct StickyItemView: View {
    let payload: StickyPayload
    let size: CGSize
    nonisolated static let classicYellow = BoardColor(red: 1, green: 0.92, blue: 0.55)

    var body: some View {
        if payload.task == true {
            card
        } else {
            Rectangle().fill((payload.color ?? Self.classicYellow).color)
                .overlay { BoardText(payload.text, size: size, style: payload.style ?? BoardTextStyle()) }
        }
    }

    /// Weiße Karte mit Farbstreifen oben wie in Miro, die erste Zeile fett. Der Titel trägt den Inhalt, die Farbe nur die Zuordnung.
    private var card: some View {
        let style = payload.style ?? BoardTextStyle(size: 15, align: .leading)
        let lines = payload.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let shape = RoundedRectangle(cornerRadius: 10)
        return shape.fill(Color.white)
            .overlay(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 10, topTrailingRadius: 10).fill((payload.color ?? Self.classicYellow).color).frame(height: 8)
            }
            .overlay { shape.stroke(Color(.sRGB, white: 0.78), lineWidth: 1) }
            .overlay {
                BoardCrisp(size: size) { factor in
                    VStack(alignment: style.align.frame.horizontal, spacing: 4 * factor) {
                        Text(lines.first ?? "").font(style.family.font(style.size * factor, bold: true))
                        if lines.count > 1 { Text(lines[1]).font(style.family.font(max(style.size - 2, 8) * factor, bold: style.bold)) }
                    }
                    .foregroundStyle(style.color.color)
                    .multilineTextAlignment(style.align.text)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: style.align.frame.horizontal, vertical: .top))
                    .padding(.horizontal, 10 * factor)
                    .padding(.top, 16 * factor)
                    .padding(.bottom, 8 * factor)
                }
            }
    }
}

/// Bearbeiten nach Doppeltipp, in der Ebene über dem inerten Papier. `BoardItemEditor` setzt sie auf das Objekt.
/// Die Fallunterscheidung reicht nur Text und einen Rückkanal, also tippt man in Standardgröße; der fertige Text steht dann im gewählten Stil.
struct TextItemEditor: View {
    let text: String
    let onChange: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $draft)
            .font(.system(size: 17))
            .foregroundStyle(BoardColor.ink.color)
            .scrollContentBackground(.hidden)
            .multilineTextAlignment(.center)
            .background(Color.white.opacity(0.9))
            .focused($focused)
            .accessibilityLabel("Text bearbeiten")
            .onAppear {
                draft = text
                focused = true
            }
            .onChange(of: draft) { _, new in if new != text { onChange(new) } }
    }
}

struct TextInspector: View {
    let item: BoardItem
    let session: BoardSession

    var body: some View {
        Button("Text bearbeiten", systemImage: "character.cursor.ibeam") {
            session.dismissSheet()
            session.beginEditing(item.id)
        }
        if case .sticky(let payload) = item.content {
            BoardColorRow(title: payload.task == true ? "Kartenfarbe" : "Papierfarbe", color: stickyColor, swatches: StickyPalette.colors)
        }
        TextStyleControls(style: textStyle)
    }

    /// Der Schriftstil in der Payload, jede Änderung ein Schritt Rückgängig.
    private var textStyle: Binding<BoardTextStyle> {
        Binding(
            get: {
                switch item.content {
                case .text(let p): p.style ?? BoardTextStyle()
                case .sticky(let p): p.style ?? BoardTextStyle()
                default: BoardTextStyle()
                }
            },
            set: { new in
                session.edit(item.id) {
                    switch $0.content {
                    case .text(var p): p.style = new; $0.content = .text(p)
                    case .sticky(var p): p.style = new; $0.content = .sticky(p)
                    default: break
                    }
                }
            }
        )
    }

    private var stickyColor: Binding<BoardColor> {
        Binding(
            get: { if case .sticky(let p) = item.content { p.color ?? StickyItemView.classicYellow } else { StickyItemView.classicYellow } },
            set: { new in session.edit(item.id) { if case .sticky(var p) = $0.content { p.color = new; $0.content = .sticky(p) } } }
        )
    }
}

/// Schrift, Größe, Fett, Ausrichtung, Liste und Farbe. Geteilt von `TextInspector` und dem Beschriftungsteil von `ShapeInspector`.
struct TextStyleControls: View {
    @Binding var style: BoardTextStyle

    var body: some View {
        Picker("Schrift", selection: $style.family) {
            ForEach(BoardTextStyle.Family.allCases) { Text($0.label).tag($0) }
        }
        Stepper("Größe \(Int(style.size)) pt", value: $style.size, in: 8...96, step: 1)
        Toggle("Fett", isOn: $style.bold)
        Picker("Ausrichtung", selection: $style.align) {
            ForEach(BoardTextStyle.Align.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Ausrichtung")
        Toggle("Aufzählung", isOn: $style.list)
        BoardColorRow(title: "Textfarbe", color: $style.color)
    }
}

extension BoardSession {
    /// Text und Notiz aus „Hinzufügen“, im gesicherten Standardstil und gleich zum Tippen offen.
    func addText() {
        let style = BoardStyleTool.defaultStyle(for: "text", in: self)
        beginEditing(add(.text(TextPayload(text: "Text", style: style?.text)), size: CGSize(width: 200, height: 60), style: BoardStyle(fill: nil, stroke: nil)))
    }

    func addSticky() {
        let style = BoardStyleTool.defaultStyle(for: "sticky", in: self)
        beginEditing(add(.sticky(StickyPayload(text: "Notiz", style: style?.text, color: style?.fill)), size: CGSize(width: 180, height: 180), style: BoardStyle(fill: nil, stroke: nil)))
    }
}
