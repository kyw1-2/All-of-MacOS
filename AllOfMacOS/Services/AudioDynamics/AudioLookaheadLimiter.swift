import Foundation
import Darwin
import AudioToolbox

/// Transparent lookahead peak limiter in the manner of AudioHijackKit's
/// `peak_limiter` (used by its Volume Overdrive): 64-frame lookahead at
/// 44.1/48 kHz, release to -20 dB in 25 ms. Required gain is minimum-filtered
/// over the lookahead window and smoothed by two moving averages that both
/// lie inside that window, so the smoothed gain reaches the needed reduction
/// before the peak is output: no sample exceeds `ceiling` and no waveform
/// top is flattened.
final class AudioLookaheadLimiter {
    let lookahead: Int
    let ceiling: Float
    private let firstWidth: Int
    private let secondWidth: Int
    /// Set at init; `setRelease` swaps it in place (render thread, no
    /// allocation) so the delay line and gain state carry on.
    private var releaseCoefficient: Float
    /// The per-sample release step for a release time: reaches −20 dB of the
    /// remaining distance after `seconds` (clamped to 5 ms…2 s).
    static func releaseCoefficient(sampleRate: Double, seconds: Double) -> Float {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48000
        let release = seconds.isFinite ? min(2, max(0.005, seconds)) : 0.025
        return Float(1 - pow(0.1, 1 / (rate * release)))
    }

    @inlinable @inline(__always)
    static func boundedSample(_ sample: Float) -> Float {
        sample.isFinite ? max(-1e6, min(1e6, sample)) : 0
    }

    @inlinable @inline(__always)
    static func average(_ value: Float, buffer: UnsafeMutablePointer<Float>, width: Int,
                        index: inout Int, sum: inout Double) -> Float {
        sum += Double(value - buffer[index])
        buffer[index] = value
        index += 1
        if index == width {
            index = 0
            // Rebuild running sums periodically: long sessions cannot drift.
            var rebuilt = 0.0
            for i in 0..<width { rebuilt += Double(buffer[i]) }
            sum = rebuilt
        }
        return Float(sum / Double(width))
    }

    /// Changes the release without touching the delay line or the envelope
    /// (3.3.2 review: Volume Overdrive used to switch to a second limiter
    /// when an app moved to or from AirPlay, with whatever that one's delay
    /// line last held). Precompute the coefficient off the render thread.
    func setReleaseCoefficient(_ coefficient: Float) {
        guard coefficient.isFinite, coefficient > 0, coefficient <= 1 else { return }
        releaseCoefficient = coefficient
    }
    /// Network outputs detect inter-sample (true) peaks; the delay line is
    /// then longer by the detector's latency so the lookahead is unchanged.
    let truePeak: Bool
    private let detector: AudioTruePeakDetector?
    private let detectionCeiling: Float
    private let delayLength: Int
    private let delay: UnsafeMutablePointer<Float>
    private var delayIndex = 0
    // Monotonic deque (minimum) of required gain over lookahead + 1 frames.
    private let dequeValues: UnsafeMutablePointer<Float>
    private let dequeFrames: UnsafeMutablePointer<Int>
    private let dequeCapacity: Int
    private var dequeHead = 0
    private var dequeCount = 0
    private var frame = 0
    private let first: UnsafeMutablePointer<Float>
    private let second: UnsafeMutablePointer<Float>
    private var firstIndex = 0, secondIndex = 0
    private var firstSum: Double, secondSum: Double
    private var envelope: Float = 1
    /// 9.3.1: frames since the last one over the ceiling, up to `settledAfter`,
    /// when it has left the window and both averages.
    private var calmFrames = 0
    private let settledAfter: Int
    private(set) var reduction: Float = 1
    /// The deepest gain since the last `takeDeepestReduction` (render thread).
    private var deepest: Float = 1
    /// 3.3.4 (N334): the largest detected input peak (true peak in true-peak
    /// mode) since the last `takeLargestPeak`, for the event log.
    private var largestPeak: Float = 0

    /// The lowest gain applied since the last call, then starts again (1:
    /// the limiter did nothing). Render thread; for the event log (3.3.3).
    func takeDeepestReduction() -> Float {
        let value = deepest
        deepest = 1
        return value
    }

