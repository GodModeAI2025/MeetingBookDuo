import XCTest
final class EditorUITests: XCTestCase {
    // Feedback from the iPhone Duo: a turn started only at the very edge of the page. While reading, the finger takes hold of the leaf in the middle of the page; while typing, a sideways drag turns it when the finger lifts.
    @MainActor func testADragAcrossThePageTurnsIt() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Drag to turn "+UUID().uuidString)
        insertPage(app)
        func waitFor(_ button: String) {
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons[button])
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:10),.completed,button)
        }
        let page=app.otherElements["Canonical page"]
        let right=page.coordinate(withNormalizedOffset:CGVector(dx:0.65,dy:0.5)),left=page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.52))
        // The leaves of the page are drawn a moment after it appears; only then can a finger take one.
        func settle() {XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15));Thread.sleep(forTimeInterval:1)}
        for mode in ["Type","Read"] {
            selectEditorMode(mode,in:app);waitFor("Next page")
            right.press(forDuration:0.05,thenDragTo:left,withVelocity:.slow,thenHoldForDuration:0.1)
            XCTAssertTrue(app.folio(2).waitForExistence(timeout:10),mode);waitFor("Previous page")
            // Behind the last page and before the first there is nothing to turn to: such a pull leaves the book as it is. Build 17 stopped here before it was delivered.
            settle();right.press(forDuration:0.05,thenDragTo:left,withVelocity:.slow,thenHoldForDuration:0.1)
            Thread.sleep(forTimeInterval:1.5);XCTAssertTrue(app.folio(2).exists,mode)
            left.press(forDuration:0.05,thenDragTo:right,withVelocity:.slow,thenHoldForDuration:0.1)
            XCTAssertTrue(app.folio(1).waitForExistence(timeout:10),mode);waitFor("Next page")
            settle();left.press(forDuration:0.05,thenDragTo:right,withVelocity:.slow,thenHoldForDuration:0.1)
            Thread.sleep(forTimeInterval:1.5);XCTAssertTrue(app.folio(1).exists,mode)
        }
        // On a narrow page, as on the Duo, a pull of 30 points in the middle turns it only when the finger has taken the leaf: the sideways drag of earlier builds needs 48.
        // On a wide page the system lets so short a pull fall back; there the spread flow shows the taken leaf.
        if page.frame.width<500 {
            settle();right.press(forDuration:0.05,thenDragTo:right.withOffset(CGVector(dx:-30,dy:0)),withVelocity:.slow,thenHoldForDuration:0.1)
            XCTAssertTrue(app.folio(2).waitForExistence(timeout:10),"A short pull takes the leaf")
            waitFor("Previous page");app.buttons["Previous page"].firstMatch.tap()
            XCTAssertTrue(app.folio(1).waitForExistence(timeout:10));waitFor("Next page")
        }
        // While reading, a drag down the page is not a turn.
        settle();right.press(forDuration:0.05,thenDragTo:right.withOffset(CGVector(dx:-20,dy:200)),withVelocity:.slow,thenHoldForDuration:0.1)
        Thread.sleep(forTimeInterval:1.5);XCTAssertTrue(app.folio(1).exists);XCTAssertFalse(app.folio(2).exists)
        // While typing, a short drag, a drag down the page and a tap leave the page where it is; the tap starts a block as before.
        selectEditorMode("Type",in:app);waitFor("Next page")
        right.press(forDuration:0.05,thenDragTo:right.withOffset(CGVector(dx:-30,dy:0)),withVelocity:.slow,thenHoldForDuration:0.1)
        right.press(forDuration:0.05,thenDragTo:right.withOffset(CGVector(dx:-40,dy:160)),withVelocity:.slow,thenHoldForDuration:0.1)
        Thread.sleep(forTimeInterval:1)
        XCTAssertTrue(app.folio(1).exists);XCTAssertFalse(app.folio(2).exists)
        page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        if app.buttons["editor.keyboard.dismiss"].exists {app.buttons["editor.keyboard.dismiss"].tap()}
        // Where the finger draws, as in the simulator without a Pencil, the same drag is a stroke and the page stays.
        selectEditorMode("Draw",in:app);waitFor("Next page")
        right.press(forDuration:0.05,thenDragTo:left,withVelocity:.slow,thenHoldForDuration:0.1)
        Thread.sleep(forTimeInterval:2)
        XCTAssertTrue(app.folio(1).exists);XCTAssertFalse(app.folio(2).exists)
    }
    // Feedback from the iPhone Duo: almost any movement of a finger that does not draw should take hold of the paper. On an open spread the finger takes the leaf under it,
    // on the page being read and on the page beside it, and the book moves on by one spread. The pulls run slanted by about 20 degrees; from about 35 degrees on UIKit leaves the drag to the page.
    @MainActor func testAFingerTakesALeafOfTheOpenSpreadOnce() throws {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Spread grab "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        let paper=app.otherElements["notebook.paper"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout:10))
        try XCTSkipIf(paper.frame.width<1000,"An open spread needs a wide window")
        for _ in 0..<4 {insertPage(app)}
        selectEditorMode("Read",in:app)
        func pull(from: CGVector,to: CGVector,hold: TimeInterval=0.1) {
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["editor.mode"])
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:15),.completed)
            XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15),"The leaves are prepared")
            Thread.sleep(forTimeInterval:1)
            paper.coordinate(withNormalizedOffset:from).press(forDuration:0.05,thenDragTo:paper.coordinate(withNormalizedOffset:to),withVelocity:.slow,thenHoldForDuration:hold)
        }
        func shows(_ pages: [Int],not other: [Int],_ message: String) {
            for page in pages {XCTAssertTrue(app.folio(page).waitForExistence(timeout:10),message)}
            Thread.sleep(forTimeInterval:2)
            for page in other {XCTAssertFalse(app.folio(page).exists,message)}
        }
        // Page 1 lies alone on the right.
        pull(from:CGVector(dx:0.7,dy:0.3),to:CGVector(dx:0.35,dy:0.5));shows([2,3],not:[1,4],"The page being read is taken and the book moves on by one spread")
        pull(from:CGVector(dx:0.7,dy:0.3),to:CGVector(dx:0.35,dy:0.5));shows([4,5],not:[2,3],"The right page of the next spread is taken")
        pull(from:CGVector(dx:0.3,dy:0.3),to:CGVector(dx:0.65,dy:0.5));shows([2,3],not:[1,4],"The left page is taken and the book moves back by one spread")
        // A short pull that is held and let go falls back with the leaf. The sideways drag of earlier builds would have turned the page: it needs only 48 points.
        pull(from:CGVector(dx:0.7,dy:0.5),to:CGVector(dx:0.64,dy:0.5),hold:1);shows([2,3],not:[4,5],"A leaf pulled a little and let go falls back")
    }
    // Wishes from the device: inserting a page asks for its template and shows the new page; the foot of a page names how many pages the book has;
    // a page overview opens any page; the More menu does not repeat what stands on the rail.
    @MainActor func testAnInsertedPageIsChosenAndShownAndTheOverviewOpensPages() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Insert and overview "+UUID().uuidString)
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10));XCTAssertTrue(app.folio(of:1).exists)
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        useLinedTemplate(app)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:15),"The inserted page is the one shown")
        XCTAssertTrue(app.folio(of:2).waitForExistence(timeout:5))
        let previous=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Previous page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[previous],timeout:20),.completed)
        openEditorPageMenu(app);app.buttons["Page overview"].tap()
        XCTAssertTrue(app.staticTexts["Pages: 2"].waitForExistence(timeout:10))
        let first=app.buttons["overview.page.1"];XCTAssertTrue(first.waitForExistence(timeout:5))
        XCTAssertTrue(app.buttons["overview.page.2"].isSelected,"The open page is marked")
        let picture=XCTAttachment(screenshot:app.screenshot());picture.name="Page overview";picture.lifetime = .keepAlways;add(picture)
        first.tap()
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:15))
        let next=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Next page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[next],timeout:20),.completed)
        if app.buttons["editor.next"].isHittable {
            app.buttons["editor.more"].tap()
            XCTAssertTrue(app.buttons["cover.close"].waitForExistence(timeout:5))
            XCTAssertEqual(app.buttons.matching(identifier:"editor.next").count,1,"Next page stands on the rail only")
            XCTAssertEqual(app.buttons.matching(identifier:"editor.undo").count,1);XCTAssertEqual(app.buttons.matching(identifier:"editor.bookmark").count,1)
        }
    }
    // Build 32: "Seite einfügen müssten auch hier gehen." Insert offers a new page as Edit page does.
    @MainActor func testInsertOffersANewPage() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Insert a page "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        XCTAssertTrue(app.folio(of:1).waitForExistence(timeout:10))
        openEditorPageMenu(app,"editor.insertMenu")
        let entry=app.buttons["Insert page"];XCTAssertTrue(entry.waitForExistence(timeout:5),"Insert offers a new page");entry.tap()
        useLinedTemplate(app)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:15),"The new page is the one shown");XCTAssertTrue(app.folio(of:2).waitForExistence(timeout:5))
        openEditorPageMenu(app,"editor.pageActions");XCTAssertTrue(app.buttons["Insert page"].waitForExistence(timeout:5),"Edit page keeps it")
    }
    // Wish from the device: move and remove pages in the overview. The open page is the marked one, so its number tells where it went.
    @MainActor func testThePageOverviewMovesAndRemovesAPage() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Move and remove "+UUID().uuidString)
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        useLinedTemplate(app)
        XCTAssertTrue(app.folio(of:2).waitForExistence(timeout:15))
        let settled=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Previous page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[settled],timeout:20),.completed)
        // A word marks the open page, so removing it instead of the chosen one fails below.
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Kept")
        app.buttons["editor.keyboard.dismiss"].tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10))
        openEditorPageMenu(app);app.buttons["Page overview"].tap()
        let first=app.buttons["overview.page.1"],second=app.buttons["overview.page.2"]
        XCTAssertTrue(second.waitForExistence(timeout:10));XCTAssertTrue(second.isSelected)
        // A menu entry answers to its identifier on some systems and only to its title on others.
        func choose(_ identifier: String,_ title: String,on cell: XCUIElement) {
            cell.press(forDuration:1.2)
            let named=app.buttons[identifier],titled=app.buttons[title]
            XCTAssertTrue(named.waitForExistence(timeout:5) || titled.waitForExistence(timeout:5),title)
            (named.exists ? named : titled).tap()
        }
        // The first page has no page before it: its menu offers the move after the next page and not the one before the previous.
        first.press(forDuration:1.2)
        let after=app.buttons["overview.moveAfter"],afterTitled=app.buttons["Move after next page"]
        XCTAssertTrue(after.waitForExistence(timeout:5) || afterTitled.waitForExistence(timeout:5),"Move after next page")
        XCTAssertFalse(app.buttons["overview.moveBefore"].exists || app.buttons["Move before previous page"].exists,"Nothing stands before the first page")
        (after.exists ? after : afterTitled).tap()
        let moved=XCTNSPredicateExpectation(predicate:NSPredicate(format:"selected == true"),object:first)
        XCTAssertEqual(XCTWaiter.wait(for:[moved],timeout:15),.completed,"The open page stands first now")
        XCTAssertFalse(second.isSelected)
        choose("overview.remove","Remove page",on:second)
        let confirm=app.buttons["overview.confirmRemove"].firstMatch,sheet=app.sheets.buttons["Remove page"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout:5) || sheet.waitForExistence(timeout:5),"A removal asks first")
        (confirm.exists ? confirm : sheet).tap()
        XCTAssertTrue(app.staticTexts["Pages: 1"].waitForExistence(timeout:15))
        XCTAssertTrue(first.isSelected,"The open page stays");XCTAssertFalse(second.exists)
        app.buttons["overview.close"].tap()
        XCTAssertTrue(app.folio(of:1).waitForExistence(timeout:15))
        let kept=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in (app.textViews.firstMatch.value as? String)?.contains("Kept") == true},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[kept],timeout:10),.completed,"The page shown is the one with the word: \(String(describing:app.textViews.firstMatch.value))")
    }
    // The overview can change a note that is not on screen. The book then shows that note, so Undo on the rail takes back what was just done there.
    @MainActor func testAnOverviewChangeInAnotherNoteBringsThatNoteForward() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"First note");createNote(app,title:"Second note")
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        useLinedTemplate(app)
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:15));XCTAssertTrue(app.folio(of:3).waitForExistence(timeout:5))
        func settle(_ button: String) {
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons[button].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed,button)
        }
        settle("Previous page")
        showLibraryIfNeeded(app)
        let row=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label CONTAINS %@","notebook.hit.","First note")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:10));row.tap()
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:15))
        settle("Next page")
        openEditorPageMenu(app);app.buttons["Page overview"].tap()
        let second=app.buttons["overview.page.2"],third=app.buttons["overview.page.3"]
        XCTAssertTrue(third.waitForExistence(timeout:10));XCTAssertTrue(app.buttons["overview.page.1"].isSelected,"The first note is the one on screen")
        third.press(forDuration:1.2)
        let named=app.buttons["overview.moveBefore"],titled=app.buttons["Move before previous page"]
        XCTAssertTrue(named.waitForExistence(timeout:5) || titled.waitForExistence(timeout:5));(named.exists ? named : titled).tap()
        let shown=XCTNSPredicateExpectation(predicate:NSPredicate(format:"selected == true"),object:second)
        XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:20),.completed,"The moved page of the other note stands second and is the one shown")
        app.buttons["overview.close"].tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:15),"The book shows the note that was changed")
        let undo=app.buttons["editor.undo"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:undo)],timeout:20),.completed,"Undo belongs to the changed note")
        undo.tap()
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:15),"Undo takes the move back: the page shown stands third again")
        let picture=XCTAttachment(screenshot:app.screenshot());picture.name="After undoing a move in another note";picture.lifetime = .keepAlways;add(picture)
    }
    // Feedback from the device: lists and titles while writing, and a way back to normal text. The menu stands in the bar above the keyboard.
    @MainActor func testAParagraphBecomesAListATitleAndNormalAgain() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Paragraph styles "+UUID().uuidString)
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Milk")
        func style(_ name: String,gives expected: String) {
            let menu=app.buttons["editor.keyboard.paragraph"];XCTAssertTrue(menu.waitForExistence(timeout:10),name);menu.tap()
            let item=app.buttons[name];XCTAssertTrue(item.waitForExistence(timeout:5),name);item.tap()
            let shown=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.textViews.firstMatch.value as? String == expected},object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:10),.completed,"\(name): \(String(describing:app.textViews.firstMatch.value))")
        }
        style("Bulleted list",gives:"\u{2022} Milk")
        app.textViews.firstMatch.typeText("\nBread")
        style("Checklist",gives:"\u{2022} Milk\n\u{2610} Bread")
        let boxes=XCTAttachment(screenshot:app.screenshot());boxes.name="Bullet and checklist";boxes.lifetime = .keepAlways;add(boxes)
        // A tap on the box ticks the item. The block shows its two lines and one free row, so the second line lies at half its height.
        app.textViews.firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.5)).withOffset(CGVector(dx:6,dy:0)).tap()
        let ticked=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.textViews.firstMatch.value as? String == "\u{2022} Milk\n\u{2611} Bread"},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[ticked],timeout:10),.completed,"\(String(describing:app.textViews.firstMatch.value))")
        style("Heading",gives:"\u{2022} Milk\n\u{2060}Bread")
        let picture=XCTAttachment(screenshot:app.screenshot());picture.name="Bullet and heading";picture.lifetime = .keepAlways;add(picture)
        style("Normal text",gives:"\u{2022} Milk\nBread")
        // The page menu above the keyboard knows the overview too.
        openEditorPageMenu(app)
        XCTAssertTrue(app.buttons["Page overview"].waitForExistence(timeout:5));app.buttons["Page overview"].tap()
        XCTAssertTrue(app.staticTexts["Pages: 1"].waitForExistence(timeout:10))
    }
    // Feedback on Build 20: "Add date" in the page menu writes today's date on the first free line of the page, "Remove date" takes it away again.
    @MainActor func testThePageMenuAddsTheDateAndRemovesItAgain() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Date "+UUID().uuidString)
        selectEditorMode("Type",in:app)
        // The second line is written; the first stays free for the date.
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let milk=app.textViews.firstMatch;XCTAssertTrue(milk.waitForExistence(timeout:10));milk.typeText("Milk")
        let today=Date.now.formatted(Date.FormatStyle(date:.long,time:.omitted,locale:Locale(identifier:"en_US")))
        func shown(_ value: String) -> XCUIElement {app.textViews.matching(NSPredicate(format:"value == %@",value)).firstMatch}
        // With the keyboard up the menu sits above it.
        XCTAssertTrue(app.buttons["editor.keyboard.pageMenu"].waitForExistence(timeout:10))
        // Feedback on Build 31: the date stands first in Insert, next to the button, and the other entries follow. Inside a submenu the entries keep their names and lose their identifiers.
        func first(_ item: XCUIElement) {
            let button=app.buttons["editor.keyboard.pageMenu"].frame,next=app.buttons["Import image"]
            XCTAssertTrue(next.waitForExistence(timeout:5));XCTAssertLessThan(abs(item.frame.midY-button.midY),abs(next.frame.midY-button.midY),"\(item.label) before the other entries: \(item.frame), \(next.frame), button \(button)")
        }
        openEditorPageMenu(app,"editor.insertMenu")
        let adding=app.buttons["Add date"];XCTAssertTrue(adding.waitForExistence(timeout:5));first(adding);adding.tap()
        XCTAssertTrue(shown(today).waitForExistence(timeout:10),"\(app.textViews.allElementsBoundByIndex.map { String(describing:$0.value) })")
        XCTAssertTrue(shown(today).frame.maxY<=shown("Milk").frame.minY+1)
        // Typing goes on in the written line and leaves the date alone.
        shown("Milk").tap();app.typeText("s")
        XCTAssertTrue(shown("Milks").waitForExistence(timeout:10));XCTAssertTrue(shown(today).exists)
        let picture=XCTAttachment(screenshot:app.screenshot());picture.name="Date on the first line";picture.lifetime = .keepAlways;add(picture)
        openEditorPageMenu(app,"editor.insertMenu")
        let remove=app.buttons["Remove date"];XCTAssertTrue(remove.waitForExistence(timeout:5));first(remove);remove.tap()
        let gone=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in !shown(today).exists},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[gone],timeout:10),.completed);XCTAssertTrue(shown("Milks").exists)
        openEditorPageMenu(app,"editor.insertMenu");XCTAssertTrue(app.buttons["Add date"].waitForExistence(timeout:5))
    }
    // Seen on Build 32 on the Duo: "Seite oder Bild einsetzen" answered a clipboard without either with "Diese Datei ist ungültig oder zu groß."
    // The entry is named after the clipboard and is always open: a copy made in an app beside this one is not announced here, so a greyed entry could stay grey over a full clipboard.
    @MainActor func testTheClipboardEntrySaysWhenThereIsNothingToPaste() {
        XCUIDevice.shared.orientation = .portrait
        UIPasteboard.general.items=[]
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Clipboard")
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app)
        if app.buttons["notebook.closeIndex"].exists {app.buttons["notebook.closeIndex"].tap()}
        XCTAssertTrue(app.buttons["editor.pageMenu"].waitForExistence(timeout:20))
        openEditorPageMenu(app,"editor.insertMenu")
        let item=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Aus der Zwischenablage'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout:5),"The entry names the clipboard")
        XCTAssertTrue(item.isEnabled,"The entry is open whatever the clipboard holds")
        keep(app,"Clipboard entry");item.tap()
        let alert=app.alerts.firstMatch;XCTAssertTrue(alert.waitForExistence(timeout:10),"An empty clipboard answers in words")
        XCTAssertTrue(alert.staticTexts["In der Zwischenablage liegt keine Seite und kein Bild."].exists,"\(alert.staticTexts.allElementsBoundByIndex.map(\.label))")
        keep(app,"Nothing to paste");alert.buttons["OK"].tap()
    }
    // Seen on Build 32: on a page typed full "Datum hinzufügen" was greyed out without a word. The date would push the last line onto a new page, so the entry says that no line is free.
    @MainActor func testAFullPageSaysWhyItTakesNoDate() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Full "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.09)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10))
        text.typeText((1...21).map { "Line \($0)" }.joined(separator:"\n"))
        // Above the keyboard, where the outer Duo display leaves the least room, the entry with its reason still lets every other one stand in reach.
        openEditorPageMenu(app,"editor.insertMenu")
        let keyboard=app.keyboards.firstMatch.frame
        for name in ["Add date","Insert page","Insert from sources","Import image","Add board","From clipboard"] {
            let entry=app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout:5) && entry.isHittable,"\(name) is in reach");if keyboard.height>100 {XCTAssertLessThanOrEqual(entry.frame.maxY,keyboard.minY+1,"\(name) stands above the keyboard: \(entry.frame)")}
        }
        keep(app,"Insert above the keyboard on a full page");app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:0.15)).tap();Thread.sleep(forTimeInterval:1)
        app.buttons["editor.keyboard.dismiss"].tap();XCTAssertTrue(app.buttons["editor.pageMenu"].waitForExistence(timeout:10));Thread.sleep(forTimeInterval:1)
        XCTAssertTrue(app.folio(of:1).exists,"The lines fill the page and run onto no second one")
        openEditorPageMenu(app,"editor.insertMenu")
        let adding=app.buttons.matching(NSPredicate(format:"label BEGINSWITH 'Add date'")).firstMatch
        XCTAssertTrue(adding.waitForExistence(timeout:5));XCTAssertFalse(adding.isEnabled,"A full page takes no date")
        XCTAssertTrue(adding.label.contains("This page is full") || app.staticTexts["This page is full"].exists,"and the entry says why: \(adding.label)")
        keep(app,"Add date on a full page")
    }
    // On the outer Duo display the page menu and its submenus fit their room in German, above the keyboard too: no entry needs a swipe.
    @MainActor func testEveryPageMenuEntryIsWithinReachInGerman() throws {
        // On the iPad the shortcut bar above the keyboard has a Wiederholen of its own, which the lookup would find.
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,"The outer Duo display is a phone")
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Menu "+UUID().uuidString)
        // createNote finds its buttons by their English names, so German starts on the note it made.
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app)
        if app.buttons["notebook.closeIndex"].exists {app.buttons["notebook.closeIndex"].tap()}
        let main=["editor.insertMenu","editor.pageOverview","Wiederholen","Lokal speichern","editor.pageActions","editor.pageOptions"]
        let submenus=[("editor.insertMenu",["Datum hinzufügen","Seite einfügen","Aus Quellen einfügen","Bild importieren","Tafel hinzufügen","Aus der Zwischenablage"]),("editor.pageActions",["Seite einfügen","Seite duplizieren","Seite kopieren","Seite leeren","Seite entfernen"]),("editor.pageOptions",["Vergrößerte Leseansicht"])]
        func reachable(_ items: [String],_ name: String) {
            // The plus above the keyboard is named like the menu entry; only the menu counts here.
            // An entry with a second line carries it in its label.
            func named(_ id: String) -> NSPredicate { NSPredicate(format:"(identifier == %@ OR label == %@ OR label BEGINSWITH %@) AND identifier != 'editor.keyboard.sources'",id,id,id+", ") }
            for id in items {
                let item=app.descendants(matching:.any).matching(named(id)).firstMatch
                XCTAssertTrue(item.waitForExistence(timeout:5),"\(name): \(id)");XCTAssertTrue(item.isHittable,"\(name): \(id)")
                // A row cut by the edge of the menu still counts as hittable, so it must lie whole inside the menu's visible frame.
                let room=app.otherElements.containing(named(id)).allElementsBoundByIndex.map(\.frame).min { $0.height<$1.height } ?? .zero
                XCTAssertTrue(room.insetBy(dx:-1,dy:-1).contains(item.frame),"\(name): \(id) at \(item.frame) lies beyond the room of the menu \(room)")
            }
            keep(app,name);app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:0.15)).tap()
            XCTAssertTrue(app.descendants(matching:.any).matching(named(items[0])).firstMatch.waitForNonExistence(timeout:5),"\(name) closes")
        }
        func check(_ place: String,keyboard: Bool) {
            func open(_ submenu: String?=nil) {
                // Above the keyboard the bar's own menu must open, not the rail's once the keyboard went down.
                if keyboard {XCTAssertTrue(app.keyboards.firstMatch.frame.height>100,"The keyboard is up");XCTAssertTrue(app.buttons["editor.keyboard.pageMenu"].isHittable)}
                openEditorPageMenu(app,submenu)
            }
            open();reachable(main,"Page menu, "+place)
            for (submenu,items) in submenus {open(submenu);reachable(items,submenu+", "+place)}
        }
        check("keyboard down",keyboard:false)
        selectEditorMode("Schreiben",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        XCTAssertTrue(app.buttons["editor.keyboard.pageMenu"].waitForExistence(timeout:10))
        check("keyboard up",keyboard:true)
    }
    // With the first line written the date goes above it into the same block, while the caret is in it, and Undo keeps the caret in that text. The rail's menu does the same once the keyboard is down.
    @MainActor func testTheDateGoesAboveAWrittenFirstLineWhileTyping() {dateAboveFirstLine(innerDuo:false)}
    @MainActor func testTheDateGoesAboveAWrittenFirstLineOnTheInnerDuoDisplay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");dateAboveFirstLine(innerDuo:true)
    }
    @MainActor private func dateAboveFirstLine(innerDuo: Bool) {
        XCUIDevice.shared.orientation=innerDuo ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if innerDuo {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,33,flat"}
        app.launch();openBookIfNeeded(app);createNote(app,title:"Dated "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.09)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Tea")
        let today=Date.now.formatted(Date.FormatStyle(date:.long,time:.omitted,locale:Locale(identifier:"en_US")))
        func becomes(_ check: @escaping (String) -> Bool,_ name: String) {
            let done=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.textViews.count == 1 && check(app.textViews.firstMatch.value as? String ?? "")},object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[done],timeout:10),.completed,"\(name): \(app.textViews.allElementsBoundByIndex.map { String(describing:$0.value) })")
        }
        func pageMenu(_ id: String) {openEditorPageMenu(app,"editor.insertMenu");let item=app.buttons[id];XCTAssertTrue(item.waitForExistence(timeout:5),id);item.tap()}
        pageMenu("Add date");becomes({ $0 == today+"\nTea" },"date above")
        // The caret stays in the block, and what is typed next leaves the date as it is.
        app.typeText("s");becomes({ $0.hasPrefix(today+"\n") && $0.components(separatedBy:today).count == 2 && $0.contains("Teas") },"typing after the date")
        let picture=XCTAttachment(screenshot:app.screenshot());picture.name="Date above the first line";picture.lifetime = .keepAlways;add(picture)
        pageMenu("Remove date");becomes({ $0 == "Teas" },"date removed")
        // Undo brings the date back with the caret after "Teas", not inside the date ("Novsember").
        // The button is enabled while the removal still saves, and an Undo then is refused as busy.
        let undo=app.buttons["editor.keyboard.undo"];Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:undo)],timeout:10),.completed);undo.tap()
        becomes({ $0 == today+"\nTeas" },"removal undone");app.typeText("!");becomes({ $0 == today+"\nTeas!" },"typing after the undo")
        pageMenu("Remove date");becomes({ $0 == "Teas!" },"date removed again")
        app.typeText("?");becomes({ $0 == "Teas!?" },"typing after the removal")
        // The rail's menu, with the keyboard down.
        let dismiss=app.buttons["editor.keyboard.dismiss"];if dismiss.exists && dismiss.isHittable {dismiss.tap()}
        XCTAssertTrue(app.buttons["editor.pageMenu"].waitForExistence(timeout:10))
        pageMenu("Add date");becomes({ $0 == today+"\nTeas!?" },"date from the rail")
        pageMenu("Remove date");becomes({ $0 == "Teas!?" },"removed from the rail")
    }
    // In drawing mode the canvas holds the focus. Leaving the page must take it away without stalling the app.
    @MainActor func testAPageChangeInDrawingModeKeepsTheAppResponsive() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Draw and turn "+UUID().uuidString)
        insertPage(app)
        let neighborReady=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Next page"])
        XCTAssertEqual(XCTWaiter.wait(for:[neighborReady],timeout:10),.completed)
        selectEditorMode("Draw",in:app)
        let page=app.otherElements["Canonical page"]
        func stroke() { page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.3)).press(forDuration:0.05,thenDragTo:page.coordinate(withNormalizedOffset:CGVector(dx:0.6,dy:0.4))) }
        func turnAwayAndBack() {
            app.buttons["Next page"].tap();XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
            app.buttons["Previous page"].tap();XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        }
        // Whether ink crosses the middle of the stroke's way, read from the picture: the chosen state of a button says nothing about the canvas.
        func inked(_ wanted: Bool) -> Bool {
            for _ in 0..<12 {
                let shot=app.screenshot().image,scale=shot.scale,frame=page.frame,x=frame.minX+frame.width*0.45
                let cg=shot.cgImage!,data=cg.dataProvider!.data!,bytes=CFDataGetBytePtr(data)!
                let found=stride(from:frame.minY+frame.height*0.25,to:frame.minY+frame.height*0.45,by:0.5).contains { y in
                    let o=Int(y*scale)*cg.bytesPerRow+Int(x*scale)*cg.bitsPerPixel/8;return (0..<4).reduce(0){$0+Int(bytes[o+$1])}<255+240
                }
                if found == wanted { return true }
                Thread.sleep(forTimeInterval:0.5)
            }
            return false
        }
        stroke();turnAwayAndBack()
        XCTAssertTrue(inked(true),"The stroke is on the page after the turn")
        let drawn=XCTAttachment(screenshot:app.screenshot());drawn.name="Drawing mode after a stroke";drawn.lifetime = .keepAlways;add(drawn)
        // Feedback on Build 31: the eraser is a mode of its own in the mode menu, after Draw. On a narrow display the system palette folds to one button and hides its own.
        XCTAssertFalse(app.buttons["editor.eraser"].exists,"The eraser left the rail for the mode menu")
        // On the outer display of the Duo the head of the column belongs to the status items, and the bookmark waits in the More menu.
        let railBookmark=UIDevice.current.userInterfaceIdiom != .phone
        XCTAssertEqual(app.buttons["editor.bookmark"].exists,railBookmark,"The bookmark keeps its own place on the rail where the full rail fits")
        // Whether the mode menu ticks Erase. The menu is closed again with Draw or Erase, whichever is asked for next.
        func erasing(_ value: Bool) -> Bool {
            app.buttons["editor.mode"].tap();let erase=app.buttons["Erase"]
            guard erase.waitForExistence(timeout:5) else { return false }
            return erase.isSelected == value && app.buttons["Draw"].isSelected != value
        }
        // The palette repeats its pen when it comes back after a page turn. The eraser stays on through that and still rubs out.
        selectEditorMode("Erase",in:app);turnAwayAndBack()
        XCTAssertTrue(erasing(true),"The eraser stays on across a page turn");app.buttons["Erase"].tap();XCTAssertTrue(inked(true))
        stroke();XCTAssertTrue(inked(false),"The eraser rubs the stroke out")
        let rubbed=XCTAttachment(screenshot:app.screenshot());rubbed.name="After the eraser went over the stroke";rubbed.lifetime = .keepAlways;add(rubbed)
        selectEditorMode("Draw",in:app);XCTAssertTrue(erasing(false),"Draw puts the eraser down");app.buttons["Draw"].tap()
        stroke();XCTAssertTrue(inked(true),"Put down, the pen draws again")
        // A menu of the rail must not bring a keyboard up under it while the canvas has the focus.
        XCTAssertTrue(app.otherElements["Drawing-Palette"].exists,"The system palette stays with the canvas")
        app.buttons["editor.mode"].tap();XCTAssertTrue(app.buttons["Read"].waitForExistence(timeout:5))
        XCTAssertFalse(app.keyboards.firstMatch.waitForExistence(timeout:2),"No keyboard under the mode menu");app.buttons["Read"].tap()
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10));XCTAssertEqual(app.buttons["editor.bookmark"].exists,railBookmark)
    }
    // Feedback from the iPhone Duo: zoom into a page. A pinch enlarges the page in every mode; a page change shows the next page whole.
    @MainActor func testAPinchZoomsThePageAndAPageChangeShowsItWhole() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Zoom "+UUID().uuidString)
        insertPage(app)
        let neighborReady=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Next page"])
        XCTAssertEqual(XCTWaiter.wait(for:[neighborReady],timeout:10),.completed)
        let page=app.otherElements["Canonical page"],viewport=app.scrollViews["editor.viewport"]
        XCTAssertTrue(page.waitForExistence(timeout:10))
        selectEditorMode("Type",in:app)
        let whole=page.frame.width
        func enlarged() -> XCTestExpectation {XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in page.frame.width>whole*1.5},object:nil)}
        func entire() -> XCTestExpectation {XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.otherElements["Canonical page"].frame.width<whole*1.1},object:nil)}
        viewport.pinch(withScale:2.2,velocity:2)
        XCTAssertEqual(XCTWaiter.wait(for:[enlarged()],timeout:5),.completed,"Type: the pinch enlarges the page")
        viewport.pinch(withScale:0.3,velocity:-2)
        XCTAssertEqual(XCTWaiter.wait(for:[entire()],timeout:5),.completed,"Type: pinching in shows the whole page again; whole=\(whole) page=\(page.frame)")
        // In drawing mode on an iPad the tool palette floats over the page, and a test finger that starts far out lands on it. So this mode only zooms in here, and the next one zooms out.
        selectEditorMode("Draw",in:app)
        viewport.pinch(withScale:2.2,velocity:2)
        XCTAssertEqual(XCTWaiter.wait(for:[enlarged()],timeout:5),.completed,"Draw: the pinch enlarges the page")
        selectEditorMode("Read",in:app)
        XCTAssertEqual(XCTWaiter.wait(for:[enlarged()],timeout:5),.completed,"The zoom stays when the mode changes")
        viewport.pinch(withScale:0.3,velocity:-2)
        XCTAssertEqual(XCTWaiter.wait(for:[entire()],timeout:5),.completed,"Read: pinching in shows the whole page again; whole=\(whole) page=\(page.frame)")
        viewport.pinch(withScale:2.2,velocity:2)
        XCTAssertEqual(XCTWaiter.wait(for:[enlarged()],timeout:5),.completed,"Read: the pinch enlarges the page")
        let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name="Zoomed page";attachment.lifetime = .keepAlways;add(attachment)
        app.buttons["Next page"].tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        XCTAssertEqual(XCTWaiter.wait(for:[entire()],timeout:5),.completed,"The next page is shown whole")
    }
    @MainActor func testKeyboardNextAndReturnPreserveNativeText() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TRACE_NAVIGATION":"1"]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Keyboard navigation "+UUID().uuidString)
        insertPage(app)
        let neighborReady=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Next page"])
        XCTAssertEqual(XCTWaiter.wait(for:[neighborReady],timeout:10),.completed)
        app.buttons["Next page"].tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let neighborText="Neighbor target Ω"
        app.textViews.firstMatch.typeText(neighborText)
        selectEditorMode("Read",in:app)
        app.buttons["Previous page"].tap()
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch
        XCTAssertTrue(text.waitForExistence(timeout:10))
        let value="Größe ÄÖÜ ß Ω ✓\nUntere Zeile Café 👋"
        text.typeText(value)
        let keyboard=app.keyboards.firstMatch
        let softwareKeyboard=NSPredicate {_,_ in keyboard.exists && keyboard.frame.height>100 && app.windows.firstMatch.frame.intersects(keyboard.frame)}
        guard XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:softwareKeyboard,object:nil)],timeout:10) == .completed else {XCTFail("A real software keyboard must intersect the app window");return}
        XCTAssertEqual(text.value as? String,value)
        func capture(_ name: String) {
            let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
            let tree=XCTAttachment(string:app.debugDescription);tree.name=name+" hierarchy";tree.lifetime = .keepAlways;add(tree)
        }
        capture("Keyboard and commands before Next")
        for button in [app.buttons["editor.keyboard.dismiss"],app.buttons["editor.keyboard.mode"],app.buttons["Previous page"],app.buttons["Next page"],app.buttons["Undo"],app.buttons["editor.keyboard.pageMenu"]] {
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.width,44);XCTAssertGreaterThanOrEqual(button.frame.height,44)
            XCTAssertLessThanOrEqual(button.frame.maxY,app.keyboards.firstMatch.frame.minY+1)
        }
        XCTAssertFalse(app.buttons["editor.mode"].isHittable)
        let next=app.buttons["Next page"]
        XCTAssertTrue(next.isEnabled);XCTAssertTrue(next.isHittable);next.tap()
        let neighborSelected=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.textViews.firstMatch.value as? String == neighborText},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[neighborSelected],timeout:10),.completed)
        capture("Existing neighbor selected after Next")
        let previous=app.buttons["Previous page"]
        XCTAssertTrue(previous.isHittable);previous.tap()
        let sourceSelected=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in text.value as? String == value},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[sourceSelected],timeout:10),.completed)
        XCTAssertTrue(text.waitForExistence(timeout:10));XCTAssertEqual(text.value as? String,value)
        text.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:softwareKeyboard,object:nil)],timeout:10),.completed)
        capture("Returned exact Unicode and native caret")
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app)
        selectEditorMode("Schreiben",in:app)
        let reopenedText=app.textViews.firstMatch
        XCTAssertTrue(reopenedText.waitForExistence(timeout:10));reopenedText.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:softwareKeyboard,object:nil)],timeout:10),.completed)
        let dismiss=app.buttons["editor.keyboard.dismiss"]
        XCTAssertTrue(dismiss.waitForExistence(timeout:10));XCTAssertEqual(dismiss.label,"Tastatur ausblenden")
        capture("German keyboard dismissal accessibility label")
    }
    @MainActor func testNativeTypingResizeAndReopen() {
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"];app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        let title="Native-"+UUID().uuidString
        createNote(app,title:title)
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Native Unicode Äß e\u{301} 👩🏽‍💻\nSecond line")
        let typed=XCTAttachment(screenshot:app.screenshot());typed.name="Native text hardware-input caret";typed.lifetime = .keepAlways;add(typed)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(text.exists)
        openEditorPageMenu(app);app.buttons["Save locally"].tap()
        XCTAssertTrue(app.staticTexts["Saved locally"].waitForExistence(timeout:10))
        let landscape=NSPredicate { _,_ in app.windows.firstMatch.frame.width>app.windows.firstMatch.frame.height }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:landscape,object:nil)],timeout:10),.completed)
        Thread.sleep(forTimeInterval:2)
        let viewport=app.scrollViews["editor.viewport"].frame
        XCTAssertGreaterThanOrEqual(viewport.height,110)
        XCTAssertGreaterThan(text.frame.intersection(viewport).height,0)
        text.typeText("!");text.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(text.value as? String,"Native Unicode Äß e\u{301} 👩🏽‍💻\nSecond line")
        let state=XCTAttachment(string:"Window: \(app.windows.firstMatch.frame); viewport: \(viewport); text: \(text.frame); software keyboard: \(app.keyboards.firstMatch.exists)")
        state.name="Stable landscape viewport readback";state.lifetime = .keepAlways;add(state)
        let rotated=XCTAttachment(screenshot:XCUIScreen.main.screenshot());rotated.name="Stable full-screen landscape after save";rotated.lifetime = .keepAlways;add(rotated)
        app.buttons["editor.keyboard.dismiss"].tap()
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let restored=XCTAttachment(screenshot:XCUIScreen.main.screenshot());restored.name="Landscape navigation restored after keyboard dismissal";restored.lifetime = .keepAlways;add(restored)
        XCUIDevice.shared.orientation = .portrait
        app.terminate();app.launch();openBookIfNeeded(app)
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10))
        XCTAssertTrue(text.waitForExistence(timeout:10));XCTAssertEqual(text.value as? String,"Native Unicode Äß e\u{301} 👩🏽‍💻\nSecond line")
    }
}

