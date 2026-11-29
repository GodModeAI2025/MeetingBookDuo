import Testing
import Foundation
@testable import MeetingBookCore
@Test func unicodeAndStableIdentity() throws {
    let id=UUID();var content=PageContent();content.textBlocks=[TextBlock(id:id,text:"ÄÖÜäöüß € e\u{301} 漢字 👩🏽‍💻")]
    let reopened=try JSONDecoder().decode(PageContent.self,from:JSONEncoder().encode(content))
    #expect(reopened == content);#expect(reopened.textBlocks[0].id == id);try reopened.validate()
}
@Test func orderAndSpread() {
    let p1=UUID(),p2=UUID(),p3=UUID()
    let a=Note(title:"A",orderKey:2,pageIDs:[p2,p3]), b=Note(title:"B",orderKey:1,pageIDs:[p1])
    #expect(LibraryRules.displayNumbers(notes:[a,b]) == [p1:1,p2:2,p3:3])
    #expect(LibraryRules.spread(containing:1).left == nil)
    #expect(LibraryRules.spread(containing:3).left == 2)
    #expect(LibraryRules.spread(containing:4).right == 5)
}
@Test func orderKeys() {
    var a=Note(title:"A",orderKey:0,pageIDs:[UUID()]),b=Note(title:"B",orderKey:1,pageIDs:[UUID()]),c=Note(title:"C",orderKey:2,pageIDs:[UUID()]),d=Note(title:"D",orderKey:3,pageIDs:[UUID()])
    func order(_ notes: [Note],_ keys: [UUID:Int64]) -> [String] { LibraryRules.orderedNotes(notes.map { var n=$0;n.orderKey=keys[n.id] ?? n.orderKey;return n },includeDeleted:true).map(\.title) }
    let down=LibraryRules.orderKeys(moving:a.id,onto:c.id,in:[a,b,c,d])
    #expect(order([a,b,c,d],down) == ["B","C","A","D"]);#expect(Set(down.keys) == [a.id,b.id,c.id])
    #expect(order([a,b,c,d],LibraryRules.orderKeys(moving:d.id,onto:b.id,in:[a,b,c,d])) == ["A","D","B","C"])
    b.deletedAt=Date()
    #expect(order([a,b,c,d],LibraryRules.orderKeys(moving:a.id,onto:c.id,in:[a,b,c,d])) == ["B","C","A","D"])
    #expect(order([a,b,c,d],LibraryRules.orderKeys(moving:d.id,onto:c.id,in:[a,b,c,d])) == ["A","B","D","C"])
    a.orderKey=5;b.orderKey=5;c.orderKey=5;d.orderKey=5
    let tied=LibraryRules.orderKeys(moving:LibraryRules.orderedNotes([a,b,c,d],includeDeleted:true)[0].id,onto:LibraryRules.orderedNotes([a,b,c,d],includeDeleted:true)[1].id,in:[a,b,c,d])
    #expect(Set(tied.values) == [0,1,2,3])
    #expect(LibraryRules.orderKeys(moving:a.id,onto:a.id,in:[a,b,c,d]).isEmpty);#expect(LibraryRules.orderKeys(moving:UUID(),onto:a.id,in:[a,b,c,d]).isEmpty)
}
@Test func rejectsHostileGeometry() {
    var content=PageContent();content.textBlocks=[TextBlock(text:"x",frame:.init(x:.nan,y:0,width:2,height:2))]
    #expect(throws: NotebookError.invalidModel) { try content.validate() }
    content=PageContent();content.version=3
    #expect(throws: NotebookError.unsupportedVersion) { try content.validate() }
}

@Test func noteAuthorDatesRoundTripWithoutClockOrdering() throws {
    let note=Note(title:"Times",orderKey:0,pageIDs:[UUID()])
    var json=try JSONSerialization.jsonObject(with:JSONEncoder().encode(note)) as! [String:Any]
    json["createdAt"]=100.0;json["modifiedAt"] = -100.0
    let decoded=try JSONDecoder().decode(Note.self,from:JSONSerialization.data(withJSONObject:json))
    let output=try JSONSerialization.jsonObject(with:JSONEncoder().encode(decoded)) as! [String:Any]
    #expect(output["createdAt"] as? Double == 100)
    #expect(output["modifiedAt"] as? Double == -100)
}

@Test func noteLegacyUnknownAndFiniteDates() throws {
    var note=Note(title:"Legacy",orderKey:0,pageIDs:[UUID()])
    let legacy=try JSONDecoder().decode(Note.self,from:JSONEncoder().encode(note))
    #expect(legacy.createdAt==nil && legacy.modifiedAt==nil)
    note.createdAt=Date(timeIntervalSince1970:.infinity)
    #expect(throws:NotebookError.invalidModel) {try note.validateAuthorDates()}
    note.createdAt=nil;note.modifiedAt=Date(timeIntervalSince1970:.nan)
    #expect(throws:NotebookError.invalidModel) {try note.validateAuthorDates()}
}
