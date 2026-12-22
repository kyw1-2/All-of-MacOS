import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.19: a closed main window cannot be raised into view by a capture, an
/// overlay or the launcher; only an explicit open shows it again.
@MainActor
final class AOM819OverlayRaiseTests: XCTestCase {
    func testOnlyAnUnaskedAppearanceOfTheVeiledWindowIsPulledBack() {
        XCTAssertTrue(AOMOverlayActivation.pullsBackVeiledWindow(veiled: true, isVisible: true, explicitOpenSinceVeil: false))
        XCTAssertFalse(AOMOverlayActivation.pullsBackVeiledWindow(veiled: true, isVisible: true, explicitOpenSinceVeil: true),
                       "Open All of MacOS wins")
        XCTAssertFalse(AOMOverlayActivation.pullsBackVeiledWindow(veiled: true, isVisible: false, explicitOpenSinceVeil: false))
        XCTAssertFalse(AOMOverlayActivation.pullsBackVeiledWindow(veiled: false, isVisible: true, explicitOpenSinceVeil: false),
                       "an open main window is the person's")
    }

    func testClosedMainWindowIsVeiledUntilOpenedOnPurpose() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                              styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        AOMOverlayActivation.registerMainWindow(window)
        addTeardownBlock {
            MainActor.assumeIsolated {
                AOMOverlayActivation.unveilMainWindow()
                AOMOverlayActivation.registerMainWindow(nil)
            }
        }
        window.orderOut(nil)
        AOMOverlayActivation.veilClosedMainWindow(window)
        XCTAssertTrue(AOMOverlayActivation.isMainWindowVeiled)
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertTrue(window.ignoresMouseEvents)

        AOMOverlayActivation.noteExplicitMainWindowOpen()
        XCTAssertFalse(AOMOverlayActivation.isMainWindowVeiled)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertFalse(window.ignoresMouseEvents)
    }

    func testAnOpenWindowIsNeverVeiled() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        AOMOverlayActivation.registerMainWindow(window)
        addTeardownBlock {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                AOMOverlayActivation.unveilMainWindow()
                AOMOverlayActivation.registerMainWindow(nil)
            }
        }
        window.orderFrontRegardless()
        AOMOverlayActivation.veilClosedMainWindow(window)
        XCTAssertFalse(AOMOverlayActivation.isMainWindowVeiled)
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testCaptureStartNoLongerActivatesByDefault() {
        XCTAssertEqual(SelectionOverlayFocusPolicy.activatesAppKey, "AOMCaptureActivatesApp")
        let defaults = UserDefaults.standard
        let stored = defaults.object(forKey: SelectionOverlayFocusPolicy.activatesAppKey)
        defaults.removeObject(forKey: SelectionOverlayFocusPolicy.activatesAppKey)
        defer { defaults.set(stored, forKey: SelectionOverlayFocusPolicy.activatesAppKey) }
        XCTAssertFalse(SelectionOverlayFocusPolicy.activatesApp)
    }
}
