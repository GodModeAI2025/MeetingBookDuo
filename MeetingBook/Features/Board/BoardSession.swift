import PencilKit
import SwiftUI

/// Die offene Tafel. Sie liegt beim Gastgeber, weil SwiftUI die Fläche beim Drehen und Falten neu baut.
/// Jede Änderung läuft über `change` (ein Schritt Rückgängig, gesichert) oder während einer Geste über `preview` und `commit`.
@Observable @MainActor
final class BoardSession {
    enum Mode: Equatable { case normal, selecting, drawing }

    private(set) var board: Board { didSet { boardChanged() } }
    private(set) var history = BoardHistory()
    private(set) var selection: Set<UUID> = []
    private(set) var mode = Mode.normal
    /// Was das Papier gerade trägt: nur die Objekte in und um die Ansicht, sonst kostet jedes Schwenken alle.
    private(set) var visibleItems: [BoardItem] = []
    /// Ohne Pencil: Der Finger zeichnet, zwei Finger schwenken.
    var fingerDraws = false { didSet { controller?.applyInput() } }
    /// Die Farbe der Buchseite, auf der die Tafel liegt; die helle Fläche nimmt sie an.
    var paper = UIColor.white
    /// „Gesperrte bearbeiten“: Gesperrtes ist vorübergehend wählbar. Sonst gehört es zur Fläche, Tippen, Ziehen und Pencil gehen hindurch.
    var editingLocked = false {
        didSet { if !editingLocked { selection = selectable(selection) } }
    }
    var isOpen = false
    /// Das Objekt, zu dem die Ansicht beim Öffnen springt (Suchtreffer). `BoardController` nimmt es und setzt es zurück.
    var focusItem: UUID?
    /// Nur Anzeige, nicht auf der Platte: Filter nach Tag und Minikarte.
    var tagFilter: String?
    var showsMinimap = false
    /// Ein Sheet über der Tafel, gesetzt über `present`.
    var sheet: BoardSheet?
    /// Das Objekt, das gerade in der Ebene über dem Papier bearbeitet wird, siehe `BoardItemEditor`.
    private(set) var editingID: UUID?
    /// Der Auswahlrahmen beim Ziehen, in Tafelkoordinaten.
    private(set) var band: CGRect?
    private(set) var zoom: CGFloat = 1
    private(set) var offset: CGPoint = .zero
    private(set) var viewSize: CGSize = .zero
    /// Was von der Tafel frei zu sehen ist, in Fensterpunkten: ohne Statusleiste und Leisten. Beim Schreiben rückt die Ansicht danach.
    var openArea: CGRect? {
        didSet { if openArea != oldValue, editingID != nil { revealMindMapFocus() } }
    }
    /// Die Tastatur samt Leiste darüber in Fensterpunkten der Tafel, nil ohne. Der sichere Bereich von SwiftUI zählte die Leiste
    /// nur manchmal mit (im Simulator gemessen), die Meldung der Tastatur immer.
    var keyboard: CGRect? {
        didSet { if keyboard != oldValue, editingID != nil { revealMindMapFocus() } }
    }
    /// Der Falz des aufgeklappten Duo in Fensterpunkten, nil ohne.
    var fold: CGRect?
    private(set) var raster: CGFloat = 1
    /// Der gemeinsame Rahmen beim Drehen mehrerer Objekte, sonst folgt er ihnen.
    private var frameDuringRotation: BoardGeometry.Box?
    /// Das Objekt, dessen Striche der Canvas zeigt. Das Papier lässt es so lange aus.
    private(set) var inkID: UUID?

    /// Der Punkt in der Mitte der Ansicht, er übersteht Drehen und Falten. nil vor der ersten Anzeige.
    @ObservationIgnored private(set) var center: CGPoint?
    @ObservationIgnored weak var controller: BoardController?
    @ObservationIgnored var key: UUID?
    @ObservationIgnored private let store: BoardStore?
    /// Der Stand vor der laufenden Geste.
    @ObservationIgnored private var before: Board?
    @ObservationIgnored private var kept = CGRect.null
    @ObservationIgnored private var handleDrag: HandleDrag?
    /// Der letzte Schritt von `previewMove` und was er aus der Tafel gemacht hat. Steht sie noch genau so da, läuft die Verschiebung.
    @ObservationIgnored private var move: (delta: CGSize, board: Board)?

