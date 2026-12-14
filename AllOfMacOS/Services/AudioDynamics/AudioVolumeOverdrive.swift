import Foundation
import Darwin
import AudioToolbox

// 7.27: split out of AudioDynamics.swift (one type per file).

/// Per-app Volume Overdrive (SoundSource: up to 400 %). Up to unity the
/// signal passes untouched; above unity the multiplier feeds the lookahead
/// limiter. Engaging or releasing the limiter crossfades for 20 ms, the
/// reference's transition, so its lookahead delay never produces a jump.
final class AudioVolumeOverdrive {
    static let maximum: Float = 4
    static func clamp(_ value: Float) -> Float { value.isFinite ? min(maximum, max(1, value)) : 1 }

    private let limiter: AudioLookaheadLimiter
    private let fadeStep: Float
    private let rampStep: Float
    private var current: Float = 1
    private var engagement: Float = 0
    private let dryLeft: UnsafeMutablePointer<Float>
    private let dryRight: UnsafeMutablePointer<Float>
    private let chunk: Int
    /// The limiter's two releases (3.3.2 review): the reference's, and the
    /// network bus's for an app overdriven into an AirPlay output.
    private let localRelease: Float
    private let networkRelease: Float
    /// Render thread only: the network release is in use.
    private var networkReleaseOn = false

    /// `releaseSeconds`: the limiter's release. 25 ms is the reference's;
    /// an app overdriven into an AirPlay output switches to
    /// `networkReleaseSeconds` (the network bus's 150 ms, `useNetworkRelease`),
    /// since a 25 ms release follows the cycles of a bass note and modulates
    /// them (heard as grit).
    init(sampleRate: Double, chunk: Int = 512, releaseSeconds: Double = 0.025,
         networkReleaseSeconds: Double = AppAudioRenderBus.networkRelease) {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : 48000
        limiter = AudioLookaheadLimiter(sampleRate: rate, ceiling: 0.995, releaseSeconds: releaseSeconds)
        localRelease = AudioLookaheadLimiter.releaseCoefficient(sampleRate: rate, seconds: releaseSeconds)
        networkRelease = AudioLookaheadLimiter.releaseCoefficient(sampleRate: rate, seconds: networkReleaseSeconds)
        fadeStep = Float(1 / (0.02 * rate))
        rampStep = Float(1 / (0.005 * rate))
        self.chunk = chunk
        dryLeft = .allocate(capacity: chunk); dryLeft.initialize(repeating: 0, count: chunk)
        dryRight = .allocate(capacity: chunk); dryRight.initialize(repeating: 0, count: chunk)
    }
    deinit {
        AudioRealtimeMemory.unwire(regions: regions, wired: wired)
        dryLeft.deallocate(); dryRight.deallocate()
    }

    /// 7.28.1: wired with a direct stream's mixer (control thread).
    private var wired: [Bool] = []
    private var regions: [(UnsafeMutableRawPointer, Int)] {
        [(UnsafeMutableRawPointer(dryLeft), chunk * MemoryLayout<Float>.stride),
         (UnsafeMutableRawPointer(dryRight), chunk * MemoryLayout<Float>.stride)]
    }

    func wireBuffers() {
        guard wired.isEmpty else { return }
        wired = AudioRealtimeMemory.wire(regions: regions)
        limiter.wireBuffers()
    }

    /// 7.28.1 (audio check 3): frames the output lags while Overdrive is
    /// engaged or fading (its limiter's lookahead); 0 when it passes audio
    /// through untouched. Render thread.
    var latencyFrames: Int { engagement > 0 ? limiter.latencyFrames : 0 }

    /// Switches the limiter's release in place when the app's output becomes
    /// (or stops being) an AirPlay receiver. 3.3.2 review: MixerBox used to
    /// switch to a second Overdrive whose delay line still held whatever it
    /// last played, a jump whenever an overdriven app moved between a local
    /// output and AirPlay. One limiter, one delay line: nothing jumps.
    /// Render thread; no allocation.
    func useNetworkRelease(_ on: Bool) {
        guard on != networkReleaseOn else { return }
        networkReleaseOn = on
        limiter.setReleaseCoefficient(on ? networkRelease : localRelease)
    }

    /// In place, at most `chunk` frames.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                 frames: Int, multiplier: Float) {
        let target = Self.clamp(multiplier)
        let engaged = target > 1.0001
        guard frames > 0, frames <= chunk else { return }
        if !engaged && engagement == 0 && current == 1 { return }
        let needsDry = !(engaged && engagement >= 1)
        if needsDry {
            memcpy(dryLeft, left, frames * 4); memcpy(dryRight, right, frames * 4)
        }
        for frame in 0..<frames {
            // A 5 ms linear ramp of the multiplier itself.
            if current < target { current = min(target, current + (target - 1) * rampStep + 1e-6) }
            else if current > target { current = max(target, current - (current - 1) * rampStep - 1e-6) }
            left[frame] *= current; right[frame] *= current
        }
        limiter.process(left: left, right: right, frames: frames)
        if !needsDry { return }
        for frame in 0..<frames {
            engagement = engaged ? min(1, engagement + fadeStep) : max(0, engagement - fadeStep)
            left[frame] = dryLeft[frame] + (left[frame] - dryLeft[frame]) * engagement
            right[frame] = dryRight[frame] + (right[frame] - dryRight[frame]) * engagement
        }
        if !engaged && engagement == 0 { current = 1; limiter.reset() }
    }
}
