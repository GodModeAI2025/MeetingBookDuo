import SwiftUI
import CoreHaptics

struct CoverBandGeometry {
    let anchorX: CGFloat
    let contactX: CGFloat
    let contactY: CGFloat
    let pull: CGFloat
    let bandWidth: CGFloat
    let opens: Bool
    private let height: CGFloat
    /// Taut rubber: straight from each end of the cover to the finger, bent only around the finger.
    var path: Path {
        var path=Path()
        let bottom=CGPoint(x:anchorX,y:height+12)
        path.move(to:CGPoint(x:anchorX,y:-12))
        path.addArc(tangent1End:CGPoint(x:contactX,y:contactY),tangent2End:bottom,radius:min(16,abs(pull)))
        path.addLine(to:bottom)
        return path
    }
    /// `trailingInset` is the part of the width the system keeps for itself, as the side column on iPhone Duo. The band and the edge it is pulled to stay left of it, where a finger can reach them.
    init(size:CGSize,translation:CGFloat,contact:CGPoint,trailingInset:CGFloat=0) {
        let inset=trailingInset.isFinite ? max(0,trailingInset) : 0
        let width=size.width.isFinite ? min(2000,max(0,size.width-inset)) : 0
        let height=size.height.isFinite ? min(4000,max(0,size.height)) : 0
        anchorX=width*0.86
        let raw=translation.isFinite ? translation : 0
        // The band lies under the finger: it goes as far as the finger does, within the cover.
        pull=min(width-anchorX,max(-anchorX,raw))
        contactX=anchorX+pull
        self.height=height
        self.contactY=contact.y.isFinite ? min(height*0.85,max(height*0.15,contact.y)) : height/2
        bandWidth=max(9,18-abs(pull)/max(1,width)*20)
        // The band comes off over the fore edge only, as on a real book; pulled the other way it stretches and swings back.
        // Release follows the finger, not the resisted band, at an edge reachable on a full-screen cover.
        opens=width>44 && size.width<=2000 && size.height>44 && size.height<=4000
            && translation.isFinite && contact.x.isFinite && contact.y.isFinite
            && raw>min(24,width*0.06) && contact.x>=width-min(24,width*0.04)
    }
}

/// How a let-go band swings out. The picture and the taps of the Taptic Engine both follow these two numbers, so they stay in step.
enum BandSwing {
    /// Seconds for one swing there and back without damping.
    static let response=0.16
    /// Small, so the band crosses its place some eight times before it rests.
    static let damping=0.1
    /// Seconds from one turning point to the next.
    static var halfPeriod: Double { response/(2*(1-damping*damping).squareRoot()) }
    /// How much of its reach the band keeps from one turning point to the next.
    static var decay: Double { exp(-Double.pi*damping/(1-damping*damping).squareRoot()) }
    /// The reach of the band at each turning point for a band let go at `strength` (0 to 1), until it is too small to feel.
    static func taps(strength: Double) -> [Double] {
        (0..<12).map {strength*pow(decay,Double($0))}.filter {$0 >= 0.08}
    }
    /// What the Taptic Engine plays for a band let go at `strength`: a sharp snap, then one vibration over the whole swing whose strength follows the turning points down.
    static func pattern(strength: Double) throws -> CHHapticPattern? {
        let reach=taps(strength:strength)
        guard let first=reach.first else {return nil}
        let length=Double(reach.count)*halfPeriod
        let snap=CHHapticEvent(eventType:.hapticTransient,parameters:[.init(parameterID:.hapticIntensity,value:Float(first)),.init(parameterID:.hapticSharpness,value:0.8)],relativeTime:0)
        let hum=CHHapticEvent(eventType:.hapticContinuous,parameters:[.init(parameterID:.hapticIntensity,value:Float(first)),.init(parameterID:.hapticSharpness,value:0.35)],relativeTime:0,duration:length)
        let fade=CHHapticParameterCurve(parameterID:.hapticIntensityControl,controlPoints:reach.enumerated().map {.init(relativeTime:Double($0)*halfPeriod,value:Float($1/first))}+[.init(relativeTime:length,value:0)],relativeTime:0)
        return try CHHapticPattern(events:[snap,hum],parameterCurves:[fade])
    }
    @MainActor private static var engine: CHHapticEngine?
    @MainActor static func vibrate(strength: Double) {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else {return}
        do {
            guard let pattern=try pattern(strength:strength) else {return}
            if engine == nil {
                let made=try CHHapticEngine()
                // The system stops an idle engine and may reset it; it is started again before every swing.
                made.isAutoShutdownEnabled=true
                engine=made
            }
            try engine?.start()
            try engine?.makePlayer(with:pattern).start(atTime:CHHapticTimeImmediate)
        } catch {engine=nil}
    }
}

