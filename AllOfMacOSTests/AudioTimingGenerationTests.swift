import XCTest
import CoreAudio
@testable import AllOfMacOS

/// Synthetic timing/PCM fixtures; no output unit, device or process tap.
final class AudioTimingGenerationTests: XCTestCase {
    func testUnobservedAirPlayClockDoesNotSkipAlreadyRenderedAudio() {
        let bridge = AirPlayPCMBridge()
        XCTAssertEqual(bridge.noteCycle(sampleTime: 0, frames: 128), 0)
        // This cycle rendered PCM, but its AudioTimeStamp had no valid sample time.
        XCTAssertEqual(bridge.noteCycle(sampleTime: -1, frames: 128), 0)
        XCTAssertEqual(bridge.noteCycle(sampleTime: 256, frames: 128), 0)
        XCTAssertEqual(bridge.deviceCycleGaps, 0)
        // A later gap between consecutive valid timestamps is still counted.
        XCTAssertEqual(bridge.noteCycle(sampleTime: 512, frames: 128), 128)
        XCTAssertEqual(bridge.deviceCycleGaps, 1)
        XCTAssertEqual(bridge.deviceGapFrames, 128)
    }

    func testAirPlayClockBoundariesAndBadTimestampResetBaseline() {
        let bridge = AirPlayPCMBridge()
        XCTAssertEqual(bridge.noteCycle(sampleTime: 0, frames: 128), 0)
        for invalid in [Double.nan, Double.infinity, Double(UInt64.max), -1] {
            XCTAssertEqual(bridge.noteCycle(sampleTime: invalid, frames: 128), 0)
            XCTAssertEqual(bridge.noteCycle(sampleTime: 4096, frames: 128), 0)
        }
        XCTAssertEqual(bridge.noteCycle(sampleTime: 4224, frames: 0), 0)
        XCTAssertEqual(bridge.noteCycle(sampleTime: 8192, frames: 128), 0)
        bridge.resetCycleBaseline() // same-rate explicit HAL stop/restart
        XCTAssertEqual(bridge.noteCycle(sampleTime: 16_384, frames: 128), 0)
        bridge.reconfigure(outputRate: 44_100, deviceFrames: 128)
        XCTAssertEqual(bridge.noteCycle(sampleTime: 50_000, frames: 128), 0)
        XCTAssertEqual(bridge.deviceCycleGaps, 0)
        bridge.updateDeviceFrames(256) // live size-only change: same clock
        XCTAssertEqual(bridge.noteCycle(sampleTime: 50_256, frames: 256), 128)
        XCTAssertEqual(bridge.deviceGapFrames, 128)
    }

    func testUnknownRenderTimestampDoesNotApplyClockSkipOrFade() {
        let bridge = AirPlayPCMBridge()
        bridge.prime()
        var silence = [Float](repeating: 0, count: 256)
        silence.withUnsafeMutableBufferPointer { storage in
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers:
                AudioBuffer(mNumberChannels: 2, mDataByteSize: 1024,
                            mData: UnsafeMutableRawPointer(storage.baseAddress!)))
            for timestamp in [0.0, -1, 256, Double(UInt64.max), 512] {
                bridge.render(frames: 128, output: &output, sampleTime: timestamp)
            }
            XCTAssertEqual(bridge.deviceCycleGaps, 0)
            XCTAssertEqual(bridge.eventCounters["output.clockSkips"], 0)
            XCTAssertEqual(bridge.eventCounters["output.gapFadeIns"], 0)
        }
    }

    func testAirPlayBufferTargetIsScopedToCurrentTapConfiguration() {
        let transport = AppAudioTransport(sampleRate: 96_000, bufferedForAirPlay: true)
        func capture(frames: Int, sampleTime: Double) {
            var samples = [Float](repeating: 0.1, count: frames * 2)
            samples.withUnsafeMutableBufferPointer { storage in
                var input = AudioBufferList(mNumberBuffers: 1, mBuffers:
                    AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8),
                                mData: UnsafeMutableRawPointer(storage.baseAddress!)))
                transport.capture(&input, sampleTime: sampleTime)
            }
        }
        capture(frames: 8192, sampleTime: 0)
        XCTAssertEqual(transport.targetFrames, 16_384)
        transport.updateSampleRate(48_000, requiresStereo: false)
        // Old-clock peak must not be used, even before a new packet arrives.
        XCTAssertEqual(transport.targetFrames, 3840)
        capture(frames: 480, sampleTime: 0)
        XCTAssertEqual(transport.targetFrames, 3840)
        capture(frames: 4096, sampleTime: 480)
        XCTAssertEqual(transport.targetFrames, 8704)
        transport.setBufferedForAirPlay(false)
        XCTAssertEqual(transport.targetFrames, 1200)
        transport.setBufferedForAirPlay(true)
        XCTAssertEqual(transport.targetFrames, 3840)
        capture(frames: 480, sampleTime: 0)
        XCTAssertEqual(transport.targetFrames, 3840)
    }
}
