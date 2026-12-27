import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.8: what the four new utilities show and offer.
@MainActor
final class AOM98ReturnsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    // MARK: Files to come back to

    func testAFileToComeBackToIsARowOnToday() {
        let rows = AOMTodayBoard.rows(events: [], files: [("late", "a.pdf", now.addingTimeInterval(-60)), ("later", "b.pdf", now.addingTimeInterval(600))], now: now)
        XCTAssertEqual(rows.first { $0.id == "file.late" }?.status, .due)
        XCTAssertEqual(rows.first { $0.id == "file.later" }?.status, .planned)
        XCTAssertTrue(rows.allSatisfy { $0.kind == .file })
    }

    func testOneFileIsOfferedAReminder() {
        func verbs(_ urls: [URL], folders: Set<URL> = [], reminds: Bool = true) -> [String] {
            var page = FileActionList.Page(say: { _, _ in })
            page.reminds = reminds
            return FileActionList(urls: urls, exist: true, folders: folders, page: page, live: { urls }).actions(only: [.remindMe])
                .flatMap { $0.choices.map(\.title) }
        }
        let a = URL(fileURLWithPath: "/fictional/a.pdf"), b = URL(fileURLWithPath: "/fictional/b.pdf")
        XCTAssertEqual(verbs([a]).first, "In 30 Minutes")
        XCTAssertEqual(verbs([a]).count, 3, "soon, tomorrow and a time of one's own")
        XCTAssertEqual(verbs([a, b]), [])
        XCTAssertEqual(verbs([a], folders: [a]), [])
        XCTAssertEqual(verbs([a], reminds: false), [])
    }

    func testAReminderSaysWhetherMacOSWillTellIt() {
        XCTAssertEqual(FileReminders.words(for: .notifies(now), now: now).title, "Reminder Set")
        XCTAssertTrue(FileReminders.words(for: .todayOnly(now), now: now).detail.contains("Notifications are off"))
        XCTAssertTrue(FileReminders.words(for: .failed("Choose a later time."), now: now).failed)
    }

    /// Most apps write a new file and put it where the old one was.
    func testAFileThatWasSavedAgainIsStillTheOne() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom98-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("report.txt")
        try Data("one".utf8).write(to: url)
        let store = FileReturnStore()
        _ = await store.remind(url, at: Date().addingTimeInterval(3600))
        let id = try XCTUnwrap(store.items.first?.id)
        try Data("two".utf8).write(to: url, options: .atomic)
        XCTAssertEqual(store.existing(for: url)?.id, id)
        guard case .here(let found) = await store.find(id) else { return XCTFail("lost") }
        XCTAssertEqual(found.lastPathComponent, "report.txt")
        _ = await store.remind(url, at: Date().addingTimeInterval(7200))
        XCTAssertEqual(store.items.count, 1, "moved, not a second one")
        // Moved to the Trash or away for good: said, not guessed.
        try FileManager.default.removeItem(at: url)
        guard case .missing = await store.find(id) else { return XCTFail("found what is gone") }
    }

    // MARK: Copy with Source

    func testOnlyAWholeCertainSourceIsCopiedWithoutALook() {
        XCTAssertTrue(CopyWithSource.isCertain(QuoteSource(title: "Page", address: "https://example.org/a")))
        XCTAssertTrue(CopyWithSource.isCertain(QuoteSource(title: "notes.txt")))
        XCTAssertFalse(CopyWithSource.isCertain(QuoteSource(title: "Page", address: "https://example.org/a", whole: "https://example.org/a?x=1")))
        XCTAssertFalse(CopyWithSource.isCertain(QuoteSource(title: "", address: "https://example.org/a")))
        XCTAssertFalse(CopyWithSource.isCertain(nil))
    }

    func testCopyWithSourceWaitsAtTheEndUntilItIsSwitchedOn() throws {
        var old = TextActionsSettings.defaultActions.filter { $0.id != .copyWithSource }
        old.swapAt(0, 1)
        let kept = TextActionsSettings.normalized(old)
        XCTAssertEqual(kept.last?.id, .copyWithSource)
        XCTAssertEqual(kept.last?.isOn, false)
        XCTAssertEqual(kept.dropLast().map(\.id), old.map(\.id))
        var settings = TextActionsSettings()
        settings.quoteFormat = .markdown
        XCTAssertEqual(try JSONDecoder().decode(TextActionsSettings.self, from: JSONEncoder().encode(settings)).quoteFormat, .markdown)
    }

    // MARK: Tabs with the same address

    func testNothingTwiceIsOnlySaidOfWhatWasRead() {
        XCTAssertEqual(QuickCommandPalette.nothingTwice(.init(), running: []).title, "No Browser to Read")
        let words = QuickCommandPalette.nothingTwice(.init(windows: 1), running: ["Chrome"])
        XCTAssertEqual(words.title, "No Address Is Open Twice")
        XCTAssertTrue(words.detail.hasPrefix("0 tabs in 1 window compared. Private windows are left out."))
        let tab = OpenTab(browserID: "b", browser: "Chrome", session: "1", windowID: "9", tabID: "8", window: 2, index: 7, title: "t", url: "https://example.org/?secret=1")
        XCTAssertFalse(QuickCommandPalette.place(of: tab).contains("secret"))
        XCTAssertTrue(QuickCommandPalette.place(of: tab).contains("Window 2"))
    }

    // MARK: Receipt Rows

    func testTheNextDoubtIsAfterTheOneThatWasSettled() {
        let a = ReceiptRow(page: 0, doubts: [.date, .currency]), b = ReceiptRow(page: 1, doubts: [.amount])
        let c = ReceiptRow(page: 2, doubts: [.date], isLeftOut: true)
        let next = { ReceiptReviewView.nextDoubt(in: [a, b, c], after: $0) }
        XCTAssertEqual(next(nil), .init(row: a.id, field: .date))
        XCTAssertEqual(next(.init(row: a.id, field: .date)), .init(row: a.id, field: .currency))
        XCTAssertEqual(next(.init(row: a.id, field: .currency)), .init(row: b.id, field: .amount))
        XCTAssertEqual(next(.init(row: b.id, field: .amount)), .init(row: a.id, field: .date), "from the top again")
        XCTAssertNil(ReceiptReviewView.nextDoubt(in: [c], after: nil))
    }

    func testTheCopyButtonCountsWhatItCopies() {
        XCTAssertEqual(ReceiptReviewView.copyTitle(ready: 1, of: 1), "Copy Row")
        XCTAssertEqual(ReceiptReviewView.copyTitle(ready: 6, of: 6), "Copy 6 Rows")
        XCTAssertEqual(ReceiptReviewView.copyTitle(ready: 4, of: 6), "Copy 4 of 6 Rows")
    }

    func testACurrencyThatIsNotPrintedIsOfferedOnlyWhereItIsPlain() {
        func read(_ lines: [String]) -> ReceiptRow { ReceiptFields.read(lines.map { ReceiptLine($0) }, page: 0) }
        let korean = read(["한빛문구", "2026-12-24", "합계 11,000"])
        XCTAssertEqual(korean.values[.currency], "KRW")
        XCTAssertTrue(korean.isReady)
        let dollar = read(["Shop", "2026-12-24", "Total $8.45"])
        XCTAssertEqual(dollar.candidates[.currency]?.map(\.value), ["USD", "CAD", "AUD"])
        XCTAssertFalse(dollar.isReady)
        XCTAssertNil(read(["Shop", "2026-12-24", "Total 8.45"]).values[.currency])
    }
}
