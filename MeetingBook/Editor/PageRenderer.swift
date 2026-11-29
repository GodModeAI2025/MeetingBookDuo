import UIKit
import PencilKit
import ImageIO
import MeetingBookCore

struct PageRenderTimings: Codable, Sendable {
    var paperMilliseconds=0.0
    var textMilliseconds=0.0
    var imageDecodeAndDrawMilliseconds=0.0
    var pencilRasterAndDrawMilliseconds=0.0
}

@MainActor enum PageRenderer {
    struct Resources { var images: [String:UIImage]=[:];var lostImages=Set<String>();var boards=Set<String>();var angles: [String:Int]=[:];var styles: [String:PictureStyle]=[:];var sizes: [String:CGSize]=[:];var lostDrawing=false;var drawing=PKDrawing();var versions: [FontVersion]=[];var fontWarnings: [String]=[];var preparationMilliseconds:[Double]=[] }
    static func resources(for content: PageContent, store: NotebookStore, originalImages: Bool = false, imagePixelLimit: Int? = nil, versions: [FontVersion]? = nil) async throws -> Resources {
        var result=Resources()
        if let versions { result.versions=versions } else { result.versions=try await store.fontVersions() }
        let service=PersonalFontService(assets:store.assets)
        for version in result.versions where content.textBlocks.contains(where: { $0.fontVersionID == version.id }) {
            do { try await service.register(version:version) } catch { result.fontWarnings.append(version.id.uuidString+": "+error.localizedDescription) }
        }
        // A file the store reported as damaged may be missing, and the page around it stays readable. Any other read failure still stops the render: a canvas shown empty by mistake would be saved over the real drawing.
        let damaged=await store.damagedAssets
        func stored(_ hash: String) async throws -> Data? {
            do { return try await store.assets.read(hash:hash) } catch { guard damaged.contains(hash) else { throw error };return nil }
        }
        for item in content.images {
            // Each picture has an original and a preview. If the wanted one is damaged, the other still shows the picture.
            let wanted=originalImages ? item.assetHash : (item.previewAssetHash ?? item.assetHash),other=wanted == item.assetHash ? item.previewAssetHash : item.assetHash
            var found=try await stored(wanted)
            if found == nil,let other,other != wanted { found=try await stored(other) }
            guard let data=found else { result.lostImages.insert(item.assetHash);continue }
            // Either file carries the marker right after its header, so this reads a few bytes and never the document.
            if BoardPNG.format(in:data) != nil { result.boards.insert(item.assetHash) }
            if let angle=PictureRotation.angle(in:data) { result.angles[item.assetHash]=angle }
            if let style=PictureRotation.style(in:data) { result.styles[item.assetHash]=style }
            if let size=PictureRotation.originalSize(in:data) { result.sizes[item.assetHash]=size }
            let start=ProcessInfo.processInfo.systemUptime
            if let imagePixelLimit {
                // Decoded at the reduced size right away; the full picture never enters memory.
                guard let source=CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
                      let small=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:imagePixelLimit,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { throw NotebookError.invalidAsset }
                result.images[item.assetHash]=UIImage(cgImage:small)
            } else {
                guard let image=UIImage(data:data) else { throw NotebookError.invalidAsset };result.images[item.assetHash]=image
            }
            result.preparationMilliseconds.append((ProcessInfo.processInfo.systemUptime-start)*1000)
        }
        if let hash=content.drawingAssetHash {
            if let bytes=try await stored(hash) { let start=ProcessInfo.processInfo.systemUptime;result.drawing=try PKDrawing(data:bytes);result.preparationMilliseconds.append((ProcessInfo.processInfo.systemUptime-start)*1000) }
            else { result.lostDrawing=true }
        }
        return result
    }
    static func drawPaper(_ content: PageContent,in context: CGContext,dark: Bool = false) throws {
        if let ruling=content.style.ruling,content.template.supportsPaperRuling {
            context.setFillColor(UIColor.white.cgColor);context.fill(CGRect(x:0,y:0,width:720,height:1000))
            context.setStrokeColor(UIColor(red:200/255,green:200/255,blue:194/255,alpha:1).cgColor);context.setFillColor(UIColor.lightGray.cgColor);context.setLineWidth(0.7)
            for region in content.template.writingRegions {
                let step=region.baselineStep ?? content.template.geometry.ruling
                for baseline in region.baselines {
                    if ruling == "dots" {
                        for x in stride(from:region.frame.x,through:region.frame.x+region.frame.width,by:step) { context.fillEllipse(in:CGRect(x:x-0.8,y:baseline-0.8,width:1.6,height:1.6)) }
                    } else { context.move(to:CGPoint(x:region.frame.x,y:baseline));context.addLine(to:CGPoint(x:region.frame.x+region.frame.width,y:baseline));context.strokePath() }
                }
                if ruling == "grid",let first=region.baselines.first,let last=region.baselines.last {
                    for x in stride(from:region.frame.x,through:region.frame.x+region.frame.width,by:step) { context.move(to:CGPoint(x:x,y:first));context.addLine(to:CGPoint(x:x,y:last));context.strokePath() }
                }
            }
        } else if dark {
            // A label that fits nowhere throws after the white sheet is drawn; at night that sheet still turns dark, or white text vanishes on it.
            do { try TemplateRenderer.draw(content.template,in:context) } catch let error as TemplateRenderer.RenderError { night(content,in:context);throw error }
        } else { try TemplateRenderer.draw(content.template,in:context) }
        if dark { night(content,in:context);return }
        context.saveGState();context.setBlendMode(.multiply);context.setFillColor(paperColor(paper(of:content)).cgColor);context.fill(CGRect(x:0,y:0,width:720,height:1000));context.restoreGState()
    }
    // Multiply can only darken. Night paper inverts the grey sheet and lifts its black to the paper, so every line ends up lighter than the paper.
    private static func night(_ content: PageContent,in context: CGContext) {
        let all=CGRect(x:-1,y:-1,width:722,height:1002)
        context.saveGState();context.setBlendMode(.difference);context.setFillColor(UIColor.white.cgColor);context.fill(all)
        context.setBlendMode(.screen);context.setFillColor(paperColor(paper(of:content),dark:true).cgColor);context.fill(all);context.restoreGState()
    }
    /// A notebook has one paper. Once one is chosen for the book, every page is shown and exported on it, whatever paper the page was created with.
    static func paper(of content: PageContent) -> String { BookShelf.paper ?? content.style.paper }
    static func paperColor(_ name: String,dark: Bool = false) -> UIColor {
        // shortcut: one night paper for every paper while there is no paper picker; give each paper its own night sibling when one comes.
        if dark { return UIColor(red:28/255,green:27/255,blue:25/255,alpha:1) }
        return switch name {
        case "classic":UIColor(red:247/255,green:246/255,blue:242/255,alpha:1)
        case "cream":UIColor(red:242/255,green:223/255,blue:193/255,alpha:1)
        case "rose":UIColor(red:232/255,green:192/255,blue:195/255,alpha:1)
        case "ivory":UIColor(red:1,green:0.985,blue:0.94,alpha:1)
        default:.white
        }
    }
    static func draw(_ content: PageContent, resources: Resources, in context: CGContext,dark: Bool = false,inkScale: CGFloat = 2,measure: ((PageRenderTimings) -> Void)? = nil) throws {
        // Pencil strokes and the inks take their colour from the current trait. Away from a drawing callback that is whatever the window shows, and under the closed cover the window is dark: black strokes came out white.
        // A page is drawn light unless the screen asks for night paper; everything that leaves the app asks for light.
        var failure: Error?
        UITraitCollection(userInterfaceStyle:dark ? .dark : .light).performAsCurrent { do { try drawPinned(content,resources:resources,in:context,dark:dark,inkScale:inkScale,measure:measure) } catch { failure=error } }
        if let failure { throw failure }
    }
    private static func drawPinned(_ content: PageContent, resources: Resources, in context: CGContext,dark: Bool,inkScale: CGFloat,measure: ((PageRenderTimings) -> Void)?) throws {
        var timings=PageRenderTimings();let paperStart=ProcessInfo.processInfo.systemUptime
        try content.validate();try drawPaper(content,in:context,dark:dark)
        timings.paperMilliseconds=(ProcessInfo.processInfo.systemUptime-paperStart)*1000
        UIGraphicsPushContext(context);defer { UIGraphicsPopContext() }
        enum Layer { case text(TextBlock),image(ImageElement) }
        let layers=content.textBlocks.map { ($0.zIndex,Layer.text($0)) }+content.images.map { ($0.zIndex,Layer.image($0)) }
        for (_,layer) in layers.sorted(by: { $0.0<$1.0 }) {
            let start=ProcessInfo.processInfo.systemUptime
            switch layer {
            case .text(let block):
                let view=TextBlockView(block:block,content:content,versions:resources.versions)
                view.layoutManager.ensureLayout(for:view.textContainer)
                try view.validateVisibleContent()
                let range=view.layoutManager.glyphRange(for:view.textContainer),point=CGPoint(x:block.frame.x,y:block.frame.y)
                view.layoutManager.drawBackground(forGlyphRange:range,at:point);view.layoutManager.drawGlyphs(forGlyphRange:range,at:point)
                timings.textMilliseconds+=(ProcessInfo.processInfo.systemUptime-start)*1000
            case .image(let image):
                let frame=CGRect(x:image.frame.x,y:image.frame.y,width:image.frame.width,height:image.frame.height)
                if let pixels=resources.images[image.assetHash] { pixels.draw(in:frame) }
                else {
                    // Only an image the store reported as damaged may be missing. Its gap is shown, not hidden.
                    guard resources.lostImages.contains(image.assetHash) else { throw NotebookError.invalidAsset }
                    context.saveGState();context.setStrokeColor(UIColor.gray.cgColor);context.setLineWidth(1);context.setLineDash(phase:0,lengths:[6,4])
                    context.stroke(frame.insetBy(dx:0.5,dy:0.5));context.restoreGState()
                    UIImage(systemName:"photo.badge.exclamationmark")?.withTintColor(.gray).draw(in:CGRect(x:frame.midX-16,y:frame.midY-14,width:32,height:28))
                }
                timings.imageDecodeAndDrawMilliseconds+=(ProcessInfo.processInfo.systemUptime-start)*1000
            }
        }
        let inkStart=ProcessInfo.processInfo.systemUptime
        if !resources.drawing.strokes.isEmpty {
            let bounds=resources.drawing.bounds.insetBy(dx:-4,dy:-4).integral.intersection(CGRect(x:0,y:0,width:720,height:1000))
            if !bounds.isNull,!bounds.isEmpty { resources.drawing.image(from:bounds,scale:inkScale).draw(in:bounds) }
        }
        timings.pencilRasterAndDrawMilliseconds=(ProcessInfo.processInfo.systemUptime-inkStart)*1000;measure?(timings)
    }
    static func image(_ content: PageContent, resources: Resources, scale: CGFloat = 1,dark: Bool = false,measure: ((PageRenderTimings) -> Void)? = nil) throws -> UIImage {
        let format=UIGraphicsImageRendererFormat();format.scale=scale;format.opaque=true
        var failure: Error?
        let image=UIGraphicsImageRenderer(size:CGSize(width:720,height:1000),format:format).image { renderer in
            // At a fractional scale the last pixel row and column are only partly covered; without paper beneath they blend with the black backing into a dark edge line.
            // Night paper inverts what lies beneath it, so there the edge starts white like the sheet.
            (dark ? UIColor.white : paperColor(paper(of:content))).setFill();renderer.fill(CGRect(x:-1,y:-1,width:722,height:1002))
            // Ink finer than the picture is thrown away; a small picture gets 1x ink, a large one stays at 2x.
            do { try draw(content,resources:resources,in:renderer.cgContext,dark:dark,inkScale:min(max(scale,1),2),measure:measure) } catch { failure=error }
        }
        if let failure { throw failure };return image
    }
}
