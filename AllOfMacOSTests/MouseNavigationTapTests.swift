import AppKit
import XCTest
@testable import AllOfMacOS

/// Exercise the real registration policy and routing without installing a
/// system tap, resolving AX windows, changing permissions, or sending keys.
@MainActor
final class MouseNavigationTapTests: XCTestCase {
    func testOnlyFreeButtonsNeedAnActiveAssistTap() {
        let monitor = MouseButtonMonitor()
        XCTAssertEqual(monitor.tapPlan(assistEnabled: true, trusted: true), [.defaultTap])
        XCTAssertTrue(monitor.tapPlan(assistEnabled: true, trusted: false).isEmpty)
        XCTAssertTrue(monitor.tapPlan(assistEnabled: false, trusted: true).isEmpty)
        XCTAssertFalse(monitor.needsSideButtonHID)

        var back = Trigger(name: "Scoped", input: .mouseButton(.button4), appBundleID: "other.app")
        let forward = Trigger(name: "Forward", input: .mouseButton(.button5))
        monitor.registerEntries([back])
        XCTAssertEqual(monitor.tapPlan(assistEnabled: true, trusted: true), [.defaultTap, .listenOnly])
        XCTAssertEqual(monitor.tapPlan(assistEnabled: true, trusted: false), [.listenOnly])
        XCTAssertEqual(monitor.tapPlan(assistEnabled: false, trusted: true), [.listenOnly])
        monitor.registerEntries([back, forward])
        XCTAssertEqual(monitor.tapPlan(assistEnabled: true, trusted: true), [.listenOnly])
        back.suppressClick = true
        monitor.registerEntries([back, forward])
        XCTAssertEqual(monitor.tapPlan(assistEnabled: true, trusted: true), [.defaultTap],
                       "A suppressing trigger must never silently become passive")
    }

    func testOnlyAnActiveTapCanReplaceOneUnmodifiedUnassignedPress() {
        let monitor = MouseButtonMonitor()
        var calls: [Int] = []
        func offer(_ event: MouseInputEvent, _ tap: CGEventTapOptions?) -> Bool {
            monitor.replaceSideClick(event, via: tap) { button, _ in
                calls.append(button)
                return true
            }
        }
        for button in [3, 4] {
            var event = MouseInputEvent(kind: .down, button: button, time: 1)
            XCTAssertFalse(offer(event, nil))
            XCTAssertFalse(offer(event, .listenOnly))
            XCTAssertTrue(offer(event, .defaultTap))
            event.modifiers = NSEvent.ModifierFlags.command.rawValue
            XCTAssertFalse(offer(event, .defaultTap))
            event.modifiers = 0
            event.kind = .up
            XCTAssertFalse(offer(event, .defaultTap))
        }
        monitor.registerEntries([Trigger(name: "Scoped", input: .mouseButton(.button4), appBundleID: "other.app")])
        XCTAssertFalse(offer(.init(kind: .down, button: 3, time: 2), .defaultTap))
        XCTAssertFalse(offer(.init(kind: .down, button: 0, time: 3), .defaultTap))
        XCTAssertEqual(calls, [3, 4])
    }

    func testNativeBrowserDoesNotSwallowEvenWhenTapCanSuppress() throws {
        let suite = "MouseNavigationTapTests-\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let monitor = MouseButtonMonitor()
        let click = MouseInputEvent(kind: .down, button: 3, time: 1)
        func accepted(_ id: String, via option: CGEventTapOptions) -> Bool {
            monitor.replaceSideClick(click, via: option) { _, _ in
                if case .keys = MouseNavigationAssist.policy(for: id, defaults: prefs) { return true }
                return false
            }
        }
        for browser in MouseNavigationAssist.Browser.allCases {
            XCTAssertFalse(accepted(browser.rawValue, via: .defaultTap))
            prefs.set("shortcuts", forKey: browser.preferenceKey)
            XCTAssertTrue(accepted(browser.rawValue, via: .defaultTap))
            XCTAssertFalse(accepted(browser.rawValue, via: .listenOnly))
            XCTAssertFalse(accepted("org.mozilla.firefox", via: .defaultTap))
            prefs.removeObject(forKey: browser.preferenceKey)
        }
    }
}
