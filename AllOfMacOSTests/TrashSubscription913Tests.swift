import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class TrashSubscription913Tests: XCTestCase {
    func testStoppingDropsQueuedScansAndLateOffersWithoutAffectingRestart() async {
        let work = DispatchQueue(label: "fixture.trash")
        let old = UninstallSentinelWatcher.Session()
        let next = UninstallSentinelWatcher.Session()
        let scans = AOMLocked<[String]>([])
        var received: [String] = []
        @Sendable func inspect(_ id: String) -> UninstallSentinel.Offer {
            scans.withValue { $0.append(id) }
            return .init(bundleID: id, name: id, trashedPath: "/fixture", date: Date(),
                         fileCount: 1, bytes: 1, outcome: .offered)
        }
        work.suspend()
        old.scan(on: work, inspect: {
            let result = inspect("scanning")
            old.stop()
            return result
        }, deliver: { received.append($0.bundleID) })
        old.scan(on: work, inspect: { inspect("queued") }, deliver: { received.append($0.bundleID) })
        next.scan(on: work, inspect: { inspect("new") }, deliver: { received.append($0.bundleID) })
        work.resume()
        await withCheckedContinuation { done in
            work.async { DispatchQueue.main.async { done.resume() } }
        }
        XCTAssertEqual(scans.value, ["scanning", "new"])
        XCTAssertEqual(received, ["new"])
    }
}
