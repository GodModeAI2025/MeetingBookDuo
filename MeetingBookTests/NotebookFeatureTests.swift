import XCTest
import UIKit
import SwiftUI
import PencilKit
import CryptoKit
import Darwin
import ZIPFoundation
import UniformTypeIdentifiers
import MeetingBookCore
@testable import MeetingBook

@MainActor final class NotebookFeatureTests: XCTestCase {
    // A dragged index row or overview page travels in a type of the app's own. If that type were not declared, or could not be read back, a drop would do nothing and the row would fly home.
    func testADraggedEntryCarriesItsIdentifierInATypeOfTheApp() async throws {
        let id=UUID(),provider=NSItemProvider()
        provider.register(DraggedID(id:id))
        XCTAssertTrue(DraggedID.contentType.conforms(to:.data),"Info.plist declares the type")
        XCTAssertTrue(provider.registeredContentTypes.contains(DraggedID.contentType))
        XCTAssertFalse(provider.hasItemConformingToTypeIdentifier(UTType.text.identifier),"A text field takes no part of it")
        let carried=try await withCheckedThrowingContinuation {(continuation:CheckedContinuation<DraggedID,Error>) in
            _=provider.loadTransferable(type:DraggedID.self) {continuation.resume(with:$0)}
        }
        XCTAssertEqual(carried.id,id)
    }
    func testSearchToleratesAccentsAndFindsLateSnippetWithoutChangingScalars() {
        let body=String(repeating:"prefix ",count:100)+"Cafe\u{301} ÄÖÜ";let bytes=Array(body.utf8)
        XCTAssertTrue(NotebookSearch.snippet(title:"",body:body,query:"CAFE")?.contains("Cafe\u{301}") == true)
        XCTAssertNotNil(NotebookSearch.snippet(title:"Résumé",body:"Body",query:"resume"))
        XCTAssertNil(NotebookSearch.snippet(title:"",body:"",query:"drawing"))
        XCTAssertEqual(Array(body.utf8),bytes)
    }
    func testGlobalSpreadAcrossNoteBoundaryAndTrailingPlaceholder() {
        let a=(0..<2).map{_ in UUID()},b=(0..<3).map{_ in UUID()}
        let notes=[Note(title:"A",orderKey:0,pageIDs:a),Note(title:"B",orderKey:1,pageIDs:b)]
        var pair=NotebookSearch.spreadIDs(active:a[0],notes:notes);XCTAssertNil(pair.left);XCTAssertEqual(pair.right,a[0])
        pair=NotebookSearch.spreadIDs(active:a[1],notes:notes);XCTAssertEqual(pair.left,a[1]);XCTAssertEqual(pair.right,b[0])
        pair=NotebookSearch.spreadIDs(active:b[1],notes:notes);XCTAssertEqual(pair.left,b[1]);XCTAssertEqual(pair.right,b[2])
        pair=NotebookSearch.spreadIDs(active:a[1],notes:[notes[0]]);XCTAssertEqual(pair.left,a[1]);XCTAssertNil(pair.right)
    }
    func testBootstrapCaveatAndLegacyDefaultsStayUnchanged() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let initial=await store.preferences();XCTAssertEqual(initial.textDefaults?.fontCatalogID,"bundled.caveat")
        var preferences=initial;preferences.textDefaults=TextDefaults(fontCatalogID:nil);try await store.savePreferences(preferences)
        let reopened=try await NotebookStore.open(root:root);let saved=await reopened.preferences();XCTAssertNil(saved.textDefaults?.fontCatalogID)
    }
    func testCancelledTemplateGenerationProducesNoPlan() async throws {
        let catalog=try TemplateCatalog.builtIn()
        let work=Task { @MainActor in var config=TemplateConfiguration();config.count=1;return try catalog.instantiate(id:"journal.travel_day",configuration:config) }
        work.cancel()
        do { _=try await work.value;XCTFail("Cancelled generation returned pages") } catch { XCTAssertTrue(error is CancellationError) }
    }
}

extension NotebookFeatureTests {
    func testConfiguredInsertionAndBookmarkKeepDirtyUnicode() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"",contents:[PageContent()])
        let session=EditorSession(store:store,snapshot:note)
        var content=PageContent();content.version=2;content.style.paper="rose";content.style.ruling="dots";content.style.fontSize=24
        try await session.insert(contents:[content],after:session.activePageID)
        XCTAssertEqual(session.snapshot.pages[1].content,content)
        var draft=session.activeContent;draft.textBlocks=[TextBlock(text:"e\u{301}")];session.setDraft(draft,pageID:session.activePageID)
        try await session.setBookmark(pageID:session.activePageID,value:true)
        XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),[101,204,129]);XCTAssertEqual(session.saveState,.dirty)
        XCTAssertTrue(session.snapshot.pages[0].bookmark)
        try await session.flush()
    }
}

extension NotebookFeatureTests {
    func testPaperInkContrastUsesActualRendererPalette() {
        XCTAssertEqual(PaperContrast.ratio(paper:"rose",ink:"ochre"),2.45,accuracy:0.01)
        XCTAssertEqual(PaperContrast.ratio(paper:"classic",ink:"teal"),4.48,accuracy:0.01)
        for paper in ["classic","cream","rose"] {
            XCTAssertLessThan(PaperContrast.ratio(paper:paper,ink:"ochre"),4.5)
            XCTAssertGreaterThan(PaperContrast.ratio(paper:paper,ink:"graphite"),4.5)
            XCTAssertGreaterThan(PaperContrast.ratio(paper:paper,ink:"marine"),4.5)
        }
    }
}

extension NotebookFeatureTests {
    func testWindowGeometryChoosesSpreadWithoutChangingIdentity() {
        XCTAssertTrue(NotebookSearch.usesSpread(width:900,height:700,accessibility:false))
        XCTAssertTrue(NotebookSearch.usesSpread(width:1200,height:800,accessibility:false))
        XCTAssertFalse(NotebookSearch.usesSpread(width:540,height:800,accessibility:false))
        XCTAssertFalse(NotebookSearch.usesSpread(width:1200,height:350,accessibility:false))
        XCTAssertFalse(NotebookSearch.usesSpread(width:1200,height:800,accessibility:true))
        let ids=[UUID(),UUID(),UUID()],notes=[Note(title:"",orderKey:0,pageIDs:ids)]
        for width in [540.0,1200,800,1400] {
            _=NotebookSearch.usesSpread(width:width,height:800,accessibility:false)
            XCTAssertEqual(NotebookSearch.spreadIDs(active:ids[1],notes:notes).right,ids[2])
        }
    }
    func testPassivePaperUsesCanonicalOffsetAtItsOwnScaleAndClamps() async throws {
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),root=UIViewController(),controller=FrozenPaperController()
        window.rootViewController=root;window.makeKeyAndVisible();root.view.layoutIfNeeded()
        defer {window.isHidden=true}
        root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
        controller.view.frame=CGRect(x:100,y:200,width:360,height:200)
        try await Task.sleep(for:.milliseconds(200))
        controller.offset=CGPoint(x:0,y:240)
        controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.scroll.bounds.size,CGSize(width:360,height:200))
        XCTAssertEqual(controller.scroll.contentOffset.y,120,accuracy:0.5)
        controller.offset=CGPoint(x:500,y:9000)
        controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.scroll.contentOffset.x,0,accuracy:0.5)
        print("PASSIVE viewport \(controller.scroll.bounds) insets \(controller.scroll.adjustedContentInset) content \(controller.scroll.contentSize)")
        XCTAssertEqual(controller.scroll.contentOffset.y,300,accuracy:0.5)
        XCTAssertEqual(BookPresentation.viewportOffset(CGPoint(x:500,y:9000),scale:0.5,viewport:CGSize(width:360,height:200)),CGPoint(x:0,y:300))
    }
    func testBookPresentationUsesLocalTraitsAndUnequalReservedRegions() {
        let size=CGSize(width:1200,height:800)
        XCTAssertFalse(BookPresentation(size:size,regular:false,accessibility:false).spread)
        XCTAssertFalse(BookPresentation(size:CGSize(width:1032,height:1165),regular:true,accessibility:false).spread)
        XCTAssertTrue(BookPresentation(size:CGSize(width:900,height:700),regular:true,accessibility:false).spread)
        XCTAssertTrue(BookPresentation(size:CGSize(width:1376,height:800),regular:true,accessibility:false).spread)
        let cut=BookPresentation.Exclusion(frame:CGRect(x:450,y:0,width:30,height:800),division:true)
        let book=BookPresentation(size:size,regular:true,accessibility:false,regions:[cut])
        XCTAssertTrue(book.spread)
        XCTAssertEqual(book.pages.map(\.width),[465,465],"Two leaves of one width meet in the middle of the fold")
        XCTAssertEqual(book.gutter,CGRect(x:465,y:0,width:1,height:800))
        XCTAssertEqual(book.binding(offset:.zero,enlarged:false).height,800,accuracy:0.5)
        var inactive=cut;inactive.active=false
        XCTAssertNotEqual(book,BookPresentation(size:size,regular:true,accessibility:false,regions:[inactive]))
        let occlusion=BookPresentation.Exclusion(frame:CGRect(x:0,y:0,width:90,height:90),division:false)
        let compact=BookPresentation(size:size,regular:false,accessibility:false,regions:[cut,occlusion])
        XCTAssertFalse(compact.pages[0].intersects(cut.frame))
        XCTAssertFalse(compact.pages[0].intersects(occlusion.frame))
        let horizontal=BookPresentation.Exclusion(frame:CGRect(x:0,y:380,width:1200,height:40),division:true)
        let stacked=BookPresentation(size:size,regular:true,accessibility:false,regions:[horizontal])
        XCTAssertTrue(stacked.spread);XCTAssertEqual(stacked.gutter,horizontal.frame)
    }
    func testNativeNavigationLockResignsTextAndRetainsDraft() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Unchanged e\u{301}")]
        let note=try await store.createNote(title:"",contents:[content])
        let session=EditorSession(store:store,snapshot:note)
        try await session.setMode(.typing)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        session.navigationLocked=true;controller.refresh()
        func textViews(_ view:UIView) -> [UITextView] { view.subviews.flatMap { ($0 as? UITextView).map{[$0]} ?? textViews($0) } }
        XCTAssertFalse(textViews(controller.view).isEmpty)
        XCTAssertTrue(textViews(controller.view).allSatisfy{!$0.isEditable && !$0.isFirstResponder})
        XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),Array(content.textBlocks[0].text.utf8))
        session.navigationLocked=false;controller.refresh();XCTAssertTrue(textViews(controller.view).allSatisfy(\.isEditable))
    }
}

extension NotebookFeatureTests {
    func testAccessoryFollowsRuntimeSwiftUIContentSize() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Environment Ä 👩🏽‍💻")]
        let note=try await store.createNote(title:"SwiftUI accessory environment",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene)
        window.traitOverrides.preferredContentSizeCategory = .large
        let host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.dynamicTypeSize,.large))
        window.rootViewController=host;window.makeKeyAndVisible();host.view.layoutIfNeeded();defer {window.isHidden=true}
        try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        let controller=try XCTUnwrap(text.delegate as? PageCanvasController),accessory=controller.commandBar
        text.selectedRange=NSRange(location:2,length:3)
        XCTAssertEqual(controller.traitCollection.preferredContentSizeCategory,.large)
        let traits=UITraitCollection(preferredContentSizeCategory:.accessibilityExtraExtraExtraLarge)
        let configuration=UIImage.SymbolConfiguration(font:UIFont.preferredFont(forTextStyle:.body,compatibleWith:traits))
        let glyphHeights=try EditorCommandSymbol.allCases.map {try XCTUnwrap(UIImage(systemName:$0.rawValue,withConfiguration:configuration)).size.height}
        let floor=ceil(max(44,(glyphHeights.max() ?? 0)+8))
        let grew=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in accessory.bounds.height>=floor},object:nil)
        host.rootView=SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.dynamicTypeSize,.accessibility5)
        host.view.layoutIfNeeded();await fulfillment(of:[grew],timeout:5)
        for symbol in EditorCommandSymbol.allCases {
            let height=try XCTUnwrap(UIImage(systemName:symbol.rawValue,withConfiguration:configuration)).size.height
            XCTAssertGreaterThanOrEqual(accessory.bounds.height,ceil(max(44,height+8)),"Runtime SwiftUI \(symbol.rawValue) must fit")
        }
        print("ACCESSORY_ENVIRONMENT native=\(controller.traitCollection.preferredContentSizeCategory.rawValue) frame=\(accessory.frame)")
        let largeHeight=accessory.bounds.height
        let shrank=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in accessory.bounds.height<largeHeight},object:nil)
        host.rootView=SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.dynamicTypeSize,.large)
        host.view.layoutIfNeeded();await fulfillment(of:[shrank],timeout:5)
        XCTAssertTrue(host.view.findFirstResponder() === text);XCTAssertNil(text.inputAccessoryView)
        XCTAssertEqual(text.selectedRange,NSRange(location:2,length:3));XCTAssertEqual(session.activeContent,content)
        XCTAssertGreaterThanOrEqual(accessory.bounds.height,44);XCTAssertLessThan(accessory.bounds.height,largeHeight)
    }
    func testCrossNoteFrozenDestinationMatchesFreshLiveViewportAndOwnZoom() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Oben — unten\nZielseite")]
        let a=try await store.createNote(title:"A",contents:[content,content])
        let b=try await store.createNote(title:"B",contents:[content])
        let source=EditorSession(store:store,snapshot:a),destination=EditorSession(store:store,snapshot:b)
        source.largerReadingView=true
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap {$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),root=UIViewController()
        window.rootViewController=root;window.makeKeyAndVisible();root.view.layoutIfNeeded();defer {window.isHidden=true}
        func mount(_ session: EditorSession) -> PageCanvasController {
            let controller=PageCanvasController(session:session)
            print("LEAF_NATIVE initialized")
            root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
            print("LEAF_NATIVE mounted")
            controller.view.frame=CGRect(x:100,y:200,width:360,height:500);controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
            return controller
        }
        func unmount(_ controller: PageCanvasController) {
            controller.willMove(toParent:nil);controller.view.removeFromSuperview();controller.removeFromParent()
        }
        let liveSource=mount(source)
        liveSource.scroll.contentOffset=CGPoint(x:90,y:240)
        let sourceScale=liveSource.page.transform.a
        let sourceOffset=CGPoint(x:liveSource.scroll.contentOffset.x/sourceScale,y:liveSource.scroll.contentOffset.y/sourceScale)
        XCTAssertEqual(sourceScale,1,accuracy:0.001);XCTAssertGreaterThan(sourceOffset.y,0)
        let same=NotebookView.destinationViewport(from:source,to:source,offset:sourceOffset)
        source.select(pageID:a.pages[1].id);liveSource.refresh();liveSource.view.layoutIfNeeded()
        XCTAssertEqual(same.offset,CGPoint(x:liveSource.scroll.contentOffset.x/sourceScale,y:liveSource.scroll.contentOffset.y/sourceScale))
        XCTAssertTrue(same.enlarged)
        unmount(liveSource)
        let presentation=BookPresentation(size:CGSize(width:360,height:500),regular:false,accessibility:false)
        let notes=[a.note,b.note],sessions=[a.note.id:source,b.note.id:destination]
        for (mode,enlarged) in [(EditorSession.Mode.reading,false),(.typing,true),(.reading,true)] {
            try await destination.setMode(mode);destination.largerReadingView=enlarged
            let live=mount(destination)
            let scale=live.page.transform.a
            let liveOffset=CGPoint(x:live.scroll.contentOffset.x/scale,y:live.scroll.contentOffset.y/scale)
            let liveEnlarged=scale>live.scroll.bounds.width/720+0.001
            let selected=NotebookView.destinationViewport(from:source,to:destination,offset:sourceOffset)
            XCTAssertEqual(liveOffset,.zero)
            XCTAssertEqual(selected.offset,liveOffset)
            XCTAssertEqual(selected.enlarged,liveEnlarged)
            let frozen=try await NotebookFrozenRenderer.image(activeID:b.pages[0].id,notes:notes,sessions:sessions,store:store,presentation:presentation,offset:selected.offset,enlarged:selected.enlarged)
            let expected=try await NotebookFrozenRenderer.image(activeID:b.pages[0].id,notes:notes,sessions:sessions,store:store,presentation:presentation,offset:liveOffset,enlarged:liveEnlarged)
            XCTAssertEqual(SHA256.hash(data:try XCTUnwrap(frozen.pngData())),SHA256.hash(data:try XCTUnwrap(expected.pngData())),"Frozen destination must match the live crop and scale for \(mode)")
            unmount(live)
        }
    }
    func testFrozenTransitionCompletionAndCancellationKeepSourceIdentity() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"",contents:[PageContent(),PageContent()])
        let editor=EditorSession(store:store,snapshot:note),source=note.pages[0].id,target=note.pages[1].id
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),root=UIViewController();window.rootViewController=root;window.makeKeyAndVisible()
        defer { window.isHidden=true }
        let image=try await NotebookFrozenRenderer.image(activeID:source,notes:[note.note],sessions:[note.note.id:editor],store:store,presentation:BookPresentation(size:CGSize(width:1440,height:1000),regular:true,accessibility:false))
        XCTAssertEqual(image.size.width,1440);XCTAssertEqual(image.size.height,1000)
        let cancelled=SnapshotTurnView(source:image,destination:image) { editor.select(pageID:target) }
        cancelled.frame=root.view.bounds;root.view.addSubview(cancelled);cancelled.removeFromSuperview()
        try await Task.sleep(for:.milliseconds(400));XCTAssertEqual(editor.activePageID,source)
        let completed=SnapshotTurnView(source:image,destination:image) { editor.select(pageID:target) }
        completed.frame=root.view.bounds;root.view.addSubview(completed)
        try await Task.sleep(for:.milliseconds(500));XCTAssertEqual(editor.activePageID,target)
    }
}

extension NotebookFeatureTests {
    func testHostedNormalNarrowFullGeometryPreservesOneEditorAndCoordinates() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Geometry Äß e\u{301}")]
        let note=try await store.createNote(title:"Hosted geometry fixture",contents:[content,content,content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();session.select(pageID:note.pages[1].id);session.selectedElementID=content.textBlocks[0].id
        try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.horizontalSizeClass,.regular))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        func controllers(_ controller:UIViewController) -> [PageCanvasController] { (controller as? PageCanvasController).map{[$0]} ?? controller.children.flatMap(controllers) }
        var original: PageCanvasController?
        var originalText: UITextView?
        let revision=session.snapshot.pages[1].currentRevisionID
        let generation=session.drafts[session.activePageID]?.generation
        for size in [CGSize(width:1200,height:800),CGSize(width:540,height:800),CGSize(width:1200,height:350),CGSize(width:1400,height:1000)] {
            host.view.frame=CGRect(origin:.zero,size:size);host.view.setNeedsLayout();host.view.layoutIfNeeded()
            try await Task.sleep(for:.milliseconds(150));host.view.layoutIfNeeded()
            let live=controllers(host);XCTAssertEqual(live.count,1)
            if let original { XCTAssertTrue(live.first === original) } else { original=live.first }
            XCTAssertTrue(live.first?.view.findFirstResponder() is UITextView)
            let text=try XCTUnwrap(live.first?.view.findFirstResponder() as? UITextView)
            if let originalText {XCTAssertTrue(text === originalText);XCTAssertEqual(text.selectedRange,NSRange(location:3,length:2))}
            else {originalText=text;text.selectedRange=NSRange(location:3,length:2)}
            func passive(_ controller:UIViewController) -> [FrozenPaperController] { (controller as? FrozenPaperController).map{[$0]} ?? controller.children.flatMap(passive) }
            if BookPresentation(size:size,regular:true,accessibility:false).spread {
                let frozen=try XCTUnwrap(passive(host).first),active=try XCTUnwrap(live.first)
                let left=active.page.convert(active.page.bounds,to:host.view),right=frozen.image.convert(frozen.image.bounds,to:host.view)
                XCTAssertEqual(left.minY,right.minY,accuracy:0.5)
                XCTAssertEqual(left.width,right.width,accuracy:0.5);XCTAssertEqual(left.height,right.height,accuracy:0.5)
            }

            XCTAssertEqual(session.activePageID,note.pages[1].id);XCTAssertEqual(session.activeContent.textBlocks[0].frame,content.textBlocks[0].frame)
            XCTAssertEqual(session.snapshot.pages[1].currentRevisionID,revision)
            XCTAssertEqual(session.drafts[session.activePageID]?.generation,generation)
            XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),Array(content.textBlocks[0].text.utf8))
            let image=UIGraphicsImageRenderer(size:size).image { context in host.view.layer.render(in:context.cgContext) }
            let attachment=XCTAttachment(image:image);attachment.name="Hosted geometry fixture \(Int(size.width))x\(Int(size.height)) - not Stage Manager";attachment.lifetime = .keepAlways;add(attachment)
        }
    }
}

