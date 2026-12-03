import Foundation
import CoreGraphics
import ImageIO
import Accelerate
import MeetingBookCore

/// A turned picture is stored as an ordinary picture of its bounding box, so the page format stays and older versions show it turned.
/// `mbRr` right after IHDR holds the angle in thousandths of a degree clockwise. At a free angle `mbRf` chunks after the last IDAT hold the unturned original, so every turn starts from it.
/// The preview carries the marker alone. Chunks are walked and written as `BoardPNG` does.
/// A styled picture also has `mbSt` right after IHDR, its look and the frame width that look was drawn for, and always carries its original, so its look can be changed or taken off without loss.
/// A plain picture at a free angle has `mbSt` too, holding only the size of its original, which its grips need to stand on its own corners. It reads as no style.
enum PictureRotation {
    /// An asset above the sync budget stops the sync of the whole library.
    static let assetLimit=SyncWireRecord.assetBudget
    /// The limit of imported pictures, which PageClipboard.validate applies as well.
    static let pixelLimit=40_000_000
    static let fullTurn=360_000
    /// A turned picture is shown at most this long, as a board: a page decodes no more than three times its width.
    static let shownEdge=2160
    /// The `mbSt` chunk holds a few hundred bytes of JSON; anything longer is no style this app wrote.
    static let styleLimit=4096
    /// `was` is the look the picture had and `style` the one baked; `padFrom` is the room the old shadow took in the frame the bake was given, in points.
    struct Baked: Sendable { let original: Data;let preview: Data;let from: Int;let angle: Int;let size: CGSize;var was=PictureStyle();var style=PictureStyle();var padFrom=0.0 }
    enum Refusal: LocalizedError {
        case tooLarge,tooLargeToFormat
        var errorDescription: String? { self == .tooLarge ? String(localized:"This picture is too large to rotate.") : String(localized:"This picture is too large to format.") }
    }

