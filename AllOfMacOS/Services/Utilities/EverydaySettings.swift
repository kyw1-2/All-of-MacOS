import AOMCore
import Foundation

/// 9.4: the switches of the everyday tools (Settings › General, Windows,
/// Input and Capture). All are off until they are turned on.
enum EverydaySettings {
    static let snapAssistKey = "AOMSnapAssist"
    static let soundOrderKey = "AOMSoundOutputOrder"
    static let wholeNamesKey = "AOMWholeFileNames"

    /// The other windows show beside one that was snapped.
    @StoredFlag(EverydaySettings.snapAssistKey) static var snapAssist: Bool
    @StoredFlag(EverydaySettings.soundOrderKey) static var soundOrder: Bool
    /// New files get their Korean names in one piece.
    @StoredFlag(EverydaySettings.wholeNamesKey) static var wholeNames: Bool
}
