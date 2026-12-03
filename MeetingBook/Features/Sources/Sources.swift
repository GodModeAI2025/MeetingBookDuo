import Foundation
import Observation
import EventKit
import Contacts
import MapKit
import WeatherKit
import FoundationModels
import Photos
import AVFoundation
import Synchronization
import SwiftUI
import MeetingBookCore

/// What the "+" search reads. Each source on the device is one system permission; Places, Wikipedia and Weather are switches of the app and go to the internet.
/// Nothing of it is stored by the app.
enum Source: String, CaseIterable, Sendable, Identifiable {
    case calendar,reminders,contacts,photos,places,wikipedia,weather
    var id: Self { self }
    var title: LocalizedStringResource { switch self { case .calendar:"Calendar";case .reminders:"Reminders";case .contacts:"Contacts";case .photos:"Photos";case .places:"Places";case .wikipedia:"Wikipedia";case .weather:"Weather" } }
    var explanation: LocalizedStringResource {
        switch self {
        case .calendar:"Title, place, notes and people";case .reminders:"Title, notes and list";case .contacts:"Name, company, role, phone, email and address"
        // iOS 26 gives no caption, keywords or file name to search.
        case .photos: if #available(iOS 27,*) { "Album, caption, keywords, file name, kind and date" } else { "Album, kind and date" }
        case .places:"Name, address, phone and website from Apple Maps"
        case .wikipedia:"Title, description and intro of articles"
        case .weather:"Conditions, temperatures and chance of precipitation per day, from Apple Weather"
        }
    }
    var systemImage: String { switch self { case .calendar:"calendar";case .reminders:"checklist";case .contacts:"person.crop.circle";case .photos:"photo.on.rectangle";case .places:"mappin.and.ellipse";case .wikipedia:"book.closed";case .weather:"cloud.sun" } }
    /// What a hit of this source is, for "What" and the groups of the results.
    var kind: LocalizedStringResource { switch self { case .calendar:"Appointments";case .reminders:"Reminders";case .contacts:"Contacts";case .photos:"Photos and videos";case .places:"Places";case .wikipedia:"Wikipedia articles";case .weather:"Weather" } }
    /// The sources iOS grants.
    static let device: [Source]=[.calendar,.reminders,.contacts,.photos]
    /// The sources on the internet: each has a switch of the app, off until its disclosure was confirmed, and is asked on "Search" only.
    static let net: [Source]=[.places,.wikipedia,.weather]
}
/// `off`: a switch of the app that is not on.
enum SourceAccess: Sendable { case notDetermined,denied,restricted,limited,authorized,off;var canRead: Bool { self == .authorized || self == .limited } }

/// An appointment as the page needs it. An all-day event ends at 0:00 after its last day.
struct SourceEvent: Hashable, Sendable {
    var id: String,title: String,start: Date,end: Date,allDay=false,location="",people: [String]=[],canceled=false,notes="",calendar=""
}
struct SourceReminder: Hashable, Sendable { var id: String,title: String,due: Date?=nil,timed=false,notes="",list="" }
/// A place as Apple Maps answered it.
struct SourcePlace: Hashable, Sendable {
    var name: String,identifier: String?=nil,address="",phone="",url: URL?=nil,latitude=0.0,longitude=0.0
    var mapLink: URL {
        var link=URLComponents(string:"https://maps.apple.com/place")!
        link.queryItems=identifier.map { [URLQueryItem(name:"place-id",value:$0)] } ?? [URLQueryItem(name:"coordinate",value:"\(latitude),\(longitude)"),URLQueryItem(name:"name",value:name)]
        return link.url!
    }
}
struct SourceContact: Hashable, Sendable {
    struct Entry: Hashable, Sendable { var label: String,value: String }
    var id: String,name="",organization="",department="",jobTitle="",phones: [Entry]=[],emails: [Entry]=[],addresses: [Entry]=[]
}
/// A photo or video of the library by what PhotoKit tells without looking at the picture. Caption, keywords and file name come from iOS 27 on.
struct SourcePhoto: Hashable, Sendable {
    var id: String,created: Date?=nil,video=false,favorite=false,screenshot=false,live=false,albums: [String]=[],caption="",keywords: [String]=[],fileName=""
    /// The kind in words, so "Video" or "Favorite" finds it.
    var kinds: [String] {
        [String(localized:video ? "Video" : "Photo")]+(screenshot ? [String(localized:"Screenshot")] : [])+(live ? [String(localized:"Live Photo")] : [])+(favorite ? [String(localized:"Favorite")] : [])
    }
}
/// A Wikipedia article as the search answered it: the intro is the first paragraph of the article, the excerpt the line where the search found the words.
/// `intro` is the first paragraph of the opening section and what goes on the page; `lead` is that section as far as `DeviceSources.leadLimit` reaches, for a summary.
struct SourceArticle: Hashable, Sendable { var title: String,description="",excerpt="",intro="",lead="",url: URL }
/// One day at one place as Apple Weather answered it. `day` starts that date in the calendar of the device; `legal` is where Apple names its other data sources.
struct SourceWeather: Hashable, Sendable {
    /// Stands in when the service hands out no attribution.
    static let legalPage=URL(string:"https://weatherkit.apple.com/legal-attribution.html")!
    var place: String,day: Date,condition: String,symbol: String,low: Measurement<UnitTemperature>,high: Measurement<UnitTemperature>,chance: Double,legal=SourceWeather.legalPage
}
/// Apple Maps knows no place for the text: nothing was found, and nothing failed.
struct SourcePlaceUnknown: Error {}
/// A picture for the page: a photo found in the library, or one the system photo picker handed over.
enum SourcePicture: Hashable { case library(SourcePhoto),picked(NSItemProvider) }
enum SourceHit: Hashable, Sendable, Identifiable {
    case event(SourceEvent),reminder(SourceReminder),contact(SourceContact),photo(SourcePhoto),place(SourcePlace),article(SourceArticle),weather(SourceWeather)
    var id: String {
        switch self { case .event(let e):"event:"+e.id;case .reminder(let r):"reminder:"+r.id;case .contact(let c):"contact:"+c.id;case .photo(let p):"photo:"+p.id;case .place(let p):"place:"+(p.identifier ?? "\(p.latitude),\(p.longitude)/\(p.name)");case .article(let a):"wikipedia:"+a.url.absoluteString;case .weather(let w):"weather:\(w.place)@\(Int(w.day.timeIntervalSince1970))" }
    }
    var source: Source { switch self { case .event:.calendar;case .reminder:.reminders;case .contact:.contacts;case .photo:.photos;case .place:.places;case .article:.wikipedia;case .weather:.weather } }
    /// Contacts, places, articles and reminders without a due date have none.
    var date: Date? { switch self { case .event(let e):e.start;case .reminder(let r):r.due;case .photo(let p):p.created;case .weather(let w):w.day;case .contact,.place,.article:nil } }
    var forecast: SourceWeather? { if case .weather(let w)=self { w } else { nil } }
    /// The picture of a row that has no thumbnail: for a day of weather its own symbol.
    var systemImage: String { forecast?.symbol ?? source.systemImage }
    /// Name, belonging and content, as "Search term in" names them; the matching and the ranking read the same parts.
    var parts: (title: String,context: String,content: [String]) {
        switch self {
        case .event(let e): return (e.title,e.calendar,[e.location,e.notes]+e.people)
        case .reminder(let r): return (r.title,r.list,[r.notes])
        case .contact(let c):
            let title=[c.name,c.organization,c.emails.first?.value ?? "",c.phones.first?.value ?? ""].first { !$0.isEmpty } ?? ""
            return (title,[c.jobTitle,c.organization,c.department].filter { !$0.isEmpty }.joined(separator:", "),[c.organization,c.department,c.jobTitle]+c.emails.map(\.value)+c.phones.map(\.value)+c.addresses.map(\.value))
        case .photo(let p): return (p.caption,p.albums.joined(separator:", "),[p.fileName]+p.keywords+p.kinds)
        case .place(let p): return (p.name,p.address,[p.address,p.phone,p.url?.absoluteString ?? ""])
        case .article(let a): return (a.title,a.description,[a.excerpt,a.intro])
        // The place alone: the days of one place rank alike and so keep their order, earliest first.
        case .weather(let w): return (w.place,"",[])
        }
    }
    func words(_ fields: Set<SourceField>) -> [String] {
        let parts=parts
        // A number typed without spaces still finds the phone.
        let digits: [String]
        if case .contact(let c)=self { digits=c.phones.map { $0.value.filter(\.isNumber) } } else { digits=[] }
        return (fields.contains(.title) ? [parts.title] : [])+(fields.contains(.context) ? [parts.context] : [])+(fields.contains(.content) ? parts.content+digits : [])
    }
}

/// The seam between the search and the system; tests and the UI fixture replace the device.
protocol SourceReading: Sendable {
    /// Reads the grant, never asks.
    func access(_ source: Source) async -> SourceAccess
    func requestAccess(_ source: Source) async -> SourceAccess
    func events(in interval: DateInterval) async throws -> [SourceEvent]
    /// Open reminders only.
    func reminders() async throws -> [SourceReminder]
    func contacts() async throws -> [SourceContact]
    /// Sends text off the device: to Apple Maps, without a region or a location.
    func places(_ text: String) async throws -> [SourcePlace]
    /// Sends text off the device: to Wikipedia, with the app's name, version and App Store address.
    func articles(_ text: String) async throws -> [SourceArticle]
    /// Sends the place text off the device to Apple Maps, and the coordinates of the first place found, with the days, to Apple Weather. The location of the device is never read.
    /// Answers the days it got, earliest first, and throws SourcePlaceUnknown where Apple Maps finds no place.
    func weather(_ place: String,days: [Date]) async throws -> [SourceWeather]
    /// Newest first, the photos and videos `keep` takes, at most `limit`. `cut` says the walk ended at its bound and left older ones unseen. Once `live` turns false the reading stops with CancellationError.
    func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) async throws -> (found: [SourcePhoto],cut: Bool)
    /// A small picture for the row, from what is on the device.
    func thumbnail(_ photo: SourcePhoto,side: CGFloat) async -> UIImage?
    /// The photo to insert, or a video's first frame. iCloud may have to send the original first: `progress` then says how far that is, and a task given up stops the request.
    func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) async throws -> Data
    /// Whether an article can be summarized here: through Apple's Private Cloud Compute, never by the model on the device.
    func summarizes() async -> Bool
    /// Sends `text` off the device to Private Cloud Compute and answers a summary in the language of the text; `language` is that of its wiki.
    func summary(of text: String,language: String) async throws -> String
}
/// A reader summarizes nothing until it says otherwise.
extension SourceReading {
    func summarizes() async -> Bool { false }
    func summary(of text: String,language: String) async throws -> String { throw SourceSummaryUnavailable(.missing) }
}
/// Said when no summary came back, in words the sheet shows beside the way to insert the article as it is.
struct SourceSummaryUnavailable: LocalizedError, Equatable {
    enum Reason: Equatable { case missing,language,limit(Date?),network,service,refused }
    let reason: Reason
    /// The title of the article an insert of several stopped at, so the sheet can name it: those before it keep their summary.
    var article: String?
    init(_ reason: Reason) { self.reason=reason }
    var errorDescription: String? {
        switch reason {
        case .missing: String(localized:"Private Cloud Compute is not available on this device.")
        case .language: String(localized:"Private Cloud Compute does not summarize the language of this article.")
        case .limit(let free?): String(localized:"The daily limit of Private Cloud Compute is reached. It is free again \(free.formatted(date:.abbreviated,time:.shortened)).")
        case .limit: String(localized:"The daily limit of Private Cloud Compute is reached.")
        case .network: String(localized:"Private Cloud Compute could not be reached. Check the connection.")
        case .service: String(localized:"Private Cloud Compute is not available right now.")
        case .refused: String(localized:"Private Cloud Compute gave no summary of this article.")
        }
    }
}
/// The draft an insert began with is gone: the sheet was closed from outside and the search reset while a summary was on its way. Whoever did that has emptied the draft already, so nothing is left for the insert to do. A reset of its own would empty the next draft.
struct SourceDraftGone: Error {}
/// Said when PhotoKit hands over no picture, mostly because iCloud could not send the original.
struct SourcePhotoUnavailable: LocalizedError { var errorDescription: String? { String(localized:"The photo could not be loaded. If it is in iCloud, check the connection and try again.") } }

