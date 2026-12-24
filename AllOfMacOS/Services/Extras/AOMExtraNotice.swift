import AOMCore
import AppKit

/// What a helper says in passing: on the island where there is one, in the
/// small window otherwise. Two short parts, because a wing of the island holds
/// about twenty letters. With on-screen feedback off it says nothing.
@MainActor
enum AOMExtraNotice {
    static func say(_ title: String, _ detail: String = "", symbol: String, key: String, for duration: TimeInterval = 2.4) {
        guard !PresetManager.isRunningTests, HUDPreferences.read().mode != .off else { return }
        let change = AOMIslandTransient(key: key, symbol: symbol, title: title, detail: detail, duration: duration)
        if !AOMIslandController.shared.show(change) {
            // "Busy" is the kind that tells why nothing seemed to happen.
            GestureHUD.shared.show(title: title, detail: detail, icon: symbol, key: key, kind: .busy)
        }
    }

    static func takeBack() {
        AOMIslandController.shared.dismissTransient()
    }

    /// Something went wrong, or needs the person: a window, never the island.
    static func warn(_ title: String, _ detail: String, key: String) {
        guard !PresetManager.isRunningTests else { return }
        GestureHUD.shared.show(title: title, detail: detail, key: key, kind: .failure)
    }
}
