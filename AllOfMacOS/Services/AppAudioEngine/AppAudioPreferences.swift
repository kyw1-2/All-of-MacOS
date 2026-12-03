import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// App settings outlive processes. UI rows must never address a closed app by
/// its temporary list index (or a PID that may be reused after an app quits).
enum AppAudioPreferences {
    /// Volume is 0...100 % as in SoundSource; a request above unity (for
    /// example an automation asking for 150 %) becomes Volume Overdrive.
    static func setGain(_ gain: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, gain.isFinite else { return false }
        let clamped = Mixer.clamp(gain)
        defaults.set(Double(min(1, clamped)), forKey: AOMDefaultsKey.audioGain(bundleID))
        if clamped > 1 { defaults.set(Double(AudioVolumeOverdrive.clamp(clamped)), forKey: "AOMAudioOverdrive_\(bundleID)") }
        return true
    }

    static func overdrive(bundleID: String, defaults: UserDefaults = .standard) -> Float {
        AudioVolumeOverdrive.clamp(Float(defaults.object(forKey: "AOMAudioOverdrive_\(bundleID)") as? Double ?? 1))
    }

    static func setOverdrive(_ value: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, value.isFinite else { return false }
        let clamped = AudioVolumeOverdrive.clamp(value)
        if clamped <= 1.0001 { defaults.removeObject(forKey: "AOMAudioOverdrive_\(bundleID)") }
        else { defaults.set(Double(clamped), forKey: "AOMAudioOverdrive_\(bundleID)") }
        return true
    }

    /// Stereo balance, -1...1 (0 = centre). A missing key is centre; a
    /// corrupt or out-of-range stored value is clamped, never trusted.
    static func balance(bundleID: String, defaults: UserDefaults = .standard) -> Float {
        AudioBalance.clamp(Float(defaults.object(forKey: "AOMAudioBalance_\(bundleID)") as? Double ?? 0))
    }

    /// Stored in whole-percent steps and only while off centre, so a centred
    /// app carries no setting (and needs no processing for balance).
    static func setBalance(_ value: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, value.isFinite else { return false }
        let stepped = AudioBalance.stepped(value)
        if stepped == 0 { defaults.removeObject(forKey: "AOMAudioBalance_\(bundleID)") }
        else { defaults.set(Double(stepped), forKey: "AOMAudioBalance_\(bundleID)") }
        return true
    }

    /// 3.0.x stored app volume up to 200 % and boost strengths 1–3. Volume
    /// above 100 % moves to Volume Overdrive once; Magic Boost is a switch.
    static func migrateToSoundSourceModel(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "AOMAudioSoundSourceModelMigrated") else { return }
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("AOMAudioGain_") {
            guard let gain = (value as? NSNumber)?.floatValue, gain.isFinite, gain > 1 else { continue }
            let bundleID = String(key.dropFirst("AOMAudioGain_".count))
            defaults.set(1.0, forKey: key)
            if defaults.object(forKey: "AOMAudioOverdrive_\(bundleID)") == nil {
                defaults.set(Double(AudioVolumeOverdrive.clamp(gain)), forKey: "AOMAudioOverdrive_\(bundleID)")
            }
        }
        defaults.set(true, forKey: "AOMAudioSoundSourceModelMigrated")
    }

    static func toggleMute(bundleID: String, defaults: UserDefaults = .standard) -> Bool? {
        guard !bundleID.isEmpty else { return nil }
        let key = AOMDefaultsKey.audioMute(bundleID)
        let muted = !defaults.bool(forKey: key)
        defaults.set(muted, forKey: key)
        return muted
    }
}
