import AOMCore
import AppKit
import Combine
import Foundation
import Vision
import ImageIO

// 7.27: split out of ClipboardStore.swift (one type per file).

/// Public system sounds provide local feedback without bundling proprietary audio.
@MainActor
enum ClipboardAudioFeedback {
    static func copy() { play("Tink", volume: 0.22) }
    static func paste() { play("Pop", volume: 0.30) }
    private static func play(_ name: String, volume: Float) {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        // Off the main thread: NSSound's first play waited for the audio
        // device and froze the shelf mid-animation.
        AOMSystemSound.play(name, volume: volume)
    }
}
