import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4 (Repositories): what isn't committed or pushed, read without getting in
/// the way of another git.
final class AOM94RepositoriesTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = URL(fileURLWithPath: RepositoryWatcher.realPath(FileManager.default.temporaryDirectory.path), isDirectory: true)
            .appendingPathComponent("aom-repositories-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    @discardableResult
    private func git(_ arguments: [String], in folder: URL) throws -> String {
        let git = try XCTUnwrap(RepositoryFinder.git())
        let result = AOMProcessRunner.run(git, ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "init.defaultBranch=main",
                                                "-c", "commit.gpgsign=false",
                                                // git tidies up in the background after a commit, while the tests copy its folder.
                                                "-c", "maintenance.auto=false", "-c", "gc.auto=0"] + arguments, timeout: 20, currentDirectory: folder)
        XCTAssertTrue(result.succeeded, "\(arguments) \(result.stderrText)")
        return result.stdoutText
    }

    private func repository(_ name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? base).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try git(["init", "-q"], in: url)
        try Data("a\n".utf8).write(to: url.appendingPathComponent("a.txt"))
        try git(["add", "a.txt"], in: url)
        try git(["commit", "-qm", "one"], in: url)
        return url
    }

    func testWhatGitSaysIsRead() {
        let status = RepositoryStatus(porcelain: """
        # branch.oid 1234
        # branch.head feat/x
        # branch.upstream origin/feat/x
        # branch.ab +2 -1
        # stash 3
        1 .M N... 100644 100644 100644 a b src/a b.swift
        2 R. N... 100644 100644 100644 a b R100 new\told
        u UU N... 100644 100644 100644 100644 a b c conflict.txt
        ? new file.txt
        """)
        XCTAssertEqual(status.branch, "feat/x")
        XCTAssertEqual([status.ahead, status.behind, status.changed, status.untracked, status.conflicts, status.stashes], [2, 1, 2, 1, 1, 3])
        XCTAssertEqual(status.waiting.map(\.text), ["1 conflict to resolve", "3 files not committed", "2 commits not pushed"])
        XCTAssertEqual(status.notes, ["1 commit behind", "3 stashes"])
        XCTAssertNil(RepositoryStatus(porcelain: "# branch.oid (initial)\n# branch.head (detached)").branch)
    }

    func testABranchWithNowhereToGoDoesntWait() {
        var status = RepositoryStatus(porcelain: "# branch.oid 12\n# branch.head main")
        XCTAssertEqual(status.waiting, [])
        status.hasRemote = true
        XCTAssertEqual(status.waiting, [.noUpstream])
    }

    func testRealRepositories() async throws {
        let origin = try repository("origin")
        try git(["clone", "-q", origin.path, "copy"], in: base)
        let copy = base.appendingPathComponent("copy")
        let git = try XCTUnwrap(RepositoryFinder.git())
        var row = await RepositoriesModel.status(copy.path, git: git)
        XCTAssertEqual(row.status?.branch, "main")
        XCTAssertEqual(row.isWaiting, false, "\(row)")

        try Data("b\n".utf8).write(to: copy.appendingPathComponent("a.txt"))
        try self.git(["commit", "-qam", "two"], in: copy)
        try Data("c\n".utf8).write(to: copy.appendingPathComponent("a.txt"))
        try Data().write(to: copy.appendingPathComponent("new.txt"))
        row = await RepositoriesModel.status(copy.path, git: git)
        XCTAssertEqual(row.status?.waiting, [.changes(2), .unpushed(1)])

        // A worktree of it has its remote too, and no branch to push to yet.
        try self.git(["worktree", "add", "-q", "-b", "side", "../tree"], in: copy)
        row = await RepositoriesModel.status(base.appendingPathComponent("tree").path, git: git)
        XCTAssertEqual(row.status?.waiting, [.noUpstream])

        row = await RepositoriesModel.status(base.path, git: git)
        XCTAssertNil(row.status)
        XCTAssertTrue(row.problem?.contains("not a git repository") == true, row.problem ?? "nil")
    }

    /// It never waits for, nor holds up, another git at work.
    func testAnotherGitsLockIsLeftAlone() async throws {
        let url = try repository("busy")
        let lock = url.appendingPathComponent(".git/index.lock")
        try Data().write(to: lock)
        let row = await RepositoriesModel.status(url.path, git: try XCTUnwrap(RepositoryFinder.git()))
        XCTAssertNotNil(row.status)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lock.path))
    }

    func testThirtyAreReadWithinASecond() async throws {
        let first = try repository("r0")
        for index in 1..<30 { try FileManager.default.copyItem(at: first, to: base.appendingPathComponent("r\(index)")) }
        let paths = RepositoryFinder.repositories(in: base.path)
        XCTAssertEqual(paths.count, 30)
        let git = try XCTUnwrap(RepositoryFinder.git())
        _ = await RepositoriesModel.statuses(Array(paths.prefix(2)), git: git)
        let start = Date()
        let rows = await RepositoriesModel.statuses(paths, git: git)
        let time = Date().timeIntervalSince(start)
        XCTAssertEqual(rows.map(\.path), paths)
        XCTAssertTrue(rows.allSatisfy { $0.status?.branch == "main" })
        print("PROBE 30 repositories in \(time) s")
        XCTAssertLessThan(time, 1)
    }

    func testRepositoriesAreFoundInTheFoldersThatHoldThem() throws {
        let deep = base.appendingPathComponent("work/client/site")
        for path in ["work/client/site/.git", "work/client/site/lib/.git", "work/node_modules/x/.git", "work/a/b/c/d/.git", ".hidden/.git", "top/.git"] {
            try FileManager.default.createDirectory(at: base.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        let found = RepositoryFinder.repositories(in: base.path).map { $0.replacingOccurrences(of: base.path + "/", with: "") }
        XCTAssertEqual(found, ["top", "work/client/site"])
        XCTAssertEqual(RepositoryFinder.root(of: deep.appendingPathComponent("a/b").path, home: base.path), deep.path)
        XCTAssertNil(RepositoryFinder.root(of: base.appendingPathComponent("work").path, home: base.path))
    }

    func testAgentsFoldersComeFromTheirOwnLists() throws {
        XCTAssertEqual(AgentProjects.claude(Data(#"{"oauthAccount":{"x":1},"projects":{"/a/b":{},"/c":{},"odd":{}}}"#.utf8)), ["/a/b", "/c"])
        XCTAssertEqual(AgentProjects.claude(Data("no".utf8)), [])
        XCTAssertEqual(AgentProjects.sessionFolder("/Users/me/my_app.v2"), "-Users-me-my-app-v2")
        XCTAssertEqual(AgentProjects.codex("model = \"x\"\n[projects.\"/a/b\"]\ntrust_level = \"trusted\"\n[tools]"), ["/a/b"])

        try FileManager.default.createDirectory(at: base.appendingPathComponent(".claude/projects/-w-new"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: base.appendingPathComponent(".claude/projects/-w-old"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -40 * 86_400)],
                                              ofItemAtPath: base.appendingPathComponent(".claude/projects/-w-old").path)
        try Data(#"{"projects":{"/w/new":{},"/w/old":{},"/w/gone":{}}}"#.utf8).write(to: base.appendingPathComponent(".claude.json"))
        XCTAssertEqual(AgentProjects.folders(home: base), ["/w/new"])
    }

    func testAChangeBelongsToTheInnermostRepository() {
        let repositories = [("/r/a", "/x/a"), ("/r/a/sub", "/x/a/sub"), ("/r/ab", "/x/ab")].map { (real: $0.0, asked: $0.1) }
        XCTAssertEqual(RepositoryWatcher.hits(["/r/a/src/", "/r/a/sub/x"], in: repositories), ["/x/a", "/x/a/sub"])
        XCTAssertEqual(RepositoryWatcher.hits(["/r/ab/.git"], in: repositories), ["/x/ab"])
        XCTAssertEqual(RepositoryWatcher.hits(["/r/a/.git/objects/12", "/r/a/node_modules/x/y", "/other"], in: repositories), [])
    }

    func testTheWatcherTellsOfAChange() async throws {
        let url = try repository("watched")
        let watcher = RepositoryWatcher()
        let told = expectation(description: "told")
        told.assertForOverFulfill = false
        watcher.onChange = { if $0.contains(url.path) { told.fulfill() } }
        watcher.watch([url.path])
        try await Task.sleep(for: .milliseconds(300))
        try Data("x".utf8).write(to: url.appendingPathComponent("b.txt"))
        await fulfillment(of: [told], timeout: 10)
        watcher.stop()
        XCTAssertEqual(watcher.paths, [])
    }

    @MainActor func testTheListAndWhatIsLeftOutOfIt() throws {
        let suite = "aom-repositories-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func row(_ name: String, _ text: String) -> RepositoriesModel.Row { .init(path: "/r/" + name, status: RepositoryStatus(porcelain: text)) }
        let model = RepositoriesModel(defaults: defaults)
        model.take([row("b", ""), row("pushed", "# branch.ab +1 -0"), row("a", ""), row("changed", "? x")])
        XCTAssertEqual(model.waiting.map(\.name), ["changed", "pushed"])
        XCTAssertEqual(model.others.map(\.name), ["a", "b"])
        model.hide(model.waiting[0])
        XCTAssertEqual(model.hidden, ["/r/changed"])
        model.add([URL(fileURLWithPath: "/r")])
        XCTAssertEqual(model.hidden, [])
        XCTAssertEqual(model.folders, ["/r"])
        model.removeFolder("/r")
        XCTAssertEqual(RepositoriesModel(defaults: defaults).folders, [])
        XCTAssertEqual(RepositoriesModel.noted("/x", in: ["/a", "/x"]), ["/x", "/a"])
    }
}
