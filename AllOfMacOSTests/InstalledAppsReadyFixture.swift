import XCTest
@testable import AllOfMacOS

extension XCTestCase {
    @MainActor
    func waitForApplicationScan(timeout: TimeInterval = 30) async {
        let ready = expectation(description: "Installed application snapshot finished, including a coalesced refresh")
        PaletteApplications.whenIdle { ready.fulfill() }
        await fulfillment(of: [ready], timeout: timeout)
        XCTAssertFalse(PaletteApplications.isRefreshing)
    }
}
