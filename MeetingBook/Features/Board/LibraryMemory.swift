import Foundation

/// Was jemand in der Bibliothek zuletzt gesetzt und als Favorit markiert hat, als Eintrags-IDs. Nur auf diesem Gerät, in den UserDefaults.
struct LibraryMemory: Equatable {
    static let recentLimit = 12
    var recents: [String] = []
    var favorites: [String] = []

    func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

    /// Der Eintrag rückt nach vorn, jeder nur einmal.
    mutating func used(_ id: String, defaults: UserDefaults = .standard) {
        recents = Array(([id] + recents.filter { $0 != id }).prefix(Self.recentLimit))
        save(defaults)
    }

    mutating func toggleFavorite(_ id: String, defaults: UserDefaults = .standard) {
        if let index = favorites.firstIndex(of: id) { favorites.remove(at: index) } else { favorites.append(id) }
        save(defaults)
    }

    static func load(_ defaults: UserDefaults = .standard) -> LibraryMemory {
        LibraryMemory(recents: defaults.stringArray(forKey: "mb.board.library.recents") ?? [], favorites: defaults.stringArray(forKey: "mb.board.library.favorites") ?? [])
    }

    private func save(_ defaults: UserDefaults) {
        defaults.set(recents, forKey: "mb.board.library.recents")
        defaults.set(favorites, forKey: "mb.board.library.favorites")
    }
}
