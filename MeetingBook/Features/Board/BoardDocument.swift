import PencilKit
import SwiftUI
import MeetingBookCore

/// A board as one picture: the rendering a page can show, and inside BoardPNG's chunks the board with every picture and file it refers to.
/// Format 2: `mbBd` holds `{"format":2,"board":…,"parts":[{"hash":…,"size":…}]}` and `mbBf` the raw bytes of those files in that order.
/// Format 1, still read: `{"format":1,"board":…,"files":{hash: base64}}` and no `mbBf`.
enum BoardDocument {
    static let format=2
    private struct Part: Codable { var hash: String;var size: Int }
    /// `paper` names the page colour the picture was rendered on. A board of an older build names none.
    private struct Envelope: Codable { var format: Int;var board: Board;var files: [String:Data]?;var parts: [Part]?;var paper: String? }
    /// A colour as its picture carries it, for telling whether a picture still matches its page.
    static func hex(_ color: UIColor) -> String {
        var r: CGFloat=0,g: CGFloat=0,b: CGFloat=0;color.getRed(&r,green:&g,blue:&b,alpha:nil)
        return String(format:"%02X%02X%02X",Int((r*255).rounded()),Int((g*255).rounded()),Int((b*255).rounded()))
    }
    enum Failure: LocalizedError {
        case tooLarge,unwritten
        var errorDescription: String? {
            switch self {
            case .tooLarge: String(localized:"The board is too large to save. Remove pictures or files, then close it again.")
            case .unwritten: String(localized:"The board could not be saved. It stays open so nothing is lost.")
            }
        }
    }

    /// Throws when the board with its files does not fit BoardPNG's limit or the written bytes do not read back. A file the working folder
    /// lacks stays out of the document; its item shows the placeholder, and the rest of the board is saved.
    /// `aspect` is the width over the height of the picture on its page, so the page never stretches the rendering.
    @MainActor static func write(_ board: Board,files: BoardFiles,aspect: CGFloat?=nil,paper: UIColor = .white) throws -> Data {
        BoardStore.writes.sync {}
        var parts: [Part]=[],stored: [Data]=[]
        for hash in Set(board.items.flatMap(\.content.fileHashes)).sorted() {
            guard let data=try? Data(contentsOf:files.imageFile(hash)) else {continue}
            parts.append(Part(hash:hash,size:data.count));stored.append(data)
        }
        guard let payload=try? JSONEncoder().encode(Envelope(format:format,board:board,parts:parts,paper:hex(paper))),payload.count<=BoardPNG.payloadLimit else {throw Failure.tooLarge}
        // Files take most of the room, so a smaller picture is the way to fit before refusing.
        for edge in [2160,1080,540] {
            guard let picture=picture(board,files:files,maxEdge:edge,aspect:aspect,paper:paper) else {throw Failure.unwritten}
            guard let document=try? BoardPNG.write(png:picture,format:format,payload:payload,files:stored) else {continue}
            guard read(document) != nil else {throw Failure.unwritten}
            return document
        }
        throw Failure.tooLarge
    }
    /// The board and its files by hash; nil for a plain picture, a newer format or any damage.
    /// A hash becomes a file name in the working folder, so every hash has to be a SHA-256 in hex and every file has to match its hash.
    /// Ink this system cannot read would show as an empty drawing and be saved empty, so such a board does not open at all.
    static func read(_ png: Data) -> (board: Board,files: [String:Data],paper: String?)? {
        guard let stored=BoardPNG.format(in:png),(1...format).contains(stored),let payload=BoardPNG.payload(in:png),(try? ImportValidation.validateJSON(payload)) != nil,
              let envelope=try? JSONDecoder().decode(Envelope.self,from:payload),envelope.format == stored else {return nil}
        var files=envelope.files ?? [:]
        if stored == 1 {
            guard envelope.files != nil,envelope.parts == nil,BoardPNG.payload(in:png,type:"mbBf") == nil else {return nil}
        } else {
            guard envelope.files == nil,let parts=envelope.parts else {return nil}
            let bytes=BoardPNG.payload(in:png,type:"mbBf") ?? Data()
            var offset=bytes.startIndex
            for part in parts {
                guard part.size>=0,part.size<=bytes.endIndex-offset,files[part.hash] == nil else {return nil}
                files[part.hash]=Data(bytes[offset..<offset+part.size]);offset+=part.size
            }
            guard offset == bytes.endIndex else {return nil}
        }
        guard envelope.board.items.allSatisfy({ $0.content.fileHashes.allSatisfy(PageContent.isHash) }),
              files.allSatisfy({ PageContent.isHash($0.key) && AssetStore.hash($0.value) == $0.key }),
              envelope.board.items.allSatisfy({ if case .drawing(let ink)=$0.content { (try? PKDrawing(data:ink.data)) != nil } else { true } }),
              envelope.board.items.allSatisfy({ $0.size.width>=0 && $0.size.height>=0 }),
              let tree=(try? JSONSerialization.jsonObject(with:payload)) as? [String:Any],let board=tree["board"],sane(board) else {return nil}
        return (envelope.board,files,envelope.paper)
    }
    /// Layout and drawing get only finite numbers within twice the surface. A comment's date is the one number that is no geometry.
    private static func sane(_ value: Any,key: String?=nil) -> Bool {
        switch value {
        case let number as NSNumber: number.doubleValue.isFinite && abs(number.doubleValue)<=(key == "date" ? 1e10 : BoardGeometry.side*2)
        case let object as [String:Any]: object.allSatisfy { sane($0.value,key:$0.key) }
        case let array as [Any]: array.allSatisfy { sane($0) }
        default: true
        }
    }
    /// The board on the colour of its page, at most 2160 px on the longer edge so the page decodes no more than three times its width, widened to `aspect` around its middle.
    /// A thin grey edge shows where it ends on a page without ruling; an empty board shows a sign of what it is.
    @MainActor static func picture(_ board: Board,files: BoardFiles?,maxEdge: Int=2160,aspect: CGFloat?=nil,paper: UIColor = .white) -> Data? {
        var area=BoardGeometry.contentArea(board.items.map(\.box),margin:BoardOutput.margin) ?? CGRect(x:-280,y:-200,width:560,height:400)
        if let aspect,aspect>0 {
            let size=area.width/area.height<aspect ? CGSize(width:area.height*aspect,height:area.height) : CGSize(width:area.width,height:area.width/aspect)
            area=CGRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
        }
        let scale=BoardGeometry.renderScale(area.size,displayScale:2,maxEdge:maxEdge),edge=max(area.width,area.height)
        let renderer=ImageRenderer(content:BoardPicture(items:board.items,area:area,scale:scale,files:files,paper:Color(uiColor:paper))
            .overlay {if board.items.isEmpty {Image(systemName:"rectangle.on.rectangle.angled").font(.system(size:edge/8)).foregroundStyle(.gray.opacity(0.4))}}
            .border(Color.gray.opacity(0.5),width:edge/280))
        renderer.proposedSize=ProposedViewSize(area.size);renderer.scale=scale
        return renderer.cgImage.flatMap { try? BoardPNG.cleanPNG($0) }
    }
}

