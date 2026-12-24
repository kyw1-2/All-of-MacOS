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

    // MARK: What is kept in memory

    func testABlobIsFoundByItsHashInItsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-14-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ClipboardBlobVault()
        var references: [(data: Data, payload: Data)] = []
        for (place, text) in [("one", "first payload"), ("one", "second payload"), ("two", "third payload")] {
            let blobs = folder.appendingPathComponent(place, isDirectory: true)
            try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
            let payload = Data(text.utf8), name = payload.sha256Hex
            try payload.write(to: blobs.appendingPathComponent(name))
            XCTAssertFalse(vault.isRegistered(name))
            vault.register(name: name, file: blobs.appendingPathComponent(name), encrypted: false)
            XCTAssertTrue(vault.isRegistered(name))
            references.append((ClipboardBlobVault.reference(name: name, size: payload.count), payload))
        }
        for (reference, payload) in references { XCTAssertEqual(vault.resolve(reference, caching: false), payload) }
        XCTAssertEqual(vault.cachedByteCount, 0)
        // Its bytes changed on disk, or it is gone: nothing is handed out.
        let changed = references[0].payload.sha256Hex
        try Data("other".utf8).write(to: folder.appendingPathComponent("one").appendingPathComponent(changed))
        XCTAssertNil(vault.resolve(references[0].data))
        // Copied text that only looks like a reference stays that text.
        let capitals = ClipboardBlobVault.reference(name: changed.uppercased(), size: 5)
        XCTAssertEqual(vault.resolve(capitals), capitals)
    }

    func testAReferenceIsReadStrictly() {
        let name = String(repeating: "0f", count: 32)
        func parsed(_ text: String) -> Int? { ClipboardBlobVault.parse(Data(text.utf8))?.size }
        XCTAssertEqual(parsed("AOMLAZY1:\(name):0"), 0)
        XCTAssertEqual(parsed("AOMLAZY1:\(name):20971520"), 20_971_520)
        XCTAssertEqual(ClipboardBlobVault.parse(Data("AOMLAZY1:\(name):7".utf8))?.name, name)
        for text in ["AOMLAZY1:\(name):", "AOMLAZY1:\(name)-7", "AOMLAZY1:\(name):7x", "AOMLAZY1:\(name):-7",
                     "AOMLAZY1:\(name.dropLast())g:7", "AOMLAZY1:\(name):99999999999999999999", "AOMLAZY2:\(name):7"] {
            XCTAssertNil(parsed(text), text)
            XCTAssertEqual(ClipboardBlobVault.size(of: Data(text.utf8)), text.utf8.count, "ordinary text counts as itself")
        }
        // A slice of other data has indices of its own.
        let slice = Data("xx AOMLAZY1:\(name):42".utf8).dropFirst(3)
        XCTAssertEqual(ClipboardBlobVault.parse(slice)?.name, name)
        XCTAssertEqual(ClipboardBlobVault.size(of: slice), 42)
    }

    func testAnIdleCacheIsEmptiedOnce() async {
        let emptied = expectation(description: "emptied")
        let idle = ClipboardIdleClear(after: 0) { emptied.fulfill() }
        idle.touch()
        await fulfillment(of: [emptied], timeout: 5)
        withExtendedLifetime(idle) {}
    }

    // MARK: Search

    func testASearchByMeaningWithoutAModelStillFindsTheWords() {
        let items = [clip("회의록 초안"), clip("lunch at noon"), clip("다음 회의록은 금요일")]
        let found = ClipboardMeaningIndex.byWords("회의록", in: items[...], hidden: { _ in false })
        XCTAssertEqual(found?.map(\.id), [items[0].id, items[2].id])
        XCTAssertEqual(ClipboardMeaningIndex.byWords("회의록", in: items[...], hidden: { $0.id == items[0].id })?.map(\.id), [items[2].id])
    }

    /// Whichever models this Mac has, an item with the words is in the answer.
    func testASearchByMeaningNeverLosesAnItemWithTheWords() throws {
        let index = ClipboardMeaningIndex()
        let far = clip("invoice invoice 4471 parking garage umbrella volcano"), korean = clip("영수증 4471")
        XCTAssertTrue(try XCTUnwrap(index.rank("umbrella", in: [far, korean], isSecret: { _ in false })).contains { $0.id == far.id })
        XCTAssertTrue(try XCTUnwrap(index.rank("영수증", in: [far, korean], isSecret: { _ in false })).contains { $0.id == korean.id })
    }

    func testAWordThatMatchesNothingHidesNoOtherPlace() {
        let line = ClipboardOCRLine(text: "abc abc", box: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(ClipboardImageText.matchBoxes(in: [line], terms: ["\u{0301}", "abc"]).count, 2)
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
