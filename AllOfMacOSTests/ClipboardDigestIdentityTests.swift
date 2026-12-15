import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardDigestIdentityTests: XCTestCase {
    func testSingleAndBatchDigestPublicationRequireTheSameLiveRevision() {
        let kept = ClipboardEntry(title: "Kept", items: [])
        let missing = ClipboardEntry(title: "Removed", items: [])
        var edited = ClipboardEntry(title: "Updated", items: [])
        let originalVersion = edited.contentVersion
        edited.contentRevision = UUID()
        let computed = [
            (id: missing.id, version: missing.contentVersion, digest: "removed"),
            (id: edited.id, version: originalVersion, digest: "stale"),
            (id: kept.id, version: kept.contentVersion, digest: "kept")
        ]
        for single in [false, true] {
            var cache = [edited.id: "current"]
            let batches = single ? computed.map { [$0] } : [computed]
            for batch in batches {
                ClipboardStore.mergeDigests(batch, live: [kept, edited], into: &cache)
            }
            XCTAssertEqual(cache, [edited.id: "current", kept.id: "kept"])
        }
    }

    func testBatchKeepsFirstLiveRevisionAndLastMatchingDigestAfterReordering() {
        let a = ClipboardEntry(title: "First", items: [])
        var replacement = a
        replacement.contentRevision = UUID()
        let b = ClipboardEntry(title: "Second", items: [])
        let other = ClipboardEntry(title: "Other", items: [])
        let batch = [
            (id: a.id, version: a.contentVersion, digest: "a1"),
            (id: b.id, version: b.contentVersion, digest: "b"),
            (id: a.id, version: a.contentVersion, digest: "a2"),
            (id: a.id, version: replacement.contentVersion, digest: "new")
        ]
        let cases: [([ClipboardEntry], [UUID: String])] = [
            ([other, b, a, replacement], [other.id: "unrelated", b.id: "b", a.id: "a2"]),
            ([other, replacement, b, a], [other.id: "unrelated", b.id: "b", a.id: "new"]),
            ([other, b], [other.id: "unrelated", b.id: "b"]),
            ([], [other.id: "unrelated"])
        ]
        for (live, expected) in cases {
            var cache = [other.id: "unrelated"]
            ClipboardStore.mergeDigests(batch, live: live, into: &cache)
            XCTAssertEqual(cache, expected)
        }
    }

    func testUndoRestoresOrderPinAndLazyPayloadThenDeduplicatesTheEditedVersion() async throws {
        let board = NSPasteboard(name: .init("AOMUndoIdentity.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let pins = store.createBoard(name: "References")
        let large = String(repeating: "Fixture ", count: 3000)
        let a = try XCTUnwrap(store.createTextItem(large))
        store.pin(entryID: a.id, boardID: pins.id)
        let b = try XCTUnwrap(store.createTextItem("Before"))
        await store.flush()
        let original = try XCTUnwrap(store.deleteRecordingReceipt(entryIDs: [a.id, b.id]))
        await store.flush()
        let later = try XCTUnwrap(store.createTextItem("Later"))
        let other = try XCTUnwrap(store.deleteRecordingReceipt(entryIDs: [later.id]))
        XCTAssertEqual(store.undoDeletion(original).entryIDs, [b.id, a.id])
        XCTAssertTrue(store.undoDeletion(original).isEmpty)
        store.editText(entryID: b.id, text: "After")
        XCTAssertEqual(store.undoDeletion(other).entryIDs, [later.id])
        await store.finishPendingCaptures()
        XCTAssertEqual(store.entries.map(\.id), [later.id, b.id, a.id])
        let restored = try XCTUnwrap(store.entries.last)
        XCTAssertEqual(restored.pinboardIDs, [pins.id])
        XCTAssertEqual(restored.payload(NSPasteboard.PasteboardType.string.rawValue), Data(large.utf8))
        for (text, expected) in [("After", b.id), (large, a.id)] {
            store.seedIsolatedPasteboard(sourceName: "Fixture", sourceBundleID: "test.fixture") {
                $0.setString(text, forType: .string)
            }
            await store.finishPendingCaptures()
            XCTAssertEqual(store.entries.count, 3)
            XCTAssertEqual(store.entries.first?.id, expected)
        }
        await store.flush()
    }
}
