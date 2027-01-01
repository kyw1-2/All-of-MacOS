import AOMCore
import AppKit

/// The one way to a section of Settings, from anywhere in AOM.
///
/// 9.2 (re-review 14-22): ten places opened the window and sent it the
/// section a guessed moment later. The first time Settings opens it can take
/// longer than the guess, and it showed the section it was left at instead.
/// What to show waits here until the window takes it.
@MainActor
enum AOMSettingsLink {
    private static var wanted: String?

    static func open(_ category: SettingsCategory) { open(category.rawValue) }

    /// The rows links go to, each "pane#row".
    static let modules = "modules#modules"
    static let ownLoad = "modules#ownLoad"
    static let aiProviders = "ai#ai-providers"
    static let launcherShortcut = "shortcuts#launcherShortcut"
    static let captureShortcuts = "shortcuts#shortcutRecorder"
    static let inputSourceRules = "input#inputSourcesRules"
    static let agentLimits = "ai#agentLimits"
    /// 9.16: the accounts themselves, past the switch.
    static let agentAccounts = "ai#agentLimitsNow"
    static let commandKeys = "shortcuts#launcherHotkeys"
    static let captureFormat = "capture#captureFormat"
    static let recordingFormat = "capture#recordingFormat"
    static var rows: [String] {
        [modules, ownLoad, aiProviders, launcherShortcut, captureShortcuts, inputSourceRules, agentLimits, agentAccounts, commandKeys, captureFormat, recordingFormat]
    }

    /// `place`: a section, one of its rows ("capture#captureFormat", 9.4), or
    /// "sheet:" and one of the sheets.
    static func open(_ place: String) {
        let show = {
            wanted = place
            AppDelegate.current?.openSettingsWindow()
            // A window that is there already hears this; a new one asks as it appears.
            NotificationCenter.default.post(name: .aomShowSettingsCategory, object: nil)
        }
        let launcher = AOMLauncherController.shared
        if launcher.isVisible { launcher.dismiss(restoringFocus: false, then: show) } else { show() }
    }

    /// What the window was opened for, once.
    static func take() -> String? {
        defer { wanted = nil }
        return wanted
    }
}
