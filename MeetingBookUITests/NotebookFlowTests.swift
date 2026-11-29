import XCTest
extension XCUIApplication {
    /// The number at the foot of a leaf. It is a button that asks for a page, found by its identifier: "Page N" also names the cells of the overview.
    func folio(_ number: Int) -> XCUIElement {buttons["notebook.folio.\(number)"]}
    /// A folio that gives the length of the book as "of N".
    func folio(of total: Int) -> XCUIElement {buttons.matching(NSPredicate(format:"identifier BEGINSWITH 'notebook.folio.' AND value == %@","of \(total)")).firstMatch}
}
extension XCTestCase {
    @MainActor func openBookIfNeeded(_ app: XCUIApplication) {
        // A note left by an earlier test that stopped the app is closed, so it fails that test only.
        let stopped=app.alerts["MeetingBook stopped unexpectedly"];if stopped.exists {stopped.buttons["Close"].tap()}
        let open=app.buttons["cover.open"]
        if open.waitForExistence(timeout:3),open.isHittable {open.tap()}
    }
    @MainActor func showLibraryIfNeeded(_ app: XCUIApplication) {
        openBookIfNeeded(app)
        if app.launchArguments.contains("new") { return }
        if app.descendants(matching:.any)["notebook.index"].exists && app.descendants(matching:.any)["notebook.index"].isHittable {return}
        let index=app.buttons["notebook.showIndex"]
        if index.waitForExistence(timeout:3),index.isHittable {index.tap()}

    }

    @MainActor func openNotebookActions(_ app: XCUIApplication) {
        showLibraryIfNeeded(app)
        let button=app.buttons["notebook.actions"]
        XCTAssertTrue(button.waitForExistence(timeout:10));button.tap()
    }
    @MainActor func beginNamedNote(_ app: XCUIApplication,title:String) {
        showLibraryIfNeeded(app);app.buttons["New note"].tap()
        let field=app.textFields["Title"];XCTAssertTrue(field.waitForExistence(timeout:10));field.tap();field.typeText(title)
        app.alerts.buttons["Choose template"].tap()
    }
    /// Opens the page menu and, when named, one of its submenus: "editor.insertMenu", "editor.pageActions" or "editor.pageOptions".
    @MainActor func openEditorPageMenu(_ app: XCUIApplication,_ submenu: String?=nil) {
        let keyboard=app.buttons["editor.keyboard.pageMenu"],normal=app.buttons["editor.pageMenu"]
        let menu=keyboard.exists && keyboard.isHittable ? keyboard : normal
        XCTAssertTrue(menu.waitForExistence(timeout:10));XCTAssertTrue(menu.isHittable);menu.tap()
        if let submenu {let item=app.buttons[submenu];XCTAssertTrue(item.waitForExistence(timeout:5),submenu);item.tap()}
    }
    /// Switches one of the options of the page menu, such as the larger reading view.
    @MainActor func switchOption(_ app: XCUIApplication,_ label: String) {
        openEditorPageMenu(app,"editor.pageOptions")
        let toggle=app.descendants(matching:.any)[label].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout:5));toggle.tap()
    }
    @MainActor func selectEditorMode(_ title: String,in app: XCUIApplication) {
        let keyboard=app.buttons["editor.keyboard.mode"],normal=app.buttons["editor.mode"]
        let menu=keyboard.exists && keyboard.isHittable ? keyboard : normal
        XCTAssertTrue(menu.waitForExistence(timeout:10));XCTAssertTrue(menu.isHittable);menu.tap()
        let item=app.buttons[title];XCTAssertTrue(item.waitForExistence(timeout:5));item.tap()
    }
    @MainActor func createNote(_ app: XCUIApplication,title: String) {
        if app.buttons["BackButton"].waitForExistence(timeout:5) { app.buttons["BackButton"].tap() }
        showLibraryIfNeeded(app)
        beginNamedNote(app,title:title)
        useLinedTemplate(app)
    }
    /// Picks lined paper in the open template chooser and confirms it.
    @MainActor func useLinedTemplate(_ app: XCUIApplication) {
        let search=app.searchFields["Name, category or topic"]
        if !search.waitForExistence(timeout:2),app.buttons["Search"].firstMatch.isHittable {app.buttons["Search"].firstMatch.tap()}
        XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText("Lined paper")
        let choice=app.buttons["template.meetingbook.lined"].firstMatch
        if choice.waitForExistence(timeout:5) { choice.tap() } else { app.staticTexts["Lined paper"].firstMatch.tap() }
        let use=app.buttons["Use template"];XCTAssertTrue(use.waitForExistence(timeout:10))
        let enabled=NSPredicate(format:"enabled == true");XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:enabled,object:use)],timeout:20),.completed)
        use.tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15))
    }
    /// Inserts a lined page after the current one. The app then shows the new page; these flows go on from the page they were on, so the helper turns back to it.
    @MainActor func insertPage(_ app: XCUIApplication) {
        openEditorPageMenu(app,"editor.pageActions");app.buttons["Insert page"].tap()
        useLinedTemplate(app)
        for button in ["Previous page","Next page"] {
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons[button].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:20),.completed,button)
            if button == "Previous page" {app.buttons[button].firstMatch.tap()}
        }
    }
}
final class NotebookFlowTests: XCTestCase {
    @MainActor func testFinalGermanEmptyStateAndSingularTemplate() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();showLibraryIfNeeded(app)
        if app.buttons["BackButton"].waitForExistence(timeout:3) {app.buttons["BackButton"].tap()}
        XCTAssertTrue(app.staticTexts["Hier sind noch keine Notizen"].waitForExistence(timeout:15))
        capture(app,"DE final empty sidebar complete headline")
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","new"];app.launch();showLibraryIfNeeded(app)
        let search=app.searchFields["Name, Kategorie oder Thema"]
        if !search.waitForExistence(timeout:2), app.buttons["Suchen"].firstMatch.isHittable {app.buttons["Suchen"].firstMatch.tap()}
        XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText("Liniert")
        let first=app.buttons["template.meetingbook.lined"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout:10));first.tap()
        XCTAssertTrue(app.staticTexts["1 Seite"].waitForExistence(timeout:15))
        XCTAssertFalse(app.staticTexts["1 Seiten"].exists)
        capture(app,"DE final template singular and action")
    }
    @MainActor func testBookmarkRemovalRefreshesListAndStartup() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TRACE_NAVIGATION":"1"];app.launch();showLibraryIfNeeded(app)
        func showIndex() {
            showLibraryIfNeeded(app)
        }
        // On the outer display of the Duo the bookmark waits in the More menu.
        func bookmark() {
            if !app.buttons["editor.bookmark"].waitForExistence(timeout:2) { app.buttons["editor.more"].tap();XCTAssertTrue(app.buttons["Bookmark"].waitForExistence(timeout:5)) }
            app.buttons["Bookmark"].tap()
        }
        createNote(app,title:"Bookmark A");bookmark()
        createNote(app,title:"Bookmark B");bookmark()
        showIndex()
        app.buttons["notebook.scope"].tap();app.buttons["Bookmarks"].tap()
        let rows=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","notebook.hit."))
        let two=XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == 2"),object:rows)
        XCTAssertEqual(XCTWaiter.wait(for:[two],timeout:5),.completed)
        let noteB=rows.matching(NSPredicate(format:"label BEGINSWITH %@","Bookmark B,")).firstMatch
        XCTAssertTrue(noteB.waitForExistence(timeout:10));noteB.tap()
        bookmark();showIndex()
        let one=XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == 1"),object:rows)
        XCTAssertEqual(XCTWaiter.wait(for:[one],timeout:5),.completed)
        app.terminate();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","bookmark"];app.launch();openBookIfNeeded(app)
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15));showLibraryIfNeeded(app)
        let noteA=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label BEGINSWITH %@","notebook.hit.","Bookmark A,")).firstMatch
        XCTAssertTrue(noteA.waitForExistence(timeout:10));XCTAssertTrue(noteA.isSelected)
        capture(app,"Removed latest bookmark falls back to A after relaunch")
    }

    @MainActor func testReadSwipeAndIncompleteDrag() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();showLibraryIfNeeded(app)
        createNote(app,title:"Swipe source");createNote(app,title:"Swipe destination")
        selectEditorMode("Read",in:app)
        let paper=app.otherElements["notebook.paper"].firstMatch
        XCTAssertTrue(paper.waitForExistence(timeout:10))
        let pager=app.descendants(matching:.any)["notebook.leafPager"].firstMatch
        XCTAssertTrue(pager.waitForExistence(timeout:10))
        let start=paper.coordinate(withNormalizedOffset:CGVector(dx:0,dy:0.4)).withOffset(CGVector(dx:6,dy:0))
        start.press(forDuration:0.05,thenDragTo:start.withOffset(CGVector(dx:30,dy:0)))
        XCTAssertTrue(app.folio(2).exists)
        XCTAssertTrue(pager.waitForExistence(timeout:10))
        start.press(forDuration:0.05,thenDragTo:paper.coordinate(withNormalizedOffset:CGVector(dx:0.85,dy:0.4)))
        XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        capture(app,"Read swipe returns to previous note")
    }

    @MainActor func testChooserAndFontDraftScreens() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","new"];app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();showLibraryIfNeeded(app)
        let search=app.searchFields["Name, category or topic"];XCTAssertTrue(search.waitForExistence(timeout:15))
        capture(app,"Chooser complete catalog")
        search.tap();search.typeText("travel")
        capture(app,"Travel search")
        app.terminate();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"];app.launch();showLibraryIfNeeded(app)
        if app.buttons["BackButton"].waitForExistence(timeout:5) { app.buttons["BackButton"].tap() }
        openNotebookActions(app);let studio=app.buttons["Font Studio"];XCTAssertTrue(studio.waitForExistence(timeout:10));studio.tap()
        let name=app.textFields["Name"];XCTAssertTrue(name.waitForExistence(timeout:10));name.tap();let projectName="Handwriting draft";name.typeText(projectName+"\n")
        app.buttons["Create project"].tap();let project=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@","font.project.",projectName)).firstMatch;for _ in 0..<12 where !project.isHittable {app.swipeUp()};guard project.waitForExistence(timeout:10) else { XCTFail("Saved font project not reachable");return };XCTAssertTrue(project.isHittable);project.tap()
        guard app.staticTexts["Draw A"].waitForExistence(timeout:10) else { XCTFail("Glyph editor not opened");return }
        let canvas=app.descendants(matching:.any)["font.glyph.canvas"].firstMatch
        for _ in 0..<4 where !app.buttons["Save character"].isHittable { scrollMargin(app) }
        XCTAssertTrue(canvas.exists)
        let start=canvas.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.75)),top=canvas.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.25)),end=canvas.coordinate(withNormalizedOffset:CGVector(dx:0.7,dy:0.75))
        start.press(forDuration:0.1,thenDragTo:top);top.press(forDuration:0.1,thenDragTo:end)
        capture(app,"Personal font glyph capture")
        app.buttons["Save character"].tap()
        for _ in 0..<3 where !app.staticTexts["Character saved locally"].exists { scrollMargin(app) }
        XCTAssertTrue(app.staticTexts["Character saved locally"].waitForExistence(timeout:10))
        app.buttons["Validate and publish version"].tap()
        let validation=app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@","Missing or invalid characters:")).firstMatch
        XCTAssertTrue(validation.waitForExistence(timeout:10))
        for _ in 0..<4 where !validation.isHittable { scrollMargin(app) }
        capture(app,"Incomplete font validation")
    }
    @MainActor func testLargeTypeChooser() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","new","-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();showLibraryIfNeeded(app)
        XCTAssertTrue(app.searchFields["Name, category or topic"].waitForExistence(timeout:15))
        let first=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","template.")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout:10));XCTAssertTrue(first.isHittable)
        XCTAssertFalse(first.label.isEmpty)
        capture(app,"Accessibility XXXL chooser")
        first.tap()
        let create=app.buttons["Use template"]
        for _ in 0..<8 where !create.isHittable {scrollMargin(app)}
        XCTAssertTrue(create.isHittable)
        capture(app,"Accessibility XXXL template detail action")
    }
    @MainActor func testSyntheticFontPublicationAndCancellation() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_FONT_FIXTURE":"1","MEETINGBOOK_FONT_BUILD_PAUSE":"1"]
        app.launch();showLibraryIfNeeded(app);openNotebookActions(app);XCTAssertTrue(app.buttons["Font Studio"].waitForExistence(timeout:15));app.buttons["Font Studio"].tap()
        let fixture=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","font.project.")).firstMatch
        XCTAssertTrue(fixture.waitForExistence(timeout:15));fixture.tap()
        let publish=app.buttons["Validate and publish version"]
        for _ in 0..<5 where !publish.isHittable { scrollMargin(app) }
        publish.tap();let cancel=app.buttons["Cancel build"];XCTAssertTrue(cancel.waitForExistence(timeout:5));cancel.tap()
        XCTAssertTrue(app.staticTexts["Published versions: 0"].waitForExistence(timeout:10));capture(app,"Synthetic full-glyph build cancelled")
        app.terminate();app.launchEnvironment["MEETINGBOOK_FONT_BUILD_PAUSE"]="0";app.launch();showLibraryIfNeeded(app)
        openNotebookActions(app);app.buttons["Font Studio"].tap();XCTAssertTrue(fixture.waitForExistence(timeout:10));fixture.tap()
        for _ in 0..<5 where !publish.isHittable { scrollMargin(app) }
        publish.tap()
        let published=app.staticTexts["Published locally. Existing notes keep their version."]
        XCTAssertTrue(published.waitForExistence(timeout:90));capture(app,"Synthetic full-glyph real TTF published")
        XCTAssertTrue(app.staticTexts["Published versions: 1"].exists)
    }
    @MainActor private func scrollMargin(_ app: XCUIApplication) { app.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.8)).press(forDuration:0.1,thenDragTo:app.coordinate(withNormalizedOffset:CGVector(dx:0.98,dy:0.35))) }
    @MainActor private func capture(_ app: XCUIApplication,_ name:String) { let attachment=XCTAttachment(screenshot:XCUIScreen.main.screenshot());attachment.name=name;attachment.lifetime = .keepAlways;add(attachment) }
}


