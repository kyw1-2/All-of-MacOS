import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// Holds a latency-critical process activity while an AirPlay output runs
/// (crackle audit 3.3.2, follow-up). Nothing in AOM asked for one, so App Nap
/// and timer coalescing could demote the mix clock whenever AOM's windows were
/// hidden: the audit measured wake-ups 120–200 ms late. Idempotent; begin and
/// end are called from the output's device queue, never from the mix or HAL
/// thread. The closures are injectable for tests.
public final class AirPlayNapGuard {
    public typealias Begin = (String) -> NSObjectProtocol
    public typealias End = (NSObjectProtocol) -> Void
    /// 3.3.2 review: `.userInitiated` includes idle-sleep prevention
    /// (NSActivityIdleSystemSleepDisabled), redundant while coreaudiod and
    /// AirPlayXPCHelper already hold the Mac awake for the AirPlay IO. The
    /// variant without it keeps App Nap and timer coalescing away.
    public static let options: ProcessInfo.ActivityOptions = [.userInitiatedAllowingIdleSystemSleep, .latencyCritical]
    private let reason: String
    private let begin: Begin
    private let end: End
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    public init(reason: String,
         begin: @escaping Begin = { ProcessInfo.processInfo.beginActivity(options: AirPlayNapGuard.options, reason: $0) },
         end: @escaping End = { ProcessInfo.processInfo.endActivity($0) }) {
        self.reason = reason
        self.begin = begin
        self.end = end
    }
    deinit { release() }

    public var isHeld: Bool { lock.lock(); defer { lock.unlock() }; return token != nil }

    public func acquire() {
        lock.lock(); defer { lock.unlock() }
        guard token == nil else { return }
        token = begin(reason)
    }

    public func release() {
        lock.lock()
        let held = token
        token = nil
        lock.unlock()
        if let held { end(held) }
    }
}
