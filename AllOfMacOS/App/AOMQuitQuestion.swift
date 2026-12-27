import AOMCore
import AppKit

/// What a window would lose if AOM quit now.
@MainActor
protocol AOMUnsavedWork: AnyObject {
    /// Named as in "“Budget” has changes that aren't saved."; nil without any.
    func unsavedWork(in window: NSWindow) -> String?
}

/// 9.3.1: closing an annotation editor asks about changes that aren't saved,
/// and quitting threw them away: ⌘Q, Restart, a log out. Now it asks once for
/// all windows, when there is somebody to answer.
@MainActor
enum AOMQuitQuestion {
    /// Set by a signal (`kill`, launchd): it has eight seconds, and nobody may
    /// be there.
    static var isSignalled = false
    /// The question was answered before the quit began (Restart).
    private static var isAnswered = false

    /// What a request to quit gets for an answer.
    static func reply() -> NSApplication.TerminateReply {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, !isSignalled, !isAnswered, asksAPerson() else { return .terminateNow }
        return mayQuit() ? .terminateNow : .terminateCancel
    }

    /// Restart asks before it has a new AOM wait for this one to end.
    static func mayRestart() -> Bool {
        isAnswered = PresetManager.isUIPreview || mayQuit()
        return isAnswered
    }

    /// 9.6.2: the restart didn't start, so the next quit asks again.
    static func restartFailed() { isAnswered = false }

    /// A quit that began in AOM, in the Dock or with a log out is a person's.
    /// Another program's (a script that installs the next version) doesn't
    /// wait for an answer: it would wait for good.
    private static func asksAPerson() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEQuitApplication) else { return true }
        let sender = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))?.int32Value ?? 0
        return sender == getpid() || isAPersons(NSRunningApplication(processIdentifier: sender)?.bundleIdentifier)
    }

    /// Pure.
    nonisolated static func isAPersons(_ sender: String?) -> Bool {
        ["com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"].contains(sender ?? "")
    }

    private static func mayQuit() -> Bool {
        let works = unsaved(in: NSApp.windows)
        guard let first = works.first else { return true }
        let alert = NSAlert()
        alert.messageText = question(works.map(\.name))
        alert.informativeText = "They are lost if you quit now."
        alert.addButton(withTitle: "Review…")
        alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return true }
        AOMOverlayActivation.present(first.window)
        return false
    }

    static func unsaved(in windows: [NSWindow]) -> [(name: String, window: NSWindow)] {
        windows.compactMap { window in
            (window.delegate as? AOMUnsavedWork)?.unsavedWork(in: window).map { (name: $0, window: window) }
        }
    }

    /// Pure.
    nonisolated static func question(_ names: [String]) -> String {
        names.count == 1 ? "“\(names[0])” has changes that aren't saved." : "\(names.count) windows have changes that aren't saved."
    }
}
