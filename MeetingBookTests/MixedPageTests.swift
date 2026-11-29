import XCTest
import UIKit
import PencilKit
import MeetingBookCore
@testable import MeetingBook

@MainActor final class MixedPageTests: XCTestCase {
    func testMixedSaveReopenAndCommonRenderer() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let photo=UIGraphicsImageRenderer(size:CGSize(width:200,height:120),format:format).image { renderer in
            UIColor.systemTeal.setFill();renderer.fill(CGRect(x:0,y:0,width:200,height:120))
            "MeetingBook".draw(at:CGPoint(x:20,y:45),withAttributes:[.font:UIFont.systemFont(ofSize:22),.foregroundColor:UIColor.white])
        }
        let image=try await ImageImportService(assets:store.assets).importData(photo.pngData()!)
        let points=[CGPoint(x:80,y:350),CGPoint(x:140,y:300),CGPoint(x:200,y:350),CGPoint(x:260,y:300)]
        let path=PKStrokePath(controlPoints:points.enumerated().map { index,point in PKStrokePoint(location:point,timeOffset:Double(index)*0.1,size:CGSize(width:5,height:5),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date())
        let drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.systemBlue),path:path)])
        let staged=try await store.assets.stage(data:drawing.dataRepresentation()),hash=try await store.assets.finalize(staged)
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var block=TextBlock(text:"Meeting notes Äß €\nNative Unicode e\u{301} 👩🏽‍💻 日本語",frame:region.frame)
        block.writingRegionID=region.id;block.baselineIndex=0;block.fontSize=30;block.ink="black"
        content.textBlocks=[block];content.drawingAssetHash=hash
        var element=ImageElement(frame:.init(x:380,y:300,width:240,height:144),zIndex:1,assetHash:image.assetHash,altText:"Teal MeetingBook card")
        element.previewAssetHash=image.previewAssetHash;content.images=[element]
        let note=try await store.createNote(title:"Mixed",contents:[content])
        let reopened=try await NotebookStore.open(root:root),page=try await reopened.openPage(id:note.pages[0].id)
        XCTAssertEqual(page.content,content)
        let resources=try await PageRenderer.resources(for:page.content,store:reopened)
        XCTAssertEqual(resources.drawing.strokes.count,1)
        let preview=try PageRenderer.image(page.content,resources:resources)
        let attachment=XCTAttachment(image:preview);attachment.name="Mixed page native renderer after reopen";attachment.lifetime = .keepAlways;add(attachment)
        XCTAssertEqual(preview.size,CGSize(width:720,height:1000))
        var missing=resources;missing.images=[:]
        XCTAssertThrowsError(try PageRenderer.image(page.content,resources:missing))
    }
}

extension MixedPageTests {
    func testPaperRulingOnlyChangesBackgroundForPlainPages() throws {
        var content=PageContent();content.prepareForEditing();content.textBlocks=[TextBlock(text:"same coordinates")]
        let savedTemplate=content.template,savedText=content.textBlocks
        var samples: [Data]=[]
        for ruling in ["lined","dots","grid"] {
            content.style.ruling=ruling
            samples.append(try PageRenderer.image(content,resources:.init()).pngData()!)
            XCTAssertEqual(content.template,savedTemplate);XCTAssertEqual(content.textBlocks,savedText)
        }
        XCTAssertNotEqual(samples[0],samples[1]);XCTAssertNotEqual(samples[1],samples[2])
        content.template.definitionID="journal.meeting"
        XCTAssertThrowsError(try content.validate())
    }
}

extension MixedPageTests {
    func testUnsupportedLegacyPersonalFontHasReadableFallbackAndWarning() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let staged=try await store.assets.stage(data:Data("legacy unsupported font".utf8)),hash=try await store.assets.finalize(staged)
        let version=FontVersion(assetHash:hash,postScriptName:"Legacy-Unavailable")
        try await store.saveFontProject(FontProject(name:"Legacy",versions:[version]))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Still readable Äß €",fontVersionID:version.id)]
        let note=try await store.createNote(title:"Fallback",contents:[content])
        let resources=try await PageRenderer.resources(for:note.pages[0].content,store:store)
        XCTAssertFalse(resources.fontWarnings.isEmpty)
        XCTAssertNoThrow(try PageRenderer.image(content,resources:resources))
        XCTAssertEqual(content.textBlocks[0].fontVersionID,version.id)
    }
}

