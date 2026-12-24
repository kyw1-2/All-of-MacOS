@testable import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.2, area 13 of the re-review: automations and their editor.
@MainActor
final class AOM92AutomationTests: XCTestCase {
    private func wait(_ condition: String, target: String = "", timeout: Int = 5_000, goesOn: Bool = false, probe: WaitProbe,
                      isCancelled: @escaping () -> Bool = { false }) async -> Bool {
        var p = ActionParameters()
        p.waitCondition = condition
        p.waitTarget = target
        p.waitTimeoutMs = timeout
        p.waitContinueOnTimeout = goesOn
        return await withCheckedContinuation { continuation in
            WaitFor.run(p, probe: probe, interval: 0.01, isCancelled: isCancelled) { continuation.resume(returning: $0) }
        }
    }

    private func probe(isRunning: @escaping (String) -> Bool = { _ in false }, clipboard: @escaping () -> Int = { 0 },
                       window: @escaping () -> String? = { nil }) -> WaitProbe {
        WaitProbe(isRunning: isRunning, frontmostBundleID: { nil }, fileExists: { _ in false }, clipboardChangeCount: clipboard,
                  now: { ProcessInfo.processInfo.systemUptime }, focusedWindow: window)
    }

    // MARK: 13-8: Wait For

    func testAWaitLooksOffTheMainThreadUntilItHolds() async {
        let looks = AOMLocked(0), onMain = AOMLocked(false)
        let held = await wait("appRunning", target: "com.example.app", probe: probe(isRunning: { _ in
            if Thread.isMainThread { onMain.value = true }
            return looks.withValue { $0 += 1; return $0 >= 3 }
        }))
        XCTAssertTrue(held)
        XCTAssertEqual(looks.value, 3)
        XCTAssertFalse(onMain.value)
    }

    func testAnAppThatDoesNotAnswerIsNoOtherWindow() async {
        let answers = AOMLocked<[String?]>([nil, "app|Draft", "app|Draft", nil, "app|Final"])
        let held = await wait("windowChange", probe: probe(window: { answers.withValue { $0.isEmpty ? "app|Final" : $0.removeFirst() } }))
        XCTAssertTrue(held)
        XCTAssertTrue(answers.value.isEmpty, "it went on until the title was another")
    }

    func testAWaitEndsWithItsTimeOrItsRun() async {
        let never = probe()
        let stopped = await wait("fileExists", target: "/nowhere", timeout: 40, probe: never)
        XCTAssertFalse(stopped)
        let wentOn = await wait("fileExists", target: "/nowhere", timeout: 40, goesOn: true, probe: never)
        XCTAssertTrue(wentOn)
        var asked = 0
        let cancelled = await wait("clipboardChange", probe: never, isCancelled: { asked += 1; return asked > 3 })
        XCTAssertFalse(cancelled)
    }

    // MARK: 13-10: what the monitors hear of an edit

    func testAnEditReachesOnlyTheMonitorsItConcerns() {
        var book = MonitorBook()
        var key = Trigger(name: "Key", input: .keyboardShortcut(KeyboardShortcut(keyCode: 0, modifiers: .command)))
        var event = Trigger(name: "Event", input: .systemEvent(.displayChanged))
        var group = ActivationGroup(name: "Work")
        event.activationGroupID = group.id
        XCTAssertEqual(book.changes([key, event], groups: [group]), Set(TriggerCategory.inputCategories), "each is told once, of an empty list too")
        XCTAssertNil(book.changes([key, event], groups: [group]))
        key.isFavorite.toggle()
        group.name = "Work 2"
        XCTAssertNil(book.changes([key, event], groups: [group]))
        key.name = "Key 2"
        XCTAssertEqual(book.changes([key, event], groups: [group]), [.keyboard])
        group.isEnabled = false
        XCTAssertEqual(book.changes([key, event], groups: [group]), [.otherTriggers])
        XCTAssertEqual(book.changes([key], groups: [group]), [.otherTriggers])
        XCTAssertEqual(book.changes([key], groups: [group], force: true), Set(TriggerCategory.inputCategories))
    }

    // MARK: 13-26: a recording is counted as it goes

    func testARecordingIsCountedAsItGoes() {
        func key(_ code: UInt16, _ characters: String, _ modifiers: NSEvent.ModifierFlags = []) -> MacroRecordedEvent.Kind {
            .key(code: code, characters: characters, modifiers: modifiers.rawValue)
        }
        func click(_ count: Int) -> MacroRecordedEvent.Kind {
            .click(button: 0, count: count, normalized: CGPoint(x: 0.4, y: 0.4), modifiers: 0, target: ClickTarget())
        }
        let kinds: [(TimeInterval, MacroRecordedEvent.Kind)] = [
            (0, key(4, "h")), (0.1, key(34, "i")), (0.2, key(36, "\r")), (0.3, click(1)), (0.4, click(2)),
            (3, key(4, "h")), (3.1, key(48, "\t", .command)), (3.2, .activate(path: "/Applications/Safari.app", name: "Safari")), (3.3, click(1)),
        ]
        var builder = MacroRecording.Builder()
        for (time, kind) in kinds {
            builder.add(MacroRecordedEvent(time: time, kind: kind))
            XCTAssertEqual(builder.tally.line, MacroRecording.summary(builder.steps), "\(time)")
        }
        XCTAssertEqual(builder.tally, MacroRecording.Tally(clicks: 2, keys: 1, texts: 2))
    }

    // MARK: 13-14: typing is saved when it rests