extension NotebookFeatureTests {
    func testHostedMarkedTextAndUndoSurviveBookResize() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Ä e\u{301} 👩🏽‍💻")]
        let note=try await store.createNote(title:"Marked resize",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        var edited=content;edited.textBlocks[0].text += "!"
        session.setDraft(edited,pageID:session.activePageID);try await session.flush();XCTAssertTrue(session.canUndo)
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let state=IndexContinuityState()
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:IndexContinuityFixture(session:session,notes:[note.note],state:state))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.frame=CGRect(x:0,y:0,width:1200,height:900);host.view.layoutIfNeeded()
        try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? UITextView)
        text.selectedRange=NSRange(location:(text.text as NSString).length,length:0)
        let controller=try XCTUnwrap(text.delegate as? PageCanvasController)
        XCTAssertNil(text.undoManager) // Session history owns document-wide Undo, including pagination.
        text.setMarkedText("に",selectedRange:NSRange(location:1,length:0));controller.textViewDidChange(text)
        XCTAssertNotNil(text.markedTextRange)
        let bytes=Array(text.text.utf8),selection=text.selectedRange
        let draft=session.activeContent,generation=session.drafts[session.activePageID]?.generation,revision=session.snapshot.pages[0].currentRevisionID
        for (index,size) in [CGSize(width:540,height:800),CGSize(width:1300,height:900),CGSize(width:1200,height:350),CGSize(width:900,height:800),CGSize(width:540,height:800)].enumerated() {
            state.presented=index%2 == 0
            host.view.frame=CGRect(origin:.zero,size:size);host.view.setNeedsLayout();host.view.layoutIfNeeded()
            try await Task.sleep(for:.milliseconds(100))
            func editors(_ controller:UIViewController) -> [PageCanvasController] { (controller as? PageCanvasController).map{[$0]} ?? controller.children.flatMap(editors) }
            XCTAssertEqual(editors(host).count,1);XCTAssertTrue(editors(host).first === controller)
            if controller.coverPresented {XCTAssertFalse(controller.textView(text,shouldChangeTextIn:selection,replacementText:"blocked"))}
            XCTAssertEqual(session.activePageID,note.pages[0].id)
            XCTAssertTrue(host.view.findFirstResponder() === text)
            XCTAssertNotNil(text.markedTextRange);XCTAssertEqual(text.selectedRange,selection)
            XCTAssertEqual(Array(text.text.utf8),bytes);XCTAssertTrue(session.canUndo)
            XCTAssertEqual(session.activeContent,draft);XCTAssertEqual(session.drafts[session.activePageID]?.generation,generation)
            XCTAssertEqual(session.snapshot.pages[0].currentRevisionID,revision)
        }
        text.unmarkText();controller.textViewDidChange(text)
        XCTAssertEqual(Array(text.text.utf8),bytes)
        try await Task.sleep(for:.milliseconds(100));try await session.flush()
        try await session.undo();XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),Array(edited.textBlocks[0].text.utf8))
        try await session.undo();XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),Array(content.textBlocks[0].text.utf8))
    }
}

extension NotebookFeatureTests {
    func testPageTurnLockRetainsFocusAndRejectsNativeInput() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Keep Ä e\u{301} 👩🏽‍💻")]
        let note=try await store.createNote(title:"Turn input lock",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.layoutIfNeeded();try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        let controller=try XCTUnwrap(text.delegate as? PageCanvasController)
        // The command bar comes with the keyboard and shortens the viewport; measure once it stands.
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in !controller.commandBar.isHidden && controller.commandBar.bounds.height>=44},object:nil)],timeout:5)
        text.selectedRange=NSRange(location:3,length:2)
        let selection=text.selectedRange,bytes=Array(text.text.utf8),draft=session.activeContent,viewport=controller.scroll.bounds.size
        session.retainsTypingFocusDuringTurn=true;session.navigationLocked=true
        // Native input can arrive before SwiftUI delivers the next controller refresh.
        text.insertText("blocked");text.setMarkedText("に",selectedRange:NSRange(location:1,length:0))
        if let range=text.selectedTextRange {text.replace(range,withText:"blocked")}
        XCTAssertEqual(Array(text.text.utf8),bytes);XCTAssertNil(text.markedTextRange)
        XCTAssertEqual(text.selectedRange,selection)
        controller.refresh()
        try await Task.sleep(for:.milliseconds(100));host.view.layoutIfNeeded()
        XCTAssertTrue(text.isFirstResponder);XCTAssertEqual(controller.scroll.bounds.size,viewport)
        XCTAssertFalse(controller.textView(text,shouldChangeTextIn:selection,replacementText:"blocked"))
        text.insertText("blocked");text.deleteBackward();text.setMarkedText("に",selectedRange:NSRange(location:1,length:0))
        if let range=text.selectedTextRange {text.replace(range,withText:"blocked")}
        let clipboard=UIPasteboard.general.items;defer {UIPasteboard.general.items=clipboard}
        UIPasteboard.general.string="blocked";text.paste(nil);text.cut(nil)
        XCTAssertEqual(Array(text.text.utf8),bytes);XCTAssertNil(text.markedTextRange)
        XCTAssertEqual(text.selectedRange,selection);XCTAssertEqual(session.activeContent,draft)
        session.navigationLocked=false;session.retainsTypingFocusDuringTurn=false;controller.refresh()
        XCTAssertTrue(text.isFirstResponder);XCTAssertTrue(text.isEditable)
        XCTAssertTrue(controller.textView(text,shouldChangeTextIn:selection,replacementText:"allowed"))
        session.navigationLocked=true;controller.refresh()
        XCTAssertFalse(text.isFirstResponder);XCTAssertFalse(text.isEditable)
        session.navigationLocked=false;controller.refresh()
    }
}

private extension UIView {
    func findFirstResponder() -> UIView? { if isFirstResponder { return self };return subviews.lazy.compactMap{$0.findFirstResponder()}.first }
}

extension NotebookFeatureTests {
    func testPersonalFontLabelsRetainVersionIdentityAndExplainIssues() {
        let first=FontVersion(assetHash:"first",postScriptName:"internal-uuid"),second=FontVersion(assetHash:"second",postScriptName:"another-uuid")
        var project=FontProject(name:"My script",versions:[first])
        let label=PersonalFontLabels.version(first.id,projects:[project]);project.versions.append(second)
        XCTAssertEqual(label,PersonalFontLabels.version(first.id,projects:[project]))
        XCTAssertTrue(label.contains("My script"));XCTAssertFalse(label.contains("internal-uuid"))
        XCTAssertNotEqual(label,PersonalFontLabels.version(second.id,projects:[project]))
        for reason in ["missingDrawing","missingMetrics","invalidMetrics","invalidOutline","tooComplex","unsupportedInk","invalidDrawing","invalidFont","registration","unknown"] {
            XCTAssertNotEqual(PersonalFontLabels.issue(reason),reason)
        }
    }
}

extension NotebookFeatureTests {
    func testFontEditorsMergeDistinctGlyphsRejectSameGlyphAndPreserveVersions() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let original=FontProject(name:"Shared");try await store.saveFontProject(original)
        let asset=try await store.assets.stage(data:Data("glyph source fixture".utf8)),metrics=GlyphCaptureMetrics(baselineY:300,emSize:300,xHeight:150,capHeight:210,advanceWidth:600,leftBearing:40)
        let hash=try await store.assets.finalize(asset)
        try await withThrowingTaskGroup(of:Void.self) { group in
            for code: UInt32 in [65,66] {group.addTask { _=try await store.saveFontGlyph(projectID:original.id,codePoint:code,expectedHash:nil,expectedMetrics:nil,hash:hash,metrics:metrics) }}
            try await group.waitForAll()
        }
        let projects=await store.fontProjects(),merged=try XCTUnwrap(projects.first)
        XCTAssertEqual(merged.glyphAssetHashes.count,2)
        do { _=try await store.saveFontGlyph(projectID:original.id,codePoint:65,expectedHash:nil,expectedMetrics:nil,hash:nil,metrics:nil);XCTFail("stale glyph overwritten") } catch {XCTAssertEqual(error as? NotebookError,.revisionConflict)}
        let version=FontVersion(assetHash:hash,postScriptName:"SyntheticMetadata")
        let published=try await store.publishFontVersion(projectID:original.id,version:version)
        XCTAssertEqual(published.glyphAssetHashes.count,2)
        let next=try await store.saveFontGlyph(projectID:original.id,codePoint:67,expectedHash:nil,expectedMetrics:nil,hash:hash,metrics:metrics)
        XCTAssertEqual(next.versions,[version]);XCTAssertEqual(next.glyphAssetHashes.count,3)
        do { try await store.saveFontProject(original);XCTFail("whole stale project replaced") } catch { }
    }
    func testGlyphLoadFailureKeepsEditorOnTheCharacterItSaves() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let project=FontProject(name:"Unreadable B");try await store.saveFontProject(project)
        let a=try await store.assets.finalize(try await store.assets.stage(data:glyphStroke(200).dataRepresentation()))
        let b=try await store.assets.finalize(try await store.assets.stage(data:Data("not a drawing".utf8)))
        _=try await store.saveFontGlyph(projectID:project.id,codePoint:65,expectedHash:nil,expectedMetrics:nil,hash:a,metrics:glyphMetrics)
        _=try await store.saveFontGlyph(projectID:project.id,codePoint:66,expectedHash:nil,expectedMetrics:nil,hash:b,metrics:glyphMetrics)
        let editor=try await hostGlyphEditor(NavigationStack{FontProjectEditor(store:store,initial:project)});defer {editor.close()}
        var unreadable="";do { _=try PKDrawing(data:Data("not a drawing".utf8)) } catch { unreadable=error.localizedDescription }
        XCTAssertTrue(editor.press("B"));try await Task.sleep(for:.milliseconds(500))
        XCTAssertTrue(editor.shows(unreadable))
        XCTAssertTrue(editor.shows(String(localized:"Draw \("A")")),"the heading names a character other than the one on the board");XCTAssertFalse(editor.shows(String(localized:"Draw \("B")")))
        editor.draw(glyphStroke(120));try await Task.sleep(for:.milliseconds(200))
        XCTAssertTrue(editor.press(String(localized:"Save character")));try await Task.sleep(for:.milliseconds(500))
        let projects=await store.fontProjects(),saved=try XCTUnwrap(projects.first)
        XCTAssertEqual(saved.glyphAssetHashes[66],b);XCTAssertNotEqual(saved.glyphAssetHashes[65],a)
        XCTAssertTrue(editor.shows(String(localized:"Draw \("A")")));XCTAssertFalse(editor.shows(unreadable),"stale error stays after a successful save")
    }
    func testGlyphWidthFollowsInkOnlyForNewGlyphs() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let project=FontProject(name:"Widths");try await store.saveFontProject(project)
        var legacy=glyphMetrics;legacy.advanceWidth=600
        let a=try await store.assets.finalize(try await store.assets.stage(data:glyphStroke(200).dataRepresentation()))
        _=try await store.saveFontGlyph(projectID:project.id,codePoint:65,expectedHash:nil,expectedMetrics:nil,hash:a,metrics:legacy)
        let editor=try await hostGlyphEditor(NavigationStack{FontProjectEditor(store:store,initial:project)});defer {editor.close()}
        editor.draw(PKDrawing(strokes:glyphStroke(120).strokes+glyphStroke(300).strokes));try await Task.sleep(for:.milliseconds(200))
        XCTAssertTrue(editor.press(String(localized:"Save character")));try await Task.sleep(for:.milliseconds(500))
        var projects=await store.fontProjects();XCTAssertEqual(projects.first?.glyphMetrics[65]?.advanceWidth,600,"stored width of an existing glyph changed")
        XCTAssertTrue(editor.press("B"));try await Task.sleep(for:.milliseconds(500))
        let drawn=PKDrawing(strokes:glyphStroke(150).strokes+glyphStroke(250).strokes);editor.draw(drawn);try await Task.sleep(for:.milliseconds(200))
        XCTAssertTrue(editor.press(String(localized:"Save character")));try await Task.sleep(for:.milliseconds(500))
        projects=await store.fontProjects();XCTAssertEqual(projects.first?.glyphMetrics[66]?.advanceWidth,FontProjectEditor.fittedAdvance(drawn,bearing:40))
        XCTAssertGreaterThan(FontProjectEditor.fittedAdvance(drawn,bearing:40),180)
    }
    func testDrawnGlyphIsSavedWhenTheSceneLeavesTheForeground() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let project=FontProject(name:"Background");try await store.saveFontProject(project)
        let editor=try await hostGlyphEditor(NavigationStack{FontProjectEditor(store:store,initial:project)});defer {editor.close()}
        editor.draw(glyphStroke(200));try await Task.sleep(for:.milliseconds(200))
        var saved=await store.fontProjects().first;XCTAssertNil(saved?.glyphAssetHashes[65])
        NotificationCenter.default.post(name:UIScene.willDeactivateNotification,object:editor.window.windowScene);try await Task.sleep(for:.milliseconds(600))
        saved=await store.fontProjects().first
        let hash=try XCTUnwrap(saved?.glyphAssetHashes[65],"unsaved character lost when the app is suspended")
        let bytes=try await store.assets.read(hash:hash);XCTAssertEqual(try PKDrawing(data:bytes).strokes.count,1);XCTAssertNotNil(saved?.glyphMetrics[65])
    }
    func testFontVersionReadFailureLeavesEditorClosable() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let project=FontProject(name:"Broken retained version");try await store.saveFontProject(project)
        try await store.insertUncheckedRecord(Data("{}".utf8),key:"retained-font-broken",kind:"retainedFontVersion")
        do { _=try await store.fontVersions();XCTFail("fixture did not break fontVersions") } catch {}
        let editor=try await hostGlyphEditor(NavigationStack{FontProjectEditor(store:store,initial:project)});defer {editor.close()}
        XCTAssertEqual(editor.enabled(String(localized:"Close project")),true,"editor stays locked without a way out")
        XCTAssertEqual(editor.enabled("B"),true)
    }
    func testDelayedGlyphSaveKeepsNewerSpacingDirty() async {
        var edits=GlyphEditState();edits.changed();let savedGeneration=edits.generation
        await Task.yield();edits.changed();edits.saved(generation:savedGeneration)
        XCTAssertTrue(edits.dirty)
        edits.saved(generation:edits.generation);XCTAssertFalse(edits.dirty)
    }
    // "Latest bookmark" as a start setting opens the page marked last, wherever it stands in the book. Until Build 35 only a widget test held that.
    func testLatestBookmarkIsThePageMarkedLastAndNeverOneInTheTrash() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Order",contents:[PageContent(),PageContent(),PageContent()]),pages=note.pages.map(\.id)
        let trashed=try await store.createNote(title:"Trashed",contents:[PageContent()])
        for id in [pages[2],pages[0],trashed.pages[0].id] {try await store.setBookmark(pageID:id,value:true)}
        try await store.trash(noteID:trashed.note.id)
        var latest=try await store.latestBookmarkedPageID();XCTAssertEqual(latest,pages[0],"Marked last, though it stands first in the book")
        try await store.setBookmark(pageID:pages[0],value:false)
        latest=try await store.latestBookmarkedPageID();XCTAssertEqual(latest,pages[2])
    }
    func testRemovedLatestBookmarkResolvesPreviousAfterReopen() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let actual=try await NotebookStore.open(root:root)
        let note=try await actual.createNote(title:"Bookmarks",contents:[PageContent(),PageContent()]);let a=note.pages[0].id,b=note.pages[1].id
        try await actual.setBookmark(pageID:a,value:true);try await actual.setBookmark(pageID:b,value:true)
        var latest=try await actual.latestBookmarkedPageID();XCTAssertEqual(latest,b)
        try await actual.setBookmark(pageID:b,value:false)
        let listed=try await actual.bookmarkedPageIDs();XCTAssertEqual(listed,[a])
        let reopened=try await NotebookStore.open(root:root);latest=try await reopened.latestBookmarkedPageID();XCTAssertEqual(latest,a)
        try await reopened.setBookmark(pageID:a,value:false);latest=try await reopened.latestBookmarkedPageID();XCTAssertNil(latest)
    }
}


private let glyphMetrics=GlyphCaptureMetrics(baselineY:300,emSize:300,xHeight:150,capHeight:210,advanceWidth:180,leftBearing:40)
private func glyphStroke(_ x: CGFloat) -> PKDrawing {
    PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:[CGPoint(x:x,y:120),CGPoint(x:x,y:300)].enumerated().map { i,p in PKStrokePoint(location:p,timeOffset:Double(i)*0.1,size:CGSize(width:6,height:6),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date(timeIntervalSince1970:0)))])
}
private extension NotebookStore {
    // Simulates a record damaged after open; transactions would reject it.
    func insertUncheckedRecord(_ payload: Data,key: String,kind: String) throws { let context=self.context;try context.performAndWait { try Self.setRecord(payload,key:key,kind:kind,context:context);try context.save() } }
}
/// Hosts the glyph editor with automation accessibility on, so SwiftUI buttons can be read and activated.
@MainActor private struct HostedGlyphEditor {
    let window: UIWindow;let host: UIViewController
    // Test-only switch that makes SwiftUI build its accessibility tree, as UI testing does. Without it these tests skip.
    @discardableResult private static func automation(_ on: Bool) -> Bool {
        guard let library=dlopen("/usr/lib/libAccessibility.dylib",RTLD_NOW),let symbol=dlsym(library,"_AXSSetAutomationEnabled") else { return false }
        typealias Setter = @convention(c) (Int32) -> Void;unsafeBitCast(symbol,to:Setter.self)(on ? 1 : 0);return true
    }
    static func open(_ view: some View) throws -> HostedGlyphEditor {
        guard automation(true) else { throw XCTSkip("Accessibility automation is not available in this runtime") }
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:view)
        window.rootViewController=host;window.makeKeyAndVisible();host.view.layoutIfNeeded()
        return HostedGlyphEditor(window:window,host:host)
    }
    func close() { window.isHidden=true;Self.automation(false) }
    private func elements(_ object: NSObject) -> [NSObject] {
        var found=[NSObject]();let count=object.accessibilityElementCount()
        if count != NSNotFound { for i in 0..<count { if let e=object.accessibilityElement(at:i) as? NSObject { found += [e]+elements(e) } } }
        if let view=object as? UIView { for sub in view.subviews { found += elements(sub) } }
        return found
    }
    private func button(_ label: String) -> NSObject? { elements(host.view).first { $0.accessibilityLabel == label && $0.accessibilityTraits.contains(.button) } }
    func press(_ label: String) -> Bool { button(label)?.accessibilityActivate() ?? false }
    func enabled(_ label: String) -> Bool? { button(label).map { !$0.accessibilityTraits.contains(.notEnabled) } }
    func shows(_ label: String) -> Bool { elements(host.view).contains { $0.accessibilityLabel == label } }
    func draw(_ drawing: PKDrawing) {
        func all(_ v: UIView) -> [UIView] { [v]+v.subviews.flatMap(all) }
        guard let canvas=all(window).compactMap({ $0 as? PKCanvasView }).first else { return XCTFail("no glyph canvas") }
        canvas.delegate?.canvasViewDidBeginUsingTool?(canvas);canvas.drawing=drawing;canvas.delegate?.canvasViewDrawingDidChange?(canvas);canvas.delegate?.canvasViewDidEndUsingTool?(canvas)
    }
}
@MainActor private func hostGlyphEditor(_ view: some View) async throws -> HostedGlyphEditor {
    let editor=try HostedGlyphEditor.open(view)
    for _ in 0..<40 where editor.enabled("B") != true { try await Task.sleep(for:.milliseconds(50)) }
    try await Task.sleep(for:.milliseconds(100));return editor
}

