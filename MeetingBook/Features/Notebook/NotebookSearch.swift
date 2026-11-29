import Foundation
import SwiftUI
import MeetingBookCore

enum NotebookSearch {
    static func usesSpread(width: Double,height: Double,accessibility: Bool) -> Bool { BookPresentation(size:CGSize(width:width,height:height),regular:true,accessibility:accessibility).spread }
    static func snippet(title: String,body: String,query: String) -> String? {
        guard !query.isEmpty else { return String(body.prefix(180)) }
        if let match=body.range(of:query,options:[.caseInsensitive,.diacriticInsensitive]) {
            let start=body.index(match.lowerBound,offsetBy:-50,limitedBy:body.startIndex) ?? body.startIndex
            return (start == body.startIndex ? "" : "…")+String(body[start...].prefix(180))
        }
        return title.range(of:query,options:[.caseInsensitive,.diacriticInsensitive]) == nil ? nil : String(body.prefix(180))
    }
    static func spreadIDs(active: UUID,notes: [Note]) -> (left: UUID?,right: UUID?) {
        let ids=LibraryRules.orderedNotes(notes).flatMap(\.pageIDs)
        guard let index=ids.firstIndex(of:active) else { return (nil,nil) }
        let pair=LibraryRules.spread(containing:index+1)
        return (pair.left.flatMap { ids.indices.contains($0-1) ? ids[$0-1] : nil },ids.indices.contains(pair.right-1) ? ids[pair.right-1] : nil)
    }
}

