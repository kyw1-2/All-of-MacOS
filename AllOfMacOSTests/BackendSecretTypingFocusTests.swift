import AOMCore
import ApplicationServices
@testable import AllOfMacOS
import XCTest

final class BackendSecretTypingFocusTests: XCTestCase {
    func testUnknownOrDifferentAccessibilityElementIsNotTheConfirmedField() {
        // Creation of these opaque AX handles does not send messages to the process.
        let expected = AXUIElementCreateApplication(99_999)
        let different = AXUIElementCreateApplication(99_998)
        XCTAssertFalse(TypingTarget.matches(expected, actual: nil))
        XCTAssertFalse(TypingTarget.matches(expected, actual: different))
        XCTAssertTrue(TypingTarget.matches(expected, actual: expected))
    }

    func testTypingRechecksOriginalFieldBeforeEveryStrokeEvenWhenPIDStaysTheSame() {
        var sameField = true, pending: (() -> Void)?, result: Bool?
        var count = 0
        let session = TextTypingSession(text: "synthetic", intervalMs: 20, environment: .init(
            isCancelled: { false }, targetIsReady: { true }, modifiersAreReleased: { true },
            now: { 0 }, send: { _ in
                guard sameField else { return false }
                count += 1
                return true
            },
            schedule: { _, work in pending = work }), completion: { result = $0 })
        session.start()
        XCTAssertEqual(count, 1)
        sameField = false
        pending?()
        XCTAssertEqual(count, 1)
        XCTAssertEqual(result, false)
    }
}