extension EditorUITests {
    @MainActor func testNativeLeafForwardBackwardAndCancelledPartialTurn() {nativeLeafFlow(landscape:false)}
    @MainActor func testNativeSpreadForwardBackwardAndCancelledPartialTurn() {nativeLeafFlow(landscape:true)}
    /// A pull towards a page that does not exist turns nothing, and the book turns as before afterwards. On an iPhone Duo such a pull began a turn with no leaf to show, and UIKit stopped the app.
    /// In the simulator UIKit refuses the pull before it begins; MEETINGBOOK_TEST_UNGUARDED_TURN takes that refusal away, so the pull really begins here.
    @MainActor func testAPullPastTheEndsOfTheBookTurnsNothing() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_UNGUARDED_TURN":"1"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Ends of the book")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);selectEditorMode("Read",in:app)
        let pager=app.otherElements["notebook.leafPager"].firstMatch,viewport=app.scrollViews["editor.viewport"].firstMatch
        // From a place across the written page: a flick, or a slow pull that is held before the finger lifts.
        func pull(_ x: CGFloat,by dx: CGFloat,fast: Bool) {
            XCTAssertTrue(pager.waitForExistence(timeout:20),"No leaves to pull");Thread.sleep(forTimeInterval:1)
            let frame=viewport.frame,start=viewport.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:frame.width*x,dy:frame.height*0.5))
            if fast {start.press(forDuration:0.01,thenDragTo:start.withOffset(CGVector(dx:dx,dy:0)),withVelocity:.fast,thenHoldForDuration:0)}
            else {start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:dx,dy:20)),withVelocity:.slow,thenHoldForDuration:0.5)}
            Thread.sleep(forTimeInterval:1)
        }
        for (page,x,dx) in [(1,0.4,160),(1,0.05,160),(2,0.6,-160),(2,0.95,-160)] as [(Int,CGFloat,CGFloat)] {
            if page == 2,!app.folio(2).exists {pull(0.6,by:-160,fast:true);XCTAssertTrue(app.folio(2).waitForExistence(timeout:10),"The book turns after pulls that turned nothing")}
            for fast in [true,false] {
                pull(x,by:dx,fast:fast)
                XCTAssertEqual(app.state,.runningForeground,"The app stopped at a pull past page \(page), \(fast ? "flick" : "slow") from \(x)")
                XCTAssertTrue(app.folio(page).exists,"A pull past page \(page) left it");XCTAssertEqual(pager.value as? String,"rest","A pull past page \(page) shows a leaf")
            }
        }
        pull(0.4,by:160,fast:true);XCTAssertTrue(app.folio(1).waitForExistence(timeout:10),"The book turns back after pulls that turned nothing")
    }
    @MainActor func testAPullPastTheLastSpreadTurnsNothing() throws {try pastTheLastSpread(unguarded:true)}
    @MainActor func testAPullPastTheLastSpreadTurnsNothingWhereUIKitRefusesItself() throws {try pastTheLastSpread(unguarded:false)}
    /// On a spread UIKit wants two leaves for a turn, so two bare ones stand past the last spread. The first spread has no turn layer: the index stands beside page 1.
    @MainActor private func pastTheLastSpread(unguarded: Bool) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"A spread needs the iPad")
        continueAfterFailure=false;XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if unguarded {app.launchEnvironment["MEETINGBOOK_TEST_UNGUARDED_TURN"]="1"}
        app.launch();openBookIfNeeded(app);createNote(app,title:"Last spread")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        for _ in 0..<3 {insertPage(app)}
        selectEditorMode("Read",in:app)
        // Four pages lie as index and 1, 2 and 3, 4 and an empty right page.
        // The arrow goes on by one page, which is not always a new spread.
        for _ in 0..<4 where !app.folio(4).exists {
            let next=app.buttons["editor.next"]
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:next)],timeout:15),.completed)
            next.tap();_=app.folio(4).waitForExistence(timeout:6)
        }
        XCTAssertTrue(app.folio(4).exists && !app.folio(2).exists,"The last spread is not shown")
        let pager=app.otherElements["notebook.leafPager"].firstMatch,paper=app.otherElements["notebook.paper"].firstMatch
        func at(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x-paper.frame.minX,dy:y-paper.frame.minY))}
        func pull(_ start: XCUICoordinate,by dx: CGFloat,fast: Bool) {
            XCTAssertTrue(pager.waitForExistence(timeout:20),"No leaves to pull");Thread.sleep(forTimeInterval:1)
            if fast {start.press(forDuration:0.01,thenDragTo:start.withOffset(CGVector(dx:dx,dy:0)),withVelocity:.fast,thenHoldForDuration:0)}
            else {start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:dx,dy:20)),withVelocity:.slow,thenHoldForDuration:0.5)}
            Thread.sleep(forTimeInterval:1)
        }
        let frame=paper.frame
        // The middle of the left and of the right page, the edge strip inside the rail margin of 52 points, and the upper outer corner.
        for (name,x,y) in [("left page",frame.minX+frame.width*0.25,frame.midY),("right page",frame.minX+frame.width*0.75,frame.midY),("outer edge",frame.maxX-72,frame.midY),("outer corner",frame.maxX-20,frame.minY+40)] {
            for fast in [true,false] {
                pull(at(x,y),by:-160,fast:fast)
                XCTAssertEqual(app.state,.runningForeground,"The app stopped at a pull past the last spread, \(fast ? "flick" : "slow") from the \(name)")
                XCTAssertTrue(app.folio(4).exists && !app.folio(2).exists,"A pull past the last spread left it, from the \(name)");XCTAssertEqual(pager.value as? String,"rest","A pull past the last spread shows a leaf")
            }
        }
        XCTAssertTrue(pager.waitForExistence(timeout:20));Thread.sleep(forTimeInterval:1);at(frame.maxX-72,frame.midY).tap();Thread.sleep(forTimeInterval:2)
        XCTAssertEqual(app.state,.runningForeground,"The app stopped at a tap past the last spread");XCTAssertTrue(app.folio(4).exists && !app.folio(2).exists)
        pull(at(frame.minX+frame.width*0.25,frame.midY),by:200,fast:true)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10) && app.folio(3).exists,"The book turns back after pulls that turned nothing")
    }
    @MainActor private func nativeLeafFlow(landscape: Bool) {
        continueAfterFailure=false;XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TRACE_NAVIGATION":"1"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Native leaf evidence")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app)
        let next=app.buttons["editor.next"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:next)],timeout:10),.completed)
        next.tap();XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        app.textViews.firstMatch.typeText("Destination Ω")
        selectEditorMode("Read",in:app);app.buttons["editor.previous"].tap()
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let exact="Größe Äß e\u{301} 👩🏽‍💻"
        app.textViews.firstMatch.typeText(exact)
        let originalBytes=Array((app.textViews.firstMatch.value as? String ?? "").utf8)
        if app.buttons["editor.keyboard.dismiss"].exists {app.buttons["editor.keyboard.dismiss"].tap()}
        func capture(_ name:String) {
            let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
            let tree=XCTAttachment(string:app.debugDescription);tree.name=name+" hierarchy";tree.lifetime = .keepAlways;add(tree)
            print("LEAF_EVIDENCE \(Date().timeIntervalSince1970) \(name)")
        }
        Thread.sleep(forTimeInterval:3);capture("Source exact text before curl")
        let paper=app.otherElements["notebook.paper"].firstMatch
        XCTAssertTrue(paper.exists,"Read the actual paper bounds, not the inset editor viewport")
        XCTAssertEqual(paper.frame.minY,app.scrollViews["editor.viewport"].frame.minY,accuracy:0.5,"Paper starts at the live viewport, below system chrome")
        if landscape {XCTAssertGreaterThan(paper.frame.width,1000,"The spread proof needs a wide iPad window")}
        let initialPaperFrame=paper.frame
        let viewport=app.scrollViews["editor.viewport"].frame
        // Reconstruct leaf bounds from the live content and its existing 52pt outer command margin.
        // Reserved system regions can make the leaves smaller than the paper container.
        // A single leaf is the paper itself, wherever the tool rail stands; in a spread each leaf keeps its rail beside the page.
        let leafWidth=landscape ? viewport.width+52 : paper.frame.width
        let initialLeafFrame=CGRect(x:viewport.minX-(landscape ? leafWidth : 0),y:paper.frame.minY,width:leafWidth*(landscape ? 2 : 1),height:paper.frame.height)
        let nativePager=app.otherElements["notebook.leafPager"].firstMatch
        // On iPhone Duo the leaf runs on under the system's column and down to the edge of the display. A corner is taken at the edge of the written page, above the strip the system keeps.
        let column = !landscape && paper.frame.maxX-viewport.maxX>52.5 ? paper.frame.maxX-viewport.maxX : 0
        print("LEAF_WINDOW before=\(app.windows.firstMatch.frame) paper=\(initialPaperFrame) intendedLeaves=\(initialLeafFrame)")
        func corner(right:Bool,lower:Bool) -> XCUICoordinate {
            let bounds=initialLeafFrame,actual=nativePager.frame
            XCTAssertEqual(actual.minX,bounds.minX,accuracy:0.5)
            XCTAssertEqual(actual.minY,bounds.minY,accuracy:0.5)
            XCTAssertEqual(actual.width,bounds.width,accuracy:0.5)
            XCTAssertEqual(actual.height,bounds.height,accuracy:0.5)
            // Not closer to the lower right corner of the window: there the system's resize grip takes the drag and makes the window narrower.
            let inset=40.0
            let x=right ? bounds.maxX-column-inset : bounds.minX+inset,y=lower ? bounds.maxY-(column>0 ? 45 : inset) : bounds.minY+inset
            print("LEAF_CORNER bounds=\(bounds) native=\(actual) start=(\(x),\(y)) right=\(right) lower=\(lower) inset=\(inset)")
            return paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x-paper.frame.minX,dy:y-paper.frame.minY))
        }
        let lowerRight=corner(right:true,lower:true)
        print("LEAF_GESTURE partial-lower-right \(Date().timeIntervalSince1970)")
        lowerRight.press(forDuration:0.05,thenDragTo:lowerRight.withOffset(CGVector(dx:-28,dy:-8)),withVelocity:.slow,thenHoldForDuration:1)
        XCTAssertTrue(app.folio(1).exists);XCTAssertEqual(app.textViews.firstMatch.value as? String,exact)
        capture("Actual lower corner return in Type mode source intact")
        XCTAssertEqual(paper.frame.width,initialPaperFrame.width,accuracy:0.5,"Corner return must not resize the OS window")
        XCTAssertEqual(paper.frame.minX,initialPaperFrame.minX,accuracy:0.5)
        print("LEAF_WINDOW afterReturn=\(app.windows.firstMatch.frame) paper=\(paper.frame)")
        Thread.sleep(forTimeInterval:2)
        let upperRight=corner(right:true,lower:false)
        print("LEAF_GESTURE forward-upper-right \(Date().timeIntervalSince1970)")
        upperRight.press(forDuration:0.05,thenDragTo:upperRight.withOffset(CGVector(dx:-(initialLeafFrame.width-column)*0.85,dy:90)),withVelocity:.slow,thenHoldForDuration:0.5)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        XCTAssertEqual(app.textViews.firstMatch.value as? String,"Destination Ω");capture("Actual upper corner forward destination in Type mode")
        if app.buttons["editor.keyboard.dismiss"].exists {app.buttons["editor.keyboard.dismiss"].tap()}
        Thread.sleep(forTimeInterval:2)
        let upperLeft=corner(right:false,lower:false)
        print("LEAF_GESTURE partial-upper-left \(Date().timeIntervalSince1970)")
        upperLeft.press(forDuration:0.05,thenDragTo:upperLeft.withOffset(CGVector(dx:28,dy:8)),withVelocity:.slow,thenHoldForDuration:1)
        XCTAssertTrue(app.folio(2).exists);XCTAssertEqual(app.textViews.firstMatch.value as? String,"Destination Ω")
        capture("Actual upper reverse corner return destination intact")
        Thread.sleep(forTimeInterval:2)
        let lowerLeft=corner(right:false,lower:true)
        print("LEAF_GESTURE reverse-lower-left \(Date().timeIntervalSince1970)")
        lowerLeft.press(forDuration:0.05,thenDragTo:lowerLeft.withOffset(CGVector(dx:(initialLeafFrame.width-column)*0.85,dy:-90)),withVelocity:.slow,thenHoldForDuration:0.5)
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        XCTAssertEqual(Array((app.textViews.firstMatch.value as? String ?? "").utf8),originalBytes);capture("Actual lower corner reverse exact source")
        selectEditorMode("Type",in:app);app.textViews.firstMatch.coordinate(withNormalizedOffset:CGVector(dx:0.95,dy:0.5)).tap();app.textViews.firstMatch.typeText("!")
        XCTAssertEqual(app.textViews.firstMatch.value as? String,exact+"!");capture("Returned editable cursor")
        Thread.sleep(forTimeInterval:5) // Keep the live caret visible for direct simulator capture before teardown.
    }
}

