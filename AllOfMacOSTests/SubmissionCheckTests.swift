import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.7: files that are handed in together.
final class SubmissionCheckTests: XCTestCase {
    private typealias Check = SubmissionCheck

    private func item(_ path: String) -> Check.Item { .init(id: UUID(), url: URL(fileURLWithPath: "/tmp/aom-fixture/" + path)) }
    private func file(_ bytes: Int64, _ number: UInt64 = 1, changed: Int64 = 0) -> Check.Seen {
        .file(.init(volume: 1, file: number, bytes: bytes, changed: changed))
    }

    private func judge(_ files: [(String, Check.Seen)], _ rules: Check.Rules = .init()) -> Check.Result {
        let items = files.map { item($0.0) }
        return Check.evaluate(.init(shelfID: nil, items: items), seen: Dictionary(uniqueKeysWithValues: zip(items, files).map { ($0.id, $1.1) }), rules: rules)
    }

    // MARK: Limits

    func testTheLimitIsHeldToTheByte() {
        let fits = judge([("a.pdf", file(12_000_000)), ("b.pdf", file(13_000_000))], .init(total: 25_000_000))
        XCTAssertEqual(fits.verdict, .meets)
        XCTAssertNil(fits.overTotal)
        let over = judge([("a.pdf", file(12_000_000)), ("b.pdf", file(13_000_001))], .init(total: 25_000_000))
        XCTAssertEqual(over.verdict, .breaks)
        XCTAssertEqual(over.overTotal, 1)
        XCTAssertEqual(Check.headline(over), "2 files · 25 MB · 1 byte over")
    }

    func testEachFitsAndAllTogetherDoNot() {
        let result = judge([("cv.pdf", file(13_000_000)), ("work.pdf", file(13_000_000))], .init(total: 25_000_000, each: 15_000_000))
        XCTAssertTrue(result.rows.allSatisfy { $0.breaches.isEmpty })
        XCTAssertEqual(result.overTotal, 1_000_000)
        XCTAssertEqual(Check.headline(result), "2 files · 26 MB · 1 MB over")
        XCTAssertEqual(Check.summary(result), "Too large together")
        XCTAssertEqual(Check.title(.fine, in: result), "Fine One by One")
    }

    func testAnEmptyFileIsNotOneWithoutASize() {
        let result = judge([("empty.txt", file(0)), ("gone.txt", .obstacle(.unreadable))])
        XCTAssertEqual(result.rows.map(\.item.name), ["gone.txt", "empty.txt"])
        XCTAssertEqual(result.rows.map(\.bytes), [nil, 0])
        XCTAssertEqual(result.unknown, 1)
        XCTAssertEqual(Check.detail(result.rows[1]), "0 bytes")
        XCTAssertEqual(judge([("empty.txt", file(0))]).verdict, .noRules)
    }

    func testWithoutALimitNothingIsPromised() {
        XCTAssertEqual(judge([("a.pdf", file(1))]).verdict, .noRules)
        XCTAssertEqual(judge([("a.pdf", file(1))], .init(count: 1)).verdict, .meets)
        XCTAssertEqual(judge([("a.pdf", file(1)), ("b.pdf", file(1))], .init(count: 1)).overCount, 1)
    }

    func testWhatIsMissingComesFirstAndKeepsItsOrder() {
        let result = judge([("1.pdf", file(5)), ("2.png", file(5)), ("3.pdf", .obstacle(.missing)), ("4.pdf", file(50)), ("5.pdf", .obstacle(.onlineOnly))],
                           .init(each: 10, kinds: ["pdf"]))
        XCTAssertEqual(result.rows.map(\.item.name), ["3.pdf", "5.pdf", "2.png", "4.pdf", "1.pdf"])
        XCTAssertEqual(result.verdict, .incomplete, "nothing is promised while a file is unknown")
        XCTAssertEqual(Check.headline(result), "3 of 5 files checked")
        XCTAssertEqual(result.rows[2].breaches, [.wrongKind("png")])
        XCTAssertEqual(result.rows[3].breaches, [.tooLarge(over: 40)])
    }

    /// Known files alone can be too much already.
    func testWhatIsKnownToBeTooMuchIsSaidWithAFileMissing() {
        let result = judge([("a", file(30)), ("b", .obstacle(.missing))], .init(total: 20))
        XCTAssertEqual(result.verdict, .incomplete)
        XCTAssertEqual(Check.summary(result), "30 bytes in the files checked · already 10 bytes over")
    }