@MainActor final class AcceptancePerformanceTests:XCTestCase {
    func testRetainedCorpusBackupRecoveryAndProducerMeasurements() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_RETAINED"]=="1" else {throw XCTSkip("Dedicated retained corpus lane only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task8C-Roundtrip-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let sourceRoot=root.appendingPathComponent("source")
        try FileManager.default.copyItem(at:URL(fileURLWithPath:"/private/tmp/meetingbook-task8c-retained-closed"),to:sourceRoot)
        var measurements:[String:Any]=["root":root.path,"configuration":"native simulator; exact build configuration in companion source manifest; service boundaries, not rendered UI or physical acceptance"]
        func recordStage(_ phase:String) throws {
            measurements["lastCompletedPhase"]=phase
            measurements["currentResidentBytes"]=Self.currentResidentBytes()
            try JSONSerialization.data(withJSONObject:measurements,options:[.sortedKeys,.prettyPrinted]).write(to:root.appendingPathComponent("measurements.json"),options:.atomic)
            print("RETAINED stage \(phase) root \(root.path)")
        }
        var start=ContinuousClock.now
        let store=try await NotebookStore.open(root:sourceRoot)
        let notes=try await store.listNotes();XCTAssertEqual(notes.count,100)
        measurements["openToNotesMS"]=Self.ms(start);try recordStage("opened")
        if ProcessInfo.processInfo.environment["MEETINGBOOK_SAVE_ONLY"] != "1" {
        var search:[String:[Double]]=[:]
        for (query,count) in [("late needle",100),("Corpus 99",100),("aß",10_000),("missing-8c-token",0)] {
            let warmup=try await store.search(query:query,scope:"notes");XCTAssertEqual(warmup.count,count)
            for _ in 0..<20 {
                start = .now;let hits=try await store.search(query:query,scope:"notes")
                search[query,default:[]].append(Self.ms(start));XCTAssertEqual(hits.count,count)
                XCTAssertEqual(hits.map(\.pageID),warmup.map(\.pageID))
            }
        }
        measurements["searchMS"]=search;try recordStage("searched")
        for (query,samples) in search {XCTAssertLessThanOrEqual(samples.sorted()[18],300,"Producer P95: \(query)")}
        } else {measurements["searchNotRepeated"]=true}
        let snapshot=try await store.openNote(id:notes[0].id)
        let editor=EditorSession(store:store,snapshot:snapshot),pageID=snapshot.pages[0].id
        await editor.loadFonts()
        var saves:[Double]=[],savePhases:[[String:Double]]=[]
        for index in 0..<20 {
            await store.startPerformanceMeasurement()
            var content=editor.activeContent;content.textBlocks[0].text+=" \(index)"
            let receipt=expectation(description:"durable autosave")
            start = .now;let began=start
            editor.didCommit={_ in saves.append(Self.ms(began));receipt.fulfill()}
            editor.setDraft(content,pageID:pageID)
            await fulfillment(of:[receipt],timeout:30)
            XCTAssertEqual(editor.saveState,.saved)
            var phases=await store.performancePhases ?? [:];phases["paginationMS"]=editor.lastPaginationMS;savePhases.append(phases)
        }
        measurements["savePhases"]=savePhases
        measurements["debounceInclusiveSaveMS"]=saves;try recordStage("saved20")
        XCTAssertEqual(saves.count,20);if saves.count==20 {XCTAssertLessThanOrEqual(saves.sorted()[18],1_000)}
        editor.didCommit=nil
        // Prepared note/page selection service timing is reported separately from native curl/UI.
        var switches:[Double]=[],resident:[UInt64]=[],currentResident:[UInt64]=[Self.currentResidentBytes()]
        for index in 0..<200 {
            start = .now;editor.select(pageID:snapshot.pages[index%100].id);switches.append(Self.ms(start))
            if index%25==0 {var usage=rusage();getrusage(RUSAGE_SELF,&usage);resident.append(UInt64(usage.ru_maxrss));currentResident.append(Self.currentResidentBytes())}
            if [50,100,150].contains(index) {NotificationCenter.default.post(name:UIApplication.didReceiveMemoryWarningNotification,object:nil)}
            await Task.yield()
        }
        measurements["preparedSelectionOnlyMS"]=switches;measurements["processPeakRSSAt25Switches"]=resident;measurements["currentResidentAt25Selections"]=currentResident;try recordStage("selected200")
        try recordStage("producerComplete")
    }
    func testRetainedCollectionOverlapsOrdinaryAutosave() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_RETAINED_GC"]=="1" else {throw XCTSkip("Dedicated retained collector lane only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task8C-Collector-"+UUID().uuidString)
        try FileManager.default.copyItem(at:URL(fileURLWithPath:"/private/tmp/meetingbook-task8c-retained-closed"),to:root)
        // A previous process's abandoned file has no live publication lease in this store.
        let priorProcess=try AssetStore(root:root.appendingPathComponent("assets"),protection:StorageProtection())
        let staged=try await priorProcess.stage(data:Data("eligible synthetic orphan".utf8));let orphan=try await priorProcess.finalize(staged)
        let orphanURL=try await priorProcess.verifiedURL(hash:orphan)
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-2*86400)],ofItemAtPath:orphanURL.path)
        let store=try await NotebookStore.open(root:root)
        let notes=try await store.listNotes(),snapshot=try await store.openNote(id:notes[0].id)
        let editor=EditorSession(store:store,snapshot:snapshot);await editor.loadFonts()
        let start=ContinuousClock.now
        let collector=Task {try await store.collectRetention()}
        try await Task.sleep(for:.milliseconds(50))
        var content=editor.activeContent;content.textBlocks[0].text+=" collector overlap e\u{301}"
        let receipt=expectation(description:"ordinary save during eligible collection")
        var saveMS=0.0;let editStart=ContinuousClock.now
        editor.didCommit={_ in saveMS=Self.ms(editStart);receipt.fulfill()}
        editor.setDraft(content,pageID:editor.activePageID);let setDraftMS=Self.ms(editStart)
        await fulfillment(of:[receipt],timeout:120)
        let result=try await collector.value,captureMS=await store.lastRetentionCaptureMS ?? -1
        XCTAssertEqual(editor.saveState,.saved)
        XCTAssertLessThanOrEqual(saveMS,1_000);XCTAssertLessThanOrEqual(setDraftMS,100)
        let idleStart=ContinuousClock.now
        let idle=try await store.collectRetention()
        let idleMS=Self.ms(idleStart)
        XCTAssertEqual(result.removedAssets+idle.removedAssets,1)
        XCTAssertFalse(FileManager.default.fileExists(atPath:orphanURL.path))
        let report:[String:Any]=["root":root.path,"elapsedMS":Self.ms(start),"setDraftMS":setDraftMS,"debounceInclusiveSaveMS":saveMS,"removedAssets":result.removedAssets,"overlapDeferred":result.deferred,"captureMS":captureMS,"idleCollectionMS":idleMS,"idleRemovedAssets":idle.removedAssets,"prunedRevisions":result.prunedRevisions,"currentResidentBytes":Self.currentResidentBytes(),"boundary":"EditorSession and real eligible foreground collector; no native caret/render/physical claim"]
        try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted]).write(to:root.appendingPathComponent("collector-report.json"))
        print("COLLECTOR REPORT \(String(data:try JSONSerialization.data(withJSONObject:report,options:.sortedKeys),encoding:.utf8)!)")
    }
    func testNativeFontProducerTiming() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_FONT_PERFORMANCE"]=="1" else {throw XCTSkip("Dedicated native font timing lane only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task8C-Font-"+UUID().uuidString)
        let assets=try AssetStore(root:root),service=PersonalFontService(assets:assets)
        let project=try await FontServiceTests().makeProject(assets:assets)
        var strokes=0,points=0
        for hash in Set(project.glyphAssetHashes.values) {
            let drawing=try PKDrawing(data:await assets.read(hash:hash));strokes+=drawing.strokes.count
            points+=drawing.strokes.reduce(0){$0+$1.path.count}
        }
        var build:[Double]=[],durable:[Double]=[],registration:[Double]=[]
        for _ in 0..<5 {
            let start=ContinuousClock.now,result=try await service.build(project:project)
            build.append(Self.ms(start));_ = try await assets.finalize(result.asset);durable.append(Self.ms(start))
            let register=ContinuousClock.now;try await service.register(version:result.version);registration.append(Self.ms(register))
        }
        XCTAssertLessThanOrEqual(durable.max() ?? .infinity,15_000)
        let report:[String:Any]=["nativeBuildMS":build,"durableBuildMS":durable,"registerMS":registration,"capturedCodepoints":project.glyphAssetHashes.count,"uniqueDrawings":Set(project.glyphAssetHashes.values).count,"uniqueDrawingStrokes":strokes,"uniqueDrawingControlPoints":points,"fixture":"Existing topology glyph fixtures with repeated-A coverage scaffolding; not personal handwriting quality","currentResidentBytes":Self.currentResidentBytes()]
        try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted]).write(to:root.appendingPathComponent("font-timing.json"))
        print("FONT TIMING \(String(data:try JSONSerialization.data(withJSONObject:report,options:.sortedKeys),encoding:.utf8)!)")
    }
    func testRetainedRecoveryStagedRead() throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_RETAINED_RECOVERY"]=="1" else {throw XCTSkip("Dedicated retained recovery lane only")}
        let start=ContinuousClock.now
        let rows=try NotebookStore.readMigrationEnvelope(at:URL(fileURLWithPath:"/private/tmp/meetingbook-task8c-checkpoints/B6382D4D-7E2E-453D-A0C2-02163B8D5A74.recovery"))
        XCTAssertEqual(rows.filter{$0.kind=="revision"}.count,210062)
        XCTAssertEqual(Self.revisionFingerprint(rows),"33f5e7b52fbaa180f685c3c57b5013262779d2b27708e65a4cf1363c34728687")
        print("RECOVERY VERIFIED rows \(rows.count) ms \(Self.ms(start)) resident \(Self.currentResidentBytes()) fingerprint \(Self.revisionFingerprint(rows))")
    }
    func testRetainedPackageStagedRestoreAndLargeSafety() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_RETAINED_RESTORE"]=="1" else {throw XCTSkip("Dedicated retained restore lane only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task8C-StagedRestore-"+UUID().uuidString)
        let package=URL(fileURLWithPath:"/private/tmp/meetingbook-task8c-full-v2.notebookpkg")
        var report:[String:Any]=["root":root.path]
        func stage(_ phase:String) throws {
            report["stage"]=phase;report["residentBytes"]=Self.currentResidentBytes()
            try JSONSerialization.data(withJSONObject:report,options:[.sortedKeys,.prettyPrinted]).write(to:root.appendingPathComponent("report.json"),options:.atomic)
            print("RESTORE STAGE \(phase) root \(root.path) resident \(Self.currentResidentBytes())")
        }
        let destinationRoot=root.appendingPathComponent("destination")
        let store=try await NotebookStore.open(root:destinationRoot)
        let service=RestoreService(store:store,root:root.appendingPathComponent("imports"))
        var start=ContinuousClock.now
        let preview=try await service.inspectImport(url:package,sizePolicy:.large)
        report["inspectMS"]=Self.ms(start);try stage("inspected")
        start = .now;try await service.restore(preview,policy:.replace)
        report["restoreMS"]=Self.ms(start);try stage("restored")
        let reopened=try await NotebookStore.open(root:destinationRoot)
        let fingerprint=try await reopened.revisionFingerprintForAcceptance()
        report["revisionFingerprint"]=fingerprint
        XCTAssertEqual(fingerprint,"33f5e7b52fbaa180f685c3c57b5013262779d2b27708e65a4cf1363c34728687")
        let notes=try await reopened.listNotes();XCTAssertEqual(notes.count,100)
        let revisionCount=try await reopened.revisionCountForAcceptance();XCTAssertEqual(revisionCount,210062)
        report["destinationAfterAuthoring"]=try await reopened.metadataInventoryForAcceptance()
        try stage("reopened")
        start = .now
        let again=try await service.inspectImport(url:package,sizePolicy:.large)
        try await service.restore(again,policy:.replace)
        report["largeSafetyAndRestoreMS"]=Self.ms(start)
        let finalFingerprint=try await store.revisionFingerprintForAcceptance();XCTAssertEqual(finalFingerprint,fingerprint)
        var safetyInventories:[[String:Any]]=[]
        for saved in try NotebookPackage.saved(in:root.appendingPathComponent("SafetyBackups")) {
            let archive=try Archive(url:saved.url,accessMode:.read),entry=try XCTUnwrap(archive["manifest.json"])
            var bytes=Data();_ = try archive.extract(entry){bytes.append($0)}
            let manifest=try JSONDecoder().decode(PackageManifest.self,from:bytes)
            let metadata=manifest.files.filter{$0.path.hasPrefix("records/")}.reduce(UInt64(bytes.count)){$0+$1.size}
            safetyInventories.append(["profile":manifest.profile,"entryCount":manifest.files.count+1,"encodedMetadataIncludingManifestBytes":metadata,"path":saved.url.path])
        }
        XCTAssertTrue(safetyInventories.contains{($0["profile"] as? String)=="zip32-chunked-v2"})
        report["verifiedSafetyPackages"]=safetyInventories
        try stage("largeSafetyComplete")
    }
    nonisolated static func revisionFingerprint(_ rows:[NotebookStore.RecordRow]) -> String {
        var digest=SHA256()
        for row in rows.filter({$0.kind=="revision"}).sorted(by:{$0.key<$1.key}) {digest.update(data:Data(row.key.utf8));digest.update(data:row.payload)}
        return digest.finalize().map{String(format:"%02x",$0)}.joined()
    }
    func testTenThousandPageProducerBaseline() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_PERFORMANCE"]=="1" else {throw XCTSkip("Dedicated performance lane only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Performance-"+UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        try await store.seedPerformancePages(notes:100,pagesPerNote:100)
        let start=ContinuousClock.now
        let reopened=try await NotebookStore.open(root:root)
        let notes=try await reopened.listNotes()
        print("PERF store-open-ms \(Self.ms(start))")
        let searchStart=ContinuousClock.now
        let results=try await reopened.search(query:"late needle",scope:"notes")
        XCTAssertEqual(results.count,100)
        print("PERF ten-thousand-search-ms \(Self.ms(searchStart))")
        let page=try await reopened.openPage(id:notes[0].pageIDs[0])
        var content=page.content;content.textBlocks[0].text+=" changed"
        await reopened.startPerformanceMeasurement()
        let save=ContinuousClock.now
        _ = try await reopened.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        print("PERF ten-thousand-save-ms \(Self.ms(save))")
        print("PERF phases \(await reopened.performancePhases ?? [:])")
    }
    func testPrepareRetainedCorpusInventory() async throws {
        guard ProcessInfo.processInfo.environment["MEETINGBOOK_CORPUS"]=="1" else {throw XCTSkip("Dedicated corpus preparation only")}
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task8C-Retained-"+UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let assets=await store.assets, importer=ImageImportService(assets:await store.assets)
        var images:[String]=[],drawings:[String]=[]
        // Fixed grid pixels, full native 2048×1536 encoding; 100 live and 100 historical-only images.
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        for index in 0..<200 {
            let bytes=autoreleasepool {UIGraphicsImageRenderer(size:CGSize(width:2048,height:1536),format:format).pngData { context in
                for y in stride(from:0,to:1536,by:16) {for x in stride(from:0,to:2048,by:16) {
                    let v=(x*31+y*17+index*7919)%65536
                    UIColor(red:CGFloat(v%251)/250,green:CGFloat((v/7+index)%251)/250,blue:CGFloat((v/19+index*3)%251)/250,alpha:1).setFill()
                    context.fill(CGRect(x:x,y:y,width:16,height:16))
                }}
            }}
            let image=try await importer.importData(bytes);images.append(image.assetHash)
        }
        for index in 0..<100 {
            var points:[PKStrokePoint]=[]
            for i in 0..<32 {
                let location=CGPoint(x:60+i*4,y:100+(i*7+index)%120)
                points.append(PKStrokePoint(location:location,timeOffset:Double(i)*0.02,size:CGSize(width:3,height:3),opacity:1,force:1,azimuth:0,altitude:CGFloat.pi/2))
            }
            let drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:points,creationDate:Date(timeIntervalSince1970:0)))])
            let staged=try await assets.stage(data:drawing.dataRepresentation());drawings.append(try await assets.finalize(staged))
        }
        let font=try await FontServiceTests().registrationFixture(assets:assets,id:Self.corpusID(9,1))
        try await store.seedRetainedCorpus(images:images,drawings:drawings,font:font)
        let reopened=try await NotebookStore.open(root:root)
        let notes=try await reopened.listNotes();XCTAssertEqual(notes.count,100)
        let hits=try await reopened.search(query:"late needle",scope:"notes");XCTAssertEqual(hits.count,100)
        print("CORPUS retained-root \(root.path)")
        print("CORPUS inventory \(try String(contentsOf:root.appendingPathComponent("corpus-inventory.json"),encoding:.utf8))")
    }
    static func currentResidentBytes() -> UInt64 {
        var info=mach_task_basic_info(),count=mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size/MemoryLayout<integer_t>.size)
        let result=withUnsafeMutablePointer(to:&info) {pointer in pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) {task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count)}}
        XCTAssertEqual(result,KERN_SUCCESS);return info.resident_size
    }
    nonisolated static func corpusID(_ kind:Int,_ index:Int) -> UUID {UUID(uuidString:String(format:"80000000-0000-4000-%04X-%012X",kind,index))!}
    static func ms(_ start:ContinuousClock.Instant) -> Double {let c=start.duration(to:.now).components;return Double(c.seconds)*1000+Double(c.attoseconds)/1e15}
}