extension EditorUITests {
    @MainActor func testNativeLargeTypeFolioAndSavedStatus() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TRACE_NAVIGATION":"1"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Large folio evidence")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app)
        XCTAssertTrue(app.staticTexts["Saved locally"].waitForExistence(timeout:10))
        app.terminate();app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch();openBookIfNeeded(app)
        let folio=app.folio(1),status=app.staticTexts["Saved locally"]
        XCTAssertTrue(folio.waitForExistence(timeout:10));XCTAssertTrue(status.exists)
        print("LARGE_FOLIO frame=\(folio.frame) savedStatus=\(status.frame)")
        XCTAssertGreaterThan(folio.frame.height,25,"The native accessibility size must actually be active")
        XCTAssertGreaterThan(status.frame.width,150,"The full saved label must be visible, not the earlier Sav… truncation")
        XCTAssertFalse(folio.frame.intersects(status.frame),"The enlarged folio and truthful save status must remain separate")
        func capture(_ name:String) {
            let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment)
            let tree=XCTAttachment(string:app.debugDescription);tree.name=name+" hierarchy";tree.lifetime = .keepAlways;add(tree)
        }
        Thread.sleep(forTimeInterval:3);capture("Narrow phone accessibility5 live folio and saved status")
        let paper=app.otherElements["notebook.paper"].firstMatch,bounds=app.otherElements["notebook.paper"].firstMatch.frame
        let corner=paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:bounds.width-6,dy:bounds.height-6))
        print("LEAF_CORNER_AX bounds=\(bounds) start=(\(bounds.maxX-6),\(bounds.maxY-6)) inset=6")
        print("LEAF_GESTURE large-type-lower-right \(Date().timeIntervalSince1970)")
        corner.press(forDuration:0.05,thenDragTo:corner.withOffset(CGVector(dx:-28,dy:-8)),withVelocity:.slow,thenHoldForDuration:1)
        XCTAssertTrue(folio.exists);XCTAssertTrue(status.exists)
        capture("Narrow phone accessibility5 after native corner return")
        XCTAssertGreaterThanOrEqual(status.frame.minY,folio.frame.maxY)
        XCTAssertLessThanOrEqual(status.frame.maxY,paper.frame.maxY+0.5)
        app.terminate()
        app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch();openBookIfNeeded(app)
        let germanFolio=app.folio(1),germanStatus=app.staticTexts["Lokal gespeichert"]
        XCTAssertTrue(germanFolio.waitForExistence(timeout:10));XCTAssertTrue(germanStatus.exists)
        XCTAssertEqual(germanFolio.label,"Seite 1");XCTAssertEqual(germanFolio.value as? String,"von 2","VoiceOver reads the German folio")
        print("LARGE_FOLIO_DE frame=\(germanFolio.frame) savedStatus=\(germanStatus.frame)")
        XCTAssertGreaterThan(germanStatus.frame.width,200,"The complete German status must fit")
        XCTAssertGreaterThanOrEqual(germanStatus.frame.minY,germanFolio.frame.maxY)
        XCTAssertLessThanOrEqual(germanStatus.frame.maxY,paper.frame.maxY+0.5)
        capture("Narrow phone accessibility5 full German folio and saved status")
    }
}

