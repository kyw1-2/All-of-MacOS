import XCTest
import AppKit
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 audit of the input engine: the ×2 press gate, the mouse Back's window
/// rules and the AX calls that run on the main thread.
@MainActor
final class AOM746AuditInputTests: XCTestCase {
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
        let suite = "t-\(UUID())"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        monitor.timingDefaults = UserDefaults(suiteName: suite)!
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
}
