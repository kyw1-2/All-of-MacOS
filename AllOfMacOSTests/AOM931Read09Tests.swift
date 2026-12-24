import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.3.1: what reading the second half of the audio code line by line put
/// right. No audio hardware, no network and no preferences of the person's.
final class AOM931Read09Tests: XCTestCase {
    // MARK: The queue between an app and its output

    /// Two tones, one a channel, half a frame apart from the samples that were
    /// written, over the end of the ring twice: each comes out as itself.
    func testEachChannelKeepsItsOwnToneThroughTheResampler() {
        let queue = StereoPCMQueue(capacity: 8192)
        func tone(_ hertz: Double, at frame: Double) -> Float { Float(0.5 * sin(2 * .pi * hertz * frame / 48_000)) }
        var written = 0
        func feed(_ frames: Int) {
            let start = written
            queue.write(frames: frames) { (tone(1_000, at: Double(start + $0)), tone(3_000, at: Double(start + $0))) }
            written += frames
        }
        let output = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        defer { output.deallocate() }
        feed(1024)
        var worst: Float = 0
        for block in 0..<72 {
            feed(256)
            XCTAssertEqual(queue.render(into: output, frames: 512, ratio: 0.5, targetFrames: 512, driftLimit: 0, fadeFrames: 0), 512)
            for frame in 0..<512 where block > 0 {
                let position = Double(block * 512 + frame) / 2
                worst = max(worst, abs(output[frame * 2] - tone(1_000, at: position)))
                worst = max(worst, abs(output[frame * 2 + 1] - tone(3_000, at: position)))
            }
        }
        XCTAssertLessThan(worst, 0.001)
        XCTAssertEqual(queue.statistics["underruns"], 0)
        XCTAssertEqual(queue.statistics["trims"], 0)
    }

    // MARK: The limiter at rest

    private func run(_ limiter: AudioLookaheadLimiter, _ input: [Float]) -> [Float] {
        var output: [Float] = []
        for start in stride(from: 0, to: input.count, by: 128) {
            var left = Array(input[start..<min(input.count, start + 128)])
            var right = left.map { -$0 }
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in limiter.process(left: l.baseAddress!, right: r.baseAddress!, frames: l.count) }
            }
            XCTAssertEqual(right, left.map { -$0 }, "both channels take one gain")
            output += left
        }
        return output
    }

    func testBelowTheCeilingTheLimiterIsADelayAndNothingElse() {
        let limiter = AudioLookaheadLimiter(sampleRate: 48_000)
        let input = (0..<4096).map { Float(0.9 * sin(Double($0) * 0.13)) }
        let output = run(limiter, input)
        let delay = limiter.latencyFrames
        XCTAssertEqual(Array(output[delay...]), Array(input[..<(4096 - delay)]))
        XCTAssertEqual(limiter.takeDeepestReduction(), 1)
        XCTAssertEqual(limiter.takeLargestPeak(), input.map { abs($0) }.max())
    }

    func testAPeakOutOfTheQuietIsCaughtAndTheGainComesBackToOne() {
        let limiter = AudioLookaheadLimiter(sampleRate: 48_000)
        // Long enough at rest, then a peak at twice full scale, then a second
        // and a half of the quiet tone again.
        var input = (0..<76_800).map { Float(0.4 * sin(Double($0) * 0.13)) }
        for frame in 3_000..<3_004 { input[frame] = 2 }
        let output = run(limiter, input)
        let delay = limiter.latencyFrames
        XCTAssertLessThanOrEqual(output.map { abs($0) }.max() ?? 1, limiter.ceiling)
        XCTAssertEqual(output[3_000 + delay], limiter.ceiling, accuracy: 0.001, "the peak itself, brought down to the ceiling")
        XCTAssertLessThan(limiter.takeDeepestReduction(), 0.5)
        XCTAssertEqual(Array(output[2_000..<2_500]), Array(input[(2_000 - delay)..<(2_500 - delay)]), "at rest before it")
        XCTAssertEqual(Array(output[70_000...]), Array(input[(70_000 - delay)..<(76_800 - delay)]), "at rest again after it")
        XCTAssertEqual(limiter.reduction, 1)
    }

    // MARK: The peak between two samples

    /// A quarter of the sampling rate, an eighth of a turn off: every sample is
    /// 0.707, and the wave between them reaches 1. Heard on either channel.
    func testAPeakBetweenTwoSamplesIsFoundOnEitherChannel() {
        for channel in 0..<2 {
            let detector = AudioTruePeakDetector()
            var peak: Float = 0
            for frame in 0..<400 {
                let sample = Float(sin(Double(frame) * .pi / 2 + .pi / 4))
                let found = detector.peak(channel == 0 ? sample : 0, channel == 1 ? sample : 0)
                if frame > 200 { peak = max(peak, found) }
            }
            XCTAssertEqual(peak, 1, accuracy: 0.01, "channel \(channel)")
        }
    }

    // MARK: Words on the Audio page

    func testAHomePodsOwnStreamPassesTheOutputEffectBy() {
        func effect(_ mode: AudioMixPresentation.EffectMode, name: String?, heard: Bool) -> AudioSignalStrip.State? {
            var input = AudioSignalStrip.Input(appName: "Music", mode: mode, canInspect: true, volumePercent: 80, muted: false,
                                               overdrivePercent: 100, magicBoost: false, balanceLabel: "Center", balanceCentered: true,
                                               equalizer: nil, outputEffect: name, outputName: "HomePod")
            input.outputEffectHeard = heard
            return AudioSignalStrip.blocks(input).first { $0.kind == .outputEffect }?.state
        }
        XCTAssertEqual(effect(.applied, name: "AULowpass", heard: false), .bypassed)
        XCTAssertEqual(effect(.applied, name: "AULowpass", heard: true), .applied)
        XCTAssertEqual(effect(.applied, name: nil, heard: false), .off)
        XCTAssertEqual(effect(.saved, name: "AULowpass", heard: false), .saved)
    }

    @MainActor
    func testAnAppFollowsTheSystemOutputToAHomePodUnlessItHasItsOwn() {
        let speakers = AudioOutputDevice(id: 1, uid: "speakers", name: "Speakers")
        let homePod = AudioOutputDevice(id: 2, uid: "homepod", name: "HomePod")
        let outputs = AudioWorkspaceOutputs()
        outputs.update(AudioWorkspaceDirectory(devices: [speakers, homePod], currentID: 2, airPlay: ["homepod"]))
        var app = AppAudioState(pid: 9, name: "Music", bundleID: "com.apple.Music", bundlePath: nil, gain: 1, muted: false, tapped: true)
        XCTAssertTrue(outputs.playsToAirPlay(app))
        app.outputDeviceUID = "speakers"
        XCTAssertFalse(outputs.playsToAirPlay(app))
        app.outputDeviceUID = "gone"
        XCTAssertFalse(outputs.playsToAirPlay(app), "a missing output is no receiver")
    }
}
