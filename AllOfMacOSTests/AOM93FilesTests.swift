import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U1): what the file tools say while they work, and how they stop.
final class AOM93FilesTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom93-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor
    private func wait(_ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }

    func testFallbackDoesNotReplaceAnEmptyFileAndCanMoveDirectories() throws {
        let root = try folder(), source = root.appendingPathComponent("source"), taken = root.appendingPathComponent("taken")
        try Data([1]).write(to: source)
        try Data().write(to: taken)
        XCTAssertThrowsError(try AOMFileSlot.moveWithoutReplacing(source.path, taken.path)) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EEXIST)
        }
        XCTAssertEqual(try Data(contentsOf: taken), Data())
        XCTAssertEqual(try Data(contentsOf: source), Data([1]))
        let directory = root.appendingPathComponent("before"), moved = root.appendingPathComponent("after")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        try AOMFileSlot.moveWithoutReplacing(directory.path, moved.path)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: moved.path), [])
    }

    func testArchiveRefusesASlotForAnotherFile() throws {
        let root = try folder(), other = root.appendingPathComponent("other.zip")
        try Data([1]).write(to: other)
        XCTAssertThrowsError(try AOMArchive.create([], format: .zip, to: root.appendingPathComponent("new.zip"), over: AOMFileSlot(other)))
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
    }

    // MARK: Copying

    func testACopyKeepsWhatAnItemHas() throws {
        let root = try folder(), source = root.appendingPathComponent("From", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("사진"), withIntermediateDirectories: true)
        let file = source.appendingPathComponent("사진/a.txt"), date = Date(timeIntervalSince1970: 1_600_000_000)
        try Data("hello".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: date, .posixPermissions: 0o640], ofItemAtPath: file.path)
        try (file as NSURL).setResourceValue(["Work"], forKey: .tagNamesKey)
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "사진/a.txt")

        for (name, way) in [("Clone", COPYFILE_CLONE | COPYFILE_ACL), ("Bytes", AOMFileCopy.everyByte)] {
            let copy = root.appendingPathComponent(name, isDirectory: true)
            try AOMFileCopy.item(at: source, to: copy, way, isCancelled: { false }, copied: { _ in })
            let there = copy.appendingPathComponent("사진/a.txt")
            XCTAssertEqual(try Data(contentsOf: there), Data("hello".utf8), name)
            let attributes = try FileManager.default.attributesOfItem(atPath: there.path)
            XCTAssertEqual(attributes[.modificationDate] as? Date, date, name)
            XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o640, name)
            XCTAssertEqual(FinderTags.read(there), ["Work"], name)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: copy.appendingPathComponent("link").path), "사진/a.txt", name)
        }
    }

    func testACopySaysItsBytesAndStopsInsideAFile() throws {
        let root = try folder(), big = root.appendingPathComponent("big.bin"), size = 24 << 20
        try Data(count: size).write(to: big)
        var told: [Int64] = []
        try AOMFileCopy.item(at: big, to: root.appendingPathComponent("copy.bin"), AOMFileCopy.everyByte, isCancelled: { false }) { told.append($0) }
        XCTAssertEqual(told.reduce(0, +), Int64(size))
        XCTAssertGreaterThan(told.count, 1, "said while it is copied")

        var isStopped = false, written: Int64 = 0
        XCTAssertThrowsError(try AOMFileCopy.item(at: big, to: root.appendingPathComponent("half.bin"), AOMFileCopy.everyByte,
                                                  isCancelled: { isStopped }) { bytes in
            written += bytes
            isStopped = true
        }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertLessThan(written, Int64(size))

        // The count is of the whole folder, file after file.
        let tree = root.appendingPathComponent("Tree", isDirectory: true)
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        for name in ["a", "b"] { try Data(count: 3 << 20).write(to: tree.appendingPathComponent(name)) }
        try FileManager.default.createSymbolicLink(atPath: tree.appendingPathComponent("link").path, withDestinationPath: "a")
        XCTAssertEqual(try AOMFileCopy.size(of: tree), 6 << 20)
        XCTAssertEqual(try AOMFileCopy.size(of: big), Int64(size))
        XCTAssertThrowsError(try AOMFileCopy.size(of: tree, isCancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
        // A clone writes nothing, and says its files as they come.
        for (name, way) in [("Clone", COPYFILE_CLONE | COPYFILE_ACL), ("Bytes", AOMFileCopy.everyByte)] {
            var parts: [Int64] = []
            try AOMFileCopy.item(at: tree, to: root.appendingPathComponent(name), way, isCancelled: { false }) { parts.append($0) }
            XCTAssertEqual(parts.reduce(0, +), 6 << 20, name)
            XCTAssertGreaterThan(parts.count, 1, name)
        }
    }

    func testACopyThatFailsNamesTheItem() throws {
        let root = try folder(), tree = root.appendingPathComponent("Tree", isDirectory: true)
        try FileManager.default.createDirectory(at: tree, withIntermediateDirectories: true)
        let secret = tree.appendingPathComponent("secret.txt")
        try Data("x".utf8).write(to: secret)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secret.path) }
        func path(_ error: Error) -> String { ((error as NSError).userInfo[NSFilePathErrorKey] as? String).map { ($0 as NSString).lastPathComponent } ?? "\(error)" }
        XCTAssertThrowsError(try AOMFileCopy.item(at: tree, to: root.appendingPathComponent("Copy"))) {
            XCTAssertEqual(path($0), "secret.txt")
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoPermission)
        }
        // An item in the way stays as it is: copyfile puts one into a folder of that name.
        let there = root.appendingPathComponent("There", isDirectory: true)
        try FileManager.default.createDirectory(at: there, withIntermediateDirectories: true)
        XCTAssertThrowsError(try AOMFileCopy.item(at: tree, to: there)) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteFileExists) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: there.path), [])
        XCTAssertThrowsError(try AOMFileCopy.item(at: root.appendingPathComponent("gone"), to: root.appendingPathComponent("x"))) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileReadNoSuchFile)
        }
    }

    // MARK: Backups

    func testABackupsBarGoesOneWay() throws {
        let root = try folder(), source = root.appendingPathComponent("From"), destination = root.appendingPathComponent("To")
        for folder in [source, destination] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for (name, size) in [("film.mov", 5 << 20), ("a.txt", 10), ("b.txt", 20), ("secret.txt", 30)] {
            try Data(count: size).write(to: source.appendingPathComponent(name))
        }
        let secret = source.appendingPathComponent("secret.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: secret.path) }

        var said: [AOMJobProgress] = []
        let set = BackupSet(name: "T", source: source.path, destination: destination.path)
        let result = try BackupEngine.run(set, report: { said.append($0) })
        XCTAssertEqual([result.copied, result.verified], [3, 3])
        XCTAssertEqual(result.failures.map(\.item), ["secret.txt"])
        XCTAssertEqual(result.end.kind, .done)
        XCTAssertTrue(result.end.hasTrouble)
        let parts = said.compactMap(\.part)
        XCTAssertEqual(parts, parts.sorted(), "one bar for the copies and the checks")
        XCTAssertEqual(parts.first, 0)
        XCTAssertLessThanOrEqual(parts.last ?? 2, 1)
        XCTAssertGreaterThan(parts.last ?? 0, 0.5)
        XCTAssertEqual(said.last?.verb, "Checking")
        XCTAssertEqual(said.first { $0.verb == "Copying" }?.text, "Copying 1 of 4 files")
    }

    func testAStoppedBackupLeavesNoHalfFile() throws {
        let root = try folder(), source = root.appendingPathComponent("From"), destination = root.appendingPathComponent("To")
        for folder in [source, destination] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for name in ["a.txt", "b.txt"] { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        var isStopped = false
        let set = BackupSet(name: "T", source: source.path, destination: destination.path)
        let result = try BackupEngine.run(set, isCancelled: { isStopped }, report: { isStopped = $0.text == "Copying 2 of 2 files" })
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.copied, 1)
        XCTAssertEqual(result.end.kind, .stopped)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path).filter { $0.hasPrefix(".aom") }, [])
    }

    // MARK: Compare Folders

    /// Two sides: "same.mov" on both, "a.txt" and "Sub" on the left only.
    private func sides() throws -> (left: URL, right: URL) {
        let root = try folder(), left = root.appendingPathComponent("Work"), right = root.appendingPathComponent("Archive")
        for folder in [left.appendingPathComponent("Sub"), right] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        for side in [left, right] { try Data(repeating: 7, count: 3 << 20).write(to: side.appendingPathComponent("same.mov")) }
        try Data("a".utf8).write(to: left.appendingPathComponent("a.txt"))
        for name in ["b.txt", "c.txt"] { try Data(count: 1 << 20).write(to: left.appendingPathComponent("Sub/" + name)) }
        return (left, right)
    }

    func testAComparisonAndItsCopySayHowFarTheyAre() throws {
        let (left, right) = try sides()
        var said: [AOMJobProgress] = []
        let comparison = try XCTUnwrap(FolderCompare.compare(left, right, report: { said.append($0) }))
        XCTAssertEqual(said.first?.text, "Reading…")
        XCTAssertEqual(said.last?.text, "Comparing 1 of 1 file")
        XCTAssertEqual(said.last?.detail, "same.mov")
        var parts = said.compactMap(\.part)
        XCTAssertEqual(parts, parts.sorted())
        XCTAssertGreaterThan(Set(parts).count, 2, "also inside a big file")

        said = []
        let missing = comparison.items.filter { $0.status == .leftOnly }
        let result = FolderCompare.copyMissing(missing, direction: .leftToRight, report: { said.append($0) })
        XCTAssertEqual(result.copied.count, 2)
        XCTAssertEqual(said.first?.text, "Copying 1 of 2 items")
        parts = said.compactMap(\.part)
        XCTAssertEqual(parts, parts.sorted())
        // A clone writes nothing, yet each file in a folder moves the bar.
        XCTAssertGreaterThan(parts.last ?? 0, 0.95)
        XCTAssertLessThanOrEqual(parts.last ?? 2, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: right.appendingPathComponent("Sub").path).sorted(), ["b.txt", "c.txt"])
    }

    @MainActor
    func testCopyingBetweenFoldersIsATask() async throws {
        let (left, right) = try sides()
        let model = FolderCompareModel()
        func rest() async throws { try await wait { !model.isBusy } }
        (model.left, model.right) = (left, right)
        model.compare()
        XCTAssertEqual(model.job?.title, "Compare Work and Archive")
        try await rest()
        XCTAssertNil(model.job, "the window shows what came of it")
        // One of the two is another file by now.
        try Data("changed".utf8).write(to: left.appendingPathComponent("a.txt"))
        model.copy()
        let job = try XCTUnwrap(model.job)
        XCTAssertEqual(job.title, "Copy 2 Items to Archive")
        try await rest()
        XCTAssertEqual(job.state.end?.summary, "1 of 2 items copied")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["a.txt"])
        XCTAssertEqual(job.onShow?.title, "Show in Finder")
        XCTAssertEqual(model.picked, ["a.txt"])
        // Only what failed is tried again.
        job.retry()
        XCTAssertEqual(model.job?.title, "Copy 1 Item to Archive")
        try await rest()
        XCTAssertEqual(model.job?.state.end?.summary, "Nothing was copied")
        // Other sides are another matter.
        model.swapSides()
        try await rest()
        XCTAssertNil(model.job)
        // One that another test stopped may still be on its way out.
        try await wait { !AOMJobs.shared.all.contains { $0.kind == .compare } }
    }

    @MainActor
    func testAComparisonGoesWithItsWindow() async throws {
        let (left, right) = try sides()
        let model = FolderCompareModel()
        (model.left, model.right) = (left, right)
        model.compare()
        let job = try XCTUnwrap(model.job)
        model.windowClosed()
        XCTAssertTrue(job.line.isStopped)
        XCTAssertFalse(model.isBusy)
        XCTAssertNil(model.job)
        XCTAssertFalse(AOMJobs.shared.all.contains { $0 === job })
        for _ in 0..<50 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertNil(model.comparison, "what it says later is ignored")
    }

    func testAComparisonNamesItsFolders() {
        func url(_ path: String) -> URL { URL(fileURLWithPath: path) }
        XCTAssertEqual(FolderCompareModel.names(url("/a/Work"), url("/b/Copy")), "Work and Copy")
        XCTAssertEqual(FolderCompareModel.names(url("/a/Work"), url("/b/Work")), "a/Work and b/Work")
    }

    // MARK: Extract from ZIP

    /// "Papers" with a big file and "Sub/a.txt", zipped.
    private func papers(in root: URL) throws -> URL {
        let source = root.appendingPathComponent("Papers"), zip = root.appendingPathComponent("papers.zip")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        try Data((0..<(3 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: source.appendingPathComponent("big.bin"))
        try Data("a".utf8).write(to: source.appendingPathComponent("Sub/a.txt"))
        try AOMArchive.create([source], format: .zip, to: zip)
        return zip
    }

    func testAnExtractionSaysHowFarItIsOrWhyItDoesNotBegin() throws {
        let root = try folder(), zip = try papers(in: root)
        let entries = try ZipArchive.entries(of: zip).filter { !$0.isDirectory }
        var said: [AOMJobProgress] = []
        XCTAssertEqual(ZipArchive.extract(entries, from: zip, into: try folder(), report: { said.append($0) }).written.count, 2)
        XCTAssertEqual(said.first?.text, "Extracting 1 of 2 files")
        XCTAssertEqual(said.last?.text, "Extracting 2 of 2 files")
        let parts = said.compactMap(\.part)
        XCTAssertEqual(parts, parts.sorted())
        XCTAssertGreaterThan(Set(parts).count, 4, "also inside a big file")
        XCTAssertLessThanOrEqual(parts.last ?? 2, 1)

        let refused = ZipArchive.extract(entries, from: root.appendingPathComponent("gone.zip"), into: root)
        XCTAssertNotNil(refused.refusal)
        XCTAssertEqual(refused.failures, [], "one reason, not one for each file")
    }

    @MainActor
    func testExtractingFromAZipIsATask() async throws {
        let root = try folder(), zip = try papers(in: root), out = try folder()
        // A file is where a folder would go.
        let way = out.appendingPathComponent("Papers/Sub")
        try FileManager.default.createDirectory(at: way.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: way)
        let model = ZipExtractModel(archive: zip)
        model.load()
        try await wait { !model.loading }
        model.pickShown()
        model.extract(into: out)
        let job = try XCTUnwrap(model.extraction)
        XCTAssertEqual(job.title, "Extract 2 Files from papers.zip")
        XCTAssertTrue(ZipExtractModel.working[zip] === model)
        // The window closed: it goes on.
        model.close()
        XCTAssertFalse(job.line.isStopped)
        try await wait { !model.extracting }
        XCTAssertEqual(job.state.end?.summary, "1 of 2 files extracted")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["a.txt"])
        XCTAssertNil(ZipExtractModel.working[zip])
        // Only what failed is tried again.
        try FileManager.default.removeItem(at: way)
        job.retry()
        XCTAssertEqual(model.extraction?.title, "Extract 1 File from papers.zip")
        try await wait { !model.extracting }
        XCTAssertEqual(model.extraction?.state.end?.summary, "1 file extracted")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("Papers/Sub/a.txt"), encoding: .utf8), "a")
        model.extraction?.dismiss()
    }

    // MARK: Archives

    func testMakingAndUnpackingAnArchiveSayHowFarTheyAre() throws {
        let root = try folder(), source = root.appendingPathComponent("Papers")
        _ = try papers(in: root)
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("made." + format.pathExtension)
            var said: [AOMJobProgress] = []
            try AOMArchive.create([source], format: format, to: archive, report: { said.append($0) })
            XCTAssertEqual(said.first?.text, "Reading 1 item…", format.title)
            XCTAssertEqual(said.last?.text.hasPrefix("Packing 4 of 4 items"), true, format.title)
            var parts = said.compactMap(\.part)
            XCTAssertEqual(parts, parts.sorted(), format.title)
            XCTAssertGreaterThan(Set(parts).count, 4, "\(format.title): also inside a big file")

            said = []
            let result = AOMArchive.unpack(archive, to: try folder(), expecting: 2, report: { said.append($0) })
            XCTAssertNil(result.problem, format.title)
            XCTAssertEqual(result.written.count, 2, format.title)
            XCTAssertEqual(said.last?.text, "Extracting 2 of 2 files", format.title)
            parts = said.compactMap(\.part)
            XCTAssertEqual(parts, parts.sorted(), format.title)
            XCTAssertGreaterThan(parts.last ?? 0, 0, format.title)
            XCTAssertLessThanOrEqual(parts.last ?? 2, 1, format.title)
        }
    }

    func testAnUnpackingThatEndsEarlySaysWhatItWrote() throws {
        let root = try folder(), out = try folder()
        let files = try (0..<4).map { index in
            let file = root.appendingPathComponent("\(index).txt")
            try Data("\(index)".utf8).write(to: file)
            return file
        }
        let archive = root.appendingPathComponent("all.zip")
        try AOMArchive.create(files, format: .zip, to: archive)
        var isStopped = false
        let result = AOMArchive.unpack(archive, to: out, isCancelled: { isStopped }, report: { isStopped = $0.done == 3 })
        XCTAssertEqual(result.problem, .cancelled)
        XCTAssertEqual(result.written.map(\.lastPathComponent), ["0.txt", "1.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).sorted(), ["0.txt", "1.txt"], "no half file")
        XCTAssertEqual(AOMArchive.unpack(root.appendingPathComponent("0.txt"), to: out).written, [])
    }

    @MainActor
    func testArchivesWorkIsATask() async throws {
        let root = try folder(), out = try folder()
        _ = try papers(in: root)
        let locked = root.appendingPathComponent("locked.zip")
        let model = ArchiveToolModel()
        model.create([root.appendingPathComponent("Papers")], as: .zip, password: "pw", at: AOMFileSlot(locked))
        XCTAssertEqual(model.job?.title, "Make locked.zip")
        try await wait { !model.busy }
        XCTAssertEqual(model.job?.state.end?.summary.hasPrefix("Made locked.zip, "), true)
        XCTAssertEqual(model.job?.onShow?.title, "Show in Finder")

        model.open(locked)
        XCTAssertNil(model.job, "another matter")
        try await wait { !model.busy }
        XCTAssertNil(model.message, "how many files is over the list")
        model.extract(locked, only: nil, into: out)
        let job = try XCTUnwrap(model.job)
        XCTAssertEqual(job.title, "Extract locked.zip")
        try await wait { !model.busy }
        XCTAssertEqual(job.state.end?.kind, .failed)
        XCTAssertTrue(model.needsPassword)
        // The password typed since is the one it is tried again with.
        model.password = "pw"
        job.retry()
        try await wait { !model.busy }
        XCTAssertEqual(model.job?.state.end?.summary, "2 files extracted")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("Papers/Sub/a.txt"), encoding: .utf8), "a")
        model.extract(locked, only: ["Papers/Sub/a.txt"], into: try folder())
        XCTAssertEqual(model.job?.title, "Extract 1 Item from locked.zip")
        try await wait { !model.busy }
        XCTAssertEqual(model.job?.state.end?.summary, "1 file extracted")
        model.job?.dismiss()
    }

    // MARK: Convert Media

    @MainActor
    func testConvertingIsATask() async throws {
        let root = try folder(), model = MediaConvertModel()
        model.add(try ["a.png", "b.png", "c.png"].map { name in
            let file = root.appendingPathComponent(name)
            try Data(count: 2_000_000).write(to: file)
            return file
        })
        model.convert = { source, _, progress in
            progress(0.5)
            if source.lastPathComponent == "b.png" { throw CocoaError(.fileReadCorruptFile) }
            let output = source.deletingPathExtension().appendingPathExtension("webp")
            try Data(count: 1_000).write(to: output)
            return output
        }
        model.start()
        let job = try XCTUnwrap(model.conversion)
        XCTAssertEqual(job.title, "Convert 3 Files")
        try await wait { !model.running }
        XCTAssertEqual(job.state.end?.summary, "2 of 3 files converted, \(AOMJobUnit.bytes.count(3_998_000)) saved")
        XCTAssertEqual(job.state.end?.failures.map(\.item), ["b.png"])
        XCTAssertEqual(job.onShow?.title, "Show in Finder")
        // Stop is heard inside a file, and that file waits again.
        model.convert = { _, _, _ in
            try await Task.sleep(nanoseconds: 60_000_000_000)
            throw CocoaError(.fileNoSuchFile)
        }
        job.retry()
        XCTAssertEqual(model.conversion?.title, "Convert 1 File")
        model.conversion?.stop()
        try await wait { !model.running }
        XCTAssertEqual(model.conversion?.state.end, AOMJobEnd(.stopped, "Stopped before anything was converted"))
        XCTAssertEqual(MediaConvertModel.runIDs(model.jobs, retryFailed: false).count, 1)
        model.clear()
        XCTAssertNil(model.conversion)
    }

    // MARK: Two panes

    /// Two folders with files in them, each holding its own name and the folder's.
    private func panes(_ left: [String], _ right: [String]) throws -> (from: URL, to: URL) {
        let root = try folder(), from = root.appendingPathComponent("From", isDirectory: true), to = root.appendingPathComponent("Desktop", isDirectory: true)
        for (side, names) in [(from, left), (to, right)] {
            try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true)
            for name in names { try Data("\(side.lastPathComponent) \(name)".utf8).write(to: side.appendingPathComponent(name)) }
        }
        return (from, to)
    }

    private func names(in folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }
    private func text(_ folder: URL, _ name: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }

    /// The Trash is a folder of the test.
    @MainActor
    private func transfers() throws -> (queue: FilesTransferQueue, trash: URL) {
        let trash = try folder()
        return (FilesTransferQueue { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) }, trash)
    }

    @MainActor
    func testADropAsksInItsRowAndKeepsNothingElseWaiting() async throws {
        let (from, to) = try panes(["a.txt", "b.txt", "c.txt"], ["a.txt"]), (queue, trash) = try transfers()
        queue.add(["a.txt", "b.txt"].map(from.appendingPathComponent), to: to, move: false)
        let asking = try XCTUnwrap(queue.tasks.first)
        XCTAssertEqual(asking.title, "Copy 2 Items to Desktop")
        try await wait { asking.state.question != nil }
        XCTAssertEqual(asking.state.question, FilesDualPanePlan.question(["a.txt"], in: to))
        XCTAssertEqual(asking.state.question?.text, "“a.txt” is already in Desktop.")
        XCTAssertEqual(asking.state.question?.choices.map(\.title), ["Replace", "Keep Both", "Skip"])
        XCTAssertEqual(FilesDualPanePlan.question(["a", "b", "c"], in: to).text, "“a” and 2 more are already in Desktop.")

        queue.add([from.appendingPathComponent("c.txt")], to: to, move: true)
        let other = try XCTUnwrap(queue.tasks.last)
        try await wait { other.state.isEnded }
        XCTAssertEqual(other.title, "Move 1 Item to Desktop")
        XCTAssertEqual(other.state.end, AOMJobEnd(.done, "1 item moved"))
        XCTAssertNotNil(asking.state.question, "the other went before it")
        XCTAssertEqual(try names(in: from), ["a.txt", "b.txt"])

        asking.answer("replace")
        try await wait { asking.state.isEnded }
        XCTAssertEqual(asking.state.end, AOMJobEnd(.done, "2 items copied"))
        XCTAssertEqual(asking.onShow?.title, "Show in Finder")
        XCTAssertEqual(try text(to, "a.txt"), "From a.txt")
        XCTAssertEqual(try text(trash, "a.txt"), "Desktop a.txt")
        XCTAssertEqual(try names(in: to), ["a.txt", "b.txt", "c.txt"], "nothing half-way is left")

        // What ended well makes room for the next one.
        queue.add([from.appendingPathComponent("b.txt")], to: to, move: false)
        XCTAssertEqual(queue.tasks.count, 1)
        let last = queue.tasks[0]
        try await wait { last.state.question != nil }
        last.stop()
        XCTAssertEqual(last.state.end, AOMJobEnd(.stopped, "Stopped before anything was copied"))
    }

    @MainActor
    func testARetryTakesOnlyWhatFailedAndAsksAgain() async throws {
        let (from, to) = try panes(["a.txt"], ["a.txt", "late.txt"]), (queue, trash) = try transfers()
        queue.add(["a.txt", "late.txt"].map(from.appendingPathComponent), to: to, move: false)
        let first = try XCTUnwrap(queue.tasks.first)
        try await wait { first.state.question != nil }
        first.answer("replace")
        try await wait { first.state.isEnded }
        XCTAssertEqual(first.state.end?.summary, "1 of 2 items copied")
        XCTAssertEqual(first.state.end?.failures.map(\.item), ["late.txt"])
        XCTAssertEqual(try text(to, "late.txt"), "Desktop late.txt")

        try Data("From late.txt".utf8).write(to: from.appendingPathComponent("late.txt"))
        first.retry()
        XCTAssertEqual(queue.tasks.count, 1, "in the place of the one before")
        let again = queue.tasks[0]
        XCTAssertEqual(again.title, "Copy 1 Item to Desktop")
        try await wait { again.state.question != nil }
        again.answer("keepBoth")
        try await wait { again.state.isEnded }
        XCTAssertEqual(again.state.end, AOMJobEnd(.done, "1 item copied"))
        XCTAssertEqual(try text(to, "late.txt"), "Desktop late.txt", "Replace was for the first try")
        XCTAssertEqual(try text(to, "late 2.txt"), "From late.txt")
        XCTAssertEqual(try names(in: trash), ["a.txt"])
        queue.close(again)
        XCTAssertTrue(queue.tasks.isEmpty)
    }

    func testAStopInsideAFolderLeavesNothingHalfWay() throws {
        let (from, to) = try panes([], [])
        let big = from.appendingPathComponent("Big", isDirectory: true)
        try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true)
        for index in 0..<6 { try Data(count: 1 << 20).write(to: big.appendingPathComponent("\(index).bin")) }
        let items = FilesTransferQueue.batch([big], to: to, move: false, choice: nil)
        var isStopped = false, said: [AOMJobProgress] = []
        let stopped = FilesTransferQueue.run(items, isCancelled: { isStopped }) {
            said.append($0)
            isStopped = ($0.part ?? 0) > 0.3
        }
        XCTAssertTrue(stopped.isStopped)
        XCTAssertEqual(stopped.made, [])
        XCTAssertEqual(stopped.end(of: 1, "copied"), AOMJobEnd(.stopped, "Stopped before anything was copied"))
        XCTAssertEqual(try names(in: to), [])
        XCTAssertEqual(said.first?.text, "Reading…")
        XCTAssertEqual(said.last?.text, "Copying 1 of 1 item")
        XCTAssertLessThan(try XCTUnwrap(said.last?.part), 0.9)

        let whole = FilesTransferQueue.run(items)
        XCTAssertEqual(whole.made.map(\.lastPathComponent), ["Big"])
        XCTAssertEqual(try names(in: to), ["Big"])
        XCTAssertEqual(try names(in: to.appendingPathComponent("Big")).count, 6)
    }

    func testAMoveToAnotherDiskKeepsWhatChangedMeanwhile() throws {
        let (from, to) = try panes([], ["Album"]), trash = try folder()
        let album = from.appendingPathComponent("Album", isDirectory: true)
        try FileManager.default.createDirectory(at: album.appendingPathComponent("사진"), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: album.appendingPathComponent("사진/1.txt"))
        /// Only what is beside its place already can be renamed.
        let elsewhere: (URL, URL) throws -> Bool = {
            guard $0.deletingLastPathComponent().path == $1.deletingLastPathComponent().path else { return false }
            return try AOMFileCopy.rename($0, to: $1)
        }

        let both = try XCTUnwrap(FilesTransferQueue.batch([album], to: to, move: true, choice: .keepBoth).first)
        let kept = FilesTransferQueue.transfer(both, copied: { _ in
            try? Data("two".utf8).write(to: album.appendingPathComponent("사진/2.txt"))
        }, rename: elsewhere)
        guard case .failed(let reason) = kept.outcome else { return XCTFail("\(kept.outcome)") }
        XCTAssertTrue(reason.contains("the original was kept"), reason)
        XCTAssertEqual(kept.made?.lastPathComponent, "Album 2")
        XCTAssertEqual(try names(in: album.appendingPathComponent("사진")), ["1.txt", "2.txt"])

        let reviewed = ["Album": try XCTUnwrap(FileTools.anyIdentity(to.appendingPathComponent("Album")))]
        let over = try XCTUnwrap(FilesTransferQueue.batch([album], to: to, move: true, choice: .replace, reviewed: reviewed).first)
        let moved = FilesTransferQueue.transfer(over, rename: elsewhere) {
            try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent))
        }
        XCTAssertEqual(moved.outcome, .done)
        XCTAssertEqual(try names(in: to.appendingPathComponent("Album/사진")), ["1.txt", "2.txt"])
        XCTAssertEqual(try text(trash, "Album"), "Desktop Album")
        XCTAssertEqual(try names(in: from), [], "the original went once its copy was there")
        XCTAssertEqual(try names(in: to), ["Album", "Album 2"])
    }

    func testALongKoreanNameHasRoomWhileItIsCopied() throws {
        let name = String(repeating: "가", count: 80) + ".txt"
        let (from, to) = try panes([name], [])
        XCTAssertLessThanOrEqual(FilesTransferQueue.stagingURL(for: to.appendingPathComponent(name)).lastPathComponent.utf8.count, 255)
        let item = try XCTUnwrap(FilesTransferQueue.batch([from.appendingPathComponent(name)], to: to, move: false, choice: nil).first)
        XCTAssertEqual(FilesTransferQueue.perform(item), .done)
        XCTAssertEqual(try names(in: to).map(\.precomposedStringWithCanonicalMapping), [name])
    }
}

