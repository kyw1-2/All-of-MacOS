import XCTest
@testable import AllOfMacOS

/// Stubbed process and window observations only. No real focus or input.
final class AOM746PointerDeliveryTests: XCTestCase {
    func testOnlyTheTargetCanTakeFocusDuringResolution() {
        typealias Owner = PointerNavigationTarget.Owner
        let press = Owner(pid: 17, number: 5, frontPID: 20)
        let focused = Owner(pid: 17, number: 5, frontPID: 17)
        XCTAssertTrue(press.accepts(press))
        XCTAssertTrue(press.accepts(focused))
        XCTAssertTrue(focused.accepts(focused))
        XCTAssertFalse(focused.accepts(press), "focus moved away during the hit test")
        XCTAssertFalse(press.accepts(Owner(pid: 17, number: 5, frontPID: 29)))
        XCTAssertFalse(press.accepts(Owner(pid: 17, number: 6, frontPID: 17)))
        XCTAssertFalse(press.accepts(Owner(pid: 29, number: 5, frontPID: 20)))
        XCTAssertFalse(press.accepts(nil))
    }

    func testSameProcessDoesNotAuthorizeADifferentDocument() {
        let clicked = PointerNavigationTarget.Owner(pid: 17, number: 5, frontPID: 17)
        let replacement = PointerNavigationTarget.Owner(pid: 17, number: 6, frontPID: 17)
        XCTAssertNotEqual(clicked, replacement)
        XCTAssertFalse(PointerNavigationTarget.focusMatches(pid: clicked.pid, frontPID: { 17 }) {
            replacement.number == clicked.number
        })
    }

    func testDoNotStealFocusFromAnUnrelatedAppAfterThePress() {
        let clicked = PointerNavigationTarget.Owner(pid: 17, number: 5, frontPID: 20)
        XCTAssertTrue(clicked.canActivate(from: 20))
        XCTAssertTrue(clicked.canActivate(from: 17))
        XCTAssertFalse(clicked.canActivate(from: 29))
        XCTAssertFalse(clicked.canActivate(from: nil))
    }

    func testProcessSwitchDuringFocusedWindowLookupCancelsDelivery() {
        var front: Int32 = 17
        let allowed = PointerNavigationTarget.focusMatches(pid: 17, frontPID: { front }) {
            front = 29
            return true
        }
        XCTAssertFalse(allowed)
    }

    func testMissingFocusDoesNotFallBackToTheFrontApp() {
        XCTAssertFalse(PointerNavigationTarget.focusMatches(pid: 17, frontPID: { nil }) {
            XCTFail("no window lookup without a front process")
            return true
        })
        XCTAssertFalse(PointerNavigationTarget.focusMatches(pid: 17, frontPID: { 17 }) { false })
    }

    func testMenuSearchCannotReuseAnEarlierSuccessfulRaise() {
        var focusedWindow = 5
        func canDeliver() -> Bool {
            PointerNavigationTarget.focusMatches(pid: 17, frontPID: { 17 }) { focusedWindow == 5 }
        }
        XCTAssertTrue(canDeliver())
        focusedWindow = 6
        XCTAssertFalse(canDeliver())
    }
}