extension NotebookStore {
    /// Test-owned bulk fixture; ordinary public create APIs would benchmark quadratic setup.
    func revisionFingerprintForAcceptance() throws -> String {AcceptancePerformanceTests.revisionFingerprint(try rawRowsForAcceptance())}
    func revisionCountForAcceptance() throws -> Int {try records("revision").count}
    func rawRowsForAcceptance() throws -> [RecordRow] {let context=self.context;return try context.performAndWait {try Self.rows(context:context)}}
    func metadataInventoryForAcceptance() throws -> [String:Int] {
        let context=self.context,rows=try context.performAndWait{try Self.rows(context:context)}
        var result=["rowCount":rows.count,"rawPayloadBytes":0,"rawMetadataIncludingKeyKindBytes":0,"encodedChunkBytes":0,"chunkCount":0]
        var chunk:[RecordRow]=[],payload=0
        func flush() throws {
            guard !chunk.isEmpty else {return}
            let size=try autoreleasepool {try RecordChunks.encode(chunk).values.reduce(0){$0+$1.count}}
            result["encodedChunkBytes",default:0]+=size;result["chunkCount",default:0]+=1;chunk=[];payload=0
        }
        for row in rows.sorted(by:{$0.key<$1.key}) {
            result["kind_"+row.kind,default:0]+=1;result["rawPayloadBytes",default:0]+=row.payload.count
            result["rawMetadataIncludingKeyKindBytes",default:0]+=try RecordChunks.rawSize(row)
            if !chunk.isEmpty && (chunk.count==256 || row.payload.count>16_000_000-payload) {try flush()}
            chunk.append(row);payload+=row.payload.count
        }
        try flush();return result
    }
    func startPerformanceMeasurement() {performancePhases=[:]}
    func seedRetainedCorpus(images:[String],drawings:[String],font:FontVersion) throws {
        let id=AcceptancePerformanceTests.corpusID
        let date=Date(timeIntervalSince1970:1_793_232_000)
        var value=library,rows:[RecordRow]=[]
        value.notes=[];value.fonts=[FontProject(id:id(8,1),name:"Fixed native TTF",versions:[font])]
        var sequence:Int64=0,kindCounts:[String:Int]=[:],kindBytes:[String:Int]=[:],digest=SHA256()
        func append(_ row:RecordRow) {rows.append(row);kindCounts[row.kind,default:0]+=1;kindBytes[row.kind,default:0]+=row.payload.count;digest.update(data:Data((row.kind+"/"+row.key+"\n").utf8));digest.update(data:row.payload)}
        for n in 0..<102 {
            let noteID=id(1,n),count=n<100 ? 100 : 1
            let ids=(0..<count).map{id(2,n*100+$0)}
            var note=Note(id:noteID,title:"Corpus \(n)",orderKey:Int64(n),pageIDs:ids,createdAt:date,modifiedAt:date)
            if n>=100 {note.deletedAt=date}
            value.notes.append(note)
            for (i,pageID) in ids.enumerated() {
                let ordinal=n*100+i
                var parent:UUID?
                for generation in 0...20 {
                    let revisionID=id(3,ordinal*21+generation)
                    var content=PageContent();content.version=2
                    var block=TextBlock(id:id(4,ordinal),text:"Äß e\u{301} 👩🏽‍💻 "+String(repeating:"text ",count:30)+(i==99 ? "late needle" : "ordinary"))
                    if ordinal%10==0 {block.fontVersionID=font.id} else {block.fontCatalogID="bundled.caveat"}
                    content.textBlocks=[block]
                    if ordinal%5==0 {content.images=[ImageElement(id:id(5,ordinal),frame:.init(x:60,y:300,width:400,height:300),assetHash:images[(ordinal/5)%100+(generation<20 ? 100 : 0)],altText:"Synthetic grid \(ordinal%100)")]}
                    if ordinal%10==1 {content.drawingAssetHash=drawings[(ordinal/10)%100]}
                    sequence+=1
                    let revision=PageRevision(id:revisionID,pageID:pageID,parentRevisionIDs:parent.map{[$0]} ?? [],deviceID:value.deviceID,sequence:sequence,createdAt:date.addingTimeInterval(Double(generation)),contentHash:AssetStore.hash(try encoder.encode(content)),content:content,reason:.edit)
                    append(.init(key:revisionID.uuidString,kind:"revision",payload:try encoder.encode(revision)))
                    parent=revisionID
                }
                let page=PageSnapshot(id:pageID,noteID:noteID,orderKey:Int64(i),currentRevisionID:parent!)
                append(.init(key:pageID.uuidString,kind:"page",payload:try encoder.encode(page)))
            }
        }
        value.sequence=sequence
        append(.init(key:"library",kind:"library",payload:try encoder.encode(value)))
        let graph=try Self.validateGraph(rows)
        var assetBytes=0,assetInventory:[String:Int]=[:]
        for hash in graph.assetHashes.sorted() {let bytes=try AssetStore.verifiedData(hash:hash,root:root.appendingPathComponent("assets"));assetInventory[hash]=bytes.count;assetBytes+=bytes.count}
        try replaceRows(rows);library=value
        let context=self.context;try context.performAndWait {try context.save()}
        validatedAssetHashes=graph.assetHashes;searchDocuments=graph.searchDocuments;causalProjection=graph.causalProjection
        protection.committed(graph.assetHashes);cacheEpoch=protection.currentCommitEpoch
        let inventory:[String:Any]=["fixture":"8C-fixed-grid-v1","livePages":10000,"deletedPages":2,"fullAncestorsPerPage":20,"rowCounts":kindCounts,"payloadBytes":kindBytes,"uniqueAssetBytes":assetBytes,"assets":assetInventory,"orderedRowSHA256":digest.finalize().map{String(format:"%02x",$0)}.joined(),"nativeImageDimensions":[2048,1536],"liveImages":100,"historicalOnlyImages":100,"drawings":100,"fontVersions":1,"sourceDeviceID":value.deviceID.uuidString]
        try JSONSerialization.data(withJSONObject:inventory,options:[.sortedKeys,.prettyPrinted]).write(to:root.appendingPathComponent("corpus-inventory.json"),options:.atomic)
    }
    func seedPerformancePages(notes count:Int,pagesPerNote:Int) throws {
        var value=library,rows:[RecordRow]=[]
        value.notes=[]
        for n in 0..<count {
            let noteID=UUID(),ids=(0..<pagesPerNote).map{_ in UUID()}
            value.notes.append(Note(id:noteID,title:"Corpus \(n)",orderKey:Int64(n),pageIDs:ids))
            for (i,id) in ids.enumerated() {
                var page=PageSnapshot(id:id,noteID:noteID,orderKey:Int64(i))
                var content=PageContent();content.textBlocks=[TextBlock(text:"Äß e\u{301} 👩🏽‍💻 "+String(repeating:"text ",count:30)+(i==99 ? "late needle" : "ordinary"))]
                let revision=PageRevision(id:page.currentRevisionID,pageID:id,parentRevisionIDs:[],deviceID:value.deviceID,sequence:Int64(n*pagesPerNote+i+1),createdAt:Date(timeIntervalSince1970:100),contentHash:AssetStore.hash(try encoder.encode(content)),content:content,reason:.edit)
                page.content=PageContent()
                rows.append(.init(key:id.uuidString,kind:"page",payload:try encoder.encode(page)))
                rows.append(.init(key:revision.id.uuidString,kind:"revision",payload:try encoder.encode(revision)))
            }
        }
        value.sequence=Int64(count*pagesPerNote)
        rows.append(.init(key:"library",kind:"library",payload:try encoder.encode(value)))
        let graph=try Self.validateGraph(rows)
        try replaceRows(rows);library=value
        let context=self.context;try context.performAndWait {try context.save()}
        validatedAssetHashes=graph.assetHashes;searchDocuments=graph.searchDocuments;causalProjection=graph.causalProjection
        protection.committed(graph.assetHashes);cacheEpoch=protection.currentCommitEpoch
    }
}


extension NotebookFeatureTests {
    func testSearchProjectionTracksExactEditsTrashRestoreAndFailedMutation() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Cafe\u{301} 😀 original")]
        let note=try await store.createNote(title:"Search",contents:[content])
        var hits=try await store.search(query:"CAFÉ",scope:"notes");XCTAssertEqual(hits.map(\.id),note.note.pageIDs)
        let page=try await store.openPage(id:note.pages[0].id)
        content.textBlocks[0].text="Replacement exact e\u{301}"
        _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        hits=try await store.search(query:"original",scope:"notes");XCTAssertTrue(hits.isEmpty)
        hits=try await store.search(query:"replacement",scope:"notes");XCTAssertEqual(hits.count,1)
        XCTAssertTrue(hits[0].snippet.unicodeScalars.elementsEqual(content.textBlocks[0].text.unicodeScalars))
        try await store.trash(noteID:note.note.id)
        hits=try await store.search(query:"replacement",scope:"notes");XCTAssertTrue(hits.isEmpty)
        hits=try await store.search(query:"replacement",scope:"trash");XCTAssertEqual(hits.count,1)
        try await store.restore(noteID:note.note.id)
        hits=try await store.search(query:"replacement",scope:"notes");XCTAssertEqual(hits.count,1)
        var invalid=content;invalid.textBlocks[0].fontSize = .nan
        let latest=try await store.openPage(id:page.id)
        do {_ = try await store.commit(.init(pageID:page.id,expectedRevisionID:latest.currentRevisionID,content:invalid));XCTFail("invalid delta accepted")} catch {}
        hits=try await store.search(query:"replacement",scope:"notes");XCTAssertEqual(hits.count,1)
        let reopened=try await NotebookStore.open(root:store.root)
        hits=try await reopened.search(query:"replacement",scope:"notes");XCTAssertEqual(hits.count,1)
    }
}


extension NotebookFeatureTests {
    func testSearchAndAuthoredDeltaRejectStaleSameRootActor() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let first=try await NotebookStore.open(root:root)
        var content=PageContent();content.textBlocks=[TextBlock(text:"before")]
        let note=try await first.createNote(title:"Shared",contents:[content])
        let second=try await NotebookStore.open(root:root),page=note.pages[0]
        var hits=try await second.search(query:"before",scope:"notes");XCTAssertEqual(hits.count,1)
        content.textBlocks[0].text="other actor committed"
        _ = try await first.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:content))
        hits=try await second.search(query:"other actor",scope:"notes");XCTAssertEqual(hits.count,1)
        var stale=content;stale.textBlocks[0].text="must not overwrite"
        do {_ = try await second.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:stale));XCTFail("stale revision accepted")} catch {XCTAssertEqual(error as? NotebookError,.revisionConflict)}
        let latest=try await first.openPage(id:page.id);XCTAssertEqual(latest.content.textBlocks[0].text,"other actor committed")
        try await second.trash(noteID:note.note.id)
        hits=try await first.search(query:"other actor",scope:"notes");XCTAssertTrue(hits.isEmpty)
        try await first.restore(noteID:note.note.id)
        hits=try await second.search(query:"other actor",scope:"notes");XCTAssertEqual(hits.count,1)
    }
}

extension NotebookFeatureTests {
    func testDismissedKeyboardStaysDismissedDuringTurnPreparation() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"NEXT Ü ✓")]
        let note=try await store.createNote(title:"Dismissed keyboard",contents:[content,PageContent()])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.layoutIfNeeded();try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        let controller=try XCTUnwrap(text.delegate as? PageCanvasController)
        XCTAssertNotNil(controller.commandBar.window)
        XCTAssertGreaterThanOrEqual(controller.commandBar.bounds.height,44)
        XCTAssertNil(text.inputAccessoryView)
        text.selectedRange=NSRange(location:2,length:3);let selection=text.selectedRange
        XCTAssertTrue(text.resignFirstResponder());try await Task.sleep(for:.milliseconds(100))
        controller.refresh();try await session.leave();controller.refresh()
        XCTAssertFalse(text.isFirstResponder);XCTAssertEqual(text.selectedRange,selection)
        let hiddenCommands=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in controller.commandBar.isHidden && controller.commandBar.bounds.height == 0},object:nil)
        await fulfillment(of:[hiddenCommands],timeout:2)
        session.retainsTypingFocusDuringTurn=true;session.navigationLocked=true;controller.refresh()
        XCTAssertFalse(text.isFirstResponder)
        session.retainsTypingFocusDuringTurn=false;session.navigationLocked=false;controller.refresh()
        XCTAssertFalse(text.isFirstResponder);XCTAssertEqual(text.selectedRange,selection)
    }
}

extension NotebookFeatureTests {
    func testAccessoryFollowsWindowContentSizeWithoutReplacingEditor() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Large controls Ä 👩🏽‍💻")]
        let note=try await store.createNote(title:"Accessory sizing",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        window.frame=CGRect(x:0,y:0,width:320,height:800)
        host.view.layoutIfNeeded();try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        let controller=try XCTUnwrap(text.delegate as? PageCanvasController)
        let accessory=controller.commandBar,originalHeight=accessory.bounds.height
        var responders=[UIResponder](),next: UIResponder?=accessory
        while let current=next,responders.count<20 {responders.append(current);next=current.next}
        print("ACCESSORY_LIFECYCLE children=\(controller.children.map {String(reflecting:type(of:$0))}) chain=\(responders.map {String(reflecting:type(of:$0))}) window=\(String(describing:accessory.window))")
        func hostInView(_ view: UIView) -> UIHostingController<AnyView>? {
            var responder: UIResponder?=view
            while let current=responder {if let host=current as? UIHostingController<AnyView> {return host};responder=current.next}
            return view.subviews.lazy.compactMap {hostInView($0)}.first
        }
        let commands=try XCTUnwrap(hostInView(accessory))
        XCTAssertTrue(commands.parent === controller)
        print("ACCESSORY_PARENT \(String(describing:commands.parent))")
        text.selectedRange=NSRange(location:2,length:3);let selected=text.selectedRange
        defer {window.traitOverrides.preferredContentSizeCategory = .unspecified}
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        window.layoutIfNeeded();commands.view.setNeedsLayout();commands.view.layoutIfNeeded()
        // Require the rendered bar and hosted content to settle above the native glyph floor.
        let symbolTraits=UITraitCollection(preferredContentSizeCategory:.accessibilityExtraExtraExtraLarge)
        let symbolConfiguration=UIImage.SymbolConfiguration(font:UIFont.preferredFont(forTextStyle:.body,compatibleWith:symbolTraits))
        let requiredHeight=ceil(max(44,(EditorCommandSymbol.allCases.compactMap {UIImage(systemName:$0.rawValue,withConfiguration:symbolConfiguration)?.size.height}.max() ?? 0)+8))
        let deadline=ContinuousClock.now.advanced(by:.seconds(5))
        var stableSamples=0
        while ContinuousClock.now<deadline && stableSamples<10 {
            try await Task.sleep(for:.milliseconds(50))
            stableSamples=accessory.bounds.height>=requiredHeight && commands.view.bounds.height>=requiredHeight ? stableSamples+1 : 0
        }
        XCTAssertEqual(stableSamples,10,"Accessory and hosted content must retain the glyph floor across settled layouts")
        print("ACCESSORY_SIZED windowOrigin=true window=\(window.traitCollection.preferredContentSizeCategory.rawValue) controller=\(commands.traitCollection.preferredContentSizeCategory.rawValue) view=\(commands.view.traitCollection.preferredContentSizeCategory.rawValue) frame=\(accessory.frame) intrinsic=\(accessory.intrinsicContentSize) preferred=\(commands.preferredContentSize)")
        XCTAssertGreaterThan(accessory.bounds.height,originalHeight)
        let symbolFont=UIFont.preferredFont(forTextStyle:.body,compatibleWith:commands.traitCollection)
        for symbol in EditorCommandSymbol.allCases {
            let symbolHeight=try XCTUnwrap(UIImage(systemName:symbol.rawValue,withConfiguration:UIImage.SymbolConfiguration(font:symbolFont))).size.height
            XCTAssertGreaterThanOrEqual(accessory.bounds.height,ceil(max(44,symbolHeight+8)),"Native \(symbol.rawValue) glyph plus vertical padding must fit")
        }
        let availableWidth=controller.view.safeAreaLayoutGuide.layoutFrame.width
        XCTAssertEqual(window.bounds.width,320,accuracy:0.5)
        XCTAssertGreaterThan(availableWidth,0)
        XCTAssertEqual(accessory.bounds.width,availableWidth,accuracy:0.5)
        let capture=UIGraphicsImageRenderer(bounds:host.view.bounds).image {_ in host.view.drawHierarchy(in:host.view.bounds,afterScreenUpdates:true)}
        let attachment=XCTAttachment(image:capture);attachment.name="Native 320pt window AX command bar";attachment.lifetime = .keepAlways;add(attachment)
        let fitted=commands.sizeThatFits(in:CGSize(width:availableWidth,height:800))
        print("COMMAND_BAR_320_WINDOW available=\(availableWidth) frame=\(accessory.frame) fitted=\(fitted)")
        XCTAssertLessThanOrEqual(fitted.width,availableWidth)
        XCTAssertGreaterThanOrEqual(accessory.bounds.height,ceil(fitted.height))
        XCTAssertGreaterThanOrEqual(commands.sizeThatFits(in:CGSize(width:availableWidth,height:1000)).height,commands.preferredContentSize.height)
        XCTAssertNil(text.inputAccessoryView);XCTAssertTrue(text.isFirstResponder)
        XCTAssertEqual(text.selectedRange,selected);XCTAssertEqual(session.activeContent,content)
        let largeHeight=accessory.bounds.height
        let shrank=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in accessory.bounds.height<largeHeight},object:nil)
        window.traitOverrides.preferredContentSizeCategory = .large
        window.layoutIfNeeded();commands.view.setNeedsLayout();commands.view.layoutIfNeeded()
        await fulfillment(of:[shrank],timeout:5)
        XCTAssertLessThan(accessory.bounds.height,largeHeight);XCTAssertGreaterThanOrEqual(accessory.bounds.height,44)
        XCTAssertNil(text.inputAccessoryView);XCTAssertTrue(text.isFirstResponder)
        XCTAssertEqual(text.selectedRange,selected);XCTAssertEqual(session.activeContent,content)
    }
}

extension NotebookFeatureTests {
    func testPaperContextFollowsActiveDraftAndKeepsWindowsIndependent() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var ivory=PageContent();ivory.style.paper="ivory";ivory.textBlocks=[TextBlock(text:"Keep e\u{301} 👩🏽‍💻")]
        var rose=PageContent();rose.style.paper="rose"
        let note=try await store.createNote(title:"Paper",contents:[ivory,rose])
        let first=EditorSession(store:store,snapshot:note),second=EditorSession(store:store,snapshot:note)
        func appearance(_ session: EditorSession?) -> PaperAppearance {PaperAppearance(activePaper:session?.activeContent.style.paper,defaultPaper:"cream")}
        XCTAssertEqual(appearance(nil).paper,"cream")
        XCTAssertEqual(appearance(first).paper,"ivory")
        first.select(pageID:note.pages[1].id)
        XCTAssertEqual(appearance(first).paper,"rose");XCTAssertEqual(appearance(second).paper,"ivory")
        var changed=first.activeContent;changed.style.paper="classic";first.setDraft(changed,pageID:first.activePageID)
        XCTAssertEqual(appearance(first).paper,"classic");XCTAssertEqual(second.activeContent,ivory)
        for paper in ["classic","cream","rose","ivory","unknown"] {
            XCTAssertEqual(PaperAppearance(defaultPaper:paper).uiColor,PageRenderer.paperColor(paper))
        }
        // Words are selected while typing only; outside it a refresh clears what was left selected.
        try await second.setMode(.typing)
        let controller=PageCanvasController(session:second);controller.loadViewIfNeeded()
        let text=try XCTUnwrap(controller.page.subviews.compactMap{$0 as? UITextView}.first)
        text.selectedRange=NSRange(location:2,length:3)
        controller.setPaperAppearance(PaperAppearance(defaultPaper:"rose"))
        controller.refresh()
        XCTAssertTrue(controller.page.subviews.contains{$0 === text})
        XCTAssertEqual(text.selectedRange,NSRange(location:2,length:3))
        XCTAssertEqual(second.activeContent,ivory)
    }
}


@MainActor @Observable private final class IndexContinuityState {
    var presented=false
}
private struct IndexContinuityFixture: View {
    let session: EditorSession
    let notes: [Note]
    @Bindable var state: IndexContinuityState
    var body: some View {
        SpreadWorkspace(session:session,notes:notes,indexIsPresented:state.presented,indexPaper:AnyView(Text("Index").frame(maxWidth:.infinity,maxHeight:.infinity).background(.white)),onIndex:{state.presented.toggle()},onSelect:{_ in},onAdd:{})
            .environment(\.horizontalSizeClass,.regular)
    }
}

extension NotebookFeatureTests {
    func testIndexIsUnnumberedAndContentLeavesReserveCommandMargin() {
        let ids=[UUID(),UUID(),UUID()]
        let notes=[Note(title:"Index fixture",orderKey:0,pageIDs:ids)]
        let pair=NotebookSearch.spreadIDs(active:ids[1],notes:notes)
        let index=BookPresentation(size:CGSize(width:1032,height:1165),regular:true,accessibility:false,indexPresented:true)
        XCTAssertTrue(index.spread);XCTAssertTrue(index.indexPresented)
        XCTAssertEqual(index.leafPageNumbers(active:2,leading:1,trailing:3),[nil,2])
        let pairPresentation=BookPresentation(size:CGSize(width:1200,height:800),regular:true,accessibility:false)
        XCTAssertEqual(pairPresentation.leafPageNumbers(active:3,leading:2,trailing:nil,activeOnRight:true),[2,3])
        XCTAssertEqual(pairPresentation.leafPageNumbers(active:2,leading:nil,trailing:3),[2,3])
        XCTAssertEqual(pairPresentation.leafPageNumbers(active:1,leading:nil,trailing:nil,activeOnRight:true),[nil,1])
        XCTAssertEqual(pairPresentation.contentFrames[0].height,766)
        XCTAssertEqual(pairPresentation.contentFrames[0].minX,pairPresentation.pages[0].minX+52)
        XCTAssertEqual(pairPresentation.contentFrames[1].minX,pairPresentation.pages[1].minX)
        let compactIndex=BookPresentation(size:CGSize(width:440,height:900),regular:false,accessibility:false,indexPresented:true)
        XCTAssertEqual(compactIndex.leafPageNumbers(active:2,leading:1,trailing:3),[nil])
        XCTAssertEqual(index.pages.first?.minX,0);XCTAssertEqual(index.pages.last?.maxX,1032)
        XCTAssertEqual(index.contentFrames[1].maxX,index.pages[1].maxX-52)
        XCTAssertEqual(index.binding(offset:CGPoint(x:0,y:500),enlarged:false).height,1165)
        XCTAssertEqual(NotebookSearch.spreadIDs(active:ids[1],notes:notes).left,pair.left)
        XCTAssertEqual(NotebookSearch.spreadIDs(active:ids[1],notes:notes).right,pair.right)
        XCTAssertEqual(LibraryRules.displayNumbers(notes:notes)[ids[1]],2)
        XCTAssertFalse(BookPresentation(size:index.size,regular:true,accessibility:true,indexPresented:true).spread)
    }
}