actor DeviceSources: SourceReading {
    // Made on the first request or read, never at launch: with nothing allowed the app holds neither store.
    private var eventStore: EKEventStore?,contactStore: CNContactStore?
    private var asked: Set<Source>=[],readable: Set<Source>=[]
    private var events: EKEventStore { if let eventStore {return eventStore};let store=EKEventStore();eventStore=store;return store }
    private var people: CNContactStore { if let contactStore {return contactStore};let store=CNContactStore();contactStore=store;return store }
    func access(_ source: Source) -> SourceAccess {
        let access=switch source {
        case .calendar: Self.access(EKEventStore.authorizationStatus(for:.event),asked:asked.contains(source))
        case .reminders: Self.access(EKEventStore.authorizationStatus(for:.reminder),asked:asked.contains(source))
        case .contacts: Self.access(CNContactStore.authorizationStatus(for:.contacts))
        case .photos: Self.access(PHPhotoLibrary.authorizationStatus(for:.readWrite))
        case .places,.wikipedia,.weather: SourceAccess.authorized
        }
        // A store made before access was granted in Settings may go on reading nothing until it is reset.
        if access.canRead,readable.insert(source).inserted,[.calendar,.reminders].contains(source) { eventStore?.reset() }
        return access
    }
    func requestAccess(_ source: Source) async -> SourceAccess {
        asked.insert(source)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            switch source {
            case .calendar: events.requestFullAccessToEvents { @Sendable _,_ in done.resume() }
            case .reminders: events.requestFullAccessToReminders { @Sendable _,_ in done.resume() }
            case .contacts: people.requestAccess(for:.contacts) { @Sendable _,_ in done.resume() }
            // Reading the library needs the read-write level; MeetingBook never writes to it.
            case .photos: PHPhotoLibrary.requestAuthorization(for:.readWrite) { @Sendable _ in done.resume() }
            case .places,.wikipedia,.weather: done.resume()
            }
        }
        return access(source)
    }
    func events(in interval: DateInterval) -> [SourceEvent] {
        events.events(matching:events.predicateForEvents(withStart:interval.start,end:interval.end,calendars:nil)).map(Self.value)
    }
    func reminders() async throws -> [SourceReminder] {
        let predicate=events.predicateForIncompleteReminders(withDueDateStarting:nil,ending:nil,calendars:nil)
        return try await withCheckedThrowingContinuation { done in
            events.fetchReminders(matching:predicate) { @Sendable found in
                if let found { done.resume(returning:found.map(Self.value)) } else { done.resume(throwing:CocoaError(.fileReadUnknown)) }
            }
        }
    }
    func contacts() throws -> [SourceContact] {
        var result: [SourceContact]=[]
        try people.enumerateContacts(with:CNContactFetchRequest(keysToFetch:Self.keys)) { contact,_ in result.append(Self.value(contact)) }
        return result
    }
    nonisolated func places(_ text: String) async throws -> [SourcePlace] {
        let request=MKLocalSearch.Request();request.naturalLanguageQuery=text;request.resultTypes=[.pointOfInterest,.address]
        let search=MKLocalSearch(request:request),response: MKLocalSearch.Response
        // A search given up meanwhile still answers once; the search that asked drops the answer.
        do { response=try await search.start() }
        catch let error as MKError where error.code == .placemarkNotFound { return [] }
        return response.mapItems.compactMap { item in
            guard let name=item.name?.trimmingCharacters(in:.whitespacesAndNewlines),!name.isEmpty else { return nil }
            let coordinate=item.location.coordinate
            return SourcePlace(name:name,identifier:item.identifier?.rawValue,address:item.addressRepresentations?.fullAddress(includingRegion:false,singleLine:true) ?? item.address?.fullAddress ?? "",
                               phone:item.phoneNumber ?? "",url:item.url,latitude:coordinate.latitude,longitude:coordinate.longitude)
        }
    }
    nonisolated func articles(_ text: String) async throws -> [SourceArticle] {
        let (data,response)=try await Self.session.data(for:Self.request(text,language:Bundle.main.preferredLocalizations.first == "de" ? "de" : "en"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try Self.articles(data)
    }
    nonisolated func weather(_ place: String,days: [Date]) async throws -> [SourceWeather] {
        // Addresses and regions, not shops. The first one found gives the name and the coordinates.
        let request=MKLocalSearch.Request();request.naturalLanguageQuery=place;request.resultTypes=[.address]
        let search=MKLocalSearch(request:request),found: MKMapItem?
        do { found=try await search.start().mapItems.first } catch let error as MKError where error.code == .placemarkNotFound { found=nil }
        guard let found,let first=days.first,let last=days.last else { throw SourcePlaceUnknown() }
        // Apple Weather counts a day in the time zone of the place; the days asked are dates of the calendar here.
        // shortcut: a place Apple Maps gives no time zone for is asked in the zone of the device, so far away its days may come a date off; look the zone up from the coordinates once such a place turns up.
        let here=SourceSearch.gregorian;var there=here;if let zone=found.timeZone { there.timeZone=zone }
        let start=SourceSearch.sameDay(first,of:here,in:there),end=there.date(byAdding:.day,value:1,to:SourceSearch.sameDay(last,of:here,in:there)) ?? start
        let service=WeatherService.shared,forecast=try await service.weather(for:found.location,including:.daily(startDate:start,endDate:end))
        // Without the attribution of the service the fixed address of Apple's page stands in.
        let legal=(try? await service.attribution.legalPageURL) ?? SourceWeather.legalPage
        let name=found.name?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        return forecast.compactMap { day in
            let date=SourceSearch.sameDay(day.date,of:there,in:here)
            return days.contains(date) ? SourceWeather(place:name.isEmpty ? place : name,day:date,condition:day.condition.description,symbol:day.symbolName,low:day.lowTemperature,high:day.highTemperature,chance:day.precipitationChance,legal:legal) : nil
        }
    }
    /// Whether Private Cloud Compute is there to summarize. Asked only in a release build: that one is signed with the entitlement com.apple.developer.private-cloud-compute, and the check before every upload reads it back.
    /// A debug build is what the tests run, unsigned. What the type does without its entitlement is unknown, so there it is not touched, not even to ask.
    nonisolated func summarizes() async -> Bool {
        #if DEBUG
        return false
        #else
        guard #available(iOS 27,*) else { return false }
        return PrivateCloudComputeLanguageModel().isAvailable
        #endif
    }
    /// What the model is told before the text.
    static let summaryInstructions="You summarize the opening section of an encyclopedia article. Write at most three sentences, in the language of the text. Give the most important facts. Answer with the summary alone: no heading, no list, no quotation marks."
    nonisolated func summary(of text: String,language: String) async throws -> String {
        guard #available(iOS 27,*) else { throw SourceSummaryUnavailable(.missing) }
        // The one place in the app that makes a session, and it names its model. A session made without one runs on the device, and AI in this app goes through Private Cloud Compute only.
        let model=PrivateCloudComputeLanguageModel()
        guard model.isAvailable else { throw SourceSummaryUnavailable(.missing) }
        do {
            guard try await model.supportsLocale(Locale(identifier:language)) else { throw SourceSummaryUnavailable(.language) }
            let answer=try await LanguageModelSession(model:model,instructions:Self.summaryInstructions).respond(to:text).content.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !answer.isEmpty else { throw SourceSummaryUnavailable(.refused) }
            return answer
        } catch is CancellationError { throw CancellationError() }
        catch { throw SourceSummaryUnavailable(Self.reason(error)) }
    }
    /// Why no summary came back, as one of the reasons the sheet has words for. Beside the errors of Private Cloud Compute a session throws its own: a request that timed out or met a limit says nothing against the article, so only what is left reads as a summary this article did not get.
    @available(iOS 27,*) static func reason(_ error: any Error) -> SourceSummaryUnavailable.Reason {
        switch error {
        case let failure as SourceSummaryUnavailable: return failure.reason
        case let failure as PrivateCloudComputeLanguageModel.Error:
            switch failure {
            case .quotaLimitReached(let limit): return .limit(limit.resetDate)
            case .networkFailure: return .network
            case .serviceUnavailable: return .service
            @unknown default: return .service
            }
        case let failure as LanguageModelError:
            switch failure {
            case .rateLimited(let limit): return .limit(limit.resetDate)
            case .timeout: return .network
            case .unsupportedLanguageOrLocale: return .language
            default: return .refused
            }
        // Deprecated in iOS 27 but still in its SDK, so a session may yet throw it.
        case let failure as LanguageModelSession.GenerationError:
            switch failure {
            case .rateLimited,.concurrentRequests: return .limit(nil)
            case .unsupportedLanguageOrLocale: return .language
            default: return .refused
            }
        default: return .refused
        }
    }
    /// Nothing kept between searches: no cookies, no cache.
    static let session: URLSession={ let c=URLSessionConfiguration.ephemeral;c.httpCookieStorage=nil;c.httpShouldSetCookies=false;c.urlCache=nil;c.timeoutIntervalForRequest=10;return URLSession(configuration:c) }()
    /// The request as it leaves. Left alone, URLSession adds the device's list of languages; the language of the wiki asked says no more than the host does.
    static func request(_ text: String,language: String) -> URLRequest {
        var request=URLRequest(url:wikipedia(text,language:language));request.httpShouldHandleCookies=false
        request.setValue(agent,forHTTPHeaderField:"User-Agent");request.setValue(language,forHTTPHeaderField:"Accept-Language");return request
    }
    /// Wikimedia asks a client to say how to reach its maker: the App Store page says it, and nothing of the person searching goes along.
    static var agent: String { "MeetingBook/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") (https://apps.apple.com/app/id6828291716)" }
    /// One request brings the hits with the line the search found, description, intro and address, so inserting needs no second one.
    static func wikipedia(_ text: String,language: String) -> URL {
        // shortcut: Wikipedia's search refuses a text of more than 300 characters, so a longer one is searched by its beginning; check the number against the server if long searches fail again.
        let text=String(text.unicodeScalars.prefix(300))
        var link=URLComponents(string:"https://\(language).wikipedia.org/w/api.php")!
        link.queryItems=[("action","query"),("format","json"),("formatversion","2"),("list","search"),("srsearch",text),("srlimit","10"),("srprop","snippet"),("generator","search"),("gsrsearch",text),("gsrlimit","10"),
                         ("prop","extracts|description|info"),("exintro","1"),("explaintext","1"),("exlimit","10"),("inprop","url")].map { URLQueryItem(name:$0,value:$1) }
        // URLComponents leaves a plus as it is, and the server reads it as a space.
        link.percentEncodedQuery=link.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        return link.url!
    }
    /// The articles in the order of the search; an answer without hits has no pages.
    static func articles(_ data: Data) throws -> [SourceArticle] {
        struct Answer: Decodable {
            struct Query: Decodable { var search: [Hit]?,pages: [Page]? }
            struct Hit: Decodable { var pageid: Int,snippet: String? }
            struct Page: Decodable { var pageid: Int?,index: Int?,title: String,description: String?,extract: String?,fullurl: URL? }
            struct Failure: Decodable { var code: String? }
            var query: Query?,error: Failure?
        }
        let answer=try JSONDecoder().decode(Answer.self,from:data)
        if answer.error != nil { throw URLError(.badServerResponse) }
        let lines=Dictionary((answer.query?.search ?? []).map { ($0.pageid,$0.snippet ?? "") }) { first,_ in first }
        return (answer.query?.pages ?? []).sorted { ($0.index ?? .max)<($1.index ?? .max) }.compactMap { page in
            page.fullurl.map { url in
                let whole=lead(page.extract ?? "")
                return SourceArticle(title:page.title,description:page.description ?? "",excerpt:stripped(page.pageid.flatMap { lines[$0] } ?? ""),intro:String(whole.split(whereSeparator:\.isNewline).first ?? ""),lead:whole,url:url)
            }
        }
    }
    /// An opening section runs to some 3000 letters; a few are several times that.
    static let leadLimit=4000
    /// The paragraphs of the opening section, whole ones while they stay within `leadLimit`; the first one always.
    static func lead(_ extract: String) -> String {
        var kept: [Substring]=[],count=0
        for part in extract.split(whereSeparator:\.isNewline) where !part.allSatisfy(\.isWhitespace) {
            guard kept.isEmpty || count+part.count <= leadLimit else { break }
            kept.append(part);count += part.count
        }
        return kept.joined(separator:"\n")
    }
    /// The line of the search as plain text, without the marks around the words found.
    static func stripped(_ snippet: String) -> String {
        let text=snippet.replacing(/<[^>]*>/,with:"")
        // The ampersand last, so an escaped entity stays as it is written.
        return SourceText.plain([("&quot;","\""),("&#039;","'"),("&lt;","<"),("&gt;",">"),("&amp;","&")].reduce(text) { $0.replacingOccurrences(of:$1.0,with:$1.1) })
    }
    /// The most photos and videos one search walks.
    static let walkLimit=20_000
    nonisolated func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) throws -> (found: [SourcePhoto],cut: Bool) {
        var albums: [String:[String]]=[:],entries=0
        // shortcut: the album titles come from the first 50 000 album entries per search; raise it, or keep them between searches, when photos of large albums go unfound by album.
        PHAssetCollection.fetchAssetCollections(with:.album,subtype:.any,options:nil).enumerateObjects { album,_,stop in
            guard let title=album.localizedTitle,!title.isEmpty else { return }
            PHAsset.fetchAssets(in:album,options:nil).enumerateObjects { asset,_,inner in albums[asset.localIdentifier,default:[]].append(title);entries += 1;if entries >= 50_000 { inner.pointee=true } }
            if entries >= 50_000 || !live() { stop.pointee=true }
        }
        // PhotoKit filters by kind and date only; caption, keywords and albums are matched while walking.
        let options=PHFetchOptions();options.sortDescriptors=[NSSortDescriptor(key:"creationDate",ascending:false)]
        var predicates=[NSPredicate(format:"mediaType == %d OR mediaType == %d",PHAssetMediaType.image.rawValue,PHAssetMediaType.video.rawValue)]
        if let interval { predicates.append(NSPredicate(format:"creationDate >= %@ AND creationDate < %@",interval.start as NSDate,interval.end as NSDate)) }
        options.predicate=NSCompoundPredicate(andPredicateWithSubpredicates:predicates)
        // shortcut: a search walks the newest 20 000 photos and videos of its period at most; raise it, or index the library, when older ones go missing.
        // One more than is walked, so the search can say when older ones were left out.
        options.fetchLimit=Self.walkLimit+1
        if #available(iOS 27,*) { options.prefetchAssetExtendedMetadata=true }
        let assets=PHAsset.fetchAssets(with:options),end=min(assets.count,Self.walkLimit)
        var found: [SourcePhoto]=[],index=0
        while index<end,found.count<limit {
            // Without a pool every asset walked stays until the search ends.
            guard live() else { throw CancellationError() }
            autoreleasepool {
                let asset=assets.object(at:index)
                var photo=SourcePhoto(id:asset.localIdentifier,created:asset.creationDate,video:asset.mediaType == .video,favorite:asset.isFavorite,
                                      screenshot:asset.mediaSubtypes.contains(.photoScreenshot),live:asset.mediaSubtypes.contains(.photoLive),albums:albums[asset.localIdentifier] ?? [])
                if #available(iOS 27,*) { let more=asset.extendedMetadata;photo.caption=more.caption ?? "";photo.keywords=more.keywords;photo.fileName=more.originalFilename ?? "" }
                if keep(photo) { found.append(photo) }
            }
            index += 1
        }
        return (found,index == end && assets.count>end)
    }
    nonisolated func thumbnail(_ photo: SourcePhoto,side: CGFloat) async -> UIImage? {
        guard let asset=PHAsset.fetchAssets(withLocalIdentifiers:[photo.id],options:nil).firstObject else { return nil }
        // One answer only: the opportunistic mode answers twice.
        let options=PHImageRequestOptions();options.deliveryMode = .highQualityFormat;options.resizeMode = .fast
        return await withCheckedContinuation { done in
            PHImageManager.default().requestImage(for:asset,targetSize:CGSize(width:side,height:side),contentMode:.aspectFill,options:options) { image,_ in done.resume(returning:image) }
        }
    }
    nonisolated func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        guard let asset=PHAsset.fetchAssets(withLocalIdentifiers:[photo.id],options:nil).firstObject else { throw SourcePhotoUnavailable() }
        let manager=PHImageManager.default()
        if asset.mediaType == .video {
            // PhotoKit reports progress only while iCloud sends the original.
            let options=PHVideoRequestOptions();options.isNetworkAccessAllowed=true;options.version = .current;options.progressHandler={ sent,_,_,_ in progress(sent) }
            // PhotoKit keeps nothing of the video it hands over, so it may cross to this task.
            struct Handed: @unchecked Sendable { let video: AVAsset? }
            let handed=await PhotoAnswer<Handed>().wait { answer in manager.requestAVAsset(forVideo:asset,options:options) { video,_,_ in answer.give(Handed(video:video)) } }
            try Task.checkCancellation()
            guard let video=handed?.video else { throw SourcePhotoUnavailable() }
            return try await SourceSearch.firstFrame(video)
        }
        let options=PHImageRequestOptions();options.version = .current;options.deliveryMode = .highQualityFormat;options.isNetworkAccessAllowed=true;options.progressHandler={ sent,_,_,_ in progress(sent) }
        // A Live Photo hands over its still picture here.
        let data=await PhotoAnswer<Data>().wait { answer in manager.requestImageDataAndOrientation(for:asset,options:options) { data,_,_,_ in answer.give(data) } }
        try Task.checkCancellation()
        guard let data else { throw SourcePhotoUnavailable() }
        guard ImageImportService.needsStill(data) else { return data }
        // An animation, or an original above the import's limit such as a ProRAW: the still picture Photos shows for it goes in, sized and packed like a video's frame.
        // PhotoKit answers on the main thread, so the JPEG is packed here, after the wait.
        let image=await PhotoAnswer<UIImage>().wait { answer in manager.requestImage(for:asset,targetSize:CGSize(width:4096,height:4096),contentMode:.aspectFit,options:options) { image,_ in answer.give(image) } }
        try Task.checkCancellation()
        guard let still=image?.jpegData(compressionQuality:0.9) else { throw SourcePhotoUnavailable() }
        return still
    }
    static func access(_ status: PHAuthorizationStatus) -> SourceAccess {
        switch status { case .authorized:.authorized;case .limited:.limited;case .notDetermined:.notDetermined;case .restricted:.restricted;default:.denied }
    }
    static func access(_ status: EKAuthorizationStatus,asked: Bool) -> SourceAccess {
        // Write-only access reads nothing. Before asking, iOS may still offer full access; after, only Settings can change it.
        switch status { case .fullAccess:.authorized;case .notDetermined:.notDetermined;case .writeOnly:asked ? .denied : .notDetermined;case .restricted:.restricted;default:.denied }
    }
    static func access(_ status: CNAuthorizationStatus) -> SourceAccess {
        switch status { case .authorized:.authorized;case .limited:.limited;case .notDetermined:.notDetermined;case .restricted:.restricted;default:.denied }
    }
    // No CNContactNoteKey: reading notes needs an entitlement of its own.
    private static var keys: [CNKeyDescriptor] {
        [CNContactOrganizationNameKey,CNContactDepartmentNameKey,CNContactJobTitleKey,CNContactEmailAddressesKey,CNContactPhoneNumbersKey,CNContactPostalAddressesKey].map { $0 as CNKeyDescriptor }+[CNContactFormatter.descriptorForRequiredKeys(for:.fullName)]
    }
    private static func value(_ e: EKEvent) -> SourceEvent {
        let calendar=SourceSearch.gregorian,start: Date=e.isAllDay ? calendar.startOfDay(for:e.startDate) : e.startDate
        var end=max(e.startDate,e.endDate)
        // EventKit ends an all-day event at 23:59:59 of its last day.
        if e.isAllDay { end=calendar.date(byAdding:.day,value:1,to:calendar.startOfDay(for:max(e.startDate,end.addingTimeInterval(-1)))) ?? end }
        // EventKit gives the mail address where a participant has no name.
        let people=(e.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name).filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty && !$0.contains("@") }
        let occurrence: Date=e.occurrenceDate ?? e.startDate
        return SourceEvent(id:(e.eventIdentifier ?? e.calendarItemIdentifier)+"@"+String(Int(occurrence.timeIntervalSince1970)),title:e.title ?? "",start:start,end:end,
                           allDay:e.isAllDay,location:e.location ?? "",people:people,canceled:e.status == .canceled,notes:e.notes ?? "",calendar:e.calendar?.title ?? "")
    }
    private static func value(_ r: EKReminder) -> SourceReminder {
        let due=r.dueDateComponents
        var calendar=due?.calendar ?? SourceSearch.gregorian;if let zone=due?.timeZone { calendar.timeZone=zone }
        return SourceReminder(id:r.calendarItemIdentifier,title:r.title ?? "",due:due.flatMap { calendar.date(from:$0) },timed:due?.hour != nil,notes:r.notes ?? "",list:r.calendar?.title ?? "")
    }
    private static func value(_ c: CNContact) -> SourceContact {
        SourceContact(id:c.identifier,name:CNContactFormatter.string(from:c,style:.fullName) ?? "",organization:c.organizationName,department:c.departmentName,jobTitle:c.jobTitle,
                      phones:c.phoneNumbers.map { .init(label:$0.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel:$0) } ?? "",value:$0.value.stringValue) },
                      emails:c.emailAddresses.map { .init(label:$0.label.map { CNLabeledValue<NSString>.localizedString(forLabel:$0) } ?? "",value:$0.value as String) },
                      addresses:c.postalAddresses.map { .init(label:$0.label.map { CNLabeledValue<CNPostalAddress>.localizedString(forLabel:$0) } ?? "",value:CNPostalAddressFormatter.string(from:$0.value,style:.mailingAddress)) })
    }
}

