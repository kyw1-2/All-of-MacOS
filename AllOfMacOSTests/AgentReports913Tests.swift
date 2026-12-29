import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AgentReports913Tests: XCTestCase {
    func testOneReadPerSourceGivesBothPresenceAndLevels() {
        let now = Date(timeIntervalSince1970: 1800000000)
        let paths = ["extension", "harness"]
        var calls = 0
        func read(_ path: String) -> [AgentLimit] {
            calls += 1
            return [AgentLimit(agent: path == "extension" ? .claude : .harness, minutes: 300, used: 32, resets: nil, seen: now)]
        }
        // Previously two presence checks for Harness and one for the link,
        // separate from the two file reads for the levels.
        let installed = !read("harness").isEmpty
        let received = !read("extension").isEmpty
        let limits = paths.flatMap(read)
        let stillHere = !read("harness").isEmpty
        let before = calls
        calls = 0
        let batch = AgentLimitsMonitor.Reports(paths: paths + paths, link: "extension", harness: "harness", read: read)
        XCTAssertEqual(batch.levels, limits)
        XCTAssertEqual(batch.harnessHere, installed && stillHere)
        XCTAssertEqual(batch.linkReceived, received)
        XCTAssertEqual(calls, 2)
        print("PROBE fixture status file reads \(before) -> \(calls)")
        let empty = AgentLimitsMonitor.Reports(paths: ["harness"], link: "extension", harness: "harness", read: { _ in [] })
        XCTAssertEqual(empty.harnessHere, false)
        XCTAssertNil(empty.linkReceived)
    }
}