extension NotebookFlowTests {
    @MainActor func testManyFontProjectsRemainReachableAfterScrollingAndRelaunch() {
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_FONT_PROJECT_COUNT":"20"];app.launch();showLibraryIfNeeded(app)
        openNotebookActions(app);XCTAssertTrue(app.buttons["Font Studio"].waitForExistence(timeout:15));app.buttons["Font Studio"].tap()
        let project=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@","font.project.","QA project 20")).firstMatch
        for _ in 0..<15 where !project.isHittable {app.swipeUp()}
        XCTAssertTrue(project.isHittable);project.tap()
        XCTAssertTrue(app.staticTexts["Draw A"].waitForExistence(timeout:10))
        capture(app,"Twentieth project reachable after actual scrolling")
        app.terminate();app.launch();showLibraryIfNeeded(app);openNotebookActions(app);app.buttons["Font Studio"].tap()
        for _ in 0..<15 where !project.isHittable {app.swipeUp()}
        XCTAssertTrue(project.isHittable);project.tap()
        XCTAssertTrue(app.staticTexts["Draw A"].waitForExistence(timeout:10))
    }
}

extension NotebookFlowTests {
    @MainActor private func photoFresh(_ app:XCUIApplication) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();showLibraryIfNeeded(app)
    }
    @MainActor private func photoEnterText(_ app:XCUIApplication,_ value:String) {
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout:10));app.textViews.firstMatch.typeText(value)
    }
    @MainActor private func photoDismissKeyboard(_ app:XCUIApplication) {
        let dismiss=app.buttons["editor.keyboard.dismiss"]
        if dismiss.isHittable {dismiss.tap()}
    }
    @MainActor private func photoPickerCancel(hideKeyboard:Bool) {
        let app=XCUIApplication();photoFresh(app);createNote(app,title:"Photo cancel "+UUID().uuidString);photoEnterText(app,"Picker cancellation Ω")
        if hideKeyboard {photoDismissKeyboard(app)}
        openEditorPageMenu(app,"editor.insertMenu");app.buttons["Import image"].tap()
        let cancel=app.buttons["Cancel"].firstMatch;XCTAssertTrue(cancel.waitForExistence(timeout:15));capture(app,"Native picker before cancellation");cancel.tap()
        XCTAssertEqual(app.textViews.firstMatch.value as? String,"Picker cancellation Ω")
    }
    @MainActor func testImagePickerWithoutKeyboardCancellation() {photoPickerCancel(hideKeyboard:true)}
    @MainActor func testImagePickerWithKeyboardCancellation() {photoPickerCancel(hideKeyboard:false)}
    @MainActor func testSeededPhotoImportAndReopen() throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_SEEDED_PHOTO_FIXTURE"] == "1" else {throw XCTSkip("Requires synthetic app icon seeded in an isolated simulator Photos library")}
        let app=XCUIApplication();photoFresh(app);let title="Photo import "+UUID().uuidString;createNote(app,title:title);photoEnterText(app,"Image selection Ω")
        photoDismissKeyboard(app);openEditorPageMenu(app,"editor.insertMenu");app.buttons["Import image"].tap()
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.staticTexts["Loading…"])
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:45),.completed);capture(app,"Seeded native photo grid")
        app.buttons["Cancel"].tap();XCTAssertEqual(app.textViews.firstMatch.value as? String,"Image selection Ω")
        let closed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:app.navigationBars["Photos"])
        XCTAssertEqual(XCTWaiter.wait(for:[closed],timeout:15),.completed)
        if !app.buttons["editor.keyboard.pageMenu"].isHittable {app.textViews.firstMatch.tap()}
        openEditorPageMenu(app,"editor.insertMenu");app.buttons["Import image"].tap()
        let seeded=app.images.matching(identifier:"PXGGridLayout-Info").firstMatch
        XCTAssertTrue(seeded.waitForExistence(timeout:45));seeded.tap()
        let imported=app.images.matching(NSPredicate(format:"label == %@","Image")).firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout:30))
        openEditorPageMenu(app);app.buttons["Save locally"].tap()
        XCTAssertTrue(app.staticTexts["Saved locally"].waitForExistence(timeout:30))
        app.terminate();app.launch();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:20))
        XCTAssertTrue(imported.waitForExistence(timeout:20));selectEditorMode("Type",in:app)
        XCTAssertEqual(app.textViews.firstMatch.value as? String,"Image selection Ω");capture(app,"Image and exact text after relaunch")
        selectEditorMode("Select",in:app)
        let start=imported.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.3))
        start.press(forDuration:0.5,thenDragTo:start.withOffset(CGVector(dx:0,dy:220)))
        XCTAssertTrue(imported.frame.minY>300);capture(app,"Moved image exposes text")
    }
}


extension NotebookFlowTests {
    @MainActor func testPaperBookShellIndexAndCommands() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-paper","ivory"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_FONT_PROJECT_COUNT":"1"]
        app.launch();showLibraryIfNeeded(app)
        capture(app,"Book shell ivory empty index")
        createNote(app,title:"Ink e\u{301} 👩🏽‍💻")
        capture(app,"Book shell ivory active page portrait")
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Exact e\u{301} 👩🏽‍💻")
        capture(app,"Book shell native keyboard")
        app.buttons["editor.keyboard.dismiss"].tap()
        app.buttons["notebook.showIndex"].tap()
        XCTAssertTrue(app.descendants(matching:.any)["notebook.index"].waitForExistence(timeout:10))
        capture(app,"Book shell ivory selected index")
        app.buttons["notebook.closeIndex"].tap()
        XCTAssertEqual(text.value as? String,"Exact e\u{301} 👩🏽‍💻")
        app.buttons["editor.more"].tap()
        XCTAssertTrue(app.buttons["Choose template"].waitForExistence(timeout:5));app.buttons["Choose template"].tap()
        let insertSearch=app.searchFields["Name, category or topic"]
        XCTAssertTrue(insertSearch.waitForExistence(timeout:10));insertSearch.tap();insertSearch.typeText("Lined paper")
        app.buttons["template.meetingbook.lined"].firstMatch.tap()
        let insert=app.buttons["Use template"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:insert)],timeout:20),.completed)
        insert.tap()
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10))
        app.buttons["editor.more"].tap();app.buttons["Customize"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout:10));capture(app,"Book shell customize reachable");app.buttons["Done"].tap()
        openEditorPageMenu(app,"editor.pageActions");XCTAssertTrue(app.buttons["Copy page"].waitForExistence(timeout:5));capture(app,"Book shell page commands reachable")
        // Save locally stands in the menu itself: a tap beside the submenu closes it first.
        app.coordinate(withNormalizedOffset:CGVector(dx:0.05,dy:0.15)).tap();XCTAssertTrue(app.buttons["Copy page"].waitForNonExistence(timeout:5))
        openEditorPageMenu(app);app.buttons["Save locally"].tap()
        openNotebookActions(app);app.buttons["Font Studio"].tap()
        XCTAssertTrue(app.buttons["symbols.open"].waitForExistence(timeout:10));app.buttons["Done"].tap()
        openNotebookActions(app);app.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["New writing"].waitForExistence(timeout:10));app.buttons["Done"].tap()
        openNotebookActions(app);app.buttons["Export and recovery"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout:10));capture(app,"Book shell recovery reachable");app.buttons["Done"].tap()
        app.buttons["notebook.closeIndex"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height},object:nil)],timeout:10),.completed)
        capture(app,"Book shell active page landscape")
        app.buttons["notebook.showIndex"].tap();capture(app,"Book shell index landscape")
        app.buttons["notebook.closeIndex"].tap()
        insertPage(app)
        insertPage(app)
        selectEditorMode("Read",in:app)
        let next=app.buttons["editor.next"]
        if !next.isHittable {app.buttons["editor.more"].tap()}
        app.buttons["Next page"].firstMatch.tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        capture(app,"Book shell true page pair")
        app.terminate()
    }
}

extension NotebookFlowTests {
    @MainActor func testPaperIndexPaletteAndLargeType() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        defer {XCUIDevice.shared.orientation = .portrait}
        for paper in ["classic","cream","rose","ivory"] {
            let app=XCUIApplication(),libraryID=UUID().uuidString
            app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-paper",paper]
            app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":libraryID]
            app.launch();createNote(app,title:"Selected \(paper) e\u{301}")
            app.buttons["notebook.showIndex"].tap()
            let row=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","notebook.hit.")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout:10));XCTAssertTrue(row.isSelected)
            capture(app,"Paper index selected ink \(paper)")
            if paper == "ivory" {
                createNote(app,title:"Second ivory note")
                app.buttons["notebook.showIndex"].tap()
                capture(app,"Ivory selected and unselected rows")
                app.terminate()
                app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
                app.launch();showLibraryIfNeeded(app)
                capture(app,"Ivory index accessibility XXXL")
                let close=app.buttons["notebook.closeIndex"]
                XCTAssertTrue(close.isHittable);close.tap()
                XCTAssertTrue(app.buttons["editor.more"].isHittable)
                capture(app,"Ivory page accessibility XXXL")
            }
            app.terminate()
        }
    }
}

extension NotebookFlowTests {
    @MainActor func testPaperIndexAndTruePairLayout() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        defer {XCUIDevice.shared.orientation = .portrait}
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-paper","ivory"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();showLibraryIfNeeded(app)
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.buttons["New note"].isHittable && !app.buttons["cover.open"].exists},object:nil)],timeout:10),.completed)
        capture(app,"iPad actual open empty paper index")
        createNote(app,title:"Paper index and actual pair")
        app.buttons["notebook.showIndex"].tap()
        capture(app,"iPad index and live active page portrait")
        app.buttons["notebook.closeIndex"].tap()
        insertPage(app)
        insertPage(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height},object:nil)],timeout:10),.completed)
        let next=app.buttons["editor.next"]
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:next)],timeout:10),.completed)
        next.tap()
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:10))
        capture(app,"iPad actual numbered pages 2 and 3 landscape")
        app.buttons["notebook.showIndex"].tap()
        XCTAssertFalse(app.folio(3).exists)
        capture(app,"iPad unnumbered index and active page 2 landscape")
        app.buttons["notebook.closeIndex"].tap()
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:10))
        // A turn puts the index away. While it stood beside the page there were no leaves to take, so no turn had its animation.
        app.buttons["notebook.showIndex"].tap()
        let index=app.descendants(matching:.any)["notebook.index"]
        XCTAssertTrue(index.waitForExistence(timeout:10))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:next)],timeout:10),.completed)
        next.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:index)],timeout:10),.completed)
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:10))
        XCTAssertTrue(app.folio(2).exists,"Both pages of the spread stand where the index was")
        XCTAssertTrue(app.descendants(matching:.any)["notebook.leafPager"].firstMatch.waitForExistence(timeout:10),"The next turn has its leaves again")
        // Beside the first page of the book no leaf is. The index stands there with nothing to close, and a turn leaves it behind.
        let previous=app.buttons["editor.previous"],first=app.folio(1)
        for _ in 0..<5 where !first.exists { if previous.isEnabled {previous.tap()};_=first.waitForExistence(timeout:3) }
        XCTAssertTrue(first.exists)
        XCTAssertTrue(index.waitForExistence(timeout:10),"The index stands beside the first page")
        XCTAssertFalse(app.buttons["notebook.closeIndex"].exists);XCTAssertFalse(app.folio(2).exists)
        capture(app,"iPad index beside the first page landscape")
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:next)],timeout:10),.completed)
        next.tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == false"),object:index)],timeout:10),.completed)
        XCTAssertTrue(app.folio(2).waitForExistence(timeout:10));XCTAssertTrue(app.folio(3).exists)
        app.terminate()
    }
}