    /// In der App, nicht im System-Clipboard: Andere Apps bekommen keine Objekte der Tafel. „Einsetzen“ nimmt diese Kopie, solange danach
    /// nirgends Neueres kopiert wurde (`pastesOwnCopy`), sonst Bild oder Text des Systems (`MediaImport.paste`).
    static var clipboard: [BoardItem] = []
    /// `UIPasteboard.changeCount` beim Kopieren auf der Tafel. Den Zähler zu lesen fragt iOS nicht nach, den Inhalt schon.
    static var clipboardStamp = 0
    /// Where the copied items' pictures and files lie, so a paste on another board can bring their bytes along.
    static var clipboardFiles: BoardFiles?
    /// Why the last change was refused, shown by `BoardView` until it is dismissed.
    var refusal: String?

    private(set) var canPaste = !BoardSession.clipboard.isEmpty
    var pastesOwnCopy: Bool { canPaste && Self.clipboardStamp == UIPasteboard.general.changeCount }

    var files: BoardFiles? { store.map { BoardFiles(store: $0, key: key) } }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var isEmpty: Bool { board.items.isEmpty }
    var selectedItems: [BoardItem] { board.items.filter { selection.contains($0.id) } }
    var hasLockedSelection: Bool { selectedItems.contains(where: \.locked) }

    /// Die Datei lag, ließ sich aber nicht lesen (`BoardStore.Unlesbar`). Ohne Speicher, und die Werkzeuge rühren sie nicht an.
    let unlesbar: Bool

    init(board: Board = Board(), store: BoardStore? = nil, key: UUID? = nil, unlesbar: Bool = false) {
        self.unlesbar = unlesbar
        var board = board
        MindMapPayload.refit(&board)
        // Eine Mindmap mit neuer Größe: Angehängte Verbindungen gehen mit, nicht erst bei der nächsten Änderung.
        LinePayload.follow(in: &board)
        self.board = board
        self.store = store
        self.key = key
    }

    // MARK: Ändern

    /// Ein Schritt Rückgängig, geht auf die Platte.
    func change(_ body: (inout Board) -> Void) {
        commit()
        let old = board
        var next = board
        body(&next)
        LinePayload.follow(in: &next)
        guard next != old else { return }
        if let refused = overBudget(next, old) { refusal = refused; return }
        board = next
        history.record(old)
        store?.save(board, for: key)
    }

    /// Der letzte Schritt der KI: Lauf, `history.recorded` und Tiefe danach. Passt eins nicht mehr, kam etwas anderes dazwischen.
    @ObservationIgnored private var agentStep: (run: UUID, recorded: Int, depth: Int)?

    /// Eine Änderung der KI. Alle eines Laufs sind ein Schritt Rückgängig, solange niemand dazwischen etwas ändert oder zurücknimmt.
    /// Was `body` zurückgibt, steht danach gewählt und im Bild: So sieht die Person, was die KI angefasst hat.
    /// shortcut: Die Markierung ist die Auswahl und hält bis zur nächsten Änderung; ein eigenes Leuchten, wenn man mehrere Läufe unterscheiden soll.
    @discardableResult
    func agentChange(run: UUID, _ body: (inout Board) -> Set<UUID>) -> Set<UUID> {
        // Zieht die Person gerade, bleibt ihre Auswahl und Ansicht, wie sie ist.
        let gesture = self.before != nil
        // `previewMove` zählt vom Griff an. Schriebe die KI die halbe Verschiebung fest, legte der nächste Schritt desselben Fingers den
        // ganzen Weg noch einmal auf, und das Objekt spränge. Darum nimmt sie sie zurück, ändert und legt sie wieder auf, auch wenn ihr
        // Aufruf nichts ändert: Die Verschiebung ist dann der Schritt nach dem der KI. Griffe setzen feste Maße, ihnen schadet `commit` nicht.
        let moved = gesture && move?.board == board ? move?.delta : nil
        if moved != nil { cancelPreview() } else { commit() }
        defer { if let moved { previewMove(by: moved) } }
        var touched: Set<UUID> = []
        let before = history.recorded
        let merges = agentStep.map { $0.run == run && $0.recorded == before && $0.depth == history.past.count } ?? false
        change { touched = body(&$0) }
        guard history.recorded != before else { return touched }
        if merges { history.mergeLast() }
        agentStep = (run, history.recorded, history.past.count)
        guard !gesture else { return touched }
        let ids = touched.intersection(board.items.map(\.id))
        select(ids)
        if let shown = BoardGeometry.bounds(board.items.filter { ids.contains($0.id) }.map(\.box)), viewSize != .zero, !viewport.contains(shown) {
            controller?.reveal(shown.insetBy(dx: -BoardOutput.margin, dy: -BoardOutput.margin), maxZoom: zoom)
        }
        return touched
    }