extension MixedPageTests {
    // Under the closed cover the window is dark, and a page rendered then, a neighbour leaf at launch for one, took the dark trait: PencilKit turns a black stroke white under it.
    func testAPageIsDrawnLightUnderADarkTrait() throws {
        let path=PKStrokePath(controlPoints:[CGPoint(x:200,y:300),CGPoint(x:360,y:300),CGPoint(x:520,y:300)].enumerated().map { i,p in PKStrokePoint(location:p,timeOffset:Double(i)*0.1,size:CGSize(width:24,height:24),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date())
        var resources=PageRenderer.Resources();resources.drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:path)])
        var block=TextBlock(text:"MMMMMMMM",frame:.init(x:100,y:500,width:500,height:120));block.fontSize=60;block.ink="blue"
        var content=PageContent();content.version=2;content.textBlocks=[block]
        func render() throws -> CGImage { try XCTUnwrap(PageRenderer.image(content,resources:resources).cgImage) }
        func sample(_ image: CGImage,_ x: Int,_ y: Int) -> [UInt8] {
            var pixel=[UInt8](repeating:0,count:4)
            let context=CGContext(data:&pixel,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image,in:CGRect(x:-x,y:-(image.height-1-y),width:image.width,height:image.height));return pixel
        }
        var light: CGImage?,dark: CGImage?,failure: Error?
        UITraitCollection(userInterfaceStyle:.light).performAsCurrent { do { light=try render() } catch { failure=error } }
        UITraitCollection(userInterfaceStyle:.dark).performAsCurrent { do { dark=try render() } catch { failure=error } }
        XCTAssertNil(failure)
        let a=try XCTUnwrap(light),b=try XCTUnwrap(dark)
        XCTAssertLessThan(sample(b,360,300)[0],60,"a black stroke stays black")
        XCTAssertEqual(a.dataProvider?.data as Data?,b.dataProvider?.data as Data?,"the same page gives the same picture, stroke and blue ink included")
    }
    func testANightPageShowsRulingTextAndStrokesLighterThanItsPaper() throws {
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var block=TextBlock(text:"MMMMMMMM",frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0;block.fontSize=36
        content.textBlocks=[block]
        let path=PKStrokePath(controlPoints:[CGPoint(x:200,y:600),CGPoint(x:360,y:600),CGPoint(x:520,y:600)].enumerated().map { i,p in PKStrokePoint(location:p,timeOffset:Double(i)*0.1,size:CGSize(width:24,height:24),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date())
        var resources=PageRenderer.Resources();resources.drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:path)])
        func bitmap(_ image: CGImage) -> [UInt8] {
            var bytes=[UInt8](repeating:0,count:image.width*image.height*4)
            bytes.withUnsafeMutableBytes { buffer in CGContext(data:buffer.baseAddress,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height)) }
            return bytes
        }
        func luminance(_ p: ArraySlice<UInt8>) -> Double { zip(p,[0.2126,0.7152,0.0722]).reduce(0) { sum,v in let x=Double(v.0)/255;return sum+v.1*(x<=0.04045 ? x/12.92 : pow((x+0.055)/1.055,2.4)) } }
        let night=try XCTUnwrap(PageRenderer.image(content,resources:resources,scale:2,dark:true).cgImage),bytes=bitmap(night)
        func pixel(_ x: Double,_ y: Double) -> ArraySlice<UInt8> { let o=(Int(y*2)*night.width+Int(x*2))*4;return bytes[o..<o+3] }
        func brightest(_ xs: ClosedRange<Double>,_ ys: ClosedRange<Double>) -> Double { stride(from:ys.lowerBound,through:ys.upperBound,by:0.5).flatMap { y in stride(from:xs.lowerBound,through:xs.upperBound,by:0.5).map { luminance(pixel($0,y)) } }.max()! }
        for (value,expected) in zip(pixel(4,4),[28,27,25]) { XCTAssertEqual(Int(value),expected,accuracy:1,"a free corner is night paper") }
        let paper=luminance(pixel(4,4)),line=region.baselines.last!
        XCTAssertGreaterThan(brightest(region.frame.x+4...region.frame.x+12,line-2...line+2),paper+0.01,"a ruling comes out lighter than the paper")
        XCTAssertTrue(pixel(360,600).allSatisfy { $0>200 },"a black stroke shows light: \(Array(pixel(360,600)))")
        let text=brightest(region.frame.x...region.frame.x+300,region.baselines[0]-30...region.baselines[0])
        XCTAssertGreaterThanOrEqual((text+0.05)/(paper+0.05),4.5,"typed text in the default ink reads on night paper")
        // A leaf at a fractional scale ends on partly covered pixels; they stay night paper and draw no light seam.
        let leaf=try XCTUnwrap(PageRenderer.image(PageContent(),resources:.init(),scale:381.5/720*3,dark:true).cgImage),edges=bitmap(leaf)
        for (x,y) in [(leaf.width-1,leaf.height/2),(leaf.width/2,leaf.height-1),(leaf.width-1,leaf.height-1)] { let o=(y*leaf.width+x)*4;XCTAssertLessThan(edges[o..<o+3].max()!,40,"edge pixel \(x),\(y) stays night paper") }
        // Without the flag the page is light whatever trait is current, typed text in the default ink included.
        var light: Data?,underDark: Data?
        UITraitCollection(userInterfaceStyle:.light).performAsCurrent { light=try? PageRenderer.image(content,resources:resources).cgImage?.dataProvider?.data as Data? }
        UITraitCollection(userInterfaceStyle:.dark).performAsCurrent { underDark=try? PageRenderer.image(content,resources:resources).cgImage?.dataProvider?.data as Data? }
        XCTAssertNotNil(light);XCTAssertEqual(light,underDark)
        // A label too long for its box throws after the white sheet is drawn; at night that sheet still turns night paper.
        var overflow=PageContent();var label=TemplatePrimitive(kind:.text,frame:.init(x:40,y:40,width:30,height:12));label.text=String(repeating:"overflow ",count:40);overflow.template.primitives=[label]
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        var thrown: Error?
        let sheet=UIGraphicsImageRenderer(size:CGSize(width:720,height:1000),format:format).image { r in
            UIColor.white.setFill();r.fill(CGRect(x:0,y:0,width:720,height:1000))
            do { try PageRenderer.drawPaper(overflow,in:r.cgContext,dark:true) } catch { thrown=error }
        }.cgImage!
        XCTAssertTrue(thrown is TemplateRenderer.RenderError,"\(String(describing:thrown))")
        let corner=bitmap(sheet)[((600*720)+600)*4..<((600*720)+600)*4+3]
        XCTAssertLessThan(corner.max()!,40,"the sheet behind an overflowing label is night paper: \(Array(corner))")
        let attachment=XCTAttachment(image:UIImage(cgImage:night));attachment.name="Night page";attachment.lifetime = .keepAlways;add(attachment)
    }
}

