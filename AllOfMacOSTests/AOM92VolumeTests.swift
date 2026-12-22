import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.2 (the 9.1 review, item 4): the panel's Volume tile read every audio
/// device every two seconds, and once more for each drawing of the page.
@MainActor
final class AOM92VolumeTests: XCTestCase {
    func testTheKeySaysWhatTheOutputDoes() {
        let playing = AOMVolumeTileHost.state(AudioOutputReadback(level: 0.374, mute: false, writable: true))
        XCTAssertEqual(playing.value, "37%")
        XCTAssertEqual(playing.symbol, "speaker.wave.2.fill")
        let muted = AOMVolumeTileHost.state(AudioOutputReadback(level: 0.374, mute: true, writable: true))
        XCTAssertEqual(muted.value, "Muted")
        XCTAssertEqual(muted.symbol, "speaker.slash.fill")
        XCTAssertEqual(AOMVolumeTileHost.state(AudioOutputReadback()).value, "On the device")
    }

    /// A monitor's own volume is no Core Audio property: AOM says it itself.
    func testALevelCoreAudioDoesNotTellIsHeard() {
        let listener = AudioLevelListener(followsInput: false)
        var heard = 0
        listener.start { heard += 1 }
        let before = heard
        NotificationCenter.default.post(name: AudioOutputService.didSetQuietLevel, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertGreaterThan(heard, before)
        listener.stop()
        let after = heard
        NotificationCenter.default.post(name: AudioOutputService.didSetQuietLevel, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(heard, after, "nobody shows the level")
    }

    func testTheLevelIsReadWhileSomeoneShowsIt() {
        let output = AOMOutputLevel()
        output.leave()
        output.follow()
        output.follow()
        output.leave()
        output.read()
        XCTAssertEqual(output.device?.id, AudioOutputService.currentDeviceID())
        output.leave()
    }
}
