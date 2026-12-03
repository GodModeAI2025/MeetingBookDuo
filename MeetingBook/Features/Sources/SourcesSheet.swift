import SwiftUI
import PhotosUI
import AVFoundation
import ContactsUI
import UniformTypeIdentifiers

/// The "+" search of the keyboard bar and the page menu: what the device and the sources on the internet hold, chosen together and put on the page.
/// Nothing is searched while you type: "Search" or return starts it, and a filter changed afterwards searches the same words again.
struct SourcesSheet: View {
    let picture: @MainActor (SourcePicture,Int) async throws -> Void
    let text: @MainActor (String) async throws -> Void
    /// Runs an insertion so that one undo takes all of it back.
    let together: @MainActor (@MainActor () async throws -> Void) async throws -> Void
    @Bindable private var model=SourceSearch.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.paperAppearance) private var paper
    @State private var inserting=false
    @State private var error: String?
    @State private var showingPage=false
    /// The source whose "turn it on first" was tapped; nil when the toolbar opens the page.
    @State private var asked: Source?
    @State private var picking=false
    /// Said after a hit was inserted on its own; the sheet stays for the rest of the choice.
    @State private var notice: String?
    @FocusState private var focused: Bool
    /// Before an insert: the question whether an article still as Wikipedia wrote it goes through Writing Tools first.
    @State private var offering=false
    /// The preview opened from that question brings Writing Tools up by itself.
    @State private var shortening=false
    /// The first article of the choice that its preview has not changed, where Writing Tools can be had.
    private var untouched: SourceHit? { Self.writingTools && !model.summarizes ? model.selection.first { $0.source == .wikipedia && !model.changed($0) } : nil }
    /// A summary that did not come back: why, and the insert it belonged to. The page is untouched then, and the article can still go on it as it is.
    @State private var unsummarized: (reason: String,only: SourceHit?)?
    /// Whether iOS offers Writing Tools here. They summarize as the system sees fit; the app only opens them on a text.
    static var writingTools: Bool {
        #if DEBUG
        // Under the fixture the tests decide: a simulator has Writing Tools on one Mac and none on the next.
        let hooks=ProcessInfo.processInfo.environment
        if hooks["MEETINGBOOK_SOURCES_FIXTURE"] != nil { return hooks["MEETINGBOOK_WRITING_TOOLS"] == "1" }
        #endif
        return UIWritingToolsCoordinator.isWritingToolsAvailable
    }
    /// What goes on the page for an article, read and written where the draft lives.
    private func edit(_ hit: SourceHit) -> Binding<String>? {
        guard case .article(let a)=hit else { return nil }
        return Binding(get:{ model.edits[hit.id] ?? a.intro },set:{ model.edits[hit.id]=$0 })
    }
    private var count: Int { model.selection.count+model.photos.count }
    private var readable: [Source] { Source.allCases.filter { model.access[$0]?.canRead == true && !model.excluded.contains($0) } }
    private var blocked: [Source] { Source.allCases.filter { !model.excluded.contains($0) && [.denied,.restricted].contains(model.access[$0]) } }
    private var filterKey: String { "\(model.period.rawValue)|\(model.what?.rawValue ?? "-")|\(model.fields.map(\.rawValue).sorted())|\(model.excluded.map(\.rawValue).sorted())|\(Source.allCases.map { "\(model.access[$0].map { "\($0)" } ?? "-")" })" }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                header
                List {
                    Group {
                        if !model.undecided.isEmpty && !model.cardClosed { SourcesCard(model:model) }
                        filters
                        if !blocked.isEmpty {
                            Section {
                                Label { Text("Not allowed: \(Self.names(blocked))") } icon: { Image(systemName:"lock") }
                                Button("Open Settings") { if let url=URL(string:UIApplication.openSettingsURLString) { openURL(url) } }
                            }
                        }
                        states
                        results
                    }.listRowBackground(paper.color)
                }.scrollDismissesKeyboard(.interactively)
                // A bar of its own below the list, not the glass bar over it: a row peeking out above that bar took no tap.
                .safeAreaInset(edge:.bottom,spacing:0) {
                    VStack(alignment:.leading,spacing:4) {
                        // Here and not atop the list: a hit inserted from far down came back to a list scrolled away from its top.
                        if let notice { Label(notice,systemImage:"checkmark.circle").font(.footnote) }
                        // A photo or video kept in iCloud can take long; until it is there, Cancel gives the insert up.
                        if let sent=model.cloud { ProgressView(value:sent) { Text("Loading from iCloud").font(.footnote) }.accessibilityIdentifier("sources.loading") }
                        // A summary takes as long as the connection and Apple's servers do. The line says what the spinner waits for; until the answer is there, Cancel gives the insert up.
                        if model.summary != nil { Text("Summarizing through Private Cloud Compute").font(.footnote).accessibilityIdentifier("sources.summarizing") }
                        HStack {
                            Button("Clear selection") { model.selection=[];model.photos=[] }.buttonStyle(.bordered).disabled(count == 0 || inserting).accessibilityIdentifier("sources.clearSelection")
                            Spacer()
                            Button { if untouched == nil { insertChosen() } else { offering=true } } label: { Text("Insert (\(count))") }.buttonStyle(.borderedProminent)
                                .disabled(count == 0 || inserting).overlay { if inserting { ProgressView() } }.accessibilityIdentifier("sources.insert")
                                // Asked at every insert while an article of the choice is untouched: Writing Tools take one text at a time, and "Insert as it is" ends the asking.
                                .confirmationDialog("Shorten the Wikipedia text first?",isPresented:$offering,titleVisibility:.visible) {
                                    Button("Shorten with Writing Tools") { shortening=true;model.preview=untouched }
                                    Button("Insert as it is") { insertChosen() }
                                    Button("Cancel",role:.cancel) {}
                                } message: { Text("Writing Tools can summarize an article before it goes on the page. Choose “Summary” there.") }
                        }.frame(minHeight:44)
                    }.padding(.horizontal,16).padding(.vertical,8).background(paper.color)
                }
            }
            .paperSurface()
            .navigationTitle("Insert from sources").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // While a library photo loads or the summaries are fetched, Cancel gives the insert up and the page stays as it was. Nothing else of an insert can be stopped halfway.
                ToolbarItem(placement:.cancellationAction) { Button { if inserting { model.stopLoading() } else { model.reset();dismiss() } } label: { Label("Cancel",systemImage:"xmark") }.disabled(inserting && model.loading == nil && model.summary == nil) }
                ToolbarItem(placement:.primaryAction) { Button { asked=nil;showingPage=true } label: { Label("Sources",systemImage:"tray.full") }.accessibilityIdentifier("sources.page") }
            }
            // Captured, so the page is built with the source of this tap.
            .navigationDestination(isPresented:$showingPage) { [asked] in SourcesPage(at:asked) }
            .navigationDestination(item:$model.preview) { hit in
                SourcePreview(hit:hit,selected:model.selection.contains { $0.id == hit.id },full:hit.source == .photos && model.picturesFull,inserting:inserting,edit:edit(hit),tools:Self.writingTools,opening:shortening,summarizes:model.summarizes,select:{ model.toggle(hit) },insert:{ insertChosen(only:hit) },stop:model.summary == nil ? nil : { model.stopLoading() })
                    .onDisappear { shortening=false }
            }
            .alert("Editor error",isPresented:Binding(get:{error != nil},set:{ if !$0 { error=nil } })) { Button("OK",role:.cancel) {} } message: { Text(error ?? "") }
            .alert("The article was not summarized",isPresented:Binding(get:{ unsummarized != nil },set:{ if !$0 { unsummarized=nil } }),presenting:unsummarized) { failure in
                Button("Insert as it is") { insertChosen(only:failure.only,asIs:true) }
                Button("Cancel",role:.cancel) {}
            } message: { failure in Text(failure.reason) }
            .sheet(isPresented:$picking) { PhotoPicker(words:model.words,limit:SourceSearch.pictureLimit-model.pictures.count) { model.pick($0);picking=false }.ignoresSafeArea() }
        }
        .interactiveDismissDisabled(count>0 || inserting)
        // Also on coming back from Settings, where "Open Settings" leads.
        .task(id:scenePhase) { if scenePhase == .active { await model.refresh() } }
        // A filter waits a moment, so quick changes in a row read the sources once.
        .task(id:filterKey) {
            guard model.submitted != nil else { return }
            try? await Task.sleep(for:.milliseconds(250))
            if !Task.isCancelled { await model.search() }
        }
        // One group without a name shows its hits at once.
        .onChange(of:model.grouping) { _,new in if new == .none { model.expanded.insert(.all) } }
    }
    private var header: some View {
        HStack(spacing:8) {
            HStack(spacing:8) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("What are you looking for?",text:$model.text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.search).focused($focused).onSubmit(submit).frame(minHeight:44).accessibilityIdentifier("sources.field")
                if !model.text.isEmpty {
                    Button { model.text="" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary).frame(minWidth:44,minHeight:44).contentShape(Rectangle()) }
                        .accessibilityLabel("Clear search").accessibilityIdentifier("sources.clear")
                }
            }.padding(.leading,12).background(Color(uiColor:.tertiarySystemFill),in:RoundedRectangle(cornerRadius:12))
            // The spinner takes the button's place without moving the field.
            Button(action:submit) { Text("Search").bold().frame(minHeight:44).contentShape(Rectangle()) }
                .opacity(model.busy ? 0 : 1).overlay { if model.busy { ProgressView() } }.accessibilityIdentifier("sources.search")
        }.padding(.horizontal,16).padding(.vertical,4)
    }
    private func submit() { focused=false;notice=nil;Task { await model.submit() } }
    @ViewBuilder private var filters: some View {
        Section {
            Picker("What",selection:$model.what) {
                Text("Any").tag(Source?.none)
                ForEach(Source.allCases.filter { !Source.net.contains($0) || model.switchedOn.contains($0) },id:\.self) { Text($0.kind).tag(Source?.some($0)) }
            }.accessibilityIdentifier("sources.what")
            Menu {
                Button("All sources") { model.excluded=[] }
                ForEach(Source.allCases,id:\.self) { source in
                    if model.access[source]?.canRead == true {
                        Toggle(isOn:Binding(get:{ !model.excluded.contains(source) },set:{ if $0 { model.excluded.remove(source) } else { model.excluded.insert(source) } })) {
                            Label { Text(source.title);Text(source.explanation) } icon: { Image(systemName:source.systemImage) }
                        }
                    } else if Source.net.contains(source) { Button("\(String(localized:source.title)): turn it on first",systemImage:"lock") { asked=source;showingPage=true }.menuActionDismissBehavior(.enabled) }
                    else if model.access[source] == .notDetermined { Label("\(String(localized:source.title)): not asked yet",systemImage:"questionmark.circle") }
                    else if [.denied,.restricted].contains(model.access[source]) { Label("\(String(localized:source.title)): not allowed",systemImage:"lock") }
                }
            } label: { LabeledContent("Where") { Text(Self.names(readable)) } }.accessibilityIdentifier("sources.where")
            // Several sources are switched in a row, so the menu stays open and closes with a tap beside it. It had a "Done" row once; among the choices it read as one more of them.
            .menuActionDismissBehavior(.disabled)
            Menu {
                ForEach(SourceField.allCases,id:\.self) { field in
                    Toggle(isOn:Binding(get:{ model.fields.contains(field) },set:{ if $0 { model.fields.insert(field) } else { model.fields.remove(field) } })) { Text(field.title) }
                }
            } label: {
                LabeledContent("Search term in") {
                    Text(model.fields.isEmpty ? String(localized:"Choose at least one") : SourceField.allCases.filter(model.fields.contains).map { String(localized:$0.title) }.joined(separator:", "))
                }
            }.accessibilityIdentifier("sources.fields").menuActionDismissBehavior(.disabled)
            Picker("When",selection:$model.period) { ForEach(SourcePeriod.allCases,id:\.self) { Text($0.title).tag($0) } }.accessibilityIdentifier("sources.when")
        }
    }
    /// Nothing was searched for yet: no Search, or one without words, period or kind.
    private var nothingAsked: Bool { model.submitted == nil || (model.words.isEmpty && model.period == .any && model.what == nil) }
    @ViewBuilder private var states: some View {
        if nothingAsked {
            Section {
                VStack(spacing:4) {
                    Text("What would you like to find?").font(.headline)
                    Text("Type a search term and tap Search. Only the sources you allowed are searched.").font(.footnote).foregroundStyle(.secondary)
                }.multilineTextAlignment(.center).frame(maxWidth:.infinity).accessibilityElement(children:.combine)
            }
        } else if readable.isEmpty,!model.undecided.isEmpty,model.cardClosed {
            // With the card closed, nothing else says why a search found nothing.
            Section {
                Label { Text("Not asked yet: \(Self.names(model.undecided))") } icon: { Image(systemName:"questionmark.circle") }
                Button("Allow access") { Task { await model.askAll() } }.disabled(model.asking).accessibilityIdentifier("sources.askAll")
            }
        } else if !model.busy,!readable.isEmpty,model.ranked.isEmpty {
            Section { Text(model.nothingFound).foregroundStyle(.secondary) }
        }
        let notes=Source.allCases.compactMap { model.notes[$0] }
        if !notes.isEmpty { Section { ForEach(notes.indices,id:\.self) { Text(notes[$0]).font(.footnote) } } }
    }
    @ViewBuilder private var results: some View {
        if !model.ranked.isEmpty || count>0 {
            Section {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment:.leading)) : AnyLayout(HStackLayout())) {
                    Text(count == 0 ? "\(model.ranked.count) results" : "\(model.ranked.count) results · \(count) selected").font(.footnote).foregroundStyle(.secondary)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    if !model.ranked.isEmpty {
                        Menu {
                            Picker("Group",selection:$model.grouping) {
                                Text("By kind").tag(SourceGrouping.kind);Text("By source").tag(SourceGrouping.source);Text("By date").tag(SourceGrouping.day);Text("No groups").tag(SourceGrouping.none)
                            }
                            Picker("Sort",selection:Binding(get:{ model.order },set:{ model.chosenOrder=$0 })) {
                                Text("Relevance").tag(SourceOrder.relevance);Text("Newest first").tag(SourceOrder.newest);Text("Name").tag(SourceOrder.name)
                            }
                        } label: { Label("Arrange",systemImage:"arrow.up.arrow.down").font(.footnote).frame(minHeight:44) }
                        .menuActionDismissBehavior(.enabled).accessibilityIdentifier("sources.arrange")
                    }
                }
            }
        }
        let limited=model.access[.contacts] == .limited && !model.excluded.contains(.contacts)
        ForEach(model.groups,id:\.key) { group in
            Section {
                DisclosureGroup(isExpanded:Binding(get:{ model.expanded.contains(group.key) },set:{ if $0 { model.expanded.insert(group.key) } else { model.expanded.remove(group.key) } })) {
                    ForEach(group.hits) { row($0) }
                    if group.hits.contains(where: { $0.source == .contacts }) && limited { Text("Only the contacts you shared with MeetingBook are searched.").font(.footnote).foregroundStyle(.secondary) }
                    if let day=group.hits.lazy.compactMap(\.forecast).first { WeatherCredit(legal:day.legal) }
                } label: { Text("\(Self.title(group.key)) (\(group.hits.count))").bold().accessibilityIdentifier("sources.group."+group.key.name) }
            }
        }
        if limited,model.period == .any,model.hits[.contacts]?.isEmpty == true,!model.words.isEmpty {
            Section { Text("Only the contacts you shared with MeetingBook are searched.").font(.footnote).foregroundStyle(.secondary) }
        }
        // The only search by what a picture shows, and the way to a photo without access to the library. It ends a list of results and stays off the sheet before a search:
        // there it read as the photo entry of its own that the owner asked twice to be rid of (Builds 32 and 33).
        if !model.photos.isEmpty || !model.excluded.contains(.photos) && !nothingAsked {
            Section {
                // iOS is told not to put its own alert over the sheet when only selected photos are shared, so the sheet says it and leads to where that changes.
                if model.access[.photos] == .limited {
                    Text("Only the photos you shared with MeetingBook are searched. You choose them in Settings under Apps > MeetingBook > Photos.").font(.footnote).foregroundStyle(.secondary)
                    Button("Open Settings") { if let url=URL(string:UIApplication.openSettingsURLString) { openURL(url) } }.accessibilityIdentifier("sources.photos.settings")
                }
                Button { picking=true } label: {
                    Label {
                        Text(Self.pickerTitle(model.words))
                        if !model.photos.isEmpty { Text("\(model.photos.count) selected") }
                    } icon: { Image(systemName:"photo.on.rectangle") }.frame(minHeight:44)
                }.disabled(inserting || model.picturesFull).accessibilityIdentifier("sources.photos")
                if model.picturesFull { Text("\(SourceSearch.pictureLimit) pictures are chosen. One insert takes no more.").font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }
    /// What the picker row says. The picker takes the words searched from iOS 27 on; before that it opens on the whole library, so the row promises no search.
    static func pickerTitle(_ words: String,searches: Bool=SourcesSheet.pickerSearches) -> LocalizedStringResource { searches && !words.isEmpty ? "Search Photos for “\(words)”" : "Choose in Photos" }
    static var pickerSearches: Bool { if #available(iOS 27,*) { true } else { false } }
    static func title(_ group: SourceGroup) -> String {
        switch group {
        case .kind(let source): String(localized:source.kind)
        case .source(let source): String(localized:source.title)
        case .day(let day): day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        case .undated: String(localized:"No date")
        case .all: String(localized:"All results")
        }
    }
    /// The body of the row opens the hit, the circle chooses it.
    private func row(_ hit: SourceHit) -> some View {
        let selected=model.selection.contains { $0.id == hit.id },(title,detail)=Self.describe(hit),excerpt=SourceSearch.excerpt(hit,text:model.words,fields:model.fields,shown:[title,detail])
        let subtitle=model.changed(hit) ? [detail,String(localized:"Text changed")].filter { !$0.isEmpty }.joined(separator:" · ") : detail
        return HStack(spacing:0) {
            Button { model.preview=hit } label: {
                HStack(spacing:12) {
                    if case .photo(let photo)=hit { SourceThumbnail(photo:photo,side:44) }
                    else { Image(systemName:hit.systemImage).foregroundStyle(.tint).frame(width:28).accessibilityHidden(true) }
                    VStack(alignment:.leading,spacing:2) {
                        Text(title).bold().foregroundStyle(.primary)
                        if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
                        if let excerpt { Text(excerpt).font(.footnote).foregroundStyle(.primary) }
                    }.lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            // The shape carries the state, not the color.
            Button { model.toggle(hit) } label: {
                Image(systemName:selected ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint).imageScale(.large).frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.borderless).disabled(!selected && hit.source == .photos && model.picturesFull).accessibilityLabel("Select “\(title)”").accessibilityAddTraits(selected ? .isSelected : []).accessibilityIdentifier("sources.select")
        }.disabled(inserting)
    }
    static func names(_ sources: [Source]) -> String { sources.map { String(localized:$0.title) }.formatted(.list(type:.and)) }
    /// Title and one line of detail for a row; the system font shows any script, so dates come as the app formats them.
    static func describe(_ hit: SourceHit) -> (String,String) {
        let day=Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated),time=Date.FormatStyle(date:.omitted,time:.shortened)
        switch hit {
        case .event(let e):
            let last=Calendar.current.date(byAdding:.day,value:-1,to:e.end) ?? e.start
            let when=e.allDay ? e.start.formatted(day)+(Calendar.current.isDate(last,inSameDayAs:e.start) ? "" : " - "+last.formatted(day))+", "+String(localized:"All day")
                : e.start.formatted(day)+", "+e.start.formatted(time)+(e.end>e.start ? "-"+e.end.formatted(time) : "")
            return (e.title.isEmpty ? String(localized:"Untitled") : e.title,([when]+(e.location.isEmpty ? [] : [e.location])).joined(separator:" · "))
        case .reminder(let r):
            // The page's rule: a reminder without a time is overdue from the next day on.
            let when=r.due.map { due in (r.timed ? due<Date() : due<Calendar.current.startOfDay(for:Date())) ? String(localized:"Overdue since \(due.formatted(day))") : String(localized:"Due \(due.formatted(day))") } ?? String(localized:"No date")
            return (r.title.isEmpty ? String(localized:"Untitled") : r.title,([when]+(r.list.isEmpty ? [] : [r.list])).joined(separator:" · "))
        case .contact(let c):
            let name=[c.name,c.organization,c.emails.first?.value ?? "",c.phones.first?.value ?? ""].first { !$0.isEmpty } ?? String(localized:"No name")
            let role=[c.jobTitle,c.organization].filter { !$0.isEmpty && $0 != name }.joined(separator:", ")
            return (name,[role,c.phones.first?.value ?? c.emails.first?.value ?? ""].filter { !$0.isEmpty && $0 != name }.joined(separator:" · "))
        case .photo(let p):
            let kind=p.kinds[0],title=[p.caption,p.albums.joined(separator:", ")].first { !$0.isEmpty } ?? kind
            return (title,[p.created?.formatted(.dateTime.day().month(.abbreviated).year().hour().minute()) ?? "",p.video ? kind : ""].filter { !$0.isEmpty && $0 != title }.joined(separator:" · "))
        case .place(let p): return (p.name,p.address)
        case .article(let a): return (a.title,a.description)
        case .weather(let w): return (w.place+", "+w.day.formatted(day),SourceText.weatherLine(w,SourceText.locale))
        }
    }
    private static func missing(_ count: Int) -> String { String(localized:"Pictures that could not be loaded and are not on the page: \(count). If they are kept in iCloud, check the connection and try again.") }
    /// Pictures first, so the text starts below them. A picture that cannot be loaded is left out and counted; the sheet then stays to say so.
    /// `only` inserts that hit alone from its preview: the rest of the choice stays, and so does the sheet.
    /// `asIs` leaves the articles as they are, after a summary that did not come back.
    private func insertChosen(only: SourceHit?=nil,asIs: Bool=false) {
        Task {
            inserting=true;defer { inserting=false }
            do {
                // Before anything is on the page: a summary that fails leaves the page as it was.
                if !asIs { try await model.summarize(only.map { [$0] } ?? model.selection) }
                var failed=0
                try await together {
                    if case .photo(let photo)?=only { try await picture(.library(photo),0) } else if only == nil { failed=try await model.insertPhotos(picture) }
                    let lines=SourceText.lines(only.map { [$0] } ?? model.selection,edits:model.edits,now:model.now(),calendar:model.calendar,locale:SourceText.locale)
                    if !lines.isEmpty { try await text(lines) }
                }
                guard let only else {
                    // The text is on the page, so it leaves the draft with the pictures: a second Insert must not write it again.
                    if failed>0 { model.selection=[];model.missing=0;error=Self.missing(failed) } else { model.reset();dismiss() }
                    return
                }
                model.selection.removeAll { $0.id == only.id };model.preview=nil;notice=String(localized:"Inserted “\(Self.describe(only).0)”")
            }
            // Reset from outside while the summaries were fetched: the draft is emptied and the sheet closed already. A reset here would empty the draft of the next sheet.
            catch is SourceDraftGone {}
            // Given up from a preview, only that hit's insert ends: the rest of the choice stays, and so does the sheet.
            catch is CancellationError { if only == nil { model.reset();dismiss() } }
            catch let failure as SourceSummaryUnavailable {
                // Of several articles, the one it stopped at is named: those before it keep their summary, also after Cancel here, and "Insert as it is" puts them on the page so.
                let several=only == nil && model.selection.filter { $0.source == .wikipedia }.count>1
                unsummarized=((several ? failure.article : nil).map { String(localized:"No summary came back for “\($0)”. \(failure.localizedDescription) Articles summarized before it keep their summary, also if you cancel. “Insert as it is” puts them on the page summarized, the others as they are.") } ?? failure.localizedDescription,only)
            }
            // The pictures counted before it failed have left the draft, so they are named here or never.
            catch { self.error=([error.localizedDescription]+(model.missing>0 ? [Self.missing(model.missing)] : [])).joined(separator:"\n\n");model.missing=0 }
        }
    }
    /// The picture of a photo, or the first frame of a video. Whatever keeps it from loading says the same: this picture is not to be had.
    static func pictureData(_ item: SourcePicture) async throws -> Data? {
        do { return try await load(item) } catch is CancellationError { throw CancellationError() } catch { throw SourcePhotoUnavailable() }
    }
    private static func load(_ item: SourcePicture) async throws -> Data? {
        let provider: NSItemProvider
        // shortcut: only a library photo shows its way from iCloud and can be given up; an item of the system picker loads without either. Load it through its asset once people wait on those.
        switch item { case .library(let photo): return try await SourceSearch.shared.load(photo);case .picked(let picked): provider=picked }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            let data: Data=try await withCheckedThrowingContinuation { done in
                _=provider.loadDataRepresentation(forTypeIdentifier:UTType.image.identifier) { data,error in if let data { done.resume(returning:data) } else { done.resume(throwing:error ?? SourcePhotoUnavailable()) } }
            }
            // As for a library photo: an animation, or an original above the import's limit, goes in as a still picture. Off the main actor.
            let still=await Task.detached(priority:.userInitiated) { () -> Data? in ImageImportService.needsStill(data) ? ImageImportService.still(data) : data }.value
            guard let still else { throw SourcePhotoUnavailable() }
            return still
        }
        // The picker's file lives only while its handler runs, so the handler copies it.
        let movie: URL=try await withCheckedThrowingContinuation { done in
            _=provider.loadFileRepresentation(forTypeIdentifier:UTType.movie.identifier) { url,error in
                guard let url else { return done.resume(throwing:error ?? SourcePhotoUnavailable()) }
                let copy=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                do { try FileManager.default.copyItem(at:url,to:copy);done.resume(returning:copy) } catch { done.resume(throwing:error) }
            }
        }
        defer { try? FileManager.default.removeItem(at:movie) }
        return try await SourceSearch.firstFrame(AVURLAsset(url:movie))
    }
}

/// The system photo picker, which needs no access to the library. From iOS 27 on it opens with the words searched.
private struct PhotoPicker: UIViewControllerRepresentable {
    let words: String
    /// The places the draft has left for pictures.
    let limit: Int
    let picked: ([NSItemProvider]) -> Void
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration=PHPickerConfiguration();configuration.selectionLimit=max(1,limit);configuration.filter = .any(of:[.images,.videos])
        if #available(iOS 27,*),!words.isEmpty { configuration.searchText=PHPickerSearchText(words) }
        let picker=PHPickerViewController(configuration:configuration);picker.delegate=context.coordinator;return picker
    }
    func updateUIViewController(_ picker: PHPickerViewController,context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(picked:picked) }
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let picked: ([NSItemProvider]) -> Void
        init(picked: @escaping ([NSItemProvider]) -> Void) { self.picked=picked }
        func picker(_ picker: PHPickerViewController,didFinishPicking results: [PHPickerResult]) { picked(results.map(\.itemProvider)) }
    }
}

