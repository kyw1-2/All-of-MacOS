import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// Local-output taps that exist only for master effects follow the app's
/// playback: attached when it plays, released after a silent minute. The
/// output graph goes 15 s after its last source, so the speakers stop and
/// the Mac may idle-sleep again. `AOMAudioKeepIdleSessions` keeps them.
public enum AudioEffectsIdlePolicy {
    public static let detachSeconds: TimeInterval = 60
    public static let keepKey = "AOMAudioKeepIdleSessions"

    public static func shouldDetach(effectsOnly: Bool, playing: Bool, idleSeconds: TimeInterval,
                             defaults: UserDefaults = .standard) -> Bool {
        effectsOnly && !playing && idleSeconds >= detachSeconds && !defaults.bool(forKey: keepKey)
    }

    /// 9.2: whether a local session lets go of its output: the app is muted,
    /// or makes no sound for a minute. An app you muted or turned down kept
    /// the speakers running through a graph that played silence, all day, and
    /// the Mac awake. The tap stays, so the app is never heard at its own
    /// level, and its next sound brings the output back.
    public static func shouldRest(local: Bool, muted: Bool, playing: Bool, idleSeconds: TimeInterval,
                                  defaults: UserDefaults = .standard) -> Bool {
        local && (muted || !playing && idleSeconds >= detachSeconds) && !defaults.bool(forKey: keepKey)
    }

    public static func mayAttach(effectsOnly: Bool, playing: Bool, defaults: UserDefaults = .standard) -> Bool {
        !effectsOnly || playing || defaults.bool(forKey: keepKey)
    }

    /// 8.10 (analysis report P1-1): a local tap held for an app's own
    /// setting had no limit, and taps that render silence for hours keep
    /// coreaudiod busy and block idle sleep (6.2.2: about 13 % CPU). After an
    /// hour without playing it goes too, and comes back when the app plays.
    /// Never for a muted app or one with its own volume (gain other than 1):
    /// its first moment must not play at the native level. `AOMAudioKeepIdleSessions` keeps all.
    public static let appSpecificDetachSeconds: TimeInterval = 3600

    public static func shouldDetachAppSpecific(muted: Bool, gain: Float, playing: Bool, idleSeconds: TimeInterval,
                                               defaults: UserDefaults = .standard) -> Bool {
        !muted && abs(gain - 1) < 0.001 && !playing && idleSeconds >= appSpecificDetachSeconds && !defaults.bool(forKey: keepKey)
    }
}
