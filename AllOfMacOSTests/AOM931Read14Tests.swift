import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 14: the first half of the clipboard. Synthetic items only;
/// the system clipboard, the network and the person's history aren't touched.
@MainActor
final class AOM931Read14Tests: XCTestCase {
    private func clip(_ text: String, title: String? = nil, source: String? = nil) -> ClipboardEntry {
        var entry = ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                                            sourceName: source, sourceBundleID: source.map { "test.\($0)" }, at: Date(timeIntervalSince1970: 1_780_000_000))
        if let title { entry.title = title }
        return entry
    }

    // MARK: The shelf

    func testUndoSaysWhatCameBack() {
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 0, boards: 0), "Nothing to restore.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 1, boards: 0), "Restored 1 item.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 3, boards: 0), "Restored 3 items.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 0, boards: 2), "Restored 2 pinboards.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 2, boards: 1), "Restored 1 pinboard and 2 items.")
    }

    private func store(_ texts: [String]) async throws -> ClipboardStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-14-\(UUID().uuidString)", isDirectory: true)
        let board = NSPasteboard(name: .init("AOM931-14.\(UUID().uuidString)"))
        addTeardownBlock {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        for text in texts { _ = try XCTUnwrap(store.createTextItem(text)) }
        return store
    }

    func testAClosedShelfForgetsItsListAndFindsItAgain() async throws {
        let store = try await store(["one", "two"])
        let state = ClipboardPanelState()
        let page = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertEqual(state.displayedIDs, page.ids)
        state.forgetResults()
        XCTAssertTrue(state.displayedIDs.isEmpty, "nothing of the old list is kept")
        XCTAssertFalse(state.isSearchPending)
        XCTAssertEqual(state.displayedSnapshot(in: store)?.ids, page.ids)
        await store.flush()
    }

    /// Suggestions lead the history. A search under way isn't theirs, and was
    /// started again when they came.
    func testSuggestionsDontRestartASearch() async throws {
        let store = try await store(["Fixture A", "Fixture B"])
        let state = ClipboardPanelState()
        state.query = "Fixture"
        XCTAssertNil(state.displayedSnapshot(in: store))
        let deadline = ContinuousClock.now + .seconds(5)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let found = try XCTUnwrap(state.displayedSnapshot(in: store))
        state.suggestedIDs = [try XCTUnwrap(found.ids.last)]
        XCTAssertTrue(state.displayedSnapshot(in: store) === found, "the same page, not a new search")
        await store.flush()
    }
}
