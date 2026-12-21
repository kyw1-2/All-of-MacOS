import XCTest
@testable import AllOfMacOS

/// 7.43.1: Capture leaves the main window where it was, the menu bar panel
/// rebuilt from the Oracle report's §5.4. Uninstall safety has its own tests.
@MainActor
final class AOM7431Tests: XCTestCase {
    // MARK: Capture doesn't bring the main window up

    func testAfterACaptureTheAppItWasTakenOverGetsTheKeyboardBack() {
        XCTAssertTrue(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: false))
        XCTAssertFalse(SelectionOverlayController.returnsFocusAfterCapture(keyWindowIsAOMs: true),
                       "the editor or a save panel opened for it keeps the keyboard")
        XCTAssertGreaterThan(SelectionOverlayController.returnFocusDelay, 0)
    }

    // MARK: The menu bar panel (report §5.4)

    func testQuickButtonsFillOneRow() {
        XCTAssertEqual(AOMPanelCommands.columns(4), 4)
        XCTAssertEqual(AOMPanelCommands.columns(9), 5)
        XCTAssertEqual(AOMPanelCommands.columns(1), 3)
        XCTAssertEqual(AOMPanelCommands.visible(count: 3, columns: 4), 3)
        XCTAssertEqual(AOMPanelCommands.visible(count: 11, columns: 4), 4, "the rest are a search away")
    }

}
