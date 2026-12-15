import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardResultSnapshotTests: XCTestCase {
    func testIndexAndActionsMatchVisibleRowsIncludingDuplicateAndMissingIDs() {
        var entries = (0..<320).map { ClipboardEntry(title: "Item \($0)", items: []) }
        entries[312].id = entries[111].id  // A duplicate always resolves to the first row.
        entries[313].id = entries[0].id
        let snapshot = ClipboardResultSnapshot(entries, revision: 5)
        let ids = entries.map(\.id)
        let missing = UUID()
        XCTAssertEqual(snapshot.ids, ids)
        for id in ids + [missing] {
            let target = AOMActionTarget<UUID>(selected: id)
            XCTAssertEqual(snapshot.index(of: id), ids.firstIndex(of: id))
            XCTAssertEqual(snapshot.preview(selected: id, fallback: nil), entries.first { $0.id == id })
            XCTAssertEqual(snapshot.resolve(target, addressedTo: nil, expecting: id),
                           target.resolve(in: entries, pending: false, id: \.id, expecting: id))
            XCTAssertNil(snapshot.resolve(target, addressedTo: nil, expecting: UUID()))
        }
        let none = AOMActionTarget<UUID>()
        XCTAssertEqual(snapshot.preview(selected: nil, fallback: ids[129]), entries[129])
        XCTAssertNil(snapshot.resolve(none, addressedTo: nil, expecting: nil))
        XCTAssertNil(snapshot.resolve(none, addressedTo: missing, expecting: nil))
        XCTAssertEqual(snapshot.resolve(none, addressedTo: ids[312], expecting: nil), entries[111])
        XCTAssertNil(snapshot.resolve(none, addressedTo: ids[112], expecting: ids[111]))
        XCTAssertEqual(snapshot.entry(ids[313]), entries[0])
    }

    func testDeepSelectionBeforeAndAfterIndexAndAcrossResultSizes() throws {
        for size in [1, 32, 256, 257, 10_000, 10_001] {
            var rows = (0..<size).map { ClipboardEntry(title: "Sample \($0)", items: []) }
            if size > 66 { rows[size - 1].id = rows[39].id }
            let snapshot = ClipboardResultSnapshot(rows, revision: 1)
            let missing = UUID()
            let last = try XCTUnwrap(rows.last).id
            for key in [missing, missing, last, last, rows[size / 2].id, last, rows[0].id, missing] {
                XCTAssertEqual(snapshot.index(of: key), rows.firstIndex { $0.id == key })
            }
        }
    }

    func testAgeOffsetsBelongToOneSnapshotAndExpireWithTheLocalDay() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var seoul = utc
        seoul.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let now = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 16)))
        let earlier = now.addingTimeInterval(-2 * 3600)
        let entries = [ClipboardEntry(title: "Fixture", createdAt: earlier, items: []),
                       ClipboardEntry(title: "Fixture", createdAt: now, items: [])]
        let page = ClipboardResultSnapshot(entries, revision: 9)
        let cache = ClipboardLibraryAgeCache()
        let first = cache.sections(page, age: .oneDay, now: now, calendar: utc)
        XCTAssertEqual(first.map(\.id), [.today])
        XCTAssertEqual(cache.sections(page, age: .oneDay, now: now, calendar: utc), first)
        XCTAssertEqual(cache.sections(page, age: .oneDay, now: now, calendar: seoul).map(\.id), [.today, .archive])
        XCTAssertEqual(cache.sections(page, age: .sevenDays, now: now, calendar: seoul).map(\.id), [.today, .recent])
        XCTAssertEqual(cache.sections(page, age: .oneDay, now: now.addingTimeInterval(86400), calendar: utc)
            .map(\.id), [.archive])

        // Same IDs, order, revision and count; a different store has different pins.
        var other = entries
        other[1].pinboardIDs = [UUID()]
        let otherPage = ClipboardResultSnapshot(other, revision: page.revision)
        let pinned = cache.sections(otherPage, age: .oneDay, now: now, calendar: utc)
        XCTAssertEqual(pinned.first?.id, .pinned)
        XCTAssertEqual(pinned.first?.rows.first?.offset, 1)
        XCTAssertEqual(cache.sections(page, age: .oneDay, now: now, calendar: utc), first)
        // A raw-array lookup must not leave its offsets with another owner.
        _ = cache.sections(other.reversed().map { $0 }, revision: 9, age: .oneDay, now: now, calendar: utc)
        XCTAssertEqual(cache.sections(page, age: .oneDay, now: now, calendar: utc), first)
    }

    func testAgeCacheDoesNotExtendTheLifetimeOfSearchResults() {
        let cache = ClipboardLibraryAgeCache()
        weak var last: ClipboardResultSnapshot?
        do {
            let page = ClipboardResultSnapshot([ClipboardEntry(title: "Fixture", items: [])], revision: 5)
            last = page
            _ = cache.sections(page, age: .oneDay, now: Date())
        }
        withExtendedLifetime(cache) { XCTAssertNil(last) }
    }

    func testTypeAppAndDateStayIndependentOfAnotherReadersCommands() async throws {
        let board = NSPasteboard(name: .init("AOMFacet.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let text = try XCTUnwrap(store.createTextItem("Fixture A"))
        let link = try XCTUnwrap(store.createTextItem("https://example.invalid/fixture"))
        let library = ClipboardPanelState()
        let other = ClipboardPanelState()
        other.kind = .link
        library.kind = .text
        library.source = try XCTUnwrap(text.sourceBundleID)
        library.recentDays = 30
        let first = try XCTUnwrap(library.displayedSnapshot(in: store))
        let second = try XCTUnwrap(other.displayedSnapshot(in: store))
        XCTAssertEqual(first.ids, [text.id])
        XCTAssertEqual(second.ids, [link.id])
        let target = AOMActionTarget<UUID>(selected: text.id)
        XCTAssertNil(second.resolve(target, addressedTo: nil, expecting: text.id))
        library.kind = nil
        XCTAssertEqual(library.displayedSnapshot(in: store)?.ids, [link.id, text.id])
        library.source = "missing-source"
        XCTAssertTrue(library.displayedSnapshot(in: store)?.ids.isEmpty == true)
        library.source = nil
        XCTAssertEqual(library.recentDays, 30)
        library.recentDays = 0
        XCTAssertFalse(library.hasFacetFilters)
        XCTAssertTrue(other.displayedSnapshot(in: store) === second)
        XCTAssertEqual(other.kind, .link)
        await store.flush()
    }

    func testSuggestionReorderPendingQueryPinDeleteAndUndoIssueDistinctPages() async throws {
        let board = NSPasteboard(name: .init("AOMSnapshot.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        _ = try XCTUnwrap(store.createTextItem("Fixture A"))
        _ = try XCTUnwrap(store.createTextItem("Fixture B"))
        let state = ClipboardPanelState()
        let initial = try XCTUnwrap(state.displayedSnapshot(in: store))
        let second = try XCTUnwrap(initial.entries.last)
        let cache = ClipboardLibraryAgeCache()
        let now = Date()
        _ = cache.sections(initial, age: .oneDay, now: now)
        XCTAssertTrue(state.displayedSnapshot(in: store) === initial)
        state.suggestedIDs = [second.id]
        let promoted = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertTrue(initial !== promoted)
        XCTAssertEqual(initial.revision, promoted.revision)
        XCTAssertEqual(promoted.ids, Array(initial.ids.reversed()))
        XCTAssertEqual(promoted.ids, state.displayedIDs)
        XCTAssertTrue(ClipboardLibraryAgeCache.addresses(cache.sections(promoted, age: .oneDay, now: now), promoted.entries))
        state.query = "Fixture"
        XCTAssertNil(state.displayedSnapshot(in: store))
        XCTAssertTrue(state.isSearchPending)
        XCTAssertTrue(state.displayedIDs.isEmpty)
        let deadline = ContinuousClock.now + .seconds(5)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
        }
        let matches = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertTrue(matches !== promoted)
        XCTAssertEqual(matches.ids, initial.ids)
        state.query = ""
        state.suggestedIDs = []
        let pinboard = store.createBoard(name: "Sample")
        store.pin(entryID: second.id, boardID: pinboard.id)
        let pinned = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertEqual(cache.sections(pinned, age: .oneDay, now: now).first?.id, .pinned)
        let removal = try XCTUnwrap(store.deleteRecordingReceipt(entryIDs: [second.id]))
        let deleted = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertNil(deleted.entry(second.id))
        XCTAssertEqual(store.undoDeletion(removal).entryIDs, [second.id])
        let restored = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertTrue(restored !== pinned)
        XCTAssertEqual(restored.entry(second.id)?.pinboardIDs, [pinboard.id])
        XCTAssertTrue(ClipboardLibraryAgeCache.addresses(cache.sections(restored, age: .oneDay, now: now), restored.entries))
        await store.flush()
    }
}
