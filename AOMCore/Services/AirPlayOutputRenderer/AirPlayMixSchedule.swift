import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// The mix clock's scheduling rule, kept pure so a virtual clock can drive it
/// in tests. Times are host ticks (mach_absolute_time units in the app, plain
/// nanoseconds in tests).
///
/// Catch-up is bounded by time, not by wake-ups. Until 3.3.0 a late wake
/// rendered at most four blocks (40 ms of audio) and then slept 1 ms, so once
/// wake-ups were delayed by more than 40 ms the clock fell behind however idle
/// the CPU was (audit F12: a release build made 15,840 of 24,000 frames in
/// 0.5 s when every wait overshot by ~190 ms). Now one wake renders every
/// overdue block — at least `minimumBurst`, then, while the thread really
/// runs realtime, as many more as fit in `burstBudget`; a demoted thread is
/// not time-budgeted — up to `maximumBurst`, and never a block ahead of real
/// time.
public struct AirPlayMixSchedule: Equatable {
    public let period: UInt64
    /// Beyond this lateness (sleep, debugger) the backlog is stale: realign.
    public let realign: UInt64
    /// Overdue blocks always rendered per wake (the pre-3.3.1 burst).
    public let minimumBurst: Int
    /// Wall time a wake may keep rendering beyond `minimumBurst`.
    public let burstBudget: UInt64
    /// Hard cap on blocks per wake.
    public let maximumBurst: Int
    public private(set) var next: UInt64

    public init(start: UInt64, period: UInt64, realign: UInt64, minimumBurst: Int, burstBudget: UInt64, maximumBurst: Int) {
        self.period = max(1, period)
        self.realign = realign
        self.minimumBurst = max(1, minimumBurst)
        self.burstBudget = burstBudget
        self.maximumBurst = max(self.minimumBurst, maximumBurst)
        next = start
    }

    /// The thread woke at `now` (at or after `next`): how late it is, and
    /// whether the schedule had to realign.
    public mutating func wake(at now: UInt64) -> (late: UInt64, realigned: Bool) {
        guard now >= next else { return (0, false) }
        let late = now - next
        guard late > realign else { return (late, false) }
        next = now
        return (late, true)
    }

    /// Whether this wake renders another block.
    ///
    /// `realtime` is how the scheduler really runs the mix thread, read back
    /// after the promotion (`AirPlayMixScheduling`), not the promotion's
    /// return value. A time-constraint thread keeps each burst inside
    /// `burstBudget`, so it never overruns the realtime constraint it asked
    /// for. A thread the host demoted to timeshare (a background-throttled
    /// process: audit F12 measured priority 4 and every wake-up ~120–200 ms
    /// late) has no constraint to honour and is preempted like any other
    /// thread, so it renders every overdue block up to `maximumBurst`; with a
    /// time budget it would starve the bridge whenever a block costs more
    /// than the budget allows per wake-up (a debug build: ~5 ms per block).
    public func shouldRender(now: UInt64, burstStart: UInt64, rendered: Int, realtime: Bool = true) -> Bool {
        guard next <= now, rendered < maximumBurst else { return false }
        return rendered < minimumBurst || !realtime || now &- burstStart < burstBudget
    }

    /// How far the clock is behind real time at `now` (0 when caught up).
    public func lag(at now: UInt64) -> UInt64 { now > next ? now - next : 0 }

    public mutating func didRender() { next += period }

    /// When to wake again: the next block's deadline, or after `pause` if
    /// the burst ended while still behind.
    public func resume(after now: UInt64, pause: UInt64) -> UInt64 { next > now ? next : now + pause }
}
