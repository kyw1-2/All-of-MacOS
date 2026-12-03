import Foundation
import Darwin
import AudioToolbox

// 7.27: split out of AudioDynamics.swift (one type per file).

/// Magic Boost, modelled on the behaviour of SoundSource 6's output and
/// per-app Magic Boost (Rogue Amoeba AudioHijackKit `AHCompressorNode`,
/// preset "Music": push 1, speed 0, makeup 1). The constants were recovered
/// by reverse engineering the installed 6.0.6 framework (REA/Ghidra, see
/// docs/audio-3.1.0-soundsource-boost.md); this is AOM's own implementation
/// of that behaviour, not Rogue Amoeba code.
///
/// It "listens ahead" 512 frames: the detector runs on incoming audio while
/// the output is the delayed signal, so gain falls before a loud passage is
/// heard instead of clipping its leading edge. Quiet passages are raised by
/// an accelerating release (up to +40 dB); a peak above 0.9 pulls the gain
/// down by 1.5 % per sample and resets the release acceleration. Enabling or
/// disabling crossfades dry and processed audio over 40 ms.
/// Named Magic Boost tunings (3.3.3, parity S06: SoundSource offers only a
/// switch; these are AOM's own). "Music" is the reference tuning above,
/// unchanged and the default; the others trade fullness for intelligibility
/// or a smaller dynamic range. Each sets where loud audio is held
/// (`threshold`), how fast quiet audio comes up (`releaseScale` × the
/// reference rate), how far (`maximumGain`), the dry share of the parallel
/// blend and the makeup gain, and for an output also the limiter's release.
public struct AudioBoostPreset: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let summary: String
    public let threshold: Float
    public let releaseScale: Float
    public let maximumGain: Float
    public let dry: Float
    public let makeup: Float
    /// The output limiter's release on a local output, seconds (nil: 25 ms).
    /// A network (AirPlay) output never releases faster than its 150 ms.
    public let limiterRelease: Double?

    public static let music = AudioBoostPreset(id: "music", name: "Music",
        summary: "Fuller sound; quiet passages lifted, loud ones kept from overdriving (the reference tuning).",
        threshold: 0.9, releaseScale: 1, maximumGain: 100, dry: 0.85, makeup: 1, limiterRelease: nil)
    public static let speech = AudioBoostPreset(id: "speech", name: "Speech",
        summary: "Quiet voices come up quickly; room noise is raised less.",
        threshold: 0.85, releaseScale: 3, maximumGain: 20, dry: 0.6, makeup: 1.1, limiterRelease: 0.05)
    public static let movie = AudioBoostPreset(id: "movie", name: "Movie",
        summary: "Dialogue lifted, explosions held down.",
        threshold: 0.7, releaseScale: 2, maximumGain: 40, dry: 0.5, makeup: 1.15, limiterRelease: 0.1)
    public static let night = AudioBoostPreset(id: "night", name: "Night",
        summary: "A small dynamic range for listening quietly.",
        threshold: 0.45, releaseScale: 4, maximumGain: 60, dry: 0.25, makeup: 1.2, limiterRelease: 0.2)
    public static let all: [AudioBoostPreset] = [music, speech, movie, night]
    public static let defaultID = music.id

    public static func index(of id: String?) -> Int { all.firstIndex { $0.id == id } ?? 0 }
    public static func preset(id: String?) -> AudioBoostPreset { all[index(of: id)] }

    /// Settings: the output's preset, and each app's (absent: Music).
    public static let masterKey = "AOMAudioMasterBoostPreset"
    public static func appKey(_ bundleID: String) -> String { "AOMAudioMagicBoostPreset_\(bundleID)" }
    public static func storedID(bundleID: String?, defaults: UserDefaults = .standard) -> String {
        let key = bundleID.map(appKey) ?? masterKey
        return preset(id: defaults.string(forKey: key)).id
    }
    public static func store(_ id: String, bundleID: String?, defaults: UserDefaults = .standard) {
        let key = bundleID.map(appKey) ?? masterKey
        let preset = preset(id: id)
        if preset.id == defaultID { defaults.removeObject(forKey: key) } else { defaults.set(preset.id, forKey: key) }
    }
}
