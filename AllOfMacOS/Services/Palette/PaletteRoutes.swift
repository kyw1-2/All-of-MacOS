import AppKit
import CoreAudio
import Combine
import Darwin

// AOM 6.7: the launcher's screens (Raycast's navigation stack).
//
// 6.6 could only act on an app after its name was typed, and Uninstall…
// left the launcher for System Tools. A command now opens a screen of its
// own in the same panel — Kill Apps lists the running apps, Uninstall App
// the installed ones, then a review, a confirmation and the result — and
// esc steps back one screen with the search and the selected row the
// screen below had (docs/design-6.7-launcher.md, the Codex spec of
// 2026-11-20). Destructive steps ask inside the panel with Cancel selected.

// MARK: - Kill Apps

// MARK: - Uninstall App

// MARK: - Sound devices

// MARK: - System commands

// MARK: - Durations

// MARK: - Screen state

// MARK: - Menu bar items (Ice's search, from the Oracle REA report 2026-11-14 §3, §7.4)
