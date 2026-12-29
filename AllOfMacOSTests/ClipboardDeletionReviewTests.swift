import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ClipboardDeletionReviewTests: XCTestCase {
    func testPinUndoDoesNotMoveALaterSelectionBack() async throws {
        let store = ClipboardStore()
        await store.ready()
        store.settings.onePinboardPerItem = true
        let a = store.createBoard(name: "A"), b = store.createBoard(name: "B"), c = store.createBoard(name: "C")
        let items = try ["one", "two"].map { try XCTUnwrap(store.createTextItem($0)) }
        store.pin(entryIDs: Set(items.map(\.id)), boardID: a.id)
        var undo: ClipActionList.Undo?
        ClipActionList.setPinned(true, store.entries, on: b, in: store) { _, _, action in undo = action }
        store.pin(entryID: items[0].id, boardID: c.id)
        try XCTUnwrap(undo).run()
        XCTAssertEqual(store.entries.first { $0.id == items[0].id }?.pinboardIDs, [c.id])
        XCTAssertEqual(store.entries.first { $0.id == items[1].id }?.pinboardIDs, [a.id])
    }

    func testBoardUndoRespectsALaterExclusivePin() async throws {
        let store = ClipboardStore()
        await store.ready()
        store.settings.onePinboardPerItem = true
        let a = store.createBoard(name: "A"), b = store.createBoard(name: "B")
        let entry = try XCTUnwrap(store.createTextItem("draft"))
        store.pin(entryID: entry.id, boardID: a.id)
        let review = try XCTUnwrap(store.reviewBoardDeletion(id: a.id))
        let deleted = try XCTUnwrap(store.deleteBoard(review: review, deletingItems: false))
        store.pin(entryID: entry.id, boardID: b.id)
        XCTAssertEqual(store.undoDeletion(deleted.receipt).boardCount, 1)
        XCTAssertEqual(store.entries.first?.pinboardIDs, [b.id])
    }

    func testPinboardReviewRejectsSameCountReplacementAndEdits() async throws {
        let store = ClipboardStore()
        await store.ready()
        let board = store.createBoard(name: "Drafts")
        let first = try XCTUnwrap(store.createTextItem("First"))
        let second = try XCTUnwrap(store.createTextItem("Second"))
        store.pin(entryID: first.id, boardID: board.id)
        let original = try XCTUnwrap(store.reviewBoardDeletion(id: board.id))

        store.unpin(entryID: first.id, boardID: board.id)
        store.pin(entryID: second.id, boardID: board.id)
        let replacement = try XCTUnwrap(store.reviewBoardDeletion(id: board.id))
        XCTAssertEqual(original.onlyHere, replacement.onlyHere)
        XCTAssertNil(store.deleteBoard(review: original, deletingItems: true))

        store.editText(entryID: second.id, text: "Revised")
        XCTAssertNil(store.deleteBoard(review: replacement, deletingItems: true))
        XCTAssertEqual(Set(store.entries.map(\.id)), [first.id, second.id])
        XCTAssertEqual(store.itemsOnlyOnBoard(board.id), 1)
        XCTAssertFalse(store.canUndoDeletion)
    }

    func testSharedItemCannotBecomeExclusiveAfterConfirmationAppears() async throws {
        let store = ClipboardStore()
        await store.ready()
        let a = store.createBoard(name: "A")
        let b = store.createBoard(name: "B")
        let item = try XCTUnwrap(store.createTextItem("Shared"))
        store.pin(entryID: item.id, boardID: a.id)
        store.pin(entryID: item.id, boardID: b.id)
        let review = try XCTUnwrap(store.reviewBoardDeletion(id: a.id))
        XCTAssertEqual(review.onlyHere, 0)
        store.unpin(entryID: item.id, boardID: b.id)
        XCTAssertNil(store.deleteBoard(review: review, deletingItems: true))
        XCTAssertEqual(store.itemsOnlyOnBoard(a.id), 1)
    }

    func testPinboardToastUndoesOnlyItsOwnDeletionDespiteLaterShelfDelete() async throws {
        let store = ClipboardStore()
        await store.ready()
        let board = store.createBoard(name: "Work")
        let first = try XCTUnwrap(store.createTextItem("On board"))
        store.pin(entryID: first.id, boardID: board.id)
        let review = try XCTUnwrap(store.reviewBoardDeletion(id: board.id))
        let other = try XCTUnwrap(store.createTextItem("Unrelated copy"))
        let result = try XCTUnwrap(store.deleteBoard(review: review, deletingItems: true))
        XCTAssertEqual(result.deleted, 1)
        XCTAssertNotNil(store.deleteRecordingReceipt(entryIDs: [other.id]))

        let restored = store.undoDeletion(result.receipt)
        XCTAssertEqual(restored.boardCount, 1)
        XCTAssertEqual(restored.entryIDs, [first.id])
        XCTAssertEqual(store.itemsOnlyOnBoard(board.id), 1)
        XCTAssertTrue(store.undoDeletion(result.receipt).isEmpty)
        XCTAssertEqual(store.undoDeletion(), [other.id])
    }

    func testKeepItemsRequiresSamePinboardAndRestoresMembership() async throws {
        let store = ClipboardStore()
        await store.ready()
        let board = store.createBoard(name: "Original")
        let item = try XCTUnwrap(store.createTextItem("Keep"))
        store.pin(entryID: item.id, boardID: board.id)
        let old = try XCTUnwrap(store.reviewBoardDeletion(id: board.id))
        store.renameBoard(id: board.id, name: "Renamed")
        XCTAssertNil(store.deleteBoard(review: old, deletingItems: false))
        let fresh = try XCTUnwrap(store.reviewBoardDeletion(id: board.id))
        let result = try XCTUnwrap(store.deleteBoard(review: fresh, deletingItems: false))
        XCTAssertEqual(result.deleted, 0)
        XCTAssertNil(store.deleteBoard(review: fresh, deletingItems: false))
        XCTAssertEqual(store.entries.map(\.id), [item.id])
        XCTAssertTrue(try XCTUnwrap(store.entries.first).pinboardIDs.isEmpty)
        XCTAssertEqual(store.undoDeletion(result.receipt).boardCount, 1)
        XCTAssertEqual(store.itemsOnlyOnBoard(board.id), 1)
    }

    func testEraseHistoryRejectsNewOrEditedClipsAndPreservesPinnedItems() async throws {
        let store = ClipboardStore()
        await store.ready()
        let board = store.createBoard(name: "Pinned")
        let pinned = try XCTUnwrap(store.createTextItem("Keep"))
        store.pin(entryID: pinned.id, boardID: board.id)
        XCTAssertFalse(store.eraseHistory(ifUnchanged: store.reviewHistoryErase()))

        let first = try XCTUnwrap(store.createTextItem("Old"))
        let original = store.reviewHistoryErase()
        let second = try XCTUnwrap(store.createTextItem("New"))
        XCTAssertFalse(store.eraseHistory(ifUnchanged: original))
        let beforeEdit = store.reviewHistoryErase()
        store.editText(entryID: first.id, text: "Edited")
        XCTAssertFalse(store.eraseHistory(ifUnchanged: beforeEdit))
        XCTAssertFalse(store.canUndoDeletion)

        let current = store.reviewHistoryErase()
        XCTAssertEqual(current.count, 2)
        XCTAssertTrue(store.eraseHistory(ifUnchanged: current))
        XCTAssertEqual(store.entries.map(\.id), [pinned.id])
        XCTAssertEqual(Set(store.undoDeletion()), [first.id, second.id])
    }
}
