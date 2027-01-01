@testable import AllOfMacOS
import XCTest

/// 9.4 (U13): why an automation did nothing, step by step, and the sentence it
/// is told in.
@MainActor
final class AOM94AutomationRunsTests: XCTestCase {
    private func step(_ type: ActionType, _ change: (inout ActionParameters) -> Void = { _ in }) -> TriggerAction {
        var action = TriggerAction(actionType: type)
        change(&action.parameters)
        return action
    }

    // MARK: The sentence

    func testAnAutomationIsOneSentence() {
        let branch = step(.ifElse) {
            $0.conditionKind = "appName"
            $0.conditionValue = "Finder"
            $0.children = [step(.moveWindowLeft), step(.showHUD)]
            $0.elseChildren = [step(.maximizeWindow)]
        }
        var trigger = Trigger(name: "Tidy", input: .trackpadGesture(.threeFingerSwipeLeft))
        trigger.actions = [branch]
        let left = ActionType.moveWindowLeft.rawValue, hud = ActionType.showHUD.rawValue, large = ActionType.maximizeWindow.rawValue
        let input = trigger.input.displayName
        XCTAssertEqual(AutomationSentence.text(AutomationSentence.parts(trigger, scope: "every app")),
                       "With \(input) in every app, if the front app is Finder, then \(left) and \(hud), otherwise \(large).")
        trigger.actions = [step(.moveWindowLeft), step(.wait) { $0.waitMs = 1_500 }, step(.showHUD)]
        XCTAssertEqual(AutomationSentence.text(AutomationSentence.parts(trigger, scope: "Notes")), "With \(input) in Notes, \(left), wait 1.5 s and \(hud).")
        // What is off isn't said, and a long one ends early.
        trigger.actions[0].isEnabled = false
        XCTAssertFalse(AutomationSentence.text(AutomationSentence.parts(trigger, scope: "Notes")).contains(left))
        trigger.actions = (0..<8).map { _ in step(.showHUD) }
        XCTAssertTrue(AutomationSentence.text(AutomationSentence.parts(trigger, scope: "Notes")).hasSuffix("\(hud), and 3 more steps."))
        trigger.actions = []
        XCTAssertEqual(AutomationSentence.text(AutomationSentence.parts(trigger, scope: "Notes")), "With \(input) in Notes, nothing happens yet.")
        // Each step's word opens that step.
        trigger.actions = [branch]
        let named = AutomationSentence.parts(trigger, scope: "Notes").compactMap { part -> UUID? in
            if case .step(let id) = part.kind { return id } else { return nil }
        }
        XCTAssertEqual(named, ActionTree.rows(trigger.actions).map(\.id))
        XCTAssertEqual("Every app".aomInSentence, "every app")
        XCTAssertEqual("Every Door Direct".aomInSentence, "Every Door Direct")
    }

    // MARK: What became of each step

    private func run(_ actions: [TriggerAction], matches: @escaping (TriggerAction) -> Bool = { _ in true },
                     perform: @escaping (TriggerAction) -> Bool) async -> (ok: Bool, run: AutomationRun?) {
        let recorder = AutomationRunRecorder(trigger: UUID(), app: "Safari")
        let runner = ActionSequenceRunner(perform: { action, done in done(perform(action)) }, matches: matches)
        runner.onStep = recorder.step
        let ok = await withCheckedContinuation { next in runner.run(actions) { next.resume(returning: $0) } }
        return (ok, recorder.finished(ok: ok, cancelled: runner.wasCancelled, power: "battery"))
    }

    func testAStepWhoseConditionsAreNotMetSaysSo() async {
        let one = step(.showHUD), two = step(.showHUD)
        let none = await run([one, two], matches: { _ in false }) { _ in XCTFail("nothing runs"); return true }
        XCTAssertEqual(none.run?.outcome, .noMatch)
        XCTAssertEqual(none.run?.line, "Safari was in front, on battery. No step's conditions were met.")
        let some = await run([one, two], matches: { $0.id == one.id }) { _ in true }
        XCTAssertEqual(some.run?.outcome, .ran)
        XCTAssertEqual(some.run?.steps.map(\.outcome), [.ran, .noMatch])
        XCTAssertEqual(some.run?.line, "Safari was in front. 1 of 2 steps ran. One had conditions that weren't met.")
    }

