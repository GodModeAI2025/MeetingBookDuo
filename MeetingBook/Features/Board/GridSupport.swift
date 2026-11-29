import SwiftUI
import UIKit

// Paket R: Raster, Hilfslinien, Ausrichten, dunkle Fläche nach Apple Freeform. Die Schalter stehen in `BoardSettings`
// (Raster, Am Raster ausrichten, Hilfslinien, dunkle Fläche); welche der drei Hilfslinien-Arten an sind, liegt in
// `UserDefaults` wie der Diagramm-Schalter von Paket D, weil `BoardSettings` dem Kern gehört und drei eigene Felder
// bräuchte, die `Board.swift` nicht hat.

/// Der Rasterschritt in Tafelpunkten. Die Rasterpunkte liegen auf der Mitte der Kacheln, also bei Vielfachen von
/// `step` plus `step/2`; `nearestGrid` rastet genau dorthin, so decken sich die gezeichneten Punkte und das Einrasten.
private let step: CGFloat = 20
/// So nah an einem anderen Objekt zieht die Magnetik die Auswahl auf dessen Kante oder Mitte. In Tafelpunkten,
/// also nicht zoomabhängig: Die Nahtstelle `BoardSnap.move` bekommt kein `session`. shortcut: fester Abstand,
/// bei starkem Zoom großzügig; bei Bedarf über `session.zoom` skalieren.
private let magnet: CGFloat = 8
/// So nah gilt eine Ausrichtung als Treffer für die gezeigte Linie. Nach Raster und Magnetik ist sie fast exakt.
private let guideTolerance: CGFloat = 1

enum BoardSurfaceStyle {
    static let darkWhite: CGFloat = 0.13
    static var paper: Color { Color(white: darkWhite) }
    static var paperUI: UIColor { UIColor(white: darkWhite, alpha: 1) }
}

private extension BoardItem {
    /// Eine Linie hängt über `LinePayload.follow` an ihren Objekten; nimmt man sie als Ziel fürs Ausrichten, klebt ein
    /// Objekt beim Ziehen an seinem eigenen Verbinder (deren Kante liegt genau auf ihm). Darum zählen Linien nicht.
    var isAlignmentTarget: Bool { if case .line = content { false } else { true } }
}

// MARK: Raster und Fläche

/// Unter den Objekten, nie im Bild ans Modell (`BoardPicture` baut sein eigenes ZStack ohne diese Ebene). Trägt
/// die dunkle Fläche und das Punktraster, beide reagieren von selbst auf `BoardSettings`.
struct GridLayer: View {
    let settings: BoardSettings
    @Environment(\.displayScale) private var displayScale
    @Environment(\.boardRaster) private var raster

