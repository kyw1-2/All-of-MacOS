import AOMCore
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

// 7.27: split out of ScreenRecordingService.swift (one type per file).

/// Runs the user's Focus Shortcuts around a recording (CleanShot's "Do Not
/// Disturb while recording"). The Shortcuts CLI is launched directly, without a
/// shell, so a Shortcut name never needs quoting. A failure is reported once and
/// never blocks or stops the recording.
@MainActor
enum RecordingFocus {
    private static var engaged = false
    /// Runs a Shortcut by name; tests replace it, so no Shortcut ever runs there.
    static var runner: (String) -> Void = { run($0) }
    /// Names the end Shortcut while Focus is engaged, so a crash or force
    /// quit mid-recording still turns Focus off at the next launch (3.3.3,
    /// audit CS-37).
    static var journalURL: URL = RecordingSystemState.directory.appendingPathComponent("recording-focus.json")

    static func engage() {
        guard CaptureSettings.recordingFocus, !engaged else { return }
        engaged = true
        let off = CaptureSettings.recordingFocusOffShortcut
        RecordingSystemState.write(["offShortcut": off], to: journalURL)
        runner(CaptureSettings.recordingFocusOnShortcut)
    }

    static func release() {
        guard engaged else { return }
        engaged = false
        runner(CaptureSettings.recordingFocusOffShortcut)
        try? FileManager.default.removeItem(at: journalURL)
    }

    /// After an unexpected exit: run the end Shortcut that was journaled.
    static func recoverAfterUnexpectedExit() {
        guard !engaged, let entry = RecordingSystemState.read(journalURL) else { return }
        try? FileManager.default.removeItem(at: journalURL)
        let name = entry["offShortcut"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { runner(name) }
    }

    /// Also used by the settings "Test" buttons.
    static func run(_ name: String, completion: ((Bool, String) -> Void)? = nil) {
        let shortcut = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shortcut.isEmpty else { completion?(false, "No Shortcut name"); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.launch(shortcut)
            DispatchQueue.main.async {
                if !result.ok {
                    GestureHUD.shared.show(title: "Focus Shortcut Failed",
                                           detail: "“\(shortcut)”: \(result.message)")
                }
                completion?(result.ok, result.message)
            }
        }
    }

    nonisolated private static func launch(_ shortcut: String) -> (ok: Bool, message: String) {
        // A Shortcut that waits on UI must not leave Focus in limbo forever.
        // 7.27: the shared runner (stderr drained while it runs, SIGKILL
        // after SIGTERM) instead of a 50 ms sleep loop.
        let result = AOMProcessRunner.run("/usr/bin/shortcuts", ["run", shortcut], timeout: 10, outputLimit: 64 << 10)
        if let launchError = result.launchError { return (false, launchError) }
        if result.timedOut { return (false, "Timed out after 10 seconds") }
        if result.status == 0 { return (true, "") }
        let detail = result.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        return (false, detail.isEmpty ? "Exit status \(result.status)" : String(detail.prefix(200)))
    }
}
