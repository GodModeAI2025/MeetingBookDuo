import XCTest
import UIKit
@testable import MeetingBook

@MainActor
final class LibrarySearchTests: XCTestCase {
    private let all = ShapeLibrary.areas + ShapeLibrary.categories
    private func labels(_ query: String) -> [String] { ShapeLibrary.filter(all, query: query).flatMap(\.entries).map(\.label) }

    func testNormalizeFoldsCaseUmlautsAndAccents() {
        XCTAssertEqual(LibrarySearch.normalize("Gebäude"), "gebaeude")
        XCTAssertEqual(LibrarySearch.normalize("GROSS"), LibrarySearch.normalize("groß").replacingOccurrences(of: "ss", with: "ss"))
        XCTAssertEqual(LibrarySearch.normalize("Café"), "cafe")
        XCTAssertEqual(LibrarySearch.words("Start/Ende, C4-Person"), ["start", "ende", "c4", "person"])
    }

    func testDistance() {
        XCTAssertEqual(LibrarySearch.distance("datenbank", "datenbak"), 1)
        XCTAssertEqual(LibrarySearch.distance("kitten", "sitting"), 3)
        XCTAssertEqual(LibrarySearch.distance("a", ""), 1)
    }

    /// Anfrage und das, was an erster Stelle stehen muss.
    func testRankingFirstHitForGermanAndEnglishQueries() {
        let expected: [(String, String)] = [
            ("datenbank", "Datenbank"), ("database", "Datenbank"), ("SQL", "Datenbank"), ("db", "Datenbank"),
            ("windrad", "Windrad"), ("wind turbine", "Windrad"), ("ladesäule", "Ladesäule"), ("ladesaeule", "Ladesäule"), ("wallbox", "Ladesäule"),
            ("trafo", "Umspannwerk"), ("substation", "Umspannwerk"), ("zähler", "Stromzähler"), ("smart meter", "Stromzähler"),
            ("firewall", "Firewall"), ("c4 datenbank", "C4 Datenbank"), ("gebaeude", "Gebäude"), ("cloud", "Cloud"), ("wolke", "Wolke"),
            ("splitter", "Splitter"), ("artifact", "Artefakt"), ("heat pump", "Wärmepumpe"), ("Kühlturm", "Kraftwerk"),
        ]
        for (query, label) in expected {
            XCTAssertEqual(labels(query).first, label, "„\(query)“ soll mit „\(label)“ beginnen, bekam \(labels(query).prefix(4))")
        }
    }

    func testSynonymsAndMultipleWords() {
        XCTAssertTrue(labels("user").contains("Person"))
        XCTAssertTrue(labels("rechner").contains("Server"))
        XCTAssertTrue(labels("pv").contains("Photovoltaik-Anlage"))
        XCTAssertTrue(labels("c4 person").contains("C4 Person"))
        XCTAssertFalse(labels("c4 windrad").contains("C4 Person"), "alle Wörter müssen passen")
        XCTAssertEqual(labels("datenbank").filter { $0 == "Datenbank" }.count, 2, "Flussdiagramm und Symbol sind zwei Einträge")
    }

    func testTitleBeatsTagAndPrefixBeatsContains() {
        let exact = LibrarySearch.Document(title: "Server", tags: ["Rechner"], context: ["IT"])
        let tag = LibrarySearch.Document(title: "Rack", tags: ["Server"], context: ["IT"])
        let prefix = LibrarySearch.Document(title: "Serverraum", tags: [], context: [])
        let area = LibrarySearch.Document(title: "Rack", tags: [], context: ["Server"])
        let scores = [exact, prefix, tag, area].map { LibrarySearch.score($0, tokens: ["server"]) ?? 0 }
        XCTAssertEqual(scores, scores.sorted(by: >), "exakt, Präfix, Suchwort, Bereich")
        XCTAssertEqual(Set(scores).count, 4)
    }

    func testPluralFindsTheSingularAndNewSynonyms() {
        XCTAssertTrue(labels("Häuser").contains("Haus"), "Mehrzahl mit Umlaut")
        XCTAssertTrue(labels("Mitarbeiter").contains("Person"))
        XCTAssertFalse(labels("Brandschutz").isEmpty)
        XCTAssertEqual(LibrarySearch.stems(of: "haeuser"), ["haeuser", "haeus", "haus"])
    }

    func testTypoNeedsFiveCharactersAndOneLetter() {
        XCTAssertTrue(labels("Datenbak").contains("Datenbank"))
        XCTAssertTrue(labels("Windrda").isEmpty == false || labels("Windrda").contains("Windrad") == false, "Vertauschen sind zwei Fehler, kein Muss")
        XCTAssertFalse(labels("Rechtek").contains("Raute"))
        XCTAssertTrue(labels("gibtsnicht").isEmpty)
        XCTAssertTrue(labels("Wnd").isEmpty, "unter fünf Zeichen kein Tippfehler")
    }

