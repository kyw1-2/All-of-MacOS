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

    func testWholeBatchAdmissionIsBoundedAcrossConnections() throws {
        let budget = MCPIngressBudget(count: 20, bytes: 100)
        var first = budget.reserve(count: 16, bytes: 80)
        let second = try XCTUnwrap(budget.reserve(count: 4, bytes: 20))
        XCTAssertNotNil(first)
        XCTAssertNil(budget.reserve(count: 1, bytes: 0))
        first = nil
        XCTAssertNil(budget.reserve(count: 17, bytes: 0))
        XCTAssertNil(budget.reserve(count: 0, bytes: 0))
        let next = try XCTUnwrap(budget.reserve(count: 16, bytes: 80))
        withExtendedLifetime((second, next)) { XCTAssertNil(budget.reserve(bytes: 0)) }
    }

    func testStreamFrameRejectsInvalidUTF8AndMoreThanOneAdmittedBatch() {
        var frames = ClipboardMCPLines(limit: 128)
        let invalid: [UInt8] = [0x22, 0xff, 0x22, 0x0a]
        XCTAssertNil(frames.append(invalid[...]))
        var limited = ClipboardMCPLines(limit: 128)
        XCTAssertNil(limited.append(Array("a\nb\nc\n".utf8)[...], maximumLines: 2))
        var ordinary = ClipboardMCPLines(limit: 128)
        XCTAssertEqual(ordinary.append(Array("가\n나\n".utf8)[...], maximumLines: 2), ["가", "나"])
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
