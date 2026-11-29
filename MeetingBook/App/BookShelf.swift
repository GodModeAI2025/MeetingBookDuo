import SwiftUI
import MeetingBookCore

/// Paper and ruling of a book other than the first. Nil leaves the choice to each page, as book 1 does without its keys.
struct BookSettings: Codable, Equatable, Sendable {var paper:String?;var ruling:String?}

enum BookShelfError: LocalizedError {
    case unreadable,notOpened(String?)
    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized:"The list of books could not be read. Nothing was changed.")
        case .notOpened(let message): message ?? NotebookError.notFound.localizedDescription
        }
    }
}

/// Book 1 is the library and cover where they have always been. Every other book is a folder Books/<id>, listed in Books/shelf.json.
@MainActor @Observable final class BookShelf {
    static var current: BookShelf?
    struct Entry: Codable, Equatable {let id:UUID;var created:Double;var removed:Double?}
    /// A field added later needs a new version, or this build would drop it on its next write.
    struct Index: Codable, Equatable {var version=1;var next=2;var books:[Entry]=[]}
    let directory: URL
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private let legacy:(root:URL?,cover:URL?)
    private(set) var ids:[UUID?]=[nil]
    private(set) var active:UUID?
    private(set) var unreadable=false
    /// A create in flight. Create and remove refuse while it is set, so neither writes the index from a stale read.
    private(set) var busy=false
    private(set) var settings=BookSettings()
    /// Book 1 reads its global keys live; this lets views see the shelf's own writes to them.
    private var changes=0
    @ObservationIgnored var lastHinge: BookCoverPresentation.HingeState?
    @ObservationIgnored private var models:[UUID?:LibraryModel]=[:]
    @ObservationIgnored private var covers:[UUID?:BookCoverStore]=[:]

    init(directory:URL?=nil,defaults:UserDefaults?=nil,legacy:(root:URL?,cover:URL?)=(nil,nil)) {
        var books=URL.applicationSupportDirectory.appendingPathComponent("Books",isDirectory:true),keys=UserDefaults.standard
        #if DEBUG
        if let value=ProcessInfo.processInfo.environment["MEETINGBOOK_TEST_LIBRARY"],let id=UUID(uuidString:value) {
            books=URL.applicationSupportDirectory.appendingPathComponent("UITestShelves/"+id.uuidString+"/Books",isDirectory:true)
            keys=UserDefaults(suiteName:"UITestShelf-"+id.uuidString) ?? keys
        }
        // Unit tests run inside the app: its own shelf must neither settle the real Books folder nor show a book left on this simulator.
        if NSClassFromString("XCTestCase") != nil {books=FileManager.default.temporaryDirectory.appendingPathComponent("UnitTestShelf-"+UUID().uuidString+"/Books",isDirectory:true)}
        #endif
        self.directory=directory ?? books;self.defaults=defaults ?? keys;self.legacy=legacy
        // Left by a cut-off index write. Removed here, before any write could start a new one.
        for name in (try? FileManager.default.contentsOfDirectory(atPath:self.directory.path)) ?? [] where name.hasPrefix("shelf-") && name.hasSuffix(".tmp") {
            try? FileManager.default.removeItem(at:self.directory.appendingPathComponent(name))
        }
        load()
        if !unreadable {let trash=self.trash;Task.detached(priority:.utility) {Self.purge(trash,now:Date())}}
        if let value=self.defaults.string(forKey:"book"),let id=UUID(uuidString:value),ids.contains(id) {active=id;settings=readSettings(id)}
        preload()
    }

    var library: LibraryModel {model(active)}
    var cover: BookCoverStore {cover(active)}
    /// The one spelling of a book's folder, lowercase as RestoreService spells owned roots. Device volumes are case-sensitive.
    func folder(_ id:UUID) -> URL {directory.appendingPathComponent(id.uuidString.lowercased(),isDirectory:true)}
    /// One model per book for the whole process: NotebookStore.open makes a new instance on every call, and nothing closes one.
    func model(_ id:UUID?) -> LibraryModel {
        if let model=models[id] {return model}
        let model=LibraryModel(root:id.map {folder($0).appendingPathComponent("Library",isDirectory:true)} ?? legacy.root,allowsCloud:id == nil)
        models[id]=model;return model
    }
    func cover(_ id:UUID?) -> BookCoverStore {
        if let cover=covers[id] {return cover}
        let cover=BookCoverStore(directory:id.map {folder($0).appendingPathComponent("Cover",isDirectory:true)} ?? legacy.cover)
        covers[id]=cover;Task {await cover.load()};return cover
    }
    private func preload() {
        guard let index=ids.firstIndex(of:active) else {return}
        for near in [index-1,index+1] where ids.indices.contains(near) {_=cover(ids[near])}
    }

