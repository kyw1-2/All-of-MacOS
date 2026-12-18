import XCTest
@testable import AOMCore

/// 8.12.1: the main window no longer pops up when a page or history shortcut
/// meant for another app reaches AOM's menu while an overlay holds the keyboard.
final class MainWindowPopupTests: XCTestCase {
    func testAPageShortcutTypedOverAQuickAccessCardDoesNotOpenTheMainWindow() {
        XCTAssertFalse(AOMOverlayActivation.allowsMainWindowMenuCommand(
            fromKeyEvent: true, keyWindowIsMain: false, hasKeyWindow: true, keyWindowIsPanel: true))
    }

    func testAPageShortcutWithNoKeyWindowDoesNotOpenTheMainWindow() {
        XCTAssertFalse(AOMOverlayActivation.allowsMainWindowMenuCommand(
            fromKeyEvent: true, keyWindowIsMain: false, hasKeyWindow: false, keyWindowIsPanel: false))
    }

    func testAPageShortcutInTheMainWindowOrAnotherAOMWindowStillWorks() {
        XCTAssertTrue(AOMOverlayActivation.allowsMainWindowMenuCommand(
            fromKeyEvent: true, keyWindowIsMain: true, hasKeyWindow: true, keyWindowIsPanel: false))
        XCTAssertTrue(AOMOverlayActivation.allowsMainWindowMenuCommand(
            fromKeyEvent: true, keyWindowIsMain: false, hasKeyWindow: true, keyWindowIsPanel: false),
                      "Settings or the editor")
    }

    func testAChoiceMadeWithThePointerInTheMenuBarAlwaysRuns() {
        XCTAssertTrue(AOMOverlayActivation.allowsMainWindowMenuCommand(
            fromKeyEvent: false, keyWindowIsMain: false, hasKeyWindow: true, keyWindowIsPanel: true))
    }

    func testALateActivationIsStillPutRight() {
        XCTAssertGreaterThan(AOMOverlayActivation.lateActivationLimit, AOMOverlayActivation.settleDelays.last ?? 0)
    }
}
