import SwiftUI
import MeetingBookCore

struct TemplateChoice: Identifiable {
    let id: String
    let title: String
    let category: String
    /// A planner of the calendar category: the same template, opened with its switches for appointments and reminders on.
    var fill=false
    var key: String { fill ? "calendar."+id : id }
}

struct TemplateChooser: View {
    private var paperAppearance: PaperAppearance { PaperAppearance(defaultPaper:defaultPaper,dark:book.dark) }
    @Environment(\.paperAppearance) private var book
    let store: NotebookStore
    let insert: @MainActor ([PageContent], TextDefaults) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.personalSymbols) private var personalSymbols
    @State private var catalog: TemplateCatalog?
    @State private var query=""
    @State private var selectedID: String?=TemplateChooser.bookPaper
    @State private var category="all"
    private var defaultPaper: String {BookShelf.paper ?? "classic"}
    @AppStorage("templateFavorites") private var favorites=""
    @AppStorage("templateRecents") private var recents=""
    private var ruling: String {BookShelf.ruling}
    /// The plain paper that takes the ruling from the book's settings.
    nonisolated static let bookPaper="meetingbook.lined"
    var choices: [TemplateChoice] {
        guard let catalog else { return [] }
        let language=Self.language()
        // The paper of the book is named after its ruling, and as paper: the catalogue has a squared template of its own, and two cards of one name would not tell them apart.
        let all=catalog.entries.map { TemplateChoice(id:$0.id,title:$0.id == Self.bookPaper ? String(localized:ruling == "grid" ? "Grid paper" : ruling == "dots" ? "Dotted paper" : "Lined paper") : $0.title(locale:language),category:$0.category) } + (catalog.presets+catalog.specialistNotebooks).map { TemplateChoice(id:$0.id,title:$0.title[language] ?? $0.id,category:"collections") } + calendarChoices
        return Self.favoritesFirst(all.filter { choice in
            (category == "all" || category == choice.category || category == "favorites" && favorites.split(separator:"|").contains(Substring(choice.id)) || category == "recent" && recents.split(separator:"|").contains(Substring(choice.id))) && (query.isEmpty || (choice.title+" "+choice.category+" "+Bundle.main.localizedString(forKey:choice.category,value:choice.category,table:nil)+" "+choice.id).range(of:query,options:[.caseInsensitive,.diacriticInsensitive]) != nil)
        },favorites:favorites)
    }
    /// The language the app shows, which the text of a template follows unless the reader picks another. The region's language need not be it.
    nonisolated static func language(_ localizations: [String]=Bundle.main.preferredLocalizations) -> String { localizations.first?.hasPrefix("de") == true ? "de" : "en" }
    nonisolated static func marked(_ favorites: String) -> [String] { favorites.split(separator:"|").map(String.init) }
    nonisolated static func toggled(_ id: String,in favorites: String) -> String {
        var ids=marked(favorites);if ids.contains(id) { ids.removeAll{$0==id} } else { ids.append(id) };return ids.joined(separator:"|")
    }
    /// The paper of the book stands first and is chosen when the chooser opens: a new page is by default what the book's settings say. Marked templates follow, so the ones in use need no search; within the groups the order of the catalogue stays.
    nonisolated static func favoritesFirst(_ choices: [TemplateChoice],favorites: String) -> [TemplateChoice] {
        let marked=Set(marked(favorites)),others=choices.filter{$0.id != bookPaper}
        return choices.filter{$0.id == bookPaper}+others.filter{marked.contains($0.id)}+others.filter{!marked.contains($0.id)}
    }
    /// The category of the planners that fill themselves from the calendar.
    nonisolated static let calendarCategory="fromCalendar"
    var calendarChoices: [TemplateChoice] {
        guard let catalog else { return [] }
        let language=Self.language()
        return (TemplateCatalog.fillablePlanners+[PlannerFill.todo]).compactMap { id in catalog.entries.first{$0.id==id}.map { TemplateChoice(id:id,title:id == PlannerFill.todo ? String(localized:"\($0.title(locale:language)) with reminders") : String(localized:"\($0.title(locale:language)) with appointments"),category:Self.calendarCategory,fill:true) } }
    }
    @ViewBuilder private func detail(_ choice: TemplateChoice,fill: Bool) -> some View {
        if let catalog { TemplateDetail(store:store,catalog:catalog,choice:choice,fillFromCalendar:fill) { plan,defaults in
            try await insert(plan,defaults)
            recents=([choice.id]+recents.split(separator:"|").map(String.init).filter{$0 != choice.id}).prefix(20).joined(separator:"|")
            dismiss()
        } }
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:typeSize.isAccessibilitySize ? 300 : 155),spacing:20)],spacing:24) {
                    ForEach(choices,id:\.key) { choice in
                        NavigationLink { detail(choice,fill:choice.fill) } label: {
                            TemplateCard(catalog:catalog,choice:choice,selected:selectedID==choice.key,language:Self.language())
                        }.buttonStyle(.plain).simultaneousGesture(TapGesture().onEnded { selectedID=choice.key }).accessibilityIdentifier("template."+choice.key)
                        // The star stands on the card, so a template is marked where it is chosen and not only on its own page.
                        .overlay(alignment:.topTrailing) {
                            let marked=Self.marked(favorites).contains(choice.id)
                            Button { withAnimation { favorites=Self.toggled(choice.id,in:favorites) } } label: {
                                AppSymbol.favorite.image(in:personalSymbols,selected:marked).foregroundStyle(marked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width:44,height:44).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel(Text("Favorite")).accessibilityValue(Text(choice.title)).accessibilityAddTraits(marked ? .isSelected : []).accessibilityIdentifier("template.favorite."+choice.key)
                        }
                    }
                }.padding()
                if choices.isEmpty { ContentUnavailableView.search(text:query);Button("Reset search") { query="";category="all" } }
            }
            .paperSurface()
            .navigationTitle("Choose template").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Name, category or topic")
            .safeAreaInset(edge:.top) {
                Picker("Category",selection:$category) {
                    Text("All templates").tag("all");Text("Favorites").tag("favorites");Text("Recent").tag("recent")
                    ForEach(Array(Set((catalog?.entries.map(\.category) ?? [])+["collections",Self.calendarCategory])).sorted(),id:\.self) { Text(LocalizedStringKey($0)).tag($0) }
                }.pickerStyle(.menu).accessibilityIdentifier("template.category").padding(8).frame(maxWidth:.infinity).background(paperAppearance.color)
            }
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { do { catalog=try TemplateCatalog.builtIn() } catch { query=error.localizedDescription } }
        }.paperContext(paperAppearance)
    }
}