    func testMoreThanCanBeCountedIsNotSmall() {
        let result = judge([("a", file(.max)), ("b", file(1)), ("c", file(1))], .init(total: 5))
        XCTAssertNil(result.bytes)
        XCTAssertEqual(result.verdict, .breaks)
        XCTAssertEqual(judge([("a", file(.max)), ("b", file(1))]).verdict, .breaks)
    }

    // MARK: Names

    func testOneNameInTwoFoldersIsTwoRowsAndAWarning() {
        let whole = "이력서.pdf".precomposedStringWithCanonicalMapping, pieces = whole.decomposedStringWithCanonicalMapping
        let result = judge([("a/" + whole, file(1, 1)), ("b/" + pieces, file(1, 2)), ("c/CV.pdf", file(1, 3)), ("d/cv.PDF", file(1, 4)), ("other.pdf", file(1, 5))])
        XCTAssertEqual(result.rows.count, 5)
        XCTAssertEqual(result.rows.map(\.warnings), [[.sameName], [.sameName], [.sameName], [.sameName], []])
        XCTAssertEqual(result.verdict, .noRules, "a name is a warning, not a breach")
    }

    func testNamesThatBecomeOneOnWindows() {
        let result = judge([("a?.txt", file(1, 1)), ("a*.txt", file(1, 2)), ("b?.txt", file(1, 3))])
        XCTAssertEqual(result.rows.map(\.warnings), [[.sameNameOnWindows("a_.txt")], [.sameNameOnWindows("a_.txt")], []])
    }

    // MARK: What is typed

    func testSizesAsTheyAreTyped() {
        for (text, bytes) in [("25", 25_000_000), ("25 MB", 25_000_000), ("7,5mb", 7_500_000), ("300 KB", 300_000), ("1,000 kb", 1_000_000), ("1.5g", 1_500_000_000), ("6 GB", 6_000_000_000)] {
            XCTAssertEqual(Check.typedSize(text), .value(Int64(bytes)), text)
        }
        XCTAssertEqual(Check.typedSize("  "), .none)
        for text in ["0", "-5", "abc", "5 miles", "1..5", "2000000 GB", "1e9", "MB"] { XCTAssertEqual(Check.typedSize(text), .wrong, text) }
        XCTAssertEqual(Check.typedCount("5"), .value(5))
        XCTAssertEqual(Check.typedCount(""), .none)
        for text in ["0", "-1", "3.5", "many", "1234567"] { XCTAssertEqual(Check.typedCount(text), .wrong, text) }
    }

    func testKindsAsTheyAreTyped() {
        XCTAssertEqual(Check.typedKinds("PDF, .jpg *.png pdf"), .value(["pdf", "jpg", "png"]))
        XCTAssertEqual(Check.typedKinds(" , "), .none)
        XCTAssertEqual(Check.typedKinds("pdf, j-pg"), .wrong)
        XCTAssertEqual(judge([("A.PDF", file(1))], .init(kinds: ["pdf"])).verdict, .meets)
        XCTAssertEqual(judge([("README", file(1))], .init(kinds: ["pdf"])).rows[0].breaches, [.wrongKind("")])
    }

