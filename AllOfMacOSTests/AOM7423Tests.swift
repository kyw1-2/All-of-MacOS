import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.3: the launcher takes the typing while a window is pinned (KakaoTalk
/// pinned: the launcher showed, the keys went to KakaoTalk).
@MainActor
final class AOM7423Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testAnOverlayHoldsTheKeysWhileItIsUp() {
        let coordinator = AOMOverlayCoordinator.shared
        coordinator.dismissAll()
        XCTAssertFalse(WindowPinningService.overlayHoldsKeys)
        coordinator.present(.launcher, dismiss: {}) { _ in }
        XCTAssertTrue(WindowPinningService.overlayHoldsKeys)
        coordinator.dismissAll()
        XCTAssertFalse(WindowPinningService.overlayHoldsKeys)
    }

    func testHoverDoesNotActivateAPinUnderAnOverlay() throws {
        let service = try source("AllOfMacOS/Services/WindowPinningService.swift")
        XCTAssertTrue(service.contains("let shouldActivate = visible && !overlayHoldsKeys && !pin.isPaused"))
    }

    func testTheLauncherSitsAbovePinsAndActivatesOverAPinnedApp() throws {
        XCTAssertGreaterThan(AOMLauncherController.panelLevel.rawValue, NSWindow.Level.floating.rawValue,
                             "pinned windows float at .floating")
        XCTAssertTrue(AOMLauncherController.activates(setting: false, frontIsPinnedApp: true))
        XCTAssertTrue(AOMLauncherController.activates(setting: true, frontIsPinnedApp: false))
        XCTAssertFalse(AOMLauncherController.activates(setting: false, frontIsPinnedApp: false),
                       "hidden command hotkeys retain the legacy activation policy")
        let launcher = try source("AllOfMacOS/Views/AOMLauncherController.swift")
        // Explicit opens now require typing even over an unpinned app.
        // Only a hidden row command uses the legacy activation preference.
        XCTAssertEqual(launcher.components(separatedBy: "if activatesForShow || PresetManager.isUIPreview").count - 1, 1)
        XCTAssertEqual(launcher.components(separatedBy: "acquireKeyboard(panel,").count - 1, 2,
                       "both new and kept visible opens must wait for the keyboard")
        XCTAssertTrue(launcher.contains("panel.level = Self.panelLevel"))
    }
}

/// 7.42.3: a pin's hover gives the front app back when the cursor only passed over.
final class AOM7423HoverTests: XCTestCase {
    func testPassingOverAPinGivesFocusBack() {
        XCTAssertTrue(WindowPinningService.returnsFocus(secondsSinceHover: 1.2, secondsSinceClick: 30, secondsSinceKey: 9))
        XCTAssertFalse(WindowPinningService.returnsFocus(secondsSinceHover: 1.2, secondsSinceClick: 0.4, secondsSinceKey: 9),
                       "clicked inside the pin: it stays in front")
        XCTAssertFalse(WindowPinningService.returnsFocus(secondsSinceHover: 1.2, secondsSinceClick: 30, secondsSinceKey: 0.2),
                       "typed into it: it stays in front")
    }

    func testOnlyAHoverRecordsTheWayBack() throws {
        let service = try String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Services/WindowPinningService.swift"), encoding: .utf8)
        XCTAssertTrue(service.contains("if shouldActivate { activate(pin, byHover: true); return }"))
        XCTAssertTrue(service.contains("if !active.frame.contains(mouse) { returnFocusAfterHover(from: active) }"))
    }
}