extension AOM93FilesTests {
    func testMoveKeepsSourceIfPublishedCopyDisappears() throws {
        let (from, to) = try panes(["Report"], [])
        let file = from.appendingPathComponent("Report")
        let original = try Data(contentsOf: file)
        let job = try XCTUnwrap(FilesTransferQueue.batch([file], to: to, move: true, choice: nil).first)
        let result = FilesTransferQueue.transfer(job, rename: { staged, final in
            if staged == file { return false }
            try FileManager.default.moveItem(at: staged, to: final)
            try FileManager.default.removeItem(at: final)
            return true
        })
        guard case .failed = result.outcome else { return XCTFail("Missing destination") }
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testStopBeforeRenameKeepsSource() throws {
        let (from, to) = try panes(["Report"], [])
        let file = from.appendingPathComponent("Report")
        let job = try XCTUnwrap(FilesTransferQueue.batch([file], to: to, move: true, choice: nil).first)
        XCTAssertEqual(FilesTransferQueue.transfer(job, isCancelled: { true }).outcome, .stopped)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

extension AOM93FilesTests {
    /// 9.20: a network disk may number the file anew when it gets its name.
    func testACopyIsKnownWhereARenameChangesItsNumber() {
        let before = AOMFileSlot.Stamp(device: 1, file: 10, size: 5, seconds: 100, nanoseconds: 7)
        XCTAssertTrue(AOMFileSlot.Stamp(device: 1, file: 11, size: 5, seconds: 100, nanoseconds: 7).isCopy(before))
        XCTAssertTrue(AOMFileSlot.Stamp(device: 1, file: 10, size: 5, seconds: 102, nanoseconds: 0).isCopy(before))
        XCTAssertFalse(AOMFileSlot.Stamp(device: 1, file: 11, size: 5, seconds: 102, nanoseconds: 0).isCopy(before))
        XCTAssertFalse(AOMFileSlot.Stamp(device: 1, file: 10, size: 4, seconds: 100, nanoseconds: 7).isCopy(before))
    }

    func testMoveKeepsFolderIfOnlyANestedPublishedFileIsLost() throws {
        let (from, to) = try panes([], [])
        let album = from.appendingPathComponent("Album", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: album.appendingPathComponent("사진"), withIntermediateDirectories: true)
        let child = "사진/note"
        try Data([7]).write(to: album.appendingPathComponent(child))
        let job = try XCTUnwrap(FilesTransferQueue.batch([album], to: to, move: true, choice: nil).first)
        let result = FilesTransferQueue.transfer(job, rename: { staged, final in
            if staged.path == album.path { return false }
            try fm.moveItem(at: staged, to: final)
            try fm.removeItem(at: final.appendingPathComponent(child))
            return true
        })
        guard case .failed = result.outcome else { return XCTFail("Missing child") }
        XCTAssertEqual(try Data(contentsOf: album.appendingPathComponent(child)), Data([7]))
    }
}

extension AOM93FilesTests {
    func testACopysTreeIsKnownByNamesAndSizesAndTheOriginalsByMore() throws {
        let (from, _) = try panes([], [])
        let album = from.appendingPathComponent("Album", isDirectory: true), fm = FileManager.default
        try fm.createDirectory(at: album.appendingPathComponent("사진"), withIntermediateDirectories: true)
        let note = album.appendingPathComponent("사진/note")
        try Data([7]).write(to: note)
        func tree(_ check: FolderCompare.TreeCheck) -> FolderCompare.TreeSignature? {
            FolderCompare.treeSignature(album, check: check, isCancelled: { false })
        }
        let original = try XCTUnwrap(tree(.original)), copy = try XCTUnwrap(tree(.copy))
        try fm.removeItem(at: note)
        try Data([8]).write(to: note)
        XCTAssertNotEqual(tree(.original), original)
        XCTAssertEqual(tree(.copy), copy)
        try Data([8, 9]).write(to: note)
        XCTAssertNotEqual(tree(.copy), copy)
    }
}
