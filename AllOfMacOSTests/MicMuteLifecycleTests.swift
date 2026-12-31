import AOMCore
import AppKit
import CoreAudio
import XCTest
@testable import AllOfMacOS

@MainActor
final class MicMuteLifecycleTests: XCTestCase {
    private final class Mic: MicMuteHardware {
        var muted = true
        var writes: [Bool] = []
        func deviceID() -> AudioDeviceID? { 1 }
        func deviceName() -> String? { "Test" }
        func isMuted() -> Bool { muted }
        func canMute() -> Bool { true }
        func setMuted(_ value: Bool) -> Bool {
            writes.append(value)
            muted = value
            return true
        }
    }

    func testInterruptedHoldRestoresMuteOnceAndAllowsNextPress() throws {
        let name = "MicMuteTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: MicMuteController.Keys.pushToTalk)
        let mic = Mic(), center = NotificationCenter()
        let controller = MicMuteController(hardware: mic, defaults: defaults, hud: nil,
                                           appCenter: center, workspaceCenter: center, sessionCenter: center)
        let key = controller.pushToTalkKey
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                      NSWorkspace.screensDidSleepNotification, Notification.Name("com.apple.screenIsLocked"),
                      NSApplication.willTerminateNotification] {
            mic.writes = []
            controller.handleFlagsChanged(keyCode: key.keyCode, flags: key.deviceMask)
            XCTAssertTrue(controller.isTalking)
            center.post(name: event, object: nil)
            XCTAssertTrue(mic.muted)
            XCTAssertFalse(controller.isTalking)
            center.post(name: event, object: nil)
            controller.handleFlagsChanged(keyCode: key.keyCode, flags: 0)
            XCTAssertEqual(mic.writes, [false, true])
        }
        mic.muted = false
        controller.handleFlagsChanged(keyCode: key.keyCode, flags: key.deviceMask)
        center.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertFalse(mic.muted, "not opened by push-to-talk")
    }
}