/// The band felt as it is pulled tight: a light tick once it stretches, a firmer one where letting go opens the book. Each comes once in a pull, so a finger resting on a threshold does not buzz.
struct BandTension {
    private(set) var felt=0
    /// 0 at rest, 1 stretched past the 10 points that tell a pull from a move along the shelf, 2 where letting go opens the book.
    static func stage(_ band: CoverBandGeometry) -> Int {band.opens ? 2 : abs(band.pull)>=10 ? 1 : 0}
    /// The stage to tick for, or nil where the pull has felt it already or eases back.
    mutating func tick(_ stage: Int) -> Int? {
        guard stage>felt else {return nil}
        felt=stage;return stage
    }
    @MainActor private static let generator=UIImpactFeedbackGenerator(style:.soft)
    @MainActor static func prepare() {generator.prepare()}
    @MainActor static func feel(_ stage: Int) {generator.impactOccurred(intensity:stage == 2 ? 0.55 : 0.3);generator.prepare()}
}

struct CoverPhotoGeometry {
    let renderedSize: CGSize
    let overflow: CGSize
    init(image:CGSize,viewport:CGSize) {
        guard image.width>0,image.height>0,viewport.width>0,viewport.height>0,
              [image.width,image.height,viewport.width,viewport.height].allSatisfy({$0.isFinite}) else {
            renderedSize = .zero;overflow = .zero;return
        }
        let scale=max(viewport.width/image.width,viewport.height/image.height)
        renderedSize=CGSize(width:image.width*scale,height:image.height*scale)
        overflow=CGSize(width:max(0,renderedSize.width-viewport.width),height:max(0,renderedSize.height-viewport.height))
    }
    /// The axes along which the photo has room to move; a crop slider for any other axis would move nothing.
    var movable: (x:Bool,y:Bool) {(overflow.width>renderedSize.width*0.01,overflow.height>renderedSize.height*0.01)}
    func crop(origin:CGPoint,translation:CGSize) -> CGPoint {
        func value(_ origin:CGFloat,_ movement:CGFloat,_ overflow:CGFloat) -> CGFloat {
            guard movement.isFinite,origin.isFinite else {return 0}
            // An axis without overflow here can overflow in the other orientation, so a drag keeps its value.
            return min(1,max(-1,overflow>0 ? origin+2*movement/overflow : origin))
        }
        return CGPoint(x:value(origin.x,translation.width,overflow.width),y:value(origin.y,translation.height,overflow.height))
    }
}

@Animatable private struct ElasticBand: Shape {
    var translation: CGFloat
    var contactY: CGFloat
    var trailingInset: CGFloat=0
    func path(in rect:CGRect) -> Path {
        CoverBandGeometry(size:rect.size,translation:translation,contact:CGPoint(x:0,y:contactY),trailingInset:trailingInset).path
    }
}

@MainActor private var coverImageCache: (data:Data,image:UIImage?)?
extension BookCoverConfiguration {
    /// One decoded image per photo, so a crop drag does not decode the JPEG on every frame.
    @MainActor var image: UIImage? {
        guard let imageData else {return nil}
        if coverImageCache?.data != imageData {coverImageCache=(imageData,UIImage(data:imageData))}
        return coverImageCache?.image
    }
}

