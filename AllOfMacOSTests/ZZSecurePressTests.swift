import AppKit
import Carbon
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Throwaway: real key presses while a password box has the keys.
@MainActor
final class ZZSecurePressTests: XCTestCase {
    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            autoreleasepool {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
            }
        }
    }

    private func press(_ code: CGKeyCode, _ flags: CGEventFlags) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)!
            event.flags = flags
            event.post(tap: .cghidEventTap)
            pump(0.15)
        }
    }

    func testPressesWhileAPasswordBoxHasTheKeys() throws {
        NSApplication.shared.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 400, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let box = NSSecureTextField(frame: CGRect(x: 20, y: 40, width: 300, height: 24))
        window.contentView?.addSubview(box)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        pump(1)
        window.makeFirstResponder(box)
        pump(0.5)
        let own = IsSecureEventInputEnabled()
        if !own { EnableSecureEventInput() }
        defer { if !own { DisableSecureEventInput() }; window.close() }
        print("SECURE box has the keys \(own), secure \(IsSecureEventInputEnabled()), active \(NSApp.isActive), post \(CGPreflightPostEventAccess()), locked \(ScreenLock.isLocked)")
        let password = KeyboardShortcut(keyCode: 35, modifiers: [.control, .option]), ulanzi = KeyboardShortcut(keyCode: 17, modifiers: [.control, .option, .command])
        var heard: [String] = []
        let keys = SecureInputHotKeys(shortcuts: { [password, ulanzi] }, handle: { heard.append("\($0.keyCode) \($1 ? "down" : "up")") }, cancel: {})
        defer { keys.stop() }
        func both(_ step: String) -> [String] {
            heard = []
            press(35, [.maskControl, .maskAlternate]); press(17, [.maskControl, .maskAlternate, .maskCommand]); pump(0.3)
            print("SECURE \(step): \(heard) box \(box.stringValue.count)")
            return heard
        }
        let all = ["35 down", "35 up", "17 down", "17 up"]
        pump(1.5)
        XCTAssertEqual(both("first"), all)
        let center = NSWorkspace.shared.notificationCenter
        for (away, back) in [(NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification), (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification)] {
            center.post(name: away, object: nil); pump(0.5)
            XCTAssertEqual(both("away"), [])
            center.post(name: back, object: nil); pump(1.2)
            XCTAssertEqual(both("back"), all)
        }
        // Another app comes in front and this one again.
        center.post(name: NSWorkspace.didActivateApplicationNotification, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        pump(0.8)
        XCTAssertEqual(both("after an app switch"), all)
        XCTAssertEqual(box.stringValue, "", "nothing was typed into the box")
    }
}
