import Foundation
import Darwin
import AudioToolbox

/// Inter-sample peak estimate for the limiter's detector, as ITU-R
/// BS.1770-4 true-peak meters take it: 4× oversampling, i.e. each sample and
/// three points interpolated between it and the next, from a 64-tap
/// Kaiser-windowed sinc per phase (flat to about 22 kHz at 48 kHz). The
/// reported peak is for the frame `delay` frames before the newest input.
/// Preallocated; no allocation or locking per frame.
final class AudioTruePeakDetector {
    static let taps = 64
    static let delay = taps / 2
    /// One row for each interpolated point, every tap twice: beside the left
    /// and the right sample of its frame, as `history` has them (9.3.1).
    private let coefficients: UnsafeMutablePointer<Float>
    private static let rowFloats = 2 * taps
    /// Interleaved stereo, `taps` frames written twice (contiguous windows).
    private let history: UnsafeMutablePointer<Float>
    private var slot = 0
    /// The largest L1 norm of the three rows: |point| ≤ norm · max|x|.
    private let norm: Float
    /// Frames until the last loud-enough sample leaves the window.
    private var loudFrames = 0

    init(beta: Double = 8) {
        let taps = Self.taps
        coefficients = .allocate(capacity: 3 * Self.rowFloats)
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
            let points = coefficients + (phase - 1) * Self.rowFloats
            for m in 0..<taps { points[m * 2] = Float(row[m] / sum); points[m * 2 + 1] = Float(row[m] / sum) }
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
        [(UnsafeMutableRawPointer(coefficients), 3 * Self.rowFloats * MemoryLayout<Float>.stride),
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
        // 3 × 64 × 2 product it is ten times faster than vDSP_mmul). 9.3.1:
        // four frames at a time. A sum waits for its own last addition, and
        // one frame at a time that was 64 waits for each sample of a loud app.
        let samples = UnsafeRawPointer(window), rows = UnsafeRawPointer(coefficients)
        let rowBytes = Self.rowFloats * MemoryLayout<Float>.stride
        var first = SIMD8<Float>(repeating: 0), second = SIMD8<Float>(repeating: 0), third = SIMD8<Float>(repeating: 0)
        var at = 0
        while at < rowBytes {
            let frames = samples.loadUnaligned(fromByteOffset: at, as: SIMD8<Float>.self)
            first += rows.loadUnaligned(fromByteOffset: at, as: SIMD8<Float>.self) * frames
            second += rows.loadUnaligned(fromByteOffset: rowBytes + at, as: SIMD8<Float>.self) * frames
            third += rows.loadUnaligned(fromByteOffset: 2 * rowBytes + at, as: SIMD8<Float>.self) * frames
            at += MemoryLayout<SIMD8<Float>>.stride
        }
        peak = max(peak, max(Self.louder(first), max(Self.louder(second), Self.louder(third))))
        return peak
    }

    /// The louder channel of one point, from its four partial sums a channel.
    @inline(__always)
    private static func louder(_ sums: SIMD8<Float>) -> Float {
        let halves = sums.lowHalf + sums.highHalf
        let pair = halves.lowHalf + halves.highHalf
        return max(abs(pair.x), abs(pair.y))
    }
}
