import SwiftUI

// Die Symbole der Bibliothek, nach Bereichen geordnet, jedes mit deutschem Titel und Suchwörtern (englischer Name, Synonyme, Tags).
// Dazu die Notationen (C4, Datenfluss, Integrationsmuster, Pipeline, Netzwerk) als echte Formen und die Energiesymbole, die es als SF Symbol nicht gibt,
// als eigene Vektorformen. Notationen sind Konzepte und selbst gezeichnet, aus den Grundformen der Tafel. Reihenfolge der Bereiche folgt der Taxonomie.
// shortcut: eine gepflegte Auswahl (rund 480 Symbole), nicht der ganze SF-Katalog. Erweitern, indem Zeilen ergänzt werden, `testEverySymbolResolves` prüft sie.

extension ShapeLibrary {
    private static func S(_ symbol: String, _ title: String, _ tags: String) -> Entry { Entry(symbol, title, content: .symbol, keywords: tags) }

    /// Die Notationen (C4, Datenfluss, …) stehen als Abschnitte unter „Diagramme & Abbildungen“ in `areas`, damit Diagramme an einem Ort liegen.
    static let categories: [Category] = symbolAreas

    private static let symbolAreas: [Category] = [
        Category(name: "Workshop & Notizen", entries: [
            S("note.text", "Notiz", "note sticky memo"), S("pencil", "Stift", "pencil pen write"), 
            S("highlighter", "Textmarker", "highlighter marker"), S("paintbrush.fill", "Pinsel", "brush paint"), S("scribble", "Gekritzel", "scribble doodle"),
            S("square.and.pencil", "Bearbeiten", "edit compose"), S("lightbulb.fill", "Glühbirne", "idea lightbulb idee"),
            S("lightbulb.max.fill", "Große Idee", "idea bright"), S("sparkles", "Funken", "sparkles magic neu"), S("star.fill", "Stern", "star favorit"),
            S("heart.fill", "Herz", "heart love"), S("hand.thumbsup.fill", "Daumen hoch", "thumbs up like gut"),
            S("hand.thumbsdown.fill", "Daumen runter", "thumbs down dislike schlecht"), S("hand.raised.fill", "Hand heben", "raise hand melden stopp"),
            S("hand.point.up.left.fill", "Zeigende Hand", "point pointer"), S("flag.fill", "Fahne", "flag marker meilenstein"),
            S("flag.checkered", "Zielflagge", "finish goal ziel"), S("target", "Zielscheibe", "target goal ziel fokus"), S("scope", "Fadenkreuz", "scope focus"),
            S("bubble.left.fill", "Sprechblase", "speech bubble chat kommentar"), S("bubble.left.and.bubble.right.fill", "Dialog", "dialog conversation gespräch"),
            S("quote.bubble.fill", "Zitat", "quote zitat"), S("text.bubble.fill", "Textblase", "text bubble"),
            S("questionmark.bubble.fill", "Frage in Blase", "question bubble"), S("exclamationmark.bubble.fill", "Hinweis in Blase", "notice bubble"),
            S("brain.head.profile", "Kopf mit Gehirn", "brain mind denken"), S("brain", "Gehirn", "brain denken"),
            S("puzzlepiece.fill", "Puzzleteil", "puzzle piece teil"), S("pin.fill", "Pinnnadel", "pin pushpin"),
            S("paperclip", "Büroklammer", "paperclip anhang attachment"), S("tag.fill", "Etikett", "tag label schlagwort"), S("tray.full.fill", "Ablage", "tray inbox"),
            S("list.bullet.clipboard.fill", "Checkliste", "checklist clipboard aufgaben"), S("checklist", "Aufgabenliste", "checklist todo"),
            S("rosette", "Auszeichnung", "award badge preis"), S("trophy.fill", "Pokal", "trophy sieg erfolg"), S("medal.fill", "Medaille", "medal"),
            S("crown.fill", "Krone", "crown könig"), S("gift.fill", "Geschenk", "gift present"), S("party.popper.fill", "Konfetti", "party celebrate feier"),
            S("balloon.fill", "Ballon", "balloon"),
        ]),
        Category(name: "Menschen & Rollen", entries: [
            S("person.fill", "Person", "person user nutzer mensch"), S("person.2.fill", "Zwei Personen", "two people team paar"),
            S("person.3.fill", "Gruppe", "group team gruppe"), S("person.3.sequence.fill", "Team in Reihe", "team sequence"),
            S("person.crop.circle.fill", "Profil", "profile avatar konto"), S("person.crop.square.fill", "Profilbild", "profile picture"),
            S("person.crop.rectangle.fill", "Ausweis", "id card persona"), S("person.badge.plus", "Person hinzufügen", "add user"),
            S("person.badge.minus", "Person entfernen", "remove user"), 
            S("person.badge.shield.checkmark.fill", "Geprüfte Person", "verified user"), S("person.fill.checkmark", "Person bestätigt", "approved user"),
            S("person.fill.xmark", "Person abgelehnt", "rejected user"), S("person.fill.questionmark", "Unbekannte Person", "unknown user"),
            S("person.2.circle.fill", "Kontakte", "contacts"), S("figure.stand", "Stehende Person", "standing person"),
            S("figure.walk", "Gehende Person", "walking person gehen"), S("figure.run", "Laufende Person", "running person laufen"),
            S("figure.wave", "Winkende Person", "waving person"), S("figure.2.arms.open", "Zwei Personen offen", "people open"),
            S("figure.and.child.holdinghands", "Erwachsener mit Kind", "family kind familie"), S("figure.2.and.child.holdinghands", "Familie", "family familie"),
            S("figure.roll", "Rollstuhl", "wheelchair barrierefrei"), S("figure.stand.dress", "Stehende Frau", "woman frau"),
            S("figure.arms.open", "Barrierefreiheit", "accessibility inclusion"), S("hand.wave.fill", "Winkende Hand", "wave hand hallo"),
            S("hands.clap.fill", "Klatschen", "clap applaus"), S("hands.sparkles.fill", "Hände", "hands"), S("person.wave.2.fill", "Kunden", "customers kunde"),
            S("graduationcap.fill", "Abschlusshut", "graduation education ausbildung"), S("studentdesk", "Schulbank", "student desk schule"),
            S("briefcase.fill", "Aktenkoffer", "briefcase job beruf"), S("stethoscope", "Stethoskop", "doctor arzt medizin"),
            S("wrench.and.screwdriver.fill", "Werkzeug", "tools handwerker techniker"), S("hammer.fill", "Hammer", "hammer bauen"),
            S("shield.lefthalf.filled", "Schutzschild", "shield schutz"),
        ]),
        Category(name: "Orte & Gebäude", entries: [
            S("house.fill", "Haus", "house home zuhause"), S("house.and.flag.fill", "Haus mit Fahne", "house flag"), S("building.fill", "Gebäude", "building"),
            S("building.2.fill", "Bürogebäude", "office building büro"), S("building.columns.fill", "Behörde", "government bank säulen"),
            S("storefront.fill", "Laden", "shop store geschäft"), S("cart.fill", "Einkaufswagen", "cart shopping warenkorb"), S("bag.fill", "Tasche", "bag shopping"),
            S("tent.fill", "Zelt", "tent camping"), S("mountain.2.fill", "Berge", "mountains berg"), S("beach.umbrella.fill", "Sonnenschirm", "umbrella beach strand"),
            S("fuelpump.fill", "Tankstelle", "fuel pump gas station"), S("parkingsign", "Parkplatz", "parking"),
            S("signpost.right.fill", "Wegweiser", "signpost richtung"), S("map.fill", "Karte", "map landkarte"),
            S("mappin.and.ellipse", "Standort", "location ort position"), S("mappin.circle.fill", "Markierung", "pin location"),
            S("location.fill", "Position", "location gps"), S("location.north.fill", "Navigation", "navigation compass"), S("globe", "Globus", "globe world welt"),
            S("globe.europe.africa.fill", "Europa", "europe globe"), S("globe.americas.fill", "Amerika", "americas globe"),
            S("compass.drawing", "Zirkel", "compass drawing"), S("car.fill", "Auto", "car fahrzeug pkw"), S("bus.fill", "Bus", "bus"),
            S("tram.fill", "Straßenbahn", "tram"), S("train.side.front.car", "Zug", "train bahn"), S("bicycle", "Fahrrad", "bicycle bike rad"),
            S("scooter", "Roller", "scooter"), S("airplane", "Flugzeug", "airplane plane flug"), S("ferry.fill", "Fähre", "ferry boat schiff"),
            S("box.truck.fill", "Lieferwagen", "truck delivery lieferung"), S("truck.box.fill", "Lkw", "truck lorry"), S("sailboat.fill", "Segelboot", "sailboat"),
            S("bed.double.fill", "Bett", "bed hotel"), S("door.left.hand.open", "Tür", "door"), S("lamp.desk.fill", "Schreibtisch", "desk arbeitsplatz"),
            S("chair.lounge.fill", "Sessel", "chair sofa"),
        ]),
        Category(name: "IT & Cloud", entries: [
            S("server.rack", "Server", "server rack rechner host"), S("externaldrive.fill", "Festplatte", "disk drive storage laufwerk"),
            S("internaldrive.fill", "Interne Festplatte", "internal disk"), S("opticaldiscdrive.fill", "Laufwerk", "optical drive"),
            S("cylinder.split.1x2.fill", "Datenbank", "database db sql datenspeicher"), S("cylinder.fill", "Zylinder", "cylinder storage speicher"),
            S("cloud.circle.fill", "Cloud", "cloud wolke"), S("cloud.fill", "Wolke", "cloud wolke"), S("cloud.bolt.fill", "Gewitterwolke", "thunderstorm"),
            S("square.and.arrow.up.fill", "Hochladen", "upload cloud"), S("square.and.arrow.down.fill", "Herunterladen", "download cloud"),
            S("arrow.up.circle.fill", "Upload", "upload"), S("arrow.down.circle.fill", "Download", "download"), S("network", "Netzwerk", "network netz"),
            S("wifi", "WLAN", "wifi wlan funk"), S("wifi.router.fill", "Router", "router"), S("antenna.radiowaves.left.and.right", "Funkmast", "antenna radio mobilfunk"),
            S("dot.radiowaves.left.and.right", "Funksignal", "radio signal"), S("personalhotspot", "Hotspot", "hotspot"),
            S("point.3.connected.trianglepath.dotted", "Verbundene Punkte", "graph nodes knoten"),
            S("point.topleft.down.to.point.bottomright.curvepath.fill", "Pfad", "path route"), S("lock.fill", "Schloss", "lock security sicherheit"),
            S("lock.open.fill", "Offenes Schloss", "unlock open"), S("lock.shield.fill", "Gesichert", "secure shield sicher"), S("key.fill", "Schlüssel", "key"),
            S("key.horizontal.fill", "Zugangsschlüssel", "access key"), S("shield.fill", "Schild", "shield"),
            S("checkmark.shield.fill", "Geprüfter Schutz", "verified shield"), S("xmark.shield.fill", "Schutz verletzt", "breach shield"),
            S("exclamationmark.shield.fill", "Schutzwarnung", "shield warning"), 
            S("eye.fill", "Auge", "eye sehen view"), S("eye.slash.fill", "Verborgen", "hidden eye"),
            S("ladybug.fill", "Käfer", "bug fehler"), S("ant.fill", "Ameise", "ant bug"), S("terminal.fill", "Terminal", "terminal console shell"),
            S("chevron.left.forwardslash.chevron.right", "Code", "code programm"), S("curlybraces", "Geschweifte Klammern", "braces json"),
            S("curlybraces.square.fill", "Code-Block", "code block"), S("function", "Funktion", "function"), S("number", "Raute", "hash number"),
            S("at", "At-Zeichen", "at mail"), S("gearshape.fill", "Zahnrad", "gear settings einstellungen"), S("gearshape.2.fill", "Zwei Zahnräder", "gears getriebe"),
            S("slider.horizontal.3", "Regler", "slider settings"), S("switch.2", "Schalter", "toggle switch"), S("cpu.fill", "Prozessor", "cpu chip"),
            S("memorychip.fill", "Speicherchip", "memory ram"), S("display", "Bildschirm", "display monitor screen"),
            S("desktopcomputer", "Desktop-Rechner", "desktop computer pc"), S("laptopcomputer", "Laptop", "laptop notebook"), 
            S("candybarphone", "Smartphone", "phone smartphone handy"), S("watch.analog", "Uhr am Handgelenk", "smartwatch watch"),
            S("tv.fill", "Fernseher", "tv television"), S("keyboard.fill", "Tastatur", "keyboard"), S("computermouse.fill", "Maus", "mouse"),
            S("printer.fill", "Drucker", "printer"), S("scanner.fill", "Scanner", "scanner"), S("camera.fill", "Kamera", "camera foto"),
            S("mic.fill", "Mikrofon", "microphone mic"), S("speaker.wave.2.fill", "Lautsprecher", "speaker audio"),
            S("headphones", "Kopfhörer", "headphones"), S("qrcode", "QR-Code", "qr code"), S("barcode", "Strichcode", "barcode"),
            S("sensor.fill", "Sensor", "sensor messfühler"), S("arrow.triangle.2.circlepath", "Synchronisieren", "sync refresh"),
            S("arrow.clockwise", "Neu laden", "reload refresh"), S("square.stack.3d.up.fill", "Schichten", "layers stack ebenen"),
            S("shippingbox.fill", "Paket", "package container box"), S("cube.fill", "Würfel", "cube"), S("cube.transparent", "Objekt", "object model"),
            S("app.badge.fill", "App mit Hinweis", "app badge"), S("app.fill", "App", "app"), S("macwindow", "Fenster", "window browser"),
            S("link", "Verknüpfung", "link verbindung"),
            S("externaldrive.connected.to.line.below.fill", "Verbundenes Laufwerk", "connected drive"), S("bolt.horizontal.fill", "Schnittstelle", "interface api"),
            S("arrow.left.arrow.right", "Austausch", "exchange swap"), S("arrow.up.arrow.down", "Hoch und runter", "up down"),
            S("square.and.arrow.up", "Teilen", "share teilen export"), S("square.and.arrow.down", "Importieren", "import"),
            S("tray.and.arrow.up.fill", "Senden", "send outbox"), S("tray.and.arrow.down.fill", "Empfangen", "receive inbox"),
        ]),
        Category(name: "Energie & Netz", entries: Vectors.energy + [
            S("bolt.fill", "Blitz", "bolt strom lightning electricity"), S("bolt.circle.fill", "Strom", "power strom"),
            S("bolt.badge.checkmark.fill", "Strom bereit", "power ok"), S("bolt.slash.fill", "Stromausfall", "power outage blackout"),
            S("bolt.batteryblock.fill", "Batterieblock", "battery block akku"), S("battery.100", "Batterie voll", "battery full akku"),
            S("battery.50", "Batterie halb", "battery half"), S("battery.25", "Batterie schwach", "battery low"), S("battery.0", "Batterie leer", "battery empty"),
            S("battery.100.bolt", "Batterie lädt", "battery charging"), S("powerplug.fill", "Stecker", "plug stecker"),
            S("poweroutlet.type.f.fill", "Steckdose", "outlet socket"), S("ev.plug.dc.ccs1", "Ladestecker", "charging plug ccs"),
            S("ev.charger.fill", "Ladesäule", "charger ladestation wallbox ev"), S("car.side.fill", "E-Auto", "electric car elektroauto"),
            S("sun.max.fill", "Sonne", "sun solar"), S("sun.max.circle.fill", "Solarmodul", "solar panel photovoltaik pv"), S("sun.haze.fill", "Sonne mit Dunst", "haze"),
            S("cloud.sun.fill", "Sonne und Wolken", "partly cloudy"), S("wind", "Wind", "wind luft"), S("fan.fill", "Ventilator", "fan lüfter"),
            S("fanblades.fill", "Rotor", "rotor blades"), S("drop.fill", "Tropfen", "drop water wasser"), S("water.waves", "Wasserkraft", "hydro water waves"),
            S("humidity.fill", "Feuchtigkeit", "humidity"), S("thermometer.medium", "Thermometer", "thermometer temperatur"),
            S("thermometer.sun.fill", "Hitze", "heat wärme"), S("thermometer.snowflake", "Kälte", "cold kälte"), S("flame.fill", "Flamme", "flame gas feuer"),
            S("smoke.fill", "Rauch", "smoke abgas"), S("gauge.with.dots.needle.67percent", "Messuhr", "gauge meter zähler"),
            S("gauge.with.needle.fill", "Anzeige", "gauge meter"), S("speedometer", "Tacho", "speedometer"),
            S("chart.line.uptrend.xyaxis", "Lastgang", "load curve verbrauch"), S("leaf.fill", "Blatt", "leaf grün green"),
            S("leaf.arrow.triangle.circlepath", "Kreislaufwirtschaft", "recycle circular"), S("bolt.shield.fill", "Netzschutz", "grid protection"),
            S("lamp.floor.fill", "Stehlampe", "floor lamp"), S("light.beacon.max.fill", "Leuchtfeuer", "beacon"),
            S("house.badge.wifi", "Smart Home", "smart home"), S("thermometer.variable", "Thermostat", "thermostat heizung"),
            S("heater.vertical.fill", "Heizkörper", "heater radiator heizung"), S("air.conditioner.horizontal.fill", "Klimagerät", "air conditioner klima"),
            S("refrigerator.fill", "Kühlschrank", "fridge"), S("washer.fill", "Waschmaschine", "washer"), S("dishwasher.fill", "Spülmaschine", "dishwasher"),
            S("oven.fill", "Backofen", "oven herd"),
        ]),
        Category(name: "Business & Finanzen", entries: [
            S("eurosign.circle.fill", "Euro", "euro money geld"), S("dollarsign.circle.fill", "Dollar", "dollar money"),
            S("creditcard.fill", "Bankkarte", "credit card kreditkarte zahlung"), S("banknote.fill", "Geldschein", "banknote cash bargeld"),
            S("wallet.pass.fill", "Geldbörse", "wallet"), S("cart.badge.plus", "In den Warenkorb", "add to cart"), S("percent", "Prozent", "percent rabatt"),
            S("chart.bar.fill", "Balkendiagramm", "bar chart diagramm"), S("chart.bar.xaxis", "Säulendiagramm", "column chart"),
            S("chart.pie.fill", "Kreisdiagramm", "pie chart torte"), S("chart.line.uptrend.xyaxis.circle.fill", "Wachstum", "growth wachstum trend"),
            S("chart.xyaxis.line", "Liniendiagramm", "line chart"), S("chart.dots.scatter", "Streudiagramm", "scatter chart"),
            S("arrow.up.right", "Steigend", "rising up trend"), S("arrow.down.right", "Fallend", "falling down trend"),
            S("scalemass.fill", "Waage", "scale balance gerecht"), S("building.2.crop.circle.fill", "Unternehmen", "company firma"),
            S("signature", "Unterschrift", "signature sign"), S("doc.text.fill", "Vertrag", "contract vertrag"),
            S("doc.on.clipboard.fill", "Antrag", "application request"), S("receipt.fill", "Beleg", "receipt rechnung"),
            S("newspaper.fill", "Zeitung", "newspaper presse"), S("megaphone.fill", "Megafon", "megaphone marketing"),
            S("tag.circle.fill", "Preisschild", "price tag preis"), S("shippingbox.and.arrow.backward.fill", "Retoure", "return rücksendung"),
            S("cube.box.fill", "Lager", "warehouse lager"), S("building.columns", "Bank", "bank"),
            S("lock.doc.fill", "Vertrauliches Dokument", "confidential vertraulich"), S("checkmark.seal.fill", "Siegel", "seal certified zertifiziert"),
            S("person.2.badge.gearshape.fill", "Verwaltung", "admin management"),
        ]),
        Category(name: "Kommunikation & Dokumente", entries: [
            S("envelope.fill", "Brief", "mail email nachricht"), S("envelope.open.fill", "Geöffneter Brief", "open mail"),
            S("envelope.badge.fill", "Neue Nachricht", "new mail"), S("paperplane.fill", "Papierflieger", "send senden"), S("phone.fill", "Telefon", "phone call anruf"),
            S("phone.arrow.up.right", "Ausgehender Anruf", "outgoing call"), S("phone.down.fill", "Auflegen", "hang up"),
            
            S("bell.fill", "Glocke", "bell notification benachrichtigung"), S("bell.slash.fill", "Glocke aus", "mute"),
            S("bell.badge.fill", "Neue Benachrichtigung", "notification badge"), S("megaphone", "Ansage", "announcement"), S("waveform", "Tonspur", "waveform audio"),
            S("doc.fill", "Dokument", "document datei file"), S("doc.text", "Textdokument", "text document"),
            S("doc.richtext.fill", "Formatiertes Dokument", "rich document"), S("doc.plaintext.fill", "Reiner Text", "plain text"),
            S("doc.on.doc.fill", "Kopie", "copy duplikat"), S("doc.badge.plus", "Neues Dokument", "new document"),
            S("doc.badge.gearshape.fill", "Dokument mit Einstellung", "document settings"), S("doc.zipper", "Archiv", "archive zip"),
            S("doc.append.fill", "Anhang", "append attachment"), S("folder.fill", "Ordner", "folder verzeichnis"), S("folder.badge.plus", "Neuer Ordner", "new folder"),
            S("folder.badge.person.crop", "Geteilter Ordner", "shared folder"), S("archivebox.fill", "Archivbox", "archive box"),
            S("tray.2.fill", "Ablagefächer", "trays"), S("books.vertical.fill", "Bücher", "books bibliothek"), S("book.fill", "Buch", "book"),
            S("book.closed.fill", "Geschlossenes Buch", "closed book"), S("bookmark.fill", "Lesezeichen", "bookmark"),
            S("text.book.closed.fill", "Handbuch", "manual handbuch"), S("newspaper", "Nachrichten", "news"), S("note", "Zettel", "note slip"),
            S("photo.fill", "Bild", "photo image bild foto"), S("photo.on.rectangle", "Bildersammlung", "photos gallery"),
            S("rectangle.on.rectangle", "Überlagerung", "overlay"), S("text.alignleft", "Text links", "align left"), S("list.bullet", "Aufzählung", "bullet list liste"),
            S("list.number", "Nummerierung", "numbered list"), S("textformat", "Schrift", "text font"), S("character.book.closed.fill", "Wörterbuch", "dictionary"),
            S("globe.badge.chevron.backward", "Sprache", "language translate übersetzen"), 
            S("printer", "Druck", "print"), S("link.circle.fill", "Link", "link verknüpfung"), S("qrcode.viewfinder", "QR scannen", "scan qr"),
        ]),
        Category(name: "Zeit & Planung", entries: [
            S("clock.fill", "Uhr", "clock time zeit"), S("clock.badge.checkmark.fill", "Pünktlich", "on time"),
            S("clock.badge.exclamationmark.fill", "Verspätet", "late verspätung"), S("clock.arrow.circlepath", "Verlauf", "history verlauf"),
            S("timer", "Stoppuhr", "timer stopwatch"), S("stopwatch.fill", "Zeitmessung", "stopwatch"), S("hourglass", "Sanduhr", "hourglass warten wait"),
            S("hourglass.bottomhalf.filled", "Läuft ab", "hourglass running"), S("alarm.fill", "Wecker", "alarm wecker"), S("calendar", "Kalender", "calendar termin"),
            S("calendar.badge.plus", "Neuer Termin", "new appointment"), S("calendar.badge.clock", "Zeitplan", "schedule"),
            S("calendar.badge.exclamationmark", "Frist", "deadline frist"), S("calendar.day.timeline.left", "Tagesplan", "day plan"),
            S("calendar.circle.fill", "Datum", "date"), S("sunrise.fill", "Sonnenaufgang", "sunrise morgen"), S("sunset.fill", "Sonnenuntergang", "sunset abend"),
            S("moon.fill", "Mond", "moon nacht"), S("moon.stars.fill", "Nacht", "night"), S("sun.horizon.fill", "Horizont", "horizon"),
            S("timeline.selection", "Zeitachse", "timeline roadmap"), S("list.bullet.rectangle.fill", "Agenda", "agenda tagesordnung"),
            S("repeat", "Wiederholen", "repeat wiederholung"), S("repeat.1", "Einmal wiederholen", "repeat once"), S("arrow.counterclockwise", "Zurück", "undo zurück"),
            S("arrow.uturn.backward", "Rückgängig", "undo"), S("backward.end.fill", "Zum Anfang", "to start"), S("forward.end.fill", "Zum Ende", "to end"),
            S("play.fill", "Start", "play start"), S("pause.fill", "Pause", "pause"), S("stop.fill", "Stopp", "stop halt"), S("record.circle", "Aufnahme", "record"),
            S("flag.2.crossed.fill", "Wettlauf", "race"), S("figure.run.circle.fill", "Sprint", "sprint"),
            S("calendar.badge.minus", "Termin entfernen", "remove appointment"),
        ]),
        Category(name: "Status & Bewertung", entries: [
            S("checkmark.circle.fill", "Haken", "check ok done erledigt"), S("checkmark.circle", "Haken leer", "check outline"), S("checkmark", "Häkchen", "check tick"),
            S("xmark.circle.fill", "Kreuz", "cross close abbrechen"), S("xmark", "Kreuzchen", "cross"), S("exclamationmark.triangle.fill", "Warnung", "warning achtung"),
            S("exclamationmark.circle.fill", "Hinweis", "notice hinweis"), S("exclamationmark.octagon.fill", "Stopp-Schild", "stop sign error fehler"),
            S("questionmark.circle.fill", "Frage", "question frage"), S("info.circle.fill", "Information", "info information"),
            S("plus.circle.fill", "Hinzufügen", "add plus"), S("minus.circle.fill", "Entfernen", "remove minus"), S("circle.fill", "Punkt", "dot"),
            S("circle.dotted", "Gepunkteter Kreis", "dotted circle offen"), S("circle.lefthalf.filled", "Halb voll", "half"),
            S("circle.bottomhalf.filled", "Halb gefüllt unten", "partial"), S("smallcircle.filled.circle", "Ziel erreicht", "goal reached"),
            S("largecircle.fill.circle", "Gewählt", "selected"), S("square.fill", "Quadrat gefüllt", "square"), S("star.leadinghalf.filled", "Halber Stern", "half star"),
            S("star.circle.fill", "Stern im Kreis", "star circle"), S("pin.circle.fill", "Fixiert", "pinned"), S("hand.thumbsup.circle.fill", "Gefällt", "liked"),
            S("face.smiling.fill", "Lächeln", "smile happy gut"), S("face.dashed", "Neutral", "neutral"), S("hand.raised.slash.fill", "Verboten", "forbidden"),
            S("nosign", "Verbot", "no sign verbot"), S("slash.circle.fill", "Gesperrt", "blocked"), S("lock.circle.fill", "Geschützt", "protected"),
            S("gauge.high", "Hoch", "high priority"), S("gauge.medium", "Mittel", "medium priority"), S("gauge.low", "Niedrig", "low priority"),
            S("flame.circle.fill", "Dringend", "urgent dringend"), S("ladybug.circle.fill", "Fehlerfall", "defect"), S("arrow.up.circle", "Aufwärts", "upward"),
            S("arrow.down.circle", "Abwärts", "downward"), S("arrowtriangle.up.fill", "Dreieck hoch", "triangle up"),
            S("arrowtriangle.down.fill", "Dreieck runter", "triangle down"), S("rectangle.badge.checkmark", "Freigegeben", "approved"),
            S("rectangle.badge.xmark", "Abgelehnt", "rejected"), S("rectangle.badge.minus", "Offen", "open pending"),
            S("exclamationmark.2", "Zwei Ausrufezeichen", "double exclamation"),
        ]),
        Category(name: "Pfeile & Verbinder", entries: [
            S("arrow.right", "Pfeil rechts", "arrow right"), S("arrow.left", "Pfeil links", "arrow left"), S("arrow.up", "Pfeil hoch", "arrow up"),
            S("arrow.down", "Pfeil runter", "arrow down"), S("arrow.down.left", "Pfeil schräg runter", "arrow diagonal down"),
            S("arrow.left.and.right", "Doppelpfeil waagerecht", "double arrow horizontal"), S("arrow.up.and.down", "Doppelpfeil senkrecht", "double arrow vertical"),
            S("arrow.up.left.and.arrow.down.right", "Vergrößern", "expand"), S("arrow.down.right.and.arrow.up.left", "Verkleinern", "collapse"),
            S("arrow.triangle.turn.up.right.diamond.fill", "Abzweig", "branch fork verzweigung"), S("arrow.triangle.branch", "Verzweigung", "branch git"),
            S("arrow.triangle.merge", "Zusammenführen", "merge"), S("arrow.triangle.swap", "Tausch", "swap"), S("arrow.2.circlepath", "Umlauf", "circulation"),
            S("arrow.2.squarepath", "Schleife", "loop"), S("arrow.turn.down.right", "Abbiegen", "turn"), S("arrow.turn.up.left", "Zurückspringen", "jump back"),
            S("arrow.uturn.left", "Wenden links", "u-turn"), S("arrow.uturn.right", "Wenden rechts", "u-turn right"), S("arrow.right.to.line", "Zum Ende", "to end"),
            S("arrow.left.to.line", "Zum Anfang", "to start"), S("arrow.right.arrow.left", "Wechsel", "switch"), S("arrow.rectanglepath", "Rundweg", "round trip"),
            S("arrowshape.right.fill", "Blockpfeil rechts", "block arrow right"), S("arrowshape.left.fill", "Blockpfeil links", "block arrow left"),
            S("arrowshape.up.fill", "Blockpfeil hoch", "block arrow up"), S("arrowshape.down.fill", "Blockpfeil runter", "block arrow down"),
            S("arrowshape.turn.up.left.fill", "Antwortpfeil", "reply antwort"), S("arrowshape.turn.up.right.fill", "Weiterleiten", "forward weiterleiten"),
            S("arrowshape.zigzag.right.fill", "Zickzackpfeil", "zigzag arrow"), S("chevron.right", "Winkel rechts", "chevron right"),
            S("chevron.left", "Winkel links", "chevron left"), S("chevron.up", "Winkel hoch", "chevron up"), S("chevron.down", "Winkel runter", "chevron down"),
            S("chevron.right.2", "Doppelwinkel", "double chevron"), S("chevron.up.chevron.down", "Auswahl", "picker"), S("forward.fill", "Vorspulen", "forward"),
            S("backward.fill", "Zurückspulen", "backward"), S("point.topleft.down.curvedto.point.bottomright.up.fill", "Kurvenverbinder", "curve connector"),
            S("line.diagonal", "Schräge Linie", "diagonal line"), S("line.diagonal.arrow", "Schräger Pfeil", "diagonal arrow"),
            S("ellipsis", "Auslassung", "ellipsis dots"), S("plus", "Plus", "plus"), S("minus", "Minus", "minus"), S("equal", "Gleich", "equal"),
            S("divide", "Geteilt", "divide"), S("multiply", "Mal", "multiply"),
        ]),
        Category(name: "Natur & Umwelt", entries: [
            S("tree.fill", "Baum", "tree baum"), S("camera.macro", "Blume", "flower blume"), S("carrot.fill", "Gemüse", "vegetable"), 
            S("drop.degreesign.fill", "Wassertemperatur", "water temperature"), S("cloud.rain.fill", "Regen", "rain regen"),
            S("cloud.heavyrain.fill", "Starkregen", "heavy rain"), S("cloud.snow.fill", "Schnee", "snow"), S("cloud.fog.fill", "Nebel", "fog"),
            S("cloud.bolt.rain.fill", "Gewitter", "storm gewitter"), S("tornado", "Wirbelsturm", "tornado"), S("hurricane", "Hurrikan", "hurricane"),
            S("snowflake", "Schneeflocke", "snowflake"), S("rainbow", "Regenbogen", "rainbow"), S("sparkle", "Stern funkelnd", "sparkle"),
            S("pawprint.fill", "Pfote", "paw tier animal"), S("hare.fill", "Hase", "hare rabbit"), S("tortoise.fill", "Schildkröte", "turtle"),
            S("bird.fill", "Vogel", "bird"), S("fish.fill", "Fisch", "fish"), S("lizard.fill", "Eidechse", "lizard"), S("dog.fill", "Hund", "dog"),
            S("cat.fill", "Katze", "cat"), S("fossil.shell.fill", "Muschel", "shell"), S("allergens", "Pollen", "pollen"),
        ]),
    ]

