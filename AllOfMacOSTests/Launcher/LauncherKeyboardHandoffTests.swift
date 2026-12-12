import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherKeyboardHandoffTests: XCTestCase {
    typealias Handoff = LauncherKeyboardHandoff

    func testAllVisibleEntryPointsConstructAnActivatingPanelButInvisibleCommandsDoNot() {
        for entry in [Handoff.Entry.globalShortcut, .open] {
            XCTAssertTrue(entry.requestsTyping)
            XCTAssertFalse(entry.style.contains(.nonactivatingPanel))
        }
        XCTAssertTrue(Handoff.Entry.hiddenCommand.style.contains(.nonactivatingPanel))
        var hidden = Handoff(ticket: 4, origin: 2, kept: false, entry: .hiddenCommand)
        XCTAssertEqual(hidden.step(current: 4, own: 1, front: 1, active: true, ownsKey: true,
                                   queryReady: true, blocked: false), .cancel)
    }

    func testLateEditorAndTransientResignOnFreshAndKeptGlobalAndMenuOpens() {
        for entry in [Handoff.Entry.globalShortcut, .open] {
            for kept in [false, true] {
                var request = Handoff(ticket: 5, origin: 1, kept: kept, entry: entry)
                func step(_ key: Bool, ready: Bool) -> Handoff.Step {
                    request.step(current: 5, own: 2, front: 2, active: true, ownsKey: key,
                                 queryReady: ready, blocked: false)
                }
                XCTAssertEqual(step(true, ready: false), .focusQuery, "hosting view is not the editor")
                XCTAssertEqual(step(false, ready: false), .makeKey, "only once during a transient resignation")
                XCTAssertEqual(step(false, ready: true), .wait, "editor without key ownership")
                XCTAssertEqual(step(true, ready: false), .focusQuery, "control attached, editor still missing")
                XCTAssertEqual(step(true, ready: true), .reveal)
            }
        }
    }

    func testGoingBackToTheOriginAfterActivationOrChangingTicketCancelsLateFocus() {
        var request = Handoff(ticket: 5, origin: 1, kept: true)
        XCTAssertEqual(request.step(current: 5, own: 2, front: 1, active: false, ownsKey: false,
                                    queryReady: false, blocked: false), .wait)
        XCTAssertEqual(request.step(current: 5, own: 2, front: 2, active: true, ownsKey: true,
                                    queryReady: false, blocked: false), .focusQuery)
        for front: pid_t in [1, 3] {
            XCTAssertEqual(request.step(current: 5, own: 2, front: front, active: true, ownsKey: true,
                                        queryReady: true, blocked: false), .cancel)
        }
        XCTAssertEqual(request.step(current: 6, own: 2, front: 2, active: true, ownsKey: true,
                                    queryReady: true, blocked: false), .cancel)
        XCTAssertEqual(request.step(current: 5, own: 2, front: 2, active: true, ownsKey: true,
                                    queryReady: false, blocked: false, expired: true), .cancel)
    }

    func testHotkeyDoesNotRevealUntilBothAppAndPanelHaveTheKeyboard() {
        for kept in [false, true] {
            var request = Handoff(ticket: 7, origin: 33, kept: kept)
            func step(_ front: pid_t?, active: Bool, key: Bool) -> Handoff.Step {
                request.step(current: 7, own: 44, front: front, active: active, ownsKey: key, queryReady: true, blocked: false)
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
        XCTAssertEqual(current.step(current: 12, own: 1, front: 1, active: true, ownsKey: true, queryReady: true, blocked: false), .reveal)
        var stale = Handoff(ticket: 11, origin: 2, kept: false)
        XCTAssertEqual(stale.step(current: 12, own: 1, front: 1, active: true, ownsKey: true, queryReady: true, blocked: false), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 3, active: false, ownsKey: false, queryReady: true, blocked: false), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false, queryReady: true, blocked: true), .cancel)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false, queryReady: true, blocked: false), .makeKey)
        XCTAssertEqual(stale.step(current: 11, own: 1, front: 1, active: true, ownsKey: false,
                                  queryReady: true, blocked: false, expired: true), .cancel)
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