/// The picture of a photo hit, loaded once its row shows.
private struct SourceThumbnail: View {
    let photo: SourcePhoto
    let side: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    var body: some View {
        Color(uiColor:.tertiarySystemFill).overlay { if let image { Image(uiImage:image).resizable().scaledToFill() } }
            .frame(width:side,height:side).clipShape(RoundedRectangle(cornerRadius:6)).accessibilityHidden(true)
            .task(id:photo.id) { image=await SourceSearch.shared.readers.thumbnail(photo,side:side*scale) }
    }
}

/// A hit before it is chosen: everything it holds, and the circle of its row as a button that leads back to the list.
struct SourcePreview: View {
    let hit: SourceHit
    let selected: Bool
    /// The draft holds as many pictures as one insert takes, and this photo is not among them.
    var full=false
    let inserting: Bool
    /// The text of an article as it goes on the page; nil for every other hit.
    var edit: Binding<String>?=nil
    /// Whether Writing Tools are offered for that text, whether they come up as the preview opens, and whether an untouched text goes to Private Cloud Compute on insert.
    var tools=false,opening=false,summarizes=false
    let select: () -> Void
    let insert: () -> Void
    /// Gives up the summaries an insert from here waits for; nil while none is fetched.
    var stop: (() -> Void)?=nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor=ArticleText()
    /// Writing Tools are at the text: what stands there is not yet what they leave.
    @State private var rewriting=false
    /// The editor shows the whole opening section, unchanged, for Writing Tools; the page still gets the first paragraph.
    @State private var lent=false
    /// What the editor last stored. Kept here as well as in the draft: a change of the draft alone does not draw a pushed preview again, so "Reset" never showed.
    @State private var written: String?
    var body: some View {
        let (title,subtitle)=SourcesSheet.describe(hit),parts=hit.parts,kind=String(localized:hit.source.kind)
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                if case .photo(let photo)=hit { SourceThumbnail(photo:photo,side:240) }
                Text(title).font(.title2).bold()
                if !subtitle.isEmpty { Text(subtitle).foregroundStyle(.secondary) }
                Label(parts.context.isEmpty ? kind : kind+" · "+parts.context,systemImage:hit.systemImage).font(.footnote).foregroundStyle(.secondary)
                if let edit,case .article(let a)=hit { article(a,edit) }
                else { ForEach(Array(parts.content.filter { !$0.isEmpty }.enumerated()),id:\.offset) { Text($0.element).textSelection(.enabled) } }
                if let day=hit.forecast { WeatherCredit(legal:day.legal) }
            }.frame(maxWidth:.infinity,alignment:.leading).padding()
        }
        .paperSurface()
        .safeAreaInset(edge:.bottom) {
            let buttons=Group {
                Button(action:insert) { Label("Insert",systemImage:"square.and.arrow.down").frame(minHeight:44).opacity(inserting ? 0 : 1) }
                    .buttonStyle(.bordered).overlay { if inserting { ProgressView() } }.accessibilityIdentifier("sources.preview.insert")
                Button { select();dismiss() } label: { Label(selected ? "Remove from selection" : "Select",systemImage:selected ? "minus.circle" : "checkmark.circle").frame(minHeight:44) }
                    .buttonStyle(.borderedProminent).disabled(full && !selected).accessibilityIdentifier("sources.preview.select")
            }.disabled(inserting || rewriting)
            VStack(alignment:.trailing,spacing:4) {
                // As in the sheet: the line says what the spinner waits for, and Cancel above gives it up.
                if stop != nil { Text("Summarizing through Private Cloud Compute").font(.footnote).accessibilityIdentifier("sources.preview.summarizing") }
                // Side by side where they fit, else one above the other.
                ViewThatFits(in:.horizontal) {
                    if !typeSize.isAccessibilitySize { HStack(spacing:12) { buttons } }
                    VStack(alignment:.trailing,spacing:8) { buttons }
                }
            }.frame(maxWidth:.infinity,alignment:.trailing).padding(.horizontal,16).padding(.vertical,8)
        }
        .toolbar { if let stop { ToolbarItem(placement:.cancellationAction) { Button(action:stop) { Label("Cancel",systemImage:"xmark") }.accessibilityIdentifier("sources.preview.stop") } } }
        .navigationTitle("Result").navigationBarTitleDisplayMode(.inline)
    }
    /// An article shows the text that goes on the page, to be changed there: by hand, or by Writing Tools on its whole opening section.
    @ViewBuilder private func article(_ a: SourceArticle,_ edit: Binding<String>) -> some View {
        let now=SourceText.body(written ?? edit.wrappedValue),untouched=now == SourceText.body(a.intro)
        ArticleEditor(text:editor).padding(8).overlay { RoundedRectangle(cornerRadius:8).stroke(.separator) }
            .onAppear { editor.set(edit.wrappedValue);editor.changed={ written=$0;edit.wrappedValue=$0 };editor.rewriting={ rewriting=$0 };editor.lending={ lent=$0 } }
            // While an insert runs the text stays as it stands: a key, or Writing Tools called from the edit menu, would else change it under a summary on its way. Disabling alone does not stop a text view that is already being typed in.
            .onChange(of:inserting) { _,busy in editor.view.isEditable = !busy }
            // After the push has settled: Writing Tools do not come up over a view still on its way in.
            .task { if opening && tools { try? await Task.sleep(for:.milliseconds(700));editor.tools(whole:untouched ? a.lead : nil) } }
        HStack {
            if tools { Button { editor.tools(whole:untouched ? a.lead : nil) } label: { Label("Writing Tools",systemImage:"apple.writing.tools").frame(minHeight:44) }.accessibilityIdentifier("sources.preview.tools") }
            if !untouched || lent { Button { editor.set(a.intro);written=a.intro;edit.wrappedValue=a.intro } label: { Text("Reset").frame(minHeight:44) }.accessibilityIdentifier("sources.preview.reset") }
        }.buttonStyle(.bordered).disabled(rewriting || inserting)
        // An article still as Wikipedia wrote it does not go on the page as it stands here while summaries are on. The same rule as SourceSearch.changed: an emptied text counts as unchanged and is sent, and a text lent to Writing Tools is the first paragraph until they change it.
        if summarizes && (untouched || now.isEmpty) { Text("With “Summarize articles” on, a summary from Private Cloud Compute goes on the page in place of this text. Change the text here and it goes on the page as it stands.").font(.footnote).foregroundStyle(.secondary) }
        else { Text(lent ? "The whole opening section stands here for Writing Tools. As long as it is unchanged, the first paragraph goes on the page." : tools ? "What stands here goes on the page. Writing Tools get the whole opening section; choose “Summary” there. A changed text says “edited” in its source line." : "What stands here goes on the page. A changed text says “edited” in its source line.").font(.footnote).foregroundStyle(.secondary) }
    }
}

