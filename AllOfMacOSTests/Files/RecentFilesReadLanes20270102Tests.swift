import Foundation
import XCTest
@testable import AOMCore

/// Synthetic, individually resumed readers. A stored value also allows an
/// early release so a failed timing assertion cannot strand a test task.
private actor RecentReadGate<Value: Sendable> {
    private var continuations: [Int: CheckedContinuation<Value, Never>] = [:]
    private var early: [Int: Value] = [:]
    private(set) var count = 0
    private(set) var active = 0
    private(set) var peak = 0

    func next() async -> Value {
        count += 1
        let id = count
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        if let result = early.removeValue(forKey: id) { return result }
        return await withCheckedContinuation { continuations[id] = $0 }
    }

    func release(_ id: Int, _ value: Value) {
        if let continuation = continuations.removeValue(forKey: id) { continuation.resume(returning: value) }
        else { early[id] = value }
    }
}

@MainActor
final class RecentFilesReadLanes20270102Tests: XCTestCase {
    private func eventually(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    private func file(_ path: String, at date: Date = Date()) -> FilesRecentFile {
        FilesRecentFile(url: URL(fileURLWithPath: path), added: date, isFolder: false)
    }

    func testDownloadOnlyRequestsCoalesceAndCountAllArrivals() async {
        let gate = RecentReadGate<FilesRecentModel.DownloadsReading>()
        let downloads = URL(fileURLWithPath: "/fixture-downloads", isDirectory: true)
        let shots = URL(fileURLWithPath: "/fixture-screenshots", isDirectory: true)
        var screenshotLocationReads = 0, completed = 0
        let model = FilesRecentModel(downloadsFolder: downloads, screenshotFolder: shots,
                                     screenshotLocation: { screenshotLocationReads += 1; return shots }, watchesFilesystem: false,
                                     downloadReader: { _ in await gate.next() }, screenshotReader: { _ in [] })
        model.refreshDownloads { completed += 1 }
        let first = await eventually { await gate.count == 1 }
        XCTAssertTrue(first)
        for _ in 0..<8 { model.refreshDownloads { completed += 1 } }
        let whileBlocked = await gate.count
        XCTAssertEqual(whileBlocked, 1)
        await gate.release(1, .init([file("/fixture-downloads/old")]))
        let second = await eventually { await gate.count == 2 }
        XCTAssertTrue(second)
        XCTAssertEqual(completed, 1)
        let now = Date()
        let many = (0..<251).map { file("/fixture-downloads/\($0)", at: now) }
        await gate.release(2, .init(many, now: now))
        let completedAll = await eventually { completed == 9 }
        XCTAssertTrue(completedAll)
        XCTAssertEqual(model.downloads.count, 12)
        XCTAssertEqual(model.downloadsToday, 251)
        XCTAssertEqual(screenshotLocationReads, 0, "downloads alone never look up the screenshot folder")
        let peak = await gate.peak
        XCTAssertEqual(peak, 1)
    }

    func testScreenshotFolderChangeAndCloseDiscardOldReadWithoutStartingAnotherEarly() async {
        let gate = RecentReadGate<[FilesRecentFile]>()
        let downloads = URL(fileURLWithPath: "/fixture-downloads", isDirectory: true)
        let old = URL(fileURLWithPath: "/fixture-old-shots", isDirectory: true)
        let new = URL(fileURLWithPath: "/fixture-new-shots", isDirectory: true)
        var selected = old
        let model = FilesRecentModel(downloadsFolder: downloads, screenshotFolder: old,
                                     screenshotLocation: { selected }, watchesFilesystem: false,
                                     downloadReader: { _ in .init([]) }, screenshotReader: { _ in await gate.next() })
        model.beginWatching()
        let first = await eventually { await gate.count == 1 }
        XCTAssertTrue(first)
        model.endWatching()
        selected = new
        model.beginWatching()
        XCTAssertEqual(model.screenshotFolder, new)
        XCTAssertTrue(model.screenshots.isEmpty)
        let blocked = await gate.count
        XCTAssertEqual(blocked, 1)
        await gate.release(1, [file("/fixture-old-shots/old.png")])
        let second = await eventually { await gate.count == 2 }
        XCTAssertTrue(second)
        XCTAssertTrue(model.screenshots.isEmpty, "old folder result is not shown under the new path")
        let next = file("/fixture-new-shots/new.png")
        await gate.release(2, [next])
        let current = await eventually { model.screenshots == [next] }
        XCTAssertTrue(current)
        let peak = await gate.peak
        XCTAssertEqual(peak, 1)
        model.endWatching()
    }
}
