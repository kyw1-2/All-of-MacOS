import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ConnectedActivityTests: XCTestCase {
    func testRuleJobUndoesSelectedMoveAndRestoresActivityPath() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let source = root.appendingPathComponent("Inbox", isDirectory: true)
        let target = root.appendingPathComponent("Filed", isDirectory: true)
        let original = source.appendingPathComponent("invoice.txt")
        let previous = FilesTransfer.onMoves
        defer {
            FilesTransfer.onMoves = previous
            try? FileManager.default.removeItem(at: root)
        }
        for folder in [source, target] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data([1, 2]).write(to: original)
        let folder = FolderRuleFolder(path: source.path)
        let rule = FolderRule(folderID: folder.id, name: "File invoices", isEnabled: true,
                              conditions: [.name(.contains, ["invoice"])],
                              actions: [.init(kind: .move, folderPath: target.path)])
        let store = FolderRulesStore(directory: root.appendingPathComponent("Rules", isDirectory: true))
        try store.save(FolderRulesConfig(isEnabled: true, folders: [folder], rules: [rule]))
        let list = AOMJobs(wakes: false)
        let log = FilesActivityLog(jobs: list)
        log.record("Received", tool: "Drop Shelf", files: [original], failures: [])
        FilesTransfer.onMoves = { log.follow($0) }
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        engine.activityJobs = list
        engine.gateIsOpen = { true }
        let preview = await engine.preview(rule)
        XCTAssertTrue(engine.runSelected(rule, items: preview.items))
        let deadline = Date().addingTimeInterval(15)
        while list.listed.isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        let undo = try XCTUnwrap(list.listed.first?.onShow)
        XCTAssertEqual(undo.title, "Undo")
        XCTAssertEqual(log.entries.first?.files.first?.path, target.appendingPathComponent("invoice.txt").path)
        undo.action()
        undo.action()
        while engine.activity.first?.undone != true, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(list.listed.isEmpty)
        XCTAssertEqual(engine.activity.first?.undone, true)
        XCTAssertEqual(log.entries.first?.files.first?.path, original.path)
        XCTAssertEqual(try Data(contentsOf: original), Data([1, 2]))
    }

    func testFileLogAndJobShareOneUndoEvenAfterPartialFailure() throws {
        let list = AOMJobs(wakes: false)
        let log = FilesActivityLog(jobs: list)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("kept")
        var undone = 0
        log.record("Moved one", tool: "Drop Shelf", files: [file],
                   failures: [.init(url: file.appendingPathExtension("other"), reason: "Missing")],
                   undo: { undone += 1 })
        let job = try XCTUnwrap(list.listed.first)
        let entry = try XCTUnwrap(log.entries.first)
        XCTAssertEqual(job.state.end?.failures.first?.reason, "Missing")
        let undo = try XCTUnwrap(job.onShow)
        undo.action()
        log.run(entry.id, retry: false)
        undo.action()
        XCTAssertEqual(undone, 1)
        XCTAssertNil(log.entries.first?.undo)
        XCTAssertTrue(list.listed.isEmpty)
    }

    func testCaptureFailureReachesRunAndJobWithTheFailedStep() throws {
        let list = AOMJobs(wakes: false)
        let history = AutomationRuns(file: nil)
        let recorder = AutomationRunRecorder(trigger: UUID(), app: "Private App")
        let actions = [TriggerAction(actionType: .captureArea), TriggerAction(actionType: .ocrLastCapture)]
        let runner = ActionSequenceRunner(perform: { action, done in done(action.actionType == .captureArea) })
        runner.onStep = recorder.step
        runner.run(actions) { ok in
            if let run = recorder.finished(ok: ok, cancelled: false, power: nil) {
                ActionExecutor.recordRun(run, actions: actions, topLevel: true, history: history, jobs: list)
                XCTAssertEqual(history.runs(of: run.trigger).first?.steps.map(\.outcome), [.ran, .failed])
            }
        }
        let result = try XCTUnwrap(list.listed.first?.state.end)
        XCTAssertEqual(result.kind, .failed)
        XCTAssertTrue(result.summary.contains(ActionType.ocrLastCapture.rawValue))
        XCTAssertFalse(result.summary.contains("Private App"))
    }
}
