import AppKit
import IOKit

/// The macOS version text and the System Settings panes the tools link to.
public enum SystemInfo {
    /// "27.2", or "27.2.1" with a patch number.
    public static func versionText(_ version: OperatingSystemVersion) -> String {
        version.patchVersion > 0 ? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            : "\(version.majorVersion).\(version.minorVersion)"
    }

    // MARK: System Settings panes

    /// The panes the tools open. Ids are the `CFBundleIdentifier`s of the
    /// Settings extensions in /System/Library/ExtensionKit/Extensions
    /// (checked on macOS 27.2); `x-apple.systempreferences:<id>` opens them.
    public enum Pane: String, CaseIterable, Identifiable {
        case battery = "com.apple.Battery-Settings.extension"
        case displays = "com.apple.Displays-Settings.extension"
        case loginItems = "com.apple.LoginItems-Settings.extension"
        case timeMachine = "com.apple.Time-Machine-Settings.extension"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .battery: return "Battery"
            case .displays: return "Displays"
            case .loginItems: return "Login Items & Extensions"
            case .timeMachine: return "Time Machine"
            }
        }

        public var url: URL { URL(string: "x-apple.systempreferences:\(rawValue)")! }
    }

    @discardableResult
    public static func open(_ pane: Pane) -> Bool { NSWorkspace.shared.open(pane.url) }
}

/// Small readers and formatters the display, chime and VPN tiles share.
public enum DisplaySoundState {
    /// Volume pill text: "45%" or "Muted".
    public static func percentText(_ scalar: Float32?) -> String? {
        guard let scalar, scalar.isFinite else { return nil }
        return "\(Int((min(1, max(0, scalar)) * 100).rounded()))%"
    }

    public static let brightnessPresets: [Int] = [10, 25, 50, 75, 100]

    /// A short pill for long device names ("MacBook Air Speakers" → "MacBook Air Spea…").
    public static func shortName(_ name: String, limit: Int = 14) -> String {
        name.count > limit ? String(name.prefix(limit - 1)) + "…" : name
    }
}