extension EditorUITests {
    // Wish from the Duo: a tap on the page number asks which page to go to. The number is a button for a finger and for VoiceOver;
    // the corner below it still turns the page, and a tap just above it is not taken for writing.
    @MainActor func testThePageNumberOpensTheJumpAndLeavesCornerAndPaperAlone() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Folio jump "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);insertPage(app)
        let folio=app.folio(1);XCTAssertTrue(folio.waitForExistence(timeout:10))
        XCTAssertEqual(folio.label,"Page 1");XCTAssertEqual(folio.value as? String,"of 3","VoiceOver reads the number as a button with the length of the book")
        XCTAssertGreaterThanOrEqual(folio.frame.height,44,"A finger finds it: \(folio.frame)")
        selectEditorMode("Read",in:app)
        XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15),"The leaves are prepared");Thread.sleep(forTimeInterval:1)
        folio.tap()
        XCTAssertTrue(app.descendants(matching:.any)["overview.total"].waitForExistence(timeout:10),"The tap opens the pages to choose from")
        app.buttons["overview.close"].tap();XCTAssertTrue(app.descendants(matching:.any)["overview.total"].waitForNonExistence(timeout:10))
        // Three points above the foot, where the target reaches over the lower edge of the page.
        let paper=app.otherElements["notebook.paper"].firstMatch,frame=paper.frame
        func at(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x-frame.minX,dy:y-frame.minY))}
        selectEditorMode("Type",in:app)
        if app.buttons["editor.keyboard.dismiss"].exists {app.buttons["editor.keyboard.dismiss"].tap()}
        Thread.sleep(forTimeInterval:1)
        at(folio.frame.midX,folio.frame.minY+2).tap()
        XCTAssertTrue(app.descendants(matching:.any)["overview.total"].waitForExistence(timeout:10),"The tap just above the foot opens the pages, it starts no text: \(folio.frame)")
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Opened from the page number";shot.lifetime = .keepAlways;add(shot)
        app.buttons["overview.close"].tap();XCTAssertTrue(app.descendants(matching:.any)["overview.total"].waitForNonExistence(timeout:10))
        XCTAssertEqual(app.textViews.count,0,"No text block was started")
        // The lower outer corner still turns the page.
        selectEditorMode("Read",in:app)
        XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15));Thread.sleep(forTimeInterval:1)
        let corner=at(frame.maxX-40,frame.maxY-40)
        corner.press(forDuration:0.05,thenDragTo:corner.withOffset(CGVector(dx:-frame.width*0.85,dy:-90)),withVelocity:.slow,thenHoldForDuration:0.5)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10),"A pull at the lower outer corner turns the page")
    }
    // The jump itself: the overview opened from the number holds a number field with the focus, refuses a page the book does not have, and goes to the page typed or tapped.
    @MainActor func testTheJumpGoesToATypedNumberOrATappedPicture() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Jump "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);insertPage(app)
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10));app.folio(1).tap()
        let field=app.textFields["overview.number"]
        XCTAssertTrue(field.waitForExistence(timeout:10),"The page number asks for a page")
        XCTAssertTrue(app.buttons["overview.page.1"].isSelected,"It opens at the page being read")
        let focused=XCTNSPredicateExpectation(predicate:NSPredicate(format:"hasKeyboardFocus == true"),object:field)
        XCTAssertEqual(XCTWaiter.wait(for:[focused],timeout:5),.completed,"The number field has the focus")
        field.typeText("9");app.buttons["overview.go"].tap()
        XCTAssertTrue(app.staticTexts["overview.refused"].waitForExistence(timeout:5),"A page the book does not have is refused")
        XCTAssertEqual(app.staticTexts["overview.refused"].label,"This book has pages 1 to 3.");XCTAssertTrue(field.exists,"and the question stays open")
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="A number outside the book";shot.lifetime = .keepAlways;add(shot)
        field.typeText(XCUIKeyboardKey.delete.rawValue+"3")
        XCTAssertFalse(app.staticTexts["overview.refused"].exists,"Typing again takes the refusal away")
        app.buttons["overview.go"].tap()
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:15),"The book shows the page typed");XCTAssertFalse(field.exists)
        let back=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Previous page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[back],timeout:20),.completed)
        app.folio(3).tap();XCTAssertTrue(app.buttons["overview.page.3"].waitForExistence(timeout:10));XCTAssertTrue(app.buttons["overview.page.3"].isSelected)
        app.buttons["overview.page.2"].tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:15),"The book shows the page whose picture was tapped")
        // From the page menu the overview is for moving pages: the field is there, but takes no focus and brings up no keyboard.
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Next page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed)
        openEditorPageMenu(app);app.buttons["Page overview"].tap()
        XCTAssertTrue(field.waitForExistence(timeout:10));Thread.sleep(forTimeInterval:1)
        XCTAssertFalse((field.value(forKey:"hasKeyboardFocus") as? Bool) ?? false,"Opened from the menu the field waits")
    }
    // The number is tapped while reading, typing and drawing with the finger, as the owner works on the Duo. Each time the jump opens at the page being read and goes where it is told.
    @MainActor func testThePageNumberJumpsInEveryMode() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Jump in every mode "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);insertPage(app)
        for (mode,from,to) in [("Read",1,3),("Type",3,2),("Draw",2,1)] {
            selectEditorMode(mode,in:app)
            if app.buttons["editor.keyboard.dismiss"].exists {app.buttons["editor.keyboard.dismiss"].tap()}
            XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15),"\(mode): the leaves are prepared");Thread.sleep(forTimeInterval:1)
            let folio=app.folio(from);XCTAssertTrue(folio.waitForExistence(timeout:10) && folio.isHittable,"\(mode): the number of page \(from) is in reach")
            folio.tap()
            let field=app.textFields["overview.number"],current=app.buttons["overview.page.\(from)"]
            XCTAssertTrue(field.waitForExistence(timeout:10),"\(mode): the number asks for a page")
            XCTAssertTrue(current.isSelected && current.isHittable,"\(mode): the pictures open at page \(from)")
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Jump from page \(from) in \(mode)";shot.lifetime = .keepAlways;add(shot)
            field.typeText("\(to)");app.buttons["overview.go"].tap()
            XCTAssertTrue(app.folio(to).waitForExistence(timeout:15),"\(mode): the book shows page \(to)");XCTAssertFalse(field.exists)
        }
    }
    // A long book: the owner's has 134 pages and a PDF brings up to 200 more. The jump opens at page 300 at once, in night paper, and goes to page 30.
    @MainActor func testALongBookOpensTheJumpAtThePageBeingRead() {
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-nightPaper","YES"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_PAGES":"300"]
        app.launch();openBookIfNeeded(app)
        let folio=app.folio(300);XCTAssertTrue(folio.waitForExistence(timeout:90),"The long book opens at its last page")
        XCTAssertEqual(folio.value as? String,"of 300")
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["Previous page"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
        let start=Date();folio.tap()
        let current=app.buttons["overview.page.300"]
        let shown=XCTNSPredicateExpectation(predicate:NSPredicate(format:"hittable == true AND selected == true"),object:current)
        XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:15),.completed,"The pictures open at page 300 of 300")
        print("LONG_BOOK_JUMP opened at page 300 after \(String(format:"%.2f",Date().timeIntervalSince(start))) s")
        Thread.sleep(forTimeInterval:2)
        let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Jump in a book of 300 pages, night paper";shot.lifetime = .keepAlways;add(shot)
        XCTAssertTrue(current.isHittable,"Page 300 stays in sight with the keyboard up")
        app.textFields["overview.number"].typeText("30")
        XCTAssertTrue(app.buttons["overview.page.30"].waitForExistence(timeout:5));Thread.sleep(forTimeInterval:1)
        XCTAssertTrue(app.buttons["overview.page.30"].isHittable,"The typed page comes into sight before Go")
        let typed=XCTAttachment(screenshot:app.screenshot());typed.name="Page 30 typed";typed.lifetime = .keepAlways;add(typed)
        app.buttons["overview.go"].tap()
        XCTAssertTrue(app.folio(30).waitForExistence(timeout:15),"The book shows page 30")
    }
    // The inner display of the Duo, laid out on the iPad: both numbers of the open spread take the tap, and the lower outer corner still turns the leaf.
    @MainActor func testBothPageNumbersOfTheInnerDuoSpreadOpenTheJump() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only")
        continueAfterFailure=false;XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SYNTHETIC_DUO":"62,33,flat"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Duo jump "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        for _ in 0..<4 {insertPage(app)}
        let next=app.buttons["editor.next"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:next)],timeout:15),.completed);next.tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10) && app.folio(3).waitForExistence(timeout:10),"The spread of pages 2 and 3")
        for page in [2,3] {
            XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15));Thread.sleep(forTimeInterval:1)
            XCTAssertTrue(app.folio(page).isHittable,"The number of page \(page) is in reach");app.folio(page).tap()
            XCTAssertTrue(app.textFields["overview.number"].waitForExistence(timeout:10),"The number of page \(page) asks for a page")
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Jump from page \(page) of the inner display";shot.lifetime = .keepAlways;add(shot)
            app.buttons["overview.close"].tap();XCTAssertTrue(app.textFields["overview.number"].waitForNonExistence(timeout:10))
        }
        // The lower outer corner of the right leaf lies at the written page, beside the column and above the strip.
        let paper=app.otherElements["notebook.paper"].firstMatch,frame=paper.frame
        XCTAssertTrue(app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:15));Thread.sleep(forTimeInterval:1)
        let corner=paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:frame.width-62-20,dy:frame.height-33-20))
        corner.press(forDuration:0.05,thenDragTo:corner.withOffset(CGVector(dx:-frame.width*0.45,dy:-60)),withVelocity:.slow,thenHoldForDuration:0.5)
        XCTAssertTrue(app.folio(4).waitForExistence(timeout:10),"A pull at the lower outer corner turns to pages 4 and 5")
    }
}

extension EditorUITests {
    // Feedback on Build 20: the bookmark keeps one place. The rail holds the same buttons in the same places in every mode, all of them whole in the window,
    // and the mode menu stays open once it has opened; a rail that changed with the mode or ran out of room took the menu down again.
    @MainActor func testTheRailKeepsItsButtonsInEveryMode() {railInEveryMode(innerDuo:false)}
    // The inner display of the Duo laid out on the iPad: the rail stands in the system column below the status items, where it has the least room.
    @MainActor func testTheRailKeepsItsButtonsInEveryModeOnTheInnerDuoDisplay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");railInEveryMode(innerDuo:true)
    }
    // The insets of the real inner display are not known. Where the system keeps a taller strip at the lower edge, the full rail does not fit:
    // the bookmark goes into the menu and the arrows stay. Since the eraser went into the mode menu the full rail has eight buttons, which a strip of 70 still leaves room for.
    @MainActor func testTheRailKeepsItsArrowsWhereNineButtonsDoNotFit() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");railInEveryMode(innerDuo:true,lower:110)
    }
    @MainActor private func railInEveryMode(innerDuo: Bool,lower: Int=33) {
        continueAfterFailure=true;XCUIDevice.shared.orientation=innerDuo ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if innerDuo {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,\(lower),flat"}
        app.launch();openBookIfNeeded(app);createNote(app,title:"Rail "+UUID().uuidString)
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        // On the outer display of the Duo the head of the column belongs to the status items, and the rail leaves out the bookmark.
        let short=lower>33 || (!innerDuo && UIDevice.current.userInterfaceIdiom == .phone),rail=["notebook.showIndex"]+(short ? [] : ["editor.bookmark"])+["editor.mode","editor.previous","editor.next","editor.undo","editor.pageMenu","editor.more"]
        var first:[CGRect]?
        for mode in ["Read","Type","Draw","Select","Read"] {
            let menu=app.buttons["editor.mode"];XCTAssertTrue(menu.waitForExistence(timeout:10));menu.tap()
            Thread.sleep(forTimeInterval:1.5)
            let item=app.buttons[mode];XCTAssertTrue(item.exists && item.isHittable,"\(mode): the mode menu stays open");item.tap()
            Thread.sleep(forTimeInterval:1)
            let window=app.windows.firstMatch.frame,frames=rail.map {app.buttons[$0].firstMatch.frame}
            for (id,frame) in zip(rail,frames) {XCTAssertTrue(app.buttons[id].exists && window.contains(frame),"\(mode): \(id) stands whole in the window, \(frame) in \(window)")}
            XCTAssertFalse(app.buttons["editor.eraser"].exists,"\(mode): the eraser is in the mode menu, not on the rail")
            if let first {XCTAssertEqual(frames,first,"\(mode): the rail keeps its buttons and their places")} else {first=frames}
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="Rail in \(mode)";shot.lifetime = .keepAlways;add(shot)
        }
        if short {
            XCTAssertFalse(app.buttons["editor.bookmark"].exists,"The short rail leaves the bookmark off")
            app.buttons["editor.more"].tap();XCTAssertTrue(app.buttons["Bookmark"].waitForExistence(timeout:5),"and it waits in the menu")
        }
    }
}

