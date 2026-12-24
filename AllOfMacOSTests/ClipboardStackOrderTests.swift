import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// No system pasteboard, event injection, app activation or history stores.
@MainActor
final class ClipboardStackOrderTests: XCTestCase {
    private func clips(_ count: Int) -> [ClipboardEntry] {
        (0..<count).map { ClipboardEntry(title: "Fixture \($0)", items: []) }
    }

    private func queued(_ entries: [ClipboardEntry]) -> ClipboardPanelState {
        let state = ClipboardPanelState()
        let ids = entries.map(\.id)
        state.stack = state.stackReversed ? Array(ids.reversed()) : ids
        return state
    }

    func testSkipAndMoveRespectVisualOrderWithoutDroppingAnOccurrence() throws {
        let entries = clips(3)
        let a = entries[0].id, b = entries[1].id, c = entries[2].id
        for reversed in [false, true] {
            let order = ClipboardStackOrder(ids: reversed ? [c, b, a] : [a, b, c], reversed: reversed)
            let rows = order.rows(in: entries)
            XCTAssertEqual(rows.map(\.entry.id), [a, b, c])
            func moved(_ edit: ClipboardStackOrder.Edit, _ ordinal: Int) throws -> [UUID] {
                let ids = try XCTUnwrap(order.editing(edit, at: rows[ordinal].position))
                return reversed ? Array(ids.reversed()) : ids
            }
            XCTAssertEqual(try moved(.last, 0), [b, c, a])
            XCTAssertEqual(try moved(.up, 1), [b, a, c])
            XCTAssertEqual(try moved(.down, 1), [a, c, b])
            XCTAssertEqual(try moved(.first, 2), [c, a, b])
            XCTAssertNil(order.editing(.up, at: rows[0].position))
            XCTAssertNil(order.editing(.down, at: rows[2].position))
            XCTAssertNil(order.editing(.first, at: -1))
        }
    }

    func testRepeatedCopiesHaveDistinctRowsEvenWithAHoleAndRemoveOnlyOne() {
        let entries = clips(2)
        let a = entries[0].id, b = entries[1].id, missing = UUID()
        let order = ClipboardStackOrder(ids: [a, missing, b, a], reversed: true)
        let rows = order.rows(in: entries)
        XCTAssertEqual(rows.map(\.position), [3, 2, 0])
        XCTAssertEqual(Set(rows.map(\.paletteID)).count, 3)
        XCTAssertEqual(order.editing(.remove, at: rows[0].position), [a, missing, b])
        XCTAssertEqual(order.editing(.remove, at: rows[2].position), [missing, b, a])
    }

    func testOnlyCompletedItemsAdvanceProgressAndOnePutBackReversesOneStep() throws {
        let entries = clips(5)
        let state = queued(entries)
        state.completeStackItem(entries[0], expected: state.stackOrder)
        let first = try XCTUnwrap(state.stackReceipt)
        state.completeStackItem(entries[1], expected: state.stackOrder)
        let second = try XCTUnwrap(state.stackReceipt)
        XCTAssertEqual(state.stackCompleted, 2)
        XCTAssertEqual(state.stack.count + state.stackCompleted, 5)
        XCTAssertFalse(state.putBack(first, in: entries))
        XCTAssertTrue(state.putBack(second, in: entries))
        XCTAssertEqual(state.nextStackID, entries[1].id)
        XCTAssertEqual(state.stackCompleted, 1)
        XCTAssertEqual(state.stack.count, 4)
        XCTAssertFalse(state.putBack(second, in: entries))
        let next = try XCTUnwrap(state.stackOrder.rows(in: entries).first)
        XCTAssertTrue(state.editStack(.last, at: next.position, expected: state.stackOrder))
        XCTAssertEqual(state.stackCompleted, 1)
        XCTAssertEqual(state.nextStackID, entries[2].id)
        state.stack.append(UUID())
        XCTAssertEqual(state.stackCompleted + state.stack.count, 6)
    }

    func testFinalItemCanBePutBackButNewBatchCannotReviveOldReceipt() throws {
        let entries = clips(2)
        let state = queued(entries)
        state.completeStackItem(entries[0], expected: state.stackOrder)
        state.completeStackItem(entries[1], expected: state.stackOrder)
        XCTAssertTrue(state.stack.isEmpty)
        let receipt = try XCTUnwrap(state.stackReceipt)
        XCTAssertTrue(state.putBack(receipt, in: entries))
        XCTAssertEqual(state.stackCompleted, 1)
        state.completeStackItem(entries[1], expected: state.stackOrder)
        let latest = try XCTUnwrap(state.stackReceipt)
        XCTAssertFalse(state.putBack(receipt, in: entries))
        state.stack.append(entries[0].id)
        XCTAssertEqual(state.stackCompleted, 0)
        XCTAssertFalse(state.putBack(latest, in: entries))
    }

