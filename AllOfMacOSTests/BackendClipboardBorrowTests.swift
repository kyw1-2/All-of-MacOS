import AppKit
import ApplicationServices
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendClipboardBorrowTests: XCTestCase {
    func testBackgroundSnapshotCannotOutliveItsDeliveryVersion() {
        let copy = PasteboardSnapshot(items: [["public.utf8-plain-text": Data("fixture".utf8)]])
        XCTAssertEqual(PasteboardSnapshot.validated(copy, expected: 5, readVersion: 5, deliveryVersion: 5), copy)
        XCTAssertNil(PasteboardSnapshot.validated(copy, expected: 5, readVersion: 6, deliveryVersion: 6))
        XCTAssertNil(PasteboardSnapshot.validated(copy, expected: 5, readVersion: 5, deliveryVersion: 6))
        XCTAssertNil(PasteboardSnapshot.validated(nil, expected: 5, readVersion: 5, deliveryVersion: 5))
    }

    func testUnknownOriginChangedAppAndPrivateUpdatesCannotBecomeBorrowedSelection() {
        let text = ["public.utf8-plain-text"]
        XCTAssertTrue(TextActionPasteboard.acceptsCopy(types: text, asked: 7, front: 7, allowed: true))
        XCTAssertFalse(TextActionPasteboard.acceptsCopy(types: text, asked: nil, front: nil, allowed: true))
        XCTAssertFalse(TextActionPasteboard.acceptsCopy(types: text, asked: 7, front: 8, allowed: true))
        XCTAssertFalse(TextActionPasteboard.acceptsCopy(types: text, asked: 7, front: 7, allowed: false))
        for marker in ["com.apple.is-remote-clipboard"] + Array(AOMPasteboardPrivacy.markerTypes) {
            XCTAssertFalse(TextActionPasteboard.acceptsCopy(types: text + [marker], asked: 7, front: 7, allowed: true))
        }
    }

    func testKnownAXFieldCannotBeChangedOrLostDuringAPendingCopy() {
        let original = AXUIElementCreateApplication(99_999), other = AXUIElementCreateApplication(99_998)
        XCTAssertTrue(TextActionPasteboard.knownFocusMatches(original, actual: original))
        XCTAssertFalse(TextActionPasteboard.knownFocusMatches(original, actual: nil))
        XCTAssertFalse(TextActionPasteboard.knownFocusMatches(original, actual: other))
        XCTAssertTrue(TextActionPasteboard.knownFocusMatches(nil, actual: nil))
    }

    func testOversizedNamedPasteboardIsNotPartiallyBorrowed() async {
        let board = NSPasteboard(name: NSPasteboard.Name("AOM-Borrow-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        XCTAssertTrue(PasteboardSnapshot(items: [["public.utf8-plain-text": Data("fixture".utf8)],
                                                ["com.example.payload": Data(count: 1000)]]).restore(to: board))
        let saved = await withCheckedContinuation { continuation in
            PasteboardSnapshot.capture(board, limit: 128) { continuation.resume(returning: $0) }
        }
        XCTAssertNil(saved)
        XCTAssertEqual(board.pasteboardItems?.count, 2)
    }
    func testAbandonedBorrowDoesNotRecordNewItemAsMissedOriginal() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("AOM-Borrow-History-\(UUID().uuidString)"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: pasteboard)
        await store.ready()
        store.start()
        defer { store.stop() }
        pasteboard.clearContents()
        pasteboard.setString("original", forType: .string)
        let release = store.beginInternalSuppression(originalWasRestored: { false })
        pasteboard.clearContents()
        pasteboard.setString("unrelated", forType: .string)
        release()
        await store.finishPendingCaptures()
        XCTAssertTrue(store.entries.isEmpty, "an ambiguous copy cannot be attributed to the earlier origin")
        XCTAssertEqual(pasteboard.string(forType: .string), "unrelated")
    }
}