/// Feedback from the iPhone Duo, Build 20, unfolded: the right page could not be turned onward. No simulator shows the spread beside the system column and the fold,
/// so the iPad lays the book out as the inner display does (MEETINGBOOK_SYNTHETIC_DUO) and every way forward from the right page is tried.
/// Each case also runs on the plain iPad spread, so a failure shows whether the column and the fold cause it. A case that fails names itself and the run goes on.
@MainActor final class DuoSpreadTurnUITests: XCTestCase {
    private var app: XCUIApplication!
    private let column: CGFloat=62,lower: CGFloat=33
    private var duo=true
    private var layout: String {duo ? "Duo" : "iPad"}
    @MainActor private func launch(fold: String?) {
        continueAfterFailure=true;duo=fold != nil;XCUIDevice.shared.orientation = .landscapeLeft;app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TRACE_NAVIGATION":"1"]
        if let fold {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="\(column),\(lower),\(fold)"}
        app.launch();openBookIfNeeded(app);createNote(app,title:"Duo spread")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        for _ in 0..<5 {insertPage(app)}
        if duo {XCTAssertEqual(paper.frame.width,951,accuracy:0.5);XCTAssertEqual(paper.frame.height,669,accuracy:0.5)}
    }
    @MainActor private var paper: XCUIElement {app.otherElements["notebook.paper"].firstMatch}
    @MainActor private func at(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {
        let frame=paper.frame;return paper.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x-frame.minX,dy:y-frame.minY))
    }
    /// Where a finger finds the right page. On the Duo the rail stands in the column and the edge strip and corners of the leaf end at the written page.
    /// On the iPad the rail stands on the leaf: the edge strip lies inside it, the corners beyond it.
    @MainActor private func places() -> (fold: CGFloat,edge: CGFloat,corner: CGFloat,top: CGFloat,bottom: CGFloat) {
        let frame=paper.frame,written=duo ? frame.maxX-column : frame.maxX
        // 52 is the command margin of BookPresentation.
        return (frame.minX+(frame.width/2).rounded(),(duo ? written : written-52)-20,written-20,frame.minY,duo ? frame.maxY-lower : frame.maxY)
    }
    /// The folios in view and the page that holds the editor, read from one snapshot: a folio that goes with a turn while it is read must not fail the case.
    @MainActor private func shown() -> (pages: [Int], active: Int?) {
        guard let root=try? app.snapshot() else {return ([],nil)}
        var pages=[Int:CGRect](),viewport=CGRect.null
        func walk(_ element: XCUIElementSnapshot) {
            if element.elementType == .button,element.identifier.hasPrefix("notebook.folio."),let number=Int(element.identifier.dropFirst(15)) {pages[number]=element.frame}
            if element.elementType == .scrollView,element.identifier == "editor.viewport",viewport.isNull {viewport=element.frame}
            element.children.forEach(walk)
        }
        walk(root)
        return (pages.keys.sorted(),pages.first {viewport.minX<=$0.value.midX && $0.value.midX<=viewport.maxX}?.key)
    }
    @MainActor private func waitActive(_ page: Int,timeout: TimeInterval) -> Bool {
        let end=Date().addingTimeInterval(timeout)
        repeat {if shown().active == page {return true};Thread.sleep(forTimeInterval:0.3)} while Date()<end
        return false
    }
    @MainActor private func dismissKeyboard() {
        let dismiss=app.buttons["editor.keyboard.dismiss"]
        if dismiss.exists && dismiss.isHittable {dismiss.tap();Thread.sleep(forTimeInterval:0.5)}
    }
    @MainActor private func go(to page: Int) {
        dismissKeyboard()
        for _ in 0..<10 {
            guard let active=shown().active else {Thread.sleep(forTimeInterval:0.5);continue}
            if active == page {return}
            let button=app.buttons[active<page ? "editor.next" : "editor.previous"]
            _=XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:button)],timeout:10)
            button.tap();_=waitActive(active<page ? active+1 : active-1,timeout:8)
        }
    }
    private(set) var failures:[String]=[]
    /// Starts on a page, does one thing, and waits for the page it would lead to. `turns` says what should happen: nil only reports, for cases that are the owner's to decide or that a simulator cannot show.
    /// `known` names an open defect: the case may fail without failing the run.
    @MainActor private func attempt(_ name: String,from page: Int,to target: Int,turns: Bool?=true,known: String?=nil,prepare: () -> Void={},_ gesture: () -> Void) {
        let name="\(layout), \(name)"
        go(to:page)
        guard waitActive(page,timeout:8) else {XCTFail("\(name): did not reach page \(page), shown \(shown())");return}
        prepare()
        let pager=app.otherElements["notebook.leafPager"].firstMatch.waitForExistence(timeout:5)
        Thread.sleep(forTimeInterval:1)
        let window=app.windows.firstMatch.frame,tree=app.debugDescription
        print("DUO_CASE begin \(name) pager=\(pager) \(Date().timeIntervalSince1970)")
        gesture()
        let turned=waitActive(target,timeout:6),after=shown()
        // An empty snapshot means the app stopped answering, as it did for minutes after a slow pull from under the keyboard.
        XCTAssertFalse(after.pages.isEmpty,"\(name): the app stopped answering")
        print("DUO_CASE end \(name) turned=\(turned) shown=\(after) \(Date().timeIntervalSince1970)")
        if let turns,turned != turns {failures.append(name)}
        let check={
            if turns == true {XCTAssertTrue(turned,"\(name): no turn from page \(page) to page \(target); turn layer before: \(pager); shown after: \(after.pages), active \(String(describing:after.active))")}
            if turns == false {XCTAssertFalse(turned,"\(name): turned from page \(page) to page \(target), where it should not")}
        }
        if let known {let options=XCTExpectedFailure.Options();options.isStrict=false;XCTExpectFailure(known,options:options,failingBlock:check)} else {check()}
        XCTAssertEqual(app.windows.firstMatch.frame,window,"\(name): the window changed")
        if turns != nil && turned != turns {
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot)
            let before=XCTAttachment(string:tree);before.name=name+" before";before.lifetime = .keepAlways;add(before)
        }
    }
    @MainActor private func drag(_ from: XCUICoordinate,by dx: CGFloat,dy: CGFloat=0,fast: Bool=false) {
        if fast {from.press(forDuration:0.01,thenDragTo:from.withOffset(CGVector(dx:dx,dy:dy)),withVelocity:.fast,thenHoldForDuration:0)}
        else {from.press(forDuration:0.05,thenDragTo:from.withOffset(CGVector(dx:dx,dy:dy)),withVelocity:.slow,thenHoldForDuration:0.1)}
    }
    /// Every way forward from the right page of the spread 2|3, with the right page and with the left page holding the editor.
    /// A finger flicks, pulls slowly across the binding, or pulls slowly a short way. A short slow pull of a paper leaf falls back; it is tried because a finger on the Duo does it, and only reported.
    /// Where the finger draws, in the middle of the active page, it draws and does not turn; the empty margin at the outer edge takes the leaf. The paper under the system column never takes the leaf (LeafHitView), but a sideways pull on the column turns as the arrows do.
    /// While typing, the keyboard of the iPad simulator covers the lower half of the paper, which the Duo does not show: middle and edge are then taken halfway down the page in view.
    /// The lower corner lies on the keys there: a flick from it only reports, and so does a slow pull from it on the synthetic Duo. A slow pull from it once held the main thread of the app for minutes.
    @MainActor private func forwardFromTheRightPage(_ mode: String,fingerDraws: Bool=false,typing: Bool=false,prepare: () -> Void={}) {
        let p=places(),middle=(p.top+p.bottom)/2
        var spots=[("middle",CGPoint(x:p.fold+(p.edge-p.fold)*0.6,y:middle)),("outer edge",CGPoint(x:p.edge,y:middle)),("upper outer corner",CGPoint(x:p.corner,y:p.top+40)),("lower outer corner",CGPoint(x:p.corner,y:p.bottom-40))]
        // Under the system column, between its status items and the rail, where a thumb holds the right edge of the display.
        if duo {spots.append(("paper under the system column",CGPoint(x:paper.frame.maxX-column/2,y:p.top+200)))}
        for (active,target) in [(3,4),(2,4)] {
            let side=active == 3 ? "right page active" : "left page active"
            for (spot,place) in spots {
                // Read after `prepare`, once the keyboard is up.
                var start: CGPoint {typing && (spot == "middle" || spot == "outer edge") ? CGPoint(x:place.x,y:app.scrollViews["editor.viewport"].firstMatch.frame.midY) : place}
                let turns:Bool?=spot == "paper under the system column" ? nil : !(fingerDraws && active == 3 && spot == "middle"),onKeys=typing && spot == "lower outer corner"
                attempt("\(mode), \(side): flick at the \(spot) of the right page",from:active,to:target,turns:onKeys ? nil : turns,prepare:prepare) {drag(at(start.x,start.y),by:-160,fast:true)}
                attempt("\(mode), \(side): slow pull from the \(spot) of the right page across the binding",from:active,to:target,turns:onKeys ? nil : turns,prepare:prepare) {drag(at(start.x,start.y),by:p.fold-120-start.x)}
            }
            for distance in [60,120] as [CGFloat] {
                attempt("\(mode), \(side): slow pull of \(Int(distance)) pt in the middle of the right page",from:active,to:target,turns:nil,prepare:prepare) {drag(at(spots[0].1.x,typing ? app.scrollViews["editor.viewport"].firstMatch.frame.midY : middle),by:-distance)}
            }
        }
        attempt("\(mode), right page active: the arrow on the rail",from:3,to:4,prepare:prepare) {
            dismissKeyboard()
            let next=app.buttons["editor.next"];XCTAssertTrue(next.waitForExistence(timeout:5),"\(mode): no arrow on the rail");next.tap()
        }
    }
    // Without a Pencil, as on the Duo and the simulator, the finger draws in Draw.
    @MainActor private func setFingerDrawing() {selectEditorMode("Draw",in:app)}
    @MainActor private func report() {print("DUO_FAILURES \(layout) \(failures.count)\n"+failures.joined(separator:"\n"))}
    @MainActor private func reading(_ fold: String?) {launch(fold:fold);selectEditorMode("Read",in:app);forwardFromTheRightPage(fold == "bent" ? "Read, bent" : "Read");report()}
    @MainActor private func drawing(_ fold: String?) {launch(fold:fold);setFingerDrawing();forwardFromTheRightPage("Draw with finger",fingerDraws:true);report()}
    // The canvas keeps PencilKit's default policy: without a paired Pencil, as on the Duo and the simulator, the finger draws; set to the Pencil only, it turns the page.
    @MainActor func testForwardFromTheRightPageWhileDrawingWithThePencilOnly() {
        print("PREFERS_PENCIL_ONLY \(UIPencilInteraction.prefersPencilOnlyDrawing)")
        launch(fold:"flat");selectEditorMode("Draw",in:app);forwardFromTheRightPage("Draw, PencilKit's rule",fingerDraws:!UIPencilInteraction.prefersPencilOnlyDrawing);report()
    }
    @MainActor private func typing(_ fold: String?) {
        launch(fold:fold);selectEditorMode("Type",in:app)
        // The caret stands in the active page: a tap high on it begins a block, a letter makes it dirty, and the autosave makes it clean again before the gesture.
        forwardFromTheRightPage("Type with caret",typing:true) {
            let viewport=self.app.scrollViews["editor.viewport"].firstMatch.frame
            self.at(viewport.minX+viewport.width*0.3,viewport.minY+60).tap();self.app.typeText("x");Thread.sleep(forTimeInterval:1.2)
        }
        report()
    }
    @MainActor private func ends(_ fold: String?) {
        launch(fold:fold);selectEditorMode("Read",in:app)
        let p=places(),middle=(p.top+p.bottom)/2
        for (page,target) in [(1,2),(5,6)] {
            let label=page == 1 ? "page 1 with the index beside it" : "page 5 onto the last spread"
            attempt("Read, \(label): flick in the middle",from:page,to:target) {drag(at(p.fold+(p.edge-p.fold)*0.6,middle),by:-160,fast:true)}
            attempt("Read, \(label): flick at the outer edge",from:page,to:target) {drag(at(p.edge,middle),by:-160,fast:true)}
            attempt("Read, \(label): flick at the upper outer corner",from:page,to:target) {drag(at(p.corner,p.top+40),by:-160,fast:true)}
            attempt("Read, \(label): the arrow on the rail",from:page,to:target) {app.buttons["editor.next"].tap()}
        }
        setFingerDrawing()
        attempt("Draw with finger, page 1 with the index beside it: pull at the upper outer corner",from:1,to:2) {drag(at(p.corner,p.top+40),by:-160,fast:true)}
        // Unsaved changes: a stroke drawn with the finger, or a letter typed, then at once the arrow or the corner, before the autosave.
        attempt("Draw with finger, unsaved stroke: the arrow on the rail",from:3,to:4) {
            drag(at(p.fold+(p.edge-p.fold)*0.4,middle),by:-80,dy:40);app.buttons["editor.next"].tap()
        }
        // No leaves exist until the autosave and their pictures are done, some 2 s after the stroke. On the Duo the edge strip of the editor turns the page until then;
        // on the iPad the corner lies beyond the editor, under the rail margin, where nothing takes it.
        attempt("Draw with finger, unsaved stroke: pull at the upper outer corner",from:3,to:4,known:"No leaves until the autosave has drawn them") {
            drag(at(p.fold+(p.edge-p.fold)*0.4,middle+60),by:-80,dy:40);drag(at(p.corner,p.top+40),by:-160,fast:true)
        }
        selectEditorMode("Type",in:app)
        attempt("Type, unsaved letter: flick at the upper outer corner",from:3,to:4,known:"No leaves until the autosave has drawn them") {
            let viewport=app.scrollViews["editor.viewport"].firstMatch.frame
            at(viewport.minX+viewport.width*0.3,viewport.minY+60).tap();app.typeText("y");drag(at(p.corner,p.top+40),by:-160,fast:true)
        }
        report()
    }
    // The caret stands in the right page and the finger takes its upper outer corner. With the keyboard up the synthetic Duo once pushed the book 150 points up and this corner missed; it turns on both now.
    @MainActor private func caretCorner(_ fold: String?) {
        launch(fold:fold);selectEditorMode("Type",in:app)
        let p=places()
        for fast in [true,false] {
            attempt("Type with caret, right page active: \(fast ? "flick" : "slow pull") at the upper outer corner",from:3,to:4,prepare:{
                let viewport=self.app.scrollViews["editor.viewport"].firstMatch.frame
                self.at(viewport.minX+viewport.width*0.3,viewport.minY+60).tap();self.app.typeText("x");Thread.sleep(forTimeInterval:1.2)
            }) {drag(at(p.corner,p.top+40),by:fast ? -160 : p.fold-120-p.corner,fast:fast)}
        }
        report()
    }
    // A finger that draws turns the right page from the empty margin at its outer edge, at once after a stroke and with the leaves drawn. In the middle it draws.
    @MainActor func testADrawingFingerTurnsFromTheOuterEdge() {
        launch(fold:"flat");setFingerDrawing()
        // 12 points in from the written page: inside the 23.5 points of empty margin the Duo shows.
        let p=places(),middle=(p.top+p.bottom)/2,inside=p.fold+(p.edge-p.fold)*0.6,edge=p.edge+8
        attempt("Draw with finger: a drag in the middle of the right page",from:3,to:4,turns:false) {
            drag(at(inside,middle),by:-160,fast:true)
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["editor.undo"])],timeout:3),.completed,"The drag drew")
        }
        attempt("Draw with finger: a pull at the outer edge right after a stroke",from:3,to:4) {drag(at(inside,middle+60),by:-80,dy:40);drag(at(edge,middle),by:-160,fast:true)}
        attempt("Draw with finger: a slow pull from the outer edge with the leaves drawn",from:3,to:4) {drag(at(edge,middle),by:p.fold-120-edge)}
        attempt("Draw with finger: a tap at the outer edge",from:3,to:4,turns:nil) {at(edge,middle).tap()}
        report()
    }
    @MainActor func testForwardFromTheUpperOuterCornerWithTheCaretInTheRightPage() {caretCorner("flat")}
    @MainActor func testControlForwardFromTheUpperOuterCornerWithTheCaretInTheRightPage() {caretCorner(nil)}
    @MainActor func testForwardFromTheRightPageWhileReading() {reading("flat")}
    /// The thumb that holds the right edge of the unfolded display lies on the system column, on the rail or on the free stretch above it.
    @MainActor func testASidewaysPullOnTheColumnTurnsThePage() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only")
        launch(fold:"flat");selectEditorMode("Read",in:app)
        let x=paper.frame.maxX-column/2,y=paper.frame.minY+200,button=app.buttons["editor.pageMenu"].frame
        attempt("Read: pull at the head of the rail",from:3,to:4) {drag(at(x,y),by:-200)}
        attempt("Read: pull that starts on a rail button",from:3,to:4) {drag(at(button.midX,button.midY),by:-200)}
        attempt("Draw: pull at the head of the rail",from:3,to:4,prepare:{selectEditorMode("Draw",in:self.app)}) {drag(at(x,y),by:-200)}
        XCTAssertFalse(app.buttons["editor.insertMenu"].exists,"A pull that starts on a button opens no menu")
        report()
    }
    @MainActor func testForwardFromTheRightPageOfABentDevice() {reading("bent")}
    @MainActor func testForwardFromTheRightPageWhileDrawingWithTheFinger() {drawing("flat")}
    @MainActor func testForwardFromTheRightPageWhileTyping() {typing("flat")}
    @MainActor func testForwardFromTheFirstPageAndOntoTheLastSpread() {ends("flat")}
    @MainActor func testControlForwardFromTheRightPageWhileReading() {reading(nil)}
    @MainActor func testControlForwardFromTheRightPageWhileDrawingWithTheFinger() {drawing(nil)}
    @MainActor func testControlForwardFromTheRightPageWhileTyping() {typing(nil)}
    @MainActor func testControlForwardFromTheFirstPageAndOntoTheLastSpread() {ends(nil)}
}

