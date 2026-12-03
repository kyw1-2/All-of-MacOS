import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// 7.4: names for Desktop 1–9 that the launcher shows and finds
/// ("Desktop 2 · Mail"). macOS keeps no names for Spaces, so these are
/// AOM's, by desktop number.
public enum AOMDesktopNames {
    public static let key = "AOMDesktopNames.v1"

    public static func name(_ number: Int, defaults: UserDefaults = .standard) -> String? {
        let names = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        return names[String(number)].flatMap { $0.isEmpty ? nil : $0 }
    }

    public static func setName(_ name: String, for number: Int, defaults: UserDefaults = .standard) {
        guard (1...9).contains(number) else { return }
        var names = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        names[String(number)] = trimmed.isEmpty ? nil : trimmed
        defaults.set(names, forKey: key)
    }
}
