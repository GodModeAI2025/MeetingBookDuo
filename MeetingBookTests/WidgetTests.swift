import XCTest
import MeetingBookCore
@testable import MeetingBook

final class WidgetRouteTests: XCTestCase {
    func testCanonicalRoutesAndRejectsSpoofedLexicalVariants() {
        let n="12345678-1234-1234-1234-123456789abc",p="abcdef12-1234-1234-1234-123456789abc"
        let valid="meetingbook://note/\(n)?page=\(p)"
        XCTAssertEqual(MeetingBookRoute.parse("meetingbook://new"),.new)
        XCTAssertEqual(MeetingBookRoute.parse(valid),.note(noteID:UUID(uuidString:n)!,pageID:UUID(uuidString:p)!))
        for value in ["meetingbook://new/","meetingbook://new?","meetingbook://new#","MEETINGBOOK://new","meetingbook://user@new","meetingbook://new:80",valid+"&page="+p,valid+"&x=1",valid+"#x",valid.replacingOccurrences(of:n,with:n.uppercased()),valid.replacingOccurrences(of:"/note/",with:"/note/%2f"),"https://new","meetingbook://note/../?page="+p,String(repeating:"x",count:40000)] {
            XCTAssertNil(MeetingBookRoute.parse(value),value)
        }
    }
}

@MainActor final class WidgetNavigationTests:XCTestCase {
    func testPendingNewSurvivesUnreadyStoreAndLeaveFailure() async throws {
        let router=WidgetRouteCoordinator()
        router.receive(.new)
        let unready=try await router.resolve(store:nil,leave:{})
        XCTAssertNil(unready)
        XCTAssertNotNil(router.pending)
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        do {_ = try await router.resolve(store:store,leave:{throw NotebookError.revisionConflict});XCTFail()} catch {}
        XCTAssertNotNil(router.pending)
        let result=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(result,.new)
        XCTAssertNotNil(router.pending)
        router.finish()
        XCTAssertNil(router.pending)
        let notes=try await store.listNotes()
        XCTAssertTrue(notes.isEmpty)
    }
    func testAuthoritativeMembershipRejectsForeignTrashAndFallsBackForDeletedPage() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let a=try await store.createNote(title:"A",contents:[PageContent()]),b=try await store.createNote(title:"B",contents:[PageContent()])
        let foreign=try await store.resolveWidgetRoute(.note(noteID:a.note.id,pageID:b.pages[0].id))
        XCTAssertEqual(foreign,.unavailable)
        let stale=try await store.resolveWidgetRoute(.note(noteID:a.note.id,pageID:UUID()))
        XCTAssertEqual(stale,.page(a.pages[0].id))
        try await store.trash(noteID:a.note.id)
        let deleted=try await store.resolveWidgetRoute(.note(noteID:a.note.id,pageID:a.pages[0].id))
        XCTAssertEqual(deleted,.unavailable)
    }
}

extension WidgetNavigationTests {
    func testNewRouteReplacesSuspendedRouteAndDoesNotConsumeEitherOnReadinessFailure() async throws {
        let router=WidgetRouteCoordinator(),store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let old=MeetingBookRoute.note(noteID:UUID(),pageID:UUID());router.receive(old)
        let resolved=try await router.resolve(store:store,leave:{router.receive(.new)})
        XCTAssertNil(resolved);XCTAssertEqual(router.pending,.new)
        let new=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(new,.new)
    }
}

extension WidgetNavigationTests {
    func testColdFailureThenRetryRetainsRouteAndSuppressesStartupSelection() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let obstacle=root.appendingPathComponent("incomplete-import")
        try Data("Keep this file".utf8).write(to:obstacle)
        let model=LibraryModel(root:root)
        let router=WidgetRouteCoordinator();router.receive(.new)
        await model.open()
        XCTAssertFalse(model.storeReady);XCTAssertNil(model.store)
        let failed=try await router.resolve(store:model.store,leave:{})
        XCTAssertNil(failed);XCTAssertEqual(router.pending,.new);XCTAssertTrue(router.hasReceivedRoute)
        XCTAssertTrue(FileManager.default.fileExists(atPath:obstacle.path))
        try FileManager.default.removeItem(at:obstacle)
        await model.retry()
        XCTAssertTrue(model.storeReady)
        let ready=try await router.resolve(store:model.store,leave:{})
        XCTAssertEqual(ready,.new);router.finish()
        let again=try await router.resolve(store:model.store,leave:{XCTFail("Already consumed route repeated")})
        XCTAssertNil(again)
    }
}

