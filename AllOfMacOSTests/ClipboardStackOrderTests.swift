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
        let opposite = ClipboardStackOrder(ids: original.ids, reversed: !original.reversed)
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
                 query: String = "", actions: Bool = false, marked: Bool = false, undo: Bool = false) -> ClipboardStackKey? {
            ClipboardStackKey.action(code: code, modifiers: modifiers, query: query, actionsOpen: actions,
                                     composing: marked, editorCanUndo: undo)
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
        XCTAssertNil(key(48, []))
        XCTAssertNil(key(9, [.command, .control, .option]))
    }
}