extension BoardContent {
    /// The hashes of the pictures and files this item refers to in the working folder.
    var fileHashes: [String] {
        switch self {
        case .image(let payload): [payload.hash]+(payload.file.map {[$0]} ?? [])
        case .card(let payload): payload.hash.map {[$0]} ?? []
        default: []
        }
    }
}

#if DEBUG
/// For UI tests only: `MEETINGBOOK_TEST_BOARD=1` opens a board full screen over the book; any other value only adds the board's fingerprint for the tests. It lives in a temporary folder named after the
/// test library and is written as one document on close; the next launch unpacks it into an empty working folder and opens it again.
struct BoardDebugEntry: ViewModifier {
    @State private var session: BoardSession?
    @State private var failure: String?
    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented:Binding(get:{session != nil},set:{if !$0 {session=nil}})) {
                if let session {
                    BoardView(session:session) {close(session)}
                        .alert("Nicht gesichert",isPresented:Binding(get:{failure != nil},set:{if !$0 {failure=nil}})) {Button("OK",role:.cancel) {}} message: {Text(failure ?? "")}
                }
            }
            .task {open()}
    }
    private static var folder: URL? {
        let environment=ProcessInfo.processInfo.environment
        guard environment["MEETINGBOOK_TEST_BOARD"] == "1",let id=environment["MEETINGBOOK_TEST_LIBRARY"].flatMap(UUID.init(uuidString:)) else {return nil}
        return FileManager.default.temporaryDirectory.appendingPathComponent("BoardTest").appendingPathComponent(id.uuidString)
    }
    private func open() {
        guard session == nil,let folder=Self.folder else {return}
        let work=folder.appendingPathComponent("work")
        // An empty working folder, so a reopened board can only come from the document.
        try? FileManager.default.removeItem(at:work)
        let store=BoardStore(folder:work)
        var board=Board()
        if let data=try? Data(contentsOf:folder.appendingPathComponent("board.png")) {
            // A document that does not read stays as it is: an empty board in its place would overwrite it on close.
            guard let read=BoardDocument.read(data) else {return NSLog("MB_BOARD the document does not read and stays closed")}
            for file in read.files.values {store.addImage(file,for:nil)}
            // The paper reads pictures from disk as soon as it shows them.
            BoardStore.writes.sync {}
            board=read.board
        }
        session=BoardSession(board:board,store:store)
    }
    /// A save that fails keeps the board open with its message, so nothing of the session is lost.
    private func close(_ session: BoardSession) {
        if let folder=Self.folder,let files=session.files {
            do {try BoardDocument.write(session.board,files:files).write(to:folder.appendingPathComponent("board.png"),options:.atomic)}
            catch {failure=error.localizedDescription;return}
        }
        self.session=nil
    }
}
#endif