    var body: some View {
        if settings.darkSurface || settings.showsGrid {
            ZStack {
                if settings.darkSurface { BoardSurfaceStyle.paper }
                if settings.showsGrid {
                    // Als getöntes Kachelmuster einer UIView: Core Animation legt es über die riesige Fläche, ohne sie
                    // zu rastern. Ein `ImagePaint` über 20.000 pt zeichnet nichts, eine Füllfarbe schon.
                    GridPatternView(scale: displayScale * raster, dark: settings.darkSurface)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Eine UIView, deren Hintergrund das Punktmuster kachelt. Das Muster sitzt in Flächenkoordinaten und folgt dem
/// Zoom über die Transform der Fläche; es hängt nicht am Ausschnitt, damit das Papier statisch bleibt.
private struct GridPatternView: UIViewRepresentable {
    let scale: CGFloat
    let dark: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        view.backgroundColor = UIColor(patternImage: GridDots.tile(scale: scale, dark: dark))
    }
}

/// Ein Kachelbild mit einem Punkt in der Mitte, als Muster über die ganze Fläche gelegt. Günstiger als Tausende
/// einzelne Punkte; der Zoom skaliert die Kachel, darum wird sie in der Rasterstufe neu erzeugt und je Stufe behalten.
@MainActor
enum GridDots {
    private static var cache: [String: UIImage] = [:]

    static func tile(scale: CGFloat, dark: Bool) -> UIImage {
        let scale = max(1, min(scale, 8))
        let key = "\(Int(scale * 100))-\(dark)"
        if let image = cache[key] { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: CGSize(width: step, height: step), format: format).image { context in
            let color = dark ? UIColor(white: 0.55, alpha: 1) : UIColor(white: 0, alpha: 0.22)
            color.setFill()
            let radius: CGFloat = 1.1
            context.cgContext.fillEllipse(in: CGRect(x: step / 2 - radius, y: step / 2 - radius, width: radius * 2, height: radius * 2))
        }
        cache[key] = image
        return image
    }
}

// MARK: Menü „Ansicht“

/// Die Schalter im Menü „Ansicht“. Die vier aus `BoardSettings` gehen über `session.change`, der einzige Weg, der mit
/// bloßem `session` auf die Platte schreibt; das macht sie leider rückgängig-fähig. Die drei Hilfslinien-Arten liegen
/// in `UserDefaults` (Standard an).
struct GridMenuEntries: View {
    let session: BoardSession
    @AppStorage(GuideKinds.centerKey) private var showsCenter = true
    @AppStorage(GuideKinds.edgeKey) private var showsEdge = true
    @AppStorage(GuideKinds.distanceKey) private var showsDistance = true

    /// Ein Abschnitt, die drei Arten im Untermenü: Ausgeklappt reichte „Ansicht“ auf dem Außendisplay nicht ohne Scrollen.
    var body: some View {
        Section {
            Toggle(isOn: setting(\.showsGrid)) { Label("Raster", systemImage: "circle.grid.2x2") }
            Toggle(isOn: setting(\.snapsToGrid)) { Label("Am Raster ausrichten", systemImage: "square.grid.3x3") }
            Toggle(isOn: setting(\.showsGuides)) { Label("Hilfslinien", systemImage: "ruler") }
            Menu("Hilfslinienarten", systemImage: "slider.horizontal.3") {
                Toggle("Mitte", isOn: $showsCenter)
                Toggle("Kante", isOn: $showsEdge)
                Toggle("Abstand", isOn: $showsDistance)
                // Drei Schalter hintereinander: das Untermenü bleibt offen, „Fertig“ schließt.
                Section { Button("Fertig", systemImage: "checkmark") { }.menuActionDismissBehavior(.enabled) }
            }
            .menuActionDismissBehavior(.disabled)
            .disabled(!session.board.settings.showsGuides)
            Toggle(isOn: setting(\.darkSurface)) { Label("Dunkle Fläche", systemImage: "moon") }
        }
    }

    private func setting(_ keyPath: WritableKeyPath<BoardSettings, Bool>) -> Binding<Bool> {
        Binding(get: { session.board.settings[keyPath: keyPath] },
                set: { value in session.change { $0.settings[keyPath: keyPath] = value } })
    }
}

/// Welche Hilfslinien-Arten an sind. `UserDefaults.bool` liefert für einen fehlenden Schlüssel `false`, darum fehlend = an.
enum GuideKinds {
    static let centerKey = "mb.board.tafelHilfslinieMitte"
    static let edgeKey = "mb.board.tafelHilfslinieKante"
    static let distanceKey = "mb.board.tafelHilfslinieAbstand"

    static func enabled(_ defaults: UserDefaults = .standard) -> Set<BoardGuide.Kind> {
        var kinds: Set<BoardGuide.Kind> = []
        if on(defaults, centerKey) { kinds.insert(.center) }
        if on(defaults, edgeKey) { kinds.insert(.edge) }
        if on(defaults, distanceKey) { kinds.insert(.distance) }
        return kinds
    }

    private static func on(_ defaults: UserDefaults, _ key: String) -> Bool {
        defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }
}

// MARK: Hilfslinien über der Tinte

/// Eine Hilfslinie als Strecke in Tafelkoordinaten. Mitte und Kante sind eine Linie, Abstand sind zwei Strecken
/// gleicher Länge zwischen der Auswahl und ihren nächsten Nachbarn.
struct BoardGuide: Equatable {
    enum Kind: Hashable { case center, edge, distance }
    let kind: Kind
    let from: CGPoint
    let to: CGPoint
}

/// Die reine Rechnung: welche Linien bei welcher Ausrichtung. `selection` und `targets` sind achsparallele Rahmen
/// (AABB) in Tafelkoordinaten, gedrehte Objekte zählen über ihren Rahmen.
enum BoardGuides {
    static func guides(selection: CGRect, targets: [CGRect], kinds: Set<BoardGuide.Kind>) -> [BoardGuide] {
        var guides: [BoardGuide] = []
        // Senkrechte Linien (fester x) und waagerechte (fester y): gleiche Logik, einmal gespiegelt.
        guides += lines(selection: selection, targets: targets, kinds: kinds, vertical: true)
        guides += lines(selection: selection, targets: targets, kinds: kinds, vertical: false)
        if kinds.contains(.distance) {
            guides += distance(selection: selection, targets: targets, vertical: false)
            guides += distance(selection: selection, targets: targets, vertical: true)
        }
        return guides
    }

    /// Mitte- und Kantenlinien auf einer Achse, höchstens eine je Bezugslinie der Auswahl. `vertical` heißt: feste x,
    /// die Linie läuft senkrecht. Eingeordnet nach der Auswahl: Deren Mittellinie ist „Mitte“, ihre Kante „Kante“.
    private static func lines(selection: CGRect, targets: [CGRect], kinds: Set<BoardGuide.Kind>, vertical: Bool) -> [BoardGuide] {
        var result: [BoardGuide] = []
        for selectionLine in references(selection, vertical: vertical) {
            let kind: BoardGuide.Kind = selectionLine.center ? .center : .edge
            guard kinds.contains(kind) else { continue }
            let matched = targets.filter { target in
                references(target, vertical: vertical).contains { abs(selectionLine.value - $0.value) <= guideTolerance }
            }
            guard !matched.isEmpty else { continue }
            let lows = [vertical ? selection.minY : selection.minX] + matched.map { vertical ? $0.minY : $0.minX }
            let highs = [vertical ? selection.maxY : selection.maxX] + matched.map { vertical ? $0.maxY : $0.maxX }
            let line = selectionLine.value
            result.append(BoardGuide(kind: kind,
                                     from: vertical ? CGPoint(x: line, y: lows.min()!) : CGPoint(x: lows.min()!, y: line),
                                     to: vertical ? CGPoint(x: line, y: highs.max()!) : CGPoint(x: highs.max()!, y: line)))
        }
        return result
    }

    /// Gleiche Lücke links und rechts (oder oben und unten): die Auswahl sitzt mittig zwischen ihren nächsten Nachbarn.
    private static func distance(selection: CGRect, targets: [CGRect], vertical: Bool) -> [BoardGuide] {
        let overlapping = targets.filter { vertical ? overlaps($0.minX, $0.maxX, selection.minX, selection.maxX) : overlaps($0.minY, $0.maxY, selection.minY, selection.maxY) }
        let (selLow, selHigh) = vertical ? (selection.minY, selection.maxY) : (selection.minX, selection.maxX)
        let before = overlapping.filter { (vertical ? $0.maxY : $0.maxX) <= selLow + guideTolerance }
        let after = overlapping.filter { (vertical ? $0.minY : $0.minX) >= selHigh - guideTolerance }
        guard let low = before.max(by: { (vertical ? $0.maxY : $0.maxX) < (vertical ? $1.maxY : $1.maxX) }),
              let high = after.min(by: { (vertical ? $0.minY : $0.minX) < (vertical ? $1.minY : $1.minX) }) else { return [] }
        let gapLow = selLow - (vertical ? low.maxY : low.maxX)
        let gapHigh = (vertical ? high.minY : high.minX) - selHigh
        guard gapLow > guideTolerance, abs(gapLow - gapHigh) <= guideTolerance else { return [] }
        let mid = vertical ? selection.midX : selection.midY
        let a = vertical ? point(mid, low.maxY, vertical) : point(low.maxX, mid, vertical)
        let b = vertical ? point(mid, selection.minY, vertical) : point(selection.minX, mid, vertical)
        let c = vertical ? point(mid, selection.maxY, vertical) : point(selection.maxX, mid, vertical)
        let d = vertical ? point(mid, high.minY, vertical) : point(high.minX, mid, vertical)
        return [BoardGuide(kind: .distance, from: a, to: b), BoardGuide(kind: .distance, from: c, to: d)]
    }

    private static func point(_ x: CGFloat, _ y: CGFloat, _ vertical: Bool) -> CGPoint { CGPoint(x: x, y: y) }

    /// Die drei Bezugslinien eines Rahmens auf einer Achse: beide Kanten und die Mitte.
    static func references(_ rect: CGRect, vertical: Bool) -> [(value: CGFloat, center: Bool)] {
        vertical
            ? [(rect.minX, false), (rect.midX, true), (rect.maxX, false)]
            : [(rect.minY, false), (rect.midY, true), (rect.maxY, false)]
    }

    private static func overlaps(_ a0: CGFloat, _ a1: CGFloat, _ b0: CGFloat, _ b1: CGFloat) -> Bool { a0 < b1 && b0 < a1 }
}

/// Die Hilfslinien über der Tinte, in Fensterpunkten. Sie zeigen, wo die Auswahl sich an anderen Objekten ausrichtet.
/// shortcut: Der Kern meldet kein laufendes Ziehen, darum bleiben sie sichtbar, solange die Auswahl ausgerichtet ist,
/// nicht nur während der Geste; ein öffentliches Drag-Signal im Kern würde das auf Freeform-Verhalten bringen.
struct GuideLayer: View {
    let session: BoardSession
    private static let center = Color(.sRGB, red: 1, green: 0.2, blue: 0.5)
    private static let edge = Color(.sRGB, red: 0.25, green: 0.5, blue: 1)

    var body: some View {
        if session.mode != .drawing, session.editingID == nil, session.board.settings.showsGuides, !session.selection.isEmpty,
           let selection = BoardGeometry.bounds(session.selectedItems.map(\.box)) {
            let picked = Set(session.selection)
            let targets = session.board.items.filter { !picked.contains($0.id) && $0.isAlignmentTarget }.map { BoardGeometry.bounds($0.box) }
            let guides = BoardGuides.guides(selection: selection, targets: targets, kinds: GuideKinds.enabled())
            ForEach(Array(guides.enumerated()), id: \.offset) { _, guide in
                Path { path in
                    path.move(to: BoardGeometry.view(guide.from, zoom: session.zoom, offset: session.offset))
                    path.addLine(to: BoardGeometry.view(guide.to, zoom: session.zoom, offset: session.offset))
                }
                .stroke(guide.kind == .center ? Self.center : Self.edge, style: StrokeStyle(lineWidth: 1, dash: guide.kind == .distance ? [] : [4, 3]))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: Einrasten

enum BoardSnap {
    /// Beim Verschieben: Wie weit die Auswahl gezogen wird, nachdem Raster und Hilfslinien mitgeredet haben.
    static func move(_ delta: CGSize, boxes: [BoardGeometry.Box], in board: Board) -> CGSize {
        guard let selection = BoardGeometry.bounds(boxes) else { return delta }
        let grid = board.settings.snapsToGrid
        let kinds: Set<BoardGuide.Kind> = board.settings.showsGuides ? GuideKinds.enabled() : []
        guard grid || !kinds.isEmpty else { return delta }
        let targets = kinds.isEmpty ? [] : board.items.filter(\.isAlignmentTarget).map(\.box).filter { !boxes.contains($0) }.map { BoardGeometry.bounds($0) }
        return snappedDelta(delta, selection: selection, targets: targets, grid: grid, magnetKinds: kinds)
    }

    /// Beim Ziehen an einem Griff: Die bewegte Kante rastet aufs Raster, die gegenüberliegende bleibt stehen.
    static func resize(_ box: BoardGeometry.Box, handle: BoardGeometry.Handle, in board: Board) -> BoardGeometry.Box {
        guard board.settings.snapsToGrid else { return box }
        return snappedResize(box, handle: handle)
    }

    // MARK: Reine Rechnung (für die Tests)

    /// Der angepasste Zug. Pro Achse gewinnt, was am wenigsten verschiebt: das Raster (immer höchstens `step/2`) oder
    /// eine Objektkante/-mitte in Reichweite der Magnetik.
    static func snappedDelta(_ delta: CGSize, selection: CGRect, targets: [CGRect], grid: Bool, magnetKinds: Set<BoardGuide.Kind>) -> CGSize {
        let moved = selection.offsetBy(dx: delta.width, dy: delta.height)
        let dx = axisAdjust(min: moved.minX, mid: moved.midX, max: moved.maxX, grid: grid,
                            refs: magnetRefs(moved.minX, moved.midX, moved.maxX, magnetKinds),
                            targets: targets.flatMap { magnetRefs($0.minX, $0.midX, $0.maxX, magnetKinds) })
        let dy = axisAdjust(min: moved.minY, mid: moved.midY, max: moved.maxY, grid: grid,
                            refs: magnetRefs(moved.minY, moved.midY, moved.maxY, magnetKinds),
                            targets: targets.flatMap { magnetRefs($0.minY, $0.midY, $0.maxY, magnetKinds) })
        return CGSize(width: delta.width + dx, height: delta.height + dy)
    }

    static func snappedResize(_ box: BoardGeometry.Box, handle: BoardGeometry.Handle) -> BoardGeometry.Box {
        guard box.rotation == 0, handle != .rotate else { return box }
        var minX = box.center.x - box.size.width / 2, maxX = box.center.x + box.size.width / 2
        var minY = box.center.y - box.size.height / 2, maxY = box.center.y + box.size.height / 2
        if handle.unit.x > 0 { maxX = snapped(maxX, keep: minX, grows: true) }
        else if handle.unit.x < 0 { minX = snapped(minX, keep: maxX, grows: false) }
        if handle.unit.y > 0 { maxY = snapped(maxY, keep: minY, grows: true) }
        else if handle.unit.y < 0 { minY = snapped(minY, keep: maxY, grows: false) }
        return BoardGeometry.Box(center: CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2),
                                 size: CGSize(width: maxX - minX, height: maxY - minY), rotation: 0)
    }

    static func nearestGrid(_ value: CGFloat) -> CGFloat { ((value - step / 2) / step).rounded() * step + step / 2 }

    private static func axisAdjust(min: CGFloat, mid: CGFloat, max: CGFloat, grid: Bool, refs: [CGFloat], targets: [CGFloat]) -> CGFloat {
        var best: CGFloat?
        func consider(_ adjustment: CGFloat) { if best == nil || abs(adjustment) < abs(best!) { best = adjustment } }
        if grid { for reference in [min, mid, max] { consider(nearestGrid(reference) - reference) } }
        for reference in refs { for target in targets where abs(target - reference) <= magnet { consider(target - reference) } }
        return best ?? 0
    }

    private static func magnetRefs(_ min: CGFloat, _ mid: CGFloat, _ max: CGFloat, _ kinds: Set<BoardGuide.Kind>) -> [CGFloat] {
        var refs: [CGFloat] = []
        if kinds.contains(.center) { refs.append(mid) }
        if kinds.contains(.edge) { refs += [min, max] }
        return refs
    }

    /// Eine Kante aufs nächste Rasterpunkt, aber nur, wenn das Objekt dabei nicht unter die Mindestgröße fällt.
    private static func snapped(_ value: CGFloat, keep: CGFloat, grows: Bool) -> CGFloat {
        let snapped = nearestGrid(value)
        let side = grows ? snapped - keep : keep - snapped
        return side >= BoardGeometry.minimumSide ? snapped : value
    }
}