// Frames describe viewports, never persisted paper or text coordinates.
struct BookPresentation: Equatable {
    struct Exclusion: Equatable {
        var frame: CGRect
        var division: Bool
        var active: Bool = true
    }
    var size: CGSize
    var regular: Bool
    var accessibility: Bool
    var regions: [Exclusion]
    var indexPresented: Bool
    var footerHeight: CGFloat
    static let commandMargin: CGFloat = 52
    /// Width each leaf gives to the tool rail on its outer edge. Zero where the rail stands in the system's side column, as on iPhone Duo; then the whole leaf belongs to the page.
    var rail: CGFloat = BookPresentation.commandMargin
    /// Width of the system's side column at the right edge of `size`, where the tool rail stands in it, and height of the strip the system keeps at the lower edge.
    /// There the book fills the display: the leaves run on under the column, as far on the other side, and down to the edge. What is written keeps its place.
    var column: CGFloat = 0
    var bottom: CGFloat = 0
    /// The leaves without that reach: the part of each that is written on and carries its foot.
    var written: [CGRect]
    var contentFrames: [CGRect] {
        written.enumerated().map { index,frame in
            CGRect(x:frame.minX+(spread && index == 0 ? rail : 0),y:frame.minY,width:max(0,frame.width-rail),height:max(0,frame.height-footerHeight))
        }
    }
    var pages: [CGRect]
    var spread: Bool { pages.count == 2 }
    var gutter: CGRect {
        guard spread else { return .zero }
        let a=pages[0],b=pages[1]
        if b.minX >= a.maxX { return CGRect(x:a.maxX,y:max(a.minY,b.minY),width:max(1,b.minX-a.maxX),height:min(a.height,b.height)) }
        return CGRect(x:max(a.minX,b.minX),y:a.maxY,width:min(a.width,b.width),height:max(0,b.minY-a.maxY))
    }
    func binding(offset: CGPoint,enlarged: Bool) -> CGRect {
        gutter
    }
    init(size: CGSize,regular: Bool,accessibility: Bool,regions: [Exclusion] = [],indexPresented: Bool = false,footerHeight: CGFloat = 34,rail: CGFloat = BookPresentation.commandMargin,column: CGFloat = 0,bottom: CGFloat = 0) {
        self.size=size;self.regular=regular;self.accessibility=accessibility;self.regions=regions;self.indexPresented=indexPresented;self.footerHeight=footerHeight;self.rail=rail;self.column=column;self.bottom=bottom
        let bounds=CGRect(x:0,y:0,width:size.width-column,height:size.height-bottom)
        written=Self.leaves(in:bounds,regular:regular,accessibility:accessibility,regions:regions,indexPresented:indexPresented,rail:rail)
        var leaves=written
        let paired=leaves.count == 2 && leaves[1].minX>=leaves[0].maxX
        // Both leaves of an open book grow by one width, so the binding stays where it is.
        let reach=paired && column>0 ? min(leaves[0].minX,size.width-leaves[1].maxX) : column
        for index in leaves.indices {
            if paired {
                if index == 0 {leaves[index].origin.x -= reach}
                leaves[index].size.width += reach
            } else if leaves[index].maxX >= bounds.maxX-0.5 {leaves[index].size.width += reach}
            if leaves[index].maxY >= bounds.maxY-0.5 {leaves[index].size.height += bottom}
        }
        pages=leaves
    }
    private static func leaves(in bounds: CGRect,regular: Bool,accessibility: Bool,regions: [Exclusion],indexPresented: Bool,rail: CGFloat) -> [CGRect] {
        var panes=[bounds]
        // Where two pages are shown, a fold that runs down the display does not cut the paper in two: the book lies across it, flat or bent, and its binding goes on the fold below.
        for region in regions where region.active && !(regular && !accessibility && region.division && region.frame.height>=region.frame.width) {
            panes=panes.flatMap { pane -> [CGRect] in
                let cut=pane.intersection(region.frame)
                guard !cut.isNull else {return [pane]}
                let horizontal=[CGRect(x:pane.minX,y:pane.minY,width:max(0,cut.minX-pane.minX),height:pane.height),CGRect(x:cut.maxX,y:pane.minY,width:max(0,pane.maxX-cut.maxX),height:pane.height)]
                let vertical=[CGRect(x:pane.minX,y:pane.minY,width:pane.width,height:max(0,cut.minY-pane.minY)),CGRect(x:pane.minX,y:cut.maxY,width:pane.width,height:max(0,pane.maxY-cut.maxY))]
                if region.division {return cut.height>=cut.width ? horizontal : vertical}
                return [((horizontal+vertical).max { $0.width*$0.height < $1.width*$1.height })!]
            }.filter { $0.width>0 && $0.height>0 }
        }
        // Half canonical width keeps a 24-unit document font at a readable 12-point minimum.
        func usable(_ rect: CGRect) -> Bool {rect.width-rail>=360 && rect.height>=360}
        if regular && !accessibility {
            if panes.count==1,let pane=panes.first {
                let inset=pane,gap:CGFloat=0
                // Whole-point leaves put the live pages and their turn snapshot on the same pixels at one shared scale; an odd pane keeps a point of bare paper at the outer edge.
                // On a device that folds, the binding belongs on the fold, whether it lies flat or is bent: two leaves of one width meet there,
                // and the wider side keeps a bare strip at its outer edge, as wide as what the system holds on the other side. Bending the device moves nothing.
                let fold=regions.first { $0.division && $0.frame.height>=$0.frame.width && $0.frame.midX>=inset.minX+360 && $0.frame.midX<=inset.maxX-360 }?.frame.midX.rounded()
                let width=fold.map { min($0-inset.minX,inset.maxX-$0) } ?? ((inset.width-gap)/2).rounded(.down)
                let start=fold.map { $0-width } ?? inset.minX
                let pair=[CGRect(x:start,y:inset.minY,width:width,height:inset.height),CGRect(x:start+width+gap,y:inset.minY,width:width,height:inset.height)]
                let singleFit=min(inset.width/720,inset.height/1000)
                // Keep paired handwriting near the single-page fit size; tall windows favor one readable page.
                // A fold decides for two pages by itself, as long as both stay readable.
                if pair.allSatisfy(usable),(fold != nil || indexPresented || width/720 >= singleFit*0.8) {return pair}
            } else if panes.count==2,panes.allSatisfy(usable) {
                return panes
            }
        }
        return [panes.max { $0.width*$0.height < $1.width*$1.height } ?? .zero]
    }
    static func resolve(_ geometry: GeometryProxy,size: CGSize? = nil,regular: Bool,accessibility: Bool,layoutDirection: LayoutDirection,indexPresented: Bool = false,footerHeight: CGFloat = 34,rail: CGFloat = BookPresentation.commandMargin,column: CGFloat = 0,bottom: CGFloat = 0,regions extra: [Exclusion] = []) -> Self {
        var regions=extra
        if #available(iOS 27.1, *) {
            for division in [true,false] {
                regions += geometry.reservedRegions(kind:division ? .division : .occlusion,options:.includeInactive,layoutDirectionBehavior:.fixed).map { region in
                    let margin=region.margins,frame=region.frame
                    let left=layoutDirection == .leftToRight ? margin.leading : margin.trailing
                    return Exclusion(frame:CGRect(x:frame.minX-left,y:frame.minY-margin.top,width:frame.width+margin.leading+margin.trailing,height:frame.height+margin.top+margin.bottom),division:division,active:region.isActive)
                }
            }
        }
        return Self(size:size ?? geometry.size,regular:regular,accessibility:accessibility,regions:regions,indexPresented:indexPresented,footerHeight:footerHeight,rail:rail,column:column,bottom:bottom)
    }
    func leafPageNumbers(active: Int,leading: Int?,trailing: Int?,activeOnRight: Bool = false) -> [Int?] {
        if indexPresented {return spread ? [nil,active] : [nil]}
        if !spread {return [active]}
        return activeOnRight ? [leading,active] : [active,trailing]
    }
    /// Points per page unit. A page is as wide as its leaf, or as tall where the leaf is taller than the page. The 56-unit side margins of every page are empty, so up to 48 units of each may fall outside the leaf; nothing written is ever cut. An enlarged reading page is twice that size.
    static func pageScale(_ leaf: CGSize,enlarged: Bool = false) -> CGFloat {
        max(leaf.width/720,min(leaf.height/1000,leaf.width/624))*(enlarged ? 2 : 1)
    }
    /// The part of the empty side margin of a page that its leaf shows, at most a finger wide.
    static func visibleMargin(_ leaf: CGSize) -> CGFloat { let scale=pageScale(leaf);return max(0,min(44,56*scale-max(0,720*scale-leaf.width)/2)) }
    /// A page fitted to the height of its leaf overhangs by part of its empty margins and rests centred. Only an enlarged page pans sideways.
    static func restsCentred(scale: CGFloat,viewport: CGSize) -> Bool { 720*scale-viewport.width<=96*scale+0.5 }
    static func viewportOffset(_ canonical: CGPoint,scale: CGFloat,viewport: CGSize) -> CGPoint {
        let overhang=max(0,720*scale-viewport.width)
        return CGPoint(x:restsCentred(scale:scale,viewport:viewport) ? overhang/2 : min(max(0,canonical.x*scale),overhang),y:min(max(0,canonical.y*scale),max(0,1000*scale-viewport.height)))
    }
}

