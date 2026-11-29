import XCTest
import UIKit
import PencilKit
import Darwin
import PDFKit
import ImageIO
import MeetingBookCore
@testable import MeetingBook

@MainActor final class ExportTests: XCTestCase {
    /// One page as a reMarkable exports it: the original content stream and a second one with the handwriting, both named in a list of its own.
    private func remarkablePDF() -> Data {
        let paper="0.9 0.9 0.6 rg 0 0 200 300 re f\n"
        let ink="q 0 0 0 RG 0 0 0 rg 1 w 0 J 0 j /FXE1 gs 0 0 1 rg 50 100 100 100 re f Q\n"
        let objects=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
                     "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents 7 0 R /Resources << /ExtGState << /FXE1 6 0 R >> >> >>",
                     "<< /Length \(paper.utf8.count) >>\nstream\n\(paper)endstream","<< /Length \(ink.utf8.count) >>\nstream\n\(ink)endstream",
                     "<< /CA 1 /ca 1 >>","[ 4 0 R  5 0 R ]"]
        var file="%PDF-1.5\n",places: [Int]=[]
        for (index,object) in objects.enumerated() { places.append(file.utf8.count);file += "\(index+1) 0 obj\n\(object)\nendobj\n" }
        let table=file.utf8.count
        file += "xref\n0 \(objects.count+1)\n0000000000 65535 f \n"+places.map { String(format:"%010d 00000 n \n",$0) }.joined()
        file += "trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        return Data(file.utf8)
    }
    /// Red, green, blue and alpha of one pixel of a PNG.
    private func pixel(_ png: Data,x: Int,y: Int) throws -> [UInt8] {
        let image=try XCTUnwrap(UIImage(data:png)?.cgImage)
        var bytes=[UInt8](repeating:0,count:4)
        let context=try XCTUnwrap(CGContext(data:&bytes,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image,in:CGRect(x:-x,y:-(image.height-1-y),width:image.width,height:image.height))
        return bytes
    }
    // Wish from the device: a PDF becomes a book, and what was written on a reMarkable stays apart from the page beneath it.
    func testAPDFBecomesPagesAndAReMarkablePDFKeepsItsHandwritingApart() async throws {
        let written=remarkablePDF()
        let pages=try PDFPages(written)
        XCTAssertEqual(pages.count,1)
        let layers=try pages.layers(at:1,in:.wholePage)
        XCTAssertEqual(layers.count,2,"The page and the handwriting come as two pictures")
        XCTAssertEqual(layers[0].size,CGSize(width:200,height:300))
        // The blue square the device drew lies in the middle of the page.
        let paper=try pixel(layers[0].png,x:624,y:936),ink=try pixel(layers[1].png,x:624,y:936),corner=try pixel(layers[1].png,x:20,y:20)
        XCTAssertGreaterThan(paper[0],200);XCTAssertLessThan(paper[2],200,"The page itself shows its paper where the square was drawn: \(paper)")
        XCTAssertLessThan(ink[0],40);XCTAssertGreaterThan(ink[2],200);XCTAssertEqual(ink[3],255,"The handwriting shows the square: \(ink)")
        XCTAssertEqual(corner[3],0,"Beside the handwriting its picture is clear")
        // A marker stroke, drawn by the device in pale yellow, lets the page beneath show through.
        let marker=try PDFPages(Data(String(decoding:written,as:UTF8.self).replacingOccurrences(of:"0 0 1 rg 50 100",with:"1 1 0 rg 50 100").utf8)).layers(at:1,in:.wholePage)[1]
        let stroke=try pixel(marker.png,x:624,y:936)
        XCTAssertEqual(stroke[3],255,"Pure yellow is as dark as ink in one channel and stays solid");XCTAssertEqual(stroke[2],0)
        let split=try XCTUnwrap(PDFPages.split(written));XCTAssertEqual(split.pages,1);XCTAssertEqual(split.original.count,written.count)
        // A PDF from anywhere else is taken page by page as it is.
        let plain=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:300,height:200)).pdfData { context in
            for _ in 0..<3 { context.beginPage();UIColor.red.setFill();context.fill(CGRect(x:20,y:20,width:60,height:60)) }
        }
        XCTAssertNil(PDFPages.split(plain))
        let flat=try PDFPages(plain);XCTAssertEqual(flat.count,3);XCTAssertEqual(try flat.layers(at:2,in:.wholePage).count,1)
        XCTAssertThrowsError(try PDFPages(Data("not a pdf".utf8)))
        // Into a notebook: one note, a page for each PDF page, pictures inside the page, the handwriting above.
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let file=root.appendingPathComponent("Skizze vom Tablet.pdf");try written.write(to:file)
        var steps: [Int]=[]
        let first=try await NotebookView.importPDF(file,layout:.wholePage,into:store) { page,_ in steps.append(page) }
        XCTAssertEqual(steps,[1])
        let page=try await store.openPage(id:first)
        XCTAssertEqual(page.content.images.count,2);XCTAssertEqual(page.content.images.map(\.zIndex),[0,1])
        let frame=page.content.images[0].frame
        XCTAssertEqual(frame.width,624,accuracy:0.01);XCTAssertEqual(frame.height,624*300/200,accuracy:0.01);XCTAssertEqual(frame.x,48,accuracy:0.01)
        XCTAssertEqual(page.content.images[1].frame,frame)
        let wide=root.appendingPathComponent("Drei Seiten.pdf");try plain.write(to:wide)
        let other=try await NotebookView.importPDF(wide,layout:.wholePage,into:store) { _,_ in }
        let notes=try await store.listNotes()
        let imported=try XCTUnwrap(notes.first { $0.pageIDs.contains(other) })
        XCTAssertEqual(imported.title,"Drei Seiten");XCTAssertEqual(imported.pageIDs.count,3)
        let landscape=try await store.openPage(id:other).content.images[0].frame
        XCTAssertEqual(landscape.width,624,accuracy:0.01);XCTAssertEqual(landscape.height,624*300/200,accuracy:0.01)
    }
    // Wish from the device: a PDF page fills a page, or leaves room for notes beside or below it.
    func testAPDFPageLiesOnThePageAsTheChosenLayoutSays() {
        let cases: [(name: String,size: CGSize,layout: PDFPages.Layout,frame: CGRect,turned: Bool)]=[
            ("4:3 slide",CGSize(width:1024,height:768),.wholePage,CGRect(x:48,y:84,width:624,height:832),true),
            ("16:9 slide",CGSize(width:1920,height:1080),.wholePage,CGRect(x:78.75,y:0,width:562.5,height:1000),true),
            ("A4 page",CGSize(width:595,height:842),.wholePage,CGRect(x:48,y:(1000-842.0*624/595)/2,width:624,height:842.0*624/595),false),
            ("square",CGSize(width:500,height:500),.wholePage,CGRect(x:48,y:188,width:624,height:624),false),
            ("strip",CGSize(width:2000,height:20),.wholePage,CGRect(x:355,y:0,width:10,height:1000),true),
            ("4:3 slide",CGSize(width:1024,height:768),.withNotes,CGRect(x:48,y:0,width:624,height:468),false),
            ("16:9 slide",CGSize(width:1920,height:1080),.withNotes,CGRect(x:48,y:0,width:624,height:351),false),
            ("A4 page",CGSize(width:595,height:842),.withNotes,CGRect(x:48,y:0,width:624,height:842.0*624/595),false),
            ("square",CGSize(width:500,height:500),.withNotes,CGRect(x:48,y:0,width:624,height:624),false),
            ("receipt",CGSize(width:300,height:900),.withNotes,CGRect(x:48,y:0,width:1000.0/3,height:1000),false),
            ("strip",CGSize(width:2000,height:20),.withNotes,CGRect(x:48,y:0,width:624,height:6.24),false)]
        for item in cases {
            let placed=PDFPages.placement(of:item.size,in:item.layout),label="\(item.name) \(item.layout)"
            XCTAssertEqual(placed.turned,item.turned,label)
            XCTAssertEqual(placed.frame.minX,item.frame.minX,accuracy:0.01,label);XCTAssertEqual(placed.frame.minY,item.frame.minY,accuracy:0.01,label)
            XCTAssertEqual(placed.frame.width,item.frame.width,accuracy:0.01,label);XCTAssertEqual(placed.frame.height,item.frame.height,accuracy:0.01,label)
            XCTAssertTrue(PageRect(x:placed.frame.minX,y:placed.frame.minY,width:placed.frame.width,height:placed.frame.height).isValid,label);XCTAssertLessThanOrEqual(placed.frame.maxY,1000,label)
            XCTAssertGreaterThanOrEqual(placed.frame.minX,48-0.01,label);XCTAssertLessThanOrEqual(placed.frame.maxX,672+0.01,"The narrow leaf of a Duo shows this much of the page: "+label)
        }
    }
    func testAPDFUnderAMadeUpNameTakesItsOwnTitle() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let format=UIGraphicsPDFRendererFormat();format.documentInfo=[kCGPDFContextTitle as String:"Quarterly review\nQ3 "]
        let titled=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:300,height:400),format:format).pdfData { $0.beginPage() }
        let plain=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:300,height:400)).pdfData { $0.beginPage() }
        func title(_ name: String,_ data: Data) async throws -> String? {
            let file=root.appendingPathComponent(name);try data.write(to:file)
            let page=try await NotebookView.importPDF(file,layout:.wholePage,into:store) { _,_ in }
            return try await store.listNotes().first { $0.pageIDs.contains(page) }?.title
        }
        // Mail and other apps hand a shared PDF over under such a name.
        let made="file_741904CD-36FB-4E1A-479F-A5056C407BBA.pdf"
        var found=try await title(made,titled);XCTAssertEqual(found,"Quarterly review Q3")
        found=try await title(made,plain);XCTAssertEqual(found,String(localized:"Imported PDF"),"A PDF without a title of its own is an imported PDF")
        found=try await title("Folien.pdf",titled);XCTAssertEqual(found,"Folien","A name somebody gave stays")
    }
    func testAnImportedPDFFollowsTheChosenLayout() async throws {
        // A wide page with a red corner at its top left, then a tall page.
        let slides=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:400,height:300)).pdfData { context in
            context.beginPage();UIColor.red.setFill();context.fill(CGRect(x:0,y:0,width:40,height:40))
            context.beginPage(withBounds:CGRect(x:0,y:0,width:300,height:400),pageInfo:[:]);UIColor.blue.setFill();context.fill(CGRect(x:20,y:20,width:60,height:60))
        }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let file=root.appendingPathComponent("Folien.pdf");try slides.write(to:file)
        func near(_ frame: PageRect,_ x: Double,_ y: Double,_ width: Double,_ height: Double,_ label: String) {
            XCTAssertEqual(frame.x,x,accuracy:0.01,label);XCTAssertEqual(frame.y,y,accuracy:0.01,label)
            XCTAssertEqual(frame.width,width,accuracy:0.01,label);XCTAssertEqual(frame.height,height,accuracy:0.01,label)
        }
        let first=try await NotebookView.importPDF(file,layout:.wholePage,into:store) { _,_ in }
        let note=try await store.listNotes().first { $0.pageIDs.contains(first) }
        XCTAssertEqual(note?.title,"Folien");XCTAssertEqual(note?.pageIDs.count,2)
        var page=try await store.openPage(id:first).content
        XCTAssertEqual(page.template.definitionID,"meetingbook.blank");XCTAssertEqual(page.images.count,1);XCTAssertEqual(page.images[0].altText,String(localized:"PDF page \(1)"))
        near(page.images[0].frame,48,84,624,832,"A wide page turned fills the width every display shows")
        // The stored picture itself is turned a quarter to the left: upright, the top of the slide at its left edge.
        let png=try await store.assets.read(hash:page.images[0].assetHash),picture=try XCTUnwrap(UIImage(data:png)?.cgImage)
        XCTAssertGreaterThan(picture.height,picture.width);XCTAssertEqual(picture.width,1248);XCTAssertEqual(picture.height,1664,"Two pixels for every point of the 624 by 832 the picture takes")
        let bottomLeft=try pixel(png,x:20,y:picture.height-20),topLeft=try pixel(png,x:20,y:20),topRight=try pixel(png,x:picture.width-20,y:20)
        XCTAssertGreaterThan(bottomLeft[0],200);XCTAssertLessThan(bottomLeft[1],60,"The red corner lies at the bottom left: \(bottomLeft)")
        XCTAssertGreaterThan(topLeft[1],200);XCTAssertGreaterThan(topRight[1],200,"Turned the other way the corner would lie at the top")
        let tall=try await store.openPage(id:try XCTUnwrap(note?.pageIDs.last)).content
        near(tall.images[0].frame,48,84,624,832,"A tall page stays upright")
        // With room for notes: upright at the top of lined paper and across the width, a free page after each.
        let notes=try await NotebookView.importPDF(file,layout:.withNotes,into:store) { _,_ in }
        page=try await store.openPage(id:notes).content
        XCTAssertEqual(page.template.definitionID,"meetingbook.lined");XCTAssertFalse(page.template.primitives.isEmpty,"The free part of the page carries lines")
        near(page.images[0].frame,48,0,624,468,"A wide page across the top")
        let stored=try await store.assets.read(hash:page.images[0].assetHash),upright=try XCTUnwrap(UIImage(data:stored)?.cgImage)
        XCTAssertGreaterThan(upright.width,upright.height);XCTAssertEqual(upright.width,1248);XCTAssertEqual(upright.height,936)
        let imported=try await store.listNotes().first { $0.pageIDs.contains(notes) }
        XCTAssertEqual(imported?.pageIDs.count,5);XCTAssertEqual(imported?.pageIDs[1],notes,"Two pages stand before the note, so a free page comes first and the answer is the slide's page")
        let side=try await store.openPage(id:try XCTUnwrap(imported?.pageIDs[3])).content
        XCTAssertEqual(side.template.definitionID,"meetingbook.lined");near(side.images[0].frame,48,0,624,832,"A tall page as large as the width lets it be")
    }
    // Wish from the device: with room for notes the open book shows a PDF page on the left and a free page on the right.
    func testAPDFWithRoomForNotesPutsItsPagesOnLeftLeavesWithAFreePageBeside() async throws {
        let three=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:595,height:842)).pdfData { context in for _ in 0..<3 { context.beginPage() } }
        let lined=try TemplateCatalog.builtIn().instantiate(id:"meetingbook.lined",configuration:TemplateConfiguration())[0]
        for (before,count) in [(0,7),(1,6)] {
            let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let store=try await NotebookStore.open(root:root);defer { try? FileManager.default.removeItem(at:root) }
            if before == 1 { _=try await store.createNote(title:"First") }
            let file=root.appendingPathComponent("Handout.pdf");try three.write(to:file)
            var steps: [Int]=[]
            let first=try await NotebookView.importPDF(file,layout:.withNotes,into:store) { page,total in steps.append(page);XCTAssertEqual(total,3) }
            XCTAssertEqual(steps,[1,2,3],"Progress counts PDF pages")
            let notes=try await store.listNotes(),note=try XCTUnwrap(notes.first { $0.pageIDs.contains(first) }),numbers=LibraryRules.displayNumbers(notes:notes)
            XCTAssertEqual(note.pageIDs.count,count,"\(before) page before")
            var pictured: [UUID]=[]
            for id in note.pageIDs {
                let content=try await store.openPage(id:id).content
                if content.images.isEmpty {
                    XCTAssertTrue(content.textBlocks.isEmpty);XCTAssertEqual(content.template.definitionID,"meetingbook.lined");XCTAssertEqual(content.template.primitives,lined.primitives)
                } else {
                    XCTAssertEqual(content.images.count,1);XCTAssertEqual(try XCTUnwrap(numbers[id])%2,0,"A PDF page lies on a left leaf")
                    XCTAssertGreaterThan(content.images[0].frame.height,550,"An upright page grows past the old cap");pictured.append(id)
                }
            }
            XCTAssertEqual(pictured.count,3);XCTAssertEqual(pictured.first,first,"The book opens on the first PDF page")
            XCTAssertEqual(pictured.map { note.pageIDs.firstIndex(of:$0)! },before == 0 ? [1,3,5] : [0,2,4],"A free page follows each PDF page")
            let whole=try await NotebookView.importPDF(file,layout:.wholePage,into:store) { _,_ in },all=try await store.listNotes()
            XCTAssertEqual(all.first { $0.pageIDs.contains(whole) }?.pageIDs.count,3,"A whole page has no free pages")
        }
    }
    // A tap in typing mode takes the nearest line. Beside or below the picture of a page with room for notes that is never a line on the picture.
    // The page itself keeps its whole lined paper, so a page that continues the text, or the page once its picture is gone, writes from the top.
    func testTypedTextOnAPageWithRoomForNotesBeginsBesideOrBelowThePicture() async throws {
        let slides=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:400,height:300)).pdfData { context in
            context.beginPage();context.beginPage(withBounds:CGRect(x:0,y:0,width:300,height:600),pageInfo:[:]);context.beginPage(withBounds:CGRect(x:0,y:0,width:400,height:400),pageInfo:[:])
            context.beginPage(withBounds:CGRect(x:0,y:0,width:420,height:400),pageInfo:[:])
        }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let file=root.appendingPathComponent("Folien.pdf");try slides.write(to:file)
        let first=try await NotebookView.importPDF(file,layout:.withNotes,into:store) { _,_ in }
        let notes=try await store.listNotes(),note=try XCTUnwrap(notes.first { $0.pageIDs.contains(first) })
        let lined=try TemplateCatalog.builtIn().instantiate(id:"meetingbook.lined",configuration:TemplateConfiguration())[0],room=PageCanvasController.lineHeadroom
        let session=EditorSession(store:store,snapshot:try await store.openNote(id:note.id))
        try await session.setMode(.typing)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        // The empty book gives the note a free first page, so the PDF pages are every second page from the second on.
        for (id,name) in zip(stride(from:1,to:note.pageIDs.count,by:2).map { note.pageIDs[$0] },["wide","tall","square","broad"]) {
            session.select(pageID:id);controller.refresh()
            // Build 19 kept a sheet in the upper 550 points, which left fewer than 60 points beside this one. The rule still answers such a picture.
            if name == "broad" {var old=session.activeContent;old.images[0].frame = .init(x:48,y:0,width:577.5,height:550);session.setDraft(old,pageID:id);controller.refresh()}
            let content=session.activeContent,picture=try XCTUnwrap(content.images.first?.frame),bottom=picture.y+picture.height
            XCTAssertNoThrow(try content.validate(),name)
            XCTAssertEqual(content.template.primitives,lined.primitives,"The printed lines stay: \(name)")
            XCTAssertEqual(content.template.writingRegions.map(\.frame),lined.writingRegions.map(\.frame),"The page keeps its whole lined paper: \(name)")
            XCTAssertEqual(content.template.writingRegions.map(\.baselines),lined.writingRegions.map(\.baselines),name)
            let region=try XCTUnwrap(content.template.writingRegions.first { $0.frame.y<=300 && $0.frame.y+$0.frame.height>300 })
            // The tall sheet reaches the foot of the page and leaves its lines beside it only.
            if name != "tall" {
                XCTAssertGreaterThan(region.frame.y+region.frame.height,bottom+3*room,name)
                // Just below the picture the nearest line lies under it. The tap gets the first line that tall letters do not carry into the picture.
                controller.insertBlock(at:CGPoint(x:region.frame.x+40,y:bottom+3))
                let below=try XCTUnwrap(session.activeContent.textBlocks.last),line=try XCTUnwrap(below.baselineIndex)
                XCTAssertEqual(region.baselines[line],try XCTUnwrap(region.baselines.first { $0>=bottom+room }),accuracy:0.01,name)
                XCTAssertLessThan(region.baselines[max(0,line-1)],bottom+room,"and no free line was passed over: \(name)")
                // A second tap into the strip under the picture means the block written there since. Another block would lie on top of it.
                var draft=session.activeContent;draft.textBlocks[draft.textBlocks.count-1].text="Hallo";session.setDraft(draft,pageID:id);controller.refresh()
                controller.insertBlock(at:CGPoint(x:region.frame.x+80,y:bottom+3))
                XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Hallo"],"The line under the picture is taken once: \(name)")
            }
            // A wide or square sheet fills the width a narrow leaf shows and leaves nothing beside it.
            guard name != "wide",name != "square" else { continue }
            if name == "broad" {
                // Beside this sheet fewer than 60 points are free. The block keeps its 120 points and goes below the sheet.
                var bare=session.activeContent;bare.textBlocks=[];session.setDraft(bare,pageID:id);controller.refresh()
                controller.insertBlock(at:CGPoint(x:picture.x+picture.width+5,y:300))
                let under=try XCTUnwrap(session.activeContent.textBlocks.last)
                XCTAssertEqual(under.frame.x,region.frame.x+region.frame.width-120,accuracy:0.01);XCTAssertGreaterThan(region.baselines[try XCTUnwrap(under.baselineIndex)],bottom)
                continue
            }
            // Beside the tall sheet the lines are free at its height, though 120 points back from the edge would begin on the picture.
            controller.insertBlock(at:CGPoint(x:picture.x+picture.width+40,y:300))
            let beside=try XCTUnwrap(session.activeContent.textBlocks.last),nearest=try XCTUnwrap(region.baselines.min { abs($0-300)<abs($1-300) })
            XCTAssertEqual(region.baselines[try XCTUnwrap(beside.baselineIndex)],nearest,accuracy:0.01,name);XCTAssertGreaterThanOrEqual(beside.frame.x,picture.x+picture.width,name)
            // A picture further right leaves the tapped line alone, as on any page with a photo.
            var moved=session.activeContent;moved.textBlocks=[];moved.images[0].frame = .init(x:300,y:400,width:300,height:300);session.setDraft(moved,pageID:id);controller.refresh()
            controller.insertBlock(at:CGPoint(x:region.frame.x+44,y:550))
            let left=try XCTUnwrap(session.activeContent.textBlocks.last)
            XCTAssertEqual(region.baselines[try XCTUnwrap(left.baselineIndex)],try XCTUnwrap(region.baselines.min { abs($0-550)<abs($1-550) }),accuracy:0.01,"The line left of a picture stays where it was tapped")
        }
    }
    func testAPDFThatCannotBeImportedIsRefusedBeforeTheQuestion() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let format=UIGraphicsPDFRendererFormat();format.documentInfo=[kCGPDFContextUserPassword as String:"secret",kCGPDFContextOwnerPassword as String:"owner"]
        let locked=UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:300,height:400),format:format).pdfData { $0.beginPage() }
        func pages(_ count: Int) -> Data { UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:300,height:400)).pdfData { context in for _ in 0..<count { context.beginPage() } } }
        for (name,data,refusal) in [("locked",locked,PDFPages.Refusal.locked)] {
            let url=root.appendingPathComponent(name+".pdf");try data.write(to:url)
            do { try await NotebookView.checkPDF(url);XCTFail(name) } catch { XCTAssertEqual(error as? PDFPages.Refusal,refusal,name) }
        }
        let broken=root.appendingPathComponent("broken.pdf");try Data("not a pdf".utf8).write(to:broken)
        do { try await NotebookView.checkPDF(broken);XCTFail("broken") } catch { XCTAssertEqual(error as? NotebookError,.invalidAsset,"A file that is no PDF keeps the old message") }
        let fine=root.appendingPathComponent("fine.pdf");try pages(PDFPages.limit).write(to:fine);try await NotebookView.checkPDF(fine)
        // A longer PDF is taken with its first pages, and the question before the import can say how many it has.
        let long=root.appendingPathComponent("long.pdf"),longData=pages(PDFPages.limit+1);try longData.write(to:long)
        let length=try await NotebookView.checkPDF(long);XCTAssertEqual(length,PDFPages.limit+1);XCTAssertEqual(try PDFPages(longData).count,PDFPages.limit)
        // A sheet no picture can be made of is refused with its file, before anyone is asked.
        let huge=root.appendingPathComponent("huge.pdf");try UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:30_000,height:400)).pdfData { $0.beginPage() }.write(to:huge)
        do { try await NotebookView.checkPDF(huge);XCTFail("huge") } catch { XCTAssertEqual(error as? NotebookError,.invalidAsset) }
        // The narrowest sheet the check lets through still becomes a picture, in both layouts.
        let sliver=try PDFPages(UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:20_000,height:5)).pdfData { $0.beginPage() })
        for layout in [PDFPages.Layout.wholePage,.withNotes] { XCTAssertNoThrow(try sliver.layers(at:1,in:layout)) }
    }
    func testOnlyACopyInTheInboxIsRemovedAfterAPDFImport() throws {
        let documents=try XCTUnwrap(FileManager.default.urls(for:.documentDirectory,in:.userDomainMask).first),inbox=documents.appendingPathComponent("Inbox")
        try FileManager.default.createDirectory(at:inbox,withIntermediateDirectories:true)
        let copy=inbox.appendingPathComponent(UUID().uuidString+".pdf"),beside=documents.appendingPathComponent(UUID().uuidString+".pdf")
        let elsewhere=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pdf")
        for url in [copy,beside,elsewhere] { try Data("%PDF".utf8).write(to:url) }
        defer { for url in [beside,elsewhere] { try? FileManager.default.removeItem(at:url) } }
        NotebookView.discardInboxCopy(elsewhere);NotebookView.discardInboxCopy(inbox.appendingPathComponent("..").appendingPathComponent(beside.lastPathComponent))
        XCTAssertTrue(FileManager.default.fileExists(atPath:elsewhere.path));XCTAssertTrue(FileManager.default.fileExists(atPath:beside.path))
        NotebookView.discardInboxCopy(copy)
        XCTAssertFalse(FileManager.default.fileExists(atPath:copy.path))
        // With scenes the system puts the copy into tmp/<bundle id>-Inbox; a folder of that name deeper down is no inbox.
        let temporary=FileManager.default.temporaryDirectory,shared=temporary.appendingPathComponent((Bundle.main.bundleIdentifier ?? "app")+"-Inbox"),deeper=temporary.appendingPathComponent(UUID().uuidString).appendingPathComponent("x-Inbox")
        for folder in [shared,deeper] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true) }
        defer { try? FileManager.default.removeItem(at:deeper.deletingLastPathComponent()) }
        let sharedCopy=shared.appendingPathComponent(UUID().uuidString+".pdf"),nested=deeper.appendingPathComponent(UUID().uuidString+".pdf")
        for url in [sharedCopy,nested] { try Data("%PDF".utf8).write(to:url) }
        NotebookView.discardInboxCopy(nested);NotebookView.discardInboxCopy(shared.appendingPathComponent("..").appendingPathComponent(elsewhere.lastPathComponent));NotebookView.discardInboxCopy(shared)
        XCTAssertTrue(FileManager.default.fileExists(atPath:nested.path));XCTAssertTrue(FileManager.default.fileExists(atPath:elsewhere.path));XCTAssertTrue(FileManager.default.fileExists(atPath:shared.path))
        NotebookView.discardInboxCopy(sharedCopy)
        XCTAssertFalse(FileManager.default.fileExists(atPath:sharedCopy.path))
    }
    func testFinalPDFSemanticTextAndPNGDimensionsAndTXTOmissions() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root.appendingPathComponent("store"))
        let note=try await store.createNote(title:"Export")
        var page=try await store.openPage(id:note.pageIDs[0]);page.content.version=2
        var text=TextBlock(text:"ÄÖÜ äöü ß € MeetingBook");text.fontCatalogID="bundled.caveat";page.content.textBlocks=[text]
        let exporter=ExportService(store:store,root:root.appendingPathComponent("exports"))
        let pdf=try await exporter.export(.init(format:.pdf,pages:[page],fonts:[],unsaved:true))
        let document=try XCTUnwrap(PDFDocument(url:pdf.urls[0]))
        XCTAssertEqual(document.pageCount,1);XCTAssertTrue(document.string?.contains("MeetingBook") == true)
        XCTAssertEqual(document.page(at:0)?.bounds(for:.mediaBox),CGRect(x:0,y:0,width:720,height:1000))
        let png=try await exporter.export(.init(format:.png,pages:[page],fonts:[],unsaved:true))
        let source=try XCTUnwrap(CGImageSourceCreateWithURL(png.urls[0] as CFURL,nil))
        let properties=try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int,1440)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int,2000)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary]);XCTAssertNil(properties[kCGImagePropertyExifDictionary])
        let txt=try await exporter.export(.init(format:.txt,pages:[page],fonts:[],unsaved:true))
        let body=try String(contentsOf:txt.urls[0],encoding:.utf8)
        XCTAssertTrue(body.contains(text.text));XCTAssertTrue(body.contains("UNSAVED"));XCTAssertTrue(body.contains("Drawings") || body.contains("Zeichnungen"))
        try await exporter.remove(pdf);XCTAssertFalse(FileManager.default.fileExists(atPath:pdf.urls[0].path))
    }
}

