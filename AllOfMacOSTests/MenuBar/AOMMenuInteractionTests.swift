import AOMCore
import XCTest
@testable import AllOfMacOS

@MainActor
final class AOMMenuInteractionTests: XCTestCase {
    func testPanelClipsRemoveExpiredAndConcealedBeforeTakingVisibleSlots() {
        let now = Date(timeIntervalSinceReferenceDate: 50)
        var entries = (0..<8).map { ClipboardEntry(title: "Item \($0)", items: []) }
        entries[0].expiresAt = now
        entries[2].expiresAt = now.addingTimeInterval(-10)
        let hides: (ClipboardEntry) -> Bool = { $0.id == entries[1].id }
        let recent = AOMMenuBarPanelClips.rows(entries, in: .recent, now: now, conceals: hides)
        XCTAssertEqual(recent.map { $0.0.id }, [1, 3, 4].map { entries[$0].id })
        XCTAssertEqual(recent.map { $0.1.concealed }, [true, false, false])
        let search = AOMMenuBarPanelClips.rows(entries, in: .search, now: now, conceals: hides)
        XCTAssertEqual(search.map { $0.0.id }, [3, 4, 5, 6].map { entries[$0].id })
    }

    func testReturnAndClickDoNotInheritAChangedClipboardItemWithTheSameID() {
        typealias Panel = AOMMenuBarCraftPanel
        let now = Date(timeIntervalSinceReferenceDate: 50)
        var original = ClipboardEntry(title: "hidden payload", items: [])
        original.expiresAt = now.addingTimeInterval(10)
        func target(_ entry: ClipboardEntry) -> AOMPanelClipTarget {
            AOMPanelClipTarget(intent: ClipboardLibraryIntent(entry), concealed: false)
        }
        let selected = target(original)
        XCTAssertFalse(selected.searchID.contains(original.title))
        XCTAssertNotNil(selected.resolve(original, now: now) { _ in false })
        XCTAssertNil(selected.resolve(original, now: now) { _ in true })
        XCTAssertNil(selected.resolve(nil, now: now) { _ in false })
        XCTAssertNil(selected.resolve(original, now: now.addingTimeInterval(10)) { _ in false })
        var edited = original, extended = original, once = original
        edited.contentRevision = UUID()
        extended.expiresAt = now.addingTimeInterval(11)
        once.burnAfterPaste = true
        for changed in [edited, extended, once] {
            XCTAssertNil(selected.resolve(changed, now: now) { _ in false })
            let fresh = Panel.SearchResult(id: target(changed).searchID,
                                           title: changed.title, subtitle: "", symbol: "doc") {}
            XCTAssertNil(Panel.selection(selected.searchID, in: [fresh]))
        }
    }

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

    func testPreviewTracksTheRealGridAndDoesNotCountTheShelfTwice() {
        let ids = ["a", "b", "qa.dropShelf", "c", "d", "e", "f", "g", "h"]
        let idle = AOMPanelPreviewPlan(ids: ids, columns: 4, running: false)
        XCTAssertEqual(idle.visibleCount, 4)
        XCTAssertEqual(idle.location(of: "qa.dropShelf"), "Shelf row")
        XCTAssertEqual(idle.location(of: "d"), "Shown")
        XCTAssertEqual(idle.location(of: "e"), "Search only")
        let running = AOMPanelPreviewPlan(ids: ids, columns: 4, running: true)
        XCTAssertEqual(running.ids.count, 8)
        XCTAssertEqual(running.location(of: "absent"), "Unavailable")
        XCTAssertEqual(AOMPanelPreviewPlan(ids: [], columns: 1, running: true).columns, 3)
    }

    func testPanelPreviewModelsDedicatedSessionAndNeverCountsAnIdleShortcutAsOverflow() {
        let commands = ["a", "focus.awake", "qa.dropShelf", "scene:awake", "b"]
        let idle = AOMPanelPreviewPlan(ids: commands, columns: 4, running: false)
        XCTAssertEqual(idle.visibleCount, 4)
        XCTAssertEqual(idle.searchOnlyCount, 0)
        XCTAssertEqual(idle.location(of: "focus.awake"), "Shown")
        let active = AOMPanelPreviewPlan(ids: commands + ["c", "d"], columns: 3, running: true)
        XCTAssertEqual(active.ids, ["a", "scene:awake", "b", "c", "d"])
        XCTAssertEqual(active.searchOnlyCount, 2)
        XCTAssertEqual(active.location(of: "focus.awake"), "Session row")
        XCTAssertEqual(active.location(of: "scene:awake"), "Shown")
        XCTAssertEqual(active.location(of: "qa.dropShelf"), "Shelf row")
        XCTAssertEqual(active.location(of: "c"), "Search only")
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
        let entries = MenuBarSettingsTab.quickPanes + MenuBarSettingsTab.otherPanes
        XCTAssertEqual(entries.count, MenuBarSettingsTab.allCases.count)
        XCTAssertEqual(Set(entries), Set(MenuBarSettingsTab.allCases))
    }

    func testRevealHintsRespectTheTwoDifferentGestures() {
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 2, always: 0).contains("Show All"))
        XCTAssertTrue(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("⌥-click"))
        XCTAssertFalse(MenuBarHeadline.revealHint(hidden: 0, always: 2).contains("Click ❮"))
        let both = MenuBarHeadline.revealHint(hidden: 6, always: 3)
        XCTAssertTrue(both.contains("6 hidden"))
        XCTAssertTrue(both.contains("3 always hidden"))
        XCTAssertTrue(both.contains("Show All"))
    }
}
