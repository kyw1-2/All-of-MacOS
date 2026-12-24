import AOMCore
import Foundation

/// 9.4: the switches of the everyday tools (Settings › General, Windows,
/// Input and Capture). All are off until they are turned on.
enum EverydaySettings {
    static let snapAssistKey = "AOMSnapAssist"
    static let soundOrderKey = "AOMSoundOutputOrder"

    /// The other windows show beside one that was snapped.
    @StoredFlag(EverydaySettings.snapAssistKey) static var snapAssist: Bool
    @StoredFlag(EverydaySettings.soundOrderKey) static var soundOrder: Bool
}
