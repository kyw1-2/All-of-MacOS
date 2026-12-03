import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// A safety fuse for repeated receiver HAL deadline errors that do not
/// reproduce as app-capture underruns. Network outputs use a native sender
/// after two separately observed episodes in a five-minute window.
public struct AirPlayNativeFallbackPolicy {
    public static let windowSeconds: TimeInterval = 300
    public static let requiredEpisodes = 2
    private var episodes: [TimeInterval] = []
    private var lastAt: TimeInterval = -.infinity

    public mutating func observe(episode: Bool, now: TimeInterval) -> Bool {
        guard now.isFinite, now >= lastAt else { return false }
        lastAt = now
        episodes.removeAll { now - $0 > Self.windowSeconds }
        guard episode else { return false }
        episodes.append(now)
        if episodes.count >= Self.requiredEpisodes {
            episodes.removeAll()
            return true
        }
        return false
    }

    public init() {}
}
