import AppKit
import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 10): backups, comparisons and the file tools.
final class AOM92FilesTests: XCTestCase {
    private func backup(_ schedule: BackupSet.Schedule) -> BackupSet {
        BackupSet(name: "Work", source: "/a", destination: "/b", schedule: schedule)
    }

    func testIncompleteScanDoesNotAdvanceLastGoodBackupOrForgetUncheckedNames() {
        let now = Date(timeIntervalSinceReferenceDate: 810_000)
        for interval in [BackupSet.Schedule.daily, .weekly] {
            var set = backup(interval)
            let previous = now.addingTimeInterval(-8 * 86_400)
            set.lastRun = previous
            set.suspects = ["old", "repaired"]
            set.record(BackupResult(unreadable: ["directory unavailable"], repairedSuspects: ["repaired"]), at: now)
            XCTAssertEqual(set.lastRun, previous)
            XCTAssertEqual(set.waitsUntil, now.addingTimeInterval(3600))
            XCTAssertEqual(set.suspects, ["old"])
            XCTAssertTrue(set.lastFailed)
            XCTAssertTrue(set.isDue(now: now.addingTimeInterval(3600), destinationAvailable: true))
            // Still unreadable an hour later: back to the set's own times.
            var again = set
            again.record(BackupResult(unreadable: ["directory unavailable"]), at: now)
            XCTAssertEqual(again.lastRun, previous)
            XCTAssertEqual(again.waitsUntil, interval.interval.map(now.addingTimeInterval))
            set.record(BackupResult(cancelled: true, unreadable: ["directory unavailable"]), at: now)
            XCTAssertEqual(set.lastRun, previous)
            XCTAssertEqual(set.waitsUntil, interval.interval.map(now.addingTimeInterval))
            XCTAssertEqual(set.suspects, ["old"])
            set.record(BackupResult(), at: now)
            XCTAssertEqual(set.lastRun, now)
            XCTAssertNil(set.waitsUntil)
            XCTAssertNil(set.suspects)
            XCTAssertFalse(set.lastFailed)
        }
    }