    /// Every change that brings new pictures or files checks here that all files together still fit one board document.
    /// The sizes come from disk, after the store's queue wrote what the import just handed it.
    private func overBudget(_ next: Board, _ old: Board) -> String? {
        let hashes = Set(next.items.flatMap(\.content.fileHashes))
        guard let files, !hashes.subtracting(old.items.flatMap(\.content.fileHashes)).isEmpty else { return nil }
        BoardStore.writes.sync { }
        let total = hashes.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: files.imageFile($1).path(percentEncoded: false))[.size] as? Int) ?? 0) }
        guard total > BoardLimits.maxFileBytes else { return nil }
        return "Bilder und Dateien einer Tafel dürfen zusammen höchstens \(ByteCountFormatter.string(fromByteCount: Int64(BoardLimits.maxFileBytes), countStyle: .file)) groß sein. Das Neue passt nicht mehr dazu."
    }

    /// Ein Objekt ändern, ein Schritt Rückgängig.
    func edit(_ id: UUID, _ body: (inout BoardItem) -> Void) {
        change { $0.update(id, body) }
    }

    /// Während einer Geste: immer vom Stand vor der Geste aus, so sammeln sich keine Rundungsfehler. Keine Platte, kein Schritt.
    func preview(_ body: (inout Board) -> Void) {
        // Eine Geste beendet das Schreiben, einmal beim ersten Schritt: Sonst begänne sie beim Stand vor dem ersten Buchstaben und
        // verlöre den Text, etwa wenn man die Mindmap verschiebt, während man in einem Knoten schreibt.
        if editingID != nil { endEditing() }
        let start = before ?? board
        before = start
        var next = start
        body(&next)
        LinePayload.follow(in: &next)
        board = next
    }

    /// Die Geste ist fertig.
    func commit() {
        guard let start = before else { return }
        before = nil
        // Die Geste ist zu Ende: Ihre Strecke darf `agentChange` der nächsten nicht noch einmal auflegen.
        move = nil
        guard start != board else { return }
        history.record(start)
        store?.save(board, for: key)
    }

    func cancelPreview() {
        guard let start = before else { return }
        before = nil
        move = nil
        board = start
    }

    func undo() {
        commit()
        guard let previous = history.undo(from: board) else { return }
        restored(previous)
    }

    func redo() {
        commit()
        guard let next = history.redo(from: board) else { return }
        restored(next)
    }

    private func restored(_ state: Board) {
        board = state
        store?.save(board, for: key)
        if mode == .drawing { controller?.showInk() }
    }

    private func boardChanged() {
        // Was es nicht mehr gibt oder gerade gesperrt wurde, ist nicht mehr gewählt.
        if !selection.isEmpty {
            let kept = selectable(selection)
            if kept != selection { selection = kept }
        }
        if let editingID, board.item(editingID) == nil { self.editingID = nil }
        refreshVisible(force: true)
    }

    /// Das Objekt in die Mitte der Ansicht oder nach `spot`, mit Versatz, wenn dort schon eins liegt.
    @discardableResult
    func add(_ content: BoardContent, size: CGSize, style: BoardStyle = BoardStyle(), at spot: CGPoint? = nil) -> UUID {
        var place = spot ?? center ?? .zero
        while board.items.contains(where: { $0.center == place }) { place = CGPoint(x: place.x + 24, y: place.y + 24) }
        let item = BoardItem(center: BoardGeometry.clampedToSurface(place), size: size, style: style, content: content)
        change { $0.items.append(item) }
        if board.item(item.id) != nil { selection = [item.id] }
        return item.id
    }

    /// Mehrere Objekte in einem Schritt Rückgängig, ihr gemeinsamer Rahmen in der Mitte der Ansicht, danach gewählt. `grouped` gibt ihnen
    /// eine neue Gruppe, `toBack` legt sie unter alles andere, und zwar dorthin, wo noch nichts liegt. Linien mit Enden an diesen Objekten
    /// setzt `change` selbst. Was nicht in der Ansicht liegt, holt sie ganz herein, ohne hineinzuzoomen. Die Objekte bringen ihre Lage
    /// zueinander mit, wo genau sie liegen, ist gleich.
    @discardableResult
    func insert(_ items: [BoardItem], grouped: Bool = false, toBack: Bool = false) -> Set<UUID> {
        guard let area = BoardGeometry.bounds(items.map(\.box)) else { return [] }
        let target = center ?? .zero, taken = Set(board.items.map(\.center))
        var shift = CGSize(width: target.x - area.midX, height: target.y - area.midY)
        // Wie bei `add`: nicht genau auf etwas, das schon liegt, sonst sähe man das zweite Einfügen nicht.
        while items.contains(where: { taken.contains(CGPoint(x: $0.center.x + shift.width, y: $0.center.y + shift.height)) }) {
            shift = CGSize(width: shift.width + 24, height: shift.height + 24)
        }
        // Ganz hinten läge das Neue unter allem, was in der Mitte schon liegt, etwa ein zweites PDF unter dem ersten: dann rechts neben den ganzen Inhalt.
        // shortcut: Reicht der Inhalt bis an den rechten Rand der Fläche, schiebt `clampedToSurface` den Block zurück; eine Suche nach freier Fläche erst, wenn Tafeln so breit werden.
        if toBack, let content = BoardGeometry.bounds(board.items.map(\.box)),
           board.items.contains(where: { BoardGeometry.intersects($0.box, area.offsetBy(dx: shift.width, dy: shift.height)) }) {
            shift.width = content.maxX + 24 - area.minX
        }
        let group = grouped && items.count > 1 ? UUID() : nil
        let placed = items.map { item in
            var item = item
            item.center = BoardGeometry.clampedToSurface(CGPoint(x: item.center.x + shift.width, y: item.center.y + shift.height))
            if let group { item.groupID = group }
            return item
        }
        let ids = Set(placed.map(\.id))
        change { board in
            board.items += placed
            if toBack { board.toBack(ids) }
            // Rahmen liegen unter dem, was sie aufnehmen.
            board.toBack(Set(placed.filter { $0.content.isFrame }.map(\.id)))
        }
        selection = selectable(ids)
        if let shown = BoardGeometry.bounds(board.items.filter { ids.contains($0.id) }.map(\.box)), viewSize != .zero, !viewport.contains(shown) {
            controller?.reveal(shown.insetBy(dx: -BoardOutput.margin, dy: -BoardOutput.margin), maxZoom: zoom)
        }
        return ids
    }

    // MARK: Auswahl

    func select(_ ids: Set<UUID>) { selection = selectable(board.withGroups(ids)) }

    /// Nur dieses Objekt, auch als Mitglied einer Gruppe, wie ein Tipp auf ein Mitglied der gewählten Gruppe.
    func selectAlone(_ id: UUID) { selection = selectable([id]) }

    /// Was sich wählen lässt: Gesperrtes nur beim Bearbeiten der Gesperrten. Was es nicht mehr gibt, fällt auch weg.
    private func selectable(_ ids: Set<UUID>) -> Set<UUID> {
        Set(board.items.filter { ids.contains($0.id) && (editingLocked || !$0.locked) }.map(\.id))
    }

    /// Das oberste Objekt am Punkt, mit 8 Fensterpunkten Spiel, damit sich auch Dünnes treffen lässt. Gesperrtes zählt nicht, außer beim
    /// Bearbeiten der Gesperrten: So greift ein Tipp das Objekt darüber, und Ziehen auf einer gesperrten Seite schwenkt die Fläche.
    /// Eine Linie zählt nur auf ihrem Strich, mit 16 Fensterpunkten Spiel für den Finger.
    func hit(at point: CGPoint) -> BoardItem? {
        board.items.last { item in
            guard editingLocked || !item.locked else { return false }
            if case .line(let payload) = item.content { return LineGeometry.touches(item, payload, at: point, reach: 16 / zoom) }
            return FrameGeometry.grabbable(item, zoom: zoom).box.contains(point, tolerance: 8 / zoom)
        }
    }

    func tap(at point: CGPoint) {
        if editingID != nil { endEditing() }
        let item = hit(at: point)
        guard mode == .selecting else {
            // Ein Tipp auf ein Mitglied der gewählten Gruppe wählt es allein, wie in Keynote: So lässt sich ein Knoten einer Mindmap
            // formatieren oder weiterbauen, ohne die Gruppe aufzulösen. Der nächste Tipp wählt wieder die Gruppe.
            if let item, item.groupID != nil, selection.count > 1, selection.contains(item.id) {
                selection = [item.id]
                return
            }
            select(item.map { [$0.id] } ?? [])
            if let item, selection == [item.id] { item.content.payload.tapped(item, at: item.box.local(point), session: self) }
            return
        }
        if let item { toggle(item.id) }
    }

    func toggle(_ id: UUID) {
        let members = selectable(board.withGroups([id]))
        if selection.contains(id) { selection.subtract(members) } else { selection.formUnion(members) }
    }

    /// Ein Finger hält ein Objekt, der zweite tippt ein weiteres dazu.
    func tapWithSecondFinger(at point: CGPoint, holding held: CGPoint) {
        guard mode != .drawing, let holding = hit(at: held) else { return }
        if !selection.contains(holding.id) { selection.formUnion(selectable(board.withGroups([holding.id]))) }
        if let item = hit(at: point), item.id != holding.id { toggle(item.id) }
    }

    func selectAll() { selection = selectable(Set(board.items.map(\.id))) }

    func beginSelecting() {
        endEditing()
        mode = .selecting
    }

    /// Beim Verlassen der Tafel: Was gerade läuft, ist damit fertig.
    func settle() {
        endEditing()
        if mode == .drawing { endDrawing() }
        mode = .normal
        editingLocked = false
        commit()
        removeUnusedImages()
        if let store, let key { store.savePreview(BoardOutput.preview(board, files: files) ?? Data(), for: key) }
    }

    /// Bilder und Dateien, auf die weder die Tafel noch Rückgängig, Wiederholen oder die Zwischenablage zeigen, gehen von der Platte:
    /// nach einem abgebrochenen PDF-Import und beim Verlassen der Tafel. Gelöschtes bleibt so lange, wie man es zurückholen kann.
    func removeUnusedImages() {
        let states = [board, Board(items: Self.clipboard)] + (before.map { [$0] } ?? []) + history.past + history.future
        let used = Set(states.flatMap(\.items).flatMap(\.content.fileHashes))
        store?.removeImages(except: used, for: key)
    }

    func endSelecting() { mode = .normal }

    func updateBand(from start: CGPoint, to end: CGPoint) {
        band = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
    }

    /// Der Rahmen wählt, was er berührt, im Modus „Objekte auswählen“ zusätzlich zur Auswahl.
    func endBand() {
        defer { band = nil }
        guard let band else { return }
        let touched = Set(board.items.filter { BoardGeometry.intersects($0.box, band) }.map(\.id))
        select(mode == .selecting ? selection.union(touched) : touched)
    }

    // MARK: Verschieben und Griffe

    /// Vor dem Verschieben: Ein nicht gewähltes Objekt wird gewählt, Gesperrtes lässt sich nicht greifen.
    func grab(at point: CGPoint) -> Bool {
        guard let item = hit(at: point), !item.locked else { return false }
        if !selection.contains(item.id) {
            if mode == .selecting { toggle(item.id) } else { select([item.id]) }
        }
        return true
    }

    func previewMove(by delta: CGSize) {
        let ids = selection
        preview { board in
            let boxes = board.items.filter { ids.contains($0.id) }.map(\.box)
            board.move(ids, by: BoardSnap.move(delta, boxes: boxes, in: board))
        }
        move = (delta, board)
    }

    /// Der Rahmen, den die Griffebene zeigt: das Objekt selbst oder der gemeinsame Rahmen mehrerer.
    var selectionFrame: BoardGeometry.Box? {
        if let frameDuringRotation { return frameDuringRotation }
        let boxes = selectedItems.map(\.box)
        if boxes.count == 1 { return boxes[0] }
        return BoardGeometry.bounds(boxes).map { BoardGeometry.Box(center: CGPoint(x: $0.midX, y: $0.midY), size: $0.size) }
    }

    /// Griffe nur, wenn alles Gewählte frei ist und die Payload sie will. Mehrere skalieren nur gleichmäßig, also nur an den Ecken.
    var frameHandles: [BoardGeometry.Handle] {
        guard mode != .drawing, editingID == nil, !hasLockedSelection, let frame = selectionFrame else { return [] }
        let items = selectedItems
        if items.count == 1, items[0].content.payload.hidesFrameHandles { return [] }
        let screen = CGSize(width: frame.size.width * zoom, height: frame.size.height * zoom)
        let cornersOnly = items.count > 1 || items.first?.content.payload.keepsAspect == true
        return BoardGeometry.visibleHandles(screen: screen, cornersOnly: cornersOnly)
    }

    /// Eigene Griffe der Payload, wenn ein einzelnes Objekt groß genug ist, dass sie den anderen nicht im Weg stehen. Wie groß, sagt die Art.
    var payloadHandles: [BoardPayloadHandle] {
        guard mode != .drawing, editingID == nil, !hasLockedSelection else { return [] }
        let items = selectedItems
        guard items.count == 1 else { return [] }
        let payload = items[0].content.payload
        guard min(items[0].size.width, items[0].size.height) * zoom >= payload.handlesFromSide else { return [] }
        return payload.handles(of: items[0], zoom: zoom)
    }

    private struct HandleDrag {
        let handle: BoardGeometry.Handle
        let start: CGPoint
        /// Vom Finger zum Griffpunkt: Der Griff springt nicht unter den Finger.
        let grab: CGSize
        let frame: BoardGeometry.Box
        let ids: [UUID]
        let boxes: [BoardGeometry.Box]
    }

    /// Ein Griff wird gezogen, Finger in der Ansicht. Aus dem Startpunkt sieht man, wann eine neue Geste beginnt.
    func dragHandle(_ handle: BoardGeometry.Handle, start: CGPoint, location: CGPoint) {
        if handleDrag?.start != start || handleDrag?.handle != handle {
            guard let frame = selectionFrame else { return }
            let dot = BoardGeometry.handlePoints(handle, box: frame, zoom: zoom, offset: offset).dot
            let items = selectedItems
            handleDrag = HandleDrag(handle: handle, start: start, grab: CGSize(width: dot.x - start.x, height: dot.y - start.y), frame: frame, ids: items.map(\.id), boxes: items.map(\.box))
        }
        guard let drag = handleDrag else { return }
        let pointer = BoardGeometry.board(view: CGPoint(x: location.x + drag.grab.width, y: location.y + drag.grab.height), zoom: zoom, offset: offset)
        var boxes = drag.boxes
        if drag.handle == .rotate {
            let angle = BoardGeometry.rotation(center: drag.frame.center, pointer: pointer)
            if boxes.count == 1 {
                boxes[0].rotation = angle
            } else {
                let delta = BoardGeometry.rotation(center: drag.frame.center, pointer: pointer) - drag.frame.rotation
                boxes = BoardGeometry.rotated(boxes, around: drag.frame.center, by: delta)
                frameDuringRotation = BoardGeometry.Box(center: drag.frame.center, size: drag.frame.size, rotation: angle)
            }
        } else if boxes.count == 1 {
            let keepAspect = selectedItems.first?.content.payload.keepsAspect == true
            boxes[0] = BoardSnap.resize(BoardGeometry.resized(drag.frame, handle: drag.handle, to: pointer, keepAspect: keepAspect), handle: drag.handle, in: board)
        } else {
            let scale = BoardGeometry.scale(frame: drag.frame, handle: drag.handle, pointer: pointer)
            boxes = BoardGeometry.scaled(boxes, around: scale.anchor, by: scale.factor)
        }
        preview { board in
            for (id, box) in zip(drag.ids, boxes) { board.update(id) { $0.box = box } }
        }
    }

    func dragPayloadHandle(_ handle: BoardPayloadHandle, location: CGPoint) {
        guard let item = selectedItems.first else { return }
        let pointer = BoardGeometry.board(view: location, zoom: zoom, offset: offset)
        let inner = item.box.local(pointer)
        preview { board in board.update(item.id) { handle.drag(&$0, inner) } }
    }

    func endHandleDrag() {
        handleDrag = nil
        frameDuringRotation = nil
        commit()
    }

    // MARK: Bearbeiten

    func copySelection() {
        Self.clipboard = board.copies(of: selection, offset: .zero)
        Self.clipboardFiles = files
        Self.clipboardStamp = UIPasteboard.general.changeCount
        // Auch melden, wenn `canPaste` schon an war: `pastesOwnCopy` hängt am Stempel, den Observation nicht sieht, und „Mehr“ baut sonst nicht neu.
        withMutation(keyPath: \.canPaste) { canPaste = !Self.clipboard.isEmpty }
    }

    /// In die Mitte der Ansicht, der Rahmen der Kopien bleibt beisammen. Gewählt sind danach die Kopien, darum endet das Schreiben.
    func paste() {
        endEditing()
        // The copy may come from another board. Its bytes come along; one whose source is gone shows the placeholder.
        if let files, let source = Self.clipboardFiles {
            // The source's own import may still sit in the store's queue.
            BoardStore.writes.sync { }
            for hash in Set(Self.clipboard.flatMap(\.content.fileHashes)) where source.imageFile(hash) != files.imageFile(hash) {
                if let data = try? Data(contentsOf: source.imageFile(hash)) { files.store.addImage(data, for: files.key) }
            }
        }
        insert(Board(items: Self.clipboard).copies(of: Set(Self.clipboard.map(\.id)), offset: .zero))
    }

    func duplicateSelection() {
        endEditing()
        let copies = board.copies(of: selection, offset: CGSize(width: 24, height: 24))
        change { $0.items += copies }
        selection = Set(copies.map(\.id))
    }

    func deleteSelection() {
        let ids = selection
        change { $0.remove(ids) }
    }

    func selectionToFront() {
        let ids = selection
        change { $0.toFront(ids) }
    }

    func selectionToBack() {
        let ids = selection
        change { $0.toBack(ids) }
    }

    func groupSelection() {
        let ids = selection
        change { $0.group(ids) }
    }

    func ungroupSelection() {
        let ids = selection
        change { $0.ungroup(ids) }
    }

    func toggleLock() {
        let ids = selection, locked = !hasLockedSelection
        change { $0.setLocked(ids, locked) }
    }

    /// „Tafel leeren“: Kein Objekt bleibt, auch nicht auf der Platte. Das fragt die Ansicht vorher nach.
    func reset() {
        before = nil
        board = Board()
        history = BoardHistory()
        selection = []
        editingLocked = false
        // Leeren, nicht löschen: Titel und Vorschau gehören zur Tafel in der Bibliothek.
        store?.save(board, for: key)
        removeUnusedImages()
        if mode == .drawing { controller?.showInk() }
    }

    // MARK: Text

    func beginEditing(_ id: UUID) {
        // Ein allein gewähltes Mitglied einer Gruppe bleibt allein gewählt: `select` nähme die Gruppe dazu, und die Leiste über der
        // Tastatur fände ihre Mindmap nicht mehr.
        if selection != [id] { select([id]) }
        editingID = id
    }

    func endEditing() {
        // Die Größe folgt dem Text, im selben Schritt Rückgängig wie das Tippen, und die Verbinder ziehen nach.
        if let id = editingID, before != nil {
            var next = board, grew = false
            next.update(id) { grew = $0.growToText() }
            if grew {
                LinePayload.follow(in: &next)
                board = next
            }
        }
        editingID = nil
        // Gleich, nicht erst wenn das Schreibfeld verschwindet: So zeigt das Papier den Knoten im selben Bild wieder.
        MindMapFocus.shared.editing = nil
        commit()
    }

    /// Tippen: Jeder Buchstabe liegt auf der Platte, aber erst `endEditing` macht daraus einen Schritt Rückgängig.
    func previewEdit(_ id: UUID, _ body: (inout BoardItem) -> Void) {
        let start = before ?? board
        before = start
        var next = board
        next.update(id, body)
        board = next
        store?.save(board, for: key)
    }

    /// Bei Doppeltipp entscheidet die Payload.
    func doubleTap(at point: CGPoint) {
        guard let item = hit(at: point), !item.locked else { return }
        item.content.payload.doubleTapped(item, session: self)
    }

    // MARK: Zeichnen

    /// Mit `editing` bearbeitet der Canvas die Striche eines vorhandenen Objekts, sonst entsteht beim ersten Strich ein neues.
    func beginDrawing(editing id: UUID? = nil) {
        commit()
        editingID = nil
        selection = []
        // Gesperrte Striche kommen nie auf den Canvas, also auch nicht unters Lasso: Wer darauf zeichnet, beginnt ein neues Objekt.
        inkID = id.flatMap { board.item($0)?.locked == true ? nil : $0 } ?? UUID()
        mode = .drawing
        refreshVisible(force: true)
        controller?.showInk()
        controller?.applyInput()
    }

    /// Die Striche sind schon ein Objekt, nur übernimmt es jetzt das Papier.
    func endDrawing() {
        controller?.takeInk()
        mode = .normal
        inkID = nil
        refreshVisible(force: true)
        controller?.showInk()
        controller?.applyInput()
    }

    /// Was der Canvas zeigen soll.
    var ink: PKDrawing { inkID.flatMap { board.item($0)?.inkOnCanvas } ?? PKDrawing() }

    /// Jeder fertige Strich: ein Schritt Rückgängig und auf der Platte. Ohne Striche verschwindet das Objekt.
    func inkChanged(_ drawing: PKDrawing) {
        guard mode == .drawing, let inkID else { return }
        change { board in
            guard !drawing.strokes.isEmpty else {
                board.items.removeAll { $0.id == inkID }
                return
            }
            let item = BoardItem(id: inkID, ink: drawing)
            if board.item(inkID) != nil {
                board.update(inkID) { $0 = item }
            } else {
                board.items.append(item)
            }
        }
    }

    // MARK: Ansicht

    func viewportChanged(zoom: CGFloat, offset: CGPoint, size: CGSize) {
        if self.zoom != zoom { self.zoom = zoom }
        if self.offset != offset { self.offset = offset }
        if viewSize != size { viewSize = size }
        let area = BoardGeometry.visibleRect(zoom: zoom, offset: offset, size: size)
        center = CGPoint(x: area.midX, y: area.midY)
        refreshVisible()
    }

    func zoomEnded() {
        let level = BoardGeometry.raster(zoom: zoom)
        if raster != level { raster = level }
    }

    /// Ein Bildschirm Rand um die Ansicht rundum: Beim Schwenken ändert sich das Papier nur, wenn die Ansicht diesen Rand verlässt. Hineinzoomen lässt ihn schrumpfen.
    private func refreshVisible(force: Bool = false) {
        let area = BoardGeometry.visibleRect(zoom: zoom, offset: offset, size: viewSize)
        guard force || !kept.contains(area) || kept.width > 4 * area.width else { return }
        kept = area.insetBy(dx: -area.width, dy: -area.height)
        let hidden = mode == .drawing ? inkID : nil
        let items = board.items.filter { $0.id != hidden && BoardGeometry.bounds($0.box).intersects(kept) }
        if force || items.map(\.id) != visibleItems.map(\.id) { visibleItems = items }
    }

    func showAll() { controller?.showAll() }
    func setZoom(_ zoom: CGFloat) { controller?.setZoom(zoom) }

    func present<Content: View>(_ id: String, @ViewBuilder content: () -> Content) {
        sheet = BoardSheet(id: id, content: AnyView(content()))
    }

    func dismissSheet() { sheet = nil }

    /// Was VoiceOver über die Fläche sagt. Die Zahlen sind auch der Messkanal der UI-Tests.
    var spokenState: String {
        var parts = ["Zoom \(Int((zoom * 100).rounded())) %", board.items.count == 1 ? "1 Objekt" : "\(board.items.count) Objekte"]
        let locked = board.items.filter(\.locked).count
        if locked > 0 { parts.append("\(locked) gesperrt") }
        switch mode {
        case .drawing: parts.append("Zeichnen")
        case .selecting: parts.append("Objekte auswählen")
        case .normal: break
        }
        if editingLocked { parts.append("Gesperrte bearbeiten") }
        let items = selectedItems
        if items.count == 1 {
            let item = items[0]
            parts.append("\(item.content.payload.name) gewählt, Mitte \(Int(item.center.x.rounded())) und \(Int(item.center.y.rounded())), \(Int(item.size.width.rounded())) mal \(Int(item.size.height.rounded())) Punkte, \(Int((item.rotation * 180 / .pi).rounded())) Grad")
            if item.locked { parts.append("gesperrt") }
        } else if items.count > 1 {
            parts.append("\(items.count) gewählt")
        }
        return parts.joined(separator: ", ")
    }
}

/// Ein Sheet über der Tafel. Die Pakete bringen ihren Inhalt mit, die Ansicht zeigt ihn mit ihren Detents.
struct BoardSheet: Identifiable {
    let id: String
    let content: AnyView
}
