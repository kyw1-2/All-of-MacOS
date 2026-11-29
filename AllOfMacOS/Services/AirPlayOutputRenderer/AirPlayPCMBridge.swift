import Foundation
import AudioToolbox
import CoreAudio
import Darwin

// 7.27: split out of AirPlayOutputRenderer.swift (one type per file).

/// A bounded, preallocated PCM queue between the local mix clock and AirPlay's
/// device clock. The HAL callback never runs DSP, dispatches work, or waits.
///
/// 3.4.5: the local target is 120 ms (was 150 ms). Reducing the PCM queue
/// does not change the HAL's 128-frame callback size, so retained adaptive
/// headroom protects against producer lateness. When the mix clock reports
/// a late wake-up (a demoted or throttled mix thread) the target rises to
/// twice that lateness plus two blocks and the device slice, up to 400 ms —
/// AirPlay itself buffers about 2 s — and decays over about half a minute.
/// The queue's controller moves the level there within ±0.2 %, and an
/// underrun re-primes to the raised target at once.
final class AirPlayPCMBridge {
    static let baseTargetFrames = 5760
    static let maximumTargetFrames = 19200
    /// Maximum single discontinuity repaired by a skip rather than a
    /// disruptive full output restart (20 ms at the output clock).
    static let maximumClockSkipSeconds = 0.020
    /// Seconds for a lateness-raised target to decay by about 63 %.
    static let latenessDecaySeconds = 30.0
    private let queue: StereoPCMQueue
    private let outputRateBits = AudioAtomicCounter(Double(48000).bitPattern)
    private let targetValue = AudioAtomicCounter(UInt64(AirPlayPCMBridge.baseTargetFrames))
    private let deviceFramesValue = AudioAtomicCounter(128)
    /// Nanoseconds; raised by the mix thread, taken by the HAL callback.
    private let producerLateness = AudioAtomicCounter()
    private let effectiveTarget = AudioAtomicCounter(UInt64(AirPlayPCMBridge.baseTargetFrames))
    // HAL-callback-owned.
    private var latenessFrames: Double = 0
    private let callbackTick = AudioAtomicCounter()
    private let audioTick = AudioAtomicCounter()
    private let invalid = AudioAtomicCounter()
    private let secondsPerTick: Double

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        secondsPerTick = Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
        queue = StereoPCMQueue(capacity: 96000, events: events)
    }

    /// The HAL thread's event ring (3.3.3, A03): cycle gaps, and the queue's
    /// trims, underruns and clears; read by `AudioEventLog`.
    let events = AudioEventRing(capacity: 64)

    static func target(outputRate: Double, deviceFrames: Int) -> Int {
        let rate = outputRate.isFinite && outputRate > 0 ? outputRate : 48000
        return min(48000, max(baseTargetFrames, Int(ceil(Double(max(1, deviceFrames)) * 48000 / rate)) * 3))
    }

    /// The level the queue is steered to: the floor, or what the observed
    /// mix-clock lateness needs, capped at 400 ms.
    static func adaptiveTarget(base: Int, latenessFrames: Double, deviceFrames: Int, outputRate: Double) -> Int {
        let slice = Double(max(1, deviceFrames)) * 48000 / max(1, outputRate)
        let needed = 2 * latenessFrames + Double(2 * AirPlayMixThread.blockFrames) + slice
        return min(maximumTargetFrames, max(base, Int(needed.rounded(.up))))
    }

    /// Setup, or while the HAL callback is stopped.
    func configure(outputRate: Double, deviceFrames: Int) {
        outputRateBits.store(outputRate.bitPattern)
        deviceFramesValue.store(UInt64(max(1, deviceFrames)))
        targetValue.store(UInt64(Self.target(outputRate: outputRate, deviceFrames: deviceFrames)))
    }
    /// A new device format while the HAL callback is stopped: the queued
    /// audio fades out and the stream restarts at the new rate.
    func reconfigure(outputRate: Double, deviceFrames: Int) {
        configure(outputRate: outputRate, deviceFrames: deviceFrames)
        queue.requestClear()
    }
    /// A buffer-size change only moves the target; safe while running.
    func updateDeviceFrames(_ frames: Int) {
        deviceFramesValue.store(UInt64(max(1, frames)))
        targetValue.store(UInt64(Self.target(outputRate: Double(bitPattern: outputRateBits.load()), deviceFrames: frames)))
    }
    /// The mix thread woke this late (nanoseconds).
    func noteMixLateness(_ nanoseconds: UInt64) { producerLateness.raise(to: nanoseconds) }
    func prime() { queue.prime(frames: Int(targetValue.load())) }
    var health: (lastCallback: TimeInterval, lastAudio: TimeInterval, invalidFormat: Bool) {
        (Double(callbackTick.load()) * secondsPerTick, Double(audioTick.load()) * secondsPerTick, invalid.load() != 0)
    }
    /// Device cycles the HAL skipped (each a click on the receiver), and the
    /// frames they cover, from gaps in the device's sample time. 3.3.1 showed
    /// "skipping cycle due to overload" in the log and nothing in its own
    /// diagnostics; these make the overload visible in audio-health.json.
    private let cycleGaps = AudioAtomicCounter()
    private let gapFrames = AudioAtomicCounter()
    // HAL-callback-owned.
    private var lastSampleTime: Double = -1
    private var lastCallbackFrames = 0
    /// Cycles the HAL skipped so far (any thread).
    var deviceCycleGaps: UInt64 { cycleGaps.load() }
    var deviceGapFrames: UInt64 { gapFrames.load() }

    /// 3.3.3 (A01): after a gap the device has just played a hole (the HAL
    /// skipped AOM's cycle; on the HomePod tested, coreaudiod reports these as
    /// safety violations at its fixed 128-frame IO with no safety offset).
    /// The edge into the hole happened before AOM could know of it. The way
    /// out is shaped: the next output fades in from silence while the PCM
    /// queue advances its playhead for the missing device-clock interval,
    /// fading the held tail out and the new timeline in without a second pull. Large discontinuities
    /// are still handled by the bounded output recovery policy.
    static let gapFadeSeconds = 0.005
    // HAL-callback-owned.
    private var gapFadeIndex = 0
    private var gapFadeLength = 0
    private let gapFadeIns = AudioAtomicCounter()
    /// 3.3.3 (A01): what the HAL callback costs, in host ticks: the worst
    /// callback, the sum and the count (two clock reads and three atomic
    /// updates per callback).
    private let costMaxTicks = AudioAtomicCounter()
    private let costTotalTicks = AudioAtomicCounter()
    private let costCallbacks = AudioAtomicCounter()

    /// The callback's cost so far: worst and mean, in microseconds.
    var renderCost: (maximumMicros: Double, meanMicros: Double, callbacks: UInt64) {
        let calls = costCallbacks.load()
        let mean = calls > 0 ? Double(costTotalTicks.load()) / Double(calls) : 0
        return (Double(costMaxTicks.load()) * secondsPerTick * 1e6, mean * secondsPerTick * 1e6, calls)
    }

    /// Monotonic counters for the event log's totals (any non-realtime thread).
    var eventCounters: [String: UInt64] {
        let stats = queue.statistics
        var result: [String: UInt64] = [:]
        for key in ["underruns", "trims", "clears", "discardedFrames", "droppedFrames",
                    "clockSkips", "clockSkippedFrames"] {
            result["output.\(key)"] = stats[key] ?? 0
        }
        result["output.deviceCycleGaps"] = cycleGaps.load()
        result["output.deviceGapFrames"] = gapFrames.load()
        result["output.gapFadeIns"] = gapFadeIns.load()
        return result
    }

    var statistics: [String: Any] {
        var result = queue.statistics.mapValues { $0 as Any }
        let rate = Double(bitPattern: outputRateBits.load())
        result["outputRate"] = rate; result["targetFrames"] = targetValue.load()
        result["adaptiveTargetFrames"] = effectiveTarget.load()
        result["deviceBufferFrames"] = deviceFramesValue.load()
        result["driftCorrectionPPM"] = queue.driftCorrectionPPM
        result["deviceCycleGaps"] = cycleGaps.load()
        result["deviceGapFrames"] = gapFrames.load()
        result["gapFadeIns"] = gapFadeIns.load()
        let cost = renderCost
        result["renderCallbacks"] = cost.callbacks
        result["renderCostMaxMicros"] = (cost.maximumMicros * 10).rounded() / 10
        result["renderCostMeanMicros"] = (cost.meanMicros * 10).rounded() / 10
        // The share of one device cycle the callback takes on average.
        let cycleMicros = Double(deviceFramesValue.load()) / max(1, rate) * 1e6
        result["renderCycleLoadPercent"] = cycleMicros > 0 ? (cost.meanMicros / cycleMicros * 1000).rounded() / 10 : 0
        // 3.4.0: the realtime buffers AOM keeps resident (process-wide).
        result["wiredKilobytes"] = AudioRealtimeMemory.wiredBytes / 1024
        result["wireFailures"] = AudioRealtimeMemory.failures
        result["wiredCodeBytes"] = AudioRealtimeMemory.wiredCodeBytes
        result["touchedCodeBytes"] = AudioRealtimeMemory.touchedCodeBytes
        return result
    }
    func discard() { queue.requestClear() }
    /// Host ticks of the mix clock's last block and its size (3.3.3): the
    /// HAL callback counts that block as arriving over its period.
    private let pushTick = AudioAtomicCounter()
    private let pushFrames = AudioAtomicCounter(UInt64(AirPlayMixThread.blockFrames))
    func push(_ input: UnsafePointer<Float>, frames: Int, hostTime: UInt64? = nil) {
        queue.write(frames: frames) { (input[$0 * 2], input[$0 * 2 + 1]) }
        pushFrames.store(UInt64(max(0, frames)))
        pushTick.store(max(1, hostTime ?? mach_absolute_time()))
    }

    /// The level correction for the drift loop, in input frames: minus the
    /// part of the newest block its period has not yet "delivered". The mix
    /// clock writes 480 frames at once every 10 ms; read every 2.67 ms that
    /// sawtooth aliases into a slow beat (about 0.5 Hz at a few hundred ppm
    /// of drift) which the loop's 0.5 s filters pass, so the correction
    /// wobbled by ±20–40 ppm (3.3.3, A01 test). Spread over its period, the
    /// block adds no sawtooth.
    static func levelBias(blockFrames: Double, secondsSinceBlock: Double?) -> Double {
        guard let since = secondsSinceBlock, blockFrames > 0 else { return 0 }
        let period = blockFrames / 48000
        let delivered = min(1, max(0, since / period))
        return -blockFrames * (1 - delivered)
    }
    /// Counts a gap between this cycle's sample time and where the last one
    /// ended; a jump back is a device restart, not a gap. Negative: unknown.
    /// Returns the gap in frames (0: none).
    @discardableResult
    func noteCycle(sampleTime: Double, frames: Int) -> Double {
        guard sampleTime.isFinite, sampleTime >= 0 else { return 0 }
        var gap = 0.0
        if lastSampleTime >= 0 {
            let jump = sampleTime - (lastSampleTime + Double(lastCallbackFrames))
            if jump > 0.5 {
                gap = jump
                cycleGaps.add()
                gapFrames.add(UInt64(min(jump, 1e9).rounded()))
            }
        }
        lastSampleTime = sampleTime
        lastCallbackFrames = frames
        return gap
    }

    /// In place over interleaved stereo: continues the fade-in after a gap.
    private func applyGapFade(_ data: UnsafeMutablePointer<Float>, frames: Int) {
        let length = Float(gapFadeLength)
        var frame = 0
        while frame < frames && gapFadeIndex < gapFadeLength {
            gapFadeIndex += 1
            let x = Float(gapFadeIndex) / length
            let gain = x * x * (3 - 2 * x)
            data[frame * 2] *= gain
            data[frame * 2 + 1] *= gain
            frame += 1
        }
    }

    func render(frames: Int, output: UnsafeMutablePointer<AudioBufferList>, sampleTime: Double = -1,
                hostTime: UInt64? = nil) {
        let entered = mach_absolute_time()
        let now = hostTime ?? entered
        callbackTick.store(entered)
        let gap = noteCycle(sampleTime: sampleTime, frames: frames)
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        for buffer in buffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard frames > 0, frames <= 16384, buffers.count == 1,
              buffers[0].mNumberChannels == 2, Int(buffers[0].mDataByteSize) >= frames * 8,
              let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else {
            invalid.store(1); return
        }
        let rate = Double(bitPattern: outputRateBits.load())
        let late = Double(producerLateness.take()) * 48000 / 1e9
        let decay = max(0, 1 - Double(frames) / rate / Self.latenessDecaySeconds)
        latenessFrames = max(late, latenessFrames * decay)
        let target = Self.adaptiveTarget(base: Int(targetValue.load()), latenessFrames: latenessFrames,
                                         deviceFrames: frames, outputRate: rate)
        effectiveTarget.store(UInt64(target))
        let lastPush = pushTick.load()
        let bias = Self.levelBias(blockFrames: Double(pushFrames.load()),
                                  secondsSinceBlock: lastPush == 0 ? nil : Double(now &- min(now, lastPush)) * secondsPerTick)
        // A device-clock gap is *lost playback time*. Do not replay stale
        // audio after that interval. Translate output frames to source-clock
        // frames, cap the work to 20 ms, and let the queue crossfade safely.
        // This is an integer cursor move, not a new resampler or allocation.
        let clockSkip = gap > 0
            ? Int((min(gap, rate * Self.maximumClockSkipSeconds) * 48000 / rate).rounded())
            : 0
        let produced = queue.render(into: data, frames: frames, ratio: 48000 / rate, targetFrames: target,
            driftLimit: 0.002, fadeFrames: Int(rate * 0.005), outputRate: rate, levelBias: bias,
            clockSkipFrames: clockSkip)
        if gap > 0 {
            // The device just played a hole; start again from silence (a
            // second gap during a fade starts it again: the hole was silent).
            gapFadeIndex = 0
            gapFadeLength = max(1, Int(rate * Self.gapFadeSeconds))
            gapFadeIns.add()
            events.push(.cycleGap, value: UInt64(min(gap, 1e9).rounded()), extra: UInt64(max(0, sampleTime)),
                        host: entered)
        }
        if gapFadeIndex < gapFadeLength { applyGapFade(data, frames: frames) }
        if produced > 0 { audioTick.store(mach_absolute_time()) }
        let cost = mach_absolute_time() &- entered
        costMaxTicks.raise(to: cost)
        costTotalTicks.add(cost)
        costCallbacks.add()
    }
}
