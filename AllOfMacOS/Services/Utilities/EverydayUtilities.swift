import AOMCore
import Foundation

/// 9.4: the small everyday tools that wait for something to happen on the
/// Mac. Each is off until it is turned on in Settings, and holds nothing while
/// it is off. One place starts, follows and ends them all.
@MainActor
enum EverydayUtilities {
    /// At launch, and after every change of a setting.
    static func apply() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        QuickInputSwitcher.shared.apply()
        SoundOutputOrderService.shared.apply()
        WholeNameKeeper.shared.apply()
        ClosedThingsWatcher.shared.apply()
        FinderPictures.shared.apply()
        AppKeysService.shared.apply()
    }

    static func stopForQuit() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        QuickInputSwitcher.shared.stopForQuit()
        SoundOutputOrderService.shared.stop()
    }
}
