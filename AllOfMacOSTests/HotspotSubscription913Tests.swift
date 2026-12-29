import Network
import XCTest
@testable import AllOfMacOS

@MainActor
final class HotspotSubscription913Tests: XCTestCase {
    func testCancelledMonitorCannotOverwriteTheNewPath() {
        let saver = HotspotSaver()
        // Neither monitor starts. Simulate only free paths, so even a
        // regression cannot launch or quit any apps or start accounting.
        let first = NWPathMonitor()
        let stale = saver.bind(first)
        stale(false, false, "first")
        XCTAssertEqual(saver.interfaceName, "first")
        let second = NWPathMonitor()
        defer { second.cancel() }
        let current = saver.bind(second)
        current(false, true, "current")
        withExtendedLifetime(first) { stale(false, false, "obsolete") }
        XCTAssertEqual(saver.interfaceName, "current")
        XCTAssertTrue(saver.isConstrained)
    }
}
