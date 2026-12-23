import AppKit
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

    // 9.2: AOM comes forward without its main window (AOMStandIn).

    private func window(_ number: Int, of pid: pid_t, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        [kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowAlpha as String: alpha]
    }

    func testTheMainWindowIsTheOneInFrontOnlyIfNoOtherAppCoversIt() {
        let menuBar = window(1, of: 1, layer: 25), safari = window(20, of: 2), own = window(30, of: 100), notes = window(40, of: 3)
        XCTAssertNil(AOMStandIn.topWindow(in: [menuBar, safari, own, notes], of: 100), "open behind Safari")
        XCTAssertEqual(AOMStandIn.topWindow(in: [menuBar, own, safari, notes], of: 100), 30)
        XCTAssertNil(AOMStandIn.topWindow(in: [], of: 100))
    }

    func testAPanelOrAWindowNobodySeesDoesNotCountAsInFront() {
        let card = window(50, of: 100, layer: 3), clear = window(51, of: 100, alpha: 0), safari = window(20, of: 2)
        XCTAssertNil(AOMStandIn.topWindow(in: [card, clear, safari], of: 100))
    }

    func testTheKeysGoToTheAppWhoseWindowIsInFrontOfTheOthers() {
        let own = window(30, of: 100), safari = window(20, of: 2), notes = window(40, of: 3)
        XCTAssertEqual(AOMStandIn.ownerOfTopWindow(in: [own, safari, notes], except: 100), 2)
        XCTAssertNil(AOMStandIn.ownerOfTopWindow(in: [own], except: 100), "only the desktop is left")
    }

    func testOpeningAOMAgainShowsTheMainWindowUnlessACaptureOrTheLauncherIsAtWork() {
        typealias A = AOMOverlayActivation
        let now = Date()
        XCTAssertTrue(A.shouldShowMainWindowOnReopen(overlayHasKeys: false, suppressUntil: .distantPast, now: now))
        XCTAssertFalse(A.shouldShowMainWindowOnReopen(overlayHasKeys: true, suppressUntil: .distantPast, now: now))
        XCTAssertFalse(A.shouldShowMainWindowOnReopen(overlayHasKeys: false, suppressUntil: now.addingTimeInterval(1), now: now))
    }
}
