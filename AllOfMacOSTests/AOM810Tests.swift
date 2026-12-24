import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.10: fixes from the 8.9.0 analysis report (2026-12-17).
@MainActor
final class AOM810Tests: XCTestCase {
    // MARK: P0-1 bounded drain at quit

    func testBoundedDrainWaitsForQueuedWork() {
        let queue = DispatchQueue(label: "aom.test.drain")
        var ran = false
        queue.async { Thread.sleep(forTimeInterval: 0.05); ran = true }
        XCTAssertTrue(AOMBoundedDrain.wait(on: queue, timeout: 2))
        XCTAssertTrue(ran, "work queued before the wait finished first")
    }

    func testBoundedDrainGivesUpAtTheTimeout() {
        let queue = DispatchQueue(label: "aom.test.drain.slow")
        let gate = DispatchSemaphore(value: 0)
        queue.async { _ = gate.wait(timeout: .now() + 5) }
        let start = Date()
        XCTAssertFalse(AOMBoundedDrain.wait(on: queue, timeout: 0.1))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        gate.signal()
    }

    func testTerminationBudgetIsShort() {
        XCTAssertGreaterThan(AOMBoundedDrain.terminationBudget, 0)
        XCTAssertLessThanOrEqual(AOMBoundedDrain.terminationBudget, 1)
    }

    // MARK: P0-2 mute-only tap check

    func testMuteOnlyTapRebuildsAfterTwoMissingChecks() {
        var strikes = AudioMuteOnlyTapCheck.strikes(previous: 0, checked: true, missing: true)
        XCTAssertFalse(AudioMuteOnlyTapCheck.shouldRebuild(strikes: strikes))
        strikes = AudioMuteOnlyTapCheck.strikes(previous: strikes, checked: true, missing: true)
        XCTAssertTrue(AudioMuteOnlyTapCheck.shouldRebuild(strikes: strikes))
    }

    func testMuteOnlyTapStrikesResetWhenFoundAndHoldWhenUnchecked() {
        XCTAssertEqual(AudioMuteOnlyTapCheck.strikes(previous: 1, checked: true, missing: false), 0)
        XCTAssertEqual(AudioMuteOnlyTapCheck.strikes(previous: 1, checked: false, missing: true), 1,
                       "a pass that could not read the tap list changes nothing")
    }

    // MARK: P1-1 idle app-specific taps

    func testIdleUntouchedAppTapIsReleasedAfterAnHour() {
        let defaults = UserDefaults(suiteName: "aom.test.810.idle")!
        defaults.removePersistentDomain(forName: "aom.test.810.idle")
        defer { defaults.removePersistentDomain(forName: "aom.test.810.idle") }
        XCTAssertTrue(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 1, playing: false, idleSeconds: 3600, defaults: defaults))
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 1, playing: false, idleSeconds: 3599, defaults: defaults))
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 1, playing: true, idleSeconds: 7200, defaults: defaults))
    }

    func testMutedOrQuieterAppKeepsItsTap() {
        let defaults = UserDefaults(suiteName: "aom.test.810.keep")!
        defaults.removePersistentDomain(forName: "aom.test.810.keep")
        defer { defaults.removePersistentDomain(forName: "aom.test.810.keep") }
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: true, gain: 1, playing: false, idleSeconds: 7200, defaults: defaults))
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 0.5, playing: false, idleSeconds: 7200, defaults: defaults))
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 1.5, playing: false, idleSeconds: 7200, defaults: defaults))
        defaults.set(true, forKey: AudioEffectsIdlePolicy.keepKey)
        XCTAssertFalse(AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: false, gain: 1, playing: false, idleSeconds: 7200, defaults: defaults))
    }

    // MARK: P2-2 one relaunch line

    func testRelaunchUsesTheCappedWaitAndEndOfOptions() {
        let args = AOMRelaunch.arguments(pid: 42, bundlePath: "-evil.app")
        XCTAssertEqual(args, AppRelaunch.arguments(pid: 42, bundlePath: "-evil.app"))
        XCTAssertTrue(args[1].contains("300"), "waits 30 s at most")
        XCTAssertTrue(args[1].contains("open -- "), "a path starting with - is not an option")
    }

    // MARK: P3-2 URL in the action log

    func testActionLogKeepsOnlySchemeAndHost() {
        XCTAssertEqual(ActionExecutor.redactedURL("https://example.com/reset?token=abc123"), "https://example.com/…")
        XCTAssertEqual(ActionExecutor.redactedURL("https://user:pw@example.com"), "https://example.com")
        XCTAssertEqual(ActionExecutor.redactedURL("mailto:someone@example.com"), "mailto:")
        XCTAssertEqual(ActionExecutor.redactedURL("not a url"), "URL")
        XCTAssertFalse(ActionExecutor.redactedURL("raycast://extensions/x?arg=secret").contains("secret"))
    }

    // MARK: P3-5 environment names

    func testOnlyShellIdentifiersReachTheLoginShell() {
        XCTAssertTrue(AOMAIConfig.isShellVariableName("OPENAI_API_KEY"))
        XCTAssertTrue(AOMAIConfig.isShellVariableName("_x1"))
        XCTAssertFalse(AOMAIConfig.isShellVariableName("1ABC"))
        XCTAssertFalse(AOMAIConfig.isShellVariableName("A}; rm -rf ~; #"))
        XCTAssertFalse(AOMAIConfig.isShellVariableName("$(id)"))
        XCTAssertFalse(AOMAIConfig.isShellVariableName(""))
        XCTAssertFalse(AOMAIConfig.isShellVariableName("ÄBC"))
    }
}
