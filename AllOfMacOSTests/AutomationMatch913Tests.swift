import XCTest
@testable import AllOfMacOS

final class AutomationMatch913Tests: XCTestCase {
    func testNoPartialCoordinatesOrSuccessFlagWhenVariablesAreFull() throws {
        let prefix = "m" + UUID().uuidString.filter(\.isHexDigit)
        let free = 128 - WorkflowVariables.snapshot().count
        XCTAssertGreaterThan(free, 3)
        guard free > 3 else { return }
        let fillers = (0..<(free - 2)).map { prefix + String($0) }
        defer {
            for key in fillers + [prefix, prefix + "_x", prefix + "_y", prefix + "_score"] {
                WorkflowVariables.remove(key)
            }
        }
        XCTAssertTrue(WorkflowVariables.set(fillers.map { ($0, "old") }))
        let before = WorkflowVariables.snapshot()
        let point = CGPoint(x: 32.25, y: -10.75)
        XCTAssertFalse(WorkflowVariables.setMatch(prefix, point: point))
        XCTAssertFalse(WorkflowVariables.setMatch(prefix, point: point, score: 0.99))
        XCTAssertEqual(WorkflowVariables.snapshot(), before)
        WorkflowVariables.remove(fillers[0])
        XCTAssertTrue(WorkflowVariables.setMatch(prefix, point: CGPoint(x: 4, y: 5)))
        XCTAssertEqual(WorkflowVariables.value(prefix + "_x"), "4.0")
        XCTAssertFalse(WorkflowVariables.setMatch(prefix, point: point, score: 0.99))
        XCTAssertEqual(WorkflowVariables.value(prefix + "_x"), "4.0")
        WorkflowVariables.remove(fillers[1])
        XCTAssertTrue(WorkflowVariables.setMatch(prefix, point: point, score: 0.99))
        XCTAssertEqual(WorkflowVariables.value(prefix), "true")
        XCTAssertEqual(WorkflowVariables.value(prefix + "_x"), "32.25")
        XCTAssertEqual(WorkflowVariables.value(prefix + "_y"), "-10.75")
        XCTAssertEqual(WorkflowVariables.value(prefix + "_score"), "0.990000")
    }
}
