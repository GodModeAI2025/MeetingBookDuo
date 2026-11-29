import PencilKit
import SwiftUI

extension EnvironmentValues {
    /// Die Stufe, in der Tinte und Text gerastert werden, siehe `BoardGeometry.raster`.
    @Entry var boardRaster: CGFloat = 1
    @Entry var boardFiles: BoardFiles? = nil
    /// Das Objekt steht direkt auf der dunklen Fläche, siehe `BoardColor.onPaper`.
    @Entry var boardDark = false
    /// Der Mindmap-Knoten, in den gerade geschrieben wird. Nur das Papier lässt ihn aus, Bilder für Export und Modell zeigen alles.
    @Entry var mindMapEditing: MindMapEditing? = nil
}

/// Das Objekt auf dem Papier und im Bild, die einzige Fallunterscheidung der Darstellung. Nur reines SwiftUI, damit `ImageRenderer` alles zeichnet.
struct BoardItemView: View, Equatable {
    let item: BoardItem

    var body: some View {
        shadowed
            .opacity(item.opacity)
            .rotationEffect(.radians(item.rotation))
    }

    @ViewBuilder private var shadowed: some View {
        let sized = content.frame(width: item.size.width, height: item.size.height)
        if let shadow = item.shadow {
            sized.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, x: shadow.x, y: shadow.y)
        } else {
            sized
        }
    }

    @ViewBuilder private var content: some View {
        switch item.content {
        case .shape(let payload): ShapeItemView(payload: payload, style: item.style, size: item.size)
        case .symbol(let payload): SymbolItemView(payload: payload, style: item.style)
        case .text(let payload): TextItemView(payload: payload, size: item.size)
        case .sticky(let payload): StickyItemView(payload: payload, size: item.size)
        case .line(let payload): LineItemView(payload: payload, style: item.style)
        case .table(let payload): TableItemView(payload: payload, size: item.size)
        case .image(let payload): ImageItemView(payload: payload, style: item.style)
        case .drawing(let payload): DrawingItemView(payload: payload, size: item.size)
        case .card(let payload): CardItemView(payload: payload, size: item.size)
        case .mindMap(let payload): MindMapItemView(payload: payload, size: item.size, item: item.id)
        case .frame(let payload): FrameItemView(payload: payload, style: item.style, size: item.size)
        }
    }
}

/// Die Objekte unter der Tinte: inert, in Flächenkoordinaten, der Controller skaliert das Ganze per Transform in den Zoom.
struct BoardPaper: View {
    let session: BoardSession

    var body: some View {
        let onDark = session.board.settings.darkSurface ? session.visibleItems.onPaper : []
        ZStack(alignment: .topLeading) {
            GridLayer(settings: session.board.settings)
            ForEach(session.visibleItems) { item in
                let place = BoardGeometry.surface(item.center)
                BoardItemView(item: item).equatable().environment(\.boardDark, onDark.contains(item.id)).opacity(session.dims(item) ? 0.15 : 1).position(place)
            }
        }
        .frame(width: BoardGeometry.side, height: BoardGeometry.side, alignment: .topLeading)
        .environment(\.boardRaster, session.raster)
        .environment(\.boardFiles, session.files)
        .environment(\.mindMapEditing, MindMapFocus.shared.editing)
    }
}

/// Die Fläche: ein Canvas mit dem Papier als Unteransicht unter der Tinte, wie die Korrekturfahne, aber mit echtem Zoom. Der Spike belegte es von 10 bis 400 %.
final class BoardController: UIViewController, PKCanvasViewDelegate {
    let canvas = PKCanvasView()
    let session: BoardSession
    private let paper: UIViewController
    /// Alles, was das SDK an Werkzeugen liefert. Die Palette von `PKToolPicker()` zeigt nur einen Teil davon.
    let picker = PKToolPicker(toolItems: [
        PKToolPickerInkingItem(type: .pen), PKToolPickerInkingItem(type: .pencil), PKToolPickerInkingItem(type: .marker), PKToolPickerInkingItem(type: .monoline),
        PKToolPickerInkingItem(type: .fountainPen), PKToolPickerInkingItem(type: .reed), PKToolPickerInkingItem(type: .watercolor), PKToolPickerInkingItem(type: .crayon),
        PKToolPickerEraserItem(type: .vector), PKToolPickerLassoItem(), PKToolPickerRulerItem(),
    ])
    private var interaction: BoardInteraction?
    private var placed = false
    /// Was der Canvas zuletzt von der Tafel bekam. Ein Delegate-Aufruf mit genau dem ist kein neuer Strich.
    private var shownInk = PKDrawing()
    #if DEBUG
    /// Nur in `-demo tafel-500` an.
    private let probe = BoardFrameProbe()
    #endif