extension NotebookFlowTests {
    // Wishes from the device: change the order of the notes in the index; on iPhone Duo the index is closed from the column, not by a cross in its head.
    @MainActor func testTheIndexChangesTheOrderOfNotesAndClosesFromOneButton() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();showLibraryIfNeeded(app)
        createNote(app,title:"Alpha note");createNote(app,title:"Beta note")
        XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:20))
        // A new note puts the index away. The rail opens it again once the book has turned to the note; until then the rail is disabled and a tap would be lost.
        let index=app.descendants(matching:.any)["notebook.index"]
        if !(index.exists && index.isHittable) {
            let showIndex=app.buttons["notebook.showIndex"]
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:showIndex)],timeout:30),.completed)
            showIndex.tap()
        }
        XCTAssertTrue(index.waitForExistence(timeout:10))
        XCTAssertEqual(app.buttons.matching(identifier:"notebook.actions").count,1,"One menu of notebook actions")
        let rows=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@","notebook.hit."))
        XCTAssertEqual(rows.count,2)
        XCTAssertTrue(rows.element(boundBy:0).label.contains("Alpha note"),rows.element(boundBy:0).label)
        rows.element(boundBy:0).press(forDuration:1.2)
        let down=app.buttons["Move down"];XCTAssertTrue(down.waitForExistence(timeout:5));down.tap()
        let swapped=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","Beta note"),object:rows.element(boundBy:0))
        XCTAssertEqual(XCTWaiter.wait(for:[swapped],timeout:15),.completed,"Beta stands first after Alpha moved down")
        XCTAssertTrue(rows.element(boundBy:1).label.contains("Alpha note"))
        // The same with the finger: Alpha, now second, is carried onto Beta and takes its place.
        rows.element(boundBy:1).press(forDuration:0.6,thenDragTo:rows.element(boundBy:0),withVelocity:.slow,thenHoldForDuration:0.6)
        let carried=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","Alpha note"),object:rows.element(boundBy:0))
        XCTAssertEqual(XCTWaiter.wait(for:[carried],timeout:15),.completed,"A dragged entry takes the place of the one it is dropped on")
        XCTAssertTrue(rows.element(boundBy:1).label.contains("Beta note"))
        capture(app,"Index after a note moved")
        // A note takes a new title from the same menu and keeps its place.
        rows.element(boundBy:0).press(forDuration:1.2)
        let rename=app.buttons["Rename"];XCTAssertTrue(rename.waitForExistence(timeout:5));rename.tap()
        let field=app.alerts.textFields.firstMatch;XCTAssertTrue(field.waitForExistence(timeout:10))
        XCTAssertEqual(field.value as? String,"Alpha note","The field begins with the title the note has")
        field.tap();field.typeText(String(repeating:XCUIKeyboardKey.delete.rawValue,count:"Alpha note".count)+"Gamma note")
        app.alerts.buttons["Rename"].tap()
        let renamed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","Gamma note"),object:rows.element(boundBy:0))
        XCTAssertEqual(XCTWaiter.wait(for:[renamed],timeout:15),.completed,"The entry shows the new title")
        XCTAssertFalse(rows.element(boundBy:0).label.contains("Alpha"));XCTAssertTrue(rows.element(boundBy:1).label.contains("Beta note"))
        capture(app,"Index after a note was renamed")
        // The trash stands in the same menu a slow drag ends on, so it asks before a note goes. The renamed note goes: Beta is open, and the index could not close without it.
        rows.element(boundBy:0).press(forDuration:1.2)
        let trash=app.buttons["Move to Trash"];XCTAssertTrue(trash.waitForExistence(timeout:5));trash.tap()
        let confirm=app.buttons["notebook.confirmTrash"].firstMatch,sheet=app.sheets.buttons["Move to Trash"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout:5) || sheet.waitForExistence(timeout:5),"The trash asks first")
        XCTAssertEqual(rows.count,2,"Nothing has gone before the answer");(confirm.exists ? confirm : sheet).tap()
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == 1"),object:rows)],timeout:15),.completed,"The answer moves the note to the trash")
        XCTAssertTrue(rows.element(boundBy:0).label.contains("Beta note"))
        // One way to close the index: the cross in its head, or on iPhone Duo the button in the column.
        let close=app.buttons.matching(identifier:"notebook.closeIndex")
        XCTAssertEqual(close.count,1);close.firstMatch.tap()
        XCTAssertTrue(app.buttons["notebook.showIndex"].waitForExistence(timeout:10))
        XCTAssertFalse(app.descendants(matching:.any)["notebook.index"].exists)
    }
    // Wish of the owner: a template is marked on its card in the chooser, and the marked ones stand first.
    @MainActor func testAMarkedTemplateStandsFirstInTheChooser() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-ruling","grid"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();showLibraryIfNeeded(app)
        beginNamedNote(app,title:"Favourites")
        let cards=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND NOT (identifier BEGINSWITH %@)","template.","template.favorite."))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout:20))
        // The marks live in the app's settings and outlast a run; one left by a broken run is taken away first.
        let left=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND selected == true","template.favorite."))
        for _ in 0..<5 where left.count>0 {left.firstMatch.tap()}
        XCTAssertEqual(left.count,0)
        // The paper of the book keeps the first place and is the one chosen when the chooser opens; the marked ones follow it.
        XCTAssertEqual(cards.element(boundBy:0).identifier,"template.meetingbook.lined");XCTAssertTrue(cards.element(boundBy:0).isSelected)
        XCTAssertTrue(cards.element(boundBy:0).label.contains("Grid paper"),"The paper of the book is named after its ruling: \(cards.element(boundBy:0).label)")
        let first=cards.element(boundBy:1).identifier,third=cards.element(boundBy:3).identifier
        let star=app.buttons["template.favorite."+third.dropFirst("template.".count)];XCTAssertTrue(star.waitForExistence(timeout:5));XCTAssertFalse(star.isSelected)
        star.tap()
        let leading=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in cards.element(boundBy:1).identifier == third},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[leading],timeout:10),.completed,"The marked template stands first after the paper of the book")
        XCTAssertTrue(star.isSelected);XCTAssertEqual(cards.element(boundBy:2).identifier,first,"The others keep their order")
        capture(app,"Chooser with a marked template first")
        star.tap()
        let restored=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in cards.element(boundBy:1).identifier == first},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[restored],timeout:10),.completed,"Without the mark it stands where it stood")
    }
    // Wish from the device: a PDF shared from another app asks first whether its pages fill the page or leave room for notes.
    @MainActor func testAPDFFromOutsideAsksHowItsPagesLie() {
        XCUIDevice.shared.orientation = .portrait
        let firstPage=NSPredicate(format:"label == %@","PDF page 1")
        func asked(_ count: String="1") -> XCUIApplication {
            let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
            app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_IMPORT_PDF":count];app.launch()
            XCTAssertTrue(app.descendants(matching:.any)["pdf.import.panel"].waitForExistence(timeout:30),"The panel asks before the import")
            for id in ["pdf.import.wholePage","pdf.import.withNotes","pdf.import.cancel"] { XCTAssertTrue(app.buttons[id].exists,id) }
            return app
        }
        // The test PDF begins with a wide slide of 400 by 300.
        for choice in ["pdf.import.withNotes","pdf.import.wholePage"] {
            let app=asked();capture(app,"PDF layout question");app.buttons[choice].tap()
            let picture=app.images.matching(firstPage).firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout:30),choice)
            let page=app.otherElements.matching(identifier:"Canonical page").containing(firstPage).firstMatch
            XCTAssertTrue(page.waitForExistence(timeout:10),choice)
            // With room for notes the empty book gets a free page in front, so the slide lies on page 2, a left leaf.
            XCTAssertTrue(app.folio(choice == "pdf.import.withNotes" ? 2 : 1).waitForExistence(timeout:10),choice)
            let frame=picture.frame,sheet=page.frame
            if choice == "pdf.import.withNotes" {
                XCTAssertGreaterThan(frame.width,frame.height,"With room for notes the slide stays upright: \(frame)")
                XCTAssertGreaterThanOrEqual(frame.minY,sheet.minY-1);XCTAssertLessThan(frame.midY,sheet.midY,"and lies in the upper half of the page \(sheet): \(frame)")
            } else {
                XCTAssertGreaterThan(frame.height,frame.width,"As a whole page the slide is turned: \(frame)")
                XCTAssertGreaterThan(frame.height,sheet.height*0.8,"and nearly as tall as the page \(sheet): \(frame)")
            }
            capture(app,"PDF imported: "+choice)
            if choice == "pdf.import.withNotes",UIDevice.current.userInterfaceIdiom == .pad {
                // On a spread the slide lies on the left leaf with its free page beside it.
                XCUIDevice.shared.orientation = .landscapeLeft
                XCTAssertTrue(app.folio(3).waitForExistence(timeout:15),"The free page stands beside the slide")
                XCTAssertTrue(app.folio(2).exists);XCTAssertLessThan(picture.frame.midX,app.windows.firstMatch.frame.midX,"The slide lies on the left leaf: \(picture.frame)")
                capture(app,"PDF with its free page on a spread");XCUIDevice.shared.orientation = .portrait
            }
            app.terminate()
        }
        // Two PDFs shared together are asked about one after the other, in the order they came through the check.
        let app=asked("2"),names=["Test slides.pdf","More slides.pdf"]
        let earlier=names.first { app.staticTexts[$0].exists } ?? "",later=names.first { $0 != earlier } ?? ""
        XCTAssertFalse(earlier.isEmpty,"The panel names the PDF it asks about");app.buttons["pdf.import.cancel"].tap()
        XCTAssertTrue(app.staticTexts[later].waitForExistence(timeout:15),"The second PDF is asked about once the first is answered")
        XCTAssertFalse(app.staticTexts[earlier].exists);app.buttons["pdf.import.cancel"].tap()
        XCTAssertTrue(app.descendants(matching:.any)["pdf.import.panel"].waitForNonExistence(timeout:10),"Cancel closes the panel")
        XCTAssertFalse(app.images.matching(firstPage).firstMatch.waitForExistence(timeout:5),"and nothing is imported")
        capture(app,"PDF import cancelled");app.terminate()
    }
    // Feedback on Build 24 from the outer display of the Duo: on a PDF page that fills the page, Add date did nothing to be seen.
    @MainActor func testTheDateGoesOverAPDFPageThatFillsThePageAndAwayAgain() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_IMPORT_PDF":"1"];app.launch()
        XCTAssertTrue(app.buttons["pdf.import.wholePage"].waitForExistence(timeout:30));app.buttons["pdf.import.wholePage"].tap()
        let picture=app.images.matching(NSPredicate(format:"label == %@","PDF page 1")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout:30));XCTAssertTrue(app.folio(1).waitForExistence(timeout:10))
        let today=Date.now.formatted(Date.FormatStyle(date:.long,time:.omitted,locale:Locale(identifier:"en_US")))
        let date=app.textViews.matching(NSPredicate(format:"value == %@",today)).firstMatch
        openEditorPageMenu(app,"editor.insertMenu")
        // Inside a submenu the entries keep their names and lose their identifiers.
        let adding=app.buttons["Add date"];XCTAssertTrue(adding.waitForExistence(timeout:5))
        XCTAssertTrue(adding.isEnabled,"A PDF page that fills the page takes the date");adding.tap()
        XCTAssertTrue(date.waitForExistence(timeout:10),"\(app.textViews.allElementsBoundByIndex.map { String(describing:$0.value) })")
        let shown=date.frame,sheet=picture.frame
        XCTAssertTrue(app.windows.firstMatch.frame.contains(shown),"The date is in sight: \(shown)");XCTAssertTrue(sheet.insetBy(dx:-1,dy:-1).contains(CGPoint(x:shown.midX,y:shown.midY)),"and lies on the PDF page \(sheet): \(shown)")
        XCTAssertLessThan(shown.midY,sheet.midY,"in its upper half")
        capture(app,"Date over a PDF page")
        openEditorPageMenu(app,"editor.insertMenu")
        let remove=app.buttons["Remove date"];XCTAssertTrue(remove.waitForExistence(timeout:5));remove.tap()
        XCTAssertTrue(date.waitForNonExistence(timeout:10),"Remove date takes it away");XCTAssertTrue(picture.exists,"and leaves the PDF page")
        openEditorPageMenu(app,"editor.insertMenu");XCTAssertTrue(app.buttons["Add date"].waitForExistence(timeout:5),"Add date is offered again")
        capture(app,"Date removed from a PDF page");app.terminate()
    }
    // Wish from the Duo, worked with a finger: a tap on a picture while reading shows grips that move and scale it, and the page stays where it is.
    @MainActor func testATappedPictureMovesAndScalesByItsGrips() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_IMPORT_PDF":"1"];app.launch()
        XCTAssertTrue(app.buttons["pdf.import.withNotes"].waitForExistence(timeout:30));app.buttons["pdf.import.withNotes"].tap()
        let picture=app.images.matching(NSPredicate(format:"label == %@","PDF page 1")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout:30));XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1)
        func point(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x,dy:y))}
        func drag(from start: XCUICoordinate,by dx: CGFloat,_ dy: CGFloat) {start.press(forDuration:0.3,thenDragTo:start.withOffset(CGVector(dx:dx,dy:dy)),withVelocity:.slow,thenHoldForDuration:0.2);Thread.sleep(forTimeInterval:0.5)}
        // A tap while reading leaves the picture alone, and a swipe across it still turns the page.
        picture.tap();Thread.sleep(forTimeInterval:1)
        point(picture.frame.midX,picture.frame.midY).press(forDuration:0.01,thenDragTo:point(picture.frame.midX-200,picture.frame.midY),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:8) || app.folio(4).exists,"A swipe across a tapped picture turns the page while reading")
        app.buttons["editor.previous"].tap();XCTAssertTrue(app.folio(2).waitForExistence(timeout:8));Thread.sleep(forTimeInterval:1)
        // A finger resting on a PDF page chooses nothing either: the page is the picture, and the next swipe turns it.
        let whole=picture.frame
        picture.press(forDuration:1);Thread.sleep(forTimeInterval:1)
        point(whole.midX,whole.midY).press(forDuration:0.01,thenDragTo:point(whole.midX-200,whole.midY),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:8) || app.folio(4).exists,"A swipe across a held PDF page turns the page while reading")
        app.buttons["editor.previous"].tap();XCTAssertTrue(app.folio(2).waitForExistence(timeout:8));Thread.sleep(forTimeInterval:1)
        XCTAssertEqual(picture.frame.minX,whole.minX,accuracy:1,"and the PDF page did not move");XCTAssertEqual(picture.frame.width,whole.width,accuracy:1)
        XCTAssertFalse(app.buttons["editor.picture.remove"].exists,"A tap on a PDF page chooses nothing")
        // Made small in Select mode, it is a picture on the page, and a tap chooses it while reading.
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap();Thread.sleep(forTimeInterval:1)
        drag(from:point(max(whole.minX-10,6),whole.maxY+10),by:whole.width*0.5,-whole.height*0.5)
        XCTAssertLessThan(picture.frame.width,whole.width*0.65,"The grip in Select mode makes the PDF page small: \(whole) to \(picture.frame)")
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1)
        // From the Duo: a finger that slips on a small picture neither lifts nor turns the leaf. A swipe across the picture still turns the page.
        let slip=point(picture.frame.midX,picture.frame.midY)
        slip.press(forDuration:0.05,thenDragTo:slip.withOffset(CGVector(dx:-30,dy:3)),withVelocity:.fast,thenHoldForDuration:0);Thread.sleep(forTimeInterval:2)
        XCTAssertTrue(app.folio(2).exists && !app.folio(3).exists,"A slip of the finger on a small picture turns no page")
        XCTAssertFalse(app.buttons["editor.picture.remove"].exists,"and chooses nothing")
        slip.press(forDuration:0.01,thenDragTo:slip.withOffset(CGVector(dx:-200,dy:0)),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue(app.folio(3).waitForExistence(timeout:8) || app.folio(4).exists,"A swipe across a small picture still turns the page")
        app.buttons["editor.previous"].tap();XCTAssertTrue(app.folio(2).waitForExistence(timeout:8));Thread.sleep(forTimeInterval:1)
        picture.tap();Thread.sleep(forTimeInterval:1)
        // Beside the chosen picture stand what the page menu offers for it.
        XCTAssertTrue(app.buttons["editor.picture.remove"].waitForExistence(timeout:5),"A tap while reading chooses a small picture");XCTAssertTrue(app.buttons["editor.picture.altText"].isHittable)
        capture(app,"Picture chosen by a tap while reading")
        app.buttons["editor.picture.altText"].tap()
        XCTAssertTrue(app.alerts["Alternative text"].waitForExistence(timeout:5),"The bar asks for the alternative text");app.alerts.buttons["Cancel"].tap()
        let start=picture.frame
        // Sideways, as a finger turns a page: the selected picture moves to the edge of the page instead.
        drag(from:point(start.midX,start.midY),by:-100,0)
        let moved=picture.frame
        XCTAssertLessThan(moved.minX,start.minX-15,"A drag on the selected picture moves it: \(start) to \(moved)")
        XCTAssertEqual(moved.width,start.width,accuracy:1);XCTAssertEqual(moved.minY,start.minY,accuracy:2)
        XCTAssertTrue(app.folio(2).exists && !app.folio(3).exists,"The drag did not turn the page")
        // The grip of the lower left corner, which now lies at the edge of the page; the upper right corner stays.
        drag(from:point(max(moved.minX-10,6),moved.maxY+10),by:100,-75)
        let smaller=picture.frame
        XCTAssertLessThan(smaller.width,moved.width-30,"The grip makes the picture smaller: \(moved) to \(smaller)")
        XCTAssertEqual(smaller.maxX,moved.maxX,accuracy:2);XCTAssertEqual(smaller.minY,moved.minY,accuracy:2)
        drag(from:point(max(smaller.minX-10,6),smaller.maxY+10),by:-150,110)
        let larger=picture.frame
        XCTAssertGreaterThan(larger.width,smaller.width+30,"and larger again: \(smaller) to \(larger)")
        XCTAssertEqual(larger.width/larger.height,start.width/start.height,accuracy:0.03,"The picture keeps its aspect")
        XCTAssertTrue(app.folio(2).exists && !app.folio(3).exists,"The page did not turn")
        capture(app,"Picture moved and scaled by its grips")
        // The autosave makes the change one step of undo, as a move always was.
        Thread.sleep(forTimeInterval:1.5);app.buttons["editor.undo"].tap()
        let undone=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in abs(picture.frame.width-smaller.width)<2},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[undone],timeout:10),.completed,"Undo brings back the smaller picture: \(picture.frame), was \(smaller)")
        // A tap beside the picture, clear of its bar, lets it go: the page menu no longer offers to remove it.
        point(larger.midX,min(larger.maxY+140,app.windows.firstMatch.frame.maxY-120)).tap();Thread.sleep(forTimeInterval:1)
        XCTAssertFalse(app.buttons["editor.picture.remove"].exists,"The bar goes with the selection")
        openEditorPageMenu(app);XCTAssertTrue(app.buttons["editor.insertMenu"].waitForExistence(timeout:5))
        XCTAssertFalse(app.buttons["Remove image"].exists,"The tap beside the picture let it go")
        point(8,8).tap();Thread.sleep(forTimeInterval:1)
        // Chosen by a held finger and then left by the arrow: on the next page the reader reads, and a swipe turns it.
        picture.press(forDuration:1);Thread.sleep(forTimeInterval:1)
        app.buttons["editor.next"].tap();XCTAssertTrue(app.folio(3).waitForExistence(timeout:8));Thread.sleep(forTimeInterval:1.5)
        let window=app.windows.firstMatch.frame
        point(window.midX,window.midY).press(forDuration:0.01,thenDragTo:point(window.midX-200,window.midY),withVelocity:.fast,thenHoldForDuration:0)
        XCTAssertTrue(app.folio(4).waitForExistence(timeout:8),"After the arrow the next page turns with a swipe")
        app.terminate()
    }
    /// A PDF page made small in Select mode by its lower left grip, which a finger reaches on the outer Duo display too, where the rail covers the right one.
    /// A drag then takes it to the top left of the page, where the larger reading view still shows it. Reading is on again.
    @MainActor private func smallPicture(innerDuo: Bool=false,slowTurn: Bool=false) -> (XCUIApplication,XCUIElement) {
        XCUIDevice.shared.orientation=innerDuo ? .landscapeLeft : .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_TEST_IMPORT_PDF":"1"]
        if innerDuo {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,33,flat"}
        if slowTurn {app.launchEnvironment["MEETINGBOOK_TEST_SLOW_TURN"]="1"}
        app.launch()
        XCTAssertTrue(app.buttons["pdf.import.withNotes"].waitForExistence(timeout:30));app.buttons["pdf.import.withNotes"].tap()
        let picture=app.images.matching(NSPredicate(format:"label == %@","PDF page 1")).firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout:30));XCTAssertTrue(app.folio(2).waitForExistence(timeout:10))
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap();Thread.sleep(forTimeInterval:1)
        let whole=picture.frame
        drag(app,from:CGPoint(x:max(whole.minX-10,6),y:whole.maxY+10),by:whole.width*0.5,-whole.height*0.5)
        XCTAssertLessThan(picture.frame.width,whole.width*0.65,"The grip makes the PDF page small: \(whole) to \(picture.frame)")
        let small=picture.frame;drag(app,from:CGPoint(x:small.midX,y:small.midY),by:whole.minX-small.minX,0)
        XCTAssertLessThan(picture.frame.minX,whole.minX+30,"and a drag takes it to the left: \(small) to \(picture.frame)")
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1)
        return (app,picture)
    }
    @MainActor private func drag(_ app: XCUIApplication,from start: CGPoint,by dx: CGFloat,_ dy: CGFloat,hold: TimeInterval=0.3) {
        let finger=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:start.x,dy:start.y))
        finger.press(forDuration:hold,thenDragTo:finger.withOffset(CGVector(dx:dx,dy:dy)),withVelocity:.slow,thenHoldForDuration:0.2);Thread.sleep(forTimeInterval:0.5)
    }
    // From the Duo: in the larger reading view a picture chosen by a held finger or a tap left the page half as large, and the tap that let it go doubled it again.
    @MainActor func testAPictureChosenInTheLargerReadingViewLeavesThePageItsSize() {
        let (app,picture)=smallPicture()
        switchOption(app,"Larger reading view");Thread.sleep(forTimeInterval:1)
        let page=app.otherElements["Canonical page"],remove=app.buttons["editor.picture.remove"],window=app.windows.firstMatch.frame
        XCTAssertTrue(page.waitForExistence(timeout:5))
        let before=page.frame,small=picture.frame
        XCTAssertGreaterThan(before.width,window.width,"The larger reading view is on: \(before)")
        picture.press(forDuration:1);Thread.sleep(forTimeInterval:1)
        XCTAssertTrue(remove.waitForExistence(timeout:5),"A held finger chooses the picture")
        XCTAssertEqual(page.frame.width,before.width,accuracy:1,"The page keeps its size while the picture is chosen: \(before) to \(page.frame)")
        XCTAssertEqual(page.frame.minY,before.minY,accuracy:1)
        // A tap beside the picture, clear of its bar, lets it go and the page stays as large.
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:small.midX,dy:min(small.maxY+140,window.maxY-120))).tap();Thread.sleep(forTimeInterval:1)
        XCTAssertFalse(remove.exists,"The tap beside the picture let it go")
        XCTAssertEqual(page.frame.width,before.width,accuracy:1,"The page keeps its size after letting go: \(before) to \(page.frame)")
        // The scale no longer changes, so a tap chooses the picture here too.
        picture.tap();XCTAssertTrue(remove.waitForExistence(timeout:5),"A tap chooses a small picture in the larger reading view")
        XCTAssertEqual(page.frame.width,before.width,accuracy:1)
        app.terminate()
    }
    // From the Duo: the finger held until the picture was chosen had to lift before it could move it.
    @MainActor func testAHeldPictureMovesWithoutLifting() {
        let (app,picture)=smallPicture()
        let start=picture.frame
        drag(app,from:CGPoint(x:start.midX,y:start.midY),by:80,120,hold:1.2)
        XCTAssertTrue(app.buttons["editor.picture.remove"].waitForExistence(timeout:5),"The held finger chose the picture")
        let moved=picture.frame
        XCTAssertEqual(moved.minX-start.minX,80,accuracy:12,"The same finger moved it by about the drag: \(start) to \(moved)")
        XCTAssertEqual(moved.minY-start.minY,120,accuracy:12);XCTAssertEqual(moved.width,start.width,accuracy:1)
        XCTAssertTrue(app.folio(2).exists && !app.folio(3).exists,"The drag did not turn the page")
        // Let go and held again, with the slip of a resting finger: it chooses the picture and stores nothing, so one undo takes back the move.
        let window=app.windows.firstMatch.frame
        app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:moved.midX,dy:min(moved.maxY+140,window.maxY-120))).tap();Thread.sleep(forTimeInterval:1.5)
        XCTAssertFalse(app.buttons["editor.picture.remove"].exists,"The tap beside the picture let it go")
        drag(app,from:CGPoint(x:moved.midX,y:moved.midY),by:4,3,hold:1.2)
        XCTAssertTrue(app.buttons["editor.picture.remove"].waitForExistence(timeout:5),"The resting finger chose the picture")
        XCTAssertEqual(picture.frame.minX,moved.minX,accuracy:1,"and left it where it was: \(moved) to \(picture.frame)");XCTAssertEqual(picture.frame.minY,moved.minY,accuracy:1)
        Thread.sleep(forTimeInterval:1.5);app.buttons["editor.undo"].tap()
        let undone=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in abs(picture.frame.minX-start.minX)<2 && abs(picture.frame.minY-start.minY)<2},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[undone],timeout:10),.completed,"One undo takes back the move, not an empty step of the hold: \(picture.frame), was \(start)")
        app.terminate()
    }
    // Worked with a finger on the Duo: Rotate turns a chosen picture a quarter, Undo takes the turn back, the grip above the picture turns it freely, and the turn stays after a relaunch.
    @MainActor func testAPictureTurnsByRotateAndByItsGrip() {pictureTurns(innerDuo:false)}
    @MainActor func testAPictureTurnsOnTheInnerDuoDisplay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");pictureTurns(innerDuo:true)
    }
    @MainActor private func pictureTurns(innerDuo: Bool) {
        let (app,picture)=smallPicture(innerDuo:innerDuo)
        let page=app.otherElements["Canonical page"],rotate=app.buttons["editor.picture.rotate"]
        XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func onPage(_ frame: CGRect) -> CGRect {frame.offsetBy(dx:-page.frame.minX,dy:-page.frame.minY)}
        func stored(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in rotate.exists && rotate.isEnabled && check(picture.frame)},object:nil)],timeout:30) == .completed }
        // The middle of the page, where every turned box of this picture fits and the grip has room above it.
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap();Thread.sleep(forTimeInterval:1)
        let small=picture.frame
        drag(app,from:CGPoint(x:small.midX,y:small.midY),by:page.frame.minX+360*scale-small.midX,page.frame.minY+520*scale-small.midY)
        let start=picture.frame
        XCTAssertEqual(start.midX,page.frame.minX+360*scale,accuracy:15,"The picture went to the middle of the page: \(small) to \(start)")
        XCTAssertNotEqual(start.width,start.height,accuracy:20,"The picture is not square: \(start)")
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"Rotate stands in the picture bar");XCTAssertTrue(rotate.isHittable,"and a finger reaches it: \(rotate.frame)")
        rotate.tap()
        XCTAssertTrue(stored { abs($0.width-start.height)<3 && abs($0.height-start.width)<3 && abs($0.midX-start.midX)<3 && abs($0.midY-start.midY)<3 },"A quarter turn swaps the sides around the centre: \(start) to \(picture.frame)")
        capture(app,"Picture turned by Rotate")
        Thread.sleep(forTimeInterval:1.5);app.buttons["editor.undo"].tap()
        let undone=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in abs(picture.frame.width-start.width)<2 && abs(picture.frame.minX-start.minX)<2 && abs(picture.frame.minY-start.minY)<2},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[undone],timeout:10),.completed,"One undo brings back the picture as it was: \(picture.frame), was \(start)")
        // The grip stands 40 above the top edge when the bar stands above it, 62 above the picture; with the grip inside the bar would stand 36 above.
        picture.tap();Thread.sleep(forTimeInterval:1)
        XCTAssertTrue(rotate.waitForExistence(timeout:5));XCTAssertLessThan(rotate.frame.maxY,start.minY-60,"The bar leaves room for the grip above the picture: \(rotate.frame), \(start)")
        let centre=CGPoint(x:start.midX,y:start.midY),radius=start.height/2+40,angle=35 * CGFloat.pi/180
        // Clockwise round the centre, well away from a quarter turn, where it would snap straight.
        drag(app,from:CGPoint(x:centre.x,y:centre.y-radius),by:radius*sin(angle),radius*(1-cos(angle)))
        // The box of one angle, whose sides sum to (w+h)(cos+sin). On the simulator the turn fell about 5 degrees short of the drag, so the angle is read from the box.
        XCTAssertTrue(stored { abs($0.midX-centre.x)<4 && abs($0.midY-centre.y)<4 && $0.width>start.width+20 },"The grip turns the picture around its centre: \(start) to \(picture.frame)")
        let turned=picture.frame,turn=asin(min(1,(turned.width+turned.height)/(start.width+start.height)/2.squareRoot()))-CGFloat.pi/4
        XCTAssertEqual(turn*180 / .pi,32,accuracy:7,"by a clear angle near the drag, away from a quarter turn: \(start) to \(turned)")
        XCTAssertEqual(turned.width,start.width*cos(turn)+start.height*sin(turn),accuracy:3,"The frame is the box around the turned picture: \(start) to \(turned)")
        XCTAssertEqual(turned.height,start.width*sin(turn)+start.height*cos(turn),accuracy:3)
        XCTAssertTrue(page.frame.insetBy(dx:-1,dy:-1).contains(turned),"The turned picture lies on the page \(page.frame): \(turned)")
        capture(app,"Picture turned by its grip")
        let before=onPage(turned)
        app.terminate();app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PDF"]=nil;app.launch()
        XCTAssertTrue(picture.waitForExistence(timeout:30),"The turned picture is there after a relaunch");XCTAssertTrue(page.waitForExistence(timeout:10))
        let after=onPage(picture.frame)
        XCTAssertEqual(after.minX,before.minX,accuracy:2,"and keeps its frame: \(before) to \(after)");XCTAssertEqual(after.minY,before.minY,accuracy:2)
        XCTAssertEqual(after.width,before.width,accuracy:2);XCTAssertEqual(after.height,before.height,accuracy:2)
        app.terminate()
    }
    /// The true corners of a picture turned clockwise by `angle` inside its box `frame`, whose upright sides have the aspect of `upright`: top left, top right, bottom left and bottom right of the upright picture.
    /// The grips are hidden from VoiceOver, so a test finds them here: on these corners, each taken 10 points outside along the line from the middle of the box.
    private static func corners(of frame: CGRect,upright: CGSize,angle: CGFloat) -> [CGPoint] {
        let c=cos(angle),s=sin(angle),scale=frame.width/(upright.width*abs(c)+upright.height*abs(s)),signs: [(CGFloat,CGFloat)]=[(-0.5,-0.5),(0.5,-0.5),(-0.5,0.5),(0.5,0.5)]
        return signs.map { x,y in let dx=x*upright.width*scale,dy=y*upright.height*scale;return CGPoint(x:frame.midX+dx*c-dy*s,y:frame.midY+dx*s+dy*c) }
    }
    /// One point of the way from the middle of `frame` out through `corner`.
    private static func outward(_ corner: CGPoint,of frame: CGRect) -> CGVector { let d=max(hypot(corner.x-frame.midX,corner.y-frame.midY),0.001);return CGVector(dx:(corner.x-frame.midX)/d,dy:(corner.y-frame.midY)/d) }
    // Feedback on Build 28 from the Duo: the grips that scale a picture did nothing once it had been turned or moved in between.
    // A turn takes a while to be stored, some seconds for a photo, and a pull meanwhile was lost. Here every turn is stored as slowly.
    @MainActor func testAPictureScalesByItsGripAfterTurnsAndMoves() {
        let (app,picture)=smallPicture(slowTurn:true)
        let page=app.otherElements["Canonical page"],rotate=app.buttons["editor.picture.rotate"]
        XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in rotate.exists && rotate.isEnabled && check(picture.frame)},object:nil)],timeout:30) == .completed }
        // The picture's upright aspect and its turn clockwise: the grips stand on its own corners, also when it is tilted.
        var shape=CGSize(width:1,height:1),heading: CGFloat=0
        func corner(_ corner: Int,of frame: CGRect) -> CGPoint { Self.corners(of:frame,upright:shape,angle:heading)[corner] }
        func grip(_ index: Int,of frame: CGRect) -> CGPoint { let point=corner(index,of:frame),out=Self.outward(point,of:frame);return CGPoint(x:point.x+10*out.dx,y:point.y+10*out.dy) }
        // Each corner pulled out and in again from just outside it, where its grip lies, along the line from the middle. The corner opposite stays where it is.
        func pull(_ step: String,corners: [Int]=[2]) {
            for index in corners {
                let before=picture.frame,out=Self.outward(corner(index,of:before),of:before),opposite=corner(3-index,of:before)
                drag(app,from:grip(index,of:before),by:42*out.dx,42*out.dy)
                XCTAssertTrue(settled { $0.width>before.width+10 },"\(step): corner \(index) makes the picture larger: \(before) to \(picture.frame)")
                let larger=picture.frame,kept=corner(3-index,of:larger)
                XCTAssertLessThan(hypot(kept.x-opposite.x,kept.y-opposite.y),3,"\(step): corner \(index) keeps the corner opposite in place: \(opposite) to \(kept)")
                drag(app,from:grip(index,of:larger),by:-42*out.dx,-42*out.dy)
                XCTAssertTrue(settled { $0.width<larger.width-10 },"\(step): corner \(index) makes it smaller again: \(larger) to \(picture.frame)")
            }
        }
        func moveToMiddle(_ dy: CGFloat,hold: TimeInterval=0.3) {
            let now=picture.frame
            drag(app,from:CGPoint(x:now.midX,y:now.midY),by:page.frame.minX+360*scale-now.midX,page.frame.minY+(520+dy)*scale-now.midY,hold:hold)
            XCTAssertTrue(settled { abs($0.midX-(page.frame.minX+360*scale))<15 },"The picture went to the middle of the page: \(now) to \(picture.frame)")
        }
        // Rotate, and the grip of the lower left corner of the upright picture pulled in at once, while the turn is stored. A finger still down when it is stored lets go after it.
        func turnAndPull(_ step: String,holding: TimeInterval=0.2) {
            let upright=picture.frame,turned=CGRect(x:upright.midX-upright.height/2,y:upright.midY-upright.width/2,width:upright.height,height:upright.width)
            rotate.tap();heading+=CGFloat.pi/2
            let start=grip(2,of:turned),out=Self.outward(corner(2,of:turned),of:turned),finger=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:start.x,dy:start.y))
            finger.press(forDuration:0.3,thenDragTo:finger.withOffset(CGVector(dx:-42*out.dx,dy:-42*out.dy)),withVelocity:.slow,thenHoldForDuration:holding)
            XCTAssertFalse(rotate.isEnabled && holding<1,"\(step): the pull ended while the turn was stored")
            XCTAssertTrue(settled { $0.width<turned.width-10 && abs($0.width/$0.height-turned.width/turned.height)<0.03 },"\(step): a pull right after Rotate makes the turned picture smaller: \(upright) to \(picture.frame)")
        }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap();Thread.sleep(forTimeInterval:1)
        shape=picture.frame.size
        moveToMiddle(0);pull("After a move",corners:[0,1,2,3])
        // A tap on the picture while the turn is stored keeps it chosen; it used to let it go.
        let upright=picture.frame;rotate.tap();picture.tap();heading+=CGFloat.pi/2
        XCTAssertTrue(settled { abs($0.width-upright.height)<3 },"Rotate turns it: \(upright) to \(picture.frame)")
        pull("After Rotate",corners:[0,1,2,3])
        moveToMiddle(-60);pull("After Rotate and a move")
        turnAndPull("Select mode");pull("After a pull during the turn")
        turnAndPull("Held past the turn",holding:6);pull("After a pull held past the turn")
        let start=picture.frame,centre=CGPoint(x:start.midX,y:start.midY),radius=start.height/2+40,angle=35 * CGFloat.pi/180
        drag(app,from:CGPoint(x:centre.x,y:centre.y-radius),by:radius*sin(angle),radius*(1-cos(angle)))
        XCTAssertTrue(settled { $0.width>start.width+20 },"The grip turns the picture: \(start) to \(picture.frame)")
        // The angle from the box, as in pictureTurns: its sides sum to those of the box before times cos+sin.
        let tilted=picture.frame;heading+=asin(min(1,(tilted.width+tilted.height)/(start.width+start.height)/2.squareRoot()))-CGFloat.pi/4
        pull("After a turn by the grip",corners:[0,1,2,3])
        moveToMiddle(40,hold:1.2);pull("After a held move")
        // Chosen while reading, the picture takes the same grips.
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"A tap while reading chooses the picture")
        turnAndPull("Chosen while reading");pull("Chosen while reading, after Rotate")
        moveToMiddle(0);pull("Chosen while reading, after a move")
        capture(app,"Picture scaled after turns and moves")
        app.terminate()
    }
    // Feedback on Build 29 from the Duo: turning and scaling pictures did nothing any more. A photo from the camera, 4032 by 3024, took seconds to store each turn, and meanwhile Rotate, the turning grip and a move were refused.
    @MainActor func testACameraPhotoTurnsThenScalesAndTurnsAgainAtOnce() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Photo")
        app.terminate();app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1";app.launch();openBookIfNeeded(app)
        let picture=app.images["Image"].firstMatch,page=app.otherElements["Canonical page"],rotate=app.buttons["editor.picture.rotate"]
        XCTAssertTrue(picture.waitForExistence(timeout:60),"The photo is on the page");XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func grip(_ corner: Int,of frame: CGRect) -> CGPoint { CGPoint(x:corner%2 == 1 ? frame.maxX+10 : frame.minX-10,y:corner>=2 ? frame.maxY+10 : frame.minY-10) }
        func settled(_ within: TimeInterval=30,_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in rotate.exists && rotate.isEnabled && check(picture.frame)},object:nil)],timeout:within) == .completed }
        // The photo's turn clockwise, which its grips follow once it is tilted.
        var heading: CGFloat=0
        // Rotate, a tap on the photo at once, which let it go while the turn was stored, and wait until the quarter turn is stored.
        func turn(_ step: String) {
            let before=picture.frame,started=Date();rotate.tap();picture.tap();heading+=CGFloat.pi/2
            XCTAssertTrue(settled { abs($0.width/$0.height-before.height/before.width)<0.03 && abs($0.midX-before.midX)<4 },"\(step): Rotate turns the photo: \(before) to \(picture.frame)")
            print("TURNTIME \(step) \(Date().timeIntervalSince(started))")
        }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"A tap in Select mode chooses the photo")
        // Half its size by the lower left grip, then into the middle, where every turned box fits and the turning grip has room.
        let whole=picture.frame
        drag(app,from:grip(2,of:whole),by:whole.width*0.45,-whole.height*0.45)
        XCTAssertTrue(settled { $0.width<whole.width*0.7 },"The grip makes the photo smaller: \(whole) to \(picture.frame)")
        let small=picture.frame
        drag(app,from:CGPoint(x:small.midX,y:small.midY),by:page.frame.minX+360*scale-small.midX,page.frame.minY+520*scale-small.midY)
        XCTAssertTrue(settled { abs($0.midX-(page.frame.minX+360*scale))<15 },"and a drag takes it to the middle: \(small) to \(picture.frame)")
        for round in 1...2 {
            turn("Round \(round), first Rotate")
            let turned=picture.frame
            drag(app,from:grip(2,of:turned),by:-40,40)
            XCTAssertTrue(settled { $0.width>turned.width+10 && abs($0.width/$0.height-turned.width/turned.height)<0.03 },"Round \(round): right after the turn the grip scales it: \(turned) to \(picture.frame)")
            turn("Round \(round), Rotate after the grip")
            // Smaller again by a pinch, so every turned box keeps clear of the edges of the page.
            let before=picture.frame;picture.pinch(withScale:0.8,velocity:-1)
            XCTAssertTrue(settled { $0.width<before.width-10 },"Round \(round): a pinch makes it smaller: \(before) to \(picture.frame)")
            turn("Round \(round), Rotate after the pinch")
        }
        // Back to the middle, which the pulls on the lower left grip moved it away from, so its turned box keeps clear of the margins.
        let drifted=picture.frame;drag(app,from:CGPoint(x:drifted.midX,y:drifted.midY),by:page.frame.minX+360*scale-drifted.midX,0)
        XCTAssertTrue(settled { abs($0.midX-(page.frame.minX+360*scale))<15 },"and a drag takes it back to the middle: \(drifted) to \(picture.frame)")
        // The turning grip, then Rotate and a move at once.
        let start=picture.frame,centre=CGPoint(x:start.midX,y:start.midY),radius=start.height/2+40,angle=35 * CGFloat.pi/180,started=Date()
        drag(app,from:CGPoint(x:centre.x,y:centre.y-radius),by:radius*sin(angle),radius*(1-cos(angle)))
        XCTAssertTrue(settled { $0.width>start.width+20 && abs($0.midX-centre.x)<4 },"The grip turns the photo: \(start) to \(picture.frame)")
        print("TURNTIME grip \(Date().timeIntervalSince(started))")
        let tilted=picture.frame;heading+=asin(min(1,(tilted.width+tilted.height)/(start.width+start.height)/2.squareRoot()))-CGFloat.pi/4
        rotate.tap();heading+=CGFloat.pi/2
        XCTAssertTrue(settled { abs($0.width-tilted.height)<3 },"Rotate after the grip: \(tilted) to \(picture.frame)")
        let now=picture.frame;drag(app,from:CGPoint(x:now.midX,y:now.midY),by:0,60*scale)
        XCTAssertTrue(settled { $0.minY>now.minY+30*scale },"and a drag moves it: \(now) to \(picture.frame)")
        // Chosen while reading, the same at once.
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"A tap while reading chooses the photo")
        turn("Chosen while reading")
        // The grip of the lower left corner of the upright photo, which now stands tilted, pulled in towards the middle. The corner opposite stays where it is.
        let chosen=picture.frame,corners=Self.corners(of:chosen,upright:whole.size,angle:heading),out=Self.outward(corners[2],of:chosen)
        drag(app,from:CGPoint(x:corners[2].x+10*out.dx,y:corners[2].y+10*out.dy),by:-56*out.dx,-56*out.dy)
        XCTAssertTrue(settled { $0.width<chosen.width-10 },"Chosen while reading, the grip scales it: \(chosen) to \(picture.frame)")
        let kept=Self.corners(of:picture.frame,upright:whole.size,angle:heading)[1]
        XCTAssertLessThan(hypot(kept.x-corners[1].x,kept.y-corners[1].y),3,"and keeps the corner opposite in place: \(corners[1]) to \(kept)")
        turn("Chosen while reading, after the grip")
        capture(app,"Camera photo turned and scaled")
        app.terminate()
    }
    // Build 29 and 31 on the Duo: a pinch with a finger on a corner grip of the chosen picture moved it. XCUITest puts the fingers of a pinch just inside the corners of what it pinches,
    // so a second photo reaching some 20 points past the lower right corner of the chosen one brings a finger onto that grip.
    @MainActor func testAPinchWithAFingerOnAGripScalesTheChosenPicture() {
        // Each step places the photos for the next; past a failed one the frames it looks for are not there.
        continueAfterFailure=false;XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Two photos")
        let photos=app.images.matching(NSPredicate(format:"label == %@","Image")),rotate=app.buttons["editor.picture.rotate"]
        app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1"
        for count in 1...2 { app.terminate();app.launch();openBookIfNeeded(app);XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"count == %d",count),object:photos)],timeout:60),.completed,"Photo \(count) is on the page") }
        func frames() -> [CGRect] { (0..<photos.count).map { photos.element(boundBy:$0).frame } }
        func settled(_ check: @escaping ([CGRect]) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in rotate.exists && rotate.isEnabled && check(frames())},object:nil)],timeout:30) == .completed }
        // On the outer Duo display the photo reaches the rail, and its lower right grip moves in from the edge of the page.
        let screen=app.scrollViews["editor.viewport"].frame
        func grip(of frame: CGRect) -> CGPoint { CGPoint(x:min(frame.maxX+10,screen.maxX-8),y:frame.maxY+10) }
        func tap(_ point: CGPoint) { app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:point.x,dy:point.y)).tap();Thread.sleep(forTimeInterval:1) }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1)
        // The order of the photos changes as they move, so each is known by its frame.
        let whole=photos.element(boundBy:0).frame,w=whole.width,h=whole.height
        // The photo on top to about half its size and out of the way below, the one below to about 70 percent with its upper left corner inside the display.
        // A pull leaves out its first points, so each photo is known by where it lies, not by its exact size.
        tap(CGPoint(x:whole.midX,y:whole.midY));XCTAssertTrue(rotate.waitForExistence(timeout:5),"A tap chooses the photo on top")
        drag(app,from:grip(of:whole),by:-w*0.5,-h*0.5)
        XCTAssertTrue(settled { $0.contains { $0.width<w*0.8 } },"The grip makes the photo on top smaller: \(whole) to \(frames())")
        var small=frames().min { $0.width<$1.width }!
        drag(app,from:CGPoint(x:small.midX,y:small.midY),by:screen.minX+screen.width*0.75-small.midX,screen.minY+screen.height*0.75-small.midY)
        XCTAssertTrue(settled { $0.contains { $0.minY>whole.midY+10 } },"and a drag takes it below the middle of the other: \(frames())")
        tap(CGPoint(x:whole.midX,y:whole.midY))
        drag(app,from:grip(of:whole),by:-w*0.3,-h*0.3)
        XCTAssertTrue(settled { $0.contains { $0.minY<whole.midY && $0.width<w*0.85 } },"The grip makes the other photo smaller: \(whole) to \(frames())")
        let reduced=frames().first { $0.minY<whole.midY }!,corner=CGPoint(x:screen.minX+screen.width*0.08,y:whole.minY+h*0.15)
        drag(app,from:CGPoint(x:reduced.midX,y:reduced.midY),by:corner.x-reduced.minX,corner.y-reduced.minY)
        XCTAssertTrue(settled { $0.contains { hypot($0.minX-corner.x,$0.minY-corner.y)<30 } },"and a drag takes it to \(corner): \(frames())")
        // The small one over the lower right corner of the larger one and 14 to 38 points past it, where a finger 5 to 12 points inside it lies on the grip, and the larger one chosen.
        let chosen=frames().first { hypot($0.minX-corner.x,$0.minY-corner.y)<30 }!;small=frames().first { $0 != chosen }!
        drag(app,from:CGPoint(x:small.midX,y:small.midY),by:chosen.maxX+20-small.maxX,chosen.maxY+20-small.maxY)
        func past(_ frame: CGRect) -> Bool { (14...38).contains(frame.maxX-chosen.maxX) && (14...38).contains(frame.maxY-chosen.maxY) }
        XCTAssertTrue(settled { $0.contains(where:past) },"The small photo reaches past the corner of the other: \(chosen) and \(frames())")
        small=frames().first(where:past)!
        tap(CGPoint(x:chosen.minX+chosen.width*0.08,y:chosen.midY))
        guard let pinched=(0..<photos.count).map({ photos.element(boundBy:$0) }).first(where: { $0.frame == small }) else { return XCTFail("The small photo is gone: \(frames())") }
        pinched.pinch(withScale:0.8,velocity:-1)
        XCTAssertTrue(settled { $0.contains { abs($0.minX-chosen.minX)<3 && abs($0.minY-chosen.minY)<3 && $0.width<chosen.width-10 } },"The pinch makes the chosen photo smaller about its upper left corner: \(chosen) to \(frames())")
        XCTAssertTrue(frames().contains { abs($0.minX-small.minX)<2 && abs($0.minY-small.minY)<2 && abs($0.width-small.width)<2 },"The photo the fingers lay on stays as it was: \(small) to \(frames())")
        capture(app,"Pinch with a finger on a grip")
        app.terminate()
    }
    // Build 31 on the outer Duo display, in German: the picture bar ran off the left edge of the display and showed only "…rnativtext", "Drehen" and "Entfernen".
    // It stands whole beside the rail, with its titles where they fit and as symbols where they do not, at the default size of type and a large one.
    @MainActor func testThePictureBarStandsWholeBesideTheRailInGerman() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Photo")
        let german=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"]
        app.terminate();app.launchArguments=german;app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1";app.launch();openBookIfNeeded(app)
        let picture=app.images["Bild"].firstMatch,buttons=["editor.picture.altText","editor.picture.rotate","editor.picture.format","editor.picture.remove"].map { app.buttons[$0] }
        XCTAssertTrue(picture.waitForExistence(timeout:60),"The photo is on the page")
        app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]=nil
        for (size,type) in [("default",[String]()),("large",["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryXXXL"])] {
            if !type.isEmpty { app.terminate();app.launchArguments=german+type;app.launch();openBookIfNeeded(app);XCTAssertTrue(picture.waitForExistence(timeout:30)) }
            selectEditorMode("Auswählen",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
            XCTAssertTrue(buttons[1].waitForExistence(timeout:5),"\(size): a tap chooses the photo");Thread.sleep(forTimeInterval:1)
            let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name="Picture bar in German, \(size) type";attachment.lifetime = .keepAlways;add(attachment)
            let window=app.windows.firstMatch.frame,rail=app.buttons["editor.mode"].frame,bar=buttons.map(\.frame).reduce(CGRect.null) { $0.union($1) }
            XCTAssertTrue(window.contains(bar),"\(size): the bar \(bar) lies whole in the window \(window)")
            XCTAssertLessThanOrEqual(bar.maxX,rail.minX,"\(size): the bar \(bar) keeps clear of the rail \(rail)")
            XCTAssertEqual(buttons.map(\.label),["Alternativtext","Um 90 Grad drehen","Format","Entfernen"],"\(size): the buttons keep their names")
            XCTAssertTrue(buttons.allSatisfy(\.isHittable),"\(size): a finger reaches every button")
        }
        app.terminate()
    }
    // Build 31 on the Duo, looking at a chosen photo: "Formatieren des Rahmens aus der Tafel Funktionalität auch hier nutzen?" Format sets a red frame, round corners and the strong shadow
    // as the board's context menu does, each one step of undo; one undo takes the shadow back and leaves frame and corners.
    @MainActor func testFormatGivesAPictureAFrameRoundCornersAndAShadow() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Photo")
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1";app.launch();openBookIfNeeded(app)
        let picture=app.images["Bild"].firstMatch,format=app.buttons["editor.picture.format"],page=app.otherElements["Canonical page"]
        XCTAssertTrue(picture.waitForExistence(timeout:60),"The photo is on the page");XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in format.exists && format.isEnabled && check(picture.frame)},object:nil)],timeout:60) == .completed }
        func choose(_ path: String...) {
            XCTAssertTrue(settled { _ in true },"Format waits for no bake");XCTAssertTrue(format.isHittable,"and a finger reaches it: \(format.frame)");format.tap()
            for title in path { let item=app.buttons[title];XCTAssertTrue(item.waitForExistence(timeout:5) && item.isHittable,"\(path): \(title)");item.tap() }
            Thread.sleep(forTimeInterval:1)
        }
        func shoot(_ name: String) -> XCUIScreenshot { let shot=app.screenshot(),attachment=XCTAttachment(screenshot:shot);attachment.name=name;attachment.lifetime = .keepAlways;add(attachment);return shot }
        // Red, green and blue of the screen at a point.
        func colour(_ shot: XCUIScreenshot,_ point: CGPoint) -> [Int] {
            guard let image=shot.image.cgImage,let pixel=image.cropping(to:CGRect(x:Int(point.x*CGFloat(image.width)/app.frame.width),y:Int(point.y*CGFloat(image.width)/app.frame.width),width:1,height:1)) else { return [0,0,0] }
            var bytes=[UInt8](repeating:0,count:4)
            bytes.withUnsafeMutableBytes { CGContext(data:$0.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1)) }
            return bytes.prefix(3).map { Int($0) }
        }
        func red(_ c: [Int]) -> Bool { c[0]>150 && c[1]<90 && c[2]<90 }
        // The frame line lies within the first points inside the left edge of the photo, on its middle row.
        func edge(_ shot: XCUIScreenshot,_ photo: CGRect) -> Bool { stride(from:0.3,through:3,by:0.3).contains { red(colour(shot,CGPoint(x:photo.minX+$0,y:photo.midY))) } }
        // How much darker the paper is just below the photo than further down, where no shadow reaches. The lightest of a few rows skips the ruling.
        func shade(_ shot: XCUIScreenshot,_ photo: CGRect) -> Int {
            func light(_ x: CGFloat,_ rows: StrideThrough<CGFloat>) -> Int { rows.map { colour(shot,CGPoint(x:x,y:photo.maxY+$0*scale)).reduce(0,+) }.max()! }
            let xs=Array(stride(from:photo.midX-40,through:photo.midX+40,by:10))
            return xs.reduce(0) { $0+light($1,stride(from:30,through:50,by:2))-light($1,stride(from:1,through:4,by:1)) }/xs.count
        }
        selectEditorMode("Auswählen",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(format.waitForExistence(timeout:5),"A tap chooses the photo and shows Format")
        let plain=picture.frame
        XCTAssertFalse(edge(shoot("Photo chosen, Format in the bar"),plain),"No red on the edge of the plain photo")
        choose("Rahmen","Rot");XCTAssertTrue(settled { _ in true })
        XCTAssertTrue(edge(shoot("Red frame"),picture.frame),"A red frame lies inside the edge of the photo");XCTAssertEqual(picture.frame.width,plain.width,accuracy:2,"and takes no room")
        choose("Ecken","Abgerundet");XCTAssertTrue(settled { _ in true })
        let rounded=picture.frame
        choose("Schatten","Stark")
        // A photo as wide as the leaf shrinks a little, so the shadow stays within the 624 points it shows.
        XCTAssertTrue(settled { $0.height>rounded.height+15*scale && abs($0.width-624*scale)<2 },"The strong shadow takes room around the photo: \(rounded) to \(picture.frame)")
        let shadowed=picture.frame,photo=shadowed.insetBy(dx:24*scale,dy:24*scale)
        XCTAssertEqual(shadowed.midX,rounded.midX,accuracy:3,"around the same centre");XCTAssertEqual(photo.width/photo.height,rounded.width/rounded.height,accuracy:0.03,"with the photo inside at its aspect")
        // Without the grips over its corners and edges, read in Lesen.
        selectEditorMode("Lesen",in:app);Thread.sleep(forTimeInterval:2)
        let styled=shoot("Red frame, round corners and the strong shadow")
        XCTAssertTrue(edge(styled,photo),"The frame stays inside the photo's edge")
        let corner=colour(styled,CGPoint(x:photo.minX+0.8,y:photo.minY+0.8))
        XCTAssertLessThan(corner.max()!-corner.min()!,40,"The round corner leaves its corner to the paper: \(corner)")
        XCTAssertTrue(stride(from:1.5,through:6,by:0.25).contains { red(colour(styled,CGPoint(x:photo.minX+$0,y:photo.minY+$0))) },"and the frame follows the curve")
        XCTAssertGreaterThan(shade(styled,photo),25,"The paper below the photo lies in its shadow")
        app.buttons["editor.undo"].tap()
        let undone=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in abs(picture.frame.width-rounded.width)<2 && abs(picture.frame.minY-rounded.minY)<2},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[undone],timeout:15),.completed,"One undo takes the shadow back: \(picture.frame), was \(rounded)")
        Thread.sleep(forTimeInterval:2)
        let back=shoot("One undo: frame and corners, no shadow")
        XCTAssertTrue(edge(back,picture.frame),"and leaves the red frame");XCTAssertLessThan(shade(back,picture.frame),10,"without the shadow")
        // A grip pulled past the band bakes the look anew at the new size, in the step of undo of the pull: the frame line keeps its width in points.
        func line(_ shot: XCUIScreenshot,_ photo: CGRect) -> Int { stride(from:0.0,through:4,by:0.1).filter { red(colour(shot,CGPoint(x:photo.minX+$0,y:photo.midY))) }.count }
        selectEditorMode("Auswählen",in:app);Thread.sleep(forTimeInterval:1);picture.tap();XCTAssertTrue(settled { _ in true })
        let whole=picture.frame,wide=line(app.screenshot(),whole)
        drag(app,from:CGPoint(x:min(whole.maxX,app.frame.maxX-9),y:whole.maxY),by:-whole.width*0.45,-whole.height*0.45)
        XCTAssertTrue(settled { $0.width<whole.width*0.75 },"The grip makes the framed photo smaller: \(whole) to \(picture.frame)")
        let narrow=line(shoot("Framed photo made smaller by its grip"),picture.frame)
        XCTAssertGreaterThanOrEqual(Double(narrow),Double(wide)*0.8,"The frame line keeps its width: \(wide) to \(narrow) samples")
        app.buttons["editor.undo"].tap()
        let regrown=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in abs(picture.frame.width-whole.width)<2 && abs(picture.frame.minY-whole.minY)<2},object:nil)
        XCTAssertEqual(XCTWaiter.wait(for:[regrown],timeout:15),.completed,"One undo gives back the size with its look: \(picture.frame), was \(whole)")
        app.terminate()
    }
    // A strong shadow and half opacity from Format are in the picture's file: they are there again after a relaunch, on the box they were given.
    @MainActor func testAShadowAndAnOpacityFromFormatStayAfterARelaunch() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Photo")
        app.terminate();app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1";app.launch();openBookIfNeeded(app)
        let picture=app.images["Image"].firstMatch,format=app.buttons["editor.picture.format"],page=app.otherElements["Canonical page"]
        XCTAssertTrue(picture.waitForExistence(timeout:60),"The photo is on the page");XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in format.exists && format.isEnabled && check(picture.frame)},object:nil)],timeout:60) == .completed }
        func choose(_ path: String...) {
            XCTAssertTrue(settled { _ in true },"Format waits for no bake");format.tap()
            for title in path { let item=app.buttons[title];XCTAssertTrue(item.waitForExistence(timeout:5) && item.isHittable,"\(path): \(title)");item.tap() }
            Thread.sleep(forTimeInterval:1)
        }
        func shoot(_ name: String) -> XCUIScreenshot { let shot=app.screenshot(),attachment=XCTAttachment(screenshot:shot);attachment.name=name;attachment.lifetime = .keepAlways;add(attachment);return shot }
        func colour(_ shot: XCUIScreenshot,_ point: CGPoint) -> [Int] {
            guard let image=shot.image.cgImage,let pixel=image.cropping(to:CGRect(x:Int(point.x*CGFloat(image.width)/app.frame.width),y:Int(point.y*CGFloat(image.width)/app.frame.width),width:1,height:1)) else { return [0,0,0] }
            var bytes=[UInt8](repeating:0,count:4)
            bytes.withUnsafeMutableBytes { CGContext(data:$0.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1)) }
            return bytes.prefix(3).map { Int($0) }
        }
        // The middle of the photo, its grain averaged out over a few points.
        func middle(_ shot: XCUIScreenshot,_ photo: CGRect) -> Int { let spots=[-6.0,0,6].flatMap { x in [-6.0,0,6].map { CGPoint(x:photo.midX+x,y:photo.midY+$0) } };return spots.reduce(0) { $0+colour(shot,$1).reduce(0,+) }/spots.count }
        func shade(_ shot: XCUIScreenshot,_ photo: CGRect) -> Int {
            func light(_ x: CGFloat,_ rows: StrideThrough<CGFloat>) -> Int { rows.map { colour(shot,CGPoint(x:x,y:photo.maxY+$0*scale)).reduce(0,+) }.max()! }
            let xs=Array(stride(from:photo.midX-40,through:photo.midX+40,by:10))
            return xs.reduce(0) { $0+light($1,stride(from:30,through:50,by:2))-light($1,stride(from:1,through:4,by:1)) }/xs.count
        }
        func onPage(_ frame: CGRect) -> CGRect { frame.offsetBy(dx:-page.frame.minX,dy:-page.frame.minY) }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(format.waitForExistence(timeout:5),"A tap chooses the photo and shows Format")
        let plain=picture.frame,solid=middle(app.screenshot(),plain)
        choose("Shadow","Strong");XCTAssertTrue(settled { $0.height>plain.height+15*scale },"The strong shadow takes room: \(plain) to \(picture.frame)")
        let shadowed=picture.frame
        choose("Opacity","50 %");XCTAssertTrue(settled { _ in true })
        XCTAssertEqual(picture.frame.width,shadowed.width,accuracy:1,"Opacity takes no room")
        selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:2)
        let photo=picture.frame.insetBy(dx:24*scale,dy:24*scale),styled=shoot("Strong shadow and half opacity"),faded=middle(styled,photo)
        XCTAssertGreaterThan(faded,solid+80,"Half opacity lets the paper through: \(solid) to \(faded)");XCTAssertGreaterThan(shade(styled,photo),25,"and the shadow lies below")
        let before=onPage(picture.frame)
        app.terminate();app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]=nil;app.launch();openBookIfNeeded(app)
        XCTAssertTrue(picture.waitForExistence(timeout:30),"The photo is there after a relaunch");XCTAssertTrue(page.waitForExistence(timeout:10));Thread.sleep(forTimeInterval:2)
        let after=onPage(picture.frame)
        XCTAssertEqual(after.minX,before.minX,accuracy:2,"and keeps its box: \(before) to \(after)");XCTAssertEqual(after.minY,before.minY,accuracy:2);XCTAssertEqual(after.width,before.width,accuracy:2)
        let again=shoot("Strong shadow and half opacity after a relaunch"),shown=picture.frame.insetBy(dx:24*scale,dy:24*scale)
        XCTAssertEqual(middle(again,shown),faded,accuracy:40,"still faded");XCTAssertGreaterThan(shade(again,shown),25,"still with its shadow")
        app.terminate()
    }
    // Build 32 candidate: a grip pulled while a look is baked waits for it and is made on the box it is stored with.
    @MainActor func testAGripPulledWhileALookIsBakedEndsOnTheStoredBox() {
        let (app,picture)=smallPicture(slowTurn:true)
        let page=app.otherElements["Canonical page"],format=app.buttons["editor.picture.format"]
        XCTAssertTrue(page.waitForExistence(timeout:5))
        let scale=page.frame.width/720
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in format.exists && format.isEnabled && check(picture.frame)},object:nil)],timeout:40) == .completed }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap();Thread.sleep(forTimeInterval:1)
        let small=picture.frame
        drag(app,from:CGPoint(x:small.midX,y:small.midY),by:page.frame.minX+360*scale-small.midX,page.frame.minY+520*scale-small.midY)
        XCTAssertTrue(settled { abs($0.midX-(page.frame.minX+360*scale))<15 },"The picture went to the middle of the page: \(small) to \(picture.frame)")
        let start=picture.frame
        format.tap();app.buttons["Shadow"].tap();app.buttons["Strong"].tap()
        // The lower left grip pulled in at once, while the look is baked.
        let finger=app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:start.minX-10,dy:start.maxY+10))
        finger.press(forDuration:0.3,thenDragTo:finger.withOffset(CGVector(dx:30,dy:-30)),withVelocity:.slow,thenHoldForDuration:0.2)
        XCTAssertFalse(format.isEnabled,"The pull ended while the look was baked")
        let grown=start.insetBy(dx:-24*scale,dy:-24*scale)
        XCTAssertTrue(settled { $0.width<grown.width-10 && $0.width>start.width*0.6 && abs($0.width/$0.height-grown.width/grown.height)<0.05 },"The pull is made on the box the look is stored with: \(start) to \(picture.frame)")
        capture(app,"Grip pulled while a look was baked")
        app.terminate()
    }
    // Build 31 on the Duo: the grips on the left of a picture never worked for a finger. A quick finger lands on the dot of a grip, and a pull from there into the picture did nothing:
    // the grip was looked up where the pan began, some 10 points along the pull and off the grip, and the way the finger went until then was lost, all of it where touches came late.
    // Where the page runs past the display, a narrow picture's dot lay out of its grip's reach.
    @MainActor func testAQuickFingerOnTheDotPullsEveryGrip() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone,"Only the outer Duo display cuts the page at its edge")
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Photo")
        app.terminate();app.launchEnvironment["MEETINGBOOK_TEST_IMPORT_PHOTO"]="1";app.launch();openBookIfNeeded(app)
        let picture=app.images["Image"].firstMatch,rotate=app.buttons["editor.picture.rotate"],viewport=app.scrollViews["editor.viewport"]
        XCTAssertTrue(picture.waitForExistence(timeout:60),"The photo is on the page");XCTAssertTrue(viewport.waitForExistence(timeout:5))
        let screen=viewport.frame
        func point(_ p: CGPoint) -> XCUICoordinate { app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:p.x,dy:p.y)) }
        // Where the grips draw their dots: on the corner, moved in where the display ends.
        func dot(_ corner: Int,of frame: CGRect) -> CGPoint { CGPoint(x:min(max(9,corner%2 == 1 ? frame.maxX : frame.minX),screen.maxX-9),y:min(max(9,corner>=2 ? frame.maxY : frame.minY),screen.maxY-9)) }
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in rotate.exists && rotate.isEnabled && check(picture.frame)},object:nil)],timeout:10) == .completed }
        // Quick and without a hold, as a finger pulls.
        func pull(_ step: String,_ corner: Int,_ dx: CGFloat,_ dy: CGFloat,larger: Bool) {
            let before=picture.frame,start=dot(corner,of:before)
            point(start).press(forDuration:0.05,thenDragTo:point(CGPoint(x:start.x+dx,y:start.y+dy)),withVelocity:.fast,thenHoldForDuration:0)
            XCTAssertTrue(settled { larger ? $0.height>before.height+3 : $0.height<before.height-3 },"\(step): a quick pull from the dot of corner \(corner) makes the picture \(larger ? "larger" : "smaller"): \(before) to \(picture.frame)")
        }
        // Each corner into the picture and out again by as much, so the picture keeps its size. At the display edge a finger pulls a left corner out only up or down, and that much further.
        func everyCorner(_ step: String,edge: Bool) {
            let size=picture.frame.size,reach=min(40,size.height/4),upright=reach*(size.width+size.height)/size.height
            for (corner,sx,sy) in [(0,CGFloat(1),CGFloat(1)),(1,-1,1),(2,1,-1),(3,-1,-1)] {
                pull(step,corner,sx*reach,sy*reach,larger:false)
                pull(step,corner,edge && sx>0 ? 0 : -sx*reach,edge && sx>0 ? -sy*upright : -sy*reach,larger:true)
            }
        }
        func move(by dx: CGFloat,_ dy: CGFloat) {
            let now=picture.frame;point(CGPoint(x:now.midX,y:now.midY)).press(forDuration:0.3,thenDragTo:point(CGPoint(x:now.midX+dx,y:now.midY+dy)),withVelocity:.slow,thenHoldForDuration:0.2)
            Thread.sleep(forTimeInterval:1);XCTAssertTrue(settled { abs($0.midY-now.midY-dy)<20 },"The picture moves: \(now) to \(picture.frame)")
        }
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1);picture.tap()
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"A tap in Select mode chooses the photo")
        // Half its size and lower, clear of the top of the display. It keeps its place at the left of the page, where its left dots stand at the display edge.
        let whole=picture.frame;picture.pinch(withScale:0.5,velocity:-1)
        XCTAssertTrue(settled { $0.width<whole.width*0.7 },"A pinch makes the photo smaller: \(whole) to \(picture.frame)")
        move(by:0,120)
        XCTAssertLessThan(picture.frame.minX,12,"The photo lies at the left edge of the display: \(picture.frame)")
        everyCorner("At the left",edge:true)
        capture(app,"Picture scaled by quick pulls at the left")
        // Narrow, at the left edge of the page, which lies beyond the display: its left dots stand inside the picture, far from its corners.
        let wide=picture.frame;picture.pinch(withScale:0.5,velocity:-1)
        XCTAssertTrue(settled { $0.height<wide.height*0.7 },"A pinch makes it narrow: \(wide) to \(picture.frame)")
        move(by:-120,0)
        XCTAssertLessThan(picture.frame.minX,-20,"The narrow photo reaches past the display edge: \(picture.frame)")
        everyCorner("Narrow at the page edge",edge:true)
        // Chosen while reading by a held finger, in the larger reading view.
        move(by:100,0);selectEditorMode("Read",in:app);Thread.sleep(forTimeInterval:1)
        switchOption(app,"Larger reading view");Thread.sleep(forTimeInterval:1)
        picture.press(forDuration:1)
        XCTAssertTrue(rotate.waitForExistence(timeout:5),"A held finger chooses the photo while reading");XCTAssertTrue(screen.contains(picture.frame),"Every dot is in view: \(picture.frame)")
        everyCorner("Chosen while reading, larger",edge:false)
        capture(app,"Picture scaled by quick pulls in the larger reading view")
        app.terminate()
    }
    // Wish from the Duo, worked with a finger: a text block is chosen in Select mode, moved to another line by a drag and made narrower by a grip. Undo takes each step back.
    @MainActor func testATextBlockMovesToAnotherLineAndChangesItsWidth() {textBlockMoves(innerDuo:false)}
    // The inner display of the Duo laid out on the iPad, where the page is drawn at about 0.6 and the owner works.
    @MainActor func testATextBlockMovesOnTheInnerDuoDisplay() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad,"The inner display is laid out on the iPad only");textBlockMoves(innerDuo:true)
    }
    @MainActor private func textBlockMoves(innerDuo: Bool) {
        XCUIDevice.shared.orientation=innerDuo ? .landscapeLeft : .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        if innerDuo {app.launchEnvironment["MEETINGBOOK_SYNTHETIC_DUO"]="62,33,flat"}
        app.launch();openBookIfNeeded(app)
        createNote(app,title:"Moving words")
        if app.buttons["Close index"].exists {app.buttons["Close index"].tap()}
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Words that move")
        selectEditorMode("Select",in:app);Thread.sleep(forTimeInterval:1)
        func point(_ x: CGFloat,_ y: CGFloat) -> XCUICoordinate {app.coordinate(withNormalizedOffset:.zero).withOffset(CGVector(dx:x,dy:y))}
        func drag(from start: XCUICoordinate,by dx: CGFloat,_ dy: CGFloat) {start.press(forDuration:0.3,thenDragTo:start.withOffset(CGVector(dx:dx,dy:dy)),withVelocity:.slow,thenHoldForDuration:0.2);Thread.sleep(forTimeInterval:1)}
        func settled(_ check: @escaping (CGRect) -> Bool) -> Bool { XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in check(app.textViews.firstMatch.frame)},object:nil)],timeout:10) == .completed }
        // A tap beside the block lets it go, and a swipe across a block nobody chose moves nothing.
        let start=text.frame
        point(start.midX,start.maxY+160).tap();Thread.sleep(forTimeInterval:1)
        drag(from:point(start.midX,start.midY),by:0,150)
        XCTAssertEqual(text.frame.minY,start.minY,accuracy:1,"A drag on a block nobody chose leaves it: \(start) to \(text.frame)")
        // A tap chooses it; a drag takes it lower, onto a line.
        text.tap();Thread.sleep(forTimeInterval:1)
        drag(from:point(start.midX,start.midY),by:0,150)
        XCTAssertTrue(settled { $0.minY>start.minY+100 },"A drag moves the chosen block down: \(start) to \(text.frame)")
        let moved=text.frame
        XCTAssertEqual(moved.minX,start.minX,accuracy:2);XCTAssertEqual(moved.width,start.width,accuracy:2)
        XCTAssertTrue(app.folio(1).exists,"The drag did not turn the page")
        // Feedback from the Duo, Build 27: a block changes only its width, and where its upper right corner had a grip a pull now does nothing.
        let viewport=app.descendants(matching:.any)["editor.viewport"].firstMatch.frame
        XCTAssertLessThanOrEqual(viewport.maxX,app.buttons["editor.mode"].frame.minX+1,"no grip can lie under the rail")
        drag(from:point(min(moved.maxX+14,viewport.maxX-22),max(moved.minY-14,viewport.minY+22)),by:-140,0)
        XCTAssertEqual(text.frame.width,moved.width,accuracy:2,"The old corner pulls nothing: \(moved) to \(text.frame)")
        // The grip in the middle of its right edge makes it narrower; the left edge stays. Where the page reaches the edge of the display, as on the outer Duo display, the grip lies inside it.
        drag(from:point(min(moved.maxX+10,viewport.maxX-22),moved.midY),by:-140,0)
        XCTAssertTrue(settled { $0.width<moved.width-80 },"The grip makes the block narrower: \(moved) to \(text.frame)")
        let narrow=text.frame
        XCTAssertEqual(narrow.minX,moved.minX,accuracy:2);XCTAssertEqual(narrow.minY,moved.minY,accuracy:2)
        XCTAssertEqual(text.value as? String,"Words that move","The words stay as they were")
        capture(app,innerDuo ? "Text block moved and narrowed on the inner Duo display" : "Text block moved and narrowed")
        Thread.sleep(forTimeInterval:1.5);app.buttons["editor.undo"].tap()
        XCTAssertTrue(settled { abs($0.width-moved.width)<2 && abs($0.minY-moved.minY)<2 },"Undo brings back the width: \(text.frame), was \(moved)")
        app.buttons["editor.undo"].tap()
        XCTAssertTrue(settled { abs($0.minY-start.minY)<2 },"and then the line: \(text.frame), was \(start)")
        // From the Duo: a finger held on a block nobody chose takes it and moves it without lifting, and selects no words.
        point(start.midX,start.maxY+160).tap();Thread.sleep(forTimeInterval:1)
        point(start.midX,start.midY).press(forDuration:1.2,thenDragTo:point(start.midX,start.midY+150),withVelocity:.slow,thenHoldForDuration:0.2)
        XCTAssertTrue(settled { $0.minY>start.minY+100 },"A held finger moves the block: \(start) to \(text.frame)")
        XCTAssertFalse(app.menuItems["Copy"].exists || app.buttons["Copy"].exists,"and selects no words")
        XCTAssertEqual(text.value as? String,"Words that move")
        app.terminate()
    }
    @MainActor func testLargeTypeEdgeCommandsFitReservedMargin() {
        continueAfterFailure=false
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-paper","ivory"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();createNote(app,title:"Large type edge controls")
        app.terminate();app.launchArguments += ["-UIPreferredContentSizeCategoryName","UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch();openBookIfNeeded(app)
        let more=app.buttons["editor.more"]
        XCTAssertTrue(more.waitForExistence(timeout:15));XCTAssertTrue(more.isHittable)
        for id in ["notebook.showIndex","editor.mode","editor.more"] {
            let frame=app.buttons[id].frame
            XCTAssertGreaterThanOrEqual(frame.width,44);XCTAssertLessThanOrEqual(frame.width,52)
            XCTAssertGreaterThanOrEqual(frame.height,44)
            XCTAssertLessThanOrEqual(frame.maxX,app.windows.firstMatch.frame.maxX)
        }
        XCTAssertFalse(app.buttons["editor.next"].exists)
        capture(app,"Ivory accessibility XXXL compact edge rail")
        more.tap();XCTAssertTrue(app.buttons["Next page"].waitForExistence(timeout:5))
        capture(app,"Ivory accessibility XXXL labelled overflow")
        app.terminate();XCUIDevice.shared.orientation = .landscapeLeft
        app.launch();openBookIfNeeded(app)
        XCTAssertTrue(more.waitForExistence(timeout:15))
        let window=app.windows.firstMatch
        let landscape=NSPredicate {_,_ in window.frame.width>window.frame.height}
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:landscape,object:nil)],timeout:10),.completed)
        for id in ["notebook.showIndex","editor.mode","editor.more"] {
            let button=app.buttons[id],frame=button.frame
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(frame.width,44);XCTAssertLessThanOrEqual(frame.width,52)
            XCTAssertGreaterThanOrEqual(frame.height,44)
            XCTAssertTrue(window.frame.contains(frame),"The short landscape window must contain \(id)")
            XCTAssertGreaterThanOrEqual(frame.minY,app.otherElements["notebook.paper"].firstMatch.frame.minY+80)
        }
        capture(app,"Ivory accessibility XXXL short landscape edge rail")
        Thread.sleep(forTimeInterval:3)
        app.terminate()
    }
}

