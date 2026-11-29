import SwiftUI
import XCTest
@testable import MeetingBook

/// Paket F: Textfeld, Notizzettel, Schriftstil, Serialisierung.
final class TextItemTests: XCTestCase {
    func testTextStyleDefaults() {
        let style = BoardTextStyle()
        XCTAssertEqual(style.family, .system)
        XCTAssertEqual(style.size, 17)
        XCTAssertFalse(style.bold)
        XCTAssertEqual(style.align, .center)
        XCTAssertFalse(style.list)
        XCTAssertEqual(style.color, .ink)
    }

    func testAlignMapsToSwiftUI() {
        XCTAssertEqual(BoardTextStyle.Align.leading.text, .leading)
        XCTAssertEqual(BoardTextStyle.Align.trailing.frame, .trailing)
        XCTAssertFalse(BoardTextStyle.Align.center.label.isEmpty)
        XCTAssertEqual(BoardTextStyle.Family.allCases.count, 4)
        XCTAssertTrue(BoardTextStyle.Family.allCases.allSatisfy { !$0.label.isEmpty })
    }

    func testSummaries() {
        XCTAssertNil(TextPayload().summary(in: Board()), "leerer Text sagt nichts")
        XCTAssertEqual(TextPayload(text: "Hallo").summary(in: Board()), "Text „Hallo“")
        XCTAssertEqual(StickyPayload().summary(in: Board()), "Notiz")
        XCTAssertEqual(StickyPayload(text: "Merken").summary(in: Board()), "Notiz „Merken“")
    }

    func testListPrefix() {
        XCTAssertEqual(BoardText.withList("a\nb", list: false), "a\nb")
        XCTAssertEqual(BoardText.withList("a\nb", list: true), "•\u{00A0}a\n•\u{00A0}b")
        XCTAssertEqual(BoardText.withList("", list: true), "•\u{00A0}")
    }

    func testTextStyleCodingRoundTrip() throws {
        let style = BoardTextStyle(family: .mono, size: 24, bold: true, color: .paleBlue, align: .trailing, list: true)
        let back = try JSONDecoder().decode(BoardTextStyle.self, from: JSONEncoder().encode(style))
        XCTAssertEqual(back, style)
    }

    func testTextAndStickyKeepStyleThroughCoding() throws {
        let text = TextPayload(text: "x", style: BoardTextStyle(size: 30))
        XCTAssertEqual(try JSONDecoder().decode(TextPayload.self, from: JSONEncoder().encode(text)), text)
        let sticky = StickyPayload(text: "y", style: BoardTextStyle(bold: true), color: .paleBlue)
        XCTAssertEqual(try JSONDecoder().decode(StickyPayload.self, from: JSONEncoder().encode(sticky)), sticky)
    }

    func testOldTextAndStickyDataLeaveNewFieldsNil() throws {
        let text = try JSONDecoder().decode(TextPayload.self, from: Data(#"{"text":"hi"}"#.utf8))
        XCTAssertNil(text.style)
        let sticky = try JSONDecoder().decode(StickyPayload.self, from: Data(#"{"text":"hi"}"#.utf8))
        XCTAssertNil(sticky.style)
        XCTAssertNil(sticky.color)
        XCTAssertNil(sticky.task, "eine alte Notiz ist keine Aufgabenkarte")
        let style = try JSONDecoder().decode(BoardTextStyle.self, from: Data(#"{"family":"system","size":17,"bold":false,"color":{"red":0,"green":0,"blue":0,"opacity":1},"align":"center","list":false}"#.utf8))
        XCTAssertNil(style.top, "ein alter Schriftstil steht in der Mitte")
    }

    func testATaskCardIsANoteWithATitleLine() throws {
        let card = StickyPayload(text: "Angebot\nFür den Park\nWer: Anna", task: true)
        XCTAssertEqual(card.name, "Aufgabenkarte", "nicht „Karte“, das ist die Dateikarte")
        XCTAssertEqual(card.summary(in: Board()), "Aufgabenkarte „Angebot“: Für den Park; Wer: Anna")
        XCTAssertEqual(StickyPayload(text: "Nur Titel", task: true).summary(in: Board()), "Aufgabenkarte „Nur Titel“")
        XCTAssertEqual(StickyPayload(task: true).summary(in: Board()), "Aufgabenkarte")
        XCTAssertEqual(try JSONDecoder().decode(StickyPayload.self, from: JSONEncoder().encode(card)), card)
    }

    func testStickyPaletteHasNamesAndThreeSizes() {
        XCTAssertEqual(StickyPalette.colors.first?.color, StickyItemView.classicYellow, "das klassische Gelb vorn")
        XCTAssertEqual(Set(StickyPalette.colors.map(\.name)).count, StickyPalette.colors.count, "jede Farbe mit eigenem Namen")
        XCTAssertEqual(StickyPalette.sizes.map(\.name), ["Klein", "Mittel", "Groß"])
    }
}
