import Foundation
import XCTest
@testable import AOMCore

final class ScriptRunnerCapacityTests: XCTestCase {
    func testAnAbandonedCallerCannotFreeAnActualWorkersPermit() throws {
        let capacity = ScriptRunnerCapacity(limit: 2)
        let first = try XCTUnwrap(capacity.admit())
        let second = try XCTUnwrap(capacity.admit())
        // An external interruption has not reported actual worker completion.
        XCTAssertNil(capacity.admit())
        capacity.finished(UUID())
        XCTAssertNil(capacity.admit())
        capacity.finished(first)
        let next = try XCTUnwrap(capacity.admit())
        capacity.finished(first) // stale callback cannot release another worker
        XCTAssertNil(capacity.admit())
        capacity.finished(second)
        XCTAssertNotNil(capacity.admit())
        capacity.finished(next)
    }
}
