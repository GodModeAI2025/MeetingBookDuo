import XCTest
import UIKit
import MeetingBookCore
@testable import MeetingBook

@MainActor final class EditorLayoutTests: XCTestCase {
    func testActualNativeBaselinesAndComposedOverflow() throws {
        for size in [24.0,30,36] {
            var content=PageContent();let region=content.template.writingRegions[0]
            var block=TextBlock(text:String(repeating:"Äß e\u{301} 👩🏽‍💻 日本語 ",count:200),frame:region.frame)
            block.fontSize=size;block.writingRegionID=region.id;block.baselineIndex=0
            let view=TextBlockView(block:block,content:content,versions:[])
            let measurements=view.canonicalBaselines()
            XCTAssertGreaterThan(measurements.count,1)
            for (actual,expected) in zip(measurements,region.baselines) { XCTAssertEqual(actual,expected,accuracy:0.5) }
            let chunks=try TextBlockView.paginate(block:block,content:content,versions:[])
            XCTAssertEqual(chunks.map(\.text).joined().unicodeScalars.map(\.value),block.text.unicodeScalars.map(\.value))
            XCTAssertGreaterThan(chunks.count,1)
            content.textBlocks=[block]
        }
    }
    // Feedback from the device: bullets, checklists and titles, and a way back to normal text.
    func testParagraphStylesAreMarksInThePlainTextAndATitleTakesTwoRows() throws {
        let content=PageContent(),region=content.template.writingRegions[0]
        var block=TextBlock(text:"one\ntwo\nthree",frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0
        let view=TextBlockView(block:block,content:content,versions:[])
        func size(at index: Int) -> CGFloat { (view.textStorage.attribute(.font,at:index,effectiveRange:nil) as! UIFont).pointSize }
        view.selectedRange=NSRange(location:5,length:0)
        view.setParagraph(.title)
        XCTAssertEqual(view.text,"one\n\u{2060}two\nthree");XCTAssertEqual(view.selectedRange.location,6,"The caret keeps its place in the word")
        XCTAssertGreaterThan(size(at:5),size(at:0)*1.3);XCTAssertEqual(size(at:9),size(at:0),"Only the title line is larger")
        var rows=view.canonicalBaselines()
        XCTAssertEqual(rows[0],region.baselines[0],accuracy:0.5);XCTAssertEqual(rows[1],region.baselines[2],accuracy:0.5,"A title stands on the second row")
        XCTAssertEqual(rows[2],region.baselines[3],accuracy:0.5)
        try view.validateVisibleContent()
        view.setParagraph(.bullet);XCTAssertEqual(view.text,"one\n\u{2022} two\nthree");XCTAssertEqual(size(at:6),size(at:0))
        rows=view.canonicalBaselines();XCTAssertEqual(rows[1],region.baselines[1],accuracy:0.5,"Without the title the lines stand row by row again")
        view.setParagraph(.checklist);XCTAssertEqual(view.text,"one\n\u{2610} two\nthree")
        view.setParagraph(.normal);XCTAssertEqual(view.text,"one\ntwo\nthree");XCTAssertEqual(view.selectedRange.location,5)
        view.selectedRange=NSRange(location:0,length:(view.text as NSString).length)
        view.setParagraph(.bullet);XCTAssertEqual(view.text,"\u{2022} one\n\u{2022} two\n\u{2022} three","Every paragraph in the selection takes the style")
        // Return goes on with the list; Return in an empty item ends it.
        XCTAssertTrue(view.continueList(at:NSRange(location:5,length:0)))
        XCTAssertEqual(view.text,"\u{2022} one\n\u{2022} \n\u{2022} two\n\u{2022} three");XCTAssertEqual(view.selectedRange.location,8)
        XCTAssertTrue(view.continueList(at:NSRange(location:8,length:0)))
        XCTAssertEqual(view.text,"\u{2022} one\n\n\u{2022} two\n\u{2022} three");XCTAssertEqual(view.selectedRange.location,6)
        XCTAssertFalse(view.continueList(at:NSRange(location:6,length:0)),"Return in normal text stays with the system")
        XCTAssertEqual(TextParagraph.of("\u{2611} done").style,.checklist);XCTAssertEqual(TextParagraph.of("plain").mark,0)
        // A stored title is a title again in a new view, and a full page of titles breaks after half as many lines.
        var titles=block;titles.text=String(repeating:"\u{2060}Title\n",count:region.baselines.count)
        let chunks=try TextBlockView.paginate(block:titles,content:content,versions:[])
        XCTAssertEqual(chunks.map(\.text).joined(),titles.text)
        XCTAssertGreaterThan(chunks.count,1)
        let first=TextBlockView(block:chunks[0],content:content,versions:[])
        XCTAssertLessThanOrEqual(first.canonicalBaselines().last ?? 0,(region.baselines.last ?? 0)+0.5,"No title runs past the last row")
        XCTAssertLessThanOrEqual(chunks[0].text.split(separator:"\n").count,(region.baselines.count+1)/2)
        for chunk in chunks { try TextBlockView(block:chunk,content:content,versions:[]).validateVisibleContent() }
    }
    // Weak spots of the first build with paragraph styles: a title where only one row is free, the invisible mark at the start of a title line, Backspace on a list mark.
    func testATitleNeedsTwoRowsAndItsMarkStaysAtTheStartOfTheLine() throws {
        let content=PageContent(),region=content.template.writingRegions[0]
        var last=TextBlock(text:"Last",frame:region.frame);last.writingRegionID=region.id;last.baselineIndex=region.baselines.count-1
        let single=TextBlockView(block:last,content:content,versions:[])
        XCTAssertEqual(single.ruling.availableLines,1)
        single.setParagraph(.title)
        XCTAssertEqual(single.text,"Last","With one row only the line stays normal text, and the page can still be saved")
        last.text=single.text;XCTAssertEqual(try TextBlockView.paginate(block:last,content:content,versions:[]).map(\.text),["Last"])
        single.setParagraph(.bullet);XCTAssertEqual(single.text,"\u{2022} Last")
        // With a line above it, a title on the last row moves to the next page.
        var two=TextBlock(text:"above\nTitle",frame:region.frame);two.writingRegionID=region.id;two.baselineIndex=region.baselines.count-2
        let view=TextBlockView(block:two,content:content,versions:[])
        view.selectedRange=NSRange(location:8,length:0);view.setParagraph(.title)
        XCTAssertEqual(view.text,"above\n\u{2060}Title")
        two.text=view.text;XCTAssertEqual(try TextBlockView.paginate(block:two,content:content,versions:[]).map(\.text),["above\n","\u{2060}Title"])
        // The caret never stands before the mark; Return there opens a line above the title.
        var head=TextBlock(text:"\u{2060}Head\nbody",frame:region.frame);head.writingRegionID=region.id;head.baselineIndex=0
        let title=TextBlockView(block:head,content:content,versions:[])
        title.selectedRange=NSRange(location:0,length:0);title.keepCaretBehindTitleMark();XCTAssertEqual(title.selectedRange.location,1)
        title.selectedRange=NSRange(location:6,length:0);title.keepCaretBehindTitleMark();XCTAssertEqual(title.selectedRange.location,6,"Other places are left alone")
        XCTAssertTrue(title.continueList(at:NSRange(location:1,length:0)))
        XCTAssertEqual(title.text,"\n\u{2060}Head\nbody");XCTAssertEqual(title.selectedRange.location,2)
        XCTAssertFalse(title.continueList(at:NSRange(location:4,length:0)),"Return inside the title stays with the system")
        // Backspace behind a list mark removes dot and space together.
        var list=TextBlock(text:"\u{2022} one\n\u{2610} two",frame:region.frame);list.writingRegionID=region.id;list.baselineIndex=0
        let items=TextBlockView(block:list,content:content,versions:[])
        XCTAssertTrue(items.removeListMark(deleting:NSRange(location:7,length:1)));XCTAssertEqual(items.text,"\u{2022} one\ntwo");XCTAssertEqual(items.selectedRange.location,6)
        XCTAssertFalse(items.removeListMark(deleting:NSRange(location:3,length:1)),"Backspace inside the words stays with the system")
        XCTAssertTrue(items.removeListMark(deleting:NSRange(location:1,length:1)));XCTAssertEqual(items.text,"one\ntwo")
    }
    func testMarkedTextAndCaretRetainedDuringResize() throws {
        let content=PageContent();var block=TextBlock(text:"Text\n",frame:content.template.writingRegions[0].frame)
        block.writingRegionID=content.template.writingRegions[0].id;block.baselineIndex=0
        let view=TextBlockView(block:block,content:content,versions:[])
        view.selectedRange=NSRange(location:5,length:0)
        view.setMarkedText("に",selectedRange:NSRange(location:1,length:0))
        XCTAssertNotNil(view.markedTextRange)
        view.frame.size.width=300;view.layoutIfNeeded()
        XCTAssertNotNil(view.markedTextRange)
        view.unmarkText();XCTAssertTrue(view.text.contains("に"))
        let caret=view.caretRect(for:view.endOfDocument)
        XCTAssertTrue(caret.minY.isFinite);XCTAssertGreaterThan(caret.height,0)
    }
}

extension EditorLayoutTests {
    func testStoredNonuniformRegionAndTrailingCaret() throws {
        var content=PageContent();content.version=2
        let region=WritingRegion(frame:.init(x:80,y:90,width:300,height:400),baselines:[130,180,240,310,380,450])
        content.template.writingRegions=[region]
        var block=TextBlock(text:"First\nSecond\nThird",frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0;block.fontSize=30
        let view=TextBlockView(block:block,content:content,versions:[])
        XCTAssertEqual(view.canonicalBaselines(),[130,180,240])
        view.selectedRange=NSRange(location:(view.text as NSString).length,length:0)
        let caret=view.caretRect(for:view.endOfDocument)
        XCTAssertEqual(caret.maxY+view.frame.minY,240,accuracy:12)
        block.text += "\n"
        let trailing=TextBlockView(block:block,content:content,versions:[])
        let extra=trailing.caretRect(for:trailing.endOfDocument)
        XCTAssertEqual(extra.minY+trailing.font!.ascender+region.frame.y,310,accuracy:0.5)
    }
}

extension EditorLayoutTests {
    func testNativeViewportTransformInverseAndStoredCoordinates() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Resize",contents:[PageContent()])
        let session=EditorSession(store:store,snapshot:note),controller=PageCanvasController(session:session)
        controller.loadViewIfNeeded()
        for size in [CGSize(width:375,height:667),CGSize(width:600,height:900),CGSize(width:1024,height:768),CGSize(width:1366,height:1024)] {
            controller.view.frame=CGRect(origin:.zero,size:size);controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
            let canonical=CGPoint(x:56,y:104)
            let display=controller.page.convert(canonical,to:controller.view),inverse=controller.view.convert(display,to:controller.page)
            XCTAssertEqual(inverse.x,canonical.x,accuracy:0.5);XCTAssertEqual(inverse.y,canonical.y,accuracy:0.5)
            XCTAssertEqual(session.activeContent,note.pages[0].content)
            session.largerReadingView=true;controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
            XCTAssertEqual(controller.page.transform.a,2*BookPresentation.pageScale(controller.view.bounds.size),accuracy:0.001)
            session.largerReadingView=false
        }
    }
    // A picture chosen while reading is moved in Select mode, and the larger reading view stays as large until it is let go.
    func testAPictureChosenWhileReadingKeepsTheLargerReadingView() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let session=EditorSession(store:store,snapshot:try await store.createNote(title:"Enlarged",contents:[PageContent()]))
        XCTAssertFalse(session.enlarged);session.largerReadingView=true;XCTAssertTrue(session.enlarged)
        try await session.setMode(.selecting);XCTAssertFalse(session.enlarged,"Select mode chosen by hand draws the whole page")
        try await session.setMode(.reading);session.chosenWhileReading=true;try await session.setMode(.selecting)
        XCTAssertTrue(session.enlarged,"A picture chosen while reading keeps the scale")
        try await session.setMode(.reading);XCTAssertFalse(session.chosenWhileReading,"Reading again ends the choice");XCTAssertTrue(session.enlarged)
        session.chosenWhileReading=true;try await session.setMode(.selecting);try await session.setMode(.typing)
        XCTAssertFalse(session.chosenWhileReading);XCTAssertFalse(session.enlarged,"Any other mode ends it too")
        // Another page, by any way there, hands the page back to reading.
        try await session.setMode(.reading);session.chosenWhileReading=true;try await session.setMode(.selecting)
        session.select(pageID:session.activePageID);XCTAssertEqual(session.mode,.reading);XCTAssertFalse(session.chosenWhileReading)
        // A note gone from the store ends the choice with Select mode.
        try await session.setMode(.reading);session.chosenWhileReading=true;try await session.setMode(.selecting)
        try await store.trash(noteID:session.snapshot.note.id);try await session.refresh()
        XCTAssertTrue(session.isUnavailable);XCTAssertEqual(session.mode,.reading);XCTAssertFalse(session.chosenWhileReading)
    }
}