extension MixedPageTests {
    func testFractionalScaleKeepsPaperToThePageEdge() throws {
        // 381.5 points across 720 units at 3x is one leaf of the unfolded Duo; its bitmap ends on partly covered pixels.
        let image=try XCTUnwrap(PageRenderer.image(PageContent(),resources:.init(),scale:381.5/720*3).cgImage)
        XCTAssertEqual(image.width,1145);XCTAssertEqual(image.height,1590)
        func sample(_ x: Int,_ y: Int) -> [Double] {
            var pixel=[UInt8](repeating:0,count:4)
            let context=CGContext(data:&pixel,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image,in:CGRect(x:-x,y:-(image.height-1-y),width:image.width,height:image.height))
            return pixel.prefix(3).map(Double.init)
        }
        let paper=sample(6,6)
        for (x,y) in [(image.width-1,image.height/2),(image.width/2,image.height-1),(image.width-1,image.height-1)] {
            for (edge,expected) in zip(sample(x,y),paper) {XCTAssertEqual(edge,expected,accuracy:6,"edge pixel \(x),\(y) must stay paper")}
        }
    }
}

extension MixedPageTests {
    func testInkLeavesWithItsPageWhenTheNextPageHasNoDrawing() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let points=[CGPoint(x:80,y:350),CGPoint(x:140,y:300),CGPoint(x:200,y:350)]
        let path=PKStrokePath(controlPoints:points.enumerated().map { index,point in PKStrokePoint(location:point,timeOffset:Double(index)*0.1,size:CGSize(width:5,height:5),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date())
        let drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.systemBlue),path:path)])
        let staged=try await store.assets.stage(data:drawing.dataRepresentation()),hash=try await store.assets.finalize(staged)
        var drawn=PageContent();drawn.version=2;drawn.drawingAssetHash=hash
        let note=try await store.createNote(title:"Ink",contents:[drawn,PageContent()]),session=EditorSession(store:store,snapshot:note)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        let canvas=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? PKCanvasView}.first)
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in canvas.drawing.strokes.count == 1},object:nil)],timeout:5)
        session.select(pageID:note.pages[1].id);controller.refresh()
        XCTAssertTrue(canvas.drawing.strokes.isEmpty,"the previous page's ink must not show on the next page, not even until its own content has loaded")
        try await Task.sleep(for:.milliseconds(400))
        XCTAssertTrue(canvas.drawing.strokes.isEmpty,"a page without a drawing must stay empty")
        XCTAssertNil(session.activeContent.drawingAssetHash)
        session.select(pageID:note.pages[0].id);controller.refresh()
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in canvas.drawing.strokes.count == 1},object:nil)],timeout:5)
    }
}

