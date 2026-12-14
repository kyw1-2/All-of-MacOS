import AppKit
import Security
import XCTest
import AOMCore
@testable import AllOfMacOS

/// Every fixture uses a private board, a unique directory and injected errors.
@MainActor
final class ClipboardRetrySafetyTests: XCTestCase {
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