extension EditorLayoutTests {
    func testTallFallbackInkIsReportedWithoutTruncatingUnicode() throws {
        let content=PageContent(),region=PageContent().template.writingRegions[0]
        var page=content;page.template.writingRegions=[region]
        var block=TextBlock(text:"A"+String(repeating:"\u{0301}",count:30),frame:region.frame)
        block.fontSize=36;block.writingRegionID=region.id;block.baselineIndex=0
        XCTAssertThrowsError(try TextBlockView.paginate(block:block,content:page,versions:[]))
        XCTAssertEqual(block.text.unicodeScalars.count,31)
    }
}

extension EditorLayoutTests {
    func testExplicitFontApplyPreservesNativeSelectedRange() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Selected text")];content.prepareForEditing()
        let note=try await store.createNote(title:"Selection",contents:[content]),session=EditorSession(store:store,snapshot:note)
        try await session.setMode(.typing)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        let field=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? TextBlockView }.first)
        field.selectedRange=NSRange(location:2,length:4)
        let preview=try session.preview(pageIDs:[session.activePageID]) { $0.textBlocks[0].fontSize=36 }
        try await session.apply(preview);controller.refresh()
        let changed=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? TextBlockView }.first)
        XCTAssertEqual(changed.selectedRange,NSRange(location:2,length:4))
    }
}

extension EditorLayoutTests {
    func testLegacyPositionedFrameDerivesStoredRegionWithoutMoving() throws {
        let content=PageContent(),frame=PageRect(x:100,y:120,width:200,height:200)
        let block=TextBlock(text:"Legacy positioned",frame:frame)
        let chunks=try TextBlockView.paginate(block:block,content:content,versions:[])
        XCTAssertEqual(chunks.first?.frame,frame);XCTAssertEqual(chunks.map(\.text).joined(),block.text)
        let native=TextBlockView(block:block,content:content,versions:[])
        XCTAssertEqual(native.canonicalBaselines().first,184)
    }
}

extension EditorLayoutTests {
    func testCompletePageRenderRejectsHiddenOverflow() throws {
        let content=PageContent(),region=content.template.writingRegions[0]
        var block=TextBlock(text:String(repeating:"Overflow\n",count:100),frame:region.frame)
        block.writingRegionID=region.id;block.baselineIndex=0
        let view=TextBlockView(block:block,content:content,versions:[])
        XCTAssertThrowsError(try view.validateVisibleContent())
        XCTAssertGreaterThan(try TextBlockView.paginate(block:block,content:content,versions:[]).count,1)
    }
}