extension BookCoverColor {
    var materialColor: Color {
        switch self {
        case .graphite:Color(red:0.16,green:0.18,blue:0.19)
        case .forest:Color(red:0.16,green:0.29,blue:0.24)
        case .bordeaux:Color(red:0.37,green:0.16,blue:0.21)
        case .linen:Color(red:0.75,green:0.69,blue:0.56)
        }
    }
}

struct BookCoverArtwork: View {
    let configuration: BookCoverConfiguration
    var showsBand=true
    var fillsViewport=false
    /// The part of the width the system keeps for itself; the band of the closed cover stands left of it, and a picture of that cover has to show it in the same place.
    var bandInset: CGFloat=0
    @Environment(\.paperAppearance) private var paper
    var body: some View {
        GeometryReader { geometry in
            let size=geometry.size
            ZStack(alignment:.leading) {
                if !fillsViewport {
                    RoundedRectangle(cornerRadius:16).fill(paper.color).padding(.leading,9).offset(x:7,y:4)
                    ForEach(0..<3) {i in RoundedRectangle(cornerRadius:14).stroke((paper.dark ? Color.white : .black).opacity(0.09),lineWidth:0.5).padding(.leading,12).offset(x:CGFloat(i+3),y:CGFloat(i+2))}
                }
                RoundedRectangle(cornerRadius:fillsViewport ? 0 : 16).fill(configuration.coverColor.materialColor)
                if let image=configuration.image {
                    let photo=CoverPhotoGeometry(image:image.size,viewport:size)
                    Image(uiImage:image).resizable().frame(width:photo.renderedSize.width,height:photo.renderedSize.height)
                        .offset(x:CGFloat(configuration.cropX)*photo.overflow.width/2,y:CGFloat(configuration.cropY)*photo.overflow.height/2)
                        .frame(width:size.width,height:size.height).clipped().clipShape(RoundedRectangle(cornerRadius:fillsViewport ? 0 : 16))
                }
                RoundedRectangle(cornerRadius:fillsViewport ? 0 : 16).fill(LinearGradient(colors:[.white.opacity(0.1),.clear,.black.opacity(0.18)],startPoint:.topLeading,endPoint:.bottomTrailing))
                Rectangle().fill(LinearGradient(colors:[.black.opacity(0.35),.white.opacity(0.08),.clear],startPoint:.leading,endPoint:.trailing)).frame(width:24).padding(.leading,10)
                if !fillsViewport {RoundedRectangle(cornerRadius:16).stroke(.white.opacity(0.15),lineWidth:1)}
                if showsBand {ElasticBand(translation:0,contactY:size.height/2,trailingInset:bandInset).stroke(configuration.bandColor.materialColor,lineWidth:18).shadow(color:.black.opacity(0.4),radius:2,x:3,y:2)}
            }.shadow(color:.black.opacity(fillsViewport ? 0 : 0.2),radius:14,x:3,y:8)
        }
    }
}

/// Where the cover sets its title. The preview in the cover settings draws the title at the same place, scaled down, so what is edited there is what the cover shows.
enum CoverTitleLayout {
    static let margin: CGFloat=24
    static func top(safeArea:CGSize) -> CGFloat {safeArea.height*0.12}
    /// The title keeps clear of the band.
    static func width(safeArea:CGSize) -> CGFloat {max(0,safeArea.width-2*margin-safeArea.width*0.18)}
    /// The title's frame in a window of `window` points, drawn at `scale`.
    static func frame(window:CGSize,insets:UIEdgeInsets,scale:CGFloat) -> CGRect {
        let safe=CGSize(width:max(0,window.width-insets.left-insets.right),height:max(0,window.height-insets.top-insets.bottom))
        return CGRect(x:(insets.left+margin)*scale,y:(insets.top+margin+top(safeArea:safe))*scale,width:width(safeArea:safe)*scale,height:max(0,safe.height-2*margin-top(safeArea:safe))*scale)
    }
}

