import SwiftUI
import CoreHaptics
import MeetingBookCore

struct CustomizeView: View {
    private var paperAppearance: PaperAppearance { PaperAppearance(defaultPaper:paper,dark:book.dark) }
    @Environment(\.paperAppearance) private var book
    @Environment(\.personalSymbols) private var personalSymbols
    let store: NotebookStore
    let session: EditorSession?
    var library:LibraryModel? = nil
    @Environment(\.bookCover) private var coverStore
    @Environment(\.coverFonts) private var coverFonts
    @State private var coverSettings=false
    @State private var symbolStudio=false
    @Environment(\.dismiss) private var dismiss
    @State private var defaults=TextDefaults()
    @State private var versions:[FontVersion]=[]
    @State private var fontProjects:[FontProject]=[]
    @State private var preview: EditorSession.Preview?
    @State private var previewImage: UIImage?
    @State private var error: String?
    @State private var busy=false
    @State private var fontsReady=false
    @State private var savedDefaults: TextDefaults?
    private var paper: String {BookShelf.paper ?? "classic"}
    private var ruling: String {BookShelf.ruling}
    @AppStorage("haptics") private var haptics=true
    @AppStorage("pageTurnSound") private var pageTurnSound=true
    @AppStorage("startup") private var startup="last"
    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section("New writing") {
                    Picker("Font",selection:Binding(get:{defaults.fontVersionID?.uuidString ?? defaults.fontCatalogID ?? "system"},set:{value in if let id=UUID(uuidString:value) {defaults.fontVersionID=id} else {defaults.fontVersionID=nil;defaults.fontCatalogID=value} })) {
                        Text("Caveat").tag("bundled.caveat");Text("Gochi Hand").tag("bundled.gochi-hand");Text("System · readable").tag("system")
                        ForEach(versions) { Text(PersonalFontLabels.version($0.id,projects:fontProjects)).tag($0.id.uuidString) }
                    }
                    Picker("Document size",selection:$defaults.fontSize) { Text("Small · 24").tag(24.0);Text("Medium · 30").tag(30.0);Text("Large · 36").tag(36.0) }
                    Picker("Ink",selection:$defaults.ink) { Text("Marine").tag("marine");Text("Plum").tag("plum");Text("Ochre").tag("ochre");Text("Teal").tag("teal");Text("Graphite").tag("graphite") }
                    Picker("Ruling",selection:Binding(get:{ruling},set:{BookShelf.setRuling($0)})) { Text("Lined").tag("lined");Text("Grid").tag("grid");Text("Dots").tag("dots") }
                    ContrastChoice(paper:paper,ink:$defaults.ink)
                    Text("ÄÖÜ äöü ß € · A quiet place to think.").font(Font(HandwritingFontCatalog.font(catalogID:defaults.fontCatalogID,personalVersion:versions.first{$0.id==defaults.fontVersionID},size:defaults.fontSize)))
                    Text("Defaults apply to new writing. Existing pages change only after preview and confirmation.").font(.caption)
                    Button("Save defaults") { run { try await save(defaults) } }.disabled(!fontsReady)
                }
                if let session {
                    Section("Existing note") {
                        Button("Preview on this note") {
                            run {
                                try await session.leave()
                                await session.loadFonts()
                                let candidate=try session.preview(pageIDs:Set(session.snapshot.note.pageIDs)) { content in
                                    content.prepareForEditing();content.style.paper=paper;content.style.ink=defaults.ink;content.style.fontSize=defaults.fontSize
                                    if content.template.takesPaperRuling { content.style.ruling=ruling }
                                    for i in content.textBlocks.indices { content.textBlocks[i].fontCatalogID=defaults.fontCatalogID;content.textBlocks[i].fontVersionID=defaults.fontVersionID;content.textBlocks[i].fontSize=defaults.fontSize;content.textBlocks[i].ink=defaults.ink }
                                }
                                if let content=candidate.contents[session.activePageID] { let resources=try await PageRenderer.resources(for:content,store:store);previewImage=try PageRenderer.image(content,resources:resources,scale:0.6,dark:paperAppearance.dark) }
                                preview=candidate
                            }
                        }.disabled(session.busy || session.hasCurrentAssetWrites || !fontsReady)
                        if let previewImage { Image(uiImage:previewImage).resizable().scaledToFit().frame(maxHeight:400) }
                        if let preview { Button("Apply to note") { run { try await session.apply(preview);self.preview=nil;previewImage=nil } }.disabled(session.busy || session.hasCurrentAssetWrites || !fontsReady) }
                        Button { run { try await session.undo() } } label: { Label { Text("Undo") } icon: { AppSymbol.undo.image(in:personalSymbols) } }.disabled(!session.canUndo || session.hasCurrentAssetWrites)
                    }
                }
                Section("App appearance") {
                    if coverStore != nil {Button {coverSettings=true} label: {Label {Text("Design cover")} icon: {AppSymbol.designCover.image(in:personalSymbols)}}.accessibilityIdentifier("cover.customize")}
                    Button { symbolStudio=true } label: { Label {Text("Own app symbols")} icon: {AppSymbol.appSymbols.image(in:personalSymbols)} }.accessibilityIdentifier("symbols.open")
                }
                Section("Opening the notebook") {
                    Picker("Start with",selection:$startup) { Text("Last page").tag("last");Text("New note").tag("new");Text("Latest bookmark").tag("bookmark") }
                    if CHHapticEngine.capabilitiesForHardware().supportsHaptics { Toggle("Haptic feedback",isOn:$haptics) }
                    Toggle("Page turning sound",isOn:$pageTurnSound)
                }
                Section { NavigationLink { SourcesPage() } label: { Label("Sources",systemImage:"tray.full") }.accessibilityIdentifier("customize.sources") }
                Section("Privacy and help") {
                    Text("MeetingBook works without registration. It goes online only for iCloud transfer, for the sources Places, Wikipedia and Weather, and to summarize Wikipedia articles through Apple’s Private Cloud Compute, each only once you turn it on. It does not record audio, read your location, run analytics, or recognize text in drawings. If a photo you insert is kept in iCloud, iOS loads it from there. None of it goes to us.")
                    Text(SourcesPage.privacy)
                    Text("Optional iCloud transfer requires your consent for the selected account and library, including notes, images and personal handwriting fonts. Local saves continue independently. Keep separate backups of important work.")
                    Text("If saving fails, keep this window open and use Export and recovery to capture its unsaved drafts. Other windows and open Font Studio drawings must be exported from their own window.")
                }
                Section("Licenses") {
                    ForEach(HandwritingFontCatalog.entries,id:\.id) { entry in NavigationLink(entry.name) { ScrollView { Text((try? HandwritingFontCatalog.licenseText(for:entry)) ?? String(localized:"License unavailable")).padding().textSelection(.enabled) }.paperSurface() } }
                }
                Section("Software") {
                    NavigationLink("ZIPFoundation · MIT license") {
                        ScrollView { Text((Bundle.main.url(forResource:"ZIPFoundation-MIT",withExtension:"txt").flatMap {try? String(contentsOf:$0,encoding:.utf8)}) ?? String(localized:"License unavailable")).padding().textSelection(.enabled) }.paperSurface()
                    }
                }
                if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                }.listRowBackground(paperAppearance.color)
            }.paperSurface().navigationTitle("Customize").disabled(busy)
                .toolbar { Button("Done") { run { if unsaved { try await save(defaults) };dismiss() } } }
                .task { defaults=await store.preferences().textDefaults ?? TextDefaults();savedDefaults=defaults;let fonts=await TemplateRenderer.registeredFonts(store);fontProjects=fonts.projects;versions=fonts.versions;if let message=fonts.error { error=message };fontsReady=true }
                .onChange(of:defaults) { _,_ in preview=nil;previewImage=nil }
                .onChange(of:paper) { _,_ in preview=nil;previewImage=nil }
                .onChange(of:ruling) { _,_ in preview=nil;previewImage=nil }
                .onChange(of:book.dark) { _,_ in preview=nil;previewImage=nil }
                .sheet(isPresented:$coverSettings) {if let coverStore {CoverSettingsView(store:coverStore,fonts:coverFonts).bookCoverShield(allowInitiallyClosed:true,offersDesign:false)}}
                .fullScreenCover(isPresented:$symbolStudio) { SymbolStudio().bookCoverShield() }
        }.paperContext(paperAppearance)
        // Swiping the sheet away skips Done; the values are captured before the view state goes away.
        .onDisappear { if unsaved { let d=defaults;Task { try? await save(d) } } }
    }
    private var unsaved: Bool { fontsReady && defaults != savedDefaults }
    private func save(_ d: TextDefaults) async throws { var p=await store.preferences();p.version=2;p.textDefaults=d;try await store.savePreferences(p);savedDefaults=d;library?.syncForeground();await session?.loadFonts() }
    private func run(_ action:@escaping @MainActor () async throws -> Void) { Task { busy=true;defer {busy=false};do {try await action()} catch {self.error=error.localizedDescription} } }
}