extension EditorLayoutTests {
    // Found while taking the store pictures: the eleventh stroke of a sketch was missing. The canvas was switched off during the autosave that follows a stroke by half a second.
    func testThePenGoesOnWhileDraftsAreSaved() async throws {
        XCTAssertTrue(PageCanvasController.canvasTakesInk(mode:.drawing,busy:false,savingDrafts:false,locked:false))
        XCTAssertTrue(PageCanvasController.canvasTakesInk(mode:.drawing,busy:true,savingDrafts:true,locked:false),"Saving drafts leaves the page as it is")
        XCTAssertFalse(PageCanvasController.canvasTakesInk(mode:.drawing,busy:true,savingDrafts:false,locked:false),"Any other operation may change the page")
        XCTAssertFalse(PageCanvasController.canvasTakesInk(mode:.drawing,busy:true,savingDrafts:true,locked:true))
        XCTAssertFalse(PageCanvasController.canvasTakesInk(mode:.typing,busy:false,savingDrafts:false,locked:false))
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"a")]
        let note=try await store.createNote(title:"Ink and autosave",contents:[content]),session=EditorSession(store:store,snapshot:note)
        var seen:[[Bool]]=[]
        session.didCommit={_ in seen.append([session.busy,session.savingDrafts])}
        content.textBlocks[0].text="b";session.setDraft(content,pageID:note.pages[0].id)
        // The autosave follows half a second after the edit.
        let deadline=ContinuousClock.now.advanced(by:.seconds(5))
        while seen.isEmpty,ContinuousClock.now<deadline {try await Task.sleep(for:.milliseconds(50))}
        XCTAssertEqual(seen,[[true,true]],"The autosave lets the pen go on")
        // Clear, remove and insert save first and read the drafts right after; a stroke that ended in between would be missing from their undo step.
        content.textBlocks[0].text="c";session.setDraft(content,pageID:note.pages[0].id);try await session.flush()
        XCTAssertEqual(seen,[[true,true],[true,false]],"A save that another operation runs keeps the pen still")
        try await session.insert(contents:[PageContent()],after:note.pages[0].id)
        XCTAssertEqual(seen.last,[true,false],"Inserting a page is no autosave either")
        XCTAssertFalse(session.busy);XCTAssertFalse(session.savingDrafts)
    }
    func testNativeReconciliationPreservesExactUnicode() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"\u{e9}")]
        let note=try await store.createNote(title:"Native exact",contents:[content]),session=EditorSession(store:store,snapshot:note)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        content.textBlocks[0].text="e\u{301}";session.setDraft(content,pageID:note.pages[0].id);controller.refresh()
        let field=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? TextBlockView }.first)
        XCTAssertEqual(field.text.unicodeScalars.map(\.value),[0x65,0x301])
        try await session.flush();try await session.undo();controller.refresh()
        XCTAssertEqual(field.text.unicodeScalars.map(\.value),[0xe9])
        try await session.redo();controller.refresh()
        XCTAssertEqual(field.text.unicodeScalars.map(\.value),[0x65,0x301])
    }
}
extension EditorLayoutTests {
    // A corner grip scales a picture about the opposite corner and keeps its aspect, its least size and the page.
    func testAPictureFrameFromAViewIsStoredOnThePage() {
        // What a view hands back at the edges of the page: a hair below zero and a hair beyond the far edge.
        for rect in [CGRect(x:-5.7e-14,y:64,width:277.32,height:600),CGRect(x:442.68000000000006,y:400.00000000000006,width:277.32,height:600),CGRect(x:0,y:0,width:720.0000001,height:1000.0000001)] {
            let stored=PageCanvasController.storableImageFrame(rect)
            XCTAssertTrue(PageRect(x:stored.minX,y:stored.minY,width:stored.width,height:stored.height).isValid,"\(rect) is stored as \(stored)")
            XCTAssertEqual(stored.width,rect.width,accuracy:0.07);XCTAssertEqual(stored.minX,rect.minX,accuracy:0.07)
        }
    }
    func testACornerGripScalesThePictureInsideThePage() {
        let frame=CGRect(x:100,y:200,width:200,height:100)
        func near(_ a: CGRect,_ b: CGRect,_ message: String) { for (x,y) in [(a.minX,b.minX),(a.minY,b.minY),(a.width,b.width),(a.height,b.height)] {XCTAssertEqual(x,y,accuracy:0.001,"\(message): \(a) for \(b)")} }
        near(PageCanvasController.resizedImageFrame(frame,corner:3,by:CGPoint(x:200,y:100)),CGRect(x:100,y:200,width:400,height:200),"Bottom right grows away from the top left")
        near(PageCanvasController.resizedImageFrame(frame,corner:0,by:CGPoint(x:100,y:50)),CGRect(x:200,y:250,width:100,height:50),"Top left shrinks towards the bottom right")
        near(PageCanvasController.resizedImageFrame(frame,corner:3,by:CGPoint(x:0,y:-100)),CGRect(x:100,y:200,width:160,height:80),"A slip across the diagonal counts only along it")
        near(PageCanvasController.resizedImageFrame(frame,corner:3,by:CGPoint(x:2000,y:0)),CGRect(x:100,y:200,width:620,height:310),"The right edge of the page stops it")
        near(PageCanvasController.resizedImageFrame(frame,corner:1,by:CGPoint(x:0,y:-1000)),CGRect(x:100,y:0,width:600,height:300),"So does the top")
        near(PageCanvasController.resizedImageFrame(frame,corner:2,by:CGPoint(x:1000,y:-1000)),CGRect(x:260,y:200,width:40,height:20),"The short side stays 20 long")
        near(PageCanvasController.resizedImageFrame(CGRect(x:0,y:0,width:720,height:1000),corner:3,by:CGPoint(x:50,y:50)),CGRect(x:0,y:0,width:720,height:1000),"A picture as large as the page stays so")
    }
    // A corner of a tilted picture lies on a side of its frame. Pulled, the frame grows around the true corner opposite, which stays where it is.
    func testACornerGripOfATiltedPictureScalesItAroundTheOppositeCorner() {
        func near(_ a: CGRect,_ b: CGRect,_ message: String) { for (x,y) in [(a.minX,b.minX),(a.minY,b.minY),(a.width,b.width),(a.height,b.height)] {XCTAssertEqual(x,y,accuracy:0.001,"\(message): \(a) for \(b)")} }
        // A square at 45 degrees, its corners in the middle of each side.
        let frame=CGRect(x:200,y:300,width:200,height:200),square=[CGPoint(x:0.5,y:0),CGPoint(x:1,y:0.5),CGPoint(x:0,y:0.5),CGPoint(x:0.5,y:1)]
        near(PageCanvasController.resizedImageFrame(frame,corner:0,by:CGPoint(x:0,y:-100),quad:square),CGRect(x:150,y:200,width:300,height:300),"The top corner pulled up grows it around the bottom one at 300,500")
        near(PageCanvasController.resizedImageFrame(frame,corner:0,by:CGPoint(x:100,y:0),quad:square),frame,"A pull across its diagonal leaves it")
        near(PageCanvasController.resizedImageFrame(frame,corner:0,by:CGPoint(x:0,y:-1000),quad:square),CGRect(x:50,y:0,width:500,height:500),"The top of the page stops it")
        near(PageCanvasController.resizedImageFrame(frame,corner:0,by:CGPoint(x:0,y:1000),quad:square),CGRect(x:290,y:480,width:20,height:20),"The frame stays 20 long")
        // At the left edge of the page the left corner, worked out by sine and cosine, lies a hair inside the frame and still leaves room to grow.
        let edge=PageCanvasController.resizedImageFrame(CGRect(x:0,y:300,width:200,height:200),corner:1,by:CGPoint(x:100,y:0),quad:[CGPoint(x:0.5,y:0),CGPoint(x:1,y:0.5),CGPoint(x:1e-13,y:0.5),CGPoint(x:0.5,y:1)])
        XCTAssertEqual(edge.width,300,accuracy:0.001);XCTAssertEqual(edge.minX,0,accuracy:0.001);XCTAssertEqual(edge.midY,400,accuracy:0.001)
        // A quarter-turned picture inside a shadow of 24: the top left of the original stands at the top right, and the corner opposite stays.
        let shadowed=CGRect(x:100,y:100,width:248,height:348),quarter=[CGPoint(x:224,y:24),CGPoint(x:224,y:324),CGPoint(x:24,y:24),CGPoint(x:24,y:324)].map { CGPoint(x:$0.x/248,y:$0.y/348) }
        let grown=PageCanvasController.resizedImageFrame(shadowed,corner:0,by:CGPoint(x:50,y:-50),quad:quarter)
        XCTAssertGreaterThan(grown.width,shadowed.width+20);XCTAssertEqual(grown.width/grown.height,shadowed.width/shadowed.height,accuracy:0.001)
        XCTAssertEqual(grown.minX+quarter[3].x*grown.width,124,accuracy:0.001);XCTAssertEqual(grown.minY+quarter[3].y*grown.height,424,accuracy:0.001)
        // While a turn is baked the box shown can stick out over the top of the page. A finger on the grip neither shrinks the picture nor mirrors it; it still shrinks when pulled in.
        near(PageCanvasController.resizedImageFrame(CGRect(x:100,y:-50,width:200,height:200),corner:1,by:CGPoint(x:1,y:0),quad:square),CGRect(x:100,y:-50,width:200,height:200),"The anchor on the page keeps the size")
        near(PageCanvasController.resizedImageFrame(CGRect(x:100,y:-150,width:200,height:200),corner:1,by:CGPoint(x:1,y:0),quad:square),CGRect(x:100,y:-150,width:200,height:200),"So does one above the page")
        near(PageCanvasController.resizedImageFrame(CGRect(x:100,y:-50,width:200,height:200),corner:1,by:CGPoint(x:-100,y:0),quad:square),CGRect(x:100,y:0,width:100,height:100),"Pulled in it shrinks around the left corner")
    }
    // A thumb rests on the top left dot and lifts; the index finger on the bottom right dot pulls. The pull counts from the index finger's dot.
    func testAPullCountsFromWhereItsOwnFingerCameDown() {
        let thumb=(at:CGPoint(x:40,y:40),down:CGPoint(x:40,y:40)),index=(at:CGPoint(x:112,y:110),down:CGPoint(x:100,y:100))
        XCTAssertEqual(PageCanvasController.down(of:CGPoint(x:112,y:110),among:[thumb,index]),CGPoint(x:100,y:100))
        XCTAssertEqual(PageCanvasController.down(of:CGPoint(x:44,y:36),among:[index,thumb]),CGPoint(x:40,y:40),"The thumb's own pull counts from the thumb")
        XCTAssertNil(PageCanvasController.down(of:.zero,among:[]))
    }
    // A pinch scales a picture about its top left corner, from the frame it had when the pinch began.
    func testAPinchScalesThePictureInsideThePage() {
        let frame=CGRect(x:100,y:200,width:200,height:100)
        XCTAssertEqual(PageCanvasController.pinchedImageFrame(frame,scale:0.8),CGRect(x:100,y:200,width:160,height:80))
        XCTAssertEqual(PageCanvasController.pinchedImageFrame(frame,scale:2),CGRect(x:100,y:200,width:400,height:200))
        XCTAssertEqual(PageCanvasController.pinchedImageFrame(frame,scale:10),CGRect(x:100,y:200,width:620,height:310),"The right edge of the page stops it")
        XCTAssertEqual(PageCanvasController.pinchedImageFrame(frame,scale:0.01),CGRect(x:100,y:200,width:40,height:20),"The short side stays 20 long")
    }
    // Feedback on Build 29: a pinch on a chosen picture moved it. A finger near a corner came down on the grip, and the picture saw only the other one.
    func testTwoFingersOnAPictureChooseItForThePinch() {
        let below=UUID(),above=UUID(),apart=UUID()
        let pictures=[(id:below,frame:CGRect(x:100,y:100,width:400,height:300),zIndex:0),(id:above,frame:CGRect(x:150,y:150,width:200,height:150),zIndex:1),(id:apart,frame:CGRect(x:100,y:600,width:200,height:200),zIndex:2)]
        XCTAssertEqual(PageCanvasController.pinchedPicture([CGPoint(x:108,y:107),CGPoint(x:492,y:393)],among:pictures,chosen:below),below,"Fingers in the corners of a picture pinch it")
        XCTAssertEqual(PageCanvasController.pinchedPicture([CGPoint(x:160,y:160),CGPoint(x:340,y:290)],among:pictures,chosen:nil),above,"Over two pictures the one on top")
        XCTAssertEqual(PageCanvasController.pinchedPicture([CGPoint(x:160,y:160),CGPoint(x:340,y:290)],among:pictures,chosen:below),below,"unless the one below is chosen")
        XCTAssertNil(PageCanvasController.pinchedPicture([CGPoint(x:160,y:160),CGPoint(x:150,y:700)],among:pictures,chosen:below),"Fingers on two pictures pinch neither")
        XCTAssertNil(PageCanvasController.pinchedPicture([CGPoint(x:160,y:160),CGPoint(x:600,y:500)],among:pictures,chosen:below),"nor one on the paper")
        XCTAssertNil(PageCanvasController.pinchedPicture([CGPoint(x:160,y:160)],among:pictures,chosen:below),"One finger pinches nothing")
    }
    // Build 29 again in Build 31: a grip lies mostly outside its corner, and a finger there left the picture moving under the pinch.
    func testAFingerOnAGripOfTheChosenPictureIsOnItForThePinch() {
        let chosen=UUID(),frame=CGRect(x:100,y:100,width:200,height:150),pictures=[(id:chosen,frame:frame,zIndex:0)]
        let handles=ImageHandles(frame:CGRect(x:0,y:0,width:466,height:678));handles.picture=frame;handles.turnable=true
        func grip(_ point: CGPoint) -> Bool { handles.corner(at:point) != nil || handles.turns(at:point) }
        let outside=CGPoint(x:90,y:90),inside=CGPoint(x:280,y:230)
        XCTAssertEqual(handles.corner(at:outside),0,"10 points outside the top left corner the grip takes the finger")
        XCTAssertNil(PageCanvasController.pinchedPicture([outside,inside],among:pictures,chosen:chosen),"By the frame alone it lies on no picture")
        XCTAssertEqual(PageCanvasController.pinchedPicture([outside,inside],among:pictures,chosen:chosen,grip:grip),chosen,"On the grip it lies on the chosen picture")
        XCTAssertEqual(PageCanvasController.pinchedPicture([CGPoint(x:200,y:60),inside],among:pictures,chosen:chosen,grip:grip),chosen,"So does a finger on the turning grip")
        XCTAssertNil(PageCanvasController.pinchedPicture([outside,inside],among:pictures,chosen:UUID(),grip:grip),"The grips of a chosen block lie on no picture")
        XCTAssertNil(PageCanvasController.pinchedPicture([outside,CGPoint(x:400,y:500)],among:pictures,chosen:chosen,grip:grip),"nor does a pinch with the other finger on the paper")
    }
    // A finger on a block or the date over a picture lies on the block, and the picture below is not pinched.
    func testAFingerOnABlockOverAPictureIsNotOnThePicture() {
        let id=UUID(),pictures=[(id:id,frame:CGRect(x:100,y:100,width:400,height:300),zIndex:0)],date=CGRect(x:100,y:100,width:300,height:30)
        func block(_ point: CGPoint) -> Bool { date.contains(point) }
        XCTAssertNil(PageCanvasController.pinchedPicture([CGPoint(x:150,y:110),CGPoint(x:450,y:350)],among:pictures,chosen:id,block:block))
        XCTAssertEqual(PageCanvasController.pinchedPicture([CGPoint(x:150,y:150),CGPoint(x:450,y:350)],among:pictures,chosen:id,block:block),id,"Below the date the picture takes both fingers")
    }
    // A pinch joins a drag of the picture where the drag shows it. A pull on a grip, which the pinch cancels, puts the picture back where it is stored.
    func testAPinchScalesAPictureFromWhereItsDragShowsIt() {
        let stored=CGRect(x:100,y:100,width:200,height:150),shown=CGRect(x:160,y:90,width:200,height:150)
        XCTAssertEqual(PageCanvasController.pinchStartFrame(stored:stored,shown:shown,dragged:true,pulled:false),shown)
        XCTAssertEqual(PageCanvasController.pinchStartFrame(stored:stored,shown:shown,dragged:false,pulled:false),stored)
        XCTAssertEqual(PageCanvasController.pinchStartFrame(stored:stored,shown:shown,dragged:true,pulled:true),stored)
        XCTAssertEqual(PageCanvasController.pinchStartFrame(stored:stored,shown:shown,dragged:false,pulled:true),stored)
    }
    // The pinch ends the drags and held fingers of every picture, also of one lying on top of the pinched one, and of the grips. Taps stay.
    func testAPinchOnAPictureEndsTheDragsOfEveryPicture() {
        let pictures=[UIView(),UIView()],handles=ImageHandles(frame:.zero)
        for picture in pictures { [UIPanGestureRecognizer(),UITapGestureRecognizer(),UILongPressGestureRecognizer()].forEach(picture.addGestureRecognizer) }
        handles.addGestureRecognizer(UIPanGestureRecognizer())
        let drags=PageCanvasController.drags(on:pictures+[handles])
        XCTAssertEqual(drags.count,5);XCTAssertFalse(drags.contains { $0 is UITapGestureRecognizer })
        XCTAssertTrue(pictures.allSatisfy { picture in drags.contains { $0.view === picture && $0 is UIPanGestureRecognizer } && drags.contains { $0.view === picture && $0 is UILongPressGestureRecognizer } })
    }
    // A drag counts from where the picture lay when it began, so a finger that went past the edge of the page and comes back has the picture under it again.
    func testAPictureMovesByTheWholeDragAndStaysOnThePage() {
        let frame=CGRect(x:100,y:200,width:200,height:100)
        XCTAssertEqual(PageCanvasController.movedImageFrame(frame,by:CGPoint(x:50,y:-30)),CGRect(x:150,y:170,width:200,height:100))
        XCTAssertEqual(PageCanvasController.movedImageFrame(frame,by:CGPoint(x:-300,y:0)).minX,0,"Past the left edge the picture stops at it")
        XCTAssertEqual(PageCanvasController.movedImageFrame(frame,by:CGPoint(x:-50,y:0)).minX,50,"and on the way back it lies where the finger is, not at the edge")
        XCTAssertEqual(PageCanvasController.movedImageFrame(frame,by:CGPoint(x:2000,y:2000)),CGRect(x:520,y:900,width:200,height:100),"The right and lower edges stop it too")
    }
    // At the display edge a grip moves in; inside a small picture it still leaves the middle to the move.
    func testAGripAtTheDisplayEdgeLeavesASmallPictureItsMiddle() {
        let handles=ImageHandles(frame:CGRect(x:0,y:0,width:466,height:678));handles.picture=CGRect(x:0,y:100,width:80,height:60)
        XCTAssertNil(handles.corner(at:CGPoint(x:35,y:105)),"Inside the small picture, beyond a quarter of its width, the finger moves it")
        XCTAssertEqual(handles.corner(at:CGPoint(x:10,y:104)),0,"Close to its corner the grip takes it")
        XCTAssertEqual(handles.corner(at:CGPoint(x:10,y:95)),0,"and outside the picture as before")
        handles.picture=CGRect(x:0,y:100,width:300,height:200)
        XCTAssertEqual(handles.corner(at:CGPoint(x:35,y:105)),0,"A large picture keeps the whole grip")
        // A freshly imported picture lies at the top of the outer Duo display, with no room above it for the turning grip.
        handles.turnable=true;handles.picture=CGRect(x:0,y:41,width:80,height:60)
        XCTAssertFalse(handles.turns(at:CGPoint(x:40,y:71)),"The middle of a small picture at the top moves it")
        XCTAssertTrue(handles.turns(at:CGPoint(x:40,y:141)),"Its turning grip lies below it")
        handles.picture=CGRect(x:0,y:100,width:80,height:60)
        XCTAssertTrue(handles.turns(at:CGPoint(x:40,y:60)),"and above it where there is room")
        handles.picture=CGRect(x:0,y:20,width:466,height:640)
        XCTAssertTrue(handles.turns(at:CGPoint(x:233,y:60)),"A picture that fills the display keeps the grip inside")
    }
    // Feedback from the Duo, Build 27: grips only where a pull does something. A block changes its width only and has a grip in the middle of each side.
    func testABlockHasGripsOnlyAtItsSidesAndEveryGripShownCanBeTaken() {
        let handles=ImageHandles(frame:CGRect(x:0,y:0,width:414,height:600));handles.block=true;handles.picture=CGRect(x:100,y:200,width:200,height:30)
        XCTAssertEqual(handles.grips.map { $0.index },[0,1]);XCTAssertEqual(handles.grips.map { $0.point },[CGPoint(x:100,y:215),CGPoint(x:300,y:215)])
        XCTAssertEqual(handles.corner(at:CGPoint(x:86,y:215)),0,"the left edge");XCTAssertEqual(handles.corner(at:CGPoint(x:314,y:215)),1,"the right edge")
        XCTAssertNil(handles.corner(at:CGPoint(x:314,y:186)),"no grip at the old upper right corner");XCTAssertNil(handles.corner(at:CGPoint(x:86,y:244)),"nor at the lower left one")
        XCTAssertNil(handles.corner(at:CGPoint(x:200,y:215)),"the middle moves the block");XCTAssertEqual(handles.corner(at:CGPoint(x:105,y:205)),0,"near its edge the grip takes it, at any height")
        // As wide as the page on the outer display: both edges lie beyond the display and their grips move in.
        handles.picture=CGRect(x:-20,y:200,width:454,height:30)
        XCTAssertEqual(handles.corner(at:CGPoint(x:22,y:215)),0);XCTAssertEqual(handles.corner(at:CGPoint(x:392,y:215)),1)
        // On a zoomed page an edge far outside has no grip, so none lies unseen at the display edge.
        handles.picture=CGRect(x:-300,y:200,width:600,height:30)
        XCTAssertEqual(handles.grips.map { $0.index },[1]);XCTAssertNil(handles.corner(at:CGPoint(x:22,y:215)))
        // A picture keeps its four corners, each taken where it is shown; a corner off a zoomed page has none.
        handles.block=false;handles.picture=CGRect(x:100,y:200,width:200,height:150)
        XCTAssertEqual(handles.grips.map { $0.index },[0,1,2,3])
        for grip in handles.grips { XCTAssertEqual(handles.corner(at:grip.centre),grip.index,"\(grip.point)") }
        handles.picture=CGRect(x:-300,y:150,width:600,height:400)
        XCTAssertEqual(handles.grips.map { $0.index },[1,3])
    }
    // Wish on Build 37: the grips of a tilted picture stand on its own corners, not on those of the box around it. Each dot lies inside its target, and the turning grip stays clear of them.
    func testATiltedPictureHasItsGripsOnItsOwnCorners() {
        let handles=ImageHandles(frame:CGRect(x:0,y:0,width:466,height:678));handles.turnable=true
        func tilt(_ size: CGSize,_ angle: Int,pad: Double=0) { let box=PictureRotation.bounds(size,degrees:Double(angle)/1000);handles.picture=CGRect(x:100,y:200,width:box.width+2*pad,height:box.height+2*pad);handles.quad=PictureRotation.corners(in:handles.picture!,size:size,angle:angle,pad:pad) }
        // A square at 45 degrees: the grip on its top corner stands 14 straight up, its middle and the corners of its box move it.
        tilt(CGSize(width:100,height:100),45_000)
        let top=handles.quad![0]
        XCTAssertEqual(handles.grips.map { $0.index },[0,1,2,3]);XCTAssertEqual(handles.grips.map { $0.point },handles.quad!)
        XCTAssertEqual(handles.grips[0].centre.x,top.x,accuracy:0.001);XCTAssertEqual(handles.grips[0].centre.y,top.y-14,accuracy:0.001)
        for grip in handles.grips { XCTAssertEqual(handles.corner(at:grip.centre),grip.index,"\(grip.point)") }
        let box=handles.picture!
        XCTAssertNil(handles.corner(at:CGPoint(x:box.minX-10,y:box.minY-10)),"10 outside a corner of the box no grip lies");XCTAssertNil(handles.corner(at:CGPoint(x:box.midX,y:box.midY)),"nor in the middle")
        // The turning grip stands 60 above the box, clear of every corner target, for the square at 45 and for 4:3 at 53 degrees.
        for (size,angle) in [(CGSize(width:100,height:100),45_000),(CGSize(width:120,height:90),53_000)] {
            tilt(size,angle)
            let turn=handles.turnGrip!
            XCTAssertEqual(turn.y,handles.picture!.minY-60,accuracy:0.001,"\(angle)");XCTAssertTrue(handles.turns(at:turn));XCTAssertNil(handles.corner(at:turn),"\(angle)")
            for grip in handles.grips { XCTAssertTrue(abs(grip.centre.x-turn.x)>44 || abs(grip.centre.y-turn.y)>44,"\(angle): \(grip.index) meets the turning grip") }
        }
        // At every angle each 16 point dot lies inside its 44 point target, as on an upright picture.
        for degrees in 5...85 {
            tilt(CGSize(width:150,height:100),degrees*1000)
            for grip in handles.grips { XCTAssertLessThanOrEqual(abs(grip.centre.x-grip.point.x)+8,22,"\(degrees): \(grip.index)");XCTAssertLessThanOrEqual(abs(grip.centre.y-grip.point.y)+8,22,"\(degrees): \(grip.index)") }
        }
        // Upright inside a shadow, and turned a quarter: the top left of the original stands at the top right, its grip out to the upper right, and the turning grip 40 above as today.
        tilt(CGSize(width:150,height:100),90_000,pad:24)
        let right=handles.grips[0]
        XCTAssertEqual(right.point.x,handles.picture!.maxX-24,accuracy:0.001);XCTAssertEqual(right.point.y,handles.picture!.minY+24,accuracy:0.001)
        XCTAssertEqual(right.centre.x,right.point.x+14,accuracy:0.001);XCTAssertEqual(right.centre.y,right.point.y-14,accuracy:0.001)
        for grip in handles.grips { XCTAssertEqual(handles.corner(at:grip.centre),grip.index,"\(grip.point)") }
        XCTAssertEqual(handles.turnGrip!.y,handles.picture!.minY-40,accuracy:0.001)
        handles.quad=nil;XCTAssertEqual(handles.grips[0].point,handles.picture!.origin,"Without corners of its own the grips stand on the box")
    }
    // While reading a tap reaches a small picture only, never a PDF page; once reading chose one, no other picture takes a finger.
    func testOnlyTheChosenPictureTakesAFingerAfterReading() {
        let small=PageRect(x:56,y:64,width:200,height:150),slide=PageRect(x:48,y:64,width:624,height:468),sheet=PageRect(x:0,y:0,width:707,height:1000)
        XCTAssertTrue(PageCanvasController.pictureTakesTouch(mode:.reading,frame:small,selected:false,chosenWhileReading:false))
        for page in [slide,sheet] { XCTAssertFalse(PageCanvasController.pictureTakesTouch(mode:.reading,frame:page,selected:false,chosenWhileReading:false),"\(page)") }
        XCTAssertTrue(PageCanvasController.pictureTakesTouch(mode:.selecting,frame:slide,selected:false,chosenWhileReading:false),"Select mode chooses any picture")
        XCTAssertTrue(PageCanvasController.pictureTakesTouch(mode:.selecting,frame:small,selected:true,chosenWhileReading:true))
        XCTAssertFalse(PageCanvasController.pictureTakesTouch(mode:.selecting,frame:slide,selected:false,chosenWhileReading:true),"The PDF page beside the chosen picture stays put")
        XCTAssertFalse(PageCanvasController.pictureTakesTouch(mode:.typing,frame:small,selected:true,chosenWhileReading:false))
    }
}
extension EditorLayoutTests {
    // A moved block lands on the nearest free line of the region nearest to where it was let go, keeps its width where it fits and cuts the block above short.
    func testAMovedBlockTakesTheNearestFreeLineInItsRegion() {
        var content=PageContent();content.prepareForEditing();let region=content.template.writingRegions[0]
        var above=TextBlock(text:"Two\nlines",frame:region.frame);above.writingRegionID=region.id;above.baselineIndex=0
        content.textBlocks=[above]
        // The text of the block above reaches down to its second baseline.
        let written: (TextBlock)->Double={ $0.id == above.id ? 144 : $0.frame.y }
        func place(_ point: CGPoint,width: Double,in page: PageContent) -> (PageCanvasController.BlockPlace?,PageContent) {
            var copy=page;let place=PageCanvasController.blockPlace(at:point,width:width,in:&copy,written:written);return (place,copy)
        }
        var (result,changed)=place(CGPoint(x:56,y:66),width:608,in:content)
        XCTAssertEqual(result,.line(.init(x:56,y:144,width:608,height:792),region:region.id,index:2),"The two written lines are taken; the next one is free")
        XCTAssertEqual(changed.textBlocks[0].frame.height,80,"The block above now ends where the moved one begins")
        // Beside a narrow block the first line is free, and the block keeps its width.
        var narrow=content;narrow.textBlocks[0].frame.width=200
        (result,changed)=place(CGPoint(x:300,y:66),width:300,in:narrow)
        XCTAssertEqual(result,.line(.init(x:300,y:64,width:300,height:872),region:region.id,index:0))
        XCTAssertEqual(changed.textBlocks[0].frame.height,872,"A block whose text reaches down beside it keeps its height")
        (result,_)=place(CGPoint(x:100,y:66),width:300,in:narrow)
        XCTAssertEqual(result,.line(.init(x:100,y:144,width:300,height:792),region:region.id,index:2),"Over the narrow block it goes below its text")
        // Let go far outside the region: the nearest line of the nearest region, inside its edges.
        (result,_)=place(CGPoint(x:-100,y:2000),width:200,in:content)
        XCTAssertEqual(result,.line(.init(x:56,y:864,width:200,height:72),region:region.id,index:20))
        // A block written to the right cuts the width to its left edge.
        var right=TextBlock(text:"Right",frame:.init(x:400,y:64,width:264,height:872));right.writingRegionID=region.id;right.baselineIndex=0
        var beside=content;beside.textBlocks=[right]
        let reach: (TextBlock)->Double={ $0.frame.y+40 }
        var copy=beside
        XCTAssertEqual(PageCanvasController.blockPlace(at:CGPoint(x:100,y:64),width:500,in:&copy,written:reach),.line(.init(x:100,y:64,width:300,height:872),region:region.id,index:0))
        // A block that needs more room than the nearest free line leaves takes the nearest line where it fits, and none where no line fits.
        var copy2=content
        XCTAssertEqual(PageCanvasController.blockPlace(at:CGPoint(x:56,y:866),width:608,in:&copy2,written:written,fits: { if case .line(let frame,_,_)=$0 { frame.height>=400 } else { false } }),.line(.init(x:56,y:504,width:608,height:432),region:region.id,index:11))
        XCTAssertNil(PageCanvasController.blockPlace(at:CGPoint(x:56,y:866),width:608,in:&copy2,written:written,fits: { _ in false }))
        // No free line where the whole region is written on.
        var full=content;full.textBlocks[0].frame.width=608
        XCTAssertNil(PageCanvasController.blockPlace(at:CGPoint(x:56,y:66),width:608,in:&full,written:{ _ in 2000 }))
    }
    func testABlockGripChangesOnlyTheWidthInsideTheRegion() {
        let frame=CGRect(x:100,y:64,width:300,height:872),region=CGRect(x:56,y:64,width:608,height:872)
        XCTAssertEqual(PageCanvasController.resizedBlockFrame(frame,corner:1,by:100,within:region),CGRect(x:100,y:64,width:400,height:872))
        XCTAssertEqual(PageCanvasController.resizedBlockFrame(frame,corner:3,by:1000,within:region),CGRect(x:100,y:64,width:564,height:872),"The right edge of the region stops it")
        XCTAssertEqual(PageCanvasController.resizedBlockFrame(frame,corner:1,by:-500,within:region),CGRect(x:100,y:64,width:60,height:872),"A block stays 60 wide")
        XCTAssertEqual(PageCanvasController.resizedBlockFrame(frame,corner:0,by:-100,within:region),CGRect(x:56,y:64,width:344,height:872),"The left edge of the region stops the left grip")
        XCTAssertEqual(PageCanvasController.resizedBlockFrame(frame,corner:2,by:500,within:region),CGRect(x:340,y:64,width:60,height:872),"The right edge stays where the left grip pulls")
    }
    // A moved block keeps its width, so a picture anywhere across it keeps it off the lines beside the picture.
    func testAMovedBlockStaysOffAPictureAcrossItsWidth() {
        var content=PageContent();content.prepareForEditing();let region=content.template.writingRegions[0]
        content.images=[ImageElement(frame:.init(x:300,y:64,width:200,height:150),assetHash:String(repeating:"a",count:64),altText:"")]
        func line(_ width: Double) -> Int? { var copy=content;if case .line(_,_,let index)?=PageCanvasController.blockPlace(at:CGPoint(x:56,y:66),width:width,in:&copy,written:{ $0.frame.y }) { return index };return nil }
        XCTAssertEqual(line(200),0,"A block that ends before the picture stays on its line")
        XCTAssertEqual(line(400),region.baselines.firstIndex { $0>=214+PageCanvasController.lineHeadroom },"A block reaching across the picture goes below it")
        // A PDF page leaves no line free: the date over it moves to another line, and its grip keeps it on its own.
        content.images=[ImageElement(frame:.init(x:48,y:0,width:624,height:1000),assetHash:String(repeating:"a",count:64),altText:"")];XCTAssertTrue(EditorSession.pictured(content))
        var copy=content
        XCTAssertEqual(PageCanvasController.blockPlace(at:CGPoint(x:56,y:186),width:300,in:&copy,written:{ $0.frame.y }),.line(.init(x:56,y:184,width:300,height:752),region:region.id,index:3),"The date moves three lines down")
        copy=content
        XCTAssertEqual(PageCanvasController.blockPlace(at:CGPoint(x:56,y:64),width:200,in:&copy,written:{ $0.frame.y }),.line(.init(x:56,y:64,width:200,height:872),region:region.id,index:0),"and its grip makes it narrower on its line")
    }
    // A move lands only where the whole block fits: let go a line above another block or near the foot, it takes the nearest line where it does; in a one-line field it snaps back.
    // Each move is one step of undo at once. A grip keeps the line, and what no longer fits in the new width goes to a new page while the reader stays.
    func testAMoveThatDoesNotFitSnapsBackAndAGripSendsTheRestToTheNextPage() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.prepareForEditing()
        let field=WritingRegion(frame:.init(x:56,y:64,width:608,height:40),baselines:[96]),body=WritingRegion(frame:.init(x:56,y:120,width:608,height:816),baselines:stride(from:160.0,through:904,by:40).map { $0 })
        content.template.writingRegions=[field,body]
        func top(_ line: Int) -> Double { 120+40*Double(line) }
        var block=TextBlock(text:(1...6).map { "Line \($0)" }.joined(separator:"\n"),frame:.init(x:56,y:120,width:608,height:400));block.fontSize=30;block.writingRegionID=body.id;block.baselineIndex=0
        var below=TextBlock(text:"Below",frame:.init(x:56,y:top(10),width:608,height:936-top(10)));below.writingRegionID=body.id;below.baselineIndex=10
        content.textBlocks=[block,below]
        let note=try await store.createNote(title:"Move",contents:[content]),pageID=note.pages[0].id
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();try await session.setMode(.selecting);session.selectedElementID=block.id
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:820,height:1180))
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        func view() throws -> TextBlockView { try XCTUnwrap(controller.page.subviews.compactMap { $0 as? TextBlockView }.first { $0.blockID == block.id }) }
        func moved() throws -> TextBlock { try XCTUnwrap(session.activeContent.textBlocks.first { $0.id == block.id }) }
        let saved=session.activeContent
        XCTAssertFalse(controller.placeBlock(block.id,at:CGPoint(x:56,y:70),width:608),"Six lines do not fit in the one-line field")
        XCTAssertEqual(session.activeContent,saved);XCTAssertEqual(session.saveState,.saved)
        // In Select mode a block is an object: its words cannot be selected, and words left selected from Typing mode let go of the drag.
        let pan=try XCTUnwrap(view().gestureRecognizers?.first { $0.name == "block.move" })
        XCTAssertFalse(try view().isSelectable)
        try await session.setMode(.typing);controller.refresh();XCTAssertTrue(try view().isSelectable)
        try view().selectedRange=NSRange(location:0,length:4);try await session.setMode(.selecting);controller.refresh()
        XCTAssertEqual(try view().selectedRange.length,0);XCTAssertTrue(controller.gestureRecognizerShouldBegin(pan))
        // A held finger takes a block nobody chose; a drag does not.
        let hold=try XCTUnwrap(view().gestureRecognizers?.first { $0 is UILongPressGestureRecognizer && $0.name == "block.move" })
        session.selectedElementID=nil;XCTAssertTrue(controller.gestureRecognizerShouldBegin(hold));XCTAssertFalse(controller.gestureRecognizerShouldBegin(pan))
        session.selectedElementID=block.id
        // Where the whole block fits it lands, and the move is saved before the autosave would take the next move into the same step.
        func savedSoon() async throws -> Bool { for _ in 0..<45 where session.saveState != .saved { try await Task.sleep(for:.milliseconds(10)) };return session.saveState == .saved }
        XCTAssertTrue(controller.placeBlock(block.id,at:CGPoint(x:200,y:top(2)+7),width:300))
        XCTAssertEqual(try moved().frame,.init(x:200,y:top(2),width:300,height:top(10)-top(2)));XCTAssertEqual(try moved().baselineIndex,2)
        let first=try await savedSoon();XCTAssertTrue(first,"The move is saved at once")
        XCTAssertTrue(controller.placeBlock(block.id,at:CGPoint(x:200,y:top(3)+7),width:300));let second=try await savedSoon();XCTAssertTrue(second)
        XCTAssertEqual(session.snapshot.pages.count,1)
        try await session.undo();XCTAssertEqual(try moved().baselineIndex,2,"One undo takes back one move")
        try await session.undo();XCTAssertEqual(session.snapshot.pages.map(\.content),note.pages.map(\.content))
        for (point,line) in [(CGPoint(x:56,y:top(9)+7),11),(CGPoint(x:56,y:top(17)+7),13)] {
            controller.refresh()
            XCTAssertTrue(controller.placeBlock(block.id,at:point,width:608));XCTAssertEqual(try moved().baselineIndex,line,"\(point)")
            let landed=try await savedSoon();XCTAssertTrue(landed);try await session.undo()
        }
        XCTAssertEqual(session.snapshot.pages.map(\.content),note.pages.map(\.content))
        controller.refresh()
        XCTAssertFalse(controller.placeBlock(block.id,at:CGPoint(x:56,y:top(2)),width:300,resizing:true),"A grip never takes the block to another line")
        // A tap in Select mode can leave the block focused, with the caret and the selection where typing left them at its end.
        try view().becomeFirstResponder();try view().selectedRange=NSRange(location:(block.text as NSString).length,length:0)
        session.textSelection = .init(pageID:pageID,blockID:block.id,range:try view().selectedRange)
        XCTAssertTrue(controller.placeBlock(block.id,at:CGPoint(x:56,y:top(0)),width:60,resizing:true))
        try await session.flush()
        XCTAssertEqual(session.activePageID,pageID,"The reader stays on the page");XCTAssertEqual(session.selectedElementID,block.id)
        XCTAssertEqual(try moved().frame,.init(x:56,y:top(0),width:60,height:400))
        XCTAssertEqual(session.snapshot.pages.count,2,"What no longer fits in the narrow block goes to a new page")
        XCTAssertEqual(session.snapshot.pages.flatMap(\.content.textBlocks).filter { $0.id != below.id }.map(\.text).joined(),block.text)
        try await session.undo();XCTAssertEqual(session.snapshot.pages.map(\.content),note.pages.map(\.content))
        // VoiceOver moves the block a line down and makes it narrower, in the order left, right, up, down, wider, narrower; the names follow the language of the simulator.
        controller.refresh()
        func act(_ index: Int) throws {
            let actions=try view().accessibilityCustomActions ?? []
            XCTAssertEqual(actions.count,6);let action=try XCTUnwrap(actions.indices.contains(index) ? actions[index] : nil);XCTAssertTrue(action.actionHandler?(action) ?? false,action.name)
        }
        try act(3);XCTAssertEqual(try moved().baselineIndex,1)
        try act(5);XCTAssertEqual(try moved().frame.width,body.frame.width-40,accuracy:0.01);XCTAssertEqual(try moved().frame.x,body.frame.x)
        try await session.flush()
        // Outside Select mode nothing moves, and VoiceOver offers no moves that would fail.
        try await session.setMode(.reading);controller.refresh()
        XCTAssertFalse(controller.placeBlock(block.id,at:CGPoint(x:200,y:top(4)),width:300));XCTAssertNil(try view().accessibilityCustomActions)
        // A page frozen while a change to it is applied takes no move.
        try await session.setMode(.selecting);controller.refresh()
        let preview=try session.preview(pageIDs:[pageID],transform:{ _ in })
        let applying=Task { try await session.apply(preview) };await Task.yield()
        XCTAssertTrue(session.frozenPageIDs.contains(pageID))
        XCTAssertFalse(controller.placeBlock(block.id,at:CGPoint(x:200,y:top(4)+7),width:300),"A frozen page takes no move")
        try await applying.value
    }
    // A picture chosen while reading leaves the text to the reader: a tap on a block lets the picture go and returns to reading, and no block moves meanwhile.
    func testATapOnTextAfterAPictureChosenWhileReadingReturnsToReading() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let picture=try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:40,height:30)).image { UIColor.red.setFill();$0.fill(CGRect(x:0,y:0,width:40,height:30)) }.pngData())
        let imported=try await ImageImportService(assets:store.assets).importData(picture)
        var content=PageContent();content.prepareForEditing();let region=content.template.writingRegions[0]
        var image=ImageElement(frame:.init(x:56,y:600,width:200,height:150),assetHash:imported.assetHash,altText:"");image.previewAssetHash=imported.previewAssetHash
        var block=TextBlock(text:"Read me",frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0
        content.textBlocks=[block];content.images=[image]
        let note=try await store.createNote(title:"Picture",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();try await session.setMode(.reading)
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:820,height:1180))
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        func until(_ check: () -> Bool) async throws { for _ in 0..<200 where !check() { try await Task.sleep(for:.milliseconds(10)) } }
        var photo: UIImageView? { controller.page.subviews.compactMap { $0 as? UIImageView }.first { $0.gestureRecognizers?.contains { $0 is UITapGestureRecognizer } == true } }
        try await until { photo != nil }
        let text=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? TextBlockView }.first)
        let tap=try XCTUnwrap(photo?.gestureRecognizers?.first { $0 is UITapGestureRecognizer && $0.isEnabled })
        controller.perform(Selector(("selectImage:")),with:tap)
        try await until { session.mode == .selecting };controller.refresh()
        XCTAssertEqual(session.mode,.selecting);XCTAssertEqual(session.selectedElementID,image.id)
        XCTAssertFalse(text.isSelectable,"Words cannot be selected while the picture is chosen")
        session.selectedElementID=block.id
        let pan=try XCTUnwrap(text.gestureRecognizers?.first { $0.name == "block.move" }),select=try XCTUnwrap(text.gestureRecognizers?.first { $0.name == "block.select" })
        XCTAssertFalse(controller.gestureRecognizerShouldBegin(pan),"A swipe over text never moves it while a picture chosen in reading is out")
        session.selectedElementID=image.id
        controller.perform(Selector(("selectBlock:")),with:select)
        XCTAssertNil(session.selectedElementID,"The tap on text lets the picture go")
        try await until { session.mode == .reading };XCTAssertEqual(session.mode,.reading,"and returns to reading")
    }
}

