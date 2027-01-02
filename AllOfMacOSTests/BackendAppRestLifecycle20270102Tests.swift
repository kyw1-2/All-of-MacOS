import Foundation
@testable import AllOfMacOS
import XCTest

/// Synthetic reservations/visits only: no signals, process enumeration or real apps.
@MainActor
final class BackendAppRestLifecycle20270102Tests: XCTestCase {
    func testAUsedAppInvalidatesQueuedFamilyScanAndCannotStartDuplicate() throws {
        var scans = AppRest.FamilyRequests()
        let first = try XCTUnwrap(scans.begin(123))
        for _ in 0..<20 { XCTAssertNil(scans.begin(123)) }
        scans.invalidate(123)
        XCTAssertTrue(scans.contains(123), "cancelled scan still occupies its in-flight slot")
        XCTAssertNil(scans.begin(123))
        XCTAssertFalse(scans.finish(123, ticket: first), "activation revoked the stop")
        let second = try XCTUnwrap(scans.begin(123))
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(scans.finish(123, ticket: first), "old callback cannot consume a new slot")
        XCTAssertTrue(scans.contains(123))
        XCTAssertTrue(scans.finish(123, ticket: second))
    }

    func testPolicyChangeOrSleepRetiresAllInFlightCalls() throws {
        var scans = AppRest.FamilyRequests()
        let first = try XCTUnwrap(scans.begin(123))
        let second = try XCTUnwrap(scans.begin(456))
        scans.invalidateAll()
        XCTAssertFalse(scans.finish(123, ticket: first))
        XCTAssertFalse(scans.finish(456, ticket: second))
        XCTAssertFalse(scans.contains(123))
        XCTAssertFalse(scans.contains(456))
    }

    func testAnOldVisitCannotEndAReplacementAndExtensionIsRespected() {
        let old = UUID(), current = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let until = now.addingTimeInterval(10)
        var rests: [pid_t: AppRest.Rest] = [123: .init(members: [], isStopped: true, upUntil: until, visitToken: current)]
        XCTAssertEqual(AppRest.expireVisit(&rests, pid: 123, ticket: old, now: until), .stale)
        XCTAssertEqual(AppRest.expireVisit(&rests, pid: 123, ticket: current, now: now), .again(until))
        let extended = until.addingTimeInterval(10)
        rests[123]?.upUntil = extended
        XCTAssertEqual(AppRest.expireVisit(&rests, pid: 123, ticket: current, now: until), .again(extended))
        XCTAssertEqual(AppRest.expireVisit(&rests, pid: 123, ticket: current, now: extended), .ended)
        XCTAssertTrue(rests.isEmpty)
    }
}
