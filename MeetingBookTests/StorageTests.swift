import XCTest
import CoreData
import PencilKit
import MeetingBookCore
import SQLite3
@testable import MeetingBook

@MainActor final class StorageTests: XCTestCase {
    func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    func testDurableUnicodeConflictAndRecovery() async throws {
        let url=root();
        var store: NotebookStore?=try await NotebookStore.open(root:url)
        let note=try await store!.createNote(title:"Äpfel €")
        let page=try await store!.openPage(id:note.pageIDs[0])
        var content=page.content;content.textBlocks=[TextBlock(text:"e\u{301} 👩🏽‍💻 日本語")]
        let receipt=try await store!.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        XCTAssertEqual(receipt.pageID,page.id)
        do { _ = try await store!.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:PageContent()));XCTFail("stale accepted") } catch { XCTAssertEqual(error as? NotebookError,.revisionConflict) }
        store=nil
        let reopened=try await NotebookStore.open(root:url)
        let loaded=try await reopened.openPage(id:page.id);XCTAssertEqual(loaded.content,content);XCTAssertEqual(loaded.currentRevisionID,receipt.revision.id)
        let recovered=try await reopened.recoverPrevious(pageID:page.id);XCTAssertEqual(recovered.content,page.content)
        let outbox=try await reopened.outbox();XCTAssertEqual(outbox.count,3)
    }
    func testAssetIntegrityAndMissingReference() async throws {
        let url=root();
        let assets=try AssetStore(root:url)
        do { _ = try await assets.stage(data:Data("hi".utf8),expectedHash:String(repeating:"a",count:64));XCTFail("mismatch accepted") } catch { XCTAssertEqual(error as? NotebookError,.hashMismatch) }
        let staged=try await assets.stage(data:Data("hello".utf8));let hash=try await assets.finalize(staged)
        let data=try await assets.read(hash:hash);XCTAssertEqual(data,Data("hello".utf8))
        let file=url.appendingPathComponent(String(hash.prefix(2))).appendingPathComponent(hash+".blob")
        try Data("corrupt".utf8).write(to:file)
        do { _ = try await assets.read(hash:hash);XCTFail("corruption accepted") } catch { XCTAssertEqual(error as? NotebookError,.hashMismatch) }
    }
    func testDeletionOrderingTrashAndSnapshot() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"A");let first=try await store.openPage(id:note.pageIDs[0])
        do { try await store.deletePage(id:first.id,expectedRevisionID:first.currentRevisionID);XCTFail("last page deleted") } catch { XCTAssertEqual(error as? NotebookError,.lastPage) }
        let second=try await store.insertPage(noteID:note.id,after:first.id)
        try await store.deletePage(id:first.id,expectedRevisionID:first.currentRevisionID)
        let notes=try await store.listNotes();XCTAssertEqual(notes[0].pageIDs,[second.id])
        let preserved=try await store.openPage(id:first.id);XCTAssertEqual(preserved.id,first.id)
        try await store.trash(noteID:note.id);let empty=try await store.listNotes();XCTAssertTrue(empty.isEmpty)
        try await store.restore(noteID:note.id);let restored=try await store.listNotes();XCTAssertEqual(restored[0].id,note.id)
        let snapshot=try await store.snapshot();XCTAssertFalse(snapshot.isEmpty)
    }
    func testMoveNoteReordersPersistsAndKeepsModifiedAt() async throws {
        let url=root();var store: NotebookStore?=try await NotebookStore.open(root:url)
        let a=try await store!.createNote(title:"A"),b=try await store!.createNote(title:"B"),c=try await store!.createNote(title:"C")
        try await store!.moveNote(id:c.id,onto:a.id)
        var notes=try await store!.listNotes();XCTAssertEqual(notes.map(\.title),["C","A","B"])
        XCTAssertEqual(LibraryRules.displayNumbers(notes:notes)[c.pageIDs[0]],1);XCTAssertEqual(notes.first{$0.id == c.id}?.modifiedAt,c.modifiedAt)
        try await store!.moveNote(id:c.id,onto:b.id)
        try await store!.trash(noteID:a.id)
        do { try await store!.moveNote(id:a.id,onto:b.id);XCTFail("trashed note moved") } catch { XCTAssertEqual(error as? NotebookError,.notFound) }
        store=nil
        let reopened=try await NotebookStore.open(root:url)
        notes=try await reopened.listNotes(includeDeleted:true);XCTAssertEqual(notes.map(\.title),["A","B","C"])
        try await reopened.restore(noteID:a.id);notes=try await reopened.listNotes();XCTAssertEqual(notes.map(\.title),["A","B","C"])
    }
    func testARenamedNoteKeepsItsNewTitleUnderAnOpenEditorAndWithinTheLimitsOfATitle() async throws {
        let url=root();var store: NotebookStore?=try await NotebookStore.open(root:url)
        var content=PageContent();content.textBlocks=[TextBlock(text:"old")]
        let created=Date(timeIntervalSince1970:1_000),renamed=Date(timeIntervalSince1970:2_000)
        let note=try await store!.createNote(title:"file_741904CD",contents:[content],now:created),id=note.note.id
        // The note is open in an editor while the index renames it.
        let session=EditorSession(store:store!,snapshot:note)
        try await store!.rename(noteID:id,title:"Besprechung",now:renamed)
        var notes=try await store!.listNotes();XCTAssertEqual(notes.map(\.title),["Besprechung"])
        XCTAssertEqual(notes[0].createdAt,created);XCTAssertEqual(notes[0].modifiedAt,renamed,"A new title is a change of the note")
        let found=try await store!.search(query:"Besprechung",scope:"notes"),gone=try await store!.search(query:"file_",scope:"notes")
        XCTAssertEqual(found.map(\.note.id),[id]);XCTAssertTrue(gone.isEmpty,"The search knows the note by its new title only")
        // The editor's next save neither fails as stale nor brings back the title it was opened with.
        var draft=content;draft.textBlocks[0].text="new";session.setDraft(draft,pageID:note.pages[0].id);try await session.flush()
        notes=try await store!.listNotes();XCTAssertEqual(notes.map(\.title),["Besprechung"]);XCTAssertEqual(session.snapshot.note.title,"Besprechung")
        let saved=try await store!.openPage(id:note.pages[0].id);XCTAssertEqual(saved.content.textBlocks.map(\.text),["new"])
        // The same title again is no change. A title has the limit it has at creation, and an empty one is allowed as there.
        try await store!.rename(noteID:id,title:"Besprechung",now:Date(timeIntervalSince1970:3_000))
        notes=try await store!.listNotes();XCTAssertNotEqual(notes[0].modifiedAt,Date(timeIntervalSince1970:3_000))
        do { try await store!.rename(noteID:id,title:String(repeating:"x",count:10_001));XCTFail("overlong title accepted") } catch { XCTAssertEqual(error as? NotebookError,.invalidModel) }
        do { try await store!.rename(noteID:UUID(),title:"Nobody");XCTFail("unknown note renamed") } catch { XCTAssertEqual(error as? NotebookError,.notFound) }
        try await store!.rename(noteID:id,title:"")
        // A note in the trash keeps the title it went there with.
        try await store!.trash(noteID:id)
        do { try await store!.rename(noteID:id,title:"Im Papierkorb");XCTFail("trashed note renamed") } catch { XCTAssertEqual(error as? NotebookError,.notFound) }
        try await store!.restore(noteID:id);try await store!.rename(noteID:id,title:"Protokoll")
        store=nil
        let reopened=try await NotebookStore.open(root:url)
        notes=try await reopened.listNotes();XCTAssertEqual(notes.map(\.title),["Protokoll"])
    }
    func testFailedMissingAssetCommitLeavesHeadAndOutboxUnchanged() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"A");let page=try await store.openPage(id:note.pageIDs[0])
        var content=page.content;content.drawingAssetHash=String(repeating:"a",count:64)
        do { _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content));XCTFail("missing asset accepted") } catch {}
        let unchanged=try await store.openPage(id:page.id);XCTAssertEqual(unchanged,page)
        let outbox=try await store.outbox();XCTAssertEqual(outbox.count,1)
    }
    func testMigrationRollbackRestoresConsistentSnapshot() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"Original");let backup=try await store.migrationBackup()
        _ = try await store.createNote(title:"After backup")
        try await store.rollbackMigrationBackup(at:backup)
        let notes=try await store.listNotes();XCTAssertEqual(notes,[note])
        let reopened=try await NotebookStore.open(root:url);let durable=try await reopened.listNotes();XCTAssertEqual(durable,[note])
    }
    func testCheckpointRetentionAndPageIdentity() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"A");var page=try await store.openPage(id:note.pageIDs[0])
        let other=try await store.insertPage(noteID:note.id,after:page.id)
        for index in 0..<25 { var content=page.content;content.textBlocks=[TextBlock(text:"\(index)")];_ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content));page=try await store.openPage(id:page.id) }
        let checkpoints=try await store.checkpoints(pageID:page.id);XCTAssertEqual(checkpoints.count,20)
        try await store.backdateRevisions(of:page.id)
        let aged=try await store.checkpoints(pageID:page.id);XCTAssertEqual(aged.map(\.id),checkpoints.map(\.id),"age hides nothing")
        let untouched=try await store.openPage(id:other.id);XCTAssertEqual(untouched,other)
    }

    func testBackgroundRepositoryConcurrentExpectedRevisionAndReopen() async throws {
        let url=root()
        // Construction must not require a MainActor hop; persistence owns its executor.
        let store=try await Task.detached { try await NotebookStore.open(root:url) }.value
        let note=try await store.createNote(title:"Concurrent")
        let first=try await store.openPage(id:note.pageIDs[0])
        let other=try await store.insertPage(noteID:note.id,after:first.id)
        let outcomes=await withTaskGroup(of:Bool.self,returning:[Bool].self) { group in
            for value in ["first candidate","second candidate"] {
                group.addTask {
                    var content=first.content;content.textBlocks=[TextBlock(text:value)]
                    do { _ = try await store.commit(.init(pageID:first.id,expectedRevisionID:first.currentRevisionID,content:content));return true }
                    catch NotebookError.revisionConflict { return false }
                    catch { XCTFail("Unexpected commit error: \(error)");return false }
                }
            }
            var result: [Bool] = [];for await outcome in group { result.append(outcome) };return result
        }
        XCTAssertEqual(outcomes.filter { $0 }.count,1)
        let untouched=try await store.openPage(id:other.id);XCTAssertEqual(untouched,other)
        let winner=try await store.openPage(id:first.id)
        let reopened=try await Task.detached { try await NotebookStore.open(root:url) }.value
        let durable=try await reopened.openPage(id:first.id);XCTAssertEqual(durable,winner)
    }

    private func rewriteBackup(_ url: URL, mutation: (inout [[String:Any]]) throws -> Void) throws {
        var envelope=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as! [String:Any]
        var rows=(envelope["records"] as! [[String:String]]).map { row -> [String:Any] in
            ["key":row["key"]!,"kind":row["kind"]!,"value":try! JSONSerialization.jsonObject(with:Data(base64Encoded:row["payload"]!)!)]
        }
        try mutation(&rows)
        envelope["records"]=try rows.map { row in ["key":row["key"] as! String,"kind":row["kind"] as! String,"payload":try JSONSerialization.data(withJSONObject:row["value"]!,options:[.sortedKeys,.fragmentsAllowed]).base64EncodedString()] }
        try JSONSerialization.data(withJSONObject:envelope,options:[.sortedKeys]).write(to:url)
    }
    func testDamagedRollbackGraphIsRejectedBeforeReplacingLibrary() async throws {
        let store=try await NotebookStore.open(root:root())
        let note=try await store.createNote(title:"Original");let page=try await store.openPage(id:note.pageIDs[0])
        let before=try await store.snapshot();let backup=try await store.migrationBackup()
        try rewriteBackup(backup) { rows in
            let i=rows.firstIndex { $0["kind"] as? String == "library" }!
            var value=rows[i]["value"] as! [String:Any];var notes=value["notes"] as! [[String:Any]]
            notes[0]["pageIDs"]=[page.currentRevisionID.uuidString];value["notes"]=notes;rows[i]["value"]=value
        }
        do { try await store.rollbackMigrationBackup(at:backup);XCTFail("revision ID admitted as a page") } catch {}
        let after=try await store.snapshot();XCTAssertEqual(after,before)
        let stillThere=try await store.openPage(id:page.id);XCTAssertEqual(stillThere,page)
    }
    func testExistingDatabaseMissingRootFailsWithoutWrites() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"Keep records")
        // An isolated Core Data coordinator damages only the root row, leaving real pages/revisions.
        let model=NSManagedObjectModel();let entity=NSEntityDescription();entity.name="Record";entity.managedObjectClassName="NSManagedObject"
        entity.properties=[("key",NSAttributeType.stringAttributeType),("kind",.stringAttributeType),("payload",.binaryDataAttributeType)].map { name,type in let a=NSAttributeDescription();a.name=name;a.attributeType=type;a.isOptional=false;return a };entity.uniquenessConstraints=[["key"]];model.entities=[entity]
        let coordinator=NSPersistentStoreCoordinator(managedObjectModel:model)
        let persistent=try coordinator.addPersistentStore(ofType:NSSQLiteStoreType,configurationName:nil,at:url.appendingPathComponent("metadata.sqlite"))
        let context=NSManagedObjectContext(concurrencyType:.mainQueueConcurrencyType);context.persistentStoreCoordinator=coordinator
        let request=NSFetchRequest<NSManagedObject>(entityName:"Record");request.predicate=NSPredicate(format:"key == %@","library")
        context.delete(try XCTUnwrap(context.fetch(request).first));try context.save()
        let countBefore=try context.count(for:NSFetchRequest<NSFetchRequestResult>(entityName:"Record"))
        do { _ = try await NotebookStore.open(root:url);XCTFail("missing root was bootstrapped") } catch {}
        context.reset();let countAfter=try context.count(for:NSFetchRequest<NSFetchRequestResult>(entityName:"Record"));XCTAssertEqual(countAfter,countBefore)
        XCTAssertTrue(try context.fetch(request).isEmpty)
        let pageRequest=NSFetchRequest<NSManagedObject>(entityName:"Record");pageRequest.predicate=NSPredicate(format:"key == %@",note.pageIDs[0].uuidString);XCTAssertEqual(try context.fetch(pageRequest).count,1)
        try coordinator.remove(persistent)
    }
    // With an account an older device may have cleaned the page away, so there it stays removed after 30 days.
    func testAPageRemovedLongAgoCanBeRestoredOnlyWithoutAnAccount() async throws {
        for bound in [false,true] {
            let store=try await NotebookStore.open(root:root()),note=try await store.createNote(title:"A")
            if bound {_ = try await store.bindAccountAfterConsent(fingerprint:String(repeating:"a",count:64),container:"iCloud.de.meetingbook.app",environment:"development",expected:store.syncScope(),engineID:UUID())}
            for undo in [false,true] {
                let page=try await store.insertPage(noteID:note.id,after:note.pageIDs[0])
                try await store.deletePage(id:page.id,expectedRevisionID:page.currentRevisionID);try await store.backdateRemoval(of:page.id)
                do {
                    if undo {
                        let open=try await store.openNote(id:note.id)
                        var edit=NoteEditTransaction(snapshot:open,changes:[.restore(pageID:page.id,after:note.pageIDs[0])])
                        edit.expectedRevisionIDs[page.id]=page.currentRevisionID
                        _ = try await store.commit(edit)
                    } else {_ = try await store.restoreDeletedPage(id:page.id)}
                    XCTAssertFalse(bound,"restored with an account")
                } catch {XCTAssertTrue(bound);XCTAssertEqual(error as? NotebookError,.expiredTrash)}
                let back=try await store.openNote(id:note.id);XCTAssertEqual(back.note.pageIDs.contains(page.id),!bound)
            }
        }
    }
    func testDestructiveCheckpointSurvivesOrdinaryAgeWindow() async throws {
        let store=try await NotebookStore.open(root:root());let note=try await store.createNote(title:"Recovery")
        var page=try await store.openPage(id:note.pageIDs[0]);var content=page.content;content.textBlocks=[TextBlock(text:"Protected original")]
        let original=try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:original.revision.id,content:PageContent(),reason:.clear))
        // More edits on the same day than the newest twenty hold: only the protection keeps the version before the clear.
        for index in 0..<25 {
            page=try await store.openPage(id:page.id);content=page.content;content.textBlocks=[TextBlock(text:"Later ordinary edit \(index)")]
            _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        }
        let checkpoints=try await store.checkpoints(pageID:page.id)
        XCTAssertEqual(checkpoints.first{$0.id==original.revision.id}?.content.textBlocks.first?.text,"Protected original")
    }
    func testGermanLocalizationIsCompiledIntoAppBundle() throws {
        let url=try XCTUnwrap(Bundle.main.url(forResource:"de",withExtension:"lproj"))
        let german=try XCTUnwrap(Bundle(url:url))
        XCTAssertEqual(german.localizedString(forKey:"Create note",value:nil,table:nil),"Notiz erstellen")
    }

    func testRollbackRejectsTypedOwnershipParentsOutboxTombstoneAndFonts() async throws {
        let store=try await NotebookStore.open(root:root());let a=try await store.createNote(title:"A"),b=try await store.createNote(title:"B")
        let pageA=try await store.openPage(id:a.pageIDs[0]),pageB=try await store.openPage(id:b.pageIDs[0])
        var content=pageA.content;content.textBlocks=[TextBlock(text:"Keep this")]
        _ = try await store.commit(.init(pageID:pageA.id,expectedRevisionID:pageA.currentRevisionID,content:content))
        let current=try await store.openPage(id:pageA.id);let before=try await store.snapshot()
        for corruption in 0..<8 {
            let backup=try await store.migrationBackup()
            try rewriteBackup(backup) { rows in
                switch corruption {
                case 0,1,7:
                    let i=rows.firstIndex { $0["kind"] as? String == "library" }!;var value=rows[i]["value"] as! [String:Any]
                    if corruption == 7 { var preferences=value["preferences"] as! [String:Any];preferences["version"]=3;value["preferences"]=preferences }
                    else { var notes=value["notes"] as! [[String:Any]];notes[1]["pageIDs"]=[pageA.id.uuidString];if corruption == 1 { notes[0]["pageIDs"]=[pageB.id.uuidString] };value["notes"]=notes }
                    rows[i]["value"]=value
                case 2,3:
                    let i=rows.firstIndex { $0["key"] as? String == current.currentRevisionID.uuidString }!;var value=rows[i]["value"] as! [String:Any]
                    value["parentRevisionIDs"]=[corruption == 2 ? pageB.currentRevisionID.uuidString : UUID().uuidString];rows[i]["value"]=value
                case 4:
                    let i=rows.firstIndex { $0["kind"] as? String == "outbox" }!;var value=rows[i]["value"] as! [String:Any];value["pageID"]=pageB.id.uuidString;value["revisionID"]=current.currentRevisionID.uuidString;rows[i]["value"]=value
                case 5:
                    rows.append(["key":"deleted-page-"+UUID().uuidString,"kind":"pageTombstone","value":0.0])
                default:
                    let i=rows.firstIndex { $0["key"] as? String == current.currentRevisionID.uuidString }!;var value=rows[i]["value"] as! [String:Any]
                    var invalid=current.content;invalid.textBlocks[0].fontVersionID=UUID()
                    let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];let data=try encoder.encode(invalid)
                    value["content"]=try JSONSerialization.jsonObject(with:data);value["contentHash"]=AssetStore.hash(data);rows[i]["value"]=value
                }
            }
            do { try await store.rollbackMigrationBackup(at:backup);XCTFail("accepted graph corruption \(corruption)") } catch {}
            let after=try await store.snapshot();XCTAssertEqual(after,before,"replaced original for corruption \(corruption)")
        }
    }
    func testDurableAssetFileAndDirectoryFailuresPropagate() async throws {
        for failDirectory in [false,true] {
            let assets=try AssetStore(root:root(),synchronize: { url,directory in
                if directory == failDirectory { throw POSIXError(.EIO) }
                try AssetStore.synchronize(url,directory)
            })
            let staged=try await assets.stage(data:Data("barrier failure".utf8))
            do { _ = try await assets.finalize(staged);XCTFail("durability error acknowledged") } catch { XCTAssertEqual(error as? POSIXError,POSIXError(.EIO)) }
            if failDirectory {
                // A renamed, readable file is still not a confirmed durable reference.
                let readable=try await assets.read(hash:staged.hash);XCTAssertFalse(readable.isEmpty)
                do { try await assets.ensureDurable(hash:staged.hash);XCTFail("directory error bypassed at commit boundary") } catch { XCTAssertEqual(error as? POSIXError,POSIXError(.EIO)) }
            }
        }
        XCTAssertThrowsError(try AssetStore.synchronize(root(),false))
    }

    func testConcurrentFontVersionCollisionAllowsOneSaveAndReopens() async throws {
        let url=root();let store=try await NotebookStore.open(root:url)
        let staged=try await store.assets.stage(data:Data("font metadata concurrency fixture".utf8))
        let hash=try await store.assets.finalize(staged)
        let version=FontVersion(assetHash:hash,postScriptName:"ConcurrentFixture")
        let projects=[FontProject(name:"A",versions:[version]),FontProject(name:"B",versions:[version])]
        let outcomes=await withTaskGroup(of:Bool.self,returning:[Bool].self) { group in
            for project in projects { group.addTask {
                do { try await store.saveFontProject(project);return true }
                catch NotebookError.invalidModel { return false }
                catch { XCTFail("Unexpected font save error: \(error)");return false }
            } }
            var result: [Bool]=[];for await outcome in group { result.append(outcome) };return result
        }
        XCTAssertEqual(outcomes.filter { $0 }.count,1)
        let saved=await store.fontProjects();XCTAssertEqual(saved.count,1)
        let reopened=try await NotebookStore.open(root:url)
        let durable=await reopened.fontProjects();XCTAssertEqual(durable,saved)
    }

}