    // MARK: The disk

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-submission-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testTheDiskIsAskedWhatEachIs() throws {
        let root = try folder(), files = FileManager.default
        func look(_ name: String, _ mounts: SubmissionInspector.Mounts = .now()) -> Check.Seen { SubmissionInspector.look(root.appendingPathComponent(name), mounts) }
        try Data(count: 1_234).write(to: root.appendingPathComponent("계약서.pdf"))
        try Data().write(to: root.appendingPathComponent("empty.txt"))
        try files.createDirectory(at: root.appendingPathComponent("Folder"), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appendingPathComponent("Thing.app"), withIntermediateDirectories: true)
        try files.createSymbolicLink(at: root.appendingPathComponent("link.pdf"), withDestinationURL: root.appendingPathComponent("계약서.pdf"))
        try Data(count: 5).write(to: root.appendingPathComponent("locked.txt"))
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: root.appendingPathComponent("locked.txt").path)
        XCTAssertEqual(look("계약서.pdf").mark?.bytes, 1_234)
        XCTAssertEqual(look("empty.txt").mark?.bytes, 0)
        XCTAssertEqual(look("Folder"), .obstacle(.folder))
        XCTAssertEqual(look("Thing.app"), .obstacle(.package))
        XCTAssertEqual(look("link.pdf"), .obstacle(.link))
        XCTAssertEqual(look("nothing.pdf"), .obstacle(.missing))
        if geteuid() != 0 { XCTAssertEqual(look("locked.txt"), .obstacle(.noAccess)) }
        XCTAssertEqual(look("계약서.pdf", .init(all: ["/"], remote: [root.path])), .obstacle(.server), "a server isn't touched")
        XCTAssertEqual(SubmissionInspector.look(URL(fileURLWithPath: "/Volumes/AOM Fixture Disk/a.pdf"), .init(all: ["/"])),
                       .obstacle(.disconnected("AOM Fixture Disk")))
        XCTAssertTrue(SubmissionInspector.Mounts.now().all.contains("/"))
    }

    func testNoMoreThanFourAreLookedAtAtOnceAndAStopLeavesTheRest() async {
        let running = AOMLocked((now: 0, most: 0, all: 0))
        let inspector = SubmissionInspector(mounts: { .init() }, look: { _, _ in
            running.withValue { $0.now += 1; $0.most = max($0.most, $0.now); $0.all += 1 }
            usleep(2_000)
            running.withValue { $0.now -= 1 }
            return .obstacle(.missing)
        })
        let items = (0..<200).map { item("\($0)") }
        let task = Task { await inspector.look(at: items) }
        while running.withValue({ $0.all }) < 8 { await Task.yield() }
        task.cancel()
        let seen = await task.value
        XCTAssertLessThan(seen.count, 200)
        XCTAssertGreaterThan(seen.count, 0)
        XCTAssertLessThanOrEqual(running.withValue { $0.most }, SubmissionInspector.workers)
        let result = Check.evaluate(.init(shelfID: nil, items: items), seen: seen, rules: .init())
        XCTAssertEqual(result.rows.count, 200)
        XCTAssertTrue(result.rows.contains { $0.obstacle == .notChecked })
    }
}

@MainActor
final class SubmissionCheckModelTests: XCTestCase {
    private typealias Check = SubmissionCheck
    private let disk = AOMLocked([String: Check.Seen]())

    private func item(_ name: String) -> Check.Item { .init(id: UUID(), url: URL(fileURLWithPath: "/tmp/aom-fixture/" + name)) }
    private func put(_ name: String, _ bytes: Int64, _ number: UInt64, changed: Int64 = 0) {
        disk.withValue { $0[name] = .file(.init(volume: 1, file: number, bytes: bytes, changed: changed)) }
    }
    private func model() -> SubmissionCheckModel {
        SubmissionCheckModel(inspector: .init(mounts: { .init() }, look: { [disk] url, _ in
            disk.withValue { $0[url.lastPathComponent] } ?? .obstacle(.missing)
        }))
    }

    func testAFileDeletedAfterItWasChosenKeepsItsRow() async {
        put("a.pdf", 1, 1); put("b.pdf", 2, 2)
        let model = model()
        model.start(.init(shelfID: nil, items: ["a.pdf", "b.pdf", "gone.pdf"].map(item))) { nil }
        XCTAssertTrue(model.isReading)
        await model.task?.value
        XCTAssertFalse(model.isReading)
        XCTAssertEqual(model.result.rows.count, 3)
        XCTAssertEqual(model.result.rows.first?.obstacle, .missing)
        XCTAssertEqual(model.headline, "2 of 3 files checked")
    }