    /// The largest input peak the detector saw since the last call (linear;
    /// 0 for silence), then starts again. Render thread; for the event log.
    func takeLargestPeak() -> Float {
        let value = largestPeak
        largestPeak = 0
        return value
    }

    /// Where reduction starts: the ceiling, less the true-peak margin.
    var detectionThreshold: Float { detectionCeiling }

    /// Total delay from input to output, frames.
    var latencyFrames: Int { delayLength }

    /// `releaseSeconds`: the time to recover to −20 dB of the remaining
    /// reduction (25 ms, the reference's). The network bus uses a slower one:
    /// a release that short follows the cycles of a bass note on loud masters
    /// and modulates them, which is heard as grit.
    init(sampleRate: Double, ceiling: Float = 0.995, truePeak: Bool = false, releaseSeconds: Double = 0.025) {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48000
        var frames = 64
        if rate > 64000 { frames *= 2 }
        if rate > 128000 { frames *= 2 }
        lookahead = frames
        self.ceiling = min(1, max(0.1, ceiling))
        self.truePeak = truePeak
        detector = truePeak ? AudioTruePeakDetector() : nil
        // The 4× estimate reads low on broadband transients near Nyquist
        // (measured up to 0.15 dB on hard-switched 19 kHz bursts): keep a
        // 0.22 dB margin so the output's true peak stays under the ceiling.
        detectionCeiling = truePeak ? self.ceiling * 0.975 : self.ceiling
        delayLength = frames + (truePeak ? AudioTruePeakDetector.delay : 0)
        firstWidth = frames / 2 + 1
        secondWidth = frames / 2 + 1
        settledAfter = frames + 1 + firstWidth + secondWidth
        releaseCoefficient = Self.releaseCoefficient(sampleRate: rate, seconds: releaseSeconds)
        delay = .allocate(capacity: delayLength * 2)
        delay.initialize(repeating: 0, count: delayLength * 2)
        dequeCapacity = frames + 2
        dequeValues = .allocate(capacity: dequeCapacity)
        dequeValues.initialize(repeating: 1, count: dequeCapacity)
        dequeFrames = .allocate(capacity: dequeCapacity)
        dequeFrames.initialize(repeating: 0, count: dequeCapacity)
        first = .allocate(capacity: firstWidth)
        first.initialize(repeating: 1, count: firstWidth)
        second = .allocate(capacity: secondWidth)
        second.initialize(repeating: 1, count: secondWidth)
        firstSum = Double(firstWidth)
        secondSum = Double(secondWidth)
    }

    deinit {
        unwireBuffers()
        delay.deallocate(); dequeValues.deallocate(); dequeFrames.deallocate()
        first.deallocate(); second.deallocate()
    }

    /// 7.28 (audio review P0-3): the delay line, the window and the deque,
    /// wired while an AirPlay direct stream runs this limiter (control thread).
    private var wiredRegions: [Bool] = []
    private var regions: [(UnsafeMutableRawPointer, Int)] {
        [(UnsafeMutableRawPointer(delay), delayLength * 2 * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(dequeValues), dequeCapacity * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(dequeFrames), dequeCapacity * MemoryLayout<Int>.stride),
         (UnsafeMutableRawPointer(first), firstWidth * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(second), secondWidth * MemoryLayout<Float>.stride)]
    }

    func wireBuffers() {
        guard wiredRegions.isEmpty else { return }
        wiredRegions = AudioRealtimeMemory.wire(regions: regions)
        detector?.wireBuffers()
    }

    private func unwireBuffers() {
        AudioRealtimeMemory.unwire(regions: regions, wired: wiredRegions)
        wiredRegions = []
    }

    func reset() {
        memset(delay, 0, delayLength * 2 * MemoryLayout<Float>.size)
        detector?.reset()
        delayIndex = 0; dequeHead = 0; dequeCount = 0; frame = 0
        for i in 0..<firstWidth { first[i] = 1 }
        for i in 0..<secondWidth { second[i] = 1 }
        firstSum = Double(firstWidth); secondSum = Double(secondWidth)
        firstIndex = 0; secondIndex = 0; envelope = 1; reduction = 1; calmFrames = 0
    }

