import XCTest
@testable import AllOfMacOS

final class AutomationColor913Tests: XCTestCase {
    func testOnlyAnActiveColorRequestMayCopyAndBothWritesMustSucceed() {
        var events: [String] = []
        func finish(_ active: Bool, _ copied: Bool, _ saved: Bool, name: String? = "color") -> Bool {
            events.removeAll()
            return ParityActions.finishColor("#112233", variable: name, active: active,
                copy: { events.append($0); return copied },
                store: { events.append($0 + "=" + $1); return saved },
                didCopy: { events.append("copied") })
        }
        XCTAssertFalse(finish(false, true, true))
        XCTAssertTrue(events.isEmpty)
        XCTAssertFalse(finish(true, false, true))
        XCTAssertEqual(events, ["#112233"])
        XCTAssertFalse(finish(true, true, false))
        XCTAssertEqual(events, ["#112233", "color=#112233", "copied"])
        XCTAssertTrue(finish(true, true, true))
        XCTAssertTrue(finish(true, true, false, name: nil))
        XCTAssertEqual(events, ["#112233", "copied"])
    }
}