    /// The shown book's paper and ruling.
    var shown: BookSettings {_=changes;return active == nil ? BookSettings(paper:defaults.string(forKey:"paper"),ruling:defaults.string(forKey:"ruling")) : settings}
    static var paper: String? {current.map {$0.shown.paper} ?? UserDefaults.standard.string(forKey:"paper")}
    static var ruling: String {(current.map {$0.shown.ruling} ?? UserDefaults.standard.string(forKey:"ruling")) ?? "lined"}
    static func setRuling(_ value:String) {if let current {current.setRuling(value)} else {UserDefaults.standard.set(value,forKey:"ruling")}}
    func setRuling(_ value:String) {
        changes+=1
        guard let id=active else {defaults.set(value,forKey:"ruling");return}
        settings.ruling=value
        do {try writeSettings(settings,id)} catch {library.error=error.localizedDescription}
    }
    /// Book 1 only, for its one-time paper unification.
    func setPaper(_ value:String) {guard active == nil else {return};changes+=1;defaults.set(value,forKey:"paper")}

    /// Called on a user's switch only, so a fallback at launch never forgets the book shown last.
    func select(_ id:UUID?) {
        guard id != active,ids.contains(id) else {return}
        active=id;changes+=1
        if let id {defaults.set(id.uuidString.lowercased(),forKey:"book")} else {defaults.removeObject(forKey:"book")}
        settings=id.map(readSettings) ?? BookSettings()
        preload()
    }

