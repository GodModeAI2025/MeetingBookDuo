import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import MeetingBookCore

actor ImageImportService {
    struct Imported: Sendable { let assetHash: String;let previewAssetHash: String;let width: Int;let height: Int }
    let assets: AssetStore
    init(assets: AssetStore) { self.assets=assets }
    /// What importData refuses for its size or for holding several pictures. A source that can make a still picture of it asks for one instead.
    static func needsStill(_ data: Data) -> Bool {
        data.count>25_000_000 || CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary).map { CGImageSourceGetCount($0)>1 } ?? false
    }
    /// The first picture of what needsStill names, sized and packed like a video's frame.
    static func still(_ data: Data) -> Data? {
        guard let source=CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:4096] as CFDictionary) else { return nil }
        return UIImage(cgImage:image).jpegData(compressionQuality:0.9)
    }
    func importData(_ data: Data) async throws -> Imported {
        try Task.checkCancellation()
        guard !data.isEmpty,data.count<=25_000_000,
              let source=CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              CGImageSourceGetCount(source)==1,
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? Int,let height=properties[kCGImagePropertyPixelHeight] as? Int,
              width>0,height>0,width<=200_000_000/height else { throw NotebookError.invalidAsset }
        func normalized(maxSize: Int) throws -> CGImage {
            guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:maxSize,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) else { throw NotebookError.invalidAsset }
            return image
        }
        // Photos above 40 MP (48 MP main cameras, panoramas) are scaled down to what the page pipeline handles instead of being refused.
        let longest=max(width,height),limit=width<=40_000_000/height ? longest : Int((Double(longest)*(40_000_000/(Double(width)*Double(height))).squareRoot()).rounded(.down))
        let full=try normalized(maxSize:limit),preview=try normalized(maxSize:min(4096,limit))
        let originalBytes=try BoardPNG.cleanPNG(full),previewBytes=try BoardPNG.cleanPNG(preview)
        try Task.checkCancellation()
        let original=try await assets.stage(data:originalBytes),working=try await assets.stage(data:previewBytes)
        let originalHash=try await assets.finalize(original),previewHash=try await assets.finalize(working)
        try Task.checkCancellation()
        return Imported(assetHash:originalHash,previewAssetHash:previewHash,width:full.width,height:full.height)
    }
}