    /// Formen mit Bedeutung: Rahmen, Text und Griffe wie jede Form, `label` geht ans Modell.
    enum Notations {
        static func shape(_ icon: String, _ title: String, _ kind: ShapePayload.Kind, _ width: CGFloat = 160, _ height: CGFloat = 100,
                          radius: Double? = nil, fill: BoardColor? = .paleBlue, lineWidth: Double = 2, tags: String) -> Entry {
            let payload = ShapePayload(kind: kind, cornerRadius: radius, label: title)
            return Entry(icon, title, content: .shape(payload, size: CGSize(width: width, height: height), style: BoardStyle(fill: fill, lineWidth: lineWidth)),
                         keywords: "Notation " + tags)
        }

        static let parts: [Part] = [
            Part(title: "C4-Modell", entries: [
                shape("person.fill", "C4 Person", .capsule, 140, 110, tags: "C4 Akteur Nutzer Person Actor Persona Architektur"),
                shape("rectangle", "C4 Software-System", .rectangle, 180, 110, tags: "C4 System Software System Architektur"),
                shape("app", "C4 Container", .rectangle, 180, 110, radius: 8, tags: "C4 Container Anwendung Dienst Service Architektur"),
                shape("square.grid.2x2", "C4 Komponente", .rectangle, 170, 100, fill: BoardColor(red: 0.85, green: 0.93, blue: 1), tags: "C4 Component Baustein Architektur"),
                shape("cylinder", "C4 Datenbank", .cylinder, 120, 130, tags: "C4 Database Datenspeicher Architektur"),
                shape("square.dashed", "C4 Systemgrenze", .rectangle, 320, 220, radius: 10, fill: nil, tags: "C4 Boundary Grenze Rahmen Umfang Architektur"),
            ]),
            Part(title: "Datenfluss", entries: [
                shape("circle", "Prozess (Datenfluss)", .oval, 140, 100, tags: "DFD Datenflussdiagramm Data Flow Process Verarbeitung Yourdon"),
                shape("tray.full", "Datenspeicher (Datenfluss)", .parallelogram, 160, 70, fill: BoardColor(red: 1, green: 1, blue: 1), tags: "DFD Data Store Ablage Speicher"),
                shape("rectangle", "Externe Einheit", .rectangle, 140, 90, lineWidth: 4, tags: "DFD External Entity Terminator Quelle Senke Datenfluss"),
            ]),
            Part(title: "Integrationsmuster", entries: [
                shape("arrow.right", "Nachrichtenkanal", .capsule, 200, 48, tags: "EIP Message Channel Queue Topic Warteschlange Integration Enterprise Integration Patterns"),
                shape("arrow.triangle.branch", "Nachrichtenrouter", .diamond, 130, 100, tags: "EIP Router Weiche Content Based Router Integration"),
                shape("line.3.horizontal.decrease", "Nachrichtenfilter", .triangle, 120, 100, tags: "EIP Filter Message Filter Integration"),
                shape("arrow.triangle.branch", "Splitter", .hexagon, 130, 100, tags: "EIP Splitter Aufteilen Zerlegen Integration"),
                shape("arrow.triangle.merge", "Aggregator", .hexagon, 130, 100, fill: BoardColor(red: 0.85, green: 0.93, blue: 1), tags: "EIP Aggregator Zusammenführen Sammeln Integration"),
                shape("arrow.left.arrow.right", "Nachrichtenübersetzer", .parallelogram, 170, 90, tags: "EIP Message Translator Transformer Mapper Integration"),
                shape("plus.rectangle", "Anreicherung", .rectangle, 160, 90, radius: 14, tags: "EIP Content Enricher Enrichment Ergänzen Integration"),
            ]),
            Part(title: "Pipeline", entries: [
                shape("square.stack", "Pipeline-Stufe", .rectangle, 150, 80, radius: 14, tags: "CI CD Stage Step Schritt Build Deployment Pipeline"),
                shape("checkmark.seal", "Freigabe (Pipeline)", .diamond, 120, 100, tags: "Approval Gate Genehmigung Pipeline Release"),
                shape("shippingbox", "Artefakt", .document, 140, 100, tags: "Artifact Build Paket Ergebnis Pipeline"),
            ]),
            Part(title: "Netzwerk", entries: [
                shape("square.dashed", "Netzwerkzone", .rectangle, 300, 200, radius: 10, fill: nil, tags: "Zone Segment DMZ Subnetz VLAN Network Zone Netz"),
                shape("flame", "Firewall", .rectangle, 150, 60, fill: BoardColor(red: 1, green: 0.85, blue: 0.82), tags: "Brandmauer Sicherheit Security Netz Network Firewall"),
                shape("arrow.triangle.branch", "Lastverteiler", .hexagon, 150, 100, tags: "Load Balancer Loadbalancer Verteiler Netz Network"),
            ]),
        ]
    }