/// The one answer of a PhotoKit request: PhotoKit's own, or none once the task that waits for it is given up, whichever comes first.
/// PhotoKit may never answer a request that was cancelled, so giving up answers by itself.
final class PhotoAnswer<T: Sendable>: Sendable {
    private let state=Mutex<(waiting: CheckedContinuation<T?,Never>?,request: PHImageRequestID?,over: Bool)>((nil,nil,false))
    func wait(_ start: (PhotoAnswer) -> PHImageRequestID) async -> T? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                if state.withLock({ s in if s.over { return true };s.waiting=done;return false }) { return done.resume(returning:nil) }
                let id=start(self)
                // Given up before the request had its number.
                if state.withLock({ s in s.request=id;return s.over }) { Self.cancel(id) }
            }
        } onCancel: {
            let (waiting,id)=state.withLock { s in let held=(s.waiting,s.request);s.waiting=nil;s.over=true;return held }
            if let id { Self.cancel(id) }
            waiting?.resume(returning:nil)
        }
    }
    func give(_ value: T?) { state.withLock { s in let held=s.waiting;s.waiting=nil;return held }?.resume(returning:value) }
    private static func cancel(_ id: PHImageRequestID) { if id != PHInvalidImageRequestID { PHImageManager.default().cancelImageRequest(id) } }
}

