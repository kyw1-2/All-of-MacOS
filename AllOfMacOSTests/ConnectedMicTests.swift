import CoreAudio
import Combine
import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedMicTests: XCTestCase {
    private final class Input: MicMuteHardware {
        var id: AudioDeviceID? = 1
        var muted = false
        var writes = 0
        func deviceID() -> AudioDeviceID? { id }
        func deviceName() -> String? { id.map { "Mic \($0)" } }
        func isMuted() -> Bool { muted }
        func canMute() -> Bool { id != nil }
        func setMuted(_ value: Bool) -> Bool { writes += 1; muted = value; return true }
    }

    func testExternalMuteReachesBothReadersWithoutEnablingAutoMute() throws {
        let name = "ConnectedMic.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let input = Input(), mic = MicMuteController(hardware: input, defaults: defaults, hud: nil)
        var today = false, menu = false
        let first = mic.$isMuted.sink { today = $0 }
        let second = mic.$isMuted.removeDuplicates().sink { menu = $0 }
        defer { first.cancel(); second.cancel() }
        input.muted = true
        mic.inputChanged(.level)
        XCTAssertTrue(today && menu)
        input.id = nil
        mic.inputChanged(.route)
        XCTAssertFalse(mic.canMute)
        XCTAssertNil(mic.deviceName)
        input.id = 2
        input.muted = false
        mic.inputChanged(.restart)
        XCTAssertTrue(mic.canMute)
        XCTAssertEqual(mic.deviceName, "Mic 2")
        XCTAssertFalse(today || menu)
        mic.moduleOn = false
        input.muted = true
        mic.inputChanged(.level)
        XCTAssertFalse(today || menu)
        XCTAssertEqual(input.writes, 0)
    }
}