    /// In place; `left` and `right` may alias for mono. Output lags input by `latencyFrames`.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let window = lookahead + 1
        for index in 0..<frames {
            let inputLeft = AudioLookaheadLimiter.boundedSample(left[index])
            let inputRight = AudioLookaheadLimiter.boundedSample(right[index])
            // True-peak mode: the estimate is for the frame `delay` frames
            // back, which the longer delay line accounts for.
            let peak = detector?.peak(inputLeft, inputRight, threshold: detectionCeiling)
                ?? max(abs(inputLeft), abs(inputRight))
            if peak > largestPeak { largestPeak = peak }
            let over = peak > detectionCeiling
            // 9.3.1: nothing over the ceiling for as long as the limiter looks
            // back, and the gain back at 1: only the delay is left to do. All
            // the rest came to 1 again for each sample of every app at a
            // normal level.
            if over { calmFrames = 0 }
            else if calmFrames < settledAfter { calmFrames += 1 }
            else if envelope == 1 {
                // The window holds nothing but ones: empty says the same.
                dequeCount = 0
                reduction = 1
                let delaySlot = delayIndex * 2
                let outputLeft = delay[delaySlot], outputRight = delay[delaySlot + 1]
                delay[delaySlot] = inputLeft; delay[delaySlot + 1] = inputRight
                delayIndex += 1
                if delayIndex == delayLength { delayIndex = 0 }
                left[index] = max(-ceiling, min(ceiling, outputLeft))
                right[index] = max(-ceiling, min(ceiling, outputRight))
                continue
            }
            let required = over ? detectionCeiling / peak : 1
            // Push into the monotonic minimum deque; evict entries that are
            // no longer the minimum or have left the window. (9.3.1: a place
            // past the end is brought back by hand; `%` is a division.)
            while dequeCount > 0 {
                var tail = dequeHead + dequeCount - 1
                if tail >= dequeCapacity { tail -= dequeCapacity }
                if dequeValues[tail] >= required { dequeCount -= 1 } else { break }
            }
            var slot = dequeHead + dequeCount
            if slot >= dequeCapacity { slot -= dequeCapacity }
            dequeValues[slot] = required; dequeFrames[slot] = frame
            dequeCount += 1
            while dequeCount > 0 && dequeFrames[dequeHead] <= frame - window {
                dequeHead += 1
                if dequeHead == dequeCapacity { dequeHead = 0 }
                dequeCount -= 1
            }
            let minimum = dequeValues[dequeHead]
            let firstAverage = AudioLookaheadLimiter.average(minimum, buffer: first, width: firstWidth,
                                                            index: &firstIndex, sum: &firstSum)
            let smoothed = min(1, AudioLookaheadLimiter.average(firstAverage, buffer: second, width: secondWidth,
                                                               index: &secondIndex, sum: &secondSum))
            // Attack follows the smoothed curve exactly; release rises
            // exponentially and never exceeds it.
            if smoothed < envelope { envelope = smoothed }
            else {
                // 9.3.1: the last steps back to 1 are too small for a Float,
                // and the gain stood still a hair under it for good.
                let next = envelope + (smoothed - envelope) * releaseCoefficient
                envelope = smoothed == 1 && next == envelope ? 1 : min(smoothed, next)
            }
            reduction = envelope
            if envelope < deepest { deepest = envelope }
            let delaySlot = delayIndex * 2
            let outputLeft = delay[delaySlot] * envelope
            let outputRight = delay[delaySlot + 1] * envelope
            delay[delaySlot] = inputLeft; delay[delaySlot + 1] = inputRight
            delayIndex += 1
            if delayIndex == delayLength { delayIndex = 0 }
            left[index] = max(-ceiling, min(ceiling, outputLeft))
            right[index] = max(-ceiling, min(ceiling, outputRight))
            frame += 1
            if frame == Int.max / 2 {
                // Re-base frame stamps rather than overflow after years of audio.
                for i in 0..<dequeCount {
                    let s = (dequeHead + i) % dequeCapacity
                    dequeFrames[s] -= frame - window
                }
                frame = window
            }
        }
    }
}
