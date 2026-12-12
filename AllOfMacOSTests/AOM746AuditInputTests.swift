import XCTest
import AppKit
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 audit of the input engine: the ×2 press gate, the mouse Back's window
/// rules and the AX calls that run on the main thread.
@MainActor
final class AOM746AuditInputTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: ×2 gate: a key-up trigger on a chord that also has a ×2 trigger

    private var now: TimeInterval = 100
    private var pending: [(at: TimeInterval, work: () -> Void)] = []
    private var fired: [String] = []
    private let modifiers = NSEvent.ModifierFlags(rawValue: 8650752)

    private func advance(to time: TimeInterval) {
        now = time
        let due = pending.filter { $0.at <= time }
        pending.removeAll { $0.at <= time }
        due.forEach { $0.work() }
    }

    private func makeMonitor(singlePhase: KeyboardPhase?, doublePhase: KeyboardPhase = .keyDown,
                             doubleMinimum: Int = 0) -> KeyboardMonitor {
        let monitor = KeyboardMonitor(systemMonitoringEnabled: false, builtinHandler: { _, _ in false })
        monitor.clock = { [unowned self] in now }
        monitor.scheduler = { [unowned self] delay, work in pending.append((now + delay, work)) }
        monitor.timingDefaults = UserDefaults(suiteName: "t-\(UUID())")!
        monitor.timingDefaults.set(500, forKey: TriggerTimingSettings.keyboardDoublePressKey)
        monitor.timingDefaults.set(500, forKey: TriggerTimingSettings.keyboardLongPressKey)
        monitor.timingDefaults.set(250, forKey: TriggerTimingSettings.keyboardQuickReleaseKey)
        monitor.onFire = { [unowned self] in fired.append($0.name) }
        let shortcut = KeyboardShortcut(keyCode: 123, modifiers: modifiers)
        var single = Trigger(name: "single", input: .keyboardShortcut(shortcut))
        single.pressCount = 1
        single.keyboardPhase = singlePhase ?? .keyDown
        var double = Trigger(name: "double", input: .keyboardShortcut(shortcut))
        double.pressCount = 2
        double.keyboardPhase = doublePhase
        double.minHoldMs = doubleMinimum
        monitor.registerTriggers(singlePhase == nil ? [double] : [single, double])
        return monitor
    }

    private func tap(_ monitor: KeyboardMonitor, at time: TimeInterval) {
        advance(to: time)
        _ = monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: true)
        advance(to: time + 0.08)
        _ = monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: false)
    }

    func testKeyUpSingleWithADoubleTriggerFiresOnceOnRelease() {
        fired = []; pending = []; now = 100
        let monitor = makeMonitor(singlePhase: .keyUp)
        tap(monitor, at: 100)
        advance(to: 105)
        XCTAssertEqual(fired, ["single"], "fired on release only; the ×2 window must not run it again")
    }

    func testKeyDownSingleStillWaitsForTheDoublePressWindow() {
        fired = []; pending = []; now = 100
        let monitor = makeMonitor(singlePhase: .keyDown)
        tap(monitor, at: 100)
        XCTAssertEqual(fired, [], "a key-down single waits one double-press interval")
        advance(to: 105)
        XCTAssertEqual(fired, ["single"])
    }

    func testDoubleReleaseOnlyArmsOnSecondPress() {
        for phase in [KeyboardPhase.keyUp, .quickRelease] {
            fired = []; pending = []; now = 100
            let monitor = makeMonitor(singlePhase: nil, doublePhase: phase)
            tap(monitor, at: 100)
            XCTAssertEqual(fired, [], "the first release must not trigger a pair")
            advance(to: 100.2)
            XCTAssertTrue(monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: true))
            XCTAssertEqual(fired, [])
            advance(to: 100.28)
            XCTAssertTrue(monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: false))
            advance(to: 105)
            XCTAssertEqual(fired, ["double"])
        }
    }

    func testRecognizedPairDoesNotAlsoFireASingleOnSecondRelease() {
        let monitor = makeMonitor(singlePhase: .keyUp, doublePhase: .keyUp)
        tap(monitor, at: 100)
        XCTAssertEqual(fired, ["single"])
        tap(monitor, at: 100.2)
        advance(to: 105)
        XCTAssertEqual(fired, ["single", "double"])
    }

    func testDoubleHoldStartsAtSecondDownAndCancelsOnEarlyRelease() {
        for phase in [KeyboardPhase.longPress, .keyDown] {
            for early in [false, true] {
                fired = []; pending = []; now = 100
                let monitor = makeMonitor(singlePhase: .keyDown, doublePhase: phase,
                                          doubleMinimum: phase == .keyDown ? 500 : 0)
                tap(monitor, at: 100)
                advance(to: 100.2)
                _ = monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: true)
                advance(to: 100.6)
                XCTAssertEqual(fired, [], "holding for 400 ms does not clear the 500 ms threshold")
                if early { _ = monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: false) }
                advance(to: 100.8)
                if !early { _ = monitor.handleInput(keyCode: 123, modifiers: modifiers, isDown: false) }
                advance(to: 105)
                XCTAssertEqual(fired, early ? [] : ["double"])
            }
        }
    }

    // MARK: Mouse Back (7.46 audit)

    func testMouseNavigationAssistUsesTheSameWindowRuleAsTheTriggers() throws {
        let assist = try source("AllOfMacOS/Services/MouseNavigationAssist.swift")
        XCTAssertFalse(assist.contains("static func ownerPID(at point: CGPoint)"),
                       "a second window walk let the app beneath AOM's own window take the click's Back")
        XCTAssertTrue(assist.contains("PointerNavigationTarget.ownerPID(at: point)"))
    }

    func testMouseNavigationAssistRaisesTheWindowBeforeItsKeys() throws {
        let assist = try source("AllOfMacOS/Services/MouseNavigationAssist.swift")
        XCTAssertTrue(assist.contains("PointerNavigationTarget.bringForward(target)"),
                      "keys posted to a background process reach no key window")
    }

    func testPointerKeyOriginSaysWhenInputMonitoringIsMissing() throws {
        let origin = try source("AOMCore/Services/PointerKeyOrigin.swift")
        XCTAssertTrue(origin.contains("pointerKeyLog.error("), "the fallback to the front app was silent")
    }

    // MARK: Main-thread AX (7.46 audit)

    func testCaptureTargetBoundsEveryAccessibilityCall() throws {
        let manager = try source("AllOfMacOS/Services/WindowManager.swift")
        let body = manager.components(separatedBy: "func captureTarget(atMousePoint point: CGPoint)")[1]
            .components(separatedBy: "func ")[0]
        XCTAssertTrue(body.contains("titleBarHit(atMousePoint: point, pid: owner, timeout: 0.25, budget: 0.5, anywhere: true)"),
                      "a hung app under the pointer blocked the main thread for seconds")
        // A limit on the system-wide element is process-wide: every AX call in AOM would take it.
        XCTAssertFalse(body.contains("AXUIElementCreateSystemWide"))
        XCTAssertFalse(body.contains("AXUIElementSetMessagingTimeout("))
        // The bounded walk hands the window back with the default timeout for its writes.
        let walk = manager.components(separatedBy: "func titleBarHit(")[1]
        XCTAssertTrue(walk.contains("AXUIElementSetMessagingTimeout(window, 0)"))
    }
}
