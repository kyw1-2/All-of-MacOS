import AOMCore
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

    // MARK: Mutes that something is to undo

    private func makeMemory() -> AudioMuteMemory {
        let suite = "aom.931.mutes.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return AudioMuteMemory(defaults: defaults)
    }

    func testATimedMuteEndsAfterARelaunch() {
        let memory = makeMemory()
        XCTAssertEqual(memory.timedEnds, [:])
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        memory.timedEnds = ["player": end]
        XCTAssertEqual(AudioMuteMemory(defaults: memory.defaults).timedEnds, ["player": end])
        memory.timedEnds = [:]
        XCTAssertNil(memory.defaults.object(forKey: AudioMuteMemory.timedKey))
    }

    func testUnmuteAllKnowsAfterARelaunchWhatWasMutedBefore() {
        let memory = makeMemory(), defaults = memory.defaults
        XCTAssertNil(memory.beforeMuteAll)
        memory.beforeMuteAll = ["player": false, "chat": true]
        defaults.set(true, forKey: AOMDefaultsKey.audioMute("player"))
        defaults.set(true, forKey: AOMDefaultsKey.audioMute("chat"))
        XCTAssertEqual(AudioMuteMemory(defaults: defaults).beforeMuteAll, ["player": false, "chat": true])
        defaults.set(false, forKey: AOMDefaultsKey.audioMute("player"))
        XCTAssertNil(memory.beforeMuteAll, "all it muted is heard again: the next press mutes")
        memory.beforeMuteAll = nil
        XCTAssertNil(defaults.object(forKey: AudioMuteMemory.muteAllKey))
    }

    // MARK: Core Audio restarted

    @available(macOS 14.2, *)
    func testProcessNumbersFromBeforeARestartAreForgotten() {
        var asked = 0
        func pid(_ object: AudioObjectID, _ value: pid_t) -> pid_t? {
            let pids = AppAudioEngine.processIDs(of: [object]) { _ in asked += 1; return value }
            return pids[object]
        }
        XCTAssertEqual(pid(931, 40), 40)
        XCTAssertEqual(pid(931, 41), 40, "asked once for as long as it is listed")
        AppAudioEngine.forgetProcessIDs()
        XCTAssertEqual(pid(931, 41), 41, "the number names another process now")
        XCTAssertEqual(asked, 2)
        AppAudioEngine.forgetProcessIDs()
    }

    // MARK: The equalizer, both channels at once

    func testBothChannelsAtOnceSoundExactlyAsOneAfterTheOther() {
        let eq = AudioEQ(gains: [6, -5, 4, 2, -3, 1, 0, 2, 4, 5], sampleRate: 44_100, deviceGains: [-2, 0, 3, 0, 0, 0, 0, 0, -6, 1])
        let apart = AudioEQProcessor(eq), together = AudioEQProcessor(eq)
        for block in 0..<20 {
            var left = (0..<128).map { Float(sin(Double(block * 128 + $0) * 0.07)) }
            var right = (0..<128).map { Float(cos(Double(block * 128 + $0) * 0.31)) * 0.5 }
            // One channel overflows for a block: the other plays on.
            if block == 9 { right[5] = .infinity }
            var left2 = left, right2 = right
            left.withUnsafeMutableBufferPointer { apart.process($0.baseAddress!, frames: 128, channel: 0) }
            right.withUnsafeMutableBufferPointer { apart.process($0.baseAddress!, frames: 128, channel: 1) }
            left2.withUnsafeMutableBufferPointer { l in
                right2.withUnsafeMutableBufferPointer { r in together.process(left: l.baseAddress!, right: r.baseAddress!, frames: 128) }
            }
            XCTAssertEqual(left, left2, "block \(block)")
            XCTAssertEqual(right, right2, "block \(block)")
        }
    }
}