    func testExpiredDeletedEditedAndPasteOnceItemsCannotBeRestored() throws {
        let entry = clips(1)[0]
        let state = queued([entry])
        state.completeStackItem(entry, expected: state.stackOrder)
        let receipt = try XCTUnwrap(state.stackReceipt)
        var expired = entry, edited = entry, single = entry
        expired.expiresAt = .distantPast
        edited.contentRevision = UUID()
        single.burnAfterPaste = true
        for entries in [[], [expired], [edited], [single]] {
            XCTAssertFalse(state.putBack(receipt, in: entries))
        }
        XCTAssertTrue(state.stack.isEmpty)
        state.pruneStack(in: [])
        XCTAssertNil(state.stackReceipt)
        let once = queued([single, single])
        once.completeStackItem(single, expected: once.stackOrder)
        XCTAssertNil(once.stackReceipt)
        XCTAssertTrue(once.stack.isEmpty)
    }

    func testStaleDragRemoveAndLateCompletionDoNotMutateTheChangedQueue() {
        let entries = clips(3)
        let state = queued(entries)
        let original = state.stackOrder
        let opposite = ClipboardStackOrder(ids: original.ids, reversed: !original.reversed, generation: original.generation)
        state.reorderStack(from: 2, before: 0, expected: opposite)
        XCTAssertEqual(state.stackOrder, original)
        state.stack.append(UUID())
        let changed = state.stack
        XCTAssertFalse(state.editStack(.remove, at: 0, expected: original))
        state.reorderStack(from: 0, before: 2, expected: original)
        state.completeStackItem(entries[0], expected: original)
        XCTAssertEqual(state.stack, changed)
        XCTAssertEqual(state.stackCompleted, 0)
        XCTAssertNil(state.stackReceipt)
    }

    func testStalePasteButtonNeverSubstitutesANeighbourOrRevisedContent() {
        let entries = clips(2)
        let state = queued(entries)
        let order = state.stackOrder
        var revised = entries[0]
        revised.contentRevision = UUID()
        XCTAssertNil(state.stackHead(in: [revised, entries[1]], expected: order, displayed: entries[0]))
        XCTAssertNil(state.stackHead(in: entries, expected: order, displayed: entries[1]))
        XCTAssertNil(state.stackHead(in: [entries[1]], expected: order, displayed: entries[0]))
        XCTAssertNil(state.stackHead(in: entries, expected: order, displayed: entries[0]))
        XCTAssertEqual(state.stackHead(in: entries)?.id, entries[1].id)
        XCTAssertEqual(state.stackCompleted, 0)
    }

    func testInspectorKeysRespectIMETextEditingActionsAndPlainArrows() {
        func key(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags = .command,
                 query: String = "", actions: Bool = false, marked: Bool = false, undo: Bool = false,
                 editing: Bool = false) -> ClipboardStackKey? {
            ClipboardStackKey.action(code: code, modifiers: modifiers, query: query, actionsOpen: actions,
                                     composing: marked, editorCanUndo: undo, editingText: editing)
        }
        XCTAssertEqual(key(126, [.command, .function]), .up)
        XCTAssertEqual(key(125), .down)
        XCTAssertEqual(key(6), .putBack)
        XCTAssertNil(key(6, undo: true))
        XCTAssertNil(key(6, [.command, .shift]))
        XCTAssertNil(key(126, []))
        XCTAssertNil(key(125, [.command, .option]))
        XCTAssertNil(key(125, query: "검색"))
        XCTAssertNil(key(125, actions: true))
        XCTAssertNil(key(126, marked: true))
        XCTAssertNil(key(6, editing: true))
        XCTAssertNil(key(126, editing: true))
        XCTAssertNil(key(53, [], query: "text", editing: true)) // Esc
        XCTAssertNil(key(33, .command, query: "text", editing: true)) // ⌘[
        XCTAssertNil(key(36, .option, query: "text", editing: true)) // ⌥↩
        XCTAssertNil(key(48, []))
        XCTAssertNil(key(9, [.command, .control, .option]))
    }

    func testBoardAddThenCopyElsewhereLeavesOrdinaryPasteAlone() {
        let state = ClipboardPanelState()
        let entries = clips(2)
        let a = entries[0], b = entries[1]
        state.queueSelection([a.id, a.id]) // Board / shelf, no opt-in.
        state.collectStackCopy(b.id)
        let route = state.shouldRouteStackPaste(stackVisible: true, historyVisible: false, externalTarget: true)
        XCTAssertFalse(route)
        XCTAssertEqual(route ? state.nextStackID : b.id, b.id)
        XCTAssertEqual(state.stack, [a.id])
        XCTAssertEqual(state.stackHead(in: entries, expected: state.stackOrder, displayed: a)?.id, a.id,
                       "the explicit Paste Next button still targets A")
        state.stackMode = true
        state.collectStackCopy(b.id)
        XCTAssertEqual(state.stack, [a.id, b.id])
        XCTAssertFalse(state.shouldRouteStackPaste(stackVisible: true, historyVisible: false, externalTarget: true))
    }

