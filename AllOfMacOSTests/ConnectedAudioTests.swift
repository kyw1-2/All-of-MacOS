import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedAudioTests: XCTestCase {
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
