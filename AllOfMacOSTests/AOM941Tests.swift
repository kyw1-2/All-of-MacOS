import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4.1: four small things that were in the way.
@MainActor
final class AOM941Tests: XCTestCase {
    // MARK: Esc in a scrolling capture

    func testEscapeSavesWhatIsWorthKeeping() {
        XCTAssertEqual((0...4).map { ScrollingCaptureSession.escapeSaves(frames: $0) }, [false, false, false, true, true])
    }

    // MARK: The end of a call

    func testAnotherMicrophoneIsNotTheEndOfTheCall() {
        var use = MicrophoneUse()
        XCTAssertEqual(use.read(false), .nothing, "where it starts from")
        XCTAssertEqual(use.read(true), .tell(true), "in use is told at once")
        XCTAssertEqual(use.read(false), .wait, "the old microphone stops")
        XCTAssertEqual(use.read(true), .nothing, "and the new one has the call")
        XCTAssertFalse(use.waited(true))
        XCTAssertEqual(use.told, true)
    }

    func testTheEndIsToldOnceItLasts() {
        var use = MicrophoneUse()
        XCTAssertEqual(use.read(true), .nothing)
        XCTAssertEqual(use.read(false), .wait)
        XCTAssertEqual(use.read(false), .wait, "still the same end")
        XCTAssertTrue(use.waited(false))
        XCTAssertFalse(use.waited(false), "told once")
        XCTAssertEqual(use.read(false), .nothing)
        XCTAssertEqual(use.read(true), .tell(true))
    }

    // MARK: The margin

    func testCommandsKeepTheMarginASwipeKeeps() {
        let visible = CGRect(x: 0, y: 25, width: 1_440, height: 875)
        let left = CGRect(x: 0, y: 25, width: 720, height: 875)
        XCTAssertEqual(WindowGeometry.inset(left, margin: 8), SwishSnap.targetFrame(layout: .leftHalf, visible: visible, margin: 8))
        XCTAssertEqual(WindowGeometry.inset(left, margin: 0), left)
        XCTAssertEqual(WindowGeometry.inset(CGRect(x: 0, y: 0, width: 40, height: 40), margin: 24), CGRect(x: 0, y: 0, width: 40, height: 40))
        for type in [ActionType.snapWindowLeft, .maximizeWindow, .snapWindowTopLeftSixth, .moveWindowNextMonitorAndMaximize] {
            XCTAssertTrue(WindowManager.keepsMargin(type), type.rawValue)
        }
        for type in [ActionType.customSnapWindow, .centerWindow, .moveResizeWindow, .restoreWindowSize, .moveWindowNextMonitor] {
            XCTAssertFalse(WindowManager.keepsMargin(type), type.rawValue)
        }
    }
}
