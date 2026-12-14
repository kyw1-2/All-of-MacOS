import Foundation
import Darwin
import AudioToolbox

// 7.27: split out of AudioDynamics.swift (one type per file).

/// Inter-sample peak estimate for the limiter's detector, as ITU-R
/// BS.1770-4 true-peak meters take it: 4× oversampling, i.e. each sample and
/// three points interpolated between it and the next, from a 64-tap
/// Kaiser-windowed sinc per phase (flat to about 22 kHz at 48 kHz). The
/// reported peak is for the frame `delay` frames before the newest input.
/// Preallocated; no allocation or locking per frame.
final class AudioTruePeakDetector {
    static let taps = 64
    static let delay = taps / 2
    /// 3 × taps, row-major: one row per interpolated point.
    private let coefficients: UnsafeMutablePointer<Float>
    /// Interleaved stereo, `taps` frames written twice (contiguous windows).
    private let history: UnsafeMutablePointer<Float>
    private var slot = 0
    /// The largest L1 norm of the three rows: |point| ≤ norm · max|x|.
    private let norm: Float
    /// Frames until the last loud-enough sample leaves the window.
    private var loudFrames = 0

    init(beta: Double = 8) {
        let taps = Self.taps
        coefficients = .allocate(capacity: 3 * taps)
        history = .allocate(capacity: 4 * taps)
        history.initialize(repeating: 0, count: 4 * taps)
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            repeat { term *= (x / 2 / k) * (x / 2 / k); sum += term; k += 1 } while term > sum * 1e-17
            return sum
        }
        let windowDenominator = bessel(beta)
        let half = Double(taps) / 2
        var largest = 1.0
        for phase in 1...3 {
            // Window m is frame n − (taps − 1) + m; the point lies between
            // frames n − delay and n − delay + 1, i.e. after m = taps/2 − 1.
            let at = Double(taps / 2 - 1) + Double(phase) / 4
            var row = [Double](repeating: 0, count: taps)
            for m in 0..<taps {
                let d = Double(m) - at
                let sinc = d == 0 ? 1 : sin(.pi * d) / (.pi * d)
                let r = d / half
                row[m] = sinc * bessel(beta * sqrt(max(0, 1 - r * r))) / windowDenominator
            }
            let sum = row.reduce(0, +)
            for m in 0..<taps { coefficients[(phase - 1) * taps + m] = Float(row[m] / sum) }
            largest = max(largest, row.reduce(0) { $0 + abs($1) } / abs(sum))
        }
        norm = Float(largest) * 1.001
    }
    deinit {
        AudioRealtimeMemory.unwire(regions: regions, wired: wired)
        coefficients.deallocate(); history.deallocate()
    }

    /// 7.28: wired with its limiter (control thread).
    private var wired: [Bool] = []
    private var regions: [(UnsafeMutableRawPointer, Int)] {
        [(UnsafeMutableRawPointer(coefficients), 3 * Self.taps * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(history), 4 * Self.taps * MemoryLayout<Float>.stride)]
    }

    func wireBuffers() {
        guard wired.isEmpty else { return }
        wired = AudioRealtimeMemory.wire(regions: regions)
    }

    func reset() {
        memset(history, 0, 4 * Self.taps * MemoryLayout<Float>.size)
        slot = 0
        loudFrames = 0
    }

    /// Pushes one frame; returns the largest |value| of the frame `delay`
    /// frames back and the three points after it, over both channels.
    /// While no sample in the window could reach `threshold` (|x| times the
    /// kernel's L1 norm bounds any interpolated point) only the centre
    /// sample is returned, which is exact enough to say "below".
    func peak(_ left: Float, _ right: Float, threshold: Float = 0) -> Float {
        let taps = Self.taps
        slot += 1
        if slot == taps { slot = 0 }
        history[slot * 2] = left; history[slot * 2 + 1] = right
        history[(slot + taps) * 2] = left; history[(slot + taps) * 2 + 1] = right
        // Oldest first: frames n − (taps − 1) … n, a taps × 2 matrix.
        let window = history + (slot + 1) * 2
        let centre = taps / 2 - 1
        var peak = max(abs(window[centre * 2]), abs(window[centre * 2 + 1]))
        if max(abs(left), abs(right)) * norm > threshold { loudFrames = taps }
        guard loudFrames > 0 else { return peak }
        loudFrames -= 1
        // All three points of both channels in one pass (a plain loop: for a
        // 3 × 64 × 2 product it is ten times faster than vDSP_mmul).
        let c0 = coefficients, c1 = coefficients + taps, c2 = coefficients + 2 * taps
        var l0: Float = 0, r0: Float = 0, l1: Float = 0, r1: Float = 0, l2: Float = 0, r2: Float = 0
        for m in 0..<taps {
            let l = window[m * 2], r = window[m * 2 + 1]
            l0 += c0[m] * l; r0 += c0[m] * r
            l1 += c1[m] * l; r1 += c1[m] * r
            l2 += c2[m] * l; r2 += c2[m] * r
        }
        peak = max(peak, max(max(abs(l0), abs(r0)), max(max(abs(l1), abs(r1)), max(abs(l2), abs(r2)))))
        return peak
    }
}