extension WidgetNavigationTests {
    func testRealDirtyCompositionAndStrokeBlockRouteThenWarmRequestOpensSavedTarget() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Draft",contents:[PageContent()]),target=try await store.createNote(title:"Target",contents:[PageContent()])
        let editor=EditorSession(store:store,snapshot:note),router=WidgetRouteCoordinator()
        var draft=editor.activeContent;draft.textBlocks=[TextBlock(text:"Keep e\u{301}")]
        editor.setDraft(draft,pageID:editor.activePageID,markedText:true)
        router.receive(.note(noteID:target.note.id,pageID:target.pages[0].id))
        do {_ = try await router.resolve(store:store,leave:{try await editor.leave()});XCTFail()} catch {}
        XCTAssertEqual(editor.activePageID,note.pages[0].id)
        XCTAssertEqual(editor.activeContent.textBlocks[0].text.unicodeScalars.map(\.value),[75,101,101,112,32,101,769])
        XCTAssertNotNil(router.pending)
        editor.setDraft(draft,pageID:editor.activePageID);editor.strokeActive=true
        do {_ = try await router.resolve(store:store,leave:{try await editor.leave()});XCTFail()} catch {}
        XCTAssertNotNil(router.pending)
        editor.strokeActive=false
        let ready=try await router.resolve(store:store,leave:{try await editor.leave()})
        XCTAssertEqual(ready,.page(target.pages[0].id));router.finish()
        let saved=try await store.openPage(id:note.pages[0].id)
        XCTAssertEqual(saved.content.textBlocks[0].text.unicodeScalars.map(\.value),[75,101,101,112,32,101,769])
        router.receive(.new)
        let warm=try await router.resolve(store:store,leave:{try await editor.leave()})
        XCTAssertEqual(warm,.new)
    }
}

@MainActor final class WidgetRouteOrchestrationTests:XCTestCase {
    func testStartupNewThenLinkRetiresOnlyAutomaticChooserAndNavigatesWithoutDismissal() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Link target",contents:[PageContent()])
        let route=WidgetRouteCoordinator()
        route.presentChooser(.startup)
        XCTAssertTrue(route.chooserPresented)
        route.receive(.note(noteID:note.note.id,pageID:note.pages[0].id))
        XCTAssertFalse(route.chooserPresented,"Cold-launch link must retire startup-owned chooser without a user dismissal")
        let began=route.beginAttempt(eligible:!route.chooserPresented)
        XCTAssertTrue(began)
        if began {
            let destination=try await route.resolve(store:store,leave:{})
            XCTAssertEqual(destination,.page(note.pages[0].id));route.finish()
            XCTAssertFalse(route.endAttempt())
        }
        route.presentChooser(.user)
        route.receive(.new)
        XCTAssertTrue(route.chooserPresented,"A user-owned chooser must not be dismissed")
        XCTAssertFalse(route.beginAttempt(eligible:!route.chooserPresented))
        route.chooserPresented=false
        XCTAssertTrue(route.beginAttempt(eligible:true))
        let userDismissed=try await route.resolve(store:store,leave:{})
        XCTAssertEqual(userDismissed,.new);route.finish();XCTAssertFalse(route.endAttempt())
        let notes=try await store.listNotes();XCTAssertEqual(notes.count,1)
    }
    func testRootAndReadinessNotificationsDuringAwaitQueueOneTrailingResolutionForSameRoute() async throws {
        let old=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let replacement=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await replacement.createNote(title:"New selected store",contents:[PageContent()])
        let route=WidgetRouteCoordinator()
        route.receive(.note(noteID:note.note.id,pageID:note.pages[0].id))
        let generation=route.generation
        XCTAssertTrue(route.beginAttempt(eligible:true))
        var resume:CheckedContinuation<Void,Never>?
        let oldAttempt=Task {try await route.resolve(store:old,leave:{await withCheckedContinuation {resume=$0}})}
        while resume == nil {await Task.yield()}
        // Root transition and readiness notifications are delivered before the old await returns.
        XCTAssertFalse(route.beginAttempt(eligible:false))
        XCTAssertFalse(route.beginAttempt(eligible:true))
        XCTAssertFalse(route.beginAttempt(eligible:true))
        resume!.resume()
        let obsolete=try await oldAttempt.value
        XCTAssertEqual(obsolete,.unavailable)
        // NotebookView rejects that result because its captured store is no longer selected.
        XCTAssertEqual(route.generation,generation);XCTAssertNotNil(route.pending)
        let retry=route.endAttempt()
        XCTAssertTrue(retry,"Unchanged pending route must not lose completed root/readiness notifications")
        var delivered=0
        if retry,route.beginAttempt(eligible:true) {
            let current=try await route.resolve(store:replacement,leave:{})
            XCTAssertEqual(current,.page(note.pages[0].id));delivered+=1;route.finish()
            XCTAssertFalse(route.endAttempt())
        }
        XCTAssertEqual(delivered,1)
        XCTAssertFalse(route.beginAttempt(eligible:true),"Consumed route must not run twice")
    }
}