struct BookCoverTitle<Line: View>: View {
    let lines: [CoverTitleLine]
    let plate: Double
    var scale: CGFloat=1
    /// Set on the cover: several lines are read as the one plain title.
    var accessibilityTitle: String?
    @ViewBuilder let line: (Int,Font) -> Line
    @Environment(\.coverTitleFont) private var defaultFont
    @ScaledMetric(relativeTo:.largeTitle) private var typeScale: CGFloat=1
    var body: some View {
        VStack(alignment:.leading,spacing:10*scale) {
            let stack=VStack(alignment:.leading,spacing:0) {ForEach(lines.indices,id:\.self) {index in
                // Handwriting and personal faces have one style only, so bold is a second print a hair to the side; the placeholder of an empty title gets it in its own grey.
                let style=lines[index],drawn=(style.font ?? defaultFont) != CoverTitleLine.systemFont
                line(index,font(style)).shadow(color:drawn && style.bold ? .white.opacity(style.text.isEmpty ? 0.55 : 1) : .clear,radius:0,x:size(style)*0.035,y:0)
            }}
            if let accessibilityTitle,lines.count>1 {
                stack.accessibilityElement(children:.ignore).accessibilityLabel(Text(accessibilityTitle)).accessibilityAddTraits(.isStaticText).accessibilityIdentifier("cover.title")
            } else {stack}
            Rectangle().fill(.white.opacity(0.5)).frame(width:36*scale,height:1)
        }.foregroundStyle(.white).padding(20*scale)
            .background(.black.opacity(plate),in:RoundedRectangle(cornerRadius:6*scale))
    }
    private func size(_ line:CoverTitleLine) -> CGFloat {CGFloat(line.size)*scale*typeScale}
    /// Only the system font has a real bold and italic. The other faces get their bold where the line is drawn and their italic here.
    private func font(_ line:CoverTitleLine) -> Font {
        let size=size(line),name=line.font ?? defaultFont
        // The bundled faces register on first use, and text drawn before that stays in the system font.
        if let entry=HandwritingFontCatalog.entries.first(where:{$0.postScriptName==name}) {_=HandwritingFontCatalog.font(catalogID:entry.id,size:size)}
        guard name==CoverTitleLine.systemFont else {
            // The slant sits in the font itself, so every row of a wrapped line leans about its own baseline and the caret follows the text.
            guard line.italic,let face=UIFont(name:name,size:size) else {return .custom(name,fixedSize:size)}
            return Font(UIFont(descriptor:face.fontDescriptor.withMatrix(CGAffineTransform(a:1,b:0,c:0.2,d:1,tx:0,ty:0)),size:size) as CTFont)
        }
        var font:Font = .system(size:size)
        if line.bold {font=font.bold()}
        if line.italic {font=font.italic()}
        return font
    }
}

/// Where the cover's title scrolls, in global coordinates, while it is too long for its place. A drag there reads the title and leaves the shelf alone.
struct ScrollingCoverTitle: PreferenceKey {
    static var defaultValue: CGRect? { nil }
    static func reduce(value: inout CGRect?,nextValue: () -> CGRect?) {value=value ?? nextValue()}
}