extension MixedPageTests {
    func testTheEraserOnTheRailRubsOutUntilItIsPutDownOrThePaletteChoosesAnew() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Eraser",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        let canvas=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? PKCanvasView}.first),palette=controller.palette
        try await session.setMode(.drawing);controller.refresh()
        XCTAssertFalse(session.erasing);XCTAssertTrue(canvas.tool is PKInkingTool)
        let pen=palette.selectedToolItem.identifier
        // Erase in the mode menu: the canvas rubs out, the palette keeps its pen.
        session.erasing=true;controller.refresh()
        XCTAssertTrue(canvas.tool is PKEraserTool);XCTAssertEqual(palette.selectedToolItem.identifier,pen)
        // The palette repeats its choice when it comes back into view. That is no new choice, and the eraser stays.
        canvas.tool=PKInkingTool(.pen,color:.black,width:3);controller.toolPickerSelectedToolItemDidChange(palette)
        XCTAssertTrue(session.erasing);XCTAssertTrue(canvas.tool is PKEraserTool)
        // Put down by Draw: the palette's pen draws again.
        session.erasing=false;controller.refresh()
        XCTAssertTrue(canvas.tool is PKInkingTool);XCTAssertEqual(palette.selectedToolItem.identifier,pen)
        // The palette's own eraser shows as Erase in the mode menu, and Draw puts it down again in favour of the pen from before.
        palette.selectedToolItem=try XCTUnwrap(palette.toolItems.first { $0 is PKToolPickerEraserItem });controller.toolPickerSelectedToolItemDidChange(palette)
        XCTAssertTrue(session.erasing)
        session.erasing=false;controller.refresh()
        XCTAssertEqual(palette.selectedToolItem.identifier,pen);XCTAssertTrue(canvas.tool is PKInkingTool)
        // Another pen chosen in the palette ends the eraser.
        session.erasing=true;controller.refresh()
        let other=try XCTUnwrap(palette.toolItems.first { $0 is PKToolPickerInkingItem && $0.identifier != pen })
        palette.selectedToolItem=other;controller.toolPickerSelectedToolItemDidChange(palette)
        XCTAssertFalse(session.erasing)
        // Leaving the drawing mode puts the eraser down.
        session.erasing=true;try await session.setMode(.reading);XCTAssertFalse(session.erasing)
    }
    func testFingerDrawsUnlessAPencilIsPreferredAndTapsBelowABlockReachThePaper() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var block=TextBlock(text:"Hallo",frame:.init(x:region.frame.x,y:region.frame.y,width:region.frame.width,height:region.frame.height))
        block.writingRegionID=region.id;block.baselineIndex=0;content.textBlocks=[block]
        let note=try await store.createNote(title:"Touch",contents:[content]),session=EditorSession(store:store,snapshot:note)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        let canvas=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? PKCanvasView}.first)
        try await session.setMode(.drawing);controller.refresh()
        // PencilKit's rule decides: a finger draws wherever no Pencil is preferred, such as on the Duo. Then two fingers move a larger page, and one does everywhere else.
        XCTAssertEqual(canvas.drawingPolicy,.default)
        XCTAssertEqual(controller.scroll.panGestureRecognizer.minimumNumberOfTouches,UIPencilInteraction.prefersPencilOnlyDrawing ? 1 : 2)
        try await session.setMode(.reading);controller.refresh();XCTAssertEqual(controller.scroll.panGestureRecognizer.minimumNumberOfTouches,1)
        try await session.setMode(.typing);controller.refresh();XCTAssertEqual(controller.scroll.panGestureRecognizer.minimumNumberOfTouches,1)
        let text=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? TextBlockView}.first)
        let first=CGPoint(x:region.frame.x+40,y:region.baselines[0]-4),far=CGPoint(x:region.frame.x+40,y:region.baselines[8]-4)
        XCTAssertTrue(controller.page.hitTest(first,with:nil) === text)
        XCTAssertFalse(controller.page.hitTest(far,with:nil) is TextBlockView,"a free line far below the written text belongs to the paper")
    }
}

