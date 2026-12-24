import AppKit
import CoreAudio
import Combine
import Darwin

/// 7.4: names for Desktop 1–9 that the launcher shows and finds
/// ("Desktop 2 · Mail"). macOS keeps no names for Spaces, so these are AOM's.
///
/// 9.4: a name belongs to the desktop, not to its number: macOS puts desktops
/// in another order by itself, and the name stayed with the number. One given
/// before moves over when its desktop is seen; one of a desktop that isn't
/// there now waits under its number.
public enum AOMDesktopNames {
    /// By number, as before 9.4.
    public static let key = "AOMDesktopNames.v1"
    /// By the desktop's own identifier.
    public static let ownKey = "AOMDesktopNames.v2"

    public static func name(_ number: Int, defaults: UserDefaults = .standard) -> String? {
        all(defaults: defaults)[number]
    }

    /// The names given, by number: read once for a list of them all.
    public static func all(defaults: UserDefaults = .standard, desktops: [AOMDesktop]? = AOMDesktops.now()) -> [Int: String] {
        let ids = ids(desktops)
        moveOver(ids, defaults)
        let own = defaults.dictionary(forKey: ownKey) as? [String: String] ?? [:]
        var names = byNumber(defaults)
        for (number, id) in ids { names[number] = own[id] ?? names[number] }
        return names.filter { !$0.value.isEmpty }
    }

    public static func setName(_ name: String, for number: Int, defaults: UserDefaults = .standard, desktops: [AOMDesktop]? = AOMDesktops.now()) {
        guard (1...9).contains(number) else { return }
        let ids = ids(desktops)
        moveOver(ids, defaults)
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let given = trimmed.isEmpty ? nil : trimmed
        if let id = ids[number] {
            var own = defaults.dictionary(forKey: ownKey) as? [String: String] ?? [:]
            own[id] = given
            defaults.set(own, forKey: ownKey)
        } else {
            var names = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
            names[String(number)] = given
            defaults.set(names, forKey: key)
        }
    }

    private static func ids(_ desktops: [AOMDesktop]?) -> [Int: String] {
        Dictionary((desktops ?? []).compactMap { desktop in desktop.number.map { ($0, desktop.id) } }, uniquingKeysWith: { first, _ in first })
    }

    private static func byNumber(_ defaults: UserDefaults) -> [Int: String] {
        let names = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(names.compactMap { number, name in Int(number).map { ($0, name) } }, uniquingKeysWith: { first, _ in first })
    }

    private static func moveOver(_ ids: [Int: String], _ defaults: UserDefaults) {
        let old = byNumber(defaults).filter { ids[$0.key] != nil }
        guard !old.isEmpty else { return }
        var own = defaults.dictionary(forKey: ownKey) as? [String: String] ?? [:]
        var names = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        for (number, name) in old {
            if let id = ids[number], own[id] == nil, !name.isEmpty { own[id] = name }
            names[String(number)] = nil
        }
        defaults.set(own, forKey: ownKey)
        if names.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(names, forKey: key) }
    }
}
