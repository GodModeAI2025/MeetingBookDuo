import XCTest

/// The board over the book through the DEBUG hook: every kind goes on, a finger draws, and after closing and a relaunch the same board comes back from its one document.
final class BoardUITests: XCTestCase {
    override func setUp() {super.setUp();continueAfterFailure=false}
    @MainActor private func capture(_ app: XCUIApplication,_ title: String) {
        let image=XCTAttachment(screenshot:app.screenshot());image.name=title;image.lifetime = .keepAlways;add(image)
        let tree=XCTAttachment(string:app.debugDescription);tree.name=title+" hierarchy";tree.lifetime = .keepAlways;add(tree)
    }
    @MainActor private func launch(_ library: String,arguments extra: [String]=[]) -> XCUIApplication {
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]+extra
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":library,"MEETINGBOOK_TEST_BOARD":"1"]
        app.launch()
        return app
    }
    /// The surface's value starts with the zoom and the number of objects; behind "stand=" the test hook adds a fingerprint of the whole board.
    @MainActor private func state(_ app: XCUIApplication) -> (count: Int,stand: String) {
        let value=app.descendants(matching:.any)["Tafel"].value as? String ?? ""
        let count=value.components(separatedBy:", ").dropFirst().first.flatMap { Int($0.split(separator:" ").first ?? "") } ?? -1
        let stand=value.components(separatedBy:" ").first { $0.hasPrefix("stand=") } ?? ""
        return (count,stand)
    }
    @MainActor private func waitForCount(_ count: Int,in app: XCUIApplication,_ step: String) {
        let deadline=Date().addingTimeInterval(10)
        while state(app).count != count && Date()<deadline {RunLoop.current.run(until:Date().addingTimeInterval(0.2))}
        XCTAssertEqual(state(app).count,count,step)
    }
    @MainActor private func insert(_ title: String,in app: XCUIApplication) {
        let menu=app.buttons["Hinzufügen"];XCTAssertTrue(menu.waitForExistence(timeout:10));menu.tap()
        let entry=app.buttons[title].firstMatch;XCTAssertTrue(entry.waitForExistence(timeout:5),title);entry.tap()
    }
    @MainActor private func fromLibrary(_ title: String,in app: XCUIApplication) {
        insert("Bibliothek",in:app)
        // On a phone the search sits behind a button at the bottom of the sheet.
        let search=app.searchFields.firstMatch
        if !search.waitForExistence(timeout:3),app.buttons["Search"].firstMatch.exists {app.buttons["Search"].firstMatch.tap()}
        XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText(title)
        let entry=app.buttons[title].firstMatch;XCTAssertTrue(entry.waitForExistence(timeout:5),title);entry.tap()
    }
    @MainActor private func endTyping(_ app: XCUIApplication) {
        // Tapping empty paper ends the text editor that "Text" and "Mindmap" open. New objects sit in the middle and the keyboard covers the bottom, so the tap goes high on the left.
        app.descendants(matching:.any)["Tafel"].coordinate(withNormalizedOffset:CGVector(dx:0.08,dy:0.25)).tap()
    }

    @MainActor func testEveryKindDrawingAndReopenFromTheDocument() {
        XCUIDevice.shared.orientation = .portrait
        let library=UUID().uuidString
        // -tafelMedien puts two pictures and a file card on the empty board, without the system pickers.
        var app=launch(library,arguments:["-tafelMedien"])
        let board=app.descendants(matching:.any)["Tafel"]
        XCTAssertTrue(board.waitForExistence(timeout:20),"the hook opens the board over the book")
        waitForCount(3,in:app,"pictures and card")
        var count=3
        for title in ["Rechteck","Linie","Tabelle","Notiz"] {insert(title,in:app);count+=1;waitForCount(count,in:app,title)}
        insert("Text",in:app);count+=1;waitForCount(count,in:app,"Text");endTyping(app)
        insert("Mindmap",in:app);count+=1;waitForCount(count,in:app,"Mindmap");endTyping(app)
        fromLibrary("Herz",in:app);count+=1;waitForCount(count,in:app,"symbol")
        fromLibrary("Rahmen",in:app);count+=1;waitForCount(count,in:app,"frame")
        app.buttons["Zeichnen"].tap()
        let finger=app.switches["Finger"].firstMatch.exists ? app.switches["Finger"].firstMatch : app.buttons["Finger"].firstMatch
        XCTAssertTrue(finger.waitForExistence(timeout:5));finger.tap()
        board.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.75)).press(forDuration:0.05,thenDragTo:board.coordinate(withNormalizedOffset:CGVector(dx:0.35,dy:0.85)))
        count+=1;waitForCount(count,in:app,"drawing")
        app.buttons["Fertig"].firstMatch.tap()
        capture(app,"board with every kind")
        let before=state(app)
        XCTAssertFalse(before.stand.isEmpty,"the hook reports a fingerprint")
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(board.waitForNonExistence(timeout:10),"closing returns to the book")
        app.terminate()

        app=launch(library)
        XCTAssertTrue(app.descendants(matching:.any)["Tafel"].waitForExistence(timeout:20))
        waitForCount(count,in:app,"reopened from the document")
        XCTAssertEqual(state(app).stand,before.stand,"the same board, not only the same number of objects")
        capture(app,"board reopened")
    }
    /// The board on a book page: added from the Page menu, drawn on by a finger, closed to its picture, opened again by a tap while reading,
    /// one undo step on the page, and the same board after a relaunch.
    @MainActor func testABoardOnABookPage() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        // Any value but 1 adds the board's fingerprint and leaves the DEBUG board shut.
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_BOARD":"page"]
        app.launch()
        createNote(app,title:"Board")
        insertPage(app)
        selectEditorMode("Read",in:app)
        openEditorPageMenu(app,"editor.insertMenu")
        let add=app.buttons["Add board"];XCTAssertTrue(add.waitForExistence(timeout:5));add.tap()
        let surface=app.descendants(matching:.any)["Tafel"]
        XCTAssertTrue(surface.waitForExistence(timeout:20),"the new board opens at once")
        waitForCount(0,in:app,"an empty board")
        app.buttons["Zeichnen"].tap()
        // Without a Pencil a finger draws from the start, as it does on the page.
        surface.coordinate(withNormalizedOffset:CGVector(dx:0.15,dy:0.75)).press(forDuration:0.05,thenDragTo:surface.coordinate(withNormalizedOffset:CGVector(dx:0.35,dy:0.85)))
        waitForCount(1,in:app,"drawing")
        app.buttons["Fertig"].firstMatch.tap()
        insert("Rechteck",in:app);waitForCount(2,in:app,"shape")
        insert("Text",in:app);waitForCount(3,in:app,"text");endTyping(app)
        let drawn=state(app);XCTAssertFalse(drawn.stand.isEmpty)
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(surface.waitForNonExistence(timeout:20),"closing returns to the page")
        let picture=app.images["Board"]
        XCTAssertTrue(picture.waitForExistence(timeout:20),"the page shows the board as a picture")
        capture(app,"board on the page")
        func turn(_ button: String,to page: Int) {
            let arrow=app.buttons[button].firstMatch;XCTAssertTrue(arrow.waitForExistence(timeout:10));arrow.tap()
            XCTAssertTrue(app.folio(page).waitForExistence(timeout:15),"page \(page)")
        }
        turn("Next page",to:2);turn("Previous page",to:1)
        func reopen(_ step: String) {
            XCTAssertTrue(picture.waitForExistence(timeout:20),step);Thread.sleep(forTimeInterval:1);picture.tap()
            XCTAssertTrue(surface.waitForExistence(timeout:20),"a tap while reading opens the board, \(step)")
            waitForCount(3,in:app,step);XCTAssertEqual(state(app).stand,drawn.stand,"the same objects, \(step)")
        }
        reopen("after turning the page")
        // The book's shortcut for the next page does nothing while the board is open.
        app.typeKey(.rightArrow,modifierFlags:.command);Thread.sleep(forTimeInterval:2);XCTAssertTrue(surface.exists,"the board stays open")
        insert("Notiz",in:app);waitForCount(4,in:app,"sticky note")
        app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:5),"and the book stays on its page")
        let undo=app.buttons["editor.undo"];XCTAssertTrue(undo.waitForExistence(timeout:10))
        let enabled=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:undo)
        XCTAssertEqual(XCTWaiter.wait(for:[enabled],timeout:15),.completed);undo.tap()
        // One undo on the page takes back the whole board session.
        Thread.sleep(forTimeInterval:2);reopen("after undo")
        app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        app.terminate();app.launch();openBookIfNeeded(app)
        reopen("after a relaunch")
        capture(app,"board after a relaunch")
    }
    /// Feedback from the Duo, Build 27: a closed board had no way back in. Chosen in Select mode it opens from the bar beside it, comes back to its page with what was drawn,
    /// and a tap opens it while typing as it does while reading. In German the bar fits the outer display, its alternative text left to the page menu.
    @MainActor func testAChosenBoardOpensFromItsBarAndATapOpensItWhileTyping() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_BOARD":"page"]
        app.launch()
        createNote(app,title:"Again")
        selectEditorMode("Read",in:app)
        openEditorPageMenu(app,"editor.insertMenu")
        let add=app.buttons["Add board"];XCTAssertTrue(add.waitForExistence(timeout:5));add.tap()
        let surface=app.descendants(matching:.any)["Tafel"]
        XCTAssertTrue(surface.waitForExistence(timeout:20),"the new board opens at once")
        func draw(_ y: CGFloat,count: Int) {
            app.buttons["Zeichnen"].tap()
            surface.coordinate(withNormalizedOffset:CGVector(dx:0.2,dy:y)).press(forDuration:0.05,thenDragTo:surface.coordinate(withNormalizedOffset:CGVector(dx:0.7,dy:y+0.1)))
            waitForCount(count,in:app,"stroke \(count)");app.buttons["Fertig"].firstMatch.tap()
        }
        func close() {app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20),"closing returns to the page")}
        draw(0.3,count:1);close()
        let picture=app.images["Board"];XCTAssertTrue(picture.waitForExistence(timeout:20),"the page shows the board")
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1)
        // A tap beside the board, below the bar, leaves nothing chosen, so both pictures are taken without grips.
        func letGo() -> Data {app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:picture.frame.midX,dy:picture.frame.maxY+200)).tap();Thread.sleep(forTimeInterval:1.5);return picture.screenshot().pngRepresentation}
        let before=letGo()
        picture.tap()
        let open=app.buttons["editor.picture.openBoard"]
        XCTAssertTrue(open.waitForExistence(timeout:5),"the bar of a chosen board offers to open it");XCTAssertTrue(open.isHittable)
        XCTAssertFalse(app.buttons["editor.picture.rotate"].exists,"a board does not turn");XCTAssertFalse(app.buttons["editor.picture.format"].exists,"and takes no Format, its look is the board's")
        capture(app,"board chosen in Select mode")
        open.tap()
        XCTAssertTrue(surface.waitForExistence(timeout:20),"Open board opens it");waitForCount(1,in:app,"the same board");capture(app,"board opened from the bar")
        draw(0.6,count:2);close()
        XCTAssertTrue(picture.waitForExistence(timeout:20))
        XCTAssertNotEqual(letGo(),before,"the picture on the page shows the second stroke")
        capture(app,"board drawn on again")
        // While typing a tap on the board opened a text block on it.
        selectEditorMode("Type",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(surface.waitForExistence(timeout:20),"a tap while typing opens the board");waitForCount(2,in:app,"the same board while typing")
        XCTAssertFalse(app.keyboards.firstMatch.exists,"no keyboard stays over the board")
        close()
        app.terminate()
        app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"]
        app.launch();openBookIfNeeded(app)
        let tafel=app.images["Tafel"];XCTAssertTrue(tafel.waitForExistence(timeout:20))
        selectEditorMode("Auswählen",in:app);Thread.sleep(forTimeInterval:1);tafel.tap()
        let viewport=app.descendants(matching:.any)["editor.viewport"].firstMatch
        XCTAssertTrue(app.buttons["editor.picture.openBoard"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["editor.picture.altText"].exists,"a board's alternative text is in the page menu")
        XCTAssertFalse(app.buttons["editor.picture.format"].exists,"a board takes no Format")
        for id in ["editor.picture.openBoard","editor.picture.remove"] {
            let button=app.buttons[id];XCTAssertTrue(button.isHittable,id)
            XCTAssertGreaterThanOrEqual(button.frame.minX,viewport.frame.minX,id);XCTAssertLessThanOrEqual(button.frame.maxX,viewport.frame.maxX,id)
        }
        XCTAssertEqual(app.buttons["editor.picture.openBoard"].label,"Tafel öffnen")
        capture(app,"German bar of a chosen board")
    }
    /// Feedback from the Duo, Build 27: grips only where a pull does something. Each corner a chosen board shows makes it smaller, and the opposite corner stays.
    @MainActor func testEveryCornerOfAChosenBoardPullsIt() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_BOARD":"page"]
        app.launch()
        createNote(app,title:"Corners")
        selectEditorMode("Read",in:app)
        openEditorPageMenu(app,"editor.insertMenu")
        let add=app.buttons["Add board"];XCTAssertTrue(add.waitForExistence(timeout:5));add.tap()
        let surface=app.descendants(matching:.any)["Tafel"]
        XCTAssertTrue(surface.waitForExistence(timeout:20))
        insert("Rechteck",in:app);waitForCount(1,in:app,"shape")
        app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        let picture=app.images["Board"];XCTAssertTrue(picture.waitForExistence(timeout:20))
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(app.buttons["editor.picture.remove"].waitForExistence(timeout:5))
        let viewport=app.descendants(matching:.any)["editor.viewport"].firstMatch.frame
        for corner in 0..<4 {
            let start=picture.frame,right=corner%2 == 1,down=corner>=2
            let x=min(max(right ? start.maxX+10 : start.minX-10,viewport.minX+22),viewport.maxX-22),y=min(max(down ? start.maxY+10 : start.minY-10,viewport.minY+22),viewport.maxY-22)
            let finger=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x,dy:y))
            finger.press(forDuration:0.3,thenDragTo:finger.withOffset(CGVector(dx:right ? -50 : 50,dy:down ? -36 : 36)),withVelocity:.slow,thenHoldForDuration:0.2)
            let smaller=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in picture.frame.width<start.width-20},object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[smaller],timeout:10),.completed,"corner \(corner) makes the board smaller: \(start) to \(picture.frame)")
            let now=picture.frame
            XCTAssertEqual(right ? now.minX : now.maxX,right ? start.minX : start.maxX,accuracy:2,"corner \(corner)");XCTAssertEqual(down ? now.minY : now.maxY,down ? start.minY : start.maxY,accuracy:2,"corner \(corner)")
        }
        capture(app,"board after a pull at each corner")
    }
    // On the unfolded Duo half of the boards lie on the page beside the active one, which is a still picture. One tap there brings the page forward and opens the board.
    @MainActor func testABoardOnTheNeighbouringPageOpensWithOneTap() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_BOARD":"page","MEETINGBOOK_SYNTHETIC_DUO":"62,33,flat"]
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Neighbour")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        insertPage(app);insertPage(app)
        // To the last page: page 3, the right page of the spread.
        let next=app.buttons["editor.next"];XCTAssertTrue(next.waitForExistence(timeout:15))
        for _ in 0..<4 where next.isEnabled {next.tap();Thread.sleep(forTimeInterval:2)}
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:15));XCTAssertFalse(next.isEnabled,"page 3 is the active one");selectEditorMode("Read",in:app)
        openEditorPageMenu(app,"editor.insertMenu")
        let add=app.buttons["Add board"];XCTAssertTrue(add.waitForExistence(timeout:5));add.tap()
        let surface=app.descendants(matching:.any)["Tafel"]
        XCTAssertTrue(surface.waitForExistence(timeout:20),"the new board opens on page 3")
        insert("Rechteck",in:app);waitForCount(1,in:app,"shape")
        app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        XCTAssertTrue(app.images["Board"].waitForExistence(timeout:20),"page 3 shows the board")
        // The left page comes forward; page 3 with its board is now the still picture beside it.
        // The paper is 951 by 669: the left page lies from 63 to 476, the right one from 476 to 889, each about 0.57 of the page's 720 by 1000.
        let paper=app.otherElements["notebook.paper"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout:15));paper.coordinate(withNormalizedOffset:CGVector(dx:0.284,dy:0.84)).tap()
        XCTAssertTrue(app.images["Board"].waitForNonExistence(timeout:15),"page 2 is the active one")
        XCTAssertFalse(surface.exists,"a tap beside the board only brings the page forward")
        Thread.sleep(forTimeInterval:2)
        // The board stands at 80,80 with 560 by 400 on the page of 720 by 1000.
        paper.coordinate(withNormalizedOffset:CGVector(dx:0.718,dy:0.253)).tap()
        XCTAssertTrue(surface.waitForExistence(timeout:20),"one tap on the board of the neighbouring page opens it")
        waitForCount(1,in:app,"the same board");capture(app,"board opened from the neighbouring page")
        app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        XCTAssertTrue(app.images["Board"].waitForExistence(timeout:20),"and page 3 is the active one")
    }
}

