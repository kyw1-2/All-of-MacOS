import AppKit
@testable import AllOfMacOS
import XCTest

final class BackendScreenTextReadingTests: XCTestCase {
    func testOCRFailureCannotFabricateDisappearanceAndReappearance() {
        var watch = ScreenTextWatchSet(texts: ["ready"])
        XCTAssertTrue(watch.appeared(in: nil).isEmpty)
        XCTAssertFalse(watch.hasBaseline)
        XCTAssertTrue(watch.appeared(in: "ready").isEmpty)
        XCTAssertTrue(watch.appeared(in: nil).isEmpty)
        XCTAssertTrue(watch.appeared(in: "ready").isEmpty)
        // A *successful* empty reading means absence.
        XCTAssertTrue(watch.appeared(in: "").isEmpty)
        XCTAssertEqual(watch.appeared(in: "ready"), ["ready"])
    }

    func testResumeAfterAnObservationGapStartsWithANewBaseline() {
        var watch = ScreenTextWatchSet(texts: ["done"])
        XCTAssertTrue(watch.appeared(in: "waiting").isEmpty)
        watch.resetBaseline()
        XCTAssertFalse(watch.hasBaseline)
        XCTAssertTrue(watch.appeared(in: "done").isEmpty)
        XCTAssertTrue(watch.appeared(in: "").isEmpty)
        XCTAssertEqual(watch.appeared(in: "done"), ["done"])
    }

    func testIdenticalWindowRectanglesDoNotMakeTheSameCaptureTarget() {
        let bounds = CGRect(x: 1, y: 2, width: 480, height: 300)
        let first = ScreenTextWatcher.CaptureTarget(identity: .window(5, 7), bounds: bounds)
        XCTAssertNotEqual(first, ScreenTextWatcher.CaptureTarget(identity: .window(5, 8), bounds: bounds))
        XCTAssertNotEqual(first, ScreenTextWatcher.CaptureTarget(identity: .window(6, 7), bounds: bounds))
        XCTAssertNotEqual(first, ScreenTextWatcher.CaptureTarget(identity: .region, bounds: bounds))
        XCTAssertNotEqual(first, ScreenTextWatcher.CaptureTarget(identity: .window(5, 7), bounds: bounds.offsetBy(dx: 10, dy: 0)))
    }
}
