import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// Weak entries retain ordering while a renderer or its queued teardown lives,
/// without retaining a queue forever for every transient CoreAudio device ID.
public enum AirPlayDeviceQueues {
    private final class Entry {
        weak var queue: DispatchQueue?
        init(_ queue: DispatchQueue) { self.queue = queue }
    }
    private static let lock = NSLock()
    private static var entries: [AudioDeviceID: Entry] = [:]
    public static func queue(for deviceID: AudioDeviceID) -> DispatchQueue {
        lock.lock(); defer { lock.unlock() }
        if let queue = entries[deviceID]?.queue { return queue }
        entries = entries.filter { $0.value.queue != nil }
        let queue = DispatchQueue(label: "com.kyw.aom.airplay.\(deviceID)", qos: .userInteractive)
        entries[deviceID] = Entry(queue)
        return queue
    }
}
