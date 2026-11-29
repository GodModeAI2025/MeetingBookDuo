import XCTest
import CoreHaptics
import SwiftUI
import MeetingBookCore
@testable import MeetingBook

@MainActor final class BookCoverPresentationTests: XCTestCase {
    // On the folded Duo the hinge is reported only when the app comes back, a moment after the link that brought it. The book the link opened stays open; a fold made later shuts it as ever.
    func testAFoldReportedRightAfterALinkLeavesTheBookOpen() {
        let start=Date(timeIntervalSinceReferenceDate:0)
        let first=BookCoverPresentation();first.arrive(now:start)
        first.updateHinge(.closed,now:start.addingTimeInterval(0.4));XCTAssertTrue(first.isOpen,"The first report after a link shuts nothing")
        first.updateHinge(.fullyOpen,now:start.addingTimeInterval(60));first.updateHinge(.closed,now:start.addingTimeInterval(61));XCTAssertFalse(first.isOpen,"A fold made later shuts the book")
        let away=BookCoverPresentation(lastHinge:.fullyOpen);away.arrive(now:start)
        away.updateHinge(.closed,now:start.addingTimeInterval(0.4));XCTAssertTrue(away.isOpen,"Folded while the app was away, then a link")
        let tapped=BookCoverPresentation(lastHinge:.fullyOpen);tapped.open()
        tapped.updateHinge(.closed,now:start.addingTimeInterval(0.4));XCTAssertFalse(tapped.isOpen,"A tap on Open book holds nothing: a fold right after it shuts the book")
        let late=BookCoverPresentation(lastHinge:.fullyOpen);late.arrive(now:start)
        late.updateHinge(.closed,now:start.addingTimeInterval(5));XCTAssertFalse(late.isOpen,"After five seconds a fold is a fold")
    }
    func testColdStartAndSceneIndependence() {
        let first=BookCoverPresentation(),second=BookCoverPresentation()
        XCTAssertFalse(first.isOpen);first.open();XCTAssertTrue(first.isOpen);XCTAssertFalse(second.isOpen)
        first.close();XCTAssertFalse(first.isOpen)
    }
    func testSyntheticHingeTransitionsPreserveManualChoiceAndReattachment() {
        let model=BookCoverPresentation()
        model.updateHinge(.fullyOpen);XCTAssertTrue(model.isOpen)
        model.close()
        for state:BookCoverPresentation.HingeState? in [.fullyOpen,nil,.unknown,.fullyOpen] {model.updateHinge(state);XCTAssertFalse(model.isOpen)}
        model.updateHinge(.closed);model.open();model.updateHinge(.closed);XCTAssertTrue(model.isOpen)
        model.updateHinge(.partiallyOpen);XCTAssertTrue(model.isOpen)
        model.updateHinge(.closed);XCTAssertFalse(model.isOpen)
        model.updateHinge(.partiallyOpen);XCTAssertTrue(model.isOpen)
    }
    func testFlatteningAPartlyOpenDuoKeepsManualClose() {
        let model=BookCoverPresentation()
        model.updateHinge(.partiallyOpen);XCTAssertTrue(model.isOpen)
        model.close();model.updateHinge(.fullyOpen);XCTAssertFalse(model.isOpen);XCTAssertEqual(model.lastHinge,.fullyOpen)
        model.open();model.updateHinge(.partiallyOpen);XCTAssertTrue(model.isOpen)
        model.updateHinge(.closed);XCTAssertFalse(model.isOpen);model.updateHinge(.fullyOpen);XCTAssertTrue(model.isOpen)
    }
    func testUnknownAndLayoutDoNotOpenNotebook() {
        let model=BookCoverPresentation()
        model.updateHinge(nil);model.updateHinge(.unknown);XCTAssertFalse(model.isOpen)
        for width:CGFloat in [0,320,800,1400] {_ = CoverBandGeometry(size:CGSize(width:width,height:500),translation:100,contact:CGPoint(x:width*0.86+100,y:200))}
        XCTAssertFalse(model.isOpen)
    }
    func testBandBoundsAndReleaseThreshold() {
        let rest=CoverBandGeometry(size:CGSize(width:300,height:500),translation:0,contact:CGPoint(x:258,y:250))
        let short=CoverBandGeometry(size:CGSize(width:300,height:500),translation:10,contact:CGPoint(x:268,y:250))
        let full=CoverBandGeometry(size:CGSize(width:300,height:500),translation:120,contact:CGPoint(x:378,y:250))
        XCTAssertEqual(rest.pull,0);XCTAssertFalse(short.opens);XCTAssertTrue(full.opens)
        XCTAssertGreaterThan(full.contactX,rest.contactX);XCTAssertLessThan(full.bandWidth,rest.bandWidth)
        for dimension:CGFloat in [0,-100,.infinity,.nan,1e8] {
            let value=CoverBandGeometry(size:CGSize(width:dimension,height:dimension),translation:.infinity,contact:CGPoint(x:CGFloat.infinity,y:CGFloat.nan))
            XCTAssertTrue(value.pull.isFinite);XCTAssertTrue(value.contactX.isFinite);XCTAssertTrue(value.contactY.isFinite)
            XCTAssertFalse(value.opens)
        }
        let left=CoverBandGeometry(size:CGSize(width:300,height:500),translation:-900,contact:CGPoint(x:-642,y:-900))
        XCTAssertFalse(left.opens);XCTAssertGreaterThanOrEqual(left.contactY,0)
    }
    // From the device: the band follows a pull to the left, but the book opens only over its fore edge, as a real one does.
    func testTheBandFollowsAPullToTheLeftButOpensOnlyToTheRight() {
        // iPhone Duo outer display, a full-screen phone and an iPad.
        for (size,inset) in [(CGSize(width:466,height:678),CGFloat(84)),(CGSize(width:402,height:874),0),(CGSize(width:1194,height:834),0)] {
            let width=size.width-inset,anchor=width*0.86
            func band(_ pull: CGFloat) -> CoverBandGeometry {CoverBandGeometry(size:size,translation:pull,contact:CGPoint(x:anchor+pull,y:300),trailingInset:inset)}
            let right=band(30),left=band(-30)
            XCTAssertEqual(left.pull,-right.pull,accuracy:0.001,"The band stretches as far to the left as to the right")
            XCTAssertLessThan(left.contactX,anchor);XCTAssertEqual(left.bandWidth,right.bandWidth,accuracy:0.001)
            for pull:CGFloat in [-30,-121,-width*0.5,-width] {XCTAssertFalse(band(pull).opens,"A pull of \(pull) to the left never opens the book")}
            XCTAssertTrue(band(width-anchor).opens,"A pull to the fore edge opens it")
        }
    }
    // Feedback on Build 28: the band is felt while it is under tension. A light tick once it stretches, a firmer one where letting go opens the book, each once in a pull and never on the way back.
    func testTheTensionOfThePulledBandTicksOnceAtEachThreshold() {
        let size=CGSize(width:466,height:678),inset: CGFloat=84,anchor=(466-inset)*0.86
        func band(_ pull: CGFloat) -> CoverBandGeometry {CoverBandGeometry(size:size,translation:pull,contact:CGPoint(x:anchor+pull,y:300),trailingInset:inset)}
        XCTAssertEqual(BandTension.stage(band(0)),0);XCTAssertEqual(BandTension.stage(band(9)),0,"A finger that only touches the band does not stretch it")
        XCTAssertEqual(BandTension.stage(band(10)),1);XCTAssertEqual(BandTension.stage(band(-30)),1,"Pulled either way the band stretches")
        XCTAssertFalse(band(37).opens);XCTAssertEqual(BandTension.stage(band(37)),1)
        XCTAssertTrue(band(40).opens);XCTAssertEqual(BandTension.stage(band(40)),2,"Where letting go opens the book")
        XCTAssertEqual(BandTension.stage(band(-200)),1,"To the left the band never opens the book")
        var tension=BandTension()
        let pulls: [CGFloat]=[3,6,12,20,30,37,40,52,37,40,30,5,0,30,48]
        XCTAssertEqual(pulls.map {tension.tick(BandTension.stage(band($0)))},[nil,nil,1,nil,nil,nil,2,nil,nil,nil,nil,nil,nil,nil,nil],"Each threshold ticks once in a pull, the way back is not felt")
        tension=BandTension()
        XCTAssertEqual([CGFloat]([0,60]).map {tension.tick(BandTension.stage(band($0)))},[nil,2],"A pull that jumps to the fore edge ticks once, firmly")
        tension=BandTension();XCTAssertEqual(tension.tick(BandTension.stage(band(-30))),1,"The next pull ticks again")
    }
    // iPhone Duo, outer display: the system keeps an 84 pt column at the trailing edge for the clock and its indicators.
    func testBandStaysLeftOfTheSystemColumn() {
        let size=CGSize(width:466,height:678)
        let plain=CoverBandGeometry(size:size,translation:30,contact:CGPoint(x:430,y:300)),same=CoverBandGeometry(size:size,translation:30,contact:CGPoint(x:430,y:300),trailingInset:0)
        XCTAssertEqual(plain.anchorX,same.anchorX);XCTAssertEqual(plain.contactX,same.contactX);XCTAssertEqual(plain.opens,same.opens)
        XCTAssertEqual(plain.anchorX,466*0.86,accuracy:0.001)
        let rest=CoverBandGeometry(size:size,translation:0,contact:CGPoint(x:328,y:300),trailingInset:84)
        XCTAssertEqual(rest.anchorX,382*0.86,accuracy:0.001);XCTAssertLessThan(rest.anchorX+9,382,"The whole band lies left of the column")
        let pulled=CoverBandGeometry(size:size,translation:48,contact:CGPoint(x:376,y:300),trailingInset:84)
        XCTAssertTrue(pulled.opens,"A finger six points left of the column releases the band")
        XCTAssertLessThanOrEqual(pulled.contactX,382)
        XCTAssertFalse(CoverBandGeometry(size:size,translation:10,contact:CGPoint(x:338,y:300),trailingInset:84).opens)
    }
    func testFullViewportBandReleasesAtReachableInsideEdge() {
        for size in [CGSize(width:402,height:874),CGSize(width:1194,height:834)] {
            let edge=size.width-8
            let release=CoverBandGeometry(size:size,translation:edge-size.width*0.86,contact:CGPoint(x:edge,y:size.height*0.7))
            XCTAssertTrue(release.opens,"A finger eight points inside the viewport must release the band")
            let short=CoverBandGeometry(size:size,translation:10,contact:CGPoint(x:size.width*0.86+10,y:size.height*0.7))
            XCTAssertFalse(short.opens)
            let cancelled=CoverBandGeometry(size:size,translation:0,contact:CGPoint(x:size.width*0.86,y:size.height*0.7))
            XCTAssertFalse(cancelled.opens)
            let cancelledAtEdge=CoverBandGeometry(size:size,translation:0,contact:CGPoint(x:edge,y:size.height*0.7))
            XCTAssertFalse(cancelledAtEdge.opens)
            let shortAtEdge=CoverBandGeometry(size:size,translation:10,contact:CGPoint(x:edge,y:size.height*0.7))
            XCTAssertFalse(shortAtEdge.opens)
        }
    }
    func testNativeCoveredInputRetainsSelectionMarkedTextAndUndo() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.prepareForEditing();let region=content.template.writingRegions[0]
        var block=TextBlock(text:"Größe Ω",frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0;content.textBlocks=[block]
        let note=try await store.createNote(title:"Cover continuity",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();session.selectedElementID=block.id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session)
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded()
        defer {window.isHidden=true}
        let original=try XCTUnwrap(controller.page.subviews.compactMap{$0 as? TextBlockView}.first)
        original.becomeFirstResponder();original.insertText("!");controller.textViewDidChange(original);try await session.flush();controller.refresh()
        var text=try XCTUnwrap(controller.page.subviews.compactMap{$0 as? TextBlockView}.first)
        XCTAssertTrue(text.becomeFirstResponder());XCTAssertTrue(text.isFirstResponder)
        text.insertText(" pending");controller.textViewDidChange(text)
        let old=text.inputView,accessory=text.inputAccessoryView
        text.selectedRange=NSRange(location:2,length:2)
        let before=text.selectedRange,canUndo=session.canUndo,value=text.text
        controller.setCoverPresented(true)
        try await session.flush();controller.refresh()
        text=try XCTUnwrap(controller.page.subviews.compactMap{$0 as? TextBlockView}.first)
        XCTAssertNotNil(text.inputView)
        XCTAssertTrue(text.isFirstResponder);XCTAssertEqual(text.selectedRange,before);XCTAssertEqual(text.text,value)
        text.insertText("BLOCKED");XCTAssertEqual(text.text,value)
        controller.setCoverPresented(false)
        XCTAssertTrue(text.inputView === old);XCTAssertTrue(text.inputAccessoryView === accessory)
        XCTAssertEqual(text.selectedRange,before);XCTAssertEqual(session.canUndo,canUndo)
        text.selectedRange=NSRange(location:(text.text as NSString).length,length:0)
        text.setMarkedText("かな",selectedRange:NSRange(location:2,length:0))
        XCTAssertNotNil(text.markedTextRange)
        let marked=text.text
        controller.setCoverPresented(true);controller.setCoverPresented(false)
        XCTAssertEqual(text.text,marked);XCTAssertNotNil(text.markedTextRange)
        text.unmarkText();controller.textViewDidChange(text);try await session.flush()
        XCTAssertEqual(session.activePageID,note.pages[0].id);XCTAssertTrue(session.canUndo)
        try await session.undo();XCTAssertNotEqual(session.activeContent.textBlocks.first?.text,marked)
    }
    func testPublicHingeInteractionIsInstalledOnLocalView() throws {
        guard #available(iOS 27.1,*) else {return}
        let host=UIHostingController(rootView:NotebookHingeObserver(presentation:BookCoverPresentation()))
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene);window.rootViewController=host;window.makeKeyAndVisible()
        defer {window.isHidden=true}
        host.loadViewIfNeeded();host.view.frame=CGRect(x:0,y:0,width:300,height:500);host.view.layoutIfNeeded()
        func interactions(_ view:UIView) -> [any UIInteraction] {view.interactions+view.subviews.flatMap{interactions($0)}}
        XCTAssertTrue(interactions(host.view).contains{$0 is UIHingeInteraction})
    }

    func testPhotoCropFollowsFingerAtActualAspectFillScale() {
        let wide=CoverPhotoGeometry(image:CGSize(width:800,height:400),viewport:CGSize(width:300,height:500))
        XCTAssertEqual(wide.renderedSize,CGSize(width:1000,height:500))
        XCTAssertEqual(wide.crop(origin:.zero,translation:CGSize(width:70,height:40)),CGPoint(x:0.2,y:0))
        let tall=CoverPhotoGeometry(image:CGSize(width:400,height:800),viewport:CGSize(width:600,height:300))
        XCTAssertEqual(tall.crop(origin:.zero,translation:CGSize(width:40,height:90)),CGPoint(x:0,y:0.2))
        XCTAssertEqual(tall.crop(origin:.zero,translation:CGSize(width:0,height:9000)),CGPoint(x:0,y:1))
        let invalid=CoverPhotoGeometry(image:.zero,viewport:CGSize(width:CGFloat.infinity,height:0))
        XCTAssertEqual(invalid.crop(origin:.zero,translation:CGSize(width:CGFloat.nan,height:0)),CGPoint.zero)
    }
    func testCoverPhotoDecodesOncePerImage() throws {
        let data=UIGraphicsImageRenderer(size:CGSize(width:4,height:4)).jpegData(withCompressionQuality:0.8) {_ in}
        var value=BookCoverConfiguration();value.imageData=data
        let first=try XCTUnwrap(value.image);value.cropX=0.5;value.cropY = -0.5
        XCTAssertTrue(value.image === first);XCTAssertTrue(BookCoverConfiguration(imageData:Data(data)).image === first)
        value.imageData=nil;XCTAssertNil(value.image)
    }
    func testCropDragKeepsValueOfAxisWithoutOverflow() {
        let portrait=CoverPhotoGeometry(image:CGSize(width:1536,height:2048),viewport:CGSize(width:280,height:300))
        XCTAssertEqual(portrait.overflow.width,0)
        let crop=portrait.crop(origin:CGPoint(x:0.6,y:0),translation:CGSize(width:0,height:10))
        XCTAssertEqual(crop.x,0.6,accuracy:0.00001);XCTAssertGreaterThan(crop.y,0)
        XCTAssertEqual(portrait.crop(origin:CGPoint(x:CGFloat.nan,y:0),translation:.zero).x,0)
    }

    // Feedback from the device: a pulled band did not look like rubber. It trailed behind the finger and bulged in a soft curve.
    func testAPulledBandStaysUnderTheFingerAndRunsStraightToIt() {
        let size=CGSize(width:382,height:678),anchor=382*0.86
        for pull:CGFloat in [-150,-40,30] {
            let band=CoverBandGeometry(size:size,translation:pull,contact:CGPoint(x:anchor+pull,y:300))
            XCTAssertEqual(band.contactX,anchor+pull,accuracy:0.001,"The band is where the finger is")
            let line=band.path.strokedPath(StrokeStyle(lineWidth:3))
            // Halfway between each end of the cover and the finger the band lies on the straight line between them.
            XCTAssertTrue(line.contains(CGPoint(x:anchor+pull/2,y:(300-12)/2)),"upper half at \(pull)")
            XCTAssertTrue(line.contains(CGPoint(x:anchor+pull/2,y:(300+690)/2)),"lower half at \(pull)")
            let bounds=band.path.boundingRect
            XCTAssertGreaterThanOrEqual(bounds.minX,min(anchor,anchor+pull)-0.5);XCTAssertLessThanOrEqual(bounds.maxX,max(anchor,anchor+pull)+0.5)
        }
        XCTAssertEqual(CoverBandGeometry(size:size,translation:500,contact:CGPoint(x:900,y:300)).contactX,382,"The band stays on the cover")
        XCTAssertEqual(CoverBandGeometry(size:size,translation:-900,contact:CGPoint(x:-500,y:300)).contactX,0)
        let rest=CoverBandGeometry(size:size,translation:0,contact:CGPoint(x:anchor,y:300)).path.boundingRect
        XCTAssertEqual(rest.width,0,accuracy:0.001,"At rest the band is a straight line")
    }
    // Wish from the device: a let-go band swings like rubber and the Taptic Engine lets it be felt.
    func testALetGoBandSwingsOutAndItsTapsKeepStep() {
        XCTAssertEqual(BandSwing.halfPeriod,0.0804,accuracy:0.0005,"The vibration follows the turning points of the spring")
        XCTAssertNotNil(try BandSwing.pattern(strength:1),"A let-go band gives a pattern for the Taptic Engine")
        XCTAssertNil(try BandSwing.pattern(strength:0.05),"A band barely moved gives none")
        XCTAssertEqual(BandSwing.decay,0.729,accuracy:0.002)
        let taps=BandSwing.taps(strength:1)
        XCTAssertEqual(taps.first,1);XCTAssertGreaterThanOrEqual(taps.count,7,"The band swings long enough to be seen and felt")
        XCTAssertEqual(taps,taps.sorted(by:>),"Every swing is weaker than the one before")
        XCTAssertLessThan(Double(taps.count)*BandSwing.halfPeriod,1,"and it comes to rest within a second")
        XCTAssertTrue(BandSwing.taps(strength:0.05).isEmpty,"A band barely moved gives no tap")
        XCTAssertLessThan(BandSwing.taps(strength:0.3).count,taps.count)
    }
    func testDiagonalBandTracksCurrentContactAndReturnsToRest() {
        let size=CGSize(width:300,height:500)
        let pulled=CoverBandGeometry(size:size,translation:20,contact:CGPoint(x:278,y:340))
        XCTAssertEqual(pulled.contactY,340);XCTAssertFalse(pulled.opens)
        let resting=CoverBandGeometry(size:size,translation:0,contact:CGPoint(x:258,y:250))
        XCTAssertEqual(resting.pull,0);XCTAssertEqual(resting.contactY,250)
    }
    // Feedback from the device: of the two crop sliders under a wide photo in the portrait window, the lower one moved nothing.
    func testCropSliderOnlyForAxisWithRoom() {
        let outer=CGSize(width:466,height:678),inner=CGSize(width:951,height:669)
        let wide=CoverPhotoGeometry(image:CGSize(width:2048,height:1365),viewport:outer).movable
        XCTAssertTrue(wide.x);XCTAssertFalse(wide.y)
        let portrait=CoverPhotoGeometry(image:CGSize(width:1536,height:2048),viewport:inner).movable
        XCTAssertFalse(portrait.x);XCTAssertTrue(portrait.y)
        let matching=CoverPhotoGeometry(image:CGSize(width:933,height:1357),viewport:outer).movable
        XCTAssertFalse(matching.x);XCTAssertFalse(matching.y)
        XCTAssertFalse(CoverPhotoGeometry(image:.zero,viewport:outer).movable.x)
    }
    func testTitleLineBreaksStartStyledLinesBelowUpToFour() {
        let heading=CoverTitleLine(text:"Notizen",font:"GochiHand-Regular",size:56,bold:true,italic:false)
        let typed=CoverTitleLine.edit([heading],line:0,text:"Noti\nzen")
        XCTAssertEqual(typed.lines.map(\.text),["Noti","zen"]);XCTAssertEqual(typed.focus,1)
        XCTAssertEqual(typed.lines[1].font,"GochiHand-Regular");XCTAssertEqual(typed.lines[1].size,56);XCTAssertTrue(typed.lines[1].bold)
        let pasted=CoverTitleLine.edit(typed.lines,line:1,text:"a\r\nb\nc\nd")
        XCTAssertEqual(pasted.lines.map(\.text),["Noti","a","b","c d"]);XCTAssertEqual(pasted.focus,3)
        let full=CoverTitleLine.edit(pasted.lines,line:2,text:"b\n")
        XCTAssertEqual(full.lines.map(\.text),pasted.lines.map(\.text));XCTAssertEqual(full.focus,2)
        XCTAssertEqual(CoverTitleLine.edit([heading],line:3,text:"x\n").lines,[heading])
        let again=CoverTitleLine.edit(CoverTitleLine.edit([heading],line:0,text:"Notizen\n").lines,line:0,text:"Notizen\n")
        XCTAssertEqual(again.lines.map(\.text),["Notizen",""],"The same Return reported twice adds one line");XCTAssertEqual(again.focus,1)
        let middle=CoverTitleLine.edit(typed.lines,line:0,text:"Noti\nzen")
        XCTAssertEqual(middle.lines,typed.lines);XCTAssertEqual(middle.focus,1)
        let pastedTwice=CoverTitleLine.edit(pasted.lines,line:1,text:"a\r\nb\nc\nd")
        XCTAssertEqual(pastedTwice.lines,pasted.lines);XCTAssertEqual(pastedTwice.focus,3)
        XCTAssertEqual(CoverTitleLine.edit([heading,CoverTitleLine(text:"zen")],line:0,text:"Notizen\n").lines.map(\.text),["Notizen","","zen"])
        XCTAssertEqual(CoverTitleLine.pruned([heading,CoverTitleLine(),CoverTitleLine(text:"2026")],keeping:1).count,3)
        XCTAssertEqual(CoverTitleLine.pruned([heading,CoverTitleLine(),CoverTitleLine(text:"2026")]).map(\.text),["Notizen","2026"])
        XCTAssertEqual(CoverTitleLine.pruned([CoverTitleLine(size:20),CoverTitleLine()]),[CoverTitleLine(size:20)])
    }
    func testATabTypedIntoALineArrivesAsASpace() {
        XCTAssertEqual(CoverTitleLine.edit([CoverTitleLine(text:"Meetings")],line:0,text:"Meetings\t2026").lines.map(\.text),["Meetings 2026"])
        XCTAssertEqual(CoverTitleLine.edit([CoverTitleLine()],line:0,text:"a\tb\nc").lines.map(\.text),["a b","c"])
    }
    // From the device: bold and italic did nothing in Gochi Hand, and Caveat turned bold but never italic.
    func testBoldAndItalicChangeHandwritingFaces() throws {
        func bitmap(_ style:CoverTitleLine) throws -> Data {
            let renderer=ImageRenderer(content:BookCoverTitle(lines:[style],plate:1) {_,font in Text(style.text).font(font)});renderer.scale=1
            return try XCTUnwrap(renderer.cgImage?.dataProvider?.data as Data?)
        }
        var plains=[Data]()
        for entry in HandwritingFontCatalog.entries {
            XCTAssertEqual(HandwritingFontCatalog.font(catalogID:entry.id,size:38).fontName,entry.postScriptName)
            let plain=CoverTitleLine(text:"Notizen",font:entry.postScriptName),base=try bitmap(plain);plains.append(base)
            var bold=plain;bold.bold=true;var italic=plain;italic.italic=true
            XCTAssertNotEqual(try bitmap(bold),base,"\(entry.name) bold");XCTAssertNotEqual(try bitmap(italic),base,"\(entry.name) italic")
        }
        XCTAssertNotEqual(plains[0],plains[1],"Caveat and Gochi Hand are drawn in their own faces")
    }
    func testPreviewSetsTheTitleWhereTheCoverDoesAtItsScale() {
        // iPhone Duo outer display with the system column, and the inner display.
        for (window,insets) in [(CGSize(width:466,height:678),UIEdgeInsets(top:0,left:0,bottom:0,right:84)),(CGSize(width:951,height:669),UIEdgeInsets(top:24,left:0,bottom:20,right:0))] {
            let full=CoverTitleLayout.frame(window:window,insets:insets,scale:1)
            let safe=CGSize(width:window.width-insets.left-insets.right,height:window.height-insets.top-insets.bottom)
            XCTAssertEqual(full.minX,insets.left+CoverTitleLayout.margin);XCTAssertEqual(full.minY,insets.top+CoverTitleLayout.margin+CoverTitleLayout.top(safeArea:safe),accuracy:0.001)
            XCTAssertEqual(full.width,CoverTitleLayout.width(safeArea:safe),accuracy:0.001)
            let scale=300/window.height,preview=CoverTitleLayout.frame(window:window,insets:insets,scale:scale)
            for (a,b) in [(preview.minX,full.minX),(preview.minY,full.minY),(preview.width,full.width),(preview.height,full.height)] {XCTAssertEqual(a,b*scale,accuracy:0.001)}
        }
        XCTAssertEqual(CoverTitleLayout.width(safeArea:CGSize(width:382,height:678)),382*0.82-48,accuracy:0.001)
    }
    func testCoverSettingsEditsTheTitleOnThePreviewAndReturnAddsALine() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("CoverEditor-"+UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=BookCoverStore(directory:root);await store.load()
        let host=UIHostingController(rootView:CoverSettingsView(store:store))
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene);window.rootViewController=host;window.makeKeyAndVisible()
        defer {window.isHidden=true}
        func fields() -> [UITextView] {
            func all(_ view:UIView) -> [UITextView] {(view as? UITextView).map{[$0]} ?? view.subviews.flatMap{all($0)}}
            return all(window).sorted {$0.convert($0.bounds,to:nil).minY<$1.convert($1.bounds,to:nil).minY}
        }
        func settle() async throws {for _ in 0..<10 {window.layoutIfNeeded();try await Task.sleep(for:.milliseconds(50))}}
        try await settle()
        let first=try XCTUnwrap(fields().first,"The title is edited in a text view on the preview")
        XCTAssertTrue(first.becomeFirstResponder());first.insertText("Notizen");try await settle()
        fields().first?.insertText("\n");try await settle()
        XCTAssertEqual(fields().map(\.text),["Notizen",""],"Return adds a line below")
        let second=try XCTUnwrap(fields().last);XCTAssertTrue(second.isFirstResponder,"and goes on in it")
        second.insertText("Ideen für 2026");try await settle()
        XCTAssertEqual(fields().map(\.text),["Notizen","Ideen für 2026"])
        let first2=try XCTUnwrap(fields().first),second2=try XCTUnwrap(fields().last)
        XCTAssertGreaterThan(second2.convert(second2.bounds,to:nil).minY,first2.convert(first2.bounds,to:nil).minY)
        XCTAssertTrue(first2.becomeFirstResponder());first2.selectedRange=NSRange(location:4,length:0);first2.insertText("\n");try await settle()
        XCTAssertEqual(fields().map(\.text),["Noti","zen","Ideen für 2026"],"Return inside a line breaks it once")
    }
    func testInterruptedCropRestartsFromAccumulatedDraft() {
        let geometry=CoverPhotoGeometry(image:CGSize(width:800,height:400),viewport:CGSize(width:300,height:500))
        let draftAtInterruption=geometry.crop(origin:.zero,translation:CGSize(width:70,height:0))
        // GestureState resets the gesture origin on cancellation; the draft remains accumulated.
        XCTAssertEqual(geometry.crop(origin:draftAtInterruption,translation:.zero),draftAtInterruption)
        let resumed=geometry.crop(origin:draftAtInterruption,translation:CGSize(width:35,height:0))
        XCTAssertEqual(resumed.x,0.3,accuracy:0.00001);XCTAssertEqual(resumed.y,0)
    }

}
