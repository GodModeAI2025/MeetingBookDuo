import PencilKit
import SwiftUI
import XCTest
@testable import MeetingBook

/// Modell, Rückgängig, Speicher, Sitzung und was ans Modell geht.
final class BoardTests: XCTestCase {
    private func shape(_ x: CGFloat = 0, _ y: CGFloat = 0, _ kind: ShapePayload.Kind = .rectangle, text: String? = nil, rotation: Double = 0) -> BoardItem {
        BoardItem(center: CGPoint(x: x, y: y), size: CGSize(width: 100, height: 50), rotation: rotation, content: .shape(ShapePayload(kind: kind, text: text)))
    }

    private func stroke(_ from: CGPoint, _ to: CGPoint, color: UIColor = .black) -> PKStroke {
        let points = (0...40).map { step -> PKStrokePoint in
            let t = CGFloat(step) / 40
            return PKStrokePoint(location: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), timeOffset: TimeInterval(t),
                                 size: CGSize(width: 5, height: 5), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: color), path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    private func ink(_ x: CGFloat = 0, _ y: CGFloat = 0) -> PKDrawing {
        let start = BoardGeometry.surface(CGPoint(x: x, y: y))
        return PKDrawing(strokes: [stroke(start, CGPoint(x: start.x + 80, y: start.y + 40))])
    }

    private func temporaryStore() -> BoardStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: "board-tests-\(UUID())", directoryHint: .isDirectory)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return BoardStore(folder: folder)
    }

    // MARK: Modell

    func testItemAndUpdate() {
        let item = shape()
        var board = Board(items: [item])
        XCTAssertEqual(board.item(item.id), item)
        XCTAssertNil(board.item(UUID()))
        board.update(item.id) { $0.opacity = 0.5 }
        XCTAssertEqual(board.items[0].opacity, 0.5)
        let before = board
        board.update(UUID()) { $0.opacity = 0 }
        XCTAssertEqual(board, before, "eine unbekannte Id ändert nichts")
    }

    func testBoxWritesCenterSizeAndRotation() {
        var item = shape()
        item.box = BoardGeometry.Box(center: CGPoint(x: 1, y: 2), size: CGSize(width: 3, height: 4), rotation: 0.5)
        XCTAssertEqual(item.center, CGPoint(x: 1, y: 2))
        XCTAssertEqual(item.size, CGSize(width: 3, height: 4))
        XCTAssertEqual(item.rotation, 0.5)
    }

    func testMoveSkipsLockedAndStaysOnTheSurface() {
        var free = shape(), locked = shape(50, 50)
        locked.locked = true
        free.center = CGPoint(x: 9990, y: 0)
        var board = Board(items: [free, locked])
        board.move([free.id, locked.id], by: CGSize(width: 100, height: 10))
        XCTAssertEqual(board.items[0].center, CGPoint(x: 10_000, y: 10), "nichts verlässt die Fläche")
        XCTAssertEqual(board.items[1].center, CGPoint(x: 50, y: 50), "Gesperrtes bleibt")
    }

    func testRemoveSkipsLocked() {
        var locked = shape()
        locked.locked = true
        let free = shape()
        var board = Board(items: [locked, free])
        board.remove([locked.id, free.id])
        XCTAssertEqual(board.items.map(\.id), [locked.id])
    }

    func testOrderKeepsTheRelativeZOrder() {
        let a = shape(), b = shape(), c = shape(), d = shape()
        var board = Board(items: [a, b, c, d])
        board.toFront([a.id, c.id])
        XCTAssertEqual(board.items.map(\.id), [b.id, d.id, a.id, c.id])
        board.toBack([d.id, c.id])
        XCTAssertEqual(board.items.map(\.id), [d.id, c.id, b.id, a.id])
    }

    func testGroupsSelectTogetherAndUngroup() {
        let a = shape(), b = shape(), c = shape()
        var board = Board(items: [a, b, c])
        board.group([a.id])
        XCTAssertNil(board.items[0].groupID, "eins allein ist keine Gruppe")
        board.group([a.id, b.id])
        XCTAssertNotNil(board.items[0].groupID)
        XCTAssertEqual(board.items[0].groupID, board.items[1].groupID)
        XCTAssertEqual(board.withGroups([a.id]), [a.id, b.id])
        XCTAssertEqual(board.withGroups([c.id]), [c.id])
        board.ungroup([a.id, b.id])
        XCTAssertEqual(board.withGroups([a.id]), [a.id])
    }

    func testCopiesHaveNewIdsNewGroupsAndNoLock() {
        var a = shape(10, 10), b = shape(20, 20)
        a.locked = true
        let group = UUID()
        a.groupID = group
        b.groupID = group
        let board = Board(items: [a, b, shape()])
        let copies = board.copies(of: [a.id, b.id], offset: CGSize(width: 5, height: 5))
        XCTAssertEqual(copies.count, 2)
        XCTAssertFalse(copies.contains { $0.id == a.id || $0.id == b.id })
        XCTAssertEqual(copies[0].groupID, copies[1].groupID)
        XCTAssertNotEqual(copies[0].groupID, group)
        XCTAssertFalse(copies[0].locked)
        XCTAssertEqual(copies[0].center, CGPoint(x: 15, y: 15))
    }

    func testCopiesOfALineFollowTheCopiesOfItsEnds() {
        let from = shape(), to = shape()
        let line = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .line(LinePayload(startItem: from.id, endItem: to.id)))
        let copies = Board(items: [from, to, line]).copies(of: [from.id, to.id, line.id], offset: .zero)
        guard case .line(let payload) = copies[2].content else { return XCTFail("keine Linie") }
        XCTAssertEqual(payload.startItem, copies[0].id)
        XCTAssertEqual(payload.endItem, copies[1].id)
    }

    // MARK: Lesen alter Daten

    /// Der Vertrag für die nächsten Pakete: Neue Felder sind optional, die Tafeln von heute bleiben lesbar.
    func testAMinimalBoardFromEarlierDataStaysReadable() throws {
        let id = UUID().uuidString
        let json = """
        {"items":[{"id":"\(id)","center":[1,2],"size":[3,4],"rotation":0,"locked":false,"opacity":1,"style":{"lineWidth":2},"content":{"shape":{"_0":{"kind":"oval"}}}}],
         "scenes":[],"settings":{"showsGrid":false,"snapsToGrid":false,"showsGuides":true,"darkSurface":false,"styleDefaults":{}}}
        """
        let board = try JSONDecoder().decode(Board.self, from: Data(json.utf8))
        XCTAssertEqual(board.items[0].center, CGPoint(x: 1, y: 2))
        guard case .shape(let payload) = board.items[0].content else { return XCTFail("keine Form") }
        XCTAssertEqual(payload.kind, .oval)
        XCTAssertNil(payload.text)
        XCTAssertNil(board.items[0].style.fill)
    }

    func testEveryContentCaseSurvivesCoding() throws {
        let contents: [BoardContent] = [
            .shape(ShapePayload(kind: .oval, text: "A", cornerRadius: 4)), .symbol(SymbolPayload(systemName: "star")), .text(TextPayload(text: "B")), .sticky(StickyPayload(text: "C")),
            .line(LinePayload(startItem: UUID())), .table(TablePayload(rows: [["a"]])), .image(ImagePayload(hash: "h", caption: "D")), .drawing(DrawingPayload(ink())), .card(CardPayload(title: "E")),
        ]
        let board = Board(items: contents.map { BoardItem(center: .zero, size: CGSize(width: 1, height: 1), content: $0) }, scenes: [BoardScene(name: "S", area: CGRect(x: 0, y: 0, width: 1, height: 1))])
        XCTAssertEqual(try JSONDecoder().decode(Board.self, from: JSONEncoder().encode(board)), board)
        XCTAssertEqual(contents.map(\.payload.name), ["Oval", "Symbol", "Text", "Notiz", "Linie", "Tabelle", "Bild", "Zeichnung", "Karte"])
    }

    func testShadowAndColorDefaults() {
        let shadow = BoardShadow()
        XCTAssertEqual(shadow.radius, 8)
        XCTAssertEqual(shadow.y, 4)
        XCTAssertEqual(shadow.x, 0)
        XCTAssertEqual(shadow.opacity, 0.3)
        XCTAssertEqual(BoardColor(red: 1, green: 0, blue: 0).opacity, 1)
    }

    @MainActor
    func testFilesExistOnlyWithAStore() {
        XCTAssertNil(BoardSession().files, "der Demo-Modus hat keine")
        let store = temporaryStore(), id = UUID()
        XCTAssertEqual(BoardSession(store: store, key: id).files?.imageFile("h"), store.imageFile("h", for: id))
    }

    func testPayloadDefaults() {
        let rectangle = shape()
        XCTAssertFalse(rectangle.content.payload.keepsAspect)
        XCTAssertFalse(rectangle.content.payload.hidesFrameHandles)
        XCTAssertTrue(BoardContent.drawing(DrawingPayload(ink())).payload.keepsAspect)
        XCTAssertTrue(BoardContent.image(ImagePayload(hash: "h")).payload.keepsAspect)
        XCTAssertEqual(rectangle.content.payload.handles(of: rectangle, zoom: 1).map(\.id), ["radius"])
        XCTAssertTrue(BoardContent.text(TextPayload()).payload.handles(of: rectangle, zoom: 1).isEmpty)
    }

    func testRadiusHandleStaysWithinHalfTheShortSide() {
        var item = shape()
        let handle = item.content.payload.handles(of: item, zoom: 1)[0]
        handle.drag(&item, CGPoint(x: 400, y: 0))
        guard case .shape(let big) = item.content else { return XCTFail("keine Form") }
        XCTAssertEqual(big.cornerRadius, 25, "die halbe kurze Seite")
        handle.drag(&item, CGPoint(x: -400, y: 0))
        guard case .shape(let none) = item.content else { return XCTFail("keine Form") }
        XCTAssertEqual(none.cornerRadius, 0)
    }

    // MARK: Rückgängig

    func testHistoryWalksBothWaysAndANewChangeEndsRedo() {
        var history = BoardHistory()
        XCTAssertFalse(history.canUndo)
        XCTAssertNil(history.undo(from: Board()))
        XCTAssertNil(history.redo(from: Board()))
        let one = Board(items: [shape()]), two = Board(items: [shape(), shape()]), three = Board(items: [shape(), shape(), shape()])
        history.record(one)
        history.record(two)
        XCTAssertEqual(history.undo(from: three), two)
        XCTAssertTrue(history.canRedo)
        XCTAssertEqual(history.undo(from: two), one)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.redo(from: one), two)
        history.record(two)
        XCTAssertFalse(history.canRedo)
    }

    func testHistoryKeepsTheLimit() {
        var history = BoardHistory()
        for _ in 0..<(BoardHistory.limit + 5) { history.record(Board()) }
        XCTAssertEqual(history.past.count, BoardHistory.limit)
    }

    // MARK: Speicher

    func testStoreRoundTripsAndDeletes() async {
        let store = temporaryStore(), id = UUID()
        let board = Board(items: [shape(), BoardItem(id: UUID(), ink: ink())])
        store.save(board, for: id)
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id), board)
        XCTAssertNil(try store.load(nil), "je Chat eine eigene Tafel")
        store.delete(id)
        BoardStore.writes.sync {}
        XCTAssertNil(try store.load(id))
    }

    func testFilesAreProtectedLikeTheChats() async throws {
        let store = temporaryStore(), id = UUID()
        store.save(Board(items: [shape()]), for: id)
        BoardStore.writes.sync {}
        let file = store.folder.appending(path: id.uuidString).appending(path: "board.json")
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))
        // Der Simulator meldet den Schutz nicht immer, das Gerät schon: Wenn er da ist, ist es dieser.
        if let protection = attributes[.protectionKey] as? FileProtectionType {
            XCTAssertEqual(protection, .completeUntilFirstUserAuthentication)
        }
        XCTAssertEqual(BoardStore.schutz.rawValue & 0xf000_0000, Data.WritingOptions.completeFileProtectionUntilFirstUserAuthentication.rawValue, "Klasse C, unter Sperre lesbar")
    }

    /// Liegt die Datei, lässt sich aber nicht öffnen (Klasse B unter Sperre), entsteht keine leere Tafel, die die echte überschreibt.
    @MainActor func testAFileThatCannotBeOpenedIsNeverReplacedByAnEmptyBoard() async throws {
        let store = temporaryStore(), id = UUID()
        store.save(Board(items: [shape()]), for: id)
        BoardStore.writes.sync {}
        let file = store.folder.appending(path: id.uuidString).appending(path: "board.json")
        let before = try Data(contentsOf: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false)) }
        XCTAssertThrowsError(try store.load(id))
        XCTAssertNil(try store.load(UUID()), "eine fehlende Datei ist keine Tafel, kein Fehler")

        BoardStore.writes.sync {}
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path(percentEncoded: false))
        XCTAssertEqual(try Data(contentsOf: file), before, "die echte Tafel bleibt")
        XCTAssertEqual(try store.load(id)?.items.count, 1)
    }

    func testAnUnreadableFileIsSetAsideNotOverwritten() async throws {
        let store = temporaryStore()
        store.save(Board(), for: nil)
        BoardStore.writes.sync {}
        let folder = store.folder.appending(path: "new", directoryHint: .isDirectory)
        try Data("kaputt".utf8).write(to: folder.appending(path: "board.json"))
        XCTAssertNil(try store.load(nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        XCTAssertTrue(names.contains { $0.hasPrefix("board-unlesbar-") }, "\(names)")
    }

    func testImagesLieByHashAndOnlyOnce() async throws {
        let store = temporaryStore()
        let data = Data("bild".utf8)
        let hash = store.addImage(data, for: nil)
        XCTAssertEqual(hash, store.addImage(data, for: nil))
        BoardStore.writes.sync {}
        XCTAssertEqual(try Data(contentsOf: store.imageFile(hash, for: nil)), data)
        XCTAssertEqual(BoardFiles(store: store, key: nil).imageFile(hash), store.imageFile(hash, for: nil))
    }

    @MainActor
    func testEveryChangeReachesTheDiskAndAPreviewOnlyWhenItEnds() async {
        let store = temporaryStore(), id = UUID()
        let session = BoardSession(store: store, key: id)
        session.add(.shape(ShapePayload()), size: CGSize(width: 10, height: 10))
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id)?.items.count, 1)
        session.preview { $0.items[0].opacity = 0.5 }
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id)?.items[0].opacity, 1, "eine laufende Geste schreibt nicht")
        session.commit()
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id)?.items[0].opacity, 0.5)
        session.undo()
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id)?.items[0].opacity, 1, "Rückgängig auch")
        session.reset()
        BoardStore.writes.sync {}
        XCTAssertEqual(try store.load(id), Board(), "Tafel leeren leert auch die Platte, die Tafel selbst bleibt in der Bibliothek")
    }

    // MARK: Sitzung

    @MainActor
    func testChangeIsOneUndoStepAndNoChangeIsNone() {
        let session = BoardSession()
        session.change { _ in }
        XCTAssertFalse(session.canUndo)
        let id = session.add(.shape(ShapePayload()), size: CGSize(width: 10, height: 10))
        XCTAssertEqual(session.selection, [id])
        XCTAssertTrue(session.canUndo)
        session.undo()
        XCTAssertTrue(session.isEmpty)
        XCTAssertTrue(session.canRedo)
        XCTAssertTrue(session.selection.isEmpty, "Was weg ist, ist nicht gewählt")
        session.redo()
        XCTAssertEqual(session.board.items.count, 1)
    }

    @MainActor
    func testPreviewStartsFromTheStateBeforeTheGestureAndCounts() {
        let item = shape()
        let session = BoardSession(board: Board(items: [item]))
        session.select([item.id])
        session.previewMove(by: CGSize(width: 10, height: 0))
        session.previewMove(by: CGSize(width: 15, height: 0))
        XCTAssertEqual(session.board.items[0].center.x, 15, "nicht 25")
        session.commit()
        XCTAssertEqual(session.history.past.count, 1)
        session.undo()
        XCTAssertEqual(session.board.items[0].center.x, 0)
    }

    @MainActor
    func testCancelledPreviewLeavesNothing() {
        let item = shape()
        let session = BoardSession(board: Board(items: [item]))
        session.select([item.id])
        session.previewMove(by: CGSize(width: 10, height: 0))
        session.cancelPreview()
        XCTAssertEqual(session.board.items[0].center, .zero)
        XCTAssertFalse(session.canUndo)
        session.cancelPreview()
        session.commit()
        XCTAssertFalse(session.canUndo, "nichts offen, nichts zu tun")
    }

    @MainActor
    func testANewItemDoesNotLandExactlyOnAnother() {
        let session = BoardSession()
        session.add(.shape(ShapePayload()), size: CGSize(width: 10, height: 10))
        session.add(.shape(ShapePayload()), size: CGSize(width: 10, height: 10))
        XCTAssertNotEqual(session.board.items[0].center, session.board.items[1].center)
    }

    @MainActor
    func testTypingGrowsTheItemInTheSameUndoStepAndTheConnectorFollows() throws {
        let box = BoardItem(center: .zero, size: CGSize(width: 160, height: 60), content: .shape(ShapePayload(text: "A")))
        let other = shape(0, 1500)
        let link = BoardBlocks.link(box, other, .bottom, .top, line: BoardLineStyle())
        let session = BoardSession(board: Board(items: [box, other, link]))
        let long = String(repeating: "Leiterin Netzbetrieb Region Süd ", count: 3)
        session.beginEditing(box.id)
        session.previewEdit(box.id) { $0.content = .shape(ShapePayload(text: long)) }
        XCTAssertEqual(session.board.items[0].size.height, 60, "beim Tippen springt nichts")
        session.endEditing()
        let grown = session.board.items[0]
        XCTAssertGreaterThan(grown.size.height, 60)
        XCTAssertEqual(grown.center.y - grown.size.height / 2, -30, accuracy: 0.5, "die Oberkante bleibt")
        let line = session.board.items[2]
        XCTAssertEqual(line.center.y - line.size.height / 2, grown.center.y + grown.size.height / 2, accuracy: 1, "der Verbinder beginnt an der neuen Unterkante")
        XCTAssertEqual(session.history.past.count, 1)
        session.undo()
        XCTAssertEqual(session.board.items[0], box)
    }

    @MainActor
    func testGroupMembersAndUntouchedItemsDoNotGrow() {
        let long = String(repeating: "lang ", count: 80)
        var member = BoardItem(center: .zero, size: CGSize(width: 100, height: 40), content: .sticky(StickyPayload(text: long)))
        member.groupID = UUID()
        XCTAssertFalse(member.growToText())
        // Editor öffnen und schließen, ohne zu tippen: Eine von Hand klein gezogene Form bleibt klein.
        let small = BoardItem(center: .zero, size: CGSize(width: 100, height: 40), content: .shape(ShapePayload(text: long)))
        let session = BoardSession(board: Board(items: [small]))
        session.beginEditing(small.id)
        session.endEditing()
        XCTAssertEqual(session.board.items[0], small)
    }

    @MainActor
    func testTapSelectsAndClears() {
        let a = shape(0, 0), b = shape(0, 200)
        let session = BoardSession(board: Board(items: [a, b]))
        session.tap(at: .zero)
        XCTAssertEqual(session.selection, [a.id])
        session.tap(at: CGPoint(x: 0, y: 200))
        XCTAssertEqual(session.selection, [b.id])
        session.tap(at: CGPoint(x: 0, y: 900))
        XCTAssertTrue(session.selection.isEmpty)
    }

    @MainActor
    func testSelectingModeCollectsAndToggles() {
        let a = shape(0, 0), b = shape(0, 200)
        let session = BoardSession(board: Board(items: [a, b]))
        session.beginSelecting()
        session.tap(at: .zero)
        session.tap(at: CGPoint(x: 0, y: 200))
        XCTAssertEqual(session.selection, [a.id, b.id])
        session.tap(at: .zero)
        XCTAssertEqual(session.selection, [b.id])
        session.tap(at: CGPoint(x: 0, y: 900))
        XCTAssertEqual(session.selection, [b.id], "Daneben tippen räumt im Modus nichts ab")
        session.endSelecting()
        XCTAssertEqual(session.mode, .normal)
    }

    @MainActor
    func testSecondFingerAddsToWhatTheFirstHolds() {
        let a = shape(0, 0), b = shape(0, 200), c = shape(0, 400)
        let session = BoardSession(board: Board(items: [a, b, c]))
        session.tapWithSecondFinger(at: CGPoint(x: 0, y: 200), holding: .zero)
        XCTAssertEqual(session.selection, [a.id, b.id])
        session.tapWithSecondFinger(at: CGPoint(x: 0, y: 400), holding: .zero)
        XCTAssertEqual(session.selection, [a.id, b.id, c.id])
        session.tapWithSecondFinger(at: CGPoint(x: 0, y: 200), holding: .zero)
        XCTAssertEqual(session.selection, [a.id, c.id], "ein zweites Mal nimmt es wieder heraus")
        session.select([])
        session.tapWithSecondFinger(at: CGPoint(x: 0, y: 200), holding: CGPoint(x: 900, y: 900))
        XCTAssertTrue(session.selection.isEmpty, "Der erste Finger hält nichts")
    }

    @MainActor
    func testBandSelectsWhatItTouches() {
        let a = shape(0, 0), b = shape(0, 200), far = shape(0, 800)
        let session = BoardSession(board: Board(items: [a, b, far]))
        session.updateBand(from: CGPoint(x: -300, y: -100), to: CGPoint(x: 300, y: 300))
        XCTAssertNotNil(session.band)
        session.endBand()
        XCTAssertEqual(session.selection, [a.id, b.id])
        XCTAssertNil(session.band)
        // Im Modus kommt der Rahmen dazu, sonst ersetzt er.
        session.beginSelecting()
        session.updateBand(from: CGPoint(x: -300, y: 700), to: CGPoint(x: 300, y: 900))
        session.endBand()
        XCTAssertEqual(session.selection, [a.id, b.id, far.id])
        session.endSelecting()
        session.updateBand(from: CGPoint(x: -300, y: 700), to: CGPoint(x: 300, y: 900))
        session.endBand()
        XCTAssertEqual(session.selection, [far.id])
    }

    @MainActor
    func testGrabSelectsAndLockedStaysPut() {
        var locked = shape(0, 500)
        locked.locked = true
        let free = shape()
        let session = BoardSession(board: Board(items: [free, locked]))
        XCTAssertTrue(session.grab(at: .zero))
        XCTAssertEqual(session.selection, [free.id])
        XCTAssertFalse(session.grab(at: CGPoint(x: 0, y: 500)), "Ziehen schwenkt dort die Fläche")
        XCTAssertFalse(session.grab(at: CGPoint(x: 900, y: 900)))
    }

    @MainActor
    func testGroupMembersMoveTogether() {
        let a = shape(0, 0), b = shape(0, 200)
        let session = BoardSession(board: Board(items: [a, b, shape(0, 600)]))
        session.select([a.id, b.id])
        session.groupSelection()
        session.select([])
        XCTAssertTrue(session.grab(at: .zero))
        XCTAssertEqual(session.selection, [a.id, b.id])
        session.previewMove(by: CGSize(width: 0, height: 10))
        session.commit()
        XCTAssertEqual(session.board.items.map(\.center.y), [10, 210, 600])
        session.ungroupSelection()
        XCTAssertNil(session.board.items[0].groupID)
    }

    @MainActor
    func testSelectionFrameAndHandles() {
        let a = shape(0, 0, rotation: 0.3), b = shape(200, 0)
        let session = BoardSession(board: Board(items: [a, b]))
        XCTAssertNil(session.selectionFrame)
        XCTAssertTrue(session.frameHandles.isEmpty)
        session.select([a.id])
        XCTAssertEqual(session.selectionFrame, a.box)
        XCTAssertEqual(Set(session.frameHandles), [.rotate, .topLeft, .topRight, .bottomLeft, .bottomRight, .top, .bottom], "100 × 50: zu flach für Griffe links und rechts")
        session.select([a.id, b.id])
        XCTAssertEqual(session.selectionFrame?.rotation, 0)
        XCTAssertTrue(session.frameHandles.allSatisfy { $0.isCorner || $0 == .rotate }, "mehrere skalieren nur gleichmäßig")
        session.toggleLock()
        XCTAssertTrue(session.selection.isEmpty, "Gesperrtes verschmilzt mit der Fläche und ist nicht mehr gewählt")
        session.editingLocked = true
        session.select([a.id, b.id])
        XCTAssertTrue(session.hasLockedSelection)
        XCTAssertTrue(session.frameHandles.isEmpty, "Gesperrtes hat keine Griffe")
        XCTAssertTrue(session.payloadHandles.isEmpty)
        session.toggleLock()
        XCTAssertFalse(session.hasLockedSelection)
        XCTAssertFalse(session.frameHandles.isEmpty)
    }

    @MainActor
    func testPayloadHandlesOnlyOnLargeEnoughSingleItems() {
        var large = shape()
        large.size = CGSize(width: 200, height: 200)
        let small = shape(0, 500)
        let session = BoardSession(board: Board(items: [large, small]))
        session.select([small.id])
        XCTAssertTrue(session.payloadHandles.isEmpty)
        session.select([large.id])
        XCTAssertEqual(session.payloadHandles.map(\.label), ["Griff Eckenradius"])
        session.select([large.id, small.id])
        XCTAssertTrue(session.payloadHandles.isEmpty)
    }

    /// Griffe rechnen in der Ansicht. Eine Ansicht bei 200 %, die Mitte der Fläche liegt bei (100, 100).
    @MainActor
    private func zoomedSession(_ items: [BoardItem]) -> BoardSession {
        let session = BoardSession(board: Board(items: items))
        session.viewportChanged(zoom: 2, offset: CGPoint(x: 19_900, y: 19_900), size: CGSize(width: 466, height: 678))
        return session
    }

    @MainActor
    func testDraggingAHandleWorksInViewPointsAtAnyZoom() {
        let item = shape()
        let session = zoomedSession([item])
        session.select([item.id])
        // Die Ecke unten rechts: Tafel (50, 25), Ansicht (200, 150). 20 Fensterpunkte sind bei 200 % 10 auf der Tafel.
        let start = CGPoint(x: 210, y: 160)
        session.dragHandle(.bottomRight, start: start, location: CGPoint(x: 230, y: 160))
        XCTAssertEqual(session.board.items[0].size, CGSize(width: 110, height: 50), "der Griff springt nicht unter den Finger")
        XCTAssertEqual(session.board.items[0].center.x, 5, accuracy: 0.001)
        session.endHandleDrag()
        XCTAssertEqual(session.history.past.count, 1)
    }

    @MainActor
    func testDraggingTheRotateHandleTurnsOneItem() {
        let item = shape()
        let session = zoomedSession([item])
        session.select([item.id])
        let dot = BoardGeometry.handlePoints(.rotate, box: item.box, zoom: 2, offset: session.offset).dot
        session.dragHandle(.rotate, start: dot, location: CGPoint(x: 300, y: 100))
        XCTAssertEqual(session.board.items[0].rotation, .pi / 2, accuracy: 0.001)
        session.endHandleDrag()
    }

    @MainActor
    func testRotatingSeveralOrbitsTheCommonCenterAndShowsATurnedFrame() {
        let a = shape(-100, 0), b = shape(100, 0)
        let session = zoomedSession([a, b])
        session.select([a.id, b.id])
        let frame = session.selectionFrame!
        let dot = BoardGeometry.handlePoints(.rotate, box: frame, zoom: 2, offset: session.offset).dot
        session.dragHandle(.rotate, start: dot, location: CGPoint(x: 300, y: 100))
        XCTAssertEqual(session.board.items[0].center.y, -100, accuracy: 0.01)
        XCTAssertEqual(session.board.items[1].center.y, 100, accuracy: 0.01)
        XCTAssertEqual(session.board.items[0].rotation, .pi / 2, accuracy: 0.001)
        XCTAssertEqual(session.selectionFrame?.rotation ?? 0, .pi / 2, accuracy: 0.001)
        session.endHandleDrag()
        XCTAssertEqual(session.selectionFrame?.rotation, 0, "danach wieder achsparallel")
    }

    @MainActor
    func testScalingSeveralKeepsTheOppositeCorner() {
        let a = shape(-100, 0), b = shape(100, 0)
        let session = zoomedSession([a, b])
        session.select([a.id, b.id])
        let frame = session.selectionFrame!
        let corner = BoardGeometry.handlePoints(.bottomRight, box: frame, zoom: 2, offset: session.offset).dot
        // Der Rahmen ist 300 breit: 600 Fensterpunkte verdoppeln ihn.
        session.dragHandle(.bottomRight, start: corner, location: CGPoint(x: corner.x + 600, y: corner.y))
        XCTAssertEqual(session.board.items[0].size.width, 200, accuracy: 0.01)
        XCTAssertEqual(session.board.items[1].center.x, 350, accuracy: 0.01, "oben links des Rahmens (-150) bleibt stehen")
        session.endHandleDrag()
    }

    @MainActor
    func testPayloadHandleChangesThroughThePreview() {
        var item = shape()
        item.size = CGSize(width: 200, height: 200)
        let session = zoomedSession([item])
        session.select([item.id])
        let handle = session.payloadHandles[0]
        // Der Griff sitzt 30 Fensterpunkte innen, bei 200 % also 15 Tafelpunkte, plus Radius.
        session.dragPayloadHandle(handle, location: CGPoint(x: 100 + 2 * (-100 + 15 + 25), y: 100))
        guard case .shape(let payload) = session.board.items[0].content else { return XCTFail("keine Form") }
        XCTAssertEqual(payload.cornerRadius ?? 0, 25, accuracy: 0.01)
        session.endHandleDrag()
        XCTAssertTrue(session.canUndo)
    }

    @MainActor
    func testEditingCommands() {
        let a = shape(0, 0), b = shape(0, 200)
        let session = BoardSession(board: Board(items: [a, b]))
        session.select([a.id])
        session.selectionToFront()
        XCTAssertEqual(session.board.items.map(\.id), [b.id, a.id])
        session.selectionToBack()
        XCTAssertEqual(session.board.items.map(\.id), [a.id, b.id])
        session.duplicateSelection()
        XCTAssertEqual(session.board.items.count, 3)
        XCTAssertEqual(session.board.items[2].center, CGPoint(x: 24, y: 24))
        XCTAssertFalse(session.selection.contains(a.id), "die Kopie ist gewählt")
        session.deleteSelection()
        XCTAssertEqual(session.board.items.count, 2)
        session.selectAll()
        XCTAssertEqual(session.selection.count, 2)
    }

    @MainActor
    func testCopyAndPasteLandInTheMiddleOfTheView() {
        let a = shape(500, 500)
        let session = BoardSession(board: Board(items: [a]))
        session.viewportChanged(zoom: 1, offset: CGPoint(x: 9000, y: 9000), size: CGSize(width: 100, height: 100))
        session.select([a.id])
        BoardSession.clipboard = []
        XCTAssertFalse(BoardSession(board: Board()).canPaste)
        session.copySelection()
        XCTAssertTrue(session.canPaste, "die Taste geht sofort an")
        session.paste()
        XCTAssertEqual(session.board.items.count, 2)
        XCTAssertEqual(session.board.items[1].center, CGPoint(x: -950, y: -950))
        XCTAssertEqual(session.selection, [session.board.items[1].id])
        BoardSession.clipboard = []
        session.paste()
        XCTAssertEqual(session.board.items.count, 2, "ohne Kopie nichts")
    }

    @MainActor
    func testTextEditingIsOneUndoStep() {
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload(text: "a")))
        let session = BoardSession(board: Board(items: [item]))
        session.doubleTap(at: .zero)
        XCTAssertEqual(session.editingID, item.id)
        XCTAssertTrue(session.frameHandles.isEmpty, "keine Griffe, solange getippt wird")
        session.previewEdit(item.id) { $0.content = .text(TextPayload(text: "ab")) }
        session.previewEdit(item.id) { $0.content = .text(TextPayload(text: "abc")) }
        session.endEditing()
        XCTAssertNil(session.editingID)
        XCTAssertEqual(session.history.past.count, 1)
        session.undo()
        guard case .text(let payload) = session.board.items[0].content else { return XCTFail("kein Text") }
        XCTAssertEqual(payload.text, "a")
    }

    @MainActor
    func testATapElsewhereEndsTheEditing() {
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .sticky(StickyPayload(text: "a")))
        let session = BoardSession(board: Board(items: [item]))
        session.beginEditing(item.id)
        session.tap(at: CGPoint(x: 900, y: 900))
        XCTAssertNil(session.editingID)
        session.beginEditing(item.id)
        session.deleteSelection()
        XCTAssertNil(session.editingID, "Was weg ist, wird nicht mehr bearbeitet")
    }

    @MainActor
    func testDoubleTapOnALockedItemOrNothingDoesNothing() {
        var locked = shape()
        locked.locked = true
        let session = BoardSession(board: Board(items: [locked]))
        session.doubleTap(at: .zero)
        session.doubleTap(at: CGPoint(x: 900, y: 900))
        XCTAssertNil(session.editingID)
        XCTAssertEqual(session.mode, .normal)
    }

    // MARK: Zeichnen

    @MainActor
    func testStrokesBecomeOneItemThatWalksBackStrokeByStroke() {
        let session = BoardSession()
        session.beginDrawing()
        XCTAssertEqual(session.mode, .drawing)
        var drawing = ink()
        session.inkChanged(drawing)
        XCTAssertEqual(session.board.items.count, 1)
        drawing.strokes.append(stroke(BoardGeometry.surface(CGPoint(x: 0, y: 100)), BoardGeometry.surface(CGPoint(x: 90, y: 100))))
        session.inkChanged(drawing)
        XCTAssertEqual(session.board.items.count, 1, "alle Striche bleiben ein Objekt")
        XCTAssertEqual(session.ink.strokes.count, 2)
        XCTAssertTrue(session.visibleItems.isEmpty, "Im Zeichnen zeigt der Canvas die Striche, das Papier nicht")
        session.undo()
        XCTAssertEqual(session.ink.strokes.count, 1)
        session.undo()
        XCTAssertTrue(session.isEmpty)
        XCTAssertEqual(session.ink.strokes.count, 0)
        session.redo()
        session.redo()
        XCTAssertEqual(session.ink.strokes.count, 2)
    }

    @MainActor
    func testTheItemLiesWhereTheStrokesLay() {
        let session = BoardSession()
        session.viewportChanged(zoom: 1, offset: .zero, size: CGSize(width: 100, height: 100))
        session.beginDrawing()
        let drawing = ink(200, 300)
        session.inkChanged(drawing)
        session.endDrawing()
        let item = session.board.items[0]
        XCTAssertEqual(item.size, drawing.bounds.size)
        XCTAssertEqual(item.center.x, drawing.bounds.midX - BoardGeometry.side / 2, accuracy: 0.001)
        XCTAssertEqual(item.center.y, drawing.bounds.midY - BoardGeometry.side / 2, accuracy: 0.001)
        XCTAssertEqual(session.mode, .normal)
        XCTAssertNil(session.inkID)
    }

    /// Schließen oder Übernehmen mitten im Zeichnen oder Tippen: Nichts geht verloren, die Tafel öffnet sich wieder normal.
    @MainActor
    func testSettleFinishesWhatIsRunning() {
        let session = BoardSession()
        session.beginDrawing()
        session.inkChanged(ink())
        session.settle()
        XCTAssertEqual(session.mode, .normal)
        XCTAssertNil(session.inkID)
        XCTAssertEqual(session.board.items.count, 1)
        let item = BoardItem(center: .zero, size: CGSize(width: 10, height: 10), content: .text(TextPayload(text: "a")))
        session.change { $0.items.append(item) }
        session.beginEditing(item.id)
        session.previewEdit(item.id) { $0.content = .text(TextPayload(text: "ab")) }
        let steps = session.history.past.count
        session.settle()
        XCTAssertNil(session.editingID)
        XCTAssertEqual(session.history.past.count, steps + 1, "das Tippen ist jetzt ein Schritt")
        session.beginSelecting()
        session.settle()
        XCTAssertEqual(session.mode, .normal)
    }

    @MainActor
    func testErasingEverythingRemovesTheItem() {
        let session = BoardSession()
        session.beginDrawing()
        session.inkChanged(ink())
        session.inkChanged(PKDrawing())
        XCTAssertTrue(session.isEmpty)
    }

    @MainActor
    func testInkOutsideDrawingIsIgnored() {
        let session = BoardSession()
        session.inkChanged(ink())
        XCTAssertTrue(session.isEmpty)
    }

    /// Doppeltipp: Die Striche kommen dorthin zurück, wohin das Objekt inzwischen gewandert ist.
    @MainActor
    func testReopeningAMovedItemPutsTheStrokesWhereItIs() {
        let drawing = ink()
        let id = UUID()
        var item = BoardItem(id: id, ink: drawing)
        let session = BoardSession(board: Board(items: [item]))
        item.center.x += 300
        item.center.y -= 100
        session.edit(id) { $0 = item }
        session.doubleTap(at: item.center)
        XCTAssertEqual(session.mode, .drawing)
        XCTAssertEqual(session.inkID, id)
        let placed = session.ink.bounds
        XCTAssertEqual(placed.midX, drawing.bounds.midX + 300, accuracy: 0.5)
        XCTAssertEqual(placed.midY, drawing.bounds.midY - 100, accuracy: 0.5)
        XCTAssertEqual(placed.width, drawing.bounds.width, accuracy: 0.5)
    }

    @MainActor
    func testScaledAndTurnedInkStaysInItsFrame() {
        let drawing = ink()
        var item = BoardItem(id: UUID(), ink: drawing)
        item.size = CGSize(width: item.size.width * 2, height: item.size.height * 2)
        item.rotation = .pi / 2
        let placed = item.inkOnCanvas!.bounds
        XCTAssertEqual(placed.width, drawing.bounds.height * 2, accuracy: 2, "gedreht tauschen die Seiten")
        XCTAssertEqual(placed.midX, BoardGeometry.surface(item.center).x, accuracy: 1)
    }

    @MainActor
    func testAPlainDrawingKeepsItsStrokesWhenPlaced() {
        let drawing = ink(10, 20)
        let item = BoardItem(id: UUID(), ink: drawing)
        XCTAssertEqual(item.inkOnCanvas?.strokes.count, drawing.strokes.count)
        XCTAssertEqual(item.inkOnCanvas!.bounds.midX, drawing.bounds.midX, accuracy: 0.01)
        XCTAssertNil(shape().inkOnCanvas)
    }

    // MARK: Zusammenführen und Trennen

    /// Zusammengeführt bleibt jeder Strich, wo er war, auch aus einer gedrehten Zeichnung. Getrennt kommt jedes Teil an seinen Platz zurück.
    @MainActor
    func testMergedDrawingsKeepEveryStrokeWhereItLayAndSplitBackApart() throws {
        var left = BoardItem(id: UUID(), ink: ink(-300, 0))
        if case .drawing(var payload) = left.content { payload.recognizedText = "Hallo"; left.content = .drawing(payload) }
        var right = BoardItem(id: UUID(), ink: ink(300, 0))
        right.rotation = .pi / 2
        right.groupID = UUID()
        let shownLeft = try XCTUnwrap(left.inkOnCanvas?.bounds), shownRight = try XCTUnwrap(right.inkOnCanvas?.bounds)

        let merged = try XCTUnwrap(DrawingPayload.merged([left, shape(), right]))
        XCTAssertEqual(merged.id, right.id, "die oberste gibt die Id, Linien bleiben an ihr")
        XCTAssertEqual(merged.groupID, right.groupID)
        XCTAssertEqual(merged.rotation, 0, "die Drehung steckt jetzt in den Strichen")
        let all = try XCTUnwrap(merged.inkOnCanvas)
        XCTAssertEqual(all.strokes.count, 2)
        XCTAssertEqual(all.bounds.minX, shownLeft.minX, accuracy: 1)
        XCTAssertEqual(all.bounds.maxX, shownRight.maxX, accuracy: 1)
        guard case .drawing(let payload) = merged.content else { return XCTFail("keine Zeichnung") }
        XCTAssertNil(payload.recognizedText, "die Erkennung läuft für das Ganze neu")

        let parts = DrawingPayload.parts(of: merged)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts.map(\.groupID), [right.groupID, right.groupID])
        XCTAssertEqual(try XCTUnwrap(parts[0].inkOnCanvas).bounds.midX, shownLeft.midX, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(parts[1].inkOnCanvas).bounds.midY, shownRight.midY, accuracy: 1)
        XCTAssertNotEqual(parts[0].id, merged.id)

        XCTAssertTrue(DrawingPayload.parts(of: left).isEmpty, "ein Strich ist ein Teil")
        XCTAssertNil(DrawingPayload.merged([left, shape()]), "erst ab zwei Zeichnungen")
    }

    /// A berührt B, B berührt C, A und C liegen weit auseinander: ein Teil, auch wenn B als Letzter kommt. D liegt für sich.
    func testStrokesThatTouchStayTogetherAlsoThroughAThird() {
        let a = stroke(CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0))
        let b = stroke(CGPoint(x: 90, y: -10), CGPoint(x: 200, y: 10))
        let c = stroke(CGPoint(x: 195, y: 0), CGPoint(x: 300, y: 0))
        let d = stroke(CGPoint(x: 600, y: 0), CGPoint(x: 700, y: 0))
        let groups = DrawingPayload.groups([a, c, d, b])
        XCTAssertEqual(groups.map(\.count), [3, 1])
        XCTAssertEqual(groups[1].first?.renderBounds, d.renderBounds)
        // Buchstaben mit kleiner Lücke bleiben beisammen, eine Skizze weiter weg ist ein eigenes Teil.
        let near = stroke(CGPoint(x: 110, y: 0), CGPoint(x: 150, y: 0)), far = stroke(CGPoint(x: 160, y: 0), CGPoint(x: 200, y: 0))
        XCTAssertEqual(DrawingPayload.groups([a, near]).count, 1)
        XCTAssertEqual(DrawingPayload.groups([a, far]).count, 2)
        XCTAssertTrue(DrawingPayload.groups([]).isEmpty)
    }

    // MARK: Ansicht

    @MainActor
    func testThePaperOnlyCarriesWhatIsNearTheView() {
        let near = shape(0, 0), beside = shape(600, 0), far = shape(5000, 5000)
        let session = BoardSession(board: Board(items: [near, beside, far]))
        let size = CGSize(width: 466, height: 678)
        session.viewportChanged(zoom: 1, offset: BoardGeometry.offset(center: .zero, zoom: 1, size: size), size: size)
        XCTAssertEqual(session.visibleItems.map(\.id), [near.id, beside.id], "ein Bildschirm Rand, nicht die ganze Tafel")
        session.viewportChanged(zoom: 1, offset: BoardGeometry.offset(center: CGPoint(x: 5000, y: 5000), zoom: 1, size: size), size: size)
        XCTAssertEqual(session.visibleItems.map(\.id), [far.id])
        // Weit herausgezoomt liegen alle in der Ansicht, hineinzoomen lässt das Papier wieder schrumpfen.
        session.viewportChanged(zoom: 0.1, offset: BoardGeometry.offset(center: CGPoint(x: 2500, y: 2500), zoom: 0.1, size: size), size: size)
        XCTAssertEqual(session.visibleItems.count, 3)
        session.viewportChanged(zoom: 1, offset: BoardGeometry.offset(center: .zero, zoom: 1, size: size), size: size)
        XCTAssertEqual(session.visibleItems.map(\.id), [near.id, beside.id])
    }

    @MainActor
    func testRasterFollowsTheZoomOnlyAtTheEndOfTheGesture() {
        let session = BoardSession()
        session.viewportChanged(zoom: 3.4, offset: .zero, size: CGSize(width: 100, height: 100))
        XCTAssertEqual(session.raster, 1)
        session.zoomEnded()
        XCTAssertEqual(session.raster, 4)
    }

    @MainActor
    func testSpokenState() {
        var item = shape(12, 34, rotation: .pi / 2)
        item.locked = true
        let session = BoardSession(board: Board(items: [item, shape()]))
        XCTAssertEqual(session.spokenState, "Zoom 100 %, 2 Objekte, 1 gesperrt")
        session.editingLocked = true
        session.select([item.id])
        XCTAssertEqual(session.spokenState, "Zoom 100 %, 2 Objekte, 1 gesperrt, Gesperrte bearbeiten, Rechteck gewählt, Mitte 12 und 34, 100 mal 50 Punkte, 90 Grad, gesperrt")
        session.selectAll()
        XCTAssertTrue(session.spokenState.hasSuffix("2 gewählt"))
        session.editingLocked = false
        session.beginDrawing()
        XCTAssertTrue(session.spokenState.contains("Zeichnen"))
        session.endDrawing()
        session.beginSelecting()
        XCTAssertTrue(session.spokenState.contains("Objekte auswählen"))
        XCTAssertEqual(BoardSession(board: Board(items: [shape()])).spokenState, "Zoom 100 %, 1 Objekt")
    }

    @MainActor
    func testSheets() {
        let session = BoardSession()
        session.present("x") { EmptyView() }
        XCTAssertEqual(session.sheet?.id, "x")
        session.dismissSheet()
        XCTAssertNil(session.sheet)
    }

    // MARK: Text ans Modell

    @MainActor
    func testTextListsObjectsFromTopToBottomAndCountsTheSame() {
        let board = Board(items: [shape(0, 300), shape(0, 500), shape(0, 100, .oval, text: "Start"), BoardItem(id: UUID(), ink: ink(0, 700))])
        XCTAssertEqual(BoardOutput.text(board), """
        Auf der Tafel, von oben nach unten:
        - Oval „Start“
        - Rechteck, 2-mal
        - Zeichnung
        """)
    }

    @MainActor
    func testTextNamesConnectionsAndWritesTablesAsMarkdown() {
        let from = shape(0, 0, text: "Antrag"), to = shape(0, 200, .oval, text: "Bescheid")
        let line = BoardItem(center: CGPoint(x: 0, y: 100), size: CGSize(width: 10, height: 100), content: .line(LinePayload(startItem: from.id, endItem: to.id)))
        let loose = BoardItem(center: CGPoint(x: 0, y: 150), size: CGSize(width: 10, height: 10), content: .line(LinePayload()))
        let table = BoardItem(center: CGPoint(x: 0, y: 400), size: CGSize(width: 100, height: 100), content: .table(TablePayload(rows: [["A", "B"], ["1", "2"]])))
        XCTAssertEqual(BoardOutput.text(Board(items: [from, to, line, loose, table])), """
        Auf der Tafel, von oben nach unten:
        - Rechteck „Antrag“
        - Linie
        - Oval „Bescheid“

        Verbindungen:
        - Rechteck „Antrag“ → Oval „Bescheid“

        | A | B |
        | --- | --- |
        | 1 | 2 |
        """)
    }

    @MainActor
    func testTextOfEveryPayloadSeam() {
        func text(_ content: BoardContent) -> String { BoardOutput.text(Board(items: [BoardItem(center: .zero, size: CGSize(width: 1, height: 1), content: content)])) }
        XCTAssertTrue(text(.text(TextPayload(text: "Hallo"))).contains("Text „Hallo“"))
        XCTAssertEqual(text(.text(TextPayload())), "", "leerer Text sagt nichts")
        XCTAssertTrue(text(.sticky(StickyPayload(text: "Merken"))).contains("Notiz „Merken“"))
        XCTAssertTrue(text(.sticky(StickyPayload())).contains("Notiz"))
        XCTAssertTrue(text(.symbol(SymbolPayload(systemName: "star"))).contains("Symbol"))
        XCTAssertTrue(text(.image(ImagePayload(hash: "h"))).contains("Bild"))
        XCTAssertTrue(text(.image(ImagePayload(hash: "h", caption: "Plan"))).contains("Bild „Plan“"))
        XCTAssertTrue(text(.card(CardPayload(title: "a.mp4"))).contains("Datei „a.mp4“"))
        XCTAssertTrue(text(.table(TablePayload())).contains("Tabelle"), "eine leere Tabelle ist kein Markdown")
    }

    @MainActor
    func testAnEmptyBoardGivesNoTextAndNoPicture() {
        XCTAssertEqual(BoardOutput.text(Board()), "")
        XCTAssertNil(BoardOutput.jpeg(Board(), displayScale: 3))
    }

    @MainActor
    func testTheTextNamesWhatLiesOnTheBoard() {
        XCTAssertEqual(BoardOutput.text(Board(items: [shape()])), "Auf der Tafel, von oben nach unten:\n- Rechteck")
        XCTAssertEqual(BoardOutput.text(Board(items: [BoardItem(center: .zero, size: CGSize(width: 50, height: 50), content: .text(TextPayload()))])), "", "leerer Text hat keine Worte")
    }

    // MARK: Fläche

    /// Beim Drehen baut SwiftUI die Fläche neu. Der neue Controller zeigt, was in der Sitzung liegt, an derselben Stelle.
    @MainActor
    func testARebuiltSurfaceShowsTheSameState() {
        let session = BoardSession(board: Board(items: [shape()]))
        let first = BoardController(session: session)
        first.loadViewIfNeeded()
        first.view.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        first.view.layoutIfNeeded()
        XCTAssertEqual(first.canvas.zoomScale, 1, "eine kleine Tafel erscheint in voller Größe")
        first.setZoom(2)
        let center = session.center
        let second = BoardController(session: session)
        second.loadViewIfNeeded()
        second.view.frame = CGRect(x: 0, y: 0, width: 678, height: 466)
        second.view.layoutIfNeeded()
        XCTAssertEqual(second.canvas.zoomScale, 2)
        XCTAssertEqual(session.center?.x ?? 0, center?.x ?? 1, accuracy: 0.5)
        XCTAssertEqual(session.center?.y ?? 0, center?.y ?? 1, accuracy: 0.5)
        XCTAssertTrue(session.controller === second)
    }

    @MainActor
    func testARebuiltSurfaceInDrawingShowsTheStrokes() {
        let session = BoardSession()
        session.beginDrawing()
        session.inkChanged(ink())
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.canvas.drawing.strokes.count, 1)
        XCTAssertTrue(controller.canvas.isDrawingEnabled)
    }

    @MainActor
    func testATurnKeepsTheSameSpotInTheMiddle() {
        let session = BoardSession(board: Board(items: [shape(300, 200)]))
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        controller.view.layoutIfNeeded()
        let center = session.center
        controller.view.frame = CGRect(x: 0, y: 0, width: 678, height: 466)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(session.center?.x ?? 0, center?.x ?? 1, accuracy: 0.5)
        XCTAssertEqual(session.center?.y ?? 0, center?.y ?? 1, accuracy: 0.5)
        XCTAssertEqual(session.viewSize, CGSize(width: 678, height: 466))
    }

    @MainActor
    func testShowAllAndPresetZoom() {
        let session = BoardSession(board: Board(items: [shape(-1000, 0), shape(1000, 0)]))
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        controller.view.layoutIfNeeded()
        XCTAssertLessThan(session.zoom, 0.25, "die erste Anzeige zeigt alles")
        session.setZoom(1)
        XCTAssertEqual(session.zoom, 1)
        session.showAll()
        XCTAssertLessThan(session.zoom, 0.25)
        let visible = BoardGeometry.visibleRect(zoom: session.zoom, offset: session.offset, size: session.viewSize)
        XCTAssertTrue(visible.contains(CGPoint(x: -1000, y: 0)) && visible.contains(CGPoint(x: 1000, y: 0)))
        XCTAssertEqual(session.raster, 0.25)
    }

    @MainActor
    func testInputFollowsTheMode() {
        let session = BoardSession()
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        XCTAssertFalse(controller.canvas.isDrawingEnabled, "außerhalb des Zeichnens wählen und verschieben Pencil und Finger gleich")
        XCTAssertEqual(controller.canvas.minimumZoomScale, 0.1)
        XCTAssertEqual(controller.canvas.maximumZoomScale, 4)
        XCTAssertEqual(controller.canvas.backgroundColor, .clear, "sonst deckt der Canvas das Papier zu")
        XCTAssertEqual(controller.canvas.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(controller.canvas.accessibilityLabel, "Tafel")
        session.beginDrawing()
        XCTAssertTrue(controller.canvas.isDrawingEnabled)
        XCTAssertEqual(controller.canvas.drawingPolicy, .pencilOnly)
        XCTAssertEqual(controller.canvas.panGestureRecognizer.minimumNumberOfTouches, 1, "der Finger schwenkt")
        session.fingerDraws = true
        XCTAssertEqual(controller.canvas.drawingPolicy, .anyInput)
        XCTAssertEqual(controller.canvas.panGestureRecognizer.minimumNumberOfTouches, 2, "zwei Finger schwenken")
        session.endDrawing()
        XCTAssertFalse(controller.canvas.isDrawingEnabled)
        XCTAssertEqual(controller.canvas.panGestureRecognizer.minimumNumberOfTouches, 1)
    }

    @MainActor
    func testEveryStrokeFromTheCanvasReachesTheBoardAndAnEchoDoesNot() {
        let session = BoardSession()
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        session.beginDrawing()
        let drawing = ink()
        controller.canvas.drawing = drawing
        controller.canvasViewDrawingDidChange(controller.canvas)
        XCTAssertEqual(session.board.items.count, 1)
        XCTAssertEqual(session.history.past.count, 1)
        controller.canvasViewDrawingDidChange(controller.canvas)
        XCTAssertEqual(session.history.past.count, 1, "dieselben Striche sind kein neuer Schritt")
        session.undo()
        XCTAssertEqual(controller.canvas.drawing.strokes.count, 0, "Rückgängig zeigt sich auf dem Canvas")
        controller.canvasViewDrawingDidChange(controller.canvas)
        XCTAssertEqual(session.history.past.count, 0, "das Echo des Canvas ändert nichts")
    }

    @MainActor
    func testTheLastStrokeIsTakenWhenDrawingEnds() {
        let session = BoardSession()
        let controller = BoardController(session: session)
        controller.loadViewIfNeeded()
        session.beginDrawing()
        controller.canvas.drawing = ink()
        session.endDrawing()
        XCTAssertEqual(session.board.items.count, 1, "auch ohne Meldung des Canvas")
        XCTAssertEqual(controller.canvas.drawing.strokes.count, 0, "die Striche zeigt jetzt das Papier")
    }
}
