import Foundation
public enum LibraryRules {
    public static func orderedNotes(_ notes: [Note], includeDeleted: Bool = false) -> [Note] { notes.filter { includeDeleted || $0.deletedAt == nil }.sorted { $0.orderKey == $1.orderKey ? $0.id.uuidString < $1.id.uuidString : $0.orderKey < $1.orderKey } }
    public static func displayNumbers(notes: [Note]) -> [UUID:Int] { Dictionary(uniqueKeysWithValues: orderedNotes(notes).flatMap(\.pageIDs).enumerated().map { ($0.element,$0.offset+1) }) }
    /// New keys after `id` takes the place of `target`: below it when moved down, above it when moved up. Trashed notes are numbered too, so a restore finds its old place.
    public static func orderKeys(moving id: UUID, onto target: UUID, in notes: [Note]) -> [UUID:Int64] {
        var ordered=orderedNotes(notes,includeDeleted:true)
        guard id != target,let from=ordered.firstIndex(where:{$0.id == id}),let to=ordered.firstIndex(where:{$0.id == target}) else { return [:] }
        ordered.insert(ordered.remove(at:from),at:to)
        return Dictionary(uniqueKeysWithValues:ordered.enumerated().compactMap { $0.element.orderKey == Int64($0.offset) ? nil : ($0.element.id,Int64($0.offset)) })
    }
    public static func spread(containing number: Int) -> (left: Int?, right: Int) { number <= 1 ? (nil,1) : (number / 2 * 2, number / 2 * 2 + 1) }
}