    /// The new book is listed last and titled from the index's counter, so a number is never used twice. The caller switches to it.
    func create() async throws -> UUID {
        guard !busy else {throw EditorOperationError.inProgress}
        guard !unreadable,let start=readIndex() else {unreadable=true;throw BookShelfError.unreadable}
        busy=true;defer {busy=false}
        let id=UUID(),folder=folder(id)
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let model=model(id)
            await model.open()
            guard model.store != nil,!model.openFailed else {throw BookShelfError.notOpened(model.error)}
            try writeSettings(shown,id)
            try await cover(id).save(BookCoverConfiguration(title:String(localized:"Book \(start.next)")),expectedRevision:nil)
            for file in ["Cover/cover.json","settings.json"] {try AssetStore.synchronize(folder.appendingPathComponent(file),false)}
            for directory in [folder.appendingPathComponent("Cover"),folder,directory] {try AssetStore.synchronize(directory,true)}
            guard var index=readIndex() else {unreadable=true;throw BookShelfError.unreadable}
            index.books.append(Entry(id:id,created:Date().timeIntervalSince1970));index.next=max(index.next,start.next)+1
            try writeIndex(index)
        } catch {models[id]=nil;covers[id]=nil;throw error}
        // Only once the entry is durable: a folder with this marker is a whole book, even if its entry is lost later.
        FileManager.default.createFile(atPath:folder.appendingPathComponent("listed").path,contents:Data())
        try? AssetStore.synchronize(folder,true)
        ids.append(id)
        return id
    }

    /// Marks the entry only. The folder stays where it is until the next launch, so nothing still open in this process loses its files.
    func remove(_ id:UUID) throws {
        guard !busy else {throw EditorOperationError.inProgress}
        guard !unreadable,var index=readIndex() else {unreadable=true;throw BookShelfError.unreadable}
        guard let position=ids.firstIndex(of:id),let entry=index.books.firstIndex(where:{$0.id==id}) else {throw NotebookError.notFound}
        if active == id {select(ids[position-1])}
        index.books[entry].removed=Date().timeIntervalSince1970.rounded(.down)
        try writeIndex(index)
        ids.remove(at:position);models[id]=nil;covers[id]=nil
    }

    /// At unlock, after a launch that could not read the list. The book shown last comes back only while nothing is open that a rebuild would drop.
    func reloadIndexIfUnreadable(showsLast:Bool) {
        guard unreadable,!busy else {return}
        load();preload()
        if showsLast,!unreadable,active == nil,let value=defaults.string(forKey:"book"),let id=UUID(uuidString:value) {select(id)}
    }

    private var file: URL {directory.appendingPathComponent("shelf.json")}
    private var trash: URL {directory.appendingPathComponent("Trash",isDirectory:true)}
    /// Nil when the index exists but cannot be read, or comes from a newer build; a missing index is an empty shelf.
    private func readIndex() -> Index? {
        let data:Data
        do {data=try Data(contentsOf:file)}
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {return Index()}
        catch {return nil}
        guard let index=try? JSONDecoder().decode(Index.self,from:data),index.version==1 else {return nil}
        return index
    }
    private func writeIndex(_ index:Index) throws {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let temporary=directory.appendingPathComponent("shelf-"+UUID().uuidString.lowercased()+".tmp")
        do {
            // Readable while the device is locked after its first unlock, as a prewarmed launch may be.
            try JSONEncoder().encode(index).write(to:temporary,options:.completeFileProtectionUntilFirstUserAuthentication)
            try AssetStore.synchronize(temporary,false)
            guard Darwin.rename(temporary.path,file.path)==0 else {throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)}
        } catch {try? FileManager.default.removeItem(at:temporary);throw error}
        // The entry is in place once renamed; a caller that threw here would leave a listed book without its marker.
        try? AssetStore.synchronize(directory,true)
    }
    /// Settles what a cut-off create or remove left behind, then lists the books. An unreadable index shows book 1 only and nothing on disk is touched.
    private func load() {
        guard var index=readIndex() else {unreadable=true;ids=[nil];return}
        unreadable=false
        let manager=FileManager.default,now=Date().timeIntervalSince1970.rounded(.down)
        do {
            // The folder goes before its entry; the other way round a crash would leave it unlisted with its marker, and it would come back.
            for entry in index.books where entry.removed != nil && manager.fileExists(atPath:folder(entry.id).path) {try moveToTrash(folder(entry.id),stamp:now)}
            var changed=index.books.contains {$0.removed != nil}
            index.books.removeAll {$0.removed != nil}
            let listed=Set(index.books.map(\.id))
            // A create cut off between its entry and its marker: the book is whole, so it gets the marker it missed.
            for id in listed where manager.fileExists(atPath:folder(id).path) && !manager.fileExists(atPath:folder(id).appendingPathComponent("listed").path) {
                manager.createFile(atPath:folder(id).appendingPathComponent("listed").path,contents:Data());try? AssetStore.synchronize(folder(id),true)
            }
            for name in (try? manager.contentsOfDirectory(atPath:directory.path)) ?? [] {
                guard let id=UUID(uuidString:name),!listed.contains(id) else {continue}
                let unlisted=directory.appendingPathComponent(name,isDirectory:true)
                // A whole book whose entry got lost comes back at the end. A create cut off before its entry goes to the trash.
                if manager.fileExists(atPath:unlisted.appendingPathComponent("listed").path) {index.books.append(Entry(id:id,created:now));changed=true}
                else {try moveToTrash(unlisted,stamp:now)}
            }
            if changed {try writeIndex(index)}
        } catch {} // What failed here is tried again at the next launch.
        ids=[nil]+index.books.filter {$0.removed == nil}.map(\.id)
    }
    private func moveToTrash(_ folder:URL,stamp:Double) throws {
        try FileManager.default.createDirectory(at:trash,withIntermediateDirectories:true)
        try FileManager.default.moveItem(at:folder,to:trash.appendingPathComponent("\(Int(stamp))-"+folder.lastPathComponent))
        try AssetStore.synchronize(directory,true);try AssetStore.synchronize(trash,true)
    }
    /// Deletes trash entries stamped more than 30 days ago. A name without a leading number is never deleted.
    nonisolated static func purge(_ trash:URL,now:Date) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath:trash.path)) ?? [] {
            guard let stamp=name.split(separator:"-",maxSplits:1).first.flatMap({Int($0)}),now.timeIntervalSince1970-Double(stamp)>30*86400 else {continue}
            try? FileManager.default.removeItem(at:trash.appendingPathComponent(name))
        }
    }
    private func readSettings(_ id:UUID) -> BookSettings {
        (try? JSONDecoder().decode(BookSettings.self,from:Data(contentsOf:folder(id).appendingPathComponent("settings.json")))) ?? BookSettings()
    }
    private func writeSettings(_ settings:BookSettings,_ id:UUID) throws {
        try JSONEncoder().encode(settings).write(to:folder(id).appendingPathComponent("settings.json"),options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
}
