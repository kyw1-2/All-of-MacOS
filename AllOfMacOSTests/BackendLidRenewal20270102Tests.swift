import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendLidRenewal20270102Tests: XCTestCase {
    func testRenewalIsSingleFlightAndEventBurstsDoNotSendRepeatedRequests() throws {
        var gate = LidAwake.RenewalGate()
        let first = try XCTUnwrap(gate.begin(now: 100))
        for second in 101...105 { XCTAssertNil(gate.begin(now: Double(second))) }
        XCTAssertTrue(gate.complete(first))
        XCTAssertNil(gate.begin(now: 109))
        let next = try XCTUnwrap(gate.begin(now: 110))
        XCTAssertFalse(gate.complete(first))
        XCTAssertEqual(gate.pending, next)
        XCTAssertTrue(gate.complete(next))
    }

    func testRetiredReplyCannotCompleteNewLeaseAfterStopAndRestart() throws {
        var gate = LidAwake.RenewalGate()
        let ended = try XCTUnwrap(gate.begin(now: 100))
        gate.reset()
        let restarted = try XCTUnwrap(gate.begin(now: 101))
        XCTAssertFalse(gate.complete(ended))
        XCTAssertEqual(gate.pending, restarted)
        XCTAssertTrue(gate.complete(restarted))
    }
}
