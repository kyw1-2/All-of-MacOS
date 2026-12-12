import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class MouseNavigationSettingsTests: XCTestCase {
    private typealias Assist = MouseNavigationAssist

    func testBrowserChoicesAreIndependentOptInsAndFailClosed() throws {
        let name = "MouseNavigationSettingsTests-\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        for browser in Assist.Browser.allCases {
            let other: Assist.Browser = browser == .chrome ? .safari : .chrome
            XCTAssertEqual(Assist.policy(for: browser.rawValue, defaults: prefs), .native)
            prefs.set(Assist.BrowserMode.shortcuts.rawValue, forKey: browser.preferenceKey)
            guard case .keys(let keys) = Assist.policy(for: browser.rawValue, defaults: prefs) else {
                return XCTFail("Browser did not accept its own override")
            }
            XCTAssertEqual(keys.back.key, 33)
            XCTAssertEqual(keys.forward.key, 30)
            XCTAssertEqual(keys.back.flags, .maskCommand)
            XCTAssertEqual(keys.forward.flags, .maskCommand)
            XCTAssertEqual(Assist.policy(for: other.rawValue, defaults: prefs), .native)
            for value in ["native", "unknown", "SHORTCUTS", ""] {
                prefs.set(value, forKey: browser.preferenceKey)
                XCTAssertEqual(Assist.policy(for: browser.rawValue, defaults: prefs), .native)
            }
            prefs.removeObject(forKey: browser.preferenceKey)
        }
    }

    func testBrowserModesDoNotSpillIntoOtherProcessesOrReplaceEditorShortcuts() throws {
        let name = "MouseNavigationSettingsTests-\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        for browser in Assist.Browser.allCases {
            prefs.set(Assist.BrowserMode.shortcuts.rawValue, forKey: browser.preferenceKey)
        }
        for id in ["com.google.Chrome.canary", "com.apple.SafariTechnologyPreview", "org.mozilla.firefox", "com.jetbrains.intellij"] {
            XCTAssertEqual(Assist.policy(for: id, defaults: prefs), .native, id)
        }
        for id: String? in [nil, "", "com.apple.Safari.editor", "com.google.Chrome.helper", "other.editor"] {
            XCTAssertEqual(Assist.policy(for: id, defaults: prefs), .unknown)
        }
        guard case .keys(let editor) = Assist.policy(for: "com.microsoft.VSCode", defaults: prefs) else {
            return XCTFail("Missing editor policy")
        }
        XCTAssertEqual(editor.back.flags, .maskControl)
        XCTAssertNotEqual(editor.back.key, 33)
    }

    func testPausedBackgroundBrowserCannotClaimAClickOrBeRaisedAfterResolution() throws {
        let name = "MouseNavigationSettingsTests-\(UUID())"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { prefs.removePersistentDomain(forName: name) }
        let suppression = TriggerSuppression(defaults: prefs, frontmostBundleID: { "com.apple.finder" },
                                             heldModifiers: { 0 }, schedulesExpiry: false)

        for browser in Assist.Browser.allCases {
            let id = browser.rawValue
            func eligible() -> Assist.Keys? {
                Assist.eligibleKeys(for: id, defaults: prefs, suppression: suppression)
            }
            XCTAssertNil(eligible(), "Native clicks must pass through")
            prefs.set(Assist.BrowserMode.shortcuts.rawValue, forKey: browser.preferenceKey)
            let accepted = try XCTUnwrap(eligible())
            suppression.pauseApp(id)
            XCTAssertTrue(AutomationGate.allows(.mouse, suppression: suppression, defaults: prefs),
                          "The foreground check alone misses a paused background target")
            XCTAssertNil(eligible(), "A paused target must not consume the original click")
            XCTAssertNotEqual(eligible(), accepted, "A pause during resolution must cancel the raise")
            suppression.resumeApp(id)
            XCTAssertEqual(eligible(), accepted)
            prefs.removeObject(forKey: browser.preferenceKey)
            XCTAssertNil(eligible(), "Restoring native mode also cancels a pending raise")
        }
    }

    func testTargetEligibilityIsCheckedBeforeAcceptanceRaiseAndDispatch() throws {
        let url = AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Services/MouseNavigationAssist.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        var remaining = source[...]
        for checkpoint in ["static func handle(", "eligibleKeys(for: bundleID)",
                           "PointerNavigationTarget.resolve(at: point, expected: owner)", "eligibleKeys(for: bundleID)",
                           "PointerNavigationTarget.bringForward(target)", "eligibleKeys(for: bundleID)",
                           "guard ready, target.isFocused()", "send(key: stroke.key"] {
            let match = try XCTUnwrap(remaining.range(of: checkpoint), "Missing or out of order: \(checkpoint)")
            remaining = remaining[match.upperBound...]
        }
    }

    func testClickSummaryRespectsBothMouseFormatsAndTheMonitorsGlobalReservationRule() {
        let back = Trigger(name: "Scoped", input: .mouseButton(.button4), appBundleID: "other.app")
        var forward = Trigger(name: "Modified", input: .mouse(.init(button: 4, kind: .longPress)))
        forward.requiredModifiers = NSEvent.ModifierFlags.option.rawValue
        let wheel = Trigger(name: "Wheel", input: .mouse(.init(button: 3, kind: .scrollRight)))
        XCTAssertTrue(MouseNavigationSetup.clickSummary([back, forward]).contains("both buttons"))
        XCTAssertTrue(MouseNavigationSetup.clickSummary([forward, wheel]).contains("Only Back"))
        forward.isEnabled = false
        XCTAssertTrue(MouseNavigationSetup.clickSummary([back, forward]).contains("Only Forward"))
        XCTAssertEqual(MouseNavigationSetup.clickSummary([wheel, forward]), MouseNavigationSetup.clickSummary([]))
    }

    func testKeyDiagnosticReadsAssignmentsWithoutFiringOrReplacingThem() {
        let monitor = KeyboardMonitor(systemMonitoringEnabled: false)
        var back = Trigger(name: "Back", input: .keyboardShortcut(.init(keyCode: 123, modifiers: .control)))
        var action = TriggerAction(actionType: .sendKeyStroke)
        action.parameters.shortcutKeyCode = 33
        action.parameters.shortcutModifiers = NSEvent.ModifierFlags.command.rawValue
        back.actions = [action]
        var safari = Trigger(name: "Fixed", input: back.input, appBundleID: Assist.Browser.safari.rawValue)
        action.parameters.targetApplicationBundleID = "other.app"
        safari.actions = [action]
        var forward = Trigger(name: "Forward", input: .keyboardShortcut(.init(keyCode: 124, modifiers: .control)))
        action.parameters.shortcutKeyCode = 30
        action.parameters.targetApplicationBundleID = nil
        forward.actions = [action]
        monitor.onFire = { _ in XCTFail("Read-only diagnosis must not execute triggers") }
        monitor.registeredTriggers = [back, safari, forward]
        XCTAssertEqual(MouseNavigationSetup.keySummary(for: .chrome, monitor: monitor), "⌃←: Back, ⌃→: Forward")
        XCTAssertEqual(MouseNavigationSetup.keySummary(for: .safari, monitor: monitor), "⌃←: Fixed app, ⌃→: Forward")
        XCTAssertEqual(monitor.registeredTriggers, [back, safari, forward])
        monitor.registeredTriggers = [back, back]
        XCTAssertEqual(MouseNavigationSetup.keySummary(for: .chrome, monitor: monitor), "⌃←: Multiple triggers, ⌃→: Unassigned")
        var double = back
        double.pressCount = 2
        XCTAssertEqual(MouseNavigationSetup.assignment([double]), "Double press only")
        XCTAssertEqual(MouseNavigationSetup.assignment([back, double]), "Back (+ ×2)")
        back.actions[0].isEnabled = false
        XCTAssertEqual(MouseNavigationSetup.assignment([back]), "No action")
    }

    func testSettingsSearchFindsTheRoutingControlsInEnglishAndKorean() {
        let index = SettingsSearch.Index(SettingsCatalog.items(sheet: .constant(nil)))
        for text in ["마우스 뒤로가기", "크롬 뒤로", "사파리 앞으로", "UGREEN", "Chrome side button", "Safari back", "⌘["] {
            let rows = index.sections(query: text, category: .general).flatMap(\.items)
            XCTAssertTrue(rows.contains { $0.id == "mouseNavigationAssist" && $0.category == .automation }, text)
        }
    }
}
