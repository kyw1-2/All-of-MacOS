import AppKit
import XCTest
@testable import AllOfMacOS

/// These fixtures don't read the current display, execute commands or
/// write to the pasteboard. The snapshot workflow measures the views.
@MainActor
final class MenuBarWorkbenchTests: XCTestCase {
    private typealias Panel = AOMMenuBarCraftPanel
    private typealias State = AOMPanelClipboardState

    private func entry(_ key: String = "mail", section: MenuBarSection = .shown,
                       unique: Bool = true, menu: Bool = true, x: CGFloat = 120) -> MenuBarLayoutItem {
        let item = AOMMenuShelfItem(pid: 42, ownerBundleID: "test.\(key)", ownerName: key, title: key,
                                    axIdentifier: key, ordinal: 0, identifierIsUnique: unique,
                                    frame: CGRect(x: x, y: 0, width: 24, height: 24), canShowMenu: menu)
        return MenuBarLayoutItem(item: item, section: section)
    }

    func testOnlyAnEnabledReadyStoreShowsSavingAndOnlyAnIdleLockOffersRetry() {
        let cases: [(ClipboardSavingStatus, Bool, Bool, State.Control)] = [
            (.locked, true, false, .retry), (.locked, true, true, .waiting),
            (.unreadable, true, false, .settings), (.loading, true, true, .waiting),
            (.saving, false, false, .settings), (.saving, true, true, .waiting),
            (.pausedWithAOM, true, false, .pausedWithAOM), (.paused(resumesSoon: true), true, false, .toggle)
        ]
        for (status, enabled, loading, control) in cases {
            let state = State(status: status, enabled: enabled, loading: loading, expiring: 2)
            XCTAssertFalse(state.isSaving)
            XCTAssertFalse(state.detail.contains("Saving"))
            XCTAssertEqual(state.control, control)
        }
        let ready = State(status: .saving, enabled: true, loading: false, expiring: 0)
        XCTAssertTrue(ready.isSaving)
        XCTAssertEqual(ready.control, .toggle)
        XCTAssertNotEqual(State(status: .locked, enabled: true, loading: false, expiring: 0).detail,
                          State(status: .unreadable, enabled: true, loading: false, expiring: 0).detail)
    }

    func testSearchKeepsTheSameIntentOrDeclinesToRunInsteadOfFollowingTheIndex() {
        let a = Panel.SearchResult(id: "p.1", title: "Private text", subtitle: "", symbol: "doc") {}
        let b = Panel.SearchResult(id: "p.2", title: "Different copy", subtitle: "", symbol: "doc") {}
        let pause = Panel.SearchResult(id: "c.aom.engine", title: "Pause", subtitle: "", symbol: "pause") {}
        let resume = Panel.SearchResult(id: "c.aom.engine", title: "Resume", subtitle: "", symbol: "play") {}
        XCTAssertEqual(a.intent, "p.1", "never retain a clipboard payload in selection")
        XCTAssertEqual(Panel.selection(a.intent, in: [b, a]), 1)
        XCTAssertNil(Panel.selection(a.intent, in: [b]))
        XCTAssertNil(Panel.selection(a.intent, in: [a, a]))
        XCTAssertNil(Panel.selection(pause.intent, in: [resume]))
        XCTAssertNil(Panel.selection(nil, in: [a]))
    }

    func testModuleKeyboardTargetSurvivesReorderAndExpiresOnRemovalOrAmbiguity() {
        XCTAssertEqual(Panel.moduleIndex("clip", in: ["snap", "clip"]), 1)
        XCTAssertEqual(Panel.moduleIndex("clip", in: ["clip", "snap"]), 0)
        XCTAssertNil(Panel.moduleIndex("clip", in: ["snap", "other"]))
        XCTAssertNil(Panel.moduleIndex("clip", in: ["clip", "clip"]))
        XCTAssertNil(Panel.moduleIndex(nil, in: ["snap"]))
    }

    func testPanelChromeKeepsTheFooterInsideTheDisplayWithAWrappedReason() {
        let regular = Panel.availableHeight(limit: 420, header: 36)
        let paused = Panel.availableHeight(limit: 420, header: 52)
        XCTAssertEqual(regular - paused, 16)
        XCTAssertEqual(paused + 52 + 36 + 28 + 24 + 3 * AOMMenuBarPanelStyle.sectionGap, 560)
        XCTAssertGreaterThan(Panel.availableHeight(limit: 0, header: 60), 0)
    }

