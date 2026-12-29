import XCTest
@testable import AllOfMacOS
@testable import AOMCore

@MainActor
final class LauncherWatch913Tests: XCTestCase {
    func testCloseInvalidatesPendingDeliveryAndIgnoredEventsDoNotRepeatSearch() async throws {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = try XCTUnwrap(FileNameIndex.build(root: folder.path, sparing: [], event: 0))
        var stale = 0, searches = 0, rebuilds = 0
        let old = FileNames.Observation(index, changed: { stale += 1 }, overflow: { stale += 1 })
        old.changed([folder.path], lost: true, sparing: [])
        old.close()
        let current = FileNames.Observation(index, changed: { searches += 1 }, overflow: { rebuilds += 1 })
        let ignored = folder.appendingPathComponent("Caches/ignored").path
        // Replay the previous unconditional notification after each read.
        var previous = FileNameChanges(), previousSearches = 0
        for _ in 0..<100 {
            XCTAssertTrue(previous.read([ignored], in: index, sparing: []))
            previousSearches += 1
            current.changed([ignored], lost: false, sparing: [])
        }
        current.changed([ignored], lost: true, sparing: [])
        current.changed([ignored], lost: true, sparing: [])
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(stale, 0)
        XCTAssertEqual(rebuilds, 1)
        XCTAssertEqual(searches, 0)
        print("PROBE ignored batches=100 launcher re-searches=\(previousSearches)->\(searches)")
        try Data().write(to: folder.appendingPathComponent("sample-test"))
        current.changed([folder.path], lost: false, sparing: [])
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(searches, 1)
        XCTAssertEqual(current.find(try XCTUnwrap(FileNameTerm("sample")))?.total, 1)
        current.close()
        XCTAssertNil(current.find(try XCTUnwrap(FileNameTerm("sample"))))
    }
}
