import AppKit
import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 08-1): the pause check asked the system for the app in
/// front and the held keys with every two-finger frame, whatever the rules.
@MainActor
final class AOM92PauseCheckTests: XCTestCase {
    private final class Asked { var front = 0, held = 0 }

    private func suppression(_ asked: Asked, holding held: UInt = 0) -> TriggerSuppression {
        TriggerSuppression(defaults: TriggerSuppression.defaultsForCurrentProcess(tag: "PauseCheck"),
                           frontmostBundleID: { asked.front += 1; return "com.example.editor" },
                           heldModifiers: { asked.held += 1; return held },
                           secondsSinceLastKeyDown: { .infinity }, schedulesExpiry: false)
    }

    func testWithoutARuleTheSystemIsAskedNothing() {
        let asked = Asked(), service = suppression(asked)
        for kind in [TriggerSuppressionKind.trackpad, .mouse, .keyboard, .drawing, .system] { XCTAssertTrue(service.allows(kind: kind)) }
        XCTAssertEqual(asked.front, 0)
        XCTAssertEqual(asked.held, 0)
    }

    func testEachRuleAsksForWhatItNeeds() {
        let asked = Asked(), service = suppression(asked, holding: NSEvent.ModifierFlags.command.rawValue)
        service.pauseApp("com.example.editor")
        XCTAssertEqual(service.reason(for: .trackpad), .pausedForApp("com.example.editor"))
        XCTAssertEqual(asked.front, 1)
        service.resumeApp("com.example.editor")
        service.settings.disableWhileHoldingModifiers = NSEvent.ModifierFlags.command.rawValue
        XCTAssertEqual(service.reason(for: .trackpad), .holdingModifiers)
        XCTAssertNil(service.reason(for: .keyboard), "a rule about held keys never applies to keys")
        XCTAssertEqual(asked.held, 1)
        XCTAssertEqual(asked.front, 1)
    }

    func testTheMasterSwitchIsReadAgainWhenItChanges() {
        let defaults = UserDefaults.standard, before = defaults.object(forKey: AutomationGate.masterSwitchKey)
        defer { defaults.set(before, forKey: AutomationGate.masterSwitchKey) }
        for isOn in [false, true, false] {
            defaults.set(isOn, forKey: AutomationGate.masterSwitchKey)
            XCTAssertEqual(AutomationGate.isOn, isOn)
            XCTAssertEqual(AutomationGate.isOn, isOn)
        }
    }

    // MARK: Two fingers

    /// A gesture layer that touches nothing of this Mac.
    private func gestures(inTopBand: Bool, pointer: @escaping () -> Void, spaces: @escaping (Bool) -> Void) -> TrackpadUtilityGestures {
        let layer = TrackpadUtilityGestures()
        layer.isScreenLocked = { false }
        layer.isAllowed = { true }
        layer.holdCancelSeconds = { 0 }
        layer.cursorLocation = { pointer(); return .zero }
        layer.cursorInTopBand = { _ in inTopBand }
        layer.windowUnderPointer = { _ in nil }
        layer.dockApp = { nil }
        layer.prefetchMenuBarSpot = { _ in }
        layer.missionControlWindow = { _ in nil }
        layer.haptic = {}
        layer.announce = { _, _, _ in }
        layer.schedule = { _, _ in }
        layer.switchSpace = spaces
        return layer
    }

    private func fingers(_ x: Float, _ y: Float) -> [TouchPoint] {
        [TouchPoint(id: 1, x: x - 0.05, y: y, size: 1), TouchPoint(id: 2, x: x + 0.05, y: y, size: 1)]
    }

    /// Only the Space swipe, so nothing asks about the parts of the menu bar.
    private func withOnlyTheSpaceSwipe(_ body: () -> Void) {
        let defaults = UserDefaults.standard, keys = [TrackpadUtilityGestures.menuBarGesturesKey, TrackpadUtilityGestures.dockGesturesKey,
                                                      TrackpadUtilityGestures.dockQuitEnabledKey]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        for key in keys { defaults.set(false, forKey: key) }
        body()
    }

    func testScrollingNeverAsksWhereThePointerIsWithEveryFrame() {
        withOnlyTheSpaceSwipe {
            var asked = 0
            let layer = gestures(inTopBand: false, pointer: { asked += 1 }, spaces: { _ in XCTFail("a scroll switches no Space") })
            for frame in 0..<200 { layer.observe(points: fingers(0.5, 0.2 + Float(frame) * 0.003), timestamp: 100 + Double(frame) * 0.008) }
            layer.observe(points: [], timestamp: 102)
            XCTAssertLessThanOrEqual(asked, 3, "at most for the gesture itself, never per frame")
        }
    }

    func testTheSwipeAlongTheTopStillSwitchesTheSpace() {
        withOnlyTheSpaceSwipe {
            var switched: [Bool] = []
            let layer = gestures(inTopBand: true, pointer: {}, spaces: { switched.append($0) })
            for frame in 0..<30 { layer.observe(points: fingers(0.3 + Float(frame) * 0.01, 0.5), timestamp: 100 + Double(frame) * 0.008) }
            XCTAssertEqual(switched, [], "not before the fingers lift")
            layer.observe(points: [], timestamp: 100.3)
            XCTAssertEqual(switched, [true], "fingers to the right show the Space on the left")
            // Out and back again: nothing.
            for frame in 0..<30 { layer.observe(points: fingers(0.3 + Float(min(frame, 29 - frame)) * 0.015, 0.5), timestamp: 101 + Double(frame) * 0.008) }
            layer.observe(points: [], timestamp: 101.3)
            XCTAssertEqual(switched, [true])
        }
    }
}