    func testAnotherFileInItsPlaceIsNotTakenForTheFirst() async {
        put("a.pdf", 10, 1)
        let model = model()
        model.start(.init(shelfID: nil, items: [item("a.pdf")])) { nil }
        await model.task?.value
        model.total = "1 MB"
        XCTAssertEqual(model.result.verdict, .meets)
        put("a.pdf", 2_000_000, 9)
        model.lookAgain()
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].warnings, [.replaced])
        XCTAssertEqual(model.result.verdict, .breaks, "the old answer is gone")
        model.lookAgain()
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].warnings, [.replaced], "what is said stays until the next check")
        put("a.pdf", 5, 9, changed: 1)
        model.check()
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].warnings, [.changed])
        // Away and back as another file.
        disk.withValue { $0["a.pdf"] = nil }
        model.check()
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].obstacle, .missing)
        put("a.pdf", 5, 12)
        model.check()
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].warnings, [.replaced])
    }

    func testALateAnswerIsNotTheNewOnes() async {
        put("old.pdf", 1, 1); put("new.pdf", 2, 2)
        let model = model()
        model.start(.init(shelfID: nil, items: [item("old.pdf")])) { nil }
        let late = model.task
        model.start(.init(shelfID: nil, items: [item("new.pdf")])) { nil }
        await model.task?.value
        await late?.value
        XCTAssertEqual(model.result.rows.map(\.item.name), ["new.pdf"])
        model.check()
        let closed = model.task
        model.closed()
        await closed?.value
        XCTAssertFalse(model.isReading)
    }

    func testTwoHundredAndOneAreRefusedWhole() async {
        let model = model()
        model.start(.init(shelfID: nil, items: (0..<201).map { item("\($0)") })) { nil }
        XCTAssertTrue(model.isTooMany)
        XCTAssertNil(model.task)
        XCTAssertTrue(model.result.rows.isEmpty)
        XCTAssertEqual(model.headline, "201 files are too many")
    }

    func testALimitThatCantBeReadIsNotMet() async {
        put("a.pdf", 1, 1)
        let model = model()
        model.start(.init(shelfID: nil, items: [item("a.pdf")])) { nil }
        await model.task?.value
        model.total = "25 MB"
        XCTAssertEqual(model.tone, .success)
        model.count = "zero"
        XCTAssertNotEqual(model.tone, .success)
        XCTAssertEqual(model.summary, "One limit can’t be read yet")
    }

    func testTheShelfNowKeepsTheLimitsAndCheckAgainKeepsTheFiles() async {
        put("a.pdf", 1, 1); put("b.pdf", 2, 2)
        let model = model(), first = item("a.pdf"), second = item("b.pdf")
        var chosen: Check.Snapshot? = .init(shelfID: nil, items: [second])
        model.start(.init(shelfID: nil, items: [first])) { chosen }
        await model.task?.value
        model.total = "5 MB"
        model.check()
        await model.task?.value
        XCTAssertEqual(model.result.rows.map(\.id), [first.id])
        model.takeCurrent()
        await model.task?.value
        XCTAssertEqual(model.result.rows.map(\.id), [second.id])
        XCTAssertEqual(model.total, "5 MB")
        chosen = nil
        model.takeCurrent()
        XCTAssertEqual(model.note, "Nothing is on the shelf.")
        XCTAssertEqual(model.result.rows.count, 1)
    }

    func testOnlyTheFileThatWasJudgedIsHandedOn() async {
        put("a.pdf", 2_000_000, 1)
        let model = model()
        model.start(.init(shelfID: nil, items: [item("a.pdf")])) { nil }
        await model.task?.value
        XCTAssertFalse(model.canFit(model.result.rows[0]))
        model.each = "1 MB"
        XCTAssertTrue(model.canFit(model.result.rows[0]))
        put("a.pdf", 2_000_000, 7)
        await model.fit(model.result.rows[0]) { _ in XCTFail("another file") }.value
        await model.task?.value
        XCTAssertEqual(model.result.rows[0].warnings, [.replaced])
        var opened: [URL] = []
        await model.fit(model.result.rows[0]) { opened.append($0) }.value
        XCTAssertEqual(opened.map(\.lastPathComponent), ["a.pdf"])
    }

    func testASmallFileIsNotOfferedToBeMadeSmaller() async {
        put("big.pdf", 13_000_000, 1); put("other.pdf", 13_000_000, 2); put("small.pdf", 400_000, 3)
        let model = model()
        model.start(.init(shelfID: nil, items: ["big.pdf", "other.pdf", "small.pdf"].map(item))) { nil }
        await model.task?.value
        model.total = "25 MB"
        XCTAssertEqual(model.result.rows.map(model.canFit), [true, true, false])
        model.total = "1 MB"
        XCTAssertEqual(model.result.rows.map(model.canFit), [true, true, false], "the largest, though none is enough alone")
    }

    // MARK: The shelf

    private func shelf(_ names: [String]) throws -> (FilesShelfPanelController, FilesShelfStore) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-submission-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = FilesShelfStore(directory: folder)
        store.add(names.map { folder.appendingPathComponent($0) })
        return (FilesShelfPanelController(store: store), store)
    }

    func testTheShelfOffersTheCheckForWhatIsGoneToo() throws {
        let (controller, store) = try shelf(["a.pdf", "b.pdf", "c.pdf"])
        func title(_ item: FilesShelfItem? = nil) -> String? { controller.actionList(item).actions(only: [.checkSubmission]).first?.title }
        XCTAssertEqual(title(), "Check Submission of All 3…", "none of them is on the disk")
        XCTAssertEqual(title(store.items[0]), "Check Submission…")
        controller.model.selection = Set(store.items.prefix(2).map(\.id))
        XCTAssertEqual(title(), "Check Submission…")
        let (empty, _) = try shelf([])
        XCTAssertNil(empty.actionList().actions(only: [.checkSubmission]).first)
    }
}
