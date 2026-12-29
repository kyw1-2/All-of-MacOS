import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class RepositoryLifetime913Tests: XCTestCase {
    func testHidingAfterCloseDoesNotRestartFolderWatching() throws {
        let suite = "fixture-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let watcher = RepositoryWatcher()
        let first = RepositoriesModel.Row(path: "/fixture/one")
        let second = RepositoriesModel.Row(path: "/fixture/two")
        let model = RepositoriesModel(defaults: defaults, rows: [first, second], watcher: watcher)
        model.stopViewing()
        model.hide(first)
        XCTAssertEqual(model.rows.map(\.path), [second.path])
        XCTAssertEqual(model.hidden, [first.path])
        XCTAssertTrue(watcher.paths.isEmpty)
    }
}
