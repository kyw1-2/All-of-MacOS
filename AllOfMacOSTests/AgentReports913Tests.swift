import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AgentReports913Tests: XCTestCase {
    func testOneReadPerSourceGivesBothPresenceAndLevels() {
        let now = Date(timeIntervalSince1970: 1800000000)
        let paths = ["extension", "history"]
        var calls = 0
        func read(_ path: String) -> [AgentLimit] {
            calls += 1
            return [AgentLimit(agent: .claude, minutes: 300, used: 32, resets: nil, seen: now)]
        }
        // One read per source, including the one that tells whether the
        // Claude link has received anything.
        let received = !read("extension").isEmpty
        let limits = paths.flatMap(read)
        calls = 0
        let batch = AgentLimitsMonitor.Reports(paths: paths + paths, link: "extension", read: read)
        XCTAssertEqual(batch.levels, limits)
        XCTAssertEqual(batch.linkReceived, received)
        XCTAssertEqual(calls, 2)
        let empty = AgentLimitsMonitor.Reports(paths: ["history"], link: "extension", read: { _ in [] })
        XCTAssertNil(empty.linkReceived)
    }
}