// Build 32 on the unfolded Duo: the bar of a chosen board broke "Tafel öffnen" and "Entfernen" into syllables down narrow pills. Whatever width the editor had before,
// a title the bar shows stands on one line and whole, and where titles do not fit the bar shows symbols a finger wide.
extension EditorLayoutTests {
    func testTheBarOfAChosenPictureNeverBreaksOrCutsATitle() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Bar",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        let format=UIGraphicsImageRendererFormat();format.scale=1
        try await session.importImage(UIGraphicsImageRenderer(size:CGSize(width:560,height:400),format:format).image { UIColor.systemTeal.setFill();$0.fill(CGRect(x:0,y:0,width:560,height:400)) }.pngData()!)
        try await session.insertBoard();try await session.closeBoard()
        try await session.setMode(.selecting)
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:413,height:600))
        window.rootViewController=controller;window.makeKeyAndVisible()
        let bar=try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        for picture in session.activeContent.images {
            session.selectedElementID=picture.id;controller.refresh()
            for (width,inset,large) in [(CGFloat(413),CGFloat(0),false),(220,0,false),(466,0,false),(413,60,false),(60,0,false),(413,0,false),(120,0,true),(413,0,true),(300,0,false),(951,0,false),(0,0,false),(413,0,false)] {
                window.frame=CGRect(x:0,y:0,width:width,height:600);controller.additionalSafeAreaInsets=UIEdgeInsets(top:0,left:inset,bottom:0,right:0)
                controller.traitOverrides.preferredContentSizeCategory=large ? .accessibilityLarge : .large
                // One layout pass, as a choice or a turn of the device brings: the bar must be right after it, not only after a second pass.
                controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
                if bar.isHidden { await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in controller.view.setNeedsLayout();controller.view.layoutIfNeeded();return !bar.isHidden },object:nil)],timeout:5) }
                bar.layoutIfNeeded();guard width>=200 else { continue }
                for case let button as UIButton in bar.arrangedSubviews where !button.isHidden {
                    let name="\(button.accessibilityIdentifier ?? "") at \(width)/\(inset)/\(large)"
                    XCTAssertGreaterThanOrEqual(button.bounds.width,43.5,"\(name): a finger wide \(button.bounds)")
                    guard let title=button.configuration?.title,let label=button.titleLabel else { continue }
                    let line=(title as NSString).size(withAttributes:[.font:label.font as Any])
                    XCTAssertLessThanOrEqual(label.bounds.height,line.height*1.5,"\(name): \(title) stands on one line, \(label.bounds)")
                    XCTAssertGreaterThanOrEqual(label.bounds.width+1,line.width,"\(name): \(title) stands whole, \(label.bounds) for \(line)")
                }
            }
        }
    }
}