// The "+" search runs on the fixture of MEETINGBOOK_SOURCES_FIXTURE: no system dialog, no real calendar.
extension EditorUITests {
    /// `tools` stands in for Writing Tools, which a simulator has on one Mac and not on the next.
    @MainActor private func sourcesApp(_ fixture: String,german: Bool,tools: Bool=false) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":fixture]
        if tools { app.launchEnvironment["MEETINGBOOK_WRITING_TOOLS"]="1" }
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Sources "+UUID().uuidString)
        // createNote finds its buttons by their English names, so German starts on the note it made.
        if german { app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app) }
        openEditorPageMenu(app,"editor.insertMenu")
        let item=app.buttons[german ? "Aus Quellen einfügen" : "Insert from sources"];XCTAssertTrue(item.waitForExistence(timeout:5));item.tap()
        return app
    }
    @MainActor private func keep(_ app: XCUIApplication,_ name: String) { let shot=XCTAttachment(screenshot:app.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot) }
    @MainActor private func hit(_ app: XCUIApplication,_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",title)).firstMatch }
    /// Lists build their rows lazily: a row below the fold exists only once it was scrolled into view.
    @MainActor private func reveal(_ app: XCUIApplication,_ element: XCUIElement) -> Bool {
        // The sheet's list is the last one; on an iPad the index list lies behind it.
        for _ in 0..<8 where !element.waitForExistence(timeout:2) || !element.isHittable { app.collectionViews.allElementsBoundByIndex.last?.swipeUp() }
        // In the popover of an iPad a flick carries the list past a row in its middle or leaves the row under the bar, where a tap meets the bar. Slow drags bring it into the open.
        for _ in 0..<12 {
            guard let list=app.collectionViews.allElementsBoundByIndex.last else { break }
            // The sheet's bar with Insert lies over the lower end of its list.
            let open=CGRect(x:list.frame.minX,y:list.frame.minY+70,width:list.frame.width,height:max(0,list.frame.height-180))
            if element.exists,open.contains(CGPoint(x:element.frame.midX,y:element.frame.midY)) { break }
            let down = !element.exists || element.frame.midY<open.minY
            list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.3 : 0.7)).press(forDuration:0.05,thenDragTo:list.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:down ? 0.7 : 0.3)))
        }
        return element.exists
    }
    /// A menu of several choices stays open after each of them; a tap beside it, at the head of the sheet, closes it.
    @MainActor private func closeMenu(_ app: XCUIApplication,_ item: XCUIElement) { app.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.04)).tap();XCTAssertTrue(gone(item),"A tap beside the menu closes it") }
    @MainActor private func gone(_ element: XCUIElement) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:element)],timeout:10) == .completed }
    @MainActor private func openSourcesSettings(_ app: XCUIApplication,german: Bool) {
        let more=app.buttons["editor.more"].firstMatch;XCTAssertTrue(more.waitForExistence(timeout:10));more.tap()
        let settings=app.buttons[german ? "Einstellungen" : "Settings"].firstMatch;XCTAssertTrue(settings.waitForExistence(timeout:5));settings.tap()
        let sources=app.buttons["customize.sources"].firstMatch;XCTAssertTrue(reveal(app,sources));sources.tap()
        XCTAssertTrue(app.navigationBars[german ? "Quellen" : "Sources"].waitForExistence(timeout:10),"The Sources page opens")
    }
    @MainActor func testInsertFromSourcesAfterAskingOnce() {
        let app=sourcesApp("unasked",german:true)
        // On the outer Duo display the card can sit below the rows of the sources.
        let go=app.buttons["sources.continue"];XCTAssertTrue(go.waitForExistence(timeout:10) || reveal(app,go),"Nothing asked yet: the card offers to ask")
        keep(app,"Sources sheet with the access card")
        go.tap();XCTAssertTrue(gone(go),"Asked once, the card goes")
        // Nothing is searched before Search: today's appointments and reminders come with the period Today and a tap on Search.
        Thread.sleep(forTimeInterval:1);XCTAssertFalse(app.descendants(matching:.any)["sources.group.calendar"].exists,"Nothing searched yet")
        when(app,"Heute");search(app,"")
        open(app,"calendar");choose(app,"Project review")
        open(app,"reminders");choose(app,"Send the agenda")
        // A period hides what has no date, so a contact is found at any time.
        when(app,"Jederzeit");search(app,"Anna");open(app,"contacts");choose(app,"Anna Berg")
        XCTAssertEqual(app.buttons["sources.insert"].label,"Einfügen (3)","The earlier choice stays while the words change")
        keep(app,"Sources sheet with hits and a selection")
        let insert=app.buttons["sources.insert"];insert.tap();XCTAssertTrue(gone(insert),"The sheet closes once everything arrived")
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10))
        let value=text.value as? String ?? ""
        for part in ["Project review (Room 4)","Mit: Anna Berg, Tom Kurz","\u{2610} 14:00 Send the agenda","Anna Berg\nProject lead, Muster GmbH"] { XCTAssertTrue(value.contains(part),"\(part) in \(value)") }
        keep(app,"Page after inserting appointments, a reminder and a contact")
        let undo=app.buttons["editor.undo"].firstMatch
        if !undo.isHittable { app.buttons["editor.more"].firstMatch.tap() }
        XCTAssertTrue(undo.waitForExistence(timeout:5));undo.tap()
        XCTAssertTrue(gone(app.textViews.firstMatch),"One undo takes the whole insertion back")
        openSourcesSettings(app,german:true)
        XCTAssertTrue(reveal(app,app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS 'Erlaubt'")).firstMatch))
        keep(app,"Settings page Sources")
    }
    /// Types the words and taps Search: nothing is searched before.
    @MainActor private func search(_ app: XCUIApplication,_ words: String) {
        let field=app.textFields["sources.field"];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap()
        if app.buttons["sources.clear"].exists { app.buttons["sources.clear"].tap() }
        if !words.isEmpty { field.typeText(words) }
        app.buttons["sources.search"].tap()
    }
    /// Every Search closes the groups of the results.
    @MainActor private func open(_ app: XCUIApplication,_ source: String) {
        let group=app.descendants(matching:.any)["sources.group."+source].firstMatch;XCTAssertTrue(reveal(app,group),source);group.tap()
        // The rows slide in; a tap during that lands where a row was a moment ago.
        Thread.sleep(forTimeInterval:1)
    }
    /// The circle of the row chooses; the body of the row opens the hit.
    @MainActor private func choose(_ app: XCUIApplication,_ title: String) {
        let circle=app.buttons.matching(NSPredicate(format:"identifier == 'sources.select' AND label CONTAINS %@",title)).firstMatch
        XCTAssertTrue(reveal(app,circle),title);circle.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"selected == true"),object:circle)],timeout:5),.completed,"\(title) chosen")
    }
    @MainActor private func when(_ app: XCUIApplication,_ period: String) {
        let picker=app.buttons["sources.when"].firstMatch;XCTAssertTrue(reveal(app,picker));picker.tap()
        let item=app.buttons[period].firstMatch;XCTAssertTrue(item.waitForExistence(timeout:5),period);item.tap()
    }
    // Build 29: a "+" above the keyboard opens the search, and what is chosen lands after the line of the caret, in the same text.
    @MainActor func testThePlusAboveTheKeyboardInsertsAtTheCaret() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":"allowed"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Plus "+UUID().uuidString)
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Alpha")
        let plus=app.buttons["editor.keyboard.sources"],menu=app.buttons["editor.keyboard.pageMenu"],paragraph=app.buttons["editor.keyboard.paragraph"]
        XCTAssertTrue(plus.waitForExistence(timeout:10));XCTAssertTrue(plus.isHittable)
        XCTAssertGreaterThanOrEqual(plus.frame.width,44);XCTAssertGreaterThanOrEqual(plus.frame.height,44)
        XCTAssertLessThan(abs(plus.frame.midY-menu.frame.midY),1,"In the row of the page menu");XCTAssertLessThanOrEqual(paragraph.frame.maxX,plus.frame.minX+1);XCTAssertLessThanOrEqual(plus.frame.maxX,menu.frame.minX+1)
        XCTAssertLessThanOrEqual(plus.frame.maxY,app.keyboards.firstMatch.frame.minY+1,"Above the keyboard")
        keep(app,"Keyboard bar with the plus")
        plus.tap()
        search(app,"Anna");open(app,"contacts");choose(app,"Anna Berg")
        let insert=app.buttons["sources.insert"];XCTAssertTrue(insert.isEnabled);insert.tap();XCTAssertTrue(gone(insert))
        let joined=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in (app.textViews.firstMatch.value as? String ?? "").hasPrefix("Alpha\nAnna Berg\nProject lead, Muster GmbH")},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[joined],timeout:10),.completed,"\(String(describing:app.textViews.firstMatch.value))")
        XCTAssertEqual(app.textViews.count,1,"Joined to the text of the caret, not a block of its own")
        keep(app,"Contact inserted after the line of the caret")
        XCTAssertTrue(plus.waitForExistence(timeout:10) && plus.isHittable,"The keyboard comes back once the sheet is gone")
        app.textViews.firstMatch.typeText("Z")
        let caret=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in (app.textViews.firstMatch.value as? String ?? "").contains("MusterstadtZ")},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[caret],timeout:10),.completed,"The caret waits after the inserted lines: \(String(describing:app.textViews.firstMatch.value))")
    }
    // Review of Build 32: an insert from the preview keeps the sheet open, and the page behind it took the keyboard.
    @MainActor func testAnInsertFromThePreviewLeavesThePageKeyboardDownUnderTheSheet() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":"allowed"]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Preview "+UUID().uuidString)
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Alpha")
        let plus=app.buttons["editor.keyboard.sources"];XCTAssertTrue(plus.waitForExistence(timeout:10));plus.tap()
        search(app,"Muster");open(app,"contacts")
        let tom=hit(app,"Tom Kurz");XCTAssertTrue(reveal(app,tom));tom.tap()
        XCTAssertTrue(app.navigationBars["Result"].waitForExistence(timeout:5))
        let only=app.buttons["sources.preview.insert"];only.tap();XCTAssertTrue(gone(only),"Back to the list once inserted")
        XCTAssertTrue(app.staticTexts["Inserted “Tom Kurz”"].waitForExistence(timeout:10),"The bar says it landed")
        Thread.sleep(forTimeInterval:1)
        keep(app,"Sheet opened with the plus after inserting from the preview")
        // Unfixed, a keyboard rose under the sheet without its bar, and what was typed went into the page.
        XCTAssertFalse(app.keyboards.firstMatch.exists,"The page takes no keyboard while the sheet is up");XCTAssertFalse(plus.exists && plus.isHittable)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(plus.waitForExistence(timeout:10) && plus.isHittable,"Back on the page the keyboard returns")
        app.textViews.firstMatch.typeText("Z")
        let caret=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in (app.textViews.firstMatch.value as? String ?? "").contains("tom.kurz@muster.deZ")},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[caret],timeout:10),.completed,"The caret waits after the inserted lines: \(String(describing:app.textViews.firstMatch.value))")
    }
    // Review of Build 32: with the card closed and nothing asked, a search showed an empty list and Where said "not allowed".
    @MainActor func testAClosedCardStillSaysWhatWasNeverAsked() {
        let app=sourcesApp("unasked",german:true)
        let close=app.buttons["sources.closeCard"];XCTAssertTrue(reveal(app,close));close.tap();XCTAssertTrue(gone(close))
        search(app,"Anna")
        let ask=app.buttons["sources.askAll"];XCTAssertTrue(reveal(app,ask),"The list says why it found nothing")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Noch nicht gefragt: '")).firstMatch.exists)
        XCTAssertEqual(ask.label,"Zugriff erlauben")
        keep(app,"Search with nothing asked yet")
        let place=app.buttons["sources.where"].firstMatch;XCTAssertTrue(reveal(app,place));place.tap()
        XCTAssertTrue(app.descendants(matching:.any)["Kalender: noch nicht gefragt"].firstMatch.waitForExistence(timeout:5),"Never asked is not refused")
        XCTAssertFalse(app.descendants(matching:.any)["Kalender: nicht erlaubt"].exists)
        keep(app,"Where with sources never asked")
        closeMenu(app,app.descendants(matching:.any)["Kalender: noch nicht gefragt"].firstMatch)
        XCTAssertTrue(reveal(app,ask));ask.tap()
        XCTAssertTrue(app.descendants(matching:.any)["sources.group.contacts"].firstMatch.waitForExistence(timeout:10),"Allowed, the same words find Anna")
        XCTAssertFalse(ask.exists)
    }
    // "Wikipedia: turn it on first" opens the page Sources on that switch, not at its top.
    @MainActor func testASourceToTurnOnFirstLeadsToItsSwitch() {
        let app=sourcesApp("allowed",german:true)
        let place=app.buttons["sources.where"].firstMatch;XCTAssertTrue(reveal(app,place));place.tap()
        let off=app.buttons["Wikipedia: erst einschalten"].firstMatch;XCTAssertTrue(off.waitForExistence(timeout:5));off.tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND hittable == true"),object:wikipedia)],timeout:10),.completed,"The switch is in view")
        XCTAssertEqual(wikipedia.value as? String,"0","Opening the page turns nothing on")
        keep(app,"Sources opened on the Wikipedia switch")
    }
    // Build 32: "Das fertig gehört da doch nicht hin." The menus of several choices, Where and Search term in, hold nothing but their choices:
    // they stay open choice after choice and close with a tap beside them.
    @MainActor func testTheFilterMenusHoldOnlyChoicesAndCloseBesideThem() {
        let app=sourcesApp("allowed",german:true)
        for (id,name,choice) in [("sources.where","Wo","Kalender"),("sources.fields","Suchbegriff in","Inhalt")] {
            let menu=app.buttons[id].firstMatch;XCTAssertTrue(reveal(app,menu),name);menu.tap()
            let item=app.buttons[choice].firstMatch;XCTAssertTrue(item.waitForExistence(timeout:5),"\(name) offers \(choice)")
            XCTAssertFalse(app.buttons["Fertig"].exists,"\(name) has no Fertig")
            // Off and on again, so the next test finds every source and field as it was.
            for step in ["off","on again"] { item.tap();XCTAssertTrue(item.waitForExistence(timeout:5),"\(name) stays open with \(choice) \(step)") }
            keep(app,"\(name) without Fertig");closeMenu(app,item)
        }
    }
    // The owner's report: of several hits chosen together only one reached the page. Five of three kinds, chosen in two searches, must all arrive.
    @MainActor func testFiveHitsChosenInTwoSearchesAllReachThePage() {
        let app=sourcesApp("allowed",german:true)
        when(app,"Heute");search(app,"")
        open(app,"calendar");choose(app,"Project review");choose(app,"Trade fair")
        open(app,"reminders");choose(app,"Send the agenda")
        when(app,"Jederzeit");search(app,"Muster");open(app,"contacts");choose(app,"Anna Berg")
        // Tom Kurz is chosen in his preview, which the body of his row opens.
        let tom=hit(app,"Tom Kurz");XCTAssertTrue(reveal(app,tom));tom.tap()
        XCTAssertTrue(app.navigationBars["Fundstelle"].waitForExistence(timeout:5));XCTAssertTrue(app.staticTexts["tom.kurz@muster.de"].exists)
        keep(app,"Preview of a contact")
        app.buttons["sources.preview.select"].tap()
        let insert=app.buttons["sources.insert"];XCTAssertTrue(insert.waitForExistence(timeout:5));XCTAssertEqual(insert.label,"Einfügen (5)")
        keep(app,"Five chosen in two searches")
        insert.tap();XCTAssertTrue(gone(insert),"The sheet closes once everything arrived")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        for part in ["Project review","Trade fair","Send the agenda","Anna Berg","Tom Kurz"] { XCTAssertTrue(page.contains(part),"\(part) in \(page)") }
        keep(app,"Page with all five")
    }
    // Places is off until its disclosure is confirmed; then a Search asks Apple Maps, here a fake, and a place comes onto the page with its link.
    @MainActor func testPlacesComeOnAfterTheirDisclosure() {
        let app=sourcesApp("allowed",german:true)
        search(app,"Markt")
        XCTAssertFalse(app.descendants(matching:.any)["sources.group.places"].waitForExistence(timeout:3),"Off by default")
        app.buttons["sources.page"].tap()
        let places=app.switches["sources.page.places"].firstMatch;XCTAssertTrue(reveal(app,places));XCTAssertEqual(places.value as? String,"0")
        places.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Ist Orte eingeschaltet'")).firstMatch.waitForExistence(timeout:5),"The disclosure comes first")
        keep(app,"Disclosure of Places")
        app.buttons["sources.places.turnOn"].tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:places)],timeout:5),.completed)
        keep(app,"Settings page Sources with Places on")
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Markt");open(app,"places");choose(app,"Café am Markt")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (1)");insert.tap();XCTAssertTrue(gone(insert))
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        for part in ["Café am Markt","Adresse: Marktplatz 1, 12345 Musterstadt","Telefon: +49 555 100200","Website: https://cafe.example","Apple Karten: https://maps.apple.com/place?place-id=I1A2B3C"] { XCTAssertTrue(page.contains(part),"\(part) in \(page)") }
        keep(app,"Page with a place")
    }
    // Wikipedia is off until its disclosure is confirmed. Then a Search asks it, here a fake: offline the list says so, and an article lands with the line of its licence.
    @MainActor func testWikipediaComesOnAfterItsDisclosureAndAnArticleLandsWithItsLicence() {
        let app=sourcesApp("allowed",german:true)
        search(app,"Notizbuch")
        XCTAssertFalse(app.descendants(matching:.any)["sources.group.wikipedia"].waitForExistence(timeout:3),"Off by default")
        app.buttons["sources.page"].tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch;XCTAssertTrue(reveal(app,wikipedia));XCTAssertEqual(wikipedia.value as? String,"0")
        wikipedia.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Ist Wikipedia eingeschaltet'")).firstMatch.waitForExistence(timeout:5),"The disclosure comes first")
        keep(app,"Disclosure of Wikipedia")
        app.buttons["sources.wikipedia.turnOn"].tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:wikipedia)],timeout:5),.completed)
        XCTAssertEqual(app.switches["sources.page.places"].firstMatch.value as? String,"0","Places stays off")
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Offline")
        XCTAssertTrue(reveal(app,app.staticTexts["Wikipedia ließ sich nicht lesen. Versuch es gleich noch einmal."]),"Without a connection the list says so")
        keep(app,"Wikipedia without a connection")
        search(app,"Notizbuch");open(app,"wikipedia")
        let article=hit(app,"Notizbuch");XCTAssertTrue(reveal(app,article));XCTAssertTrue(article.label.contains("Buch zum Schreiben und Zeichnen"),article.label)
        keep(app,"An article found in Wikipedia")
        choose(app,"Notizbuch")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (1)");insert.tap();XCTAssertTrue(gone(insert))
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        for part in ["Notizbuch\nEin Notizbuch ist ein Buch mit unbeschriebenen Seiten","Kollektaneenbuch bezeichnet.\nQuelle: Wikipedia, „Notizbuch“, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Notizbuch"] { XCTAssertTrue(page.contains(part),"\(part) in \(page)") }
        keep(app,"Page with an article")
    }
    // Build 34, the owner: an article should land summarized by Writing Tools. The app can only open them on a text; here the test types what they would leave.
    // An insert asks first while an article is untouched, the preview is where the text changes, and the page says the text is no longer Wikipedia's own.
    @MainActor func testAnArticleChangedInItsPreviewLandsAsItStandsThere() {
        let app=sourcesApp("allowed",german:true,tools:true)
        app.buttons["sources.page"].tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch;XCTAssertTrue(reveal(app,wikipedia));wikipedia.switches.firstMatch.tap()
        let turnOn=app.buttons["sources.wikipedia.turnOn"];XCTAssertTrue(turnOn.waitForExistence(timeout:5));turnOn.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:wikipedia)],timeout:5),.completed)
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Notizbuch");open(app,"wikipedia");choose(app,"Notizbuch")
        let insert=app.buttons["sources.insert"];insert.tap()
        let shorten=app.buttons["Mit Schreibwerkzeugen kürzen"].firstMatch;XCTAssertTrue(shorten.waitForExistence(timeout:5),"An untouched article is offered Writing Tools before it goes on the page")
        XCTAssertTrue(app.buttons["Unverändert einfügen"].firstMatch.exists,"And the insert as it is")
        keep(app,"Question before an article is inserted")
        shorten.tap()
        let text=app.textViews["sources.preview.text"];XCTAssertTrue(text.waitForExistence(timeout:5),"The question leads to the preview of the article")
        XCTAssertTrue((text.value as? String ?? "").hasPrefix("Ein Notizbuch ist ein Buch"),"\(String(describing:text.value))")
        XCTAssertTrue(app.buttons["sources.preview.tools"].exists,"The preview offers Writing Tools");XCTAssertFalse(app.buttons["sources.preview.reset"].exists,"Nothing to take back yet")
        // The preview selects the whole text for the tools once it has settled; what is typed then takes its place, as their result would.
        Thread.sleep(forTimeInterval:2);text.typeText("Kurz gesagt: ein Buch.")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == 'Kurz gesagt: ein Buch.'"),object:text)],timeout:5),.completed,"\(String(describing:text.value))")
        XCTAssertTrue(app.buttons["sources.preview.reset"].waitForExistence(timeout:5),"A changed text can go back to the first paragraph")
        keep(app,"An article shortened in its preview")
        app.buttons["BackButton"].firstMatch.tap()
        let row=hit(app,"Notizbuch");XCTAssertTrue(reveal(app,row));XCTAssertTrue(row.label.contains("Text geändert"),row.label)
        XCTAssertEqual(insert.label,"Einfügen (1)","The article is still chosen");insert.tap();XCTAssertTrue(gone(insert),"A changed article is not asked about again")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        XCTAssertTrue(page.contains("Notizbuch\nKurz gesagt: ein Buch.\nQuelle: Wikipedia, „Notizbuch“, bearbeitet, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Notizbuch"),page)
        keep(app,"Page with a shortened article")
    }
    // The app summarizes by itself only through Private Cloud Compute, here a fake: off until its disclosure is confirmed, then an untouched article lands as its summary.
    @MainActor func testSummariesComeOnAfterTheirDisclosureAndAnArticleLandsSummarized() {
        let app=sourcesApp("allowed",german:true,tools:true)
        app.buttons["sources.page"].tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch;XCTAssertTrue(reveal(app,wikipedia));wikipedia.switches.firstMatch.tap()
        let turnOn=app.buttons["sources.wikipedia.turnOn"];XCTAssertTrue(turnOn.waitForExistence(timeout:5));turnOn.tap()
        let summaries=app.switches["sources.page.summaries"].firstMatch;XCTAssertTrue(reveal(app,summaries));XCTAssertEqual(summaries.value as? String,"0","Off by default")
        summaries.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Ist das eingeschaltet'")).firstMatch.waitForExistence(timeout:5),"The disclosure comes first")
        keep(app,"Disclosure of the summaries")
        app.buttons["sources.summaries.turnOn"].tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:summaries)],timeout:5),.completed)
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Notizbuch");open(app,"wikipedia");choose(app,"Notizbuch")
        let insert=app.buttons["sources.insert"];insert.tap();XCTAssertTrue(gone(insert),"No question about Writing Tools: the app summarizes by itself")
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        XCTAssertTrue(page.contains("Notizbuch\nKurz: Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient.\nQuelle: Wikipedia, „Notizbuch“, bearbeitet, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Notizbuch"),page)
        keep(app,"Page with a summarized article")
    }
    // Review of Build 38: Cancel during a summary fetched for an insert from an article's preview gives up only that insert. The preview and the choice stay, and the sheet does not close.
    // The fixture "stalled" never answers a summary, so the insert waits until Cancel.
    @MainActor func testCancellingASummaryFromThePreviewKeepsThePreviewAndTheChoice() {
        let app=sourcesApp("stalled",german:true)
        app.buttons["sources.page"].tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch;XCTAssertTrue(reveal(app,wikipedia));wikipedia.switches.firstMatch.tap()
        let turnOn=app.buttons["sources.wikipedia.turnOn"];XCTAssertTrue(turnOn.waitForExistence(timeout:5));turnOn.tap()
        let summaries=app.switches["sources.page.summaries"].firstMatch;XCTAssertTrue(reveal(app,summaries));summaries.switches.firstMatch.tap()
        let confirm=app.buttons["sources.summaries.turnOn"];XCTAssertTrue(confirm.waitForExistence(timeout:5));confirm.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:summaries)],timeout:5),.completed)
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Notizbuch");open(app,"wikipedia");choose(app,"Notizbuch")
        let article=hit(app,"Notizbuch");XCTAssertTrue(reveal(app,article));article.tap()
        XCTAssertTrue(app.navigationBars["Fundstelle"].waitForExistence(timeout:5))
        app.buttons["sources.preview.insert"].tap()
        let stop=app.buttons["sources.preview.stop"];XCTAssertTrue(stop.waitForExistence(timeout:5),"The preview offers Cancel while the summary is fetched")
        XCTAssertTrue(app.staticTexts["sources.preview.summarizing"].exists,"and says where the text goes")
        keep(app,"Preview while a summary is fetched")
        stop.tap();XCTAssertTrue(gone(stop))
        XCTAssertFalse(app.staticTexts["sources.preview.summarizing"].exists)
        XCTAssertTrue(app.navigationBars["Fundstelle"].exists,"The preview stays");XCTAssertTrue(app.textViews["sources.preview.text"].exists)
        XCTAssertEqual(app.buttons["sources.preview.select"].label,"Aus der Auswahl nehmen","The article is still chosen")
        XCTAssertTrue(app.buttons["sources.preview.insert"].isEnabled,"and can be inserted again")
        keep(app,"Preview after the summary was given up")
        app.buttons["BackButton"].firstMatch.tap()
        let insert=app.buttons["sources.insert"];XCTAssertTrue(insert.waitForExistence(timeout:5),"The sheet stays");XCTAssertEqual(insert.label,"Einfügen (1)")
    }
    // Weather is off until its disclosure is confirmed. Then a Search that names it asks Apple Weather, here a fake: offline the list says so,
    // three days come under Apple's mark, and a day lands with the line of its source.
    @MainActor func testWeatherComesOnAfterItsDisclosureAndADayLandsWithItsSource() {
        let app=sourcesApp("allowed",german:true)
        search(app,"Wetter Stuttgart")
        XCTAssertFalse(app.descendants(matching:.any)["sources.group.weather"].waitForExistence(timeout:3),"Off by default")
        app.buttons["sources.page"].tap()
        let weather=app.switches["sources.page.weather"].firstMatch;XCTAssertTrue(reveal(app,weather));XCTAssertEqual(weather.value as? String,"0")
        weather.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Ist Wetter eingeschaltet'")).firstMatch.waitForExistence(timeout:5),"The disclosure comes first")
        keep(app,"Disclosure of Weather")
        app.buttons["sources.weather.turnOn"].tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:weather)],timeout:5),.completed)
        XCTAssertEqual(app.switches["sources.page.wikipedia"].firstMatch.value as? String,"0","Wikipedia stays off")
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Wetter Offline")
        XCTAssertTrue(reveal(app,app.staticTexts["Wetter ließ sich nicht lesen. Versuch es gleich noch einmal."]),"Without a connection the list says so")
        keep(app,"Weather without a connection")
        search(app,"Wetter Stuttgart")
        XCTAssertTrue(reveal(app,app.staticTexts["3 Treffer"]),"Today and the two days after it")
        open(app,"weather")
        // The units come with a no-break space the page text does not keep, so the row is read around them.
        let today=hit(app,"Stuttgart, ");XCTAssertTrue(reveal(app,today));XCTAssertTrue(today.label.contains("Cloudy · 3") && today.label.contains("Niederschlag 40"),today.label)
        choose(app,"Stuttgart, ")
        // Below the days, so it is looked for last: the list does not come back up by itself.
        let legal=app.descendants(matching:.any)["sources.weather.legal"].firstMatch
        XCTAssertTrue(reveal(app,legal),"The link to Apple's other data sources stands with the rows");XCTAssertEqual(legal.label,"Weitere Datenquellen");XCTAssertTrue(app.staticTexts["Apple Weather"].exists,"and so does Apple's mark")
        keep(app,"Three days of weather under Apple's mark")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (1)");insert.tap();XCTAssertTrue(gone(insert))
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        for part in ["Wetter Stuttgart, ",": Cloudy, 3 °C bis 8 °C, Niederschlagswahrscheinlichkeit 40 %\nQuelle: \u{F8FF} Weather, https://weatherkit.apple.com/legal-attribution.html"] { XCTAssertTrue(page.contains(part),"\(part) in \(page)") }
        keep(app,"Page with a day of weather")
    }
    // Feedback on Build 29 from the Duo: of several entries chosen in the search only one reached the page.
    // Below the notes of a page there was room for the heading and one entry; the others went unseen to the next page.
    @MainActor func testEntriesChosenTogetherAreAllOnThePageShownAfterInsert() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":"allowed"]
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Notes "+UUID().uuidString)
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app)
        // Notes down to the foot of the page, then back to reading.
        selectEditorMode("Schreiben",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.1)).tap()
        let notes=app.textViews.firstMatch;XCTAssertTrue(notes.waitForExistence(timeout:10));notes.typeText((1...18).map { "Zeile \($0)" }.joined(separator:"\n"))
        selectEditorMode("Lesen",in:app);Thread.sleep(forTimeInterval:2)
        openEditorPageMenu(app,"editor.insertMenu")
        let item=app.buttons["Aus Quellen einfügen"];XCTAssertTrue(item.waitForExistence(timeout:5));item.tap()
        let chosen=["Trade fair","Project review","Night shift","Send the agenda"]
        when(app,"Heute");search(app,"")
        open(app,"calendar");for title in chosen.prefix(3) {choose(app,title)}
        open(app,"reminders");choose(app,"Send the agenda")
        when(app,"Jederzeit");search(app,"Anna");open(app,"contacts");choose(app,"Anna Berg")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (5)")
        insert.tap();XCTAssertTrue(gone(insert),"The sheet closes once everything arrived")
        let shown=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in
            let text=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
            return (chosen+["Anna Berg"]).allSatisfy { text.contains($0) }
        },object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[shown],timeout:15),.completed,"Every chosen entry is on the page shown: \(app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" })")
        keep(app,"Page after inserting five entries below full notes")
        app.terminate()
    }
    // Arrange regroups and sorts the results from the count line; the preview inserts its hit alone, and the rest of the choice stays.
    @MainActor func testArrangeTheResultsAndInsertOneHitFromItsPreview() {
        let app=sourcesApp("allowed",german:true)
        let field=app.textFields["sources.field"];XCTAssertTrue(field.waitForExistence(timeout:5));field.tap();field.typeText("Muster")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout:5));XCTAssertTrue(app.buttons["sources.search"].isHittable,"Search stays in reach above the keyboard")
        keep(app,"Sources sheet with the keyboard up")
        app.buttons["sources.search"].tap()
        let arrange=app.buttons["sources.arrange"];XCTAssertTrue(reveal(app,arrange))
        let count=app.staticTexts["2 Treffer"];XCTAssertTrue(count.exists)
        let window=app.windows.firstMatch.frame
        XCTAssertTrue(arrange.isHittable);XCTAssertLessThanOrEqual(arrange.frame.maxX,window.maxX);XCTAssertLessThanOrEqual(count.frame.maxX,arrange.frame.minX,"Count and Arrange side by side")
        // The row is 44 pt high. On the Duo it lies from 494 1/3 pt to 538 1/3 pt, and a third of a point is not exact in binary: the two edges subtract to 43.99999999999994.
        XCTAssertGreaterThanOrEqual(arrange.frame.height,44-1e-9,"\(arrange.frame)")
        keep(app,"Count line with Arrange")
        arrange.tap()
        let none=app.buttons["Keine Gruppen"];XCTAssertTrue(none.waitForExistence(timeout:5));XCTAssertTrue(app.buttons["Neueste zuerst"].exists)
        keep(app,"Arrange menu open")
        none.tap()
        XCTAssertTrue(app.descendants(matching:.any)["sources.group.all"].waitForExistence(timeout:5),"One group")
        XCTAssertTrue(reveal(app,hit(app,"Tom Kurz")),"No groups shows the hits at once")
        arrange.tap();let source=app.buttons["Nach Quelle"];XCTAssertTrue(source.waitForExistence(timeout:5));source.tap()
        open(app,"source.contacts");choose(app,"Anna Berg")
        let tom=hit(app,"Tom Kurz");XCTAssertTrue(reveal(app,tom));tom.tap()
        XCTAssertTrue(app.navigationBars["Fundstelle"].waitForExistence(timeout:5))
        let only=app.buttons["sources.preview.insert"];XCTAssertTrue(only.isHittable);XCTAssertTrue(app.buttons["sources.preview.select"].isHittable)
        keep(app,"Preview with Insert and Select")
        only.tap()
        XCTAssertTrue(gone(only),"Back to the list once inserted")
        XCTAssertTrue(app.staticTexts["„Tom Kurz“ eingefügt"].waitForExistence(timeout:10),"The list says it landed")
        XCTAssertEqual(app.buttons["sources.insert"].label,"Einfügen (1)","Anna stays chosen")
        keep(app,"After inserting one hit from its preview")
        app.buttons["Abbrechen"].firstMatch.tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10))
        let value=text.value as? String ?? "";XCTAssertTrue(value.contains("Tom Kurz"),value);XCTAssertFalse(value.contains("Anna Berg"),value)
    }
    // Build 32 feedback: photos are searched with the other sources, not chosen in a row of their own.
    @MainActor func testAPhotoFoundInTheSearchGoesOnThePageWithTheTextInOneUndoStep() {
        let app=sourcesApp("allowed",german:true)
        search(app,"Summer");open(app,"photos")
        keep(app,"Photos found by their album")
        choose(app,"Sunset at the harbor");choose(app,"Boat ride")
        let picker=app.buttons["sources.photos"];XCTAssertTrue(reveal(app,picker),"The picker row ends the results")
        XCTAssertTrue(picker.label.hasPrefix("In Fotos nach „Summer“ suchen"),picker.label)
        search(app,"Anna");open(app,"contacts");choose(app,"Anna Berg")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (3)")
        insert.tap();XCTAssertTrue(gone(insert),"The sheet closes once everything arrived")
        let pictures=app.images.matching(NSPredicate(format:"label == %@","Bild"))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == 2"),object:pictures)],timeout:30),.completed,"The photo and the video's frame are on the page")
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));XCTAssertTrue((text.value as? String ?? "").contains("Anna Berg"))
        keep(app,"Page with two photos and a contact")
        let undo=app.buttons["editor.undo"].firstMatch
        if !undo.isHittable { app.buttons["editor.more"].firstMatch.tap() }
        XCTAssertTrue(undo.waitForExistence(timeout:5));undo.tap()
        XCTAssertTrue(gone(app.textViews.firstMatch),"One undo takes the text back");XCTAssertTrue(gone(pictures.firstMatch),"and the pictures")
    }
    @MainActor func testDeniedSourcesSayWhereToTurnThemOn() {
        let app=sourcesApp("denied",german:false)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Not allowed: '")).firstMatch.waitForExistence(timeout:10))
        XCTAssertTrue(app.buttons["Open Settings"].exists);XCTAssertFalse(app.buttons["sources.continue"].exists,"Refused is not the same as not asked")
        // Feedback on Builds 32 and 33: no photo entry of its own on the sheet. The picker row ends the results of a search.
        // No scrolling here: the row stood right under "Open Settings", in view on every display, and a swipe on this short list leaves an animation XCTest then waits a minute for at every step.
        let picker=app.buttons["sources.photos"];XCTAssertFalse(picker.exists,"Before a search the sheet shows no photo entry")
        XCTAssertFalse(app.buttons["sources.insert"].isEnabled)
        keep(app,"Sources sheet with every source refused")
        // The library finds nothing without access; the picker searches what the pictures show.
        search(app,"harbor")
        XCTAssertTrue(reveal(app,picker));XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"label BEGINSWITH 'Search Photos for “harbor”'"),object:picker)],timeout:10),.completed,picker.label)
        keep(app,"Photo picker row after a search with photos refused")
        app.buttons["Cancel"].firstMatch.tap()
        openSourcesSettings(app,german:false)
        XCTAssertTrue(reveal(app,app.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS 'You can allow it in Settings under Apps > MeetingBook.'")).firstMatch))
        keep(app,"Settings page Sources, refused")
    }
    // With selected photos only, iOS shows no alert of its own. The sheet says that only those are searched and leads to Settings.
    @MainActor func testSelectedPhotosOnlySaySoAndLeadToSettings() {
        let app=sourcesApp("limited",german:false)
        // The sheet is up and has read the access before the row is called absent; it stood right under the filters, in view without scrolling.
        XCTAssertTrue(app.textFields["sources.field"].waitForExistence(timeout:10));XCTAssertTrue(app.buttons["sources.where"].firstMatch.waitForExistence(timeout:10))
        XCTAssertFalse(app.buttons["sources.photos"].exists,"No photo row on the sheet before a search")
        search(app,"Summer")
        let settings=app.buttons["sources.photos.settings"];XCTAssertTrue(reveal(app,settings),"The way to share more photos")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Only the photos you shared with MeetingBook are searched.'")).firstMatch.exists)
        keep(app,"Sources sheet with selected photos only")
    }
    // Not part of a gate: the one run without the fixture, against the simulator's own photo library and the real Wikipedia.
    // On request only: xcodebuild gets TEST_RUNNER_LIVE_SOURCES=1, the simulator has network, simctl allowed calendar, reminders and contacts,
    // and one picture was added to its library today.
    @MainActor func testLiveSourcesWithoutTheFixture() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_SOURCES"] == "1","Only on request: it needs the network and the simulator's own photos")
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app);createNote(app,title:"Live "+UUID().uuidString)
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();openBookIfNeeded(app)
        openEditorPageMenu(app,"editor.insertMenu")
        let entry=app.buttons["Aus Quellen einfügen"];XCTAssertTrue(entry.waitForExistence(timeout:5));entry.tap()
        // Photos is the one source not asked yet, so the sheet opens on its card: the card asks, then iOS.
        let proceed=app.buttons["sources.continue"].firstMatch;XCTAssertTrue(proceed.waitForExistence(timeout:30),"The card names the photos as not asked yet")
        XCTAssertTrue(app.staticTexts["Noch nicht gefragt: Fotos"].exists)
        keep(app,"Live 0: the card that asks for the photos");proceed.tap()
        let allow=XCUIApplication(bundleIdentifier:"com.apple.springboard").buttons.matching(NSPredicate(format:"label CONTAINS[c] 'Full Access' OR label CONTAINS[c] 'alle Fotos' OR label CONTAINS[c] 'Vollen Zugriff'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout:30),"iOS asks for the photos");allow.tap()
        let place=app.buttons["sources.where"].firstMatch;XCTAssertTrue(place.waitForExistence(timeout:30))
        keep(app,"Live 1: the sheet before any search")
        XCTAssertFalse(app.buttons["sources.photos"].exists,"No photo row on the sheet before a search")
        place.tap();let all=app.buttons["Alle Quellen"].firstMatch;XCTAssertTrue(all.waitForExistence(timeout:10));keep(app,"Live 2: Where with the photos allowed and Wikipedia off");closeMenu(app,all)
        when(app,"Heute");search(app,"")
        open(app,"photos");keep(app,"Live 3: today's photos from the simulator's library")
        let circle=app.buttons.matching(NSPredicate(format:"identifier == 'sources.select'")).firstMatch;XCTAssertTrue(reveal(app,circle),"A photo of today is found");circle.tap()
        let picker=app.buttons["sources.photos"];XCTAssertTrue(reveal(app,picker),"After a search the picker row ends the results");keep(app,"Live 4: the picker row after a search")
        let insert=app.buttons["sources.insert"];XCTAssertEqual(insert.label,"Einfügen (1)");insert.tap();XCTAssertTrue(gone(insert),"The sheet closes once the photo arrived")
        let pictures=app.images.matching(NSPredicate(format:"label == %@","Bild"))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == 1"),object:pictures)],timeout:30),.completed,"The photo is on the page")
        keep(app,"Live 5: the photo on the page")
        // Wikipedia is off until its disclosure; then the request is a real one.
        openEditorPageMenu(app,"editor.insertMenu");XCTAssertTrue(entry.waitForExistence(timeout:5));entry.tap()
        search(app,"Notizbuch")
        XCTAssertFalse(app.descendants(matching:.any)["sources.group.wikipedia"].waitForExistence(timeout:3),"Off by default")
        app.buttons["sources.page"].tap()
        let wikipedia=app.switches["sources.page.wikipedia"].firstMatch;XCTAssertTrue(reveal(app,wikipedia));wikipedia.switches.firstMatch.tap()
        let turnOn=app.buttons["sources.wikipedia.turnOn"];XCTAssertTrue(turnOn.waitForExistence(timeout:5),"The disclosure comes first");keep(app,"Live 6: the disclosure of Wikipedia");turnOn.tap()
        app.buttons["BackButton"].firstMatch.tap()
        search(app,"Notizbuch")
        XCTAssertTrue(app.descendants(matching:.any)["sources.group.wikipedia"].firstMatch.waitForExistence(timeout:30),"Wikipedia answered the app's own request")
        open(app,"wikipedia");keep(app,"Live 7: articles from the real Wikipedia")
        let article=app.buttons.matching(NSPredicate(format:"identifier == 'sources.select'")).firstMatch;XCTAssertTrue(reveal(app,article));article.tap()
        XCTAssertEqual(insert.label,"Einfügen (1)");insert.tap();XCTAssertTrue(gone(insert))
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10))
        let page=app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" }.joined(separator:"\n")
        XCTAssertTrue(page.contains("Quelle: Wikipedia, „") && page.contains("CC BY-SA 4.0, https://de.wikipedia.org/wiki/"),page)
        keep(app,"Live 8: the article on the page")
    }
}

