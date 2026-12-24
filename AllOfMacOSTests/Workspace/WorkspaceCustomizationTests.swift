import Combine
import XCTest
@testable import AllOfMacOS

@MainActor
final class WorkspaceCustomizationTests: XCTestCase {
    private func withSettings(_ body: (UserDefaults) throws -> Void) throws {
        let name = "WorkspaceCustomizationTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    /// 9.4: Today opens on the Mac, what can be started, what AOM did and the
    /// day for everyone (with the Day alone it was a page about the weather);
    /// another card stays on once it is turned on, and what someone hid among
    /// the actions and the suggestions of the former page stays hidden.
    func testTodayStartsWithWhatTheMacAndAOMDo() throws {
        try withSettings { defaults in
            let action = WorkspaceQuickActionKind.copyText.layoutID
            defaults.set([action, "suggest.tiling", "thisMac"], forKey: AOMWorkspaceLayout.formerHiddenKey)
            let layout = AOMWorkspaceLayout(defaults: defaults)
            XCTAssertEqual(AOMWorkspaceLayout.Part.allCases.filter(layout.shows), [.thisMac, .quickActions, .work, .day])
            XCTAssertEqual(layout.customizeTitle, "Customize Today…")
            XCTAssertFalse(layout.visibleQuickActions.contains(.copyText))
            XCTAssertTrue(layout.hasHiddenSuggestions)
            layout.setHidden(AOMWorkspaceLayout.Part.recent.rawValue, false)
            XCTAssertNil(defaults.object(forKey: AOMWorkspaceLayout.formerHiddenKey))
            let next = AOMWorkspaceLayout(defaults: defaults)
            XCTAssertEqual(AOMWorkspaceLayout.Part.allCases.filter(next.shows), [.thisMac, .quickActions, .work, .day, .recent])
            XCTAssertEqual(next.customizeTitle, "Customize Today…")
            XCTAssertTrue(next.hasHiddenSuggestions)
            next.setHidden(AOMWorkspaceLayout.Part.recent.rawValue, true)
            for part in [AOMWorkspaceLayout.Part.thisMac, .quickActions, .work, .day] { next.setHidden(part.rawValue, true) }
            XCTAssertEqual(next.customizeTitle, "Add This Mac, Quick Actions and More…")
            XCTAssertFalse(AOMWorkspaceLayout(defaults: defaults).shows(.day), "hiding the Day is kept")
            next.reset()
            XCTAssertNil(defaults.object(forKey: AOMWorkspaceLayout.hiddenKey))
            XCTAssertTrue(AOMWorkspaceLayout(defaults: defaults).isDefault)
        }
    }

    /// 9.4: a choice someone saved before keeps every card it knew of as it
    /// was, and only the two it couldn't know of take their first state.
    func testAChoiceFromBeforeKeepsItsCards() throws {
        try withSettings { defaults in
            defaults.set(["quickActions", "focus", "thisMac", "suggestions", "ready"], forKey: AOMWorkspaceLayout.hiddenKey)
            let layout = AOMWorkspaceLayout(defaults: defaults)
            XCTAssertEqual(AOMWorkspaceLayout.Part.allCases.filter(layout.shows), [.work, .day, .recent])
            layout.setHidden(AOMWorkspaceLayout.Part.weather.rawValue, false)
            XCTAssertEqual(AOMWorkspaceLayout.Part.allCases.filter(AOMWorkspaceLayout(defaults: defaults).shows), [.work, .day, .weather, .recent],
                           "what was turned on since is a choice too")
        }
        XCTAssertEqual(AOMWorkspaceLayout.known(["day"], by: AOMWorkspaceLayout.Part.allCases.map(\.rawValue)), ["day"])
    }

    func testToastShowCannotUndoAnUnrelatedWindowEditEvenWithTheSameActionName() throws {
        try withSettings { defaults in
            let layout = AOMWorkspaceLayout(defaults: defaults)
            let manager = UndoManager()
            manager.groupsByEvent = false
            defer { manager.removeAllActions() }
            let id = WorkspaceQuickActionKind.copyText.layoutID
            manager.beginUndoGrouping()
            let item = try XCTUnwrap(layout.hide(id, name: "Quick Action", undoManager: manager))
            manager.endUndoGrouping()
            var unrelated = false
            manager.beginUndoGrouping()
            AOMUndo.perform("Hide Quick Action", undoManager: manager,
                            perform: { unrelated = true }, revert: { unrelated = false })
            manager.endUndoGrouping()
            manager.beginUndoGrouping()
            XCTAssertTrue(layout.show(item, undoManager: manager))
            manager.endUndoGrouping()
            XCTAssertTrue(unrelated)
            XCTAssertFalse(layout.hidden.contains(id))
            manager.undo()
            XCTAssertTrue(layout.hidden.contains(id), "Only the targeted Show is undone")
            XCTAssertTrue(unrelated)
            manager.undo()
            XCTAssertFalse(unrelated)
            manager.undo()
            XCTAssertFalse(layout.hidden.contains(id), "The original native Hide undo still works")
            XCTAssertFalse(manager.canUndo, "Show must not register another toast handoff")
        }
    }

    func testOldToastDoesNotExposeAnItemTheUserHidAgain() throws {
        try withSettings { defaults in
            let layout = AOMWorkspaceLayout(defaults: defaults)
            let id = "suggest.tiling"
            let old = try XCTUnwrap(layout.hide(id, name: "Suggestion", undoManager: nil))
            XCTAssertNil(layout.hide(id, name: "Suggestion", undoManager: nil))
            XCTAssertTrue(layout.show(old, undoManager: nil))
            let new = try XCTUnwrap(layout.hide(id, name: "Suggestion", undoManager: nil))
            XCTAssertFalse(layout.show(old, undoManager: nil))
            XCTAssertTrue(layout.hidden.contains(id))
            XCTAssertTrue(layout.show(new, undoManager: nil))
            XCTAssertFalse(layout.show(new, undoManager: nil))
            XCTAssertFalse(AOMWorkspaceLayout(defaults: defaults).hidden.contains(id))
        }
    }

    func testRestoreSuggestionsAndResetHaveDifferentScopes() throws {
        try withSettings { defaults in
            let layout = AOMWorkspaceLayout(defaults: defaults)
            layout.setHidden("suggest.tiling", true)
            layout.setHidden("suggest.automation", true)
            layout.setHidden(AOMWorkspaceLayout.Part.focus.rawValue, false)
            layout.move(.recordScreen, before: .captureArea)
            let order = layout.order
            XCTAssertTrue(layout.hasHiddenSuggestions)
            layout.restoreSuggestions()
            let next = AOMWorkspaceLayout(defaults: defaults)
            XCTAssertFalse(next.hasHiddenSuggestions)
            XCTAssertTrue(next.shows(.focus))
            XCTAssertFalse(next.shows(.recent))
            XCTAssertEqual(next.order, order)
            XCTAssertFalse(next.isDefault)
            next.reset()
            XCTAssertTrue(AOMWorkspaceLayout(defaults: defaults).isDefault)
        }
    }
}
