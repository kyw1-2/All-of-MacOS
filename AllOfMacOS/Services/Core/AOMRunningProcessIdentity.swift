import AppKit

/// The identity of a running application for work that crosses an asynchronous
/// window or menu-item read. NSRunningApplication's documented equality, not
/// just its PID or bundle ID, identifies one running application. Retaining this
/// object is harmless after termination; its mutable window state is not cached.
public struct AOMRunningProcessIdentity: Equatable, @unchecked Sendable {
    private let app: NSRunningApplication
    public let pid: pid_t

    public init(_ app: NSRunningApplication) {
        self.app = app
        self.pid = app.processIdentifier
    }

    public static func capture(_ pid: pid_t) -> Self? {
        guard pid > 0, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return nil }
        return Self(app)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && lhs.app.isEqual(rhs.app)
    }

    /// A process that terminated during the read is no longer its owner, even
    /// if the same PID or the same bundle name has subsequently been reused.
    public var isCurrent: Bool {
        guard pid > 0, !app.isTerminated, let now = NSRunningApplication(processIdentifier: pid) else { return false }
        return !now.isTerminated && app.isEqual(now)
    }
}