    func testRoutingNeedsExplicitSuccessfulStartAndStopsOnDisableOrLostFocus() {
        let state = ClipboardPanelState()
        var starts = 0, stops = 0
        func turn(_ on: Bool, allowed: Bool = true) {
            state.setStackRouting(on, start: { starts += 1; return allowed }, stop: { stops += 1 })
        }
        func routes(visible: Bool = true, shelf: Bool = false, external: Bool = true) -> Bool {
            state.shouldRouteStackPaste(stackVisible: visible, historyVisible: shelf, externalTarget: external)
        }
        state.queueSelection([UUID()])
        turn(true, allowed: false)
        XCTAssertEqual(state.stackRouting, .unavailable)
        XCTAssertFalse(routes())
        XCTAssertEqual(stops, 1)
        turn(true)
        XCTAssertTrue(routes())
        state.queueSelection([UUID()]) // Adding more does not replace a live session.
        XCTAssertTrue(routes())
        turn(true)
        XCTAssertEqual(starts, 2)
        XCTAssertFalse(routes(visible: false))
        XCTAssertFalse(routes(shelf: true))
        XCTAssertFalse(routes(external: false))
        state.stack.removeAll()
        XCTAssertFalse(routes())
        state.queueSelection([UUID()])
        turn(false)
        XCTAssertEqual(stops, 2)
        XCTAssertEqual(state.stackRouting, .manual)
        XCTAssertFalse(routes())
    }

    func testSameIDRoundTripDuplicateAndLifetimeChangeInvalidateARequest() {
        let entries = clips(2)
        let a = entries[0]
        let state = queued([a, a])
        let original = state.stackOrder
        XCTAssertTrue(state.isCurrentStackRequest(a, order: original, in: entries))
        let first = state.stackReversed ? 1 : 0
        XCTAssertTrue(state.editStack(.last, at: first, expected: original))
        XCTAssertEqual(state.stack, original.ids)
        XCTAssertFalse(state.isCurrentStackRequest(a, order: original, in: entries))
        let reordered = state.stackOrder
        let duplicates = reordered.rows(in: entries)
        XCTAssertEqual(duplicates.map(\.position), [first, 1 - first])
        XCTAssertNotEqual(duplicates[0].paletteID, duplicates[1].paletteID)
        var single = a
        single.burnAfterPaste = true
        XCTAssertFalse(state.isCurrentStackRequest(a, order: reordered, in: [single]))
        var edited = a
        edited.contentRevision = UUID()
        XCTAssertFalse(state.isCurrentStackRequest(a, order: reordered, in: [edited]))
        state.resetStackProgress() // Closing keeps the queued IDs, not a pending request.
        XCTAssertFalse(state.isCurrentStackRequest(a, order: reordered, in: entries))
        XCTAssertEqual(state.stack, original.ids)
    }

    func testSkipDuringAsyncPreparationDoesNotWriteOrConsumePasteOnce() async throws {
        // A unique private fixture, never NSPasteboard.general or an app.
        let board = NSPasteboard(name: .init("AOMStackTest.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let store = ClipboardStore(pasteboard: board)
        await store.ready()
        let first = try XCTUnwrap(store.createTextItem("Queue fixture A"))
        let second = try XCTUnwrap(store.createTextItem("Queue fixture B"))
        store.setLifetime(.pasteOnce, entryIDs: [first.id])
        let single = try XCTUnwrap(store.entries.first { $0.id == first.id })
        let state = queued([single, second])
        let order = state.stackOrder
        let count = board.changeCount
        let started = expectation(description: "preparing a synthetic clipboard payload")
        let resume = DispatchSemaphore(value: 0)
        store.prepareWriteOverride = { _, _, _ in
            started.fulfill()
            _ = resume.wait(timeout: .now() + 15)
            return [["public.utf8-plain-text": Data("Queue fixture A".utf8)]]
        }
        let operation = Task { @MainActor in
            try await store.writeAsync(entryIDs: [single.id], playSound: false, shouldCommit: {
                state.isCurrentStackRequest(single, order: order, in: store.entries)
            })
        }
        await fulfillment(of: [started], timeout: 10)
        XCTAssertTrue(state.editStack(.last, at: order.reversed ? 1 : 0, expected: order))
        resume.signal()
        do {
            _ = try await operation.value
            XCTFail("a skipped item must not reach commitWrite")
        } catch is CancellationError { }
        XCTAssertEqual(board.changeCount, count, "not even clearContents should have run")
        XCTAssertEqual(state.nextStackID, second.id)
        XCTAssertEqual(state.stackCompleted, 0)
        XCTAssertNil(store.lastBurnReceipt)
        XCTAssertTrue(store.entries.contains { $0.id == single.id && $0.pastesOnce })
    }
}
