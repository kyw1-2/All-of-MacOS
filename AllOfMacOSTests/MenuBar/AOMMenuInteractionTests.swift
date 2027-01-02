import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class AOMMenuInteractionTests: XCTestCase {
    func testSavedHistoryActionPreservesIntentOrDisablesWithoutOpeningHistory() {
        var calls: [String] = []
        func feature(_ id: String, _ title: String) -> AOMFeatureCommand {
            AOMFeatureCommand(id: id, title: title, symbol: "circle") { calls.append(id) }
        }
        let open = feature("clipboard.open", "Open History")
        let blocked = AOMMenuCommandCatalog.historyCommand([open])
        XCTAssertEqual(blocked.id, "clip.pause")
        XCTAssertFalse(blocked.isEnabled)
        XCTAssertNil(blocked.isOn, "never claim a saving state with a checkmark")
        let menu = AOMMenuCommandTarget.shared.item(blocked, title: "Custom")
        XCTAssertFalse(menu.isEnabled)
        XCTAssertNil(menu.action)
        XCTAssertNil(menu.representedObject)
        blocked.run()
        XCTAssertEqual(calls, [])

        let pause = AOMMenuCommandCatalog.historyCommand([open, feature("clipboard.pause", "Pause Collecting")])
        let resume = AOMMenuCommandCatalog.historyCommand([open, feature("clipboard.resume", "Resume Collecting")])
        XCTAssertEqual(pause.id, resume.id)
        XCTAssertEqual(AOMMenuBarPanel.shortTitle(pause), "Pause Clips")
        XCTAssertEqual(AOMMenuBarPanel.shortTitle(resume), "Resume Clips")
        XCTAssertTrue(pause.isEnabled && resume.isEnabled)
        pause.run()
        resume.run()
        XCTAssertEqual(calls, ["clipboard.pause", "clipboard.resume"])
    }

    func testGroupPickerUsesStableInspectionAndRejectsDisappearedDestinations() throws {
        typealias Draft = AOMMenuDraftOps
        let child = Draft.Entry.command("clip.stack")
        let group = Draft.Entry.group("Clipboard", [child, .command("clip.pause")])
        let retired = Draft.Entry.group("Removed")
        let entries: [Draft.Entry] = [.separator, group]
        let before = try XCTUnwrap(Draft.inspect(child.id, in: entries))
        XCTAssertEqual(before.parentID, group.id)
        XCTAssertNil(Draft.inspect(child.id, in: []), "Cancel retires the position")
        XCTAssertEqual(before.entry, child)
        XCTAssertEqual(Draft.regroup(child.id, into: retired.id, in: entries), entries)
        XCTAssertEqual(Draft.regroup(child.id, into: group.id, in: entries), entries, "Do not move an unchanged item to the end")
        let out = Draft.regroup(child.id, into: nil, in: entries)
        XCTAssertNil(Draft.inspect(child.id, in: out)?.parentID)
        XCTAssertEqual(out.last?.id, child.id)
        XCTAssertEqual(Draft.regroup(child.id, into: nil, in: out), out)
    }

    /// 9.2: the Tools page draws every command, so the preview does too. One
    /// a tile on the page already is takes no second place.
    func testPreviewDrawsWhatTheToolsPageDraws() {
        let tiles = AOMTileLayout(tiles: [AOMTileSpec(id: "shelf", size: .unit), AOMTileSpec(id: "captureArea", size: .wide)])
        let ids = ["a", "qa.captureArea", "b", "qa.dropShelf", "c", "d", "e"]
        let plan = AOMPanelPreviewPlan(ids: ids, columns: 4, running: false, tiles: tiles)
        XCTAssertEqual(plan.ids, ["a", "b", "c", "d", "e"])
        XCTAssertEqual(plan.ids, AOMPanelCommands.shown(ids, tiles: tiles, sessionIDs: []), "the live page asks the same function")
        XCTAssertEqual(plan.tiled, 2)
        XCTAssertEqual(plan.location(of: "qa.dropShelf"), "A tile")
        XCTAssertEqual(plan.location(of: "e"), "Shown", "no command is hidden behind a search the panel no longer has")
        XCTAssertEqual(plan.location(of: "absent"), "Unavailable")
        XCTAssertNil(AOMPanelPreviewPlan(ids: ["a"], columns: 3, running: false, tiles: tiles).note)
        XCTAssertEqual(AOMPanelPreviewPlan(ids: [], columns: 1, running: true, tiles: tiles).columns, 3)
    }

    func testARunningSessionTakesItsCommandsPlace() {
        let none = AOMTileLayout(tiles: [])
        let commands = ["a", "focus.awake", "qa.dropShelf", "scene:awake", "b"]
        let idle = AOMPanelPreviewPlan(ids: commands, columns: 4, running: false, tiles: none)
        XCTAssertEqual(idle.ids, commands)
        XCTAssertEqual(idle.location(of: "focus.awake"), "Shown")
        let active = AOMPanelPreviewPlan(ids: commands, columns: 3, running: true, tiles: none)
        XCTAssertEqual(active.ids, ["a", "qa.dropShelf", "scene:awake", "b"])
        XCTAssertEqual(active.location(of: "focus.awake"), "Session row")
        XCTAssertEqual(active.location(of: "scene:awake"), "Shown")
        XCTAssertEqual(AOMPanelCommands.shown(["qa.recordScreen", "qa.muteMicrophone", "x"], tiles: none, sessionIDs: ["rec", "mic"]), ["x"])
    }

    func testCommandLibraryKeepsFirstIdentityAndGroupOrderWithoutRunningActions() {
        func command(_ id: String, _ title: String, _ category: String) -> AOMMenuCommand {
            AOMMenuCommand(id: id, title: title, symbol: "circle", category: category) {
                XCTFail("Editing or searching the catalog must not run a command")
            }
        }
        let library = AOMMenuEditorLibrary([
            command("a", "Record Screen", "Capture"), command("b", "녹음", "Audio"),
            command("c", "Window", "Capture"), command("b", "Another title", "Duplicate")
        ])
        let all = library.matching("  ")
        XCTAssertEqual(all.map(\.id), ["Capture", "Audio"])
        XCTAssertEqual(all.first?.commands.map(\.id), ["a", "c"])
        XCTAssertEqual(library.index["b"]?.title, "녹음")
        XCTAssertEqual(library.matching(" capTURE ").first?.commands.map(\.id), ["a", "c"])
        XCTAssertEqual(library.matching("SCREEN").first?.commands.map(\.id), ["a"])
        XCTAssertEqual(library.matching("녹음").first?.commands.map(\.id), ["b"])
        XCTAssertTrue(library.matching("unknown").isEmpty)
    }

    func testMenuOrderDisablesBoundariesWithinTheActualGroup() {
        typealias Entry = AOMStatusMenuLayout.Entry
        let first = Entry.command("a"), last = Entry.group("Other")
        let target = Entry.group("New Group")
        let child = Entry.command("child"), line = Entry.separator
        var entries = AOMMenuDraftOps.insert(target, after: first.id, in: [first, last])
        XCTAssertEqual(AOMMenuDraftOps.locate(target.id, in: entries)?.top, 1)
        entries = AOMMenuDraftOps.insert(child, after: target.id, in: entries)
        entries = AOMMenuDraftOps.insert(line, after: child.id, in: entries)
        XCTAssertFalse(AOMMenuDraftOps.canMove(first.id, by: -1, in: entries))
        XCTAssertFalse(AOMMenuDraftOps.canMove(child.id, by: -1, in: entries))
        XCTAssertFalse(AOMMenuDraftOps.canMove(line.id, by: 1, in: entries))
        XCTAssertFalse(AOMMenuDraftOps.canMove(last.id, by: 1, in: entries))
        XCTAssertFalse(AOMMenuDraftOps.canMove(nil, by: -1, in: entries))
        XCTAssertTrue(AOMMenuDraftOps.canMove(child.id, by: 1, in: entries))
        entries = AOMMenuDraftOps.move(child.id, by: 1, in: entries)
        XCTAssertEqual(AOMMenuDraftOps.locate(child.id, in: entries)?.child, 1)
        XCTAssertTrue(AOMMenuDraftOps.canMove(child.id, by: -1, in: entries))
        XCTAssertFalse(AOMMenuDraftOps.canMove(child.id, by: 1, in: entries))
    }

    func testMenuMoveExplainsRejectionAndHonorsHidingAndMirroring() {
        let off = MenuBarPlacementState(hidingOn: false, reading: false, readOnly: false)
        let reading = MenuBarPlacementState(hidingOn: true, reading: true, readOnly: false)
        let mirror = MenuBarPlacementState(hidingOn: true, reading: false, readOnly: true)
        let ready = MenuBarPlacementState(hidingOn: true, reading: false, readOnly: false)
        XCTAssertNil(MenuBarMap.moveBlocker(.shown, current: true, locked: nil, state: off))
        XCTAssertNotNil(MenuBarMap.moveBlocker(.hidden, current: true, locked: nil, state: off))
        XCTAssertNotNil(MenuBarMap.moveBlocker(.shown, current: true, locked: nil, state: reading))
        XCTAssertNotNil(MenuBarMap.moveBlocker(.shown, current: true, locked: nil, state: mirror))
        XCTAssertEqual(MenuBarMap.moveBlocker(.hidden, current: true, locked: "Pinned", state: ready), "Pinned")
        XCTAssertNotNil(MenuBarMap.moveBlocker(.hidden, current: false, locked: nil, state: ready))
        XCTAssertNil(MenuBarMap.moveBlocker(.alwaysHidden, current: true, locked: nil, state: ready))
    }

    func testEveryPaneHasExactlyOneNavigationEntry() {
        let entries = MenuBarSettingsTab.navigationGroups.flatMap(\.panes)
        XCTAssertEqual(entries.count, MenuBarSettingsTab.allCases.count)
        XCTAssertEqual(Set(entries), Set(MenuBarSettingsTab.allCases))
        XCTAssertEqual(Set(entries.map(\.navigationTitle)).count, entries.count)
        XCTAssertEqual(MenuBarPlacementPresentation.allCases.map(\.title), ["List", "Drag Layout"])
        XCTAssertFalse(MenuBarLayoutEditor.placementListScrolls(6))
        XCTAssertTrue(MenuBarLayoutEditor.placementListScrolls(7))
    }

    func testRevealHintsRespectTheTwoDifferentGestures() {
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 2, always: 0).contains("Show All"))
        XCTAssertTrue(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("⌥-click"))
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("Click the hide arrow"))
        let both = MenuBarHeadline.revealHint(hidden: 6, always: 3)
        XCTAssertTrue(both.contains("6 hidden"))
        XCTAssertTrue(both.contains("3 always hidden"))
        XCTAssertTrue(both.contains("Show All"))
    }
}
