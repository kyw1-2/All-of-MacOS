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

/// Runs the user's Focus Shortcuts around a recording (CleanShot's "Do Not
/// Disturb while recording"). The Shortcuts CLI is launched directly, without a
/// shell, so a Shortcut name never needs quoting. A failure is reported once and
/// never blocks or stops the recording.
@MainActor
enum RecordingFocus {
    private static var engaged: Bool { activeEntry != nil }
    /// Runs a Shortcut by name; tests replace it, so no Shortcut ever runs there.
    static var runner: (String, @escaping (Bool) -> Void) -> Void = { name, done in run(name) { ok, _ in done(ok) } }
    /// One after the other: a take that ended at once had Focus turned off
    /// first and on after it (9.6.2).
    nonisolated private static let queue = DispatchQueue(label: "com.kyw.allofmacos.recording.focus", qos: .userInitiated)
    /// The end Shortcut as it was when the take began.
    private static var activeEntry: [String: String]?
    /// Names the end Shortcut while Focus is engaged, so a crash or force
    /// quit mid-recording still turns Focus off at the next launch (3.3.3,
    /// audit CS-37).
    static var journalURL: URL = RecordingSystemState.directory.appendingPathComponent("recording-focus.json")

    static func engage() {
        guard CaptureSettings.recordingFocus, !engaged else { return }
        let previous = AOMCheckedFile.load(journalURL, owner: "Recording Focus") { data in
            let entry = try JSONDecoder().decode([String: String].self, from: data)
            guard entry["offShortcut"] != nil else { throw CocoaError(.fileReadCorruptFile) }
            return entry
        }
        if case .blocked = previous {
            GestureHUD.shared.show(title: "Recording Focus", detail: "Couldn't preserve the previous Focus journal.", kind: .failure)
            return
        }
        let entry = ["offShortcut": CaptureSettings.recordingFocusOffShortcut, "take": UUID().uuidString]
        // Not noted, a crash would leave Focus on for good.
        guard RecordingSystemState.write(entry, to: journalURL) else {
            GestureHUD.shared.show(title: "Recording Focus", detail: "Couldn't save the Focus journal.", kind: .failure)
            return
        }
        activeEntry = entry
        runner(CaptureSettings.recordingFocusOnShortcut) { _ in }
    }

    static func release() {
        guard let entry = activeEntry else { return }
        activeEntry = nil
        turnOff(entry)
    }

    /// After an unexpected exit: run the end Shortcut that was journaled.
    static func recoverAfterUnexpectedExit() {
        guard !engaged, var entry = RecordingSystemState.read(journalURL) else { return }
        // A Shortcut that was renamed or deleted never succeeds: after a few
        // launches it isn't asked for again, nor its failure told again.
        let tries = Int(entry["tries"] ?? "") ?? 0
        guard tries < recoveryTries else { try? FileManager.default.removeItem(at: journalURL); return }
        entry["tries"] = String(tries + 1)
        guard RecordingSystemState.write(entry, to: journalURL) else { return }
        turnOff(entry)
    }
    static let recoveryTries = 3

    private static func turnOff(_ entry: [String: String]) {
        let name = entry["offShortcut"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return }
        let file = journalURL
        runner(name) { ok in
            // A second take may already have ended with the same Shortcut.
            guard ok, RecordingSystemState.read(file) == entry else { return }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Also used by the settings "Test" buttons.
    static func run(_ name: String, completion: ((Bool, String) -> Void)? = nil) {
        let shortcut = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shortcut.isEmpty else { completion?(false, "No Shortcut name"); return }
        queue.async {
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