    /// Energiesymbole als Pfad im Einheitsquadrat, gefüllt wie ein Symbol. Löcher kommen aus `subtracting`.
    private enum Vectors {
        static func entry(_ icon: String, _ title: String, tags: String, _ path: Path) -> Entry {
            var payload = ShapePayload(kind: .custom, label: title)
            payload.path = path.description
            payload.textStyle = BoardTextStyle(color: BoardColor(red: 1, green: 1, blue: 1))  // Schrift auf der dunklen Füllung
            return Entry(icon, title, content: .shape(payload, size: CGSize(width: 120, height: 120), style: BoardStyle(fill: .ink, stroke: nil)), keywords: "Energie Netz Vektor " + tags)
        }

        static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path { Path(CGRect(x: x, y: y, width: w, height: h)) }
        static func polygon(_ points: [(CGFloat, CGFloat)]) -> Path { Path { $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); $0.closeSubpath() } }

        static let windrad: Path = {
            var path = polygon([(0.46, 0.45), (0.54, 0.45), (0.58, 1), (0.42, 1)]).union(Path(ellipseIn: CGRect(x: 0.45, y: 0.35, width: 0.1, height: 0.1)))
            let blade = polygon([(0.47, 0.4), (0.5, 0.02), (0.53, 0.4)])
            for turn in 0..<3 {
                let move = CGAffineTransform(translationX: 0.5, y: 0.4).rotated(by: .pi * 2 / 3 * CGFloat(turn)).translatedBy(x: -0.5, y: -0.4)
                path = path.union(blade.applying(move))
            }
            return path
        }()

