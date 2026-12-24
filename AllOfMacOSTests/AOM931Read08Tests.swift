import CoreAudio
import XCTest
@testable import AllOfMacOS

/// 9.3.1: what reading the app audio engine line by line put right. No audio
/// hardware, no taps and no preferences of the person's.
final class AOM931Read08Tests: XCTestCase {
    // MARK: A paused app's HomePod stream

    func testAPausedStreamRunsItsChainOnceInSixtyFourCycles() {
        var rest = AudioSilenceRest(sampleRate: 44_100)
        var ran = 0
        // A second of silence still goes through: the filters and delay lines run out.
        let settling = Int((44_100.0 / 128).rounded(.up))
        for _ in 0..<settling where !rest.skips(sound: false, steady: true, frames: 128) { ran += 1 }
        XCTAssertEqual(ran, settling)
        ran = 0
        for _ in 0..<640 where !rest.skips(sound: false, steady: true, frames: 128) { ran += 1 }
        XCTAssertEqual(ran, 10, "a volume changed while paused settles before the next sound")
    }

    func testSoundAndFadesAreAlwaysRendered() {
        var rest = AudioSilenceRest(sampleRate: 48_000)
        for _ in 0..<1_000 { _ = rest.skips(sound: false, steady: true, frames: 128) }
        XCTAssertFalse(rest.skips(sound: true, steady: true, frames: 128), "the first cycle with sound")
        XCTAssertFalse(rest.skips(sound: false, steady: true, frames: 128), "the second of silence starts again")
        for _ in 0..<1_000 { _ = rest.skips(sound: false, steady: true, frames: 128) }
        for _ in 0..<200 { XCTAssertFalse(rest.skips(sound: false, steady: false, frames: 128), "a stop fades out") }
        XCTAssertEqual(AudioSilenceRest(sampleRate: .nan).holdFrames, 48_000)
    }

    // MARK: A HomePod that is reconnecting

    @available(macOS 14.2, *)
    func testAReceiverThatIsNotReadyIsLookedAtAgainSoonAndNotForever() {
        let delays = (0..<5).map { AppAudioEngine.receiverCheckDelay(after: $0) }
        XCTAssertEqual(delays, [2, 3, 5, 10, 20], "sooner than the backstop's minute, then the backstop alone")
        XCTAssertNil(AppAudioEngine.receiverCheckDelay(after: 5))
    }
}