/// The text of an article as it goes on the page, in a text view of UIKit: only that one opens Writing Tools when asked and says when they are done.
@MainActor final class ArticleText: NSObject, UITextViewDelegate {
    /// Made on first use: SwiftUI makes this object anew with every pass over the preview and keeps only the first.
    private(set) lazy var view: UITextView={
        let view=UITextView()
        view.delegate=self;view.isScrollEnabled=false;view.backgroundColor = .clear;view.font = .preferredFont(forTextStyle:.body);view.adjustsFontForContentSizeCategory=true
        view.textContainerInset = .zero;view.textContainer.lineFragmentPadding=0;view.accessibilityIdentifier="sources.preview.text"
        // The page takes lines of text; a table or styled text would lose its shape there.
        view.writingToolsBehavior = .complete;view.allowedWritingToolsResultOptions = .plainText
        return view
    }()
    var changed: (String) -> Void={ _ in },rewriting: (Bool) -> Void={ _ in },lending: (Bool) -> Void={ _ in }
    /// The opening section shown here for Writing Tools to work on, and what stood here before. Unchanged it is no text of the person's: a panel closed without a result, or a rewrite given up halfway, leaves the page what it had.
    private var lent: (before: String,whole: String)?
    /// A text set from outside; SwiftUI measures the view again.
    func set(_ text: String) { lent=nil;lending(false);if view.text != text { view.text=text;view.invalidateIntrinsicContentSize() } }
    /// Shows `whole` in place of the text, for Writing Tools to shorten. Nothing is stored for it.
    func lend(_ whole: String) { if whole != view.text { lent=(view.text,whole);view.text=whole;view.invalidateIntrinsicContentSize();lending(true) } }
    /// Opens Writing Tools on the whole text; `whole` is lent to them first where the text is still the first paragraph.
    func tools(whole: String?) {
        if let whole { lend(whole) }
        view.becomeFirstResponder();view.selectedRange=NSRange(location:0,length:(view.text as NSString).length)
        #if DEBUG
        // Under the fixture the test types what the tools would leave; a real panel, on a Mac whose simulator has them, would take those keys.
        if ProcessInfo.processInfo.environment["MEETINGBOOK_SOURCES_FIXTURE"] != nil { return }
        #endif
        view.showWritingTools(self)
    }
    private func store() {
        view.invalidateIntrinsicContentSize()
        if let lent,view.text == lent.whole { changed(lent.before);lending(true) } else { changed(view.text);lending(false) }
    }
    func textViewDidChange(_ view: UITextView) { store() }
    func textViewWritingToolsWillBegin(_ view: UITextView) { rewriting(true) }
    /// Only now is the text what Writing Tools leave; while they work it changes piece by piece.
    func textViewWritingToolsDidEnd(_ view: UITextView) { rewriting(false);store() }
}
private struct ArticleEditor: UIViewRepresentable {
    let text: ArticleText
    func makeUIView(context: Context) -> UITextView { text.view }
    func updateUIView(_ view: UITextView,context: Context) {}
    /// As tall as its text at the width offered, so the preview scrolls as one.
    func sizeThatFits(_ proposal: ProposedViewSize,uiView: UITextView,context: Context) -> CGSize? {
        guard let width=proposal.width,width.isFinite,width>0 else { return nil }
        return CGSize(width:width,height:uiView.sizeThatFits(CGSize(width:width,height:.greatestFiniteMagnitude)).height)
    }
}