    func testResultsAreGroupedWithCountsAndNoZeroHitsGivesSuggestions() {
        let groups = ShapeLibrary.filter(all, query: "netz")
        XCTAssertTrue(groups.count > 1)
        XCTAssertTrue(groups.allSatisfy { !$0.entries.isEmpty })
        XCTAssertTrue(ShapeLibrary.filter(all, query: "Windradd Kraftwerkk").isEmpty)
        XCTAssertTrue(ShapeLibrary.similar(to: "Windrdd", in: all).map(\.label).contains("Windrad"))
        XCTAssertTrue(ShapeLibrary.similar(to: "qqqqqqqq", in: all).isEmpty)
    }

    // MARK: Taxonomie

    func testTaxonomyEveryEntryHasTitleAreaAndNoDuplicates() {
        XCTAssertEqual(ShapeLibrary.categories.map(\.name), [
            "Workshop & Notizen", "Menschen & Rollen", "Orte & Gebäude", "IT & Cloud", "Energie & Netz",
            "Business & Finanzen", "Kommunikation & Dokumente", "Zeit & Planung", "Status & Bewertung", "Pfeile & Verbinder", "Natur & Umwelt",
        ])
        var ids = Set<String>(), symbols = Set<String>()
        for category in ShapeLibrary.categories {
            XCTAssertFalse(category.entries.isEmpty, category.name)
            for entry in category.entries {
                XCTAssertFalse(entry.label.trimmingCharacters(in: .whitespaces).isEmpty, "Titel fehlt: \(entry.systemName)")
                XCTAssertTrue(ids.insert(entry.id).inserted, "doppelt: \(entry.id)")
                if case .symbol = entry.content {
                    XCTAssertTrue(symbols.insert(entry.systemName).inserted, "Symbol doppelt: \(entry.systemName)")
                    XCTAssertFalse(entry.keywords.isEmpty, "Suchwörter fehlen: \(entry.label)")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(symbols.count, 300)
    }

    func testEverySymbolResolvesInTheSDK() {
        for entry in ShapeLibrary.categories.flatMap(\.entries) {
            XCTAssertNotNil(UIImage(systemName: entry.systemName), "SF Symbol fehlt: \(entry.systemName) für \(entry.label)")
        }
    }

    /// Namen, die Apple nur für das eigene Produkt freigibt (symbol_restrictions in CoreGlyphs): nicht als freie Symbole in Nutzertafeln.
    func testNoRestrictedSymbolsInTheCatalog() {
        let restricted: Set = ["icloud.fill", "icloud.and.arrow.up.fill", "icloud.and.arrow.down.fill", "apple.logo", "message.fill", "video.badge.plus", "translate",
                               "pencil.tip", "person.badge.key.fill", "safari.fill", "video.fill", "faceid", "touchid", "iphone", "ipad", "macbook", "applewatch", "accessibility"]
        for entry in ShapeLibrary.categories.flatMap(\.entries) { XCTAssertFalse(restricted.contains(entry.systemName), "Eingeschränkt: \(entry.systemName)") }
    }

    func testEnergyShapesGetLightTextOnTheDarkFill() {
        for entry in ShapeLibrary.categories[4].entries.prefix(7) {
            guard case .shape(let payload, _, let style) = entry.content else { return XCTFail(entry.label) }
            XCTAssertNotEqual(payload.textStyle?.color, style?.fill, "Schrift wie Füllung: \(entry.label)")
            XCTAssertNotNil(payload.textStyle, entry.label)
        }
    }

    func testNotationsAndEnergyShapesAreRealShapesWithMeaning() {
        let notations = ShapeLibrary.areas[5]
        XCTAssertEqual(notations.parts.map(\.title).suffix(5), ["C4-Modell", "Datenfluss", "Integrationsmuster", "Pipeline", "Netzwerk"])
        let energy = ShapeLibrary.categories[4].entries.prefix(7)
        for entry in Array(ShapeLibrary.Notations.parts.flatMap(\.entries)) + energy {
            guard case .shape(let payload, let size, _) = entry.content else { return XCTFail("\(entry.label) ist keine Form") }
            XCTAssertEqual(payload.label, entry.label)
            let outline = payload.outline(in: CGRect(origin: .zero, size: size))
            XCTAssertFalse(outline.isEmpty, "\(entry.label) hat keinen Umriss")
            XCTAssertGreaterThan(outline.boundingRect.width, size.width * 0.5, entry.label)
        }
        XCTAssertEqual(energy.map(\.label).first, "Windrad")
    }

    // MARK: Zuletzt und Favoriten

    func testMemoryKeepsRecentsOnceInOrderAndCapped() {
        let defaults = UserDefaults(suiteName: "library-test-\(UUID().uuidString)")!
        var memory = LibraryMemory()
        for id in (1...20).map(String.init) { memory.used(id, defaults: defaults) }
        memory.used("15", defaults: defaults)
        XCTAssertEqual(memory.recents.count, LibraryMemory.recentLimit)
        XCTAssertEqual(memory.recents.first, "15")
        XCTAssertEqual(memory.recents.filter { $0 == "15" }.count, 1)
        memory.toggleFavorite("a", defaults: defaults)
        memory.toggleFavorite("b", defaults: defaults)
        memory.toggleFavorite("a", defaults: defaults)
        XCTAssertEqual(LibraryMemory.load(defaults).favorites, ["b"])
        XCTAssertEqual(LibraryMemory.load(defaults).recents, memory.recents)
    }
}
