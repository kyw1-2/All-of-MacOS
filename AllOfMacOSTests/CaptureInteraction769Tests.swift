import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class CaptureInteraction769Tests: XCTestCase {
    func testOneReservationSurvivesRepeatedShortcutsAndReleasesOnFinish() {
        var gate = CaptureRequestGate()
        XCTAssertTrue(gate.begin())
        XCTAssertFalse(gate.begin())
        XCTAssertFalse(gate.begin())
        gate.end()
        XCTAssertTrue(gate.begin())
    }

    func testTextOnlyAndUneditedCapturesCannotAutoUpload() {
        XCTAssertFalse(CaptureCoordinator.allowsAutomaticUpload(action: .doNothing, override: .doNothing))
        XCTAssertFalse(CaptureCoordinator.allowsAutomaticUpload(action: .openAnnotate, override: nil))
        XCTAssertFalse(CaptureCoordinator.allowsAutomaticUpload(action: .openAnnotate, override: .openAnnotate))
        for action in [AfterCaptureAction.doNothing, .copyToClipboard, .saveToDisk, .showOverlay] {
            XCTAssertTrue(CaptureCoordinator.allowsAutomaticUpload(action: action, override: nil))
        }
    }
}