enum SourcePeriod: String, CaseIterable, Sendable {
    case any,today,tomorrow,next7,next28,last7,last28,last3months
    var title: LocalizedStringResource {
        switch self {
        case .any:"Any time";case .today:"Today";case .tomorrow:"Tomorrow";case .next7:"Next 7 days";case .next28:"Next 4 weeks";case .last7:"Last 7 days";case .last28:"Last 4 weeks";case .last3months:"Last 3 months"
        }
    }
    /// Half open: the start belongs to it, the end does not.
    func interval(now: Date,calendar: Calendar) -> DateInterval? {
        let today=calendar.startOfDay(for:now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding:.day,value:offset,to:today) ?? today }
        switch self {
        case .any: return nil
        case .today: return DateInterval(start:today,end:day(1))
        case .tomorrow: return DateInterval(start:day(1),end:day(2))
        case .next7: return DateInterval(start:today,end:day(7))
        case .next28: return DateInterval(start:today,end:day(28))
        case .last7: return DateInterval(start:calendar.date(byAdding:.day,value:-7,to:now) ?? now,end:now)
        case .last28: return DateInterval(start:calendar.date(byAdding:.day,value:-28,to:now) ?? now,end:now)
        case .last3months: return DateInterval(start:calendar.date(byAdding:.month,value:-3,to:now) ?? now,end:now)
        }
    }
}

/// How "Arrange" groups and sorts the results.
enum SourceGrouping: CaseIterable, Sendable { case kind,source,day,none }
enum SourceOrder: CaseIterable, Sendable { case relevance,newest,name }
enum SourceGroup: Hashable, Sendable {
    case kind(Source),source(Source),day(Date),undated,all
    /// `sources.group.` and this name the group for the UI tests.
    var name: String {
        switch self { case .kind(let s):s.rawValue;case .source(let s):"source."+s.rawValue;case .day(let d):"day.\(Int(d.timeIntervalSince1970))";case .undated:"undated";case .all:"all" }
    }
}

