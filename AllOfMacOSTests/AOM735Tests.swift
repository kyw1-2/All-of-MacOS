import AppKit
import CryptoKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.35: the review of 7.34 (Codex, docs: AOM-7.35 종합 개선 명세서) — data kept
/// when a listing is partial (P0-01), a sync plan bound to what was previewed
/// (P0-02), a folder per meeting (P0-03), private clipboard items kept out of
/// Ask AI (P0-04), and the backup hash that reads to the end (P1-07).
final class AOM735Tests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("aom735-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Locked folders are opened again so they can be removed.
        if let enumerator = FileManager.default.enumerator(at: temporary, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
        try? FileManager.default.removeItem(at: temporary)
    }

    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    // MARK: P0-01 — a partial listing never removes anything

    func testAMirrorWithAnUnreadableSourceFolderMovesNothingToSafetyNet() throws {
        let source = temporary.appendingPathComponent("source"), destination = temporary.appendingPathComponent("backup")
        try write("a", source.appendingPathComponent("a.txt"))
        try write("b", source.appendingPathComponent("locked/b.txt"))
        try write("a", destination.appendingPathComponent("a.txt"))
        try write("b", destination.appendingPathComponent("locked/b.txt"))
        try write("old", destination.appendingPathComponent("extra.txt"))
        // The source's folder can't be read: its file is missing from the scan.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: source.appendingPathComponent("locked").path)
        let scan = BackupEngine.scanReport(source)
        try XCTSkipIf(scan.complete, "this runner can read a 000 folder (running as root)")
        let set = BackupSet(name: "t", source: source.path, destination: destination.path, mode: .mirror)
        let result = try BackupEngine.run(set)
        XCTAssertEqual(result.movedToSafetyNet, 0, "nothing moves while a side was read in part")
        XCTAssertGreaterThan(result.heldDeletions, 0)
        XCTAssertTrue(result.partial)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("locked/b.txt").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.appendingPathComponent("extra.txt").path))
        XCTAssertTrue(result.summary.contains("couldn't be read"))
    }

    func testRemovalsWaitForBothSidesAndPruningForACleanRun() {
        let entry = BackupEntry(size: 1, modified: Date(timeIntervalSince1970: 0))
        let source = BackupScan(entries: ["a": entry], unreadable: ["x: Permission denied"])
        let destination = BackupScan(entries: ["a": entry, "gone": entry])
        let held = BackupPlanner.plan(source: source, destination: destination, mode: .mirror)
        XCTAssertEqual(held.deletions, [])
        XCTAssertEqual(held.heldDeletions, 1)
        let whole = BackupPlanner.plan(source: BackupScan(entries: ["a": entry]), destination: destination, mode: .mirror)
        XCTAssertEqual(whole.deletions, ["gone"], "read in full, a removal is planned as before")
        XCTAssertTrue(BackupPlanner.mayPruneSafetyNet(after: BackupResult()))
        XCTAssertFalse(BackupPlanner.mayPruneSafetyNet(after: BackupResult(cancelled: true)))
        XCTAssertFalse(BackupPlanner.mayPruneSafetyNet(after: BackupResult(verifyFailures: ["a"])))
        XCTAssertFalse(BackupPlanner.mayPruneSafetyNet(after: BackupResult(unreadable: ["x"])))
    }

    private struct FolderTree: RemoteClient {
        /// Folder → items; every folder holds files only, except "/root".
        let tree: [String: [RemoteItem]]
        func list(_ path: String) async throws -> [RemoteItem] { tree[path] ?? [] }
        func download(_ path: String, to local: URL) async throws {}
        func upload(_ local: URL, to path: String) async throws {}
        func delete(_ path: String) async throws {}
        func makeFolder(_ path: String) async throws {}
    }

    func testARemoteListingThatHitsItsLimitSaysSo() async throws {
        func file(_ path: String) -> RemoteItem { RemoteItem(path: path, name: (path as NSString).lastPathComponent, isFolder: false, size: 1, modified: nil) }
        let tree: [String: [RemoteItem]] = [
            "/root": [RemoteItem(path: "/root/a", name: "a", isFolder: true, size: 0, modified: nil),
                      RemoteItem(path: "/root/b", name: "b", isFolder: true, size: 0, modified: nil)],
            "/root/a": [file("/root/a/1"), file("/root/a/2")],
            "/root/b": [file("/root/b/3"), file("/root/b/4")],
        ]
        let partial = try await FolderTree(tree: tree).listRecursively("/root", limit: 2)
        XCTAssertFalse(partial.complete)
        XCTAssertEqual(partial.items.count, 2)
        let whole = try await FolderTree(tree: tree).listRecursively("/root")
        XCTAssertTrue(whole.complete)
        XCTAssertEqual(whole.items.count, 4)
    }

    func testASyncPlanHoldsWhatAPartialSideIsMissing() {
        let file = FileSyncPlanner.Entry(size: 1, modified: Date(timeIntervalSince1970: 0))
        let both = FileSyncPlanner.Baseline(local: file, remote: file)
        // Download: local mirrors remote; a remote list cut short deletes nothing here.
        let down = FileSyncPlanner.plan(local: ["kept": file], remote: [:], direction: .download, policy: .newer, remoteComplete: false)
        XCTAssertEqual(down.deletions, 0)
        XCTAssertEqual(down.held, ["kept"])
        // Upload: a local scan read in part deletes nothing remotely.
        let up = FileSyncPlanner.plan(local: [:], remote: ["kept": file], direction: .upload, policy: .newer, localComplete: false)
        XCTAssertEqual(up.deletions, 0)
        // Two-way: a path missing from the partial side is neither removed nor copied.
        let two = FileSyncPlanner.plan(local: ["synced": file], remote: [:], baseline: ["synced": both],
                                       direction: .twoWay, policy: .newer, remoteComplete: false)
        XCTAssertTrue(two.operations.isEmpty)
        XCTAssertEqual(two.held, ["synced"])
        // Read in full, the same two-way case is the remote deletion it was.
        let whole = FileSyncPlanner.plan(local: ["synced": file], remote: [:], baseline: ["synced": both], direction: .twoWay, policy: .newer)
        XCTAssertEqual(whole.operations, [.deleteLocal("synced")])
    }

    // MARK: P0-02 — the baseline moves only for what synced

    func testTheBaselineKeepsFailedPathsAndIgnoresPartialReads() {
        let old = FileSyncPlanner.Entry(size: 1, modified: Date(timeIntervalSince1970: 0))
        let new = FileSyncPlanner.Entry(size: 2, modified: Date(timeIntervalSince1970: 100))
        let previous = ["a": FileSyncPlanner.Baseline(local: old, remote: old), "b": FileSyncPlanner.Baseline(local: old, remote: old)]
        let next = FileSyncPlanner.nextBaseline(old: previous, local: ["a": new, "b": new], remote: ["a": new, "b": old],
                                                failed: ["b"], complete: true)
        XCTAssertEqual(next["a"], FileSyncPlanner.Baseline(local: new, remote: new))
        XCTAssertEqual(next["b"], previous["b"], "a failed path is offered again next time")
        XCTAssertEqual(FileSyncPlanner.nextBaseline(old: previous, local: [:], remote: [:], failed: [], complete: false), previous)
    }

    @MainActor
    func testAPreviewIsForItsOwnFoldersAndOptions() {
        let connection = RemoteConnection(name: "A", kind: .webdav, address: "https://example.invalid")
        let a = RemoteFilesModel.SyncContext(connection: connection, remoteFolder: "/a", localFolder: temporary,
                                             direction: .twoWay, policy: .newer)
        var b = a
        b.remoteFolder = "/b"
        XCTAssertNotEqual(a, b)
        var direction = a
        direction.direction = .upload
        XCTAssertNotEqual(a, direction)
        var edited = a
        edited.connection.address = "https://other.invalid"
        XCTAssertNotEqual(a, edited, "an edited connection is another place")
    }

    // MARK: P0-03 — a folder per meeting

    func testTwoMeetingsInTheSameMinuteWithTheSameTitleGetTheirOwnFolders() throws {
        let name = MeetingRecorder.folderName(title: "Standup", at: Date(timeIntervalSince1970: 1_800_000_000))
        let first = try MeetingRecorder.reserveFolder(named: name, in: temporary)
        let second = try MeetingRecorder.reserveFolder(named: name, in: temporary)
        XCTAssertNotEqual(first.url, second.url)
        XCTAssertEqual(second.name, name + " 2")
        try write("one", first.url.appendingPathComponent("meeting.json"))
        try write("two", second.url.appendingPathComponent("meeting.json"))
        XCTAssertEqual(try String(contentsOf: first.url.appendingPathComponent("meeting.json"), encoding: .utf8), "one")
        XCTAssertEqual(MeetingRecorder.notSavedSentence(["the transcript (transcript.md)"]),
                       "Not saved: the transcript (transcript.md). The recordings are kept.")
    }

    // MARK: P0-04 — private clipboard items stay out of Ask AI

    @MainActor
    func testAskAIDoesNotAttachAClipMarkedPrivate() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("AOM735.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        ClipboardMCPSettings.copyPrivately("123456", seconds: 60, pasteboard: pasteboard)
        XCTAssertTrue(AOMPasteboardPrivacy.isMarkedPrivate(pasteboard))
        guard case .failure(let error) = AOMAIRecordScope.clipboardText(pasteboard) else {
            return XCTFail("a private clip was attached")
        }
        XCTAssertTrue(error.message.contains("private"))
        XCTAssertFalse(error.message.contains("123456"), "the reason never repeats the text")
        pasteboard.clearContents()
        pasteboard.setString("an ordinary note", forType: .string)
        XCTAssertEqual(try AOMAIRecordScope.clipboardText(pasteboard).get(), "an ordinary note")
    }

    // MARK: P1-07 — a read that fails part-way doesn't verify

    func testAHashThatCannotFinishReadingIsNoHash() {
        struct ReadFailure: Error {}
        var chunks = [Data("same prefix".utf8)]
        let failing = BackupEngine.sha256(reading: {
            if chunks.isEmpty { throw ReadFailure() }
            return chunks.removeFirst()
        })
        XCTAssertNil(failing)
        var whole = [Data("same prefix".utf8)]
        let complete = BackupEngine.sha256(reading: { whole.isEmpty ? nil : whole.removeFirst() })
        XCTAssertEqual(complete, SHA256.hash(data: Data("same prefix".utf8)))
        XCTAssertEqual(BackupEngine.sha256(reading: { nil }), SHA256.hash(data: Data()), "an empty file still verifies")
    }
}
