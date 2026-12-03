import Foundation

/// 7.29 (audit §4.2): UserDefaults keys that several files read or write,
/// named once — a typo in a repeated literal silently turned a setting off.
/// The first step of moving the audio engine's settings behind one snapshot
/// (§5.2 M3 needs its UserDefaults reads in one place).
public enum AOMDefaultsKey {
    public static let hudEnabled = "AOMHUDEnabled"
    public static let audioMasterBoost = "AOMAudioMasterBoostEnabled"
    public static let audioEQEnabled = "AOMAudioEQEnabled"
    public static let audioDiagnostics = "AOMAudioDiagnostics"

    public static func audioMute(_ bundleID: String) -> String { "AOMAudioMute_\(bundleID)" }
    public static func audioGain(_ bundleID: String) -> String { "AOMAudioGain_\(bundleID)" }
    public static func audioMagicBoost(_ bundleID: String) -> String { "AOMAudioMagicBoost_\(bundleID)" }
    public static func audioRoute(_ bundleID: String) -> String { "AOMAudioRoute_\(bundleID)" }
}