struct TemplateCard: View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Environment(\.dynamicTypeSize) private var typeSize
    let catalog: TemplateCatalog?
    let choice: TemplateChoice
    let selected: Bool
    let language: String
    @State private var thumbnail: UIImage?
    @State private var error: String?
    private var ruling: String {BookShelf.ruling}
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            ZStack {
                paperAppearance.color
                if let thumbnail { Image(uiImage:thumbnail).resizable().scaledToFit() }
                else if error != nil { Image(systemName:"exclamationmark.triangle") }
                else { ProgressView() }
            }.aspectRatio(0.72,contentMode:.fit).frame(maxWidth:typeSize.isAccessibilitySize ? 86 : .infinity,maxHeight:typeSize.isAccessibilitySize ? 120 : .infinity).accessibilityHidden(true).clipShape(RoundedRectangle(cornerRadius:6)).overlay(RoundedRectangle(cornerRadius:6).stroke(.quaternary))
            HStack { Text(choice.title).font(.headline);if selected { Image(systemName:"checkmark.circle.fill").foregroundStyle(.tint) } }.fixedSize(horizontal:false,vertical:true)
            Text(LocalizedStringKey(choice.category)).font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children:.combine).accessibilityAddTraits(selected ? .isSelected : [])
        .task(id:choice.id+language+paperAppearance.paper+ruling+String(paperAppearance.dark)) {
            thumbnail=nil;error=nil
            guard let catalog else { return }
            let selectedPaper=paperAppearance.paper,dark=paperAppearance.dark
            do {
                var c=TemplateConfiguration();c.locale=language
                c=try TemplateRenderer.measuredConfiguration(c,font:HandwritingFontCatalog.font(catalogID:"bundled.caveat",size:30))
                // A collection thumbnail represents its first module, not a generation of the whole collection.
                let id=(catalog.presets+catalog.specialistNotebooks).first(where:{$0.id==choice.id})?.items.first?.id ?? choice.id
                let config=c
                let plan=try await Task.detached { try catalog.instantiate(id:id,configuration:config) }.value
                try Task.checkCancellation()
                if let first=plan.first { var content=PageContent();content.version=2;content.template=first;content.style.paper=selectedPaper;if first.takesPaperRuling {content.style.ruling=ruling};thumbnail=try PageRenderer.image(content,resources:.init(),scale:0.3,dark:dark) }
            } catch is CancellationError {} catch { self.error=error.localizedDescription }
        }
    }
}

