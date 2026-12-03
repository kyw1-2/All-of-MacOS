import AppKit
import Combine

// 7.27: split out of WindowManager.swift (one type per file).

/// A total time budget for a run of Accessibility requests made on main
/// (3.3.2 review): each request waits at most `perRequest` and never past the
/// deadline, so one slow app cannot stall the trackpad frames queued behind
/// the walk. Timeouts are always set on the element being asked: on the
/// system-wide element `AXUIElementSetMessagingTimeout` changes the timeout
/// of every Accessibility call in the process (AXUIElement.h), so AOM never
/// sets it there.
public struct AXDeadline {
    public let perRequest: Float
    public let deadline: TimeInterval

    public init(perRequest: Float = 0.25, budget: TimeInterval, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        self.perRequest = perRequest
        self.deadline = now + max(0, budget)
    }

    /// The timeout the next request may use, or nil once less than 5 ms of
    /// the budget is left.
    public func timeout(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Float? {
        let remaining = deadline - now
        guard remaining > 0.005 else { return nil }
        return Float(min(Double(perRequest), remaining))
    }

    /// Bounds the next request on `element`; false once the budget is spent.
    public func allow(_ element: AXUIElement) -> Bool {
        guard let timeout = timeout() else { return false }
        AXUIElementSetMessagingTimeout(element, timeout)
        return true
    }

    public var isSpent: Bool { timeout() == nil }
}
