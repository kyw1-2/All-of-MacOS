import AppKit
import XCTest
import AOMCore
@testable import AllOfMacOS

/// 7.55: floating windows come and go with one short fade, and the menu bar
/// panel changes height smoothly (DeepSeek's 23-app report, 2026-12-13:
/// panels in about 0.2 s; twelve windows popped in and vanished).
@MainActor
final class AOM755Tests: XCTestCase, AOMSourceReading {
    func testTheFadeIsShortAndReduceMotionShortensIt() {
        XCTAssertEqual(AOMHUDWindow.fadeIn, 0.16)
        XCTAssertLessThan(AOMHUDWindow.fadeOut, AOMHUDWindow.fadeIn, "out a little faster than in")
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

    func testTheFloatingWindowsComeAndGoThroughTheFade() throws {
        let presents = ["AllOfMacOS/Views/WhatsNewPanel.swift", "AllOfMacOS/Views/WindowSwitcherOverlay.swift",
                        "AllOfMacOS/Services/Palette/PaletteShortcutSheet.swift", "AllOfMacOS/Services/Palette/PaletteLauncherData.swift",
                        "AllOfMacOS/Views/FolderRules/FolderRulesApprovalPanel.swift", "AllOfMacOS/Services/Automation/ConflictPalette.swift",
                        "AllOfMacOS/Services/Automation/MacroRecorder.swift", "AllOfMacOS/Views/ClipboardTextEditorWindow.swift",
                        "AllOfMacOS/Views/AOMStatusPanelController.swift"]
        for path in presents {
            XCTAssertTrue(try source(path).contains("AOMHUDWindow.present("), path)
        }
        for path in presents where !path.hasSuffix("ConflictPalette.swift") {
            XCTAssertTrue(try source(path).contains("AOMHUDWindow.dismiss("), path)
        }
        let status = try source("AllOfMacOS/Views/AOMStatusPanelController.swift")
        XCTAssertTrue(status.contains("AOMHUDWindow.dismiss(panel) { panel.contentView = nil }"), "the panel fades out too")
        XCTAssertTrue(status.contains("guard panel.isVisible, !AOMMotion.systemReduceMotion else {"))
        XCTAssertTrue(status.contains("panel.animator().setFrame(frame, display: true)"), "its height eases")
        // A fade there would end up in the capture.
        for path in ["AllOfMacOS/Services/ScreenRecordingService/ScreenRecordingBarController.swift",
                     "AllOfMacOS/Views/ScrollingCaptureSession.swift"] {
            XCTAssertFalse(try source(path).contains("AOMHUDWindow.dismiss("), path)
        }
    }
}