    func testMenuActionRequiresTheSameLiveUnambiguousMenu() {
        let a = entry()
        func allow(_ item: MenuBarLayoutItem, in inventory: [MenuBarLayoutItem], busy: Bool = false,
                   sample: Bool = false, locked: Bool = false, trusted: Bool = true) -> Bool {
            MenuBarExplicitMenu.allows(item, items: inventory, busy: busy, sample: sample, locked: locked, trusted: trusted)
        }
        XCTAssertTrue(allow(a, in: [a]))
        XCTAssertFalse(allow(a, in: [entry(section: .hidden)]))
        XCTAssertFalse(allow(a, in: [a], busy: true))
        XCTAssertFalse(allow(a, in: [a], sample: true))
        XCTAssertFalse(allow(a, in: [a], locked: true))
        XCTAssertFalse(allow(a, in: [a], trusted: false))
        for ambiguous in [entry(""), entry(unique: false), entry(menu: false)] {
            XCTAssertFalse(allow(ambiguous, in: [ambiguous]))
        }
    }

    func testRevealAdmitsItsFullScopeOrOffersSetupWithoutChangingThePin() {
        let enabled = AOMMenuCommandCatalog.revealCommand(running: true)
        let disabled = AOMMenuCommandCatalog.revealCommand(running: false)
        XCTAssertEqual(enabled.id, "bar.revealAll")
        XCTAssertEqual(enabled.id, disabled.id)
        XCTAssertEqual(AOMMenuBarPanel.shortTitle(enabled), "Show All")
        XCTAssertTrue(AOMMenuBarPanel.actionDescription(enabled).contains("Always Hidden"))
        XCTAssertTrue(AOMMenuBarPanel.shortTitle(disabled).contains("Set Up"))
        XCTAssertFalse(AOMMenuBarPanel.actionDescription(disabled).contains("Show All"))
    }

    func testPinnedAndSearchCommandsAdvertiseTheLiveActionAndRejectItsOpposite() {
        for (kind, title) in [(WorkspaceQuickActionKind.recordScreen, "Stop Recording"),
                              (.focusSession, "End Focus Session"), (.muteMicrophone, "Unmute Microphone")] {
            let active = WorkspaceCommand(kind, recording: true, focusing: true, muted: true)
            let command = AOMMenuCommandCatalog.workspaceCommand(active)
            XCTAssertEqual(command.id, kind.layoutID)
            XCTAssertEqual(command.title, title)
            XCTAssertFalse(active.matches(recording: false, focusing: false, muted: false))
            let idle = AOMMenuCommandCatalog.workspaceCommand(WorkspaceCommand(kind, recording: false, focusing: false, muted: false))
            XCTAssertEqual(idle.id, command.id)
            XCTAssertNotEqual(AOMMenuBarPanel.shortTitle(idle), AOMMenuBarPanel.shortTitle(command))
        }
    }

    func testDisplayProjectionUsesLocalCoordinatesAndNeverInventsMirroredReadings() {
        var left = MenuBarPositionReview.Screen(id: 5, name: "Left",
            geometry: .init(frame: CGRect(x: -1000, y: 0, width: 1000, height: 700),
                            notch: CGRect(x: -550, y: 0, width: 100, height: 28)))
        let notch = left.span(of: left.geometry.notch, width: 200)
        XCTAssertEqual(notch?.lowerBound ?? -1, 90, accuracy: 0.01)
        XCTAssertEqual(notch?.upperBound ?? -1, 110, accuracy: 0.01)
        let edge = CGRect(x: -50, y: 0, width: 75, height: 24)
        XCTAssertEqual(left.span(of: edge, width: 200), 190...200)
        XCTAssertNil(left.span(of: nil, width: 200))
        XCTAssertNil(left.span(of: edge, width: 0))
        XCTAssertNil(left.span(of: CGRect(x: 4, y: 0, width: 10, height: 24), width: 200))
        left.mirrored = true
        XCTAssertNil(left.span(of: edge, width: 200))
    }

    func testPlacementAndObservedObstructionsAreDifferentSets() {
        let visible = entry("visible")
        let notch = entry("notch", x: 490)
        let edge = entry("edge", x: 988)
        let hidden = entry("hidden", section: .hidden, x: -500)
        let always = entry("always", section: .alwaysHidden, x: -700)
        let all = [visible, notch, edge, hidden, always]
        let lanes = Dictionary(grouping: all, by: \.section)
        XCTAssertEqual(MenuBarHeadline.configuration(lanes), "5 icons · 2 set to hide")
        var panel = MenuBarPositionReview.Screen(id: 9, name: "Built-in",
            geometry: .init(frame: CGRect(x: 0, y: 0, width: 1000, height: 600),
                            notch: CGRect(x: 465, y: 0, width: 70, height: 30)))
        let normal = MenuBarPositionReview(items: all, screens: [panel])
        XCTAssertEqual(normal.obstructions(in: all), [notch, edge])
        XCTAssertFalse(normal.mirrored)
        XCTAssertTrue(normal.invalidated().obstructions(in: all).isEmpty)
        panel.mirrored = true
        let mirrored = MenuBarPositionReview(items: [notch], screens: [panel])
        XCTAssertTrue(mirrored.mirrored)
        XCTAssertTrue(mirrored.obstructions(in: [notch]).isEmpty)
    }
}
