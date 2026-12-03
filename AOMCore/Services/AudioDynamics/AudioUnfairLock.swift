import Foundation
import Darwin
import AudioToolbox

// 7.27: split out of AudioDynamics.swift (one type per file).

/// Priority-donating lock for realtime render paths. A waiting audio thread
/// boosts the owner instead of inverting priority like a plain mutex.
public final class AudioUnfairLock {
    private let storage: UnsafeMutablePointer<os_unfair_lock_s>
    public init() {
        storage = .allocate(capacity: 1)
        storage.initialize(to: os_unfair_lock_s())
    }
    deinit { storage.deinitialize(count: 1); storage.deallocate() }
    public func lock() { os_unfair_lock_lock(storage) }
    public func unlock() { os_unfair_lock_unlock(storage) }
    public func tryLock() -> Bool { os_unfair_lock_trylock(storage) }
}
