import AOMCore
import AppKit
import ApplicationServices

/// Where text goes that is typed a moment after it was asked for (9.6.2): the
/// app and the confirmed field that were in front then. A password
/// that waited for Touch ID went to whatever was in front when it was ready.
struct TypingTarget {
    let app: NSRunningApplication
    private let field: AXUIElement

    /// The app in front now, with its focused field.
    static func current() -> TypingTarget? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              let field = AOMAX.focusedElement(timeout: 0.25, pid: app.processIdentifier),
              isInFront(app) else { return nil }
        return TypingTarget(app: app, field: field)
    }

    static func isInFront(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return true }
        return !app.isTerminated && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    var isInFront: Bool { Self.isInFront(app) }

    /// Same process is not enough for secrets: two text fields in one app
    /// are distinct destinations. AX refusal or timeout is not a match.
    static func matches(_ expected: AXUIElement, actual: AXUIElement?) -> Bool {
        actual.map { CFEqual($0, expected) } ?? false
    }

    var isSame: Bool {
        guard isInFront, AXIsProcessTrusted() else { return false }
        let current = AOMAX.focusedElement(timeout: 0.08, pid: app.processIdentifier)
        return Self.matches(field, actual: current) && isInFront
    }

    /// Asks again for a second: the Touch ID sheet takes a moment to go.
    @MainActor
    func whenBack(tries: Int = 20, isCancelled: @escaping () -> Bool = { false }, _ then: @escaping @MainActor (Bool) -> Void) {
        guard !isCancelled(), !app.isTerminated else { then(false); return }
        if isSame { then(true); return }
        guard tries > 0 else { then(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated { whenBack(tries: tries - 1, isCancelled: isCancelled, then) }
        }
    }
}