    func testAFailureNamesItsStep() async {
        let good = step(.showHUD), bad = step(.openURL), after = step(.showHUD)
        let stopped = await run([good, bad, after]) { $0.id != bad.id }
        XCTAssertFalse(stopped.ok)
        XCTAssertEqual(stopped.run?.steps.map(\.id), [good.id, bad.id], "the step after it was never reached")
        XCTAssertEqual(stopped.run?.line, "Safari was in front, on battery. \(bad.displayName) failed.")
        var going = bad
        going.parameters.onFailure = .next
        let wentOn = await run([good, going, after]) { $0.id != bad.id }
        XCTAssertTrue(wentOn.ok)
        XCTAssertEqual(wentOn.run?.line, "Safari was in front. 2 of 3 steps ran. \(bad.displayName) failed, and the rest went on.")
        // A failure inside a group is the group's.
        let group = step(.actionGroup) { $0.children = [bad] }
        let inside = await run([group]) { _ in false }
        XCTAssertEqual(inside.run?.steps.map(\.outcome), [.failed, .failed])
        XCTAssertEqual(inside.run?.note, bad.displayName)
    }

    func testAStepIsTriedOnceMore() async {
        var action = step(.openURL)
        action.parameters.onFailure = .again
        XCTAssertEqual(action.parameters.onFailure, .again)
        XCTAssertNil(action.parameters.continueOnFailure)
        var tries = 0
        let began = ProcessInfo.processInfo.systemUptime
        let second = await run([action]) { _ in tries += 1; return tries == 2 }
        XCTAssertTrue(second.ok)
        XCTAssertEqual(tries, 2)
        XCTAssertGreaterThan(ProcessInfo.processInfo.systemUptime - began, 1.9)
        tries = 0
        let never = await run([action]) { _ in tries += 1; return false }
        XCTAssertFalse(never.ok)
        XCTAssertEqual(tries, 2, "once more, not for ever")
    }

