import XCTest

final class PaperAppearanceUITests: XCTestCase {
    override func setUp() {super.setUp();continueAfterFailure=false}
    @MainActor private func capture(_ app: XCUIApplication,_ title: String) {
        let image=XCTAttachment(screenshot:app.screenshot());image.name=title;image.lifetime = .keepAlways;add(image)
        let tree=XCTAttachment(string:"Window: \(app.windows.firstMatch.frame)\n"+app.debugDescription);tree.name=title+" hierarchy";tree.lifetime = .keepAlways;add(tree)
    }
    @MainActor func testPaperSurfacesInDarkSystemAppearance() {
        XCUIDevice.shared.orientation = .portrait
        for paper in ["classic","cream","rose","ivory"] {
            let app=XCUIApplication()
            app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-paper",paper,"-ruling","lined","-AppleInterfaceStyle","Dark"]
            app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString,"MEETINGBOOK_FONT_PROJECT_COUNT":"1"]
            app.launch();showLibraryIfNeeded(app)
            openNotebookActions(app);XCTAssertTrue(app.buttons["Font Studio"].waitForExistence(timeout:15));capture(app,paper+" library dark system")
            app.buttons["Font Studio"].tap()
            XCTAssertTrue(app.buttons["symbols.open"].waitForExistence(timeout:10));capture(app,paper+" font studio")
            app.buttons["QA project 1"].tap()
            XCTAssertTrue(app.descendants(matching:.any)["font.glyph.canvas"].waitForExistence(timeout:10));capture(app,paper+" font drawing board")
            app.buttons["Close project"].tap();app.buttons["symbols.open"].tap()
            XCTAssertTrue(app.buttons["symbols.item.pen"].waitForExistence(timeout:10));app.buttons["symbols.item.pen"].tap()
            XCTAssertTrue(app.descendants(matching:.any)["symbols.canvas"].waitForExistence(timeout:10));capture(app,paper+" symbol drawing board")
            app.buttons["symbols.done"].tap();app.buttons["Done"].tap()
            beginNamedNote(app,title:paper+" paper note")
            let search=app.searchFields["Name, category or topic"]
            if !search.waitForExistence(timeout:2),app.buttons["Search"].firstMatch.isHittable {app.buttons["Search"].firstMatch.tap()}
            XCTAssertTrue(search.waitForExistence(timeout:10));capture(app,paper+" template chooser")
            search.tap();search.typeText("Lined paper")
            let choice=app.buttons["template.meetingbook.lined"].firstMatch;XCTAssertTrue(choice.waitForExistence(timeout:5));choice.tap()
            let use=app.buttons["Use template"];XCTAssertTrue(use.waitForExistence(timeout:10))
            XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true"),object:use)],timeout:20),.completed)
            capture(app,paper+" template preview");use.tap()
            XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:15))
            capture(app,paper+" book")
            selectEditorMode("Type",in:app)
            app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
            let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Paper e\u{301} 👩🏽‍💻")
            XCTAssertEqual(text.value as? String,"Paper e\u{301} 👩🏽‍💻");capture(app,paper+" keyboard")
            app.buttons["editor.keyboard.dismiss"].tap();showLibraryIfNeeded(app)
            openNotebookActions(app);app.buttons["Settings"].tap();XCTAssertTrue(app.staticTexts["New writing"].waitForExistence(timeout:10));capture(app,paper+" settings")
            app.terminate()
        }
    }
    // The owner wants a light mode only (18 Nov 2026): under a dark system the open book and all that is shown over it stay light.
    @MainActor func testTheOpenAppStaysLightUnderADarkSystem() {
        continueAfterFailure=true
        XCUIDevice.shared.orientation = .portrait
        // The device itself is set dark, and light again afterwards, so the test holds on a simulator left light.
        XCUIDevice.shared.appearance = .dark;addTeardownBlock {XCUIDevice.shared.appearance = .light}
        let app=XCUIApplication()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-AppleInterfaceStyle","Dark"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":UUID().uuidString]
        app.launch();openBookIfNeeded(app)
        // The share of dark pixels on the whole screen: a surface that follows a dark system is mostly dark, a light one has little beside text and lines.
        func dark(in frame: CGRect?=nil) -> Double {
            let shot=app.screenshot().image,cg=shot.cgImage!,data=cg.dataProvider!.data!,bytes=CFDataGetBytePtr(data)!,step=cg.bitsPerPixel/8
            let r=frame.map {CGRect(x:$0.minX*shot.scale,y:$0.minY*shot.scale,width:$0.width*shot.scale,height:$0.height*shot.scale)}.map {$0.intersection(CGRect(x:0,y:0,width:cg.width,height:cg.height))} ?? CGRect(x:0,y:0,width:cg.width,height:cg.height)
            var dark=0,all=0
            for y in stride(from:Int(r.minY),to:Int(r.maxY),by:6) { for x in stride(from:Int(r.minX),to:Int(r.maxX),by:6) {
                let o=y*cg.bytesPerRow+x*step;all+=1;if Int(bytes[o])+Int(bytes[o+1])+Int(bytes[o+2])<200 {dark+=1}
            } }
            return Double(dark)/Double(all)
        }
        func light(_ name: String) {
            Thread.sleep(forTimeInterval:1);capture(app,name+" under a dark system")
            let share=dark();XCTAssertLessThan(share,0.3,"\(name) is light: \(share)")
        }
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        showLibraryIfNeeded(app);light("Index")
        app.buttons["New note"].tap()
        XCTAssertTrue(app.textFields["Title"].waitForExistence(timeout:10));light("New note question")
        app.textFields["Title"].tap();app.textFields["Title"].typeText("Light");app.alerts.buttons["Choose template"].tap()
        XCTAssertTrue(app.searchFields["Name, category or topic"].waitForExistence(timeout:10) || app.buttons["Search"].firstMatch.waitForExistence(timeout:5));light("Template chooser")
        useLinedTemplate(app);light("Book")
        let page=app.otherElements["Canonical page"];XCTAssertTrue(page.waitForExistence(timeout:10))
        XCTAssertLessThan(dark(in:page.frame.insetBy(dx:page.frame.width*0.1,dy:page.frame.height*0.3)),0.05,"The paper is light")
        selectEditorMode("Draw",in:app);light("Tool palette")
        selectEditorMode("Type",in:app)
        app.otherElements["Canonical page"].coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Light");light("Keyboard")
        app.buttons["editor.keyboard.dismiss"].tap();XCTAssertTrue(app.buttons["editor.mode"].waitForExistence(timeout:10))
        openEditorPageMenu(app);light("Page menu");app.buttons["editor.pageActions"].tap();app.buttons["Insert page"].tap()
        useLinedTemplate(app);XCTAssertTrue(app.folio(of:2).waitForExistence(timeout:15))
        openEditorPageMenu(app);app.buttons["Page overview"].tap()
        let second=app.buttons["overview.page.2"];XCTAssertTrue(second.waitForExistence(timeout:10));light("Page overview")
        second.press(forDuration:1.2);light("Page overview menu")
        let remove=app.buttons["overview.remove"].exists ? app.buttons["overview.remove"] : app.buttons["Remove page"];remove.tap()
        let confirm=app.buttons["overview.confirmRemove"].firstMatch,sheet=app.sheets.buttons["Remove page"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout:5) || sheet.waitForExistence(timeout:5));light("Removal question")
        (confirm.exists ? confirm : sheet).tap();XCTAssertTrue(app.staticTexts["Pages: 1"].waitForExistence(timeout:15))
        app.buttons["overview.close"].tap()
        openNotebookActions(app);light("Notebook actions")
        app.buttons["sync.settings"].tap();XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout:10));light("Sync settings");app.buttons["Done"].tap()
        openNotebookActions(app);app.buttons["Settings"].tap();XCTAssertTrue(app.staticTexts["New writing"].waitForExistence(timeout:10));light("Settings")
        app.buttons["Done"].firstMatch.tap()
        openNotebookActions(app);app.buttons["Font Studio"].tap();XCTAssertTrue(app.buttons["symbols.open"].waitForExistence(timeout:10));light("Font Studio")
        app.buttons["symbols.open"].tap();XCTAssertTrue(app.buttons["symbols.item.pen"].waitForExistence(timeout:10));light("Symbol studio")
    }
    // Night paper is how the page looks, not what it holds: a stroke drawn black on the dark page shows black again on light paper.
    @MainActor func testNightPaperShowsWritingLightAndKeepsItBlackForLightPaper() {
        XCUIDevice.shared.orientation = .portrait
        let app=XCUIApplication(),library=UUID().uuidString
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-nightPaper","YES"]
        app.launchEnvironment=["MEETINGBOOK_TEST_LIBRARY":library]
        app.launch();openBookIfNeeded(app)
        let sidebar=app.buttons["notebook.showIndex"]
        if sidebar.waitForExistence(timeout:5) {sidebar.tap()}
        createNote(app,title:"Night paper")
        selectEditorMode("Type",in:app)
        let page=app.otherElements["Canonical page"]
        page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.15)).tap()
        let text=app.textViews.firstMatch;XCTAssertTrue(text.waitForExistence(timeout:10));text.typeText("Night")
        selectEditorMode("Draw",in:app)
        page.coordinate(withNormalizedOffset:CGVector(dx:0.3,dy:0.45)).press(forDuration:0.05,thenDragTo:page.coordinate(withNormalizedOffset:CGVector(dx:0.6,dy:0.55)))
        // Sums of red, green and blue in a part of the paper, given as fractions of the page: the share of dark pixels, the lightest and the darkest.
        func area(_ x: ClosedRange<CGFloat>,_ y: ClosedRange<CGFloat>) -> (dark: Double,lightest: Int,darkest: Int) {
            let shot=app.screenshot().image,scale=shot.scale,frame=page.frame,cg=shot.cgImage!,data=cg.dataProvider!.data!,bytes=CFDataGetBytePtr(data)!
            var sums:[Int]=[]
            for py in stride(from:frame.minY+frame.height*y.lowerBound,to:frame.minY+frame.height*y.upperBound,by:1) { for px in stride(from:frame.minX+frame.width*x.lowerBound,to:frame.minX+frame.width*x.upperBound,by:1) {
                let o=Int(py*scale)*cg.bytesPerRow+Int(px*scale)*cg.bitsPerPixel/8;sums.append((0..<3).reduce(0) {$0+Int(bytes[o+$1])})
            } }
            return (Double(sums.filter {$0<300}.count)/Double(sums.count),sums.max()!,sums.min()!)
        }
        func eventually(_ check: () -> Bool) -> Bool {
            for _ in 0..<20 { if check() { return true };Thread.sleep(forTimeInterval:0.5) }
            return false
        }
        let free=(CGFloat(0.7)...0.9,CGFloat(0.65)...0.75),word=(CGFloat(0.25)...0.55,CGFloat(0.08)...0.2),stroke=(CGFloat(0.42)...0.48,CGFloat(0.46)...0.54)
        XCTAssertTrue(eventually {area(free.0,free.1).dark>0.8},"free paper is dark: \(area(free.0,free.1))")
        XCTAssertTrue(eventually {area(word.0,word.1).lightest>420},"the typed word is light: \(area(word.0,word.1))")
        XCTAssertTrue(eventually {area(stroke.0,stroke.1).lightest>600},"the stroke is light: \(area(stroke.0,stroke.1))")
        capture(app,"Night page with typed text and a stroke")
        // The drawing is saved half a second after the stroke.
        Thread.sleep(forTimeInterval:2);XCTAssertTrue(app.staticTexts["Saved locally"].waitForExistence(timeout:10))
        selectEditorMode("Read",in:app)
        let index=app.buttons["notebook.showIndex"]
        if index.waitForExistence(timeout:5),index.isHittable {index.tap();XCTAssertTrue(app.descendants(matching:.any)["notebook.index"].waitForExistence(timeout:10));Thread.sleep(forTimeInterval:1);capture(app,"Night index")}
        // The sheets follow the book.
        openNotebookActions(app);app.buttons["Settings"].tap();XCTAssertTrue(app.staticTexts["New writing"].waitForExistence(timeout:10));capture(app,"Night settings")
        app.terminate()
        app.launchArguments=["-AppleLanguages","(en)","-AppleLocale","en_US","-startup","last","-nightPaper","NO"]
        app.launch();openBookIfNeeded(app)
        XCTAssertTrue(page.waitForExistence(timeout:15))
        XCTAssertTrue(eventually {area(free.0,free.1).dark<0.05},"the same page on light paper: \(area(free.0,free.1))")
        XCTAssertTrue(eventually {area(stroke.0,stroke.1).darkest<150},"the stroke drawn on night paper is stored black: \(area(stroke.0,stroke.1))")
        XCTAssertTrue(eventually {area(word.0,word.1).darkest<350},"the typed word is dark again: \(area(word.0,word.1))")
        capture(app,"The same page on light paper")
    }
}