@MainActor final class RecoveryWindowTests: XCTestCase {
    func testRestoreGateRetainsOtherWindowDraftAndOpenGlyphEditor() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store=try await NotebookStore.open(root:root)
        let note=try await store.createNote(title:"Windows")
        let session=EditorSession(store:store,snapshot:try await store.openNote(id:note.id))
        let model=LibraryModel();model.register(session)
        var content=session.activeContent;content.textBlocks=[TextBlock(text:"unsaved other window")]
        session.setDraft(content,pageID:session.activePageID)
        XCTAssertThrowsError(try model.beginRestore())
        XCTAssertEqual(session.activeContent,content);XCTAssertFalse(model.restoring)
        let clean=LibraryModel(),token=UUID();clean.openFontStudios.insert(token)
        XCTAssertThrowsError(try clean.beginRestore());XCTAssertFalse(clean.restoring)
        clean.openFontStudios.remove(token);try clean.beginRestore();XCTAssertTrue(clean.restoring)
        clean.endRestore(committed:false);XCTAssertFalse(clean.restoring);XCTAssertEqual(clean.restoreGeneration,0)
    }
}

@MainActor final class ExportEvidenceTests: XCTestCase {
    func testMixedGeneratedFontArtifactsResponsivenessAndCancellation() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("Task6Evidence-"+UUID().uuidString)
        let store=try await NotebookStore.open(root:root.appendingPathComponent("store"))
        let id=UUID(),name="MeetingBook-"+id.uuidString.replacingOccurrences(of:"-",with:"")
        let outline=GlyphOutline(contours:[[.init(50,0),.init(50,650),.init(500,650),.init(500,0)]],advanceWidth:600)
        var glyphs=Dictionary(uniqueKeysWithValues:FontCoverage.required.map{($0,outline)})
        glyphs[32]=GlyphOutline(contours:[],advanceWidth:300)
        let ttf=try TrueTypeWriter.build(glyphs:glyphs,postScriptName:name)
        let asset=try await store.assets.stage(data:ttf),hash=try await store.assets.finalize(asset)
        let font=FontVersion(id:id,assetHash:hash,postScriptName:name,metrics:FontMetrics())
        let path=PKStrokePath(controlPoints:[CGPoint(x:80,y:440),CGPoint(x:180,y:390),CGPoint(x:280,y:440)].enumerated().map { index,point in PKStrokePoint(location:point,timeOffset:Double(index)*0.1,size:CGSize(width:5,height:5),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date())
        let drawing=PKDrawing(strokes:[PKStroke(ink:PKInk(.pen,color:.systemBlue),path:path)])
        let ink=try await store.assets.stage(data:drawing.dataRepresentation()),inkHash=try await store.assets.finalize(ink)
        let metrics=GlyphCaptureMetrics(baselineY:300,emSize:300,xHeight:150,capHeight:210,advanceWidth:600,leftBearing:40)
        let project=FontProject(name:"Synthetic export font",glyphAssetHashes:[65:inkHash],glyphMetrics:[65:metrics],versions:[font]);try await store.saveFontProject(project)
        let image=try await ImageImportService(assets:store.assets).importData(solidPNG(width:240,height:160,color:.systemRed))
        let preview=try await ImageImportService(assets:store.assets).importData(solidPNG(width:120,height:80,color:.systemBlue))
        var content=PageContent();content.version=2;content.style.paper="cream"
        content.template.writingRegions[0].baselines=[104,151,205,259,313,367,421,475,529,583,637,691,745,799,853,907]
        let region=content.template.writingRegions[0]
        var bundled=TextBlock(text:"Bundled ÄÖÜ äöü ß €\ne\u{301} 👩🏽‍💻 日本語");bundled.fontCatalogID="bundled.caveat";bundled.writingRegionID=region.id;bundled.baselineIndex=0
        var personal=TextBlock(text:"PERSONAL ÄÖÜ äöü ß €",frame:.init(x:56,y:275,width:608,height:120),fontVersionID:font.id);personal.writingRegionID=region.id;personal.baselineIndex=4
        content.textBlocks=[bundled,personal];content.drawingAssetHash=inkHash
        var element=ImageElement(frame:.init(x:380,y:500,width:240,height:160),zIndex:1,assetHash:image.assetHash,altText:"Red original, blue preview fixture")
        element.previewAssetHash=preview.assetHash;content.images=[element]
        let note=try await store.createNote(title:"Export evidence",contents:[content]),page=note.pages[0]
        let exporter=ExportService(store:store,root:root.appendingPathComponent("exports"))
        let frozen=ExportRequest(format:.pdf,pages:[page],fonts:[font],unsaved:false)
        var changed=content;changed.textBlocks[0].text="CHANGED AFTER CAPTURE"
        _ = try await store.commit(.init(pageID:page.id,expectedRevisionID:page.currentRevisionID,content:changed))
        let pdf=try await exporter.export(frozen),png=try await exporter.export(.init(format:.png,pages:[page],fonts:[font],unsaved:false))
        let txt=try await exporter.export(.init(format:.txt,pages:[page],fonts:[font],unsaved:false))
        let document=try XCTUnwrap(PDFDocument(url:pdf.urls[0])),extracted=document.string ?? ""
        XCTAssertTrue(try Data(contentsOf:txt.urls[0]).range(of:Data(bundled.text.utf8)) != nil)
        XCTAssertFalse(pdf.warnings.isEmpty,"fallback extraction limitation must be disclosed");XCTAssertTrue(extracted.contains("Bundled"));XCTAssertTrue(extracted.contains("PERSONAL"));XCTAssertFalse(extracted.contains("CHANGED AFTER CAPTURE"))
        for scalar in "ÄÖÜäöüß€".unicodeScalars { XCTAssertTrue(extracted.unicodeScalars.contains(scalar),"PDF lost \(scalar)") }
        let imageFile=try XCTUnwrap(UIImage(contentsOfFile:png.urls[0].path)),cg=try XCTUnwrap(imageFile.cgImage)
        var pixel=[UInt8](repeating:0,count:4)
        pixel.withUnsafeMutableBytes { bytes in
            let context=CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.translateBy(x:-1000,y:-900);context.draw(cg,in:CGRect(x:0,y:0,width:1440,height:2000))
        }
        XCTAssertGreaterThan(pixel[0],200);XCTAssertLessThan(pixel[2],100,"export used the blue preview instead of red original")
        let previewImage=try await PageRenderer.resources(for:content,store:store)
        let native=try PageRenderer.image(content,resources:previewImage)
        let attachment=XCTAttachment(image:imageFile);attachment.name="Final mixed PNG export with original image";attachment.lifetime = .keepAlways;add(attachment)
        let nativeAttachment=XCTAttachment(image:native);nativeAttachment.name="Shared native preview uses blue working image";nativeAttachment.lifetime = .keepAlways;add(nativeAttachment)
        let package=try await NotebookPackage(root:root.appendingPathComponent("packages")).create(store:store)
        let restored=try await NotebookStore.open(root:root.appendingPathComponent("restored")),restore=RestoreService(store:restored,root:root.appendingPathComponent("imports"))
        let inspection=try await restore.inspectImport(url:package);try await restore.restore(inspection,policy:.replace)
        let restoredProjects=await restored.fontProjects();XCTAssertEqual(restoredProjects,[project])
        let restoredPage=try await restored.openPage(id:page.id);XCTAssertEqual(restoredPage.content,changed)
        let recovered=try await restored.recoverPrevious(pageID:page.id);XCTAssertEqual(recovered.content,content)
        var warmPDF:[Double]=[],warmPNG:[Double]=[],warmPDFPhases:[ExportPageTiming]=[],warmPNGPhases:[ExportPageTiming]=[]
        for _ in 0..<3 {
            let warm=try await exporter.export(frozen);warmPDF+=warm.pageDrawMilliseconds;warmPDFPhases+=warm.pageTimings;try await exporter.remove(warm)
            let warmImage=try await exporter.export(.init(format:.png,pages:[page],fonts:[font],unsaved:false));warmPNG+=warmImage.pageDrawMilliseconds;warmPNGPhases+=warmImage.pageTimings;try await exporter.remove(warmImage)
        }
        let stress=try await ImageImportService(assets:store.assets).importData(solidPNG(width:6000,height:6000,color:.systemGreen))
        var stressPage=page;stressPage.content.images=[ImageElement(frame:.init(x:56,y:500,width:600,height:400),assetHash:stress.assetHash,altText:"36 megapixel stress fixture")]
        let stressArtifact=try await exporter.export(.init(format:.png,pages:[stressPage],fonts:[font],unsaved:false))
        let extra=try await ImageImportService(assets:store.assets).importData(solidPNG(width:2100,height:2000,color:.systemOrange))
        var overBudget=stressPage;overBudget.content.images.append(ImageElement(frame:.init(x:56,y:100,width:100,height:100),assetHash:extra.assetHash,altText:"Budget boundary"))
        // Above 40 million pixels the pictures are reduced and the page is still exported, with every picture on it.
        let reduced=try await exporter.export(.init(format:.png,pages:[overBudget],fonts:[font],unsaved:false))
        let reducedImage=try XCTUnwrap(UIImage(data:Data(contentsOf:reduced.urls[0]))?.cgImage),unit=CGFloat(reducedImage.width)/720
        let probe=try XCTUnwrap(CGContext(data:nil,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        probe.draw(reducedImage,in:CGRect(x:-106*unit,y:150*unit+1-CGFloat(reducedImage.height),width:CGFloat(reducedImage.width),height:CGFloat(reducedImage.height)))
        let orange=try XCTUnwrap(probe.data).assumingMemoryBound(to:UInt8.self)
        XCTAssertGreaterThan(orange[0],200);XCTAssertLessThan(orange[2],90)
        try await exporter.remove(reduced)

        var stressResident:[UInt64]=[residentBytes()]
        for _ in 0..<2 {
            let repeatStress=try await exporter.export(.init(format:.png,pages:[stressPage],fonts:[font],unsaved:false));try await exporter.remove(repeatStress)
            stressResident.append(residentBytes())
        }
        let many=(0..<100).map { _ in PageSnapshot(noteID:page.noteID,orderKey:0,content:content) }
        let task=Task { try await exporter.export(.init(format:.pdf,pages:many,fonts:[font],unsaved:false)) }
        try await Task.sleep(for:.milliseconds(30));let cancelledAt=ContinuousClock.now;task.cancel()
        do { _ = try await task.value;XCTFail("cancelled export published") } catch { XCTAssertTrue(error is CancellationError) }
        let duration=cancelledAt.duration(to:.now),cancelMS=Double(duration.components.seconds)*1000+Double(duration.components.attoseconds)/1e15
        let pins=await store.assets.pinnedHashes;XCTAssertTrue(pins.isEmpty)
        var usage=rusage();getrusage(RUSAGE_SELF,&usage)
        let report:[String:Any] = ["normalPDFDrawMilliseconds":pdf.pageDrawMilliseconds,"warmPDFDrawMilliseconds":warmPDF,"warmPDFPhases":try JSONSerialization.jsonObject(with:JSONEncoder().encode(warmPDFPhases)),"warmPNGPhases":try JSONSerialization.jsonObject(with:JSONEncoder().encode(warmPNGPhases)),"warmPNGDrawMilliseconds":warmPNG,"residentBytesAfterRepeatedStress":stressResident,"normalPDFPhases":try JSONSerialization.jsonObject(with:JSONEncoder().encode(pdf.pageTimings)),"normalPNGPhases":try JSONSerialization.jsonObject(with:JSONEncoder().encode(png.pageTimings)),"stressPhases":try JSONSerialization.jsonObject(with:JSONEncoder().encode(stressArtifact.pageTimings)),"normalPNGDrawMilliseconds":png.pageDrawMilliseconds,"stress36MPDrawMilliseconds":stressArtifact.pageDrawMilliseconds,"cancelMilliseconds":cancelMS,"processPeakResidentBytes":usage.ru_maxrss,"pdfText":extracted,"environment":ProcessInfo.processInfo.operatingSystemVersionString]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:root.appendingPathComponent("metrics.json"))
        for (source,name) in [(pdf.urls[0],"mixed.pdf"),(png.urls[0],"mixed.png"),(txt.urls[0],"mixed.txt"),(package,"complete.notebookpkg"),(stressArtifact.urls[0],"stress.png")] { try FileManager.default.copyItem(at:source,to:root.appendingPathComponent(name)) }
        print("TASK6_EVIDENCE_ROOT=\(root.path)")
        XCTAssertLessThan(warmPDF.max() ?? 1000,100);XCTAssertLessThan(warmPNG.max() ?? 1000,100)
        XCTAssertLessThan(pdf.pageDrawMilliseconds.max() ?? 1000,100,"normal PDF main draw exceeded target")
        XCTAssertLessThan(png.pageDrawMilliseconds.max() ?? 1000,100,"normal PNG main draw exceeded target")
        XCTAssertLessThan(cancelMS,1000)
    }
    private func residentBytes() -> UInt64 {
        var info=mach_task_basic_info(),count=mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size/MemoryLayout<integer_t>.size)
        let result=withUnsafeMutablePointer(to:&info) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:Int(count)) { task_info(mach_task_self_,task_flavor_t(MACH_TASK_BASIC_INFO),$0,&count) }
        }
        XCTAssertEqual(result,KERN_SUCCESS);return info.resident_size
    }
    private func solidPNG(width: Int,height: Int,color: UIColor) -> Data {
        autoreleasepool {
            let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
            return UIGraphicsImageRenderer(size:CGSize(width:width,height:height),format:format).image { renderer in color.setFill();renderer.fill(CGRect(x:0,y:0,width:width,height:height)) }.pngData()!
        }
    }
}
