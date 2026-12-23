import AppKit
import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 03-2): a history of more than 2,000 items emptied the
/// verdict cache again and again, and the minute's trim then read, decrypted
/// and scanned every old item on the main thread.
@MainActor
final class AOM92ClipboardTrimTests: XCTestCase {
    /// Who asked for a verdict of which item; other tests' stores may still
    /// be asking for theirs.
    private struct Calls {
        var onMain: [UUID] = [], elsewhere: [UUID] = []
        func main(_ id: UUID) -> Int { onMain.filter { $0 == id }.count }
        func background(_ id: UUID) -> Int { elsewhere.filter { $0 == id }.count }
    }

    private func counting(_ body: (AOMLocked<Calls>) async throws -> Void) async rethrows {
        let intelligence = ClipboardIntelligence.shared, original = intelligence.classifier, calls = AOMLocked(Calls())
        intelligence.forgetClasses()
        intelligence.classifier = { entry in
            let main = Thread.isMainThread
            calls.withValue { if main { $0.onMain.append(entry.id) } else { $0.elsewhere.append(entry.id) } }
            return original(entry)
        }
        defer { intelligence.classifier = original; intelligence.forgetClasses() }
        try await body(calls)
    }

    func testTheCacheHoldsAnyHistoryAndDropsOnlyWhatIsGone() async throws {
        XCTAssertEqual(ClipboardIntelligence.cacheLimit(entries: 40), 2_000)
        XCTAssertEqual(ClipboardIntelligence.cacheLimit(entries: 5_000), 5_500)
        let intelligence = ClipboardIntelligence.shared
        intelligence.forgetClasses()
        defer { intelligence.forgetClasses() }
        let clips = (0..<4).map { number in
            ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data("note \(number)".utf8)]],
                                    sourceName: "Notes", sourceBundleID: "com.apple.Notes", at: Date())
        }
        await intelligence.classifyInBackground(clips)
        XCTAssertGreaterThanOrEqual(intelligence.verdictCount, 4)
        intelligence.prune(keeping: Set(clips.dropFirst().map(\.id)))
        XCTAssertEqual(intelligence.verdictCount, 3)
        XCTAssertNil(intelligence.cachedClass(clips[0]))
        XCTAssertNotNil(intelligence.cachedClass(clips[1]))
    }

    func testAnEditedItemGetsAVerdictOfItsOwnInTheBackground() async throws {
        try await counting { calls in
            var clip = ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data("lunch".utf8)]],
                                               sourceName: "Notes", sourceBundleID: "com.apple.Notes", at: Date())
            let intelligence = ClipboardIntelligence.shared
            _ = intelligence.itemClass(clip)
            clip.title = "Lunch on Friday"
            XCTAssertNil(intelligence.cachedClass(clip))
            await intelligence.classifyInBackground([clip])
            XCTAssertNotNil(intelligence.cachedClass(clip))
            await intelligence.classifyInBackground([clip])
            XCTAssertEqual(calls.value.main(clip.id), 1)
            XCTAssertEqual(calls.value.background(clip.id), 1, "and only once")
        }
    }

    func testATrimClassifiesInTheBackground() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Trim-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let launch = Date()
        let writer = ClipboardStore(directory: directory, now: { launch.addingTimeInterval(-48 * 3_600) })
        await writer.ready()
        let secret = try XCTUnwrap(writer.createTextItem("deploy token ghp_" + String(repeating: "a1", count: 18)))
        let plain = try XCTUnwrap(writer.createTextItem("meeting notes for Thursday"))
        await writer.flush()

        let store = ClipboardStore(directory: directory, now: { launch })
        await store.ready()
        await store.finishSecretSweep()
        XCTAssertEqual(store.entries.map(\.id), [plain.id])
        XCTAssertFalse(store.entries.contains { $0.id == secret.id })
        try await counting { calls in
            store.settings.maxEntries -= 1
            defer { store.settings.maxEntries += 1 }
            XCTAssertTrue(store.isSweepingSecrets, "no verdict is known, so they are made in the background")
            await store.finishSecretSweep()
            XCTAssertFalse(store.isSweepingSecrets)
            XCTAssertEqual(calls.value.main(plain.id), 0)
            XCTAssertEqual(calls.value.background(plain.id), 1)
            XCTAssertEqual(store.entries.map(\.id), [plain.id])
            store.settings.maxEntries -= 1
            XCTAssertFalse(store.isSweepingSecrets, "nothing left to ask")
            store.settings.maxEntries += 1
        }
    }

    // MARK: A timed pause (re-review 03-5)

    func testATimedPauseTellsTheMinutesAndEndsOnTime() async throws {
        XCTAssertEqual(ClipboardStore.untilAnotherMinute(left: 300), 60)
        XCTAssertEqual(ClipboardStore.untilAnotherMinute(left: 290), 50)
        XCTAssertEqual(ClipboardStore.untilAnotherMinute(left: 12), 12)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Pause-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = AOMLocked(Date(timeIntervalSince1970: 1_000_000))
        let store = ClipboardStore(directory: directory, now: { clock.value })
        await store.ready()
        store.pause(for: 300)
        XCTAssertTrue(store.paused)
        XCTAssertEqual(store.pauseRemainingSeconds, 300)
        clock.withValue { $0 += 61 }
        store.checkPause()
        XCTAssertEqual(store.pauseRemainingSeconds, 239)
        // The Mac slept past the end.
        clock.withValue { $0 += 3_600 }
        store.checkPause()
        XCTAssertFalse(store.paused)
        XCTAssertEqual(store.pauseRemainingSeconds, 0)
        store.pause()
        store.checkPause()
        XCTAssertTrue(store.paused, "a pause without an end has none")
        store.resume()
    }
}
