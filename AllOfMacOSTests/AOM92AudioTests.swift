import AppKit
import AOMCore
import CoreAudio
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 00-1): an app that was muted or turned down kept its
/// capture and the speakers running with silence.
@available(macOS 14.2, *)
final class AOM92AudioTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "aom.rest.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testAMutedOrSilentAppLetsGoOfItsOutput() {
        let d = defaults()
        func rests(local: Bool = true, muted: Bool = false, playing: Bool = false, idle: Double) -> Bool {
            AudioEffectsIdlePolicy.shouldRest(local: local, muted: muted, playing: playing, idleSeconds: idle, defaults: d)
        }
        XCTAssertTrue(rests(muted: true, playing: true, idle: 0), "nobody hears a muted app")
        XCTAssertFalse(rests(idle: 59))
        XCTAssertTrue(rests(idle: 60))
        XCTAssertFalse(rests(playing: true, idle: 600))
        XCTAssertFalse(rests(local: false, muted: true, idle: 600), "a HomePod's stream has rules of its own")
        d.set(true, forKey: AudioEffectsIdlePolicy.keepKey)
        XCTAssertFalse(rests(muted: true, idle: 600))
    }

    /// One packet of `frames` equal stereo frames.
    private func capture(_ value: Float, frames: Int, into transport: AppAudioTransport) {
        var samples = [Float](repeating: value, count: frames * 2)
        samples.withUnsafeMutableBufferPointer { storage in
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: UnsafeMutableRawPointer(storage.baseAddress!)))
            transport.capture(&input)
        }
    }

    private func render(_ transport: AppAudioTransport, frames: Int = 512) {
        var samples = [Float](repeating: 0, count: frames * 2)
        samples.withUnsafeMutableBufferPointer { storage in
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: UnsafeMutableRawPointer(storage.baseAddress!)))
            transport.render(frames: frames, output: &output, mixer: MixerBox(gain: 1, muted: false))
        }
    }

    func testSilenceIsNotKeptWhileNothingPlaysTheStream() {
        let transport = AppAudioTransport(sampleRate: 48_000)
        transport.rest()
        capture(0, frames: 4_800, into: transport)
        XCTAssertEqual(transport.activity.captured, 0)
        XCTAssertFalse(transport.activity.recent)
        capture(0.2, frames: 480, into: transport)
        XCTAssertEqual(transport.activity.captured, 480, "the app's first sound is the first thing in the queue")
        transport.wake()
        capture(0, frames: 480, into: transport)
        XCTAssertEqual(transport.activity.captured, 960, "awake, a silent app is still an app that plays")
    }

    func testWhatWasCapturedBeforeTheOutputCameBackIsPlayed() {
        for wakes in [false, true] {
            let transport = AppAudioTransport(sampleRate: 48_000)
            if wakes { transport.rest() }
            capture(0.2, frames: 7_200, into: transport)
            if wakes { transport.wake() }
            render(transport)
            XCTAssertEqual(transport.eventCounters["app.trims"], wakes ? 0 : 1, wakes ? "150 ms late, whole" : "a backlog in the middle is skipped")
        }
    }
}
