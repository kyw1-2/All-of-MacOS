import CoreGraphics
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Every editor is in preview mode, so even an explicit Apply cannot write.
@MainActor
final class DisplayWorkspaceSessionTests: XCTestCase {
    private func screen(_ uuid: String, _ id: UInt32, main: Bool = false) -> DisplayWorkspaceScreen {
        let target = DisplayTarget(id: uuid, displayID: id, name: "Studio Display", isBuiltIn: false)
        return DisplayWorkspaceScreen(target: target, number: Int(id), bounds: .zero, isMain: main, mirrored: false)
    }

    func testSelectionAndDraftSurviveOnlyTheSameEndpoint() throws {
        let session = DisplayWorkspaceSession(preview: true)
        let a = screen("A", 1, main: true), b = screen("B", 2)
        session.reconcile([b, a])
        XCTAssertEqual(session.selection, DisplayWorkspaceKey(a), "Prefer the main screen, not array order")
        let first = try XCTUnwrap(session.editor(for: a))
        let second = try XCTUnwrap(session.editor(for: b))
        first.receive(.init(path: .backlight, level: 25))
        second.receive(.init(path: .software, level: 80))
        first.draft = 30
        session.select(b)
        second.draft = 60
        session.reconcile([a, b])
        XCTAssertEqual(session.selection, DisplayWorkspaceKey(b))
        XCTAssertTrue(session.editor(for: a) === first)
        XCTAssertTrue(session.editor(for: b) === second)
        XCTAssertEqual(first.percent, 30)
        XCTAssertEqual(second.percent, 60)
        XCTAssertTrue(session.drafts.hasEdits)
        XCTAssertFalse(session.drafts.cleared)
        second.draft = 80
        XCTAssertTrue(session.drafts.hasEdits, "Reverting B must not clear A")
        first.draft = 25
        XCTAssertFalse(session.drafts.hasEdits)
    }

    func testSameNameOrCGIDDoesNotTransferAnEditOrAcceptLateEvents() throws {
        let session = DisplayWorkspaceSession(preview: true)
        let a = screen("A", 1, main: true), b = screen("B", 2)
        let replacement = screen("C", 2)
        session.reconcile([a, b])
        session.select(b)
        let old = try XCTUnwrap(session.editor(for: b))
        old.receive(.init(path: .combined, level: 60))
        old.draft = 91
        session.reconcile([a, replacement])
        session.select(b)
        XCTAssertEqual(session.selection, DisplayWorkspaceKey(a), "An old selection must be ignored")
        XCTAssertTrue(session.drafts.cleared)
        XCTAssertFalse(session.drafts.hasEdits)
        XCTAssertNil(session.editor(for: b))
        let current = try XCTUnwrap(session.editor(for: replacement))
        XCTAssertNil(current.baseline.level)
        current.receive(.init(path: .combined, level: 21))
        current.draft = 30
        old.draft = 60
        XCTAssertTrue(session.drafts.hasEdits, "A late event cannot clean a replacement")
        session.reconcile([a, screen("C", 3)])
        XCTAssertFalse(session.drafts.hasEdits, "A new display assignment also requires a fresh read")
        XCTAssertTrue(session.drafts.cleared)
    }

    func testRevalidationAndManualDiscardAreExplicitAndPerDevice() throws {
        let session = DisplayWorkspaceSession(preview: true)
        let a = screen("A", 1, main: true), b = screen("B", 2)
        session.reconcile([a, b])
        let first = try XCTUnwrap(session.editor(for: a))
        let second = try XCTUnwrap(session.editor(for: b))
        first.receive(.init(path: .combined, level: 45))
        second.receive(.init(path: .software, level: 70))
        first.draft = 55
        second.draft = 50
        first.receive(.init(path: .combined, level: 45))
        XCTAssertEqual(first.percent, 55)
        first.receive(.init(path: .software, level: 45))
        XCTAssertEqual(first.percent, 45)
        XCTAssertNotNil(first.problem)
        XCTAssertTrue(session.drafts.hasEdits)
        XCTAssertEqual(second.percent, 50)
        second.apply()
        XCTAssertFalse(second.applying)
        XCTAssertEqual(second.baseline.level, 70, "Preview cannot send brightness")
        session.reconcile([a, b], discardDrafts: true)
        XCTAssertFalse(session.drafts.hasEdits)
        XCTAssertFalse(session.drafts.cleared, "Manual discard is not an unexpected disconnect")
        XCTAssertFalse(session.editor(for: b) === second)
        XCTAssertEqual(DisplayBrightnessPath.software.rangeLabel, "10–100%")
        XCTAssertEqual(DisplayBrightnessPath.combined.rangeLabel, "0–100%")
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    func testSnapshotIsDeterministicAndReloadDoesNotRecreateAnEdit() throws {
        let session = DisplayWorkspaceSession(preview: true)
        session.reload()
        let screens = try XCTUnwrap(session.screens)
        XCTAssertEqual(screens.map(\.title), ["1. Studio Display", "2. Studio Display"])
        let selected = try XCTUnwrap(session.selectedScreen)
        let first = try XCTUnwrap(session.editor(for: selected))
        XCTAssertEqual(first.baseline.level, 54)
        XCTAssertEqual(first.percent, 72)
        first.draft = 76
        session.reload()
        XCTAssertEqual(session.editor(for: selected)?.percent, 76)
        session.reload(discardDrafts: true)
        XCTAssertEqual(session.editor(for: selected)?.percent, 54)
        XCTAssertFalse(session.drafts.hasEdits)
    }
    #endif
}