// A picture with a look stored its original again at every resize. A pull now stores the frame alone while it stays within the band around the width the look was drawn for.
// VoiceOver's Larger grows a picture by a tenth: two steps stay within the band, the third leaves it and bakes.
extension EditorLayoutTests {
    func testAPullWithinTheBandKeepsTheFileOfAStyledPictureAndOnePastItBakes() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Pull",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        try await session.formatImage(try XCTUnwrap(session.activeContent.images.first).id,style:PictureStyle(shadow:.strong));try await session.setMode(.selecting)
        let styled=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertEqual(styled.frame.width,348)
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:820,height:1180))
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        var errors=[String]();controller.reportError={errors.append($0.localizedDescription)}
        func until(_ check: () -> Bool) async throws { for _ in 0..<500 where !check() { try await Task.sleep(for:.milliseconds(10)) } }
        try await until { session.loadedPageID == session.activePageID }
        let picture=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? PictureView }.first),bar=try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        let format=try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "editor.picture.format" })
        // The actions of a picture stand in the order select, left, right, up, down, larger, smaller, remove; the names follow the language of the simulator.
        func larger() throws {
            let actions=picture.accessibilityCustomActions ?? []
            XCTAssertEqual(actions.count,8);let action=try XCTUnwrap(actions.indices.contains(5) ? actions[5] : nil);XCTAssertTrue(action.actionHandler?(action) ?? false,action.name)
        }
        func now() throws -> ImageElement { try XCTUnwrap(session.activeContent.images.first) }
        try larger();try larger()
        XCTAssertEqual(try now().assetHash,styled.assetHash,"Two steps keep the file");XCTAssertEqual(try now().previewAssetHash,styled.previewAssetHash)
        XCTAssertEqual(try now().frame.width,348*1.21,accuracy:0.25,"and the frame alone grows");XCTAssertTrue(format.isEnabled,"No bake is under way")
        try larger()
        XCTAssertFalse(format.isEnabled,"At 1.331 times the width drawn for the look is baked anew")
        try await until { format.isEnabled }
        let baked=try now(),png=try await store.assets.read(hash:baked.assetHash)
        XCTAssertTrue(errors.isEmpty,"\(errors)");XCTAssertNotEqual(baked.assetHash,styled.assetHash,"The bake stored a new file")
        // The photo is as large as the three steps made it and its shadow has 24 points again.
        XCTAssertEqual(baked.frame.width,300*1.331+48,accuracy:0.5);XCTAssertEqual(PictureRotation.style(in:png)?.bw,baked.frame.width)
    }
    // While one picture is baked another cannot be stored at a new place. It followed the finger all the same and jumped back on release.
    func testNoOtherPictureFollowsTheFingerWhileOneIsBaked() async throws {
        final class Drag: UIPanGestureRecognizer { override func translation(in view: UIView?) -> CGPoint { CGPoint(x:40,y:0) } }
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Drag",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        for _ in 0..<2 { try await session.importImage(try BoardPNGTests.picture(width:300,height:200)) }
        var content=session.activeContent;content.images[1].frame.y=600;session.setDraft(content,pageID:session.activePageID);try await session.flush()
        try await session.setMode(.selecting);session.selectedElementID=content.images[0].id
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:820,height:1180))
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        func until(_ check: () -> Bool) async throws { for _ in 0..<500 where !check() { try await Task.sleep(for:.milliseconds(10)) } }
        try await until { session.loadedPageID == session.activePageID }
        let other=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? PictureView }.first { $0.frame.minY == 600 }),bar=try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        let rotate=try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "editor.picture.rotate" })
        let drag=Drag(target:nil,action:nil);other.addGestureRecognizer(drag)
        controller.perform(Selector(("rotatePicture")));XCTAssertFalse(rotate.isEnabled,"The first picture is being turned")
        controller.perform(Selector(("moveImage:")),with:drag)
        XCTAssertEqual(other.frame.minX,56,"The other stays");XCTAssertEqual(session.selectedElementID,content.images[1].id,"but can be chosen")
        try await until { rotate.isEnabled };XCTAssertTrue(rotate.isEnabled)
        controller.perform(Selector(("moveImage:")),with:drag)
        XCTAssertGreaterThan(other.frame.minX,56,"Once the turn is stored it moves again")
    }
    // A turn just stored shows as a transform over the old pixels until the page loads the new ones. The next bake took it off, and the picture stood unturned until that was stored.
    func testASecondTurnStartsFromTheOneThatShows() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Turn",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        try await session.setMode(.selecting);session.selectedElementID=session.activeContent.images.first?.id
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:820,height:1180))
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        func until(_ check: () -> Bool) async throws { for _ in 0..<500 where !check() { try await Task.sleep(for:.milliseconds(10)) } }
        try await until { session.loadedPageID == session.activePageID }
        let picture=try XCTUnwrap(controller.page.subviews.compactMap { $0 as? PictureView }.first),bar=try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UIStackView }.first)
        let rotate=try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? UIButton }.first { $0.accessibilityIdentifier == "editor.picture.rotate" })
        controller.perform(Selector(("rotatePicture")))
        XCTAssertEqual(picture.transform.b,1,accuracy:0.001,"A quarter turn shows at once");XCTAssertFalse(rotate.isEnabled)
        try await until { rotate.isEnabled && picture.transform.isIdentity };XCTAssertTrue(picture.transform.isIdentity,"The turned pixels are loaded")
        // Set by hand: the moment between the stored turn and its load is too short to meet here.
        picture.transform=CGAffineTransform(rotationAngle:.pi/2)
        controller.perform(Selector(("rotatePicture")))
        XCTAssertEqual(picture.transform.a,-1,accuracy:0.001,"The second quarter comes on top of the first")
        try await until { rotate.isEnabled && picture.transform.isIdentity };XCTAssertTrue(picture.transform.isIdentity)
    }
}
