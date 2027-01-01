import AppKit
import Security
import XCTest
import AOMCore
@testable import AllOfMacOS

/// Every fixture uses a private board, a unique directory and injected errors.
@MainActor
final class ClipboardRetrySafetyTests: XCTestCase {
    func testBrokenPreferencesNeverEnableCaptureOrTrimOlderHistory() async throws {
        let suite = "ClipboardSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = Date()
        let old = ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data("fixture".utf8)]],
                                          sourceName: "Fixture", sourceBundleID: "test.fixture", at: now.addingTimeInterval(-86_400 * 90))
        let document = ClipboardHistoryArchive.Document(entries: [old], boards: [])
        let index = folder.appendingPathComponent("history-v3.json")
        try JSONEncoder().encode(document).write(to: index)
        let key = "AOMClipboardSettings.v1"
        let broken = Data("{".utf8)
        defaults.set(broken, forKey: key)
        let store = ClipboardStore(directory: folder, defaults: defaults, now: { now })
        await store.ready()
        XCTAssertFalse(store.settings.enabled)
        XCTAssertNotNil(store.lastError)
        XCTAssertEqual(store.entries.map(\.id), [old.id])
        XCTAssertEqual(defaults.data(forKey: key), broken)
        store.settings.plainText.toggle()
        XCTAssertEqual(defaults.data(forKey: key + ".unreadable"), broken)
        XCTAssertEqual(store.entries.map(\.id), [old.id])
        let legacy = Data(#"{"enabled":true,"plainText":true,"pasteDirectly":false,"maxEntries":3000,"maxBytes":209715200,"ignoredApps":["test.fixture"],"retentionDays":0}"#.utf8)
        defaults.set(legacy, forKey: key)
        let reopened = ClipboardStore(directory: folder, defaults: defaults)
        await reopened.ready()
        XCTAssertTrue(reopened.settings.enabled)
        XCTAssertTrue(reopened.settings.excludes("test.fixture"))
        XCTAssertEqual(reopened.settings.maxEntries, 3000)
        XCTAssertEqual(reopened.entries.map(\.id), [old.id])
    }

    func testManualRetryReadsTransientFailureButDoesNotReloadReadyStore() async throws {
        let board = NSPasteboard(name: .init("AOMRetryTest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        store.loadFailureOverride = ClipboardArchiveEncryption.Failure.keychain(errSecUserCanceled)
        await store.ready()
        XCTAssertEqual(store.storageStatus, .transientFailure)
        await store.retrySavingNow()
        XCTAssertEqual(store.storageStatus, .ok)
        XCTAssertFalse(store.isLoading)
        store.loadFailureOverride = ClipboardStore.StoreError.invalidArchive
        await store.retrySavingNow()
        XCTAssertNotNil(store.loadFailureOverride, "A ready store must not start another read")
        XCTAssertEqual(store.storageStatus, .ok)
    }

    func testStaleRetryCannotQuarantineUnreadableHistoryOrBlobs() async throws {
        let board = NSPasteboard(name: .init("AOMRetryTest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let blobs = folder.appendingPathComponent("blobs", isDirectory: true)
        try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let index = folder.appendingPathComponent("history-v3.json")
        let blob = blobs.appendingPathComponent("fixture")
        let bytes = Data("invalid fixture".utf8)
        try bytes.write(to: index)
        try bytes.write(to: blob)
        let store = ClipboardStore(directory: folder, pasteboard: board)
        store.loadFailureOverride = ClipboardArchiveEncryption.Failure.keychain(errSecInteractionNotAllowed)
        await store.ready()
        XCTAssertEqual(store.storageStatus, .transientFailure)

        // A queued user retry was offered while locked. The first retry
        // discovers an unreadable index before the second action runs.
        await store.retrySavingNow()
        XCTAssertEqual(store.storageStatus, .unreadableArchive)
        await store.retrySavingNow()
        XCTAssertEqual(store.storageStatus, .unreadableArchive)
        XCTAssertEqual(try Data(contentsOf: index), bytes)
        XCTAssertEqual(try Data(contentsOf: blob), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["blobs", "history-v3.json"])
    }
}