    /// The angle from the marker, without reading past the first IDAT; nil for a plain picture.
    static func angle(in png: Data) -> Int? {
        guard png.prefix(8) == BoardPNG.signature,let parts=try? BoardPNG.chunks(in:png,through:"IDAT"),
              let marker=parts.first(where:{ $0.type == "mbRr" }),marker.body.count == 4,BoardPNG.checked(marker,in:png) else { return nil }
        let value=BoardPNG.number(png,at:marker.body.lowerBound);return (1..<fullTurn).contains(value) ? value : nil
    }
    /// What `mbSt` holds, without reading past the first IDAT: a look, or for a picture turned without one the size of its original alone. Sync and paste bring the file, so damage and odd values read as nothing.
    private static func marker(in png: Data) -> PictureStyle? {
        guard png.prefix(8) == BoardPNG.signature,let parts=try? BoardPNG.chunks(in:png,through:"IDAT"),let marker=parts.first(where:{ $0.type == "mbSt" }),
              marker.body.count<=styleLimit,BoardPNG.checked(marker,in:png),(try? ImportValidation.validateJSON(png[marker.body],maximum:styleLimit)) != nil,
              let style=try? JSONDecoder().decode(PictureStyle.self,from:png[marker.body]),style.valid else { return nil }
        return style
    }
    /// The look from `mbSt`; nil for a plain picture, also one whose chunk holds only the size of its original.
    static func style(in png: Data) -> PictureStyle? { marker(in:png).flatMap { $0.isPlain ? nil : $0 } }
    /// The original's size in pixels, which the grips need to stand on the picture itself; nil for a picture an earlier build tilted without a look, whose grips stay on its box.
    static func originalSize(in png: Data) -> CGSize? { marker(in:png).flatMap { $0.ow>0 && $0.oh>0 ? CGSize(width:$0.ow,height:$0.oh) : nil } }
    /// The unturned and unstyled original, the angle and the look; nil for a plain picture, for any damage and for an original a pasted page could not hold, so the picture then turns as it is.
    /// The outer picture is all that the clipboard, a package import or sync checks, so the original is checked here, from its header, before anything decodes it.
    static func original(in png: Data) -> (png: Data,angle: Int,style: PictureStyle?)? {
        let angle=Self.angle(in:png),style=Self.style(in:png)
        guard png.count<=assetLimit,angle != nil || style != nil,let parts=try? BoardPNG.chunks(in:png) else { return nil }
        var original=Data()
        for part in parts where part.type == "mbRf" { guard BoardPNG.checked(part,in:png) else { return nil };original.append(png[part.body]) }
        guard !original.isEmpty,(try? PageClipboard.validatePicture(original,preview:false)) != nil,Self.angle(in:original) == nil,Self.style(in:original) == nil,BoardPNG.format(in:original) == nil else { return nil }
        return (original,angle ?? 0,style)
    }
    /// `png` with the marker for `angle`, the look of a styled `style` or the original's size a plain one names, and, where given, the original behind its pixels. Rotation chunks already in `png` are replaced.
    static func write(png: Data,angle: Int,style: PictureStyle?=nil,original: Data?=nil) throws -> Data {
        let parts=try BoardPNG.chunks(in:png).filter { !["mbRr","mbRf","mbSt"].contains($0.type) },look=style.flatMap { $0.isPlain && $0.ow == 0 ? nil : $0 }
        guard png.prefix(8) == BoardPNG.signature,let header=parts.first,header.type == "IHDR",let end=parts.last,end.type == "IEND",
              (1..<fullTurn).contains(angle) || angle == 0 && look != nil,look?.valid != false else { throw NotebookError.invalidAsset }
        guard png.count+(original?.count ?? 0)<=assetLimit else { throw Refusal.tooLarge }
        var result=BoardPNG.signature+png[header.whole]
        if angle != 0 { result.append(BoardPNG.chunk("mbRr",withUnsafeBytes(of:UInt32(angle).bigEndian) { Data($0) })) }
        if let look { let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys;result.append(BoardPNG.chunk("mbSt",try encoder.encode(look))) }
        for part in parts.dropFirst().dropLast() { result.append(png[part.whole]) }
        if let original { for start in stride(from:original.startIndex,to:original.endIndex,by:BoardPNG.chunkLimit) { result.append(BoardPNG.chunk("mbRf",original[start..<min(start+BoardPNG.chunkLimit,original.endIndex)])) } }
        result.append(png[end.whole])
        guard result.count<=assetLimit else { throw Refusal.tooLarge }
        return result
    }
    /// The picture in `png` turned on by `degrees` clockwise and given the look `style`, nil keeping the one it has: picture and preview to store. Upright and plain, the picture is the plain original again.
    /// A plain quarter turn of a picture up to `shownEdge` long permutes the pixels and carries no original, since the inverse permutation gives it back.
    /// A free angle, a quarter turn of a longer picture and any styled picture are drawn from the original at most `shownEdge` long and keep the original inside: a camera photo turned in full took seconds.
    /// `frame` is the picture's frame in points and `stretch` its width over the width the look it has was drawn for, which says how much room the old shadow takes in it. So the frame line, corners and shadow get their size in points.
    static func bake(_ png: Data,by degrees: Double,style: PictureStyle?=nil,frame: CGSize?=nil,stretch: Double=1) throws -> Baked {
        // A free angle whose original is lost or refused turns as it is, and its pixels keep the look they show as a plain picture. `image` stands at `at`: the original stands at 0.
        let marked=angle(in:png) ?? 0,carried=original(in:png)
        let from=carried?.angle ?? (marked%90_000 == 0 ? marked : 0),at=carried == nil ? from : 0,source=carried?.png ?? png
        let angle=((from+Int((degrees*1000).rounded()))%fullTurn+fullTurn)%fullTurn,was=carried?.style ?? PictureStyle(),look=(style ?? was).look,padFrom=was.padding*stretch
        // A quarter turn stores about as many bytes as the original, a free angle or a look the original itself beside the picture shown.
        guard angle == 0 && look.isPlain || source.count<assetLimit else { throw Refusal.tooLarge }
        guard let decoded=CGImageSourceCreateWithData(source as CFData,nil),let image=CGImageSourceCreateImageAtIndex(decoded,0,nil) else { throw NotebookError.invalidAsset }
        let size=at%180_000 == 0 ? CGSize(width:image.width,height:image.height) : CGSize(width:image.height,height:image.width)
        if look.isPlain,angle == 0,let carried { return Baked(original:carried.png,preview:try preview(image).map(BoardPNG.cleanPNG) ?? carried.png,from:from,angle:0,size:size,was:was,padFrom:padFrom) }
        if look.isPlain,angle%90_000 == 0,angle == 0 || max(image.width,image.height)<=shownEdge {
            let permuted=try quarter(image,((angle-at)/90_000%4+4)%4),turned=try BoardPNG.cleanPNG(permuted),shown=try preview(permuted).map(BoardPNG.cleanPNG) ?? turned
            return Baked(original:angle == 0 ? turned : try write(png:turned,angle:angle),preview:angle == 0 ? shown : try write(png:shown,angle:angle),from:from,angle:angle,size:size,was:was,padFrom:padFrom)
        }
        let upright=try quarter(image,(4-at/90_000)%4),original=try carried?.png ?? (marked == 0 && Self.style(in:png) == nil ? png : BoardPNG.cleanPNG(upright))
        // Pixels of the original for a point of the page: the frame holds the picture at `from` and the old shadow around it.
        let old=bounds(size,degrees:Double(from)/1000),inner=frame.map { min(($0.width-2*padFrom)/old.width,($0.height-2*padFrom)/old.height) } ?? 1,unit=inner>0 ? 1/inner : 1
        // A line needs a pixel for a point: a small picture shown large is drawn larger than its original, up to `shownEdge`.
        let grow: Double=look.stroke == nil ? 1 : max(1,1/Double(unit))
        // The original keeps its full resolution; the turned picture gets the bytes left, at the original's bytes per pixel and, where that falls short, at those it measured.
        // Room is kept for the marker, the `mbSt` chunk at its longest and the head of each `mbRf` chunk.
        let room=Double(assetLimit-original.count-28-styleLimit-12*(original.count/BoardPNG.chunkLimit+1))
        guard room>0 else { throw Refusal.tooLarge }
        let edge=Double(shownEdge),turnedBox=bounds(size,degrees:Double(angle)/1000),pad=look.padding*unit
        let box=CGSize(width:turnedBox.width+2*pad,height:turnedBox.height+2*pad),shown=box.width*box.height*pow(min(grow,edge/Double(max(box.width,box.height))),2)
        var resampled=try turn(upright,degrees:Double(angle)/1000,style:look,unit:unit,limit:min(Double(pixelLimit),shown,room*Double(image.width*image.height)/Double(source.count)),grow:grow),turned=try BoardPNG.cleanPNG(resampled)
        if Double(turned.count)>room { resampled=try turn(upright,degrees:Double(angle)/1000,style:look,unit:unit,limit:Double(resampled.width*resampled.height)*room/Double(turned.count)*0.9,grow:grow);turned=try BoardPNG.cleanPNG(resampled) }
        // Not the stored frame where frame() shrinks the box to fit the page: the picture is then shown narrower than drawn, and frame width over bw says by how much.
        var stored=look;stored.ow=upright.width;stored.oh=upright.height;if frame != nil,inner>0 { stored.bw=(Double(box.width)/unit*8).rounded()/8 }
        return Baked(original:try write(png:turned,angle:angle,style:stored,original:original),preview:try write(png:preview(resampled).map(BoardPNG.cleanPNG) ?? turned,angle:angle,style:stored),
                     from:from,angle:angle,size:size,was:was,style:look,padFrom:padFrom)
    }
    /// One to three quarter turns clockwise as a pure permutation of the decoded pixels: no resampling, the same colour space and layout.
    static func quarter(_ image: CGImage,_ turns: Int) throws -> CGImage {
        guard turns%4 != 0 else { return image }
        guard let pixels=image.dataProvider?.data,let space=image.colorSpace,image.bitsPerPixel%8 == 0,let source=CFDataGetBytePtr(pixels) else { throw NotebookError.invalidAsset }
        let step=image.bitsPerPixel/8,w=image.width,h=image.height,width=turns%2 == 0 ? w : h,height=turns%2 == 0 ? h : w,row=image.bytesPerRow
        var bytes=Data(count:width*height*step)
        bytes.withUnsafeMutableBytes { target in
            // Four bytes a pixel, as a photo decodes, are moved by vImage: the loop below took seconds for a photo from the camera.
            var from=vImage_Buffer(data:UnsafeMutableRawPointer(mutating:source),height:vImagePixelCount(h),width:vImagePixelCount(w),rowBytes:row)
            var to=vImage_Buffer(data:target.baseAddress,height:vImagePixelCount(height),width:vImagePixelCount(width),rowBytes:width*step)
            if step == 4,vImageRotate90_ARGB8888(&from,&to,UInt8(4-turns),[0,0,0,0],vImage_Flags(kvImageNoFlags)) == kvImageNoError { return }
            let out=target.bindMemory(to:UInt8.self)
            for y in 0..<h { for x in 0..<w {
                let (tx,ty)=turns == 1 ? (h-1-y,x) : turns == 2 ? (w-1-x,h-1-y) : (y,w-1-x)
                let to=(ty*width+tx)*step,at=y*row+x*step
                for k in 0..<step { out[to+k]=source[at+k] }
            } }
        }
        guard let provider=CGDataProvider(data:bytes as CFData),let result=CGImage(width:width,height:height,bitsPerComponent:image.bitsPerComponent,bitsPerPixel:image.bitsPerPixel,bytesPerRow:width*step,
              space:space,bitmapInfo:image.bitmapInfo,provider:provider,decode:nil,shouldInterpolate:false,intent:image.renderingIntent) else { throw NotebookError.invalidAsset }
        return result
    }
    /// A free angle, resampled once into the bounding box with clear corners, scaled down where the box would pass `limit` pixels and up to `grow` times where that says so.
    /// A look is drawn as the board draws an image: clipped to its corners, the frame line inside the edge, faded, and the shadow in room of its own around it. `unit` is pixels of `image` for a point.
    static func turn(_ image: CGImage,degrees: Double,style: PictureStyle=PictureStyle(),unit: Double=1,limit: Double=Double(pixelLimit),grow: Double=1) throws -> CGImage {
        let pad=style.padding*unit,turned=bounds(CGSize(width:image.width,height:image.height),degrees:degrees),box=CGSize(width:turned.width+2*pad,height:turned.height+2*pad)
        let scale=min(grow,(limit/(box.width*box.height)).squareRoot()),width=max(1,Int((box.width*scale).rounded(.down))),height=max(1,Int((box.height*scale).rounded(.down)))
        let space=image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name:CGColorSpace.sRGB)!
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw NotebookError.invalidAsset }
        let picture=CGRect(x:-Double(image.width)/2,y:-Double(image.height)/2,width:Double(image.width),height:Double(image.height))
        context.interpolationQuality = .high;context.translateBy(x:Double(width)/2,y:Double(height)/2)
        if !style.isPlain {
            // The shadow ignores the transform, so it is given in pixels of the result; Core Graphics counts upwards. Alpha set inside the layer would show the photo through the frame line.
            if let shadow=style.shadow { context.setShadow(offset:CGSize(width:shadow.x*unit*scale,height:-shadow.y*unit*scale),blur:shadow.radius*unit*scale,color:CGColor(srgbRed:0,green:0,blue:0,alpha:shadow.opacity)) }
            context.setAlpha(style.opacity);context.beginTransparencyLayer(auxiliaryInfo:nil)
        }
        // Core Graphics counts upwards, so clockwise on screen is a negative angle here.
        context.rotate(by:-degrees * .pi/180);context.scaleBy(x:scale,y:scale)
        let corner=min(style.cornerRadius*unit,picture.width/2,picture.height/2),outline=CGPath(roundedRect:picture,cornerWidth:corner,cornerHeight:corner,transform:nil)
        if !style.isPlain { context.addPath(outline);context.clip() }
        context.draw(image,in:picture)
        if let stroke=style.stroke {
            // Twice as wide and clipped, so the line lies inside the edge as on the board.
            context.setStrokeColor(CGColor(srgbRed:stroke.red,green:stroke.green,blue:stroke.blue,alpha:stroke.opacity));context.setLineWidth(style.lineWidth*unit*2)
            context.setLineCap(style.dash == .dotted ? .round : .butt);context.setLineDash(phase:0,lengths:MediaStyle.dash(style.dash,width:style.lineWidth*unit))
            context.addPath(outline);context.strokePath()
        }
        if !style.isPlain { context.endTransparencyLayer() }
        guard let result=context.makeImage() else { throw NotebookError.invalidAsset }
        return result
    }
    /// The working copy the editor shows, at most 4096 pixels long as an imported one; nil where the picture is short enough to be its own.
    private static func preview(_ image: CGImage) throws -> CGImage? {
        let longest=Double(max(image.width,image.height))
        return longest<=4096 ? nil : try turn(image,degrees:0,limit:Double(image.width*image.height)*(4096/longest)*(4096/longest))
    }
    /// The corners of a picture whose original is `size` pixels, turned to `angle` (thousandths of a degree clockwise) inside `box`, its frame: top left, top right, bottom left and bottom right of the original, as the grips are numbered.
    /// `pad` is the room of the shadow on each side. Each axis is scaled alone, as the view stretches the pixels, so without a shadow every corner lies on a side of the box.
    static func corners(in box: CGRect,size: CGSize,angle: Int,pad: Double=0) -> [CGPoint] {
        let radians=Double(angle)/1000 * .pi/180,turned=bounds(size,degrees:Double(angle)/1000),sx=(box.width-2*pad)/turned.width,sy=(box.height-2*pad)/turned.height
        return [(-0.5,-0.5),(0.5,-0.5),(-0.5,0.5),(0.5,0.5)].map { x,y in
            let p=BoardGeometry.turned(CGPoint(x:x*size.width,y:y*size.height),by:radians);return CGPoint(x:box.midX+p.x*sx,y:box.midY+p.y*sy)
        }
    }
    static func bounds(_ size: CGSize,degrees: Double) -> CGSize {
        let r=degrees * .pi/180,c=abs(cos(r)),s=abs(sin(r));return CGSize(width:size.width*c+size.height*s,height:size.width*s+size.height*c)
    }
    /// The turn the grip asks for: within 4 degrees of a quarter the picture stands straight.
    static func snapped(from angle: Int,by degrees: Double) -> Double {
        let total=Double(angle)/1000+degrees,straight=(total/90).rounded()*90
        return abs(total-straight)<=4 ? straight-Double(angle)/1000 : degrees
    }
    /// A look passes for a picture shown up to a quarter wider or a fifth narrower than drawn: a 2 point line then shows between 1.6 and 2.5 points.
    static let lookBand=0.8...1.25
    /// Whether a pull to `width` leaves the look as drawn. A picture that names no width is baked once and names it from then on.
    static func keepsLook(_ style: PictureStyle,at width: Double) -> Bool { style.bw.map { lookBand.contains(width/$0) } ?? false }
    /// The frame of a picture turned from `from` to `to` (thousandths of a degree) around the centre of `frame`, its box at `from`; `size` is the original's pixel size.
    /// `padFrom` and `padTo` are the room the shadow takes on each side before and after, in points: the picture inside keeps its size.
    /// A box that no longer fits the page shrinks to fit and keeps its aspect, since storableImageFrame clamps each side alone.
    /// A frame within 48...672 stays there, as PDFPages.placement keeps a whole page: a narrow leaf shows the page from 48 to 672 only.
    @MainActor static func frame(_ frame: CGRect,size: CGSize,from: Int,to: Int,padFrom: Double=0,padTo: Double=0) -> CGRect {
        let old=bounds(size,degrees:Double(from)/1000),new=bounds(size,degrees:Double(to)/1000),leaf=frame.minX>=48 && frame.maxX<=672
        let scale=min((frame.width-2*padFrom)/old.width,(frame.height-2*padFrom)/old.height,((leaf ? 624 : 720)-2*padTo)/new.width,(1000-2*padTo)/new.height)
        let width=new.width*scale+2*padTo,height=new.height*scale+2*padTo
        let box=PageCanvasController.storableImageFrame(CGRect(x:frame.midX-width/2,y:frame.midY-height/2,width:width,height:height))
        return leaf ? box.offsetBy(dx:max(48-box.minX,min(0,672-box.maxX)),dy:0) : box
    }
}
/// The frame line, corners, shadow and opacity of a picture on a page, as an image on the board has them. They are baked into its pixels, so every older version shows them.
struct PictureStyle: Codable, Hashable, Sendable {
    var v=1
    var stroke: BoardColor?
    var lineWidth=2.0
    var dash=BoardLineStyle.Dash.solid
    var cornerRadius=0.0
    var shadow: BoardShadow?
    var opacity=1.0
    /// The original's size in pixels, which the grips of a turned picture need; no part of the look.
    var ow=0,oh=0
    /// The frame width in points at which the stored pixels show the look at its size in points; nil in a picture of Builds 33 to 36, which was baked at every pull. No part of the look.
    var bw: Double?
    var isPlain: Bool { stroke == nil && cornerRadius == 0 && shadow == nil && opacity == 1 }
    /// What a bake shows: every plain style looks the same, and neither the size of the original nor the width drawn for is a choice.
    var look: PictureStyle { var look=isPlain ? PictureStyle() : self;look.ow=0;look.oh=0;look.bw=nil;return look }
    /// The room the shadow takes on each side, in points, the same on all four so the picture keeps its centre.
    var padding: Double { shadow.map { $0.radius+max(abs($0.x),abs($0.y)) } ?? 0 }
    var valid: Bool {
        let shares=[stroke?.red,stroke?.green,stroke?.blue,stroke?.opacity,shadow?.opacity].compactMap { $0 }
        return v == 1 && (1...20).contains(lineWidth) && (0...200).contains(cornerRadius) && (0.1...1).contains(opacity) && shares.allSatisfy { (0...1).contains($0) }
            && shadow.map { (0...32).contains($0.radius) && abs($0.x)<=16 && abs($0.y)<=16 } != false && ow>=0 && oh>=0 && ow<=PictureRotation.pixelLimit/max(oh,1) && bw.map { $0>0 && $0<=2048 } != false
    }
}
