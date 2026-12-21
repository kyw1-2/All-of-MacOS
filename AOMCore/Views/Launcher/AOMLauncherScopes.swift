import Foundation

/// 9.0-f (Tahoe Spotlight's filters): the launcher's scope chips. ⌘0 is
/// All, ⌘1–⌘5 the five sources; Apps stays reachable by ⌃⇥ with no digit.
public enum AOMLauncherScopeKey {
    /// The chips in their order, as titles.
    public static let chips = ["All", "Tools", "Clips", "Captures", "Files", "Actions"]

    /// Pure: 0…5 for the number row's key codes (⌘0–⌘5), else nil.
    public static func digit(keyCode: UInt16) -> Int? {
        [29: 0, 18: 1, 19: 2, 20: 3, 21: 4, 23: 5][keyCode]
    }
}

/// 9.0-f (Raycast's compact mode): the launcher opens as the search line
/// and the action bar only, and opens downward at the first key.
public enum AOMLauncherCompact {
    public static let key = "AOMLauncherCompact"
    /// On unless turned off in Settings › Shortcuts.
    public static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

/// 9.0-f (Tahoe Spotlight's Quick Keys): a short typed key, 1–12 lowercase
/// letters or digits, on an automation, scene, snippet or command. Two rows
/// may share a key; typing it puts both at the top with the key shown.
public struct AOMQuickKeys: Equatable {
    public static let storageKey = "AOMLauncherQuickKeys.v1"
    public static let maxLength = 12

    public enum Problem: LocalizedError, Equatable {
        case invalid
        public var errorDescription: String? {
            "Use 1–12 lowercase letters or numbers, with no spaces."
        }
    }

    /// Row ID → its key.
    public private(set) var keys: [String: String]

    public init(keys: [String: String] = [:]) {
        self.keys = keys.filter { Self.isValid($0.value) }
    }

    public static func canonical(_ input: String) -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isValid(_ key: String) -> Bool {
        (1...maxLength).contains(key.count)
            && key.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }
    }

    public mutating func set(_ text: String, for itemID: String) throws {
        let key = Self.canonical(text)
        guard Self.isValid(key) else { throw Problem.invalid }
        keys[itemID] = key
    }

    public mutating func remove(_ itemID: String) {
        keys.removeValue(forKey: itemID)
    }

    /// Every row whose key is exactly the query, in a stable order.
    public func ids(matching query: String) -> [String] {
        let needle = Self.canonical(query)
        guard Self.isValid(needle) else { return [] }
        return keys.filter { $0.value == needle }.map(\.key).sorted()
    }

    /// Pure: the matched rows first (each marked), then the rest in order.
    public static func lift<Item>(_ ranked: [Item], from pool: [Item], matching ids: [String],
                                  id: (Item) -> String, mark: (inout Item) -> Void) -> [Item] {
        guard !ids.isEmpty else { return ranked }
        var lifted: [Item] = []
        for wanted in ids {
            guard var item = ranked.first(where: { id($0) == wanted }) ?? pool.first(where: { id($0) == wanted })
            else { continue }
            mark(&item)
            lifted.append(item)
        }
        let taken = Set(lifted.map(id))
        return lifted + ranked.filter { !taken.contains(id($0)) }
    }
}
