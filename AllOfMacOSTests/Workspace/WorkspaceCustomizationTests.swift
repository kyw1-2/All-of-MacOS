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

    func testFormerRecentSwitchAndSectionVisibilityResolveToOneChoice() throws {
        for legacyOn in [true, false] {
            for hidden in [true, false] {
                try withSettings { defaults in
                    defaults.set(legacyOn, forKey: AOMWorkspaceLayout.legacyRecentKey)
                    let key = AOMWorkspaceLayout.Part.recent.rawValue
                    defaults.set(hidden ? [key] : [], forKey: AOMWorkspaceLayout.hiddenKey)
                    let layout = AOMWorkspaceLayout(defaults: defaults)
                    XCTAssertEqual(layout.shows(.recent), legacyOn && !hidden)
                    layout.setHidden(key, layout.shows(.recent))
                    XCTAssertNil(defaults.object(forKey: AOMWorkspaceLayout.legacyRecentKey))
                    XCTAssertEqual(AOMWorkspaceLayout(defaults: defaults).shows(.recent), !legacyOn || hidden)
                }
            }
        }
    }

    func testShowOnWorkspaceRevealsTheActualTileInOneUndoableStep() throws {
        try withSettings { defaults in
            let layout = AOMWorkspaceLayout(defaults: defaults)
            layout.setHidden(AOMWorkspaceLayout.Part.productivity.rawValue, true)
            layout.setHidden(AOMWorkspaceLayout.tileID(.files), true)
            layout.setHidden(AOMWorkspaceLayout.tileID(.focus), true)
            let before = layout.state
            let manager = UndoManager()
            manager.groupsByEvent = false
            var updates = 0
            let observation = layout.objectWillChange.sink { updates += 1 }
            defer { observation.cancel(); manager.removeAllActions() }
            XCTAssertFalse(layout.showsTile(.audio), "A tile isn't visible if its parent is off")
            manager.beginUndoGrouping()
            layout.change("Show Tile", undoManager: manager) { $0.setTile(.files, visible: true) }
            manager.endUndoGrouping()
            XCTAssertEqual(updates, 1, "The parent, section and tile must publish together")
            XCTAssertTrue(layout.showsTile(.files))
            XCTAssertFalse(layout.showsTile(.focus), "A different hidden item must stay hidden")
            XCTAssertTrue(AOMWorkspaceLayout(defaults: defaults).showsTile(.files))
            manager.undo()
            XCTAssertEqual(layout.state, before)
            XCTAssertEqual(AOMWorkspaceLayout(defaults: defaults).state, before)
            manager.redo()
            XCTAssertTrue(layout.showsTile(.files))
            layout.setTile(.files, visible: false)
            XCTAssertFalse(layout.showsTile(.files))
            XCTAssertTrue(layout.state.toolGroups)
        }
    }

    func testRestoreSuggestionsAndResetHaveDifferentScopes() throws {
        try withSettings { defaults in
            defaults.set(true, forKey: AOMWorkspaceLayout.groupsKey)
            defaults.set(true, forKey: AOMWorkspaceLayout.singleColumnKey)
            let layout = AOMWorkspaceLayout(defaults: defaults)
            layout.setHidden("suggest.tiling", true)
            layout.setHidden("suggest.automation", true)
            layout.setHidden(AOMWorkspaceLayout.tileID(.tiling), true)
            layout.move(.recordScreen, before: .captureArea)
            let order = layout.order
            XCTAssertTrue(layout.hasHiddenSuggestions)
            layout.restoreSuggestions()
            let next = AOMWorkspaceLayout(defaults: defaults)
            XCTAssertFalse(next.hasHiddenSuggestions)
            XCTAssertFalse(next.showsTile(.tiling))
            XCTAssertTrue(next.state.singleColumn)
            XCTAssertTrue(next.state.toolGroups)
            XCTAssertEqual(next.order, order)
            XCTAssertFalse(next.isDefault)
            next.reset()
            XCTAssertTrue(AOMWorkspaceLayout(defaults: defaults).isDefault)
        }
    }
}