    func testTypingIsSavedOnceWhenItRests() async {
        var saved: [String] = []
        let typing = AOMTypingSave()
        for text in ["h", "he", "hey"] { typing.soon(after: 0.02) { saved.append(text) } }
        XCTAssertTrue(AOMTypingSave.isWaiting)
        XCTAssertEqual(saved, [])
        for _ in 0..<100 where saved.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(saved, ["hey"])
        XCTAssertFalse(AOMTypingSave.isWaiting)
    }

    func testWhateverComesNextFindsTheText() {
        var saved: [String] = []
        let typing = AOMTypingSave()
        typing.soon(after: 60) { saved.append("one"); typing.now() }
        AOMTypingSave.allNow()
        XCTAssertEqual(saved, ["one"], "saved at once, and once")
        AOMTypingSave().soon(after: 60) { saved.append("two") }
        AOMTypingSave.allNow()
        XCTAssertEqual(saved, ["one", "two"], "also of an editor that is gone")
        XCTAssertFalse(AOMTypingSave.isWaiting)
    }

    // MARK: 13-18: what the groups' conditions read

    func testTheWindowListIsReadOnlyWhileAGroupAsksForIt() {
        defer { ActivationConditionsContext.follow([]) }
        ActivationConditionsContext.follow([.init(requiresWindowOfBundleID: "com.example.app"), .init()])
        XCTAssertTrue(ActivationConditionsContext.windowsWanted)
        XCTAssertNotNil(ActivationConditionsContext.current(needsWindows: true).bundleIDsWithWindows)
        ActivationConditionsContext.follow([.init(minimumDisplayCount: 1)])
        XCTAssertFalse(ActivationConditionsContext.windowsWanted, "its condition is gone")
        ActivationConditionsContext.follow([])
        ActivationConditionsContext.follow([.init(minimumDisplayCount: 1)])
        XCTAssertNil(ActivationConditionsContext.current(needsWindows: false).bundleIDsWithWindows)
        XCTAssertNotNil(ActivationConditionsContext.current(needsWindows: true).bundleIDsWithWindows)
        XCTAssertFalse(ActivationConditionsContext.windowsWanted, "one look asks for no more")
        // 9.4: a read that was on its way isn't kept after its conditions are gone.
        for turn in 0..<20 {
            ActivationConditionsContext.follow([.init(requiresWindowOfBundleID: "com.example.app")])
            ActivationConditionsContext.follow([])
            ActivationConditionsContext.follow([.init(minimumDisplayCount: 1)])
            XCTAssertNil(ActivationConditionsContext.current(needsWindows: false).bundleIDsWithWindows, "turn \(turn)")
            ActivationConditionsContext.follow([])
        }
    }

    // MARK: 13-24: repeating while held

    func testAHeldKeyWakesForItsNextRepeat() {
        var clock: TimeInterval = 0, isHeld = true, runs = 0, hasEnded = false
        var finish: ((Bool) -> Void)?
        let repeater = HoldRepeater(delayMs: 400, intervalMs: 50, isHeld: { isHeld }, now: { clock }, automatic: false) { done in
            runs += 1
            finish = done
        }
        repeater.start { hasEnded = true }
        XCTAssertEqual(runs, 1)
        XCTAssertEqual(repeater.wait, 0.1, "its first run goes on")
        finish?(true)
        clock = 0.35
        XCTAssertEqual(repeater.wait, 0.05, accuracy: 0.001)
        repeater.tick()
        XCTAssertEqual(runs, 1)
        clock = 0.4
        repeater.tick()
        XCTAssertEqual(runs, 2)
        finish?(true)
        XCTAssertEqual(repeater.wait, 0.05, accuracy: 0.001)
        isHeld = false
        repeater.tick()
        XCTAssertTrue(hasEnded)
        XCTAssertEqual(runs, 2)
    }

    // MARK: 13-33: a link says what it runs, in order

    func testALinkShowsItsStepsInTheOrderTheyRun() {
        let steps = (1...12).map { AOMLinkConsent.Step(name: "Step \($0)", risky: $0 == 3 || $0 == 11) }
        XCTAssertEqual(AOMLinkConsent.shown(steps, limit: 5).map(\.id), [1, 2, 3, 4, 11], "a risky one always has room")
        XCTAssertEqual(AOMLinkConsent.shown(steps, limit: 20).map(\.id), Array(1...12))
        XCTAssertEqual(AOMLinkConsent.shown(steps.map { .init(name: $0.name, risky: true) }, limit: 3).map(\.id), [1, 2, 3])
        XCTAssertEqual(AOMLinkConsent.summary(steps), "2 of 12 steps run a script or cannot be undone:")
        XCTAssertEqual(AOMLinkConsent.summary([steps[0], steps[2]]), "1 of 2 steps runs a script or cannot be undone:")
        XCTAssertEqual(AOMLinkConsent.summary([steps[2]]), "Its step runs a script or cannot be undone:")
    }

    // MARK: 14-12: variables

    func testVariablesSetTogetherAreSavedAndToldOfOnce() {
        let name: String = "t" + UUID().uuidString.filter(\.isHexDigit).prefix(20)
        var told = 0
        let observer = NotificationCenter.default.addObserver(forName: WorkflowVariables.changed, object: nil, queue: nil) { _ in told += 1 }
        defer {
            NotificationCenter.default.removeObserver(observer)
            for name in [name, name + "_b"] { WorkflowVariables.remove(name) }
        }
        XCTAssertTrue(WorkflowVariables.set([(name, "1"), (name + "_b", "2")]))
        XCTAssertTrue(WorkflowVariables.set([(name, "1"), (name + "_b", "2")]), "nothing new")
        XCTAssertFalse(WorkflowVariables.set([(name, "3"), ("not a name", "2")]))
        XCTAssertEqual(WorkflowVariables.value(name), "3", "one refused doesn't hold back the others")
        let turn = expectation(description: "told")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
        XCTAssertEqual(told, 2)
    }
}
