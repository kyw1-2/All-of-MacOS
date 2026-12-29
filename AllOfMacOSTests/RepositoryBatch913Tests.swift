import XCTest
@testable import AllOfMacOS

@MainActor
final class RepositoryBatch913Tests: XCTestCase {
    func testEventBurstIsOneUnionWithABoundedDeadline() {
        var batch = RepositoriesModel.EventBatch()
        XCTAssertNil(batch.add([], now: 5))
        XCTAssertEqual(batch.add(["a"], now: 10), 0.5)
        XCTAssertEqual(batch.add(["b", "a"], now: 10.25), 0.5)
        XCTAssertEqual(batch.add(["c"], now: 10.75), 0.25)
        XCTAssertEqual(batch.add(["c"], now: 11), 0)
        XCTAssertEqual(batch.take(), ["a", "b", "c"])
        XCTAssertEqual(batch.add(["z"], now: 20), 0.5)
        XCTAssertEqual(batch.take(), ["z"])
    }

    func testLinearMergeMatchesFirstUpdateAndNeverResurrectsHiddenRows() {
        let rows = (0..<600).map { RepositoriesModel.Row(path: "/repos/\($0)") }
        let found = rows.reversed().map { RepositoriesModel.Row(path: $0.path, problem: "unread") } +
            [.init(path: "hidden"), .init(path: rows[0].path, problem: "later")]
        Speed99.compare("repository-batch-600", before: {
            rows.map { row in found.first { $0.path == row.path } ?? row }
        }, after: { RepositoriesModel.merged(rows, with: found) })
        let out = RepositoriesModel.merged(rows, with: Array(found.prefix(2)))
        XCTAssertEqual(out.count, rows.count)
        XCTAssertEqual(out[0], rows[0])
        XCTAssertEqual(out.last?.problem, "unread")
    }
}
