import CoreGraphics
import Foundation

/// 8.0.2 (Ghidra, AltTab 0001300 row 35 reads one
/// `CGWindowListCopyWindowInfo` snapshot into an array and works from that):
/// window capture's hover test runs against a short-lived snapshot of the
/// on-screen windows instead of asking the window server on every pointer
/// move.
public struct WindowHitSnapshot {
    public struct Identity: Equatable, Sendable {
        public let windowID: UInt32
        public let ownerPID: Int32

        public init(windowID: UInt32, ownerPID: Int32) {
            self.windowID = windowID
            self.ownerPID = ownerPID
        }

        public func matches(windowID: UInt32, ownerPID: Int32?) -> Bool {
            self.windowID == windowID && self.ownerPID == ownerPID
        }
    }

    public struct Candidate: Equatable, Sendable {
        public let identity: Identity
        public var windowID: UInt32 { identity.windowID }
        /// Global, top-left-origin (ScreenCaptureKit) coordinates.
        public let frame: CGRect
        public let appName: String
        public let title: String

        public init(identity: Identity, frame: CGRect, appName: String, title: String) {
            self.identity = identity
            self.frame = frame
            self.appName = appName
            self.title = title
        }
    }

    /// Front to back, as the window server lists them.
    public let candidates: [Candidate]
    public let takenAt: TimeInterval
    /// Long enough to cover a burst of hover events, short enough that a
    /// window that opens or moves while the overlay is up is seen.
    public static let lifetime: TimeInterval = 0.5

    public init(candidates: [Candidate], takenAt: TimeInterval) {
        self.candidates = candidates
        self.takenAt = takenAt
    }

    /// Normal (layer 0) windows with an owner, at least 50 × 50 points.
    public init(windowInfo: [[String: Any]], takenAt: TimeInterval) {
        self.takenAt = takenAt
        candidates = windowInfo.compactMap { info in
            // Read numbers through NSNumber: the window server hands back
            // NSNumber, and a plain Swift Int does not cast to CGWindowID.
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = info[kCGWindowNumber as String] as? NSNumber,
                  let windowID = UInt32(exactly: number.int64Value), windowID != 0,
                  let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
                  let ownerPID = Int32(exactly: owner.int64Value), ownerPID > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width.isFinite, rect.height.isFinite, rect.origin.x.isFinite, rect.origin.y.isFinite,
                  rect.width >= 50, rect.height >= 50 else { return nil }
            return Candidate(identity: Identity(windowID: windowID, ownerPID: ownerPID), frame: rect,
                             appName: (info[kCGWindowOwnerName as String] as? String) ?? "Application",
                             title: (info[kCGWindowName as String] as? String) ?? "")
        }
    }

    /// The frontmost window containing `point`.
    public func hit(_ point: CGPoint) -> Candidate? {
        candidates.first { $0.frame.contains(point) }
    }

    /// A hover snapshot only paints. Commit needs a fresh hit matching the
    /// window and frame the person saw, not a new topmost window at that point.
    public static func confirmed(_ shown: Candidate?, freshlyHit: Candidate?) -> Candidate? {
        guard let shown, let freshlyHit, shown.identity == freshlyHit.identity,
              shown.frame == freshlyHit.frame else { return nil }
        return freshlyHit
    }

    public func isFresh(at now: TimeInterval) -> Bool {
        now >= takenAt && now - takenAt < Self.lifetime
    }

    /// The on-screen windows now.
    public static func current(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> WindowHitSnapshot? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        return WindowHitSnapshot(windowInfo: info, takenAt: now)
    }
}