struct TemplateDetail: View {
    private var paperAppearance: PaperAppearance { PaperAppearance(defaultPaper:paper,dark:book.dark) }
    @Environment(\.paperAppearance) private var book
    @Environment(\.personalSymbols) private var personalSymbols
    let store: NotebookStore
    let catalog: TemplateCatalog
    let choice: TemplateChoice
    /// Opened from "Pages from your calendar": the switches start on, and asking for access follows from them as when the reader turns them on.
    var fillFromCalendar=false
    let insert: @MainActor ([PageContent], TextDefaults) async throws -> Void
    @State private var configuration=TemplateConfiguration()
    @State private var generatedConfiguration: TemplateConfiguration?
    @State private var generatedDefaults: TextDefaults?
    @State private var vacationStart=Date()
    @State private var vacationEnd=Date()
    @State private var vacationTitle=""
    @State private var vacationSource=""
    @State private var plan:[TemplateInstance]=[]
    @State private var preview: UIImage?
    @State private var previewIndex=0
    @State private var generation: Task<[TemplateInstance],Error>?
    @State private var epoch=UUID()
    @State private var busy=false
    @State private var inserting=false
    @State private var error: String?
    @State private var defaults=TextDefaults()
    private var paper: String {BookShelf.paper ?? "classic"}
    private var ruling: String {BookShelf.ruling}
    @State private var versions:[FontVersion]=[]
    @State private var fontProjects:[FontProject]=[]
    @State private var fontsReady=false
    @AppStorage("templateFavorites") private var favorites=""
    @Environment(\.openURL) private var openURL
    // Outside the configuration: a switch changes nothing of the plan, so it must not clear it.
    @State private var fillEvents=false
    @State private var fillReminders=false
    @State private var refused: Source?
    var entry: TemplateEntry? { catalog.entries.first{$0.id==choice.id} }
    var composition: TemplatePreset? { (catalog.presets+catalog.specialistNotebooks).first{$0.id==choice.id} }
    var fields: Set<String> { Set(entry?.configurationFields ?? composition?.items.flatMap { item in catalog.entries.first{$0.id==item.id}?.configurationFields ?? [] } ?? []) }
    var body: some View {
        Form {
                Group {
            Section {
                Text(choice.title).font(.title2).fixedSize(horizontal:false,vertical:true)
                if let preview { Image(uiImage:preview).resizable().scaledToFit().frame(maxHeight:420).frame(maxWidth:.infinity).accessibilityLabel("Template preview") }
                if !plan.isEmpty {
                    Text(String(localized:"\(plan.count) pages"))
                    Stepper("Preview page \(previewIndex+1)",value:$previewIndex,in:0...max(0,plan.count-1)).onChange(of:previewIndex) { _,_ in render() }
                }
                if busy { ProgressView("Generating pages");Button("Cancel generation") { generation?.cancel();epoch=UUID();busy=false } }
                // Filling reads the calendar per copy and lays out every cell, which can take seconds for a long plan.
                if inserting { ProgressView() }
                if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            }
            Section("Configuration") {
                Picker("Font",selection:Binding(get:{defaults.fontVersionID?.uuidString ?? defaults.fontCatalogID ?? "system"},set:{ value in
                    if let id=UUID(uuidString:value) { defaults.fontVersionID=id } else {defaults.fontVersionID=nil;defaults.fontCatalogID=value}
                })) {
                    Text("Caveat").tag("bundled.caveat");Text("Gochi Hand").tag("bundled.gochi-hand");Text("System · readable").tag("system")
                    ForEach(versions) { Text(PersonalFontLabels.version($0.id,projects:fontProjects)).tag($0.id.uuidString) }
                }.disabled(!fontsReady)
                Picker("Ink",selection:$defaults.ink) { Text("Marine").tag("marine");Text("Plum").tag("plum");Text("Ochre").tag("ochre");Text("Teal").tag("teal");Text("Graphite").tag("graphite") }
                ContrastChoice(paper:paper,ink:$defaults.ink)
                if entry?.id == "meetingbook.lined" { Picker("Ruling",selection:Binding(get:{ruling},set:{BookShelf.setRuling($0)})) { Text("Lined").tag("lined");Text("Grid").tag("grid");Text("Dots").tag("dots") } }
                Picker("Language",selection:$configuration.locale) { Text("Deutsch").tag("de");Text("English").tag("en") }
                // A choice only where there is one. Without it the generator follows the template: variants in turn, all of them per day or a review each week.
                if let entry,let variants=entry.variants[configuration.locale],variants.count>1 {
                    Picker("Layout",selection:$configuration.variant) {
                        Text("As the template has it").tag(String?.none)
                        ForEach(variants) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if configuration.variant == nil { Text("The template picks the variants and their order, and the preview shows them.").font(.caption) }
                }
                if fields.contains("count"),composition == nil { Stepper("Count: \(configuration.count)",value:$configuration.count,in:1...500) }
                if fields.contains("year") { Stepper("Year: \(configuration.year)",value:$configuration.year,in:1900...2199) }
                if fields.contains("month") { Stepper("Month: \(configuration.month)",value:$configuration.month,in:1...12) }
                if fields.contains("day") { Stepper("Day: \(configuration.day)",value:$configuration.day,in:1...((try? CalendarLayout.days(year:configuration.year,month:configuration.month)) ?? 31)) }
                if fields.contains("mondayFirst") { Toggle("Week starts on Monday",isOn:$configuration.mondayFirst) }
                if fields.contains("schoolYear") { Toggle("School year",isOn:$configuration.schoolYear) }
                if fields.contains("people") { Stepper("People: \(configuration.people)",value:$configuration.people,in:1...24) }
                if fields.contains("holidayJurisdiction") {
                    Picker("Holidays",selection:$configuration.holidayJurisdiction) { Text("None").tag("none");Text("Germany").tag("DE");ForEach(CalendarLayout.jurisdictions.filter{$0 != "none" && $0 != "DE"},id:\.self) { Text(holidayName($0)).tag($0) } }
                    Text("Holiday rules are current-rule projections; local exceptions may apply.").font(.caption)
                }
                Picker("Document size",selection:$configuration.textSize) { Text("Small · 24").tag(24.0);Text("Medium · 30").tag(30.0);Text("Large · 36").tag(36.0) }
            }
            if fields.contains("importedVacations") {
                Section("Vacation periods") {
                    DatePicker("From",selection:$vacationStart,displayedComponents:.date)
                    DatePicker("Through",selection:$vacationEnd,displayedComponents:.date)
                    TextField("Period name",text:$vacationTitle)
                    TextField("Source",text:$vacationSource)
                    Button("Add period") {
                        // The picker date is local; reading it in UTC would shift the day near midnight.
                        func day(_ date:Date) throws -> Date { let c=TemplateConfiguration(today:date);return try CalendarLayout.date(year:c.year,month:c.month,day:c.day) }
                        do { let interval=CalendarInterval(start:try day(vacationStart),end:try day(vacationEnd),title:vacationTitle,source:vacationSource);try interval.validate();configuration.importedVacations.append(interval) } catch { self.error=error.localizedDescription }
                    }.disabled(vacationSource.isEmpty || configuration.importedVacations.count>=100)
                    ForEach(Array(configuration.importedVacations.enumerated()),id:\.offset) { index,period in
                        HStack { Text(period.title);Spacer();Button("Remove",role:.destructive) { configuration.importedVacations.remove(at:index) } }
                    }
                }
            }
            if let composition {
                Section("Pages per module") {
                    ForEach(composition.items,id:\.id) { item in
                        Stepper(value:Binding(get:{configuration.compositionCounts[item.id] ?? item.count},set:{configuration.compositionCounts[item.id]=$0}),in:0...500) {
                            Text("\(catalog.entries.first{$0.id==item.id}?.title(locale:configuration.locale) ?? item.id): \(configuration.compositionCounts[item.id] ?? item.count)")
                        }
                    }
                }
            }
            if TemplateCatalog.fillablePlanners.contains(choice.id) {
                Section("Calendar") {
                    Toggle("Fill in appointments",isOn:$fillEvents).accessibilityIdentifier("template.fillEvents").onChange(of:fillEvents) { _,on in if on { Task { await allow(.calendar) } } }
                    // The week schedule has no task cells: every reminder would go on the extra page.
                    if choice.id != "planner.week_2" { Toggle("Fill in due reminders",isOn:$fillReminders).accessibilityIdentifier("template.fillReminders").onChange(of:fillReminders) { _,on in if on { Task { await allow(.reminders) } } } }
                    refusedNote
                    Text(choice.id == "planner.week_2" ? "Your appointments are filled in when you use the template. Later changes in the calendar do not change the pages." : "Your appointments and reminders are filled in when you use the template. Later changes do not change the pages.").font(.caption)
                }
            }
            if choice.id == PlannerFill.todo {
                Section("Reminders") {
                    Toggle("Fill in open reminders",isOn:$fillReminders).accessibilityIdentifier("template.fillReminders").onChange(of:fillReminders) { _,on in if on { Task { await allow(.reminders) } } }
                    refusedNote
                    Text("Your open reminders are filled in when you use the template. Later changes do not change the pages.").font(.caption)
                }
            }
            Section { Button("Generate preview") { generate() }.disabled(busy || inserting || !fontsReady);Text("Up to 5,000 pages. Nothing is added until you use this template.").font(.caption) }
            }.listRowBackground(paperAppearance.color)
            }.paperSurface()
        .paperContext(paperAppearance)
        .navigationTitle("Template").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement:.primaryAction) {
                Button("Use template") { Task { inserting=true;defer { inserting=false };do { var selectedDefaults=defaults;selectedDefaults.fontSize=configuration.textSize;var pages=plan.map(styled);if fillEvents || fillReminders { guard let filled=try await filled(pages,selectedDefaults) else { return };pages=filled };try await insert(pages,selectedDefaults) } catch { self.error=error.localizedDescription } } }.disabled(plan.isEmpty || busy || inserting)
            }
            ToolbarItem(placement:.secondaryAction) {
                Button {
                    favorites=TemplateChooser.toggled(choice.id,in:favorites)
                } label: {Label {Text("Favorite")} icon: {AppSymbol.favorite.image(in:personalSymbols,selected:TemplateChooser.marked(favorites).contains(choice.id))}}
            }
        }
        .task {
            if fields.contains("year") { let today=TemplateConfiguration(today:Date());configuration.year=today.year;configuration.month=today.month;if fields.contains("day") { configuration.day=today.day } }
            configuration.locale=TemplateChooser.language()
            if fillFromCalendar,TemplateCatalog.fillablePlanners.contains(choice.id),!fillEvents { fillEvents=true;fillReminders=choice.id != "planner.week_2" }
            if fillFromCalendar,choice.id == PlannerFill.todo { fillReminders=true }
            defaults=await store.preferences().textDefaults ?? TextDefaults();let fonts=await TemplateRenderer.registeredFonts(store);fontProjects=fonts.projects;versions=fonts.versions
            fontsReady=true;configuration.textSize=defaults.fontSize;generate();if let message=fonts.error { error=message }
        }
        .onChange(of:configuration) { _,value in
            if let days=try? CalendarLayout.days(year:value.year,month:value.month),value.day>days { configuration.day=days;return }
            if generatedConfiguration != value { generation?.cancel();epoch=UUID();plan=[];preview=nil;busy=false } }
        .onChange(of:defaults) { _,value in if generatedDefaults != value { generation?.cancel();epoch=UUID();plan=[];preview=nil;busy=false } }
        .onChange(of:paper) { _,_ in render() }
        .onChange(of:ruling) { _,_ in render() }
        .onChange(of:book.dark) { _,_ in render() }
        .onDisappear { generation?.cancel() }
    }
    private func generate() {
        generatedConfiguration=configuration;generatedDefaults=defaults
        generation?.cancel();let token=UUID();epoch=token;busy=true;error=nil;plan=[];preview=nil
        let font=HandwritingFontCatalog.font(catalogID:defaults.fontCatalogID,personalVersion:versions.first{$0.id==defaults.fontVersionID},size:configuration.textSize)
        let config: TemplateConfiguration
        do { config=try TemplateRenderer.measuredConfiguration(configuration,font:font) } catch { self.error=error.localizedDescription;busy=false;return }
        let id=choice.id
        let work=Task.detached { try catalog.instantiate(id:id,configuration:config) };generation=work
        Task { do { let output=try await work.value;guard epoch==token else { return };plan=output;previewIndex=0;busy=false;render() } catch { guard epoch==token else { return };busy=false;if !(error is CancellationError) { self.error=error.localizedDescription } } }
    }
    @ViewBuilder private var refusedNote: some View {
        if let refused {
            Text(refusal(refused)).foregroundStyle(.secondary).accessibilityIdentifier("template.fillRefused")
            if SourceSearch.shared.access[refused] != .restricted { Button("Open Settings") { if let url=URL(string:UIApplication.openSettingsURLString) { openURL(url) } } }
        }
    }
    /// Turns a switch back off where MeetingBook may not read its source, and says so.
    @discardableResult private func allow(_ source: Source) async -> Bool {
        guard await PlannerFill.refused([source],in:SourceSearch.shared) == nil else { refuse(source);return false }
        if refused == source { refused=nil };return true
    }
    /// Why a switch went off. Where Screen Time or device management blocks the source, Settings has no switch for it, so it says what Settings > Sources says.
    private func refusal(_ source: Source) -> String {
        SourceSearch.shared.access[source] == .restricted ? String(localized:"Blocked by Screen Time or device management.") : source == .calendar ? String(localized:"MeetingBook may not read your calendar. You can allow it in Settings.") : String(localized:"MeetingBook may not read your reminders. You can allow it in Settings.")
    }
    private func refuse(_ source: Source) { refused=source;if source == .calendar { fillEvents=false } else { fillReminders=false } }
    /// The calendar is read here and only here, when the pages are really added; the preview stays empty. Nil where access was refused meanwhile: nothing is added then.
    private func filled(_ pages: [PageContent],_ selectedDefaults: TextDefaults) async throws -> [PageContent]? {
        let search=SourceSearch.shared
        // The text of the page in the template's language, with the device's region and clock.
        if choice.id == PlannerFill.todo {
            guard let filled=try await PlannerFill.list(pages,asking:search,defaults:selectedDefaults,versions:versions,calendar:SourceSearch.gregorian,locale:SourceText.locale(language:configuration.locale,device:.current)) else { refuse(.reminders);error=refusal(.reminders);return nil }
            return filled
        }
        guard let filled=try await PlannerFill.fill(pages,asking:search,events:fillEvents,reminders:fillReminders,defaults:selectedDefaults,versions:versions,calendar:SourceSearch.gregorian,locale:SourceText.locale(language:configuration.locale,device:.current),now:Date()) else {
            // Said again at the top as well: the Calendar section may be scrolled out of sight while the toolbar button is tapped.
            let source: Source=fillEvents && search.access[.calendar]?.canRead != true ? .calendar : .reminders
            refuse(source);error=refusal(source);return nil
        }
        return filled
    }
    private func styled(_ template: TemplateInstance) -> PageContent {
        var content=PageContent();content.version=2;content.template=template;content.style.paper=paper;content.style.ink=defaults.ink;content.style.fontSize=configuration.textSize
        if template.takesPaperRuling { content.style.ruling=ruling };return content
    }
    private func render() {
        guard plan.indices.contains(previewIndex) else { return }
        do { let content=styled(plan[previewIndex]);preview=try PageRenderer.image(content,resources:.init(),scale:0.7,dark:paperAppearance.dark) } catch { self.error=error.localizedDescription }
    }
}

