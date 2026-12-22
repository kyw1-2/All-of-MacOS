import AppKit
import AOMCore
import Combine
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 08-2, 09-1): what AOM looked at twice a second, all day.
@MainActor
final class AOM92WatchTests: XCTestCase {
    // MARK: Someone at the screen

    func testTheScreenIsInUseUntilTheMacSleepsOrLocks() {
        let workspace = NotificationCenter(), session = NotificationCenter()
        let use = AOMScreenUse(workspace: workspace, session: session)
        XCTAssertTrue(use.isInUse)
        let locked = Notification.Name("com.apple.screenIsLocked"), unlocked = Notification.Name("com.apple.screenIsUnlocked")
        session.post(name: locked, object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertFalse(use.isInUse, "the displays are on, the lock is still there")
        session.post(name: unlocked, object: nil)
        XCTAssertTrue(use.isInUse)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        XCTAssertFalse(use.isInUse, "awake with the displays off")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertTrue(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertFalse(use.isInUse)
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(use.isInUse)
    }

    func testAFollowerHearsOfEachChangeOnce() {
        let workspace = NotificationCenter(), use = AOMScreenUse(workspace: workspace, session: NotificationCenter())
        var heard: [Bool] = []
        let follower = use.$isInUse.sink { heard.append($0) }
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(heard, [true, false, true])
        follower.cancel()
    }

    // MARK: Password fields

    func testOnlyAChordAHotKeyCanHoldNeedsTheWatch() {
        func trigger(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> Trigger {
            Trigger(name: "key", input: .keyboardShortcut(KeyboardShortcut(keyCode: code, modifiers: modifiers)))
        }
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([]))
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([trigger(122, []), trigger(4, [.function]), trigger(4, [.shift])]))
        XCTAssertFalse(KeyboardMonitor.hasSecureStandIns([trigger(4, [.command, .function])]), "no hot key has fn")
        XCTAssertTrue(KeyboardMonitor.hasSecureStandIns([trigger(122, []), trigger(4, [.option])]))
    }

    func testANewPageOfBindingsKeepsWhatIsTrueOfThePasswordField() {
        let book = KeyChordBook(now: .init(recordsShortcut: { false }, isOn: { true }, allowsTriggers: { true }, front: { nil }, escapeCloses: { false }))
        let chord = KeyTapChord(KeyboardShortcut(keyCode: 4, modifiers: [.command]))
        var page = KeyChordBook.Page()
        page.builtins = [chord]
        book.write { $0.secureInput = true }
        book.turn(to: page)
        book.write { XCTAssertTrue($0.secureInput); XCTAssertEqual($0.builtins, [chord]) }
    }
}
