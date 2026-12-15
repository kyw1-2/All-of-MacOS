import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// Per-app control through public Core Audio process taps. Capture lifetime is
/// independent of playback activity; output is mixed by a stable device graph.
/// This is an AOM implementation, not Rogue Amoeba's proprietary ARK backend.
public struct AppAudioState: Identifiable, Equatable {
    public let pid: pid_t
    public let name: String
    public var bundleID: String = ""
    public var icon: NSImage? = nil
    public var gain: Float // 0...2, 1 = unity
    public var muted: Bool
    public var tapped: Bool
    public var outputDeviceUID: String? = nil
    public var magicBoost: Bool = false
    /// Volume Overdrive multiplier, 1...4 (SoundSource: up to 400 %).
    public var overdrive: Float = 1
    /// Stereo balance, -1 (left) … 0 (centre) … +1 (right); see `AudioBalance`.
    public var balance: Float = 0
    /// A process of this app is producing output right now.
    public var isPlaying: Bool = false
    public var error: String? = nil
    public var peakLevel: Float = 0
    /// Evidence from the same engine observation as processingStatus. A saved
    /// preference or the existence of a tap is not proof of the active route.
    public enum Processing: Equatable {
        case off, idle, native, connecting, error
        case reconnecting(String), overloaded(String), applied(String)
    }
    public var processing: Processing = .idle
    public var processingStatus: String = "Ready"
    public var id: String { pid > 0 ? "pid:\(pid)" : "app:\(bundleID)" }

    public static func == (lhs: AppAudioState, rhs: AppAudioState) -> Bool {
        lhs.pid == rhs.pid &&
        lhs.name == rhs.name &&
        lhs.bundleID == rhs.bundleID &&
        lhs.gain == rhs.gain &&
        lhs.muted == rhs.muted &&
        lhs.tapped == rhs.tapped &&
        lhs.outputDeviceUID == rhs.outputDeviceUID &&
        lhs.magicBoost == rhs.magicBoost && lhs.overdrive == rhs.overdrive && lhs.balance == rhs.balance &&
        lhs.isPlaying == rhs.isPlaying && lhs.error == rhs.error && lhs.peakLevel == rhs.peakLevel &&
        lhs.processing == rhs.processing && lhs.processingStatus == rhs.processingStatus
    }

    public init(pid: pid_t, name: String, bundleID: String = "", icon: NSImage? = nil, gain: Float, muted: Bool,
                tapped: Bool, outputDeviceUID: String? = nil, magicBoost: Bool = false, overdrive: Float = 1,
                balance: Float = 0, isPlaying: Bool = false, error: String? = nil, peakLevel: Float = 0,
                processingStatus: String = "Ready", processing: Processing = .idle) {
        self.pid = pid; self.name = name; self.bundleID = bundleID; self.icon = icon; self.gain = gain
        self.muted = muted; self.tapped = tapped; self.outputDeviceUID = outputDeviceUID; self.magicBoost = magicBoost
        self.overdrive = overdrive; self.balance = balance; self.isPlaying = isPlaying; self.error = error
        self.peakLevel = peakLevel; self.processingStatus = processingStatus; self.processing = processing
    }
}