extension StorageTests {
    func testNewNotePersistsExplicitEqualAuthorDates() async throws {
        let url=root(),store=try await NotebookStore.open(root:url)
        let note=try await store.createNote(title:"Dates")
        let json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(note)) as? [String:Any])
        XCTAssertNotNil(json["createdAt"])
        XCTAssertEqual(json["createdAt"] as? Double,json["modifiedAt"] as? Double)
        let reopened=try await NotebookStore.open(root:url),notes=try await reopened.listNotes()
        XCTAssertEqual(notes,[note])
    }
}


extension StorageTests {
    func testAuthorDatesTrackSemanticTransactionsAndNotNoopsOrFailures() async throws {
        let store=try await NotebookStore.open(root:root()),created=Date(timeIntervalSince1970:200),rolledBack=Date(timeIntervalSince1970:100)
        let note=try await store.createNote(title:"Dates",contents:[PageContent()],now:created)
        XCTAssertEqual(note.note.createdAt,created);XCTAssertEqual(note.note.modifiedAt,created)
        var page=note.pages[0]
        let unchanged=try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:page.content),now:rolledBack)
        XCTAssertEqual(unchanged.revision.id,page.currentRevisionID)
        try await store.setBookmark(pageID:page.id,value:true)
        var preferences=await store.preferences();preferences.lastPageID=page.id;try await store.savePreferences(preferences)
        let unmodified=try await store.openNote(id:note.note.id);XCTAssertEqual(unmodified.note.modifiedAt,created)
        var content=page.content;content.style.ink="red"
        _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content),now:rolledBack)
        let edited=try await store.openNote(id:note.note.id);XCTAssertEqual(edited.note.createdAt,created);XCTAssertEqual(edited.note.modifiedAt,rolledBack)
        do {_ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content),now:Date(timeIntervalSince1970:999));XCTFail("stale")} catch {XCTAssertEqual(error as? NotebookError,.revisionConflict)}
        let failed=try await store.openNote(id:note.note.id);XCTAssertEqual(failed.note,edited.note)
        page=edited.pages[0]
        let second=try await store.insertPage(noteID:note.note.id,after:page.id,now:Date(timeIntervalSince1970:300))
        let inserted=try await store.openNote(id:note.note.id);XCTAssertEqual(inserted.note.modifiedAt,Date(timeIntervalSince1970:300))
        try await store.deletePage(id:second.id,expectedRevisionID:second.currentRevisionID,now:Date(timeIntervalSince1970:400))
        try await store.deletePage(id:second.id,expectedRevisionID:second.currentRevisionID,now:Date(timeIntervalSince1970:999))
        let deleted=try await store.openNote(id:note.note.id);XCTAssertEqual(deleted.note.modifiedAt,Date(timeIntervalSince1970:400))
        _ = try await store.restoreDeletedPage(id:second.id,now:Date(timeIntervalSince1970:500))
        let restored=try await store.openNote(id:note.note.id);XCTAssertEqual(restored.note.modifiedAt,Date(timeIntervalSince1970:500))
        // Trash retention uses a current date while modification ordering is informational.
        let trashDate=Date();try await store.trash(noteID:note.note.id,now:trashDate)
        try await store.trash(noteID:note.note.id,now:Date(timeIntervalSince1970:999))
        let trashed=try await store.listNotes(includeDeleted:true);XCTAssertEqual(trashed[0].modifiedAt,trashDate)
        try await store.restore(noteID:note.note.id,now:rolledBack)
        try await store.restore(noteID:note.note.id,now:created)
        let final=try await store.openNote(id:note.note.id);XCTAssertEqual(final.note.modifiedAt,rolledBack);XCTAssertEqual(final.note.createdAt,created)
    }
}