/// Access, the sheet's draft and the search, for every book alike.
@MainActor @Observable final class SourceSearch {
    static let shared: SourceSearch = {
        #if DEBUG
        // The fixture keeps the switches of the internet sources in memory: each launch starts with them off.
        if let fixture=ProcessInfo.processInfo.environment["MEETINGBOOK_SOURCES_FIXTURE"].flatMap({ FixtureSources($0) }) { return SourceSearch(readers:fixture) }
        #endif
        return SourceSearch(readers:DeviceSources(),defaults:.standard)
    }()
    /// Dates are counted in Gregorian days of the current time zone, whatever calendar the device shows.
    /// The zone follows the device: the shared search lives as long as the app.
    nonisolated static var gregorian: Calendar { var calendar=Calendar(identifier:.gregorian);calendar.timeZone = .autoupdatingCurrent;return calendar }
    nonisolated static let limit=500
    @ObservationIgnored let readers: any SourceReading
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let defaults: UserDefaults?
    let calendar: Calendar
    /// The sources on the internet that are on; each is off until it is turned on with its disclosure.
    private(set) var switchedOn: Set<Source>
    /// Whether a summary can be had here at all, read together with the grants.
    private(set) var canSummarize=false
    /// The switch "Summarize articles". On, an insert first sends the opening section of every chosen article its preview left untouched to Private Cloud Compute.
    private(set) var summarizing: Bool
    /// Wikipedia off takes the summaries with it: there is no article to summarize then.
    var summarizes: Bool { summarizing && canSummarize && switchedOn.contains(.wikipedia) }
    func summarize(on: Bool) { summarizing=on;defaults?.set(on,forKey:"sources.summaries") }
    /// Asks for a summary of every article among `hits` that is still as Wikipedia wrote it, and keeps each as that article's text for the page. The first failure ends it; a summary that came before stays, so the same text is not sent twice.
    /// The switch and the text are read at every pass and again once the answer is there: with the switch turned off meanwhile no further article goes out, and what was typed in the preview while the answer was on its way is not replaced.
    /// Given up with Cancel it ends as cancelled. After a reset it ends with SourceDraftGone, and nothing of it reaches the next draft.
    func summarize(_ hits: [SourceHit]) async throws {
        // Nothing to send, no task: the sheet would else say for a moment that text goes to Private Cloud Compute. The same test as the loop below.
        guard summarizes,hits.contains(where: { if case .article(let a)=$0 { !a.intro.isEmpty && !changed($0) } else { false } }) else { return }
        let mine=resets,readers=readers
        let task=Task {
            for hit in hits where summarizes && !changed(hit) {
                guard case .article(let a)=hit,!a.intro.isEmpty else { continue }
                let text: String
                do { text=try await Self.answer { try await readers.summary(of:a.lead.isEmpty ? a.intro : a.lead,language:a.url.host()?.split(separator:".").first.map(String.init) ?? "en") } } catch var failure as SourceSummaryUnavailable { failure.article=a.title;throw failure }
                // Given up or reset just as the answer came: it must not turn up in the next draft.
                try Task.checkCancellation()
                if summarizes,!changed(hit) { edits[hit.id]=text }
            }
        }
        // Only its own: an insert that lingers after a reset must not take the task of the next one out of Cancel's reach.
        summary=task;defer { if summary == task { summary=nil } }
        let outcome=await task.result
        // The reset comes first. It cancelled the task too, and an insert that took that for Cancel would reset the search a second time, by then the draft of the next sheet.
        if resets != mine { throw SourceDraftGone() }
        if task.isCancelled { throw CancellationError() }
        // Nobody gave it up here, so a cancellation is the service's own. Passed on as one, it would close the sheet without a word.
        do { try outcome.get() } catch is CancellationError { throw SourceSummaryUnavailable(.service) }
    }
    /// The summaries of an insert while Private Cloud Compute is asked for them, so Cancel can give them up.
    private(set) var summary: Task<Void,Error>?
    /// The answer of `request`, or CancellationError as soon as the task that waits for it is given up, whichever comes first. The request is cancelled with it; if it goes on all the same, its answer reaches no one.
    nonisolated static func answer<T: Sendable>(_ request: @escaping @Sendable () async throws -> T) async throws -> T {
        // Given up before it began, nothing is sent.
        try Task.checkCancellation()
        let (stream,sink)=AsyncStream<Result<T,any Error>>.makeStream()
        let running=Task { do { sink.yield(.success(try await request())) } catch { sink.yield(.failure(error)) };sink.finish() }
        defer { running.cancel() }
        // A stream ends when the task that reads it is cancelled, whatever the request does.
        for await result in stream { return try result.get() }
        throw CancellationError()
    }
    /// The sources the card that offers to ask iOS was closed for. It stays closed for them; a source asked for the first time later brings it back.
    private(set) var closedFor: Set<Source>
    var cardClosed: Bool { undecided.allSatisfy(closedFor.contains) }
    /// What each source on the internet answered to the last "Search", kept for the filters until the next one.
    @ObservationIgnored private var answers: [Source:Result<[SourceHit],Error>]=[:]
    /// The days the last "Search" asked of Apple Weather, so the list can say for which it got none, and which days of a period chosen since it never asked.
    @ObservationIgnored private var weatherAsked: [Date]=[]
    private(set) var access: [Source:SourceAccess]=[:]
    private(set) var asking=false
    /// The requests to the internet for the words now searched, and those words, until they answer. An older one may still run, but nothing waits for it.
    private(set) var sending: (id: UUID,words: String?)?
    var busy: Bool { searching || sending != nil }
    // The draft lives here, not in the sheet, so a fold of the Duo that rebuilds the sheet keeps it.
    var text=""
    /// The words of the last "Search"; nil before the first. Typing alone searches nothing.
    private(set) var submitted: String?
    var period=SourcePeriod.any
    var what: Source?
    var fields=Set(SourceField.allCases)
    var excluded: Set<Source>=[]
    var selection: [SourceHit]=[]
    /// What the system photo picker handed over.
    var photos: [NSItemProvider]=[]
    var expanded: Set<SourceGroup>=[]
    var preview: SourceHit?
    /// What goes on the page for an article in place of its first paragraph, by the id of its hit: the text as Writing Tools or the person left it in the preview. Kept apart from the hits, so a row, the choice and the preview all read the same one.
    var edits: [String:String]=[:]
    var grouping=SourceGrouping.kind
    /// nil follows the words: by relevance with words, newest first without.
    var chosenOrder: SourceOrder?
    var order: SourceOrder { chosenOrder ?? (words.isEmpty ? .newest : .relevance) }
    private(set) var hits: [Source:[SourceHit]]=[:]
    /// Every hit by relevance once words were searched, else as each source sorts them.
    private(set) var ranked: [SourceHit]=[]
    private(set) var notes: [Source:LocalizedStringResource]=[:]
    private(set) var searching=false
    @ObservationIgnored private var generation=0 { didSet { latest.store(generation,ordering:.relaxed) } }
    /// The generation as a photo walk off the main actor sees it, so a newer search stops an older walk.
    nonisolated private let latest=Atomic(0)
    @ObservationIgnored private var rankings=0
    init(readers: any SourceReading,now: @escaping @Sendable () -> Date = { Date() },calendar: Calendar = SourceSearch.gregorian,defaults: UserDefaults?=nil) {
        self.readers=readers;self.now=now;self.calendar=calendar;self.defaults=defaults;switchedOn=Set(Source.net.filter { defaults?.bool(forKey:"sources."+$0.rawValue) ?? false });closedFor=Self.closedFor(defaults);summarizing=defaults?.bool(forKey:"sources.summaries") ?? false
    }
    /// Builds 32 and 33 kept only that the card was closed, when it asked for calendar, reminders and contacts. Photos came with Build 34 and is asked for once more.
    static func closedFor(_ defaults: UserDefaults?) -> Set<Source> {
        Set((defaults?.stringArray(forKey:"sources.cardClosedFor") ?? (defaults?.bool(forKey:"sources.cardClosed") == true ? ["calendar","reminders","contacts"] : [])).compactMap(Source.init(rawValue:)))
    }
    func turn(_ source: Source,on: Bool) {
        if on { switchedOn.insert(source) } else { switchedOn.remove(source) }
        defaults?.set(on,forKey:"sources."+source.rawValue);access[source]=on ? .authorized : .off;answers[source]=nil;if !on && what == source { what=nil }
    }
    func closeCard() { closedFor=Set(Source.device);defaults?.set(Source.device.map(\.rawValue),forKey:"sources.cardClosedFor") }
    var undecided: [Source] { Source.allCases.filter { access[$0] == .notDetermined } }
    /// The words of the last "Search".
    var words: String { (submitted ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
    /// A source on the internet shows only where nothing hides it. A place or an article has no date, so a period hides it; the days of the weather are what the period asks for.
    private func shown(_ source: Source) -> Bool { access[source]?.canRead == true && !excluded.contains(source) && (what ?? source) == source && (period == .any || source == .weather) }
    /// Also when the sheet is closed from outside, as by folding the Duo shut: a photo still loading is given up with it. Else it landed later without the text chosen with it, and the page could not save until then.
    /// A summary on its way is given up as well, so no further article goes out for a draft that is gone.
    func reset() { loading?.cancel();summary?.cancel();resets += 1;generation += 1;missing=0;text="";submitted=nil;period = .any;what=nil;fields=Set(SourceField.allCases);excluded=[];selection=[];photos=[];expanded=[];preview=nil;edits=[:];grouping = .kind;chosenOrder=nil;hits=[:];ranked=[];notes=[:];searching=false;sending=nil;answers=[:] }
    /// The pictures of the draft: the photos chosen among the hits, then what the picker handed over.
    var pictures: [SourcePicture] { selection.compactMap { if case .photo(let p)=$0 { .library(p) } else { nil } }+photos.map(SourcePicture.picked) }
    /// One insert steps ten pictures aside, each from the one before; an eleventh would lie on the tenth. So the draft takes ten, as the system picker does.
    nonisolated static let pictureLimit=10
    var picturesFull: Bool { pictures.count >= Self.pictureLimit }
    /// What the picker handed over, as far as the draft has room.
    func pick(_ items: [NSItemProvider]) { photos += items.prefix(max(0,Self.pictureLimit-pictures.count)) }
    /// Pictures of the draft that could not be had and that no alert has named yet. A failure later in the same insert must not lose them.
    @ObservationIgnored var missing=0
    /// Each picture leaves the draft as it lands, so a retry does not bring it twice. It leaves by identity: the draft may have changed while it loaded.
    /// One that cannot be loaded, or that the import refuses, leaves the draft too and is counted, so the others and the text still arrive. Any other failure stops here.
    @discardableResult func insertPhotos(_ picture: @MainActor (SourcePicture,Int) async throws -> Void) async throws -> Int {
        var offset=0;let mine=resets
        while let next=pictures.first {
            do { try await picture(next,offset);offset += 1 } catch is SourcePhotoUnavailable { missing += 1 } catch NotebookError.invalidAsset { missing += 1 }
            // A reset while this picture was stored or a picked one loaded emptied the draft. The insert ends as a cancelled one, else that picture stayed on the page alone.
            if resets != mine { throw CancellationError() }
            switch next { case .library(let p): selection.removeAll { $0.id == SourceHit.photo(p).id };case .picked(let item): photos.removeAll { $0 == item } }
        }
        return missing
    }
    func refresh() async { for source in Source.allCases { access[source]=Source.net.contains(source) ? (switchedOn.contains(source) ? .authorized : .off) : await readers.access(source) };canSummarize=await readers.summarizes() }
    func ask(_ source: Source) async {
        let current=await readers.access(source)
        access[source]=current == .notDetermined ? await readers.requestAccess(source) : current
    }
    /// One system question after the other, for every source iOS has not asked about yet.
    func askAll() async {
        guard !asking else { return }
        asking=true;defer { asking=false }
        await refresh()
        for source in undecided { await ask(source) }
    }
    /// The load of a library photo for the page while it runs, so Cancel can give it up, and how far iCloud has sent it; nil while the photo comes from the device.
    private(set) var loading: Task<Data,Error>?
    private(set) var cloud: Double?
    @ObservationIgnored private var loads=0
    /// Counts the resets, so an insert that was running when the sheet was closed from outside can tell.
    @ObservationIgnored private var resets=0
    /// Beside its summaries the one part of an insert that can be given up: nothing of this picture is on the page yet. A load that was given up counts as given up however it ended:
    /// with the picture after all, or with a failure that would else pass as one picture that could not be had.
    func load(_ photo: SourcePhoto) async throws -> Data {
        loads += 1;let mine=loads,readers=readers
        let task=Task { [weak self] in try await readers.picture(photo) { sent in Task { @MainActor in if let self,self.loads == mine,self.loading != nil { self.cloud=sent } } } }
        loading=task;defer { loading=nil;cloud=nil }
        let outcome=await task.result
        if task.isCancelled { throw CancellationError() }
        return try outcome.get()
    }
    /// What Cancel gives up during an insert: the photo that loads, or the summaries that are fetched.
    func stopLoading() { loading?.cancel();summary?.cancel() }
    /// By identity: the same entry read again in a later search is the same choice.
    /// Whether the preview left an article with another text than its first paragraph.
    func changed(_ hit: SourceHit) -> Bool {
        guard case .article(let a)=hit,let text=edits[hit.id].map(SourceText.body),!text.isEmpty else { return false }
        return text != SourceText.body(a.intro)
    }
    func toggle(_ hit: SourceHit) { if let index=selection.firstIndex(where: { $0.id == hit.id }) { selection.remove(at:index) } else if hit.source != .photos || !picturesFull { selection.append(hit) } }
    /// The results as "Arrange" asks, each group in the place of its first hit.
    var groups: [(key: SourceGroup,hits: [SourceHit])] {
        let order=order,shown=order == .relevance ? ranked : ranked.sorted { a,b in
            if order == .newest,a.date != b.date { return (a.date ?? .distantPast)>(b.date ?? .distantPast) }
            let names=a.parts.title.localizedStandardCompare(b.parts.title)
            return names == .orderedSame ? a.id<b.id : names == .orderedAscending
        }
        var groups: [(key: SourceGroup,hits: [SourceHit])]=[]
        for hit in shown {
            let key: SourceGroup=switch grouping { case .kind:.kind(hit.source);case .source:.source(hit.source);case .day:hit.date.map { .day(calendar.startOfDay(for:$0)) } ?? .undated;case .none:.all }
            if let index=groups.firstIndex(where: { $0.key == key }) { groups[index].hits.append(hit) } else { groups.append((key,[hit])) }
        }
        return groups
    }
    /// What the list says when the sources found nothing.
    var nothingFound: LocalizedStringResource { !words.isEmpty ? "No results for “\(words)”" : period != .any ? "Nothing planned in this period" : "No matches" }
    /// "Search" or return: these words are searched, and every group starts closed. Only here does text go to the internet.
    func submit() async {
        // The same words again wait on to the answer still coming for them.
        submitted=text;if sending?.words != submitted { sending=nil };expanded=grouping == .none ? [.all] : [];preview=nil;answers=[:]
        await refresh()
        let sent=submitted,words=words,readers=readers,place=Self.weatherPlace(words,what:what) ?? "",days=Self.weatherDays(period,now:now(),calendar:calendar)
        // Only words meant for a name or content go out; the internet matches them in its own way, so they are not matched again here.
        // Weather is asked only for a place, so a search for a person never reaches Apple Weather.
        let asked=words.isEmpty || fields.isDisjoint(with:[.title,.content]) ? [] : Source.net.filter { shown($0) && ($0 != .weather || !place.isEmpty) }
        guard !asked.isEmpty else { return await search() }
        if asked.contains(.weather) { weatherAsked=days }
        async let local: Void=search()
        let request=UUID();sending=(request,sent);defer { if sending?.id == request { sending=nil } }
        await withTaskGroup(of:(Source,Result<[SourceHit],Error>).self) { group in
            for source in asked { group.addTask { (source,await Self.ask(source,source == .weather ? place : words,days,readers)) } }
            // A newer search without a request keeps the answer; newer words drop it, and so does a newer request for the same words, whose answer is the one that counts.
            for await (source,answer) in group where sending?.id == request && switchedOn.contains(source) { answers[source]=answer;if shown(source) { await show(source,answer) } }
        }
        await local
    }
    nonisolated static func ask(_ source: Source,_ words: String,_ days: [Date],_ readers: any SourceReading) async -> Result<[SourceHit],Error> {
        do {
            switch source {
            case .places: return .success(try await readers.places(words).map(SourceHit.place))
            case .weather: return .success(try await readers.weather(words,days:days).map(SourceHit.weather))
            default: return .success(try await readers.articles(words).map(SourceHit.article))
            }
        } catch { return .failure(error) }
    }
    /// Searches the words of the last "Search" with the filters as they are now. The internet sources show what they answered then.
    func search() async {
        generation += 1;let current=generation
        await refresh()
        guard current == generation,!Task.isCancelled else { return }
        let text=words,now=self.now(),calendar=self.calendar,readers=self.readers,fields=self.fields,what=self.what
        let interval=period.interval(now:now,calendar:calendar),live: @Sendable () -> Bool={ [self] in latest.load(ordering:.relaxed) == current },sources=Source.device.filter { source in access[source]?.canRead == true && !excluded.contains(source) && what.map { $0 == source } ?? true }
        hits=[:];ranked=[];notes=[:];searching=submitted != nil && (!text.isEmpty || interval != nil || what != nil)
        guard searching else { return }
        for source in Source.net where shown(source) { await show(source,answers[source] ?? .success([])) }
        await withTaskGroup(of:(Source,Result<[SourceHit],Error>,Bool).self) { group in
            for source in sources { group.addTask { let found=await Self.find(source,text:text,fields:fields,interval:interval,all:what == source,now:now,readers:readers,calendar:calendar,live:live);return (source,found.0,found.cut) } }
            // A late answer of an older search is dropped, and a filter search given up leaves quietly; each source's answer replaces its last one.
            for await (source,result,cut) in group where current == generation && !Task.isCancelled { await show(source,result,cut:cut) }
        }
        if current == generation,!Task.isCancelled { searching=false }
    }
    /// Puts one source's answer in the results and ranks them again, off the main actor; only the latest ranking is shown.
    private func show(_ source: Source,_ result: Result<[SourceHit],Error>,cut: Bool=false) async {
        switch result {
        case .success(var found):
            // A filter sends nothing: of the days the last Search got, those of the period as it is now show.
            if source == .weather { let days=Self.weatherDays(period,now:now(),calendar:calendar);found.removeAll { hit in !days.contains { $0 == hit.date } } }
            hits[source]=Array(found.prefix(Self.limit));notes[source]=source == .weather ? weatherNote : nil
            if found.count>Self.limit { notes[source]="\(String(localized:source.title)): only the first 500 results. Add a word to narrow it down." }
            else if cut { notes[source]="\(String(localized:source.title)): only the newest \(DeviceSources.walkLimit) photos and videos were searched." }
        // A place Apple Maps does not know is nothing found, not a failure.
        case .failure(let error): hits[source]=[];notes[source]=nil;if !(error is SourcePlaceUnknown) { notes[source]="\(String(localized:source.title)) could not be read. Try again in a moment." }
        }
        let all=Source.allCases.flatMap { hits[$0] ?? [] },text=words,fields=fields,current=generation
        rankings += 1;let mine=rankings
        let order=text.isEmpty ? all : await Task.detached(priority:.userInitiated) { SourceRanking.ranked(all,text:text,fields:fields) }.value
        if mine == rankings,current == generation { ranked=order }
    }
    /// What the list says of weather beside its days: that a place is missing, that the period now holds days the last Search did not ask, that a long period was asked only in part, or for which of the days asked Apple Weather had nothing.
    private var weatherNote: LocalizedStringResource? {
        // Under "What: Weather" the whole text is the place, so there the example is the place alone.
        if Self.weatherPlace(words,what:what) == "" { return what == .weather ? "Type a place, for example “Stuttgart”." : "Type a place, for example “Weather Stuttgart”." }
        guard case .success(let found)?=answers[.weather] else { return nil }
        let title=String(localized:Source.weather.title),shown=Self.weatherDays(period,now:now(),calendar:calendar)
        // A filter sends nothing. Days of a wider period that the last Search did not ask are unknown, not empty, and only the next Search can ask for them.
        if !shown.allSatisfy(weatherAsked.contains) { return "\(title): tap “Search” to ask for the days of this period." }
        let format=Date.FormatStyle(locale:SourceText.locale,calendar:calendar,timeZone:calendar.timeZone).day().month(.abbreviated)
        // Only the days of the period as it is now: a narrower filter does not name days it hides anyway.
        let missing=shown.filter { day in !found.contains { $0.date == day } }.map { $0.formatted(format) }.formatted(.list(type:.and))
        // A period longer than one Search asks: the list says which of its days were asked, so the rest does not read as days without weather.
        if period.interval(now:now(),calendar:calendar).map({ $0.duration>Double(Self.weatherLimit)*86_400 }) ?? false { return missing.isEmpty ? "\(title): only the \(Self.weatherLimit) days of this period nearest to today were asked." : "\(title): only the \(Self.weatherLimit) days of this period nearest to today were asked. No data for \(missing)." }
        return missing.isEmpty ? nil : "\(title): no data for \(missing)."
    }
    /// The place a search asks the weather for. Under "What: Weather" the whole text is the place; else the text must hold the word "Wetter" or "Weather", and the rest of it is the place.
    /// nil: the search does not ask for weather. Empty: it asks, but names no place.
    nonisolated static func weatherPlace(_ words: String,what: Source?) -> String? {
        var parts=words.split(whereSeparator:\.isWhitespace).map(String.init)
        if what != .weather {
            guard let word=parts.firstIndex(where: { ["wetter","weather"].contains($0.lowercased()) }) else { return nil }
            // Only this one goes: "Wetter Wetter" asks for the town of that name.
            parts.remove(at:word)
        }
        return parts.joined(separator:" ")
    }
    /// The most days one Search asks of Apple Weather.
    nonisolated static let weatherLimit=10
    /// The days asked of Apple Weather, earliest first: today and the two after it, or the days of the period. Of a period longer than `weatherLimit` days those nearest to today: its first where it lies ahead, its last where it lies behind.
    nonisolated static func weatherDays(_ period: SourcePeriod,now: Date,calendar: Calendar) -> [Date] {
        guard let interval=period.interval(now:now,calendar:calendar) else { return (0..<3).compactMap { calendar.date(byAdding:.day,value:$0,to:calendar.startOfDay(for:now)) } }
        // A period that lies behind ends now, so its days are counted back from today. Counted from its start, four weeks back asked their oldest days and left out yesterday.
        let ahead=interval.end>now,edge=calendar.startOfDay(for:ahead ? interval.start : interval.end),first=calendar.startOfDay(for:interval.start)
        return (0..<weatherLimit).compactMap { calendar.date(byAdding:.day,value:ahead ? $0 : $0-weatherLimit+1,to:edge) }.filter { $0 >= first && $0<interval.end }
    }
    /// The start of the same date in another calendar: Apple Weather counts a day in the time zone of the place, the list in the one of the device.
    nonisolated static func sameDay(_ date: Date,of from: Calendar,in to: Calendar) -> Date { to.date(from:from.dateComponents([.year,.month,.day],from:date)) ?? date }
    /// `all` lists the contacts or the photos without words, as "What" asks. `live` turns false once a newer search started. `cut`: the photo walk ended at its bound.
    nonisolated static func find(_ source: Source,text: String,fields: Set<SourceField>,interval: DateInterval?,all: Bool=false,now: Date,readers: any SourceReading,calendar: Calendar,live: @escaping @Sendable () -> Bool={ true }) async -> (Result<[SourceHit],Error>,cut: Bool) {
        do {
            try Task.checkCancellation()
            switch source {
            case .calendar:
                var events=try await readers.events(in:interval ?? anytime(now,calendar)).filter { e in matches(text,SourceHit.event(e).words(fields)) && interval.map { overlaps(e,$0) } ?? true }
                if interval == nil { events=nearest(events,to:now) } else { events.sort { order($0,calendar) < order($1,calendar) } }
                return (.success(events.map(SourceHit.event)),false)
            case .reminders:
                let reminders=try await readers.reminders().filter { r in matches(text,SourceHit.reminder(r).words(fields)) && interval.map { due(r,in:$0) } ?? true }
                return (.success(reminders.sorted { ($0.due ?? .distantFuture,$0.title) < ($1.due ?? .distantFuture,$1.title) }.map(SourceHit.reminder)),false)
            case .contacts:
                // A contact has no date, so a period hides it; it takes words, or "What: Contacts", to find one.
                guard !text.isEmpty || all,interval == nil else { return (.success([]),false) }
                let contacts=try await readers.contacts().filter { matches(text,SourceHit.contact($0).words(fields)) }
                return (.success(contacts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(SourceHit.contact)),false)
            case .photos:
                // The library is too large to list without words, a period or "What".
                guard !text.isEmpty || interval != nil || all else { return (.success([]),false) }
                // One more than the limit, so the note can say there were more.
                let photos=try await readers.photos(in:interval,limit:limit+1,live:live) { matches(text,SourceHit.photo($0).words(fields)) }
                return (.success(photos.found.map(SourceHit.photo)),photos.cut)
            case .places,.wikipedia,.weather: return (.success([]),false)
            }
        } catch { return (.failure(error),false) }
    }
    /// Every word must be found somewhere in the hit.
    nonisolated static func matches(_ text: String,_ fields: [String]) -> Bool {
        let content=fields.joined(separator:"\n")
        return text.split(whereSeparator:\.isWhitespace).allSatisfy { content.localizedStandardContains(String($0)) }
    }
    /// Why a hit matched: a searched line holding a word, cut around it, that the row does not show yet. A hit found by its name needs none.
    /// A word the row does not show yet picks the line first, and digits typed together show the phone they belong to.
    nonisolated static func excerpt(_ hit: SourceHit,text: String,fields: Set<SourceField>,shown: [String]=[]) -> String? {
        // Wikipedia says itself where it found the words.
        if case .article(let a)=hit { return a.excerpt.isEmpty ? nil : a.excerpt }
        let words=text.split(whereSeparator:\.isWhitespace).map(String.init),parts=hit.parts
        guard !words.isEmpty,!(fields.contains(.title) && words.allSatisfy { parts.title.localizedStandardContains($0) }) else { return nil }
        let lines=((fields.contains(.content) ? parts.content : [])+(fields.contains(.context) ? [parts.context] : [])).flatMap { $0.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) } }
        // Seen is what the row shows of the hit itself. Its date and time are no searched text: "1000" in "10:00-11:00" or "Jan" in a January date said nothing of the note that matched.
        // Digits typed together are on the row where a shown number holds them between its spaces.
        let seen=[parts.title]+lines.filter { line in shown.contains { $0.localizedStandardContains(line) } },unseen=words.filter { word in !seen.contains { $0.localizedStandardContains(word) || word.allSatisfy(\.isNumber) && $0.filter(\.isNumber).contains(word) } }
        guard !unseen.isEmpty else { return nil }
        var phones: [String]=[]
        if fields.contains(.content),case .contact(let c)=hit { phones=c.phones.map(\.value).filter { phone in !shown.contains { $0.localizedStandardContains(phone) } } }
        for wanted in [unseen,words] {
            for line in lines where !shown.contains(where: { $0.localizedStandardContains(line) }) {
                guard let found=wanted.lazy.compactMap({ line.localizedStandardRange(of:$0) }).first else { continue }
                let start=line.index(found.lowerBound,offsetBy:-30,limitedBy:line.startIndex) ?? line.startIndex,end=line.index(found.upperBound,offsetBy:50,limitedBy:line.endIndex) ?? line.endIndex
                return (start>line.startIndex ? "…" : "")+line[start..<end]+(end<line.endIndex ? "…" : "")
            }
            if let phone=phones.first(where: { phone in wanted.contains { word in word.allSatisfy(\.isNumber) && phone.filter(\.isNumber).contains(word) } }) { return phone }
        }
        return nil
    }
    /// The first frame of a video, as JPEG: it keeps a 4K frame far below the import limit, and the import makes a PNG of it anyway.
    nonisolated static func firstFrame(_ video: AVAsset) async throws -> Data {
        let generator=AVAssetImageGenerator(asset:video);generator.appliesPreferredTrackTransform=true;generator.maximumSize=CGSize(width:4096,height:4096)
        guard let data=UIImage(cgImage:try await generator.image(at:.zero).image).jpegData(compressionQuality:0.9) else { throw SourcePhotoUnavailable() }
        return data
    }
    nonisolated static func overlaps(_ e: SourceEvent,_ i: DateInterval) -> Bool { e.end == e.start ? e.start >= i.start && e.start<i.end : e.start<i.end && e.end>i.start }
    nonisolated static func due(_ r: SourceReminder,in i: DateInterval) -> Bool { r.due.map { $0 >= i.start && $0<i.end } ?? false }
    /// Two years back to just under two years ahead: EventKit cuts a predicate at four years.
    nonisolated static func anytime(_ now: Date,_ calendar: Calendar) -> DateInterval {
        let start=calendar.date(byAdding:.year,value:-2,to:now) ?? now,ahead=calendar.date(byAdding:.year,value:2,to:now) ?? now
        return DateInterval(start:start,end:max(start,calendar.date(byAdding:.day,value:-1,to:ahead) ?? ahead))
    }
    /// Without a period a series shows once, with the occurrence closest to now, and the closest come first.
    nonisolated static func nearest(_ events: [SourceEvent],to now: Date) -> [SourceEvent] {
        func distance(_ e: SourceEvent) -> TimeInterval { abs(e.start.timeIntervalSince(now)) }
        var best: [Substring:SourceEvent]=[:]
        for e in events { let series=e.id[..<(e.id.lastIndex(of:"@") ?? e.id.endIndex)];if best[series].map({ distance($0)>distance(e) }) ?? true { best[series]=e } }
        return best.values.sorted { (distance($0),$0.id) < (distance($1),$1.id) }
    }
    /// By day, then what has no time of day, then by time and title.
    nonisolated static func order(_ e: SourceEvent,_ calendar: Calendar) -> (Date,Int,Date,String) { (calendar.startOfDay(for:e.start),e.allDay ? 0 : 1,e.start,e.title) }
    nonisolated static func order(_ r: SourceReminder,_ calendar: Calendar) -> (Date,Int,Date,String) { let due=r.due ?? .distantFuture;return (calendar.startOfDay(for:due),r.timed ? 1 : 0,due,r.title) }
}

