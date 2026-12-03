import UIKit
import PencilKit
import ImageIO
import UniformTypeIdentifiers
import MeetingBookCore

struct PageClipboard: Codable {
    static let type="de.meetingbook.editable-page"
    var version=1
    let content: PageContent
    let assets: [String:Data]
    let fonts: [FontVersion]
    func validate() throws {
        guard version == 1 else { throw NotebookError.unsupportedVersion }
        try content.validate()
        guard assets.count<=1100,fonts.count<=100,assets.values.reduce(0,{ $0+$1.count })<=100_000_000,
              Set(fonts.map(\.id)).count == fonts.count else { throw NotebookError.invalidAsset }
        let required=content.assetHashes.union(fonts.map(\.assetHash))
        guard Set(assets.keys)==required,content.textBlocks.compactMap(\.fontVersionID).allSatisfy({ id in fonts.contains { $0.id == id } }) else { throw NotebookError.invalidAsset }
        for (hash,bytes) in assets { guard PageContent.isHash(hash),AssetStore.hash(bytes)==hash else { throw NotebookError.hashMismatch } }
        for version in fonts { try FontValidation.validateGenerated(assets[version.assetHash]!) }
        if let hash=content.drawingAssetHash { _ = try PKDrawing(data:assets[hash]!) }
        for image in content.images {
            for hash in [image.assetHash,image.previewAssetHash].compactMap({ $0 }) { try Self.validatePicture(assets[hash]!,preview:hash == image.previewAssetHash) }
        }
    }
    /// One PNG within the import pixel limit, without EXIF, GPS or IPTC and upright, read from its header alone; a preview at most 4096 pixels long.
    static func validatePicture(_ bytes: Data,preview: Bool) throws {
        guard let source=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              CGImageSourceGetCount(source)==1,CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let width=properties[kCGImagePropertyPixelWidth] as? Int,let height=properties[kCGImagePropertyPixelHeight] as? Int,
              width>0,height>0,width<=40_000_000/height,
              properties[kCGImagePropertyGPSDictionary] == nil,properties[kCGImagePropertyExifDictionary] == nil,
              properties[kCGImagePropertyIPTCDictionary] == nil,
              (properties[kCGImagePropertyOrientation] as? Int ?? 1)==1 else { throw NotebookError.invalidAsset }
        if preview { guard max(width,height)<=4096 else { throw NotebookError.invalidAsset } }
    }
    @MainActor static func copy(content: PageContent, store: NotebookStore) async throws {
        let lease=store.protection.retain(blocksCollection:true);defer {withExtendedLifetime(lease){}}
        let fonts=try await store.fontVersions().filter { font in content.textBlocks.contains { $0.fontVersionID == font.id } }
        var assets: [String:Data]=[:]
        for hash in content.assetHashes.union(fonts.map(\.assetHash)) { assets[hash]=try await store.assets.read(hash:hash) }
        let payload=PageClipboard(content:content,assets:assets,fonts:fonts);try payload.validate()
        let encoded=try JSONEncoder().encode(payload);guard encoded.count<=140_000_000 else { throw NotebookError.invalidAsset }
        let resources=try await PageRenderer.resources(for:content,store:store)
        let fallback=try PageRenderer.image(content,resources:resources).pngData()!
        UIPasteboard.general.setItems([[Self.type:encoded,UTType.png.identifier:fallback]])
    }
    /// What Paste says when it puts nothing on the page: the clipboard holds neither page nor picture, or a picture no reader takes.
    struct NothingToPaste: LocalizedError {
        var unreadable=false
        var errorDescription: String? { unreadable ? String(localized:"The picture on the clipboard cannot be read or is too large.") : String(localized:"The clipboard holds no page and no picture.") }
    }
    /// Whether the clipboard holds a page or a picture, asked of its types alone: reading its data makes the system ask for permission to paste.
    static func offers(_ board: UIPasteboard = .general) -> Bool {
        board.contains(pasteboardTypes:[type]) || board.hasImages || board.types.contains { UTType($0)?.conforms(to:.image) == true }
    }
    @MainActor static func paste(into session: EditorSession,from board: UIPasteboard = .general) async throws {
        // Where the types already say there is nothing to paste nothing is read, so text copied in another app brings no question from the system.
        guard offers(board) else { throw NothingToPaste() }
        // This read happens only in response to the explicit Paste command.
        if let data=board.data(forPasteboardType:type) {
            guard data.count<=140_000_000 else { throw NotebookError.invalidAsset }
            let payload=try JSONDecoder().decode(Self.self,from:data);try payload.validate()
            try await session.flush()
            let token=session.beginAssetWrite(pageID:session.activePageID);defer {session.endAssetWrite(token)}
            for (hash,bytes) in payload.assets { let staged=try await session.store.assets.stage(data:bytes,expectedHash:hash);_ = try await session.store.assets.finalize(staged) }
            try await session.paste(content:EditorSession.freshIDs(payload.content),fonts:payload.fonts,completingAssetToken:token)
        } else {
            // The import takes one still picture; a GIF of several frames, a WebP or any other kind it refuses comes in through UIImage as PNG.
            let raw=board.types.compactMap { UTType($0) }.first { $0.conforms(to:.image) }.flatMap { board.data(forPasteboardType:$0.identifier) }
            // The two readers behind the first decode and encode off the main actor. The page is the one Paste was asked for, whatever is turned to meanwhile.
            let token=session.beginAssetWrite(pageID:session.activePageID);defer { session.endAssetWrite(token) }
            for candidate in [{ raw },{ await Task.detached { raw.flatMap { UIImage(data:$0)?.pngData() } }.value },{ let image=board.image;return await Task.detached { image?.pngData() }.value }] as [@MainActor () async -> Data?] {
                guard let data=await candidate() else { continue }
                do { try await session.importImage(data,completingAssetToken:token);return } catch NotebookError.invalidAsset {}
            }
            // The types promised a picture, so what is left here is one that gave no data or that no reader took.
            throw NothingToPaste(unreadable:true)
        }
    }
}