@MainActor @Observable private final class IndexCommandProbeState {
    var enabled: Bool?
}
private struct IndexCommandProbe: View {
    @Environment(\.isEnabled) private var enabled
    let state: IndexCommandProbeState
    var body: some View {
        Button("Export and recovery") {}.onAppear {state.enabled=enabled}.onChange(of:enabled) {_,value in state.enabled=value}
    }
}
extension NotebookFeatureTests {
    func testUnavailableRetainedDraftKeepsIndexCommandsEnabled() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Retained e\u{301} 👩🏽‍💻")]
        let note=try await store.createNote(title:"Retained recovery",contents:[content])
        let session=EditorSession(store:store,snapshot:note)
        content.textBlocks[0].text += " unsaved";session.setDraft(content,pageID:session.activePageID,markedText:true)
        try await store.trash(noteID:note.note.id);try await session.refresh()
        XCTAssertTrue(session.isUnavailable);XCTAssertFalse(session.draftLeases.isEmpty)
        let state=IndexCommandProbeState()
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene)
        let host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],indexIsPresented:true,indexPaper:AnyView(IndexCommandProbe(state:state)),onIndex:{},onSelect:{_ in},onAdd:{}).environment(\.horizontalSizeClass,.compact))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        try await Task.sleep(for:.milliseconds(150));host.view.layoutIfNeeded()
        XCTAssertEqual(state.enabled,true,"Recovery actions on the index must remain enabled when its retained editor is unavailable")
        XCTAssertEqual(Array(session.activeContent.textBlocks[0].text.utf8),Array(content.textBlocks[0].text.utf8))
        XCTAssertEqual(session.saveState,.conflict)
    }
}

extension NotebookFeatureTests {
    func testLeafTurnCompletionCancellationAndStaleToken() {
        let source=UUID(),target=UUID(),token=UUID()
        var turn=LeafTurnTransaction(token:token,source:source,target:target)
        XCTAssertNil(turn.finish(token:UUID(),completed:true))
        XCTAssertEqual(turn.finish(token:token,completed:true),target)
        XCTAssertNil(turn.finish(token:token,completed:true),"A native completion commits at most once")
        turn=LeafTurnTransaction(token:token,source:target,target:source)
        XCTAssertNil(turn.finish(token:token,completed:false))
        XCTAssertNil(turn.finish(token:token,completed:true),"Cancelled turns cannot later commit")
    }
    // Feedback on Build 28: a turned leaf is heard. A turn let go halfway is not, and with the setting off no turn is.
    func testOnlyACompletedTurnIsHeardWhileTheSettingIsOn() throws {
        let player=PageTurnSound.play;defer {PageTurnSound.play=player}
        var plays=0;PageTurnSound.play={plays+=1}
        let suite="PageTurnSoundTests.\(UUID().uuidString)",defaults=try XCTUnwrap(UserDefaults(suiteName:suite));defer {defaults.removePersistentDomain(forName:suite)}
        PageTurnSound.turnEnded(completed:true,defaults:defaults);XCTAssertEqual(plays,1,"A completed turn is heard, the setting on by default")
        PageTurnSound.turnEnded(completed:false,defaults:defaults);XCTAssertEqual(plays,1,"A cancelled turn is not")
        defaults.set(false,forKey:"pageTurnSound")
        PageTurnSound.turnEnded(completed:true,defaults:defaults);XCTAssertEqual(plays,1,"With the setting off a completed turn is not heard either")
        defaults.set(true,forKey:"pageTurnSound")
        PageTurnSound.turnEnded(completed:true,defaults:defaults);XCTAssertEqual(plays,2)
    }
    func testLeafPlanUsesPhysicalSpreadsAndFallbackGeometry() {
        let ids=(0..<7).map{_ in UUID()},notes=[Note(title:"Leaves",orderKey:0,pageIDs:ids)]
        let spread=BookPresentation(size:CGSize(width:1200,height:800),regular:true,accessibility:false)
        let plan=LeafTurnPlan(active:ids[2],notes:notes,presentation:spread)
        XCTAssertTrue(plan.centerSpine)
        XCTAssertEqual(plan.previous,ids[0]);XCTAssertEqual(plan.next,ids[3])
        XCTAssertNil(plan.direction(to:ids[1]),"Activating the other visible side is not a turn")
        XCTAssertNil(plan.direction(to:ids[6]),"An index jump is not a physical turn")
        XCTAssertEqual(plan.direction(to:ids[3]),.forward)
        XCTAssertEqual(plan.direction(to:ids[0]),.reverse)
        let bent=BookPresentation(size:CGSize(width:1400,height:900),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:450,y:0,width:60,height:900),division:true)])
        XCTAssertTrue(LeafTurnPlan(active:ids[2],notes:notes,presentation:bent).centerSpine,"A device bent along its fold keeps two equal leaves and the curl around the middle")
        let stacked=BookPresentation(size:CGSize(width:900,height:1000),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:0,y:450,width:900,height:60),division:true)])
        XCTAssertFalse(LeafTurnPlan(active:ids[2],notes:notes,presentation:stacked).centerSpine)
    }
    func testLeafPreparationIdentityIncludesGeometryStoreRestoreContentAndViewport() {
        let presentation=BookPresentation(size:CGSize(width:440,height:900),regular:false,accessibility:false)
        let key=LeafPreparationKey(store:UUID(),restore:0,revision:0,active:UUID(),presentation:presentation,offset:.zero,enlarged:false,density:3,contents:[:])
        var changed=key;changed.store=UUID();XCTAssertNotEqual(key,changed)
        changed=key;changed.restore=1;XCTAssertNotEqual(key,changed)
        changed=key;changed.presentation.size.width += 1;XCTAssertNotEqual(key,changed)
        changed=key;changed.offset.y=1;XCTAssertNotEqual(key,changed)
        changed=key;changed.enlarged=true;XCTAssertNotEqual(key,changed)
        changed=key;changed.density=2;XCTAssertNotEqual(key,changed)
        changed=key;changed.dynamicType = .accessibility3;XCTAssertNotEqual(key,changed)
        changed=key;changed.contents[UUID()]=PageContent();XCTAssertNotEqual(key,changed)
    }
}

extension NotebookFeatureTests {
    func testPreparedLeavesAreBoundedDenseAndCancelBeforePublication() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Exact e\u{301} 👩🏽‍💻")]
        let points=[CGPoint(x:60,y:100),CGPoint(x:180,y:140)].enumerated().map {index,point in PKStrokePoint(location:point,timeOffset:Double(index)*0.1,size:CGSize(width:3,height:3),opacity:1,force:1,azimuth:0,altitude:.pi/2)}
        let drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:points,creationDate:Date(timeIntervalSince1970:0)))])
        let assets=await store.assets
        content.drawingAssetHash=try await assets.finalize(assets.stage(data:drawing.dataRepresentation()))
        let note=try await store.createNote(title:"Leaf fixture",contents:Array(repeating:content,count:7))
        let editor=EditorSession(store:store,snapshot:note),active=note.pages[2].id
        let key=LeafPreparationKey(store:store.identity,restore:0,revision:0,active:active,presentation:BookPresentation(size:CGSize(width:1200,height:800),regular:true,accessibility:false),offset:.zero,enlarged:false,density:2,contents:[:])
        let leaves=try await NotebookFrozenRenderer.leaves(key:key,notes:[note.note],sessions:[note.note.id:editor],store:store)
        XCTAssertEqual(leaves.targets.count,3);XCTAssertEqual(leaves.images.count,6)
        XCTAssertEqual(leaves.images[0].cgImage?.width,1200);XCTAssertEqual(leaves.images[0].scale,2)
        XCTAssertEqual(editor.activeContent,content);XCTAssertEqual(editor.activePageID,note.pages[0].id)
        let task=Task {try await NotebookFrozenRenderer.leaves(key:key,notes:[note.note],sessions:[note.note.id:editor],store:store)}
        task.cancel()
        do {_=try await task.value;XCTFail("Cancelled preparation published leaves")} catch {XCTAssertTrue(error is CancellationError)}
    }
    func testNativeCenterAndSingleSpineContainmentAndOneCompletion() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"Source Äß e\u{301} 👩🏽‍💻")]
        let note=try await store.createNote(title:"Native leaves",contents:Array(repeating:content,count:7))
        let editor=EditorSession(store:store,snapshot:note)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),root=UIViewController();window.rootViewController=root;window.makeKeyAndVisible()
        defer {window.isHidden=true}
        for center in [false,true] {
            print("LEAF_NATIVE begin center=\(center)")
            let size=center ? CGSize(width:1200,height:800) : CGSize(width:440,height:800)
            let key=LeafPreparationKey(store:store.identity,restore:0,revision:0,active:note.pages[2].id,presentation:BookPresentation(size:size,regular:center,accessibility:false),offset:.zero,enlarged:false,density:1,contents:[:])
            let leaves=try await NotebookFrozenRenderer.leaves(key:key,notes:[note.note],sessions:[note.note.id:editor],store:store)
            print("LEAF_NATIVE prepared")
            let destination=try XCTUnwrap(leaves.plan.next)
            let completed=expectation(description:center ? "Center native forward" : "Single native forward")
            var count=0
            let controller=LeafPagerController(leaves:leaves,destination:destination,onBegin:{_,_ in true},onFinish:{token,target,finished in
                XCTAssertEqual(token,leaves.token);XCTAssertEqual(target,destination);XCTAssertTrue(finished);count+=1;completed.fulfill()
            })
            print("LEAF_NATIVE initialized")
            root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
            print("LEAF_NATIVE mounted")
            controller.view.frame=CGRect(origin:.zero,size:size);controller.view.setNeedsLayout();controller.view.layoutIfNeeded()
            XCTAssertTrue(controller.pager.parent === controller)
            XCTAssertEqual(controller.pager.transitionStyle,.pageCurl);XCTAssertEqual(controller.pager.navigationOrientation,.horizontal)
            XCTAssertEqual(controller.pager.spineLocation,center ? .mid : .min)
            XCTAssertEqual(controller.pager.isDoubleSided,center);XCTAssertEqual(controller.pager.viewControllers?.count,center ? 2 : 1)
            print("LEAF_NATIVE laid out")
            try await Task.sleep(for:.milliseconds(160))
            print("LEAF_NATIVE screenshot")
            let image=UIGraphicsImageRenderer(bounds:controller.view.bounds).image {_ in controller.view.drawHierarchy(in:controller.view.bounds,afterScreenUpdates:false)}
            let attachment=XCTAttachment(image:image);attachment.name=center ? "Native center curl in flight" : "Native single curl in flight";attachment.lifetime = .keepAlways;add(attachment)
            print("LEAF_NATIVE wait completion")
            await fulfillment(of:[completed],timeout:4)
            print("LEAF_NATIVE completed")
            controller.pageViewController(controller.pager,didFinishAnimating:true,previousViewControllers:[],transitionCompleted:true)
            XCTAssertEqual(count,1);XCTAssertEqual(editor.activeContent,content)
            controller.invalidate();controller.willMove(toParent:nil);controller.view.removeFromSuperview();controller.removeFromParent()
        }
    }
}

extension NotebookFeatureTests {
    func testNativePagerSynchronousContract() throws {
        let ids=(0..<3).map{_ in UUID()},notes=[Note(title:"Synchronous contract",orderKey:0,pageIDs:ids)]
        let presentation=BookPresentation(size:CGSize(width:440,height:800),regular:false,accessibility:false)
        let key=LeafPreparationKey(store:UUID(),restore:0,revision:0,active:ids[1],presentation:presentation,offset:.zero,enlarged:false,density:1,contents:[:])
        let image=UIGraphicsImageRenderer(size:CGSize(width:440,height:800)).image {context in UIColor.white.setFill();context.fill(CGRect(x:0,y:0,width:440,height:800))}
        let leaves=PreparedLeaves(key:key,plan:LeafTurnPlan(active:ids[1],notes:notes,presentation:presentation),targets:ids,images:Array(repeating:image,count:3),current:1)
        let root=UIViewController(),controller=LeafPagerController(leaves:leaves,destination:nil,onBegin:{_,_ in true},onFinish:{_,_,_ in})
        root.loadViewIfNeeded();root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
        XCTAssertFalse(controller.pager.isDoubleSided);XCTAssertEqual(controller.pager.viewControllers?.count,1)
        controller.view.frame=CGRect(x:0,y:0,width:440,height:800);controller.view.layoutIfNeeded()
        XCTAssertFalse(controller.pager.gestureRecognizers.isEmpty)
        XCTAssertTrue(controller.pager.gestureRecognizers.allSatisfy{$0.view === controller.view})
        XCTAssertTrue(controller.view.hitTest(CGPoint(x:370,y:400),with:nil) === controller.view)
        XCTAssertNil(controller.view.hitTest(CGPoint(x:200,y:400),with:nil),"The live editor owns the page interior")
        XCTAssertNil(controller.view.hitTest(CGPoint(x:420,y:100),with:nil),"Outer commands keep gesture ownership")
        controller.invalidate()
    }
}

extension NotebookFeatureTests {
    func testUnsupportedPaneTransitionKeepsWholeSpreadAndDestinationFrames() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var contents=Array(repeating:PageContent(),count:5);contents[3].style.paper="rose";contents[4].style.paper="cream"
        let note=try await store.createNote(title:"Reserved panes",contents:contents),editor=EditorSession(store:store,snapshot:note)
        // Two panes one above the other, as on a device standing folded: there is no spine to curl around.
        let layouts=[BookPresentation(size:CGSize(width:900,height:1400),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:0,y:650,width:900,height:60),division:true)])]
        for layout in layouts {
            let plan=LeafTurnPlan(active:note.pages[2].id,notes:[note.note],presentation:layout)
            XCTAssertTrue(layout.spread);XCTAssertFalse(plan.supportsCurl)
            XCTAssertEqual(plan.frame,CGRect(origin:.zero,size:layout.size))
            let source=try await NotebookFrozenRenderer.image(activeID:note.pages[2].id,notes:[note.note],sessions:[note.note.id:editor],store:store,presentation:layout)
            let target=try XCTUnwrap(plan.next)
            XCTAssertEqual(target,note.pages[3].id)
            let destination=try await NotebookFrozenRenderer.image(activeID:target,notes:[note.note],sessions:[note.note.id:editor],store:store,presentation:layout)
            XCTAssertEqual(source.size,layout.size);XCTAssertEqual(destination.size,layout.size)
            let host=SnapshotTurnView(source:source,destination:destination,completion:{})
            host.frame=plan.frame;host.layoutIfNeeded()
            XCTAssertEqual(host.subviews.compactMap{$0 as? UIImageView}.map(\.frame),[plan.frame,plan.frame])
            for (index,paper) in ["rose","cream"].enumerated() {
                let leaf=layout.pages[index]
                let pixel=try XCTUnwrap(destination.cgImage?.cropping(to:CGRect(x:leaf.midX,y:leaf.minY+5,width:1,height:1)))
                var rgba=[UInt8](repeating:0,count:4)
                rgba.withUnsafeMutableBytes {bytes in CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(pixel,in:CGRect(x:0,y:0,width:1,height:1))}
                var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
                PageRenderer.paperColor(paper).getRed(&r,green:&g,blue:&b,alpha:&a)
                for (actual,expected) in zip(rgba.prefix(3),[r,g,b]) {XCTAssertEqual(Double(actual)/255,Double(expected),accuracy:0.02,"Destination leaf stays in its own reserved pane")}
            }
        }
    }
    func testATypedPageNumberNamesAPageOfTheBook() {
        let ids=(0..<12).map {_ in UUID()}
        XCTAssertEqual(PageOverview.page("1",in:ids),ids[0]);XCTAssertEqual(PageOverview.page(" 12 ",in:ids),ids[11]);XCTAssertEqual(PageOverview.page("007",in:ids),ids[6])
        XCTAssertEqual(PageOverview.page("١٢",in:ids),ids[11]);XCTAssertEqual(PageOverview.page("０７",in:ids),ids[6])
        for refused in ["","0","13","-1","x","1a","99999999999999999999999","-9223372036854775808"] {XCTAssertNil(PageOverview.page(refused,in:ids),refused)}
    }
    func testNativeLargeFolioMatchesFrozenFolio() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Folio",contents:[PageContent()]),editor=EditorSession(store:store,snapshot:note)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),root=UIViewController();window.rootViewController=root;window.makeKeyAndVisible();defer {window.isHidden=true}
        func inkBounds(_ image: UIImage) throws -> (top:Int,height:Int) {
            let cg=try XCTUnwrap(image.cgImage),w=cg.width,h=cg.height
            var bytes=[UInt8](repeating:0,count:w*h*4)
            bytes.withUnsafeMutableBytes {buffer in CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(cg,in:CGRect(x:0,y:0,width:w,height:h))}
            let rows=(0..<h).filter {y in (0..<w).contains {x in let i=(y*w+x)*4;return bytes[i]<100 && bytes[i+1]<100 && bytes[i+2]<100 && bytes[i+3]>128}}
            return (rows.first ?? 0,(rows.last ?? 0)-(rows.first ?? 0)+1)
        }
        var heights:[Int]=[]
        func live(_ folio: some View,size: DynamicTypeSize) async throws -> UIImage {
            let host=UIHostingController(rootView:folio.frame(width:440,height:90).background(.white).environment(\.dynamicTypeSize,size).ignoresSafeArea())
            host.overrideUserInterfaceStyle = .light;root.addChild(host);root.view.addSubview(host.view);host.didMove(toParent:root);host.view.frame=CGRect(x:0,y:0,width:440,height:90)
            defer {host.willMove(toParent:nil);host.view.removeFromSuperview();host.removeFromParent()}
            try await Task.sleep(for:.milliseconds(100));host.view.layoutIfNeeded()
            let format=UIGraphicsImageRendererFormat();format.scale=1
            return UIGraphicsImageRenderer(size:host.view.bounds.size,format:format).image {_ in host.view.drawHierarchy(in:host.view.bounds,afterScreenUpdates:true)}
        }
        for size in [DynamicTypeSize.large,.accessibility3] {
            let layout=BookPresentation(size:CGSize(width:440,height:900),regular:false,accessibility:size.isAccessibilitySize,footerHeight:90)
            let snapshot=try await NotebookFrozenRenderer.image(activeID:note.pages[0].id,notes:[note.note],sessions:[note.note.id:editor],store:store,presentation:layout,dynamicType:size)
            let frozen=UIImage(cgImage:try XCTUnwrap(snapshot.cgImage?.cropping(to:CGRect(x:0,y:810,width:440,height:90))))
            let frozenInk=try inkBounds(frozen)
            // The number a tap opens the overview from, also while the editor is disabled during a turn, looks as the turn picture draws it.
            for (label,image) in [("Live native folio",try await live(BookPageNumber(number:1),size:size)),("Tappable folio",try await live(BookPageNumber(number:1,onTap:{}),size:size)),
                                  ("Disabled tappable folio",try await live(BookPageNumber(number:1,onTap:{}).disabled(true),size:size))] {
                let liveInk=try inkBounds(image)
                XCTAssertEqual(Double(liveInk.height),Double(frozenInk.height),accuracy:2,label)
                XCTAssertEqual(Double(liveInk.top),Double(frozenInk.top),accuracy:2,"\(label): live and frozen folios keep the same vertical placement")
                let attachment=XCTAttachment(image:image);attachment.name="\(label) \(size)";attachment.lifetime = .keepAlways;add(attachment)
            }
            heights.append(frozenInk.height)
            let attachment=XCTAttachment(image:frozen);attachment.name="Frozen folio \(size)";attachment.lifetime = .keepAlways;add(attachment)
        }
        XCTAssertGreaterThan(heights[1],heights[0]*3/2)
    }
}


