import AOMCore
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
}