/// The text a choice of hits becomes on the page, with the page's own marks for headings, bullets and checklists.
enum SourceText {
    /// The app's language with the region and the temperature unit of the device: labels and dates come in one language, in the order and the units the device shows.
    static var locale: Locale { locale(language:Bundle.main.preferredLocalizations.first ?? "en",device:.current) }
    static func locale(language: String,device: Locale) -> Locale {
        // The region is part of a locale's language. Replaced without it, every device outside the USA that runs the app in English counted in Fahrenheit and wrote its dates the American way.
        var components=Locale.Components(locale:device),parts=Locale.Language.Components(identifier:language)
        parts.region=device.region;components.languageComponents=parts
        // A locale made of parts has no place for the unit set under Temperature in Settings, so its identifier carries it: the keyword "mu", whose values are "celsius" and "fahrenhe".
        let name=Locale(components:components).identifier,unit=UnitTemperature(forLocale:device,usage:.weather) == .fahrenheit ? "fahrenhe" : "celsius"
        return Locale(identifier:name+(name.contains("@") ? ";" : "@")+"mu="+unit)
    }
    /// `edits` holds, by the id of its hit, what the preview made of an article. An appointment that began before `since` stands under the day of `since`, the first day the page is about.
    static func lines(_ hits: [SourceHit],edits: [String:String]=[:],now: Date,calendar: Calendar,locale: Locale,since: Date?=nil) -> String {
        let format=Date.FormatStyle(locale:locale,calendar:calendar,timeZone:calendar.timeZone)
        func label(_ key: String) -> String { Self.label(key,locale) }
        func heading(_ day: Date) -> String {
            let style=calendar.isDate(day,equalTo:now,toGranularity:.year) ? format.weekday(.wide).day().month(.wide) : format.weekday(.wide).day().month(.wide).year()
            return plain(day.formatted(style))
        }
        var dated: [(day: Date?,order: (Int,Date,String),text: [String])]=[],contacts: [String]=[],weather: [String]=[],legal: URL?
        for hit in hits {
            switch hit {
            case .event(let e):
                var text=[TextParagraph.bulletMark+entry(e,calendar:calendar,locale:locale)]
                if !e.people.isEmpty { text.append(String(format:label("With: %@"),e.people.prefix(5).map(plain).joined(separator:", ")+(e.people.count>5 ? " +\(e.people.count-5)" : ""))) }
                dated.append((max(calendar.startOfDay(for:e.start),since ?? .distantPast),(e.allDay ? 0 : 1,e.start,title(e,locale)),text))
            case .reminder(let r):
                dated.append((r.due.map { calendar.startOfDay(for:$0) },(r.timed ? 1 : 2,r.due ?? .distantFuture,title(r,locale)),[entry(r,now:now,calendar:calendar,locale:locale)]))
            case .contact(let c):
                let name=[c.name,c.organization,c.emails.first?.value ?? "",c.phones.first?.value ?? ""].map(plain).first { !$0.isEmpty } ?? label("No name")
                var text=[name],seen=Set<String>()
                let role=[c.jobTitle,c.department,c.organization].map(plain).filter { !$0.isEmpty && $0 != name }.joined(separator:", ")
                if !role.isEmpty { text.append(role) }
                for p in c.phones where seen.insert("p"+p.value.filter(\.isNumber)).inserted { text.append((plain(p.label).isEmpty ? label("Phone") : plain(p.label))+": "+plain(p.value)) }
                for m in c.emails where seen.insert("m"+m.value.lowercased()).inserted { text.append(label("Email")+": "+plain(m.value)) }
                for a in c.addresses {
                    let address=a.value.split(whereSeparator:\.isNewline).map { plain(String($0)) }.filter { !$0.isEmpty }.joined(separator:", ")
                    if seen.insert("a"+address).inserted { text.append(label("Address")+": "+address) }
                }
                contacts.append(text.joined(separator:"\n"))
            case .place(let p):
                var text=[plain(p.name)]
                if !p.address.isEmpty { text.append(label("Address")+": "+plain(p.address)) }
                if !p.phone.isEmpty { text.append(label("Phone")+": "+plain(p.phone)) }
                if let url=p.url { text.append(label("Website")+": "+url.absoluteString) }
                text.append(label("Apple Maps")+": "+p.mapLink.absoluteString)
                contacts.append(text.joined(separator:"\n"))
            case .article(let a):
                // An edit emptied again is no edit: the first paragraph comes as Wikipedia wrote it.
                let text=edits[hit.id].map(body).flatMap { $0.isEmpty ? nil : $0 } ?? body(a.intro)
                contacts.append(([plain(a.title)]+text+[licence(a,locale,edited:text != body(a.intro) && text != body(a.lead))]).joined(separator:"\n"))
            case .weather(let w):
                weather.append(plain(String(format:label("Weather %@, %@: %@, %@ to %@, chance of precipitation %@"),w.place,w.day.formatted(format.weekday(.wide).day().month(.wide).year()),w.condition,degrees(w.low,locale),degrees(w.high,locale),percent(w.chance,locale))))
                legal=legal ?? w.legal
            // A photo goes on the page as a picture.
            case .photo: break
            }
        }
        // Undated reminders close the days under a heading of their own.
        dated.sort { ($0.day ?? .distantFuture,$0.order.0,$0.order.1,$0.order.2) < ($1.day ?? .distantFuture,$1.order.0,$1.order.1,$1.order.2) }
        var days: [String]=[],shown: Date??=nil
        for entry in dated {
            if shown != .some(entry.day) { shown = .some(entry.day);days.append(TextParagraph.titleMark+(entry.day.map(heading) ?? label("No date"))) }
            days += entry.text
        }
        // Apple asks for its mark and the address of its other data sources wherever its weather goes: one line after the days of one insert.
        if let legal { contacts.append((weather+[String(format:label("Source: %@, %@"),weatherMark,legal.absoluteString)]).joined(separator:"\n")) }
        return ([days.joined(separator:"\n")].filter { !$0.isEmpty }+contacts).joined(separator:"\n\n")
    }
    static func title(_ e: SourceEvent,_ locale: Locale) -> String { plain(e.title).isEmpty ? label("Untitled",locale) : plain(e.title) }
    static func title(_ r: SourceReminder,_ locale: Locale) -> String { plain(r.title).isEmpty ? label("Untitled",locale) : plain(r.title) }
    static func time(_ date: Date,_ calendar: Calendar,_ locale: Locale) -> String { plain(date.formatted(Date.FormatStyle(date:.omitted,time:.shortened,locale:locale,calendar:calendar,timeZone:calendar.timeZone))) }
    /// An appointment as one line of the page, without its mark. `compact` is for one row of a planner: times of one day and the title, no place and no "until".
    static func entry(_ e: SourceEvent,compact: Bool=false,calendar: Calendar,locale: Locale) -> String {
        func label(_ key: String) -> String { Self.label(key,locale) }
        func time(_ date: Date) -> String { Self.time(date,calendar,locale) }
        func short(_ date: Date) -> String { plain(date.formatted(Date.FormatStyle(locale:locale,calendar:calendar,timeZone:calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))) }
        let title=Self.title(e,locale)
        if compact { return e.allDay ? title : time(e.start)+(e.end>e.start && calendar.isDate(e.end,inSameDayAs:e.start) ? "-"+time(e.end) : "")+" "+title }
        let tail=(e.location.isEmpty ? "" : " ("+plain(e.location)+")")+(e.canceled ? " ("+label("canceled")+")" : "")
        let line: String
        if e.allDay {
            let last=calendar.date(byAdding:.day,value:-1,to:e.end) ?? e.start
            line=label("All day")+(calendar.isDate(last,inSameDayAs:e.start) ? "" : " "+String(format:label("until %@"),short(last)))+": "+title
        } else if calendar.isDate(e.end,inSameDayAs:e.start) {
            line=time(e.start)+(e.end>e.start ? "-"+time(e.end) : "")+" "+title
        } else { line=time(e.start)+" "+String(format:label("until %@"),short(e.end)+", "+time(e.end))+": "+title }
        return line+tail
    }
    /// An open reminder as a checklist line of the page.
    static func entry(_ r: SourceReminder,now: Date,calendar: Calendar,locale: Locale) -> String {
        let overdue=r.due.map { r.timed ? $0<now : $0<calendar.startOfDay(for:now) } ?? false
        return TextParagraph.openBox+(r.timed ? r.due.map { time($0,calendar,locale)+" " } ?? "" : "")+title(r,locale)+(overdue ? " ("+label("overdue",locale)+")" : "")
    }
    /// The lines of a text as they go on the page.
    static func body(_ text: String) -> [String] { text.split(whereSeparator:\.isNewline).map { plain(String($0)) }.filter { !$0.isEmpty } }
    /// Under every article on the page: its licence asks for the source, the licence and the address, and for a word where the text is no longer Wikipedia's own.
    static func licence(_ a: SourceArticle,_ locale: Locale,edited: Bool=false) -> String {
        String(format:label(edited ? "Source: Wikipedia, “%@”, edited, CC BY-SA 4.0, %@" : "Source: Wikipedia, “%@”, CC BY-SA 4.0, %@",locale),plain(a.title),address(a.url))
    }
    /// The address as a browser shows it: letters stand as themselves, so an umlaut is not three lines of percent signs. Everything else stays encoded, and the text still leads to the article.
    static func address(_ url: URL) -> String {
        let raw=url.absoluteString,path=url.path(percentEncoded:true)
        guard !path.isEmpty,let range=raw.range(of:path),let decoded=path.removingPercentEncoding else { return raw }
        // One by one: the encoder of the system leaves no letter beyond ASCII alone, whatever set it is given.
        return raw.replacingCharacters(in:range,with:decoded.map { $0.isLetter && !$0.isASCII ? String($0) : String($0).addingPercentEncoding(withAllowedCharacters:.urlPathAllowed) ?? String($0) }.joined())
    }
    /// Apple's mark for its weather data, as Apple writes it in every language: its logo and "Weather".
    static let weatherMark="\u{F8FF} Weather"
    /// A temperature in whole degrees of the unit `locale` shows weather in. Rounded before it is formatted, so a little below zero reads 0 and not -0.
    static func degrees(_ value: Measurement<UnitTemperature>,_ locale: Locale) -> String {
        let unit=UnitTemperature(forLocale:locale,usage:.weather),formatter=MeasurementFormatter();formatter.locale=locale;formatter.unitOptions = .providedUnit
        return formatter.string(from:Measurement(value:value.converted(to:unit).value.rounded()+0,unit:unit))
    }
    static func percent(_ share: Double,_ locale: Locale) -> String { share.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }
    /// The second line of a day's row and preview: the condition, low to high and the chance of precipitation.
    static func weatherLine(_ w: SourceWeather,_ locale: Locale) -> String { String(format:label("%@ · %@ to %@ · Precipitation %@",locale),w.condition,degrees(w.low,locale),degrees(w.high,locale),percent(w.chance,locale)) }
    /// A label of the page text in the language of `locale`, which need not be the language the app runs in.
    static func label(_ key: String,_ locale: Locale) -> String {
        let bundle=Bundle.main.path(forResource:locale.language.languageCode?.identifier ?? "en",ofType:"lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey:key,value:key,table:nil)
    }
    /// One line of plain text: no line breaks, no direction marks, no paragraph mark of the page, and ordinary spaces and hyphens.
    static func plain(_ text: String) -> String {
        var result=String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A,0x0D,0x2028,0x2029,0x00A0,0x2007,0x2009,0x202F: result.append(" ")
            case 0x2013,0x2014: result.append("-")
            case 0x200E,0x200F,0x202A...0x202E,0x2060: break
            default: result.append(scalar)
            }
        }
        return String(result).split(separator:" ").joined(separator:" ")
    }
}

