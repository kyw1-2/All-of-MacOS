import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AgentLimitWrites913Tests: XCTestCase {
    func testEqualPercentagesInDifferentWindowsAreNotDuplicateReadings() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("fixture.json")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func keep(_ minutes: Int, after seconds: Double) throws -> [AgentLimit] {
            let date = now.addingTimeInterval(seconds)
            let item = AgentLimit(agent: .claude, minutes: minutes, used: 27, resets: nil, seen: date)
            AgentLimitsCommand.keep([item], in: file, now: date)
            return try XCTUnwrap(AgentLimitsCommand.stored(in: file))
        }
        XCTAssertEqual(try keep(300, after: 0).first?.minutes, 300)
        let weekly = try keep(10080, after: 5)
        XCTAssertEqual(weekly.first?.minutes, 10080)
        XCTAssertEqual(try keep(10080, after: 10), weekly)
        XCTAssertEqual(try keep(10080, after: -30).first?.seen, now.addingTimeInterval(-30))
    }
}
