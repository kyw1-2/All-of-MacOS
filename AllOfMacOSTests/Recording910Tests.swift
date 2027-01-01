import CoreAudio
import XCTest
@testable import AllOfMacOS

final class Recording910Tests: XCTestCase {
    private func format(planar: Bool) -> AudioStreamBasicDescription {
        var f = AudioStreamBasicDescription()
        f.mSampleRate = 48000
        f.mChannelsPerFrame = 2
        f.mFormatFlags = kAudioFormatFlagIsFloat | (planar ? kAudioFormatFlagIsNonInterleaved : 0)
        f.mBytesPerFrame = planar ? 4 : 8
        return f
    }

    func testOnlyCompleteStereoFramesGoToFile() {
        let buffers = AudioBufferList.allocate(maximumBuffers: 2)
        let data = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        defer { data.deallocate(); free(buffers.unsafeMutablePointer) }
        data.initialize(repeating: 0, count: 8)
        buffers[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 16, mData: data)
        buffers[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 10, mData: data + 4)
        let layout = SoundRecordingInput.layout(format(planar: true))
        func count() -> UInt32 { SoundRecordingInput.frames(buffers.unsafeMutablePointer, layout: layout) }
        XCTAssertEqual(count(), 2)
        buffers[1].mData = nil
        XCTAssertEqual(count(), 0)
        buffers.unsafeMutablePointer.pointee.mNumberBuffers = 1
        XCTAssertEqual(count(), 0)
        buffers[0].mNumberChannels = 2
        XCTAssertEqual(count(), 0)
        XCTAssertEqual(SoundRecordingInput.frames(buffers.unsafeMutablePointer, layout: SoundRecordingInput.layout(format(planar: false))), 2)
    }

    func testAChangeOfLayoutWithoutRateChangeStillReconfigures() {
        let layout = SoundRecordingInput.layout(format(planar: true))
        XCTAssertFalse(SoundRecordingInput.needsReformat(rate: 48000, layout: layout, next: format(planar: true)))
        XCTAssertTrue(SoundRecordingInput.needsReformat(rate: 48000, layout: layout, next: format(planar: false)))
        XCTAssertTrue(SoundRecordingInput.needsReformat(rate: 44100, layout: layout, next: format(planar: true)))
    }

    func testReformatKeepsFractionalRatesAndNeverEmptiesATake() {
        var next = format(planar: true)
        next.mSampleRate = 48000.25
        let layout = SoundRecordingInput.layout(next)
        XCTAssertTrue(SoundRecordingInput.needsReformat(rate: 48000, layout: layout, next: next))
        XCTAssertFalse(SoundRecordingInput.needsReformat(rate: 48000.25, layout: layout, next: next))
        XCTAssertNil(SoundRecordingInput.rescaledFrames(48000, from: 48000, to: .greatestFiniteMagnitude))
        XCTAssertEqual(SoundRecordingInput.rescaledFrames(1, from: 192000, to: 44100), 1)
        XCTAssertEqual(SoundRecordingInput.rescaledFrames(0, from: 192000, to: 44100), 0)
        XCTAssertEqual(SoundRecordingInput.rescaledFrames(48000, from: 48000, to: 44100), 44100)
    }

    func testRefusedHelperReplacementIsRetriedAtNextNotice() {
        var members: [AudioObjectID] = [1]
        var writes = 0
        func write(_ ids: [AudioObjectID]) -> Bool { writes += 1; return writes == 2 }
        SoundRecordingInput.follow([2], members: &members, write: write)
        XCTAssertEqual(members, [1])
        for list: [AudioObjectID] in [[], [2], [2]] {
            SoundRecordingInput.follow(list, members: &members, write: write)
        }
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(members, [2])
    }
}
