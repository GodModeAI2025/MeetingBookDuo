import XCTest
final class LaunchTests: XCTestCase {
    @MainActor func testLaunchCreateReopen() {
        let app=XCUIApplication();app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"];app.launch();showLibraryIfNeeded(app)
        let title="Restart-"+UUID().uuidString
        createNote(app,title:title)
        selectEditorMode("Type",in:app);app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let editor=app.textViews.firstMatch;editor.typeText("Saved restart evidence")
        openEditorPageMenu(app);app.buttons["Save locally"].tap()
        XCTAssertTrue(app.staticTexts["Saved locally"].waitForExistence(timeout:10))
        app.terminate();app.launch();showLibraryIfNeeded(app)
        XCTAssertTrue(app.buttons["editor.pageMenu"].waitForExistence(timeout:10))
        XCTAssertEqual(app.textViews.firstMatch.value as? String,"Saved restart evidence")
        let attachment=XCTAttachment(screenshot:app.screenshot());attachment.name="Durable local save after restart";attachment.lifetime = .keepAlways;add(attachment)
    }
    @MainActor func testGermanWelcomeAndCreateButton() {
        let app=XCUIApplication();app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString];app.launchArguments=["-AppleLanguages","(de)","-AppleLocale","de_DE","-startup","last"];app.launch();showLibraryIfNeeded(app)
        if app.buttons["BackButton"].waitForExistence(timeout:5) { app.buttons["BackButton"].tap() }
        XCTAssertTrue(app.buttons["Neue Notiz"].waitForExistence(timeout:10))
        XCTAssertTrue(app.staticTexts["Privat. Auf deinem Gerät."].exists)
    }
    /// An exception nobody caught leaves a note, and the launch after it offers the note once.
    @MainActor func testALaunchAfterAnUncaughtExceptionOffersItsReportOnce() {
        let app=XCUIApplication(),library=UUID().uuidString,alert=app.alerts["MeetingBook stopped unexpectedly"]
        // The stop is wanted here: the crash XCTest reports for it is no failure of this test.
        let wanted=XCTExpectedFailure.Options();wanted.isStrict=false;wanted.issueMatcher={$0.compactDescription.contains("crashed")}
        XCTExpectFailure("The app is stopped on purpose",options:wanted)
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":library,"MEETINGBOOK_TEST_RAISE":"1"]
        app.launch();XCTAssertTrue(app.wait(for:.notRunning,timeout:30),"The app stops two seconds after launch")
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":library]
        app.launch();XCTAssertTrue(alert.waitForExistence(timeout:20),"No report offered")
        alert.buttons["Copy report"].tap();XCTAssertTrue(alert.waitForNonExistence(timeout:5))
        app.terminate();app.launch();XCTAssertFalse(alert.waitForExistence(timeout:5),"The report is offered once")
    }

}
