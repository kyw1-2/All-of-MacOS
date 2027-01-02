import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedAudioTests: XCTestCase {
    func testOutputChangeDuringRestartIsReportedOnceByUID() throws {
        let before = try XCTUnwrap(AudioOutputTarget(id: 1, uid: "desk"))
        let rebound = try XCTUnwrap(AudioOutputTarget(id: 2, uid: "desk"))
        let after = try XCTUnwrap(AudioOutputTarget(id: 2, uid: "headset"))
        var turns = AudioOutputTurns()
        XCTAssertFalse(turns.changed(to: nil))
        XCTAssertFalse(turns.changed(to: .selected(before)))
        XCTAssertFalse(turns.changed(to: .noneSelected, recovering: true))
        XCTAssertFalse(turns.changed(to: .selected(rebound), recovering: true))
        XCTAssertFalse(turns.changed(to: nil))
        XCTAssertTrue(turns.changed(to: .selected(after), recovering: true))
        XCTAssertFalse(turns.changed(to: .selected(after)))
        XCTAssertTrue(turns.changed(to: .noneSelected))
        XCTAssertFalse(turns.changed(to: .noneSelected))
        turns = AudioOutputTurns()
        XCTAssertFalse(turns.changed(to: .selected(after), recovering: true))
    }

    func testMenuAndPanelFollowOneOutputUntilEachLeaves() {
        let menu = AudioLevelListener(.output), panel = AudioLevelListener(.output)
        var level = 10, menuLevel = 0, panelLevel = 0
        menu.start { menuLevel = level }
        panel.start { panelLevel = level }
        NotificationCenter.default.post(name: DisplayMediaKeys.controlsDiscovered, object: nil)
        XCTAssertEqual(menuLevel, 10)
        XCTAssertEqual(panelLevel, 10)
        menu.stop()
        level = 20
        NotificationCenter.default.post(name: AudioOutputService.didSetQuietLevel, object: nil)
        XCTAssertEqual(menuLevel, 10)
        XCTAssertEqual(panelLevel, 20)
        panel.stop()
        level = 30
        NotificationCenter.default.post(name: AudioOutputService.didSetQuietLevel, object: nil)
        XCTAssertEqual(panelLevel, 20)
    }
}
