import SwiftUI
import PhotosUI

struct CoverSettingsView: View {
    let store: BookCoverStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.paperAppearance) private var paper
    @Environment(\.personalSymbols) private var personalSymbols
    @Environment(\.notebookCovered) private var covered
    /// Handed over, as a sheet does not reliably inherit the notebook's environment.
    let fonts: [(name:String,label:String)]
    /// Only from the closed cover of a book other than the first, with its true counts.
    let removal: (title:String,notes:Int,pages:Int,remove:()->Void)?
    @State private var confirmingRemoval=false
    @State private var draft: BookCoverConfiguration
    @State private var revision: UUID?
    @State private var selection: PhotosPickerItem?
    @State private var imageTask: Task<Void,Never>?
    @State private var loading=false
    @State private var saving=false
    @State private var error: String?
    @State private var conflict=false
    /// The draft as it was taken from the store, to tell an edited draft from one nobody touched.
    @State private var untouched: BookCoverConfiguration
    @GestureState private var cropOrigin: CGPoint?
    @State private var window: CGSize = .zero
    @State private var insets: UIEdgeInsets = .zero
    @FocusState private var focusedLine: Int?
    /// The bar above the keyboard styles this line; a menu opened from the bar may take the focus away.
    @State private var styledLine=0
    init(store:BookCoverStore,fonts:[(name:String,label:String)]=[],removal:(title:String,notes:Int,pages:Int,remove:()->Void)?=nil) {
        self.store=store;self.fonts=fonts;self.removal=removal
        _draft=State(initialValue:store.snapshot.configuration)
        _untouched=State(initialValue:store.snapshot.configuration)
        _revision=State(initialValue:store.snapshot.revision)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                    captioned("Title background") {Slider(value:Binding(get:{draft.plate},set:{draft.plateOpacity=$0}),in:0...1) {Text("Title background")}.accessibilityIdentifier("cover.settings.plate")}
                    Picker("Cover color",selection:$draft.coverColor) {ForEach(BookCoverColor.allCases,id:\.self) {Text($0.name).tag($0)}}
                    Picker("Band color",selection:$draft.bandColor) {ForEach(BookCoverColor.allCases,id:\.self) {Text($0.name).tag($0)}}
                    PhotosPicker(selection:$selection,matching:.images) {Label {Text("Choose cover photo")} icon: {AppSymbol.importImage.image(in:personalSymbols)}}
                    if draft.imageData != nil {
                        Button("Remove cover photo",role:.destructive) {imageTask?.cancel();selection=nil;draft.imageData=nil;draft.cropX=0;draft.cropY=0}
                        cropControls
                    }
                    if loading {ProgressView("Preparing photo")}
                }.listRowBackground(paper.color)
                Section {
                    Text("This cover is saved on this device. It is not included in note exports or iCloud note transfer.").font(.caption)
                    if let loadError=store.loadError {
                        Text(loadError).foregroundStyle(.red)
                        Button("Retry loading cover") {Task {await store.load();if store.loadError == nil,store.snapshot.revision != revision {savedCoverChanged()}}}
                        Button("Reset cover",role:.destructive) {Task {do {try await store.reset()} catch {self.error=error.localizedDescription}}}
                    }
                    if let error {Text(error).foregroundStyle(.red).accessibilityIdentifier("cover.settings.error")}
                    if conflict {
                        Button("Keep my draft") {revision=store.snapshot.revision;conflict=false;error=nil}
                        Button("Load saved cover") {loadSaved()}
                    }
                }.listRowBackground(paper.color)
                if let removal {
                    Section {
                        Button("Remove book",role:.destructive) {confirmingRemoval=true}.accessibilityIdentifier("cover.settings.removeBook")
                            .confirmationDialog(Text("Remove “\(removal.title)”?"),isPresented:$confirmingRemoval,titleVisibility:.visible) {
                                Button("Remove book",role:.destructive) {imageTask?.cancel();dismiss();removal.remove()}
                            } message: {Text(String(localized:"\(removal.notes) notes · \(removal.pages) pages")+"\n"+String(localized:"The book and everything in it will be removed from this device."))}
                    }.listRowBackground(paper.color)
                }
            }.background {WindowSizeReader(size:$window,insets:$insets).frame(width:0,height:0)}
                .paperSurface().navigationTitle("Design cover").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement:.keyboard) {styleBar}
                    ToolbarItem(placement:.cancellationAction) {Button("Cancel") {imageTask?.cancel();dismiss()}.disabled(saving).accessibilityIdentifier("cover.settings.cancel")}
                    ToolbarItem(placement:.confirmationAction) {Button("Save") {save()}.disabled(loading || saving || conflict || store.loadError != nil).accessibilityIdentifier("cover.settings.save")}
                }
                .disabled(saving)
                .onChange(of:selection) {_,item in
                    imageTask?.cancel()
                    guard let item else {loading=false;return}
                    loading=true
                    imageTask=Task {
                        defer {if !Task.isCancelled {loading=false}}
                        do {
                            guard let data=try await item.loadTransferable(type:Data.self) else {throw BookCoverError.invalidImage}
                            let image=try await Task.detached(priority:.userInitiated) {try BookCoverStore.prepareImage(data)}.value
                            try Task.checkCancellation()
                            draft.imageData=image;draft.cropX=0;draft.cropY=0;error=nil
                        } catch is CancellationError {} catch {if !Task.isCancelled {self.error=error.localizedDescription}}
                    }
                }
                .onDisappear {imageTask?.cancel()}
                .onChange(of:focusedLine) {_,line in
                    if let line {styledLine=line}
                    // Lines left empty go once the title is left, not when a fold only hides the sheet, and not the line the bar's menu is styling.
                    else if !covered,let lines=draft.lines,CoverTitleLine.pruned(lines,keeping:styledLine) != lines {
                        setLines(CoverTitleLine.pruned(lines,keeping:styledLine));styledLine=lines.prefix(styledLine).filter {!$0.text.isEmpty}.count
                    }
                }
        }.interactiveDismissDisabled().presentationSizing(.page)
        // A cover that loads late or after a retry replaces the defaults this sheet opened with, as long as nothing was edited.
        .onChange(of:store.snapshot.revision) {if store.snapshot.revision != revision,draft == untouched {loadSaved()}}
    }
    /// The cover as it will look, with its title edited in place at the cover's layout, scaled to the preview.
    private var preview: some View {
        GeometryReader {geometry in
            let measured=window.width>0 && window.height>0,scale=measured ? geometry.size.width/window.width : 1
            let frame=CoverTitleLayout.frame(window:measured ? window : geometry.size,insets:measured ? insets : .zero,scale:scale)
            BookCoverArtwork(configuration:draft)
                .gesture(DragGesture().updating($cropOrigin) {_,origin,_ in
                    if origin == nil {origin=CGPoint(x:draft.cropX,y:draft.cropY)}
                }.onChanged {value in
                    guard let image=draft.image else {return}
                    let origin=cropOrigin ?? CGPoint(x:draft.cropX,y:draft.cropY)
                    let crop=CoverPhotoGeometry(image:image.size,viewport:geometry.size).crop(origin:origin,translation:value.translation)
                    draft.cropX=crop.x;draft.cropY=crop.y
                })
                .accessibilityElement(children:.ignore).accessibilityLabel("Cover preview").accessibilityIdentifier("cover.preview")
            titleEditor(scale:scale).frame(width:frame.width,alignment:.leading).offset(x:frame.minX,y:frame.minY)
        }.aspectRatio(aspect,contentMode:.fit)
            .frame(maxWidth:.infinity).frame(height:previewHeight).padding(.horizontal,25).padding(.vertical,12)
    }
    /// The title is typed on the preview, so the preview grows with the window: at a fixed 300 points an iPad showed a title line 12 points tall, too small to tap.
    /// The sheet takes the page size for it, or the taller preview would push the other controls out of a small sheet.
    private var previewHeight: CGFloat {window.height>0 ? min(560,max(300,window.height*0.44)) : 300}
    private func titleEditor(scale:CGFloat) -> some View {
        let lines=editedLines,blank=lines.allSatisfy {$0.text.isEmpty},fallback=BookCoverConfiguration().displayTitle
        return BookCoverTitle(lines:lines,plate:draft.plate,scale:scale) {index,font in
            // The hidden text sizes the field, so it wraps where the cover's text wraps and the plate is as wide as on the cover.
            Text(lines[index].text.isEmpty ? (blank && index==0 ? fallback : " ") : lines[index].text).font(font).hidden()
                .overlay(alignment:.topLeading) {
                    TextField("Cover title",text:lineText(index),prompt:blank && index==0 ? Text(fallback).foregroundStyle(.white.opacity(0.55)) : nil,axis:.vertical)
                        .font(font).tint(.white).focused($focusedLine,equals:index)
                        .accessibilityIdentifier(index==0 ? "cover.settings.title" : "cover.settings.title.\(index)")
                }
        }
    }
    @ViewBuilder private var styleBar: some View {
        let index=max(0,min(styledLine,editedLines.count-1)),line=editedLines[index]
        Menu {
            Picker("Font",selection:style(index,\.font)) {
                Text("Notebook font").tag(String?.none)
                ForEach(HandwritingFontCatalog.entries) {Text($0.name).tag(String?.some($0.postScriptName))}
                Text("System font").tag(String?.some(CoverTitleLine.systemFont))
                ForEach(fonts.indices,id:\.self) {Text(fonts[$0].label).tag(String?.some(fonts[$0].name))}
            }
        } label: {Label("Font",systemImage:"textformat")}.accessibilityIdentifier("cover.settings.font")
        Toggle(isOn:style(index,\.bold)) {Label("Bold",systemImage:"bold")}.toggleStyle(.button).accessibilityIdentifier("cover.settings.bold")
        Toggle(isOn:style(index,\.italic)) {Label("Italic",systemImage:"italic")}.toggleStyle(.button).accessibilityIdentifier("cover.settings.italic")
        Button {style(index,\.size).wrappedValue=max(CoverTitleLine.sizes.lowerBound,line.size-4)} label: {Label("Smaller",systemImage:"textformat.size.smaller")}
            .disabled(line.size<=CoverTitleLine.sizes.lowerBound).accessibilityIdentifier("cover.settings.size.smaller")
        Button {style(index,\.size).wrappedValue=min(CoverTitleLine.sizes.upperBound,line.size+4)} label: {Label("Larger",systemImage:"textformat.size.larger")}
            .disabled(line.size>=CoverTitleLine.sizes.upperBound).accessibilityIdentifier("cover.settings.size.larger")
    }
    /// A cover saved before Build 18 has only its plain title, edited as one line in the notebook's font.
    private var editedLines: [CoverTitleLine] {draft.lines ?? [CoverTitleLine(text:draft.title)]}
    private func setLines(_ lines:[CoverTitleLine]) {draft.lines=lines;draft.title=CoverTitleLine.title(lines)}
    private func lineText(_ index:Int) -> Binding<String> {
        Binding(get:{editedLines.indices.contains(index) ? editedLines[index].text : ""},set:{text in
            let edit=CoverTitleLine.edit(editedLines,line:index,text:text)
            // Lines stay unset until the title is really edited, so an untouched draft still takes a cover that loads late.
            guard edit.lines != editedLines else {return}
            setLines(edit.lines)
            if edit.focus != index {DispatchQueue.main.async {focusedLine=edit.focus}}
        })
    }
    private func style<Value>(_ index:Int,_ key:WritableKeyPath<CoverTitleLine,Value>) -> Binding<Value> {
        Binding(get:{(editedLines.indices.contains(index) ? editedLines[index] : CoverTitleLine())[keyPath:key]},set:{value in
            var lines=editedLines
            guard lines.indices.contains(index) else {return}
            lines[index][keyPath:key]=value;setLines(lines)
        })
    }
    @ViewBuilder private var cropControls: some View {
        let movable=draft.image.map{CoverPhotoGeometry(image:$0.size,viewport:aspect).movable} ?? (x:false,y:false)
        if movable.x || movable.y {Text("Drag the preview to position your photo.").font(.caption)}
        if movable.x {captioned("Horizontal photo position") {Slider(value:$draft.cropX,in:-1...1) {Text("Horizontal photo position")}.accessibilityIdentifier("cover.settings.cropX")}}
        if movable.y {captioned("Vertical photo position") {Slider(value:$draft.cropY,in:-1...1) {Text("Vertical photo position")}.accessibilityIdentifier("cover.settings.cropY")}}
    }
    private var aspect: CGSize {window.width>0 && window.height>0 ? window : CGSize(width:3,height:4)}
    /// A Form does not draw a slider's label, so it stands above the slider; VoiceOver reads the slider's own.
    private func captioned(_ caption:LocalizedStringKey,@ViewBuilder slider:()->some View) -> some View {
        VStack(alignment:.leading,spacing:4) {Text(caption).font(.caption).accessibilityHidden(true);slider()}
    }
    private func loadSaved() {draft=store.snapshot.configuration;untouched=draft;revision=store.snapshot.revision;conflict=false;error=nil}
    /// Only an edited draft is a conflict. Offered as one, untouched defaults could be saved over the user's own cover.
    private func savedCoverChanged() {
        if draft == untouched {loadSaved()} else {conflict=true;error=BookCoverError.conflict.localizedDescription}
    }
    private func save() {
        saving=true
        Task {
            defer {saving=false}
            if let lines=draft.lines,CoverTitleLine.pruned(lines) != lines {setLines(CoverTitleLine.pruned(lines))}
            do {try await store.save(draft,expectedRevision:revision);dismiss()}
            catch BookCoverError.conflict {savedCoverChanged()}
            catch {self.error=error.localizedDescription}
        }
    }
}

/// The real cover fills the window, not this sheet, so the preview takes the window's aspect ratio.
private struct WindowSizeReader: UIViewRepresentable {
    @Binding var size: CGSize
    /// The cover sets its title inside the safe area, so the preview needs it too.
    @Binding var insets: UIEdgeInsets
    final class Probe: UIView {
        var report: (CGSize,UIEdgeInsets)->Void={_,_ in}
        private var observation: NSKeyValueObservation?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A form sheet keeps its size when the window rotates, so follow the scene instead of this view's layout.
            observation=window?.windowScene?.observe(\.effectiveGeometry,options:.initial) {[weak self] _,_ in DispatchQueue.main.async {[weak self] in self?.measure()}}
        }
        override func layoutSubviews() {super.layoutSubviews();DispatchQueue.main.async {[weak self] in self?.measure()}}
        private func measure() {if let window,window.bounds.width>0,window.bounds.height>0 {report(window.bounds.size,window.safeAreaInsets)}}
    }
    func makeUIView(context:Context) -> Probe {let view=Probe();view.isUserInteractionEnabled=false;return view}
    func updateUIView(_ view:Probe,context:Context) {view.report={if size != $0 {size=$0};if insets != $1 {insets=$1}}}
}
