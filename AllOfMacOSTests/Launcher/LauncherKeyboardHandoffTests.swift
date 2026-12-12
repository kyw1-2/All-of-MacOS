import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherKeyboardHandoffTests: XCTestCase {
    typealias Handoff = LauncherKeyboardHandoff

    func testGlobalShortcutConstructsAnActivatingPanelInsteadOfChangingItsStyleLater() {
        XCTAssertFalse(Handoff.style(globalShortcut: true).contains(.nonactivatingPanel))
        XCTAssertTrue(Handoff.style(globalShortcut: false).contains(.nonactivatingPanel))
    }

    func testHotkeyDoesNotRevealUntilBothAppAndPanelHaveTheKeyboard() {
        for kept in [false, true] {
            var request = Handoff(ticket: 7, origin: 33, kept: kept)
            func step(_ front: pid_t?, active: Bool, key: Bool) -> Handoff.Step {
                request.step(current: 7, own: 44, front: front, active: active, ownsKey: key, blocked: false)
            }
            XCTAssertEqual(step(33, active: false, key: true), .wait, "a locally key panel is not enough")
            XCTAssertEqual(step(33, active: true, key: true), .wait, "the previous app is still receiving keys")
            XCTAssertEqual(step(nil, active: true, key: true), .wait)
            XCTAssertEqual(step(44, active: false, key: true), .wait)
            XCTAssertEqual(step(44, active: true, key: false), .makeKey)
            XCTAssertEqual(step(44, active: true, key: false), .wait, "never fight another responder")
            XCTAssertEqual(step(44, active: true, key: true), .reveal)
        }
    }

    func testAlreadyActiveReopenIsImmediateButStaleOrDeniedHandoffsAreCancelled() {
        var current = Handoff(ticket: 12, origin: 1, kept: true)
        XCTAssertEqual(current.step(current: 12, own: 1, front: 1, active: true, ownsKey: true, blocked: false), .reveal)
        var stale = Handoff(ticket: 11, origin: 2, kept: false)
        XCTAssertEqual(stale.step(current: 12, own: 1, front: 1, active: true, ownsKey: true, blocked: false), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 3, active: false, ownsKey: false, blocked: false), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false, blocked: true), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false, blocked: false), .makeKey)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false,
                                  blocked: false, expired: true), .cancel)
    }

    func testFocusLeavesActionsRecordingSheetAndCompositionAlone() {
        XCTAssertTrue(Handoff.canFocusQuery(searchable: true, actions: false, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: true, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: false, actions: false, editing: false, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: false, editing: true, hasSheet: false))
        XCTAssertFalse(Handoff.canFocusQuery(searchable: true, actions: false, editing: false, hasSheet: true))
    }

    func testNativeFallbackTargetsOnlyAnUnambiguousEditableField() {
        let root = NSView()
        let group = NSView()
        root.addSubview(NSTextField(labelWithString: "Recent Searches"))
        root.addSubview(group)
        let field = NSTextField(string: "창 배치")
        group.addSubview(field)
        XCTAssertTrue(Handoff.queryField(in: root) === field)
        XCTAssertEqual(field.stringValue, "창 배치")
        group.isHidden = true
        XCTAssertNil(Handoff.queryField(in: root))
        group.isHidden = false
        field.isEnabled = false
        XCTAssertNil(Handoff.queryField(in: root))
        field.isEnabled = true
        root.addSubview(NSTextField(string: "Second field"))
        XCTAssertNil(Handoff.queryField(in: root))
    }
}
