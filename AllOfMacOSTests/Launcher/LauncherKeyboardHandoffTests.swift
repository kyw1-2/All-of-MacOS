import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherKeyboardHandoffTests: XCTestCase {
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

    // Keys typed between the shortcut and a live editor are held, in order.
    func testTypingIsHeldButShortcutsAndEscapeAreNot() {
        XCTAssertTrue(Handoff.holds(keyCode: 0, modifiers: []), "a")
        XCTAssertTrue(Handoff.holds(keyCode: 0, modifiers: [.shift]), "A")
        XCTAssertTrue(Handoff.holds(keyCode: 0, modifiers: [.option]), "å")
        XCTAssertTrue(Handoff.holds(keyCode: 36, modifiers: []), "Return")
        XCTAssertTrue(Handoff.holds(keyCode: 125, modifiers: [.function, .numericPad]), "Down")
        XCTAssertFalse(Handoff.holds(keyCode: 53, modifiers: []), "Esc closes at once")
        XCTAssertFalse(Handoff.holds(keyCode: 8, modifiers: [.command]), "⌘C")
        XCTAssertFalse(Handoff.holds(keyCode: 0, modifiers: [.control]), "⌃A")
    }

    func testThePanelHoldsEarlyKeysAndReplaysThemOnce() throws {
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
        panel.sendEvent(try key("b", code: 11))
        panel.sendEvent(try key("c", code: 8, flags: [.command]))
        XCTAssertEqual(panel.heldKeys.map(\.characters), ["a", "b"], "⌘C is not held")
        XCTAssertEqual(asked, 2, "every held key asks for the query again")
        panel.releaseHeldKeys()
        XCTAssertTrue(panel.heldKeys.isEmpty)
        XCTAssertFalse(panel.holdsTyping)
        panel.holdsTyping = true
        panel.sendEvent(try key("d", code: 2))
        panel.holdsTyping = false
        XCTAssertTrue(panel.heldKeys.isEmpty, "a cancelled opening drops what it held")
    }

    func testTheControllerTakesTheKeyBeforeBuildingAndNeverHidesOnTime() throws {
        let launcher = try String(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/Views/AOMLauncherController.swift"),
                                  encoding: .utf8)
        let early = try XCTUnwrap(launcher.range(of: "panel.holdsTyping = true\n            panel.makeKeyAndOrderFront(nil)"))
        let build = try XCTUnwrap(launcher.range(of: "let hosting = NSHostingView(rootView: root)"))
        XCTAssertLessThan(early.lowerBound, build.lowerBound, "the key is taken before the content is built")
        XCTAssertTrue(launcher.contains("if entry.requestsTyping && (activatesForShow || PresetManager.isUIPreview) {"),
                      "activation only by policy")
        XCTAssertTrue(launcher.contains("panel.releaseHeldKeys()"))
        XCTAssertTrue(launcher.contains("endKeyboardHandoff(dropsHeldKeys: false)"))
        XCTAssertFalse(launcher.contains("NSApp.keyWindow === panel"),
                       "an inactive app's keyWindow can be nil while its nonactivating panel is key")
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