        static let mast = rect(0.46, 0, 0.08, 0.16).union(polygon([(0.42, 0.14), (0.58, 0.14), (0.7, 1), (0.3, 1)]))
            .union(rect(0.12, 0.26, 0.76, 0.06)).union(rect(0.22, 0.44, 0.56, 0.06))

        static let kraftwerk: Path = {
            let left: [(CGFloat, CGFloat)] = [(0.03, 1), (0.14, 0.62), (0.2, 0.45), (0.18, 0.2)]
            let tower = polygon(left + left.reversed().map { (0.8 - $0.0, $0.1) })
            return tower.union(rect(0.86, 0.05, 0.1, 0.95))
        }()

        static let umspannwerk = rect(0.2, 0.5, 0.6, 0.4).union(rect(0.1, 0.9, 0.8, 0.1)).union(rect(0.2, 0.2, 0.6, 0.04))
            .union(rect(0.27, 0.2, 0.06, 0.3)).union(rect(0.47, 0.2, 0.06, 0.3)).union(rect(0.67, 0.2, 0.06, 0.3))

        static let waermepumpe = rect(0.05, 0.2, 0.9, 0.75).subtracting(Path(ellipseIn: CGRect(x: 0.2, y: 0.3, width: 0.45, height: 0.45)))
            .subtracting(rect(0.74, 0.32, 0.12, 0.04)).subtracting(rect(0.74, 0.44, 0.12, 0.04)).subtracting(rect(0.74, 0.56, 0.12, 0.04))