extension StorageTests {
    func testRetentionAndMigrationPreserveExpiredNoteDates() async throws {
        let store=try await NotebookStore.open(root:root()),now=Date()
        let note=try await store.createNote(title:"Expired",now:now.addingTimeInterval(-100))
        try await store.trash(noteID:note.id,now:now)
        let before=try await store.listNotes(includeDeleted:true)
        _ = try await store.collectRetention(now:now.addingTimeInterval(31*86400))
        let expired=try await store.records("expiredNote").map{try JSONDecoder().decode(Note.self,from:$0)}
        XCTAssertEqual(expired,before)
        let capture=try await store.captureBackup(),graph=try NotebookStore.validateGraph(NotebookStore.importedRows(capture.files))
        XCTAssertEqual(graph.library.version,4)
        await store.assets.releasePin(capture.pin)
        let backup=try await store.migrationBackup();try await store.rollbackMigrationBackup(at:backup)
        let restored=try await store.records("expiredNote").map{try JSONDecoder().decode(Note.self,from:$0)};XCTAssertEqual(restored,expired)
    }
}

extension StorageTests {
    func testCanonicalEquivalentScalarEditIsNotANoopAndExactRepeatIs() async throws {
        let url=root(),store=try await NotebookStore.open(root:url)
        var original=PageContent();original.textBlocks=[TextBlock(text:"\u{e9}")]
        let note=try await store.createNote(title:"Scalar",contents:[original],now:Date(timeIntervalSince1970:10))
        let page=note.pages[0];var edited=original;edited.textBlocks[0].text="e\u{301}"
        let receipt=try await store.commit(PageEditTransaction(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:edited),now:Date(timeIntervalSince1970:20))
        XCTAssertNotEqual(receipt.revision.id,page.currentRevisionID)
        let reopened=try await NotebookStore.open(root:url),saved=try await reopened.openNote(id:note.note.id)
        XCTAssertEqual(saved.pages[0].content.textBlocks[0].text.unicodeScalars.map(\.value),[101,769])
        XCTAssertEqual(saved.note.modifiedAt,Date(timeIntervalSince1970:20))
        let noop=try await reopened.commit(PageEditTransaction(pageID:page.id,expectedRevisionID:saved.pages[0].currentRevisionID,content:edited),now:Date(timeIntervalSince1970:30))
        XCTAssertEqual(noop.revision.id,saved.pages[0].currentRevisionID)
        let unchanged=try await reopened.openNote(id:note.note.id);XCTAssertEqual(unchanged.note.modifiedAt,saved.note.modifiedAt)
    }
}

