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

/// CleanShot's "Hide desktop icons while recording" (3.3.3, §10 CS-옵션):
/// opt-in, through Finder's `CreateDesktop` preference and a Finder restart.
/// The previous value is journaled before anything changes, and put back on
/// stop, on cancel, on a failed start and, after a crash, at the next launch.
/// Icons the user had already hidden are left alone and never shown.
@MainActor
final class RecordingDesktopIcons {
    struct Finder {
        /// Finder's `CreateDesktop`; nil when never set (icons shown).
        var read: () -> Bool?
        /// Sets `CreateDesktop`, or removes it for nil, and synchronizes.
        var write: (Bool?) -> Void
        var restart: () -> Void

        static let system = Finder(
            read: {
                let value = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
                if let flag = value as? Bool { return flag }
                if let text = value as? String { return !["0", "false", "no"].contains(text.lowercased()) }
                return nil
            },
            write: { value in
                guard !PresetManager.isRunningTests else { return }
                CFPreferencesSetAppValue("CreateDesktop" as CFString, value.map { $0 as CFBoolean }, "com.apple.finder" as CFString)
                CFPreferencesAppSynchronize("com.apple.finder" as CFString)
            },
            restart: {
                guard !PresetManager.isRunningTests else { return }
                // Finder relaunches itself; a failure means it was not running.
                AOMSystemRestarter.restartSoon(["Finder"])
            })
    }

    static let shared = RecordingDesktopIcons(
        journal: RecordingSystemState.directory.appendingPathComponent("recording-desktop-icons.json"), finder: .system)

    let journal: URL
    var finder: Finder

    init(journal: URL, finder: Finder) {
        self.journal = journal
        self.finder = finder
    }

    /// The icons are hidden by AOM and not yet put back.
    var isHidingIcons: Bool { FileManager.default.fileExists(atPath: journal.path) }

    /// Hides the icons when they are showing. True when it changed something.
    @discardableResult
    func hide() -> Bool {
        guard !isHidingIcons, !AOMPathPolicy.isSymlink(journal) else { return false }
        let current = finder.read()
        guard current ?? true else { return false }
        var entry: [String: String] = [:]
        if let current { entry["previous"] = current ? "true" : "false" }
        // No journal, no change: a crash could not undo it.
        guard RecordingSystemState.write(entry, to: journal) else { return false }
        finder.write(false)
        finder.restart()
        return true
    }

    /// Puts back what `hide()` changed; does nothing without a journal.
    func restore() {
        guard isHidingIcons else { return }
        let entry = RecordingSystemState.read(journal)
        let previous = ["true": true, "false": false][entry?["previous"] ?? ""]
        let current = finder.read()
        // `hide()` writes a journal only while the icons show, so one that can't
        // be read still says that they have to come back (9.17). Left alone, the
        // desktop stayed empty for good, with nothing in AOM to fill it again.
        // What the setting was isn't known then: one that shows them stays.
        if previous == nil, entry?.isEmpty != true, current ?? true {
            try? FileManager.default.removeItem(at: journal)
            return
        }
        if (current ?? true) != (previous ?? true) {
            finder.write(previous)
            finder.restart()
        } else if current != previous {
            finder.write(previous)
        }
        try? FileManager.default.removeItem(at: journal)
    }
}