    /// A saved automation reads as it did, and one from before has no new key.
    func testTheChoiceIsKept() throws {
        var parameters = ActionParameters()
        XCTAssertEqual(parameters.onFailure, .stop)
        parameters.continueOnFailure = true
        XCTAssertEqual(parameters.onFailure, .next)
        parameters.onFailure = .again
        let read = try JSONDecoder().decode(ActionParameters.self, from: JSONEncoder().encode(parameters))
        XCTAssertEqual(read.onFailure, .again)
        parameters.onFailure = .stop
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(parameters), as: UTF8.self).contains("OnFailure"))
    }

    // MARK: The history

    func testRecordedStepsBelongToTheChosenRunAndOrder() {
        let runs = AutomationRuns(file: nil)
        let id = UUID(), first = step(.moveWindowLeft), second = step(.showHUD)
        let run = AutomationRun(trigger: id, app: "Finder", outcome: .ran)
        runs.add(run, steps: [first, second])
        XCTAssertEqual(runs.matchesEditor(run, actions: [first, second]), true)
        XCTAssertEqual(runs.matchesEditor(run, actions: [second, first]), false)
        runs.add(AutomationRun(trigger: id, app: "Notes", outcome: .ran), steps: [first])
        XCTAssertNil(runs.matchesEditor(run, actions: [first, second]))
    }

    func testEditorSnapshotExpiresWithItsLastRecordedRun() {
        let history = AutomationRuns(file: nil)
        let trigger = UUID(), action = step(.showHUD)
        let run = AutomationRun(trigger: trigger, outcome: .ran, steps: [.init(id: action.id, outcome: .ran)])
        history.add(run, steps: [action])
        for i in 1..<AutomationRuns.kept {
            history.add(AutomationRun(trigger: trigger, app: "Other \(i)", outcome: .otherApp))
        }
        XCTAssertEqual(history.matchesEditor(run, actions: [action]), true)
        history.add(AutomationRun(trigger: trigger, app: "Last", outcome: .otherApp))
        XCTAssertFalse(history.runs(of: trigger).contains { $0.id == run.id })
        XCTAssertNil(history.matchesEditor(run, actions: [action]))
        XCTAssertEqual(history.runs(of: trigger).count, AutomationRuns.kept)
    }

    func testTheSameMissIsCountedNotListed() {
        let runs = AutomationRuns(file: nil), id = UUID()
        for _ in 0..<4 { runs.add(AutomationRun(trigger: id, app: "Safari", outcome: .otherApp, note: "Finder")) }
        XCTAssertEqual(runs.runs(of: id).count, 1)
        XCTAssertEqual(runs.runs(of: id).first?.line, "Safari was in front. This automation runs only in Finder. 4 times in a row.")
        runs.add(AutomationRun(trigger: id, app: "Notes", outcome: .paused, note: "AOM was paused"))
        XCTAssertEqual(runs.runs(of: id).first?.line, "Notes was in front. AOM was paused.")
        for number in 0..<40 {
            var run = AutomationRun(trigger: id, app: "Finder", outcome: .ran)
            run.at = Date().addingTimeInterval(Double(number) * 5)
            run.steps = [.init(id: UUID(), outcome: .ran)]
            runs.add(run)
        }
        XCTAssertEqual(runs.runs(of: id).count, AutomationRuns.kept)
    }

    func testLongRunKeepsFirstStepOrderAndOutcomes() {
        let actions = (0..<1_000).map { _ in step(.showHUD) }
        let trigger = UUID()
        let before = { () -> [AutomationRun.Step] in
            var steps: [AutomationRun.Step] = []
            for action in actions where !steps.contains(where: { $0.id == action.id }) {
                steps.append(.init(id: action.id, outcome: .ran))
            }
            return steps
        }
        let after = { () -> [AutomationRun.Step] in
            let recorder = AutomationRunRecorder(trigger: trigger, app: nil)
            for action in actions { recorder.step(action, .ran) }
            return recorder.finished(ok: true, cancelled: false, power: nil)?.steps ?? []
        }
        Speed99.compare("services916-steps-1000", before: before, after: after)
        let runs = AutomationRuns(file: nil)
        var run = AutomationRun(trigger: trigger, app: nil, outcome: .ran)
        run.steps = after()
        runs.add(run, steps: actions)
        let until = actions[999].id
        XCTAssertEqual(runs.stepsToKeep(before: until, in: actions, of: trigger), actions.prefix(999).map(\.id))
        var edited = actions
        edited[3].parameters.text = "different"
        XCTAssertEqual(runs.stepsToRepeat(before: until, in: edited, of: trigger), [actions[3].id])
    }

    func testFlushSelectionInTenThousandRunLines() {
        let triggers = (0..<400).map { _ in UUID() }
        let lines = (0..<10_000).map { i -> AutomationRun in
            var run = AutomationRun(trigger: triggers[i % triggers.count], app: "Fixture", outcome: .ran)
            run.at = Date(timeIntervalSince1970: Double(i))
            return run
        }
        let decoded = AutomationRuns.read(AutomationRuns.lines(lines))
        XCTAssertEqual(decoded.lines, 10_000)
        let dirty = Set(lines.suffix(3).map(\.id))
        let changed = Set(lines.suffix(3).map(\.trigger))
        let before = { decoded.runs.values.flatMap { $0 }.filter { dirty.contains($0.id) }.sorted { $0.at < $1.at } }
        let after = { AutomationRuns.pending(in: decoded.runs, ids: dirty, triggers: changed) }
        XCTAssertEqual(after(), Array(lines.suffix(3)))
        Speed99.compare("services916-runs-flush-10000", before: before, after: after)
    }

    func testClearHistoryNeverDeletesADirectory() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let child = folder.appendingPathComponent("keep")
        try Data([1]).write(to: child)
        let runs = AutomationRuns(file: folder)
        var failed = false
        runs.reportClearFailure = { failed = true }
        runs.clear()
        runs.flush(waits: true)
        for _ in 0..<100 where !failed { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(failed)
        XCTAssertEqual(try Data(contentsOf: child), Data([1]))
    }

    func testQuitWaitsForAlreadyQueuedWritesAndClears() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("runs.jsonl")
        let runs = AutomationRuns(file: file), id = UUID()
        runs.add(AutomationRun(trigger: id, app: "Fixture", outcome: .ran))
        runs.flush()
        runs.flush(waits: true)
        XCTAssertEqual(try AutomationRuns.read(Data(contentsOf: file)).runs[id]?.count, 1)
        runs.clear()
        runs.flush(waits: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testCompactionRetainsUnknownRowsAndStillBoundsKnownRuns() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("runs.jsonl")
        let future = Data(String(repeating: "{\"future\":1}\n", count: 210).utf8)
        try future.write(to: file)
        let id = UUID()
        let empty = AutomationRuns(file: file)
        _ = empty.runs(of: id)
        empty.flush(waits: true)
        XCTAssertEqual(try Data(contentsOf: file), future)
        let run = AutomationRun(trigger: id, app: "Fixture", outcome: .ran)
        let repeated = AutomationRuns.lines(Array(repeating: run, count: 250))
        try (future + repeated).write(to: file)
        let mixed = AutomationRuns(file: file)
        _ = mixed.runs(of: id)
        mixed.flush(waits: true)
        let saved = try Data(contentsOf: file)
        XCTAssertEqual(AutomationRuns.read(saved).runs[id]?.map(\.id), [run.id])
        XCTAssertNotNil(saved.range(of: future))
        XCTAssertLessThan(saved.count, future.count + repeated.count)
    }

    func testFirstRunAfterACutLineSurvivesRestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("runs.jsonl")
        try Data("{\"id\":".utf8).write(to: file)
        let runs = AutomationRuns(file: file), id = UUID()
        runs.add(AutomationRun(trigger: id, app: "Fixture", outcome: .ran))
        runs.flush(waits: true)
        let saved = AutomationRuns.read(try Data(contentsOf: file))
        XCTAssertEqual(saved.runs[id]?.map(\.outcome), [.ran])
    }

    /// Only what is new is added to the file; a line that was cut off is left out.
    func testTheFileGrowsByWhatIsNew() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom94-runs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("runs.jsonl"), id = UUID()
        let runs = AutomationRuns(file: file)
        func add(_ outcome: AutomationRun.Outcome, _ seconds: Double) {
            var run = AutomationRun(trigger: id, app: "Finder", outcome: outcome)
            run.at = Date(timeIntervalSinceReferenceDate: seconds)
            run.steps = [.init(id: UUID(), outcome: outcome)]
            runs.add(run)
        }
        add(.ran, 0)
        add(.failed, 10)
        runs.flush(waits: true)
        let first = try Data(contentsOf: file)
        XCTAssertEqual(AutomationRuns.read(first).lines, 2)
        add(.ran, 20)
        runs.flush(waits: true)
        let second = try Data(contentsOf: file)
        XCTAssertEqual(second.prefix(first.count), first, "what was there isn't written again")
        XCTAssertEqual(AutomationRuns.read(second + Data("{\"id\":".utf8)).runs[id]?.map(\.outcome), [.ran, .failed, .ran])

        let again = AutomationRuns(file: file)
        _ = again.runs(of: id)
        let end = Date().addingTimeInterval(10)
        while again.runs(of: id).isEmpty, Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(again.runs(of: id).map(\.outcome), [.ran, .failed, .ran])
        again.clear()
        XCTAssertTrue(again.runs(of: id).isEmpty)
    }

    /// Run to Here leaves alone what ran well, unless it was changed since.
    func testStepsThatRanWellAreKept() {
        let runs = AutomationRuns(file: nil), id = UUID()
        var steps = [step(.openURL) { $0.url = "https://example.com" }, step(.showHUD), step(.wait), step(.showHUD)]
        var run = AutomationRun(trigger: id, app: nil, outcome: .failed)
        run.steps = [.init(id: steps[0].id, outcome: .ran), .init(id: steps[1].id, outcome: .noMatch), .init(id: steps[2].id, outcome: .ran), .init(id: steps[3].id, outcome: .failed)]
        XCTAssertTrue(runs.stepsToKeep(before: steps[3].id, in: steps, of: id).isEmpty, "nothing ran yet")
        runs.add(run, steps: steps)
        XCTAssertEqual(runs.stepsToKeep(before: steps[3].id, in: steps, of: id), [steps[0].id, steps[2].id])
        steps[0].parameters.url = "https://example.org"
        XCTAssertEqual(runs.stepsToKeep(before: steps[3].id, in: steps, of: id), [steps[2].id])
        // The next one knows them from this run.
        var second = AutomationRun(trigger: id, app: nil, outcome: .ran)
        second.steps = [.init(id: steps[2].id, outcome: .kept), .init(id: steps[0].id, outcome: .ran), .init(id: steps[1].id, outcome: .ran), .init(id: steps[3].id, outcome: .ran)]
        runs.add(second, steps: [steps[0], steps[1], steps[3]])
        XCTAssertEqual(runs.stepsToKeep(before: steps[3].id, in: steps, of: id), steps.prefix(3).map(\.id))
    }
}
