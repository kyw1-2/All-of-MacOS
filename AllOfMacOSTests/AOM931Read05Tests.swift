import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.3.1: what a full read of the shared services and controls put right.
@MainActor
final class AOM931Read05Tests: XCTestCase {
    /// Settings names the automations that share a key, by those that are on now.
    func testOnlyAutomationsThatAreOnHaveAKey() {
        let shortcut = KeyboardShortcut(keyCode: 9, modifiers: [.command, .shift])
        let on = Trigger(name: "Paste", input: .keyboardShortcut(shortcut))
        var off = Trigger(name: "Old", input: .keyboardShortcut(shortcut))
        off.isEnabled = false
        let other = Trigger(name: "Displays", input: .systemEvent(.displayChanged))
        XCTAssertEqual(AOMKey.automationKeys([on, off, other]), [.init(name: "Automation: Paste", shortcut: shortcut)])
        XCTAssertEqual(AOMKey.automationKeys([]), [])
    }
}