// Build 32 on the unfolded Duo: "Einfügen muss umschalten zwischen links und rechts falls es zwei Seiten zu sehen gibt." Insert names both pages of the spread with their numbers,
// ticks the one it puts things on and brings the other forward. Here the left page belongs to one note and the right one to another. With one page in view there is no choice.
extension EditorUITests {
    @MainActor func testInsertSwitchesBetweenTheLeftAndTheRightPage() {
        let spread=UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation=spread ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if spread {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,33,flat"}
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Left note");if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);createNote(app,title:"Right note");if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:15),"Page 3 is the new note's page")
        // The whole display: the window's own picture cut off the submenu on the laid out Duo spread.
        func screen(_ name: String) { let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot) }
        func side(_ name: String) -> XCUIElement { app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch }
        func active() -> Int? {
            let viewport=app.scrollViews["editor.viewport"].firstMatch.frame
            return [1,2,3,4].first { app.folio($0).exists && viewport.minX<=app.folio($0).frame.midX && app.folio($0).frame.midX<=viewport.maxX }
        }
        func becomes(_ page: Int,_ name: String) {
            let done=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in active() == page},object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[done],timeout:15),.completed,"\(name): page \(String(describing:active())) is active")
        }
        openEditorPageMenu(app,"editor.insertMenu")
        XCTAssertTrue(app.buttons["Insert page"].waitForExistence(timeout:5))
        guard spread else { Thread.sleep(forTimeInterval:1);screen("Insert with one page in view");XCTAssertFalse(side("Left page").exists || side("Right page").exists,"One page in view leaves no choice");return }
        becomes(3,"the new note")
        let left=side("Left page"),right=side("Right page")
        XCTAssertTrue(left.waitForExistence(timeout:5) && right.exists,"Insert names both pages");XCTAssertTrue(left.label.contains("2") && right.label.contains("3"),"with their numbers: \(left.label), \(right.label)")
        XCTAssertTrue(right.isSelected || right.value as? String == "1","The right page is ticked: \(String(describing:right.value))")
        Thread.sleep(forTimeInterval:1);screen("Insert on the right page of the spread")
        left.tap();becomes(2,"Left page")
        screen("After choosing the left page")
        // The menu may have closed with the page change; then it is opened again.
        if !app.buttons["Add date"].waitForExistence(timeout:3) {openEditorPageMenu(app,"editor.insertMenu")}
        XCTAssertTrue(side("Left page").isSelected || side("Left page").value as? String == "1","The left page is ticked now")
        app.buttons["Add date"].tap()
        let today=Date.now.formatted(Date.FormatStyle(date:.long,time:.omitted,locale:Locale(identifier:"en_US")))
        let date=app.textViews.matching(NSPredicate(format:"value == %@",today)).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout:10),"The date goes on the left page");XCTAssertLessThan(date.frame.midX,app.otherElements["notebook.paper"].firstMatch.frame.midX)
        becomes(2,"after the date")
        openEditorPageMenu(app,"editor.insertMenu");app.buttons["Insert page"].tap();useLinedTemplate(app)
        // After page 2, not after page 3: the new page is page 3, and the right note's page moves to 4.
        XCTAssertTrue(app.folio(of:4).waitForExistence(timeout:15));becomes(3,"the inserted page")
        screen("Page inserted after the left page")
        // Within one note the page changes without a new editor, and the menu stays open for the next tap.
        openEditorPageMenu(app,"editor.insertMenu");side("Left page").tap();becomes(2,"Left page within one note")
        Thread.sleep(forTimeInterval:1);screen("Insert after choosing the left page of the same note")
        XCTAssertTrue(app.buttons["Insert page"].exists,"The menu stays open for the next tap");XCTAssertTrue(side("Left page").isSelected || side("Left page").value as? String == "1")
    }
}

