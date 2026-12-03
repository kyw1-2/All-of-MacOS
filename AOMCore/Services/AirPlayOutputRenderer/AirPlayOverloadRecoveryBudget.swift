import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// Bounded across output replacements, so a troubled HomePod cannot trigger
/// a rapid stop/reattach loop. The engine's existing retry policy separately
/// limits automatic tap reattachment.
public struct AirPlayOverloadRecoveryBudget {
    public static let minimumInterval: TimeInterval = 30
    public static let windowSeconds: TimeInterval = 600
    public static let maximumAttempts = 6
    private var attempts: [TimeInterval] = []
    private var latestSeenAt: TimeInterval = -.infinity

    public mutating func allow(now: TimeInterval) -> Bool {
        guard now.isFinite, now >= latestSeenAt else { return false }
        latestSeenAt = now
        attempts.removeAll { now - $0 > Self.windowSeconds }
        guard attempts.count < Self.maximumAttempts,
              attempts.last.map({ now - $0 >= Self.minimumInterval }) ?? true else { return false }
        attempts.append(now)
        return true
    }

    public init() {}
}