    init(session: BoardSession) {
        self.session = session
        let host = UIHostingController(rootView: BoardPaper(session: session))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        host.view.layer.anchorPoint = .zero
        host.view.accessibilityElementsHidden = true
        // Die Tafel ist hell, auch im Dunkelmodus, wie das Bild ans Modell.
        host.overrideUserInterfaceStyle = .light
        paper = host
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        session.controller = self
        // Paket R: Die Fläche ist hell, bei dunkler Fläche dunkel. Das Papier deckt `GridLayer`, diese Farbe nur den
        // Rand beim Überscrollen. shortcut: beim Öffnen gesetzt; ein Umschalten zur Laufzeit erreicht den Rand erst
        // beim nächsten Öffnen, die sichtbare Fläche färbt `GridLayer` sofort.
        view.backgroundColor = session.board.settings.darkSurface ? BoardSurfaceStyle.paperUI : session.paper
        // Klar, nicht weiß: Mit einer Farbe deckt der Canvas das Papier unter der Tinte zu.
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.showsVerticalScrollIndicator = false
        canvas.showsHorizontalScrollIndicator = false
        // iOS 26 reads ink up to version 4; newer inks drawn here would show nothing there and come back empty.
        canvas.maximumSupportedContentVersion = .version4
        canvas.minimumZoomScale = BoardGeometry.zoomRange.lowerBound
        canvas.maximumZoomScale = BoardGeometry.zoomRange.upperBound
        canvas.isAccessibilityElement = true
        canvas.accessibilityLabel = "Tafel"
        canvas.accessibilityTraits = .allowsDirectInteraction
        canvas.accessibilityValueBlock = { [weak self] in self?.spokenState() }
        canvas.accessibilityCustomActionsBlock = { [weak self] in self.map { BoardContextMenu.accessibilityActions(for: $0.session) } ?? [] }
        view.addSubview(canvas)
        addChild(paper)
        canvas.insertSubview(paper.view, at: 0)
        paper.didMove(toParent: self)
        paper.view.bounds = CGRect(x: 0, y: 0, width: BoardGeometry.side, height: BoardGeometry.side)
        interaction = BoardInteraction(canvas: canvas, paper: paper.view, session: session)
        picker.maximumSupportedContentVersion = .version4
        picker.showsDrawingPolicyControls = false
        picker.colorUserInterfaceStyle = .light
        // Die Fläche baut sich beim Drehen neu, das gewählte Werkzeug soll bleiben.
        picker.stateAutosaveName = "mb.board.Tafel"
        picker.addObserver(canvas)
        canvas.delegate = self
        applyInput()
        showInk()
        for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardChanged), name: name, object: nil)
        }
        #if DEBUG
        if DemoState.fromArguments()?.screen == "tafel-500" { probe.start() }
        #endif
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if session.mode == .drawing { canvas.becomeFirstResponder() }
        if let id = session.focusItem {
            session.focusItem = nil
            if let item = session.board.item(id) { session.jump(to: item) }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !view.bounds.isEmpty else { return }
        // Vor dem neuen Rahmen merken: Falten und Drehen lassen dieselbe Stelle in der Mitte.
        let center = session.center
        let changed = canvas.frame != view.bounds
        if changed { canvas.frame = view.bounds }
        if !placed {
            placed = true
            canvas.contentSize = CGSize(width: BoardGeometry.side, height: BoardGeometry.side)
            if center == nil {
                let fit = BoardGeometry.contentArea(session.board.items.map(\.box), margin: BoardOutput.margin).map { BoardGeometry.fit($0, in: view.bounds.size.leaving(rightEdge: barMargin)) }
                place(zoom: fit?.zoom ?? 1, center: fit?.center.shifted(rightEdge: barMargin, zoom: fit?.zoom ?? 1) ?? .zero)
            } else {
                place(zoom: session.zoom, center: center ?? .zero)
            }
            session.zoomEnded()
        } else if changed {
            place(zoom: canvas.zoomScale, center: center ?? .zero)
        }
    }

    private func place(zoom: CGFloat, center: CGPoint) {
        canvas.zoomScale = zoom
        canvas.contentOffset = BoardGeometry.offset(center: center, zoom: zoom, size: canvas.bounds.size)
        follow()
    }

    /// Das Papier folgt dem Zoom, die Griffe der Ansicht. Nach einer Stufe rastert es am Ende der Geste neu.
    private func follow() {
        let zoom = canvas.zoomScale
        paper.view.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        paper.view.center = .zero
        session.viewportChanged(zoom: zoom, offset: canvas.contentOffset, size: canvas.bounds.size)
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { follow() }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { follow() }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { session.zoomEnded() }

    /// Rechts liegt auf dem schmalen Außendisplay die schwebende Leiste (im Simulator bei x 399 bis 437 von 466 pt): Was dort läge, sähe man nicht.
    var barMargin: CGFloat { canvas.bounds.width < 500 ? 72 : 0 }

    func showAll() {
        guard let area = BoardGeometry.contentArea(session.board.items.map(\.box), margin: BoardOutput.margin) else { return setZoom(1) }
        let fit = BoardGeometry.fit(area, in: canvas.bounds.size.leaving(rightEdge: barMargin))
        place(zoom: fit.zoom, center: fit.center.shifted(rightEdge: barMargin, zoom: fit.zoom))
        session.zoomEnded()
    }

    func setZoom(_ zoom: CGFloat) {
        place(zoom: zoom, center: session.center ?? .zero)
        session.zoomEnded()
    }

    /// Wo die Tastatur samt Leiste darüber liegt, für das Nachrücken beim Schreiben. Die Meldung kommt in Bildschirmpunkten.
    @objc private func keyboardChanged(_ note: Notification) {
        let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        let frame = end.flatMap { end in view.window?.windowScene.map { view.convert(end, from: $0.screen.coordinateSpace) } }
        session.keyboard = note.name == UIResponder.keyboardWillHideNotification ? nil : frame.flatMap { $0.intersects(view.bounds) ? $0 : nil }
    }

    /// Die Ansicht um so viele Fensterpunkte weiterrücken, im Zoom und auf der Fläche bleibend. Ein laufendes Rücken nimmt das neue Ziel.
    func pan(by delta: CGSize, animated: Bool) {
        let limit = CGPoint(x: max(canvas.contentSize.width - canvas.bounds.width, 0), y: max(canvas.contentSize.height - canvas.bounds.height, 0))
        let target = CGPoint(x: min(max(canvas.contentOffset.x + delta.width, 0), limit.x), y: min(max(canvas.contentOffset.y + delta.height, 0), limit.y))
        canvas.setContentOffset(target, animated: animated)
    }

    // MARK: Zeichnen

    /// Außerhalb des Zeichnens wählen und verschieben Pencil und Finger gleich. Im Zeichnen schreibt der Pencil und der Finger schwenkt, mit „Finger“ schreibt auch er.
    func applyInput() {
        guard let interaction else { return }
        let drawing = session.mode == .drawing
        interaction.isEnabled = !drawing
        canvas.isDrawingEnabled = drawing
        // PencilKit dreht dunkle Tinte im dunklen Stil selbst hell, wie `InkImages` es für die fertigen Striche tut.
        canvas.overrideUserInterfaceStyle = session.board.settings.darkSurface ? .dark : .light
        canvas.drawingPolicy = session.fingerDraws ? .anyInput : .pencilOnly
        canvas.panGestureRecognizer.minimumNumberOfTouches = drawing && session.fingerDraws ? 2 : 1
        picker.setVisible(drawing, forFirstResponder: canvas)
        if drawing { canvas.becomeFirstResponder() } else { canvas.resignFirstResponder() }
    }

    /// Die Tafel hat sich unter dem Canvas geändert: Rückgängig, ein neues Objekt, oder das Zeichnen beginnt oder endet.
    func showInk() {
        shownInk = session.ink
        canvas.drawing = shownInk
    }

    /// Vor dem Ende des Zeichnens, falls der letzte Strich noch nicht gemeldet ist.
    func takeInk() {
        if canvas.drawing != shownInk {
            shownInk = canvas.drawing
            session.inkChanged(shownInk)
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard session.mode == .drawing, canvas.drawing != shownInk else { return }
        shownInk = canvas.drawing
        session.inkChanged(shownInk)
    }

    /// `spokenState` plus das, was die UI-Tests zum Nachrechnen brauchen.
    private func spokenState() -> String {
        #if DEBUG
        if DemoState.fromArguments() != nil {
            // Ein Fingerabdruck, der über einen Neustart hinweg gleich bleibt: FNV-1a über den Stand.
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let print = (try? encoder.encode(session.board))?.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } ?? 0
            let open = session.openArea ?? .zero, fold = session.fold ?? .zero, keys = session.keyboard ?? .zero
            return session.spokenState + String(format: " | zoom=%.4f offset=%.1f,%.1f paper=%d stand=%016llx frei=%.1f,%.1f,%.1f,%.1f tastatur=%.1f,%.1f falz=%.1f,%.1f,%.1f,%.1f ", canvas.zoomScale, canvas.contentOffset.x, canvas.contentOffset.y, session.visibleItems.count, print,
                                                open.minX, open.minY, open.width, open.height, keys.minY, keys.height, fold.minX, fold.minY, fold.width, fold.height) + probe.summary
        }
        #endif
        return session.spokenState
    }
}

#if DEBUG
/// Die Bildfolge für Tor K6: XCTest liefert im Simulator keine Hitch-Zahlen. Spät heißt über 25 ms, sehr spät über 50 ms, gezählt seit dem Start.
private final class BoardFrameProbe: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var frames = 0, late = 0, veryLate = 0

    var summary: String { "bilder=\(frames) spaet=\(late) sehrspaet=\(veryLate)" }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        if last > 0 {
            let gap = link.timestamp - last
            frames += 1
            if gap > 0.025 { late += 1 }
            if gap > 0.05 { veryLate += 1 }
        }
        last = link.timestamp
    }
}
#endif

struct BoardSurface: UIViewControllerRepresentable {
    let session: BoardSession

    func makeUIViewController(context: Context) -> BoardController { BoardController(session: session) }
    func updateUIViewController(_ controller: BoardController, context: Context) {}
}