extension StorageTests {
    func testTransactionRecordLookupTracksBulkMutationAndRollback() async throws {
        let url=root(),store=try await NotebookStore.open(root:url)
        _ = try await store.createNote(title:"Preserved")
        let before=try await store.snapshot()
        let observations=try await store.exerciseTransactionRecordLookup()
        XCTAssertTrue(observations.allSatisfy{$0})
        let after=try await store.snapshot();XCTAssertEqual(after,before)
        let rows=try await store.rawRowsForAcceptance()
        do {try await store.rejectDuplicateReplacement(rows+[rows[0]]);XCTFail("Duplicate replacement accepted")} catch {}
        let afterDuplicate=try await store.snapshot();XCTAssertEqual(afterDuplicate,before)
        _ = try await store.createNote(title:"After rollback")
        let other=try await NotebookStore.open(root:url),notes=try await other.listNotes()
        XCTAssertEqual(notes.map(\.title),["Preserved","After rollback"])
    }
}
extension NotebookStore {
    func backdateRemoval(of id: UUID) throws { try transaction { try put(Date().addingTimeInterval(-31*86400),key:"deleted-page-"+id.uuidString,kind:"pageTombstone") } }
    func backdateRevisions(of pageID: UUID) throws {
        try transaction(journalChanges:false) {
            for old in try records("revision").map({try decoder.decode(PageRevision.self,from:$0)}) where old.pageID==pageID {
                try put(PageRevision(id:old.id,pageID:old.pageID,parentRevisionIDs:old.parentRevisionIDs,deviceID:old.deviceID,sequence:old.sequence,createdAt:old.createdAt.addingTimeInterval(-40*86400),contentHash:old.contentHash,content:old.content,reason:old.reason),key:old.id.uuidString,kind:"revision")
            }
        }
    }
    func exerciseTransactionRecordLookup() throws -> [Bool] {
        let context=self.context,rows=try context.performAndWait{try Self.rows(context:context)}
        var observations:[Bool]=[]
        do {try transaction(journalChanges:false) {
            observations.append(try record("probe")==nil)
            try put("first",key:"probe",kind:"outbox")
            observations.append(try get("probe",as:String.self)=="first")
            let first=try encoder.encode("first"),second=try encoder.encode("second")
            try put("second",key:"probe",kind:"page")
            observations.append(try !records("outbox").contains(first) && records("page").contains(second))
            try removeRecord("probe");observations.append(try record("probe")==nil)
            observations.append(try !records("page").contains(second))
            try putRemoteBytes(first,key:"probe",kind:"outbox")
            observations.append(try record("probe")==first)
            try replaceRows(rows)
            observations.append(try record("probe")==nil && record("library") != nil)
            try putRemoteBytes(second,key:"probe",kind:"revision")
            observations.append(try record("probe")==second)
            throw NotebookError.invalidAsset
        }} catch NotebookError.invalidAsset {}
        return observations
    }
    func rejectDuplicateReplacement(_ rows:[RecordRow]) throws {try transaction(journalChanges:false){try replaceRows(rows)}}
}

