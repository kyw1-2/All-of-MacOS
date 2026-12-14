import AppKit
import XCTest
import AOMCore
@testable import AllOfMacOS

/// 7.55: floating windows fade in, and the menu bar panel changes height
/// smoothly (DeepSeek's 23-app report, 2026-12-13). 7.56: they go out at once
/// for input while the system fades them (AOM756Tests).
@MainActor
final class AOM755Tests: XCTestCase, AOMSourceReading {
    func testTheFadeIsShortAndReduceMotionShortensIt() {
        XCTAssertEqual(AOMHUDWindow.fadeIn, 0.16)
        XCTAssertEqual(AOMHUDWindow.fadeDuration(0.16, reduceMotion: false), 0.16)
        XCTAssertEqual(AOMHUDWindow.fadeDuration(0.16, reduceMotion: true), 0.08, "opacity only, shorter")
        XCTAssertLessThanOrEqual(AOMStatusPanelController.resizeSeconds, 0.25)
    }

    func testAWindowThatIsNotShowingIsPutAwayAtOnceAndWhole() {
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        window.alphaValue = 0.4
        var done = false
        AOMHUDWindow.dismiss(window) { done = true }
        XCTAssertTrue(done, "nothing to fade")
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(window.alphaValue, 1, "a later plain orderFront shows it whole")
    }

    func testTheRecordingBarsStayOutOfTheFade() throws {
        // A fade there would end up in the capture.
        for path in ["AllOfMacOS/Services/ScreenRecordingService/ScreenRecordingBarController.swift",
                     "AllOfMacOS/Views/ScrollingCaptureSession.swift"] {
            XCTAssertFalse(try source(path).contains("AOMHUDWindow.dismiss("), path)
        }
    }
}
