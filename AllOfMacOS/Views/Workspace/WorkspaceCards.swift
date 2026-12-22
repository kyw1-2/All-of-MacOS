import AOMCore
import AppKit
import SwiftUI

// Pieces of the home page that others share or tests cover: the greeting, what
// a pin or a quick action does, and what is said when the clipboard history
// can't be saved.

// MARK: - Greeting

enum WorkspaceGreeting {
    /// The first name of an account's full name; nil when it is an account's
    /// short name instead ("kim-yong", "user1") or too long for a heading.
    static func name(_ full: String) -> String? {
        guard let first = full.split(separator: " ").first.map(String.init), first.count <= 12,
              first.allSatisfy(\.isLetter), first.first.map({ $0.isUppercase || !$0.isASCII }) == true else { return nil }
        return first
    }

    static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }
}

// MARK: - Commands

/// A pin that only opens its editor must not advertise a keyboard shortcut
/// for running it. The label, context menu and click share this decision.
struct WorkspacePinnedCommand {
    let canRun: Bool
    let label: String
    let shortcut: String?

    init(_ trigger: Trigger) {
        canRun = trigger.isEnabled && !trigger.actions.isEmpty && !trigger.aomTypesText
        label = canRun ? "Run “\(trigger.displayName)”" : "Open “\(trigger.displayName)” in Automation"
        if canRun, case .keyboardShortcut(let keys) = trigger.input {
            shortcut = keys.displayString
        } else {
            shortcut = nil
        }
    }
}

/// Resolve the command once for the menu, the tile and VoiceOver.
struct WorkspaceCommand {
    let kind: WorkspaceQuickActionKind
    private let engaged: Bool

    init(_ kind: WorkspaceQuickActionKind, recording: Bool, muted: Bool) {
        self.kind = kind
        switch kind {
        case .recordScreen: engaged = recording
        case .muteMicrophone: engaged = muted
        default: engaged = false
        }
    }

    var opensPanel: Bool {
        switch kind {
        case .clipboardHistory, .dropShelf, .windowSwitcher: return true
        default: return false
        }
    }

    var endsRecording: Bool { kind == .recordScreen && engaged }

    var title: String {
        guard engaged else { return kind.title }
        switch kind {
        case .recordScreen: return "Stop Recording"
        case .muteMicrophone: return "Unmute Microphone"
        default: return kind.title
        }
    }

    var symbol: String {
        guard engaged else { return kind.symbol }
        return kind == .muteMicrophone ? "mic" : "stop.fill"
    }

    var help: String { engaged ? title : kind.help }

    func matches(recording: Bool, muted: Bool) -> Bool {
        engaged == Self(kind, recording: recording, muted: muted).engaged
    }
}

// MARK: - Clipboard storage

/// Workspace never authorizes a replacement archive. Even if an old retry
/// button is clicked after the status changes, only the store's transient-only
/// retry is reachable. Clipboard owns the separate recovery confirmation.
enum WorkspaceStorageNotice: Equatable {
    case retry, reading, review

    init?(status: ClipboardStore.StorageStatus, loading: Bool) {
        switch status {
        case .ok: return nil
        case .transientFailure: self = loading ? .reading : .retry
        case .unreadableArchive: self = .review
        }
    }

    var message: String {
        switch self {
        case .retry: return "Clipboard history is locked"
        case .reading: return "Unlocking clipboard history"
        case .review: return "Clipboard history can’t be read"
        }
    }

    var detail: String {
        switch self {
        case .retry: return "New copies are only in memory."
        case .reading: return "New copies are not yet saved."
        case .review: return "Review recovery in Clipboard."
        }
    }

    var actionTitle: String {
        self == .retry ? "Try Again" : "Open Clipboard"
    }

    func perform(openClipboard: () -> Void, retry: () -> Void) {
        switch self {
        case .retry: retry()
        case .reading, .review: openClipboard()
        }
    }
}