/// Reads a PDF as pictures for the pages of a new note: every PDF page becomes one picture on a page of its own, with notes followed by a free page.
/// A PDF exported by a reMarkable keeps the original page and the handwriting added on the device apart, in separate content streams of the page.
/// Those are read as two pictures, the handwriting above the original, so the handwriting can be moved or removed on its own.
final class PDFPages {
    struct Layer { let png: Data;let size: CGSize }
    enum Layout: Sendable { case wholePage,withNotes }
    static let limit=200
    /// The largest file the import reads.
    static let maxBytes=500_000_000
    /// Where a PDF page of this size lies on a page of 720 by 1000, and whether its picture is turned a quarter for that.
    /// A whole page turns a wide sheet as it lies in a binder, its top at the left edge. With notes the sheet stays upright at the top, as large as fits, since the notes have the next page to themselves.
    /// A narrow leaf shows the page from 48 to 672 only, so the picture keeps to those 624 points and no display cuts it.
    nonisolated static func placement(of size: CGSize,in layout: Layout) -> (frame: CGRect,turned: Bool) {
        let wide=size.width>size.height
        // 1920 times 1000/1920 comes out a hair above 1000, and a page refuses a frame that reaches past its edge.
        switch layout {
        case .wholePage:
            let upright=wide ? CGSize(width:size.height,height:size.width) : size,fit=min(624/upright.width,1000/upright.height)
            let width=min(624,upright.width*fit),height=min(1000,upright.height*fit)
            return (CGRect(x:(720-width)/2,y:(1000-height)/2,width:width,height:height),wide)
        case .withNotes:
            let fit=min(624/size.width,1000/size.height),width=min(624,size.width*fit)
            return (CGRect(x:wide ? (720-width)/2 : 48,y:0,width:width,height:min(1000,size.height*fit)),false)
        }
    }
    private let original: CGPDFDocument
    private let handwriting: CGPDFDocument?
    private let written: Set<Int>
    /// The pages the import takes: a longer PDF gives its first `limit`, and the question before the import says so.
    var count: Int { min(original.numberOfPages,Self.limit) }
    enum Refusal: LocalizedError {
        case locked
        var errorDescription: String? { String(localized:"This PDF is protected by a password.") }
    }
    /// A PDF shared from another app can arrive under a name the system made up, "file_" and an identifier. The title the PDF carries itself is the better one then.
    nonisolated static func title(of url: URL,_ data: Data) -> String {
        let name=url.deletingPathExtension().lastPathComponent
        guard name.isEmpty || name.range(of:#"^(file_)?[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$"#,options:.regularExpression) != nil else { return name }
        guard let pdf=try? Self.document(data) else { return String(localized:"Imported PDF") }
        // The information dictionary is a bare pointer into the document; the document has to live until the text is copied out.
        let own=withExtendedLifetime(pdf) { () -> String in
            var value: CGPDFStringRef?
            guard let info=pdf.info,CGPDFDictionaryGetString(info,"Title",&value),let value,let text=CGPDFStringCopyTextString(value) as String? else { return "" }
            return text.split(whereSeparator:\.isNewline).joined(separator:" ").trimmingCharacters(in:.whitespaces)
        }
        return own.isEmpty ? String(localized:"Imported PDF") : String(own.prefix(200))
    }
    /// Opens a PDF as the import reads it: unlocked with the empty password, with one page at least. Of a longer one only the first `limit` pages are read.
    nonisolated static func document(_ data: Data) throws -> CGPDFDocument {
        guard let provider=CGDataProvider(data:data as CFData),let document=CGPDFDocument(provider) else { throw NotebookError.invalidAsset }
        guard !document.isEncrypted || document.unlockWithPassword("") else { throw Refusal.locked }
        guard document.numberOfPages>0 else { throw NotebookError.invalidAsset }
        // A page no picture can be made of would otherwise fail the import after the question and after the pages before it.
        for number in 1...min(document.numberOfPages,limit) {
            guard let box=document.page(at:number)?.getBoxRect(.cropBox),box.width>1,box.height>1,box.width<=20_000,box.height<=20_000 else { throw NotebookError.invalidAsset }
        }
        return document
    }
    init(_ data: Data) throws {
        let whole=try Self.document(data)
        // The pages a reMarkable wrote on: their graphics state is named FXE1 and their content has the original streams and one more.
        let marked=Set((1...whole.numberOfPages).filter { number in
            guard let page=whole.page(at:number)?.dictionary else { return false }
            var resources: CGPDFDictionaryRef?,states: CGPDFDictionaryRef?,state: CGPDFObjectRef?,contents: CGPDFArrayRef?
            return CGPDFDictionaryGetDictionary(page,"Resources",&resources) && CGPDFDictionaryGetDictionary(resources!,"ExtGState",&states)
                && CGPDFDictionaryGetObject(states!,"FXE1",&state) && CGPDFDictionaryGetArray(page,"Contents",&contents) && CGPDFArrayGetCount(contents!)>=2
        })
        if !marked.isEmpty,let split=Self.split(data),split.pages == marked.count,let first=try? Self.document(split.original),let second=try? Self.document(split.handwriting),
           first.numberOfPages == whole.numberOfPages,second.numberOfPages == whole.numberOfPages {
            original=first;handwriting=second;written=marked
        } else { original=whole;handwriting=nil;written=[] }
    }
    /// The picture of a page, and above it the handwriting where the page has some.
    func layers(at number: Int,in layout: Layout) throws -> [Layer] {
        var result=[try Self.render(original,number,transparent:false,layout:layout)]
        if let handwriting,written.contains(number) { result.append(try Self.render(handwriting,number,transparent:true,layout:layout)) }
        return result
    }
    private static func render(_ document: CGPDFDocument,_ number: Int,transparent: Bool,layout: Layout) throws -> Layer {
        guard let page=document.page(at:number) else { throw NotebookError.invalidAsset }
        let box=page.getBoxRect(.cropBox),turned=page.rotationAngle%180 != 0
        let size=turned ? CGSize(width:box.height,height:box.width) : box.size
        guard size.width>1,size.height>1,size.width<=20_000,size.height<=20_000 else { throw NotebookError.invalidAsset }
        // Two pixels for every point the picture takes on the page: as sharp as a page is ever shown.
        let placed=placement(of:size,in:layout),scale=2*placed.frame.width/(placed.turned ? size.height : size.width)
        // A sheet thousands of times longer than wide keeps one pixel across, so every page the check lets through can be drawn.
        let pixels=CGSize(width:max(1,(size.width*scale).rounded()),height:max(1,(size.height*scale).rounded()))
        let width=Int(placed.turned ? pixels.height : pixels.width),height=Int(placed.turned ? pixels.width : pixels.height)
        guard let bitmap=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw NotebookError.invalidAsset }
        bitmap.setFillColor(UIColor.white.cgColor);bitmap.fill(CGRect(x:0,y:0,width:width,height:height))
        // A quarter turn to the left: the top of the sheet comes to the left edge of the picture.
        if placed.turned { bitmap.translateBy(x:CGFloat(width),y:0);bitmap.rotate(by:.pi/2) }
        bitmap.scaleBy(x:scale,y:scale)
        bitmap.concatenate(page.getDrawingTransform(.cropBox,rect:CGRect(origin:.zero,size:size),rotate:0,preserveAspectRatio:true))
        bitmap.drawPDFPage(page)
        if transparent,let data=bitmap.data {
            // The device draws its marker so that it only darkens the page. As a picture of its own it would cover what lies beneath.
            // Drawn on white, every pixel is made as clear as it is light: ink stays solid, marker lets the page show through, bare paper is clear.
            let bytes=data.bindMemory(to:UInt8.self,capacity:width*height*4)
            for offset in stride(from:0,to:width*height*4,by:4) {
                let light=min(bytes[offset],bytes[offset+1],bytes[offset+2])
                bytes[offset] -= light;bytes[offset+1] -= light;bytes[offset+2] -= light;bytes[offset+3]=255-light
            }
        }
        guard let image=bitmap.makeImage(),let png=UIImage(cgImage:image).pngData() else { throw NotebookError.invalidAsset }
        return Layer(png:png,size:size)
    }
    /// The same file twice: once every written page keeps only its original content streams, once only the stream the reMarkable added.
    /// The list of streams is shortened in place and filled up with spaces, so no place in the file moves.
    static func split(_ data: Data) -> (original: Data,handwriting: Data,pages: Int)? {
        guard let text=String(data:data,encoding:.isoLatin1),text.contains("/FXE1") else { return nil }
        let whole=text as NSString
        guard let contents=try? NSRegularExpression(pattern:#"/Contents\s*(?:(\[[^\]]*\])|(\d+)\s+0\s+R)"#),
              let reference=try? NSRegularExpression(pattern:#"\d+\s+0\s+R"#) else { return nil }
        var first=whole.mutableCopy() as! NSMutableString,second=whole.mutableCopy() as! NSMutableString,pages=0
        for match in contents.matches(in:text,range:NSRange(location:0,length:whole.length)) {
            // The object the entry stands in must be a page the device wrote on.
            let before=whole.range(of:" obj",options:.backwards,range:NSRange(location:0,length:match.range.location))
            let after=whole.range(of:"endobj",range:NSRange(location:match.range.location,length:whole.length-match.range.location))
            guard before.location != NSNotFound,after.location != NSNotFound,
                  whole.substring(with:NSRange(location:before.location,length:after.location-before.location)).contains("/FXE1") else { continue }
            var list=match.range(at:1)
            if list.location == NSNotFound {
                // The list stands in an object of its own.
                let number=whole.substring(with:match.range(at:2))
                guard let object=try? NSRegularExpression(pattern:"(?<![0-9])"+number+#"\s+0\s+obj\s*(\[[^\]]*\])"#),
                      let found=object.firstMatch(in:text,range:NSRange(location:0,length:whole.length)) else { continue }
                list=found.range(at:1)
            }
            let streams=reference.matches(in:text,range:list).map { whole.substring(with:$0.range) }
            guard streams.count>=2 else { continue }
            func padded(_ kept: [String]) -> String { ("["+kept.joined(separator:" ")+"]").padding(toLength:list.length,withPad:" ",startingAt:0) }
            first.replaceCharacters(in:list,with:padded(Array(streams.dropLast())));second.replaceCharacters(in:list,with:padded([streams.last!]))
            pages += 1
        }
        guard pages>0,let original=(first as String).data(using:.isoLatin1),let handwriting=(second as String).data(using:.isoLatin1),
              original.count == data.count,handwriting.count == data.count else { return nil }
        return (original,handwriting,pages)
    }
}
