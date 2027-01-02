import AOMCore
import Foundation
@testable import AllOfMacOS
import XCTest

final class BackendUpdateQueries20270102Tests: XCTestCase {
    private func app(_ id: Int, source: AppUpdates.Source?) -> AppUpdates.App {
        AppUpdates.App(url: URL(fileURLWithPath: "/synthetic/app\(id).app"), bundleID: "com.example.app\(id)",
                       name: "App \(id)", version: "1", build: "1", source: source)
    }

    func testDuplicateFeedsAndStoreBatching() throws {
        let feed = try XCTUnwrap(URL(string: "https://example.invalid/releases"))
        let apps = [app(0, source: .sparkle(feed)), app(1, source: .sparkle(feed)),
                    app(2, source: .electron(feed)), app(3, source: nil)]
            + (4..<85).map { app($0, source: .store) }
        let queries = AppUpdatesModel.queries(apps)
        XCTAssertEqual(queries.count, 5)
        XCTAssertEqual(queries[0], .sparkle(feed, Array(apps.prefix(2))))
        XCTAssertEqual(queries[1], .electron(feed, [apps[2]]))
        let storeSizes = queries.compactMap { query -> Int? in
            if case .store(let apps) = query { return apps.count }
            return nil
        }
        XCTAssertEqual(storeSizes, [40, 40, 1])
    }

    private actor Counter {
        var active = 0
        var peak = 0
        var started = 0
        func begin() { active += 1; started += 1; peak = max(peak, active) }
        func end() { active -= 1 }
        func counts() -> (Int, Int, Int) { (active, peak, started) }
    }

    func testQueryConcurrencyAndCompleteMerge() async throws {
        let queries = (0..<40).map { AppUpdatesModel.Query.store([app($0, source: .store)]) }
        let counter = Counter()
        let found = await AppUpdatesModel.collect(queries, limit: 3) { query in
            await counter.begin()
            await Task.yield()
            await counter.end()
            guard case .store(let apps) = query, let app = apps.first else { return [:] }
            return [app.id: AppUpdates.Latest(version: "2")]
        }
        let (active, peak, started) = await counter.counts()
        XCTAssertEqual(active, 0)
        XCTAssertLessThanOrEqual(peak, 3)
        XCTAssertEqual(started, 40)
        XCTAssertEqual(found.count, 40)
    }

    func testCancelledCollectorDoesNotStartRequests() async {
        let queries = (0..<40).map { AppUpdatesModel.Query.store([app($0, source: .store)]) }
        let counter = Counter()
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await AppUpdatesModel.collect(queries, limit: 3) { _ in
                await counter.begin()
                await counter.end()
                return [:]
            }
        }
        let found = await work.value
        let (_, _, started) = await counter.counts()
        XCTAssertTrue(found.isEmpty)
        XCTAssertEqual(started, 0)
    }
}