/// Writes the appointments and due reminders of a planner's days into its cells, once, as ordinary text in the font, size and ink of `defaults`.
/// What a cell cannot show whole is listed in full on lined pages headed "More appointments" right after its copy. No event id stays on a page, so a later change in the calendar changes nothing there.
@MainActor enum PlannerFill {
    /// The to-do list that fills itself with the open reminders.
    static let todo="journal.todo"
    struct TooManyPages: LocalizedError { var errorDescription: String? { String(localized:"Too many pages. Choose a shorter period.") } }
    private struct Item { var id: String,text: String,whole: Bool }
    /// Asks iOS where it has not asked yet and answers the first of `sources` MeetingBook may not read.
    /// Asked again on every insert: with access taken away in Settings since the switch was turned on, EventKit answers nothing without a word.
    static func refused(_ sources: [Source],in search: SourceSearch) async -> Source? {
        for source in sources { await search.ask(source);if search.access[source]?.canRead != true { return source } }
        return nil
    }
    /// Asks again for every source a switch wants, and only then reads: the reminders at once, the appointments per copy. Nil where one is refused, and nothing is read then.
    static func fill(_ pages: [PageContent],asking search: SourceSearch,events wanted: Bool,reminders remind: Bool,defaults: TextDefaults,versions: [FontVersion],calendar: Calendar,locale: Locale,now: Date) async throws -> [PageContent]? {
        guard await refused((wanted ? [Source.calendar] : [])+(remind ? [Source.reminders] : []),in:search) == nil else { return nil }
        let readers=search.readers
        var reminders: [SourceReminder]?=nil,events: (@MainActor (DateInterval) async throws -> [SourceEvent])?=nil
        if remind { reminders=try await readers.reminders() }
        if wanted { events={ try await readers.events(in:$0) } }
        return try await fill(pages,events:events,reminders:reminders,defaults:defaults,versions:versions,calendar:calendar,locale:locale,now:now)
    }
    /// Asks for the reminders as `fill` does, then writes the open ones into the rows of the to-do list. Nil where they may not be read.
    static func list(_ pages: [PageContent],asking search: SourceSearch,defaults: TextDefaults,versions: [FontVersion],calendar: Calendar,locale: Locale) async throws -> [PageContent]? {
        guard await refused([.reminders],in:search) == nil else { return nil }
        return try list(pages,reminders:try await search.readers.reminders(),defaults:defaults,versions:versions,calendar:calendar,locale:locale)
    }
    /// One open reminder per row, the earliest due first and those without a date last: its title under "Task", its day under "By". The lists of the plan fill one after the other; more reminders than they hold go on further lists.
    /// A list may cover several pages: with more than three columns its table breaks into two, and the "By" column can stand on the next page.
    static func list(_ pages: [PageContent],reminders: [SourceReminder],defaults: TextDefaults,versions: [FontVersion],calendar: Calendar,locale: Locale) throws -> [PageContent] {
        var queue=reminders.sorted { SourceSearch.order($0,calendar)<SourceSearch.order($1,calendar) }[...]
        let day=Date.FormatStyle(locale:locale,calendar:calendar,timeZone:calendar.timeZone).day(.twoDigits).month(.twoDigits)
        typealias Cell=(page: Int,region: WritingRegion)
        // The cells of each list in page order, the column named in the template's language. Every copy numbers its rows from 1 again, so a row that does not count up starts the next list.
        func lists(_ pages: [PageContent],_ names: Set<String>) -> [[Int:Cell]] {
            var result: [[Int:Cell]]=[],current: [Int:Cell]=[:],previous=0
            for (page,content) in pages.enumerated() {
                for region in content.template.writingRegions {
                    guard let label=region.label,let mark=label.range(of:" · #",options:.backwards),let row=Int(label[mark.upperBound...]),names.contains(String(label[..<mark.lowerBound])) else { continue }
                    if row<=previous,!current.isEmpty { result.append(current);current=[:] }
                    current[row]=(page,region);previous=row
                }
            }
            if !current.isEmpty { result.append(current) }
            return result
        }
        func fill(_ pages: [PageContent]) throws -> [PageContent] {
            var copy=pages
            let tasks=lists(pages,["Aufgabe","Task"]),dates=lists(pages,["Bis","By"])
            for (index,list) in tasks.enumerated() {
                for row in list.keys.sorted() {
                    guard let reminder=queue.popFirst(),let task=list[row] else { break }
                    try write(reminder.title,in:task.region,on:&copy[task.page],defaults:defaults,versions:versions)
                    if let due=reminder.due,dates.indices.contains(index),let date=dates[index][row] { try write(due.formatted(day),in:date.region,on:&copy[date.page],defaults:defaults,versions:versions) }
                }
            }
            for page in copy { try page.validate() }
            return copy
        }
        let count=lists(pages,["Aufgabe","Task"]).count
        // A list without task rows would never empty the queue.
        guard count>0 else { return pages }
        var output=try fill(pages)
        let one=Array(pages.prefix(max(1,pages.count/count)))
        while !queue.isEmpty {
            output += try fill(one)
            guard output.count<=5000 else { throw TooManyPages() }
        }
        return output
    }
    /// Writes one line into a region in the book's hand, cut short with "…" where it does not fit.
    private static func write(_ text: String,in region: WritingRegion,on page: inout PageContent,defaults: TextDefaults,versions: [FontVersion]) throws {
        var block=TextBlock(text:"",frame:region.frame,zIndex:page.textBlocks.count,fontVersionID:defaults.fontVersionID)
        block.fontSize=defaults.fontSize;block.ink=defaults.ink;block.fontCatalogID=defaults.fontCatalogID;block.writingRegionID=region.id;block.baselineIndex=0
        let content=page
        func fits(_ text: String) -> Bool { var b=block;b.text=text;return (try? TextBlockView.paginate(block:b,content:content,versions:versions).count) == 1 }
        var written=text
        if !fits(text) {
            let characters=Array(text);var short=0,long=characters.count-1
            while short<long { let mid=(short+long+1)/2;if fits(String(characters.prefix(mid))+"…") { short=mid } else { long=mid-1 } }
            written=short>0 ? String(characters.prefix(short))+"…" : ""
        }
        guard !written.isEmpty else { return }
        block.text=written;page.textBlocks.append(block)
    }
    /// `events` is asked once per copy, for the days of that copy; `reminders` are the open ones, nil when they are not wanted. Days and times count in `calendar`.
    static func fill(_ pages: [PageContent],events: (@MainActor (DateInterval) async throws -> [SourceEvent])?,reminders: [SourceReminder]?,defaults: TextDefaults,versions: [FontVersion],calendar: Calendar,locale: Locale,now: Date) async throws -> [PageContent] {
        var output: [PageContent]=[],sheet: TemplateInstance?
        for copy in TemplateCatalog.copies(pages.map(\.template)) {
            try Task.checkCancellation()
            var filled=Array(pages[copy])
            let cells=TemplateCatalog.plannerCells(filled.map(\.template))
            let all=cells.enumerated().flatMap { page,list in list.map { (page:page,cell:$0) } }
            func day(_ c: PlannerCell) -> DateInterval? {
                guard let start=calendar.date(from:DateComponents(year:c.year,month:c.month,day:c.day)),let end=calendar.date(byAdding:.day,value:1,to:start) else { return nil }
                return DateInterval(start:start,end:end)
            }
            let days=all.compactMap { day($0.cell) }
            guard let first=days.map(\.start).min(),let end=days.map(\.end).max() else { output += filled;continue }
            let span=DateInterval(start:first,end:end)
            // A canceled appointment is left out entirely, from the cells and from the extra page.
            let found=(try await events?(span) ?? []).filter { !$0.canceled && SourceSearch.overlaps($0,span) }.sorted { SourceSearch.order($0,calendar)<SourceSearch.order($1,calendar) }
            // Due inside the copy's days only: a reminder already overdue before the first day stays out, also from the extra page.
            let due=(reminders ?? []).filter { SourceSearch.due($0,in:span) }.sorted { SourceSearch.order($0,calendar)<SourceSearch.order($1,calendar) }
            func key(_ c: PlannerCell) -> String { "\(c.year)-\(c.month)-\(c.day)-\(c.hour ?? -1)-\(c.kind == .events ? "e":"t")" }
            // The list of a day's tasks may break over two regions: the first takes what fits, the rest goes on to the next, and only the last says how many are left.
            let last=Dictionary(all.indices.map { (key(all[$0].cell),$0) },uniquingKeysWith:{ max($0,$1) })
            var queues: [String:[Item]]=[:],shown=Set<String>()
            func items(_ c: PlannerCell,_ d: DateInterval) -> [Item] {
                func time(_ date: Date) -> String { SourceText.time(date,calendar,locale) }
                switch (c.kind,c.hour) {
                case (.events,nil):
                    // A day an appointment goes on into shows it with an arrow and no time; only its first day counts as showing it whole.
                    return found.filter { SourceSearch.overlaps($0,d) }.map { e in Item(id:"e"+e.id,text:e.start<d.start ? "→ "+SourceText.title(e,locale) : e.allDay ? SourceText.title(e,locale) : time(e.start)+" "+SourceText.title(e,locale),whole:e.start >= d.start) }
                case (.events,let hour?):
                    // An hour row takes what begins in it. A whole day, or a time outside the rows, goes to the extra page.
                    return found.filter { !$0.allDay && $0.start >= d.start && $0.start<d.end && calendar.component(.hour,from:$0.start) == hour }.map { Item(id:"e"+$0.id,text:SourceText.entry($0,compact:true,calendar:calendar,locale:locale),whole:true) }
                case (.tasks,_):
                    // The task list of a day has its squares printed already.
                    let box=filled[0].template.definitionID == "planner.day_1" ? "" : TextParagraph.openBox
                    return due.filter { SourceSearch.due($0,in:d) }.map { r in Item(id:"r"+r.id,text:box+(r.timed ? r.due.map { time($0)+" " } ?? "" : "")+SourceText.title(r,locale),whole:true) }
                }
            }
            for (index,place) in all.enumerated() {
                let k=key(place.cell)
                guard let d=day(place.cell),let region=filled[place.page].template.writingRegions.first(where: { $0.id == place.cell.regionID }) else { continue }
                let list=queues[k] ?? items(place.cell,d),closing=last[k] == index
                guard !list.isEmpty else { continue }
                var block=TextBlock(text:"",frame:region.frame,zIndex:filled[place.page].textBlocks.count,fontVersionID:defaults.fontVersionID)
                block.fontSize=defaults.fontSize;block.ink=defaults.ink;block.fontCatalogID=defaults.fontCatalogID;block.writingRegionID=region.id;block.baselineIndex=0
                // Measured as dateLine does: a layout that throws counts as not fitting.
                func fits(_ text: String) -> Bool { var b=block;b.text=text;return (try? TextBlockView.paginate(block:b,content:filled[place.page],versions:versions).count) == 1 }
                let separator=region.baselines.count>1 ? "\n" : " · "
                func text(_ n: Int) -> String { list.prefix(n).map(\.text).joined(separator:separator)+(closing && n<list.count ? " +\(list.count-n)" : "") }
                // The most entries that fit, found by halving: each try lays out the text once.
                var low=0,high=list.count
                while low<high { let mid=(low+high+1)/2;if fits(text(mid)) { low=mid } else { high=mid-1 } }
                var written=low>0 ? text(low) : ""
                if low == 0,closing {
                    // Not even the first fits: it is cut short with "…" so the day does not look empty, and is listed whole on the extra page. With no room for that, "+N" alone, else nothing.
                    let characters=Array(list[0].text),more=list.count>1 ? " +\(list.count-1)" : ""
                    var short=0,long=characters.count-1
                    while short<long { let mid=(short+long+1)/2;if fits(String(characters.prefix(mid))+"…"+more) { short=mid } else { long=mid-1 } }
                    written=short>0 ? String(characters.prefix(short))+"…"+more : fits("+\(list.count)") ? "+\(list.count)" : ""
                }
                for item in list.prefix(low) where item.whole { shown.insert(item.id) }
                queues[k]=Array(list.dropFirst(low))
                guard !written.isEmpty else { continue }
                block.text=written;filled[place.page].textBlocks.append(block)
            }
            for page in filled { try page.validate() }
            output += filled
            let rest=found.filter { !shown.contains("e"+$0.id) }.map(SourceHit.event)+due.filter { !shown.contains("r"+$0.id) }.map(SourceHit.reminder)
            if !rest.isEmpty {
                let text=TextParagraph.titleMark+SourceText.label("More appointments",locale)+"\n"+SourceText.lines(rest,now:now,calendar:calendar,locale:locale,since:span.start)
                sheet=try sheet ?? PageCanvasController.linedSheet(defaults:defaults,fontVersionID:defaults.fontVersionID,versions:versions)
                output += try PageCanvasController.linedPages(text,style:filled[0].style,defaults:defaults,fontVersionID:defaults.fontVersionID,versions:versions,sheet:sheet)
            }
            guard output.count+pages.count-copy.upperBound<=5000 else { throw TooManyPages() }
        }
        return output
    }
}


private func holidayName(_ code:String) -> LocalizedStringKey {
    switch code {
    case "BW": "Baden-Württemberg"
    case "BY": "Bavaria"
    case "BE": "Berlin"
    case "BB": "Brandenburg"
    case "HB": "Bremen"
    case "HH": "Hamburg"
    case "HE": "Hesse"
    case "MV": "Mecklenburg-Western Pomerania"
    case "NI": "Lower Saxony"
    case "NW": "North Rhine-Westphalia"
    case "RP": "Rhineland-Palatinate"
    case "SL": "Saarland"
    case "SN": "Saxony"
    case "ST": "Saxony-Anhalt"
    case "SH": "Schleswig-Holstein"
    case "TH": "Thuringia"
    default: LocalizedStringKey(code)
    }
}