/// Apple asks for its mark and for the link to its other data sources wherever its weather shows.
private struct WeatherCredit: View {
    let legal: URL
    var body: some View {
        HStack { Text(SourceText.weatherMark).accessibilityLabel(Text(verbatim:"Apple Weather"));Spacer();Link("Other data sources",destination:legal).accessibilityIdentifier("sources.weather.legal") }.font(.footnote).frame(minHeight:44)
    }
}

/// Shown while iOS has not asked about a source yet. Nothing is asked before "Continue".
struct SourcesCard: View {
    let model: SourceSearch
    var body: some View {
        Section {
            VStack(alignment:.leading,spacing:4) {
                Text("Search your calendar, reminders, contacts and photos").font(.headline)
                Text("Not asked yet: \(SourcesSheet.names(model.undecided))").font(.footnote)
                Text(SourcesPage.privacy).font(.footnote).foregroundStyle(.secondary)
            }.accessibilityElement(children:.combine)
            Button { Task { await model.askAll() } } label: { Label("Continue",systemImage:"checkmark.shield").frame(maxWidth:.infinity,minHeight:44,alignment:.leading) }
                .disabled(model.asking).accessibilityIdentifier("sources.continue")
            NavigationLink { SourcesPage() } label: { Label("One by one",systemImage:"list.bullet") }
            Button { model.closeCard() } label: { Label("Close",systemImage:"xmark").frame(minHeight:44) }.accessibilityIdentifier("sources.closeCard")
        }
    }
}

