import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.27: split out of AppAudioEngine.swift (one type per file).

/// Per-app control through public Core Audio process taps. Capture lifetime is
/// independent of playback activity; output is mixed by a stable device graph.
/// This is an AOM implementation, not Rogue Amoeba's proprietary ARK backend.
struct AppAudioState: Identifiable, Equatable {
    let pid: pid_t
    let name: String
    var bundleID: String = ""
    var icon: NSImage? = nil
    var gain: Float // 0...2, 1 = unity
    var muted: Bool
    var tapped: Bool
    var outputDeviceUID: String? = nil
    var magicBoost: Bool = false
    /// Volume Overdrive multiplier, 1...4 (SoundSource: up to 400 %).
    var overdrive: Float = 1
    /// Stereo balance, -1 (left) … 0 (centre) … +1 (right); see `AudioBalance`.
    var balance: Float = 0
    /// A process of this app is producing output right now.
    var isPlaying: Bool = false
    var error: String? = nil
    var peakLevel: Float = 0
    var processingStatus: String = "Ready"
    var id: String { pid > 0 ? "pid:\(pid)" : "app:\(bundleID)" }

    static func == (lhs: AppAudioState, rhs: AppAudioState) -> Bool {
        lhs.pid == rhs.pid &&
        lhs.name == rhs.name &&
        lhs.bundleID == rhs.bundleID &&
        lhs.gain == rhs.gain &&
        lhs.muted == rhs.muted &&
        lhs.tapped == rhs.tapped &&
        lhs.outputDeviceUID == rhs.outputDeviceUID &&
        lhs.magicBoost == rhs.magicBoost && lhs.overdrive == rhs.overdrive && lhs.balance == rhs.balance &&
        lhs.isPlaying == rhs.isPlaying && lhs.error == rhs.error && lhs.peakLevel == rhs.peakLevel && lhs.processingStatus == rhs.processingStatus
    }
}
