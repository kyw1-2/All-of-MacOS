import Foundation
import XCTest
@testable import AllOfMacOS

final class MCPIngressBudgetTests: XCTestCase {
    func testTheBytesAndRequestCountsRemainReservedUntilTheWorkerReleasesThem() throws {
        let budget = MCPIngressBudget(count: 2, bytes: 10)
        var first = budget.reserve(bytes: 7)
        let second = try XCTUnwrap(budget.reserve(bytes: 3))
        XCTAssertNotNil(first)
        XCTAssertNil(budget.reserve(bytes: 0))
        XCTAssertNil(budget.reserve(bytes: Int.max))
        // The connection has retired, but the worker still holds its budget.
        let life = MCPConnectionLifetime(); life.retire()
        XCTAssertFalse(life.isActive)
        XCTAssertNil(budget.reserve(bytes: 1))
        first = nil
        XCTAssertNil(budget.reserve(bytes: 8))
        let replacement = try XCTUnwrap(budget.reserve(bytes: 7))
        withExtendedLifetime((second, replacement)) { XCTAssertNil(budget.reserve(bytes: 0)) }
    }

    func testPendingAcceptsUseTheSameAdmissionPoolAsAdoptedConnections() throws {
        let admission = MCPIngressBudget(count: 2, bytes: 0)
        var pending = admission.reserve(bytes: 0)
        let adopted = try XCTUnwrap(admission.reserve(bytes: 0))
        XCTAssertNotNil(pending)
        XCTAssertNil(admission.reserve(bytes: 0))
        XCTAssertNil(admission.reserve(bytes: -1))
        pending = nil
        let next = try XCTUnwrap(admission.reserve(bytes: 0))
        withExtendedLifetime((adopted, next)) { XCTAssertNil(admission.reserve(bytes: 0)) }
    }

    func testFinalDenialDrainDoesNotReopenRevokedEgressOrNewRequests() {
        let denied = MCPConnectionLifetime()
        denied.drainFinalDenial()
        XCTAssertFalse(denied.isActive); XCTAssertTrue(denied.maySend)
        denied.retire(); denied.drainFinalDenial()
        XCTAssertFalse(denied.isActive); XCTAssertFalse(denied.maySend)
    }

    func testRetiredIOCannotBeMadeLiveByAnotherQueuedAdmission() {
        let retired = MCPConnectionLifetime(), fresh = MCPConnectionLifetime()
        XCTAssertTrue(retired.isActive)
        retired.retire(); retired.retire()
        XCTAssertFalse(retired.isActive)
        XCTAssertTrue(fresh.isActive)
    }
}
