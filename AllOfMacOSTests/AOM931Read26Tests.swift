import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, the line-by-line read of Folder Rules and the tasks: nothing is done
/// twice, lost, or taken back by half.
final class AOM931Read26Tests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        // Under its real name: /var is a link.
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("aom931-26-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func file(_ name: String, in folder: URL, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func rule(_ folder: FolderRuleFolder, _ actions: [FolderRuleAction], name: String = "probe") -> FolderRule {
        FolderRule(folderID: folder.id, name: "Probe", isEnabled: true, conditions: [.name(.contains, [name])], actions: actions,
                   runWithoutAsking: true)
    }

    private func environment(later: TimeInterval = 300) -> FolderRulesEnvironment {
        var environment = FolderRulesEnvironment.live
        environment.now = { Date().addingTimeInterval(later) }
        environment.trash = { _ in throw FolderRuleFailure("No Trash here.") }
        environment.open = { _, _ in false }
        environment.download = { _ in }
        return environment
    }

    private func pass(_ runner: FolderRulesRunner, _ folder: FolderRuleFolder, _ rules: [FolderRule]) -> FolderRulePassOutput {
        runner.pass(.init(config: FolderRulesConfig(isEnabled: true, folders: [folder], rules: rules), folderIDs: nil))
    }

    // MARK: A run that failed goes on where it stopped

    func testMoveThroughLinkIntoSourceLeavesNoPatternFolder() throws {
        let source = try folder("probe"), child = try folder("probe/child")
        let alias = root.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: child)
        var move = FolderRuleAction.move(to: alias.path)
        move.subfolderPattern = "unexpected"
        let executor = FolderRuleExecutor(environment: environment())
        XCTAssertThrowsError(try executor.perform(move, item: source,
            info: .init(url: source, isDirectory: true), counter: 1, interactive: false)) { error in
            XCTAssertTrue(error is FolderRuleFailure)
        }
        XCTAssertEqual(try names(in: child), [])
    }

    func testDeniedMoveResumesOnceFromSavedCopyAfterRestart() throws {
        let inbox = try folder("Inbox"), copies = try folder("Copies"), away = try folder("Away")
        let watched = FolderRuleFolder(path: inbox.path)
        let source = try file("probe.txt", in: inbox, "mine")
        let rule = rule(watched, [.init(kind: .copy, folderPath: copies.path), .move(to: away.path)])
        let first = FolderRulesRunner(environment: environment())
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: away.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: away.path) }
        XCTAssertEqual(pass(first, watched, [rule]).runs.map(\.outcome.failed), [true])
        XCTAssertEqual(try names(in: copies), ["probe.txt"])
        XCTAssertEqual(try names(in: away), [])
        let saved = try JSONEncoder().encode(first.memory)
        let resumed = FolderRulesRunner(environment: environment())
        resumed.adopt(try JSONDecoder().decode(FolderRuleMemory.self, from: saved))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: away.path)
        XCTAssertEqual(pass(resumed, watched, [rule]).runs.map(\.outcome.failed), [false])
        XCTAssertTrue(pass(resumed, watched, [rule]).runs.isEmpty)
        XCTAssertEqual(try names(in: copies), [])
        XCTAssertEqual(try names(in: away), ["probe.txt"])
        XCTAssertEqual(try Data(contentsOf: source), Data("mine".utf8))
        XCTAssertEqual(try Data(contentsOf: away.appendingPathComponent("probe.txt")), Data("mine".utf8))
    }

    func testRestartedUndoRejectsAReplacementAndKeepsBothOccupants() throws {
        let inbox = try folder("Inbox"), away = try folder("Away"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe.txt", in: inbox, "mine")
        let rule = rule(watched, [.move(to: away.path)])
        let runner = FolderRulesRunner(environment: environment())
        let steps = try XCTUnwrap(pass(runner, watched, [rule]).runs.first).outcome.steps
        let saved = try JSONEncoder().encode(steps)
        let parked = away.appendingPathComponent("parked")
        try FileManager.default.moveItem(at: away.appendingPathComponent("probe.txt"), to: parked)
        let replacement = try file("probe.txt", in: away, "replacement")
        let occupied = try file("probe.txt", in: inbox, "occupied")
        let resumed = FolderRulesRunner(environment: environment())
        let result = resumed.undo(try JSONDecoder().decode([FolderRuleStepRecord].self, from: saved), of: rule)
        XCTAssertNotNil(result.failure)
        XCTAssertEqual(try names(in: inbox), ["probe.txt"])
        XCTAssertEqual(try Data(contentsOf: parked), Data("mine".utf8))
        XCTAssertEqual(try Data(contentsOf: replacement), Data("replacement".utf8))
        XCTAssertEqual(try Data(contentsOf: occupied), Data("occupied".utf8))
    }

    func testAFileIsRenamedOnceThoughItsMoveFails() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path), drive = root.appendingPathComponent("Drive", isDirectory: true)
        try file("probe.txt", in: inbox)
        let rule = rule(watched, [.init(kind: .rename, pattern: "{name} done"), .move(to: drive.path)])
        let runner = FolderRulesRunner(environment: environment())
        XCTAssertEqual(pass(runner, watched, [rule]).runs.map(\.outcome.failed), [true])
        // As after AOM was opened again.
        runner.adopt(try JSONDecoder().decode(FolderRuleMemory.self, from: JSONEncoder().encode(runner.memory)))
        XCTAssertEqual(pass(runner, watched, [rule]).runs.map(\.outcome.failed), [true])
        XCTAssertEqual(try names(in: inbox), ["probe done.txt"])

        // The rule gives up after three tries; the drive comes back.
        _ = pass(runner, watched, [rule])
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
        XCTAssertTrue(pass(runner, watched, [rule]).runs.isEmpty)
        runner.tryAgain([rule.id])
        XCTAssertEqual(pass(runner, watched, [rule]).runs.map(\.outcome.failed), [false])
        XCTAssertEqual(try names(in: inbox), [])
        XCTAssertEqual(try names(in: drive), ["probe done.txt"])
    }

    func testRenamedCopyDoesNotFeedItsOwnRule() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe.txt", in: inbox)
        let rule = rule(watched, [.init(kind: .copy, folderPath: inbox.path),
                                  .init(kind: .rename, pattern: "{name} done")])
        let runner = FolderRulesRunner(environment: environment())
        XCTAssertEqual(pass(runner, watched, [rule]).runs.map(\.outcome.failed), [false])
        let made = try names(in: inbox)
        XCTAssertEqual(made.count, 2)
        XCTAssertTrue(pass(runner, watched, [rule]).runs.isEmpty)
        XCTAssertEqual(try names(in: inbox), made)
    }

    func testACopyIsMadeOnceAndAnEditedRuleBeginsAnew() throws {
        let inbox = try folder("Inbox"), copies = try folder("Copies"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe.txt", in: inbox)
        let missing = FolderRuleAction.move(to: root.appendingPathComponent("Missing").path)
        var rule = rule(watched, [.init(kind: .copy, folderPath: copies.path), missing])
        let runner = FolderRulesRunner(environment: environment())
        for _ in 0..<2 { XCTAssertEqual(pass(runner, watched, [rule]).runs.count, 1) }
        XCTAssertEqual(try names(in: copies), ["probe.txt"])
        rule.actions[0].subfolderPattern = "{kind}"
        XCTAssertEqual(pass(runner, watched, [rule]).runs.count, 1)
        XCTAssertEqual(try names(in: copies).count, 2, "its first step is another one now")
    }

    func testACounterMovesOnWithTheNameItGave() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe a.txt", in: inbox)
        try file("probe b.txt", in: inbox)
        let rule = rule(watched, [.init(kind: .rename, pattern: "probe {counter}"), .move(to: root.appendingPathComponent("Missing").path)])
        _ = pass(FolderRulesRunner(environment: environment()), watched, [rule])
        XCTAssertEqual(try names(in: inbox), ["probe 1.txt", "probe 2.txt"])
    }

    func testArchiveRaceKeepsBothTheSourceAndSomebodyElsesFile() throws {
        for status: Int32 in [0, 1] {
            let inbox = try folder("Inbox-\(status)"), watched = FolderRuleFolder(path: inbox.path)
            let source = try file("probe.txt", in: inbox, "original")
            let other = inbox.appendingPathComponent("probe.txt.zip")
            var environment = environment()
            environment.run = { request in
                FileManager.default.createFile(atPath: request.arguments.last ?? "", contents: Data("zip".utf8))
                try? Data("other".utf8).write(to: other)
                return .init(status: status, stdout: Data(), stderr: "")
            }
            environment.trash = { _ in XCTFail("The new archive wasn't published"); throw FolderRuleFailure("Unexpected Trash") }
            let runner = FolderRulesRunner(environment: environment)
            let output = pass(runner, watched, [rule(watched, [.init(kind: .compress)])])
            XCTAssertTrue(try XCTUnwrap(output.runs.first).outcome.failed)
            XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))
            XCTAssertEqual(try Data(contentsOf: other), Data("other".utf8))
            XCTAssertEqual(try names(in: inbox), ["probe.txt", "probe.txt.zip"])
        }
    }

    func testArchiveStopsWhenTheSourceChangesDuringDitto() throws {
        for extracting in [false, true] {
            let inbox = try folder("Work-\(extracting)"), watched = FolderRuleFolder(path: inbox.path)
            let source = try file(extracting ? "probe.zip" : "probe.txt", in: inbox)
            var environment = environment()
            environment.run = { request in
                let output = URL(fileURLWithPath: request.arguments.last!)
                let made = extracting ? output.appendingPathComponent("out.txt") : output
                try? Data("output".utf8).write(to: made)
                try? Data("replacement".utf8).write(to: source, options: .atomic)
                return .init(status: 0, stdout: Data(), stderr: "")
            }
            environment.trash = { _ in XCTFail("New source must stay"); throw FolderRuleFailure("Unexpected Trash") }
            let rule = rule(watched, [.init(kind: extracting ? .extract : .compress)])
            let output = pass(FolderRulesRunner(environment: environment), watched, [rule])
            XCTAssertTrue(try XCTUnwrap(output.runs.first).outcome.failed)
            XCTAssertEqual(try names(in: inbox), [source.lastPathComponent])
            XCTAssertEqual(try Data(contentsOf: source), Data("replacement".utf8))
        }
    }

    func testArchiveKeepsFolderWhenOnlyANestedFileChanges() throws {
        let source = try folder("probe")
        let child = try file("doc", in: folder("probe/inside"), "old")
        var environment = environment()
        environment.run = { request in
            try? Data("zip".utf8).write(to: URL(fileURLWithPath: request.arguments.last!))
            try? Data("updated".utf8).write(to: child)
            return .init(status: 0, stdout: Data(), stderr: "")
        }
        environment.trash = { _ in XCTFail("Edited folder must stay"); throw FolderRuleFailure("Unexpected Trash") }
        let executor = FolderRuleExecutor(environment: environment)
        XCTAssertThrowsError(try executor.perform(.init(kind: .compress), item: source,
            info: .init(url: source, isDirectory: true), counter: 1, interactive: false))
        XCTAssertEqual(try Data(contentsOf: child), Data("updated".utf8))
        XCTAssertEqual(try names(in: root), ["probe"])
    }

    func testAnArchiveIsMadeOnceWhereThereIsNoTrash() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe.txt", in: inbox)
        var environment = environment()
        environment.run = { request in
            FileManager.default.createFile(atPath: request.arguments.last ?? "", contents: Data("zip".utf8))
            return .init(status: 0, stdout: Data(), stderr: "")
        }
        let rule = rule(watched, [.init(kind: .compress)]), runner = FolderRulesRunner(environment: environment)
        let run = try XCTUnwrap(pass(runner, watched, [rule]).runs.first)
        XCTAssertFalse(run.outcome.failed)
        XCTAssertTrue(run.outcome.steps[0].summary.contains("couldn't go to the Trash"), run.outcome.steps[0].summary)
        XCTAssertNil(run.outcome.steps[0].undo)
        XCTAssertTrue(pass(runner, watched, [rule]).runs.isEmpty)
        XCTAssertEqual(try names(in: inbox), ["probe.txt", "probe.txt.zip"])
    }

    // MARK: Undo

    func testRenameThenMoveIsTakenBackWhole() throws {
        let inbox = try folder("Inbox"), away = try folder("Away"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe.txt", in: inbox, "mine")
        let rule = rule(watched, [.init(kind: .rename, pattern: "{name} done"), .move(to: away.path)])
        let runner = FolderRulesRunner(environment: environment())
        let steps = try XCTUnwrap(pass(runner, watched, [rule]).runs.first).outcome.steps
        // Another file took the name between the two steps.
        try file("probe done.txt", in: inbox, "other")
        runner.adopt(FolderRuleMemory())
        let result = runner.undo(steps, of: rule)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.steps.allSatisfy(\.undone))
        XCTAssertEqual(try String(contentsOf: inbox.appendingPathComponent("probe.txt"), encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: inbox.appendingPathComponent("probe done.txt"), encoding: .utf8), "other")
        // The rule leaves what came back alone, and only that.
        XCTAssertEqual(pass(runner, watched, [rule]).runs.map(\.fileName), ["probe done.txt"])
    }

    func testRenameAndUndoAvoidOccupiedHardLinkNames() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path)
        let original = try file("probe.txt", in: inbox, "mine")
        let occupied = inbox.appendingPathComponent("done.txt")
        try FileManager.default.linkItem(at: original, to: occupied)
        let rename = rule(watched, [.init(kind: .rename, pattern: "done")])
        let runner = FolderRulesRunner(environment: environment())
        let steps = try XCTUnwrap(pass(runner, watched, [rename]).runs.first).outcome.steps
        XCTAssertEqual(try names(in: inbox), ["done 2.txt", "done.txt"])
        try FileManager.default.linkItem(at: occupied, to: original)
        let result = runner.undo(steps)
        XCTAssertNil(result.failure)
        XCTAssertTrue(result.steps.allSatisfy(\.undone))
        XCTAssertEqual(try names(in: inbox), ["done.txt", "probe 2.txt", "probe.txt"])
        XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "mine")
    }

    // MARK: What is still being written

    func testAFolderSomethingIsCopiedIntoWaits() throws {
        let inbox = try folder("Inbox"), inner = try folder("Inbox/probe"), away = try folder("Away"), watched = FolderRuleFolder(path: inbox.path)
        let film = try file("film.mov", in: inner)
        func set(_ url: URL, ago: TimeInterval) throws {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-ago)], ofItemAtPath: url.path)
        }
        // The folder itself hasn't changed for an hour; its film is being written.
        try set(inner, ago: 3_600)
        let rule = rule(watched, [.move(to: away.path)]), runner = FolderRulesRunner(environment: environment(later: 0))
        try set(film, ago: 0)
        let first = pass(runner, watched, [rule])
        XCTAssertTrue(first.runs.isEmpty)
        XCTAssertEqual(first.rechecks[watched.id], FolderRulesRunner.fillingDelay)
        try set(film, ago: 60)
        XCTAssertEqual(pass(runner, watched, [rule]).runs.count, 1)
        XCTAssertEqual(try names(in: away), ["probe"])
    }

    func testPausedDownloadBlocksParentUntilItFinishesWithoutPolling() throws {
        let inbox = try folder("Inbox"), bundle = try folder("Inbox/probe"), away = try folder("Away")
        let partial = try file("자료📘.CRDOWNLOAD", in: bundle)
        let watched = FolderRuleFolder(path: inbox.path)
        let move = rule(watched, [.move(to: away.path)])
        let runner = FolderRulesRunner(environment: environment())
        let config = FolderRulesConfig(isEnabled: true, folders: [watched], rules: [move])
        let preview = runner.preview(move, config: config)
        XCTAssertTrue(preview.items.isEmpty)
        XCTAssertEqual(preview.inProgress, 1)
        let paused = pass(runner, watched, [move])
        XCTAssertTrue(paused.runs.isEmpty)
        XCTAssertNil(paused.rechecks[watched.id])
        try FileManager.default.moveItem(at: partial, to: bundle.appendingPathComponent("자료📘.pdf"))
        XCTAssertEqual(pass(runner, watched, [move]).runs.count, 1)
        XCTAssertEqual(try names(in: away), ["probe"])
    }

    func testAnOldLeftoverDoesNotHoldItsFolderForGood() throws {
        let inbox = try folder("Inbox"), project = try folder("Inbox/probe"), away = try folder("Away")
        let leftover = try file("cache.tmp", in: project)
        let old = Date().addingTimeInterval(-3 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: leftover.path)
        let watched = FolderRuleFolder(path: inbox.path)
        let runner = FolderRulesRunner(environment: environment())
        XCTAssertEqual(pass(runner, watched, [rule(watched, [.move(to: away.path)])]).runs.count, 1)
        XCTAssertEqual(try names(in: away), ["probe"])
    }

    func testRecursiveRuleCannotTakeContentsOfAnUnfinishedDownload() throws {
        let inbox = try folder("Inbox"), partial = try folder("Inbox/transfer.part"), away = try folder("Away")
        try file("probe.txt", in: partial)
        let watched = FolderRuleFolder(path: inbox.path)
        var move = rule(watched, [.move(to: away.path)])
        move.includeSubfolders = true
        let runner = FolderRulesRunner(environment: environment())
        XCTAssertTrue(pass(runner, watched, [move]).runs.isEmpty)
        XCTAssertEqual(try names(in: partial), ["probe.txt"])
        try FileManager.default.moveItem(at: partial, to: inbox.appendingPathComponent("complete"))
        XCTAssertEqual(pass(runner, watched, [move]).runs.count, 1)
        XCTAssertEqual(try names(in: away), ["probe.txt"])
    }

    // MARK: The list of handled files

    func testFailedCheckpointStopsLaterCopiesUntilMemoryIsSaved() throws {
        let inbox = try folder("Inbox"), copies = try folder("Copies"), watched = FolderRuleFolder(path: inbox.path)
        try file("probe A.txt", in: inbox)
        try file("probe B.txt", in: inbox)
        let rule = rule(watched, [.init(kind: .copy, folderPath: copies.path)])
        let blocked = try file("Store", in: root)
        let store = FolderRulesStore(directory: blocked)
        let runner = FolderRulesRunner(environment: environment())
        runner.keptAt = ProcessInfo.processInfo.systemUptime - FolderRulesRunner.keepsEvery
        runner.keep = { [unowned runner] in FolderRulesEngine.writeMemory(runner, store) }
        let first = pass(runner, watched, [rule])
        XCTAssertTrue(runner.isUnsaved)
        XCTAssertEqual(first.runs.count, 1)
        XCTAssertNotNil(first.rechecks[watched.id])
        XCTAssertEqual(try names(in: copies).count, 1)
        try FileManager.default.removeItem(at: blocked)
        XCTAssertNil(FolderRulesEngine.writeMemory(runner, store))
        let resumed = FolderRulesRunner(environment: environment(), memory: store.loadMemoryReport().memory)
        XCTAssertEqual(pass(resumed, watched, [rule]).runs.count, 1)
        XCTAssertEqual(try names(in: copies), ["probe A.txt", "probe B.txt"])
    }

    func testADamagedListIsKeptOnceAndNotWrittenOver() throws {
        let store = FolderRulesStore(directory: root), damaged = Data("not json".utf8)
        try damaged.write(to: store.stateURL)
        let first = store.loadMemoryReport(), second = store.loadMemoryReport()
        XCTAssertNotNil(first.problem)
        XCTAssertEqual(first.problem, second.problem)
        XCTAssertEqual(try names(in: root).filter { $0.hasPrefix("state.damaged") }.count, 1)

        // A run by hand meanwhile.
        let runner = FolderRulesRunner(environment: environment())
        runner.adopt(first.memory, isSaved: false, isPartial: true)
        let id = UUID()
        var byHand = FolderRuleMemory()
        byHand.markHandled("\(id)|1|1|1", signature: "s", now: Date())
        runner.complete(with: byHand, isSaved: false)
        runner.adopt(runner.memory, isSaved: false, isPartial: true)
        XCTAssertNil(FolderRulesEngine.writeMemory(runner, store))
        XCTAssertEqual(try Data(contentsOf: store.stateURL), damaged, "the rest of the list may still be read")

        // It can be read again: both count.
        var before = FolderRuleMemory()
        before.markHandled("\(id)|1|2|1", signature: "s", now: Date())
        runner.complete(with: before, isSaved: true)
        XCTAssertEqual(runner.memory.entries.count, 2)
        XCTAssertNil(FolderRulesEngine.writeMemory(runner, store))
        XCTAssertEqual(store.loadMemoryReport().memory.entries.count, 2)
    }

    func testDamagedRulesAreCopiedOnce() throws {
        let store = FolderRulesStore(directory: root)
        try Data(#"{"rules":["unreadable"]}"#.utf8).write(to: store.configURL)
        let copies = (0..<3).map { _ in store.loadConfig(defaults: { FolderRulesConfig() }).setAside?.lastPathComponent }
        XCTAssertNotNil(copies[0])
        XCTAssertEqual(Set(copies).count, 1)
        XCTAssertEqual(try names(in: root).filter { $0.hasPrefix("rules.damaged") }.count, 1)
    }

    /// The disk was full: what was handled is still known, and written later.
    @MainActor
    func testAListThatCouldNotBeWrittenIsNotForgotten() async throws {
        let inbox = try folder("Inbox"), copies = try folder("Copies"), watched = FolderRuleFolder(path: inbox.path)
        let probe = try file("probe.txt", in: inbox)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: probe.path)
        let place = try folder("Store"), store = FolderRulesStore(directory: place)
        try store.save(FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule(watched, [.init(kind: .copy, folderPath: copies.path)])]))
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        engine.gateIsOpen = { true }
        // A file where the folder was: nothing can be written into it.
        try FileManager.default.removeItem(atPath: place.path)
        try Data().write(to: URL(fileURLWithPath: place.path, isDirectory: false))
        engine.runNow()
        try await wait { engine.memoryProblem != nil }
        try FileManager.default.removeItem(atPath: place.path)
        engine.runNow()
        try await wait { engine.memoryProblem == nil && FileManager.default.fileExists(atPath: store.stateURL.path) }
        let runner = engine.runner, config = engine.config
        XCTAssertTrue(runner.queue.sync { runner.pass(.init(config: config, folderIDs: nil)) }.runs.isEmpty)
        XCTAssertEqual(try names(in: copies), ["probe.txt"])
    }

    /// Until `isDone`, 10 seconds at most.
    @MainActor private func wait(_ isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(10)
        while !isDone(), Date() < end { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(isDone())
    }

    // MARK: Questions

    func testAQuestionAboutAFileThatIsGoneIsWithdrawn() throws {
        let inbox = try folder("Inbox"), watched = FolderRuleFolder(path: inbox.path)
        let probe = try file("probe.txt", in: inbox)
        var asks = rule(watched, [.moveToTrash])
        asks.runWithoutAsking = false
        let config = FolderRulesConfig(isEnabled: true, folders: [watched], rules: [asks]), runner = FolderRulesRunner(environment: environment())
        let question = try XCTUnwrap(pass(runner, watched, [asks]).approvals.first)
        func look() -> FolderRulePassOutput {
            runner.pass(.init(config: config, folderIDs: nil, pending: [question.key], asked: [watched.id: [question.key: probe.path]]))
        }
        XCTAssertTrue(look().withdrawn.isEmpty)
        let renamed = inbox.appendingPathComponent("a probe.txt")
        try FileManager.default.moveItem(at: probe, to: renamed)
        let after = look()
        XCTAssertEqual(after.withdrawn, [question.key])
        XCTAssertEqual(after.approvals.map(\.info.name), ["a probe.txt"], "asked under its new name")
        runner.markSkipped([question], config: config)
        XCTAssertEqual(runner.pass(.init(config: config, folderIDs: nil, pending: [question.key])).withdrawn, [question.key], "handled meanwhile")
        try FileManager.default.removeItem(at: renamed)
        XCTAssertTrue(look().approvals.isEmpty)
    }

    func testAnAnswerSaysWhatChangedSinceTheQuestion() {
        XCTAssertEqual(FolderRulesEngine.selectedRunMessage(ran: 0, skipped: 1, failed: 0, since: "the question").text,
                       "Ran on 0 items · 1 changed since the question and was left alone.")
    }

    func testRunAllSaysWhatCameOfIt() {
        func said(ran: Int = 0, failed: Int = 0, waiting: Int = 0, isChanging: Bool = false) -> String {
            FolderRulesEngine.resultMessage(folders: 2, ran: ran, failed: failed, waiting: waiting, isChanging: isChanging).text
        }
        XCTAssertEqual(said(ran: 3, failed: 1), "Ran on 3 items · 1 failed.")
        XCTAssertEqual(said(waiting: 1), "Nothing ran. 1 action waits for your OK.")
        XCTAssertEqual(said(isChanging: true), "Nothing ran yet: something is still being written there.")
        XCTAssertEqual(said(), "Checked 2 folders. Nothing to do.")
    }

    // MARK: Names and conditions

    func testALongNameKeepsItsExtension() throws {
        let name = String(repeating: "영", count: 80) + ".pdf"
        let info = FolderRuleFileInfo(url: URL(fileURLWithPath: "/tmp/\(name)"))
        for pattern in ["{name} 청구서 {name}", "{name} 청구서 {name}.{ext}"] {
            let made = try XCTUnwrap(FolderRulePatterns.fileName(pattern, .init(info: info, now: Date())))
            XCTAssertTrue(made.hasSuffix(".pdf"), made)
            XCTAssertLessThanOrEqual(made.utf8.count, 250)
        }
        XCTAssertEqual(FolderRulePatterns.fileName("{name} 2", .init(info: FolderRuleFileInfo(url: URL(fileURLWithPath: "/tmp/a.PDF")), now: Date())), "a 2.PDF")
    }

    func testOneConditionCanSettleWhatAnotherCannotTell() {
        let picture = FolderRuleFileInfo(url: URL(fileURLWithPath: "/tmp/invoice.png"))
        var rule = FolderRule(folderID: UUID(), name: "R", match: .any,
                              conditions: [.init(attribute: .pdfText, values: ["invoice"]), .name(.contains, ["invoice"])], actions: [.moveToTrash])
        func answer() -> FolderRuleConditionCheck.Overall {
            FolderRuleConditionCheck.overall(rule, FolderRuleConditionCheck.checks(rule, picture, now: Date(), exists: { _ in true }))
        }
        XCTAssertEqual(answer(), .matches)
        XCTAssertTrue(FolderRuleMatcher.matches(rule, picture, now: Date()))
        rule.match = .all
        rule.conditions[1] = .name(.contains, ["receipt"])
        XCTAssertEqual(answer(), .doesNotMatch)
        rule.conditions[1] = .name(.contains, ["invoice"])
        guard case .cannotCheck = answer() else { return XCTFail("only the page could tell") }
    }

    // MARK: The page

    @MainActor
    func testEditsWaitWhileAnotherRuleIsChosen() throws {
        let watched = FolderRuleFolder(path: root.appendingPathComponent("gone").path)
        let first = rule(watched, [.moveToTrash]), second = rule(watched, [.moveToTrash], name: "other")
        let store = FolderRulesStore(directory: root)
        try store.save(FolderRulesConfig(folders: [watched], rules: [first, second]))
        let model = FolderRulesPageModel(engine: FolderRulesEngine(store: store, environment: environment(), publishesStatus: false))
        model.selection = .rule(first.id)
        model.edit { $0.name = "Edited" }
        model.selection = .rule(second.id)
        XCTAssertEqual(model.draft, second)
        XCTAssertFalse(model.hasUnappliedChanges)
        model.selection = .rule(first.id)
        XCTAssertEqual(model.draft?.name, "Edited")
        XCTAssertTrue(model.hasUnappliedChanges)
        XCTAssertEqual(model.selectedRule, first, "saved only by Apply Changes")
        model.revertChanges()
        model.selection = .rule(second.id)
        model.selection = .rule(first.id)
        XCTAssertEqual(model.draft, first)
    }

    @MainActor
    func testTheListOfAPageBehindIsMadeAgainWhenItComesBack() throws {
        let watched = FolderRuleFolder(path: root.appendingPathComponent("gone").path), only = rule(watched, [.moveToTrash])
        let store = FolderRulesStore(directory: root)
        try store.save(FolderRulesConfig(folders: [watched], rules: [only]))
        let model = FolderRulesPageModel(engine: FolderRulesEngine(store: store, environment: environment(), publishesStatus: false))
        model.selection = .rule(only.id)
        model.preview = FolderRulePreview(ruleID: only.id, folderState: .ok(items: 0), items: [], inProgress: 0, scanned: 0)
        model.rest()
        XCTAssertNotNil(model.preview, "for a short look at another page it stays")
        model.dropPreview()
        XCTAssertNil(model.preview)
        XCTAssertFalse(model.previewLoading)
        model.wake()
        XCTAssertTrue(model.previewLoading)
    }

    // MARK: Tasks

    func testATasksHintIsItsLineAndNotTheLastFile() {
        var state = AOMJobState(startedAt: 0, progress: AOMJobProgress("Copying", done: 1, total: 2, detail: "a.txt"))
        XCTAssertEqual(state.hint, "Copying 1 of 2 files\na.txt")
        state.phase = .ended(AOMJobEnd(.done, "2 files copied"))
        XCTAssertEqual(state.hint, "2 files copied")
    }
}
