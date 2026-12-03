import XCTest
import ImageIO
import UIKit
import MeetingBookCore
@testable import MeetingBook

@MainActor final class PictureRotationTests: XCTestCase {
    /// Six pixels of a 3 by 2 picture, each its own colour, one half clear, so a pixel in the wrong place or a premultiplied round trip shows.
    static func tiny() throws -> CGImage {
        var bytes=Data()
        for i in 0..<6 { let alpha: UInt8=i == 4 ? 128 : 255;bytes.append(contentsOf:[UInt8(10+i*40),UInt8(200-i*30),UInt8(i*7),alpha]) }
        return try XCTUnwrap(CGImage(width:3,height:2,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:12,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                                     provider:CGDataProvider(data:bytes as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent))
    }
    static func bytes(_ image: CGImage) -> [UInt8] { Array(image.dataProvider!.data! as Data) }
    static func size(_ png: Data) -> CGSize? { UIImage(data:png).map { CGSize(width:$0.size.width*$0.scale,height:$0.size.height*$0.scale) } }
    /// A red frame 4 points wide, round corners and the strong shadow, as the Format menu sets them.
    static let framed=PictureStyle(stroke:BoardColor(red:0.85,green:0.12,blue:0.12),lineWidth:4,cornerRadius:16,shadow:.strong)

    func testCarrierRoundTripGivesOriginalAndAngle() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),shown=try BoardPNGTests.picture(width:320,height:250)
        let carried=try PictureRotation.write(png:shown,angle:37_500,original:original)
        XCTAssertEqual(PictureRotation.angle(in:carried),37_500)
        XCTAssertEqual(PictureRotation.original(in:carried)?.png,original);XCTAssertEqual(PictureRotation.original(in:carried)?.angle,37_500)
        XCTAssertNil(PictureRotation.angle(in:original));XCTAssertNil(PictureRotation.original(in:original))
        // The preview carries the marker alone; it is no carrier.
        let preview=try PictureRotation.write(png:shown,angle:37_500)
        XCTAssertEqual(PictureRotation.angle(in:preview),37_500);XCTAssertNil(PictureRotation.original(in:preview))
        XCTAssertNil(BoardPNG.format(in:carried),"A turned picture is no board")
        // Pixels decode as those of the turned picture.
        XCTAssertEqual(BoardPNGTests.pixels(carried),BoardPNGTests.pixels(shown))
    }

    func testStyleRidesBesideTheOriginalAndBuild31PicturesHaveNone() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),shown=try BoardPNGTests.picture(width:320,height:250)
        var style=Self.framed;style.ow=300;style.oh=200
        let carried=try PictureRotation.write(png:shown,angle:0,style:style,original:original)
        XCTAssertEqual(PictureRotation.style(in:carried),style);XCTAssertNil(PictureRotation.angle(in:carried),"Upright, no turn marker")
        XCTAssertEqual(Array(try BoardPNG.chunks(in:carried).map(\.type).prefix(2)),["IHDR","mbSt"])
        let found=try XCTUnwrap(PictureRotation.original(in:carried),"The original of a styled upright picture")
        XCTAssertEqual(found.png,original);XCTAssertEqual(found.angle,0);XCTAssertEqual(found.style,style)
        XCTAssertEqual(BoardPNGTests.pixels(carried),BoardPNGTests.pixels(shown));XCTAssertNoThrow(try PageClipboard.validatePicture(carried,preview:false))
        let turned=try PictureRotation.write(png:shown,angle:37_500,style:style,original:original)
        XCTAssertEqual(PictureRotation.original(in:turned)?.angle,37_500);XCTAssertEqual(PictureRotation.original(in:turned)?.style,style)
        // A plain style writes no chunk, and an upright plain picture takes no marker at all.
        XCTAssertFalse(try BoardPNG.chunks(in:PictureRotation.write(png:shown,angle:37_500,style:PictureStyle(lineWidth:8))).contains { $0.type == "mbSt" })
        XCTAssertThrowsError(try PictureRotation.write(png:shown,angle:0,style:PictureStyle(lineWidth:8)))
        // A Build 31 picture, turned and carrying its original, reads as before and has no style.
        let old=try PictureRotation.write(png:shown,angle:37_500,original:original)
        XCTAssertNil(PictureRotation.style(in:old));XCTAssertEqual(PictureRotation.original(in:old)?.png,original);XCTAssertEqual(PictureRotation.original(in:old)?.angle,37_500)
        XCTAssertNil(PictureRotation.original(in:old)?.style)
        XCTAssertNil(PictureRotation.original(in:try PictureRotation.write(png:shown,angle:0,style:style,original:carried)),"An original that is styled itself is refused")
    }

    func testADamagedOrOddStyleReadsAsNone() throws {
        let shown=try BoardPNGTests.picture(width:30,height:20),parts=try BoardPNG.chunks(in:shown)
        func with(_ text: String) -> Data { BoardPNG.signature+shown[parts[0].whole]+BoardPNG.chunk("mbSt",Data(text.utf8))+parts.dropFirst().reduce(Data()) { $0+shown[$1.whole] } }
        let good=#"{"cornerRadius":16,"dash":"solid","lineWidth":4,"oh":0,"opacity":1,"ow":0,"shadow":{"opacity":0.45,"radius":16,"x":0,"y":8},"stroke":{"blue":0.12,"green":0.12,"opacity":1,"red":0.85},"v":1}"#
        XCTAssertEqual(PictureRotation.style(in:with(good)),Self.framed)
        // The string above is a picture of Builds 33 to 36, which names no width. Those builds in turn read a picture that names one, since a key a reader does not know is skipped.
        var wide=Self.framed;wide.bw=348
        XCTAssertEqual(PictureRotation.style(in:with(good.replacingOccurrences(of:#""cornerRadius":16"#,with:#""bw":348,"cornerRadius":16"#))),wide)
        XCTAssertEqual(PictureRotation.style(in:with(good.replacingOccurrences(of:#""v":1"#,with:#""v":1,"zz":1"#))),Self.framed,"An unknown key is ignored")
        var flipped=with(good);flipped[try XCTUnwrap(BoardPNG.chunks(in:flipped).first { $0.type == "mbSt" }).body.lowerBound+3]^=1
        XCTAssertNil(PictureRotation.style(in:flipped),"A flipped bit fails the checksum")
        XCTAssertNil(PictureRotation.style(in:with(String(good.dropLast())+#","pad":""#+String(repeating:"x",count:PictureRotation.styleLimit)+#""}"#)),"Too long")
        for (from,to) in [(#""lineWidth":4"#,#""lineWidth":NaN"#),(#""lineWidth":4"#,#""lineWidth":0"#),(#""lineWidth":4"#,#""lineWidth":21"#),(#""opacity":1,"ow""#,#""opacity":0,"ow""#),
                          (#""cornerRadius":16"#,#""cornerRadius":1e400"#),(#""cornerRadius":16"#,#""cornerRadius":-1"#),(#""radius":16"#,#""radius":40"#),(#""y":8"#,#""y":17"#),
                          (#""red":0.85"#,#""red":1.5"#),(#""v":1"#,#""v":2"#),(#""solid""#,#""wavy""#),(#""ow":0"#,#""ow":-3"#),
                          (#""v":1"#,#""v":1,"bw":0"#),(#""v":1"#,#""v":1,"bw":-1"#),(#""v":1"#,#""v":1,"bw":5000"#),(#""v":1"#,#""v":1,"bw":"x""#)] {
            XCTAssertNil(PictureRotation.style(in:with(good.replacingOccurrences(of:from,with:to))),to)
        }
    }

    func testABakeNamesTheFrameWidthItsLookWasDrawnFor() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),styled=try PictureRotation.bake(original,by:0,style:Self.framed,frame:CGSize(width:300,height:200))
        // The photo's 300 points and the 24 of the strong shadow on each side, in both files. The look itself names no width.
        XCTAssertEqual(PictureRotation.style(in:styled.original)?.bw,348);XCTAssertEqual(PictureRotation.style(in:styled.preview)?.bw,348)
        XCTAssertEqual(PictureRotation.style(in:styled.original)?.look,Self.framed);XCTAssertEqual(styled.style,Self.framed);XCTAssertNil(styled.style.bw)
        // A quarter turn stands 200 wide in the same shadow.
        XCTAssertEqual(PictureRotation.style(in:try PictureRotation.bake(styled.original,by:90,frame:CGSize(width:348,height:248)).original)?.bw,248)
        // Without a frame nothing says how wide a point is, so no width is named.
        XCTAssertNil(try XCTUnwrap(PictureRotation.style(in:try PictureRotation.bake(original,by:0,style:Self.framed).original)).bw)
    }

    func testAPlainFreeTurnNamesTheSizeOfItsOriginalAndNoStyle() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),shown=try BoardPNGTests.picture(width:320,height:250),tilted=try PictureRotation.bake(original,by:37.5)
        for png in [tilted.original,tilted.preview] { XCTAssertEqual(PictureRotation.originalSize(in:png),CGSize(width:300,height:200));XCTAssertNil(PictureRotation.style(in:png),"A size alone is no look") }
        XCTAssertEqual(PictureRotation.original(in:tilted.original)?.png,original);XCTAssertNil(PictureRotation.original(in:tilted.original)?.style)
        // A short quarter turn carries the marker alone, and a picture an earlier build tilted names no size.
        XCTAssertNil(PictureRotation.originalSize(in:try PictureRotation.bake(original,by:90).original))
        XCTAssertNil(PictureRotation.originalSize(in:try PictureRotation.write(png:shown,angle:37_500,original:original)))
        XCTAssertEqual(PictureRotation.originalSize(in:try PictureRotation.bake(original,by:0,style:Self.framed,frame:CGSize(width:300,height:200)).original),CGSize(width:300,height:200))
    }

    func testTheCornersOfATurnedPictureLieOnTheSidesOfItsBox() {
        func near(_ a: [CGPoint],_ b: [CGPoint],_ message: String) { XCTAssertEqual(a.count,4,message);for (p,q) in zip(a,b) { XCTAssertEqual(p.x,q.x,accuracy:0.01,message);XCTAssertEqual(p.y,q.y,accuracy:0.01,message) } }
        // A square at 45 degrees stands on its corner: top left of the original at the top, top right at the right.
        near(PictureRotation.corners(in:CGRect(x:0,y:0,width:100,height:100),size:CGSize(width:50,height:50),angle:45_000),[CGPoint(x:50,y:0),CGPoint(x:100,y:50),CGPoint(x:0,y:50),CGPoint(x:50,y:100)],"Square at 45")
        let size=CGSize(width:300,height:200),box=PictureRotation.bounds(size,degrees:30),own=CGRect(origin:.zero,size:box),corners=PictureRotation.corners(in:own,size:size,angle:30_000)
        near(corners,[CGPoint(x:100,y:0),CGPoint(x:box.width,y:150),CGPoint(x:0,y:box.height-150),CGPoint(x:box.width-100,y:box.height)],"300 by 200 at 30")
        // In the room of a shadow every corner lies that much further in.
        near(PictureRotation.corners(in:own.insetBy(dx:-24,dy:-24).offsetBy(dx:24,dy:24),size:size,angle:30_000,pad:24),corners.map { CGPoint(x:$0.x+24,y:$0.y+24) },"With a shadow")
        // A box a little off the picture's aspect still has each corner on a side.
        let stretched=PictureRotation.corners(in:CGRect(x:0,y:0,width:400,height:300),size:size,angle:30_000)
        XCTAssertEqual(stretched[0].y,0,accuracy:0.01);XCTAssertEqual(stretched[1].x,400,accuracy:0.01);XCTAssertEqual(stretched[2].x,0,accuracy:0.01);XCTAssertEqual(stretched[3].y,300,accuracy:0.01)
        // A quarter turn puts the top left of the original at the top right, inside the shadow.
        near(PictureRotation.corners(in:CGRect(x:0,y:0,width:248,height:348),size:size,angle:90_000,pad:24),[CGPoint(x:224,y:24),CGPoint(x:224,y:324),CGPoint(x:24,y:24),CGPoint(x:24,y:324)],"Quarter turn with a shadow")
    }

    func testALookPassesFromAFifthNarrowerToAQuarterWiderThanDrawn() {
        var style=Self.framed;style.bw=400
        for (width,keeps) in [(400.0,true),(324.0,true),(496.0,true),(320.0,true),(500.0,true),(316.0,false),(504.0,false)] { XCTAssertEqual(PictureRotation.keepsLook(style,at:width),keeps,"\(width)") }
        XCTAssertFalse(PictureRotation.keepsLook(Self.framed,at:400),"A picture of Builds 33 to 36 names no width, so its first pull bakes")
    }

    static func at(_ data: Data,_ width: Int,_ x: Int,_ y: Int) -> [UInt8] { Array(data[(y*width+x)*4..<(y*width+x)*4+4]) }

    func testALookIsBakedAsTheBoardDrawsIt() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),size=CGSize(width:300,height:200),red=BoardColor(red:0.85,green:0.12,blue:0.12)
        func baked(_ style: PictureStyle) throws -> (png: Data,pixels: Data,width: Int) {
            let png=try PictureRotation.bake(original,by:0,style:style,frame:size).original
            return (png,try XCTUnwrap(BoardPNGTests.pixels(png)),Int(try XCTUnwrap(Self.size(png)).width))
        }
        // The middle row runs below the red block of the test picture, through white.
        let framed=try baked(PictureStyle(stroke:red))
        XCTAssertEqual(framed.width,300);XCTAssertEqual(PictureRotation.style(in:framed.png)?.stroke,red);XCTAssertEqual(PictureRotation.original(in:framed.png)?.png,original)
        for x in [0,1,298,299] { let p=Self.at(framed.pixels,300,x,100);XCTAssertTrue(p[0]>180 && p[1]<70 && p[2]<70,"Red just inside the edge at \(x): \(p)") }
        for x in [4,10,295] { XCTAssertEqual(Self.at(framed.pixels,300,x,100),[255,255,255,255],"The picture further in at \(x)") }
        let rounded=try baked(PictureStyle(cornerRadius:16))
        XCTAssertEqual(Self.at(rounded.pixels,300,0,0)[3],0,"A round corner leaves the corner clear");XCTAssertEqual(Self.at(rounded.pixels,300,150,0)[3],255)
        XCTAssertEqual(Double(Self.at(try baked(PictureStyle(opacity:0.5)).pixels,300,150,100)[3]),128,accuracy:3,"Half opacity")
        // The strong shadow takes 16 for its blur and 8 for its offset on each side, and lies below the picture.
        let shadowed=try baked(PictureStyle(shadow:.strong)),box=try XCTUnwrap(Self.size(shadowed.png))
        XCTAssertEqual(box.width,348,accuracy:1);XCTAssertEqual(box.height,248,accuracy:1)
        XCTAssertGreaterThan(Self.at(shadowed.pixels,shadowed.width,174,230)[3],20,"Shadow below the picture");XCTAssertLessThan(Self.at(shadowed.pixels,shadowed.width,174,1)[3],8,"next to none at the top edge")
        XCTAssertEqual(Self.at(shadowed.pixels,shadowed.width,174,124),[255,255,255,255],"The picture itself stays whole")
    }

    func testAThinLineOnASmallPictureShownLargeIsDrawnAtAPixelForAPoint() throws {
        let original=try BoardPNGTests.picture(width:100,height:75),red=BoardColor(red:0.85,green:0.12,blue:0.12)
        let png=try PictureRotation.bake(original,by:0,style:PictureStyle(stroke:red,lineWidth:1),frame:CGSize(width:600,height:450)).original,size=try XCTUnwrap(Self.size(png))
        XCTAssertEqual(size.width,600,accuracy:1);XCTAssertEqual(size.height,450,accuracy:1);XCTAssertEqual(PictureRotation.original(in:png)?.png,original)
        // The lower half is white below the red block of the test picture.
        let pixels=try XCTUnwrap(BoardPNGTests.pixels(png)),width=Int(size.width),edge=Self.at(pixels,width,0,300)
        XCTAssertTrue(edge[0]>180 && edge[1]<70,"Red on the edge: \(edge)");XCTAssertGreaterThan(Self.at(pixels,width,12,300)[1],240,"and white further in")
        // Without a line nothing is drawn larger than the original.
        XCTAssertEqual(Self.size(try PictureRotation.bake(original,by:0,style:PictureStyle(cornerRadius:16),frame:CGSize(width:600,height:450)).original)?.width,100)
    }

    func testAStyledPictureTurnsWithItsLookAndComesBackWhole() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),styled=try PictureRotation.bake(original,by:0,style:Self.framed,frame:CGSize(width:300,height:200))
        XCTAssertEqual(styled.from,0);XCTAssertEqual(styled.angle,0);XCTAssertTrue(styled.was.isPlain);XCTAssertEqual(styled.style,Self.framed)
        XCTAssertEqual(PictureRotation.style(in:styled.preview)?.look,Self.framed,"The preview carries the look as well");XCTAssertNil(PictureRotation.original(in:styled.preview))
        // A quarter turn of a styled picture keeps its look and draws it upright again, so the shadow still falls downwards.
        let quarter=try PictureRotation.bake(styled.original,by:90,frame:CGSize(width:348,height:248))
        XCTAssertEqual(quarter.angle,90_000);XCTAssertEqual(quarter.style,Self.framed);XCTAssertEqual(quarter.padFrom,24)
        XCTAssertEqual(PictureRotation.original(in:quarter.original)?.png,original);XCTAssertEqual(PictureRotation.style(in:quarter.original)?.look,Self.framed)
        let turned=try XCTUnwrap(Self.size(quarter.original));XCTAssertEqual(turned.width,248,accuracy:1);XCTAssertEqual(turned.height,348,accuracy:1)
        // Plain and upright again, the very bytes of the original.
        let back=try PictureRotation.bake(quarter.original,by:-90,style:PictureStyle(),frame:CGSize(width:248,height:348))
        XCTAssertEqual(back.original,original);XCTAssertTrue(back.style.isPlain);XCTAssertEqual(back.was.look,Self.framed);XCTAssertEqual(back.was.ow,300)
        XCTAssertEqual(try PictureRotation.bake(styled.original,by:0,style:PictureStyle(lineWidth:8)).original,original,"Any plain style takes the look off")
        // A picture whose original was lost keeps the look in its pixels and counts as plain.
        let lost=try PictureRotation.write(png:BoardPNG.cleanPNG(XCTUnwrap(UIImage(data:styled.original)?.cgImage)),angle:0,style:Self.framed)
        let relooked=try PictureRotation.bake(lost,by:0,style:PictureStyle(opacity:0.5))
        XCTAssertTrue(relooked.was.isPlain);XCTAssertNil(PictureRotation.style(in:try XCTUnwrap(PictureRotation.original(in:relooked.original)).png),"The original it now carries has no style chunk")
    }

    func testFrameMakesRoomForTheShadowAroundTheSameCentre() {
        let grown=PictureRotation.frame(CGRect(x:100,y:100,width:300,height:200),size:CGSize(width:300,height:200),from:0,to:0,padTo:24)
        XCTAssertEqual(grown,CGRect(x:76,y:76,width:348,height:248))
        XCTAssertEqual(PictureRotation.frame(grown,size:CGSize(width:300,height:200),from:0,to:0,padFrom:24),CGRect(x:100,y:100,width:300,height:200),"and gives it back")
        // A whole PDF page shrinks so its shadow stays within the 624 points a narrow leaf shows.
        let page=PictureRotation.frame(CGRect(x:48,y:0,width:624,height:1000),size:CGSize(width:1248,height:2000),from:0,to:0,padTo:24)
        XCTAssertEqual(page.minX,48);XCTAssertEqual(page.maxX,672);XCTAssertLessThanOrEqual(page.height,1000);XCTAssertEqual(page.midY,500,accuracy:0.125)
    }

    func testAPictureOnThePageKeepsItsKeys() throws {
        // Store versions 1.0 and 1.1 encode the page again and compare its hash: a key more and they refuse it.
        var image=ImageElement(frame:.init(x:1,y:2,width:3,height:4),assetHash:String(repeating:"a",count:64),altText:"");image.previewAssetHash=image.assetHash
        XCTAssertEqual(Set(try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(image)) as? [String:Any]).keys),["assetHash","altText","frame","id","previewAssetHash","zIndex"])
    }

    func testAnEmbeddedOriginalThePasteCouldNotHoldIsIgnored() throws {
        let shown=try BoardPNGTests.picture(width:30,height:20),parts=try BoardPNG.chunks(in:shown)
        // A PNG whose header claims 30000 by 30000 pixels, with a sound checksum.
        var header=Data(shown[parts[0].body]);header.replaceSubrange(0..<8,with:withUnsafeBytes(of:UInt32(30_000).bigEndian) { Data($0) }+withUnsafeBytes(of:UInt32(30_000).bigEndian) { Data($0) })
        let huge=BoardPNG.signature+BoardPNG.chunk("IHDR",header)+parts.dropFirst().reduce(Data()) { $0+shown[$1.whole] }
        // A JPEG that tells where it was taken.
        let jpeg=NSMutableData(),destination=try XCTUnwrap(CGImageDestinationCreateWithData(jpeg,"public.jpeg" as CFString,1,nil))
        CGImageDestinationAddImage(destination,try XCTUnwrap(UIImage(data:shown)?.cgImage),[kCGImagePropertyGPSDictionary:[kCGImagePropertyGPSLatitude:52.0,kCGImagePropertyGPSLatitudeRef:"N"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        for (name,embedded) in [("IHDR",huge),("JPEG",jpeg as Data)] {
            let carrier=try PictureRotation.write(png:shown,angle:37_500,original:embedded)
            XCTAssertNil(PictureRotation.original(in:carrier),name)
            // The turn back to the start, which used to make the embedded bytes the picture, turns the picture as it is.
            let turned=try PictureRotation.bake(carrier,by:-37.5),kept=try XCTUnwrap(PictureRotation.original(in:turned.original)?.png,name)
            XCTAssertEqual(turned.from,0,name);XCTAssertNotEqual(kept,embedded,name);XCTAssertNoThrow(try PageClipboard.validatePicture(kept,preview:false),name)
            XCTAssertEqual(BoardPNGTests.pixels(kept),BoardPNGTests.pixels(shown),name)
        }
    }

    func testTurnStartsFromTheOriginal() throws {
        let original=try BoardPNGTests.picture(width:300,height:200)
        let first=try PictureRotation.bake(original,by:30),second=try PictureRotation.bake(first.original,by:60)
        XCTAssertEqual(first.from,0);XCTAssertEqual(first.angle,30_000);XCTAssertEqual(second.from,30_000);XCTAssertEqual(second.angle,90_000)
        XCTAssertEqual(second.size,CGSize(width:300,height:200))
        XCTAssertEqual(BoardPNGTests.pixels(second.original),BoardPNGTests.pixels(try BoardPNG.cleanPNG(PictureRotation.quarter(try XCTUnwrap(UIImage(data:original)?.cgImage),1))),"Not the free-angle picture of the first turn")
        // Back at 0 the picture is the plain original again: from a quarter by the inverse permutation, from a free angle the very bytes it carries.
        let back=try PictureRotation.bake(second.original,by:-90).original
        XCTAssertNil(PictureRotation.angle(in:back));XCTAssertEqual(BoardPNGTests.pixels(back),BoardPNGTests.pixels(original))
        XCTAssertEqual(try PictureRotation.bake(first.original,by:330).original,original)
    }

    func testQuarterTurnCarriesNoOriginalAndAFreeAngleGetsItBack() throws {
        let original=try BoardPNGTests.picture(width:300,height:200),quarter=try PictureRotation.bake(original,by:90)
        XCTAssertEqual(PictureRotation.angle(in:quarter.original),90_000);XCTAssertNil(PictureRotation.original(in:quarter.original))
        XCTAssertFalse(try BoardPNG.chunks(in:quarter.original).contains { $0.type == "mbRf" },"Only the permuted pixels and the marker")
        // A free angle asked of it embeds the original, got back by the inverse permutation.
        let free=try PictureRotation.bake(quarter.original,by:-60)
        XCTAssertEqual(free.from,90_000);XCTAssertEqual(free.angle,30_000);XCTAssertEqual(free.size,CGSize(width:300,height:200))
        XCTAssertEqual(BoardPNGTests.pixels(try XCTUnwrap(PictureRotation.original(in:free.original)?.png)),BoardPNGTests.pixels(original))
        // Three quarters on from a quarter permute once more.
        let full=try PictureRotation.bake(quarter.original,by:270)
        XCTAssertEqual(full.from,90_000);XCTAssertEqual(full.angle,0);XCTAssertEqual(BoardPNGTests.pixels(full.original),BoardPNGTests.pixels(original))
    }

    func testQuarterTurnPermutesPixelsAndFourGiveBackTheOriginal() throws {
        let image=try Self.tiny(),turned=try PictureRotation.quarter(image,1),before=Self.bytes(image),after=Self.bytes(turned)
        XCTAssertEqual(turned.width,2);XCTAssertEqual(turned.height,3)
        // Clockwise: the pixel at (x,y) goes to (h-1-y,x), byte for byte, the half clear one included.
        for y in 0..<2 { for x in 0..<3 { XCTAssertEqual(Array(after[((x*2)+(1-y))*4..<((x*2)+(1-y))*4+4]),Array(before[(y*3+x)*4..<(y*3+x)*4+4]),"\(x),\(y)") } }
        let twice=try PictureRotation.quarter(image,2),thrice=try PictureRotation.quarter(image,3)
        XCTAssertEqual(Self.bytes(try PictureRotation.quarter(turned,3)),before);XCTAssertEqual(Self.bytes(try PictureRotation.quarter(twice,2)),before)
        XCTAssertEqual(Self.bytes(try PictureRotation.quarter(thrice,1)),before)
        // Through the stored files: four quarter turns give back the original pixels, each one swapping the sides.
        let original=try BoardPNGTests.picture(width:300,height:200)
        var png=original
        for turn in 1...4 {
            png=try PictureRotation.bake(png,by:90).original
            XCTAssertEqual(Self.size(png),turn%2 == 1 ? CGSize(width:200,height:300) : CGSize(width:300,height:200),"\(turn)")
        }
        XCTAssertNil(PictureRotation.angle(in:png));XCTAssertEqual(BoardPNGTests.pixels(png),BoardPNGTests.pixels(original))
    }

    func testBakedTurnsGoClockwiseWithClearCorners() throws {
        // The red block of the test picture lies in its upper left, off centre, so a turn the wrong way shows.
        let original=try BoardPNGTests.picture(width:300,height:200),pixels=try XCTUnwrap(BoardPNGTests.pixels(original))
        let quarter=try XCTUnwrap(BoardPNGTests.pixels(try PictureRotation.bake(original,by:90).original))
        func at(_ data: Data,_ width: Int,_ x: Int,_ y: Int) -> [UInt8] { Array(data[(y*width+x)*4..<(y*width+x)*4+4]) }
        var moved=0
        for y in 0..<200 { for x in 0..<300 where at(quarter,200,199-y,x) != at(pixels,300,x,y) { moved+=1 } }
        XCTAssertEqual(moved,0,"Every pixel lands where a clockwise quarter puts it")
        // A free angle near a quarter agrees with the exact one, and a free angle leaves its corners clear.
        let image=try XCTUnwrap(UIImage(data:original)?.cgImage)
        let free=try XCTUnwrap(BoardPNGTests.pixels(try BoardPNG.cleanPNG(PictureRotation.turn(image,degrees:90))))
        XCTAssertEqual(at(free,200,140,110),at(quarter,200,140,110));XCTAssertEqual(at(free,200,30,250),at(quarter,200,30,250))
        XCTAssertGreaterThan(at(quarter,200,140,110)[0],200);XCTAssertLessThan(at(quarter,200,140,110)[1],60);XCTAssertGreaterThan(at(quarter,200,30,250)[1],200)
        let tilted=try PictureRotation.bake(original,by:37.5),width=try XCTUnwrap(Self.size(tilted.original)).width
        XCTAssertEqual(at(try XCTUnwrap(BoardPNGTests.pixels(tilted.original)),Int(width),0,0)[3],0)
    }

    func testRotationIsOneUndoStepAndLeavesBoardsAlone() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Drehen",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        let before=try XCTUnwrap(session.activeContent.images.first)
        try await session.rotateImage(before.id,by:90)
        let after=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertNotEqual(after.assetHash,before.assetHash);XCTAssertNotEqual(after.previewAssetHash,before.previewAssetHash)
        XCTAssertEqual(after.frame.width,before.frame.height);XCTAssertEqual(after.frame.height,before.frame.width)
        XCTAssertEqual(after.frame.x+after.frame.width/2,before.frame.x+before.frame.width/2)
        let stored=try await store.assets.read(hash:after.assetHash),shown=try await store.assets.read(hash:try XCTUnwrap(after.previewAssetHash))
        XCTAssertEqual(PictureRotation.angle(in:stored),90_000);XCTAssertEqual(PictureRotation.angle(in:shown),90_000)
        try await session.undo()
        XCTAssertEqual(session.activeContent.images.first,before,"One undo gives back the picture before the turn")
        let board=try await BoardPNGTests.page(try BoardPNGTests.board(payload:BoardPNGTests.payload(1_000)),in:store)
        session.setDraft(board,pageID:session.activePageID)
        try await session.rotateImage(board.images[0].id,by:90)
        XCTAssertEqual(session.activeContent.images.first?.assetHash,board.images[0].assetHash,"A board never turns")
    }

    func testFormatIsOneUndoStepTurnsWithThePictureAndLeavesBoardsAlone() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Format",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        let before=try XCTUnwrap(session.activeContent.images.first)
        try await session.formatImage(before.id,style:Self.framed)
        let framed=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertNotEqual(framed.assetHash,before.assetHash);XCTAssertNotEqual(framed.previewAssetHash,before.previewAssetHash)
        XCTAssertEqual(framed.frame.width,before.frame.width+48,"Room for the strong shadow on each side");XCTAssertEqual(framed.frame.height,before.frame.height+48)
        XCTAssertEqual(framed.frame.y+framed.frame.height/2,before.frame.y+before.frame.height/2,"Around the same centre");XCTAssertEqual(framed.frame.x,48,"and within the leaf it stood in")
        let stored=try await store.assets.read(hash:framed.assetHash),shown=try await store.assets.read(hash:try XCTUnwrap(framed.previewAssetHash))
        XCTAssertEqual(PictureRotation.style(in:stored)?.look,Self.framed);XCTAssertEqual(PictureRotation.style(in:shown)?.look,Self.framed)
        try await session.formatImage(framed.id,style:Self.framed)
        XCTAssertEqual(session.activeContent.images.first,framed,"The same look again changes nothing")
        try await session.undo();XCTAssertEqual(session.activeContent.images.first,before,"One undo gives back the plain picture, so the same look took no step")
        try await session.redo();XCTAssertEqual(session.activeContent.images.first,framed,"Redo gives the look back")
        // A turn keeps the look, and the box keeps the room for the shadow.
        try await session.rotateImage(framed.id,by:90)
        let turned=try XCTUnwrap(session.activeContent.images.first),png=try await store.assets.read(hash:turned.assetHash)
        XCTAssertEqual(turned.frame.width,framed.frame.height);XCTAssertEqual(turned.frame.height,framed.frame.width)
        XCTAssertEqual(PictureRotation.style(in:png)?.look,Self.framed);XCTAssertEqual(PictureRotation.angle(in:png),90_000)
        // Copies and pastes take the same files, so they keep the look.
        XCTAssertEqual(EditorSession.freshIDs(session.activeContent).images.map(\.assetHash),[turned.assetHash])
        let preview=try await store.assets.read(hash:try XCTUnwrap(turned.previewAssetHash))
        XCTAssertNoThrow(try PageClipboard(content:session.activeContent,assets:[turned.assetHash:png,turned.previewAssetHash!:preview],fonts:[]).validate())
        let board=try await BoardPNGTests.page(try BoardPNGTests.board(payload:BoardPNGTests.payload(1_000)),in:store)
        session.setDraft(board,pageID:session.activePageID)
        try await session.formatImage(board.images[0].id,style:Self.framed)
        XCTAssertEqual(session.activeContent.images.first?.assetHash,board.images[0].assetHash,"A board keeps its own look")
    }

    func testAStyledPictureScaledKeepsItsLookInPointsInOneUndoStep() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Format",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        let id=try XCTUnwrap(session.activeContent.images.first).id
        func row(_ element: ImageElement) async throws -> Data { let png=try await store.assets.read(hash:element.assetHash);return try XCTUnwrap(BoardPNGTests.pixels(png)) }
        // A red line 4 points wide, 4 pixels of the 300 the picture keeps.
        try await session.formatImage(id,style:PictureStyle(stroke:BoardColor(red:0.85,green:0.12,blue:0.12),lineWidth:4))
        let framed=try XCTUnwrap(session.activeContent.images.first),before=try await row(framed)
        XCTAssertEqual(Self.at(before,300,3,100)[1],31,accuracy:8,"Red 3 pixels in at 300 points")
        let wanted=PageRect(x:framed.frame.x,y:framed.frame.y,width:600,height:400)
        let done=try await session.resizeImage(id,to:wanted),scaled=try XCTUnwrap(session.activeContent.images.first),after=try await row(scaled)
        XCTAssertEqual(scaled.frame,wanted,"No shadow, so the box is the one pulled");XCTAssertEqual(done?.hash,scaled.assetHash);XCTAssertEqual(done?.style.lineWidth,4)
        XCTAssertEqual(done?.style.bw,scaled.frame.width,"The style given back names the width it is drawn for, as the file does")
        XCTAssertEqual(after.count,600*400*4,"A framed picture has a pixel for a point")
        XCTAssertEqual(Self.at(after,600,3,200)[1],31,accuracy:8,"Red 3 pixels in at 600 points");XCTAssertGreaterThan(Self.at(after,600,5,200)[1],240,"and no further: still 4 points")
        try await session.undo();XCTAssertEqual(session.activeContent.images.first,framed,"One undo gives back box and look together")
        // With a shadow the pulled box scaled the shadow too. The photo inside keeps where the finger left it, and the shadow its 24 points, pull after pull.
        var middle=session.activeContent;middle.images[0].frame.x=200;middle.images[0].frame.y=300;session.setDraft(middle,pageID:session.activePageID)
        try await session.formatImage(id,style:PictureStyle(shadow:.strong))
        var box=try XCTUnwrap(session.activeContent.images.first).frame
        XCTAssertEqual(box.width,348)
        for (step,factor) in [1.5,0.8,1.25].enumerated() {
            let photo=(box.width-48)*factor
            try await session.resizeImage(id,to:PageRect(x:box.x+box.width*(1-factor)/2,y:box.y+box.height*(1-factor)/2,width:box.width*factor,height:box.height*factor))
            let next=try XCTUnwrap(session.activeContent.images.first).frame
            XCTAssertEqual(next.width,photo+48,accuracy:0.25,"Pull \(step): \(box) to \(next)");XCTAssertEqual(next.height,photo*2/3+48,accuracy:0.25)
            XCTAssertEqual(next.x+next.width/2,box.x+box.width/2,accuracy:0.25,"around the centre the pull left");box=next
        }
    }

    func testALookOrATurnAfterAPullWithinTheBandKeepsThePhotoItsSize() async throws {
        for turn in [false,true] {
            let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            let note=try await store.createNote(title:"Format",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
            try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
            let id=try XCTUnwrap(session.activeContent.images.first).id
            var middle=session.activeContent;middle.images[0].frame.x=200;middle.images[0].frame.y=300;session.setDraft(middle,pageID:session.activePageID)
            try await session.formatImage(id,style:PictureStyle(shadow:.strong))
            let drawn=try XCTUnwrap(session.activeContent.images.first).frame
            XCTAssertEqual(drawn.width,348)
            // The canvas stores a pull within the band as a frame alone. A fifth larger, the photo is 360 wide and its shadow has 28.8 points of room.
            var pulled=session.activeContent;pulled.images[0].frame = .init(x:drawn.x-34.8,y:drawn.y-24.8,width:417.6,height:297.6)
            session.setDraft(pulled,pageID:session.activePageID);try await session.flush()
            if turn { try await session.rotateImage(id,by:90) } else { try await session.formatImage(id,style:Self.framed) }
            let next=try XCTUnwrap(session.activeContent.images.first),png=try await store.assets.read(hash:next.assetHash)
            // The photo keeps its 360 by 240 and the shadow has its 24 points again. Counted from the frame instead of the width drawn for, the photo came out 369.6 long.
            XCTAssertEqual(next.frame.width,(turn ? 240 : 360)+48,accuracy:0.25,"turned: \(turn)");XCTAssertEqual(next.frame.height,(turn ? 360 : 240)+48,accuracy:0.25)
            XCTAssertEqual(next.frame.x+next.frame.width/2,drawn.x+drawn.width/2,accuracy:0.25,"around the same centre");XCTAssertEqual(next.frame.y+next.frame.height/2,drawn.y+drawn.height/2,accuracy:0.25)
            XCTAssertEqual(PictureRotation.style(in:png)?.bw,next.frame.width,"The file names the width it is drawn for now")
        }
    }

    // The canvas bakes a pull anew only for a picture with a style. Were the size alone read as one, every pull on a tilted picture would store a new original.
    // The styles assertion is what guards that: setDraft never bakes, so the pull below only shows that a plain frame change keeps the files.
    func testATiltedPictureNamesItsSizeToThePageAndAPullStoresNoFile() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Drehen",contents:[PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        let id=try XCTUnwrap(session.activeContent.images.first).id
        try await session.rotateImage(id,by:30)
        let turned=try XCTUnwrap(session.activeContent.images.first),resources=try await PageRenderer.resources(for:session.activeContent,store:store)
        XCTAssertEqual(resources.sizes[turned.assetHash],CGSize(width:300,height:200));XCTAssertNil(resources.styles[turned.assetHash]);XCTAssertEqual(resources.angles[turned.assetHash],30_000)
        var pulled=session.activeContent;pulled.images[0].frame = .init(x:turned.frame.x,y:turned.frame.y,width:turned.frame.width*0.8,height:turned.frame.height*0.8)
        session.setDraft(pulled,pageID:session.activePageID);try await session.flush()
        let after=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertEqual(after.assetHash,turned.assetHash);XCTAssertEqual(after.previewAssetHash,turned.previewAssetHash);XCTAssertEqual(after.frame.width,turned.frame.width*0.8)
    }

    func testAFormatKeepsItsPageWhenThePageTurnsDuringTheSave() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Format",contents:[PageContent(),PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        var moved=session.activeContent;moved.images[0].frame.x+=8;session.setDraft(moved,pageID:note.pages[0].id)
        let before=moved.images[0],format=Task { try await session.formatImage(before.id,style:PictureStyle(shadow:.soft)) }
        await Task.yield();session.select(pageID:note.pages[1].id)
        try await format.value
        session.select(pageID:note.pages[0].id)
        let after=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertEqual(after.frame.width,before.frame.width+24,"The look reached the picture on its own page");XCTAssertNotEqual(after.assetHash,before.assetHash)
    }

    func testAStyledPageExportsWithItsFrame() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let baked=try PictureRotation.bake(BoardPNGTests.picture(width:300,height:200),by:0,style:PictureStyle(stroke:BoardColor(red:0.85,green:0.12,blue:0.12),lineWidth:4),frame:CGSize(width:560,height:400))
        let content=try await BoardPNGTests.page((baked.original,baked.preview),in:store),resources=try await PageRenderer.resources(for:content,store:store)
        XCTAssertEqual(resources.styles[content.images[0].assetHash]?.stroke,BoardColor(red:0.85,green:0.12,blue:0.12))
        let page=try XCTUnwrap(BoardPNGTests.pixels(try XCTUnwrap(PageRenderer.image(content,resources:resources).pngData())))
        // The frame is 4 points wide inside the edge of the picture at 80.
        let edge=Self.at(page,720,81,280),inside=Self.at(page,720,90,280)
        XCTAssertTrue(edge[0]>180 && edge[1]<70 && edge[2]<70,"Red on the edge: \(edge)");XCTAssertEqual(inside,[255,255,255,255],"White further in")
    }

    func testTheFormatMenuMarksOneChoiceInEachPartAndKeepsTheRest() throws {
        var picked: PictureStyle?
        // The frame holds three parts, the others one each.
        func parts(_ style: PictureStyle) -> [[BoardMenuEntry]] { PageCanvasController.formatEntries(style) { picked=$0 }.flatMap { menu in menu.children.allSatisfy { $0.run == nil } ? menu.children.map(\.children) : [menu.children] } }
        let framed=parts(Self.framed),plain=parts(PictureStyle())
        XCTAssertEqual(framed.map { $0.filter(\.checked).count },[1,1,1,1,1,1],"\(framed.map { $0.map(\.title) })")
        XCTAssertEqual(plain.map { $0.filter(\.checked).count },[1,0,0,1,1,1],"Without a frame no width or dash is marked, as on the board")
        XCTAssertEqual(framed[0].filter(\.checked).map(\.swatch),[Self.framed.stroke]);XCTAssertEqual(framed[0].count,11)
        // The board names its colours in German; the menu shows each in the language of the app.
        XCTAssertEqual(framed[0].filter(\.checked).map(\.title),[String(localized:"Rot")])
        let english=["Tinte":"Ink","Weiß":"White","Rot":"Red","Orange":"Orange","Gelb":"Yellow","Grün":"Green","Hellblau":"Light blue","Blau":"Blue","Violett":"Purple","Grau":"Gray"]
        XCTAssertEqual(Set(BoardPalette.swatches.map(\.name)),Set(english.keys),"Every frame colour has its English name")
        for (german,name) in english { XCTAssertEqual(SourceText.label(german,Locale(identifier:"en_US")),name);XCTAssertEqual(SourceText.label(german,Locale(identifier:"de_DE")),german) }
        // A width without a frame brings it in ink; a dash keeps the rest of the look.
        try XCTUnwrap(plain[1].last?.run)();XCTAssertEqual(picked?.stroke,.ink);XCTAssertEqual(picked?.lineWidth,8)
        try XCTUnwrap(framed[2][1].run)();XCTAssertEqual(picked?.dash,.dashed);XCTAssertEqual(picked?.stroke,Self.framed.stroke);XCTAssertEqual(picked?.shadow,.strong);XCTAssertEqual(picked?.cornerRadius,16)
        try XCTUnwrap(framed[0][0].run)();XCTAssertNil(picked?.stroke,"No frame");XCTAssertEqual(picked?.shadow,.strong)
        // The entry already chosen picks nothing, so no file is written for it; every other entry picks.
        for entry in (framed+plain).joined() { picked=nil;try XCTUnwrap(entry.run)();XCTAssertEqual(picked == nil,entry.checked,entry.title) }
    }

    func testATurnKeepsItsPageWhenThePageTurnsDuringTheSave() async throws {
        let store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let note=try await store.createNote(title:"Drehen",contents:[PageContent(),PageContent()]),session=EditorSession(store:store,snapshot:note)
        try await session.importImage(try BoardPNGTests.picture(width:300,height:200))
        // A move not yet saved, so the flush before the turn awaits the store.
        var moved=session.activeContent;moved.images[0].frame.x+=8;session.setDraft(moved,pageID:note.pages[0].id)
        let before=moved.images[0],turn=Task { try await session.rotateImage(before.id,by:90) }
        await Task.yield();session.select(pageID:note.pages[1].id)
        try await turn.value
        session.select(pageID:note.pages[0].id)
        let after=try XCTUnwrap(session.activeContent.images.first)
        XCTAssertEqual(after.frame.width,before.frame.height,"The turn reached the picture on its own page");XCTAssertNotEqual(after.assetHash,before.assetHash)
    }

    func testTurnedPictureReadsAsAnOrdinaryPicture() throws {
        let original=try BoardPNGTests.picture(width:300,height:200)
        for degrees in [90.0,37.5] {
            let baked=try PictureRotation.bake(original,by:degrees),box=PictureRotation.bounds(CGSize(width:300,height:200),degrees:degrees)
            let size=try XCTUnwrap(Self.size(baked.original),"\(degrees)")
            XCTAssertEqual(size.width,box.width.rounded(.down),accuracy:1);XCTAssertEqual(size.height,box.height.rounded(.down),accuracy:1)
            XCTAssertNotNil(UIImage(data:baked.preview))
            // What an older version and the clipboard check for each file of a picture.
            var image=ImageElement(frame:.init(x:80,y:80,width:300,height:200),assetHash:AssetStore.hash(baked.original),altText:"");image.previewAssetHash=AssetStore.hash(baked.preview)
            var content=PageContent();content.version=2;content.images=[image]
            // A small quarter-turned picture is its own preview, as a small import is.
            XCTAssertNoThrow(try PageClipboard(content:content,assets:Dictionary([(image.assetHash,baked.original),(image.previewAssetHash!,baked.preview)]) { first,_ in first },fonts:[]).validate(),"\(degrees)")
        }
    }

    func testPreviewComesFromTheTurnedPixels() throws {
        // Short enough, the turned picture is its own preview. A longer one is shown at most 2160 long and carries the original, which the turn back gives whole.
        let small=try PictureRotation.bake(BoardPNGTests.picture(width:300,height:200),by:90)
        XCTAssertEqual(small.preview,small.original)
        let picture=try BoardPNGTests.picture(width:5000,height:100),long=try PictureRotation.bake(picture,by:90),size=try XCTUnwrap(Self.size(long.preview))
        XCTAssertEqual(size.height,2160,accuracy:1);XCTAssertEqual(size.width,43,accuracy:1);XCTAssertEqual(PictureRotation.angle(in:long.preview),90_000)
        XCTAssertEqual(Self.size(long.original),size);XCTAssertEqual(PictureRotation.original(in:long.original)?.png,picture)
        XCTAssertEqual(try PictureRotation.bake(long.original,by:-90).original,picture)
    }

    func testLargePictureTurnsWithinTheSyncBudget() throws {
        // Noise does not compress, so its PNG holds about four bytes for each pixel.
        var bytes=Data(count:2600*2600*4);bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress,$0.count) }
        let image=try XCTUnwrap(CGImage(width:2600,height:2600,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:2600*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.last.rawValue),
                                        provider:CGDataProvider(data:bytes as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent))
        let noise=try BoardPNG.cleanPNG(image);XCTAssertGreaterThan(noise.count,25_000_000)
        // A quarter turn of a picture this long carries the original as well, and fits.
        XCTAssertLessThanOrEqual(try PictureRotation.bake(noise,by:90).original.count,PictureRotation.assetLimit)
        // A free angle keeps the original whole and turns the picture at as many pixels as the rest of the budget holds.
        let free=try PictureRotation.bake(noise,by:37.5),box=PictureRotation.bounds(CGSize(width:2600,height:2600),degrees:37.5),size=try XCTUnwrap(Self.size(free.original))
        XCTAssertLessThanOrEqual(free.original.count,PictureRotation.assetLimit);XCTAssertEqual(PictureRotation.original(in:free.original)?.png,noise)
        XCTAssertLessThan(size.width*size.height,box.width*box.height*0.8,"Bound by bytes, not by pixels: \(size)")
        // A look carries the original as a free angle does.
        let framed=try PictureRotation.bake(noise,by:0,style:Self.framed,frame:CGSize(width:600,height:600))
        XCTAssertLessThanOrEqual(framed.original.count,PictureRotation.assetLimit);XCTAssertEqual(PictureRotation.original(in:framed.original)?.png,noise)
        // Where the result cannot fit, the turn is refused before any decode: this file has no pixels to decode at all.
        let small=try BoardPNGTests.picture(width:30,height:20),parts=try BoardPNG.chunks(in:small)
        let padded=BoardPNG.signature+small[parts[0].whole]+BoardPNG.chunk("zzZz",Data(count:PictureRotation.assetLimit))+small[parts[parts.count-1].whole]
        for degrees in [90.0,37.5] { XCTAssertThrowsError(try PictureRotation.bake(padded,by:degrees)) { XCTAssertTrue($0 is PictureRotation.Refusal,"\(degrees): \($0)") } }
    }

    func testFrameForQuarterTurnFreeAngleAndPageFillingPicture() {
        // A quarter turn swaps the sides around the same centre.
        XCTAssertEqual(PictureRotation.frame(CGRect(x:100,y:100,width:200,height:100),size:CGSize(width:400,height:200),from:0,to:90_000),CGRect(x:150,y:50,width:100,height:200))
        // A box at 90 degrees turned on to 180 lies flat again at the size it had.
        XCTAssertEqual(PictureRotation.frame(CGRect(x:150,y:50,width:100,height:200),size:CGSize(width:400,height:200),from:90_000,to:180_000),CGRect(x:100,y:100,width:200,height:100))
        // 45 degrees: the box of a square grows by the square root of two, snapped to eighths.
        let free=PictureRotation.frame(CGRect(x:300,y:300,width:100,height:100),size:CGSize(width:50,height:50),from:0,to:45_000)
        XCTAssertEqual(free.width,141.375);XCTAssertEqual(free.height,141.375);XCTAssertEqual(free.midX,350,accuracy:0.125);XCTAssertEqual(free.midY,350,accuracy:0.125)
        // And back: the free box gives the square again.
        let back=PictureRotation.frame(free,size:CGSize(width:50,height:50),from:45_000,to:0)
        XCTAssertEqual(back.width,100,accuracy:0.125);XCTAssertEqual(back.midX,350,accuracy:0.25)
        // A page-filling PDF picture turned by a quarter shrinks to the 624 points a narrow leaf shows and keeps its aspect.
        let page=PictureRotation.frame(CGRect(x:48,y:0,width:624,height:1000),size:CGSize(width:1248,height:2000),from:0,to:90_000)
        XCTAssertEqual(page.width,624);XCTAssertEqual(page.height,389.375);XCTAssertEqual(page.minX,48);XCTAssertEqual(page.midY,500,accuracy:0.125)
        XCTAssertEqual(PageCanvasController.storableImageFrame(page),page)
        // A box that grows past 48 on a free angle moves back inside.
        let tilted=PictureRotation.frame(CGRect(x:50,y:300,width:600,height:300),size:CGSize(width:600,height:300),from:0,to:45_000)
        XCTAssertEqual(tilted.width,624);XCTAssertEqual(tilted.minX,48);XCTAssertEqual(tilted.maxX,672)
        // A picture that reaches past the leaf already may take the whole page width.
        let wide=PictureRotation.frame(CGRect(x:0,y:0,width:624,height:1000),size:CGSize(width:1248,height:2000),from:0,to:90_000)
        XCTAssertEqual(wide.width,720);XCTAssertEqual(wide.minX,0)
    }

    func testGripSnapsToQuarterTurns() {
        XCTAssertEqual(PictureRotation.snapped(from:0,by:87),90);XCTAssertEqual(PictureRotation.snapped(from:0,by:80),80)
        XCTAssertEqual(PictureRotation.snapped(from:37_500,by:-34.5),-37.5,"A free angle stands straight again")
        XCTAssertEqual(PictureRotation.snapped(from:90_000,by:3),0)
    }
}