extension NotebookFeatureTests {
    func testActualOuterCornersKeepWritingAndCommandOwnership() {
        let hit=LeafHitView(frame:CGRect(x:0,y:0,width:1200,height:800))
        hit.edgeInsets=UIEdgeInsets(top:0,left:52,bottom:0,right:52)
        for broad in [true,false] {
            hit.broadEdges=broad
            for x:CGFloat in [1,51.9,1148.1,1199] {
                for y:CGFloat in [1,79.9,720.1,799] {XCTAssertTrue(hit.point(inside:CGPoint(x:x,y:y),with:nil))}
            }
            for point in [CGPoint(x:600,y:1),CGPoint(x:600,y:400),CGPoint(x:600,y:799),CGPoint(x:26,y:80),CGPoint(x:1174,y:80),CGPoint(x:26,y:720),CGPoint(x:1174,y:720)] {
                XCTAssertFalse(hit.point(inside:point,with:nil),"Binding, interior and rail keep ownership")
            }
            XCTAssertEqual(hit.point(inside:CGPoint(x:60,y:400),with:nil),broad)
            XCTAssertEqual(hit.point(inside:CGPoint(x:1140,y:400),with:nil),broad)
        }
        hit.broadEdges=false
        for x:CGFloat in [52,52.1,1148,1147.9] {
            for y:CGFloat in [1,40,79.9,720.1,760,799] {
                XCTAssertFalse(hit.point(inside:CGPoint(x:x,y:y),with:nil),"Writing starts immediately beyond the 52pt outer margin")
            }
        }
        hit.edgeInsets.left=0
        for point in [CGPoint(x:43.9,y:43.9),CGPoint(x:43.9,y:756.1)] {
            XCTAssertTrue(hit.point(inside:point,with:nil),"A single page keeps its existing left corner")
        }
        for point in [CGPoint(x:44,y:40),CGPoint(x:40,y:44),CGPoint(x:40,y:80),CGPoint(x:52,y:40)] {
            XCTAssertFalse(hit.point(inside:point,with:nil),"An unreserved left edge must not take more writing space")
        }
        hit.turning=true
        XCTAssertTrue(hit.point(inside:CGPoint(x:600,y:400),with:nil),"An active turn follows the finger across the sheet")
    }
    // Feedback from the iPhone Duo: in drawing mode a finger that draws takes the leaf only in the empty margin at the edge of the page.
    func testADrawingFingerTakesTheLeafInTheEmptyMarginOnly() {
        // The right page of the inner Duo display: 413 x 602 points at a scale of 0.602; the page overhangs its leaf by 10 points on each side.
        let margin=BookPresentation.visibleMargin(CGSize(width:413,height:602))
        XCTAssertEqual(margin,23.5,accuracy:0.5);XCTAssertEqual(BookPresentation.visibleMargin(CGSize(width:1000,height:1000)),44,"At most a finger wide")
        let hit=LeafHitView(frame:CGRect(x:0,y:0,width:826,height:602));hit.broadEdges=false;hit.drawingEdge=margin;hit.outerEdges=(true,true)
        for x in [1,margin-1,826-margin+1,825] {XCTAssertTrue(hit.point(inside:CGPoint(x:x,y:300),with:nil))}
        for x in [margin+1,413,826-margin-1] {XCTAssertFalse(hit.point(inside:CGPoint(x:x,y:300),with:nil),"The page beyond its margin keeps the ink")}
    }
    // On iPhone Duo the rail stands in the system column and the leaf has no rail margin. Its outer corners must not shrink to 44 pt for that.
    // Wish from the device: the binding of the open book lies where the device folds.
    // iPhone Duo, inner display lying flat: 951 points wide, the system keeps 84 on the right, the fold lies in the middle of the glass and is reported as inactive.
    func testTheBindingLiesOnTheFoldOfAFlatDevice() {
        let paper=CGSize(width:867,height:669)
        func fold(at x: CGFloat,active: Bool=false) -> BookPresentation.Exclusion {.init(frame:CGRect(x:x,y:0,width:0,height:669),division:true,active:active)}
        let flat=BookPresentation(size:paper,regular:true,accessibility:false,regions:[fold(at:475.5)],rail:0)
        XCTAssertTrue(flat.spread)
        XCTAssertEqual(flat.pages[0].maxX,476);XCTAssertEqual(flat.pages[1].minX,476,"Both leaves meet on the fold")
        XCTAssertEqual(flat.pages[0].width,flat.pages[1].width,"and are of one width, so the page still curls around the middle")
        XCTAssertEqual(flat.pages[1].maxX,867);XCTAssertEqual(flat.pages[0].minX,85,"The left side keeps a bare strip as wide as the system column on the right")
        XCTAssertTrue(BookPresentation.restsCentred(scale:BookPresentation.pageScale(flat.contentFrames[0].size),viewport:flat.contentFrames[0].size),"Only empty margin of the page hangs over the narrower leaf")
        // From the device: bent a little, the book showed one page on the left and nothing on the right. The fold is then reported as active and with a width.
        let bent=BookPresentation(size:paper,regular:true,accessibility:false,regions:[.init(frame:CGRect(x:445,y:0,width:61,height:669),division:true,active:true)],rail:0)
        XCTAssertEqual(bent.pages,flat.pages,"Bending the device moves nothing")
        // Folded the other way, as a stand, the two halves are still two panes.
        let stand=BookPresentation(size:CGSize(width:669,height:951),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:0,y:465,width:669,height:20),division:true,active:true)],rail:0)
        XCTAssertEqual(stand.pages.count,2);XCTAssertEqual(stand.pages[0].maxY,465);XCTAssertEqual(stand.pages[1].minY,485)
        let plain=BookPresentation(size:paper,regular:true,accessibility:false,rail:0)
        XCTAssertEqual(plain.pages[0].minX,0);XCTAssertEqual(plain.pages[0].maxX,433,"Without a fold the paper is halved as before")
        XCTAssertEqual(BookPresentation(size:paper,regular:true,accessibility:false,regions:[fold(at:0)],rail:0).pages,plain.pages,"A fold reported at the edge is not one")
        XCTAssertEqual(BookPresentation(size:CGSize(width:1194,height:834),regular:true,accessibility:false).pages[0].width,597)
    }
    func testTheBookFillsTheDisplayAndWhatIsWrittenKeepsItsPlace() {
        // Feedback from the iPhone Duo: the pages should have no margin around them. Inner display, 951 x 669 with a column of 84 at the right and a strip of 33 at the lower edge.
        let fold=BookPresentation.Exclusion(frame:CGRect(x:475.5,y:0,width:0,height:669),division:true,active:false)
        let before=BookPresentation(size:CGSize(width:867,height:636),regular:true,accessibility:false,regions:[fold],rail:0)
        let inner=BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold],rail:0,column:84,bottom:33)
        XCTAssertEqual(inner.written,before.pages);XCTAssertEqual(inner.contentFrames,before.contentFrames,"What is written stays where it was")
        XCTAssertEqual(inner.pages,[CGRect(x:1,y:0,width:475,height:669),CGRect(x:476,y:0,width:475,height:669)],"The leaves reach the edges of the display and still meet on the fold")
        XCTAssertEqual(inner.gutter.height,669,"The binding runs down to the edge")
        XCTAssertTrue(LeafTurnPlan(active:UUID(),notes:[],presentation:inner).centerSpine,"Two leaves of one width still curl around the middle")
        let bent=BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:445,y:0,width:61,height:669),division:true,active:true)],rail:0,column:84,bottom:33)
        XCTAssertEqual(bent.pages,inner.pages,"Bending the device moves nothing")
        // Outer display, 466 x 678: one leaf. The camera in the column must not cut the page.
        let camera=BookPresentation.Exclusion(frame:CGRect(x:400,y:0,width:66,height:60),division:false,active:true)
        let outer=BookPresentation(size:CGSize(width:466,height:678),regular:false,accessibility:false,regions:[camera],rail:0,column:84,bottom:21)
        XCTAssertEqual(outer.written,[CGRect(x:0,y:0,width:382,height:657)]);XCTAssertEqual(outer.pages,[CGRect(x:0,y:0,width:466,height:678)])
        XCTAssertEqual(outer.contentFrames,BookPresentation(size:CGSize(width:382,height:657),regular:false,accessibility:false,rail:0).contentFrames)
        // Standing with the fold across: only the lower leaf reaches the lower edge.
        let stand=BookPresentation(size:CGSize(width:669,height:951),regular:true,accessibility:false,regions:[.init(frame:CGRect(x:0,y:465,width:669,height:20),division:true,active:true)],rail:0,column:0,bottom:33)
        XCTAssertEqual(stand.pages[0],stand.written[0]);XCTAssertEqual(stand.pages[1].maxY,951);XCTAssertEqual(stand.written[1].maxY,918)
        // Without a column nothing changes.
        let pad=BookPresentation(size:CGSize(width:1194,height:834),regular:true,accessibility:false)
        XCTAssertEqual(pad.pages,pad.written)
        // The corners and edges that take hold of a leaf are measured from the written page, not from under the rail.
        let hit=LeafHitView(frame:CGRect(x:0,y:0,width:950,height:669));hit.outerEdges=(true,true);hit.reach=UIEdgeInsets(top:0,left:84,bottom:33,right:84)
        XCTAssertFalse(hit.point(inside:CGPoint(x:930,y:650),with:nil),"The lower corner under the column belongs to the rail")
        XCTAssertFalse(hit.point(inside:CGPoint(x:40,y:300),with:nil));XCTAssertTrue(hit.point(inside:CGPoint(x:850,y:650),with:nil));XCTAssertTrue(hit.point(inside:CGPoint(x:100,y:300),with:nil))
        XCTAssertTrue(hit.point(inside:CGPoint(x:850,y:570),with:nil),"The lower corner begins above the strip the system keeps")
        XCTAssertFalse(hit.point(inside:CGPoint(x:475,y:300),with:nil),"The middle of the page is left to the editor")
    }
    // A drag on the page beside that the system cancelled leaves its last translation behind. The next drag begins elsewhere and must start from zero, not jump by what was left.
    func testANewDragBesideThePageStartsFromZero() {
        let start=CGPoint(x:300,y:500),left=(start:start,moved:CGSize(width:0,height:-200))
        XCTAssertEqual(PageCanvasController.scrollStep(start:start,moved:CGSize(width:0,height:-230),after:left),CGSize(width:0,height:-30),"The same drag goes on from where it was")
        XCTAssertEqual(PageCanvasController.scrollStep(start:CGPoint(x:310,y:520),moved:CGSize(width:0,height:-24),after:left),CGSize(width:0,height:-24),"A new drag moves by its own way only")
    }
    func testASidewaysDragAsksForTheNextSheet() {
        XCTAssertEqual(PageCanvasController.turnStep(for:CGPoint(x:-60,y:10)),1);XCTAssertEqual(PageCanvasController.turnStep(for:CGPoint(x:60,y:-10)),-1)
        for drag in [CGPoint(x:-40,y:0),CGPoint(x:-60,y:50),CGPoint(x:0,y:-200),CGPoint.zero] {
            XCTAssertNil(PageCanvasController.turnStep(for:drag),"A short drag and a drag along the page do not turn it")
        }
        // The finger turns the page exactly where it draws nothing: in Draw only where the system is set to draw with the Pencil only. There is no switch of the app's own (Build 32).
        XCTAssertTrue(PageCanvasController.fingerMayTurn(mode:.drawing,strokeActive:false,pencilOnly:true))
        XCTAssertFalse(PageCanvasController.fingerMayTurn(mode:.drawing,strokeActive:false,pencilOnly:false),"Where no Pencil is paired, as on the Duo, the finger draws")
        XCTAssertFalse(PageCanvasController.fingerMayTurn(mode:.drawing,strokeActive:true,pencilOnly:true),"A running stroke keeps the page")
        for pencilOnly in [false,true] {
            XCTAssertTrue(PageCanvasController.fingerMayTurn(mode:.reading,strokeActive:false,pencilOnly:pencilOnly));XCTAssertTrue(PageCanvasController.fingerMayTurn(mode:.typing,strokeActive:false,pencilOnly:pencilOnly))
            XCTAssertFalse(PageCanvasController.fingerMayTurn(mode:.selecting,strokeActive:false,pencilOnly:pencilOnly),"In selection mode a drag moves a picture")
            for mode in EditorSession.Mode.allCases {XCTAssertEqual(PageCanvasController.fingerDraws(mode:mode,pencilOnly:pencilOnly),mode == .drawing && !pencilOnly)}
        }
        // One page in view: the neighbour. A spread shows the pages 1|2, 3|4 of the book at the places 1|2, 3|4, with place 0 alone on the right.
        for index in 0...5 {XCTAssertEqual(PageEditor.turnOffset(1,index:index,spread:false),1);XCTAssertEqual(PageEditor.turnOffset(-1,index:index,spread:false),-1)}
        XCTAssertEqual(PageEditor.turnOffset(1,index:0,spread:true),1);XCTAssertEqual(PageEditor.turnOffset(1,index:1,spread:true),2,"From the left page a drag passes the right one")
        XCTAssertEqual(PageEditor.turnOffset(1,index:2,spread:true),1)
        XCTAssertEqual(PageEditor.turnOffset(-1,index:1,spread:true),-1);XCTAssertEqual(PageEditor.turnOffset(-1,index:2,spread:true),-2,"From the right page a drag back passes the left one")
        XCTAssertEqual(PageEditor.turnOffset(-1,index:3,spread:true),-1)
    }
    func testOuterCornersStayFingerSizedOnALeafWithoutRailMargin() {
        let hit=LeafHitView(frame:CGRect(x:0,y:0,width:433,height:635))
        hit.broadEdges=false;hit.outerEdges=(left:false,right:true)
        for point in [CGPoint(x:433-30,y:60),CGPoint(x:433-51,y:79),CGPoint(x:433-30,y:635-60),CGPoint(x:433-6,y:6)] {
            XCTAssertTrue(hit.point(inside:point,with:nil),"A finger at the outer corner starts the turn")
        }
        for point in [CGPoint(x:433-53,y:60),CGPoint(x:433-30,y:81),CGPoint(x:433-30,y:317),CGPoint(x:216,y:317)] {
            XCTAssertFalse(hit.point(inside:point,with:nil),"Beside and below the corner the page takes the touch")
        }
        XCTAssertTrue(hit.point(inside:CGPoint(x:43,y:43),with:nil));XCTAssertFalse(hit.point(inside:CGPoint(x:48,y:60),with:nil),"The corner at the binding keeps its size")
    }
    func testCornerContactProbeFootprintKeepsWritingOutsideMargin() {
        let hit=LeafHitView(frame:CGRect(x:0,y:0,width:1344,height:980))
        hit.edgeInsets=UIEdgeInsets(top:0,left:52,bottom:0,right:52)
        hit.broadEdges=false
        // Replay routing7's 61 contact probes: radius37.152/6 steps at a 40pt inset.
        var offsets=[CGPoint.zero]
        for ring in 1...5 {
            for step in 0..<(ring*4) {
                let angle=Double(step)*2*Double.pi/Double(ring*4),radius=6.192*Double(ring)
                offsets.append(CGPoint(x:cos(angle)*radius,y:sin(angle)*radius))
            }
        }
        for right in [false,true] {
            for lower in [false,true] {
                let admitted=offsets.filter { offset in
                    let x=40+offset.x,y=40+offset.y
                    return hit.point(inside:CGPoint(x:right ? hit.bounds.width-x : x,y:lower ? hit.bounds.height-y : y),with:nil)
                }
                XCTAssertEqual(admitted.count,45,"Admit the measured contact footprint inside the command margin; 16 writing-side probes remain excluded")
            }
        }
    }
    func testCornerPreparationAllowsWritingModesWithoutInterruptingDraftGuards() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Corner guards",contents:[PageContent(),PageContent()])
        let editor=EditorSession(store:store,snapshot:note)
        for mode in EditorSession.Mode.allCases {
            try await editor.setMode(mode)
            XCTAssertTrue(NotebookView.canPrepareLeafTurn(editor),"Corners remain available in \(mode)")
        }
        editor.strokeActive=true;XCTAssertFalse(NotebookView.canPrepareLeafTurn(editor));editor.strokeActive=false
        let token=editor.beginAssetWrite(pageID:editor.activePageID)
        XCTAssertFalse(NotebookView.canPrepareLeafTurn(editor));editor.endAssetWrite(token)
        var content=editor.activeContent;content.textBlocks=[TextBlock(text:"Ä e\u{301} 👩🏽‍💻")]
        editor.setDraft(content,pageID:note.pages[1].id,markedText:true)
        XCTAssertFalse(NotebookView.canPrepareLeafTurn(editor),"Even a neighboring marked draft blocks preparation")
        XCTAssertTrue(editor.drafts[note.pages[1].id]!.markedText)
        editor.setDraft(content,pageID:note.pages[1].id)
        XCTAssertFalse(NotebookView.canPrepareLeafTurn(editor),"Wait for the existing save path")
        try await editor.flush()
        XCTAssertTrue(NotebookView.canPrepareLeafTurn(editor))
        XCTAssertEqual(editor.drafts[note.pages[1].id]!.content,content)
    }
}

