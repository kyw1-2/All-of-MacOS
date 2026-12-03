import AOMCore
import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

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
        var end: UInt64 { at + burst }
    }

    struct SustainedRate: Equatable {
        var framesPerSecond: Double
        /// Host time covered, nanoseconds, and wake-ups in that span.
        var span: UInt64
        var wakes: Int
        /// The largest lag any of those wake-ups left behind.
        var worstLagAfterWake: UInt64
    }

    struct Report {
        /// `start()` to the thread running, and to its first block, ns.
        var threadStart: UInt64?
        var firstMix: UInt64?
        /// Host times of `start()` and of the first block.
        var startRequestedAt: UInt64?
        var firstMixAt: UInt64?
        var wakes: [Wake]
        var lateWakes: UInt64
        var budgetLimitedWakes: UInt64
        var scheduling: AirPlayMixScheduling.Reading?

        /// Supply after the warm-up: from the first wake-up that ends at least
        /// `warmUp` after the first block to the last one recorded.
        func sustainedRate(warmUp: UInt64, blockFrames: Int = AirPlayMixThread.blockFrames) -> SustainedRate? {
            guard let firstMixAt else { return nil }
            return AirPlayMixTimeline.sustainedRate(of: wakes, after: firstMixAt + warmUp, blockFrames: blockFrames)
        }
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

    /// The recorded wake-ups, oldest first.
    var wakes: [Wake] {
        let end = written.load()
        let first = end > UInt64(Self.capacity) ? end - UInt64(Self.capacity) : 0
        var result: [Wake] = []
        result.reserveCapacity(Int(end - first))
        for index in first..<end {
            let slot = Int(index % UInt64(Self.capacity))
            let at = slotAt[slot].load()
            guard at != 0 else { continue }
            let late = slotLate[slot].load(), counts = slotCounts[slot].load(), timing = slotTiming[slot].load()
            // Rewritten while being read: skip it.
            guard slotAt[slot].load() == at else { continue }
            result.append(Wake(at: at, late: late, rendered: Int(counts >> 40 & 0xFFFF),
                               totalBlocks: counts & Self.blockMask, burst: (timing >> 32) * 1000,
                               lagAfter: (timing & 0xFFFF_FFFF) * 1000,
                               realtime: counts & (1 << 56) != 0, realigned: counts & (1 << 57) != 0))
        }
        // A slot rewritten completely between reads holds a newer wake-up.
        result.sort { $0.at < $1.at }
        return result
    }

    func report() -> Report {
        let requested = startRequested.load(), running = threadRunning.load(), mixed = firstMix.load()
        func since(_ value: UInt64) -> UInt64? { requested != 0 && value >= requested ? value - requested : nil }
        return Report(threadStart: since(running), firstMix: since(mixed),
                      startRequestedAt: requested == 0 ? nil : requested, firstMixAt: mixed == 0 ? nil : mixed,
                      wakes: wakes, lateWakes: lateWakes.load(), budgetLimitedWakes: budgetLimitedWakes.load(),
                      scheduling: scheduling)
    }

    /// Frames per second between the first wake-up that ends at or after
    /// `start` and the last one, measured at burst ends: there the clock has
    /// either caught up (at most one block ahead) or says how far behind it
    /// is, so the figure does not depend on when anyone looked.
    static func sustainedRate(of wakes: [Wake], after start: UInt64, blockFrames: Int) -> SustainedRate? {
        guard let firstIndex = wakes.firstIndex(where: { $0.end >= start }), let last = wakes.last else { return nil }
        let first = wakes[firstIndex]
        guard last.end > first.end, last.totalBlocks >= first.totalBlocks else { return nil }
        let frames = Double(last.totalBlocks - first.totalBlocks) * Double(blockFrames)
        let span = last.end - first.end
        let lag = wakes[firstIndex...].map(\.lagAfter).max() ?? 0
        return SustainedRate(framesPerSecond: frames * 1e9 / Double(span), span: span,
                             wakes: wakes.count - firstIndex, worstLagAfterWake: lag)
    }
}
