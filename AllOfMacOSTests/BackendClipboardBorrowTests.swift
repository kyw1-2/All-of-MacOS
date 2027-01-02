import AppKit
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendClipboardBorrowTests: XCTestCase {
    func testAnAbandonedBorrowDoesNotRecordTheNewerItemAsTheEarlierCopy() async throws {
        for isBack in [false, true] {
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("AOM-Borrow-History-\(UUID().uuidString)"))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { pasteboard.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
            let store = ClipboardStore(directory: folder, pasteboard: pasteboard)
            await store.ready()
            store.start()
            defer { store.stop() }
            pasteboard.clearContents()
            pasteboard.setString("original", forType: .string)
            let release = store.beginInternalSuppression(originalWasRestored: { isBack })
            pasteboard.clearContents()
            pasteboard.setString(isBack ? "original" : "unrelated", forType: .string)
            release()
            await store.finishPendingCaptures()
            XCTAssertEqual(store.entries.count, isBack ? 1 : 0)
        }
    }
}