    func testABackupThatFailsWaitsLongerEachTime() {
        var set = backup(.daily), now = Date()
        for wait in [3_600, 14_400, 86_400, 86_400] as [TimeInterval] {
            XCTAssertTrue(set.isDue(now: now, destinationAvailable: true))
            set.ended(.failed, at: now)
            XCTAssertFalse(set.isDue(now: now.addingTimeInterval(wait - 1), destinationAvailable: true))
            now += wait
        }
        set.ended(.finished, at: now)
        XCTAssertNil(set.failuresInARow)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(86_399), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(86_400), destinationAvailable: true))
    }

    func testAStoppedBackupWaitsForItsNextTurn() {
        var set = backup(.weekly)
        let now = Date()
        set.ended(.stopped, at: now)
        XCTAssertNil(set.lastRun)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(6 * 86_400), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(7 * 86_400), destinationAvailable: true))
    }

    func testSetsSavedBeforeAreStillRead() throws {
        let old = """
        [{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Work","source":"/a","destination":"/b","mode":"mirror",
          "schedule":"daily","safetyNetDays":7,"lastFailed":true}]
        """
        let sets = try JSONDecoder().decode([BackupSet].self, from: Data(old.utf8))
        XCTAssertEqual(sets.first?.schedule, .daily)
        XCTAssertNil(sets.first?.waitsUntil)
    }

    func testAnUnpluggedDiskIsNotThere() {
        let volumes: Set<String> = ["/", "/Volumes/Backup"]
        let connected = { (path: String) in BackupPlanner.isConnected(path, volumes: volumes, exists: { $0 == "/Volumes/Backup" || $0 == "/tmp" }) }
        XCTAssertTrue(connected("/Volumes/Backup"))
        XCTAssertTrue(connected("/Volumes/Backup/Mac"))
        XCTAssertFalse(connected("/Volumes/Backup/Old/Mac"), "its folder isn't there")
        XCTAssertFalse(connected("/Volumes/Away"))
        XCTAssertFalse(connected("/Volumes/Away/Mac"))
    }

    func testABackupOnConnectionRunsWhenItsDiskConnects() {
        var set = backup(.onConnect)
        set.destination = "/Volumes/Disk/Mac"
        let now = Date()
        XCTAssertFalse(set.isDue(now: now, because: .timer, destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now, because: .launch, destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now, because: .mounted("/Volumes/Disk"), destinationAvailable: true))
        XCTAssertFalse(set.isDue(now: now, because: .mounted("/Volumes/Disk 2"), destinationAvailable: true))
        XCTAssertFalse(set.isDue(now: now, because: .mounted("/Volumes/Disk"), destinationAvailable: false))
        set.ended(.finished, at: now)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(60), because: .mounted("/Volumes/Disk"), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(3_601), because: .mounted("/Volumes/Disk"), destinationAvailable: true))
    }

    func testEveryDueBackupGetsItsTurn() {
        let now = Date()
        var failing = backup(.daily), old = backup(.daily), recent = backup(.weekly), fresh = backup(.daily)
        failing.ended(.failed, at: now.addingTimeInterval(-3_601))
        old.lastRun = now.addingTimeInterval(-3 * 86_400)
        recent.lastRun = now.addingTimeInterval(-8 * 86_400)
        fresh.lastRun = now.addingTimeInterval(-3_600)
        let due = { (sets: [BackupSet]) in BackupModel.due(sets, because: .timer, now: now) { $0.id != recent.id } }
        XCTAssertEqual(due([failing, old, fresh]), [failing.id, old.id])
        XCTAssertEqual(due([old, failing, recent]), [failing.id, old.id], "one whose disk is away isn't asked for")
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Settings of a test's own; the file they are kept in goes with it.
    private func defaults() -> UserDefaults {
        let suite = "AOM92Files.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    /// As macOS names it: /private/var for /var, which Foundation takes off.
    private func realPath(_ url: URL) throws -> String {
        let path = try XCTUnwrap(realpath(url.path, nil))
        defer { free(path) }
        return String(cString: path)
    }

    func testACloneIsTheSameAndAChangedOneIsNot() throws {
        let folder = try folder()
        let original = folder.appendingPathComponent("a"), copy = folder.appendingPathComponent("b"), other = folder.appendingPathComponent("c")
        let bytes = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: original)
        XCTAssertEqual(clonefile(original.path, copy.path, 0), 0)
        XCTAssertTrue(FolderCompare.areClones(original, copy))
        XCTAssertTrue(BackupEngine.sameContents(original, copy))
        // The same bytes written again are no clone, and are read.
        try bytes.write(to: other)
        XCTAssertFalse(FolderCompare.areClones(original, other))
        XCTAssertTrue(BackupEngine.sameContents(original, other))
        XCTAssertEqual(BackupEngine.sha256(original), BackupEngine.sha256(other, fromDisk: true))
        let handle = try FileHandle(forWritingTo: copy)
        try handle.seek(toOffset: 2_000_000)
        try handle.write(contentsOf: Data([7, 7, 7]))
        try handle.close()
        XCTAssertFalse(BackupEngine.sameContents(original, URL(fileURLWithPath: copy.path)))
        try Data("short".utf8).write(to: other)
        XCTAssertFalse(BackupEngine.sameContents(original, other))
    }

    func testFilesAreComparedToTheirEnd() throws {
        let folder = try folder()
        let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
        var bytes = Data(repeating: 1, count: 2_500_000)
        try bytes.write(to: a); try bytes.write(to: b)
        XCTAssertEqual(FolderCompare.sameContents(a, b), true)
        XCTAssertNil(FolderCompare.sameContents(a, b, isCancelled: { true }))
        XCTAssertNil(FolderCompare.sameContents(a, folder.appendingPathComponent("gone")))
        bytes[2_499_999] = 2
        try bytes.write(to: b)
        XCTAssertEqual(FolderCompare.sameContents(a, b), false)
    }

    func testWhatWasCopiedIsOnBothSides() throws {
        let folder = try folder()
        let left = folder.appendingPathComponent("left"), right = folder.appendingPathComponent("right")
        for side in [left, right] { try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true) }
        for name in ["a.txt", "b.txt"] { try Data(name.utf8).write(to: left.appendingPathComponent(name)) }
        try Data("c".utf8).write(to: right.appendingPathComponent("c.txt"))
        let comparison = try XCTUnwrap(try FolderCompare.compare(left, right, isCancelled: { false }) { _ in })
        let missing = comparison.items.filter { $0.status == .leftOnly }
        XCTAssertEqual(missing.count, 2)
        let result = FolderCompare.copyMissing([missing[0]], direction: .leftToRight, isCancelled: { false }) { _ in }
        XCTAssertEqual(result.copied, [missing[0].id])
        let after = comparison.copying(result, .leftToRight)
        XCTAssertEqual(after.count(.same), 1)
        XCTAssertEqual(after.count(.leftOnly), 1)
        XCTAssertEqual(after.items.first { $0.status == .same }?.right?.url.lastPathComponent, missing[0].left?.url.lastPathComponent)
    }

    @MainActor
    func testAFolderThatKeepsChangingIsSaidTwiceASecond() {
        let queue = FilesTransferQueue()
        let folder = URL(fileURLWithPath: "/tmp/aom92-panes", isDirectory: true)
        var said = 0
        let token = NotificationCenter.default.addObserver(forName: FilesTransferQueue.didFinish, object: nil, queue: nil) { note in
            if (note.object as? URL)?.path == folder.path { said += 1 }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        queue.changed([folder])
        XCTAssertEqual(said, 1, "the first at once")
        for _ in 0..<50 { queue.changed([folder]) }
        XCTAssertEqual(said, 1)
        let later = expectation(description: "the rest together")
        DispatchQueue.main.asyncAfter(deadline: .now() + FilesTransferQueue.announcementGap + 0.3) { later.fulfill() }
        wait(for: [later], timeout: 5)
        XCTAssertEqual(said, 2)
    }

    func testAWindowsLineEndingIsOne() {
        XCTAssertEqual(TextDiff.lines("a\r\nb\r\n\r\nc"), ["a", "b", "", "c"])
        XCTAssertEqual(TextDiff.lines("a\r\nb\r\n"), TextDiff.lines("a\nb\n"))
        XCTAssertEqual(TextDiff.lines("old\rMac\u{2028}break"), ["old", "Mac", "break"])
        XCTAssertEqual(TextDiff.lines(""), [""])
    }

    @MainActor
    func testStopAndAnotherArchiveEndAListing() async throws {
        let ended = AOMLocked<[String]>([])
        let model = ArchiveToolModel(lister: { url, _, cancel in
            while !cancel.isSet { usleep(1_000) }
            ended.withValue { $0.append(url.lastPathComponent) }
            throw AOMArchive.Failure.cancelled
        })
        func wait(for count: Int) async throws {
            for _ in 0..<2_000 where ended.value.count < count || (count == 2 && model.busy) { try await Task.sleep(for: .milliseconds(2)) }
        }
        model.open(URL(fileURLWithPath: "/tmp/one.7z"))
        model.open(URL(fileURLWithPath: "/tmp/two.7z"))
        try await wait(for: 1)
        XCTAssertEqual(ended.value, ["one.7z"])
        XCTAssertTrue(model.listing)
        model.stop()
        try await wait(for: 2)
        XCTAssertEqual(ended.value, ["one.7z", "two.7z"])
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.message, "Stopped.")
    }

    func testAnArchivesListEndsAtTheNextEntry() throws {
        let folder = try folder()
        let files = try (0..<5).map { index in
            let file = folder.appendingPathComponent("\(index).txt")
            try Data("\(index)".utf8).write(to: file)
            return file
        }
        let archive = folder.appendingPathComponent("all.zip")
        try AOMArchive.create(files, format: .zip, passphrase: nil, to: archive, isCancelled: { false })
        var asked = 0
        XCTAssertThrowsError(try AOMArchive.listing(archive, isCancelled: { asked += 1; return asked > 2 })) {
            XCTAssertEqual($0 as? AOMArchive.Failure, .cancelled)
        }
        XCTAssertEqual(try AOMArchive.listing(archive).entries.count, 5)
    }

    // MARK: Folder Rules

    @MainActor func testFolderResolutionPrecedesEventsAndStoppedStreamsStaySilent() async {
        let delivered = expectation(description: "current stream")
        let old = FolderRulesWatcher.Registration(["/old"], deep: [], resolve: { _ in "/volume" }) { _ in
            XCTFail("stopped stream delivered a queued change")
        }
        old.queue.async { old.received(["/volume"], flags: [0]) }
        old.stop()
        let current = FolderRulesWatcher.Registration(["/link"], deep: [], resolve: { path in
            XCTAssertFalse(Thread.isMainThread)
            return "/volume"
        }) { changes in
            XCTAssertEqual(changes, ["/link": ["/link/sub"]])
            delivered.fulfill()
        }
        current.deep.value = ["/link"]
        current.queue.async { current.received(["/volume/sub"], flags: [0]) }
        await fulfillment(of: [delivered], timeout: 5)
        current.stop()
    }

    /// 9.19: with the real streams. A folder that is a link is heard under its
    /// own name, also when it is watched a moment after another one.
    @MainActor func testALinkedFolderIsHeardUnderItsOwnName() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let real = root.appendingPathComponent("real"), link = root.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let heard = expectation(description: "the link's change")
        heard.assertForOverFulfill = false
        let watcher = FolderRulesWatcher()
        watcher.onChange = { changes in
            XCTAssertEqual(Array(changes.keys), [link.path])
            heard.fulfill()
        }
        for _ in 0..<20 { watcher.watch([real.path]); watcher.watch([link.path]) }
        try Data("a".utf8).write(to: real.appendingPathComponent("a.txt"))
        await fulfillment(of: [heard], timeout: 30)
        watcher.stop()
        XCTAssertEqual(watcher.paths, [])
    }

    func testAChangeInASubfolderMattersOnlyToARuleThatLooksThere() {
        typealias Folder = FolderRulesWatcher.Folder
        let plain = Folder(watched: "/Users/me/Downloads", real: "/Users/me/Downloads")
        let deep = Folder(watched: "/link/Projects", real: "/Volumes/Work/Projects", isDeep: true)
        let hits = { FolderRulesWatcher.hits($0, in: [plain, deep]) }
        XCTAssertEqual(hits(["/Users/me/Downloads/"]), [plain.watched])
        XCTAssertEqual(hits(["/Users/me/Downloads/repo/.build/debug/"]), [])
        XCTAssertEqual(hits(["/Volumes/Work/Projects/a/b/"]), [deep.watched])
        XCTAssertEqual(hits(["/Volumes/Work/"]), [deep.watched], "the folder above was moved")
        XCTAssertEqual(hits(["/Users/me/Downloads 2/"]), [])
        XCTAssertEqual(hits(["/Users/me/", "/Volumes/Work/Projects/"]), [plain.watched, deep.watched])

        // What changed, as the rules know it; nil where macOS can't say.
        let changes = { FolderRulesWatcher.changes($0, vague: ["/Volumes/Work/Projects/big/"], in: [plain, deep]) }
        XCTAssertEqual(changes(["/Volumes/Work/Projects/a/b/", "/Volumes/Work/Projects/"]), ["/link/Projects": ["/link/Projects/a/b", "/link/Projects"]])
        XCTAssertEqual(changes(["/Volumes/Work/Projects/big/", "/Volumes/Work/Projects/a/"]), ["/link/Projects": nil as Set<String>?])
        XCTAssertEqual(changes(["/"]), [plain.watched: nil, deep.watched: nil] as FolderRulesWatcher.Changes, "macOS lost count")
    }

    // MARK: Re-review 10-12 and 11-4

    func testAnItemThatDidNotChangeIsNotReadAgain() throws {
        let folder = try folder()
        let file = folder.appendingPathComponent("a.txt")
        for name in ["a.txt", "b.txt"] { try Data(name.utf8).write(to: folder.appendingPathComponent(name)) }
        var now = Date().addingTimeInterval(10)
        let readings = FolderRuleReadings { now }
        func look() throws -> [FolderRuleFileInfo] {
            try readings.list(folder, includeSubfolders: false).get().compactMap { readings.read($0.url, depth: $0.depth, directorySizes: false) }
        }
        XCTAssertEqual(try look().map(\.name), ["a.txt", "b.txt"])
        XCTAssertEqual(try look(), try look())
        XCTAssertEqual(readings.reads, 2, "once each")

        try Data("longer than before".utf8).write(to: file)
        XCTAssertEqual(try look().first?.size, 18)
        FolderRuleMetadata.setAttribute(FolderRuleMetadata.screenCaptureAttribute,
                                        try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0), at: file.path)
        XCTAssertEqual(try look().first?.isScreenCapture, true, "an attribute counts too")
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("c.txt"))
        XCTAssertEqual(try look().map(\.name), ["b.txt", "c.txt"])
        XCTAssertEqual(readings.reads, 5)
        now = now.addingTimeInterval(FolderRuleReadings.longest)
        _ = try look()
        XCTAssertEqual(readings.reads, 7, "now and then all of it")
    }

    func testAnItemThatIsStillChangingIsReadEachTime() throws {
        let folder = try folder()
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt"))
        let readings = FolderRuleReadings()
        for _ in 0..<2 {
            for entry in try readings.list(folder, includeSubfolders: false).get() { _ = readings.read(entry.url, depth: 0, directorySizes: false) }
        }
        XCTAssertEqual(readings.reads, 2)
    }

    func testAFolderIsMeasuredAgainWhenSomethingInItChanged() throws {
        let root = try folder(), inner = root.appendingPathComponent("Project/src", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let file = inner.appendingPathComponent("a.bin")
        try Data(count: 1_000).write(to: file)
        let readings = FolderRuleReadings { Date().addingTimeInterval(120) }
        func size() throws -> Int64? {
            try readings.list(root, includeSubfolders: false).get().first.flatMap { readings.read($0.url, depth: 0, directorySizes: true)?.size }
        }
        XCTAssertEqual(try size(), 1_000)
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(count: 500))
        try handle.close()
        XCTAssertEqual(try size(), 1_000, "not walked through again")
        // The temporary folder is under a link (/var), as ~/Dropbox can be:
        // the change is told as the folder is set, its items are listed as
        // they really are (/private/var).
        readings.changed([inner.path])
        XCTAssertEqual(try size(), 1_500)
    }

    @MainActor
    func testOnlyRulesAboutAgeHaveTheirFolderSwept() throws {
        let (first, name) = try rulesFolder([]), (second, plain) = try rulesFolder([])
        var aged = plain
        aged.conditions = [.date(.dateAdded, .olderThan, 30, .days)]
        let store = FolderRulesStore(directory: try folder())
        try store.save(FolderRulesConfig(isEnabled: true, folders: [first, second], rules: [name, aged]))
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        XCTAssertEqual(engine.sweptFolders, [second.id])
    }

    private func rulesFolder(_ names: [String]) throws -> (FolderRuleFolder, FolderRule) {
        let root = try folder()
        for name in names { try Data(name.utf8).write(to: root.appendingPathComponent(name)) }
        let folder = FolderRuleFolder(path: root.path)
        return (folder, FolderRule(folderID: folder.id, name: "Probe", isEnabled: true, conditions: [.name(.contains, ["probe"])],
                                   actions: [.init(kind: .notify)]))
    }

    private func runner(at now: Date) -> FolderRulesRunner {
        var environment = FolderRulesEnvironment.live
        environment.now = { now }
        environment.open = { _, _ in false }
        environment.download = { _ in XCTFail("No cloud access") }
        return FolderRulesRunner(environment: environment)
    }

    func testOnlyTheFolderWithAFreshFileIsLookedAtAgain() throws {
        let (fresh, first) = try rulesFolder(["probe.txt"]), (old, second) = try rulesFolder(["probe.txt"])
        let config = FolderRulesConfig(isEnabled: true, folders: [fresh, old], rules: [first, second])
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: old.url.appendingPathComponent("probe.txt").path)
        let output = runner(at: Date()).pass(.init(config: config, folderIDs: nil))
        XCTAssertEqual(Array(output.rechecks.keys), [fresh.id])
        XCTAssertEqual(output.runs.map(\.folderID), [old.id])
    }

    func testACloudFileIsAskedForLessAndLess() {
        var asked: TimeInterval = 0, waits: [TimeInterval] = []
        for _ in 0..<9 { let wait = FolderRulesRunner.cloudWait(asked: asked); waits.append(wait); asked += wait }
        XCTAssertEqual(waits, [5, 5, 10, 20, 40, 80, 160, 300, 300])
    }

    func testAPreviewReadsOnlyThePDFsThatCanStillMatch() throws {
        let (folder, plain) = try rulesFolder(["probe.pdf", "other.pdf", "probe.txt"])
        var rule = plain
        rule.actions = [.init(kind: .rename, pattern: "{pdfdate} {name}")]
        XCTAssertTrue(rule.readsPDFText)
        let infos = try ["probe.pdf", "other.pdf"].map { try XCTUnwrap(FolderRuleFileReader.read(folder.url.appendingPathComponent($0))) }
        XCTAssertEqual(infos.map { FolderRulesRunner.pdfReaders([rule, plain], of: $0, now: Date()).count }, [1, 0])

        let runner = runner(at: Date().addingTimeInterval(300)), config = FolderRulesConfig(folders: [folder], rules: [plain])
        XCTAssertEqual(runner.preview(plain, config: config).items.count, 2)
        var asked = 0
        let cut = runner.preview(plain, config: config, isCancelled: { asked += 1; return asked > 2 })
        XCTAssertLessThan(cut.items.count, 2)
        XCTAssertEqual(asked, 3, "it ends at the next item")
    }

    func testOnlyFilesWithTheSameEndsAreReadInFull() throws {
        let folder = try folder()
        let size = 600_000
        var other = Data(repeating: 1, count: size)
        other[size - 1] = 2
        var middle = Data(repeating: 1, count: size)
        middle[size / 2] = 3
        for (name, data) in [("a", Data(repeating: 1, count: size)), ("b", Data(repeating: 1, count: size)), ("end", other), ("middle", middle),
                             ("small1", Data("xy".utf8)), ("small2", Data("xy".utf8)), ("alone", Data("xyz".utf8))] {
            try data.write(to: folder.appendingPathComponent(name))
        }
        let files = FileTools.sizedFiles(in: folder, minimumBytes: 1)
        var read: [String] = []
        let sets = FileTools.duplicateSets(files) { url in
            read.append(url.lastPathComponent)
            return try FileTools.sha256Hex(fileAt: url)
        }
        XCTAssertEqual(read.sorted(), ["a", "b", "middle", "small1", "small2"])
        XCTAssertEqual(sets.map { Set($0.members.map(\.url.lastPathComponent)) }, [["a", "b"], ["small1", "small2"]])
        XCTAssertTrue(FileTools.duplicateSets(files, isCancelled: { true }) { _ in XCTFail("nothing is read"); return "" }.isEmpty)
    }

    func testSFTPKeepsOneConnectionForEachServer() throws {
        let folder = try folder()
        let short = URL(fileURLWithPath: "/tmp/aom92-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: short) }
        let options = SFTPClient.sharing(destination: "me@example.com", port: 22, in: short)
        XCTAssertTrue(options.contains("ControlMaster=auto"))
        let path = { (list: [String]) in list.first { $0.hasPrefix("ControlPath=") } }
        XCTAssertNotNil(path(options))
        XCTAssertEqual(path(options), path(SFTPClient.sharing(destination: "me@example.com", port: 22, in: short)))
        XCTAssertNotEqual(path(options), path(SFTPClient.sharing(destination: "me@example.com", port: 2222, in: short)))
        XCTAssertNotEqual(path(options), path(SFTPClient.sharing(destination: "you@example.com", port: 22, in: short)))
        let mode = try FileManager.default.attributesOfItem(atPath: short.appendingPathComponent("aom-ssh").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)
        // A path too long for a socket: a connection of its own, as before.
        let long = folder.appendingPathComponent(String(repeating: "x", count: 80), isDirectory: true)
        XCTAssertEqual(SFTPClient.sharing(destination: "me@example.com", port: 22, in: long), [])
    }

    func testAZipsListIsInFindersOrder() {
        func entry(_ id: Int, _ path: String) -> ZipArchive.Entry {
            ZipArchive.Entry(id: id, path: path, components: path.split(separator: "/").map(String.init), size: 1, compressedSize: 1, method: 0, crc: 0,
                             localHeaderOffset: 0, isDirectory: false, modified: nil, unsupported: nil)
        }
        let paths = ["b/IMG_10", "a/z", "IMG_2", "b/IMG_2", "IMG_10", "a/b/c", "b/img_3"]
        let sorted = ZipExtractModel.sorted(paths.enumerated().map { entry($0.offset, $0.element) }).map(\.path)
        XCTAssertEqual(sorted, ["IMG_2", "IMG_10", "a/z", "a/b/c", "b/IMG_2", "b/img_3", "b/IMG_10"])
    }

    func testAFoldersSmallItemsAreSummed() throws {
        var top = TopItems(keep: 120)
        let place = URL(fileURLWithPath: "/tmp", isDirectory: true)
        for index in 0..<40 { top.add(StorageNode(name: "f\(index)", url: place, kind: .file, size: index < 20 ? 1_000 : 10, fileCount: 1)) }
        top.floor = 100
        let folder = StorageNode(name: "folder", url: place, kind: .folder)
        folder.finish(top, unreadable: false, unreadableHere: 0)
        XCTAssertEqual(folder.children.count, 21)
        XCTAssertEqual(folder.children.last?.kind, .smallerItems(20))
        XCTAssertEqual(folder.children.last?.size, 200)
        XCTAssertEqual(folder.size, 20_200)
        XCTAssertEqual(folder.fileCount, 40)
        // A folder of small items still shows its largest dozen.
        var small = TopItems(keep: 120)
        for index in 0..<40 { small.add(StorageNode(name: "s\(index)", url: place, kind: .file, size: 10, fileCount: 1)) }
        small.floor = 100
        small.add(StorageNode(name: "Backup Disk", url: place, kind: .otherVolume))
        let kept = small.finalize()
        XCTAssertEqual(kept.count, TopItems.least + 1)
        XCTAssertEqual(kept.last?.kind, .otherVolume, "listed whatever its size")
        XCTAssertEqual(small.restCount, 28)
    }

    func testAMapsItemsKnowWhereTheyAre() throws {
        let folder = URL(fileURLWithPath: try realPath(folder()), isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("in/deep"), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 50_000).write(to: folder.appendingPathComponent("in/deep/file.bin"))
        let scan = try XCTUnwrap(StorageMap.scan(folder))
        let file = try XCTUnwrap(scan.root.children.first?.children.first?.children.first)
        XCTAssertEqual(file.url.path, folder.appendingPathComponent("in/deep/file.bin").path)
        XCTAssertEqual(file.path.map(\.name), [folder.lastPathComponent, "in", "deep", "file.bin"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
    }

    // MARK: Permissions and links in archives

    func testAProgramAndALinkStayWhatTheyAre() throws {
        let root = try folder(), files = FileManager.default
        let tool = root.appendingPathComponent("Tool", isDirectory: true)
        try files.createDirectory(at: tool.appendingPathComponent("Versions/A"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: tool.appendingPathComponent("Versions/A/run"))
        try Data("x".utf8).write(to: tool.appendingPathComponent("note.txt"))
        XCTAssertEqual(chmod(tool.appendingPathComponent("Versions/A/run").path, 0o4755), 0)
        XCTAssertEqual(chmod(tool.appendingPathComponent("note.txt").path, 0o644), 0)
        XCTAssertEqual(mkfifo(tool.appendingPathComponent("pipe").path, 0o600), 0)
        let kept = ["Current": "Versions/A", "메모": "note.txt", "Versions/up": "../note.txt", "gone": "nowhere"]
        for (name, target) in kept.merging(["out": "../../secret", "root": "/etc/hosts"], uniquingKeysWith: { first, _ in first }) {
            try files.createSymbolicLink(atPath: tool.appendingPathComponent(name).path, withDestinationPath: target)
        }
        func mode(_ url: URL) throws -> Int { try XCTUnwrap(files.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) }
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("tool." + format.pathExtension)
            func said(_ left: [AOMJobFailure]) -> [String] { left.map { "\($0.item): \($0.reason)" }.sorted() }
            XCTAssertEqual(said(try AOMArchive.create([tool], format: format, to: archive)), ["Tool/pipe: not a file, folder or link"], format.title)
            XCTAssertEqual(try AOMArchive.list(archive).filter(\.isLink).count, 6, format.title)
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            let result = try AOMArchive.extract(archive, to: out)
            XCTAssertEqual(said(result.skipped), ["Tool/out: a link that leads outside the folder", "Tool/root: a link that leads outside the folder"], format.title)
            for (name, target) in kept {
                XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: out.appendingPathComponent("Tool/" + name).path), target, format.title)
            }
            let run = out.appendingPathComponent("Tool/Versions/A/run")
            XCTAssertEqual(try mode(run) & 0o7777, 0o755, "\(format.title): it runs, without setuid")
            XCTAssertEqual(try mode(out.appendingPathComponent("Tool/note.txt")), 0o644, format.title)
            XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("Tool/Current/run")), try Data(contentsOf: run), format.title)
        }
    }

    func testOnlyALinkThatStaysInsideComesOut() {
        XCTAssertTrue(AOMArchive.linkStaysInside("Versions/A", from: []))
        XCTAssertTrue(AOMArchive.linkStaysInside("./../note.txt", from: ["Tool"]))
        XCTAssertFalse(AOMArchive.linkStaysInside("../note.txt", from: []))
        XCTAssertFalse(AOMArchive.linkStaysInside("../../x", from: ["Tool"]))
        XCTAssertFalse(AOMArchive.linkStaysInside("a/../../x", from: ["Tool"]), "up from wherever a leads")
        for target in ["/etc/hosts", "", "a\u{0}b"] { XCTAssertFalse(AOMArchive.linkStaysInside(target, from: ["Tool"]), target) }
        XCTAssertEqual(AOMArchive.permissions(stored: 0o6777, encrypted: false), 0o755)
        XCTAssertEqual(AOMArchive.permissions(stored: 0o600, encrypted: false), 0o600, "a private file stays private")
        XCTAssertEqual(AOMArchive.permissions(stored: 0, encrypted: false), 0o600)
        XCTAssertEqual(AOMArchive.permissions(stored: 0o755, encrypted: true), 0o700)
    }

    func testTheZipSheetKeepsAProgramAProgram() throws {
        let root = try folder()
        let source = root.appendingPathComponent("Tool", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for (name, mode) in [("run", mode_t(0o755)), ("note.txt", 0o644)] {
            try Data(name.utf8).write(to: source.appendingPathComponent(name))
            XCTAssertEqual(chmod(source.appendingPathComponent(name).path, mode), 0)
        }
        let zip = root.appendingPathComponent("tool.zip")
        try AOMArchive.create([source], format: .zip, to: zip)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        XCTAssertEqual(ZipArchive.extract(try ZipArchive.entries(of: zip), from: zip, into: out).failures, [])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("Tool/run").path))
        XCTAssertFalse(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("Tool/note.txt").path))
    }

    /// 10-11: a window that appears may be a dialog still loading; one that only
    /// comes to the front is looked at once more, and a moved one not at all.
    func testTheDialogHelperLooksAgainOnlyForWhatMayBeADialog() {
        XCTAssertEqual(FilesDialogTracker.laterLooks(after: kAXWindowCreatedNotification), [0.25, 0.6, 1.2])
        XCTAssertEqual(FilesDialogTracker.laterLooks(after: kAXSheetCreatedNotification), [0.25, 0.6, 1.2])
        XCTAssertEqual(FilesDialogTracker.laterLooks(after: kAXFocusedWindowChangedNotification), [0.25])
        XCTAssertEqual(FilesDialogTracker.laterLooks(after: kAXWindowMovedNotification), [])
    }

    /// 10-26: reading the same files again is no news.
    @MainActor func testRecentFilesArePublishedOnlyWhenTheyDiffer() {
        let model = FilesRecentModel(), now = Date()
        var news = 0
        let heard = model.objectWillChange.sink { news += 1 }
        let files = (0..<20).map { FilesRecentFile(url: URL(fileURLWithPath: "/d/\($0)"), added: now.addingTimeInterval(Double(-$0) * 7_200), isFolder: false) }
        XCTAssertTrue(model.take { $0.show(files, now: now) })
        XCTAssertEqual(model.downloads.count, 12)
        XCTAssertEqual(model.downloadsToday, 13, "in 24 hours")
        XCTAssertFalse(model.take { $0.show(files, now: now) })
        XCTAssertEqual(news, 1)
        XCTAssertTrue(model.take { $0.show(nil, now: now) })
        XCTAssertFalse(model.downloadsReadable)
        heard.cancel()
    }

    /// 10-34: of saves that wait for one file only the newest is made.
    func testOnlyTheNewestSaveIsMade() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let go = DispatchSemaphore(value: 0), started = expectation(description: "the first save began"), made = AOMLocked([Int]())
        FilesAtomicWriter.write(to: file) { made.withValue { $0.append(0) }; started.fulfill(); go.wait(); return Data("0".utf8) }
        wait(for: [started], timeout: 10)
        for number in 1...5 { FilesAtomicWriter.write(to: file) { made.withValue { $0.append(number) }; return Data("\(number)".utf8) } }
        go.signal()
        FilesAtomicWriter.flush()
        XCTAssertEqual(made.value, [0, 5])
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "5")
    }

    /// 10-13: a row shows what was read of its file, away from the main thread.
    func testTheShelfsFilesAreReadTogether() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("In"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("a".utf8).write(to: folder.appendingPathComponent("a.txt"))
        let items = ["a.txt", "In", "gone.pdf"].map { FilesShelfItem(path: folder.appendingPathComponent($0).path, added: Date()) }
        let facts = await FilesShelfFacts.read(items.map(\.path))
        XCTAssertEqual(items.map { facts[$0].exists }, [true, true, false])
        XCTAssertEqual(items.map { facts[$0].isFolder }, [false, true, false])
        XCTAssertEqual(facts[items[2]].name, "gone.pdf")
        XCTAssertTrue(FilesShelfFacts()[items[2]].exists, "until it was read")
    }

    /// 10-14: a destination read once finds what each file's own check found.
    func testASelectionIsCheckedAsEachFileWas() {
        func alone(_ source: URL, _ folder: URL) -> FilesDualPanePlan.Obstacle? {
            let from = source.standardizedFileURL.path, to = folder.standardizedFileURL.path
            if source.deletingLastPathComponent().standardizedFileURL.path == to { return .sameFolder }
            return to == from || to.hasPrefix(from.hasSuffix("/") ? from : from + "/") ? .insideSelection : nil
        }
        let places = ["/", "/a", "/a/b", "/a/b/c", "/a/b/c.txt", "/x/c", "/x/../a/b", "/a/./b", "/a/b/..", "/tmp", "/private/tmp", "/private/tmp/한글"]
            .map { URL(fileURLWithPath: $0) }
        for folder in places {
            for source in places {
                XCTAssertEqual(FilesDualPanePlan.firstObstacle([source], into: folder), alone(source, folder), "\(source.path) into \(folder.path)")
            }
            XCTAssertEqual(FilesDualPanePlan.firstObstacle(places, into: folder), places.lazy.compactMap { alone($0, folder) }.first)
        }
    }

    @MainActor func testThePanesSelectionFollowsWhatChanges() async throws {
        let model = FilesPaneModel(side: UUID().uuidString) { folder in
            .success(["a", "b", "c"].map { .init(url: folder.appendingPathComponent($0), isFolder: false, size: 0, modified: nil, tags: $0 == "c" ? [] : ["Red"]) })
        }
        let deadline = Date().addingTimeInterval(5)
        while model.loading, Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        let elsewhere = URL(fileURLWithPath: "/elsewhere")
        model.selection = Set(model.items.map(\.id))
        XCTAssertEqual(model.selectedURLs.count, 3)
        XCTAssertEqual(model.obstacle(into: model.folder), .sameFolder)
        XCTAssertNil(model.obstacle(into: elsewhere), "another destination is another question")
        model.toggleTagFilter("Red")
        XCTAssertEqual(model.selectedURLs.map(\.lastPathComponent), ["a", "b"])
        model.selection = []
        XCTAssertTrue(model.selectedURLs.isEmpty)
        XCTAssertNil(model.obstacle(into: model.folder))
    }

    /// 10-19: what is in the way is looked up away from the main thread.
    @MainActor func testTakenNamesAreLookedUpAndAnsweredLater() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let there = folder.appendingPathComponent("a.txt")
        try Data("a".utf8).write(to: there)
        let answered = expectation(description: "answered")
        var isAnswered = false
        FilesDualPanePlan.lookUp(["a.txt", "b.txt"].map { URL(fileURLWithPath: "/from/\($0)") }, in: folder) { taken, reviewed in
            XCTAssertEqual(taken, ["a.txt"])
            XCTAssertEqual(reviewed, ["a.txt": FileTools.anyIdentity(there) ?? "none"])
            isAnswered = true
            answered.fulfill()
        }
        XCTAssertFalse(isAnswered)
        await fulfillment(of: [answered], timeout: 10)
    }

    /// 10-17: Stop is heard while the folders are read and while files are checked.
    func testStopIsHeardWhileABackupReadsAndChecks() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("From"), destination = root.appendingPathComponent("To")
        try fm.createDirectory(at: source.appendingPathComponent("사진/더"), withIntermediateDirectories: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in ["a.txt", "사진/b.txt", "사진/더/c.txt", "사진/d.txt"] { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        try Data("old".utf8).write(to: destination.appendingPathComponent("kept.txt"))

        var seen: [Int] = []
        let whole = BackupEngine.scanReport(source, found: { seen.append($0) })
        XCTAssertEqual(Set(whole.entries.keys), ["a.txt", "사진/b.txt", "사진/더/c.txt", "사진/d.txt"])
        XCTAssertEqual(seen, [6], "the folders count too")
        XCTAssertTrue(whole.complete)
        XCTAssertFalse(BackupEngine.scanReport(source, isCancelled: { true }).complete)

        let set = BackupSet(name: "T", source: source.path, destination: destination.path, mode: .mirror)
        let stopped = try BackupEngine.run(set, isCancelled: { true })
        XCTAssertTrue(stopped.cancelled)
        XCTAssertEqual(stopped.summary, "Stopped before anything was copied")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.path), ["kept.txt"], "a part of a folder removes nothing")

        // Stopped once everything is copied: what is only half checked doesn't count.
        var steps: [AOMJobProgress] = [], isStopped = false
        let late = try BackupEngine.run(set, isCancelled: { isStopped }, report: {
            steps.append($0)
            isStopped = $0.verb == "Checking"
        })
        XCTAssertTrue(late.cancelled)
        XCTAssertEqual([late.copied, late.movedToSafetyNet, late.verified], [4, 1, 0])
        XCTAssertTrue(late.verifyFailures.isEmpty)
        XCTAssertEqual(steps.first?.verb, "Reading")
        XCTAssertEqual(steps.last?.text, "Checking 1 of 4 files")
        XCTAssertNil(BackupEngine.sha256(source.appendingPathComponent("a.txt"), isCancelled: { true }))
    }

    /// 10-23: Stop is heard inside a folder that is on one side only.
    func testComparingFoldersStopsInsideAFolder() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")
        try fm.createDirectory(at: left.appendingPathComponent("Only/안/깊이"), withIntermediateDirectories: true)
        try fm.createDirectory(at: right, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        for name in ["Only/a.txt", "Only/안/b.txt", "Only/안/깊이/c.txt", "Only/안/d.txt"] { try Data(name.utf8).write(to: left.appendingPathComponent(name)) }

        let folder = left.appendingPathComponent("Only")
        XCTAssertNil(FolderCompare.treeSignature(folder, isCancelled: { true }))
        XCTAssertEqual(FolderCompare.treeSignature(folder, isCancelled: { false }), FolderCompare.treeSignature(folder))
        XCTAssertEqual(FolderCompare.treeSignature(folder).files, 4)

        let whole = try XCTUnwrap(FolderCompare.compare(left, right))
        XCTAssertEqual(whole.items.map(\.left?.files), [4])
        var asked = 0
        XCTAssertNil(try FolderCompare.compare(left, right, isCancelled: { asked += 1; return asked > 3 }), "a part is no comparison")

        let stopped = FolderCompare.copyMissing(whole.items, direction: .leftToRight, isCancelled: { true })
        XCTAssertTrue(stopped.cancelled)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: right.path), [])
        XCTAssertEqual(FolderCompare.copyMissing(whole.items, direction: .leftToRight).copied.count, 1, "the folder is still the one compared")
    }

    /// 10-37, 10-18: the window's lists follow the comparison, the filter and the direction.
    @MainActor func testTheComparisonsListsFollowWhatIsChosen() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        let left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")
        for folder in [left, right] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: root) }
        for (folder, name, text) in [(left, "a", "1"), (left, "b", "1"), (left, "same", "1"), (right, "same", "1"), (right, "c", "1")] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        let model = FolderCompareModel()
        (model.left, model.right) = (left, right)
        model.compare()
        let deadline = Date().addingTimeInterval(10)
        while model.comparing, Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(model.shown.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(model.counts, "2 only on the left, 1 only on the right, 1 same")
        XCTAssertEqual(model.picked, ["a", "b"])
        XCTAssertEqual(model.pickedItems.map(\.id), ["a", "b"])
        model.filter = .missing
        XCTAssertEqual(model.shown.map(\.id), ["a", "b"])
        model.direction = .rightToLeft
        XCTAssertEqual(model.shown.map(\.id), ["c"])
        XCTAssertEqual(model.copyable.map(\.id), ["c"])
        XCTAssertTrue(model.picked.isEmpty)
        model.filter = .all
        XCTAssertEqual(model.shown.count, 4)
        model.swapSides()
        XCTAssertTrue(model.shown.isEmpty, "nothing compared yet")
        model.cancel()
    }

    /// 10-36: pictures stay as large as a screen shows them; the share that
    /// differs is that of the whole ones.
    func testComparedPicturesAreKeptAsLargeAsAScreen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func picture(_ name: String, _ part: CGFloat) throws -> URL {
            let context = try XCTUnwrap(AOMBitmap.context(width: 400, height: 200))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 200))
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 400 * part, height: 200))
            let url = folder.appendingPathComponent(name)
            try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:])).write(to: url)
            return url
        }
        let a = try picture("a.png", 0), b = try picture("b.png", 0.25)
        let small = try XCTUnwrap(FileCompareModel.imageResult(a, b, shownWithin: 100))
        XCTAssertEqual([small.left.width, small.left.height], [100, 50])
        XCTAssertEqual(small.difference?.width, 100)
        XCTAssertEqual(small.comparedAt, CGSize(width: 400, height: 200))
        XCTAssertNil(small.scaledFrom)
        XCTAssertEqual(try XCTUnwrap(small.changed), 0.25, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(FileCompareModel.imageResult(a, b, shownWithin: 4_000)).left.width, 400)
    }

    /// 10-24: the kinds of a file type are worked out once and stay right.
    func testKindsOfAFileTypeAreKept() {
        func info(_ name: String, folder: Bool = false, capture: Bool = false) -> FolderRuleFileInfo {
            FolderRuleFileInfo(url: URL(fileURLWithPath: "/tmp/\(name)"), isDirectory: folder, isScreenCapture: capture)
        }
        for _ in 0..<2 {
            XCTAssertEqual(info("a.PNG").kinds, [.image])
            XCTAssertEqual(info("a.png", capture: true).kinds, [.image, .screenshot])
            XCTAssertEqual(info("a.pdf").kinds, [.pdf, .document])
            XCTAssertEqual(info("a.hwp").kinds, [.document])
            XCTAssertEqual(info("a.zip").primaryKind, .archive)
            XCTAssertEqual(info("a.png", folder: true).kinds, [.folder])
        }
    }

    @MainActor private func rulesEngine(_ config: FolderRulesConfig, in directory: URL? = nil) throws -> FolderRulesEngine {
        let store = FolderRulesStore(directory: try directory ?? folder())
        try store.save(config)
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        engine.gateIsOpen = { true }
        return engine
    }

    /// Until `isDone`, 10 seconds at most.
    @MainActor private func wait(_ isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !isDone(), Date() < end { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(isDone())
    }

    @MainActor func testStoppingFolderRulesReleasesReadingsButKeepsHandledItems() throws {
        let (watched, rule) = try rulesFolder(["other.txt"])
        let engine = try rulesEngine(FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule]))
        engine.start()
        let runner = engine.runner
        var memory = FolderRuleMemory()
        memory.markHandled("handled", signature: "sample", now: Date())
        try runner.queue.sync {
            runner.adopt(memory)
            _ = try runner.readings.list(watched.url, includeSubfolders: false).get()
        }
        weak var previous: FolderRuleReadings? = runner.queue.sync { runner.readings }
        XCTAssertNotNil(previous)
        engine.moduleOn = false
        let after = runner.queue.sync { runner.memory }
        XCTAssertNil(previous)
        XCTAssertEqual(after, memory)
    }

    /// 10-27: a look at a folder where nothing happened draws nothing anew.
    @MainActor func testAQuietFolderRuleRunPublishesNothing() async throws {
        let (watched, rule) = try rulesFolder(["other.txt"])
        let engine = try rulesEngine(FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule]))
        engine.showsRunsAfter = 60
        engine.runNow()
        try await wait { engine.folderStates[watched.id] == .ok(items: 1) }
        try await Task.sleep(nanoseconds: 50_000_000)
        var changes = 0
        let token = engine.objectWillChange.sink { changes += 1 }
        defer { token.cancel() }
        engine.runNow()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(changes, 0)
        try Data("x".utf8).write(to: watched.url.appendingPathComponent("second.txt"))
        engine.runner.queue.sync { engine.runner.readings.changed([watched.path]) }
        engine.runNow()
        try await wait { engine.folderStates[watched.id] == .ok(items: 2) }
        XCTAssertEqual(changes, 1)
    }

    /// 10-33: which rules can run follows each change of the rules.
    @MainActor func testTheRulesThatCanRunFollowTheirChanges() throws {
        let (first, rule) = try rulesFolder([]), (second, other) = try rulesFolder([])
        var off = other
        off.isEnabled = false
        let engine = try rulesEngine(FolderRulesConfig(isEnabled: true, folders: [first, second], rules: [rule, off]))
        XCTAssertEqual(engine.activeRules.map(\.id), [rule.id])
        XCTAssertEqual(engine.watchedFolders.map(\.id), [first.id])
        engine.setRule(off.id, enabled: true)
        XCTAssertEqual(engine.activeRules.map(\.id), [rule.id, off.id])
        XCTAssertEqual(engine.watchedFolders.map(\.id), [first.id, second.id])
        var broken = rule
        broken.actions = []
        engine.update(broken)
        XCTAssertEqual(engine.activeRules.map(\.id), [off.id], "a rule without an action can't run")
        XCTAssertNotNil(engine.removeFolder(second.id))
        XCTAssertTrue(engine.activeRules.isEmpty)
        XCTAssertTrue(engine.watchedFolders.isEmpty)
        XCTAssertEqual(engine.statusDetail, "No rules turned on")
    }

    /// 10-32: the records are read when they are needed, and no run comes before
    /// what was handled already is known.
    @MainActor func testFolderRulesKnowWhatWasHandledBeforeTheyRun() async throws {
        let (watched, rule) = try rulesFolder(["probe.txt"]), directory = try folder()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)],
                                              ofItemAtPath: watched.url.appendingPathComponent("probe.txt").path)
        let config = FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule])
        let first = try rulesEngine(config, in: directory)
        first.runNow()
        try await wait { first.activity.count == 1 }
        let files = ["activity.json", "state.json"].map { directory.appendingPathComponent($0) }
        try await wait { files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } }

        let second = try rulesEngine(config, in: directory)
        XCTAssertTrue(second.activity.isEmpty, "nothing asked for it yet")
        second.runNow()
        try await wait { second.folderStates[watched.id] == .ok(items: 1) }
        XCTAssertEqual(second.activity.map(\.id), first.activity.map(\.id), "handled before: not again")

        try Data("not json".utf8).write(to: files[1])
        let third = try rulesEngine(config, in: directory)
        third.runNow()
        try await wait { third.memoryProblem != nil }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(third.folderStates.isEmpty, "no run without the list")
        XCTAssertEqual(third.activity.count, 1)
    }

    /// 10-45: the memory of before 9.2 still tells what was handled.
    func testTheMemoryOfBeforeKeepsItsItems() throws {
        let (watched, rule) = try rulesFolder(["probe.txt"])
        let file = watched.url.appendingPathComponent("probe.txt")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: file.path)
        XCTAssertTrue(FolderRule.isSignature(rule.conditionSignature))
        XCTAssertFalse(FolderRule.isSignature(rule.conditionText))
        var edited = rule
        edited.conditions = [.name(.contains, ["prob"])]
        XCTAssertNotEqual(edited.conditionSignature, rule.conditionSignature)

        let key = FolderRuleMemory.key(rule: rule.id, try XCTUnwrap(FolderRuleFileReader.read(file)))
        var before = FolderRuleMemory()
        before.entries[key] = .init(signature: rule.conditionText, handled: true, failures: 0, lastSeen: Date())
        let store = FolderRulesStore(directory: try folder())
        try store.save(memory: before)
        let old = store.loadMemoryReport()
        XCTAssertFalse(old.isSaved)
        XCTAssertEqual(old.memory.entries[key]?.signature, rule.conditionSignature)

        let runner = runner(at: Date())
        runner.adopt(old.memory)
        let config = FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule])
        XCTAssertTrue(runner.pass(.init(config: config, folderIDs: nil)).runs.isEmpty, "handled before the update")
        runner.adopt(FolderRuleMemory())
        XCTAssertEqual(runner.pass(.init(config: config, folderIDs: nil)).runs.count, 1)

        try store.save(memory: old.memory)
        XCTAssertTrue(store.loadMemoryReport().isSaved)
        XCTAssertLessThan(try Data(contentsOf: store.stateURL).count, 320)
    }

    /// 10-20: what an archive holds is counted when it was read, and typing its
    /// password draws nothing else.
    @MainActor func testAnArchivesTotalsAreCountedOnce() async throws {
        let entries: [AOMArchive.Entry] = [.init(path: "a", size: 0, isDirectory: true, encrypted: false),
                                           .init(path: "a/1.txt", size: 10, isDirectory: false, encrypted: true),
                                           .init(path: "a/2.txt", size: -1, isDirectory: false, encrypted: false)]
        let model = ArchiveToolModel(lister: { _, _, _ in AOMArchive.Listing(entries: entries) })
        model.open(URL(fileURLWithPath: "/tmp/one.7z"))
        XCTAssertNil(model.totals)
        try await wait { !model.busy }
        let totals = try XCTUnwrap(model.totals)
        XCTAssertEqual(totals.files, 2)
        XCTAssertEqual(totals.size, 10)
        XCTAssertTrue(totals.isProtected && model.needsPassword && model.showsPassword)
        var changes = 0
        let token = model.objectWillChange.sink { changes += 1 }
        model.password = "secret"
        XCTAssertEqual(changes, 0)
        token.cancel()
        model.load()
        try await wait { !model.busy }
        XCTAssertFalse(model.needsPassword)
        XCTAssertTrue(model.showsPassword, "the field stays")
    }

    /// 10-21: the counts under Batch Rename's list are those of its rows.
    func testBatchRenamesPreviewCountsItsRows() {
        let urls = ["a 1.txt", "a 2.txt", "b.txt"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        func preview(_ find: String, _ template: String) -> BatchRenameSheet.Preview {
            .init(BatchRename.plan(urls, find: find, template: template, identity: { _ in nil }, exists: { _ in false }))
        }
        let dashes = preview(" ", "-")
        XCTAssertEqual([dashes.rows.count, dashes.changing, dashes.problems], [3, 2, 0])
        let same = preview("", "x")
        XCTAssertEqual([same.changing, same.problems], [3, 2], "one name can be given once")
        XCTAssertEqual(BatchRenameSheet.Preview().rows.count, 0)
    }

    /// 10-22: what is a favourite follows each change of the list, by any spelling.
    @MainActor func testFavoritesAreKnownByTheirKeys() throws {
        let root = try folder(), real = root.appendingPathComponent("Real"), link = root.appendingPathComponent("Link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let defaults = defaults()
        let settings = FilesSettings(defaults: defaults)
        XCTAssertFalse(settings.isFavorite(real.path))
        settings.addFavorite(link)
        XCTAssertTrue(settings.isFavorite(real.path))
        XCTAssertTrue(settings.isFavorite(link.path))
        XCTAssertTrue(settings.isFavorite(key: FilesPath.key(real.path)))
        let count = settings.favorites.count
        settings.addFavorite(real)
        XCTAssertEqual(settings.favorites.count, count, "one folder, once")
        settings.removeFavorite(link.path)
        XCTAssertFalse(settings.isFavorite(real.path))
        XCTAssertEqual(FilesFolderEntry(path: real.path, source: .recent).name, "Real")
    }

    /// 10-40: a tag's colour is found by its name, without case, and "None" has none.
    func testFindersTagsHaveTheirColors() {
        let tags = FinderTags.Standard(labels: ["None", "Gray", "Rot"], colors: [.clear, .gray, .red])
        XCTAssertEqual(tags.names, ["Gray", "Rot"])
        XCTAssertEqual(tags.color(of: " rot "), .red)
        XCTAssertEqual(tags.color(of: "GRAY"), .gray)
        XCTAssertNil(tags.color(of: "None"))
        XCTAssertNil(tags.color(of: "Work"))
        XCTAssertEqual(FinderTags.standard.names, Array(NSWorkspace.shared.fileLabels.dropFirst()))
    }

    /// 10-41: the index says the same as looking through the library.
    func testLinkedItemsAreFoundByAnIndex() throws {
        func item(_ url: String) -> ItemLinks.Item { .init(id: UUID(), title: url, url: url, bookmark: nil, added: Date()) }
        let items = ["file:///tmp/aom92/a.pdf", "https://Example.com/spec#top", "message://%3Cx@y%3E", "file:///tmp/aom92/alone.txt"].map(item)
        var library = ItemLinks.Library()
        library = ItemLinks.linking(library, items[0], items[1], now: Date(timeIntervalSince1970: 1))
        library = ItemLinks.linking(library, items[2], items[0], now: Date(timeIntervalSince1970: 2))
        library.items.append(items[3])
        let index = ItemLinks.index(library)
        for item in items {
            let url = try XCTUnwrap(URL(string: item.url))
            XCTAssertEqual(index[ItemLinks.key(url)] ?? [], ItemLinks.related(to: url, in: library), item.url)
        }
        XCTAssertEqual(index[ItemLinks.key(URL(fileURLWithPath: "/tmp/aom92/a.pdf"))]?.map(\.title), [items[2].title, items[1].title])
        XCTAssertNil(index[ItemLinks.key(URL(fileURLWithPath: "/tmp/aom92/alone.txt"))])
    }

    private func pdf(_ text: String, at url: URL, age: TimeInterval) throws {
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: CGPoint(x: 20, y: 100), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    /// 11-5: a PDF is opened again when it or the rule changed, or when the rule has to act on it.
    func testAPDFIsOpenedOnceForEachVersion() throws {
        let (folder, plain) = try rulesFolder([])
        let one = folder.url.appendingPathComponent("one.pdf"), two = folder.url.appendingPathComponent("two.pdf")
        try pdf("Invoice 2026-11-03", at: one, age: 3_600)
        try pdf("Letter", at: two, age: 3_600)
        var rule = plain
        rule.conditions = [FolderRuleCondition(attribute: .pdfText, values: ["Invoice"])]
        var runner = runner(at: Date())
        func pass() -> [Int] {
            FolderRulePDFText.clearCache()
            let before = FolderRulePDFText.openedCount.value
            let output = runner.pass(.init(config: FolderRulesConfig(isEnabled: true, folders: [folder], rules: [rule]), folderIDs: nil))
            return [FolderRulePDFText.openedCount.value - before, output.runs.count]
        }
        XCTAssertEqual(pass(), [2, 1])
        XCTAssertEqual(pass(), [0, 0])
        try pdf("Invoice two", at: two, age: 1_800)
        XCTAssertEqual(pass(), [1, 1], "a new version is read")
        let saved = try JSONEncoder().encode(runner.memory)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("Invoice"), "what is on the page isn't kept")
        runner = self.runner(at: Date())
        runner.adopt(try JSONDecoder().decode(FolderRuleMemory.self, from: saved))
        XCTAssertEqual(pass(), [0, 0], "nor after AOM was opened again")
        runner.forget(rule: rule.id)
        XCTAssertEqual(pass(), [2, 2], "to act, a rule reads the page")
        rule.conditions = [FolderRuleCondition(attribute: .pdfText, values: ["two"])]
        XCTAssertEqual(pass(), [2, 1], "another question")
        rule.conditions = [FolderRuleCondition(attribute: .pdfText, values: ["Invoice two"])]
        rule.actions = [.init(kind: .rename, pattern: "{pdfdate} {name}")]
        XCTAssertEqual(pass(), [2, 1], "it has no date, so it needs review")
        XCTAssertEqual(pass(), [0, 0], "and is said once")
        try FileManager.default.removeItem(at: one)
        _ = pass()
        XCTAssertEqual(runner.memory.pdfAnswers[rule.id.uuidString]?.files.count, 1, "a file that is gone is forgotten")
    }

    /// 11-13: the activity's days and files are looked up when it changes, and only for a page in front.
    @MainActor func testTheActivityKnowsItsDaysAndFiles() async throws {
        let root = try folder(), kept = root.appendingPathComponent("kept.txt")
        try Data("a".utf8).write(to: kept)
        func line(_ name: String, daysAgo: Int, path: String) -> FolderRuleActivity {
            FolderRuleActivity(date: Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(-daysAgo) * 86_400 + 43_200),
                               ruleID: nil, ruleName: "Rule", folderName: "Folder", fileName: name, result: .succeeded, detail: "Moved", finalPath: path)
        }
        let store = FolderRulesStore(directory: try folder())
        try store.save(activity: [line("kept.txt", daysAgo: 0, path: kept.path), line("gone.txt", daysAgo: 0, path: kept.path + ".gone"),
                                  line("old.txt", daysAgo: 3, path: kept.path + ".old")])
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        let log = FolderRulesActivityLog()
        log.follow(engine)
        XCTAssertTrue(log.days.isEmpty)
        engine.readRecords()
        try await wait { !log.present.isEmpty }
        XCTAssertEqual(log.days.map { $0.entries.count }, [2, 1])
        XCTAssertEqual(log.present, [kept.path])
        log.rest()
        _ = engine.clearActivity()
        XCTAssertEqual(log.days.count, 2, "a page behind waits")
        log.follow(engine)
        XCTAssertTrue(log.days.isEmpty)
    }

    /// 11-16: a sync's baselines are files that go with their connection.
    func testSyncBaselinesAreFilesOfTheirConnection() throws {
        let store = RemoteSyncBaselines(folder: try folder().appendingPathComponent("Sync")), connection = UUID()
        let entry = FileSyncPlanner.Entry(size: 3, modified: Date(timeIntervalSinceReferenceDate: 1_000.25))
        let one = ["a.txt": FileSyncPlanner.Baseline(local: entry, remote: entry)], key = "sync-v2:" + String(repeating: "ab", count: 32)
        XCTAssertTrue(store.load(key, connection: connection).isEmpty)

        let defaults = defaults()
        defaults.set([key: try JSONEncoder().encode(one), "sync-v1:x": Data()], forKey: RemoteSyncBaselines.settingsKey)
        store.takeOver(from: defaults)
        XCTAssertNil(defaults.object(forKey: RemoteSyncBaselines.settingsKey))
        XCTAssertEqual(store.load(key, connection: connection), one, "one from before 9.2 is found")

        let files = { (try? FileManager.default.subpathsOfDirectory(atPath: store.folder.path))?.filter { $0.hasSuffix(".json") }.count }
        XCTAssertEqual(files(), 1)
        store.save([:], key, connection: connection)
        XCTAssertEqual(store.load(key, connection: connection), [:], "the newer one counts")
        XCTAssertEqual(files(), 1)
        let other = UUID()
        store.save(one, key, connection: other)
        store.forget(connection: connection)
        XCTAssertEqual(files(), 1, "another connection's stays")
        store.save(one, key, connection: connection)
        XCTAssertEqual(files(), 1, "a sync that was still under way brings nothing back")
        let unused = Date().addingTimeInterval(-RemoteSyncBaselines.retention - 60)
        for path in try FileManager.default.subpathsOfDirectory(atPath: store.folder.path) where path.hasSuffix(".json") {
            try FileManager.default.setAttributes([.modificationDate: unused], ofItemAtPath: store.folder.appendingPathComponent(path).path)
        }
        store.save(one, "sync-v2:cd", connection: UUID())
        XCTAssertTrue(store.load(key, connection: other).isEmpty, "one not used for a year goes")
        XCTAssertEqual(files(), 1)
    }

    private func entry(_ size: Int64, _ time: TimeInterval) -> FileSyncPlanner.Entry {
        .init(size: size, modified: Date(timeIntervalSince1970: 1_700_000_000 + time))
    }

    /// Synced files went back and forth: WebDAV and S3 give the time of the upload.
    func testWhatWasSyncedStaysWhereTheServerKeepsItsOwnDates() {
        for direction in FileSyncPlanner.Direction.allCases {
            for policy in FileSyncPlanner.ConflictPolicy.allCases {
                let local = ["report": entry(10, 0)]
                let there = ["report": entry(10, 9_000)]
                func plan(_ local: [String: FileSyncPlanner.Entry], _ remote: [String: FileSyncPlanner.Entry],
                          _ baseline: [String: FileSyncPlanner.Baseline]) -> FileSyncPlanner.Plan {
                    FileSyncPlanner.plan(local: local, remote: remote, baseline: baseline, direction: direction, policy: policy)
                }
                let up = plan(local, direction == .download ? there : [:], [:])
                guard direction != .download else {
                    XCTAssertEqual(up.operations, [.download("report")])
                    let here = ["report": entry(10, 20_000)]
                    let next = FileSyncPlanner.nextBaseline(old: [:], plan: up, local: local, remote: there, complete: true,
                                                            done: ["report"], landed: here, after: there)
                    XCTAssertEqual(plan(here, there, next).unchanged, 1)
                    XCTAssertEqual(plan(["report": entry(10, 20_001)], there, next).operations, [.download("report")], "edited here: the server's comes back")
                    continue
                }
                XCTAssertEqual(up.operations, [.upload("report")])
                let next = FileSyncPlanner.nextBaseline(old: [:], plan: up, local: local, remote: [:], complete: true,
                                                        done: ["report"], landed: [:], after: there)
                XCTAssertEqual(next, ["report": .init(local: entry(10, 0), remote: entry(10, 9_000))])
                XCTAssertEqual(plan(local, there, next).unchanged, 1)
                XCTAssertTrue(plan(local, there, next).operations.isEmpty, "\(direction) \(policy)")
                XCTAssertEqual(plan(["report": entry(10, 1)], there, next).operations, [.upload("report")], "edited here")
                XCTAssertEqual(plan(local, ["report": entry(10, 9_100)], next).operations,
                               [direction == .twoWay ? .download("report") : .upload("report")], "changed on the server")
            }
        }
    }

    /// A file edited while the others were synced passed for synced.
    func testASyncRemembersTheVersionsItMovedNotTheLatest() {
        let local = ["same": entry(5, 0), "edited": entry(7, 0), "sent": entry(8, 0), "gone": entry(1, 0), "late": entry(2, 0)]
        let remote = ["same": entry(5, 10), "edited": entry(7, 0), "fetched": entry(9, 0), "late": entry(2, 0)]
        let old = ["gone": FileSyncPlanner.Baseline(local: entry(1, 0), remote: entry(1, 0)),
                   "both gone": .init(local: entry(3, 0), remote: entry(3, 0))]
        let plan = FileSyncPlanner.plan(local: local, remote: remote, baseline: old, direction: .twoWay, policy: .remote)
        XCTAssertEqual(plan.operations, [.download("fetched"), .deleteLocal("gone"), .upload("sent")])
        XCTAssertEqual(plan.unchanged, 3)

        // While it ran, "edited" and "sent" were edited here, and somebody wrote another "sent" to the server.
        func remembered(_ done: Set<String>, sentThere: FileSyncPlanner.Entry?, isWhole: Bool = true) -> [String: FileSyncPlanner.Baseline] {
            var after = remote
            after["sent"] = sentThere
            return FileSyncPlanner.nextBaseline(old: old, plan: plan, local: local, remote: remote, complete: isWhole,
                                                done: done, landed: ["fetched": entry(9, 500)], after: after)
        }
        let all: Set = ["fetched", "gone", "sent"]
        let next = remembered(all, sentThere: entry(8, 600))
        XCTAssertEqual(Set(next.keys), ["same", "edited", "late", "fetched", "sent"])
        XCTAssertEqual(next["edited"]?.local, entry(7, 0), "the version that was compared")
        XCTAssertEqual(next["sent"], .init(local: entry(8, 0), remote: entry(8, 600)))
        XCTAssertEqual(next["fetched"], .init(local: entry(9, 500), remote: entry(9, 0)))
        var edited = local
        edited["gone"] = nil
        edited["fetched"] = entry(9, 500)
        edited["edited"] = entry(7, 700)
        edited["sent"] = entry(8, 701)
        var there = remote
        there["sent"] = entry(8, 600)
        let again = FileSyncPlanner.plan(local: edited, remote: there, baseline: next, direction: .twoWay, policy: .remote)
        XCTAssertEqual(again.operations, [.upload("edited"), .upload("sent")], "the edits go up, whoever wins a conflict")

        XCTAssertNil(remembered(all, sentThere: entry(80, 600))["sent"], "somebody else's by now")
        XCTAssertNil(remembered(all, sentThere: nil)["sent"], "the server's list couldn't be read")
        let early = remembered(["fetched"], sentThere: nil)
        XCTAssertEqual(early["gone"], old["gone"], "not done, so it is offered again")
        XCTAssertNotNil(early["fetched"])
        XCTAssertNil(early["sent"])
        XCTAssertNil(early["both gone"])
        XCTAssertEqual(remembered(["fetched"], sentThere: nil, isWhole: false)["both gone"], old["both gone"], "a side read in part proves nothing")
    }

    /// A download from WebDAV or S3 has the server's date, as one over SFTP does.
    func testADownloadKeepsTheServersDate() throws {
        let folder = try folder(), target = folder.appendingPathComponent("New/report.txt")
        func finish(_ text: String, _ headers: [String: String]) throws -> Date? {
            let temporary = folder.appendingPathComponent(UUID().uuidString)
            try Data(text.utf8).write(to: temporary)
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(URL(string: "https://example.invalid/report.txt")), statusCode: 200,
                                                         httpVersion: nil, headerFields: headers))
            try RemoteHTTPPolicy.place(temporary, at: target, from: response)
            XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
            return try FileManager.default.attributesOfItem(atPath: target.path)[.modificationDate] as? Date
        }
        XCTAssertEqual(try finish("one", ["Last-Modified": "Wed, 21 Oct 2015 07:28:00 GMT"]), Date(timeIntervalSince1970: 1_445_412_480))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "one")
        XCTAssertLessThan(abs(try XCTUnwrap(finish("two", ["Last-Modified": "yesterday"])).timeIntervalSinceNow), 60, "a date that can't be read")
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "two", "it takes the place of the old one")
    }

    /// 11-17: the two pages' text is read away from the main thread, when a page or a document changes.
    @MainActor func testComparedPagesAreReadInTheBackground() async throws {
        let root = try folder()
        let files = ["a.pdf", "b.pdf", "c.pdf"].map { root.appendingPathComponent($0) }
        for (file, text) in zip(files, ["Invoice 7", "Invoice 7", "Letter"]) { try pdf(text, at: file, age: 0) }
        let model = PDFCompareModel()
        model.open(files[0], side: .left)
        model.open(files[1], side: .right)
        XCTAssertNil(model.textVerdict, "not read yet")
        try await wait { model.textVerdict != nil }
        XCTAssertEqual(model.textVerdict?.verdict, .same)
        model.swap()
        XCTAssertEqual(model.textVerdict?.verdict, .same)
        model.open(files[2], side: .right)
        XCTAssertNil(model.textVerdict, "another document: not the earlier answer")
        try await wait { model.textVerdict != nil }
        XCTAssertEqual(model.textVerdict?.verdict, .differs)
    }

    /// 11-20: what the ZIP window says is counted when the archive, the search or a pick changes.
    @MainActor func testTheZipWindowCountsWhatChanged() async throws {
        let root = try folder(), source = root.appendingPathComponent("Papers", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for name in ["계약 1.txt", "Report.txt", "notes.txt"] { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        let zip = root.appendingPathComponent("papers.zip"), ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", source.path, zip.path]
        try ditto.run(); ditto.waitUntilExit()

        let model = ZipExtractModel(archive: zip)
        model.query = "txt re"
        model.load()
        try await wait { !model.loading }
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.list.files.count, 3)
        XCTAssertTrue(model.list.summary.hasPrefix("3 files"))
        XCTAssertEqual(model.list.shown.map(\.name), ["Report.txt"], "words typed while it was read count")
        model.pickShown()
        XCTAssertEqual(model.list.pickedSize, 10)
        model.query = "계약"
        XCTAssertEqual(model.list.shown.count, 1)
        XCTAssertEqual(model.list.hidden, 1, "a picked file the search hides")
        model.pickShown()
        XCTAssertEqual([model.list.picked.count, model.list.hidden], [2, 1])
        model.query = ""
        XCTAssertEqual([model.list.shown.count, model.list.picked.count, model.list.hidden], [3, 2, 0])
        model.picked = []
        XCTAssertEqual(model.list.pickedSize, 0)

        var changes = 0
        let token = model.objectWillChange.sink { changes += 1 }
        model.query = ""
        model.picked = []
        XCTAssertEqual(changes, 2, "nothing is counted anew for the same words and picks")
        token.cancel()
    }

    /// 11-25: a server's folder is listed as Finder would.
    func testAServersListIsInFindersOrder() {
        func item(_ name: String, isFolder: Bool = false) -> RemoteItem { RemoteItem(path: "/" + name, name: name, isFolder: isFolder, size: 1, modified: nil) }
        let sorted = RemoteFilesModel.sorted([item("IMG_10"), item("b"), item("img_2"), item("Zoo", isFolder: true), item("Archive 2", isFolder: true), item("Archive 10", isFolder: true)])
        XCTAssertEqual(sorted.map(\.name), ["Archive 2", "Archive 10", "Zoo", "b", "img_2", "IMG_10"])
    }

    /// 11-28: a pattern no rule runs with says so; it only never matched.
    func testARuleSaysWhyItsPatternIsRefused() {
        func problem(_ pattern: String) -> String? { FolderRuleCondition(attribute: .name, comparison: .matchesRegex, pattern: pattern).problem }
        XCTAssertNil(problem("^IMG_\\d+$"))
        XCTAssertEqual(problem(""), "Name: enter a pattern.")
        XCTAssertEqual(problem("(a"), "Name: “(a” isn't a valid pattern.")
        XCTAssertEqual(problem("(a+)+$"), "Name: “(a+)+$” repeats a repeat and could take forever.")
        XCTAssertEqual(problem(String(repeating: "a", count: 513)), "Name: the pattern is longer than 512 characters.")
    }
}
