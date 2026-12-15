import Foundation

/// 8.0.2 (Ghidra, Mos 0002000 row 49 compares the frontmost bundle ID with a
/// stored list): reversing and smoothing keep separate per-app exceptions.
public struct ScrollAppPolicy: Equatable, Sendable {
    public var reverseExceptions: Set<String>
    public var smoothExceptions: Set<String>

    public init(reverseExceptions: Set<String> = [], smoothExceptions: Set<String> = []) {
        self.reverseExceptions = reverseExceptions
        self.smoothExceptions = smoothExceptions
    }

    /// Only when a list is set does the tap need to know the frontmost app.
    public var needsFrontmostApp: Bool { !reverseExceptions.isEmpty || !smoothExceptions.isEmpty }

    public func allowsReverse(in bundleID: String?) -> Bool {
        guard let bundleID else { return true }
        return !reverseExceptions.contains(bundleID)
    }

    public func allowsSmoothing(in bundleID: String?) -> Bool {
        guard let bundleID else { return true }
        return !smoothExceptions.contains(bundleID)
    }
}
