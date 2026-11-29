import PencilKit
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Alle Gesten auf der Fläche. Griffe liegen darüber in der Griffebene und bekommen ihre Finger, bevor die Fläche etwas merkt.
/// Das Verschieben entscheidet per Treffer in `gestureRecognizerShouldBegin`. Der Pan des Canvas wartet, bis es abgesagt hat, sonst scrollte jedes Ziehen die Fläche.
@MainActor
final class BoardInteraction: NSObject, UIGestureRecognizerDelegate {
    private unowned let canvas: PKCanvasView
    /// Das Papier mit den Objekten, die Vorschau des Kontextmenüs schneidet daraus die Auswahl.
    private unowned let paper: UIView
    private let session: BoardSession
    private let drag = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private let doubleTap = UITapGestureRecognizer()
    private let press = UILongPressGestureRecognizer()
    private let fingers = BoardFingers()
    /// Wo die Berührung begann. Bei `gestureRecognizerShouldBegin` ist der Finger schon ein Stück weiter.
    private var touchDown = CGPoint.zero
    private var dragKind = DragKind.move
    /// Womit die letzte Berührung begann. Das Kontextmenü bekommt nur der Finger, der Pencil wählt und verschiebt.
    private var touchType = UITouch.TouchType.direct

    private enum DragKind { case move, band }

    var isEnabled = true {
        didSet { [drag, tap, doubleTap, press, fingers].forEach { $0.isEnabled = isEnabled } }
    }

    init(canvas: PKCanvasView, paper: UIView, session: BoardSession) {
        self.canvas = canvas
        self.paper = paper
        self.session = session
        super.init()
        drag.addTarget(self, action: #selector(dragged))
        drag.maximumNumberOfTouches = 1
        tap.addTarget(self, action: #selector(tapped))
        doubleTap.addTarget(self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        press.addTarget(self, action: #selector(pressed))
        press.minimumPressDuration = 0.4
        fingers.onSecondFingerTap = { [weak self] point, held in
            guard let self else { return }
            self.session.tapWithSecondFinger(at: self.boardPoint(point), holding: self.boardPoint(held))
        }
        for recognizer in [drag, tap, doubleTap, press, fingers] {
            recognizer.delegate = self
            canvas.addGestureRecognizer(recognizer)
        }
        canvas.panGestureRecognizer.require(toFail: drag)
        canvas.addInteraction(UIContextMenuInteraction(delegate: self))
    }

    private func boardPoint(_ content: CGPoint) -> CGPoint { BoardGeometry.board(content: content, zoom: session.zoom) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === drag { touchDown = touch.location(in: canvas) }
        if gestureRecognizer === fingers { touchType = touch.type }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === drag {
            let point = boardPoint(touchDown)
            if session.grab(at: point) {
                dragKind = .move
                return true
            }
            guard session.mode == .selecting, session.hit(at: point) == nil else { return false }
            dragKind = .band
            return true
        }
        if gestureRecognizer === press {
            return session.mode == .normal && session.hit(at: boardPoint(press.location(in: canvas))) == nil
        }
        // Der Tipp eines zweiten Fingers gehört `fingers`, er ersetzt die Auswahl nicht.
        if gestureRecognizer === tap || gestureRecognizer === doubleTap { return !fingers.sawSeveral }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === fingers || other === fingers { return true }
        // Der erste Tipp wählt sofort, der zweite macht daraus den Doppeltipp.
        return (gestureRecognizer === tap && other === doubleTap) || (gestureRecognizer === doubleTap && other === tap)
    }

    @objc private func tapped() { session.tap(at: boardPoint(tap.location(in: canvas))) }

    @objc private func doubleTapped() { session.doubleTap(at: boardPoint(doubleTap.location(in: canvas))) }

    @objc private func dragged() {
        let start = boardPoint(touchDown), point = boardPoint(drag.location(in: canvas))
        switch drag.state {
        case .began, .changed:
            switch dragKind {
            case .move: session.previewMove(by: CGSize(width: point.x - start.x, height: point.y - start.y))
            case .band: session.updateBand(from: start, to: point)
            }
        case .ended:
            if dragKind == .move { session.commit() } else { session.endBand() }
        case .cancelled, .failed:
            if dragKind == .move { session.cancelPreview() } else { session.endBand() }
        default:
            break
        }
    }

    /// Halten auf leerer Fläche, dann ziehen: der Auswahlrahmen.
    @objc private func pressed() {
        let point = boardPoint(press.location(in: canvas))
        switch press.state {
        case .began:
            touchDown = press.location(in: canvas)
            session.updateBand(from: point, to: point)
        case .changed:
            session.updateBand(from: boardPoint(touchDown), to: point)
        case .ended, .cancelled:
            session.endBand()
        default:
            break
        }
    }
}

/// Langes Drücken auf ein Objekt. Das System wartet, bis der Finger ruht: Wer gleich zieht, verschiebt mit `drag`. Auf leerer Fläche
/// gibt es kein Menü, dort bleibt `press` mit dem Auswahlrahmen.
extension BoardInteraction: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard isEnabled, touchType != .pencil, let menu = BoardContextMenu.menu(at: boardPoint(location), in: session) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        preview()
    }

    /// Nur die Auswahl hebt sich ab, ohne Vorschau hübe das System die ganze Fläche.
    private func preview() -> UITargetedPreview? {
        guard let frame = session.selectionFrame, paper.window != nil else { return nil }
        // In Flächenpunkten des Papiers, den Zoom bringt seine Transform mit.
        let path = UIBezierPath()
        for (index, corner) in frame.corners.enumerated() {
            let point = BoardGeometry.surface(corner)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        let parameters = UIPreviewParameters()
        parameters.visiblePath = path
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: paper, parameters: parameters)
    }
}

/// Sieht alle Berührungen und meldet das Tippen eines zweiten Fingers, während der erste liegt. Bleibt in `.possible`, hält also niemanden auf und erkennt nie etwas.
private final class BoardFingers: UIGestureRecognizer {
    var onSecondFingerTap: (_ point: CGPoint, _ held: CGPoint) -> Void = { _, _ in }
    /// Lagen in dieser Berührung mehrere Finger auf?
    private(set) var sawSeveral = false
    private var held: UITouch?
    private var tapping: [(touch: UITouch, start: CGPoint, time: TimeInterval)] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if held == nil {
                held = touch
            } else {
                sawSeveral = true
                tapping.append((touch, touch.location(in: view), touch.timestamp))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches {
            if touch === held { held = nil }
            guard let index = tapping.firstIndex(where: { $0.touch === touch }) else { continue }
            let start = tapping.remove(at: index)
            let point = touch.location(in: view)
            if let held, hypot(point.x - start.start.x, point.y - start.start.y) < 12, touch.timestamp - start.time < 0.4 {
                onSecondFingerTap(point, held.location(in: view))
            }
        }
        finishIfAllUp(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        for touch in touches where touch === held { held = nil }
        tapping.removeAll { touches.contains($0.touch) }
        finishIfAllUp(event)
    }

    private func finishIfAllUp(_ event: UIEvent) {
        let active = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
        if active.isEmpty { state = .failed }
    }

    override func reset() {
        held = nil
        tapping = []
        sawSeveral = false
    }
}