struct BookCoverView: View {
    let configuration: BookCoverConfiguration
    let open: ()->Void
    /// Nil where the cover lies over the sheet that designs it; a second sheet there would hold a second draft.
    let customize: (()->Void)?
    /// Set on the root cover only, where the shelf is.
    var nextBook: (()->Void)? = nil
    var previousBook: (()->Void)? = nil
    /// A sentence about the shelf, shown above the commands so it never lies over them.
    var notice: String? = nil
    /// The one rule for a drag on the closed cover, decided at its start: steeply up or down moves along the shelf, anything else pulls the band.
    static func vertical(_ translation:CGSize) -> Bool {abs(translation.height)>2*abs(translation.width)}
    @State private var bandVertical: Bool?
    @State private var tension=BandTension()
    @State private var titleOverflows=false
    @Environment(\.personalSymbols) private var symbols
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("haptics") private var haptics=true
    @GestureState private var drag: CGSize = .zero
    @GestureState private var contact: CGPoint? = nil
    @State private var opened=false
    @State private var releasing=false
    @State private var releaseTask: Task<Void,Never>?
    @Environment(\.coverPresentation) private var presentation
    /// A personal face registers after the cover is first drawn; the title is drawn again once the list arrives.
    @Environment(\.coverFonts) private var fonts
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        GeometryReader { safeArea in
            ZStack {
                GeometryReader { geometry in
                    let size=geometry.size
                    let column=safeArea.safeAreaInsets.trailing
                    let point=contact ?? CGPoint(x:(size.width-column)*0.86,y:size.height/2)
                    let g=CoverBandGeometry(size:size,translation:drag.width,contact:point,trailingInset:column)
                    ZStack {
                        BookCoverArtwork(configuration:configuration,showsBand:false,fillsViewport:true)
                            .overlay(alignment:.top) {
                                // The shade keeps a status bar at the top readable. Where the status stands in a side column there is nothing to shade.
                                if column<BookPresentation.commandMargin {
                                    LinearGradient(stops:[.init(color:.black.opacity(0.68),location:0),.init(color:.black.opacity(0.68),location:0.7),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom)
                                        .frame(height:100).allowsHitTesting(false)
                                }
                            }
                        ElasticBand(translation:releasing ? size.width*0.7 : drag.width,contactY:point.y,trailingInset:column)
                            .stroke(configuration.bandColor.materialColor,style:StrokeStyle(lineWidth:g.bandWidth,lineCap:.round))
                            .shadow(color:.black.opacity(0.45),radius:2+abs(g.pull)/20,x:3+abs(g.pull)/15,y:3)
                            .overlay {ElasticBand(translation:releasing ? size.width*0.7 : drag.width,contactY:point.y,trailingInset:column).stroke(.white.opacity(0.16),lineWidth:1).offset(x:-5)}
                            .offset(x:releasing ? size.width*0.16 : 0).opacity(releasing ? 0 : 1)
                            .animation(reduceMotion ? nil : .easeOut(duration:0.16),value:releasing)
                            .allowsHitTesting(false)
                        Color.clear.frame(width:64,height:size.height).contentShape(Rectangle()).position(x:g.anchorX,y:size.height/2)
                            .gesture(DragGesture(minimumDistance:3,coordinateSpace:.named("cover"))
                                // Before the direction is decided a steep start leaves the band alone; following it would stretch the band and swing it back.
                                .updating($drag) {value,state,_ in state=(bandVertical ?? Self.vertical(value.translation)) ? .zero : value.translation}
                                .updating($contact) {value,state,_ in state=value.location}
                                .onChanged {value in
                                    if bandVertical == nil,hypot(value.translation.width,value.translation.height)>=10 {bandVertical=Self.vertical(value.translation)}
                                    if bandVertical == false {feelTension(CoverBandGeometry(size:size,translation:value.translation.width,contact:value.location,trailingInset:column))}
                                }
                                .onEnded {value in
                                    let vertical=bandVertical == true;bandVertical=nil
                                    if vertical {return}
                                    let released=CoverBandGeometry(size:size,translation:value.translation.width,contact:value.location,trailingInset:column)
                                    if released.opens {performOpen()}
                                    else {feelSwing(strength:min(1,abs(released.pull)/max(1,(size.width-column)*0.14)))}
                                })
                            .accessibilityLabel("Elastic band")
                            .accessibilityHint("Pull the band to the right edge to open the book.")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction {performOpen()}
                            .accessibilityAction(named:Text("Open book"),performOpen)
                            .accessibilityActions {shelfActions}
                            .accessibilityIdentifier("cover.band")
                    }.frame(width:size.width,height:size.height).clipped().coordinateSpace(name:"cover")
                        // Let go, the band snaps back and swings out past its place a few times, as stretched rubber does.
                        .animation(drag == .zero ? (reduceMotion ? nil : .spring(response:BandSwing.response,dampingFraction:BandSwing.damping)) : nil,value:drag)
                        .onChange(of:size) {_,_ in cancelRelease()}
                }.ignoresSafeArea(.container)
                VStack(alignment:.leading,spacing:16) {
                    ScrollView {
                        BookCoverTitle(lines:configuration.titleLines,plate:configuration.plate,accessibilityTitle:configuration.displayTitle) {index,font in
                            Text(configuration.titleLines[index].text).font(font).accessibilityIdentifier("cover.title")
                        }.id(fonts.count)
                            .frame(maxWidth:.infinity,alignment:.leading)
                            .padding(.top,CoverTitleLayout.top(safeArea:safeArea.size))
                    }.frame(width:CoverTitleLayout.width(safeArea:safeArea.size),alignment:.leading)
                        .scrollBounceBehavior(.basedOnSize)
                        .onScrollGeometryChange(for:Bool.self) {$0.contentSize.height>$0.containerSize.height+1} action: {_,overflows in titleOverflows=overflows}
                        .background {GeometryReader {title in Color.clear.preference(key:ScrollingCoverTitle.self,value:titleOverflows ? title.frame(in:.global) : nil)}}
                    if let notice {
                        Text(notice).font(.callout).foregroundStyle(.white).padding(12).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:10))
                            .frame(width:CoverTitleLayout.width(safeArea:safeArea.size),alignment:.leading)
                    }
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:12) {commands}.fixedSize(horizontal:true,vertical:false)
                        VStack(alignment:.leading,spacing:8) {commands}
                    }.fixedSize(horizontal:false,vertical:true)
                        // Like the title, the buttons keep clear of the band.
                        .frame(width:CoverTitleLayout.width(safeArea:safeArea.size),alignment:.leading)
                }.padding(CoverTitleLayout.margin).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }
        .onChange(of:scenePhase) {_,phase in if phase != .active {cancelRelease()}}
        .onChange(of:presentation?.lastHinge) {_,hinge in if hinge == .closed {cancelRelease()}}
        .onDisappear {cancelRelease()}
        // contact resets on a cancelled pull too, where onEnded never runs; a direction left over would deaden the next pull.
        .onChange(of:contact == nil) {_,ended in if ended {bandVertical=nil;tension=BandTension()}}
        .background {shelfActions.opacity(0).allowsHitTesting(false).accessibilityHidden(true)}
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection,trigger:opened) {_,_ in haptics}
    }
    @ViewBuilder private var commands: some View {
        Button(action:performOpen) {Label {Text("Open book")} icon: {AppSymbol.openBook.image(in:symbols)}.padding(.horizontal,12).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
            .buttonStyle(.plain).foregroundStyle(.white).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:10))
            .keyboardShortcut(.return,modifiers:[]).accessibilityActions {shelfActions}.accessibilityIdentifier("cover.open")
        if let customize {
            Button(action:customize) {Label {Text("Design cover")} icon: {AppSymbol.designCover.image(in:symbols)}.padding(.horizontal,12).frame(minWidth:44,minHeight:44).contentShape(Rectangle())}
                .buttonStyle(.plain).foregroundStyle(.white).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:10))
                .accessibilityIdentifier("cover.customize")
        }
    }
    /// VoiceOver actions on the band and Open book, and arrow keys on the hidden copies.
    @ViewBuilder private var shelfActions: some View {
        if let nextBook {Button("Next book",action:nextBook).keyboardShortcut(.downArrow,modifiers:[])}
        if let previousBook {Button("Previous book",action:previousBook).keyboardShortcut(.upArrow,modifiers:[])}
    }
    private func performOpen() {
        guard !releasing else {return}
        if reduceMotion {opened=true;open();return}
        releasing=true
        releaseTask=Task { @MainActor in
            do {try await Task.sleep(for:.milliseconds(160))} catch {return}
            guard !Task.isCancelled else {return}
            opened=true;open()
        }
    }
    /// The band is felt as it swings out: a snap when it is let go, then a vibration that dies away with the swing.
    private func feelSwing(strength: Double) {
        guard haptics else {return}
        BandSwing.vibrate(strength:strength)
    }
    private func feelTension(_ band: CoverBandGeometry) {
        guard haptics else {return}
        BandTension.prepare()
        if let stage=tension.tick(BandTension.stage(band)) {BandTension.feel(stage)}
    }
    private func cancelRelease() {releaseTask?.cancel();releaseTask=nil;releasing=false}
}