extension MixedPageTests {
    func testEmptyBlockAnswersHitTestsAndOwnsOnlyItsCaretLine() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var block=TextBlock(text:"",frame:.init(x:region.frame.x,y:region.frame.y,width:region.frame.width,height:region.frame.height))
        block.writingRegionID=region.id;block.baselineIndex=0;content.textBlocks=[block]
        let note=try await store.createNote(title:"Empty",contents:[content]),session=EditorSession(store:store,snapshot:note)
        try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session)
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded();defer {window.isHidden=true}
        let text=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? TextBlockView}.first)
        // An undone first sentence leaves exactly this: an empty block. It still answers on its caret line and nowhere further down.
        XCTAssertTrue(controller.page.hitTest(CGPoint(x:region.frame.x+40,y:region.baselines[0]-4),with:nil) === text)
        XCTAssertFalse(controller.page.hitTest(CGPoint(x:region.frame.x+40,y:region.baselines[6]-4),with:nil) is TextBlockView)
        // VoiceOver and automation aim at the middle of the accessibility frame, which has to lie on the owned line.
        // Both rectangles are in screen coordinates, so only their relation is used; where the window sits on the screen does not matter.
        let whole=UIAccessibility.convertToScreenCoordinates(text.bounds,in:text),frame=text.accessibilityFrame
        XCTAssertEqual(frame.minY,whole.minY,accuracy:0.5);XCTAssertEqual(frame.width,whole.width,accuracy:0.5);XCTAssertLessThan(frame.height,whole.height/3)
        XCTAssertTrue(text.point(inside:CGPoint(x:text.bounds.midX,y:(frame.midY-whole.minY)/whole.height*text.bounds.height),with:nil))
        text.text="eins\nzwei\n"
        XCTAssertTrue(controller.page.hitTest(CGPoint(x:region.frame.x+40,y:region.baselines[2]-4),with:nil) === text,"the caret line after a trailing return still belongs to the block")
    }
}

extension MixedPageTests {
    func testANewBlockEndsWhereItsNeighboursBegin() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        func top(_ line: Int) -> Double { region.frame.y+(region.baselines[line]-region.baselines[0]) }
        func block(_ text: String,line: Int) -> TextBlock {
            var block=TextBlock(text:text,frame:.init(x:region.frame.x,y:top(line),width:region.frame.width,height:region.frame.y+region.frame.height-top(line)))
            block.writingRegionID=region.id;block.baselineIndex=line;return block
        }
        content.textBlocks=[block("Überschrift",line:0),block("Text weiter unten",line:5)]
        let note=try await store.createNote(title:"Blocks",contents:[content]),session=EditorSession(store:store,snapshot:note)
        try await session.setMode(.typing)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:region.baselines[2]-4))
        let blocks=session.activeContent.textBlocks;XCTAssertEqual(blocks.count,3)
        let upper=blocks[0],lower=blocks[1],new=blocks[2]
        XCTAssertEqual(new.baselineIndex,2);XCTAssertEqual(new.frame.y+new.frame.height,lower.frame.y,accuracy:0.01,"the new block stops at the block below")
        XCTAssertEqual(upper.frame.y+upper.frame.height,new.frame.y,accuracy:0.01,"the block above stops at the new block")
        XCTAssertEqual(lower.frame,content.textBlocks[1].frame);XCTAssertEqual(lower.text,"Text weiter unten")
        // Three free lines lie between the two neighbours; a fourth line goes to the next page instead of over the block below.
        var full=new;full.text="eins\nzwei\ndrei\nvier"
        let chunks=try TextBlockView.paginate(block:full,content:session.activeContent,versions:[])
        XCTAssertEqual(chunks.map(\.text),["eins\nzwei\ndrei\n","vier"])
        var fits=new;fits.text="eins\nzwei\ndrei"
        XCTAssertEqual(try TextBlockView.paginate(block:fits,content:session.activeContent,versions:[]).count,1)
        XCTAssertNoThrow(try session.activeContent.validate())
        // Left empty, the new block goes away again and the block above gets that room back, down to the next written block.
        controller.removeEmptyBlock(new.id)
        let left=session.activeContent.textBlocks;XCTAssertEqual(left.map(\.text),["Überschrift","Text weiter unten"])
        XCTAssertEqual(left[0].frame.y+left[0].frame.height,left[1].frame.y,accuracy:0.01);XCTAssertEqual(left[1].frame,content.textBlocks[1].frame)
    }
}

