import AppKit
import Combine
import PDFKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: System Tools' second part, read line by line.
@MainActor
final class AOM931Read04Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read04-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Folder Sizes

    /// "3 smaller items" has the address of the folder it is in.
    func testARowOfManySmallItemsIsNeverCollected() {
        let place = URL(fileURLWithPath: "/Users/x/Movies/Trip", isDirectory: true)
        let model = StorageMapModel(root: place)
        model.collect(StorageNode(name: "3 smaller items", url: place, kind: .smallerItems(3), size: 30))
        XCTAssertTrue(model.collected.isEmpty, "the whole folder went into the Collector")
        XCTAssertNotNil(model.collectorNote)
        XCTAssertNotNil(StorageMapModel.refusal(StorageNode(name: "Disk", url: place, kind: .otherVolume)))
        let film = StorageNode(name: "a.mov", url: place.appendingPathComponent("a.mov"), kind: .file, size: 1_000)
        XCTAssertNil(StorageMapModel.refusal(film))
        model.collect(film)
        XCTAssertEqual(model.collected.map(\.url.lastPathComponent), ["a.mov"])
    }

    /// Measured again, the map stays in the folder it showed, or the nearest one left.
    func testTheMapFindsItsFolderAgain() throws {
        let inner = folder.appendingPathComponent("A/B", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 100).write(to: inner.appendingPathComponent("file"))
        let root = try XCTUnwrap(StorageMap.scan(folder)).root
        XCTAssertEqual(StorageMapModel.folder(["A", "B"], in: root).name, "B")
        XCTAssertEqual(StorageMapModel.folder(["A", "Gone", "B"], in: root).name, "A")
        XCTAssertTrue(StorageMapModel.folder([], in: root) === root)
    }

    // MARK: Uninstall

    /// macOS keeps an app from the App Store in its place; its data stays with it.
    func testAnAppThatCannotGoKeepsItsFiles() {
        let app = URL(fileURLWithPath: "/Applications/Fixture.app")
        let bundle = CleanupCandidate(url: app, size: 100, note: "App")
        let data = ["Containers/a", "Preferences/b"].map { CleanupCandidate(url: URL(fileURLWithPath: "/Fixture/Library/\($0)"), size: 10, note: "") }
        var asked: [[String]] = []
        func trash(refusing refused: Set<String>) -> ([CleanupCandidate]) -> CleanupTools.TrashOutcome {
            { items in
                asked.append(items.map(\.url.lastPathComponent))
                var outcome = CleanupTools.TrashOutcome()
                for item in items {
                    if refused.contains(item.id) { outcome.failures.append("\(item.url.lastPathComponent): no permission"); continue }
                    outcome.moved.append(item.url)
                    outcome.freed += item.size
                }
                return outcome
            }
        }
        // The app is checked first wherever it stands in the list.
        let kept = CleanupTools.moveToTrash(app: app, andItsFiles: data + [bundle], move: trash(refusing: [bundle.id]))
        XCTAssertEqual(asked, [["Fixture.app"]], "its data went to the Trash with the app still there")
        XCTAssertTrue(kept.moved.isEmpty)
        XCTAssertEqual(kept.failures.count, 2)
        asked = []
        let gone = CleanupTools.moveToTrash(app: app, andItsFiles: data + [bundle], move: trash(refusing: []))
        XCTAssertEqual(asked, [["Fixture.app"], ["a", "b"]])
        XCTAssertEqual(gone.moved.count, 3)
        XCTAssertEqual(gone.freed, 120)
        asked = []
        _ = CleanupTools.moveToTrash(app: app, andItsFiles: data, move: trash(refusing: []))
        XCTAssertEqual(asked, [["a", "b"]], "the data alone, when that is what was checked")
    }

    // MARK: Free Up Space

    private func review(_ names: [String]) -> CleanupReview {
        CleanupReview(title: "Files", detail: "", candidates: names.map { CleanupCandidate(url: folder.appendingPathComponent($0), size: 100, note: "") },
                      selected: [])
    }

    private func model() throws -> SystemToolsModel {
        let suite = "AOM931Read04-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        return SystemToolsModel(defaults: defaults)
    }

    /// The list in the sheet is not shown a second time, and goes with the sheet.
    func testAScansListStaysInItsSheet() throws {
        let model = try model()
        model.showFreeUpSpace = true
        model.cleanupTool = .freeUpSpace
        model.cleanupReview = review(["a", "b"])
        XCTAssertTrue(model.reviewIsInPlace)
        model.cleanupReview = model.cleanupReview?.removing(folder.appendingPathComponent("a").path)
        XCTAssertTrue(model.reviewIsInPlace, "the same list with a row less")
        model.showFreeUpSpace = false
        model.leftFreeUpSpace()
        XCTAssertNil(model.cleanupReview)
        XCTAssertFalse(model.reviewIsInPlace)
        // A scan that ended after the sheet was closed, and the uninstaller, have the page's own sheet.
        model.cleanupReview = review(["a"])
        XCTAssertFalse(model.reviewIsInPlace)
        model.leftFreeUpSpace()
        XCTAssertNotNil(model.cleanupReview)
    }

    /// A second scan doesn't start under the first, and says so.
    func testOneScanAtATime() throws {
        let model = try model()
        model.running = [.freeUpSpace]
        model.startCleanup(.oldDownloads)
        XCTAssertTrue(model.toast?.contains("still running") ?? false)
    }

    func testATileCountsWhatIsLeft() {
        let review = review(["a", "b", "c"])
        let left = review.without([folder.appendingPathComponent("b")])
        XCTAssertEqual(left.candidates.map(\.url.lastPathComponent), ["a", "c"])
        XCTAssertEqual(SystemToolsModel.CleanupSummary(left).bytes, 200)
        XCTAssertTrue(review.without(review.candidates.map(\.url)).candidates.isEmpty)
    }

    /// The copy that stays is no duplicate once the others are gone.
    func testASetWithOneCopyLeftIsNoSet() throws {
        for name in ["x1", "x2", "y1", "y2", "y3"] {
            try Data(repeating: name.hasPrefix("x") ? 1 : 2, count: 5_000).write(to: folder.appendingPathComponent(name))
        }
        let sets = FileTools.duplicateSets(FileTools.sizedFiles(in: folder, minimumBytes: 1)) { try FileTools.sha256Hex(fileAt: $0) }
        let rows = FileTools.duplicateCandidates(sets)
        var review = CleanupReview(title: "", detail: "", candidates: rows.items, selected: rows.preselected)
        review.duplicateSets = sets
        XCTAssertEqual(rows.items.count, 5)
        let url = { (name: String) in rows.items.first { $0.url.lastPathComponent == name }?.url }
        let left = review.without(try [XCTUnwrap(url("x2")), XCTUnwrap(url("y3"))])
        XCTAssertEqual(Set(left.candidates.map(\.url.lastPathComponent)), ["y1", "y2"])
    }

    // MARK: Sleep timer

    /// The Mac was woken after the time had passed: it stays awake.
    func testASleepTimerThatWasSleptThroughDoesNothing() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(SleepTimerService.isDue(date, now: date))
        XCTAssertTrue(SleepTimerService.isDue(date, now: date.addingTimeInterval(20)), "a busy moment")
        XCTAssertFalse(SleepTimerService.isDue(date, now: date.addingTimeInterval(3_600)))
    }

    // MARK: Duplicates

    /// A hard link is the same file under another name: not read twice, and no copy.
    func testTwoNamesOfOneFileAreNoDuplicates() throws {
        let bytes = Data(repeating: 7, count: 300_000)
        let first = folder.appendingPathComponent("a"), link = folder.appendingPathComponent("b")
        try bytes.write(to: first)
        try FileManager.default.linkItem(at: first, to: link)
        var read = 0
        let hash = { (url: URL) throws -> String in read += 1; return try FileTools.sha256Hex(fileAt: url) }
        XCTAssertTrue(FileTools.duplicateSets(FileTools.sizedFiles(in: folder, minimumBytes: 1), hash: hash).isEmpty)
        XCTAssertEqual(read, 0)
        try bytes.write(to: folder.appendingPathComponent("copy"))
        let sets = FileTools.duplicateSets(FileTools.sizedFiles(in: folder, minimumBytes: 1), hash: hash)
        XCTAssertEqual(sets.map(\.members.count), [2], "one name of the file, and its copy")
        XCTAssertFalse(FileTools.isCloudOnly(first))
    }

    // MARK: VPN

    /// scutil's heading without a line under it is "none"; no answer is not.
    func testAFailedVPNListIsNotAnEmptyOne() {
        let heading = "Available network connection services in the current set (*=enabled):\n"
        XCTAssertEqual(VPNModel.list(from: .init(status: 0, stdout: heading, stderr: "")), [])
        XCTAssertEqual(VPNModel.list(from: .init(status: 1, stdout: heading, stderr: "")), [])
        XCTAssertNil(VPNModel.list(from: .init(status: 1, stdout: "\n", stderr: "failed")))
        XCTAssertNil(VPNModel.list(from: .init(status: -1, stdout: "", stderr: "")))
    }

    // MARK: PDF

    private func pdf(pages: Int) throws -> URL {
        let document = PDFDocument()
        for index in 0..<pages {
            let image = NSImage(size: NSSize(width: 100, height: 200), flipped: false) { rect in
                NSColor(white: CGFloat(index + 1) / 10, alpha: 1).setFill()
                rect.fill()
                return true
            }
            document.insert(try XCTUnwrap(PDFPage(image: image)), at: index)
        }
        let url = folder.appendingPathComponent("Report.pdf")
        XCTAssertTrue(document.write(to: url))
        return url
    }

    /// The save panel lets the PDF itself be chosen.
    func testAPDFSavedOverItselfIsWhole() throws {
        let url = try pdf(pages: 3)
        XCTAssertEqual(try PDFTools.remove(url, pages: "2", to: url), 2)
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
        try PDFTools.protect(url, password: "secret", to: url)
        XCTAssertEqual(PDFDocument(url: url)?.isLocked, true)
        try PDFTools.unprotect(url, password: "secret", to: url)
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Report.pdf"])
    }

    /// A copy that fails its check leaves what was there before, and nothing where there was nothing.
    func testAFailedPDFLeavesTheOldFile() throws {
        let url = try pdf(pages: 3)
        let one = try PDFTools.document(with: [1], from: try PDFTools.open(url))
        XCTAssertThrowsError(try PDFTools.write(one, to: url) { _ in false })
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 3)
        let fresh = folder.appendingPathComponent("New.pdf")
        XCTAssertThrowsError(try PDFTools.write(one, to: fresh) { _ in false })
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.path))
    }

    func testPDFCannotRemoveOrOverwriteAFileChangedDuringValidation() throws {
        let source = try pdf(pages: 2)
        let one = try PDFTools.document(with: [1], from: try PDFTools.open(source))
        let target = folder.appendingPathComponent("New.pdf")
        for accepted in [false, true] {
            XCTAssertThrowsError(try PDFTools.write(one, to: target) { _ in
                try? Data("newer-\(accepted)".utf8).write(to: target, options: .atomic)
                return accepted
            })
            XCTAssertEqual(try Data(contentsOf: target), Data("newer-\(accepted)".utf8))
        }
    }

    // MARK: This Mac

    /// Folded, the chart draws nothing again; opened, it has the minute before.
    func testAFoldedChartIsToldNothingAndMissesNothing() {
        let monitor = SystemStatusMonitor()
        var told = 0
        let following = monitor.objectWillChange.sink { told += 1 }
        defer { following.cancel() }
        var next = monitor.snapshot
        func read() {
            let end = Date(timeIntervalSince1970: 1_800_000_000 + Double(next.cpuSamples.count) * 2)
            next.cpuSamples.append(.init(start: end.addingTimeInterval(-2), end: end, percent: 10))
            monitor.publish(next)
        }
        read(); read()
        XCTAssertEqual(told, 0)
        monitor.showsChart = true
        XCTAssertEqual(monitor.snapshot.cpuSamples.count, 2)
        read()
        XCTAssertEqual(told, 1)
    }
}
