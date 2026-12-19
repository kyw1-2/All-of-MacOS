import AOMCore
import Foundation
import AudioToolbox
import CoreAudio
import Darwin

/// What one mix thread measured about itself (audit F12): when it was asked
/// to start, when it first ran and first mixed, and every wake-up's lateness
/// and output, so start-up cost and sustained supply are read separately.
/// Only the mix thread writes, through atomics allocated before it starts;
/// diagnostics and tests read at any time.
final class AirPlayMixTimeline {
    struct Wake: Equatable {
        /// Host time of the wake-up (CLOCK_UPTIME_RAW nanoseconds).
        var at: UInt64
        /// How far behind its schedule the thread woke.
        var late: UInt64
        /// Blocks this wake-up rendered, and blocks rendered since start.
        var rendered: Int
        var totalBlocks: UInt64
        /// Time spent rendering, and how far behind real time the clock
        /// still was when the burst ended (0: caught up). Microsecond
        /// resolution.
        var burst: UInt64
        var lagAfter: UInt64
        /// How the scheduler ran the thread at this wake-up.
        var realtime: Bool
        var realigned: Bool
    }

    /// Wake-ups kept: 2.56 s at one per period, much longer when throttled.
    static let capacity = 256
    /// A wake-up this late is counted as throttled.
    static let lateWakeNanoseconds: UInt64 = 20_000_000

    let startRequested = AudioAtomicCounter()
    let threadRunning = AudioAtomicCounter()
    let firstMix = AudioAtomicCounter()
    let lateWakes = AudioAtomicCounter()
    /// Wake-ups whose burst ended still behind (time budget or block cap).
    let budgetLimitedWakes = AudioAtomicCounter()
    /// The latest scheduler reading, packed (`AirPlayMixScheduling.pack`).
    private let schedulingWord = AudioAtomicCounter()
    private let slotAt: [AudioAtomicCounter]
    private let slotLate: [AudioAtomicCounter]
    private let slotCounts: [AudioAtomicCounter]
    private let slotTiming: [AudioAtomicCounter]
    private let written = AudioAtomicCounter()
    private static let blockMask: UInt64 = (1 << 40) - 1

    init() {
        slotAt = (0..<Self.capacity).map { _ in AudioAtomicCounter() }
        slotLate = (0..<Self.capacity).map { _ in AudioAtomicCounter() }
        slotCounts = (0..<Self.capacity).map { _ in AudioAtomicCounter() }
        slotTiming = (0..<Self.capacity).map { _ in AudioAtomicCounter() }
    }

    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    func note(_ reading: AirPlayMixScheduling.Reading?) {
        schedulingWord.store(AirPlayMixScheduling.pack(reading))
    }

    var scheduling: AirPlayMixScheduling.Reading? { AirPlayMixScheduling.unpack(schedulingWord.load()) }

    /// Mix thread only. The wake-up time is written last, so a reader that
    /// sees the same time before and after reading a slot read one record.
    func record(_ wake: Wake) {
        let index = written.load()
        let slot = Int(index % UInt64(Self.capacity))
        slotAt[slot].store(0)
        slotLate[slot].store(wake.late)
        slotCounts[slot].store(min(wake.totalBlocks, Self.blockMask) | UInt64(min(max(wake.rendered, 0), 0xFFFF)) << 40
                               | (wake.realtime ? 1 << 56 : 0) | (wake.realigned ? 1 << 57 : 0))
        slotTiming[slot].store(min(wake.burst / 1000, 0xFFFF_FFFF) << 32 | min(wake.lagAfter / 1000, 0xFFFF_FFFF))
        slotAt[slot].store(max(1, wake.at))
        written.store(index + 1)
    }

}