// Build 32 on the unfolded Duo: "Die Kontext Menüs sind falsch." The bar of a board chosen on the left page squeezed "Tafel öffnen" and "Entfernen" until the words broke into syllables.
// A board and a photo are chosen on the left and on the right page of the spread, and on the outer display: each button of their bar stands whole, one line high, side by side and in reach.
extension BoardUITests {
    @MainActor func testTheBarsOfAChosenBoardAndPictureStandWholeOnTheInnerDuoSpread() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");try barsStandWhole(fold:"62,33,flat")
    }
    @MainActor func testTheBarsOfAChosenBoardAndPictureStandWholeOnTheIPadSpread() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The spread needs the iPad");try barsStandWhole(fold:nil)
    }
    @MainActor func testTheBarsOfAChosenBoardAndPictureStandWholeOnTheOuterDisplay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,"The outer Duo display is a phone");try barsStandWhole(fold:nil)
    }
    @MainActor private func barsStandWhole(fold: String?) throws {
        continueAfterFailure=true
        let spread=UIDevice.current.userInterfaceIdiom == .pad
        XCUIDevice.shared.orientation=spread ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_BOARD":"page"]
        if let fold {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]=fold}
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Bars");if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        for _ in 0..<(spread ? 4 : 1) {insertPage(app)}
        func screen(_ name: String) { let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name=name;shot.lifetime = .keepAlways;add(shot) }
        func page(_ number: Int) {if !app.folio(number).waitForExistence(timeout:15) {screen("not on page \(number)");XCTFail("page \(number)")};Thread.sleep(forTimeInterval:1.5)}
        // A tap on an arrow while the closed board still settles can go unheard, as in the test of the neighbouring page; it is given again.
        func turn(_ id: String,to number: Int) {
            let button=app.buttons[id]
            for _ in 0..<3 where !app.folio(number).exists {
                XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:button)],timeout:20),.completed,id)
                button.tap();_ = app.folio(number).waitForExistence(timeout:8)
            }
            page(number)
        }
        func choose(_ side: String) {
            openEditorPageMenu(app,"editor.insertMenu")
            let entry=app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@",side)).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout:5),side);entry.tap();Thread.sleep(forTimeInterval:2)
        }
        // The menu stays open within one note. A tap on the page just chosen closes it; were it passed on, it would only fall on bare paper there.
        func close(_ right: Bool) {
            let entry=app.buttons.matching(NSPredicate(format:"label IN %@",["Insert page","Seite einfügen"])).firstMatch
            if entry.exists {app.otherElements["notebook.paper"].firstMatch.coordinate(withNormalizedOffset:CGVector(dx:right ? 0.7 : 0.3,dy:0.85)).tap();XCTAssertTrue(entry.waitForNonExistence(timeout:5),"the menu closes")}
        }
        func addBoard() {
            if !app.buttons["Add board"].exists {openEditorPageMenu(app,"editor.insertMenu")}
            let add=app.buttons["Add board"];XCTAssertTrue(add.waitForExistence(timeout:5));add.tap()
            let surface=app.descendants(matching:.any)["Tafel"];XCTAssertTrue(surface.waitForExistence(timeout:20))
            insert("Rechteck",in:app);waitForCount(1,in:app,"shape")
            app.buttons["Schließen"].firstMatch.tap();XCTAssertTrue(surface.waitForNonExistence(timeout:20))
        }
        func photoHere() {
            app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1"
            app.launch();openBookIfNeeded(app);XCTAssertTrue(app.images["Bild"].firstMatch.waitForExistence(timeout:60),"the photo is on the page")
            app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]=nil
        }
        func whole(_ chosen: XCUIElement,_ name: String) {
            selectEditorMode("Auswählen",in:app);Thread.sleep(forTimeInterval:1);chosen.tap()
            XCTAssertTrue(app.buttons["editor.picture.remove"].waitForExistence(timeout:5),"\(name): the bar comes");Thread.sleep(forTimeInterval:1);screen(name)
            let shown=["editor.picture.openBoard","editor.picture.altText","editor.picture.rotate","editor.picture.format","editor.picture.remove"].map { app.buttons[$0] }.filter(\.exists)
            let window=app.windows.firstMatch.frame,frames=shown.map(\.frame)
            print("BAR \(name): \(zip(shown.map(\.label),frames).map { "\($0) \($1)" })")
            XCTAssertGreaterThanOrEqual(shown.count,2,name)
            for (button,frame) in zip(shown,frames) {
                XCTAssertTrue(button.isHittable,"\(name): \(button.label) is in reach");XCTAssertTrue(window.contains(frame),"\(name): \(button.label) \(frame) lies in the window \(window)")
                XCTAssertLessThanOrEqual(frame.height,52,"\(name): \(button.label) is one line high: \(frame)");XCTAssertGreaterThanOrEqual(frame.width,43.5,"\(name): \(button.label) is a finger wide: \(frame)")
            }
            let sorted=frames.sorted { $0.minX<$1.minX }
            for (left,right) in zip(sorted,sorted.dropFirst()) {XCTAssertLessThanOrEqual(left.maxX,right.minX+0.5,"\(name): the buttons stand side by side: \(sorted)")}
            selectEditorMode("Lesen",in:app)
        }
        if spread {
            // Boards on pages 2 and 5, photos on pages 3 and 4: the spreads 2|3 and 4|5 each hold a board and a photo.
            turn("editor.next",to:2);addBoard()
            turn("editor.next",to:4);choose("Right page");addBoard()
            choose("Left page");photoHere();page(4)
            whole(app.images["Bild"].firstMatch,"photo on the left page")
            choose("Rechte Seite");close(true);whole(app.images["Tafel"].firstMatch,"board on the right page")
            turn("editor.previous",to:3);photoHere();page(3)
            whole(app.images["Bild"].firstMatch,"photo on the right page")
            choose("Linke Seite");close(false);whole(app.images["Tafel"].firstMatch,"board on the left page")
        } else {
            addBoard();turn("editor.next",to:2);photoHere();page(2)
            whole(app.images["Bild"].firstMatch,"photo on the outer display")
            turn("editor.previous",to:1);whole(app.images["Tafel"].firstMatch,"board on the outer display")
        }
    }
}