extension StorageTests {
    func testCheckpointRefreshesSharedRootBeforeCaptureAndRollback() async throws {
        let url=root(),first=try await NotebookStore.open(root:url)
        _ = try await first.createNote(title:"First")
        let second=try await NotebookStore.open(root:url)
        _ = try await second.createNote(title:"Other actor")
        let backup=try await first.migrationBackup()
        let graph=try NotebookStore.validateGraph(NotebookStore.readMigrationEnvelope(at:backup))
        XCTAssertEqual(graph.library.notes.map(\.title),["First","Other actor"])
        _ = try await second.createNote(title:"Later")
        try await first.rollbackMigrationBackup(at:backup)
        let notes=try await second.listNotes();XCTAssertEqual(notes.map(\.title),["First","Other actor"])
    }
}

extension StorageTests {
    func testDamagedImageFileLeavesTheLibraryReadable() async throws {
        let url=root()
        var store: NotebookStore?=try await NotebookStore.open(root:url)
        let picture=try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:400,height:300)).image {UIColor.red.setFill();$0.fill(CGRect(x:0,y:0,width:400,height:300))}.pngData())
        let imported=try await ImageImportService(assets:store!.assets).importData(picture)
        var image=ImageElement(frame:.init(x:100,y:300,width:200,height:150),assetHash:imported.assetHash,altText:"Foto");image.previewAssetHash=imported.previewAssetHash
        var sketch=PKDrawing();sketch.strokes=[PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:[CGPoint(x:10,y:10),CGPoint(x:90,y:40)].map {PKStrokePoint(location:$0,timeOffset:0,size:CGSize(width:4,height:4),opacity:1,force:1,azimuth:0,altitude:.pi/2)},creationDate:Date(timeIntervalSince1970:0)))]
        let drawing=try await store!.assets.finalize(try await store!.assets.stage(data:sketch.dataRepresentation()))
        var content=PageContent();content.version=2;content.textBlocks=[TextBlock(text:"bleibt lesbar")];content.images=[image];content.drawingAssetHash=drawing
        let note=try await store!.createNote(title:"Mit Bild",contents:[content])
        let hashes=Set([imported.assetHash,imported.previewAssetHash,drawing])
        // A backup from before the damage.
        let before=try await store!.captureBackup(drafts:[])
        let backup=try await NotebookPackage(root:url.appendingPathComponent("packages")).create(capture:before,assets:store!.assets)
        store=nil
        for hash in hashes { try Data("flash error".utf8).write(to:url.appendingPathComponent("assets").appendingPathComponent(String(hash.prefix(2))).appendingPathComponent(hash+".blob")) }

        // One broken file used to end in the recovery screen with no note readable.
        let reopened=try await NotebookStore.open(root:url)
        let damaged=await reopened.damagedAssets;XCTAssertEqual(damaged,hashes)
        let page=try await reopened.openPage(id:note.pages[0].id)
        XCTAssertEqual(page.content.textBlocks.first?.text,"bleibt lesbar")
        // The page still renders; the lost image leaves a marked gap.
        let resources=try await PageRenderer.resources(for:page.content,store:reopened)
        XCTAssertNil(resources.images[imported.assetHash]);XCTAssertNoThrow(try PageRenderer.image(page.content,resources:resources))
        XCTAssertTrue(resources.lostDrawing);XCTAssertTrue(resources.drawing.strokes.isEmpty)
        // Writing on that page still saves, structural work goes on, and a reference to a file that never existed is still refused.
        var edited=page.content;edited.textBlocks[0].text="bleibt lesbar und schreibbar"
        _ = try await reopened.commit(PageEditTransaction(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:edited))
        try await reopened.setBookmark(pageID:page.id,value:true)
        var bad=PageContent();bad.images=[ImageElement(frame:.init(x:0,y:0,width:10,height:10),assetHash:String(repeating:"b",count:64),altText:"")]
        do { _ = try await reopened.createNote(title:"Kaputt",contents:[bad]);XCTFail("missing new asset accepted") } catch {}
        let capture=try await reopened.captureBackup(drafts:[])
        do { _ = try await NotebookPackage(root:url.appendingPathComponent("packages")).create(capture:capture,assets:reopened.assets);XCTFail("a backup must not silently leave a damaged file out") } catch {}
        // Merging the earlier backup brings the files back, although the library could not write its own safety copy before.
        let service=RestoreService(store:reopened,root:url.appendingPathComponent("imports"))
        try await service.restore(try await service.inspectImport(url:backup),policy:.merge)
        let healed=await reopened.damagedAssets;XCTAssertTrue(healed.isEmpty)
        let again=try await PageRenderer.resources(for:edited,store:reopened)
        XCTAssertNotNil(again.images[imported.assetHash]);XCTAssertFalse(again.lostDrawing);XCTAssertEqual(again.drawing.strokes.count,1)
        let whole=try await reopened.captureBackup(drafts:[])
        _ = try await NotebookPackage(root:url.appendingPathComponent("packages")).create(capture:whole,assets:reopened.assets)
    }
}

extension StorageTests {
    func testPageHistoryKeepsAnEarlierDayBehindALongSession() {
        var berlin=Calendar(identifier:.gregorian);berlin.timeZone=TimeZone(identifier:"Europe/Berlin")!
        let tuesday=berlin.date(from:DateComponents(year:2026,month:11,day:10,hour:12))!,monday=tuesday.addingTimeInterval(-86400)
        // Newest first: thirty autosaves of a long Tuesday session, behind them three states of Monday.
        let states=(0..<30).reversed().map {("Dienstag \($0)",tuesday.addingTimeInterval(Double($0)*60))}+(0..<3).reversed().map {("Montag \($0)",monday.addingTimeInterval(Double($0)*60))}
        let texts=NotebookStore.reachable(states,calendar:berlin) {$0.1}.map(\.0)
        XCTAssertEqual(texts.count,21);XCTAssertEqual(texts.first,"Dienstag 29");XCTAssertEqual(texts[19],"Dienstag 10");XCTAssertEqual(texts.last,"Montag 2")
        XCTAssertEqual(NotebookStore.reachable(Array(states.prefix(5)),calendar:berlin) {$0.1}.count,5)
    }
    func testAFailedOrdinaryImportNamesTheSwitchForLargeBackups() {
        let named=TransferError.naming(NotebookError.unsupportedVersion,large:false)
        XCTAssertEqual(named as? TransferError,.largeBackupSwitch(NotebookError.unsupportedVersion.localizedDescription))
        // The reason stays readable; the switch is named after it.
        XCTAssertTrue(named.localizedDescription.hasPrefix(NotebookError.unsupportedVersion.localizedDescription))
        XCTAssertNotNil(TransferError.naming(NotebookError.invalidAsset,large:false) as? TransferError)
        XCTAssertEqual(TransferError.naming(NotebookError.unsupportedVersion,large:true) as? NotebookError,.unsupportedVersion)
        XCTAssertEqual(TransferError.naming(NotebookError.hashMismatch,large:false) as? NotebookError,.hashMismatch)
        let german=Bundle(path:Bundle.main.path(forResource:"de",ofType:"lproj")!)!
        let key="If it is a large backup of your own, turn on “Allow large MeetingBook backups” and inspect it again."
        XCTAssertTrue(german.localizedString(forKey:key,value:key,table:nil).contains("Große MeetingBook-Sicherungen zulassen"))
    }
}

