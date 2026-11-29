import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib
import MeetingBookCore

/// A board is stored as an ordinary picture. Its format and its document ride in private ancillary PNG chunks, which every decoder skips and every validator lets through.
/// `mbBr` holds the format right after IHDR, so it is read without passing the pixels. After the last IDAT, so a decoder reaches the pixels first,
/// `mbBd` chunks hold the document and `mbBf` chunks the raw bytes of its files, one after the other.
enum BoardPNG {
    /// The board reader checks the document with `ImportValidation.validateJSON`, whose limit this is: the writer never stores a board the reader refuses.
    static let payloadLimit=16_000_000
    /// The whole picture with every chunk. Sync carries up to 50 MB per asset.
    static let assetLimit=40_000_000
    /// Decoders built on libpng refuse a single chunk above 8 MB by default.
    static let chunkLimit=1_000_000
    /// The original carries the preview's pixels, so it has to pass the preview's edge limit in PageClipboard.validate as well.
    static let edgeLimit=4096
    /// ImageIO writes IDAT in 16 KB chunks, so a picture of `cleanPNG`'s 100 MB has about 6,100. A file of empty chunks stops here instead of costing memory and time.
    static let chunkCountLimit=10_000
    struct Chunk { let type: String;let body: Range<Int>;let whole: Range<Int> }
    static let signature=Data([137,80,78,71,13,10,26,10])

    /// The chunks in order, with ranges into `png`. A length that runs past the end or more than `chunkCountLimit` chunks throw.
    static func chunks(in png: Data,through stop: String?=nil) throws -> [Chunk] {
        var result: [Chunk]=[],offset=png.startIndex+8
        while offset<png.endIndex,stop == nil || result.last?.type != stop {
            guard offset<=png.endIndex-12,result.count<chunkCountLimit else { throw NotebookError.invalidAsset }
            let length=number(png,at:offset)
            guard length<=png.endIndex-offset-12 else { throw NotebookError.invalidAsset }
            result.append(Chunk(type:String(decoding:png[offset+4..<offset+8],as:UTF8.self),body:offset+8..<offset+8+length,whole:offset..<offset+12+length))
            offset+=12+length
        }
        return result
    }
    /// Pixels only: source EXIF, GPS and IPTC dictionaries never enter the destination.
    static func cleanPNG(_ image: CGImage) throws -> Data {
        let bytes=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else { throw NotebookError.invalidAsset }
        CGImageDestinationAddImageAndMetadata(destination,image,CGImageMetadataCreateMutable(),nil)
        guard CGImageDestinationFinalize(destination),bytes.length<=100_000_000 else { throw NotebookError.invalidAsset }
        // ImageIO adds an eXIf chunk even for empty metadata; omit that complete chunk.
        let encoded=bytes as Data
        return try chunks(in:encoded).reduce(into:Data(encoded.prefix(8))) { clean,chunk in if chunk.type != "eXIf" { clean.append(encoded[chunk.whole]) } }
    }
    /// The preview without `payload`, the original with it and its `files`. Board chunks already in `png` are replaced, so an original without its document is byte for byte its preview.
    static func write(png: Data,format: Int,payload: Data?=nil,files: [Data]=[]) throws -> Data {
        let parts=try chunks(in:png).filter { !["mbBr","mbBd","mbBf"].contains($0.type) }
        guard png.prefix(8) == signature,let header=parts.first,header.type == "IHDR",header.body.count == 13,let end=parts.last,end.type == "IEND",
              parts.dropLast().allSatisfy({ $0.type != "IEND" }),(1...edgeLimit).contains(number(png,at:header.body.lowerBound)),(1...edgeLimit).contains(number(png,at:header.body.lowerBound+4)),
              let marker=UInt32(exactly:format),marker>0,payload.map({ !$0.isEmpty && $0.count<=payloadLimit }) ?? files.isEmpty,
              files.reduce(png.count+(payload?.count ?? 0),{ $0+$1.count })<=assetLimit else { throw NotebookError.invalidAsset }
        var result=signature+png[header.whole]+chunk("mbBr",withUnsafeBytes(of:marker.bigEndian) { Data($0) })
        for part in parts.dropFirst().dropLast() { result.append(png[part.whole]) }
        for (type,body) in (payload.map { [("mbBd",$0)] } ?? [])+files.map({ ("mbBf",$0) }) {
            for start in stride(from:body.startIndex,to:body.endIndex,by:chunkLimit) { result.append(chunk(type,body[start..<min(start+chunkLimit,body.endIndex)])) }
        }
        result.append(png[end.whole])
        guard result.count<=assetLimit else { throw NotebookError.invalidAsset }
        return result
    }
    /// The board document (`mbBd`) or its files (`mbBf`); nil for a plain picture and for any damage, such as a broken length, a wrong checksum or bytes above the limit.
    static func payload(in png: Data,type: String="mbBd") -> Data? {
        guard png.prefix(8) == signature,png.count<=assetLimit,let parts=try? chunks(in:png) else { return nil }
        let limit=type == "mbBd" ? payloadLimit : assetLimit
        var result=Data()
        for part in parts where part.type == type {
            guard part.body.count<=limit-result.count,checked(part,in:png) else { return nil }
            result.append(png[part.body])
        }
        return result.isEmpty ? nil : result
    }
    /// The board format from the marker, without reading past the first IDAT; nil for a plain picture.
    static func format(in png: Data) -> Int? {
        guard png.prefix(8) == signature,let parts=try? chunks(in:png,through:"IDAT"),
              let marker=parts.first(where:{ $0.type == "mbBr" }),marker.body.count == 4,checked(marker,in:png) else { return nil }
        let value=number(png,at:marker.body.lowerBound);return value>0 ? value : nil
    }
    static func chunk(_ type: String,_ body: Data) -> Data {
        let named=Data(type.utf8)+body
        return withUnsafeBytes(of:UInt32(body.count).bigEndian) { Data($0) }+named+withUnsafeBytes(of:crc(named).bigEndian) { Data($0) }
    }
    private static func crc(_ data: Data) -> UInt32 { data.withUnsafeBytes { UInt32(zlib.crc32(0,$0.bindMemory(to:Bytef.self).baseAddress,uInt($0.count))) } }
    static func checked(_ part: Chunk,in png: Data) -> Bool { crc(png[part.whole.lowerBound+4..<part.body.upperBound]) == UInt32(number(png,at:part.body.upperBound)) }
    static func number(_ data: Data,at offset: Int) -> Int { data[offset..<offset+4].reduce(0) { ($0<<8)|Int($1) } }
}