@MainActor enum PaperContrast {
    static func ratio(paper: String,ink: String) -> Double {
        func luminance(_ color: UIColor) -> Double {
            // The warning judges the light paper every export shows.
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;color.resolvedColor(with:UITraitCollection(userInterfaceStyle:.light)).getRed(&r,green:&g,blue:&b,alpha:&a)
            func linear(_ v:CGFloat) -> Double { let x=Double(v);return x<=0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4) }
            return 0.2126*linear(r)+0.7152*linear(g)+0.0722*linear(b)
        }
        let paper=luminance(PageRenderer.paperColor(paper)),ink=luminance(TextBlockView.ink(ink))
        return (max(paper,ink)+0.05)/(min(paper,ink)+0.05)
    }
}
struct ContrastChoice: View {
    let paper: String
    @Binding var ink: String
    var body: some View {
        if PaperContrast.ratio(paper:paper,ink:ink)<4.5 {
            VStack(alignment:.leading,spacing:8) {
                Label("Low contrast when this page is scaled down.",systemImage:"eye.trianglebadge.exclamationmark")
                Button("Use graphite for stronger contrast") { ink="graphite" }
            }.font(.subheadline)
        }
    }
}

struct SyncSettingsView:View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Bindable var library:LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var consent=false
    @State private var retireConfirmation=false
    var body:some View {
        NavigationStack {
            Form {
                Group {
                if !library.allowsCloud {
                    Section("iCloud transfer") {Text("Only the first book can use iCloud transfer, so the notes of different books never mix in iCloud.").accessibilityIdentifier("sync.firstBookOnly")}
                } else {
                Section("iCloud transfer") {
                    Text(status).accessibilityIdentifier("sync.status")
                    Text("Local saves work independently of iCloud. Sync is not a separate backup.").font(.caption)
                    if library.syncBusy {ProgressView("Preparing transfer")}
                    if library.inspection == nil {
                        Button("Inspect iCloud library") {Task {await library.beginCloudInspection()}}.disabled(library.syncBusy)
                        if library.syncScope?.accountFingerprint != nil {Button("Resume or retry this account") {Task {await library.retryCloud()}}.disabled(library.syncBusy)}
                    }
                    if library.inspection != nil {Button("Retry inspection") {Task {await library.retryCloud()}}.disabled(library.syncBusy)}
                    Button("Disable transfer, keep data") {Task {await library.disableCloud()}}.accessibilityIdentifier("sync.disable")
                    Text("Disabling keeps local and iCloud data. Already submitted transfers may finish.").font(.caption)
                }
                }
                if library.inspection != nil {
                    Section("Choose this account’s library") {
                        Text("\(library.inspectionNotes) cloud notes available for inspection")
                        Text("Inspection may still have pending downloads. The current local library remains recoverable.")
                        Toggle("I allow notes, images and personal handwriting fonts, including future edits, to be transferred for this account and library.",isOn:$consent).accessibilityIdentifier("sync.consent")
                        Text("Merge adds all current local content as new copies to this cloud library. Keep separate opens the cloud library and retains the local library on this device.").font(.caption)
                        Button("Merge all local content") {Task {await library.commitCloudChoice(merge:true,personalContentConsent:consent)}}.disabled(!consent || library.inspectionToken==nil)
                        Button("Keep libraries separate") {Task {await library.commitCloudChoice(merge:false,personalContentConsent:consent)}}.disabled(!consent || library.inspectionToken==nil)
                    }.disabled(library.syncBusy)
                }
                if let message=library.syncMessage {Section {Text(message).foregroundStyle(.secondary).textSelection(.enabled)}}
                if !library.pageConflicts.isEmpty {
                    Section("Page conflicts") {
                        Text("Choices affect the named page or deleted note. Other blocked changes may still need a separate decision.").font(.caption)
                        ForEach(library.pageConflicts) { conflict in
                            NavigationLink {SyncPageConflictView(library:library,conflict:conflict)} label: {Text(subject(conflict))}.accessibilityIdentifier("sync.conflict."+conflict.id.uuidString)
                        }
                    }
                }
                if !library.pendingSync.isEmpty {
                    Section("Pending changes") {
                        ForEach(library.pendingSync) { pending in
                            VStack(alignment:.leading,spacing:8) {
                                Text(reason(pending.reason)).font(.headline)
                                Text("\(pending.affectedPageIDs.count) pages · \(pending.affectedFontIDs.count) font projects")
                                if pending.reason == .conflict,let token=library.conflictToken {
                                    Text("This decision covers the complete incoming change, including its note structure and font changes.").font(.caption)
                                    Text(pending.entities.sorted().map{syncEntityDescription($0,library:library)}.joined(separator:"\n")).font(.caption).textSelection(.enabled)
                                    Button("Keep current complete change") {Task {await library.resolveConflict(transaction:pending.id,choice:.a,token:token)}}
                                    Button("Use incoming complete change") {Task {await library.resolveConflict(transaction:pending.id,choice:.b,token:token)}}
                                    Button("Keep both as separate copies") {Task {await library.resolveConflict(transaction:pending.id,choice:.both,token:token)}}
                                }
                            }
                        }
                        Text("Saved pages can still be protected by Undo in any window. Close Font Studio and finish drafts first.").font(.caption)
                        Button("Retire saved Undo history and retry") {retireConfirmation=true}
                    }.disabled(library.syncBusy)
                }
                if !library.transportIssues.isEmpty {
                    Section("Transfer needs attention") {
                        ForEach(library.transportIssues.keys.sorted(),id:\.self) { id in
                            if let issue=library.transportIssues[id] {
                                VStack(alignment:.leading,spacing:8) {
                                    Text(issueMessage(issue.code))
                                    if let deadline=issue.retryAfter {Text(deadline,format:.dateTime)}
                                    if [.offline,.quota,.rateLimited,.oversize,.service,.missingProvider].contains(issue.code),library.inspection != nil || library.syncScope?.enabled == true {Button("Retry transfer") {Task {await library.retryIssue(id)}}}
                                }
                            }
                        }
                        Text("Use Export and recovery to keep a separate package while transfer is blocked.").font(.caption)
                    }.disabled(library.syncBusy)
                }
                if !library.retainedRoots.isEmpty {
                    Section("Retained libraries on this device") {
                        Text("Open one retained library at a time with transfer disabled. Earlier unsaved drafts can be exported from their original window’s Export and recovery screen.").font(.caption)
                        ForEach(library.retainedRoots) {root in
                            if root.scope.receiveOnly == true {
                                Button("Resume read-only inspection") {Task {await library.resumeInspection(root.id)}}
                            } else {
                                Button {Task {await library.selectRetainedRoot(root.id)}} label: {
                                    VStack(alignment:.leading) {
                                        Text(root.scope.accountFingerprint == nil ? LocalizedStringResource("Retained local library") : LocalizedStringResource("Retained account library"))
                                        Text("\(root.notes) notes").font(.caption)
                                        Text(root.id.uuidString).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }.disabled(library.syncBusy)
                }
                }.listRowBackground(paperAppearance.color)
            }.paperSurface()
            .navigationTitle("iCloud").navigationBarTitleDisplayMode(.inline)
            .toolbar {Button("Done") {dismiss()}}
            .onChange(of:library.inspection?.rootID) {_,_ in consent=false}
            .task {do {try await library.refreshSyncDiagnostics()} catch {library.syncStatus = .integrity;library.syncMessage=error.localizedDescription};await library.loadRetainedRoots()}
            .confirmationDialog("Retire Undo history in every window for this library?",isPresented:$retireConfirmation,titleVisibility:.visible) {
                Button("Retire Undo history") {Task {await library.retireUndoAndRetry()}}
            } message: {Text("Only saved sessions are eligible. Undo and Redo will be cleared explicitly; saved revisions and recovery copies remain available.")}
        }
    }
    private var status:LocalizedStringResource {
        switch library.syncStatus {
        case .local: "On this device"
        case .disabled: "Transfer disabled; data retained"
        case .inspecting: "Inspecting iCloud without uploading local content"
        case .choice: "Waiting for your library and handwriting consent"
        case .pending: "Changes are still pending"
        case .checked: "No pending changes in this checked library"
        case .accountBlocked: "iCloud account needs attention"
        case .offline: "Transfer delayed; local work is available"
        case .quota: "iCloud storage is full; local work is available"
        case .integrity: "Transfer needs review; local content is retained"
        }
    }
    private func subject(_ conflict:SyncConflict) -> String {
        syncEntityDescription(library.conflictSubjects[conflict.id] ?? conflict.entity,library:library)
    }

    private func reason(_ reason:SyncPendingReason) -> LocalizedStringResource {
        switch reason {case .ready:"Ready for local activation";case .incomplete:"Waiting for complete downloaded content";case .leased:"Protected by an open draft or Undo history";case .conflict:"Complete change needs a decision";case .invalid:"Downloaded content could not be validated. The last valid content remains available."}
    }
    private func issueMessage(_ code:SyncTransportState.Code) -> LocalizedStringResource {
        switch code {
        case .offline:"Offline. Changes remain queued."
        case .quota:"iCloud storage is full. Free space and retry, or export a package."
        case .rateLimited:"iCloud requested a pause before retrying."
        case .oversize:"A transfer exceeds the supported size. Local content and package export remain available."
        case .serverVerification:"Waiting to verify the server’s existing content."
        case .collision:"Conflicting immutable content needs review. Nothing was silently replaced."
        case .service:"iCloud is temporarily unavailable."
        case .invalidDelivery:"Downloaded content could not be validated. The last valid content remains available."
        case .missingProvider:"A pending transfer could not be prepared. Retry after local work finishes."
        case .remoteDeletion:"A remote record is missing. Local data remains available for recovery."
        }
    }
}

private struct SyncPageConflictView:View {
    @Environment(\.paperAppearance) private var paperAppearance
    @Bindable var library:LibraryModel
    let conflict:SyncConflict
    @Environment(\.dismiss) private var dismiss
    @State private var previews:[UIImage]=[]
    @State private var sourceTexts:[String]=[]
    @State private var previewError:String?
    var body:some View {
        Form {
                Group {
            Section("Affected content") {
                Text(syncEntityDescription(library.conflictSubjects[conflict.id] ?? conflict.entity,library:library)).textSelection(.enabled)
                if conflict.deletionOperationID != nil {
                    Text("Keeping deletion archives the untouched recovery copy. Restoring a deleted note makes the whole note visible; restoring a page restores its membership and order. Keeping a separate note preserves the original deletion.")
                } else {Text("A and B are the preserved source versions shown below. Keeping both also keeps a separate recovery note.")}
                ForEach(previews.indices,id:\.self) {index in
                    VStack {Text(previewTitle(index));Image(uiImage:previews[index]).resizable().scaledToFit().frame(maxHeight:420).accessibilityLabel(Text(index==0 ? LocalizedStringResource("Version A page preview") : LocalizedStringResource("Version B page preview")));if sourceTexts.indices.contains(index) {DisclosureGroup("Readable version text") {Text(sourceTexts[index]).textSelection(.enabled)}}}
                }
                if let previewError {Text(previewError)}
            }
            if let token=library.conflictToken {
                Section("Choose a preserved version") {
                    Button(actionTitle(.a)) {choose(.a,token)}
                    Button(actionTitle(.b)) {choose(.b,token)}
                    Button(actionTitle(.both)) {choose(.both,token)}
                }.disabled(library.syncBusy || library.inspection != nil)
            }
            if let message=library.syncMessage {Text(message)}
            }.listRowBackground(paperAppearance.color)
            }.paperSurface().navigationTitle("Review conflict")
        .onChange(of:library.pageConflicts.map(\.id)) {_,ids in if !ids.contains(conflict.id) {dismiss()}}
        .task(id:paperAppearance.dark) {
            guard let store=library.store else {return}
            do {
                let revisions=try await store.conflictSourceRevisions(conflict)
                var images:[UIImage]=[]
                for revision in revisions {let resources=try await PageRenderer.resources(for:revision.content,store:store);images.append(try PageRenderer.image(revision.content,resources:resources,scale:0.6,dark:paperAppearance.dark))}
                guard library.store?.identity==store.identity else {return};previews=images;sourceTexts=revisions.map{$0.content.textBlocks.map(\.text).joined(separator:"\n")}
            } catch {previewError=error.localizedDescription}
        }
    }
    private func previewTitle(_ index:Int) -> LocalizedStringResource {
        if conflict.deletionOperationID != nil {return "Edited version"}
        return index==0 ? "Version A" : "Version B"
    }
    private func actionTitle(_ choice:SyncConflictChoice) -> LocalizedStringResource {
        if conflict.deletionOperationID != nil {
            switch choice {case .a:return "Keep deletion";case .b:return "Restore edited version";case .both:return "Keep as a separate note"}
        }
        switch choice {case .a:return "Keep version A";case .b:return "Keep version B";case .both:return "Keep both versions"}
    }
    private func choose(_ choice:SyncConflictChoice,_ token:String) {Task {await library.resolveConflict(page:conflict.id,choice:choice,token:token)}}
}


@MainActor private func syncEntityDescription(_ entity:String,library:LibraryModel) -> String {
    let parts=entity.split(separator:"/").map(String.init)
    if entity=="bookmarkOrder" {return String(localized:"Bookmark order")}
    if entity=="preference/textDefaults" {return String(localized:"New writing settings")}
    guard parts.count>=2,let id=UUID(uuidString:parts[1]) else {return String(localized:"Related saved content")}
    let subject:String
    if parts[0]=="note" {subject=String(localized:"Note: \(library.notes.first(where:{$0.id==id})?.title ?? id.uuidString)")}
    else if parts[0]=="page",let note=library.notes.first(where:{$0.pageIDs.contains(id)}) {
        let number=LibraryRules.displayNumbers(notes:library.notes)[id] ?? 0
        subject=String(localized:"Page \(number)")+" · "+note.title
    } else if parts[0]=="font" {subject=String(localized:"Font project: \(library.syncFontNames[id] ?? id.uuidString)")}
    else if parts[0]=="page" {subject=String(localized:"Page: \(id.uuidString)")}
    else {subject=String(localized:"Related saved content")}
    return subject
}