extension NotebookFlowTests {
    /// Takes the pictures for the App Store: the cover, the template chooser, a planner page, a written page and the page overview.
    /// Skipped in ordinary runs. Run it with TEST_RUNNER_STORE_SHOTS=de or =en, on an iPad also with TEST_RUNNER_STORE_LANDSCAPE=1;
    /// the pictures are attachments of the result named "store-…".
    @MainActor func testStorePictures() throws {
        let language=ProcessInfo.processInfo.environment["STORE_SHOTS"] ?? ""
        try XCTSkipUnless(["de","en"].contains(language),"Only for the App Store pictures")
        let german=language == "de"
        func L(_ english: String,_ deutsch: String) -> String {german ? deutsch : english}
        continueAfterFailure=false
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["STORE_LANDSCAPE"] == "1" ? .landscapeLeft : .portrait
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(\(language))","-AppleLocale",german ? "de_DE" : "en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch()
        func shot(_ name: String,after wait: TimeInterval=2) {
            Thread.sleep(forTimeInterval:wait)
            let attachment=XCTAttachment(screenshot:XCUIScreen.main.screenshot());attachment.name="store-"+name;attachment.lifetime = .keepAlways;add(attachment)
        }
        func tap(_ element: XCUIElement) {XCTAssertTrue(element.waitForExistence(timeout:20),element.description);element.tap()}
        func settled() {
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:app.buttons["editor.mode"])
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
        }
        func useTemplate(_ id: String) {
            let field=app.searchFields[L("Name, category or topic","Name, Kategorie oder Thema")]
            if !field.waitForExistence(timeout:3),app.buttons[L("Search","Suchen")].firstMatch.isHittable {app.buttons[L("Search","Suchen")].firstMatch.tap()}
            tap(field);field.typeText(id)
            tap(app.buttons["template."+id].firstMatch)
            let use=app.buttons[L("Use template","Vorlage verwenden")]
            XCTAssertTrue(use.waitForExistence(timeout:20))
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:use)],timeout:40),.completed)
            use.tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:30));settled()
        }
        func menu(_ keyboard: String,_ rail: String,_ item: String) {
            let upper=app.buttons[keyboard],lower=app.buttons[rail]
            tap(upper.exists && upper.isHittable ? upper : lower);tap(app.buttons[item])
        }
        func mode(_ english: String,_ deutsch: String) {menu("editor.keyboard.mode","editor.mode",L(english,deutsch));settled()}
        func pageMenu(_ english: String,_ deutsch: String) {menu("editor.keyboard.pageMenu","editor.pageMenu",L(english,deutsch))}
        func style(_ english: String,_ deutsch: String) {tap(app.buttons["editor.keyboard.paragraph"]);tap(app.buttons[L(english,deutsch)])}
        let page=app.otherElements["Canonical page"]
        func write(_ lines: (XCUIElement) -> Void) {
            mode("Type","Schreiben")
            page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.12)).tap()
            let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:15))
            lines(text)
            tap(app.buttons["editor.keyboard.dismiss"])
        }
        XCTAssertTrue(app.buttons["cover.open"].waitForExistence(timeout:30))
        shot("1-cover")
        app.buttons["cover.open"].tap()
        tap(app.buttons[L("New note","Neue Notiz")].firstMatch)
        let title=app.textFields[L("Title","Titel")];tap(title);title.typeText(L("Project Aurora","Projekt Aurora"))
        tap(app.alerts.buttons[L("Choose template","Vorlage wählen")])
        useTemplate("meetingbook.lined")
        if app.buttons["notebook.closeIndex"].exists {app.buttons["notebook.closeIndex"].tap();settled()}
        write {text in text.typeText(L("Project Aurora","Projekt Aurora"));style("Heading","Titel")}
        // The second page carries the notes: on a wide display it then lies beside the planner page.
        pageMenu("Edit page","Seite bearbeiten");tap(app.buttons[L("Insert page","Seite einfügen")])
        shot("3-templates",after:6)
        useTemplate("meetingbook.lined")
        write {text in
            text.typeText(L("Kickoff on Monday","Kickoff am Montag"));style("Heading","Titel")
            text.typeText("\n"+L("Send the agenda","Agenda verschicken"));style("Checklist","Checkliste")
            text.typeText(L("\nBook the room\nShow the prototype\nAgree on next steps","\nRaum buchen\nPrototyp zeigen\nNächste Schritte festlegen"))
        }
        // A small sketch with the finger: two boxes and an arrow between them.
        mode("Draw","Zeichnen")
        func stroke(_ points: [(CGFloat,CGFloat)]) {
            for (from,to) in zip(points,points.dropFirst()) {
                page.coordinate(withNormalizedOffset:CGVector(dx:from.0,dy:from.1)).press(forDuration:0.05,thenDragTo:page.coordinate(withNormalizedOffset:CGVector(dx:to.0,dy:to.1)),withVelocity:.fast,thenHoldForDuration:0)
            }
        }
        stroke([(0.18,0.52),(0.38,0.52),(0.38,0.62),(0.18,0.62),(0.18,0.52)])
        stroke([(0.41,0.57),(0.56,0.57)]);stroke([(0.52,0.55),(0.56,0.57),(0.52,0.59)])
        stroke([(0.59,0.52),(0.79,0.52),(0.79,0.62),(0.59,0.62),(0.59,0.52)])
        mode("Read","Lesen")
        pageMenu("Edit page","Seite bearbeiten");tap(app.buttons[L("Insert page","Seite einfügen")])
        useTemplate("planner.month")
        mode("Read","Lesen")
        shot("4-planner",after:4)
        tap(app.buttons["editor.previous"]);settled()
        shot("2-page",after:4)
        pageMenu("Page overview","Seitenübersicht")
        XCTAssertTrue(app.buttons["overview.page.1"].waitForExistence(timeout:20))
        shot("5-overview",after:5)
    }
}

