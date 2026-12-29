import XCTest
@testable import AOMCore

@MainActor
final class RepositoryObserver913Tests: XCTestCase {
    func testStoppedStreamCannotDeliverAnOldEventToItsReplacement() async {
        var calls: [Set<String>] = []
        let paths = [(real: "/fixture", asked: "project")]
        let old = RepositoryWatcher.Registration(paths, files: nil) { calls.append($0) }
        old.receive(["/fixture/old"])
        old.stop()
        let current = RepositoryWatcher.Registration(paths, files: nil) { calls.append($0) }
        current.receive(["/fixture/new"])
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(calls, [["project"]])
        var files: [String] = []
        let agent = RepositoryWatcher.Registration(paths, files: { files += $0 }, change: { _ in XCTFail() })
        agent.receive(["first"])
        agent.stop()
        agent.receive(["stale"])
        XCTAssertEqual(files, ["first"])
    }
}
