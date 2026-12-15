import XCTest
import CoreAudio
import Darwin
@testable import AllOfMacOS

/// Synthetic PCM only. No device, process tap, or recording permission.
final class AudioTapContinuityTests: XCTestCase {
    func testPlanarTapHealthUsesBothSidesAndSkipsAggregateDeviceInput() throws {
        let buffers = AudioBufferList.allocate(maximumBuffers: 3)
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        defer { data.deallocate(); free(buffers.unsafeMutablePointer) }
        data.initialize(repeating: 0.25, count: 4)
        (data + 4).initialize(repeating: -0.5, count: 4)
        buffers[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 0, mData: nil)
        buffers[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: data)
        buffers[2] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 8, mData: data + 4)
        func tap() -> AudioTapInput? {
            AudioTapInput(buffers.unsafeMutablePointer, offset: 1, requiresPlanarPair: true)
        }
        let pair = try XCTUnwrap(tap())
        XCTAssertEqual(pair.frames, 2)
        XCTAssertEqual(pair.sample(1).0, 0.25)
        XCTAssertEqual(pair.sample(1).1, -0.5)
        buffers[2].mDataByteSize = 0
        XCTAssertNil(tap(), "left-only callbacks must not keep a muted tap alive")
        buffers[2].mDataByteSize = 8
        buffers[2].mData = nil
        XCTAssertNil(tap())
        buffers.unsafeMutablePointer.pointee.mNumberBuffers = 2
        XCTAssertNil(tap(), "a disappearing right plane isn't a new mono source")
        let mono = try XCTUnwrap(AudioTapInput(buffers.unsafeMutablePointer, offset: 1))
        XCTAssertFalse(mono.stereo)
        XCTAssertEqual(mono.sample(3).1, 0.25)
    }

    func testCaptureIgnoresPartialFramesAndKeepsInterleavedChannelOrder() throws {
        let transport = AppAudioTransport(sampleRate: 48_000)
        var samples: [Float] = [0.1, -0.4, 0.2, -0.3]
        try samples.withUnsafeMutableBufferPointer { storage in
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers:
                AudioBuffer(mNumberChannels: 2, mDataByteSize: 7, mData: UnsafeMutableRawPointer(storage.baseAddress!)))
            transport.capture(&input)
            XCTAssertEqual(transport.activity.captured, 0)
            XCTAssertFalse(transport.activity.recent)
            input.mBuffers.mDataByteSize = 16
            let tap = try XCTUnwrap(AudioTapInput(&input))
            XCTAssertEqual(tap.frames, 2)
            XCTAssertEqual(tap.sample(1).0, 0.2)
            XCTAssertEqual(tap.sample(1).1, -0.3)
            transport.capture(&input)
            XCTAssertEqual(transport.activity.captured, 2)
        }
    }

    func testOnePlaneIsNotMonoUntilTheTapFormatChanges() {
        let transport = AppAudioTransport(sampleRate: 48_000, requiresStereo: true)
        var sample: Float = 0.25
        withUnsafeMutablePointer(to: &sample) { data in
            var input = AudioBufferList(mNumberBuffers: 1, mBuffers:
                AudioBuffer(mNumberChannels: 1, mDataByteSize: 4, mData: data))
            transport.capture(&input)
            XCTAssertEqual(transport.activity.captured, 0)
            transport.updateSampleRate(48_000, requiresStereo: false)
            transport.capture(&input)
            XCTAssertEqual(transport.activity.captured, 1)
            transport.updateSampleRate(48_000, requiresStereo: true)
            transport.capture(&input)
            XCTAssertEqual(transport.activity.captured, 1)
        }
    }

    private func render(_ box: MixerBox, samples: [Float], frames: Int) -> [Float] {
        var result = [Float](repeating: -5, count: frames * 2)
        result.withUnsafeMutableBufferPointer { storage in
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers:
                AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(frames * 8), mData: UnsafeMutableRawPointer(storage.baseAddress!)))
            samples.withUnsafeBufferPointer { buffer in
                let tap = samples.isEmpty ? nil : AudioTapInput(interleavedStereo: buffer.baseAddress!, frames: samples.count / 2)
                Mixer.mix(input: tap, frames: frames, output: &output, box: box)
            }
        }
        return result
    }

    func testMissingAndShortCaptureAdvanceDelayLinesExactlyLikeSilence() {
        let subject = MixerBox(gain: 1, muted: false, magicBoost: true)
        let reference = MixerBox(gain: 1, muted: false, magicBoost: true)
        subject.overdrive = 2
        reference.overdrive = 2
        let tone = [Float](repeating: 0.12, count: 4096 * 2)
        let quiet = [Float](repeating: 0, count: 1024 * 2)
        for box in [subject, reference] { _ = render(box, samples: tone, frames: 4096) }
        let short = Array(tone.prefix(74))
        let padded = short + Array(quiet.prefix(256 - short.count))
        XCTAssertEqual(render(subject, samples: short, frames: 128), render(reference, samples: padded, frames: 128))
        let drained = render(subject, samples: [], frames: 1024)
        XCTAssertEqual(drained, render(reference, samples: quiet, frames: 1024))
        XCTAssertTrue(drained.contains { abs($0) > 0.01 }, "the tail must play at its original time")
        XCTAssertTrue(render(subject, samples: quiet, frames: 1024).allSatisfy { $0 == 0 },
                      "pre-gap audio must not reappear after the gap")
    }

    func testOverlongCaptureCannotAdvanceEffectsPastTheRenderedCycle() {
        let box = MixerBox(gain: 1, muted: false)
        box.overdrive = 2
        let quiet = [Float](repeating: 0, count: 512)
        let extra = [Float](repeating: 0.3, count: 512)
        XCTAssertTrue(render(box, samples: quiet + extra, frames: 256).allSatisfy { $0 == 0 })
        XCTAssertTrue(render(box, samples: quiet, frames: 256).allSatisfy { $0 == 0 })
    }

    func testClearSeparatesSincHistoryFromNewAudioAtEveryRate() {
        for ratio in [0.5, 1.0, 2.0, 8.0] {
            let queue = StereoPCMQueue(capacity: 8192)
            queue.write(frames: 1024) { _ in (0.9, -0.9) }
            queue.requestClear()
            queue.write(frames: 3072) { _ in (0, 0) }
            let output = UnsafeMutablePointer<Float>.allocate(capacity: 256)
            defer { output.deallocate() }
            let made = queue.render(into: output, frames: 128, ratio: ratio, targetFrames: 2048,
                                    driftLimit: 0.002, fadeFrames: 0)
            XCTAssertEqual(made, 128)
            XCTAssertTrue((0..<256).allSatisfy { output[$0] == 0 }, "old sinc wing at ratio \(ratio)")
            XCTAssertEqual(queue.statistics["discardedFrames"], 1024)
            XCTAssertEqual(queue.statistics["clears"], 1)
        }
    }
}
