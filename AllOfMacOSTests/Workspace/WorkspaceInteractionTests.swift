import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceInteractionTests: XCTestCase {
    func testDestinationsStayDistinctFromImmediateCommands() {
        for kind in WorkspaceQuickActionKind.allCases {
            let command = WorkspaceCommand(kind, recording: true, muted: true)
            XCTAssertEqual(command.opensPanel, [.clipboardHistory, .dropShelf, .windowSwitcher].contains(kind))
        }
    }

    func testSuggestionNavigationRestoresLauncherAtTheEdges() {
        let matches: [AOMMainTab] = [.clipboard, .snapping]
        XCTAssertEqual(WorkspaceLookup.move(nil, in: matches, down: true), .clipboard)
        XCTAssertEqual(WorkspaceLookup.move(nil, in: matches, down: false), .snapping)
        XCTAssertEqual(WorkspaceLookup.move(.clipboard, in: matches, down: true), .snapping)
        XCTAssertNil(WorkspaceLookup.move(.snapping, in: matches, down: true))
        XCTAssertNil(WorkspaceLookup.move(.clipboard, in: matches, down: false))
        XCTAssertNil(WorkspaceLookup.move(.snapping, in: [], down: false))
    }

    func testWorkspaceLookupsSeparateToolTitlesFromWiderSearches() {
        XCTAssertEqual(WorkspaceLookup.matches("  \n "), [])
        XCTAssertEqual(WorkspaceLookup.matches("clIp").first, .clipboard)
        XCTAssertEqual(WorkspaceLookup.matches("창 배치"), [.snapping])
        XCTAssertNil(WorkspaceLookup.exact("창 배치"))
        XCTAssertNil(WorkspaceLookup.exact("screenshot"))
        XCTAssertNil(WorkspaceLookup.exact("Workspace"))
        for tab in AOMMainTab.allCases where tab != .home {
            let input = "\n " + tab.title.uppercased() + " "
            XCTAssertEqual(WorkspaceLookup.exact(input), tab)
            XCTAssertTrue(WorkspaceLookup.matches(input).contains(tab))
        }
    }

    func testOnlyHealthyWorkspaceCanCondenseStatus() {
        XCTAssertFalse(WorkspaceHeroState.paused(detail: nil).canUseInlineSummary)
        XCTAssertFalse(WorkspaceHeroState.blocked(.accessibility, count: 2).canUseInlineSummary)
        XCTAssertTrue(WorkspaceHeroState.running(on: 4, total: 10, automations: 5, last: nil).canUseInlineSummary)
        let status = WorkspaceHeroState.running(on: 4, total: 10, automations: 5, last: nil)
        XCTAssertEqual(status.sentence, "4 of 10 tools on")
        XCTAssertEqual(status.detail(), "5 automations enabled")
        XCTAssertFalse(status.offersResume)
        XCTAssertTrue(WorkspaceHeroState.paused(detail: nil).offersResume)
        XCTAssertFalse(WorkspaceHeroState.blocked(.accessibility, count: 1).offersResume)
    }

    func testFavoritesRespectLimitAndKeepCustomOrder() {
        let expected: [AOMMainTab] = [.focus, .clipboard, .audio, .capture, .files, .menuBar]
        let raw = AOMSidebarFavorites.encode(expected)
        XCTAssertEqual(AOMSidebarFavorites.updating(raw, tab: .gestures, pinned: true), raw)
        XCTAssertEqual(AOMSidebarFavorites.updating(raw, tab: .audio, pinned: true), raw)
        let shorter = AOMSidebarFavorites.updating(raw, tab: .clipboard, pinned: false)
        let updated = AOMSidebarFavorites.updating(shorter, tab: .tools, pinned: true)
        XCTAssertEqual(AOMSidebarFavorites.decode(updated), [.focus, .audio, .capture, .files, .menuBar, .tools])
        XCTAssertEqual(AOMSidebarFavorites.updating(shorter, tab: .home, pinned: true), shorter)
    }

    func testStartKeepsPinsFirstAndNeverMakesActionsUnreachable() {
        for width: CGFloat in [260, 480, 705, 1043] {
            for pins in [0, 1, 4, 8] {
                for actions in [0, 1, 2, 9] {
                    let full = WorkspaceStartPlan(pinCount: pins, actionCount: actions, width: width, expanded: true)
                    let compact = WorkspaceStartPlan(pinCount: pins, actionCount: actions, width: width, expanded: false)
                    XCTAssertEqual(full.visiblePins, pins)
                    XCTAssertEqual(full.visibleActions, actions)
                    let visible = compact.visiblePins + compact.visibleActions
                    XCTAssertEqual(compact.canExpand, visible < pins + actions)
                    XCTAssertEqual(compact.visiblePins, min(visible, pins))
                    XCTAssertGreaterThan(compact.columns, 0)
                    if width == 260 {
                        XCTAssertEqual(compact.columns, 1)
                        XCTAssertEqual(visible, min(4, pins + actions))
                    }
                }
            }
        }
    }

    func testSidebarFavoritesKeepEveryRouteAndItsMenuKeyUnique() {
        let pins: [AOMMainTab] = [.clipboard, .capture, .textActions, .files]
        let raw = AOMSidebarFavorites.encode(pins) + ",unknown," + AOMMainTab.capture.rawValue
        for selected in AOMMainTab.allCases {
            let routes = AOMSidebarRoutes(raw: raw, showsActivity: false, selected: selected)
            XCTAssertEqual(routes.favorites, pins)
            XCTAssertFalse(routes.sections.contains { $0.tabs.isEmpty })
            let tabs = [AOMMainTab.home] + routes.favorites + routes.sections.flatMap(\.tabs)
            XCTAssertEqual(Set(tabs).count, tabs.count)
            XCTAssertTrue(tabs.contains(selected))
            XCTAssertEqual(tabs.contains(.insights), selected == .insights)
            XCTAssertEqual(AOMSidebarRoutes.shortcuts[selected], selected.pageShortcutLabel)
        }
        let pinnedActivity = AOMSidebarRoutes(raw: AOMMainTab.insights.rawValue, showsActivity: false, selected: .home)
        XCTAssertEqual(pinnedActivity.favorites, [.insights])
        XCTAssertFalse(pinnedActivity.sections.flatMap(\.tabs).contains(.insights))
    }

    func testContinueUsesTheSameAttributionAsTheLatestRun() {
        let shared = TriggerInput.keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option))
        let a = Trigger(name: "A", input: shared)
        let b = Trigger(name: "B", input: shared)
        let c = Trigger(name: "C", input: .keyboardShortcut(KeyboardShortcut(keyCode: 18, modifiers: .option)))
        let triggers = [a, b, c]
        let byID = Dictionary(uniqueKeysWithValues: triggers.map { ($0.id, $0) })
        let byInput = Dictionary(grouping: triggers, by: \.input.displayName)
        func event(_ trigger: Trigger, _ second: TimeInterval, id: UUID? = nil, fired: Bool = true) -> GestureEvent {
            GestureEvent(gesture: trigger.input.displayName, timestamp: Date(timeIntervalSince1970: second),
                         fired: fired, triggerID: id)
        }
        let old = event(c, 20)
        let named = event(a, 10, id: a.id)
        let deleted = event(c, 90, id: UUID())
        let ambiguous = event(b, 70)
        let detection = event(c, 100, id: c.id, fired: false)
        let scenarios: [[GestureEvent]] = [
            [], [named], [ambiguous, deleted], [old, named, ambiguous, deleted, detection],
            [named, old, event(a, 45, id: b.id), old, ambiguous]
        ]
        for events in scenarios {
            let index = WorkspaceRunIndex(triggers: triggers, events: events)
            let expected = events.filter {
                $0.fired && WorkspaceRunAttribution.resolve($0, byID: byID, byInput: byInput).trigger != nil
            }.map(\.timestamp).max()
            XCTAssertEqual(index.latest, expected)
            for record in events where record.fired {
                let expected = WorkspaceRunAttribution.resolve(record, byID: byID, byInput: byInput)
                XCTAssertEqual(index.resolve(record).trigger?.id, expected.trigger?.id)
                XCTAssertEqual(index.resolve(record).groupKey, expected.groupKey)
            }
        }
        XCTAssertNil(WorkspaceRunIndex(triggers: [], events: [named, old]).latest)
    }
}
