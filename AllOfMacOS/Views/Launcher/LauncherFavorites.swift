import Foundation

/// 8.5 (Raycast's Favorites): root rows kept at the top of the empty
/// launcher under Favorites, in the order chosen. Add or remove one from
/// the Actions panel (⌘K) or with ⌘⇧F; Move Up and Move Down reorder.
/// Stored as row IDs on this Mac; a row that no longer exists is skipped.
@MainActor
final class LauncherFavorites: ObservableObject {
    static let shared = LauncherFavorites()
    private static let key = "AOMLauncherFavorites.v1"
    private let defaults: UserDefaults?
    @Published private(set) var ids: [String]

    init(defaults: UserDefaults? = nil) {
        let storage: UserDefaults? = defaults ?? ((PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard)
        self.defaults = storage
        ids = storage?.stringArray(forKey: Self.key) ?? []
    }

    func contains(_ id: String) -> Bool { ids.contains(id) }

    func toggle(_ id: String) {
        if let index = ids.firstIndex(of: id) { ids.remove(at: index) } else { ids.append(id) }
        defaults?.set(ids, forKey: Self.key)
    }

    /// -1 moves the favorite up, +1 down; at an end nothing moves.
    func move(_ id: String, by offset: Int) {
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        ids.swapAt(index, index + offset)
        defaults?.set(ids, forKey: Self.key)
    }
}