// Build 32 on the Duo: "Vergrößerte Ansicht erlaubt kein scrollen" and "Mit dem Finger malen ist irgendwie Quatsch wir haben ja Pencil Kit". The switch is gone: in Draw PencilKit decides,
// and where no Pencil is paired one finger draws. The larger reading view scrolls with one finger while reading; in Draw one finger draws on a page made larger and leaves it where it is.
extension EditorUITests {
    @MainActor func testTheLargerViewScrollsAndAFingerDrawsWithoutASwitch() {
        let spread=UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation=spread ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if spread {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,33,flat"}
        app.launch();openBookIfNeeded(app);createNote(app,title:"Larger view")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        // On the spread pages 2 and 3 lie side by side.
        if spread {insertPage(app);insertPage(app);app.buttons["editor.next"].tap();XCTAssertTrue(app.folio(3).waitForExistence(timeout:15));Thread.sleep(forTimeInterval:2)}
        func screen(_ name: String) { let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot) }
        let page=app.otherElements["Canonical page"].firstMatch,viewport=app.scrollViews["editor.viewport"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout:10))
        openEditorPageMenu(app,"editor.pageOptions")
        let larger=app.descendants(matching:.any)["Larger reading view"].firstMatch;XCTAssertTrue(larger.waitForExistence(timeout:5))
        XCTAssertFalse(app.descendants(matching:.any)["Draw with finger"].exists,"No switch for drawing with the finger");larger.tap()
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1.5)
        let whole=page.frame;XCTAssertGreaterThan(whole.width,viewport.frame.width,"The larger reading view is on: \(whole)")
        func drag(_ from: CGFloat,_ to: CGFloat) {viewport.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:from)).press(forDuration:0.1,thenDragTo:viewport.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:to)),withVelocity:.slow,thenHoldForDuration:0.2);Thread.sleep(forTimeInterval:1)}
        drag(0.75,0.25)
        XCTAssertLessThan(page.frame.minY,whole.minY-50,"One finger scrolls the larger page while reading: \(whole) to \(page.frame)")
        screen("Larger reading view scrolled by one finger")
        // On the spread the page beside the active one shows the same part of its page and moves with it, under a finger of its own too.
        let passive=app.descendants(matching:.any)["passive.paper"].firstMatch
        if spread {
            XCTAssertTrue(passive.waitForExistence(timeout:5),"The spread shows the page beside the active one")
            let before=page.frame,beside=passive.frame
            passive.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.3)).press(forDuration:0.1,thenDragTo:passive.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.6)),withVelocity:.slow,thenHoldForDuration:0.2);Thread.sleep(forTimeInterval:1)
            XCTAssertGreaterThan(page.frame.minY,before.minY+50,"A finger on the page beside scrolls both: \(before) to \(page.frame), beside \(beside) to \(passive.frame)")
            screen("Both pages scrolled from the page beside")
        }
        selectEditorMode("Draw",in:app);Thread.sleep(forTimeInterval:1.5)
        // The inserted pages may already have made Undo live, so the ink is read from the picture of the page.
        let blank=viewport.screenshot().pngRepresentation
        drag(0.3,0.45)
        XCTAssertNotEqual(viewport.screenshot().pngRepresentation,blank,"One finger draws a stroke")
        // Pinched larger, the page in Draw takes one finger as ink and does not move under it; two fingers move it, which the unit tests check.
        viewport.pinch(withScale:2.5,velocity:2);Thread.sleep(forTimeInterval:1.5)
        let zoomed=page.frame;XCTAssertGreaterThan(zoomed.width,viewport.frame.width,"The page is pinched larger: \(zoomed)")
        drag(0.6,0.4)
        XCTAssertEqual(page.frame.minY,zoomed.minY,accuracy:2,"One finger draws on the larger page and does not scroll it")
        screen("Drawing on the larger page")
    }
}

// A planner filled from the calendar, on the fixture of MEETINGBOOK_SOURCES_FIXTURE: no system dialog, no real calendar.
extension EditorUITests {
    /// Opens the day plan in the chooser of "Insert page" and turns on "Fill in appointments".
    @MainActor private func dayPlanWithAppointments(_ fixture: String) -> (XCUIApplication,XCUIElement) {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":fixture]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Planner "+UUID().uuidString)
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        let search=app.searchFields["Name, category or topic"]
        if !search.waitForExistence(timeout:2),app.buttons["Search"].firstMatch.isHittable {app.buttons["Search"].firstMatch.tap()}
        XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText("focus")
        let card=app.buttons["template.planner.day_1"].firstMatch;XCTAssertTrue(card.waitForExistence(timeout:10));card.tap()
        let toggle=app.switches["template.fillEvents"].firstMatch
        for _ in 0..<8 where !toggle.waitForExistence(timeout:2) || !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(toggle.value as? String,"0","Off until it is turned on")
        // A tap in the middle of the row misses the switch; the switch inside it flips.
        toggle.switches.firstMatch.tap()
        return (app,toggle)
    }
    @MainActor func testADayPlanIsFilledWithTheAppointmentsOfItsDay() {
        let (app,toggle)=dayPlanWithAppointments("allowed")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:toggle)],timeout:5),.completed)
        // On the outer Duo display the bar with "Use template" can scroll away with the form; it comes back at the top.
        let use=app.buttons["Use template"];for _ in 0..<8 where !use.waitForExistence(timeout:2) { app.swipeDown() }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:use)],timeout:20),.completed)
        use.tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15))
        // The review at nine is in its hour row on the first page of the day; a cell too narrow for all of it still begins with the time.
        let review=app.textViews.matching(NSPredicate(format:"value BEGINSWITH '9:00 AM'")).firstMatch
        XCTAssertTrue(review.waitForExistence(timeout:10),"The appointment is on the page")
    }
    @MainActor func testTheCalendarCategoryHoldsPlannersThatStartFilled() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":"allowed"]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Calendar "+UUID().uuidString)
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        XCTAssertTrue(app.buttons["template.meetingbook.lined"].firstMatch.waitForExistence(timeout:10),"The book's paper stands first")
        // The planners that fill themselves are templates of a category of their own.
        let category=app.descendants(matching:.any)["chooser.category"].firstMatch;XCTAssertTrue(category.waitForExistence(timeout:10));category.tap()
        let calendar=app.descendants(matching:.any).matching(NSPredicate(format:"label == 'From calendar & reminders'")).firstMatch;XCTAssertTrue(calendar.waitForExistence(timeout:5));calendar.tap()
        let card=app.buttons["template.calendar.planner.day_1"].firstMatch;XCTAssertTrue(card.waitForExistence(timeout:10),"The day plan is in the category")
        XCTAssertFalse(app.buttons["template.meetingbook.lined"].exists,"Only the calendar templates")
        card.tap()
        let toggle=app.switches["template.fillEvents"].firstMatch
        for _ in 0..<8 where !toggle.waitForExistence(timeout:2) || !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:toggle)],timeout:5),.completed,"Already on")
        let use=app.buttons["Use template"];for _ in 0..<8 where !use.waitForExistence(timeout:2) { app.swipeDown() }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:use)],timeout:20),.completed)
        use.tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15))
        XCTAssertTrue(app.textViews.matching(NSPredicate(format:"value BEGINSWITH '9:00 AM'")).firstMatch.waitForExistence(timeout:10),"The appointment is on the page")
    }
    @MainActor func testAToDoListFromTheCategoryHoldsTheOpenReminders() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_SOURCES_FIXTURE":"allowed"]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Reminders "+UUID().uuidString)
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        let category=app.descendants(matching:.any)["chooser.category"].firstMatch;XCTAssertTrue(category.waitForExistence(timeout:10));category.tap()
        let calendar=app.descendants(matching:.any).matching(NSPredicate(format:"label == 'From calendar & reminders'")).firstMatch;XCTAssertTrue(calendar.waitForExistence(timeout:5));calendar.tap()
        let card=app.buttons["template.calendar.journal.todo"].firstMatch
        for _ in 0..<6 where !card.waitForExistence(timeout:2) || !card.isHittable { app.swipeUp() }
        card.tap()
        let toggle=app.switches["template.fillReminders"].firstMatch
        for _ in 0..<8 where !toggle.waitForExistence(timeout:2) || !toggle.isHittable { app.swipeUp() }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '1'"),object:toggle)],timeout:5),.completed,"Already on")
        let use=app.buttons["Use template"];for _ in 0..<8 where !use.waitForExistence(timeout:2) { app.swipeDown() }
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:use)],timeout:20),.completed)
        use.tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15))
        // The earliest due stands in the first row.
        XCTAssertTrue(app.textViews.matching(NSPredicate(format:"value BEGINSWITH 'Pay the invoice'")).firstMatch.waitForExistence(timeout:10),"The reminder is on the page")
    }
    @MainActor func testARefusedCalendarTurnsTheSwitchBackOff() {
        let (app,toggle)=dayPlanWithAppointments("denied")
        XCTAssertTrue(app.descendants(matching:.any)["template.fillRefused"].waitForExistence(timeout:10),"The page says why")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == '0'"),object:toggle)],timeout:5),.completed,"The switch is off again")
        XCTAssertTrue(app.buttons["Open Settings"].exists)
    }
}
