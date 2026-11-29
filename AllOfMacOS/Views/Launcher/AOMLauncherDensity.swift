import AppKit
import SwiftUI

/// 7.2: row density (report 05 §4) — ⌘- and ⌘= in the launcher, Settings › Shortcuts.
enum AOMLauncherDensity: String, CaseIterable, Identifiable {
    case compact, regular, spacious

    static let key = "AOMLauncherDensity"
    nonisolated(unsafe) private static var cached: AOMLauncherDensity?

    var id: String { rawValue }

    static var current: AOMLauncherDensity {
        get {
            if let cached { return cached }
            let value = AOMLauncherDensity(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .regular
            cached = value
            return value
        }
        set {
            cached = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }

    var title: String {
        switch self {
        case .compact: return "Compact"
        case .regular: return "Regular"
        case .spacious: return "Spacious"
        }
    }

    var rowHeight: CGFloat {
        switch self {
        case .compact: return 36
        case .regular: return 44
        case .spacious: return 52
        }
    }

    var badge: CGFloat {
        switch self {
        case .compact: return 22
        case .regular: return 26
        case .spacious: return 30
        }
    }

    /// One step denser (-1) or roomier (+1), stopping at the ends.
    static func step(_ direction: Int) {
        let all = allCases
        let index = all.firstIndex(of: current) ?? 1
        current = all[min(all.count - 1, max(0, index + direction))]
    }
}
