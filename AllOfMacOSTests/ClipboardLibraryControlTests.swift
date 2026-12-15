import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardLibraryControlTests: XCTestCase {
    func testReadingTitleNamesTheEditedItemRatherThanItsTypeAndNeverUnmasksIt() {
        var entry = ClipboardEntry(title: "회의 메모", text: "회의 메모", items: [])
        XCTAssertEqual(ClipboardCardTitle.reader(entry, concealed: false), "회의 메모")
        XCTAssertEqual(ClipboardCardTitle.reader(entry, concealed: true), ClipboardSecretDisplay.rowLabel)
        entry.title = ""
        XCTAssertEqual(ClipboardCardTitle.reader(entry, concealed: false), entry.kind.displayName)
    }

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
            var reads = 0
            _ = try await reviewed.write(to: store, playSound: false) {
                // No timers: emulate a second window changing lifetime after
                // preparation and immediately before the board would be cleared.
                reads += 1
                if reads == 2 { store.setLifetime(.pasteOnce, entryIDs: [sample.id]) }
                return store.entries.first { $0.id == sample.id }
            }
            XCTFail("A stale copy must not consume a newly single-use item")
        } catch is CancellationError { }
        XCTAssertEqual(board.changeCount, before)
        XCTAssertTrue(store.entries.contains { $0.id == sample.id && $0.pastesOnce })
        XCTAssertNil(store.lastBurnReceipt)
        await store.flush()
    }

    func testSharedCopyReadsOnlyTheReviewedLiveRowAndReturnsABoundedDisplayTitle() async throws {
        let board = NSPasteboard(name: .init("AOMLibraryCopy.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let text = String(repeating: "메모 ", count: 22) + "done"
        let sample = try XCTUnwrap(store.createTextItem(text))
        let ticket = ClipboardLibraryIntent(sample)
        let before = board.changeCount
        do {
            _ = try await ticket.write(to: store, playSound: false) { nil }
            XCTFail("Leaving the originating surface must cancel the copy")
        } catch is CancellationError { }
        XCTAssertEqual(board.changeCount, before)
        var reads = 0
        let title = try await ticket.write(to: store, plainText: true, playSound: false) {
            reads += 1
            return store.entries.first { $0.id == sample.id }
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(title, String(ClipboardSecretDisplay.title(sample).prefix(40)))
        XCTAssertEqual(board.string(forType: .string), text)
        await store.flush()
    }

    func testPasteVersionBelongsToTheWriteAndItsOwnReorderDoesNotVetoPasteOnce() async throws {
        let board = NSPasteboard(name: .init("AOMLibraryPaste.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let sample = try XCTUnwrap(store.createTextItem("Single use"))
        _ = try XCTUnwrap(store.createTextItem("Another entry"))
        store.setLifetime(.pasteOnce, entryIDs: [sample.id])
        let reviewed = try XCTUnwrap(store.entries.first { $0.id == sample.id })
        XCTAssertTrue(reviewed.pastesOnce)
        var reads = 0
        let version = try await ClipboardLibraryIntent(reviewed).writeVersion(to: store, plainText: true) {
            reads += 1
            return store.entries.first { $0.id == sample.id }
        }
        XCTAssertEqual(reads, 2, "The store's post-write Paste Once hook cannot reuse a changed selection.")
        XCTAssertEqual(version, board.changeCount)
        XCTAssertEqual(board.string(forType: .string), "Single use")
        board.clearContents()
        XCTAssertNotEqual(version, board.changeCount, "A newer clipboard cannot inherit this paste.")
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
