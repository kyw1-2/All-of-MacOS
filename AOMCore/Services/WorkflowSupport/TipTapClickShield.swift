import AppKit
import SwiftUI
import IOKit.ps

// 7.27: split out of WorkflowSupport.swift (one type per file).

/// Suppress at most one residual native click immediately following a TipTap.
/// The old two-second window also swallowed unrelated intentional mouse clicks
/// after navigating web pages. Failing open matters more than a late residual.
public struct TipTapClickShield {
    private var device: UInt64?
    private var hardDeadline: TimeInterval = 0
    private var releasedAt: TimeInterval?
    private var consumed = false
    public mutating func arm(device: UInt64, now: TimeInterval) {
        self.device = device; hardDeadline = now + 0.15; releasedAt = nil; consumed = false
    }
    public mutating func observe(device: UInt64, count: Int, now: TimeInterval) {
        guard self.device == device, releasedAt == nil, count == 0 else { return }
        releasedAt = now
    }
    public func contains(_ now: TimeInterval) -> Bool {
        device != nil && !consumed && now < min(hardDeadline, releasedAt.map { $0 + 0.06 } ?? hardDeadline)
    }
    public mutating func consumeClick(at now: TimeInterval) -> Bool {
        guard contains(now) else { return false }
        consumed = true
        return true
    }
    public mutating func reset() { device = nil; hardDeadline = 0; releasedAt = nil; consumed = false }

    public init() {}
}