        static let zaehler = Path(roundedRect: CGRect(x: 0.15, y: 0.05, width: 0.7, height: 0.9), cornerRadius: 0.08)
            .subtracting(rect(0.25, 0.18, 0.5, 0.22)).subtracting(Path(ellipseIn: CGRect(x: 0.33, y: 0.52, width: 0.34, height: 0.34)))

        static let solar: Path = {
            var path = rect(0.46, 0.75, 0.08, 0.25).union(rect(0.3, 0.95, 0.4, 0.05))
            for row in 0..<2 { for column in 0..<3 {
                let y = 0.2 + CGFloat(row) * 0.27, shift = 0.1 * CGFloat(1 - row) , x = 0.1 + CGFloat(column) * 0.28
                path = path.union(polygon([(x + shift, y), (x + shift + 0.25, y), (x + shift - 0.05 + 0.25, y + 0.24), (x + shift - 0.05, y + 0.24)]))
            } }
            return path
        }()

        static let energy: [Entry] = [
            entry("wind", "Windrad", tags: "Windkraftanlage Windenergie Wind Turbine Erzeugung", windrad),
            entry("bolt.fill", "Strommast", tags: "Hochspannungsmast Freileitung Pylon Übertragungsnetz Leitung Transmission Tower", mast),
            entry("building.2.fill", "Kraftwerk", tags: "Kühlturm Schornstein Power Plant Erzeugung Kohle Gas", kraftwerk),
            entry("bolt.horizontal.fill", "Umspannwerk", tags: "Trafo Transformator Substation Schaltanlage Verteilnetz", umspannwerk),
            entry("thermometer.sun.fill", "Wärmepumpe", tags: "Heat Pump Heizung Wärme Außengerät", waermepumpe),
            entry("powermeter", "Stromzähler", tags: "Zähler Smart Meter Messung Verbrauch Meter", zaehler),
            entry("sun.max.fill", "Photovoltaik-Anlage", tags: "PV Solar Solarpanel Solarmodul Dach Photovoltaic Erzeugung", solar),
        ]
    }
}
