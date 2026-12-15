import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class LauncherKeyboardHandoffTests: XCTestCase {
    func testLauncherTransitionSuppressesOnlyItsShortReopenWindow() {
        var gate = AOMOverlayActivation.LauncherReopenGate()
        XCTAssertFalse(gate.suppressesReopen(now: 10))
        let open = gate.begin()
        XCTAssertTrue(gate.suppressesReopen(now: 10.8), "a slow host build is still in handoff")
        XCTAssertTrue(gate.finish(open, now: 10.8))
        XCTAssertTrue(gate.suppressesReopen(now: 11.0))
        XCTAssertFalse(gate.suppressesReopen(now: 11.11), "Dock reopen works 300 ms after ordering finishes")

        let close = gate.begin()
        XCTAssertNotEqual(open, close)
        XCTAssertFalse(gate.finish(open, now: 11.2), "an old handoff must not end the current one")
        XCTAssertTrue(gate.suppressesReopen(now: 12.0))
        XCTAssertTrue(gate.finish(close, now: 12.0))
        XCTAssertFalse(gate.finish(close, now: 12.2), "delayed probes must not extend the deadline")
        XCTAssertTrue(gate.suppressesReopen(now: 12.29))
        XCTAssertFalse(gate.suppressesReopen(now: 12.31))

        let final = gate.begin()
        gate.cancel()
        XCTAssertNotEqual(gate.generation, final, "an explicit open invalidates previously scheduled repairs")
        XCTAssertFalse(gate.finish(final, now: 13), "a late finish cannot rearm after the explicit open")
        XCTAssertFalse(gate.suppressesReopen(now: 13))
    }

    @MainActor
    func testLauncherCancelDoesNotActivateSelfCurrentOrAnotherApp() {
        func restores(_ target: pid_t, front: pid_t?, action: Bool = false) -> Bool {
            AOMLauncherController.shouldActivateOnDismiss(target: target, front: front, own: 100, runningAction: action)
        }
        XCTAssertFalse(restores(100, front: 200))
        XCTAssertFalse(restores(100, front: 200, action: true))
        XCTAssertFalse(restores(200, front: 200), "the nonactivating panel left this app in front")
        XCTAssertFalse(restores(200, front: 300), "do not undo a switch made while the panel was closing")
        XCTAssertFalse(restores(200, front: nil), "unknown foreground is not permission to activate")
        XCTAssertTrue(restores(200, front: 100), "return real focus when AOM had taken it")
        XCTAssertTrue(restores(200, front: 300, action: true), "an explicit action may need its reviewed target")
    }

    typealias Handoff = LauncherKeyboardHandoff

    // 7.53: every entry is a nonactivating panel (Raycast, Alfred): keys go to
    // it without AOM becoming the active app, and the main window stays put.
    func testEveryEntryIsANonactivatingPanelAndHiddenCommandsNeverHandOff() {
        for entry in [Handoff.Entry.globalShortcut, .open, .hiddenCommand] {
            XCTAssertTrue(entry.style.contains(.nonactivatingPanel))
        }
        XCTAssertTrue(Handoff.Entry.globalShortcut.requestsTyping)
        XCTAssertTrue(Handoff.Entry.open.requestsTyping)
        var hidden = Handoff(ticket: 4, origin: 2, kept: false, entry: .hiddenCommand)
        XCTAssertEqual(hidden.step(current: 4, own: 1, front: 1, ownsKey: true, queryReady: true, blocked: false), .cancel)
    }

    // The app behind staying in front is the normal case now, not a wait.
    func testTheKeyAloneDecidesWhileTheAppBehindStaysInFront() {
        for entry in [Handoff.Entry.globalShortcut, .open] {
            for kept in [false, true] {
                var request = Handoff(ticket: 5, origin: 1, kept: kept, entry: entry)
                func step(_ key: Bool, ready: Bool, front: pid_t? = 1) -> Handoff.Step {
                    request.step(current: 5, own: 2, front: front, ownsKey: key, queryReady: ready, blocked: false)
                }
                XCTAssertEqual(step(false, ready: false), .makeKey)
                XCTAssertEqual(step(true, ready: false), .focusQuery, "hosting view is not the editor")
                XCTAssertEqual(step(true, ready: true), .reveal)
                XCTAssertEqual(step(true, ready: true, front: 2), .reveal, "activated by policy (a pinned app)")
                XCTAssertEqual(step(true, ready: true, front: nil), .reveal)
            }
        }
    }

    // 7.47.1 asked for the key once and then waited; AppKit handing the key to
    // AOM's main window a second time left the launcher waiting until it hid.
    func testTheKeyIsTakenBackSeveralTimesThenNoLonger() {
        var request = Handoff(ticket: 9, origin: 1, kept: false)
        for _ in 0..<Handoff.keyAttempts {
            XCTAssertEqual(request.step(current: 9, own: 2, front: 1, ownsKey: false, queryReady: false, blocked: false), .makeKey)
            XCTAssertEqual(request.step(current: 9, own: 2, front: 1, ownsKey: true, queryReady: false, blocked: false), .focusQuery)
        }
        XCTAssertEqual(request.step(current: 9, own: 2, front: 1, ownsKey: false, queryReady: false, blocked: false), .wait,
                       "never an endless fight over the key")
    }

    func testOnlyARealSwitchAStaleTicketOrABlockCancels() {
        var request = Handoff(ticket: 5, origin: 1, kept: true)
        XCTAssertEqual(request.step(current: 5, own: 2, front: 3, ownsKey: true, queryReady: true, blocked: false), .cancel,
                       "a third app came forward: the person switched away")
        var stale = Handoff(ticket: 5, origin: 1, kept: true)
        XCTAssertEqual(stale.step(current: 6, own: 2, front: 1, ownsKey: true, queryReady: true, blocked: false), .cancel)
        var blocked = Handoff(ticket: 5, origin: 1, kept: true)
        XCTAssertEqual(blocked.step(current: 5, own: 2, front: 1, ownsKey: true, queryReady: true, blocked: true), .cancel)
    }

    // Running out of time shows a panel that has the key; it never hides it.
    func testExpiryRevealsAKeyPanelAndClosesOnlyOneWithoutTheKey() {
        var owned = Handoff(ticket: 3, origin: 1, kept: false)
        XCTAssertEqual(owned.step(current: 3, own: 2, front: 1, ownsKey: true, queryReady: false, blocked: false, expired: true), .reveal)
        var lost = Handoff(ticket: 3, origin: 1, kept: false)
        XCTAssertEqual(lost.step(current: 3, own: 2, front: 1, ownsKey: false, queryReady: false, blocked: false, expired: true), .cancel)
        // The probe after a prepared reveal comes without the deadline flag:
        // it must still reveal, not go back to waiting for the editor.
        XCTAssertEqual(owned.step(current: 3, own: 2, front: 1, ownsKey: true, queryReady: false, blocked: false), .reveal)
    }

    // Pure model: which early keys are held, taken back, dropped or passed on.
    func testOnlyCharactersAreHeldAndKeysThatRunOrMoveAreDropped() {
        func kind(_ code: UInt16, _ text: String?, _ flags: NSEvent.ModifierFlags = []) -> Handoff.EarlyKey {
            Handoff.earlyKey(keyCode: code, modifiers: flags, characters: text)
        }
        XCTAssertEqual(kind(0, "a"), .text)
        XCTAssertEqual(kind(0, "A", [.shift]), .text)
        XCTAssertEqual(kind(0, "å", [.option]), .text)
        XCTAssertEqual(kind(49, " "), .text, "Space")
        XCTAssertEqual(kind(15, "r"), .text, "ㄱ on the 2-Set layout arrives as its key; the input method composes it")
        XCTAssertEqual(kind(51, "\u{7F}"), .erase, "Delete")
        XCTAssertEqual(kind(36, "\r"), .drop, "Return runs a row")
        XCTAssertEqual(kind(76, "\u{3}"), .drop, "keypad Enter")
        XCTAssertEqual(kind(48, "\t"), .drop, "Tab moves")
        XCTAssertEqual(kind(125, "\u{F701}", [.function, .numericPad]), .drop, "Down")
        XCTAssertEqual(kind(117, "\u{F728}", [.function]), .drop, "Forward Delete")
        XCTAssertEqual(kind(0, nil), .drop, "no characters")
        XCTAssertEqual(kind(53, "\u{1B}"), .pass, "Esc closes at once")
        XCTAssertEqual(kind(8, "c", [.command]), .pass, "⌘C")
        XCTAssertEqual(kind(0, "a", [.control]), .pass, "⌃A")
    }

    // Pure model: order, Delete, drops, and no replay without the live editor.
    func testEarlyKeysReachOnlyTheLiveEditorAndInOrder() {
        var keys = LauncherEarlyKeys<String>()
        XCTAssertEqual(keys.receive("a", .text, editorLive: false), [])
        XCTAssertEqual(keys.receive("⏎", .drop, editorLive: false), [], "Return is not held")
        XCTAssertEqual(keys.receive("⇥", .drop, editorLive: false), [], "Tab is not held")
        XCTAssertEqual(keys.receive("b", .text, editorLive: false), [])
        XCTAssertEqual(keys.receive("x", .text, editorLive: false), [])
        XCTAssertEqual(keys.receive("⌫", .erase, editorLive: false), [], "Delete takes back the held x")
        XCTAssertEqual(keys.held, ["a", "b"])
        XCTAssertEqual(keys.receive("c", .text, editorLive: true), ["a", "b", "c"], "held keys first, then the new one")
        XCTAssertEqual(keys.held, [])
        XCTAssertEqual(keys.receive("⌫", .erase, editorLive: false), [], "nothing held: Delete reaches nothing")
        XCTAssertEqual(keys.finish(editorLive: true), [])

        var expired = LauncherEarlyKeys<String>()
        _ = expired.receive("q", .text, editorLive: false)
        XCTAssertEqual(expired.finish(editorLive: false), [], "a reveal without the editor replays nothing")
        XCTAssertEqual(expired.held, [])

        var moved = LauncherEarlyKeys<String>()
        _ = moved.receive("q", .text, editorLive: false)
        moved.discard()
        XCTAssertEqual(moved.finish(editorLive: true), [], "focus moved away: dropped, not typed later")

        var many = LauncherEarlyKeys<Int>()
        for key in 0..<(Handoff.heldLimit + 10) { _ = many.receive(key, .text, editorLive: false) }
        XCTAssertEqual(many.held.count, Handoff.heldLimit)
    }

    // A real AppKit panel with no query editor attached: early keys are held,
    // Return and Tab are dropped, and finishing (the expiry reveal) types
    // nothing anywhere.
    func testAPanelWithoutTheEditorHoldsAndThenDropsEverything() throws {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 500, height: 152)
        let panel = AOMLauncherPanel(contentRect: rect, styleMask: Handoff.Entry.globalShortcut.style, backing: .buffered, defer: true)
        panel.contentView = NSView(frame: rect)
        var asked = 0
        panel.onHeldKey = { asked += 1 }
        panel.holdsTyping = true
        func key(_ text: String, code: UInt16, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: panel.windowNumber, context: nil, characters: text,
                                           charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        panel.sendEvent(try key("a", code: 0))
        panel.sendEvent(try key("\r", code: 36))
        panel.sendEvent(try key("\t", code: 48))
        panel.sendEvent(try key("b", code: 11))
        XCTAssertEqual(panel.heldKeys.map(\.characters), ["a", "b"], "Return and Tab are dropped")
        XCTAssertEqual(asked, 2, "only held characters ask for the query again")
        XCTAssertFalse(panel.queryOwnsEditor)
        XCTAssertEqual(panel.finishHolding(), 0, "no editor: nothing is typed")
        XCTAssertTrue(panel.heldKeys.isEmpty)
        XCTAssertFalse(panel.holdsTyping)
        panel.holdsTyping = true
        panel.sendEvent(try key("d", code: 2))
        panel.discardHeldKeys()
        XCTAssertTrue(panel.heldKeys.isEmpty, "focus moved away: dropped")
    }

    func testFocusLeavesActionsRecordingSheetAndCompositionAlone() {
        XCTAssertTrue(Handoff.canFocusQuery(searchable: true, actions: false, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: true, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: false, actions: false, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: false, editing: true, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: false, editing: false, hasSheet: true))
    }

    func testNativeLookupStaysInsideTheTrackedQueryEvenWithAnotherEditor() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 500))
        let group = NSView(frame: NSRect(x: 8, y: 30, width: 600, height: 42))
        root.addSubview(NSTextField(labelWithString: "Recent Searches"))
        root.addSubview(group)
        let marker = NSView(frame: group.bounds)
        group.addSubview(marker)
        let field = NSTextField(string: "창 배치")
        field.frame = group.bounds
        group.addSubview(field)
        let other = NSTextField(string: "Second field")
        other.frame = NSRect(x: 0, y: 200, width: 300, height: 32)
        root.addSubview(other)
        XCTAssertTrue(Handoff.queryField(in: root, at: marker) === field)
        XCTAssertEqual(field.stringValue, "창 배치")
        group.isHidden = true
        XCTAssertNil(Handoff.queryField(in: root, at: marker))
        group.isHidden = false
        field.isEnabled = false
        XCTAssertNil(Handoff.queryField(in: root, at: marker))
        field.isEnabled = true
        other.frame = group.frame
        XCTAssertNil(Handoff.queryField(in: root, at: marker), "ambiguous overlapping controls")
        marker.removeFromSuperview()
        XCTAssertNil(Handoff.queryField(in: root, at: marker))
    }

    func testWaitingForFieldEditorAndPreservingNonSearchRoutesAreDistinct() {
        _ = NSApplication.shared
        let rect = NSRect(x: 0, y: 0, width: 500, height: 152)
        let panel = AOMLauncherPanel(contentRect: rect, styleMask: Handoff.Entry.open.style, backing: .buffered, defer: true)
        let root = NSView(frame: rect)
        panel.contentView = root
        XCTAssertFalse(panel.readyForPresentation, "no marker attached")
        let marker = LauncherQueryAnchor.Marker(frame: rect)
        marker.focus = {}
        root.addSubview(marker)
        let field = NSTextField(string: "draft")
        field.frame = rect
        root.addSubview(field)
        XCTAssertFalse(panel.queryOwnsEditor, "a field without its active editor does not count")
        XCTAssertFalse(panel.readyForPresentation)
        marker.wantsQuery = false
        XCTAssertTrue(panel.readyForPresentation, "confirmed non-search screens keep their own keys")
        marker.removeFromSuperview()
        XCTAssertFalse(panel.readyForPresentation, "detached controls must not satisfy a later presentation")
    }
}