extension StorageTests {
    func testADamagedPreviewFallsBackToTheOriginalPicture() async throws {
        let url=root()
        var store: NotebookStore?=try await NotebookStore.open(root:url)
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let picture=try XCTUnwrap(UIGraphicsImageRenderer(size:CGSize(width:6000,height:400),format:format).image {UIColor.blue.setFill();$0.fill(CGRect(x:0,y:0,width:6000,height:400))}.pngData())
        let imported=try await ImageImportService(assets:store!.assets).importData(picture)
        try XCTSkipIf(imported.assetHash == imported.previewAssetHash,"this picture got no separate preview")
        var image=ImageElement(frame:.init(x:56,y:300,width:600,height:40),assetHash:imported.assetHash,altText:"");image.previewAssetHash=imported.previewAssetHash
        var content=PageContent();content.version=2;content.images=[image]
        let note=try await store!.createNote(title:"Vorschau",contents:[content])
        store=nil
        try Data("flash error".utf8).write(to:url.appendingPathComponent("assets").appendingPathComponent(String(imported.previewAssetHash.prefix(2))).appendingPathComponent(imported.previewAssetHash+".blob"))
        let reopened=try await NotebookStore.open(root:url)
        let damaged=await reopened.damagedAssets;XCTAssertEqual(damaged,[imported.previewAssetHash])
        let page=try await reopened.openPage(id:note.pages[0].id)
        let resources=try await PageRenderer.resources(for:page.content,store:reopened)
        XCTAssertNotNil(resources.images[imported.assetHash]);XCTAssertTrue(resources.lostImages.isEmpty)
    }
}

extension StorageTests {
    // On a locked device every protected file is unreadable for a while. That must fail as before and never count as damage.
    func testAFileThatCannotBeReadNowIsNotTakenForDamage() async throws {
        let url=root()
        var store: NotebookStore?=try await NotebookStore.open(root:url)
        let hash=try await store!.assets.finalize(try await store!.assets.stage(data:PKDrawing().dataRepresentation()))
        var content=PageContent();content.version=2;content.drawingAssetHash=hash
        let note=try await store!.createNote(title:"Gesperrt",contents:[content])
        let file=url.appendingPathComponent("assets").appendingPathComponent(String(hash.prefix(2))).appendingPathComponent(hash+".blob")
        try FileManager.default.setAttributes([.posixPermissions:0o000],ofItemAtPath:file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path) }
        // A structural change while the file is unreadable fails, and nothing is marked as lost.
        do { try await store!.setBookmark(pageID:note.pages[0].id,value:true);XCTFail("an unreadable file passed for intact or damaged") } catch {}
        let during=await store!.damagedAssets;XCTAssertTrue(during.isEmpty)
        store=nil
        do { _ = try await NotebookStore.open(root:url);XCTFail("opened although a file could not be read") } catch { XCTAssertNotEqual(error as? NotebookError,.hashMismatch) }
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        let reopened=try await NotebookStore.open(root:url)
        let after=await reopened.damagedAssets;XCTAssertTrue(after.isEmpty)
    }
}


extension StorageTests {
    // The app can be ended on its very first start after Core Data has created the database and before the library is saved.
    func testAFirstStartThatEndedEarlyOpensAsANewNotebook() async throws {
        let url=root()
        var store: NotebookStore?=try await NotebookStore.open(root:url);store=nil
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.appendingPathComponent("metadata.sqlite").path,&database),SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database,"DELETE FROM ZRECORD",nil,nil,nil),SQLITE_OK);sqlite3_close(database)
        let reopened=try await NotebookStore.open(root:url)
        let note=try await reopened.createNote(title:"Erste Notiz",contents:[PageContent()])
        store=try await NotebookStore.open(root:url)
        let notes=await store!.library.notes.map(\.id);XCTAssertEqual(notes,[note.note.id])
    }
    func testStagedFilesNobodyFinishedAreClearedAfterADay() throws {
        let assets=root().appendingPathComponent("assets"),staging=assets.appendingPathComponent("staging")
        _=try AssetStore(root:assets)
        let old=staging.appendingPathComponent(UUID().uuidString),fresh=staging.appendingPathComponent(UUID().uuidString)
        try Data("abandoned".utf8).write(to:old);try Data("in flight".utf8).write(to:fresh)
        try FileManager.default.setAttributes([.modificationDate:Date.now.addingTimeInterval(-90_000)],ofItemAtPath:old.path)
        _=try AssetStore(root:assets)
        XCTAssertFalse(FileManager.default.fileExists(atPath:old.path));XCTAssertTrue(FileManager.default.fileExists(atPath:fresh.path))
    }
}

extension StorageTests {
    func testASafetyBackupFromTheListCanBeRemoved() async throws {
        let url=root(),store=try await NotebookStore.open(root:url)
        _=try await store.createNote(title:"Vor dem Ersetzen",contents:[PageContent()])
        let safety=try await store.prepareTransferDirectories().safety
        _=try await NotebookPackage(root:safety).create(store:store)
        let listed=try await store.safetyPackages();XCTAssertEqual(listed.count,1)
        try await NotebookPackage(root:safety).remove(listed[0].url)
        let left=try await store.safetyPackages();XCTAssertTrue(left.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:safety.path),[])
    }
}

