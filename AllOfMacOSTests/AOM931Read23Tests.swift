import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 23: the file tools, folders on a server and their sync, and
/// what is kept of each.
final class AOM931Read23Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("aom-read23-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: What a server says

    /// A challenge that is cancelled ends the request as "cancelled".
    func testAServerThatWantsASignInGetsNoneAndIsHeard() {
        XCTAssertEqual(RemoteHTTPPolicy.answer(to: NSURLAuthenticationMethodServerTrust), .performDefaultHandling)
        for method in [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM,
                       NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodClientCertificate] {
            XCTAssertEqual(RemoteHTTPPolicy.answer(to: method), .rejectProtectionSpace, method)
        }
    }

    func testAServersPageIsNotItsReason() {
        func said(_ text: String) -> String { WebDAVParser.errorMessage(Data(text.utf8)) }
        XCTAssertEqual(said("<html><head><title>502 Bad Gateway</title></head><body>nginx</body></html>"), "")
        XCTAssertEqual(said("""
        <?xml version="1.0" encoding="utf-8"?>
        <d:error xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns"><s:exception>Sabre\\DAV\\Exception</s:exception>
          <s:message>The quota
            is reached.</s:message></d:error>
        """), "The quota is reached")
        XCTAssertEqual(said("Out of space\r\n"), "Out of space")
        XCTAssertEqual(said(""), "")
        XCTAssertEqual(said(String(repeating: "a", count: 5_000)).count, 200)
    }

    // MARK: A folder on a server

    /// S3 says "deleted" to any key, so what a folder holds is looked at first.
    func testAnS3PageGivesTheObjectsThatStandForFoldersToo() {
        func page(_ keys: [String], encoded: Bool = false) -> Data {
            let contents = keys.map { "<Contents><Key>\($0)</Key><Size>0</Size></Contents>" }.joined()
            return Data(("<ListBucketResult>" + (encoded ? "<EncodingType>url</EncodingType>" : "") + contents
                + "<IsTruncated>false</IsTruncated></ListBucketResult>").utf8)
        }
        XCTAssertEqual(S3ListParser.keys(page(["photos/", "photos/sub/"])), ["photos/", "photos/sub/"])
        XCTAssertTrue(S3ListParser.listing(page(["photos/", "photos/sub/"])).listing.items.isEmpty, "a list of files shows neither")
        XCTAssertEqual(S3ListParser.keys(page(["my%20photos/"], encoded: true)), ["my photos/"])
        XCTAssertEqual(S3ListParser.keys(page([])), [])
        XCTAssertNil(S3ListParser.keys(Data("<html/>".utf8)))
    }

    func testSFTPSaysThatAFolderIsNotEmpty() {
        for reason in ["remote rmdir \"/a\": Failure", "Couldn't remove directory: Failure", "remote rmdir \"/a\": Directory not empty"] {
            XCTAssertTrue(SFTPClient.isFull(reason), reason)
        }
        XCTAssertFalse(SFTPClient.isFull("remote rmdir \"/not empty\": No such file or directory"))
        XCTAssertFalse(SFTPClient.isFull("The server doesn't allow this here."))
    }

    /// macOS's own sftp and its server, without a network between them.
    func testSFTPDeletesAnEmptyFolderAndNoOther() async throws {
        let program = "/usr/libexec/sftp-server"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program))
        var client = SFTPClient(destination: "local", port: 0)
        client.program = program
        let photos = try folder().appendingPathComponent("My Photos", isDirectory: true), file = photos.appendingPathComponent("1.jpg")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: file)
        do {
            try await client.deleteFolder(photos.path)
            XCTFail("It holds a file.")
        } catch RemoteError.folderNotEmpty {} catch { XCTFail("\(error)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try await client.delete(file.path)
        try await client.deleteFolder(photos.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photos.path))
    }

    // MARK: Sync

    /// A server dates a file by its upload, so an edit in the minute after it
    /// has the server's size and nearly its time.
    func testAnEditRightAfterASyncIsSynced() {
        func entry(_ time: TimeInterval, size: Int64 = 10) -> FileSyncPlanner.Entry {
            .init(size: size, modified: Date(timeIntervalSince1970: 1_700_000_000 + time))
        }
        let base = ["a": FileSyncPlanner.Baseline(local: entry(0), remote: entry(20))]
        func plan(_ local: FileSyncPlanner.Entry, _ remote: FileSyncPlanner.Entry, _ baseline: [String: FileSyncPlanner.Baseline],
                  _ direction: FileSyncPlanner.Direction) -> FileSyncPlanner.Plan {
            FileSyncPlanner.plan(local: ["a": local], remote: ["a": remote], baseline: baseline, direction: direction, policy: .newer)
        }
        for direction in FileSyncPlanner.Direction.allCases {
            XCTAssertEqual(plan(entry(0), entry(20), base, direction).unchanged, 1)
            XCTAssertEqual(plan(entry(45), entry(20), base, direction).operations,
                           [direction == .download ? .download("a") : .upload("a")], "edited here")
            XCTAssertEqual(plan(entry(0), entry(50), base, direction).operations,
                           [direction == .upload ? .upload("a") : .download("a")], "edited there")
            XCTAssertEqual(plan(entry(45), entry(45), base, direction).unchanged, 1, "made the same by hand")
            XCTAssertEqual(plan(entry(45), entry(20), [:], direction).unchanged, 1, "nothing is known of them")
        }
        // A server without dates proves no edit, and nothing goes over each time.
        let undated = FileSyncPlanner.Entry(size: 10)
        XCTAssertEqual(plan(entry(0), undated, ["a": .init(local: entry(0), remote: undated)], .upload).unchanged, 1)
    }

    /// "photos" is typed for "/photos".
    func testAConnectionOpensWhereItSays() throws {
        XCTAssertEqual(["", " ", "/", "photos", "/photos/2026 ", "photos/"].map(RemotePath.start),
                       ["/", "/", "/", "/photos", "/photos/2026", "/photos/"])
        var connection = RemoteConnection(name: "NAS", kind: .webdav, address: "https://nas.example.invalid", rootPath: "photos")
        connection.publicBaseURL = "https://cdn.example.com/p"
        let client = try RemoteClients.make(connection)
        for folder in [nil, "/photos", "/photos/2026"] {
            let target = try ShareUpload.target("a.png", connection: connection, folder: folder, client: client)
            XCTAssertTrue(target.path.hasPrefix((folder ?? "/photos") + "/"), target.path)
            XCTAssertEqual(target.link.absoluteString, "https://cdn.example.com/p" + String(target.path.dropFirst("/photos".count)))
        }
        XCTAssertThrowsError(try ShareUpload.target("a.png", connection: connection, folder: "/other", client: client))
    }

    @MainActor func testTheWindowOpensThere() {
        let connection = RemoteConnection(name: "NAS", kind: .webdav, address: "https://nas.example.invalid", rootPath: "photos")
        let model = RemoteFilesModel([connection]) { _ in throw RemoteError.badAddress }
        model.open(connection.id)
        XCTAssertEqual(model.path, "/photos")
        model.up()
        XCTAssertEqual(model.path, "/")
    }

    // MARK: Converting

    /// Surround sound with no word of which channel is which: only their order.
    func testMoreThanTwoChannelsHaveAPlace() {
        let layout = MediaConverter.channelLayout(of: nil, channels: 6)
        XCTAssertEqual(layout.count, 32)
        XCTAssertEqual(layout.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }, kAudioChannelLayoutTag_DiscreteInOrder | 6)
        XCTAssertTrue(layout.dropFirst(4).allSatisfy { $0 == 0 })
    }

    @MainActor func testAFileThatCannotBeConvertedIsNamed() {
        let model = MediaConvertModel()
        func url(_ name: String) -> URL { URL(fileURLWithPath: "/nowhere/" + name) }
        model.add([url("a.mov"), url("notes.txt")])
        XCTAssertEqual(model.jobs.map(\.source.lastPathComponent), ["a.mov"])
        XCTAssertEqual(MediaConvertModel.refusal(model.refused), "“notes.txt” isn't a video, sound or image")
        model.add([url("notes.txt"), url("b.zip")])
        XCTAssertEqual(MediaConvertModel.refusal(model.refused), "2 files aren't videos, sounds or images")
        model.add([url("b.mov")])
        XCTAssertNil(MediaConvertModel.refusal(model.refused), "what was said of the files before is over")
    }

    // MARK: Tools

    /// A save panel's answer that is one of the files being read.
    func testAToolKnowsItsOwnFiles() throws {
        let folder = try folder(), report = folder.appendingPathComponent("Report.pdf"), other = folder.appendingPathComponent("Other.pdf")
        for url in [report, other] { try Data(url.lastPathComponent.utf8).write(to: url) }
        // The same file by another name, as another spelling is where capitals don't count.
        let alias = folder.appendingPathComponent("Alias.pdf")
        try FileManager.default.linkItem(at: report, to: alias)
        XCTAssertTrue(FileToolsModel.isOne(of: [other, report], report))
        XCTAssertTrue(FileToolsModel.isOne(of: [report], folder.appendingPathComponent("./Report.pdf")))
        XCTAssertTrue(FileToolsModel.isOne(of: [report], alias))
        XCTAssertFalse(FileToolsModel.isOne(of: [report], other))
        XCTAssertFalse(FileToolsModel.isOne(of: [report], folder.appendingPathComponent("New.pdf")))
        XCTAssertEqual([0, 1, 2].map { FileToolsModel.counted($0, "page") }, ["0 pages", "1 page", "2 pages"])
    }

    @MainActor private func wait(_ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }

    @MainActor func testBatchRenameAndItsUndoRunAside() async throws {
        let folder = try folder(), old = folder.appendingPathComponent("a.txt"), new = folder.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: old)
        let model = FileToolsModel()
        model.applyRename(BatchRename.plan([old], find: "a", template: "b"))
        try await wait { model.toasts.actionTitle == "Undo" }
        XCTAssertEqual(model.toasts.message, "Renamed 1 file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.path))
        model.toasts.performAction()
        try await wait { model.toasts.message == "Names put back" }
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
        model.toasts.dismiss()
    }

    // MARK: Tags and workspaces

    func testAChosenTagThatIsGoneIsStillShown() {
        let counts = FinderTags.counts([["Work"], ["work", "Draft"]])
        XCTAssertEqual(FinderTags.missing(["WORK", "Paid"], among: counts), ["Paid"])
        XCTAssertEqual(FinderTags.missing(["Work"], among: []), ["Work"], "the folder's last tag went")
        XCTAssertEqual(FinderTags.missing([], among: counts), [])
    }

    /// Undo put the whole list from before back, over what was saved since.
    func testADeletedWorkspaceComesBackAmongTheNewOnes() {
        let list = ["A", "B", "C"].map { FilesWorkspace(name: $0, left: .init(path: "/"), right: .init(path: "/")) }
        let new = FilesWorkspace(name: "New", left: .init(path: "/"), right: .init(path: "/"))
        XCTAssertEqual(FilesWorkspaces.putBack(list[1], at: 1, in: [list[0], list[2]]).map(\.name), ["A", "B", "C"])
        XCTAssertEqual(FilesWorkspaces.putBack(list[2], at: 2, in: [new]).map(\.name), ["New", "C"])
        XCTAssertEqual(FilesWorkspaces.putBack(list[0], at: 0, in: list).count, 3, "once")
    }

    // MARK: Compare Folders

    @MainActor func testPicksSurviveAComparisonThatFails() async throws {
        let root = try folder(), left = root.appendingPathComponent("L"), right = root.appendingPathComponent("R")
        for side in [left, right] { try FileManager.default.createDirectory(at: side, withIntermediateDirectories: true) }
        for name in ["a", "b"] { try Data(name.utf8).write(to: left.appendingPathComponent(name)) }
        let model = FolderCompareModel()
        (model.left, model.right) = (left, right)
        model.compare()
        try await wait { !model.isBusy }
        XCTAssertEqual(model.picked, ["a", "b"])
        model.togglePicks(["a", "nothing of this name"])
        XCTAssertEqual(model.picked, ["b"])
        model.togglePicks(["a", "b"])
        XCTAssertEqual(model.picked, ["a", "b"], "all of them, while one isn't picked")
        model.togglePicks(["b"])
        try FileManager.default.removeItem(at: right)
        model.compare()
        try await wait { !model.isBusy }
        XCTAssertNotNil(model.problem)
        XCTAssertEqual(model.pickedItems.map(\.id), ["a"])
        // One that failed stays in the list of tasks; other tests count them.
        AOMJobs.shared.all.filter { $0.kind == .compare }.forEach { $0.dismiss() }
    }

    func testAnEmptyListOfDifferencesSaysWhatIsSo() {
        func text(_ filter: FolderCompareModel.Filter, _ direction: FolderCompare.Direction = .leftToRight, holdsItems: Bool = true) -> String {
            FolderCompareModel.emptyText(filter, direction, holdsItems: holdsItems)
        }
        XCTAssertEqual(text(.missing), "Nothing is missing on the right")
        XCTAssertEqual(text(.missing, .rightToLeft), "Nothing is missing on the left")
        XCTAssertTrue(text(.differences).hasPrefix("Nothing differs"))
        XCTAssertEqual(text(.missing, holdsItems: false), "Both folders are empty")
    }

    // MARK: Typing

    /// A name copied from Finder has its syllables in parts.
    func testSyllablesInPartsAreConvertedToo() {
        let parts = "안녕".decomposedStringWithCanonicalMapping
        XCTAssertEqual(parts.unicodeScalars.count, 6)
        XCTAssertEqual(HangulLayoutConverter.convert(parts), "dkssud")
        XCTAssertEqual(Array(HangulLayoutConverter.composed("cafe\u{301} dkssud").unicodeScalars).count, 12, "other text stays as it is")
    }

    // MARK: Compare PDFs

    func testAnotherPDFComesUpBesideThePageItIsLinkedTo() {
        var sync = PDFCompareSync()
        sync.arrive(.left, count: 10)
        sync.arrive(.right, count: 3)
        XCTAssertEqual(sync.pages, [.left: 0, .right: 0])
        sync.move(.left, to: 5)
        XCTAssertEqual(sync.pages[.right], 0, "it has no sixth page")
        sync.arrive(.right, count: 8)
        XCTAssertEqual(sync.pages[.right], 5)
        sync.arrive(.right, count: 2)
        XCTAssertEqual(sync.pages[.right], 0)
        XCTAssertNotNil(sync.missingPage(on: .right))
        sync.arrive(.right, count: nil)
        XCTAssertNil(sync.counts[.right])
        sync.linked = false
        sync.arrive(.right, count: 8)
        XCTAssertEqual(sync.pages, [.left: 5, .right: 0], "on their own, each begins at its first page")
    }
}
