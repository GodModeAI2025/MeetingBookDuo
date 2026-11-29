import Foundation

/// Suche der Formenbibliothek: Schreibweisen angleichen (Groß/klein, ä/ae, ß/ss, Akzente), mehrere Wörter mit UND, Synonyme DE und EN,
/// Rangfolge Titel exakt vor Präfix vor Synonym vor Suchwort vor Bereich, ein Tippfehler ab fünf Zeichen.
enum LibrarySearch {
    /// Kleinschreibung, ä wird ae, ß ss, Akzente fallen weg. Auf beiden Seiten gleich angewendet, so findet „Gebaeude“ das „Gebäude“ und umgekehrt.
    static func normalize(_ text: String) -> String {
        var s = text.lowercased()
        for (from, to) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")] { s = s.replacingOccurrences(of: from, with: to) }
        return s.folding(options: .diacriticInsensitive, locale: nil)
    }

    static func words(_ text: String) -> [String] {
        normalize(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Gleichbedeutende Wörter, schon normalisiert. Ein Wort kann in mehreren Gruppen stehen.
    /// shortcut: eine gepflegte Tabelle ohne Wortstämme, Mehrzahl und Zusammensetzungen finden nur über Präfix und Teilstring. Aufrüsten mit NLTagger-Lemmata.
    static let synonymGroups: [[String]] = [
        ["datenbank", "database", "db", "sql", "datenspeicher", "datastore"],
        ["server", "rechner", "host", "computer"],
        ["nutzer", "user", "person", "benutzer", "anwender", "mensch", "people", "mitarbeiter", "employee", "kollege"],
        ["brandschutz", "feuerschutz", "feuer", "fire", "flamme", "feuerloescher"],
        ["wolke", "cloud"], ["haus", "gebaeude", "building", "house", "home"],
        ["pfeil", "arrow"], ["auto", "fahrzeug", "car", "pkw", "wagen"],
        ["dokument", "document", "datei", "file", "beleg"], ["ordner", "folder", "verzeichnis", "directory"],
        ["brief", "mail", "email", "umschlag", "envelope", "nachricht", "message"],
        ["schloss", "lock", "sicherheit", "security", "sperre"], ["warnung", "warning", "achtung", "alarm", "alert"],
        ["zahnrad", "einstellungen", "settings", "gear", "konfiguration"], ["notiz", "note", "haftnotiz", "sticky", "postit", "zettel"],
        ["kraftwerk", "powerplant", "plant", "erzeugung"], ["windrad", "windkraft", "windturbine", "windkraftanlage", "turbine", "windpark"],
        ["solar", "pv", "photovoltaik", "solarmodul", "solarpanel", "panel"],
        ["ladesaeule", "ladestation", "wallbox", "charger", "ladepunkt", "evcharger"],
        ["waermepumpe", "heatpump", "waerme"], ["zaehler", "meter", "stromzaehler", "smartmeter", "messgeraet"],
        ["batterie", "akku", "speicher", "battery", "storage"], ["leitung", "kabel", "cable", "freileitung", "wire", "line"],
        ["umspannwerk", "trafo", "transformator", "transformer", "substation"], ["netz", "grid", "stromnetz", "network"],
        ["strom", "electricity", "power", "energie", "energy"], ["mast", "strommast", "pylon", "hochspannungsmast"],
        ["firewall", "brandmauer"], ["lastverteiler", "loadbalancer", "balancer"],
        ["uhr", "zeit", "time", "clock"], ["kalender", "calendar", "termin", "appointment"], ["ziel", "target", "goal"],
        ["idee", "idea", "gluehbirne", "lightbulb"], ["frage", "question"], ["haken", "check", "checkmark", "ok", "erledigt", "done"],
        ["kreuz", "close", "schliessen", "abbrechen", "cancel", "cross"], ["stern", "star", "favorit"], ["herz", "heart", "liebe"],
        ["lupe", "suche", "search", "zoom", "magnifier"], ["telefon", "phone", "handy", "smartphone", "mobil"],
        ["drucker", "printer"], ["bild", "foto", "image", "picture", "photo"], ["karte", "map", "landkarte"],
        ["ort", "location", "standort", "pin", "position"], ["geld", "money", "euro", "waehrung", "cash"],
        ["diagramm", "chart", "grafik", "graph"], ["verbindung", "link", "verknuepfung", "kette"],
        ["entscheidung", "decision", "raute", "gateway", "verzweigung", "branch"], ["prozess", "process", "ablauf", "workflow"],
        ["kanal", "channel", "queue", "warteschlange"], ["verteiler", "router"], ["uebersetzer", "translator", "adapter", "mapper"],
        ["freigabe", "approval", "gate", "genehmigung"], ["artefakt", "artifact", "build"], ["grenze", "boundary", "zone", "bereich"],
        ["team", "gruppe", "group"], ["wasser", "water", "wasserkraft", "hydro"], ["sonne", "sun"],
        ["gas", "flamme", "feuer", "fire", "flame"], ["heizung", "heating", "heizkoerper", "radiator"],
    ]

    /// Dazu gehörende Wörter (ohne das Wort selbst), alle Gruppen, in denen es steht.
    static func synonyms(of token: String) -> Set<String> {
        var result = Set<String>()
        for group in synonymGroups where group.contains(token) { result.formUnion(group) }
        result.remove(token)
        return result
    }

    /// Abstand nach Levenshtein.
    static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var row = [i]
            for j in 1...b.count { row.append(min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))) }
            previous = row
        }
        return previous[b.count]
    }

    /// Was ein Eintrag für die Suche mitbringt, schon normalisiert.
    struct Document {
        let title: String
        let titleWords: [String]
        let tags: [String]
        let tagText: String
        let context: String

        init(title: String, tags: [String], context: [String]) {
            self.title = LibrarySearch.normalize(title)
            titleWords = LibrarySearch.words(title)
            self.tags = tags.flatMap(LibrarySearch.words)
            tagText = LibrarySearch.normalize(tags.joined(separator: " "))
            self.context = LibrarySearch.normalize(context.joined(separator: " "))
        }
    }

    /// Punkte eines Eintrags für alle Wörter, nil, wenn eines nirgends passt.
    static func score(_ doc: Document, tokens: [String]) -> Int? {
        var total = 0
        for token in tokens {
            guard let points = score(doc, token: token) else { return nil }
            total += points
        }
        return total
    }

    /// Das Wort selbst und der Stamm ohne Mehrzahlendung (er, en, e, n, s), auch mit zurückgesetztem Umlaut: „haeuser“ findet „haus“.
    /// shortcut: Endungen nach Regel statt Wortstämmen, seltene Mehrzahlen („Gremien“) fehlen; aufrüsten mit NLTagger-Lemmata.
    static func stems(of token: String) -> [String] {
        var result = [token]
        for ending in ["er", "en", "e", "n", "s"] where token.hasSuffix(ending) && token.count - ending.count >= 3 {
            let stem = String(token.dropLast(ending.count))
            result.append(stem)
            for (pair, plain) in [("ae", "a"), ("oe", "o"), ("ue", "u")] {
                if let range = stem.range(of: pair, options: .backwards) { result.append(stem.replacingCharacters(in: range, with: plain)) }
            }
        }
        return result
    }

    private static func score(_ doc: Document, token: String) -> Int? {
        let points = stems(of: token).compactMap { score(doc, stem: $0) }
        return points.max()
    }

    private static func score(_ doc: Document, stem token: String) -> Int? {
        var best = 0
        if doc.title == token { best = 100 } else if doc.title.hasPrefix(token) { best = 80 }
        else if doc.titleWords.contains(where: { $0.hasPrefix(token) }) { best = 65 } else if token.count >= 3, doc.title.contains(token) { best = 55 }
        if best < 50 {
            for alt in synonyms(of: token) {
                if doc.title == alt || doc.titleWords.contains(alt) { best = max(best, 50) }
                else if doc.tags.contains(alt) { best = max(best, 40) }
            }
        }
        if best < 30 {
            if doc.tags.contains(where: { $0.hasPrefix(token) }) { best = 30 } else if token.count >= 3, doc.tagText.contains(token) { best = 20 }
            else if token.count >= 3, doc.context.contains(token) { best = 15 }
        }
        if best == 0, token.count >= 5 {
            // Ein Tippfehler: ein Buchstabe falsch, fehlt oder zu viel, gegen Titel- und Suchwörter.
            if (doc.titleWords + doc.tags).contains(where: { abs($0.count - token.count) <= 1 && distance($0, token) <= 1 }) { best = 8 }
        }
        return best > 0 ? best : nil
    }
}
