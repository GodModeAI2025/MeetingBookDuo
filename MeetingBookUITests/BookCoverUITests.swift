import XCTest

final class BookCoverUITests: XCTestCase {
    @MainActor private func launch(startup:String="last") -> XCUIApplication {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup",startup]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:15));print(app.debugDescription);return app
    }
    @MainActor private func capture(_ app:XCUIApplication,_ name:String) {
        // Let scene rotation settle before recording original-size screenshots.
        Thread.sleep(forTimeInterval:1)
        let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
        let tree=XCTAttachment(string:app.debugDescription);tree.name=name+" hierarchy";tree.lifetime = .keepAlways;add(tree)
    }
    @MainActor func testRealBandShortPullReturnsAndCrossingOpens() {
        checkBandPulls(launch())
    }
    @MainActor func testLandscapeBandShortPullReturnsAndCrossingOpens() {
        let app=launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.frame.width>app.frame.height},object:nil)],timeout:5),.completed)
        checkBandPulls(app)
    }
    @MainActor private func checkBandPulls(_ app:XCUIApplication) {
        capture(app,"Cover resting")
        let band=app.otherElements["cover.band"].exists ? app.otherElements["cover.band"] : app.buttons["cover.band"]
        XCTAssertTrue(band.exists)
        XCTAssertEqual(band.frame.height,app.frame.height,accuracy:1)
        let start=band.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        start.press(forDuration:0.1,thenDragTo:start.withOffset(CGVector(dx:15,dy:90)),withVelocity:.slow,thenHoldForDuration:0.6)
        XCTAssertTrue(app.buttons["cover.open"].exists);capture(app,"Diagonal short pull returned")
        start.press(forDuration:0.1,thenDragTo:start.withOffset(CGVector(dx:-35,dy:0)),withVelocity:.slow,thenHoldForDuration:0.6)
        XCTAssertTrue(app.buttons["cover.open"].exists);capture(app,"Cancelled leftward pull returned")
        let edge=app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)).withOffset(CGVector(dx:app.frame.width-8,dy:45))
        start.press(forDuration:0.1,thenDragTo:edge,withVelocity:.slow,thenHoldForDuration:0.8)
        XCTAssertFalse(app.buttons["cover.open"].waitForExistence(timeout:2));capture(app,"Full inside-edge pull opened")
        openNotebookActions(app)
        app.buttons["cover.close"].tap();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5))
        // To the left the band only stretches; however far, the book stays shut.
        start.press(forDuration:0.1,thenDragTo:start.withOffset(CGVector(dx:-max(160,app.frame.width*0.2),dy:20)),withVelocity:.slow,thenHoldForDuration:0.8)
        XCTAssertTrue(app.buttons["cover.open"].exists);capture(app,"Long leftward pull returned")
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap();XCTAssertFalse(app.buttons["cover.open"].waitForExistence(timeout:2))
    }
    @MainActor func testCoverSettingsSaveCancelAndRelaunch() {
        let app=launch();app.buttons["cover.customize"].tap()
        let title=app.descendants(matching:.any).matching(identifier:"cover.settings.title").firstMatch;XCTAssertTrue(title.waitForExistence(timeout:5));title.tap();title.typeText("Gedanken Ω 2026")
        app.buttons["cover.settings.save"].tap();XCTAssertTrue(app.staticTexts["Gedanken Ω 2026"].waitForExistence(timeout:5))
        app.buttons["cover.customize"].tap();title.tap();title.typeText(" CANCELLED")
        app.buttons["cover.settings.cancel"].tap();XCTAssertTrue(app.staticTexts["Gedanken Ω 2026"].exists)
        app.terminate();app.launch();XCTAssertTrue(app.staticTexts["Gedanken Ω 2026"].waitForExistence(timeout:10));capture(app,"Persisted custom title")
    }
    // Wish from the device: a heading and a line below it, set on the cover itself, with bold, italic and size from the bar above the keyboard.
    @MainActor func testTheCoverTitleTakesTwoStyledLinesFromTheBarAboveTheKeyboard() {
        let app=launch();app.buttons["cover.customize"].tap()
        func element(_ id:String) -> XCUIElement {app.descendants(matching:.any).matching(identifier:id).firstMatch}
        let title=element("cover.settings.title");XCTAssertTrue(title.waitForExistence(timeout:5));title.tap()
        title.typeText("Projekt\n")
        let second=element("cover.settings.title.1");XCTAssertTrue(second.waitForExistence(timeout:5),"Return starts a line below")
        second.typeText("Herbst 2026")
        for id in ["cover.settings.italic","cover.settings.size.smaller","cover.settings.size.smaller"] {let control=element(id);XCTAssertTrue(control.waitForExistence(timeout:5),id);control.tap()}
        title.tap()
        let bold=element("cover.settings.bold");XCTAssertTrue(bold.waitForExistence(timeout:5));bold.tap()
        // The face comes from the menu of the same bar, and the bar stays for the next choice.
        let font=element("cover.settings.font");XCTAssertTrue(font.waitForExistence(timeout:5));font.tap()
        let face=app.buttons["System font"];XCTAssertTrue(face.waitForExistence(timeout:5),"The menu lists the faces");face.tap()
        XCTAssertTrue(bold.waitForExistence(timeout:5),"The bar stays after a face was chosen")
        capture(app,"Cover title edited in place")
        app.buttons["cover.settings.save"].tap()
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:10))
        let shown=element("cover.title");XCTAssertTrue(shown.waitForExistence(timeout:5))
        XCTAssertEqual(shown.label,"Projekt Herbst 2026","Two lines read as the one plain title")
        capture(app,"Cover with two styled lines")
        app.terminate();app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:15))
        XCTAssertEqual(element("cover.title").label,"Projekt Herbst 2026")
        // The styles were saved with their lines: the bar shows them again for the line being edited.
        func isOn(_ id:String) -> Bool {let control=element(id);return control.isSelected || control.value as? String == "1"}
        app.buttons["cover.customize"].tap()
        XCTAssertTrue(title.waitForExistence(timeout:5));title.tap();XCTAssertTrue(element("cover.settings.bold").waitForExistence(timeout:5))
        XCTAssertTrue(isOn("cover.settings.bold"),"The heading is bold");XCTAssertFalse(isOn("cover.settings.italic"))
        font.tap();XCTAssertTrue(face.waitForExistence(timeout:5))
        XCTAssertTrue(face.isSelected || face.value as? String == "1","The heading kept the face chosen for it")
        capture(app,"Cover font menu");face.tap()
        // On a narrow window the menu lies over the title lines until it has closed.
        XCTAssertTrue(face.waitForNonExistence(timeout:5));second.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"hasKeyboardFocus == true"),object:second)],timeout:10),.completed,"The line below takes the keyboard")
        // One reading of both buttons takes some seconds on a busy simulator; five cut the first one short.
        let slanted=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in isOn("cover.settings.italic") && !isOn("cover.settings.bold")},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[slanted],timeout:20),.completed,"The line below is italic and not bold")
        XCTAssertLessThan(second.frame.height,title.frame.height,"The line below is set smaller")
    }
    @MainActor func testStartupNewWaitsForAccessibleOpenAndRotationDoesNotOpen() {
        let app=launch(startup:"new")
        XCTAssertFalse(app.buttons["Use template"].exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["cover.open"].exists);capture(app,"Landscape cover")
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap()
        XCTAssertTrue(app.navigationBars["Choose template"].waitForExistence(timeout:10) || app.searchFields.firstMatch.exists)
    }
    @MainActor func testTextAndUndoSurviveManualClose() {
        let app=launch();openBookIfNeeded(app);createNote(app,title:"Cover continuity")
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;text.typeText("Größe Äß Ω 👋")
        app.buttons["editor.keyboard.dismiss"].tap()
        app.buttons["editor.more"].tap();app.buttons["cover.close"].tap()
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5));capture(app,"Closed over retained editor")
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap()
        XCTAssertEqual(text.value as? String,"Größe Äß Ω 👋")
        XCTAssertTrue(app.buttons["editor.undo"].isEnabled);app.buttons["editor.undo"].tap()
        // Undo may take the whole block away when making it and typing into it were saved as one step.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in !text.exists || text.value as? String != "Größe Äß Ω 👋"},object:nil)],timeout:5),.completed)
    }
    @MainActor func testKeyboardShortcutsDoNothingBehindClosedCover() {
        let app=launch();openBookIfNeeded(app);createNote(app,title:"Covered shortcuts")
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;text.typeText("Hidden undo")
        app.buttons["editor.keyboard.dismiss"].tap();XCTAssertTrue(app.buttons["editor.undo"].waitForExistence(timeout:5))
        app.buttons["editor.more"].tap();app.buttons["cover.close"].tap()
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5))
        app.typeKey("z",modifierFlags:.command);app.typeKey("n",modifierFlags:.command)
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout:2))
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap()
        XCTAssertEqual(text.value as? String,"Hidden undo")
        // Control: the same key press reaches the editor once the book is open. The opening has to be over first.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["editor.undo"])],timeout:5),.completed)
        app.typeKey("z",modifierFlags:.command)
        // Undo may take the whole block away when making it and typing into it were saved as one step.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in !text.exists || text.value as? String != "Hidden undo"},object:nil)],timeout:5),.completed)
    }
    @MainActor func testCoverPreviewMatchesWindowAspectRatio() {
        let app=launch();app.buttons["cover.customize"].tap()
        let preview=app.otherElements["cover.preview"];XCTAssertTrue(preview.waitForExistence(timeout:5));capture(app,"Cover preview ratio")
        // The Form reports the whole row as the element, so measure the dark default cover on light paper in the screenshot.
        func ratio() -> CGFloat {
            let shot=app.screenshot().image,scale=shot.scale,frame=preview.frame
            let cg=shot.cgImage!,data=cg.dataProvider!.data!,bytes=CFDataGetBytePtr(data)!
            func dark(_ x:CGFloat,_ y:CGFloat) -> Bool {let o=Int(y*scale)*cg.bytesPerRow+Int(x*scale)*cg.bitsPerPixel/8;return (0..<4).reduce(0){$0+Int(bytes[o+$1])}<255+240}
            let xs=stride(from:frame.minX,to:frame.maxX,by:1).filter{dark($0,frame.midY)}
            let column=xs.first!+(xs.last!-xs.first!)*0.3,ys=stride(from:frame.minY,to:frame.maxY,by:1).filter{dark(column,$0)}
            return (xs.last!-xs.first!)/(ys.last!-ys.first!)
        }
        XCTAssertEqual(ratio(),app.frame.width/app.frame.height,accuracy:0.03)
        app.buttons["cover.settings.cancel"].tap()
    }
    @MainActor func testExplicitNewLinkOpensThroughCover() {
        let app=launch()
        app.open(URL(string:"meetingbook://new")!)
        // The chooser by its first card: on a phone its search field waits behind a button, and the link arrives a moment after open() returns.
        XCTAssertTrue(app.buttons["template.meetingbook.lined"].firstMatch.waitForExistence(timeout:15))
        // The cover fades out behind the chooser, so its button is given the time of that fade.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.buttons["cover.open"])],timeout:10),.completed,"The link opened the book through its cover")
    }
    @MainActor func testContinueLinkOpensThroughCoverAndOffersANewNoteInAFreshBook() {
        let app=launch(startup:"bookmark")
        app.open(URL(string:"meetingbook://continue")!)
        // No page has been worked on in a fresh library, so the template chooser for a new note comes up.
        XCTAssertTrue(app.buttons["template.meetingbook.lined"].firstMatch.waitForExistence(timeout:15))
        // The cover fades out behind the chooser, so its button is given the time of that fade.
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.buttons["cover.open"])],timeout:10),.completed,"The link opened the book through its cover")
    }
    @MainActor func testSyntheticFoldPreservesCoverSettingsDraft() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SYNTHETIC_HINGE":"1"]
        app.launch();openBookIfNeeded(app);openNotebookActions(app)
        app.buttons["cover.close"].tap();app.buttons["cover.customize"].tap()
        let title=app.descendants(matching:.any).matching(identifier:"cover.settings.title").firstMatch;XCTAssertTrue(title.waitForExistence(timeout:5));title.tap();title.typeText("Unfinished draft")
        app.buttons.matching(identifier:"cover.syntheticHinge").allElementsBoundByIndex.last(where:{$0.isHittable})!.tap()
        app.buttons.matching(identifier:"cover.syntheticHinge").allElementsBoundByIndex.last(where:{$0.isHittable})!.tap()
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5));capture(app,"Synthetic fold covers retained settings")
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap()
        XCTAssertEqual(title.value as? String,"Unfinished draft")
        title.typeText("!");XCTAssertEqual(title.value as? String,"Unfinished draft!")
        app.buttons["cover.settings.cancel"].tap()
    }

    @MainActor func testSyntheticFoldPreservesDirtySymbolSheet() {
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure=false
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SYNTHETIC_HINGE":"1"]
        app.launch();openBookIfNeeded(app);openNotebookActions(app)
        app.buttons["Font Studio"].tap();app.buttons["symbols.open"].tap()
        let pen=app.buttons["symbols.item.pen"]
        XCTAssertTrue(app.collectionViews["symbols.gallery"].waitForExistence(timeout:10))
        for _ in 0..<8 where !pen.isHittable {app.collectionViews["symbols.gallery"].swipeUp()}
        XCTAssertTrue(pen.isHittable);pen.tap()
        let board=app.descendants(matching:.any)["symbols.canvas"];XCTAssertTrue(board.waitForExistence(timeout:5))
        board.coordinate(withNormalizedOffset:CGVector(dx:0.25,dy:0.35)).press(forDuration:0.05,thenDragTo:board.coordinate(withNormalizedOffset:CGVector(dx:0.7,dy:0.65)),withVelocity:.slow,thenHoldForDuration:0.1)
        XCTAssertTrue(app.staticTexts["Unsaved drawing"].waitForExistence(timeout:5))
        app.buttons.matching(identifier:"cover.syntheticHinge").allElementsBoundByIndex.last(where:{$0.isHittable})!.tap()
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5));capture(app,"Synthetic fold covers dirty symbol sheet")
        app.buttons.matching(identifier:"cover.open").allElementsBoundByIndex.first(where:{$0.isHittable})!.tap()
        XCTAssertTrue(app.staticTexts["Unsaved drawing"].waitForExistence(timeout:5))
        app.buttons["symbols.done"].tap();XCTAssertTrue(app.buttons["Save and continue"].waitForExistence(timeout:5))
        app.buttons["Cancel"].tap();capture(app,"Dirty symbol recovered after synthetic unfold")
    }

    @MainActor func testPhotoCropLongTitleAndRelaunch() {
        let app=launch();app.buttons["cover.customize"].tap()
        app.buttons["Choose cover photo"].tap()
        let gridReady=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.collectionViews.cells.allElementsBoundByIndex.contains(where:{$0.isHittable})},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[gridReady],timeout:30),.completed)
        print(app.debugDescription)
        let photo=app.collectionViews.cells.allElementsBoundByIndex.first(where:{$0.isHittable})!
        photo.tap()
        XCTAssertTrue(app.buttons["Remove cover photo"].waitForExistence(timeout:10))
        let preview=app.otherElements["cover.preview"]
        let start=preview.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
        start.press(forDuration:0.1,thenDragTo:start.withOffset(CGVector(dx:45,dy:0)),withVelocity:.slow,thenHoldForDuration:0.1)
        let title=app.descendants(matching:.any).matching(identifier:"cover.settings.title").firstMatch;title.tap();title.typeText("Meine Gedanken und Erinnerungen – Ideen für morgen")
        app.buttons["cover.settings.save"].tap();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5))
        capture(app,"Photo and long handwritten title portrait")
        XCUIDevice.shared.orientation = .landscapeLeft;capture(app,"Photo and long title landscape")
        XCUIDevice.shared.orientation = .portrait
        app.terminate();app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:10))
        app.buttons["cover.customize"].tap();XCTAssertTrue(app.buttons["Remove cover photo"].waitForExistence(timeout:5))
        app.buttons["cover.settings.cancel"].tap()
    }

    // Wish from the owner: several books, each with its own cover and notes, one above the other.
    @MainActor func testShelfMakeWriteSwitchRelaunchAndRemoveABook() {
        let app=launch()
        func element(_ id:String) -> XCUIElement {app.descendants(matching:.any).matching(identifier:id).firstMatch}
        func waitTitle(_ text:String,_ message:String) {
            let shown=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in element("cover.title").exists && element("cover.title").label == text},object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:15),.completed,message)
        }
        // Up moves to the later books, down to the earlier ones. Started off the title and the band, on the bare cover.
        func swipe(up:Bool,from point:XCUICoordinate?=nil) {
            let start=point ?? app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:up ? 0.8 : 0.2))
            start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:0,dy:(up ? -1 : 1)*app.frame.height*0.5)),withVelocity:.fast,thenHoldForDuration:0)
        }
        func closeBook() {
            if app.buttons["cover.close"].exists && app.buttons["cover.close"].isHittable {app.buttons["cover.close"].tap()}
            else if app.buttons["editor.more"].exists {app.buttons["editor.more"].tap();app.buttons["cover.close"].tap()}
            else {openNotebookActions(app);app.buttons["cover.close"].tap()}
            XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:10))
        }
        waitTitle("MeetingBook","Book 1 keeps its cover")
        openBookIfNeeded(app);createNote(app,title:"In book one");closeBook()
        // A vertical swipe that starts on the band moves the shelf; the band gives way and the book stays shut.
        let band=app.otherElements["cover.band"].exists ? app.otherElements["cover.band"] : app.buttons["cover.band"]
        swipe(up:true,from:band.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.8)))
        XCTAssertTrue(app.buttons["shelf.new"].waitForExistence(timeout:5),"The New book page follows the last book")
        XCTAssertFalse(app.buttons["cover.open"].exists);capture(app,"Shelf new book page")
        app.buttons["shelf.new"].tap()
        waitTitle(String(format:"Book %d",2),"A new book gets its own cover");capture(app,"Shelf second book cover")
        openBookIfNeeded(app);createNote(app,title:"In book two");closeBook()
        swipe(up:false)
        waitTitle("MeetingBook","Down goes back to book 1")
        showLibraryIfNeeded(app)
        XCTAssertTrue(app.staticTexts["In book one"].waitForExistence(timeout:10),"Book 1 keeps its note")
        XCTAssertFalse(app.staticTexts["In book two"].exists,"Book 1 holds none of book 2's notes");capture(app,"Shelf book one index")
        closeBook()
        swipe(up:true);waitTitle("Book 2","Up goes to book 2 again")
        app.terminate();app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:15))
        waitTitle("Book 2","The book shown last comes back after a relaunch")
        showLibraryIfNeeded(app)
        XCTAssertTrue(app.staticTexts["In book two"].waitForExistence(timeout:10),"Book 2 keeps its note");XCTAssertFalse(app.staticTexts["In book one"].exists)
        openNotebookActions(app);app.buttons["sync.settings"].tap()
        XCTAssertTrue(element("sync.firstBookOnly").waitForExistence(timeout:10));XCTAssertFalse(app.buttons["Inspect iCloud library"].exists)
        app.buttons["Done"].tap();closeBook()
        app.buttons["cover.customize"].tap()
        XCTAssertTrue(app.buttons["cover.settings.save"].waitForExistence(timeout:10))
        // The form builds only the rows it shows; on a small window the removal sits below the fold.
        let remove=app.buttons["cover.settings.removeBook"],low=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.85))
        for _ in 0..<8 where !(remove.exists && remove.isHittable) {low.press(forDuration:0.05,thenDragTo:low.withOffset(CGVector(dx:0,dy:-app.frame.height*0.4)))}
        XCTAssertTrue(remove.isHittable);remove.tap()
        let counts=app.staticTexts.containing(NSPredicate(format:"label CONTAINS %@","1 notes · 1 pages")).firstMatch
        XCTAssertTrue(counts.waitForExistence(timeout:5),"The question names the book's notes and pages");capture(app,"Shelf removal question")
        app.buttons.matching(NSPredicate(format:"label == 'Remove book' AND identifier != 'cover.settings.removeBook'")).firstMatch.tap()
        waitTitle("MeetingBook","After the removal book 1 is shown")
        swipe(up:true);XCTAssertTrue(app.buttons["shelf.new"].waitForExistence(timeout:5),"Book 2 is gone from the shelf")
        swipe(up:false);XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5))
        app.terminate();app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:15));waitTitle("MeetingBook","Book 2 stays removed")
    }
    // On the owner's Duo the band jumped when the shelf moved between books. A slow swipe is held while the screen is photographed from another thread:
    // the band of the cover sliding in stands where the shown cover's band stands, and neither band moves sideways, wherever the swipe starts.
    @MainActor func testTheBandsStandStillWhileASwipeAlongTheShelfIsHeld() {
        // Every hold is measured, even after one has failed.
        let app=launch();continueAfterFailure=true
        func element(_ id:String) -> XCUIElement {app.descendants(matching:.any).matching(identifier:id).firstMatch}
        func waitTitle(_ text:String) {XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in element("cover.title").label == text},object:nil)],timeout:15),.completed,text)}
        let h=app.frame.height,low=app.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.8)),high=app.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.2))
        // A linen band stands out from the graphite cover, so its place can be read from the pixels.
        func linenBand() {
            app.buttons["cover.customize"].tap();XCTAssertTrue(app.buttons["cover.settings.save"].waitForExistence(timeout:10))
            // A menu picker in a form is a pop-up button on some systems.
            func labelled(_ format:String) -> XCUIElement {app.descendants(matching:.any).matching(NSPredicate(format:format)).firstMatch}
            let picker=labelled("label BEGINSWITH 'Band color'"),form=app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.85))
            for _ in 0..<8 where !(picker.exists && picker.isHittable) {form.press(forDuration:0.05,thenDragTo:form.withOffset(CGVector(dx:0,dy:-h*0.3)))}
            picker.tap();let linen=labelled("label == 'Linen'");XCTAssertTrue(linen.waitForExistence(timeout:5));linen.tap()
            app.buttons["cover.settings.save"].tap();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:10))
        }
        linenBand()
        low.press(forDuration:0.05,thenDragTo:low.withOffset(CGVector(dx:0,dy:-h*0.5)),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue(app.buttons["shelf.new"].waitForExistence(timeout:5));app.buttons["shelf.new"].tap();waitTitle("Book 2");linenBand()
        high.press(forDuration:0.05,thenDragTo:high.withOffset(CGVector(dx:0,dy:h*0.5)),withVelocity:.fast,thenHoldForDuration:0)
        waitTitle("MeetingBook");Thread.sleep(forTimeInterval:1)
        let band=element("cover.band"),x=band.frame.midX
        print("BANDPROBE window \(app.frame) band \(band.frame)")
        struct Picture {
            let cg:CGImage,scale:CGFloat,data:CFData
            init(_ image:UIImage) {cg=image.cgImage!;scale=image.scale;data=cg.dataProvider!.data!}
            func rgb(_ x:CGFloat,_ y:CGFloat) -> [Int] {let o=Int(y*scale)*cg.bytesPerRow+Int(x*scale)*(cg.bitsPerPixel/8);return (0..<3).map {Int(CFDataGetBytePtr(data)[o+$0])}}
        }
        let rest=Picture(XCUIScreen.main.screenshot().image),colour=rest.rgb(x,h*0.5)
        // The middle of the run of band colour near x on one row, in points.
        func bandX(_ picture:Picture,_ y:CGFloat) -> CGFloat? {
            let xs=stride(from:x-80,to:x+80,by:1/picture.scale).filter {px in zip(picture.rgb(px,y),colour).map {abs($0-$1)}.reduce(0,+)<45}
            // More than a band's width would be the cover itself.
            return xs.isEmpty || CGFloat(xs.count)>30*picture.scale ? nil : xs.reduce(0,+)/CGFloat(xs.count)
        }
        func check(_ picture:Picture,_ y:CGFloat,_ what:String) {
            let found=bandX(picture,y);print("BANDPROBE \(what) row \(Int(y)) x \(found.map {String(format:"%.1f",$0)} ?? "none") rest \(x)")
            XCTAssertEqual(found ?? -1,x,accuracy:1.5,what)
        }
        check(rest,h*0.5,"resting band")
        final class Shot: @unchecked Sendable {var image:UIImage?}
        // Held for five seconds; the picture is taken in the middle of the hold.
        func held(_ name:String,from start:XCUICoordinate,by offset:CGVector) -> Picture? {
            let shot=Shot()
            DispatchQueue.global().asyncAfter(deadline:.now()+4) {shot.image=XCUIScreen.main.screenshot().image}
            start.press(forDuration:0.2,thenDragTo:start.withOffset(offset),withVelocity:XCUIGestureVelocity(150),thenHoldForDuration:5)
            Thread.sleep(forTimeInterval:1.5)
            XCTAssertNotNil(shot.image,name+": a picture during the hold");XCTAssertTrue(app.buttons["cover.open"].exists,name);waitTitle("MeetingBook")
            if let image=shot.image {let a=XCTAttachment(image:image);a.name=name;a.lifetime = .keepAlways;add(a)}
            return shot.image.map(Picture.init)
        }
        // The share of points left of the band that differ from the resting cover. A lifted cover changes many; a picture taken outside the hold none.
        func moved(_ p:Picture) -> Double {
            let points=stride(from:CGFloat(8),to:x-40,by:8).flatMap {px in stride(from:CGFloat(8),to:h-8,by:8).map {(px,$0)}}
            return Double(points.filter {zip(p.rgb($0.0,$0.1),rest.rgb($0.0,$0.1)).map {abs($0-$1)}.reduce(0,+)>60}.count)/Double(points.count)
        }
        // From the bare cover: the shown book is lifted by a fifth, short of the quarter that moves the shelf, and book 2 shows below it.
        if let p=held("Held from the bare cover",from:app.coordinate(withNormalizedOffset:CGVector(dx:0.4,dy:0.75)),by:CGVector(dx:0,dy:-h*0.2)) {
            XCTAssertGreaterThan(moved(p),0.03,"bare: the picture shows the lifted cover")
            check(p,h*0.15,"bare: shown band");check(p,h*0.92,"bare: band of the cover sliding in")
        }
        // From the band, drifting sideways as a finger does: the shown band neither follows the drift nor bends at the finger.
        let onBand=app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.75)).withOffset(CGVector(dx:x,dy:0))
        if let p=held("Held from the band",from:onBand,by:CGVector(dx:20,dy:-h*0.2)) {
            XCTAssertGreaterThan(moved(p),0.03,"band: the picture shows the lifted cover")
            check(p,h*0.15,"band: shown band");check(p,h*0.55,"band: shown band at the finger");check(p,h*0.92,"band: band of the cover sliding in")
        }
        // A start too short to move the shelf: steep, so the band does not follow its first points either.
        let middle=app.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)).withOffset(CGVector(dx:x,dy:0))
        if let p=held("Held short on the band",from:middle,by:CGVector(dx:4,dy:-9)) {check(p,h*0.5-9,"short: band at the finger")}
    }
    @MainActor func testArrowKeysMoveAlongTheShelf() throws {
        let app=launch()
        app.typeKey(.downArrow,modifierFlags:[])
        if !app.buttons["shelf.new"].waitForExistence(timeout:5) {
            // Control: Return opens the book wherever this simulator delivers keys at all.
            app.typeKey(.return,modifierFlags:[])
            // The cover takes a moment to open, so only a cover still there after it proves the keys never arrived.
            if !app.buttons["cover.open"].waitForNonExistence(timeout:3) {throw XCTSkip("This simulator delivers no hardware keys to the app")}
        }
        XCTAssertTrue(app.buttons["shelf.new"].waitForExistence(timeout:5));XCTAssertFalse(app.buttons["cover.open"].exists)
        app.typeKey(.upArrow,modifierFlags:[])
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:5))
        XCTAssertEqual(app.buttons.matching(identifier:"cover.open").count,1,"The neighbour is a picture without a second Open book")
    }

    // On a small screen with the largest text a long title scrolls; reading it must not also move the shelf.
    @MainActor func testScrollingALongTitleLeavesTheShelfAlone() throws {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:15))
        app.buttons["cover.customize"].tap()
        let field=app.descendants(matching:.any).matching(identifier:"cover.settings.title").firstMatch;XCTAssertTrue(field.waitForExistence(timeout:10));field.tap()
        field.typeText("Meine Gedanken und Erinnerungen und Ideen fuer morgen und uebermorgen und die ganze Woche danach noch dazu")
        app.buttons["cover.settings.save"].tap();XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:10))
        let title=app.descendants(matching:.any).matching(identifier:"cover.title").firstMatch,open=app.buttons["cover.open"].frame,top=title.frame.minY
        guard title.frame.maxY>open.minY else {throw XCTSkip("The title fits on this screen")}
        let start=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:title.frame.minX+60,dy:open.minY-60))
        start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:0,dy:-app.frame.height*0.45)),withVelocity:.slow,thenHoldForDuration:0.3)
        XCTAssertFalse(app.buttons["shelf.new"].waitForExistence(timeout:3),"Scrolling the title moved the shelf")
        XCTAssertTrue(app.buttons["cover.open"].exists);XCTAssertLessThan(title.frame.minY,top-50,"The title scrolls")
    }
    @MainActor func testGermanLargeTextCoverCommandsRemainReachable() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch()
        let open=app.buttons["cover.open"],design=app.buttons["cover.customize"]
        XCTAssertTrue(open.waitForExistence(timeout:10));XCTAssertTrue(open.isHittable);XCTAssertTrue(design.isHittable)
        for button in [open,design] {XCTAssertGreaterThanOrEqual(button.frame.width,44);XCTAssertGreaterThanOrEqual(button.frame.height,44)}
        capture(app,"German largest text cover commands")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(open.isHittable);XCTAssertTrue(design.isHittable);capture(app,"German largest text landscape cover")
        open.tap();XCTAssertFalse(open.waitForExistence(timeout:2))
        XCUIDevice.shared.orientation = .portrait
    }


}