/// Settings > Sources: the state of every source, for all books alike, and the way to change it.
struct SourcesPage: View {
    /// What is read and what leaves the device, said the same in Settings, on the card and here.
    static let privacy: LocalizedStringResource="MeetingBook reads your calendar, reminders, contacts and photos only on this device, when you search them to insert on a page or fill a planner with your appointments and reminders. If a photo you insert is kept in iCloud, iOS loads it from there first. Places and Wikipedia are off until you turn them on; then each tap on “Search” sends your search text to Apple Maps or Wikipedia. Wikipedia also gets the name and version of the app and its App Store address. Weather is off until you turn it on, too; then a search that asks for weather sends the place you typed to Apple Maps and the coordinates of the place found, with the days asked, to Apple Weather. “Summarize articles” is off until you turn it on, too; then inserting a Wikipedia article you left unchanged in its preview sends its opening section to Apple’s Private Cloud Compute for a summary. Your location is not read. MeetingBook sends nothing about you, and nothing goes to us. What you insert becomes ordinary text or a picture on the page and goes wherever the page goes: into exports, backups and, if you turned it on, iCloud transfer."
    static let placesDisclosure: LocalizedStringResource="When Places is on, each tap on “Search” sends your search text to Apple Maps. Under Where you can leave Places out of a search. Apple sees your IP address, but nothing from your notebooks or your other sources, and MeetingBook sends no location. If you insert a place, its name, address, phone, website and Apple Maps link become text on the page. Turning it on sends nothing by itself."
    static let wikipediaDisclosure: LocalizedStringResource="When Wikipedia is on, each tap on “Search” sends your search text to Wikipedia, which the Wikimedia Foundation runs in the USA. With a period chosen under When, nothing is sent. Under Where you can leave Wikipedia out of a search. The Wikimedia Foundation sees your IP address and the name, version and App Store address of the app. MeetingBook sends nothing about you and nothing from your notebooks or your other sources. If you insert an article, its title, its first paragraph or what you made of that text in the preview, and a line with the source, the license CC BY-SA 4.0 and the address become text on the page. Turning it on sends nothing by itself."
    static let summaryDisclosure: LocalizedStringResource="When this is on, inserting a Wikipedia article first sends the opening section of that article to Private Cloud Compute, Apple’s servers for its own language model. The summary goes on the page in place of the first paragraph, and the source line says “edited”. Only that text is sent: nothing about you, nothing from your notebooks or your other sources. Nothing goes to us. An article you changed in its preview is not sent. Apple sets a daily limit. When it is reached, or when no summary comes back, the app says so and you can insert the article as it is. The model on this device is never used. Turning it on sends nothing by itself."
    static let weatherDisclosure: LocalizedStringResource="When Weather is on, a search that asks for weather sends the place you typed to Apple Maps, and the coordinates of the place found, with the days asked, to Apple Weather. A search asks for weather when Weather is chosen under What or the search text holds the word “Weather” or “Wetter”. Your location is not read. A period under When does not stop it: it sets the days. Under Where you can leave Weather out of a search. Apple sees your IP address, but nothing from your notebooks or your other sources. If you insert a day, a line with the place, the date, the conditions, the temperatures and the chance of precipitation becomes text on the page, followed by a line that names Apple Weather as the source, with the address of its other data sources. Turning it on sends nothing by itself."
    /// The source whose switch the page opens on.
    let at: Source?
    @Bindable private var model=SourceSearch.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.paperAppearance) private var paper
    @State private var choosingContacts=false
    @State private var disclosing: Source?
    @State private var disclosingSummaries=false
    init(at: Source?=nil) { self.at=at }
    var body: some View {
        ScrollViewReader { proxy in Form {
            Group {
                if !model.undecided.isEmpty { Section { Button("Request access for all") { Task { await model.askAll() } }.disabled(model.asking) } }
                Section {
                    ForEach(Source.device,id:\.self) { source in
                        VStack(alignment:.leading,spacing:8) {
                            Label { Text(source.title);Text(source.explanation) } icon: { Image(systemName:source.systemImage) }
                            state(source).buttonStyle(.borderless)
                        }.padding(.vertical,4).accessibilityIdentifier("sources.page."+source.rawValue)
                    }
                } footer: {
                    VStack(alignment:.leading,spacing:8) {
                        Text(Self.privacy)
                        Text("Without access to your library, the Photos row at the end of a search’s results still opens the system photo picker. MeetingBook then gets only the photos and videos you pick.")
                    }
                }
                Section {
                    // Turning one on asks first; the disclosure says what goes where.
                    ForEach(Source.net,id:\.self) { source in
                        Toggle(isOn:Binding(get:{ model.switchedOn.contains(source) },set:{ if $0 { disclosing=source } else { model.turn(source,on:false) } })) {
                            Label { Text(source.title);Text(source.explanation) } icon: { Image(systemName:source.systemImage) }
                        }.accessibilityIdentifier("sources.page."+source.rawValue)
                    }
                    // Only where Private Cloud Compute can be had. It works on the text of an article, so it waits for Wikipedia.
                    if model.canSummarize {
                        Toggle(isOn:Binding(get:{ model.summarizing },set:{ if $0 { disclosingSummaries=true } else { model.summarize(on:false) } })) {
                            Label { Text("Summarize articles");Text("Through Apple’s Private Cloud Compute, when you insert a Wikipedia article") } icon: { Image(systemName:"sparkles") }
                        }.disabled(!model.switchedOn.contains(.wikipedia)).accessibilityIdentifier("sources.page.summaries")
                    }
                } header: { Text("From the internet") } footer: {
                    VStack(alignment:.leading,spacing:8) {
                        Text("Places and Wikipedia get the search text on every tap on “Search” while they are on. Weather gets a place only when a search asks for weather. Under Where you can leave each of them out of a search.")
                        if model.canSummarize { Text("With “Summarize articles” on, the opening section of a Wikipedia article you insert goes to Apple’s Private Cloud Compute, and nothing else.") }
                    }
                }
            }.listRowBackground(paper.color)
        }.onAppear { if let at { proxy.scrollTo(at,anchor:.center) } } }
        .paperSurface().navigationTitle("Sources")
        .task(id:scenePhase) { if scenePhase == .active { await model.refresh() } }
        .contactAccessPicker(isPresented:$choosingContacts) { _ in Task { await model.refresh() } }
        .sheet(item:$disclosing) { source in NetDisclosure(title:source.title,text:source == .places ? Self.placesDisclosure : source == .weather ? Self.weatherDisclosure : Self.wikipediaDisclosure,name:source.rawValue) { model.turn(source,on:true) } }
        .sheet(isPresented:$disclosingSummaries) { NetDisclosure(title:"Summarize articles",text:Self.summaryDisclosure,name:"summaries") { model.summarize(on:true) } }
    }
    @ViewBuilder private func state(_ source: Source) -> some View {
        let settings=Button("Open Settings") { if let url=URL(string:UIApplication.openSettingsURLString) { openURL(url) } }
        switch model.access[source] {
        case .authorized: Label("Allowed",systemImage:"checkmark.circle").foregroundStyle(.secondary)
        case .limited where source == .photos: Label("Selected photos only",systemImage:"photo.badge.checkmark").foregroundStyle(.secondary);settings
        case .limited: Label("Selected contacts only",systemImage:"person.crop.circle.badge.checkmark").foregroundStyle(.secondary);Button("Choose contacts") { choosingContacts=true };settings
        case .denied: Text("Not allowed. You can allow it in Settings under Apps > MeetingBook.").foregroundStyle(.secondary);settings
        case .restricted: Text("Blocked by Screen Time or device management.").foregroundStyle(.secondary)
        case .notDetermined: Label("Not asked yet",systemImage:"questionmark.circle").foregroundStyle(.secondary);Button("Request access") { Task { await model.ask(source) } }.disabled(model.asking)
        case .off,nil: EmptyView()
        }
    }
}

/// What turning a source on the internet on means, or the summaries, said before it is on. `name` goes into the identifier of its button.
private struct NetDisclosure: View {
    let title: LocalizedStringResource,text: LocalizedStringResource,name: String
    let turnOn: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.paperAppearance) private var paper
    var body: some View {
        NavigationStack {
            Form { Section { Text(text) }.listRowBackground(paper.color) }
                .paperSurface().navigationTitle(Text(title)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button { dismiss() } label: { Label("Cancel",systemImage:"xmark") } }
                    ToolbarItem(placement:.confirmationAction) { Button { turnOn();dismiss() } label: { Label("Turn on",systemImage:"checkmark") }.accessibilityIdentifier("sources.\(name).turnOn") }
                }
        }
    }
}
