import XCTest
@testable import AllOfMacOS

/// 7.38: the HomePod report of 2026-12-03 — a gap's context fits one ring
/// record, and a receiver is named by a stable hash with nothing of its UID.
final class AOM738HomePodTests: XCTestCase {
    func testAGapsContextFitsOneRingRecordAndSaturates() {
        let context = AudioGapContext(missingFrames: 1_028, intervalMicros: 24_154, cause: .lateEntry, silentBefore: false,
                                      sampleTimeValid: true, inputFrames: 128, frames: 128, renderBeforeMicros: 30,
                                      renderAfterMicros: 1_210)
        let words = context.packed
        XCTAssertEqual(AudioGapContext(value: words.value, extra: words.extra), context)
        XCTAssertLessThan(words.value, 1 << 56, "the event log's signed value carries it unchanged")
        let huge = AudioGapContext(missingFrames: 50_000_000, intervalMicros: 400_000_000, cause: .clockJump, silentBefore: true,
                                   sampleTimeValid: false, inputFrames: 70_000, frames: 70_000, renderBeforeMicros: 100_000,
                                   renderAfterMicros: 100_000)
        let saturated = AudioGapContext(value: huge.packed.value, extra: huge.packed.extra)
        XCTAssertEqual(saturated.missingFrames, 0xFF_FFFF)
        XCTAssertEqual(saturated.intervalMicros, 0xFFF_FFFF)
        XCTAssertEqual(saturated.inputFrames, 0xFFFF)
        XCTAssertEqual(saturated.frames, 0xFFFF)
        XCTAssertEqual(saturated.renderBeforeMicros, 0xFFFF)
        XCTAssertEqual(saturated.renderAfterMicros, 0xFFFF)
        XCTAssertEqual(saturated.cause, .clockJump)
        XCTAssertTrue(saturated.silentBefore)
        XCTAssertFalse(saturated.sampleTimeValid)
        XCTAssertTrue(AudioGapContext(inputFrames: 0).inputMissing)
        XCTAssertEqual(AudioGapContext.packGap(missingFrames: -5, intervalMicros: 0, cause: 0, silentBefore: false,
                                               sampleTimeValid: false), 0)
    }

    func testAReceiverIsAStableHashWithNothingOfItsUID() {
        let uid = "AirPlay:HomePod-Living-Room-0A1B2C3D"
        let key = AudioReceiverKey.make(uid: uid)
        XCTAssertEqual(key, AudioReceiverKey.make(uid: uid), "the same on every call (and launch: not Swift's Hasher)")
        XCTAssertNotEqual(key, AudioReceiverKey.make(uid: uid + "x"))
        XCTAssertTrue(key.hasPrefix("rx-"))
        XCTAssertEqual(key.count, 11)
        XCTAssertFalse(key.lowercased().contains("homepod"))
        XCTAssertEqual(AudioReceiverKey.make(uid: "a"), "rx-296230c0", "FNV-1a of \"a\" is 0xaf63dc4c8601ec8c, folded")
        XCTAssertEqual(AudioReceiverKey.make(uid: ""), "")
    }
}
