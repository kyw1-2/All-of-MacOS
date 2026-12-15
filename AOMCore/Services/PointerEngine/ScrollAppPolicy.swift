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

/// Extra synthetic ticks belong to one observed foreground process, not
/// merely its bundle ID. A launch/switch/disappearance discards the tail.
public struct ScrollSmoothingFence {
    public struct Foreground: Equatable, Sendable {
        public let pid: Int32
        public let bundleID: String?

        public init(pid: Int32, bundleID: String?) {
            self.pid = pid
            self.bundleID = bundleID
        }
    }

    public private(set) var foreground: Foreground?
    private var burstOwner: Foreground?

    public init() {}

    @discardableResult
    public mutating func observe(_ next: Foreground?) -> Bool {
        guard foreground != next else { return false }
        foreground = next
        end()
        return true
    }

    public mutating func begin(policy: ScrollAppPolicy) -> Bool {
        end()
        guard let foreground, policy.allowsSmoothing(in: foreground.bundleID) else { return false }
        burstOwner = foreground
        return true
    }

    public func canEmit(policy: ScrollAppPolicy) -> Bool {
        guard let burstOwner, burstOwner == foreground else { return false }
        return policy.allowsSmoothing(in: burstOwner.bundleID)
    }

    public mutating func end() { burstOwner = nil }
}
