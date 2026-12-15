import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardLibraryControlTests: XCTestCase {
    func testMasterAndSettingsAlwaysOverridePauseAndSaving() {
        for enabled in [false, true] {
            for paused in [false, true] {
                for loading in [false, true] {
                    let state = ClipboardLibrarySaving(engineOn: false, enabled: enabled, paused: paused,
                                                       resumesSoon: true, loading: loading, storage: .ok)
                    XCTAssertEqual(state.status, .pausedWithAOM)
                    XCTAssertFalse(state.status.isSaving)
                    XCTAssertFalse(state.canPause)
                    XCTAssertFalse(state.canResume)
                }
                let off = ClipboardLibrarySaving(engineOn: true, enabled: false, paused: paused,
                                                resumesSoon: true, loading: false, storage: .ok)
                XCTAssertEqual(off.status, .historyOff)
                XCTAssertFalse(off.canPause)
                XCTAssertFalse(off.canResume)
            }
        }
    }

    func testTemporaryPauseCanStopMemoryCollectionButResumeRequiresReadyStorage() {
        let states: [ClipboardStore.StorageStatus] = [.ok, .transientFailure, .unreadableArchive]
        for storage in states {
            for loading in [false, true] {
                for paused in [false, true] {
                    let state = ClipboardLibrarySaving(engineOn: true, enabled: true, paused: paused,
                                                       resumesSoon: true, loading: loading, storage: storage)
                    XCTAssertEqual(state.canPause, !paused)
                    XCTAssertEqual(state.canResume, storage == .ok && !loading && paused)
                    XCTAssertEqual(state.status.isSaving, storage == .ok && !loading && !paused)
                }
            }
        }
    }

    func testAStaleBoardActionCannotReverseAnEarlierPinOrTouchANewItem() {
        let entry = ClipboardEntry(title: "Sample", items: [])
        let action = ClipboardLibraryIntent(entry)
        XCTAssertNotNil(action.resolve(entry, matchingBoards: true))
        var current = entry
        current.pinboardIDs.insert(UUID())
        XCTAssertNil(action.resolve(current, matchingBoards: true))
        XCTAssertNotNil(action.resolve(current))
        let unpin = ClipboardLibraryIntent(current)
        XCTAssertNil(unpin.resolve(entry, matchingBoards: true))
        current.contentRevision = UUID()
        XCTAssertNil(unpin.resolve(current))
        current = entry
        current.id = UUID()
        XCTAssertNil(action.resolve(current))
        XCTAssertNil(action.resolve(nil))
    }

    func testPasteOnceEnabledWhilePreparingACopyDoesNotConsumeOrWriteIt() async throws {
        let board = NSPasteboard(name: .init("AOMLibraryCommit.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let sample = try XCTUnwrap(store.createTextItem("Synthetic clip"))
        let reviewed = ClipboardLibraryIntent(sample)
        let before = board.changeCount
        do {
            _ = try await store.writeAsync(entryIDs: [sample.id], playSound: false, shouldCommit: {
                // No timers: emulate a second window changing lifetime after
                // preparation and immediately before the board would be cleared.
                store.setLifetime(.pasteOnce, entryIDs: [sample.id])
                return reviewed.resolve(store.entries.first { $0.id == sample.id }) != nil
            })
            XCTFail("A stale copy must not consume a newly single-use item")
        } catch is CancellationError { }
        XCTAssertEqual(board.changeCount, before)
        XCTAssertTrue(store.entries.contains { $0.id == sample.id && $0.pastesOnce })
        XCTAssertNil(store.lastBurnReceipt)
        await store.flush()
    }

    func testHistoryActionRejectsExpiryAndPasteOnceChangeEvenWithTheSameID() {
        let now = Date(timeIntervalSince1970: 10_000)
        var item = ClipboardEntry(title: "Sample", items: [])
        let original = ClipboardLibraryIntent(item)
        item.expiresAt = now.addingTimeInterval(3)
        XCTAssertNil(original.resolve(item, now: now))
        let temporary = ClipboardLibraryIntent(item)
        XCTAssertNotNil(temporary.resolve(item, now: now))
        XCTAssertNil(temporary.resolve(item, now: now.addingTimeInterval(3)))
        item.burnAfterPaste = true
        XCTAssertNil(temporary.resolve(item, now: now))
    }
}
