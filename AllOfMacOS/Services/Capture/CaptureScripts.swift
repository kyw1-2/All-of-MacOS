import AOMCore
import AppKit

/// 9.4 (U17): the launcher's script commands that take one argument can be run
/// on a capture's file from its menu. Only those the launcher was allowed to
/// run, as they are now: a changed one is asked about there again.
@MainActor
enum CaptureScripts {
    private static var known: (stamp: String, scripts: [PaletteScript])?

    static func offered(in folder: URL? = nil, defaults: UserDefaults = .standard) -> [PaletteScript] {
        guard folder != nil || !PresetManager.isUIPreview && !PresetManager.isRunningTests else { return [] }
        let folder = folder ?? PaletteScripts.folder
        // The folder is read again when something in it, or what is allowed, changed.
        guard let stamp = PaletteScripts.stamp(folder) else { return [] }
        let allowed = (defaults.dictionary(forKey: PaletteScripts.trustKey) as? [String: String] ?? [:]).hashValue
        let now = "\(folder.path) \(stamp) \(allowed)"
        if known?.stamp != now { known = (now, PaletteScripts.scan(folder).filter { $0.argument.map { !$0.secure } ?? false }) }
        return (known?.scripts ?? []).filter { PaletteScripts.isTrusted($0, defaults: defaults) }
    }

    static func run(_ script: PaletteScript, on file: URL) {
        guard PaletteScripts.isTrusted(script, fresh: true) else {
            GestureHUD.shared.show(title: "Script Not Run", detail: "It changed. Run it once from the launcher to allow it again.", kind: .failure)
            return
        }
        if script.needsConfirmation {
            let alert = NSAlert()
            alert.messageText = "Run “\(script.title)” on “\(file.lastPathComponent)”?"
            alert.addButton(withTitle: "Run")
            alert.addButton(withTitle: "Cancel")
            guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        }
        PaletteScripts.runInBackground(script, argument: file.path)
    }
}
