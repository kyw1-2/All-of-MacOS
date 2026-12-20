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

    // 8.15: the keys go back to the captured app as the card or editor closes.

    func testTheKeysGoBackWhenTheClosingOverlayOrNothingHasThem() {
        typealias A = AOMOverlayActivation
        XCTAssertTrue(A.handsKeyboardBack(hasTarget: true, appIsActive: true, key: .closingWindow))
        XCTAssertTrue(A.handsKeyboardBack(hasTarget: true, appIsActive: true, key: .none))
    }

    func testTheKeysStayWhileAnotherAOMWindowOrTheMainWindowIsInUse() {
        typealias A = AOMOverlayActivation
        XCTAssertFalse(A.handsKeyboardBack(hasTarget: true, appIsActive: true, key: .otherWindow), "the editor opened from the card")
        XCTAssertFalse(A.handsKeyboardBack(hasTarget: true, appIsActive: true, key: .mainWindow))
        XCTAssertFalse(A.handsKeyboardBack(hasTarget: true, appIsActive: false, key: .closingWindow), "already back")
        XCTAssertFalse(A.handsKeyboardBack(hasTarget: false, appIsActive: true, key: .closingWindow), "AOM was in front first")
    }

    func testTheMainWindowGoesBackUnlessThePersonChoseIt() {
        typealias A = AOMOverlayActivation
        XCTAssertTrue(A.putsBackMainWindowOnKey(guarded: true, clickedInIt: false, explicitOpenSince: false))
        XCTAssertFalse(A.putsBackMainWindowOnKey(guarded: true, clickedInIt: true, explicitOpenSince: false))
        XCTAssertFalse(A.putsBackMainWindowOnKey(guarded: true, clickedInIt: false, explicitOpenSince: true))
        XCTAssertFalse(A.putsBackMainWindowOnKey(guarded: false, clickedInIt: false, explicitOpenSince: false))
    }
}
