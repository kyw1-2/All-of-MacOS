import AppKit

/// 9.3 (U4): the panes of System Settings that a notice's button opens where no
/// `AOMPermission` is meant.
enum AOMSystemSettings: String {
    case privacy = "com.apple.settings.PrivacySecurity.extension"
    case softwareUpdate = "com.apple.Software-Update-Settings.extension"

    /// The pane, or System Settings itself where macOS doesn't know the pane.
    @MainActor
    static func open(_ pane: Self) {
        if let url = URL(string: "x-apple.systempreferences:" + pane.rawValue), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
