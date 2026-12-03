import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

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

    public static func mayAttach(effectsOnly: Bool, playing: Bool, defaults: UserDefaults = .standard) -> Bool {
        !effectsOnly || playing || defaults.bool(forKey: keepKey)
    }
}
