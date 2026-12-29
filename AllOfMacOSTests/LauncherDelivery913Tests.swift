import XCTest
@testable import AllOfMacOS
@testable import AOMCore

@MainActor
final class LauncherDelivery913Tests: XCTestCase {
    func testNewerIndexWinsAgainstAnOlderReadAndDelayedSpotlight() async throws {
        let data = PaletteLauncherData()
        let start = expectation(description: "First search entered")
        var pending: CheckedContinuation<FileNames.Answer?, Never>?
        let first = try XCTUnwrap(data.findNames("term", ticket: 0, read: { _ in
            await withCheckedContinuation { result in pending = result; start.fulfill() }
        }, orElse: { XCTFail("A superseded request cannot start Spotlight") }))
        await fulfillment(of: [start], timeout: 2)
        let next = try XCTUnwrap(data.findNames("term", ticket: 0, read: { _ in
            FileNames.Answer(hits: [], total: 7)
        }, orElse: nil))
        await next.value
        pending?.resume(returning: FileNames.Answer(hits: [], total: 1))
        await first.value
        XCTAssertEqual(data.fileStatus, .done(total: 7))
        XCTAssertTrue(data.byName)
        XCTAssertFalse(data.canStartSpotlight(ticket: 0))
        data.resetFiles()
        XCTAssertFalse(data.canStartSpotlight(ticket: 0))
        XCTAssertTrue(data.canStartSpotlight(ticket: 1))
    }
}