extension NotebookFeatureTests {
    func testOddPaneSplitsIntoWholePointLeaves() {
        // The unfolded Duo leaves 867 points beside its status bar; halves of 433.5 cannot land on whole pixels.
        let book=BookPresentation(size:CGSize(width:867,height:635),regular:true,accessibility:false)
        XCTAssertTrue(book.spread)
        XCTAssertEqual(book.pages.map(\.minX),[0,433]);XCTAssertEqual(book.pages.map(\.width),[433,433])
        XCTAssertEqual(book.contentFrames.map(\.width),[381,381])
        XCTAssertTrue(LeafTurnPlan(active:UUID(),notes:[],presentation:book).centerSpine)
    }
    func testLiveLeavesFillTurnSnapshotFramesDespiteControllerInsets() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Leaf frames",contents:[PageContent(),PageContent(),PageContent()])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        final class Captured: @unchecked Sendable {var book: BookPresentation?}
        let captured=Captured()
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.horizontalSizeClass,.regular).onPreferenceChange(BookPresentationPreference.self) {captured.book=$0})
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        // The unfolded Duo keeps its status bar at the outer edge: 84 points beside the book, 34 below.
        let bar=UIEdgeInsets(top:0,left:0,bottom:34,right:84)
        host.additionalSafeAreaInsets.right=max(0,bar.right-window.safeAreaInsets.right)
        func canvases(_ c:UIViewController) -> [PageCanvasController] { (c as? PageCanvasController).map{[$0]} ?? c.children.flatMap(canvases) }
        func passives(_ c:UIViewController) -> [FrozenPaperController] { (c as? FrozenPaperController).map{[$0]} ?? c.children.flatMap(passives) }
        for (active,activeLeaf) in [(1,0),(2,1)] {
            session.select(pageID:note.pages[active].id)
            host.view.frame=CGRect(x:0,y:0,width:951,height:669);host.view.setNeedsLayout();host.view.layoutIfNeeded()
            let rendered=XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in passives(host).first?.image.image != nil},object:nil)
            await fulfillment(of:[rendered],timeout:5)
            try await Task.sleep(for:.milliseconds(400));host.view.layoutIfNeeded()
            let canvas=try XCTUnwrap(canvases(host).first),passive=try XCTUnwrap(passives(host).first),book=try XCTUnwrap(captured.book)
            let safe=host.view.safeAreaInsets
            XCTAssertTrue(book.spread);XCTAssertGreaterThanOrEqual(safe.right,bar.right)
            for injected in [UIEdgeInsets.zero,bar] {
                // However an inset reaches a hosted leaf, the page keeps the frame its turn snapshot is drawn in.
                canvas.additionalSafeAreaInsets=injected;passive.additionalSafeAreaInsets=injected
                for controller in [canvas,passive] as [UIViewController] {controller.view.setNeedsLayout();controller.view.layoutIfNeeded()}
                XCTAssertEqual(canvas.view.safeAreaInsets.right,injected.right,accuracy:0.5);XCTAssertEqual(passive.view.safeAreaInsets.right,injected.right,accuracy:0.5)
                for (page,scroll,leaf) in [(canvas.page,canvas.scroll,activeLeaf),(passive.image as UIView,passive.scroll,1-activeLeaf)] {
                    let live=page.convert(page.bounds,to:host.view),frame=book.contentFrames[leaf].offsetBy(dx:safe.left,dy:safe.top)
                    let context="leaf \(leaf), active page \(active+1), injected \(injected)"
                    // The page is fitted to the height of its leaf and rests centred in it; its viewport is the leaf.
                    XCTAssertEqual(live.midX,frame.midX,accuracy:0.5,context);XCTAssertEqual(live.minY,frame.minY,accuracy:0.5,context)
                    XCTAssertEqual(live.width,720*BookPresentation.pageScale(frame.size),accuracy:0.5,context);XCTAssertEqual(live.height,frame.height,accuracy:0.5,context)
                    XCTAssertEqual(scroll.frame.width,frame.width,accuracy:0.5,context);XCTAssertEqual(scroll.frame.height,frame.height,accuracy:0.5,context)
                }
                // Enlarged, the page scrolls on both axes; an inset must neither extend its scroll range nor move its indicators.
                session.largerReadingView=true;canvas.view.setNeedsLayout();canvas.view.layoutIfNeeded()
                XCTAssertGreaterThan(canvas.scroll.contentSize.width,canvas.scroll.bounds.width)
                XCTAssertEqual(canvas.scroll.adjustedContentInset,.zero);XCTAssertEqual(canvas.scroll.verticalScrollIndicatorInsets,.zero)
                session.largerReadingView=false;canvas.view.setNeedsLayout();canvas.view.layoutIfNeeded()
            }
        }
    }
}

extension NotebookFeatureTests {
    func testTurnSnapshotSurfaceFollowsActivePaperLikeTheRestingBook() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var classic=PageContent();classic.style.paper="classic"
        var rose=PageContent();rose.style.paper="rose"
        let note=try await store.createNote(title:"Papers",contents:[classic,classic,rose]),session=EditorSession(store:store,snapshot:note)
        // Tall enough that a strip of book stays beneath the page even when the page is fitted to its content width.
        let book=BookPresentation(size:CGSize(width:1200,height:1040),regular:true,accessibility:false)
        XCTAssertTrue(book.spread)
        let snapshot=try await NotebookFrozenRenderer.image(activeID:note.pages[1].id,notes:[note.note],sessions:[note.note.id:session],store:store,presentation:book)
        let image=try XCTUnwrap(snapshot.cgImage)
        func sample(_ point: CGPoint) -> [Double] {
            var pixel=[UInt8](repeating:0,count:4)
            let context=CGContext(data:&pixel,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image,in:CGRect(x:-point.x,y:-(CGFloat(image.height)-1-point.y),width:CGFloat(image.width),height:CGFloat(image.height)))
            return pixel.prefix(3).map(Double.init)
        }
        func components(_ paper: String) -> [Double] {
            var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0;PageRenderer.paperColor(paper).getRed(&r,green:&g,blue:&b,alpha:nil);return [r,g,b].map {Double($0*255)}
        }
        let passive=book.contentFrames[1],pageHeight=1000*BookPresentation.pageScale(passive.size)
        XCTAssertGreaterThan(passive.maxY-pageHeight,40)
        // The page keeps its own paper; the strip of book beneath it is common surface and follows the active page, as at rest.
        for (value,expected) in zip(sample(CGPoint(x:passive.minX+60,y:8)),components("rose")) {XCTAssertEqual(value,expected,accuracy:3)}
        for (value,expected) in zip(sample(CGPoint(x:passive.midX,y:(pageHeight+passive.maxY)/2)),components("classic")) {XCTAssertEqual(value,expected,accuracy:3)}
    }
}

extension NotebookFeatureTests {
    func testLiveLeavesReportTheirOwnPagesSoATurnSnapshotCanGiveWay() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Spreads",contents:(1...5).map {index in var content=PageContent();content.textBlocks=[TextBlock(text:"Seite \(index)")];return content})
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();session.select(pageID:note.pages[1].id)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let captured=LiveLeaves()
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.horizontalSizeClass,.regular).environment(\.liveLeaves,captured))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.frame=CGRect(x:0,y:0,width:1200,height:900);host.view.setNeedsLayout();host.view.layoutIfNeeded()
        func passives(_ c:UIViewController) -> [FrozenPaperController] { (c as? FrozenPaperController).map{[$0]} ?? c.children.flatMap(passives) }
        let ids=note.pages.map(\.id)
        XCTAssertEqual(NotebookView.livePagesNeeded(active:ids[1],notes:[note.note],spread:true,indexPresented:false),Set(ids[1...2]))
        XCTAssertEqual(NotebookView.livePagesNeeded(active:ids[1],notes:[note.note],spread:true,indexPresented:true),[ids[1]])
        XCTAssertEqual(NotebookView.livePagesNeeded(active:ids[1],notes:[note.note],spread:false,indexPresented:false),[ids[1]])
        XCTAssertEqual(NotebookView.livePagesNeeded(active:ids[0],notes:[note.note],spread:true,indexPresented:false),[ids[0]],"page 1 faces the inside cover")
        // The canvas reports through its session, the neighbour leaf through the shared box: each only for the page it really shows.
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in session.loadedPageID == ids[1] && captured.pages == [ids[2]]},object:nil)],timeout:5)
        XCTAssertNotNil(passives(host).first?.image.image)
        session.select(pageID:ids[3]);host.view.setNeedsLayout();host.view.layoutIfNeeded()
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in session.loadedPageID == ids[3] && captured.pages == [ids[4]]},object:nil)],timeout:5)
        XCTAssertNotNil(passives(host).first?.image.image)
    }
    // Night paper comes and goes with the screen. The live leaf redraws at once; the leaf beside it showed its old picture on the other paper until the new one was drawn.
    func testTheNeighbourLeafNeverShowsThePictureOfTheOtherPaper() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Night",contents:(1...3).map {index in var content=PageContent();content.textBlocks=[TextBlock(text:"Seite \(index)")];return content})
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts();session.select(pageID:note.pages[1].id)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let captured=LiveLeaves(),ids=note.pages.map(\.id)
        func book(dark: Bool) -> AnyView {AnyView(SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}).environment(\.horizontalSizeClass,.regular).environment(\.liveLeaves,captured).environment(\.paperAppearance,PaperAppearance(dark:dark)))}
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:book(dark:false))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.frame=CGRect(x:0,y:0,width:1200,height:900);host.view.setNeedsLayout();host.view.layoutIfNeeded()
        func passives(_ c:UIViewController) -> [FrozenPaperController] { (c as? FrozenPaperController).map{[$0]} ?? c.children.flatMap(passives) }
        // Whether a picture is drawn on light paper, from the mean of all its pixels: the paper outweighs the few letters.
        func light(_ image: UIImage?) -> Bool? {
            guard let cg=image?.cgImage else {return nil}
            var pixel=[UInt8](repeating:0,count:4)
            let context=CGContext(data:&pixel,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.interpolationQuality = .medium;context?.draw(cg,in:CGRect(x:0,y:0,width:1,height:1));return pixel[0]>128
        }
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in captured.pages == [ids[2]] && !passives(host).isEmpty},object:nil)],timeout:5)
        XCTAssertEqual(light(passives(host).first?.image.image),true)
        for dark in [true,false] {
            host.rootView=book(dark:dark);host.view.setNeedsLayout();host.view.layoutIfNeeded()
            // Until the new picture is drawn the leaf shows bare paper of the new kind, and a turn may not take it for the page.
            XCTAssertFalse(passives(host).contains {light($0.image.image) == dark},"no picture on the old paper, dark \(dark)")
            XCTAssertTrue(passives(host).isEmpty,"bare paper until the picture for the new paper is drawn, dark \(dark)");XCTAssertEqual(captured.pages,[],"dark \(dark)")
            await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in captured.pages == [ids[2]] && !passives(host).isEmpty},object:nil)],timeout:5)
            XCTAssertEqual(light(passives(host).first?.image.image),!dark,"the new picture has the new paper, dark \(dark)")
        }
    }
}

extension NotebookFeatureTests {
    func testTitleSearchListsANoteOnceAndTrashKeepsOldNotes() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let planner=try await store.createNote(title:"Planer 2027",contents:[PageContent(),PageContent(),PageContent()])
        var text=PageContent();text.textBlocks=[TextBlock(text:"Der Plan steht")]
        let other=try await store.createNote(title:"Notiz",contents:[PageContent(),text])
        let hits=try await store.search(query:"plan",scope:"notes")
        XCTAssertEqual(hits.map(\.pageID),[planner.pages[0].id,other.pages[1].id],"a title match lists its note once, a text match lists its page")
        let old=try await store.createNote(title:"Alt",contents:[PageContent()]),recent=try await store.createNote(title:"Neu",contents:[PageContent()])
        try await store.trash(noteID:old.note.id,now:Date().addingTimeInterval(-31*86400));try await store.trash(noteID:recent.note.id)
        let trash=try await store.search(query:"",scope:"trash")
        XCTAssertEqual(Set(trash.map(\.note.id)),[old.note.id,recent.note.id],"the trash keeps a note whatever its age")
        try await store.restore(noteID:old.note.id)
        let restored=try await store.listNotes();XCTAssertTrue(restored.contains{$0.id==old.note.id})
    }
    func testLeavingTheAppSavesADraftBeforeItsAutosave() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),store=try await NotebookStore.open(root:root)
        var content=PageContent();content.textBlocks=[TextBlock(text:"alt")]
        let note=try await store.createNote(title:"Hintergrund",contents:[content]),session=EditorSession(store:store,snapshot:note)
        var edited=content;edited.textBlocks[0].text="alt und neu";session.setDraft(edited,pageID:note.pages[0].id)
        await NotebookView.saveForBackground([session])
        let reopened=try await NotebookStore.open(root:root),page=try await reopened.openPage(id:note.pages[0].id)
        XCTAssertEqual(page.content.textBlocks[0].text,"alt und neu")
    }
    // A save already on its way made the flush give up, and the background task ended with newer words unsaved. Until Build 35 the widget's refresh happened to keep the task alive a little longer.
    func testLeavingTheAppWaitsForASaveThatIsRunning() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),store=try await NotebookStore.open(root:root)
        var content=PageContent();content.textBlocks=[TextBlock(text:"alt")]
        let note=try await store.createNote(title:"Hintergrund",contents:[content]),session=EditorSession(store:store,snapshot:note),id=note.pages[0].id
        var first=content;first.textBlocks[0].text="eins";session.setDraft(first,pageID:id)
        let running=Task {try await session.flush()}
        for _ in 0..<1000 where !session.busy {await Task.yield()}
        XCTAssertTrue(session.busy,"The first save is on its way")
        var second=first;second.textBlocks[0].text="eins und zwei";session.setDraft(second,pageID:id)
        await NotebookView.saveForBackground([session]);try await running.value
        let reopened=try await NotebookStore.open(root:root),page=try await reopened.openPage(id:id)
        XCTAssertEqual(page.content.textBlocks[0].text,"eins und zwei")
    }
    func testCoreErrorTextsHaveGermanTranslations() throws {
        let german=try XCTUnwrap(Bundle.main.path(forResource:"de",ofType:"lproj").flatMap {Bundle(path:$0)})
        for key in ["This library uses an unsupported version. Your data was kept.","The saved content is invalid. Your data was kept.","The requested page or note could not be found.","This page changed. Reopen it before saving; your draft has not been saved.","A note must keep at least one page.","An asset failed its integrity check. Your data was kept.","This asset is invalid or too large.","The 30-day restoration period has ended.","Preview"] {
            XCTAssertNotEqual(german.localizedString(forKey:key,value:key,table:nil),key,"no German text for: \(key)")
        }
    }
}

extension NotebookFeatureTests {
    func testUndoAfterADismissedKeyboardReturnsTheCaretToItsBlock() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"")]
        let note=try await store.createNote(title:"Undo focus",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),host=UIHostingController(rootView:SpreadWorkspace(session:session,notes:[note.note],onSelect:{_ in},onAdd:{}))
        window.rootViewController=host;window.makeKeyAndVisible();defer {window.isHidden=true}
        host.view.layoutIfNeeded();try await Task.sleep(for:.milliseconds(150))
        let text=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        text.insertText("Größe Äß");try await Task.sleep(for:.milliseconds(300))
        try await session.flush();XCTAssertTrue(session.canUndo)
        let typed=try XCTUnwrap(host.view.findFirstResponder() as? TextBlockView)
        XCTAssertTrue(typed.resignFirstResponder());try await Task.sleep(for:.milliseconds(100))
        XCTAssertNil(host.view.findFirstResponder())
        // Undo hands the caret back to its block. The editor learns of it inside a SwiftUI update and takes focus one turn later.
        try await session.undo()
        let id=content.textBlocks[0].id
        await fulfillment(of:[XCTNSPredicateExpectation(predicate:NSPredicate {_,_ in (host.view.findFirstResponder() as? TextBlockView)?.blockID == id},object:nil)],timeout:5)
        XCTAssertEqual(session.activeContent.textBlocks.first?.text,"")
    }
    func testKeyboardDismissedInASecondBlockStaysDismissed() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2
        let region=content.template.writingRegions[0]
        func block(_ text: String,line: Int) -> TextBlock {
            let y=region.frame.y+(region.baselines[line]-region.baselines[0])
            var block=TextBlock(text:text,frame:.init(x:region.frame.x,y:y,width:region.frame.width,height:region.frame.y+region.frame.height-y))
            block.writingRegionID=region.id;block.baselineIndex=line;return block
        }
        content.textBlocks=[block("oben",line:0),block("unten",line:6)]
        let note=try await store.createNote(title:"Two blocks",contents:[content])
        let session=EditorSession(store:store,snapshot:note);await session.loadFonts()
        session.selectedElementID=content.textBlocks[0].id;try await session.setMode(.typing)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session)
        window.rootViewController=controller;window.makeKeyAndVisible();controller.view.layoutIfNeeded();defer {window.isHidden=true}
        controller.refresh()
        let views=controller.page.subviews.compactMap {$0 as? TextBlockView}
        let upper=try XCTUnwrap(views.first {$0.blockID == content.textBlocks[0].id}),lower=try XCTUnwrap(views.first {$0.blockID == content.textBlocks[1].id})
        XCTAssertTrue(upper.isFirstResponder)
        // The reader moves the caret into the lower block without typing, then puts the keyboard away.
        XCTAssertTrue(lower.becomeFirstResponder());XCTAssertTrue(lower.resignFirstResponder())
        controller.refresh()
        XCTAssertFalse(lower.isFirstResponder,"the keyboard must not come back on its own");XCTAssertFalse(upper.isFirstResponder)
    }
}

extension NotebookFeatureTests {
    func testTurnImageKeepsTheSaveStatusInThePageFoot() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Foot",contents:[PageContent()])
        let book=BookPresentation(size:CGSize(width:600,height:900),regular:false,accessibility:false),leaf=book.pages[0]
        let snapshot=try await NotebookFrozenRenderer.image(activeID:note.pages[0].id,notes:[note.note],sessions:[:],store:store,presentation:book)
        let image=try XCTUnwrap(snapshot.cgImage)
        // The status stands at the trailing end of the foot, clear of the centred page number.
        let area=CGRect(x:leaf.maxX-132,y:leaf.maxY-book.footerHeight,width:120,height:book.footerHeight),width=Int(area.width),height=Int(area.height)
        var pixels=[UInt8](repeating:0,count:width*height*4)
        let context=try XCTUnwrap(CGContext(data:&pixels,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image,in:CGRect(x:-area.minX,y:-(CGFloat(image.height)-area.maxY),width:CGFloat(image.width),height:CGFloat(image.height)))
        let paper=Array(pixels.prefix(3))
        let ink=stride(from:0,to:pixels.count,by:4).filter {offset in (0..<3).contains {abs(Int(pixels[offset+$0])-Int(paper[$0]))>40}}.count
        XCTAssertGreaterThan(ink,20,"the turn image shows \"Saved locally\" like the resting page")
    }
}

extension NotebookFeatureTests {
    func testTurnImageKeepsThePageWhereTheKeyboardScrolledIt() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.textBlocks=[TextBlock(text:"unten")]
        let note=try await store.createNote(title:"Scrolled",contents:[content])
        // A phone leaf: the whole page fits, so only the keyboard makes it scroll.
        let book=BookPresentation(size:CGSize(width:382,height:644),regular:false,accessibility:false)
        func image(_ y: CGFloat) async throws -> Data? { try await NotebookFrozenRenderer.image(activeID:note.pages[0].id,notes:[note.note],sessions:[:],store:store,presentation:book,offset:CGPoint(x:0,y:y)).pngData() }
        let resting=try await image(0),scrolled=try await image(300)
        XCTAssertNotEqual(resting,scrolled,"the turn image shows the page at the scrolled position")
    }
}

extension NotebookFeatureTests {
    // The reader's finding on the Duo: the page left an empty band below it. On the inner display each leaf now holds its page from top to bottom.
    func testAPageFillsItsLeafWhereOnlyEmptyMarginsHaveToGo() {
        func fit(_ leaf: CGSize) -> (width: CGFloat,height: CGFloat,cut: CGFloat) {
            let scale=BookPresentation.pageScale(leaf)
            return (720*scale,1000*scale,BookPresentation.viewportOffset(.zero,scale:scale,viewport:leaf).x/scale)
        }
        // Duo inner display in landscape: 951 x 669 pt, less the system bar on the trailing edge and the home indicator.
        let book=BookPresentation(size:CGSize(width:867,height:635),regular:true,accessibility:false)
        XCTAssertTrue(book.spread)
        for frame in book.contentFrames {
            let page=fit(frame.size)
            XCTAssertEqual(page.height,frame.height,accuracy:0.5,"the page is as tall as its leaf")
            XCTAssertGreaterThanOrEqual(page.width,frame.width);XCTAssertLessThanOrEqual(page.cut,48,"only empty margin falls outside the leaf")
        }
        // With the tool rail in the system's side column, as on the Duo, a leaf of the inner display has the proportions of the page: nothing is cut and nothing is left over.
        let inner=BookPresentation(size:CGSize(width:867,height:635),regular:true,accessibility:false,rail:0)
        XCTAssertTrue(inner.spread);XCTAssertEqual(inner.contentFrames.map(\.width),[433,433])
        for frame in inner.contentFrames {
            let page=fit(frame.size)
            XCTAssertEqual(page.height,frame.height,accuracy:0.5);XCTAssertEqual(page.width,frame.width,accuracy:1);XCTAssertLessThan(page.cut,1)
        }
        // Duo outer display, 466 x 678 pt less the side column and the home indicator: the page is as tall as the leaf, and only margin is cut.
        let outer=BookPresentation(size:CGSize(width:382,height:644),regular:false,accessibility:false,rail:0)
        XCTAssertFalse(outer.spread);XCTAssertEqual(outer.contentFrames[0].size,CGSize(width:382,height:610))
        let single=fit(outer.contentFrames[0].size)
        XCTAssertEqual(single.height,610,accuracy:0.5);XCTAssertLessThanOrEqual(single.cut,48)
        // Where the rail stays inside the leaf, the page grows as far as its content fits.
        let railed=fit(CGSize(width:330,height:610))
        XCTAssertEqual(railed.cut,48,accuracy:0.01);XCTAssertEqual(railed.height,1000*330/624,accuracy:0.5);XCTAssertGreaterThan(railed.height,458+60)
        // A leaf wider than the page keeps the page at its width, and an enlarged page still pans.
        let wide=fit(CGSize(width:900,height:700));XCTAssertEqual(wide.width,900,accuracy:0.01);XCTAssertEqual(wide.cut,0)
        let doubled=BookPresentation.pageScale(CGSize(width:381,height:601),enlarged:true)
        XCTAssertFalse(BookPresentation.restsCentred(scale:doubled,viewport:CGSize(width:381,height:601)))
        XCTAssertEqual(BookPresentation.viewportOffset(CGPoint(x:100,y:0),scale:doubled,viewport:CGSize(width:381,height:601)).x,100*doubled,accuracy:0.01)
    }
    // The live editor, not only the arithmetic: the page view is as tall as the leaf and sits centred, with the keyboard down and up.
    func testTheLiveEditorPageFillsADuoLeaf() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Fill",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session),root=UIViewController()
        window.rootViewController=root;window.makeKeyAndVisible();defer {window.isHidden=true}
        root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
        controller.view.frame=CGRect(x:20,y:20,width:381,height:601);controller.view.layoutIfNeeded()
        let page=controller.page.frame
        XCTAssertEqual(page.height,601,accuracy:0.5);XCTAssertEqual(page.width,720*0.601,accuracy:0.5)
        XCTAssertEqual(controller.scroll.contentOffset.x,(page.width-381)/2,accuracy:0.5,"the page rests centred")
        XCTAssertEqual(controller.scroll.contentOffset.y,0,accuracy:0.5)
        // A sideways nudge, as a scroll to the caret can give, does not stick.
        controller.scroll.contentOffset.x=0
        XCTAssertEqual(controller.scroll.contentOffset.x,(page.width-381)/2,accuracy:0.5)
    }
}