extension MixedPageTests {
    func testANewBlockBesideWrittenTextLeavesThatTextItsRoom() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var beside=TextBlock(text:"eins\nzwei\ndrei\nvier\nfünf",frame:.init(x:region.frame.x+300,y:region.frame.y,width:region.frame.width-300,height:region.frame.height))
        beside.writingRegionID=region.id;beside.baselineIndex=0;content.textBlocks=[beside]
        let note=try await store.createNote(title:"Beside",contents:[content]),session=EditorSession(store:store,snapshot:note)
        try await session.setMode(.typing)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        // Left of the five written lines, on the third of them.
        controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:region.baselines[2]-4))
        let blocks=session.activeContent.textBlocks;XCTAssertEqual(blocks.count,2)
        XCTAssertEqual(blocks[0].frame,beside.frame,"a block whose text reaches past the new line keeps its height")
        XCTAssertEqual(blocks[1].frame.x+blocks[1].frame.width,beside.frame.x,accuracy:0.01,"the new block ends at its neighbour's left edge")
        // The page still renders: every block's text fits its frame.
        let resources=try await PageRenderer.resources(for:session.activeContent,store:store)
        XCTAssertNoThrow(try PageRenderer.image(session.activeContent,resources:resources))
    }
}

extension MixedPageTests {
    // The cleanup of an empty block runs while the focus moves on. The view that takes the focus has to keep it.
    func testFocusMovesOnWhileAnEmptyBlockIsCleanedUp() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        var written=TextBlock(text:"oben",frame:.init(x:region.frame.x,y:region.frame.y,width:region.frame.width,height:region.frame.height))
        written.writingRegionID=region.id;written.baselineIndex=0;content.textBlocks=[written]
        let note=try await store.createNote(title:"Focus",contents:[content]),session=EditorSession(store:store,snapshot:note)
        await session.loadFonts();try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session)
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded();defer {window.isHidden=true}
        func focused() -> TextBlockView? { controller.page.subviews.compactMap {$0 as? TextBlockView}.first(where:\.isFirstResponder) }
        func settle() async throws { try await Task.sleep(for:.milliseconds(300)) }
        // A stray tap far down, then a tap on a line above it: the first block is empty and goes, the second keeps the caret and takes text.
        controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:region.baselines[8]-4));try await settle()
        let stray=try XCTUnwrap(focused()).blockID
        controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:region.baselines[4]-4));try await settle()
        let second=try XCTUnwrap(focused(),"the new block keeps the focus while the empty one is removed")
        XCTAssertNotEqual(second.blockID,stray);XCTAssertFalse(session.activeContent.textBlocks.contains {$0.id == stray})
        second.insertText("Zeile");try await settle()
        XCTAssertEqual(session.activeContent.textBlocks.first {$0.id == second.blockID}?.text,"Zeile")
        // Another stray tap, then back into the written block at the top.
        controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:region.baselines[10]-4));try await settle()
        let again=try XCTUnwrap(focused()).blockID
        let top=try XCTUnwrap(controller.page.subviews.compactMap {$0 as? TextBlockView}.first {$0.blockID == written.id})
        XCTAssertTrue(top.becomeFirstResponder());try await settle()
        let kept=try XCTUnwrap(focused());XCTAssertEqual(kept.blockID,written.id)
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text).sorted(),["Zeile","oben"]);XCTAssertFalse(session.activeContent.textBlocks.contains {$0.id == again})
        kept.insertText("!");try await settle()
        XCTAssertEqual(session.activeContent.textBlocks.first {$0.id == written.id}?.text.contains("!"),true)
    }
}