// Build 32 on the Duo: "Automatische Abfolge verstehe ich nicht." Beside it stood the English "Lined Pages" in a German app: the template's language followed the region and not the app.
// The template speaks the app's language, Layout comes only where a template has more than one, and its automatic choice says what it does.
extension NotebookFlowTests {
    @MainActor func testTheTemplateSpeaksTheAppsLanguageAndExplainsItsLayout() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication();app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launch();openBookIfNeeded(app)
        createNote(app,title:"Templates")
        // German on screen, English for dates and numbers, as a device set to German with an English region.
        app.terminate();app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","en_US","-startup","last"];app.launch();openBookIfNeeded(app)
        if app.buttons["notebook.closeIndex"].exists {app.buttons["notebook.closeIndex"].tap()}
        func open(_ words: String,_ id: String) {
            if !app.searchFields.firstMatch.waitForExistence(timeout:2),app.buttons["Suchen"].firstMatch.exists {app.buttons["Suchen"].firstMatch.tap()}
            let search=app.searchFields.firstMatch;XCTAssertTrue(search.waitForExistence(timeout:10));search.tap();search.typeText(words)
            let card=app.buttons["template."+id].firstMatch;XCTAssertTrue(card.waitForExistence(timeout:10),id);card.tap()
            XCTAssertTrue(app.buttons["Vorlage verwenden"].waitForExistence(timeout:15),"\(id) opens")
        }
        func row(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@",name)).firstMatch }
        // The rows of the form below the preview exist once they are scrolled into view.
        func reveal(_ element: XCUIElement) { for _ in 0..<8 where !element.exists || !element.isHittable {app.swipeUp()} }
        func says(_ element: XCUIElement) -> String { element.label+" "+String(describing:element.value ?? "") }
        func shot(_ name: String) { let image=XCTAttachment(screenshot:app.screenshot());image.name=name;image.lifetime = .keepAlways;add(image) }
        openEditorPageMenu(app,"editor.insertMenu");app.buttons["Seite einfügen"].tap()
        open("Liniert","meetingbook.lined")
        let language=row("Sprache");reveal(language);XCTAssertTrue(language.exists);XCTAssertTrue(says(language).contains("Deutsch"),"German like the app: \(says(language))")
        reveal(row("Schriftgröße im Dokument"));XCTAssertFalse(row("Layout").exists,"Lined paper has one layout and no choice of it")
        shot("Lined paper in German")
        app.buttons["BackButton"].firstMatch.tap();let search=app.searchFields.firstMatch;XCTAssertTrue(search.waitForExistence(timeout:10))
        let clear=search.buttons.firstMatch;if clear.exists {clear.tap()}
        open("Routine","journal.routines")
        let layout=row("Layout");reveal(layout)
        XCTAssertTrue(says(layout).contains("Wie die Vorlage es vorsieht"),"The automatic choice says what it is: \(says(layout))")
        XCTAssertTrue(app.staticTexts["Die Vorlage bestimmt Varianten und Reihenfolge, die Vorschau zeigt sie."].exists,"and a line explains it")
        shot("Layout of a template with two variants")
        layout.tap()
        XCTAssertTrue(app.buttons["Morgenroutine"].waitForExistence(timeout:5),"The variants are German");shot("Layout menu")
    }
}