extension WidgetRouteOrchestrationTests {
    func testLeaveFailureRetainsRequestWithoutAnUnrequestedRetryLoop() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let route=WidgetRouteCoordinator();route.receive(.new)
        XCTAssertTrue(route.beginAttempt(eligible:true))
        do {_ = try await route.resolve(store:store,leave:{throw NotebookError.revisionConflict});XCTFail()} catch {}
        XCTAssertFalse(route.endAttempt());XCTAssertEqual(route.pending,.new)
        XCTAssertTrue(route.beginAttempt(eligible:true))
        route.receive(.note(noteID:UUID(),pageID:UUID()))
        XCTAssertTrue(route.endAttempt(),"A newer request is a genuine trailing event")
        XCTAssertTrue(route.beginAttempt(eligible:true))
        route.finish();XCTAssertFalse(route.endAttempt())
    }
}

extension WidgetRouteTests {
    func testContinueRouteIsExactAndRejectsEveryNearMiss() {
        let exact="meetingbook://continue",p="abcdef12-1234-1234-1234-123456789abc"
        XCTAssertEqual(MeetingBookRoute.parse(exact),.continueWriting)
        for value in [exact+"/",exact+"?",exact+"#","MEETINGBOOK://continue","meetingbook://Continue","meetingbook://user@continue",exact+":80",exact+"?page="+p,exact+"&x=1",exact+"#x",exact+"/"+p,"meetingbook://%63ontinue","meetingbook://continue/..","meetingbook:continue","https://continue",exact+" ",exact+String(repeating:"x",count:40000)] {
            XCTAssertNil(MeetingBookRoute.parse(value),value)
        }
    }
}

extension WidgetNavigationTests {
    func testContinueOpensThePageLastWorkedOnAndANewNoteWhenThereIsNone() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let router=WidgetRouteCoordinator();router.receive(.continueWriting)
        XCTAssertTrue(router.hasReceivedRoute,"The start setting must not run once the link has arrived")
        let empty=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(empty,.new,"An empty library has nothing to continue")
        let a=try await store.createNote(title:"A",contents:[PageContent(),PageContent()]),b=try await store.createNote(title:"B",contents:[PageContent()])
        let untouched=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(untouched,.new,"No page has been worked on yet")
        var preferences=await store.preferences();preferences.lastPageID=a.pages[1].id;try await store.savePreferences(preferences)
        // The start setting "bookmark" would open this page; the route does not.
        try await store.setBookmark(pageID:b.pages[0].id,value:true)
        let last=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(last,.page(a.pages[1].id));XCTAssertEqual(router.pending,.continueWriting)
        try await store.trash(noteID:a.note.id)
        let trashed=try await router.resolve(store:store,leave:{})
        XCTAssertEqual(trashed,.new,"A page in the trash is not continued")
        router.finish();XCTAssertNil(router.pending)
        let notes=try await store.listNotes();XCTAssertEqual(notes.map(\.id),[b.note.id],"Resolving creates nothing")
    }
}