/// The shelf of books. Every test builds its own shelf in a temporary folder with its own defaults; the real paths and keys stay untouched.
extension StorageTests {
    private func shelfDefaults() throws -> UserDefaults {
        let name=UUID().uuidString;addTeardownBlock {UserDefaults().removePersistentDomain(forName:name)}
        return try XCTUnwrap(UserDefaults(suiteName:name))
    }
    private func shelf(_ base:URL,_ defaults:UserDefaults) -> BookShelf {
        BookShelf(directory:base.appendingPathComponent("Books"),defaults:defaults,legacy:(base.appendingPathComponent("NotebookLibrary"),base.appendingPathComponent("BookCover")))
    }
    private func entries(_ base:URL) throws -> [BookShelf.Entry] {try JSONDecoder().decode(BookShelf.Index.self,from:Data(contentsOf:base.appendingPathComponent("Books/shelf.json"))).books}
    func testShelfWithoutReadableIndexShowsOnlyFirstBook() async throws {
        let manager=FileManager.default
        for bytes in [nil,Data(#"{"version":1,"next":2,"books":[]}"#.utf8),Data("garbage".utf8),Data(#"{"version":2,"next":3,"books":[]}"#.utf8),Data()] {
            let base=root(),books=base.appendingPathComponent("Books"),index=books.appendingPathComponent("shelf.json"),stray=books.appendingPathComponent(UUID().uuidString.lowercased())
            try manager.createDirectory(at:stray,withIntermediateDirectories:true)
            // Empty bytes stand for an index that exists but cannot be read at all.
            if let bytes {if bytes.isEmpty {try manager.createDirectory(at:index,withIntermediateDirectories:true)} else {try bytes.write(to:index)}}
            let shelf=shelf(base,try shelfDefaults()),broken=bytes.map {!$0.starts(with:Data(#"{"version":1"#.utf8))} ?? false
            XCTAssertEqual(shelf.ids,[nil]);XCTAssertEqual(shelf.unreadable,broken)
            if broken {
                do {_=try await shelf.create();XCTFail("created on an unreadable shelf")} catch {XCTAssertEqual(error.localizedDescription,BookShelfError.unreadable.localizedDescription)}
                XCTAssertThrowsError(try shelf.remove(UUID()))
                if !bytes!.isEmpty {XCTAssertEqual(try Data(contentsOf:index),bytes,"A newer or damaged index is never overwritten")}
                XCTAssertTrue(manager.fileExists(atPath:stray.path),"Nothing is swept while the index cannot be read")
                XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath:books.path)),[stray.lastPathComponent,"shelf.json"])
            } else {XCTAssertFalse(manager.fileExists(atPath:stray.path),"A folder without entry or marker is a cut-off create")}
        }
    }
    func testShelfCreateWritesStoreCoverAndNumbersTitles() async throws {
        let base=root(),defaults=try shelfDefaults(),shelf=shelf(base,defaults)
        let first=try await shelf.create(),second=try await shelf.create()
        XCTAssertEqual(shelf.ids,[nil,first,second]);XCTAssertNil(shelf.active,"The caller switches, not create")
        for (id,number) in [(first,2),(second,3)] {
            let folder=shelf.folder(id)
            XCTAssertEqual(folder.lastPathComponent,id.uuidString.lowercased())
            for file in ["Library/metadata.sqlite","Cover/cover.json","settings.json","listed"] {XCTAssertTrue(FileManager.default.fileExists(atPath:folder.appendingPathComponent(file).path),file)}
            XCTAssertEqual(shelf.cover(id).snapshot.configuration.title,String(localized:"Book \(number)"))
            XCTAssertFalse(shelf.model(id).allowsCloud)
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath:base.appendingPathComponent("Books").path)),Set([first,second].map {$0.uuidString.lowercased()}+["shelf.json"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath:base.appendingPathComponent("NotebookLibrary").path),"Creating a book never opens book 1")
        let reopened=self.shelf(base,defaults)
        XCTAssertEqual(reopened.ids,[nil,first,second]);XCTAssertNil(reopened.active)
        let cover=reopened.cover(second);await cover.load();XCTAssertEqual(cover.snapshot.configuration.title,String(localized:"Book \(3)"))
        XCTAssertNil(defaults.string(forKey:"book"),"Only a switch writes the book shown last")
        let third=try await reopened.create();XCTAssertEqual(reopened.cover(third).snapshot.configuration.title,String(localized:"Book \(4)"))
    }
    func testShelfCreateAndRemoveRefuseWhileACreateRuns() async throws {
        let base=root(),shelf=shelf(base,try shelfDefaults()),existing=try await shelf.create()
        let running=Task {try await shelf.create()}
        while !shelf.busy && shelf.ids.count<3 {await Task.yield()}
        XCTAssertTrue(shelf.busy)
        do {_=try await shelf.create();XCTFail("a second create ran beside the first")} catch {XCTAssertNotNil(error as? EditorOperationError)}
        XCTAssertThrowsError(try shelf.remove(existing))
        let made=try await running.value
        XCTAssertEqual(shelf.ids,[nil,existing,made]);XCTAssertEqual(try entries(base).map(\.id),[existing,made])
    }
    func testShelfLaunchSettlesEveryCutOffCreateAndRemove() async throws {
        let base=root(),defaults=try shelfDefaults(),books=base.appendingPathComponent("Books"),manager=FileManager.default
        let setup=shelf(base,defaults)
        let kept=try await setup.create(),lost=try await setup.create(),marked=try await setup.create(),moved=try await setup.create(),gone=try await setup.create()
        // Creates cut off after the folder was made, and after the store and the cover were written.
        let early=UUID(),half=UUID()
        try manager.createDirectory(at:setup.folder(early),withIntermediateDirectories:true)
        _ = try await NotebookStore.open(root:setup.folder(half).appendingPathComponent("Library"))
        try manager.createDirectory(at:setup.folder(half).appendingPathComponent("Cover"),withIntermediateDirectories:true)
        // kept: cut off after its entry, before its marker. lost: whole, but its entry went missing. marked: removed. moved: removed, folder already in the trash. gone: listed, folder vanished.
        try manager.removeItem(at:setup.folder(kept).appendingPathComponent("listed"))
        try manager.removeItem(at:setup.folder(gone))
        var index=try JSONDecoder().decode(BookShelf.Index.self,from:Data(contentsOf:books.appendingPathComponent("shelf.json")))
        index.books.removeAll {$0.id==lost}
        for i in index.books.indices where [marked,moved].contains(index.books[i].id) {index.books[i].removed=1_000}
        try JSONEncoder().encode(index).write(to:books.appendingPathComponent("shelf.json"))
        try manager.createDirectory(at:books.appendingPathComponent("Trash"),withIntermediateDirectories:true)
        // Stamped now: the purge that starts with the shelf deletes anything older than 30 days.
        let launch=Int(Date().timeIntervalSince1970),movedName="\(launch)-"+moved.uuidString.lowercased()
        try manager.moveItem(at:setup.folder(moved),to:books.appendingPathComponent("Trash/"+movedName))
        try Data().write(to:books.appendingPathComponent("shelf-"+UUID().uuidString.lowercased()+".tmp"))
        let shelf=self.shelf(base,defaults)
        XCTAssertEqual(shelf.ids,[nil,kept,gone,lost])
        XCTAssertEqual(try entries(base).map(\.id),[kept,gone,lost]);XCTAssertTrue(try entries(base).allSatisfy {$0.removed == nil})
        let trash=Set(try manager.contentsOfDirectory(atPath:books.appendingPathComponent("Trash").path))
        XCTAssertTrue(trash.contains(movedName))
        // Stamped with the move, not the removal: a book removed long ago still gets its 30 days in the trash.
        for id in [marked,early,half] {XCTAssertTrue(trash.contains {$0.hasSuffix("-"+id.uuidString.lowercased()) && Int($0.prefix {$0.isNumber}) ?? 0 >= launch-60},"\(id)")}
        XCTAssertEqual(trash.count,4)
        XCTAssertTrue(manager.fileExists(atPath:shelf.folder(lost).appendingPathComponent("Library/metadata.sqlite").path),"A whole book whose entry was lost is never moved")
        XCTAssertTrue(manager.fileExists(atPath:shelf.folder(kept).appendingPathComponent("Library/metadata.sqlite").path))
        XCTAssertTrue(manager.fileExists(atPath:shelf.folder(kept).appendingPathComponent("listed").path),"A listed book without its marker gets it back, so a lost entry later cannot send it to the trash")
        XCTAssertFalse(try manager.contentsOfDirectory(atPath:books.path).contains {$0.hasSuffix(".tmp")})
        let missing=shelf.model(gone);await missing.open()
        XCTAssertTrue(missing.openFailed);XCTAssertFalse(manager.fileExists(atPath:shelf.folder(gone).path),"A listed book whose folder is gone is not made anew")
    }
    func testShelfReadAgainAtUnlockShowsTheBookShownLast() async throws {
        let base=root(),defaults=try shelfDefaults(),books=base.appendingPathComponent("Books"),index=books.appendingPathComponent("shelf.json"),manager=FileManager.default
        let id=try await self.shelf(base,defaults).create();let good=try Data(contentsOf:index)
        defaults.set(id.uuidString.lowercased(),forKey:"book")
        // A directory in its place stands for an index that cannot be read before the first unlock.
        try manager.removeItem(at:index);try manager.createDirectory(at:index,withIntermediateDirectories:true)
        let shelf=shelf(base,defaults)
        XCTAssertTrue(shelf.unreadable);XCTAssertEqual(shelf.ids,[nil]);XCTAssertNil(shelf.active)
        try manager.removeItem(at:index);try good.write(to:index)
        shelf.reloadIndexIfUnreadable(showsLast:false)
        XCTAssertFalse(shelf.unreadable);XCTAssertEqual(shelf.ids,[nil,id]);XCTAssertNil(shelf.active,"Nothing is swapped under work that a rebuild would drop")
        try manager.removeItem(at:index);try manager.createDirectory(at:index,withIntermediateDirectories:true)
        let locked=self.shelf(base,defaults);try manager.removeItem(at:index);try good.write(to:index)
        locked.reloadIndexIfUnreadable(showsLast:true)
        XCTAssertEqual(locked.ids,[nil,id]);XCTAssertEqual(locked.active,id)
        XCTAssertEqual(BookShelf.current?.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path),true,"The app's own shelf never settles the real Books folder during unit tests")
    }
    func testShelfPurgesOnlyTrashOlderThanThirtyDays() throws {
        let trash=root(),now=Date(),manager=FileManager.default,seconds=Int(now.timeIntervalSince1970)
        let old="\(seconds-31*86400)-"+UUID().uuidString.lowercased(),young="\(seconds-29*86400)-"+UUID().uuidString.lowercased()
        for name in [old,young,"keep-me"] {try manager.createDirectory(at:trash.appendingPathComponent(name),withIntermediateDirectories:true)}
        BookShelf.purge(trash,now:now)
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath:trash.path)),[young,"keep-me"])
    }
    func testShelfRemoveMarksEntryShowsPreviousBookAndTrashesAtNextLaunch() async throws {
        let base=root(),defaults=try shelfDefaults(),shelf=shelf(base,defaults)
        let first=try await shelf.create(),id=try await shelf.create();shelf.select(id)
        XCTAssertEqual(shelf.active,id);XCTAssertEqual(defaults.string(forKey:"book"),id.uuidString.lowercased())
        try shelf.remove(id)
        XCTAssertEqual(shelf.active,first);XCTAssertEqual(shelf.ids,[nil,first])
        XCTAssertEqual(try entries(base).map(\.id),[first,id]);let removed=try XCTUnwrap(try entries(base).last?.removed)
        XCTAssertTrue(FileManager.default.fileExists(atPath:shelf.folder(id).path),"The folder stays where it is for the rest of the session")
        XCTAssertThrowsError(try shelf.remove(id))
        try shelf.remove(first);XCTAssertNil(shelf.active);XCTAssertNil(defaults.string(forKey:"book"))
        let next=self.shelf(base,defaults)
        XCTAssertEqual(next.ids,[nil]);XCTAssertEqual(try entries(base),[])
        XCTAssertFalse(FileManager.default.fileExists(atPath:shelf.folder(id).path))
        let trashed=try XCTUnwrap(try FileManager.default.contentsOfDirectory(atPath:base.appendingPathComponent("Books/Trash").path).first {$0.hasSuffix("-"+id.uuidString.lowercased())})
        XCTAssertGreaterThanOrEqual(Int(trashed.prefix {$0.isNumber}) ?? 0,Int(removed))
    }
    func testShelfPaperAndRulingFollowTheShownBookAndLeaveGlobalKeysAlone() async throws {
        let base=root(),defaults=try shelfDefaults();defaults.set("cream",forKey:"paper");defaults.set("grid",forKey:"ruling")
        let shelf=shelf(base,defaults),previous=BookShelf.current
        BookShelf.current=shelf;defer {BookShelf.current=previous}
        let id=try await shelf.create();shelf.select(id)
        XCTAssertEqual(shelf.settings,BookSettings(paper:"cream",ruling:"grid"),"A new book starts with the shown book's paper and ruling")
        var rose=PageContent();rose.version=2;rose.style.paper="rose"
        XCTAssertEqual(PageRenderer.paper(of:rose),"cream")
        BookShelf.setRuling("dots")
        XCTAssertEqual(BookShelf.ruling,"dots");XCTAssertEqual(defaults.string(forKey:"ruling"),"grid")
        defaults.set("ivory",forKey:"paper");XCTAssertEqual(PageRenderer.paper(of:rose),"cream","Book 2 no longer follows book 1")
        shelf.select(nil)
        XCTAssertEqual(BookShelf.ruling,"grid");XCTAssertEqual(PageRenderer.paper(of:rose),"ivory","Book 1 reads its keys live")
        defaults.removeObject(forKey:"paper");XCTAssertEqual(PageRenderer.paper(of:rose),"rose")
        BookShelf.setRuling("lined");XCTAssertEqual(defaults.string(forKey:"ruling"),"lined")
        let relaunched=self.shelf(base,defaults);relaunched.select(id);XCTAssertEqual(relaunched.shown.ruling,"dots")
    }
    // The widgets are gone since Build 36. What they were given, with consent the words or a picture of a page, must not stay on the device.
    func testWhatTheWidgetsWereGivenIsRemovedAndNothingElse() throws {
        let group=root(),folder=group.appendingPathComponent("WidgetData"),other=group.appendingPathComponent("Library/kept.plist"),manager=FileManager.default
        try manager.createDirectory(at:folder,withIntermediateDirectories:true);try manager.createDirectory(at:other.deletingLastPathComponent(),withIntermediateDirectories:true)
        for file in [folder.appendingPathComponent("WidgetSnapshot-v1.json"),folder.appendingPathComponent("page.jpg"),other] {try Data("x".utf8).write(to:file)}
        let defaults=try shelfDefaults(),keys=["widgetPagePreview","widgetRevocationPending","widgetTextPreview"]
        for key in keys {defaults.set(true,forKey:key)};defaults.set("ivory",forKey:"paper")
        // A folder that refuses, as a locked device might, is reported as left with all it holds, and tried again.
        try manager.setAttributes([.posixPermissions:0o555],ofItemAtPath:folder.path)
        XCTAssertFalse(WidgetLeftovers.remove(in:group,defaults:defaults));XCTAssertTrue(manager.fileExists(atPath:folder.appendingPathComponent("WidgetSnapshot-v1.json").path))
        try manager.setAttributes([.posixPermissions:0o755],ofItemAtPath:folder.path)
        XCTAssertTrue(WidgetLeftovers.remove(in:group,defaults:defaults))
        XCTAssertFalse(manager.fileExists(atPath:folder.path));XCTAssertTrue(manager.fileExists(atPath:other.path),"The rest of the App Group is not the widget's")
        for key in keys {XCTAssertNil(defaults.object(forKey:key),key)};XCTAssertEqual(defaults.string(forKey:"paper"),"ivory")
        XCTAssertTrue(WidgetLeftovers.remove(in:group,defaults:defaults),"Nothing there is nothing left")
        XCTAssertTrue(WidgetLeftovers.remove(in:nil,defaults:defaults),"Without the App Group nothing can be reached, and nothing is tried again")
    }
    func testShelfLeavesBookOneByteForByte() async throws {
        let base=root(),defaults=try shelfDefaults(),shelf=shelf(base,defaults),manager=FileManager.default
        try manager.createDirectory(at:base,withIntermediateDirectories:true)
        let first=shelf.model(nil);await first.open()
        _ = try await XCTUnwrap(first.store).createNote(title:"Book one")
        _ = try await XCTUnwrap(first.recoveryService).createOwnedLibrary()
        try await shelf.cover(nil).save(BookCoverConfiguration(title:"Mine"),expectedRevision:nil)
        let legacy=[base.appendingPathComponent("NotebookLibrary"),base.appendingPathComponent("NotebookLibrary-RecoveryRoots"),base.appendingPathComponent("BookCover/cover.json")]
        func hashes() throws -> [String:String] {
            var result:[String:String]=[:]
            for url in legacy {
                var directory:ObjCBool=false
                XCTAssertTrue(manager.fileExists(atPath:url.path,isDirectory:&directory),url.path)
                let files=directory.boolValue ? (manager.enumerator(at:url,includingPropertiesForKeys:nil)?.compactMap {$0 as? URL} ?? []) : [url]
                for file in files where (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true {result[file.path]=AssetStore.hash(try Data(contentsOf:file))}
            }
            return result
        }
        let before=try hashes();XCTAssertGreaterThan(before.count,4)
        let id=try await shelf.create();shelf.select(id)
        let second=shelf.model(id);await second.open()
        _ = try await XCTUnwrap(second.store).createNote(title:"Book two")
        shelf.select(nil);shelf.select(id);shelf.select(nil);shelf.select(id)
        try shelf.remove(id);XCTAssertNil(shelf.active)
        _=self.shelf(base,defaults)
        XCTAssertEqual(try hashes(),before)
    }
    // The owner's rule: iOS backs up the notebooks. Only the recovery copies of an older store stay out.
    func testTheLibraryIsInTheDeviceBackup() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let note=try await store.createNote(title:"Backup",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:40,height:30))
        var files=0,excluded:[String]=[]
        // allObjects, since an enumerator cannot be iterated in an async test.
        for url in try XCTUnwrap(FileManager.default.enumerator(at:root,includingPropertiesForKeys:[.isExcludedFromBackupKey,.isRegularFileKey])?.allObjects as? [URL]) {
            let values=try url.resourceValues(forKeys:[.isExcludedFromBackupKey,.isRegularFileKey])
            if values.isRegularFile == true {files+=1}
            if values.isExcludedFromBackup == true {excluded.append(String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count)))}
        }
        XCTAssertGreaterThan(files,2,"the note and its picture are files of the library")
        XCTAssertEqual(excluded.filter { !$0.hasPrefix("/recovery") },[],"nothing of the library is left out of the device backup")
    }
}
