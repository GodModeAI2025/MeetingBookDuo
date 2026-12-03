import XCTest
import PencilKit
import EventKit
import Contacts
import Photos
import SwiftUI
import FoundationModels
import MeetingBookCore
@testable import MeetingBook

@MainActor final class SourcesTests: XCTestCase {
    /// Monday, 16 November 2026, 10:30 in Berlin.
    private let calendar: Calendar={ var c=Calendar(identifier:.gregorian);c.timeZone=TimeZone(identifier:"Europe/Berlin")!;return c }()
    private var now: Date { calendar.date(from:DateComponents(year:2026,month:11,day:16,hour:10,minute:30))! }
    // Photos are refused unless a test asks for them, so the other sources' results stay as they were.
    private func fixture(_ state: [Source:SourceAccess]=[.calendar:.authorized,.reminders:.authorized,.contacts:.authorized,.photos:.denied]) -> FixtureSources { FixtureSources(state,now:now,calendar:calendar) }
    private func model(_ readers: any SourceReading) -> SourceSearch { let now=now;return SourceSearch(readers:readers,now:{ now },calendar:calendar) }
    private func dayHits(_ fixture: FixtureSources) async -> [SourceHit] {
        let week=DateInterval(start:calendar.date(byAdding:.day,value:-7,to:now)!,end:calendar.date(byAdding:.day,value:7,to:now)!)
        return await fixture.events(in:week).map(SourceHit.event)+fixture.reminders().map(SourceHit.reminder)
    }
    func testTextLayoutEnglish() async throws {
        let anna=SourceContact(id:"a",name:"Anna Berg",organization:"Muster GmbH",jobTitle:"Project lead",phones:[.init(label:"mobile",value:"+49 170 1234567"),.init(label:"mobile",value:"+491701234567")],
                               emails:[.init(label:"work",value:"anna.berg@muster.de"),.init(label:"home",value:"Anna.Berg@muster.de")])
        let text=SourceText.lines(await dayHits(fixture())+[.contact(anna)],now:now,calendar:calendar,locale:Locale(identifier:"en_US"))
        XCTAssertEqual(text,"\u{2060}Friday, November 13\n\u{2610} Pay the invoice (overdue)\n\u{2060}Monday, November 16\n\u{2022} All day until Wed, Nov 18: Trade fair\n\u{2022} 9:00 AM-10:00 AM Project review (Room 4)\nWith: Anna Berg, Tom Kurz\n\u{2610} 2:00 PM Send the agenda\n\u{2022} 10:00 PM until Tue, Nov 17, 6:00 AM: Night shift\n\u{2060}Tuesday, November 17\n\u{2022} 11:00 AM-11:30 AM Untitled\n\u{2060}No date\n\u{2610} Book the room\n\nAnna Berg\nProject lead, Muster GmbH\nmobile: +49 170 1234567\nEmail: anna.berg@muster.de")
        XCTAssertEqual(text.components(separatedBy:"\n").map { TextParagraph.of($0).style }.filter { $0 == .title }.count,4,"Each day and the undated reminders get a real heading")
    }
    func testTextLayoutGerman() async throws {
        let anna=SourceContact(id:"a",name:"Anna Berg",organization:"Muster GmbH",jobTitle:"Projektleitung",phones:[.init(label:"Mobil",value:"+49 170 1234567"),.init(label:"",value:"0555 123456")],
                               addresses:[.init(label:"Arbeit",value:"Musterstraße 1\n12345 Musterstadt"),.init(label:"Privat",value:"Musterstraße 1\n12345 Musterstadt")])
        let de=Locale(identifier:"de_DE"),day=calendar.startOfDay(for:now)
        let text=SourceText.lines(await dayHits(fixture())+[.contact(anna),.contact(SourceContact(id:"b"))],now:now,calendar:calendar,locale:de)
        // Times and short days come from the system's German formats, which differ between iOS versions ("09:00" or "9:00").
        func t(_ hours: Double) -> String { SourceText.plain(day.addingTimeInterval(hours*3600).formatted(Date.FormatStyle(date:.omitted,time:.shortened,locale:de,calendar:calendar,timeZone:calendar.timeZone))) }
        func d(_ days: Int) -> String { SourceText.plain(calendar.date(byAdding:.day,value:days,to:day)!.formatted(Date.FormatStyle(locale:de,calendar:calendar,timeZone:calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))) }
        XCTAssertEqual(text,"\u{2060}Freitag, 13. November\n\u{2610} Pay the invoice (überfällig)\n\u{2060}Montag, 16. November\n\u{2022} Ganztägig bis \(d(2)): Trade fair\n\u{2022} \(t(9))-\(t(10)) Project review (Room 4)\nMit: Anna Berg, Tom Kurz\n\u{2610} \(t(14)) Send the agenda\n\u{2022} \(t(22)) bis \(d(1)), \(t(30)): Night shift\n\u{2060}Dienstag, 17. November\n\u{2022} \(t(35))-\(t(35.5)) Ohne Titel\n\u{2060}Ohne Datum\n\u{2610} Book the room\n\nAnna Berg\nProjektleitung, Muster GmbH\nMobil: +49 170 1234567\nTelefon: 0555 123456\nAdresse: Musterstraße 1, 12345 Musterstadt\n\nOhne Namen")
    }
    func testTextEdgeCases() {
        let en=Locale(identifier:"en_US"),day=calendar.startOfDay(for:now)
        func at(_ hours: Double) -> Date { day.addingTimeInterval(hours*3600) }
        let many=SourceEvent(id:"m@1",title:"Line one\nline two \u{2014} done",start:at(15),end:at(15),location:"Hall\u{00A0}2",people:(1...8).map { "Person \($0)" },canceled:true)
        let later=SourceEvent(id:"y@1",title:"\u{2060}Next year",start:calendar.date(byAdding:.year,value:1,to:at(8))!,end:calendar.date(byAdding:.year,value:1,to:at(9))!)
        let missed=SourceReminder(id:"r",title:"Call back",due:at(9),timed:true)
        XCTAssertEqual(SourceText.lines([.event(many),.event(later),.reminder(missed)],now:now,calendar:calendar,locale:en),
                       "\u{2060}Monday, November 16\n\u{2610} 9:00 AM Call back (overdue)\n\u{2022} 3:00 PM Line one line two - done (Hall 2) (canceled)\nWith: Person 1, Person 2, Person 3, Person 4, Person 5 +3\n\u{2060}Tuesday, November 16, 2027\n\u{2022} 8:00 AM-9:00 AM Next year",
                       "A zero-length event shows one time, titles are one line, the year shows outside this year, and a mark in a title never becomes a heading")
        XCTAssertEqual(SourceText.lines([],now:now,calendar:calendar,locale:en),"")
        XCTAssertEqual(SourceText.lines([.reminder(SourceReminder(id:"t",title:"Today, no time",due:day))],now:now,calendar:calendar,locale:en),"\u{2060}Monday, November 16\n\u{2610} Today, no time","A date-only reminder due today is not overdue")
    }
    func testMatching() async throws {
        let search=model(fixture())
        search.period = .any;search.text="review room"
        await search.submit()
        XCTAssertEqual(search.hits[.calendar]?.map(\.id),["event:review@1"],"Every word must be found, in the title or the place")
        XCTAssertEqual(search.hits[.reminders]?.map(\.id),[],"'Book the room' lacks the word 'review'")
        search.text="1701234567";await search.submit()
        XCTAssertEqual(search.hits[.contacts]?.map(\.id),["contact:anna"],"A number typed without spaces finds the contact")
        search.text="";search.period = .today;await search.submit()
        XCTAssertEqual(search.hits[.calendar]?.map(\.id),["event:fair@1","event:review@1","event:night@1"],"Today shows today's appointments, all-day first")
        XCTAssertEqual(search.hits[.reminders]?.map(\.id),["reminder:agenda"],"An undated or earlier reminder is outside the period")
        XCTAssertEqual(search.hits[.contacts]?.count,0,"Without words no contact is listed")
        search.text="Anna";await search.submit()
        XCTAssertEqual(search.hits[.contacts]?.map(\.id),[],"A contact has no date, so a period hides it")
        XCTAssertEqual(search.hits[.calendar]?.map(\.id),["event:review@1"],"An attendee's name finds the appointment")
        search.text="";search.period = .any;await search.submit()
        XCTAssertFalse(search.searching);XCTAssertTrue(search.hits.isEmpty,"No words and no period: nothing is read")
        let start=calendar.startOfDay(for:now),series=(0..<3).map { SourceEvent(id:"s@\($0)",title:"Standup",start:start.addingTimeInterval(Double($0)*86400+9*3600),end:start.addingTimeInterval(Double($0)*86400+9.25*3600)) }
        XCTAssertEqual(SourceSearch.nearest(series+[SourceEvent(id:"t@1",title:"Other",start:now,end:now)],to:now).map(\.id),["t@1","s@0"],"Without a period a series shows once, nearest first")
        let i=DateInterval(start:start,end:start.addingTimeInterval(86400))
        XCTAssertTrue(SourceSearch.overlaps(SourceEvent(id:"z",title:"",start:start,end:start),i));XCTAssertFalse(SourceSearch.overlaps(SourceEvent(id:"z",title:"",start:i.end,end:i.end),i),"The end of a period does not belong to it")
        let many=model(ManyContacts());many.text="Person";await many.submit()
        XCTAssertEqual(many.hits[.contacts]?.count,500);XCTAssertNotNil(many.notes[.contacts],"The limit says so")
    }
    func testNothingIsSearchedBeforeSearchAndFiltersSearchTheSameWordsAgain() async {
        let search=model(fixture())
        search.text="Anna";await search.search()
        XCTAssertNil(search.submitted);XCTAssertTrue(search.hits.isEmpty,"Typing alone searches nothing")
        await search.submit()
        XCTAssertEqual(search.ranked.map(\.id),["contact:anna","event:review@1"],"The contact named Anna ranks above the appointment she attends")
        XCTAssertEqual(search.groups.map(\.key),[.kind(.contacts),.kind(.calendar)],"The group of the best hit comes first")
        search.text="review";search.what = .contacts;await search.search()
        XCTAssertEqual(search.submitted,"Anna");XCTAssertEqual(search.ranked.map(\.id),["contact:anna"],"A filter searches the words of the last Search, not what is typed since")
        search.what=nil;search.fields=[.context];await search.search()
        XCTAssertEqual(search.ranked.map(\.id),[],"Anna is neither a calendar nor a role")
        search.fields=[.title];search.text="Muster";await search.submit()
        XCTAssertEqual(search.ranked.map(\.id),[],"Muster GmbH is the company, not the name")
        search.fields=[.context];await search.search()
        XCTAssertEqual(Set(search.ranked.map(\.id)),["contact:anna","contact:tom"],"Belonging is the company and the role")
        search.text="";search.fields=Set(SourceField.allCases);search.what = .contacts;await search.submit()
        XCTAssertEqual(search.ranked.map(\.id),["contact:anna","contact:tom"],"What: Contacts lists them without words")
        search.what=nil;search.period = .last3months;await search.submit()
        XCTAssertEqual(search.ranked.map(\.id),["event:fair@1","event:review@1","reminder:invoice"],"The last three months end now")
        search.toggle(search.ranked[0]);search.toggle(search.ranked[1]);search.toggle(.event(SourceEvent(id:"review@1",title:"Project review, read again",start:now,end:now)))
        XCTAssertEqual(search.selection.map(\.id),["event:fair@1"],"A choice is the entry, whatever was read of it")
        search.edits["wikipedia:x"]="shorter"
        search.reset();XCTAssertNil(search.submitted);XCTAssertEqual(search.period,.any);XCTAssertTrue(search.ranked.isEmpty);XCTAssertTrue(search.edits.isEmpty,"A fresh sheet knows no summary of the last one")
    }
    /// The owner's report on a build before 30: of several chosen hits only one arrived on the page.
    func testFiveHitsChosenInTwoSearchesAllArrive() async throws {
        let search=model(fixture())
        search.period = .today;await search.submit()
        for id in ["event:review@1","event:fair@1","reminder:agenda"] { search.toggle(try XCTUnwrap(search.ranked.first { $0.id == id },id)) }
        search.period = .any;search.text="Muster";await search.submit()
        XCTAssertEqual(Set(search.ranked.map(\.id)),["contact:anna","contact:tom"])
        for hit in search.ranked { search.toggle(hit) }
        XCTAssertEqual(search.selection.count,5,"The earlier choice stays while the words change")
        let (session,controller)=try await editor([PageContent()])
        try await controller.insertLines(SourceText.lines(search.selection,now:now,calendar:calendar,locale:Locale(identifier:"en_US")))
        let page=session.snapshot.pages.flatMap(\.content.textBlocks).map(\.text).joined(separator:"\n")
        for part in ["Project review","Trade fair","Send the agenda","Anna Berg","Tom Kurz"] { XCTAssertTrue(page.contains(part),"\(part) in \(page)") }
    }
    private func ranking(_ title: String,_ content: String="",context: String="") -> (title: String,context: String,content: [String]) { (title,context,content.isEmpty ? [] : [content]) }
    // Values from a calculator: N 4, df 3, title lengths 1, content lengths 4/1/1 (average 2), one context of length 2.
    func testRankingMatchesHandComputedBM25F() {
        let documents=[ranking("Heizung"),ranking("Wartung","Heizung prüfen und Heizung entlüften"),ranking("Budget","Rechnung",context:"Heizung Keller"),ranking("Angebot","Fenster")]
        XCTAssertEqual(SourceRanking.idf(documentFrequency:3,count:4),0.3566749439387324,accuracy:1e-12)
        let scores=SourceRanking.scores(documents,text:"Heizung",fields:Set(SourceField.allCases))
        for (score,expected) in zip(scores,[0.5604891976180081,0.3827731105683958,0.43593604259178403,0]) { XCTAssertEqual(score,expected,accuracy:1e-12) }
        let only=SourceRanking.scores([ranking("Heizung","Abnahme"),ranking("Abnahme","Heizung"),ranking("Abnahme",context:"Heizung")],text:"Heizung",fields:[.content])
        XCTAssertGreaterThan(only[1],0);XCTAssertEqual(only[0],0);XCTAssertEqual(only[2],0,"Only the fields searched in count")
    }
    func testRankingFoldsAndStemsGerman() {
        XCTAssertEqual(SourceRanking.terms("Müller Mueller muller MÜLLER"),["mull","muell"])
        XCTAssertEqual(SourceRanking.terms("Rechnungen"),["rechnung"]);XCTAssertEqual(SourceRanking.terms("Straße"),SourceRanking.terms("Strasse"))
        XCTAssertEqual(SourceRanking.terms("die Heizung für das Büro"),["heizung","buro"])
        let all=Set(SourceField.allCases),stems=SourceRanking.scores([ranking("Rechnung"),ranking("Rechnungen")],text:"Rechnungen",fields:all)
        XCTAssertGreaterThan(stems[0],0);XCTAssertEqual(stems[0],stems[1])
        for (one,other) in [("Preis","Preise"),("Prozess","Prozesse"),("Ergebnis","Ergebnisse")] {
            let scores=SourceRanking.scores([ranking(one),ranking(other)],text:one,fields:all);XCTAssertTrue(scores[0]>0 && scores[0] == scores[1],one)
        }
        let compound=SourceRanking.scores([ranking("Heizung"),ranking("Heizungsanlage"),ranking("Wartung")],text:"heizung",fields:all)
        XCTAssertEqual(compound[0],0.7385771316718702,accuracy:1e-12);XCTAssertEqual(compound[1],0.620404790604371,accuracy:1e-12);XCTAssertEqual(compound[2],0)
        XCTAssertEqual(SourceRanking.scores([ranking("Gasthaus")],text:"Gas",fields:all),[0],"Under four letters only whole words count")
    }
    // Places sends the search text to Apple Maps on Search only: never while typing, on a filter, or when the switch, Where or Search term in leave it out.
    func testPlacesGetTheTextOnlyOnSearch() async {
        let fixture=fixture(),search=model(fixture)
        search.text="Markt";await search.submit()
        let off=await fixture.placeRequests;XCTAssertEqual(off,[],"Off by default");XCTAssertNil(search.hits[.places]);XCTAssertEqual(search.access[.places],.off)
        XCTAssertTrue(search.undecided.isEmpty,"The switch is no question of iOS")
        search.turn(.places,on:true);search.text="Café";await search.search()
        let typed=await fixture.placeRequests;XCTAssertEqual(typed,[],"Turning it on and typing send nothing")
        await search.submit()
        XCTAssertEqual(search.hits[.places]?.map(\.id),["place:I1A2B3C"])
        search.what = .places;await search.search()
        XCTAssertEqual(search.hits[.places]?.map(\.id),["place:I1A2B3C"],"A filter shows the answer of the last Search")
        search.period = .today;await search.search()
        XCTAssertNil(search.hits[.places],"A place has no date, so a period hides it")
        search.text="Markt";await search.submit()
        let dated=await fixture.placeRequests;XCTAssertEqual(dated,["Café"],"A Search whose period hides Places sends nothing")
        search.what=nil;search.period = .any;search.excluded=[.places];await search.submit()
        search.excluded=[];await search.search()
        XCTAssertEqual(search.hits[.places]?.map(\.id),[],"Left out at Search, Places waits for the next one")
        search.fields=[.context];await search.submit()
        search.fields=Set(SourceField.allCases);search.text="";search.period = .today;await search.submit()
        let once=await fixture.placeRequests;XCTAssertEqual(once,["Café"],"One Search with words for a name or content, one request")
        search.text="Café";search.period = .any;search.what = .places;await search.submit();search.turn(.places,on:false);await search.search()
        XCTAssertNil(search.what,"What does not stay on a source that is off")
        XCTAssertNil(search.hits[.places],"Off again, nothing of it shows");let twice=await fixture.placeRequests;XCTAssertEqual(twice,["Café","Café"])
        let cafe=SourcePlace(name:"Café am Markt",identifier:"I1A2B3C",address:"Marktplatz 1, 12345 Musterstadt",phone:"+49 555 100200",url:URL(string:"https://cafe.example"))
        XCTAssertEqual(SourceText.lines([.place(cafe)],now:now,calendar:calendar,locale:Locale(identifier:"de_DE")),
                       "Café am Markt\nAdresse: Marktplatz 1, 12345 Musterstadt\nTelefon: +49 555 100200\nWebsite: https://cafe.example\nApple Karten: https://maps.apple.com/place?place-id=I1A2B3C")
        XCTAssertEqual(SourcePlace(name:"Ufer",latitude:49,longitude:8.5).mapLink.absoluteString,"https://maps.apple.com/place?coordinate=49.0,8.5&name=Ufer")
    }
    func testAPlacesAnswerArrivingAfterAFilterSearchStillShows() async {
        let fixture=fixture(),search=model(fixture)
        search.turn(.places,on:true);await fixture.hold(.places);search.text="Café"
        let first=Task { await search.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        search.what = .places;await search.search()
        XCTAssertEqual(search.hits[.places]?.map(\.id),[],"Not answered yet")
        await fixture.release();await first.value
        XCTAssertEqual(search.hits[.places]?.map(\.id),["place:I1A2B3C"],"The answer to the words sent shows under the newer filter");XCTAssertEqual(search.ranked.map(\.id),["place:I1A2B3C"])
        search.what=nil;await search.search()
        XCTAssertEqual(search.ranked.map(\.id),["place:I1A2B3C"],"and is kept for the next filter")
        let requests=await fixture.placeRequests;XCTAssertEqual(requests,["Café"],"A filter sends nothing")
    }
    func testAPlacesAnswerToOlderWordsIsDropped() async {
        let fixture=fixture(),search=model(fixture)
        search.turn(.places,on:true);await fixture.hold(.places);search.text="Café"
        let first=Task { await search.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        search.text="Bahnhof";let second=Task { await search.submit() }
        while (await fixture.placeRequests).count<2 { await Task.yield() }
        await fixture.release();await first.value;await second.value
        XCTAssertEqual(search.hits[.places]?.map(\.id),[],"The café answered Café and must not show under Bahnhof");XCTAssertTrue(search.ranked.isEmpty)
    }
    func testAPeriodHidesWhatHasNoDate() async {
        let search=model(fixture())
        search.what = .contacts;await search.submit()
        XCTAssertEqual(search.ranked.map(\.id),["contact:anna","contact:tom"])
        search.period = .today;await search.search()
        XCTAssertEqual(search.hits[.contacts]?.map(\.id),[],"A contact has no date")
        search.what = .reminders;search.period = .last3months;await search.search()
        XCTAssertEqual(search.ranked.map(\.id),["reminder:invoice"],"Book the room has no due date")
    }
    func testArrangeGroupsAndSortsAsChosen() async {
        let search=model(fixture()),today=calendar.startOfDay(for:now),tomorrow=calendar.date(byAdding:.day,value:1,to:today)!
        search.period = .next7;await search.submit()
        XCTAssertEqual(search.order,.newest,"Without words the newest come first")
        XCTAssertEqual(search.groups.map(\.key),[.kind(.calendar),.kind(.reminders)],"By kind unless chosen otherwise")
        XCTAssertEqual(search.groups[0].hits.map(\.id),["event:blank@1","event:night@1","event:review@1","event:fair@1"])
        search.grouping = .day
        XCTAssertEqual(search.groups.map(\.key),[.day(tomorrow),.day(today)]);XCTAssertEqual(search.groups[1].hits.map(\.id),["event:night@1","reminder:agenda","event:review@1","event:fair@1"])
        search.grouping = .none;search.chosenOrder = .name
        XCTAssertEqual(search.groups.map(\.key),[.all]);XCTAssertEqual(search.groups[0].hits.map(\.id),["event:blank@1","event:night@1","event:review@1","reminder:agenda","event:fair@1"])
        search.grouping = .source;XCTAssertEqual(search.groups.map(\.key),[.source(.calendar),.source(.reminders)])
        search.chosenOrder=nil;search.grouping = .day;search.period = .any;search.text="Anna";await search.submit()
        XCTAssertEqual(search.order,.relevance,"With words the best come first")
        XCTAssertEqual(search.groups.map(\.key),[.undated,.day(today)],"A contact has no day");XCTAssertEqual(search.groups.flatMap(\.hits).map(\.id),["contact:anna","event:review@1"])
        search.reset();XCTAssertEqual(search.grouping,.kind);XCTAssertNil(search.chosenOrder)
    }
    func testARowSaysWhyItMatched() {
        let notes="Agenda first\nThen join the video call with the whole team of the project and everyone else who wants to come"
        let review=SourceHit.event(SourceEvent(id:"r@1",title:"Project review",start:now,end:now,location:"Room 4",notes:notes)),all=Set(SourceField.allCases)
        XCTAssertNil(SourceSearch.excerpt(review,text:"review",fields:all),"Found by its name, the title says it")
        XCTAssertEqual(SourceSearch.excerpt(review,text:"video",fields:all),"Then join the video call with the whole team of the project and every…","The line that holds the word, cut behind it")
        XCTAssertEqual(SourceSearch.excerpt(review,text:"everyone",fields:all),"…whole team of the project and everyone else who wants to come","and before it")
        XCTAssertEqual(SourceSearch.excerpt(review,text:"room",fields:all),"Room 4");XCTAssertNil(SourceSearch.excerpt(review,text:"room",fields:all,shown:["Today · Room 4"]),"What the row shows already is not repeated")
        XCTAssertNil(SourceSearch.excerpt(review,text:"video",fields:[.title]),"Only the parts searched in")
        let anna=SourceHit.contact(SourceContact(id:"a",name:"Anna Berg",phones:[.init(label:"mobile",value:"+49 170 1234567")]))
        XCTAssertEqual(SourceSearch.excerpt(anna,text:"1701234567",fields:all),"+49 170 1234567","Digits typed together show their phone")
        XCTAssertNil(SourceSearch.excerpt(anna,text:"1701234567",fields:all,shown:["+49 170 1234567"]),"unless the row shows it already")
        // Review of Build 33: the date and time on a row are not what was searched, so a word that also stands there still needs its line.
        let budget=SourceHit.event(SourceEvent(id:"b@1",title:"Budget",start:now,end:now,people:["Jan Müller"],notes:"Limit 1000 Euro"))
        XCTAssertEqual(SourceSearch.excerpt(budget,text:"1000",fields:all,shown:["Budget","Mon, Nov 23, 10:00 AM-11:00 AM"]),"Limit 1000 Euro","The digits of 10:00-11:00 are not the note")
        XCTAssertEqual(SourceSearch.excerpt(budget,text:"Jan",fields:all,shown:["Budget","Mon, Jan 12, 10:00 AM-11:00 AM"]),"Jan Müller","The month is not the person")
    }
    func testARowShowsTheLineOfTheWordItsNameLacks() async {
        let anna=SourceHit.contact(await fixture().contacts()[0]),all=Set(SourceField.allCases),(title,subtitle)=SourcesSheet.describe(anna)
        XCTAssertEqual(SourceSearch.excerpt(anna,text:"Anna Musterstadt",fields:all,shown:[title,subtitle]),"12345 Musterstadt","Not the mail address, which only holds Anna")
        XCTAssertEqual(SourceSearch.excerpt(anna,text:"555123456",fields:all,shown:[title,subtitle]),"+49 555 123456","The phone whose digits hold the number")
        XCTAssertNil(SourceSearch.excerpt(anna,text:"Anna 1701234567",fields:all,shown:[title,subtitle]),"Both words are on the row already, the number in its shown phone")
    }
    func testTheSpinnerWaitsOnlyForTheWordsSearched() async {
        let fixture=fixture(),search=model(fixture)
        search.turn(.places,on:true);await fixture.hold(.places);search.text="Café"
        let first=Task { await search.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        XCTAssertTrue(search.busy,"Apple Maps has not answered yet")
        search.text="Anna";search.what = .contacts;await search.submit()
        XCTAssertFalse(search.busy,"Newer words sent nothing, and nothing waits for the café")
        search.text="Café";search.what=nil;let second=Task { await search.submit() }
        while (await fixture.placeRequests).count<2 { await Task.yield() }
        XCTAssertTrue(search.busy)
        search.reset();XCTAssertFalse(search.busy,"A fresh sheet shows Search")
        await fixture.release();await first.value;await second.value
        XCTAssertFalse(search.busy)
    }
    func testASecondSearchWithTheSameWordsWaitsForTheirAnswer() async {
        let fixture=fixture(),search=model(fixture)
        search.turn(.places,on:true);await fixture.hold(.places);search.text="Café"
        let first=Task { await search.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        search.what = .contacts;await search.submit()
        let sent=await fixture.placeRequests;XCTAssertEqual(sent,["Café"],"Contacts alone send nothing")
        XCTAssertTrue(search.busy,"The answer for these words is still on its way")
        search.what=nil;await search.search();XCTAssertTrue(search.busy,"and the list waits for it")
        await fixture.release();await first.value
        XCTAssertFalse(search.busy);XCTAssertEqual(search.hits[.places]?.map(\.parts.title),["Café am Markt"],"It shows once it came")
    }
    func testTheEmptyMessageSaysWhatWasSearched() async {
        let search=model(fixture())
        search.text="Zeppelin";await search.submit()
        XCTAssertTrue(search.ranked.isEmpty);XCTAssertEqual(search.nothingFound.key,"No results for “%@”")
        search.period = .tomorrow;search.what = .reminders;search.text="";await search.submit()
        XCTAssertTrue(search.ranked.isEmpty);XCTAssertEqual(search.nothingFound.key,"Nothing planned in this period")
        search.period = .any;await search.search()
        XCTAssertEqual(search.nothingFound.key,"No matches","Without a period nothing speaks of one")
    }
    func testThePrivacySentencesNameTheInternet() {
        // Each language from its own table: the simulator may run in either.
        func german(_ key: String) -> String { SourceText.label(key,Locale(identifier:"de_DE")) }
        let settings="MeetingBook works without registration. It goes online only for iCloud transfer, for the sources Places, Wikipedia and Weather, and to summarize Wikipedia articles through Apple’s Private Cloud Compute, each only once you turn it on. It does not record audio, read your location, run analytics, or recognize text in drawings. If a photo you insert is kept in iCloud, iOS loads it from there. None of it goes to us."
        XCTAssertTrue(SourceText.label(String(SourcesPage.privacy.key),Locale(identifier:"en_US")).contains("Apple Maps"));XCTAssertTrue(german(String(SourcesPage.privacy.key)).contains("Apple Karten"))
        XCTAssertFalse(german(settings).contains("offline"),"The app no longer works offline throughout");XCTAssertTrue(german(settings).contains("Standort"))
        XCTAssertTrue(german(String(SourcesPage.placesDisclosure.key)).contains("„Suchen“"))
        XCTAssertTrue(german(String(SourcesPage.wikipediaDisclosure.key)).contains("Wikimedia Foundation in den USA"));XCTAssertTrue(german(String(SourcesPage.privacy.key)).contains("Wikipedia"));XCTAssertTrue(german(settings).contains("Wikipedia"))
        // Wikipedia also gets what names the app, so no sentence may say that only the search text goes out.
        for text in [SourcesPage.privacy,SourcesPage.wikipediaDisclosure] { XCTAssertTrue(german(String(text.key)).contains("App-Store-Adresse"));XCTAssertFalse(german(String(text.key)).contains("sonst nichts"));XCTAssertFalse(String(text.key).contains("nothing else")) }
        // Weather is named wherever the two other sources on the internet are, with what goes to whom and that no location is read.
        for part in ["Auch Wetter ist aus","an Apple Karten und die Koordinaten des gefundenen Ortes mit den gefragten Tagen an Apple Wetter","Dein Standort wird nicht ausgelesen"] { XCTAssertTrue(german(String(SourcesPage.privacy.key)).contains(part),part) }
        XCTAssertTrue(german(settings).contains("Orte, Wikipedia und Wetter"))
        // The summary sends the text of an article off the device, so it is named wherever the app says what goes online.
        for text in [settings,String(SourcesPage.privacy.key)] { XCTAssertTrue(text.contains("Private Cloud Compute"));XCTAssertTrue(german(text).contains("Private Cloud Compute von Apple"),text) }
        // And each text that says what goes out says that none of it comes to the maker of the app.
        for text in [settings,String(SourcesPage.privacy.key),String(SourcesPage.summaryDisclosure.key)] { XCTAssertTrue(text.contains("goes to us"),text);XCTAssertTrue(german(text).localizedCaseInsensitiveContains("an uns"),text) }
        XCTAssertTrue(german(String(SourcesPage.privacy.key)).contains("Fotos"));XCTAssertTrue(german(settings).contains("iCloud, lädt iOS es"),"Photos kept in iCloud are named where the app says when it goes online")
    }
    func testAccessMapping() {
        XCTAssertEqual(DeviceSources.access(.fullAccess,asked:false),.authorized)
        XCTAssertEqual(DeviceSources.access(.writeOnly,asked:false),.notDetermined,"Write-only may still become full access")
        XCTAssertEqual(DeviceSources.access(.writeOnly,asked:true),.denied,"Once asked, only Settings can change it")
        XCTAssertEqual(DeviceSources.access(.restricted,asked:false),.restricted);XCTAssertEqual(DeviceSources.access(.denied,asked:false),.denied)
        XCTAssertEqual(DeviceSources.access(.notDetermined,asked:false),.notDetermined)
        XCTAssertEqual(DeviceSources.access(CNAuthorizationStatus.limited),.limited);XCTAssertEqual(DeviceSources.access(CNAuthorizationStatus.authorized),.authorized)
        XCTAssertEqual(DeviceSources.access(CNAuthorizationStatus.denied),.denied);XCTAssertEqual(DeviceSources.access(CNAuthorizationStatus.restricted),.restricted)
        XCTAssertEqual(DeviceSources.access(PHAuthorizationStatus.limited),.limited,"Selected photos are readable");XCTAssertEqual(DeviceSources.access(PHAuthorizationStatus.authorized),.authorized)
        XCTAssertEqual(DeviceSources.access(PHAuthorizationStatus.notDetermined),.notDetermined);XCTAssertEqual(DeviceSources.access(PHAuthorizationStatus.denied),.denied)
        XCTAssertTrue(SourceAccess.limited.canRead);XCTAssertFalse(SourceAccess.notDetermined.canRead)
    }
    func testAskAllAsksEachUndecidedOnceInOrder() async {
        let fixture=fixture([.contacts:.notDetermined,.reminders:.authorized]),search=model(fixture)
        await search.askAll()
        let asked=await fixture.requests
        XCTAssertEqual(asked,[.calendar,.contacts,.photos]);XCTAssertFalse(search.asking);XCTAssertTrue(search.undecided.isEmpty)
        await search.askAll();let again=await fixture.requests
        XCTAssertEqual(again,[.calendar,.contacts,.photos],"A decided source is not asked again")
    }
    func testALateAnswerOfAnOlderSearchIsDropped() async throws {
        let fixture=fixture(),search=model(fixture)
        await fixture.hold()
        search.period = .any;search.text="Anna"
        let first=Task { await search.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        search.excluded=[.contacts];search.text="review";await search.submit()
        await fixture.release();await first.value
        XCTAssertNil(search.hits[.contacts],"Anna Berg answered for the old words and must not show under the new ones")
        XCTAssertEqual(search.hits[.calendar]?.map(\.id),["event:review@1"]);XCTAssertFalse(search.searching)
    }
    func testTheSharedCalendarFollowsTheTimeZone() {
        // The device changes its zone as TZ and a reset of the system zone do here.
        let saved=getenv("TZ").map { String(cString:$0) }
        func zone(_ id: String?) { if let id { setenv("TZ",id,1) } else { unsetenv("TZ") };NSTimeZone.resetSystemTimeZone() }
        defer { zone(saved) }
        // Built once, as the shared search is; 9:00 UTC on Monday, 16 November 2026.
        let search=SourceSearch(readers:fixture()),start=Date(timeIntervalSince1970:1_794_819_600),en=Locale(identifier:"en_US")
        let call=SourceHit.event(SourceEvent(id:"c@1",title:"Call",start:start,end:start.addingTimeInterval(1800)))
        zone("Europe/Berlin")
        XCTAssertEqual(SourceText.lines([call],now:start,calendar:search.calendar,locale:en),"\u{2060}Monday, November 16\n\u{2022} 10:00 AM-10:30 AM Call")
        zone("America/New_York")
        XCTAssertEqual(SourceText.lines([call],now:start,calendar:search.calendar,locale:en),"\u{2060}Monday, November 16\n\u{2022} 4:00 AM-4:30 AM Call")
    }
    func testAPhotoLeavesTheDraftByIdentity() async throws {
        let search=model(fixture()),a=NSItemProvider(),b=NSItemProvider(),c=NSItemProvider(),names=[a:"a",b:"b",c:"c"]
        let harbor=SourcePhoto(id:"harbor"),review=SourceHit.event(SourceEvent(id:"review@1",title:"Review",start:now,end:now))
        var landed: [String]=[]
        func name(_ picture: SourcePicture) -> String { switch picture { case .library(let p):p.id;case .picked(let item):names[item]! } }
        // The first photo is taken out of the draft while it loads; the others must still land, each once, the found ones first.
        search.photos=[a,b,c];search.selection=[review,.photo(harbor)]
        try await search.insertPhotos { photo,offset in landed.append(name(photo));if offset == 1 { search.photos=[b,c] } }
        XCTAssertEqual(landed,["harbor","a","b","c"]);XCTAssertTrue(search.photos.isEmpty);XCTAssertEqual(search.selection,[review],"The text stays chosen for after the pictures")
        // A draft emptied meanwhile ends the insertion without a trap.
        search.photos=[a,b];landed=[]
        try await search.insertPhotos { photo,_ in landed.append(name(photo));search.photos=[] }
        XCTAssertEqual(landed,["a"])
        // A reset meanwhile, as when the Duo is folded shut over the sheet, ends it as a cancelled insert: the caller takes back what landed, and nothing more lands.
        search.photos=[a,b];search.selection=[review];landed=[]
        do { try await search.insertPhotos { photo,_ in landed.append(name(photo));search.reset() };XCTFail("the insert went on after its search was reset") } catch { XCTAssertTrue(error is CancellationError,"\(error)") }
        XCTAssertEqual(landed,["a"])
        // A picture that cannot be loaded, or that the import refuses, is left out and counted; the others land, each one step beside the last.
        search.photos=[a,b,c];search.selection=[review,.photo(harbor)];landed=[]
        let failed=try await search.insertPhotos { photo,offset in
            if name(photo) == "a" { throw SourcePhotoUnavailable() };if name(photo) == "b" { throw NotebookError.invalidAsset }
            landed.append("\(name(photo))\(offset)")
        }
        XCTAssertEqual(failed,2);XCTAssertEqual(landed,["harbor0","c1"]);XCTAssertTrue(search.pictures.isEmpty,"A picture that failed does not block the next Insert");XCTAssertEqual(search.selection,[review])
        // A page that changed meanwhile is no fault of a picture: the insertion stops, and what has not landed stays chosen.
        search.photos=[a,b]
        do { try await search.insertPhotos { _,_ in throw NotebookError.revisionConflict };XCTFail("went on over a page that changed") } catch {}
        XCTAssertEqual(search.photos,[a,b])
        // A picture counted before such a failure stays counted for the alert that follows.
        search.reset();search.photos=[a,b]
        do { try await search.insertPhotos { photo,_ in if name(photo) == "a" { throw SourcePhotoUnavailable() };throw NotebookError.revisionConflict };XCTFail("went on over a page that changed") } catch {}
        XCTAssertEqual(search.missing,1,"A later failure does not lose the count");XCTAssertEqual(search.photos,[b])
        search.reset();XCTAssertEqual(search.missing,0,"An emptied draft misses nothing")
        // Whatever keeps a picked item from loading reads as a picture that is not to be had.
        do { _=try await SourcesSheet.pictureData(.picked(NSItemProvider()));XCTFail("an empty item gave a picture") } catch { XCTAssertTrue(error is SourcePhotoUnavailable,"\(error)") }
    }
    // One insert steps ten pictures aside. An eleventh would lie on the tenth, so the draft takes ten: photos found and picked items together.
    func testTheDraftTakesTenPicturesAtMost() {
        let search=model(fixture())
        for index in 0..<8 { search.toggle(.photo(SourcePhoto(id:"\(index)"))) }
        search.pick((0..<5).map { _ in NSItemProvider() })
        XCTAssertEqual(search.pictures.count,10,"Two of the five picked items found a place");XCTAssertTrue(search.picturesFull)
        search.toggle(.photo(SourcePhoto(id:"late")));XCTAssertEqual(search.pictures.count,10,"An eleventh photo is not taken")
        search.toggle(.contact(SourceContact(id:"anna")));XCTAssertEqual(search.selection.count,9,"Text is not counted")
        search.toggle(.photo(SourcePhoto(id:"0")));XCTAssertFalse(search.picturesFull);search.toggle(.photo(SourcePhoto(id:"late")))
        XCTAssertEqual(search.pictures.count,10,"One taken out makes room for another");XCTAssertTrue(search.selection.contains { $0.id == "photo:late" })
    }
    // The picker takes the words from iOS 27 on. Before that its row must not promise a search for them.
    func testThePickerRowPromisesASearchOnlyWhereThePickerTakesTheWords() {
        XCTAssertEqual(SourcesSheet.pickerTitle("Summer",searches:true).key,"Search Photos for “%@”");XCTAssertEqual(SourcesSheet.pickerTitle("Summer",searches:false).key,"Choose in Photos")
        XCTAssertEqual(SourcesSheet.pickerTitle("",searches:true).key,"Choose in Photos","Without words there is nothing to search for")
    }
    // A photo kept in iCloud can take long. Its load says how far it is and can be given up, also when the picture still arrives after that.
    func testALoadFromICloudShowsItsWayAndCanBeGivenUp() async throws {
        let fixture=fixture([.photos:.authorized]),search=model(fixture)
        await fixture.hold(.photos)
        let load=Task { try await search.load(SourcePhoto(id:"harbor")) }
        while search.cloud == nil { await Task.yield() }
        XCTAssertEqual(search.cloud,0.5);XCTAssertNotNil(search.loading,"Cancel has something to stop")
        search.stopLoading();await fixture.release()
        do { _=try await load.value;XCTFail("a load given up handed over a picture") } catch { XCTAssertTrue(error is CancellationError,"\(error)") }
        XCTAssertNil(search.loading);XCTAssertNil(search.cloud,"The line goes with the load")
        let data=try await search.load(SourcePhoto(id:"harbor"));XCTAssertFalse(data.isEmpty,"The next load is a new one")
        // A load that fails after it was given up is still given up: it must not pass as one picture missing while the insert goes on.
        do { _=try await search.load(SourcePhoto(id:"gone"));XCTFail("a photo that is gone loaded") } catch { XCTAssertTrue(error is SourcePhotoUnavailable,"\(error)") }
        await fixture.hold(.photos)
        let lost=Task { try await search.load(SourcePhoto(id:"gone")) }
        while search.cloud == nil { await Task.yield() }
        search.stopLoading();await fixture.release()
        do { _=try await lost.value;XCTFail("a photo that is gone loaded") } catch { XCTAssertTrue(error is CancellationError,"\(error)") }
    }
    // Builds 32 and 33 stored only that the card was closed, for calendar, reminders and contacts. Photos is new and must be asked for once more; a card closed now stays closed.
    func testAClosedCardComesBackForASourceItWasNeverClosedFor() {
        let name="card-"+UUID().uuidString,defaults=UserDefaults(suiteName:name)!;defer { defaults.removePersistentDomain(forName:name) }
        XCTAssertEqual(SourceSearch.closedFor(defaults),[],"Never closed")
        defaults.set(true,forKey:"sources.cardClosed")
        XCTAssertEqual(SourceSearch.closedFor(defaults),[.calendar,.reminders,.contacts],"Closed before Photos was a source")
        let search=SourceSearch(readers:fixture([.calendar:.authorized,.reminders:.authorized,.contacts:.authorized,.photos:.notDetermined]),defaults:defaults)
        XCTAssertFalse(search.closedFor.contains(.photos),"The card asks for Photos once more")
        search.closeCard()
        XCTAssertEqual(SourceSearch.closedFor(defaults),Set(Source.device),"Closed now, also for Photos")
        XCTAssertTrue(SourceSearch(readers:fixture(),defaults:defaults).closedFor.isSuperset(of:Source.device),"and it stays closed after a relaunch")
    }
    // Folding the Duo shut closes the sheet and resets the search. A photo still loading then is given up, so it cannot land later without the text chosen with it.
    func testAResetGivesARunningLoadUp() async throws {
        let fixture=fixture([.photos:.authorized]),search=model(fixture)
        await fixture.hold(.photos)
        let load=Task { try await search.load(SourcePhoto(id:"harbor")) }
        while search.cloud == nil { await Task.yield() }
        search.reset();await fixture.release()
        do { _=try await load.value;XCTFail("a load outlived the reset of its search") } catch { XCTAssertTrue(error is CancellationError,"\(error)") }
        XCTAssertNil(search.loading)
    }
    // PhotoKit may never answer a request that was cancelled. The wait ends all the same, and a late answer does not end it twice.
    func testAPhotoRequestGivenUpAnswersByItself() async {
        // Off the main actor, as the reader of the device asks.
        let silent=PhotoAnswer<Data>(),(began,begin)=AsyncStream<Void>.makeStream()
        let waiting=Task.detached { await silent.wait { _ in begin.yield();return PHInvalidImageRequestID } }
        for await _ in began { break }
        waiting.cancel();let none=await waiting.value;XCTAssertNil(none)
        silent.give(Data([1]))
        let late=Task.detached { await PhotoAnswer<Data>().wait { _ in PHInvalidImageRequestID } };late.cancel()
        let never=await late.value;XCTAssertNil(never,"Given up before it began, or right after")
        let answered=await Task.detached { await PhotoAnswer<Data>().wait { $0.give(Data([1]));return PHInvalidImageRequestID } }.value
        XCTAssertEqual(answered,Data([1]))
    }
    private func photoSearch(_ text: String,period: SourcePeriod = .any,what: Source?=nil,fields: Set<SourceField>=Set(SourceField.allCases)) async -> [String] {
        let search=model(fixture([.photos:.authorized,.calendar:.denied,.reminders:.denied,.contacts:.denied]))
        search.text=text;search.period=period;search.what=what;search.fields=fields;await search.submit()
        return search.hits[.photos]?.map(\.id) ?? []
    }
    // PhotoKit tells album, caption, keywords, file name, kind and date; the picture itself is never looked at.
    func testPhotosAreFoundByWhatPhotoKitTells() async {
        let found=await photoSearch("Summer");XCTAssertEqual(found,["photo:harbor","photo:clip"],"The album title, newest first")
        let caption=await photoSearch("sunset");XCTAssertEqual(caption,["photo:harbor"])
        let keyword=await photoSearch("Whiteboard");XCTAssertEqual(keyword,["photo:board"])
        let file=await photoSearch("IMG_0416");XCTAssertEqual(file,["photo:shot"])
        let video=await photoSearch(String(localized:"Video"));XCTAssertEqual(video,["photo:clip"])
        let screenshot=await photoSearch(String(localized:"Screenshot"));XCTAssertEqual(screenshot,["photo:shot"])
        let favorite=await photoSearch(String(localized:"Favorite")+" summer");XCTAssertEqual(favorite,["photo:harbor"],"Every word somewhere: the kind and the album")
        let nameOnly=await photoSearch("Summer",fields:[.title]);XCTAssertEqual(nameOnly,[],"The album is what it belongs to, not its name")
        let week=await photoSearch("",period:.last7);XCTAssertEqual(week,["photo:shot","photo:board","photo:harbor"],"The video is older than a week")
        let today=await photoSearch("",period:.today);XCTAssertEqual(today,[])
        let all=await photoSearch("",what:.photos);XCTAssertEqual(all.count,4,"What: Photos and videos lists them without words")
        let none=await photoSearch("");XCTAssertEqual(none,[],"Without words, period or What the library is not walked")
        XCTAssertEqual(SourceText.lines([.photo(SourcePhoto(id:"harbor"))],now:now,calendar:calendar,locale:Locale(identifier:"en_US")),"","A photo goes on the page as a picture, not as text")
        let (title,subtitle)=SourcesSheet.describe(.photo(SourcePhoto(id:"clip",created:now,video:true,albums:["Summer trip"])))
        XCTAssertEqual(title,"Summer trip");XCTAssertTrue(subtitle.hasSuffix(String(localized:"Video")),subtitle)
    }
    func testThePhotoWalkStopsAtTheCapAndForANewerSearch() async {
        let many=ManyPhotos(),search=model(many)
        search.what = .photos;await search.submit()
        XCTAssertEqual(search.hits[.photos]?.count,500);XCTAssertNotNil(search.notes[.photos],"The limit says so")
        XCTAssertEqual(many.walked,501,"The walk ends one past the limit, not at the end of the library")
        // A walk that ended at its bound says that older photos were not looked at, where the list would else just say it found nothing.
        let old=ManyPhotos();old.cut=true;let bounded=model(old)
        bounded.text="Zeppelin";await bounded.submit()
        XCTAssertEqual(bounded.hits[.photos]?.count,0);XCTAssertEqual(bounded.notes[.photos]?.key,"%@: only the newest %lld photos and videos were searched.")
        old.cut=false;await bounded.search();XCTAssertNil(bounded.notes[.photos],"A library walked to its end needs no note")
        let fixture=fixture([.photos:.authorized]),newer=model(fixture)
        await fixture.hold(.photos);newer.text="Summer"
        let first=Task { await newer.submit() }
        while !(await fixture.waiting) { await Task.yield() }
        newer.text="Boat";let second=Task { await newer.submit() }
        while (await fixture.waitingCount)<2 { await Task.yield() }
        await fixture.release();await first.value;await second.value
        XCTAssertEqual(newer.hits[.photos]?.map(\.id),["photo:clip"])
        let walked=await fixture.photosWalked;XCTAssertEqual(walked,4,"The older walk stopped before its first photo, the newer one looked at all four")
    }
    func testAReminderWithoutATimeIsOverdueOnTheRowWhenItIsOnThePage() {
        let today=Calendar.current.startOfDay(for:Date())
        func row(_ timed: Bool,_ days: Int) -> String { SourcesSheet.describe(.reminder(SourceReminder(id:"r",title:"Send",due:Calendar.current.date(byAdding:.day,value:days,to:today)!,timed:timed))).1 }
        func page(_ days: Int) -> String { SourceText.lines([.reminder(SourceReminder(id:"r",title:"Send",due:Calendar.current.date(byAdding:.day,value:days,to:today)!))],now:Date(),calendar:.current,locale:Locale(identifier:"en_US")) }
        // Due today without a time is not overdue, on the row as on the page; a time passed today is.
        XCTAssertNotEqual(row(false,0),row(true,0));XCTAssertFalse(page(0).contains("overdue"));XCTAssertTrue(page(-1).contains("overdue"))
    }
    // Wikipedia gets the words on Search only, while it is on and no period hides it, and keeps its answer for the filters.
    func testWikipediaGetsTheWordsOnlyOnSearch() async throws {
        let fixture=fixture(),search=model(fixture),notebook="wikipedia:https://de.wikipedia.org/wiki/Notizbuch"
        search.text="Notizbuch";await search.submit()
        let off=await fixture.articleRequests;XCTAssertEqual(off,[],"Off by default");XCTAssertNil(search.hits[.wikipedia]);XCTAssertEqual(search.access[.wikipedia],.off);XCTAssertTrue(search.undecided.isEmpty)
        search.turn(.wikipedia,on:true);await search.search()
        let filtered=await fixture.articleRequests;XCTAssertEqual(filtered,[],"Turning it on and a filter send nothing")
        await search.submit()
        XCTAssertEqual(search.hits[.wikipedia]?.map(\.id),[notebook])
        let hit=try XCTUnwrap(search.hits[.wikipedia]?.first);XCTAssertEqual(SourcesSheet.describe(hit).1,"Buch zum Schreiben und Zeichnen")
        XCTAssertEqual(SourceSearch.excerpt(hit,text:"Notizbuch",fields:Set(SourceField.allCases))?.hasPrefix("Ein Notizbuch ist ein Buch"),true,"The row shows the line the search found, even under a title holding the words")
        search.what = .wikipedia;await search.search()
        XCTAssertEqual(search.ranked.map(\.id),[notebook],"A filter shows the answer of the last Search")
        search.period = .today;await search.search();XCTAssertNil(search.hits[.wikipedia],"An article has no date, so a period hides it")
        search.text="Kladde";await search.submit()
        let dated=await fixture.articleRequests;XCTAssertEqual(dated,["Notizbuch"],"A Search whose period hides it sends nothing")
        search.period = .any;search.what=nil;search.turn(.places,on:true);search.text="Offline";await search.submit()
        let places=await fixture.placeRequests,articles=await fixture.articleRequests
        XCTAssertEqual(places,["Offline"]);XCTAssertEqual(articles,["Notizbuch","Offline"],"One Search asks both sources on the internet")
        XCTAssertEqual(search.notes[.wikipedia]?.key,"%@ could not be read. Try again in a moment.","Offline it says so");XCTAssertEqual(search.hits[.wikipedia]?.count,0);XCTAssertNil(search.notes[.places])
        XCTAssertFalse(search.busy)
        search.turn(.wikipedia,on:false);await search.search()
        XCTAssertNil(search.hits[.wikipedia]);XCTAssertNil(search.notes[.wikipedia],"Off again, nothing of it shows")
    }
    // Weather is one more switch of the app: off until it is turned on with its disclosure, and no question of iOS.
    func testWeatherIsASwitchThatStartsOff() async {
        let search=model(fixture());await search.refresh()
        XCTAssertEqual(Source.net,[.places,.wikipedia,.weather]);XCTAssertEqual(search.access[.weather],.off);XCTAssertTrue(search.undecided.isEmpty,"The switch is no question of iOS")
        search.turn(.weather,on:true);XCTAssertEqual(search.access[.weather],.authorized)
        search.what = .weather;search.turn(.weather,on:false);XCTAssertNil(search.what,"What does not stay on a source that is off")
        let german=SourceText.label(String(SourcesPage.weatherDisclosure.key),Locale(identifier:"de_DE")),english=SourceText.label(String(SourcesPage.weatherDisclosure.key),Locale(identifier:"en_US"))
        XCTAssertTrue(german.hasPrefix("Ist Wetter eingeschaltet"),german);XCTAssertTrue(german.contains("Dein Standort wird nicht ausgelesen"));XCTAssertTrue(german.contains("Apple Karten") && german.contains("Apple Wetter"))
        XCTAssertTrue(english.contains("Your location is not read") && english.contains("Apple Maps") && english.contains("Apple Weather"),english)
    }
    // Weather answers only when it is asked for: by its kind under What, or by its word in the text. What is left of the text is the place.
    func testWeatherIsAskedByItsKindOrItsWord() {
        XCTAssertNil(SourceSearch.weatherPlace("Anna Berg",what:nil),"A search for a person does not ask for weather")
        XCTAssertEqual(SourceSearch.weatherPlace("Wetter Stuttgart",what:nil),"Stuttgart");XCTAssertEqual(SourceSearch.weatherPlace("Bad Cannstatt WEATHER",what:nil),"Bad Cannstatt","The word in any case, anywhere in the text")
        XCTAssertNil(SourceSearch.weatherPlace("Unwetter Stuttgart",what:nil),"Only the whole word asks")
        XCTAssertEqual(SourceSearch.weatherPlace("Stuttgart",what:.weather),"Stuttgart");XCTAssertEqual(SourceSearch.weatherPlace("Wetter",what:.weather),"Wetter","Under What the whole text is the place, also the town of that name")
        XCTAssertEqual(SourceSearch.weatherPlace("Wetter Wetter",what:nil),"Wetter","The word once, the town once")
        XCTAssertEqual(SourceSearch.weatherPlace("Wetter",what:nil),"");XCTAssertEqual(SourceSearch.weatherPlace("",what:.weather),"","Asked, but without a place")
    }
    func testTheDaysAskedOfTheWeather() {
        let today=calendar.startOfDay(for:now)
        func days(_ period: SourcePeriod) -> [Int] { SourceSearch.weatherDays(period,now:now,calendar:calendar).map { calendar.dateComponents([.day],from:today,to:$0).day! } }
        XCTAssertEqual(days(.any),[0,1,2],"Without a period today and the two days after it");XCTAssertEqual(days(.today),[0]);XCTAssertEqual(days(.tomorrow),[1]);XCTAssertEqual(days(.next7),Array(0..<7))
        XCTAssertEqual(days(.next28),Array(0..<10),"Ten days at most, earliest first");XCTAssertEqual(days(.last7),Array(-7...0),"Every day the period touches");XCTAssertEqual(days(.last28),Array(-9...0),"Of a longer period behind us the ten days nearest to today, not its oldest ten");XCTAssertEqual(days(.last3months),Array(-9...0))
        // Apple Weather counts a day in the time zone of the place. The date asked here is the same date there, and back.
        var tokyo=calendar;tokyo.timeZone=TimeZone(identifier:"Asia/Tokyo")!
        let there=SourceSearch.sameDay(today,of:calendar,in:tokyo)
        XCTAssertEqual(there,tokyo.date(from:DateComponents(year:2026,month:11,day:16)));XCTAssertEqual(today.timeIntervalSince(there),8*3600,"Monday begins eight hours earlier in Tokyo");XCTAssertEqual(SourceSearch.sameDay(there,of:tokyo,in:calendar),today)
    }
    // Apple Weather gets a place only from a Search that asks for weather, while Weather is on. A search for a person never reaches it.
    func testWeatherGetsThePlaceOnlyWhenASearchAsksForIt() async {
        let fixture=fixture(),search=model(fixture),today=calendar.startOfDay(for:now)
        func ids(_ days: [Int]) -> [String] { days.map { "weather:Stuttgart@\(Int(calendar.date(byAdding:.day,value:$0,to:today)!.timeIntervalSince1970))" } }
        search.text="Wetter Stuttgart";await search.submit()
        let off=await fixture.weatherRequests;XCTAssertEqual(off,[],"Off by default");XCTAssertNil(search.hits[.weather])
        search.turn(.weather,on:true);await search.search()
        let filtered=await fixture.weatherRequests;XCTAssertEqual(filtered,[],"Turning it on and a filter send nothing")
        search.text="Anna";await search.submit()
        let person=await fixture.weatherRequests;XCTAssertEqual(person,[],"A search for a person does not go to Apple Weather");XCTAssertEqual(search.ranked.map(\.id),["contact:anna","event:review@1"]);XCTAssertNil(search.notes[.weather])
        search.text="Wetter";await search.submit()
        let bare=await fixture.weatherRequests;XCTAssertEqual(bare,[],"Without a place nothing is sent");XCTAssertEqual(search.notes[.weather]?.key,"Type a place, for example “Weather Stuttgart”.")
        search.text="Wetter Stuttgart";await search.submit()
        let asked=await fixture.weatherRequests;XCTAssertEqual(asked,["Stuttgart"],"The word asks, the rest is the place")
        XCTAssertEqual(search.ranked.map(\.id),ids([0,1,2]),"Today and the two days after it, earliest first");XCTAssertNil(search.notes[.weather]);XCTAssertEqual(search.groups.map(\.key),[.kind(.weather)])
        search.what = .weather;search.text="Stuttgart";await search.submit()
        XCTAssertEqual(search.hits[.weather]?.map(\.id),ids([0,1,2]),"Under What: Weather the whole text is the place")
        search.text="";await search.submit()
        // Under What: Weather the word is no keyword: “Wetter Stuttgart” typed there goes out whole as the place. So the example there is the place alone.
        let none=await fixture.weatherRequests;XCTAssertEqual(none,["Stuttgart","Stuttgart"]);XCTAssertEqual(search.notes[.weather]?.key,"Type a place, for example “Stuttgart”.")
        XCTAssertEqual(SourceText.label("Type a place, for example “Stuttgart”.",Locale(identifier:"de_DE")),"Gib einen Ort ein, zum Beispiel „Stuttgart“.")
        search.text="Atlantis";await search.submit()
        XCTAssertEqual(search.hits[.weather]?.count,0);XCTAssertNil(search.notes[.weather],"A place Apple Maps does not know is nothing found, not a failure");XCTAssertEqual(search.nothingFound.key,"No results for “%@”")
        search.text="Stuttgart";await search.submit();search.excluded=[.weather];await search.search()
        XCTAssertNil(search.hits[.weather],"Left out under Where, nothing of it shows")
        search.excluded=[];search.turn(.weather,on:false);await search.search()
        XCTAssertNil(search.what);XCTAssertNil(search.hits[.weather],"Off again, nothing of it shows")
    }
    // Unlike a place or an article, the days of the weather are what a period asks for. It does not stop Weather, while it stops Places and Wikipedia.
    func testAPeriodAsksWeatherForItsDaysAndStopsPlacesAndWikipedia() async {
        let fixture=fixture(),search=model(fixture),today=calendar.startOfDay(for:now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding:.day,value:offset,to:today)! }
        for source in Source.net { search.turn(source,on:true) }
        search.text="Wetter Stuttgart";search.period = .next7;await search.submit()
        let places=await fixture.placeRequests,articles=await fixture.articleRequests,weather=await fixture.weatherRequests,week=await fixture.weatherDays
        XCTAssertEqual(places,[]);XCTAssertEqual(articles,[],"A period stops Places and Wikipedia");XCTAssertEqual(weather,["Stuttgart"]);XCTAssertEqual(week,(0..<7).map(day),"Every day of the period")
        XCTAssertEqual(search.hits[.weather]?.compactMap(\.date),[day(0),day(1),day(2)],"The days it got show");XCTAssertEqual(search.notes[.weather]?.key,"%@: no data for %@.","and the note says for which it got none")
        search.period = .tomorrow;await search.search()
        XCTAssertEqual(search.hits[.weather]?.compactMap(\.date),[day(1)],"A filter shows the days of its period out of the last answer");XCTAssertNil(search.notes[.weather],"and names no missing day outside it")
        let still=await fixture.weatherRequests;XCTAssertEqual(still,["Stuttgart"],"and sends nothing")
        // Review of Build 37: a period widened after Search showed the days it had, as if the others had no weather. A filter still sends nothing, so the list says how to ask for them.
        let tap="%@: tap “Search” to ask for the days of this period."
        search.period = .next28;await search.search()
        let wider=await fixture.weatherRequests;XCTAssertEqual(wider,["Stuttgart"],"A wider period sends nothing either");XCTAssertEqual(search.hits[.weather]?.compactMap(\.date),[day(0),day(1),day(2)]);XCTAssertEqual(search.notes[.weather]?.key,tap,"Days eight to ten were never asked")
        XCTAssertEqual(String(format:SourceText.label(tap,Locale(identifier:"de_DE")),"Wetter"),"Wetter: Tippe auf „Suchen“, um die Tage dieses Zeitraums abzufragen.")
        search.period = .next28;await search.submit()
        let bound=await fixture.weatherDays;XCTAssertEqual(bound,(0..<10).map(day),"Ten days at most")
        // Review of Build 37: four weeks asked ten days and said nothing of the other eighteen. The note names the limit, here together with the days among the ten that Apple Weather had nothing for.
        let part="%@: only the %lld days of this period nearest to today were asked.",gaps=part+" No data for %@.",german=Locale(identifier:"de_DE")
        XCTAssertEqual(search.notes[.weather]?.key,gaps)
        XCTAssertEqual(String(format:SourceText.label(part,german),"Wetter",10),"Wetter: Von diesem Zeitraum wurden nur die 10 Tage abgefragt, die heute am nächsten liegen.")
        // A German short date ends in a period ("19. Nov."), so the days do not close the sentence.
        XCTAssertEqual(String(format:SourceText.label(gaps,german),"Wetter",10,"18. Nov. und 19. Nov."),"Wetter: Von diesem Zeitraum wurden nur die 10 Tage abgefragt, die heute am nächsten liegen. Für 18. Nov. und 19. Nov. gibt es keine Daten.")
        search.period = .any;await search.submit()
        let plain=await fixture.weatherDays,all=await fixture.placeRequests
        XCTAssertEqual(plain,[day(0),day(1),day(2)]);XCTAssertNil(search.notes[.weather],"Every day asked came");XCTAssertEqual(all,["Wetter Stuttgart"],"Without a period Places gets the search text as before")
        search.period = .next7;await search.search()
        XCTAssertEqual(search.hits[.weather]?.count,3);XCTAssertEqual(search.notes[.weather]?.key,tap,"Three days under seven: the other four were not asked, which is not the same as no weather")
        search.period = .tomorrow;await search.submit();search.period = .today;await search.search()
        XCTAssertEqual(search.hits[.weather]?.count,0);XCTAssertEqual(search.notes[.weather]?.key,tap,"Today was never asked, so the empty list does not stand alone")
        // A period behind us asks the ten days up to today. Counted from its start, four weeks hid the day that “Last 7 days” had just shown.
        search.period = .last7;await search.submit()
        let back=await fixture.weatherDays;XCTAssertEqual(back,(-7...0).map(day));XCTAssertEqual(search.hits[.weather]?.compactMap(\.date),[day(0)])
        search.period = .last28;await search.search()
        XCTAssertEqual(search.hits[.weather]?.compactMap(\.date),[day(0)],"Today lies in the last four weeks and stays");XCTAssertEqual(search.notes[.weather]?.key,tap)
        await search.submit()
        let recent=await fixture.weatherDays;XCTAssertEqual(recent,(-9...0).map(day),"The ten days up to today");XCTAssertEqual(search.notes[.weather]?.key,gaps)
    }
    // When Apple Weather refuses or the network is down, the list says so and keeps what the other sources found. Without the capability every real request ends like this.
    func testWeatherThatFailsSaysSoAndKeepsTheOtherHits() async {
        let fixture=fixture(),search=model(fixture),note="%@ could not be read. Try again in a moment."
        search.turn(.weather,on:true);search.turn(.places,on:true);search.text="Markt Wetter Offline";await search.submit()
        XCTAssertEqual(search.notes[.weather]?.key,note);XCTAssertEqual(search.hits[.weather]?.count,0);XCTAssertEqual(search.ranked.map(\.id),["place:I1A2B3C"],"The hits of the other sources stay");XCTAssertNil(search.notes[.places]);XCTAssertFalse(search.busy)
        XCTAssertEqual(String(format:SourceText.label(note,Locale(identifier:"de_DE")),"Wetter"),"Wetter ließ sich nicht lesen. Versuch es gleich noch einmal.")
        search.text="Wetter Stuttgart";await search.submit();XCTAssertNil(search.notes[.weather],"The next Search that succeeds takes the note away");XCTAssertEqual(search.hits[.weather]?.count,3)
    }
    // The second line of a day's row comes in the units of the device: Celsius where the region counts in it, Fahrenheit in the USA.
    func testTheRowOfADayInMetricAndUSUnits() {
        let day=SourceWeather(place:"Stuttgart",day:calendar.startOfDay(for:now),condition:"Cloudy",symbol:"cloud",low:Measurement(value:-0.4,unit:.celsius),high:Measurement(value:8,unit:.celsius),chance:0.4)
        func line(_ region: String) -> String { SourceText.plain(SourceText.weatherLine(day,Locale(identifier:region))) }
        XCTAssertEqual(line("de_DE"),"Cloudy · 0 °C bis 8 °C · Niederschlag 40 %","Whole degrees, and a little below zero reads 0, not -0")
        XCTAssertEqual(line("en_US"),"Cloudy · 31°F to 46°F · Precipitation 40%");XCTAssertEqual(line("en_GB"),"Cloudy · 0°C to 8°C · Precipitation 40%")
        let (title,subtitle)=SourcesSheet.describe(.weather(day))
        XCTAssertTrue(title.hasPrefix("Stuttgart, "),title);XCTAssertEqual(subtitle,SourceText.weatherLine(day,SourceText.locale),"The row and the preview show the same facts")
        XCTAssertEqual(SourceHit.weather(day).systemImage,"cloud","The symbol of the day is the picture of its row");XCTAssertEqual(SourceHit.contact(SourceContact(id:"a")).systemImage,"person.crop.circle")
        XCTAssertNil(SourceSearch.excerpt(.weather(day),text:"Wetter Stuttgart",fields:Set(SourceField.allCases)),"The row says all there is")
    }
    // Review of Build 37: the locale of the page had lost the region of the device. The app runs in English wherever the device is not German, so all those devices counted in Fahrenheit and wrote dates the American way.
    // The unit set under Temperature in Settings is no part of a device's identifier; the keyword "mu" stands in for it here.
    func testThePageTakesRegionAndTemperatureUnitFromTheDevice() {
        func page(_ device: String,_ language: String="en") -> Locale { SourceText.locale(language:language,device:Locale(identifier:device)) }
        func degrees(_ device: String,_ language: String="en") -> String { SourceText.plain(SourceText.degrees(Measurement(value:5,unit:.celsius),page(device,language))) }
        XCTAssertEqual(degrees("en_GB"),"5°C","English outside the USA counts in Celsius");XCTAssertEqual(degrees("fr_FR"),"5°C","and so does a device in a language the app answers in English")
        XCTAssertEqual(degrees("de_DE","de"),"5 °C");XCTAssertEqual(degrees("en_US"),"41°F");XCTAssertEqual(degrees("en_US","de"),"41 °F","German in the USA counts in Fahrenheit")
        XCTAssertEqual(degrees("en_US@mu=celsius"),"5°C","Celsius set by hand");XCTAssertEqual(degrees("de_DE@mu=fahrenhe","de"),"41 °F","Fahrenheit set by hand")
        let british=page("en_GB");XCTAssertEqual(british.region?.identifier,"GB");XCTAssertEqual(british.language.languageCode?.identifier,"en")
        // The dates of the lines on the page read the same locale, so they follow the region too.
        let call=SourceText.lines([.reminder(SourceReminder(id:"c",title:"Call",due:now,timed:true))],now:now,calendar:calendar,locale:british)
        XCTAssertTrue(call.contains("16 November") && call.hasSuffix("\u{2610} 10:30 Call"),"Day before month and the 24-hour clock: "+call)
    }
    // Return pressed twice on the same words sends two requests. The older one fails after the newer one answered; the list keeps the newer answer.
    func testAnOlderRequestForTheSameWordsDoesNotOverwriteTheNewerAnswer() async {
        let wikipedia=TwoAnswers(),search=model(wikipedia)
        search.turn(.wikipedia,on:true);search.text="Notizbuch"
        let first=Task { await search.submit() }
        while !(await wikipedia.waiting) { await Task.yield() }
        await search.submit()
        XCTAssertEqual(search.hits[.wikipedia]?.map(\.parts.title),["Notizbuch"])
        await wikipedia.release();await first.value
        XCTAssertEqual(search.hits[.wikipedia]?.map(\.parts.title),["Notizbuch"],"The failure of the older request is dropped")
        XCTAssertNil(search.notes[.wikipedia]);XCTAssertFalse(search.busy)
    }
    // One request, built in the language of the app; a plus in the words stays a plus.
    func testTheWikipediaRequest() {
        XCTAssertEqual(DeviceSources.wikipedia("C++ & Café",language:"de").absoluteString,
                       "https://de.wikipedia.org/w/api.php?action=query&format=json&formatversion=2&list=search&srsearch=C%2B%2B%20%26%20Caf%C3%A9&srlimit=10&srprop=snippet&generator=search&gsrsearch=C%2B%2B%20%26%20Caf%C3%A9&gsrlimit=10&prop=extracts%7Cdescription%7Cinfo&exintro=1&explaintext=1&exlimit=10&inprop=url")
        XCTAssertEqual(DeviceSources.wikipedia("notebook",language:"en").host,"en.wikipedia.org")
        // The search of Wikipedia takes 300 characters; a pasted paragraph is searched by its beginning instead of being refused.
        let sent=URLComponents(url:DeviceSources.wikipedia(String(repeating:"Notiz ",count:100),language:"de"),resolvingAgainstBaseURL:false)?.queryItems?.filter { $0.name.hasSuffix("srsearch") }.map { $0.value?.unicodeScalars.count }
        XCTAssertEqual(sent,[300,300])
        XCTAssertTrue(DeviceSources.agent.hasPrefix("MeetingBook/"),DeviceSources.agent);XCTAssertTrue(DeviceSources.agent.hasSuffix(" (https://apps.apple.com/app/id6828291716)"),"The App Store page and nothing of the person")
    }
    // Beside the address the request names the app, as Wikimedia asks, and the language of the wiki. No cookie is taken and nothing is kept between searches.
    func testTheWikipediaRequestNamesTheAppAndTheLanguageOfTheWikiOnly() throws {
        let request=DeviceSources.request("Notizbuch",language:"de"),version=try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        XCTAssertFalse(version.isEmpty);XCTAssertEqual(DeviceSources.agent,"MeetingBook/\(version) (https://apps.apple.com/app/id6828291716)")
        XCTAssertEqual(request.url,DeviceSources.wikipedia("Notizbuch",language:"de"))
        XCTAssertEqual(request.allHTTPHeaderFields,["User-Agent":DeviceSources.agent,"Accept-Language":"de"],"The language of the wiki, so URLSession does not add the device's list of languages")
        XCTAssertEqual(DeviceSources.request("notebook",language:"en").value(forHTTPHeaderField:"Accept-Language"),"en")
        XCTAssertFalse(request.httpShouldHandleCookies)
        let configuration=DeviceSources.session.configuration
        XCTAssertNil(configuration.httpCookieStorage);XCTAssertFalse(configuration.httpShouldSetCookies);XCTAssertNil(configuration.urlCache)
        // An ephemeral session keeps credentials in memory of its own; every other kind uses the shared store.
        XCTAssertFalse(configuration.urlCredentialStorage === URLCredentialStorage.shared,"The session is ephemeral")
    }
    func testAWikipediaAnswerBecomesArticlesInTheOrderOfTheSearch() throws {
        let intro="Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient. Bei manuell-systematischer Aufzeichnung von naturwissenschaftlichen Beobachtungen oder Messungen spricht man von Beobachtungsbuch oder Feldbuch. Historische Notizbücher werden auch als Kollektaneenbuch bezeichnet."
        XCTAssertEqual(try DeviceSources.articles(Data(FixtureSources.wikipediaAnswer.utf8)),[SourceArticle(title:"Notizbuch",description:"Buch zum Schreiben und Zeichnen",
            excerpt:"Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient. Bei manuell-systematischer",intro:intro,lead:intro,url:URL(string:"https://de.wikipedia.org/wiki/Notizbuch")!)])
        // Invented: Wikipedia lists the pages by their id; the order of the search is their index.
        let invented=#"{"query":{"search":[{"pageid":7,"title":"Kladde","snippet":"Eine <span class=\"searchmatch\">Kladde</span> &amp; ihr &quot;Entwurf&quot;"},{"pageid":3,"title":"Heft"}],"pages":[{"pageid":3,"index":2,"title":"Heft","fullurl":"https://de.wikipedia.org/wiki/Heft"},{"pageid":7,"index":1,"title":"Kladde","description":"Buch für Entwürfe","extract":"Erster Absatz.\nZweiter Absatz.","fullurl":"https://de.wikipedia.org/wiki/Kladde"},{"pageid":9,"index":3,"title":"Ohne Adresse"}]}}"#
        let articles=try DeviceSources.articles(Data(invented.utf8))
        XCTAssertEqual(articles.map(\.title),["Kladde","Heft"],"In the order of the search, and a page without an address is left out")
        XCTAssertEqual(articles[0].intro,"Erster Absatz.","The first paragraph only");XCTAssertEqual(articles[0].lead,"Erster Absatz.\nZweiter Absatz.","The opening section whole, for a summary");XCTAssertEqual(articles[0].excerpt,"Eine Kladde & ihr \"Entwurf\"");XCTAssertEqual(articles[1].intro,"");XCTAssertEqual(articles[1].excerpt,"")
        XCTAssertEqual(try DeviceSources.articles(Data(#"{"batchcomplete":true,"query":{"searchinfo":{"totalhits":0},"search":[]}}"#.utf8)),[],"No hits is no failure")
        XCTAssertThrowsError(try DeviceSources.articles(Data(#"{"error":{"code":"maxlag","info":"Waiting"}}"#.utf8)),"An error answer is a failure")
        XCTAssertThrowsError(try DeviceSources.articles(Data("<html></html>".utf8)))
    }
    func testTheSearchMarksAreStrippedFromTheLine() {
        XCTAssertEqual(DeviceSources.stripped("Siehe\u{00A0}auch: <span class=\"searchmatch\">Notizbuch</span> &amp;amp; &lt;b&gt; &#039;Heft&#039;\nund &quot;Kladde&quot;"),"Siehe auch: Notizbuch &amp; <b> 'Heft' und \"Kladde\"")
        XCTAssertEqual(DeviceSources.stripped(""),"")
    }
    func testEveryArticleOnThePageNamesItsSourceAndLicence() {
        let kladde=SourceArticle(title:"Kladde",description:"Buch für Entwürfe",excerpt:"Eine Kladde",intro:"Eine Kladde ist ein Heft\u{00A0}für Entwürfe.",url:URL(string:"https://de.wikipedia.org/wiki/Kladde")!)
        XCTAssertEqual(SourceText.lines([.article(kladde)],now:now,calendar:calendar,locale:Locale(identifier:"de_DE")),"Kladde\nEine Kladde ist ein Heft für Entwürfe.\nQuelle: Wikipedia, „Kladde“, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Kladde")
        let bare=SourceArticle(title:"Notebook",url:URL(string:"https://en.wikipedia.org/wiki/Notebook")!)
        XCTAssertEqual(SourceText.lines([.article(bare)],now:now,calendar:calendar,locale:Locale(identifier:"en_US")),"Notebook\nSource: Wikipedia, “Notebook”, CC BY-SA 4.0, https://en.wikipedia.org/wiki/Notebook","Without an intro the line of the licence still comes")
    }
    func testTheOpeningSectionIsKeptInWholeParagraphsWithinItsLimit() {
        XCTAssertEqual(DeviceSources.lead("Erster Absatz.\n\n  \nZweiter Absatz.\n"),"Erster Absatz.\nZweiter Absatz.","Empty lines between the paragraphs go")
        let long=String(repeating:"a",count:DeviceSources.leadLimit-10)
        XCTAssertEqual(DeviceSources.lead(long+"\nkurz\n"+String(repeating:"b",count:20)+"\nnoch"),long+"\nkurz","A paragraph that would cross the limit ends the section, and nothing after it comes")
        let huge=String(repeating:"c",count:DeviceSources.leadLimit+5)
        XCTAssertEqual(DeviceSources.lead(huge+"\nzwei"),huge,"The first paragraph comes whole, however long");XCTAssertEqual(DeviceSources.lead(""),"")
    }
    func testAnArticleChangedInThePreviewLandsAsItStandsThereAndSaysSo() {
        let german=Locale(identifier:"de_DE"),address="https://de.wikipedia.org/wiki/Kladde"
        let kladde=SourceArticle(title:"Kladde",intro:"Eine Kladde ist ein Heft für Entwürfe.",lead:"Eine Kladde ist ein Heft für Entwürfe.\nSie ist oft kariert.",url:URL(string:address)!),hit=SourceHit.article(kladde)
        func page(_ edit: String?) -> String { SourceText.lines([hit],edits:edit.map { [hit.id:$0] } ?? [:],now:now,calendar:calendar,locale:german) }
        XCTAssertEqual(page("Heft für Entwürfe.\n\n\u{2022} oft kariert\u{2028}"),"Kladde\nHeft für Entwürfe.\n\u{2022} oft kariert\nQuelle: Wikipedia, „Kladde“, bearbeitet, CC BY-SA 4.0, "+address,"Line by line, and the licence line says the text was changed")
        XCTAssertEqual(page(kladde.lead),"Kladde\nEine Kladde ist ein Heft für Entwürfe.\nSie ist oft kariert.\nQuelle: Wikipedia, „Kladde“, CC BY-SA 4.0, "+address,"The opening section whole is still Wikipedia's text")
        XCTAssertEqual(page(nil),"Kladde\nEine Kladde ist ein Heft für Entwürfe.\nQuelle: Wikipedia, „Kladde“, CC BY-SA 4.0, "+address)
        XCTAssertEqual(page(" \n"),page(nil),"An edit emptied again is no edit");XCTAssertEqual(page("Eine Kladde ist ein Heft\u{00A0}für Entwürfe."),page(nil),"A space of another kind is no change")
        XCTAssertEqual(SourceText.lines([hit],edits:["wikipedia:https://de.wikipedia.org/wiki/Heft":"x"],now:now,calendar:calendar,locale:german),page(nil),"The edit of another article stays with that one")
        XCTAssertEqual(SourceText.licence(kladde,Locale(identifier:"en_US"),edited:true),"Source: Wikipedia, “Kladde”, edited, CC BY-SA 4.0, "+address)
    }
    // Writing Tools get the whole opening section to shorten. Shown is not stored: closed without a result, the page keeps the first paragraph and the question before an insert comes again.
    @MainActor func testTheOpeningSectionLentToWritingToolsIsStoredOnlyOnceItChanges() {
        let text=ArticleText(),whole="Erster Absatz.\nZweiter Absatz."
        var stored: [String]=[],shown: [Bool]=[];text.changed={ stored.append($0) };text.lending={ shown.append($0) }
        text.set("Erster Absatz.");text.lend(whole)
        XCTAssertEqual(text.view.text,whole);XCTAssertTrue(stored.isEmpty,"Shown for the tools, not stored");XCTAssertEqual(shown.last,true)
        text.textViewWritingToolsDidEnd(text.view);XCTAssertEqual(stored,["Erster Absatz."],"A panel closed without a result, or a rewrite given up halfway");XCTAssertEqual(shown.last,true)
        text.view.text="Kurz.";text.textViewWritingToolsDidEnd(text.view);XCTAssertEqual(stored.last,"Kurz.");XCTAssertEqual(shown.last,false)
        text.view.text=whole;text.textViewDidChange(text.view);XCTAssertEqual(stored.last,"Erster Absatz.","Back at the lent section is back at what stood there before")
        text.set("Erster Absatz.");text.view.text=whole;text.textViewDidChange(text.view);XCTAssertEqual(stored.last,whole,"Typed by hand after a reset, the same words are the person's own")
        text.lend(whole);XCTAssertEqual(shown.last,false,"What already stands there is not lent")
    }
    // With "Summarize articles" on, an insert first asks Private Cloud Compute, here a fake, for every chosen article its preview left untouched.
    func testAnInsertSummarizesTheArticlesStillAsWikipediaWroteThem() async throws {
        let fixture=fixture(),search=model(fixture)
        search.turn(.wikipedia,on:true);await search.refresh();search.text="Notizbuch";await search.submit()
        let hit=try XCTUnwrap(search.hits[.wikipedia]?.first);search.toggle(hit)
        XCTAssertTrue(search.canSummarize);XCTAssertFalse(search.summarizes,"Off until it is turned on")
        try await search.summarize(search.selection)
        var sent=await fixture.summaryRequests;XCTAssertEqual(sent,[],"Nothing is sent while the switch is off");XCTAssertFalse(search.changed(hit))
        search.summarize(on:true);try await search.summarize(search.selection)
        sent=await fixture.summaryRequests;XCTAssertEqual(sent.count,1);XCTAssertEqual(sent.first?.hasPrefix("Ein Notizbuch ist ein Buch"),true,"The opening section goes out and nothing else");XCTAssertTrue(search.changed(hit))
        XCTAssertEqual(SourceText.lines(search.selection,edits:search.edits,now:now,calendar:calendar,locale:Locale(identifier:"de_DE")),
                       "Notizbuch\nKurz: Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten, das der Sammlung von Einfällen, Bemerkungen und Notizen aller Art dient.\nQuelle: Wikipedia, „Notizbuch“, bearbeitet, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Notizbuch")
        try await search.summarize(search.selection)
        sent=await fixture.summaryRequests;XCTAssertEqual(sent.count,1,"A text already changed, by a summary or by hand, is not sent again")
        search.turn(.wikipedia,on:false);XCTAssertFalse(search.summarizes,"Without Wikipedia there is nothing to summarize")
    }
    func testASummaryThatDoesNotComeBackLeavesTheArticleAsItWasAndSaysWhy() async throws {
        let fixture=fixture(),search=model(fixture)
        search.turn(.wikipedia,on:true);await search.refresh();search.summarize(on:true);search.text="Notizbuch";await search.submit()
        let hit=try XCTUnwrap(search.hits[.wikipedia]?.first);search.toggle(hit);await fixture.failSummaries(SourceSummaryUnavailable(.limit(nil)))
        do { try await search.summarize(search.selection);XCTFail("the limit went unnoticed") } catch let failure as SourceSummaryUnavailable {
            XCTAssertEqual(failure.reason,.limit(nil));XCTAssertEqual(failure.errorDescription?.isEmpty,false,"The sheet shows why")
            XCTAssertEqual(failure.article,SourcesSheet.describe(hit).0,"Of several articles the sheet names the one it stopped at")
        }
        XCTAssertFalse(search.changed(hit));XCTAssertNil(search.edits[hit.id],"The article can still go on the page as it is")
    }
    // A cancellation nobody asked for is the service's own. Passed on as one, the sheet would take it for Cancel and close without a word.
    func testACancellationOfTheServiceSaysItIsNotAvailable() async throws {
        let fixture=fixture(),search=await summarizing(fixture);await fixture.failSummaries(CancellationError())
        do { try await search.summarize([article("Heft")]);XCTFail("the failure went unnoticed") } catch { XCTAssertEqual(error as? SourceSummaryUnavailable,SourceSummaryUnavailable(.service),"\(error)") }
    }
    // A session throws errors of its own beside those of Private Cloud Compute. A limit, a timeout or a language says nothing against the article and must not read as a summary it did not get.
    func testTheErrorsOfASessionSayWhatWentWrong() throws {
        guard #available(iOS 27,*) else { throw XCTSkip("The errors of a session come with iOS 27") }
        let free=Date(timeIntervalSince1970:1_800_000_000)
        XCTAssertEqual(DeviceSources.reason(LanguageModelError.rateLimited(.init(resetDate:free,debugDescription:""))),.limit(free))
        XCTAssertEqual(DeviceSources.reason(LanguageModelError.timeout(.init(debugDescription:""))),.network)
        XCTAssertEqual(DeviceSources.reason(LanguageModelError.unsupportedLanguageOrLocale(.init(languageCode:"de",debugDescription:""))),.language)
        XCTAssertEqual(DeviceSources.reason(LanguageModelError.refusal(.init(explanation:"",debugDescription:""))),.refused)
        XCTAssertEqual(DeviceSources.reason(PrivateCloudComputeLanguageModel.Error.quotaLimitReached(.init(resetDate:free,debugDescription:""))),.limit(free))
        XCTAssertEqual(DeviceSources.reason(SourceSummaryUnavailable(.language)),.language)
        // The errors sessions threw before iOS 27, deprecated there but still in its SDK.
        XCTAssertEqual(DeviceSources.reason(LanguageModelSession.GenerationError.rateLimited(.init(debugDescription:""))),.limit(nil))
        XCTAssertEqual(DeviceSources.reason(LanguageModelSession.GenerationError.concurrentRequests(.init(debugDescription:""))),.limit(nil))
        XCTAssertEqual(DeviceSources.reason(LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(.init(debugDescription:""))),.language)
        XCTAssertEqual(DeviceSources.reason(LanguageModelSession.GenerationError.guardrailViolation(.init(debugDescription:""))),.refused)
    }
    private func article(_ title: String) -> SourceHit { .article(SourceArticle(title:title,intro:"\(title) ist ein Artikel. Er hat zwei Sätze.",url:URL(string:"https://de.wikipedia.org/wiki/\(title)")!)) }
    /// A search with Wikipedia and the summaries on, as after both disclosures.
    private func summarizing(_ fixture: FixtureSources) async -> SourceSearch { let search=model(fixture);search.turn(.wikipedia,on:true);await search.refresh();search.summarize(on:true);return search }
    // Review of Build 37: the switch was read once, before the first article. Turned off while the first summary was on its way, the other articles still went out.
    func testTurningTheSwitchOffDuringAnInsertSendsNoFurtherArticle() async throws {
        let fixture=fixture(),search=await summarizing(fixture),hits=["Heft","Kladde","Block"].map { article($0) }
        await fixture.hold(.wikipedia)
        let insert=Task { try await search.summarize(hits) }
        while !(await fixture.waiting) { await Task.yield() }
        search.summarize(on:false);await fixture.release();try await insert.value
        let sent=await fixture.summaryRequests;XCTAssertEqual(sent.count,1,"Only the article already on its way went out")
        XCTAssertTrue(search.edits.isEmpty,"and its summary does not land with the switch off")
        search.summarize(on:true);try await search.summarize(hits)
        let all=await fixture.summaryRequests;XCTAssertEqual(all.count,4,"Back on, each of the three goes out");XCTAssertEqual(search.edits.count,3)
    }
    // Review of Build 37: the text was looked at before the request only. A word corrected in the preview while the summary was on its way was replaced by it.
    func testWhatIsTypedWhileASummaryIsOnItsWayIsNotReplaced() async throws {
        let fixture=fixture(),search=await summarizing(fixture),hit=article("Heft")
        await fixture.hold(.wikipedia)
        let insert=Task { try await search.summarize([hit]) }
        while !(await fixture.waiting) { await Task.yield() }
        search.edits[hit.id]="Ein Heft, von Hand gekürzt.";await fixture.release();try await insert.value
        XCTAssertEqual(search.edits[hit.id],"Ein Heft, von Hand gekürzt.","What the person typed goes on the page, and the summary that came for the older text is dropped")
    }
    /// Waits until the summaries of an insert are no longer fetched, ten seconds at most: a wait that does not end fails its test, it does not hang it.
    private func settled(_ search: SourceSearch) async throws {
        let deadline=ContinuousClock.now.advanced(by:.seconds(10))
        while search.summary != nil,ContinuousClock.now<deadline { try await Task.sleep(for:.milliseconds(20)) }
    }
    // Review of Build 37: while the summaries were fetched the sheet was locked and nothing could give them up. Cancel ends the wait at once, whatever the request makes of being cancelled.
    func testASummaryOnItsWayCanBeGivenUp() async throws {
        let fixture=fixture(),search=await summarizing(fixture),hits=["Heft","Kladde"].map { article($0) }
        await fixture.hold(.wikipedia)
        let insert=Task { try await search.summarize(hits) }
        while !(await fixture.waiting) { await Task.yield() }
        XCTAssertNotNil(search.summary,"Cancel has something to stop")
        search.stopLoading();try await settled(search)
        XCTAssertNil(search.summary,"The wait ended while the answer was still held back")
        await fixture.release()
        do { try await insert.value;XCTFail("a summary given up went on") } catch { XCTAssertTrue(error is CancellationError,"\(error)") }
        let sent=await fixture.summaryRequests;XCTAssertEqual(sent.count,1,"The second article does not go out after Cancel");XCTAssertTrue(search.edits.isEmpty,"and the answer that came too late lands nowhere")
    }
    // Review of Build 37: a summary that answered after the sheet was closed from outside ended as a cancelled insert, which the sheet answers with a reset of its own. By then that reset emptied the draft of the next sheet.
    func testAResetWhileASummaryIsOnItsWayLeavesTheNextDraftAlone() async throws {
        let fixture=fixture(),search=await summarizing(fixture),old=article("Heft"),new=article("Kladde")
        await fixture.hold(.wikipedia);search.selection=[old]
        let insert=Task { try await search.summarize([old]) }
        while !(await fixture.waiting) { await Task.yield() }
        // The cover closes over the sheet, and the next sheet is filled before the old request has answered.
        search.reset();search.selection=[new];search.edits[new.id]="Von Hand."
        try await settled(search);XCTAssertNil(search.summary,"A reset gives the summary up")
        await fixture.release()
        do { try await insert.value;XCTFail("the insert outlived the reset of its draft") } catch { XCTAssertTrue(error is SourceDraftGone,"Not as cancelled, or the old sheet would reset the search again: \(error)") }
        XCTAssertEqual(search.selection,[new]);XCTAssertEqual(search.edits,[new.id:"Von Hand."],"Nothing of the old insert reaches the next draft")
    }
    // A test build is unsigned and has no entitlement for Private Cloud Compute: there the device answers no without touching the type. The release build asks the model, and only a device shows what it answers.
    func testInATestBuildTheDeviceSummarizesNothing() async {
        let can=await DeviceSources().summarizes();XCTAssertFalse(can,"Private Cloud Compute is not asked, not even whether it is there")
    }
    func testThePictureOfWritingToolsIsOneTheSystemHas() { XCTAssertNotNil(UIImage(systemName:"apple.writing.tools"),"The button in the preview of an article would show no picture") }
    func testTheAddressOfAnArticleShowsItsLettersAndStillLeadsThere() throws {
        // What Wikipedia hands out, and what the page shows of it.
        let pairs=[("https://de.wikipedia.org/wiki/Baden-W%C3%BCrttemberg","https://de.wikipedia.org/wiki/Baden-Württemberg"),
                   ("https://ja.wikipedia.org/wiki/%E6%9D%B1%E4%BA%AC%E9%83%BD","https://ja.wikipedia.org/wiki/東京都"),
                   ("https://de.wikipedia.org/wiki/Erster_Weltkrieg_%E2%80%93_Ostfront","https://de.wikipedia.org/wiki/Erster_Weltkrieg_%E2%80%93_Ostfront"),
                   ("https://de.wikipedia.org/wiki/Quo_vadis%3F","https://de.wikipedia.org/wiki/Quo_vadis%3F"),
                   ("https://de.wikipedia.org/wiki/100_%25","https://de.wikipedia.org/wiki/100_%25"),
                   ("https://de.wikipedia.org/wiki/C%2B%2B","https://de.wikipedia.org/wiki/C++"),
                   ("https://en.wikipedia.org/wiki/Notebook_(laptop)","https://en.wikipedia.org/wiki/Notebook_(laptop)"),
                   ("https://en.wikipedia.org/w/index.php?title=Notebook&oldid=1","https://en.wikipedia.org/w/index.php?title=Notebook&oldid=1")]
        for (given,shown) in pairs {
            let url=try XCTUnwrap(URL(string:given)),text=SourceText.address(url)
            XCTAssertEqual(text,shown)
            // Typed or tapped, the text must open the same article.
            let back=try XCTUnwrap(URL(string:text),text)
            XCTAssertEqual(back.host(),url.host(),text);XCTAssertEqual(back.path(percentEncoded:false),url.path(percentEncoded:false),text);XCTAssertEqual(back.query(),url.query(),text)
        }
    }
    func testUsageDescriptionsInBothLanguages() throws {
        for key in ["NSCalendarsFullAccessUsageDescription","NSRemindersFullAccessUsageDescription","NSContactsUsageDescription","NSPhotoLibraryUsageDescription"] {
            // The plain dictionary: object(forInfoDictionaryKey:) answers in the language the simulator runs in.
            let english=try XCTUnwrap(Bundle.main.infoDictionary?[key] as? String)
            XCTAssertTrue(english.contains("never changes"),key);XCTAssertFalse(english.contains("leaves"),key)
            let german=try XCTUnwrap(Bundle.main.path(forResource:"de",ofType:"lproj").flatMap(Bundle.init(path:))).localizedString(forKey:key,value:nil,table:"InfoPlist")
            XCTAssertTrue(german.contains("ändert die App nie"),key)
            // A planner fills itself from the calendar and the reminders, and the system question may first come from there. Contacts and photos fill nothing.
            let fills=["NSCalendarsFullAccessUsageDescription","NSRemindersFullAccessUsageDescription"].contains(key)
            XCTAssertEqual(english.contains("planner"),fills,key);XCTAssertEqual(german.contains("Planer"),fills,key)
            // A filter changed after a search reads the source again without a tap, so nothing may promise a tap.
            XCTAssertFalse(english.contains("only when"),key);XCTAssertFalse(german.contains("nur, wenn"),key)
        }
        XCTAssertTrue(String(SourcesPage.privacy.key).contains("planner"),"Settings say the calendar is read for a planner too")
        let german=try XCTUnwrap(Bundle.main.path(forResource:"de",ofType:"lproj").flatMap(Bundle.init(path:))).localizedString(forKey:String(SourcesPage.privacy.key),value:nil,table:nil)
        XCTAssertTrue(german.contains("Planer"),german)
        XCTAssertEqual(Bundle.main.infoDictionary?["PHPhotoLibraryPreventAutomaticLimitedAccessAlert"] as? Bool,true,"With selected photos only, iOS puts no alert of its own over the sheet; the sheet says what is searched")
    }
}

extension SourcesTests {
    private func editor(_ contents: [PageContent],mode: EditorSession.Mode = .reading,store given: NotebookStore? = nil) async throws -> (EditorSession,PageCanvasController) {
        let store: NotebookStore
        if let given { store=given } else { store=try await NotebookStore.open(root:FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }
        let note=try await store.createNote(title:"Sources",contents:contents),session=EditorSession(store:store,snapshot:note)
        try await session.setMode(mode)
        let controller=PageCanvasController(session:session);controller.loadViewIfNeeded()
        return (session,controller)
    }
    private func planner(_ id: String) throws -> PageContent {
        var configuration=TemplateConfiguration();configuration.count=1
        var content=PageContent();content.version=2;content.template=try TemplateCatalog.builtIn().instantiate(id:id,configuration:configuration)[0];return content
    }
    private func written(_ text: String) -> PageContent {
        var content=PageContent();let region=content.template.writingRegions[0]
        var block=TextBlock(text:text,frame:region.frame);block.writingRegionID=region.id;block.baselineIndex=0
        content.textBlocks=[block];content.prepareForEditing();return content
    }
    func testInsertOnAnEmptyLinedPageKeepsTheMode() async throws {
        let (session,controller)=try await editor([PageContent()])
        let text=SourceText.lines(await dayHits(fixture()),now:now,calendar:calendar,locale:Locale(identifier:"en_US"))
        let page=try await controller.insertLines(text)
        XCTAssertEqual(page,session.activePageID);XCTAssertEqual(session.mode,.reading,"Inserting does not switch to typing")
        let block=try XCTUnwrap(session.activeContent.textBlocks.first),region=session.activeContent.template.writingRegions[0]
        XCTAssertEqual(session.activeContent.textBlocks.count,1);XCTAssertEqual(block.text,text);XCTAssertEqual(block.baselineIndex,0);XCTAssertEqual(block.frame.y,region.frame.y,accuracy:0.01)
        let styles=block.text.components(separatedBy:"\n").map { TextParagraph.of($0).style }
        XCTAssertEqual(Array(styles.prefix(3)),[.title,.checklist,.title]);XCTAssertTrue(styles.contains(.bullet))
        XCTAssertEqual(session.saveState,.saved)
        try await session.undo();XCTAssertTrue(session.activeContent.textBlocks.isEmpty,"One undo step takes it all back")
    }
    func testAFailedInsertLeavesTheDraftAsItWas() async throws {
        let (session,controller)=try await editor([written("Alpha")])
        // Another device saved the page meanwhile, so the save of the insertion fails.
        let current=try await session.store.openPage(id:session.activePageID)
        var foreign=current.content;foreign.textBlocks[0].text="Other device"
        _ = try await session.store.commit(PageEditTransaction(pageID:current.id,expectedRevisionID:current.currentRevisionID,content:foreign))
        do { try await controller.insertLines("\u{2610} Send");XCTFail("saved over the other edit") } catch {}
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha"],"nothing of the insertion stays to be saved later or inserted twice")
    }
    func testInsertFollowsTheCaretLineWithoutSplittingIt() async throws {
        let (session,controller)=try await editor([written("Alpha beta\nGamma")],mode:.typing)
        let id=session.activeContent.textBlocks[0].id
        session.selectedElementID=id;session.textSelection = .init(pageID:session.activePageID,blockID:id,range:NSRange(location:2,length:3))
        try await controller.insertLines("\u{2022} 9:00 AM Review\n\u{2610} Send")
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha beta\n\u{2022} 9:00 AM Review\n\u{2610} Send\nGamma"],"After the line with the caret; the selection is not replaced")
        XCTAssertEqual(session.mode,.typing);XCTAssertEqual(session.textSelection?.range.location,("Alpha beta\n\u{2022} 9:00 AM Review\n\u{2610} Send" as NSString).length,"The caret goes on behind the insertion")
        try await session.undo();XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha beta\nGamma"])
    }
    func testWithoutACaretTheTextStartsBelowWhatIsWritten() async throws {
        let (session,controller)=try await editor([written("one\ntwo\nthree\nfour")],mode:.typing)
        try await controller.insertLines("\u{2610} Send")
        let blocks=session.activeContent.textBlocks;XCTAssertEqual(blocks.count,2)
        XCTAssertEqual(blocks[1].baselineIndex,4,"The fifth line is the first free one");XCTAssertEqual(blocks[1].text,"\u{2610} Send")
        XCTAssertLessThanOrEqual(blocks[0].frame.y+blocks[0].frame.height,blocks[1].frame.y+0.01,"The block above ends where the new one begins")
        XCTAssertNil(session.textSelection,"Without a caret before, none is made and the keyboard stays down")
    }
    func testTheTextGoesBelowTheDateLineAndLeavesItADate() async throws {
        let (session,controller)=try await editor([PageContent()])
        try await session.insertDate(Date.now.formatted(date:.long,time:.omitted))
        try await controller.insertLines("\u{2610} Send")
        let blocks=session.activeContent.textBlocks;XCTAssertEqual(blocks.map(\.baselineIndex),[0,1],"The date keeps the first line, the text takes the next")
        XCTAssertNotNil(session.undated(session.activeContent),"Remove date still finds its line")
    }
    func testOverflowOnPlainPaperContinuesAndOneUndoTakesItBack() async throws {
        let full=written((1...20).map { "line \($0)" }.joined(separator:"\n"))
        let (session,controller)=try await editor([full])
        let before=session.snapshot.pages.count
        try await controller.insertLines((1...40).map { "\u{2022} item \($0)" }.joined(separator:"\n"))
        XCTAssertGreaterThan(session.snapshot.pages.count,before);XCTAssertTrue(session.snapshot.pages.allSatisfy { $0.content.template.definitionID == "meetingbook.lined" })
        XCTAssertEqual(session.snapshot.pages.flatMap(\.content.textBlocks).map(\.text).joined().components(separatedBy:"item").count,41,"Every line arrived")
        try await session.undo()
        XCTAssertEqual(session.snapshot.pages.count,before);XCTAssertEqual(session.activeContent.textBlocks.map(\.text),full.textBlocks.map(\.text))
    }
    func testAHeadingOnTheLastFreeLineLosesItsMark() async throws {
        let region=PageContent().template.writingRegions[0]
        let (session,controller)=try await editor([written((1..<region.baselines.count).map { "line \($0)" }.joined(separator:"\n"))])
        try await controller.insertLines("\u{2060}Monday, November 16")
        let added=try XCTUnwrap(session.snapshot.pages[0].content.textBlocks.last)
        XCTAssertEqual(added.baselineIndex,region.baselines.count-1);XCTAssertTrue(added.text.hasPrefix("Monday"),"One row left cannot hold a heading")
        XCTAssertEqual(session.saveState,.saved,"The page stays savable")
    }
    // Feedback on Build 29 from the Duo: of several entries chosen only one reached the page. Below the notes there was room for the heading and one entry, and the rest went unseen to the next page.
    func testEntriesThatDoNotFitBelowTheNotesGoTogetherOnTheNextPage() async throws {
        let region=PageContent().template.writingRegions[0],full=written((1...(region.baselines.count-3)).map { "line \($0)" }.joined(separator:"\n"))
        let (session,controller)=try await editor([full])
        let text="\u{2060}Saturday, November 21\n\u{2022} All day: Trade fair\n\u{2022} 9:00 AM Project review\n\u{2610} 2:00 PM Send the agenda"
        let shown=try await controller.insertLines(text)
        XCTAssertEqual(session.snapshot.pages.count,2);XCTAssertEqual(session.snapshot.pages[0].content.textBlocks.map(\.text),full.textBlocks.map(\.text),"The notes stay as they were")
        XCTAssertEqual(session.snapshot.pages[1].content.textBlocks.map(\.text),[text],"Every entry is on the new page")
        XCTAssertEqual(shown,session.snapshot.pages[1].id);XCTAssertEqual(session.activePageID,shown,"and that page is shown")
        try await session.undo();XCTAssertEqual(session.snapshot.pages.count,1,"One undo takes it back")
    }
    func testWithTheCaretInFullNotesTheEntriesGoTogetherOnTheNextPage() async throws {
        let region=PageContent().template.writingRegions[0],full=written((1...(region.baselines.count-3)).map { "line \($0)" }.joined(separator:"\n"))
        let (session,controller)=try await editor([full],mode:.typing)
        let id=session.activeContent.textBlocks[0].id,end=(full.textBlocks[0].text as NSString).length
        session.selectedElementID=id;session.textSelection = .init(pageID:session.activePageID,blockID:id,range:NSRange(location:end,length:0))
        let text="\u{2060}Saturday, November 21\n\u{2022} All day: Trade fair\n\u{2022} 9:00 AM Project review\n\u{2610} 2:00 PM Send the agenda"
        let shown=try await controller.insertLines(text)
        XCTAssertEqual(session.snapshot.pages[0].content.textBlocks.map(\.text),full.textBlocks.map(\.text),"The notes stay as they were")
        XCTAssertEqual(session.snapshot.pages.count,2);XCTAssertEqual(session.snapshot.pages[1].content.textBlocks.map(\.text),[text],"Every entry is on the new page")
        XCTAssertEqual(session.activePageID,shown);XCTAssertEqual(shown,session.snapshot.pages[1].id);XCTAssertEqual(session.saveState,.saved)
    }
    func testARegionWithOneRowNeverGetsAHeading() async throws {
        let (session,controller)=try await editor([try planner("planner.day_1")])
        let goal=try XCTUnwrap(session.activeContent.template.writingRegions.first { $0.baselines.count == 1 })
        session.activeRegionID=goal.id
        try await controller.insertLines("\u{2060}Monday")
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Monday"]);XCTAssertEqual(session.activeContent.textBlocks.first?.writingRegionID,goal.id)
        XCTAssertEqual(session.snapshot.pages.count,1);XCTAssertEqual(session.saveState,.saved)
    }
    func testAFullPlannerIsNeverCopiedAndTheTextGetsALinedPage() async throws {
        let week=try planner("planner.week_1"),(session,controller)=try await editor([week])
        let plannerID=session.activePageID,text=(1...20).map { "\u{2022} 9:00 Meeting \($0)" }.joined(separator:"\n")
        let shown=try await controller.insertLines(text)
        XCTAssertEqual(session.snapshot.pages.count,2,"One lined page holds it");XCTAssertEqual(session.snapshot.pages[0].content,week,"The planner page is untouched")
        XCTAssertEqual(session.snapshot.pages[1].content.template.definitionID,"meetingbook.lined");XCTAssertEqual(session.snapshot.pages[1].content.textBlocks.map(\.text),[text])
        XCTAssertEqual(shown,session.snapshot.pages[1].id);XCTAssertEqual(session.activePageID,shown,"The new page is shown")
        try await session.undo();XCTAssertEqual(session.snapshot.note.pageIDs,[plannerID])
        // A page without a single writing line takes no text; the text gets its own page there too.
        let (yearSession,yearController)=try await editor([try planner("planner.year")])
        try await yearController.insertLines("\u{2610} Send")
        XCTAssertEqual(yearSession.snapshot.pages.map(\.content.template.definitionID),["planner.year","meetingbook.lined"])
    }
    // On the page a day of weather is one line, and after the days of one insert stands one line with Apple's mark and the address of its other data sources.
    func testDaysOfWeatherOnThePageShareOneSourceLine() async throws {
        let today=calendar.startOfDay(for:now),legal="https://weatherkit.apple.com/legal-attribution.html"
        func day(_ offset: Int,_ condition: String,_ low: Double,_ high: Double,_ chance: Double) -> SourceWeather {
            SourceWeather(place:"Stuttgart",day:calendar.date(byAdding:.day,value:offset,to:today)!,condition:condition,symbol:"cloud",low:Measurement(value:low,unit:.celsius),high:Measurement(value:high,unit:.celsius),chance:chance)
        }
        let monday=day(0,"Bewölkt",3,8,0.4),tuesday=day(1,"Regen",5,9,0.8),anna=SourceHit.contact(SourceContact(id:"a",name:"Anna Berg"))
        let days="Wetter Stuttgart, Montag, 16. November 2026: Bewölkt, 3 °C bis 8 °C, Niederschlagswahrscheinlichkeit 40 %\nWetter Stuttgart, Dienstag, 17. November 2026: Regen, 5 °C bis 9 °C, Niederschlagswahrscheinlichkeit 80 %\nQuelle: \u{F8FF} Weather, \(legal)"
        XCTAssertEqual(SourceText.lines([.weather(monday),anna,.weather(tuesday)],now:now,calendar:calendar,locale:Locale(identifier:"de_DE")),"Anna Berg\n\n"+days,"One source line for the insert, not one per day")
        XCTAssertEqual(SourceText.lines([.weather(monday)],now:now,calendar:calendar,locale:Locale(identifier:"en_US")),"Weather Stuttgart, Monday, November 16, 2026: Bewölkt, 37°F to 46°F, chance of precipitation 40%\nSource: \u{F8FF} Weather, \(legal)")
        var handed=tuesday;handed.legal=URL(string:"https://example.com/weather-legal")!
        XCTAssertTrue(SourceText.lines([.weather(handed)],now:now,calendar:calendar,locale:Locale(identifier:"en_US")).hasSuffix("\nSource: \u{F8FF} Weather, https://example.com/weather-legal"),"The address the service handed out with its answer")
        // The page keeps the line whole, Apple's logo with it, and one undo takes it back.
        let (session,controller)=try await editor([PageContent()])
        try await controller.insertLines(days)
        XCTAssertEqual(session.snapshot.pages.flatMap(\.content.textBlocks).map(\.text).joined(separator:"\n"),days);XCTAssertEqual(session.saveState,.saved)
        try await session.undo();XCTAssertTrue(session.activeContent.textBlocks.isEmpty)
    }
    // An intro of a Wikipedia article runs to some 2000 letters in one paragraph.
    func testALongArticleBelowNotesArrivesWholeAndOneUndoTakesItBack() async throws {
        let region=PageContent().template.writingRegions[0],full=written((1...(region.baselines.count-3)).map { "line \($0)" }.joined(separator:"\n"))
        let (session,controller)=try await editor([full])
        let intro=String(repeating:"Ein Notizbuch ist ein Buch mit unbeschriebenen Seiten. ",count:40).trimmingCharacters(in:.whitespaces)
        let text=SourceText.lines([.article(SourceArticle(title:"Notizbuch",intro:intro,url:URL(string:"https://de.wikipedia.org/wiki/Notizbuch")!))],now:now,calendar:calendar,locale:Locale(identifier:"de_DE"))
        try await controller.insertLines(text)
        let page=session.snapshot.pages.flatMap(\.content.textBlocks).map(\.text).joined(separator:"\n")
        // A paragraph longer than a page goes on over the next ones, broken where a line breaks.
        XCTAssertTrue(page.filter { !$0.isWhitespace }.contains(intro.filter { !$0.isWhitespace }),"\(page.count) of \(intro.count): \(page)");XCTAssertTrue(page.contains("Quelle: Wikipedia, „Notizbuch“, CC BY-SA 4.0, https://de.wikipedia.org/wiki/Notizbuch"),page)
        XCTAssertEqual(session.saveState,.saved)
        try await session.undo()
        XCTAssertEqual(session.snapshot.pages.count,1);XCTAssertEqual(session.activeContent.textBlocks.map(\.text),full.textBlocks.map(\.text),"One undo takes it back")
    }
    func testPicturesAndTextInsertedTogetherAreOneUndoStep() async throws {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let png=UIGraphicsImageRenderer(size:CGSize(width:200,height:300),format:format).image { UIColor.systemTeal.setFill();$0.fill(CGRect(x:0,y:0,width:200,height:300)) }.pngData()!
        let (session,controller)=try await editor([written("Alpha")])
        try await session.oneUndoStep { for offset in 0..<2 { try await session.importImage(png,offset:offset) };try await controller.insertLines("\u{2610} Send") }
        XCTAssertEqual(session.activeContent.images.count,2);XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha","\u{2610} Send"])
        try await session.undo()
        XCTAssertTrue(session.activeContent.images.isEmpty,"One undo takes the pictures");XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha"],"and the text back")
        try await session.redo()
        XCTAssertEqual(session.activeContent.images.count,2);XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha","\u{2610} Send"])
        try await session.importImage(png);try await session.undo()
        XCTAssertEqual(session.activeContent.images.count,2,"After it, each step is its own again")
    }
    // Cancel while a photo loads gives the whole insert up: what had landed goes, no redo brings it back, and undo still takes the step before.
    func testAnInsertGivenUpLeavesThePageAsItWas() async throws {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let png=UIGraphicsImageRenderer(size:CGSize(width:200,height:300),format:format).image { UIColor.systemTeal.setFill();$0.fill(CGRect(x:0,y:0,width:200,height:300)) }.pngData()!
        let (session,controller)=try await editor([written("Alpha")])
        try await controller.insertLines("\u{2610} Before")
        do { try await session.oneUndoStep { try await session.importImage(png);try await session.importImage(png,offset:1);throw CancellationError() };XCTFail("given up") } catch is CancellationError {}
        XCTAssertTrue(session.activeContent.images.isEmpty,"Both pictures that had landed are gone");XCTAssertFalse(session.canRedo,"and no redo brings them back")
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha","\u{2610} Before"])
        // Given up before anything landed, there is nothing to take back.
        do { try await session.oneUndoStep { throw CancellationError() };XCTFail("given up") } catch is CancellationError {}
        XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha","\u{2610} Before"],"The step before the insert stays")
        try await session.undo();XCTAssertEqual(session.activeContent.textBlocks.map(\.text),["Alpha"],"and is still the one undo takes")
    }
    func testTheTextStartsBelowPicturesAndInk() async throws {
        let format=UIGraphicsImageRendererFormat();format.scale=1
        let png=UIGraphicsImageRenderer(size:CGSize(width:200,height:300),format:format).image { UIColor.systemTeal.setFill();$0.fill(CGRect(x:0,y:0,width:200,height:300)) }.pngData()!
        let (session,controller)=try await editor([PageContent()])
        for offset in 0..<3 { try await session.importImage(png,offset:offset) }
        XCTAssertEqual(session.activeContent.images.map { [$0.frame.x,$0.frame.y] },[[56,64],[80,88],[104,112]],"Pictures inserted together step aside")
        try await controller.insertLines("\u{2610} Send")
        let block=try XCTUnwrap(session.activeContent.textBlocks.first),region=session.activeContent.template.writingRegions[0]
        XCTAssertGreaterThanOrEqual(region.baselines[block.baselineIndex!],112+300+PageCanvasController.lineHeadroom,"No letter reaches into a picture")
        // Ink drawn halfway down the page pushes the text below it.
        let stroke=PKStroke(ink:PKInk(.pen,color:.black),path:PKStrokePath(controlPoints:[CGPoint(x:100,y:600),CGPoint(x:400,y:640)].enumerated().map { PKStrokePoint(location:$1,timeOffset:Double($0)*0.1,size:CGSize(width:4,height:4),opacity:1,force:1,azimuth:0,altitude:.pi/2) },creationDate:Date()))
        let store=session.store,staged=try await store.assets.stage(data:PKDrawing(strokes:[stroke]).dataRepresentation()),hash=try await store.assets.finalize(staged)
        var inked=PageContent();inked.drawingAssetHash=hash
        let (drawn,drawnController)=try await editor([inked],store:store)
        let deadline=ContinuousClock.now.advanced(by:.seconds(10))
        while drawn.loadedPageID != drawn.activePageID,ContinuousClock.now<deadline { try await Task.sleep(for:.milliseconds(20)) }
        try await drawnController.insertLines("\u{2610} Send")
        let below=try XCTUnwrap(drawn.activeContent.textBlocks.first)
        XCTAssertGreaterThanOrEqual(below.frame.y,640,"The text begins under the handwriting");XCTAssertEqual(drawn.snapshot.pages.count,1)
    }
}

private struct ManyContacts: SourceReading {
    func access(_ source: Source) -> SourceAccess { source == .contacts ? .authorized : .denied }
    func requestAccess(_ source: Source) -> SourceAccess { access(source) }
    func events(in interval: DateInterval) -> [SourceEvent] { [] }
    func reminders() -> [SourceReminder] { [] }
    func contacts() -> [SourceContact] { (0...500).map { SourceContact(id:"\($0)",name:"Person \($0)") } }
    func places(_ text: String) -> [SourcePlace] { [] }
    func articles(_ text: String) -> [SourceArticle] { [] }
    func weather(_ place: String,days: [Date]) -> [SourceWeather] { [] }
    func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) -> (found: [SourcePhoto],cut: Bool) { ([],false) }
    func thumbnail(_ photo: SourcePhoto,side: CGFloat) -> UIImage? { nil }
    func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) throws -> Data { throw SourcePhotoUnavailable() }
}
/// Wikipedia answering two requests differently: the first waits and then fails, every later one answers at once.
private actor TwoAnswers: SourceReading {
    private var calls=0,held: CheckedContinuation<Void,Never>?
    var waiting: Bool { held != nil }
    func release() { held?.resume();held=nil }
    func access(_ source: Source) -> SourceAccess { .denied }
    func requestAccess(_ source: Source) -> SourceAccess { .denied }
    func events(in interval: DateInterval) -> [SourceEvent] { [] }
    func reminders() -> [SourceReminder] { [] }
    func contacts() -> [SourceContact] { [] }
    func places(_ text: String) -> [SourcePlace] { [] }
    func articles(_ text: String) async throws -> [SourceArticle] {
        calls += 1
        guard calls == 1 else { return [SourceArticle(title:"Notizbuch",url:URL(string:"https://de.wikipedia.org/wiki/Notizbuch")!)] }
        await withCheckedContinuation { held=$0 }
        throw URLError(.timedOut)
    }
    func weather(_ place: String,days: [Date]) -> [SourceWeather] { [] }
    func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) -> (found: [SourcePhoto],cut: Bool) { ([],false) }
    func thumbnail(_ photo: SourcePhoto,side: CGFloat) -> UIImage? { nil }
    func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) throws -> Data { throw SourcePhotoUnavailable() }
}
/// A library larger than the limit, counting what a walk looks at.
private final class ManyPhotos: SourceReading, @unchecked Sendable {
    private(set) var walked=0
    /// What the walk reports of older photos beyond its bound.
    var cut=false
    func access(_ source: Source) -> SourceAccess { source == .photos ? .authorized : .denied }
    func requestAccess(_ source: Source) -> SourceAccess { access(source) }
    func events(in interval: DateInterval) -> [SourceEvent] { [] }
    func reminders() -> [SourceReminder] { [] }
    func contacts() -> [SourceContact] { [] }
    func places(_ text: String) -> [SourcePlace] { [] }
    func articles(_ text: String) -> [SourceArticle] { [] }
    func weather(_ place: String,days: [Date]) -> [SourceWeather] { [] }
    func photos(in interval: DateInterval?,limit: Int,live: @escaping @Sendable () -> Bool,keep: @escaping @Sendable (SourcePhoto) -> Bool) -> (found: [SourcePhoto],cut: Bool) {
        var found: [SourcePhoto]=[]
        for index in 0..<2000 where found.count<limit { walked += 1;let photo=SourcePhoto(id:"\(index)");if keep(photo) { found.append(photo) } }
        return (found,cut)
    }
    func thumbnail(_ photo: SourcePhoto,side: CGFloat) -> UIImage? { nil }
    func picture(_ photo: SourcePhoto,progress: @escaping @Sendable (Double) -> Void) throws -> Data { throw SourcePhotoUnavailable() }
}

// A planner filled from the calendar: each day's entries in its cells, what does not fit whole on a lined page after the copy.
extension SourcesTests {
    private func plan(_ id: String,size: Double=30,_ configure: (inout TemplateConfiguration)->Void) throws -> [PageContent] {
        var c=TemplateConfiguration();c.textSize=size;configure(&c)
        c=try TemplateRenderer.measuredConfiguration(c,font:HandwritingFontCatalog.font(catalogID:"bundled.caveat",size:CGFloat(size)))
        return try TemplateCatalog.builtIn().instantiate(id:id,configuration:c).map { var content=PageContent();content.version=2;content.template=$0;return content }
    }
    private func fill(_ pages: [PageContent],_ events: [SourceEvent],reminders: [SourceReminder]?=nil,calendar given: Calendar?=nil,size: Double=30) async throws -> [PageContent] {
        let calendar=given ?? calendar
        return try await PlannerFill.fill(pages,events:{ i in events.filter { SourceSearch.overlaps($0,i) } },reminders:reminders,defaults:TextDefaults(fontSize:size,fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE"),now:now)
    }
    /// A time as the planner writes it: the app's own short time in the German of the test plans.
    private func hm(_ date: Date,_ zone: Calendar?=nil) -> String { SourceText.time(date,zone ?? calendar,Locale(identifier:"de_DE")) }
    /// The text in the `nth` region of that label, "" where nothing was written.
    private func cell(_ pages: [PageContent],_ label: String,nth: Int=0) -> String {
        let found=pages.flatMap { page in page.template.writingRegions.filter { $0.label == label }.map { region in page.textBlocks.first { $0.writingRegionID == region.id }?.text ?? "" } }
        return found.indices.contains(nth) ? found[nth] : ""
    }
    private func at(_ day: Int,_ hour: Int,_ minute: Int=0,in zone: Calendar?=nil) -> Date { (zone ?? calendar).date(from:DateComponents(year:2026,month:11,day:day,hour:hour,minute:minute))! }
    private func extra(_ pages: [PageContent]) -> String { pages.filter { $0.template.definitionID == "meetingbook.lined" }.flatMap(\.textBlocks).map(\.text).joined(separator:"\n") }
    func testTheToDoListTakesOneOpenReminderPerRowTheEarliestFirst() throws {
        let todo=try plan(PlannerFill.todo) { $0.locale="de" }
        let reminders=[SourceReminder(id:"1",title:"Milch kaufen"),SourceReminder(id:"2",title:"Steuer",due:at(20,0)),SourceReminder(id:"3",title:"Arzt",due:at(18,9),timed:true)]
        let filled=try PlannerFill.list(todo,reminders:reminders,defaults:TextDefaults(fontSize:30,fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE"))
        XCTAssertEqual(filled.count,todo.count)
        XCTAssertEqual(cell(filled,"Aufgabe · #1"),"Arzt");XCTAssertEqual(cell(filled,"Bis · #1"),"18.11.")
        XCTAssertEqual(cell(filled,"Aufgabe · #2"),"Steuer");XCTAssertEqual(cell(filled,"Bis · #2"),"20.11.")
        XCTAssertEqual(cell(filled,"Aufgabe · #3"),"Milch kaufen");XCTAssertEqual(cell(filled,"Bis · #3"),"","Without a date the column stays empty")
        XCTAssertEqual(cell(filled,"Aufgabe · #4"),"")
    }
    func testTheListsOfAPlanFillOneAfterTheOther() throws {
        let todo=try plan(PlannerFill.todo) { $0.locale="de";$0.count=3 }
        let one=try plan(PlannerFill.todo) { $0.locale="de" }
        XCTAssertEqual(todo.count,one.count*3)
        let reminders=(1...10).map { SourceReminder(id:"\($0)",title:"Punkt \($0)",due:at(1,0).addingTimeInterval(Double($0)*86400)) }
        let filled=try PlannerFill.list(todo,reminders:reminders,defaults:TextDefaults(fontSize:30,fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE"))
        XCTAssertEqual(filled.count,todo.count,"Three lists hold ten reminders")
        XCTAssertEqual(cell(filled,"Aufgabe · #1",nth:1),"Punkt 9","The second list goes on where the first ends")
        XCTAssertEqual(cell(filled,"Bis · #2",nth:1),"11.11.")
        XCTAssertEqual(cell(filled,"Aufgabe · #1",nth:2),"","The third list stays empty")
    }
    func testMoreRemindersThanRowsGoOnAnotherToDoPage() throws {
        let todo=try plan(PlannerFill.todo) { $0.locale="de" }
        let rows=todo.flatMap(\.template.writingRegions).filter { $0.label?.hasPrefix("Aufgabe · #") == true }.count
        XCTAssertGreaterThan(rows,0)
        let reminders=(1...rows+2).map { SourceReminder(id:"\($0)",title:"Punkt \($0)",due:at(1,0).addingTimeInterval(Double($0)*86400)) }
        let filled=try PlannerFill.list(todo,reminders:reminders,defaults:TextDefaults(fontSize:30,fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE"))
        XCTAssertEqual(filled.count,todo.count*2,"One more copy of the same list")
        XCTAssertEqual(filled.last?.template.definitionID,PlannerFill.todo)
        XCTAssertEqual(cell(filled,"Aufgabe · #1",nth:1),"Punkt \(rows+1)")
        XCTAssertEqual(cell(filled,"Aufgabe · #2",nth:1),"Punkt \(rows+2)")
        XCTAssertEqual(cell(filled,"Aufgabe · #3",nth:1),"")
        XCTAssertEqual(try PlannerFill.list(todo,reminders:[],defaults:TextDefaults(fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE")).count,todo.count,"No reminders, the list stays as it is")
    }
    func testAnAppointmentLandsInTheRowOfItsHourInTheBooksHand() async throws {
        let day=try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 }
        let filled=try await fill(day,[SourceEvent(id:"call@1",title:"Call",start:at(16,9),end:at(16,10,30))])
        XCTAssertEqual(filled.count,day.count,"Everything fit, so there is no extra page")
        XCTAssertEqual(cell(filled,"Zeitblock · #4"),"\(hm(at(16,9)))-\(hm(at(16,10,30))) Call")
        let block=try XCTUnwrap(filled.flatMap(\.textBlocks).first)
        XCTAssertEqual(block.baselineIndex,0);XCTAssertEqual(block.ink,"marine");XCTAssertEqual(block.fontSize,30);XCTAssertEqual(block.fontCatalogID,"bundled.caveat")
        XCTAssertEqual(filled.map(\.template),day.map(\.template),"The planner itself is not changed")
    }
    func testTheSmallTextSizeIsMeasuredAndWrittenAtItsOwnSize() async throws {
        let day=try plan("planner.day_1",size:24) { $0.year=2026;$0.month=11;$0.day=16 }
        let filled=try await fill(day,[SourceEvent(id:"call@1",title:"Call",start:at(16,9),end:at(16,10,30))],size:24)
        XCTAssertEqual(filled.count,day.count,"It fit, so there is no extra page")
        XCTAssertEqual(cell(filled,"Zeitblock · #4"),"\(hm(at(16,9)))-\(hm(at(16,10,30))) Call")
        XCTAssertEqual(filled.flatMap(\.textBlocks).first?.fontSize,24)
    }
    func testAFullMonthCellEndsInPlusNAndTheRestIsOnTheExtraPage() async throws {
        let month=try plan("planner.month") { $0.year=2026;$0.month=11 }
        let titles=["Budget planning","Design review","Team lunch","Customer call"]
        let filled=try await fill(month,titles.enumerated().map { SourceEvent(id:"m\($0.offset)@1",title:$0.element,start:at(16,8+$0.offset),end:at(16,9+$0.offset)) })
        let shown=cell(filled,"Termin · #16")
        XCTAssertNotNil(shown.range(of:#" \+\d+$"#,options:.regularExpression),shown)
        XCTAssertEqual(Array(filled.prefix(month.count)).map(\.template),month.map(\.template))
        XCTAssertEqual(filled.dropFirst(month.count).map(\.template.definitionID),Array(repeating:"meetingbook.lined",count:filled.count-month.count))
        let rest=extra(filled);XCTAssertTrue(rest.hasPrefix("\u{2060}Weitere Termine\n"),rest)
        for title in titles { XCTAssertTrue(shown.contains(title) || rest.contains(title),title) }
        XCTAssertGreaterThanOrEqual(titles.filter(rest.contains).count,3)
    }
    func testATitleThatNeverFitsIsCutAndListedWhole() async throws {
        let month=try plan("planner.month") { $0.year=2026;$0.month=11 }
        let title="Quarterly planning workshop with every team of the department and the board"
        let filled=try await fill(month,[SourceEvent(id:"long@1",title:title,start:at(16,9),end:at(16,17))])
        XCTAssertTrue(cell(filled,"Termin · #16").hasSuffix("…"),cell(filled,"Termin · #16"));XCTAssertTrue(extra(filled).contains(title))
    }
    func testAThreeDayFairFillsThreeMonthCellsButGoesToTheExtraPageOfADay() async throws {
        let fair=SourceEvent(id:"fair@1",title:"Fair",start:at(16,0),end:at(19,0),allDay:true)
        let month=try await fill(try plan("planner.month") { $0.year=2026;$0.month=11 },[fair])
        XCTAssertEqual([16,17,18,19].map { cell(month,"Termin · #\($0)") },["Fair","→ Fair","→ Fair",""])
        XCTAssertTrue(extra(month).isEmpty,"Shown whole on its first day")
        let day=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },[fair])
        XCTAssertTrue(extra(day).contains("Fair"),"A day plan has no row for a whole day")
    }
    func testAWeekScheduleFillsTheRowOfTheRightDayAndListsItsRemindersOnTheExtraPage() async throws {
        let week=try plan("planner.week_2") { $0.year=2026;$0.month=11;$0.day=16 }
        let reminders=[SourceReminder(id:"pay",title:"Pay the invoice",due:at(17,0)),SourceReminder(id:"late",title:"Send the report",due:at(15,0))]
        let filled=try await fill(week,[SourceEvent(id:"call@1",title:"Call",start:at(17,10),end:at(17,11))],reminders:reminders)
        XCTAssertEqual(cell(filled,"Zeitblock · #5",nth:0),"","Not on Monday")
        XCTAssertTrue(cell(filled,"Zeitblock · #5",nth:1).hasPrefix("10:00"),cell(filled,"Zeitblock · #5",nth:1))
        XCTAssertFalse(filled.prefix(week.count).flatMap(\.textBlocks).contains { $0.text.contains("Pay") },"The schedule has no task cells")
        XCTAssertTrue(extra(filled).contains("Pay the invoice"),extra(filled))
        XCTAssertFalse(filled.flatMap(\.textBlocks).contains { $0.text.contains("Send the report") },"Due before the week: overdue, not due in it")
    }
    func testANightShiftTakesTheRowOfItsStartOnly() async throws {
        let days=try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16;$0.count=2 },copies=TemplateCatalog.copies(days.map(\.template))
        let filled=try await fill(days,[SourceEvent(id:"night@1",title:"Night shift",start:at(16,22),end:at(17,6))])
        let first=Array(filled.prefix(copies[0].count)),second=Array(filled.dropFirst(copies[0].count))
        XCTAssertEqual(cell(first,"Zeitblock · #17"),"22:00 Night shift");XCTAssertTrue(extra(first).isEmpty)
        XCTAssertEqual(cell(second,"Zeitblock · #1"),"","Nothing at six on the next day")
        XCTAssertTrue(extra(second).contains("Night shift"),"It began before that day, so the day lists it once")
        XCTAssertTrue(extra(second).contains("Dienstag"),extra(second));XCTAssertFalse(extra(second).contains("Montag"),"Listed under the day of the page, not the day before")
    }
    func testAnAppointmentAfterMidnightLandsOnItsLocalDay() async throws {
        for zone in ["Pacific/Auckland","America/Los_Angeles"] {
            var local=Calendar(identifier:.gregorian);local.timeZone=TimeZone(identifier:zone)!
            let early=SourceEvent(id:"early@1",title:"Run",start:at(17,0,30,in:local),end:at(17,1,in:local))
            let week=try await fill(try plan("planner.week_1") { $0.year=2026;$0.month=11;$0.day=16 },[early],calendar:local)
            XCTAssertEqual(cell(week,"Termine · #1"),"",zone);XCTAssertEqual(cell(week,"Termine · #2"),"\(hm(early.start,local)) Run",zone)
            let monday=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },[early],calendar:local)
            XCTAssertTrue(extra(monday).isEmpty,zone)
            let tuesday=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=17 },[early],calendar:local)
            XCTAssertTrue(extra(tuesday).contains("Run"),zone)
        }
    }
    func testACanceledAppointmentIsLeftOutEntirely() async throws {
        let day=try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 }
        let filled=try await fill(day,[SourceEvent(id:"off@1",title:"Call",start:at(16,9),end:at(16,10),canceled:true)])
        XCTAssertEqual(filled,day,"No cell and no extra page")
    }
    func testDueRemindersGoIntoTheTaskCells() async throws {
        let reminders=[SourceReminder(id:"pay",title:"Pay",due:at(16,0)),SourceReminder(id:"book",title:"Book")]
        let month=try await fill(try plan("planner.month") { $0.year=2026;$0.month=11 },[],reminders:reminders)
        XCTAssertEqual(cell(month,"Notizen · #16"),"\u{2610} Pay")
        let week=try await fill(try plan("planner.week_1") { $0.year=2026;$0.month=11;$0.day=16 },[],reminders:reminders)
        XCTAssertEqual(cell(week,"Aufgaben · #1"),"\u{2610} Pay")
        let day=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },[],reminders:reminders)
        XCTAssertEqual(cell(day,"Aufgaben"),"Pay","The squares are printed already")
        for pages in [month,week,day] { XCTAssertFalse(pages.flatMap(\.textBlocks).contains { $0.text.contains("Book") },"Without a due date it belongs to no day") }
    }
    func testDueRemindersBeyondTheTaskLinesEndInPlusNAndGoOnTheExtraPage() async throws {
        let titles=(1...12).map { "Task \($0)" }
        let day=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },[],reminders:titles.map { SourceReminder(id:$0,title:$0,due:at(16,0)) })
        let lists=(0..<3).map { cell(day,"Aufgaben",nth:$0) }.filter { !$0.isEmpty }
        XCTAssertNotNil(lists.last?.range(of:#" \+\d+$"#,options:.regularExpression),"\(lists)")
        XCTAssertTrue(lists.dropLast().allSatisfy { !$0.contains("+") },"Only the last list of a day says how many are left: \(lists)")
        let written=lists.joined(separator:"\n").replacingOccurrences(of:#" \+\d+$"#,with:"",options:.regularExpression).components(separatedBy:"\n")
        let rest=extra(day);XCTAssertTrue(rest.hasPrefix("\u{2060}Weitere Termine\n"),rest)
        for title in titles { XCTAssertNotEqual(written.contains(title),rest.components(separatedBy:"\n").contains("\u{2610} "+title),"Either on a task line or on the extra page, never both: \(title)") }
    }
    func testAPlanThatWouldPassFiveThousandPagesIsRefused() async throws {
        let day=try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },pages=Array(repeating:PageContent(),count:5000-day.count)+day
        do { _=try await fill(pages,[SourceEvent(id:"fair@1",title:"Fair",start:at(16,0),end:at(17,0),allDay:true)]);XCTFail("Its extra page would be page 5001") } catch is PlannerFill.TooManyPages {}
        let fitting=try await fill(pages,[]);XCTAssertEqual(fitting.count,5000,"Without an extra page the plan stays as it is")
    }
    func testFilledPagesStayReadableForTheEarlierVersions() async throws {
        let month=try plan("planner.month") { $0.year=2026;$0.month=11 }
        let filled=try await fill(month,[SourceEvent(id:"a@1",title:"Quarterly planning workshop with the whole department",start:at(16,9),end:at(16,10))],reminders:[SourceReminder(id:"pay",title:"Pay",due:at(16,0))])
        XCTAssertGreaterThan(filled.count,month.count)
        func keys(_ value: some Encodable) throws -> Set<String> { Set(try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(value)) as? [String:Any]).keys) }
        // The fields 1.0 and 1.1 know, written out here so that a new field fails this test instead of passing a round trip.
        let page: Set<String>=["version","textBlocks","images","drawingAssetHash","style","template"]
        let block: Set<String>=["id","frame","text","zIndex","fontVersionID","fontCatalogID","fontSize","ink","writingRegionID","baselineIndex"]
        for content in filled {
            try content.validate()
            XCTAssertEqual(try JSONDecoder().decode(PageContent.self,from:JSONEncoder().encode(content)),content)
            let pageKeys=try keys(content);XCTAssertTrue(pageKeys.isSubset(of:page),"\(pageKeys)")
            for text in content.textBlocks { let blockKeys=try keys(text);XCTAssertTrue(blockKeys.isSubset(of:block),"\(blockKeys)") }
        }
        let cellBlock=try XCTUnwrap(filled.prefix(month.count).flatMap(\.textBlocks).first)
        XCTAssertEqual(try keys(cellBlock),block.subtracting(["fontVersionID"]),"A filled cell sets every field of its block but the personal font")
    }
    func testWithoutAccessNothingIsRead() async throws {
        let day=try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 }
        func filled(_ readers: FixtureSources) async throws -> [PageContent]? {
            try await PlannerFill.fill(day,asking:model(readers),events:true,reminders:true,defaults:TextDefaults(fontCatalogID:"bundled.caveat"),versions:[],calendar:calendar,locale:Locale(identifier:"de_DE"),now:now)
        }
        let states: [[Source:SourceAccess]]=[[.calendar:.denied,.reminders:.authorized],[.calendar:.authorized,.reminders:.restricted]]
        for state in states {
            let refused=FixtureSources(state,now:now,calendar:calendar),pages=try await filled(refused)
            XCTAssertNil(pages,"\(state)")
            let reads=await refused.eventReads,reminderReads=await refused.reminderReads
            XCTAssertEqual(reads,0,"\(state)");XCTAssertEqual(reminderReads,0,"\(state)")
        }
        let allowed=fixture(),pages=try await filled(allowed)
        XCTAssertNotNil(pages)
        let reads=await allowed.eventReads,reminderReads=await allowed.reminderReads
        XCTAssertEqual(reads,1,"Once for the one copy");XCTAssertEqual(reminderReads,1)
    }
    func testOneUndoTakesBackThePlannerAndItsExtraPage() async throws {
        let (session,_)=try await editor([PageContent()])
        let filled=try await fill(try plan("planner.day_1") { $0.year=2026;$0.month=11;$0.day=16 },[SourceEvent(id:"fair@1",title:"Fair",start:at(16,0),end:at(17,0),allDay:true)])
        XCTAssertEqual(filled.last?.template.definitionID,"meetingbook.lined")
        try await session.insert(contents:filled,after:session.activePageID)
        XCTAssertEqual(session.snapshot.pages.count,1+filled.count)
        try await session.undo();XCTAssertEqual(session.snapshot.pages.count,1)
    }
}
