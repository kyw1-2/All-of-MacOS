import AOMCore
import AppKit
import ApplicationServices

/// Where text goes that is typed a moment after it was asked for (9.6.2): the
/// app that was in front then and, when the app tells, its field. A password
/// that waited for Touch ID went to whatever was in front when it was ready.
struct TypingTarget {
    let app: NSRunningApplication
    private let field: AXUIElement?

    /// The app in front now, with its focused field.
    static func current() -> TypingTarget? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated else { return nil }
        return TypingTarget(app: app, field: AOMAX.focusedElement(timeout: 0.25, pid: app.processIdentifier))
    }

    static func isInFront(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return true }
        return !app.isTerminated && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    var isInFront: Bool { Self.isInFront(app) }

    /// The same field of the same app. One that was known and can't be found
    /// again counts as gone.
    var isSame: Bool {
        guard isInFront else { return false }
        guard let field else { return true }
        return AOMAX.focusedElement(timeout: 0.25, pid: app.processIdentifier).map { CFEqual($0, field) } ?? false
    }

    /// Asks again for a second: the Touch ID sheet takes a moment to go.
    @MainActor
    func whenBack(tries: Int = 20, _ then: @escaping @MainActor (Bool) -> Void) {
        if isSame { then(true); return }
        guard tries > 0, !app.isTerminated else { then(false); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated { whenBack(tries: tries - 1, then) }
        }
    }
}
