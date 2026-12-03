import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Per-app stereo balance, -1 (full left) … 0 (centre) … +1 (full right).
/// Linear balance law: the centre is unity on both sides and moving away
/// only attenuates the opposite side, so balancing never makes an app louder.
public nonisolated enum AudioBalance {
    public static func clamp(_ value: Float) -> Float { value.isFinite ? min(max(value, -1), 1) : 0 }

    /// Whole-percent steps; anything that rounds to 0 % is centre (never -0).
    public static func stepped(_ value: Float) -> Float {
        let stepped = (clamp(value) * 100).rounded() / 100
        return stepped == 0 ? 0 : stepped
    }

    /// left = min(1, 1 − b), right = min(1, 1 + b).
    public static func sideGains(_ balance: Float) -> (left: Float, right: Float) {
        let b = clamp(balance)
        return (min(1, 1 - b), min(1, 1 + b))
    }

    public static func percent(_ balance: Float) -> Int { Int((abs(clamp(balance)) * 100).rounded()) }

    /// VoiceOver value: "Center", "30% left", "30% right".
    public static func spokenValue(_ balance: Float) -> String {
        let amount = percent(balance)
        guard amount > 0 else { return "Center" }
        return "\(amount)% \(balance < 0 ? "left" : "right")"
    }

    /// Compact readout beside the slider: "C", "30% L", "30% R".
    public static func shortLabel(_ balance: Float) -> String {
        let amount = percent(balance)
        guard amount > 0 else { return "C" }
        return "\(amount)% \(balance < 0 ? "L" : "R")"
    }
}
