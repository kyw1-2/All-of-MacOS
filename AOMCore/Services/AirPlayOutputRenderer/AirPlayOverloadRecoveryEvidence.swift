import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// Device-queue-only detector for sustained failures, not isolated HAL gaps.
/// A short device-wide miss is already handled by the PCM bridge. Recreating
/// all taps after each miss added seconds of interruption and did not prevent
/// the next shared HomePod/Chrome HAL fault in the observed 3.4.5 session.
public struct AirPlayOverloadRecoveryEvidence {
    public static let minimumGapFrames: UInt64 = 128
    public static let correlationSeconds: TimeInterval = 2
    public static let startupGraceSeconds: TimeInterval = 8
    public static let sustainedWindowSeconds: TimeInterval = 10
    public static let requiredEpisodes = 3
    private var seenOverloads: UInt64 = 0
    private var seenGaps: UInt64 = 0
    private var seenGapFrames: UInt64 = 0
    private var overloadAt: TimeInterval = -.infinity
    private var severeGapAt: TimeInterval = -.infinity
    private var episodes: [TimeInterval] = []
    private var lastObservation: TimeInterval = -.infinity
    /// One correlated overload + missed HAL cycle, even when the stronger
    /// sustained-episode threshold has not been reached.
    public private(set) var lastEpisodeObserved = false

    public mutating func observe(overloads: UInt64, gaps: UInt64, gapFrames: UInt64,
                          now: TimeInterval, startedAt: TimeInterval) -> Bool {
        lastEpisodeObserved = false
        guard now.isFinite, startedAt.isFinite else { return false }
        if now < lastObservation || overloads < seenOverloads || gaps < seenGaps || gapFrames < seenGapFrames {
            overloadAt = -.infinity
            severeGapAt = -.infinity
            episodes.removeAll(keepingCapacity: true)
        }
        lastObservation = now
        if overloads > seenOverloads { overloadAt = now }
        if gaps > seenGaps && gapFrames >= seenGapFrames &&
            gapFrames - seenGapFrames >= Self.minimumGapFrames { severeGapAt = now }
        seenOverloads = overloads
        seenGaps = gaps
        seenGapFrames = gapFrames
        guard now - startedAt >= Self.startupGraceSeconds else {
            overloadAt = -.infinity
            severeGapAt = -.infinity
            episodes.removeAll(keepingCapacity: true)
            return false
        }
        episodes.removeAll { now - $0 > Self.sustainedWindowSeconds }
        guard now - overloadAt <= Self.correlationSeconds,
              now - severeGapAt <= Self.correlationSeconds else { return false }
        // Both sides of an episode are consumed, regardless of restart budget.
        overloadAt = -.infinity
        severeGapAt = -.infinity
        episodes.append(now)
        lastEpisodeObserved = true
        guard episodes.count >= Self.requiredEpisodes else { return false }
        episodes.removeAll(keepingCapacity: true)
        return true
    }

    public init() {}
}