/// Pages whose passive leaf shows its finished image, so a turn snapshot may give way to it.
/// A plain box on purpose: read as a preference at the book's root, this made SwiftUI run in circles as soon as the editor took focus during an update.
@MainActor final class LiveLeaves {
    private var shown: [UUID:UUID]=[:]
    var pages: Set<UUID> {Set(shown.values)}
    func show(_ page: UUID?,leaf: UUID) {shown[leaf]=page}
}
extension EnvironmentValues {
    @Entry var liveLeaves: LiveLeaves? = nil
}
struct BookPresentationPreference: PreferenceKey {
    static var defaultValue: BookPresentation? { nil }
    static func reduce(value: inout BookPresentation?,nextValue: () -> BookPresentation?) {value=nextValue() ?? value}
}


struct BookBinding: View {
    let frame: CGRect
    var body: some View {
        ZStack {
            if frame.height >= frame.width {
                HStack(spacing:0) {
                    LinearGradient(colors:[.clear,.black.opacity(0.08)],startPoint:.leading,endPoint:.trailing)
                    LinearGradient(colors:[.black.opacity(0.08),.clear],startPoint:.leading,endPoint:.trailing)
                }.frame(width:max(32,frame.width),height:frame.height)
            } else {
                VStack(spacing:0) {
                    LinearGradient(colors:[.clear,.black.opacity(0.08)],startPoint:.top,endPoint:.bottom)
                    LinearGradient(colors:[.black.opacity(0.08),.clear],startPoint:.top,endPoint:.bottom)
                }.frame(width:frame.width,height:max(32,frame.height))
            }
            Rectangle().fill(.black.opacity(0.1)).frame(width:frame.width,height:frame.height)
        }.position(x:frame.midX,y:frame.midY)
    }
}
