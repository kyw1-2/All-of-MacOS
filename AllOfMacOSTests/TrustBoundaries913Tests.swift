import Foundation
import XCTest
@testable import AllOfMacOS

final class TrustBoundaries913Tests: XCTestCase {
    func testCaptureLinksShareOneBudgetButItNeverDelaysAStop() {
        var gate = AOMCaptureLinkGate()
        XCTAssertTrue(gate.admits(.captureFullscreen, now: 0))
        XCTAssertFalse(gate.admits(.captureText(keepsLineBreaks: true), now: 0.1))
        XCTAssertTrue(gate.admits(.openHistory, now: 0.2))
        XCTAssertTrue(gate.admits(.pauseRecording, now: 0.3))
        XCTAssertTrue(gate.admits(.stopRecording, now: 0.4))
        XCTAssertFalse(gate.admits(.recordScreen, now: 0.99))
        XCTAssertTrue(gate.admits(.recordScreen, now: 1))
    }
}