extension NotebookFeatureTests {
    // The tester's book: older notes on classic paper and one new note made with cream chosen in the template sheet. Both pages of a spread must show the same paper.
    func testABookShowsEveryPageOnThePaperMostOfItsPagesHave() throws {
        XCTAssertEqual(PaperAppearance.prevailing(Array(repeating:"classic",count:12)+["cream"]),"classic")
        XCTAssertEqual(PaperAppearance.prevailing(["cream","classic"]),"cream","Among equals the first page decides")
        XCTAssertNil(PaperAppearance.prevailing([]))
        let previous=UserDefaults.standard.string(forKey:"paper")
        addTeardownBlock { UserDefaults.standard.set(previous,forKey:"paper") }
        var cream=PageContent();cream.version=2;cream.style.paper="cream"
        func corner(_ content: PageContent) throws -> [UInt8] {
            let image=try XCTUnwrap(try PageRenderer.image(content,resources:.init()).cgImage)
            let probe=try XCTUnwrap(CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            probe.draw(image,in:CGRect(x:-20,y:20-CGFloat(image.height),width:CGFloat(image.width),height:CGFloat(image.height)))
            return Array(UnsafeBufferPointer(start:try XCTUnwrap(probe.data).assumingMemoryBound(to:UInt8.self),count:3))
        }
        UserDefaults.standard.removeObject(forKey:"paper")
        XCTAssertEqual(PageRenderer.paper(of:cream),"cream","A book that never chose a paper keeps what its pages have")
        XCTAssertEqual(try corner(cream),[242,223,193])
        UserDefaults.standard.set("classic",forKey:"paper")
        XCTAssertEqual(PageRenderer.paper(of:cream),"classic")
        XCTAssertEqual(try corner(cream),[247,246,242])
    }
}

extension NotebookFeatureTests {
    // Feedback from the iPhone Duo: "Ich möchte innerhalb einer Seite auch rein zoomen können."
    func testAPinchZoomsThePageAroundTheFingersAndAPageChangeStartsWhole() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Zoom",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        let scene=try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.first)
        let window=UIWindow(windowScene:scene),controller=PageCanvasController(session:session),root=UIViewController()
        window.rootViewController=root;window.makeKeyAndVisible();defer {window.isHidden=true}
        root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
        controller.view.frame=CGRect(x:20,y:20,width:381,height:601);controller.view.layoutIfNeeded()
        let whole=controller.page.frame.width,scroll=controller.scroll
        XCTAssertTrue(NotebookView.canPrepareLeafTurn(session))
        // The fingers rest a third down the leaf, right of its middle.
        let anchor=CGPoint(x:250,y:200)
        let before=CGPoint(x:(scroll.contentOffset.x+anchor.x)/controller.page.transform.a,y:(scroll.contentOffset.y+anchor.y)/controller.page.transform.a)
        controller.setZoom(2,around:anchor)
        XCTAssertEqual(session.zoom,2);XCTAssertEqual(controller.page.frame.width,whole*2,accuracy:0.5)
        let after=CGPoint(x:(scroll.contentOffset.x+anchor.x)/controller.page.transform.a,y:(scroll.contentOffset.y+anchor.y)/controller.page.transform.a)
        XCTAssertEqual(after.x,before.x,accuracy:0.5);XCTAssertEqual(after.y,before.y,accuracy:0.5)
        XCTAssertFalse(NotebookView.canPrepareLeafTurn(session),"A zoomed page has no turn layer")
        // A zoomed page moves in both directions.
        scroll.contentOffset=CGPoint(x:10,y:300)
        XCTAssertEqual(scroll.contentOffset.x,10,accuracy:0.5);XCTAssertEqual(scroll.contentOffset.y,300,accuracy:0.5)
        controller.setZoom(9,around:anchor);XCTAssertEqual(session.zoom,3)
        controller.setZoom(0.2,around:anchor)
        XCTAssertEqual(session.zoom,1);XCTAssertEqual(controller.page.frame.width,whole,accuracy:0.5)
        XCTAssertEqual(scroll.contentOffset.x,(whole-381)/2,accuracy:0.5,"the whole page rests centred again");XCTAssertEqual(scroll.contentOffset.y,0,accuracy:0.5)
        XCTAssertTrue(NotebookView.canPrepareLeafTurn(session))
    }
}

extension NotebookFeatureTests {
    func testNightPaperChangesTheAppearanceTheLeafKeyAndTheEditorBothWays() async throws {
        XCTAssertNotEqual(PaperAppearance(dark:true),PaperAppearance())
        XCTAssertEqual(PaperAppearance(dark:true).uiColor,PageRenderer.paperColor("classic",dark:true))
        let key=LeafPreparationKey(store:UUID(),restore:0,revision:0,active:UUID(),presentation:BookPresentation(size:CGSize(width:440,height:900),regular:false,accessibility:false),offset:.zero,enlarged:false,density:3,contents:[:])
        var night=key;night.dark=true;XCTAssertNotEqual(key,night)
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var content=PageContent();content.version=2;var block=TextBlock(text:"MMMMMMMM",frame:.init(x:40,y:40,width:600,height:200));block.fontSize=36;content.textBlocks=[block]
        let note=try await store.createNote(title:"Night",contents:[content]),session=EditorSession(store:store,snapshot:note)
        let controller=PageCanvasController(session:session),window=UIWindow(frame:CGRect(x:0,y:0,width:720,height:1000))
        window.rootViewController=controller;window.isHidden=false;defer {window.isHidden=true}
        let text=try XCTUnwrap(controller.page.subviews.compactMap{$0 as? UITextView}.first)
        // The lightest and darkest pixel of the typed words, as the screen shows them.
        func extremes() -> (lightest: Int,darkest: Int) {
            let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
            let image=UIGraphicsImageRenderer(size:text.bounds.size,format:format).image { _ in controller.view.backgroundColor?.setFill();UIRectFill(text.bounds);text.drawHierarchy(in:text.bounds,afterScreenUpdates:true) }.cgImage!
            let width=image.width,height=image.height;var bytes=[UInt8](repeating:0,count:width*height*4)
            bytes.withUnsafeMutableBytes { CGContext(data:$0.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(image,in:CGRect(x:0,y:0,width:width,height:height)) }
            let sums=stride(from:0,to:bytes.count,by:4).map { Int(bytes[$0])+Int(bytes[$0+1])+Int(bytes[$0+2]) };return (sums.max()!,sums.min()!)
        }
        for dark in [true,false,true,false] {
            controller.setPaperAppearance(PaperAppearance(dark:dark));controller.view.layoutIfNeeded()
            XCTAssertEqual(controller.overrideUserInterfaceStyle,dark ? .dark : .light)
            XCTAssertEqual(controller.palette.colorUserInterfaceStyle,dark ? .dark : .light);XCTAssertEqual(controller.palette.overrideUserInterfaceStyle,dark ? .dark : .light)
            XCTAssertEqual(controller.view.backgroundColor,PageRenderer.paperColor("classic",dark:dark))
            XCTAssertEqual(text.traitCollection.userInterfaceStyle,dark ? .dark : .light)
            let shown=extremes()
            if dark { XCTAssertGreaterThan(shown.lightest,600,"typed black turns light on night paper");XCTAssertLessThan(shown.darkest,120) }
            else { XCTAssertLessThan(shown.darkest,120,"and black again on light paper");XCTAssertGreaterThan(shown.lightest,600) }
        }
        // A turn image on night paper: the foot of the leaf is night paper and its page number is light.
        let book=BookPresentation(size:CGSize(width:600,height:900),regular:false,accessibility:false),leaf=book.pages[0]
        let snapshot=try await NotebookFrozenRenderer.image(activeID:note.pages[0].id,notes:[note.note],sessions:[:],store:store,presentation:book,dark:true),turn=try XCTUnwrap(snapshot.cgImage)
        let foot=CGRect(x:leaf.minX,y:leaf.maxY-book.footerHeight,width:leaf.width,height:book.footerHeight),width=Int(foot.width),height=Int(foot.height)
        var pixels=[UInt8](repeating:0,count:width*height*4)
        pixels.withUnsafeMutableBytes { CGContext(data:$0.baseAddress,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.draw(turn,in:CGRect(x:-foot.minX,y:-(CGFloat(turn.height)-foot.maxY),width:CGFloat(turn.width),height:CGFloat(turn.height))) }
        let sums=stride(from:0,to:pixels.count,by:4).map { Int(pixels[$0])+Int(pixels[$0+1])+Int(pixels[$0+2]) }
        XCTAssertLessThan(sums[0],120,"the foot is night paper");XCTAssertGreaterThan(sums.max()!,450,"the page number shows light on it")
    }
    func testTypedTextCopiedOnNightPaperLeavesTheAppInItsLightInk() throws {
        var content=PageContent();content.version=2
        let view=TextBlockView(block:TextBlock(text:"Night",frame:.init(x:40,y:40,width:600,height:200)),content:content,versions:[])
        view.overrideUserInterfaceStyle = .dark;view.selectedRange=NSRange(location:0,length:5)
        let old=UIPasteboard.general.items;defer {UIPasteboard.general.items=old}
        UITraitCollection(userInterfaceStyle:.dark).performAsCurrent {view.copy(nil)}
        XCTAssertEqual(UIPasteboard.general.string,"Night")
        XCTAssertEqual(TextBlockView.ink("black").resolvedColor(with:UITraitCollection(userInterfaceStyle:.light)).cgColor.colorSpace?.model,.monochrome,"black stays grey-space for print")
        // Text blocks take no attribute edits, so UIKit copies plain text; should rich text ever come along, it must carry the light ink.
        for type in UIPasteboard.general.types where !type.contains("plain-text") {
            guard let data=UIPasteboard.general.data(forPasteboardType:type) else {continue}
            let text=(try? NSAttributedString(data:data,options:[:],documentAttributes:nil)) ?? (try? NSKeyedUnarchiver.unarchivedObject(ofClasses:[NSAttributedString.self,UIColor.self,UIFont.self,NSParagraphStyle.self],from:data)) as? NSAttributedString
            guard let text,text.length>0,let ink=text.attribute(.foregroundColor,at:0,effectiveRange:nil) as? UIColor else {continue}
            var white:CGFloat=1;ink.resolvedColor(with:UITraitCollection(userInterfaceStyle:.dark)).getWhite(&white,alpha:nil)
            XCTAssertLessThan(white,0.1,"\(type) carries the night ink out of the app")
        }
    }
}

extension NotebookFeatureTests {
    // Feedback from the iPhone Duo, Build 20, unfolded: the right page could not be turned onward. Inner display 951 x 669, the system column at the right, the fold down the middle, flat or bent.
    // The real pager is laid out at the frame the notebook gives it, so the edges and corners are those viewDidLoad derives, not ones set by hand.
    func testTheRightPageOfTheDuoSpreadTurnsOnward() {
        let ids=(0..<7).map{_ in UUID()},notes=[Note(title:"Duo spread",orderKey:0,pageIDs:ids)]
        let image=UIGraphicsImageRenderer(size:CGSize(width:10,height:10)).image {context in UIColor.white.setFill();context.fill(CGRect(x:0,y:0,width:10,height:10))}
        for column in [54,59.33,59+1.0/3,62,84] as [CGFloat] { for bent in [false,true] { for lower in [0,21,33] as [CGFloat] {
            let fold=BookPresentation.Exclusion(frame:bent ? CGRect(x:445,y:0,width:61,height:669) : CGRect(x:475.5,y:0,width:0,height:669),division:true,active:bent)
            let book=BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold],rail:0,column:column,bottom:lower)
            let label="column \(column), \(bent ? "bent" : "flat"), lower strip \(lower)"
            XCTAssertTrue(book.spread,label);guard book.spread else {continue}
            XCTAssertEqual(book.pages[0].maxX,476,accuracy:0.01,label);XCTAssertEqual(book.pages[1].minX,476,accuracy:0.01,label);XCTAssertEqual(book.pages[1].maxX,951,accuracy:0.01,label)
            XCTAssertEqual(book.written[1].maxX,951-column,accuracy:0.01,label);XCTAssertEqual(book.written[1].maxY,669-lower,accuracy:0.01,label)
            // The live page and the page beside it: the editor gets the content frame of its leaf, the neighbour the other one.
            XCTAssertEqual(book.contentFrames[1].maxX,951-column,accuracy:0.01,label);XCTAssertEqual(book.contentFrames[0].minX,book.written[0].minX,accuracy:0.01,label)
            XCTAssertEqual(book.contentFrames[1].height,669-lower-34,accuracy:0.01,label)
            for (active,next,offset) in [(2,3,1),(1,3,2)] {
                let plan=LeafTurnPlan(active:ids[active],notes:notes,presentation:book)
                XCTAssertTrue(plan.centerSpine && plan.supportsCurl,label);XCTAssertEqual(plan.next,ids[next],label);XCTAssertEqual(plan.direction(to:ids[next]),.forward,label)
                XCTAssertEqual(plan.frame,book.pages[0].union(book.pages[1]),label)
                XCTAssertEqual(PageEditor.turnOffset(1,index:active,spread:true),offset,label)
                for reading in [true,false] {
                    let key=LeafPreparationKey(store:UUID(),restore:0,revision:0,active:ids[active],presentation:book,offset:.zero,enlarged:false,density:1,contents:[:],broadEdges:reading)
                    let targets=[plan.previous,ids[active],plan.next].compactMap{$0}
                    let leaves=PreparedLeaves(key:key,plan:plan,targets:targets,images:Array(repeating:image,count:targets.count*2),current:1)
                    let root=UIViewController(),controller=LeafPagerController(leaves:leaves,destination:nil,onBegin:{_,_ in true},onFinish:{_,_,_ in})
                    root.loadViewIfNeeded();root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
                    controller.view.frame=plan.frame;controller.view.layoutIfNeeded()
                    func takes(_ x: CGFloat,_ y: CGFloat) -> Bool {controller.view.hitTest(CGPoint(x:x-plan.frame.minX,y:y-plan.frame.minY),with:nil) === controller.view}
                    let edge=book.written[1].maxX,bottom=book.written[1].maxY,mode="\(label), page \(active+1) active, \(reading ? "reading" : "typing or drawing")"
                    XCTAssertTrue(takes(edge-20,40),"Upper outer corner of the right page, \(mode)");XCTAssertTrue(takes(edge-20,bottom-40),"Lower outer corner of the right page, \(mode)")
                    // As built: while typing or drawing the edge between the corners belongs to the page. With finger drawing nothing else takes it there; DuoSpreadTurnUITests shows that turn fail.
                    XCTAssertEqual(takes(edge-20,334),reading,"Outer edge of the right page takes the leaf while reading, \(mode)")
                    XCTAssertFalse(takes(edge-200,334),"The middle of the right page is left to the editor and the grab on the scene, \(mode)")
                    controller.invalidate()
                }
            }
        }}}
    }
    // The leaves curl only from a center spine, which needs two leaves of one width. These inputs could break that: a column too narrow for the rail,
    // where the view keeps out of the column and the rail goes back on the leaf; a fold off the middle; a flat fold the system reports with a width.
    func testTheDuoSpreadKeepsItsSpineWhereColumnAndFoldMove() {
        let ids=(0..<7).map{_ in UUID()},notes=[Note(title:"Duo spread",orderKey:0,pageIDs:ids)]
        let image=UIGraphicsImageRenderer(size:CGSize(width:10,height:10)).image {context in UIColor.white.setFill();context.fill(CGRect(x:0,y:0,width:10,height:10))}
        let fold={(x: CGFloat,width: CGFloat,active: Bool) in BookPresentation.Exclusion(frame:CGRect(x:x-width/2,y:0,width:width,height:669),division:true,active:active)}
        let cases:[(String,BookPresentation)]=[
            ("column 44, rail on the leaf",BookPresentation(size:CGSize(width:951-44,height:669),regular:true,accessibility:false,regions:[fold(475.5,0,false)])),
            ("column 51.67, rail on the leaf",BookPresentation(size:CGSize(width:951-51.67,height:669),regular:true,accessibility:false,regions:[fold(475.5,0,false)])),
            ("fold at 470",BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold(470,0,false)],rail:0,column:59.33,bottom:21)),
            ("fold at 482",BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold(482,0,false)],rail:0,column:59.33,bottom:21)),
            ("flat fold 20 wide",BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold(475.5,20,false)],rail:0,column:59.33,bottom:21)),
            ("bent fold off the middle",BookPresentation(size:CGSize(width:951,height:669),regular:true,accessibility:false,regions:[fold(480,61,true)],rail:0,column:62,bottom:33))]
        for (label,book) in cases {
            XCTAssertTrue(book.spread,label);guard book.spread else {continue}
            let plan=LeafTurnPlan(active:ids[2],notes:notes,presentation:book)
            XCTAssertTrue(plan.centerSpine,"\(label): \(book.pages)");XCTAssertEqual(plan.next,ids[3],label)
            let key=LeafPreparationKey(store:UUID(),restore:0,revision:0,active:ids[2],presentation:book,offset:.zero,enlarged:false,density:1,contents:[:],broadEdges:true)
            let targets=[plan.previous,ids[2],plan.next].compactMap{$0}
            let root=UIViewController(),controller=LeafPagerController(leaves:PreparedLeaves(key:key,plan:plan,targets:targets,images:Array(repeating:image,count:targets.count*2),current:1),destination:nil,onBegin:{_,_ in true},onFinish:{_,_,_ in})
            root.loadViewIfNeeded();root.addChild(controller);root.view.addSubview(controller.view);controller.didMove(toParent:root)
            controller.view.frame=plan.frame;controller.view.layoutIfNeeded()
            func takes(_ x: CGFloat,_ y: CGFloat) -> Bool {controller.view.hitTest(CGPoint(x:x-plan.frame.minX,y:y-plan.frame.minY),with:nil) === controller.view}
            // Where the rail stands on the leaf the corner lies beyond it, at the edge of the leaf; in the column the corner ends at the written page.
            let corner=(book.rail>0 ? book.pages[1].maxX : book.written[1].maxX)-20
            XCTAssertTrue(takes(corner,40),"\(label): upper outer corner");XCTAssertTrue(takes(corner,book.written[1].maxY-40),"\(label): lower outer corner")
            XCTAssertTrue(takes(book.written[1].maxX-book.rail-20,334),"\(label): outer edge while reading")
            controller.invalidate()
        }
    }
}
