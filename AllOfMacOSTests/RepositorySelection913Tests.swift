import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class RepositorySelection913Tests: XCTestCase {
    func testLeavingOutARowDuringRefreshDoesNotResubscribeIt() throws {
        let suite = "fixture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let watcher = RepositoryWatcher()
        let row = RepositoriesModel.Row(path: "/fixture/removed")
        let model = RepositoriesModel(defaults: defaults, rows: [row], watcher: watcher)
        model.startViewing()
        defer { model.stopViewing() }
        let pending = model.rows
        model.hide(row)
        model.finishRead(pending)
        XCTAssertEqual(model.hidden, [row.path])
        XCTAssertTrue(model.rows.isEmpty)
        XCTAssertTrue(watcher.paths.isEmpty)
    }
}