#if DEBUG
/// Fixed appointments, reminders, contacts and photos around `now`, for tests and for the launch hook MEETINGBOOK_SOURCES_FIXTURE.
actor FixtureSources: SourceReading {
    private var state: [Source:SourceAccess]
    private(set) var requests: [Source]=[]
    /// Every text sent to the fake Apple Maps.
    private(set) var placeRequests: [String]=[]
    /// Every text sent to the fake Wikipedia.
    private(set) var articleRequests: [String]=[]
    /// Every text sent to the fake Private Cloud Compute, and what it answers with in place of a summary, if it is to fail.
    private(set) var summaryRequests: [String]=[]
    private var summaryFailure: (any Error)?
    func failSummaries(_ failure: (any Error)?) { summaryFailure=failure }
    func summarizes() async -> Bool { true }
    /// The first sentence of the text stands in for its summary. Held like a request to Wikipedia, it answers on `release`.
    func summary(of text: String,language: String) async throws -> String {
        summaryRequests.append(text)
        if holding.contains(.wikipedia) || stalls { await withCheckedContinuation { held.append($0) } }
        if let summaryFailure { throw summaryFailure }
        return "Kurz: "+(text.split(separator:".").first.map(String.init) ?? text)+"."
    }
    /// Every place sent to the fake Apple Maps for its weather, and the days asked with the last one.
    private(set) var weatherRequests: [String]=[],weatherDays: [Date]=[]
    /// Every photo a walk looked at.
    private(set) var photosWalked=0
    private let now: Date,calendar: Calendar
    private var holding: Set<Source>=[],held: [CheckedContinuation<Void,Never>]=[]
    /// Every summary waits for `release`, so a UI test can give one up while it is fetched.
    private let stalls: Bool
    init(_ state: [Source:SourceAccess],now: Date = Date(),calendar: Calendar = SourceSearch.gregorian,stalls: Bool=false) { self.state=state;self.now=now;self.calendar=calendar;self.stalls=stalls }
    init?(_ name: String) {
        let all: (SourceAccess) -> [Source:SourceAccess]={ access in Dictionary(uniqueKeysWithValues:Source.allCases.map { ($0,access) }) }
        switch name {
        case "unasked": self.init(all(.notDetermined))
        case "allowed": self.init(all(.authorized))
        case "stalled": self.init(all(.authorized),stalls:true)
        case "denied": self.init(all(.denied))
        case "limited": self.init([.calendar:.authorized,.reminders:.authorized,.contacts:.limited,.photos:.limited])
        default: return nil
        }
    }
    func access(_ source: Source) -> SourceAccess { state[source] ?? .notDetermined }
    func requestAccess(_ source: Source) -> SourceAccess {
        requests.append(source)
        if state[source] == nil || state[source] == .notDetermined { state[source] = .authorized }
        return state[source]!
    }
    /// Holds every contacts read, photo walk or request to the internet until `release`, so a test can let an older search answer late.
    func hold(_ source: Source = .contacts) { holding.insert(source) }
    var waiting: Bool { !held.isEmpty }
    var waitingCount: Int { held.count }
    func release() { holding=[];held.forEach { $0.resume() };held=[] }
    private func at(_ day: Int,_ hour: Int,_ minute: Int=0) -> Date {
        calendar.date(byAdding:DateComponents(day:day,hour:hour,minute:minute),to:calendar.startOfDay(for:now))!
    }
    /// How often the appointments and the reminders were read.
    private(set) var eventReads=0,reminderReads=0
    func events(in interval: DateInterval) -> [SourceEvent] {
        eventReads += 1
        return [SourceEvent(id:"review@1",title:"Project review",start:at(0,9),end:at(0,10),location:"Room 4",people:["Anna Berg","Tom Kurz"],notes:"Join the video call"),
         SourceEvent(id:"fair@1",title:"Trade fair",start:at(0,0),end:at(3,0),allDay:true),
         SourceEvent(id:"night@1",title:"Night shift",start:at(0,22),end:at(1,6)),
         SourceEvent(id:"blank@1",title:"",start:at(1,11),end:at(1,11,30))].filter { SourceSearch.overlaps($0,interval) }
    }
    func reminders() -> [SourceReminder] {
        reminderReads += 1
        return [SourceReminder(id:"agenda",title:"Send the agenda",due:at(0,14),timed:true),SourceReminder(id:"invoice",title:"Pay the invoice",due:at(-3,0)),SourceReminder(id:"room",title:"Book the room")]
    }
    func contacts() async -> [SourceContact] {
        if holding.contains(.contacts) { await withCheckedContinuation { held.append($0) } }
        let mobile=CNLabeledValue<NSString>.localizedString(forLabel:CNLabelPhoneNumberMobile),work=CNLabeledValue<NSString>.localizedString(forLabel:CNLabelWork)
        return [SourceContact(id:"anna",name:"Anna Berg",organization:"Muster GmbH",jobTitle:"Project lead",
                              phones:[.init(label:mobile,value:"+49 170 1234567"),.init(label:work,value:"+49 555 123456"),.init(label:work,value:"+49 555 123 456")],
                              emails:[.init(label:work,value:"anna.berg@muster.de")],addresses:[.init(label:work,value:"Musterstraße 1\n12345 Musterstadt")]),
                SourceContact(id:"tom",name:"Tom Kurz",organization:"Muster GmbH",jobTitle:"Sales",phones:[.init(label:work,value:"+49 555 987654")],emails:[.init(label:work,value:"tom.kurz@muster.de")])]
    }
    /// The café answers the words of its name only.
    func places(_ text: String) async -> [SourcePlace] {
        placeRequests.append(text)
        if holding.contains(.places) { await withCheckedContinuation { held.append($0) } }
        guard text.split(separator:" ").contains(where: { "Café am Markt".localizedStandardContains($0) }) else { return [] }
        return [SourcePlace(name:"Café am Markt",identifier:"I1A2B3C",address:"Marktplatz 1, 12345 Musterstadt",phone:"+49 555 100200",url:URL(string:"https://cafe.example"),latitude:50.0,longitude:10.0)]
    }
    /// The notebook article answers its name only; "Offline" fails as without a connection.
    func articles(_ text: String) async throws -> [SourceArticle] {
        articleRequests.append(text)
        if holding.contains(.wikipedia) { await withCheckedContinuation { held.append($0) } }
        if text == "Offline" { throw URLError(.notConnectedToInternet) }
        return text.localizedStandardContains("Notizbuch") ? try DeviceSources.articles(Data(Self.wikipediaAnswer.utf8)) : []
    }
    /// Stuttgart has three invented days, today and the two after it. A place holding "Offline" fails as without a connection, and no other place is known.
    func weather(_ place: String,days: [Date]) async throws -> [SourceWeather] {
        weatherRequests.append(place);weatherDays=days
        if holding.contains(.weather) { await withCheckedContinuation { held.append($0) } }
        if place.localizedStandardContains("Offline") { throw URLError(.notConnectedToInternet) }
        guard place == "Stuttgart" else { throw SourcePlaceUnknown() }
        func degrees(_ value: Double) -> Measurement<UnitTemperature> { Measurement(value:value,unit:.celsius) }
        return [SourceWeather(place:place,day:at(0,0),condition:"Cloudy",symbol:"cloud",low:degrees(3),high:degrees(8),chance:0.4),
                SourceWeather(place:place,day:at(1,0),condition:"Rain",symbol:"cloud.rain",low:degrees(5),high:degrees(9),chance:0.8),
                SourceWeather(place:place,day:at(2,0),condition:"Mostly Clear",symbol:"sun.max",low:degrees(-0.4),high:degrees(6),chance:0.1)].filter { days.contains($0.day) }
    }
    /// What de.wikipedia.org answered to "Notizbuch", cut down to its first article.
    static let wikipediaAnswer=#"{"batchcomplete":true,"query":{"search":[{"ns":0,"title":"Notizbuch","pageid":691587,"snippet":"Ein <span class=\"searchmatch\">Notizbuch</span> ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient. Bei manuell-systematischer"}],"pages":[{"pageid":691587,"ns":0,"title":"Notizbuch","index":1,"extract":"Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient. Bei manuell-systematischer Aufzeichnung von naturwissenschaftlichen Beobachtungen oder Messungen spricht man von Beobachtungsbuch oder Feldbuch. Historische Notizbücher werden auch als Kollektaneenbuch bezeichnet.","description":"Buch zum Schreiben und Zeichnen","descriptionsource":"central","contentmodel":"wikitext","pagelanguage":"de","pagelanguagehtmlcode":"de","pagelanguagedir":"ltr","touched":"2026-11-05T13:33:52Z","lastrevid":271740102,"length":10640,"fullurl":"https://de.wikipedia.org/wiki/Notizbuch","editurl":"https://de.wikipedia.org/w/index.php?title=Notizbuch&action=edit","canonicalurl":"https://de.wikipedia.org/wiki/Notizbuch"}]}}"#
    /// None of them is from today, so a search for today's appointments shows no photos.
    var library: [SourcePhoto] {
        [SourcePhoto(id:"shot",created:at(-1,15),screenshot:true,fileName:"IMG_0416.PNG"),
         SourcePhoto(id:"board",created:at(-1,11),albums:["Workshop"],keywords:["Whiteboard"],fileName:"IMG_0415.HEIC"),
         SourcePhoto(id:"harbor",created:at(-2,18,30),favorite:true,albums:["Summer trip"],caption:"Sunset at the harbor",keywords:["Holiday","Sea"],fileName:"IMG_0412.HEIC"),
         SourcePhoto(id:"clip",created:at(-40,12),video:true,albums:["Summer trip"],caption:"Boat ride",fileName:"IMG_0390.MOV")]
    }
    func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) async throws -> (found: [SourcePhoto],cut: Bool) {
        if holding.contains(.photos) { await withCheckedContinuation { held.append($0) } }
        var found: [SourcePhoto]=[]
        for photo in library where interval.map({ $0.start <= photo.created! && photo.created!<$0.end }) ?? true {
            guard found.count<limit else { break }
            guard live() else { throw CancellationError() }
            photosWalked += 1
            if keep(photo) { found.append(photo) }
        }
        return (found,false)
    }
    func thumbnail(_ photo: SourcePhoto,side: CGFloat) -> UIImage? { Self.image(photo,size:CGSize(width:side,height:side)) }
    /// Held, the picture first reports half its way, as a photo kept in iCloud does. "gone" is a photo that cannot be had.
    func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        if holding.contains(.photos) { progress(0.5);await withCheckedContinuation { held.append($0) } }
        guard photo.id != "gone",let data=Self.image(photo,size:CGSize(width:400,height:300)).pngData() else { throw SourcePhotoUnavailable() };return data
    }
    /// A plain colour for each photo: the picture is not what the search looks at.
    private static func image(_ photo: SourcePhoto,size: CGSize) -> UIImage {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        return UIGraphicsImageRenderer(size:size,format:format).image { context in UIColor(hue:CGFloat(photo.id.utf8.reduce(0) { $0+Int($1) }%360)/360,saturation:0.6,brightness:0.8,alpha:1).setFill();context.fill(CGRect(origin:.zero,size:size)) }
    }
}
#endif
