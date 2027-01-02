import AppKit
import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.53.6 (Astra's review of 7.53.5): an approval runs only what it showed,
/// the launcher says when typing was lost, a capture whose file is gone is
/// not called saved, Replace prepares the new item before trashing the old
/// one, Erase History says "erased" once it is written, and Quick AI never
/// pastes an earlier turn's answer for a failed question.
@MainActor
final class AOM7536Tests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aom7536-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    // MARK: Folder Rules — the approval is pinned to what it showed

    private func rule(folder: FolderRuleFolder, actions: [FolderRuleAction], id: UUID = UUID()) -> FolderRule {
        FolderRule(id: id, folderID: folder.id, name: "Probe", isEnabled: true,
                   conditions: [FolderRuleCondition(attribute: .name, comparison: .contains, values: ["probe"])],
                   actions: actions)
    }

    func testSameBehaviourIgnoresNameAndSwitchesButNotSteps() {
        let folder = FolderRuleFolder(path: root.path)
        let base = rule(folder: folder, actions: [.moveToTrash])
        var renamed = base
        renamed.name = "Other"
        renamed.isEnabled = false
        renamed.runWithoutAsking = true
        XCTAssertTrue(base.sameBehaviour(as: renamed))
        var more = base
        more.actions.insert(FolderRuleAction(kind: .optimizeImage), at: 0)
        XCTAssertFalse(base.sameBehaviour(as: more), "a new step is a different approval")
        var wider = base
        wider.includeSubfolders = true
        XCTAssertFalse(base.sameBehaviour(as: wider))
    }

    func testTheCardListsEveryStepAndAsksForTheWholeRun() {
        let folder = FolderRuleFolder(path: root.path)
        let chained = rule(folder: folder, actions: [FolderRuleAction(kind: .optimizeImage), .moveToTrash])
        let info = FolderRuleFileInfo(url: root.appendingPathComponent("probe.png"))
        var approval = FolderRuleApproval(id: UUID(), ruleID: chained.id, ruleName: chained.name, folderName: "Probe",
                                          requests: [FolderRuleApprovalRequest(key: "k", ruleID: chained.id, folderID: folder.id, info: info)],
                                          created: Date(), verb: "", question: "")
        FolderRulesEngine.describe(&approval, rule: chained)
        XCTAssertEqual(approval.steps, "Optimize Image (original to the Trash) → Move to Trash")
        XCTAssertEqual(approval.verb, "Run 2 Steps")
        XCTAssertTrue(approval.question.contains("all 2 steps"), approval.question)
        XCTAssertEqual(approval.rule, chained)

        let single = rule(folder: folder, actions: [.addTags(["x"]), .moveToTrash])
        FolderRulesEngine.describe(&approval, rule: single)
        XCTAssertEqual(approval.verb, "Move to Trash")
        XCTAssertEqual(approval.steps, "Add Tags → Move to Trash", "steps that don't ask are listed too")
    }

    func testAnApprovalForAnEditedRuleRunsNothing() throws {
        let folder = FolderRuleFolder(path: root.path)
        let file = root.appendingPathComponent("probe.txt")
        try Data("probe".utf8).write(to: file)
        let asked = rule(folder: folder, actions: [.moveToTrash])
        var trashed: [URL] = []
        var environment = FolderRulesEnvironment.live
        environment.trash = { url in trashed.append(url); return url }
        let runner = FolderRulesRunner(environment: environment)
        let info = try XCTUnwrap(FolderRuleFileReader.read(file))
        let request = FolderRuleApprovalRequest(key: FolderRuleMemory.key(rule: asked.id, info), ruleID: asked.id,
                                                folderID: folder.id, info: info, rule: asked)

        var edited = asked
        edited.actions = [.addTags(["edited"]), .moveToTrash]
        let stale = runner.runApproved([request], config: FolderRulesConfig(isEnabled: true, folders: [folder], rules: [edited]))
        XCTAssertEqual(stale.skippedApproved, 1)
        XCTAssertTrue(stale.runs.isEmpty)
        XCTAssertTrue(trashed.isEmpty, "the edited rule's steps were never shown, so nothing runs")

        let same = runner.runApproved([request], config: FolderRulesConfig(isEnabled: true, folders: [folder], rules: [asked]))
        XCTAssertEqual(same.runs.count, 1)
        XCTAssertEqual(trashed.map(\.lastPathComponent), ["probe.txt"])
    }

    // MARK: Launcher — typing that never reached the search

    func testLateHoldSaysWhenTypingWasLost() {
        XCTAssertNil(LauncherKeyboardHandoff.lateHoldNotice(dropped: 0, editorLive: true))
        XCTAssertEqual(LauncherKeyboardHandoff.lateHoldNotice(dropped: 0, editorLive: false),
                       "The search field isn't taking keys yet. Click it to type.")
        XCTAssertTrue(LauncherKeyboardHandoff.lateHoldNotice(dropped: 3, editorLive: false)?.contains("3 keys") == true)
        XCTAssertTrue(LauncherKeyboardHandoff.lateHoldNotice(dropped: 1, editorLive: true)?.contains("The key you typed") == true)
        XCTAssertEqual(LauncherKeyboardHandoff.lateHoldTries, 30, "one more second at 30 checks a second")
    }

    // MARK: Capture — saved, missing, unsaved

    func testCaptureSavedCopyReadsTheFile() throws {
        XCTAssertEqual(CaptureHistoryEntry.savedCopy(nil, exists: { _ in true }), .unsaved)
        let file = root.appendingPathComponent("shot.png")
        try Data([0]).write(to: file)
        let real: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
        XCTAssertEqual(CaptureHistoryEntry.savedCopy(file, exists: real), .external)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(CaptureHistoryEntry.savedCopy(file, exists: real), .missing, "deleted in Finder: only history is left")
    }

    // MARK: Files — Replace prepares the new item first

    func testReplaceThatCannotPrepareTheNewItemLeavesTheOriginal() throws {
        let destinationFolder = root.appendingPathComponent("To", isDirectory: true)
        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let existing = destinationFolder.appendingPathComponent("report.txt")
        try Data("original".utf8).write(to: existing)
        let sourceFolder = root.appendingPathComponent("From", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        let source = sourceFolder.appendingPathComponent("report.txt")
        try Data("new".utf8).write(to: source)
        let reviewed = ["report.txt": try XCTUnwrap(FileTools.anyIdentity(existing))]
        let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: destinationFolder, move: false,
                                                         choice: .replace, reviewed: reviewed).first)

        // The copy can't be made (an unreadable source): the Trash is never asked.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: source.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: source.path) }
        let failed = FilesTransferQueue.perform(job) { _ in XCTFail("the original must not go to the Trash first") }
        guard case .failed = failed else { return XCTFail("expected a failure, got \(failed)") }
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "original")
        XCTAssertEqual(try leftovers(in: destinationFolder), ["report.txt"], "no staging copy is left behind")

        // Readable again: the new item is prepared, the old one trashed, then it takes the name.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: source.path)
        var trashedContents: [String] = []
        // The restored permissions change ctime. An actual Retry makes a
        // new reviewed snapshot rather than silently reusing the old one.
        let retry = try XCTUnwrap(FilesTransferQueue.batch([source], to: destinationFolder, move: false,
                                                           choice: .replace, reviewed: reviewed).first)
        let done = FilesTransferQueue.perform(retry) { url in
            trashedContents.append(try String(contentsOf: url, encoding: .utf8))
            try FileManager.default.removeItem(at: url)
        }
        XCTAssertEqual(done, .done)
        XCTAssertEqual(trashedContents, ["original"])
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "new")
        XCTAssertEqual(try leftovers(in: destinationFolder), ["report.txt"])
    }

    func testReplaceWhoseTrashFailsTakesThePreparedItemBack() throws {
        for move in [false, true] {
            let folder = root.appendingPathComponent("Case-\(move)", isDirectory: true)
            let to = folder.appendingPathComponent("To", isDirectory: true)
            let from = folder.appendingPathComponent("From", isDirectory: true)
            try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: from, withIntermediateDirectories: true)
            let existing = to.appendingPathComponent("a.txt")
            let source = from.appendingPathComponent("a.txt")
            try Data("original".utf8).write(to: existing)
            try Data("new".utf8).write(to: source)
            let job = try XCTUnwrap(FilesTransferQueue.batch([source], to: to, move: move, choice: .replace,
                                                             reviewed: ["a.txt": try XCTUnwrap(FileTools.anyIdentity(existing))]).first)
            let state = FilesTransferQueue.perform(job) { _ in throw CocoaError(.fileWriteNoPermission) }
            guard case .failed(let reason) = state else { return XCTFail("expected a failure") }
            XCTAssertTrue(reason.contains("Nothing was replaced"), reason)
            XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "original")
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), "new", move ? "a move goes back" : "the source is untouched")
            XCTAssertEqual(try leftovers(in: to), ["a.txt"])
        }
    }

    private func leftovers(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testAFailedTransferCanBeClosed() async throws {
        let queue = FilesTransferQueue()
        XCTAssertTrue(queue.tasks.isEmpty)
        let source = root.appendingPathComponent("gone.txt")
        queue.add([source], to: root.appendingPathComponent("Elsewhere", isDirectory: true), move: false)
        let task = try XCTUnwrap(queue.tasks.first)
        let ended = expectation(description: "Missing-file transfer reports its terminal state")
        let subscription = task.$state.filter { $0.isEnded }.prefix(1).sink { _ in ended.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [ended], timeout: 5)
        XCTAssertEqual(task.state.end?.failures.map(\.item), ["gone.txt"], "the missing source should fail")
        XCTAssertEqual(queue.tasks.count, 1)
        queue.close(task)
        XCTAssertTrue(queue.tasks.isEmpty)
        XCTAssertFalse(AOMJobs.shared.all.contains { $0 === task })
    }

    // MARK: Clipboard — "erased" once written

    func testEraseSaysErasedOnlyOnceWritten() async throws {
        let store = ClipboardStore()
        await store.ready()
        _ = try XCTUnwrap(store.createTextItem("Old"))
        let review = store.reviewHistoryErase()
        let saved = await store.eraseHistorySaving(ifUnchanged: review, waitingAtMost: 10)
        XCTAssertEqual(saved, .saved)
        XCTAssertTrue(store.entries.isEmpty)
        let again = await store.eraseHistorySaving(ifUnchanged: review)
        XCTAssertNil(again, "nothing left to erase")
        XCTAssertEqual(ClipboardEraseCopy.result(.saved), "History erased · pinned items kept")
        XCTAssertTrue(ClipboardEraseCopy.result(.notSavedYet).contains("not saved yet"))
    }

    // MARK: Quick AI — the latest question's own answer

    func testAFailedQuestionDoesNotOfferTheEarlierAnswer() {
        typealias Message = PaletteAIChat.Message
        let answered: [Message] = [Message(role: .user, text: "A"), Message(role: .assistant, text: "answer to A")]
        XCTAssertEqual(PaletteAIChat.latestTurnAnswer(answered), "answer to A")
        let failed = answered + [Message(role: .user, text: "B"), Message(role: .error, text: "Stopped.")]
        XCTAssertNil(PaletteAIChat.latestTurnAnswer(failed), "B was stopped: A's answer is not B's")
        let waiting = answered + [Message(role: .user, text: "B")]
        XCTAssertNil(PaletteAIChat.latestTurnAnswer(waiting))
        let empty = answered + [Message(role: .user, text: "B"), Message(role: .assistant, text: "")]
        XCTAssertNil(PaletteAIChat.latestTurnAnswer(empty))
        let both = answered + [Message(role: .user, text: "B"), Message(role: .assistant, text: "answer to B")]
        XCTAssertEqual(PaletteAIChat.latestTurnAnswer(both), "answer to B")
    }
}
