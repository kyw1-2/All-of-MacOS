import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-b: the island (redesign spec, "하나의 섬" and its acceptance criteria).
final class AOM90IslandTests: XCTestCase {
    private func activity(_ id: String, _ kind: AOMLiveActivity.Kind, trailing: String = "1",
                          since: TimeInterval = 0) -> AOMLiveActivity {
        AOMLiveActivity(id: id, kind: kind, symbol: "circle", leading: id, trailing: trailing,
                        since: Date(timeIntervalSince1970: since))
    }

    /// Agent waiting > recording > class within 10 min > focus > runbook > transfer.
    func testPriorityOrder() {
        let all = [activity("book", .runbook), activity("focus", .focus), activity("move", .transfer),
                   activity("class", .classSoon), activity("rec", .recording), activity("agent", .agentWaiting)]
        XCTAssertEqual(AOMIslandModel.ordered(all).map(\.id), ["agent", "rec", "class", "focus", "book", "move"])
        XCTAssertEqual(AOMIslandModel.primary(all)?.id, "agent")
    }

    /// Gone when idle; minimal with no figure; compact with one; a value
    /// change shows for its time; the pointer opens the island.
    func testModes() {
        XCTAssertEqual(AOMIslandModel.mode([], transient: nil, hovering: true), .hidden)
        XCTAssertEqual(AOMIslandModel.mode([activity("a", .agentWorking, trailing: "")], transient: nil, hovering: false), .minimal)
        XCTAssertEqual(AOMIslandModel.mode([activity("f", .focus)], transient: nil, hovering: false), .compact)
        let volume = AOMIslandTransient(key: "volume", symbol: "speaker.wave.2", title: "Volume", value: 0.37)
        XCTAssertEqual(AOMIslandModel.mode([], transient: volume, hovering: false), .transient)
        XCTAssertEqual(AOMIslandModel.mode([activity("f", .focus)], transient: volume, hovering: true), .expanded)
    }

    /// A second activity becomes the detached circle, only beside a closed island.
    func testDetachedSecondActivity() {
        let two = [activity("f", .focus), activity("r", .recording)]
        XCTAssertEqual(AOMIslandModel.detached(two, mode: .compact)?.id, "f")
        XCTAssertNil(AOMIslandModel.detached(two, mode: .expanded))
        XCTAssertNil(AOMIslandModel.detached([activity("f", .focus)], mode: .compact))
    }

    func testExpandedShowsFourAndCountsTheRest() {
        let six = (0..<6).map { activity("a\($0)", .agentWorking, since: TimeInterval($0)) }
        let open = AOMIslandModel.expanded(six)
        XCTAssertEqual(open.rows.count, 4)
        XCTAssertEqual(open.more, 2)
        XCTAssertEqual(open.rows.first?.id, "a0", "one kind keeps its oldest first")
    }

    func testAtMostTwoActions() {
        let a = AOMLiveActivity(id: "x", kind: .focus, symbol: "s", leading: "x",
                                actions: [.init(id: "1", title: "1"), .init(id: "2", title: "2"), .init(id: "3", title: "3")])
        XCTAssertEqual(a.actions.map(\.id), ["1", "2"])
    }

    /// A waiting agent is said (and pulsed) once, not on every refresh.
    func testWaitingAgentIsNewOnlyOnce() {
        let waiting = [activity("agent.1", .agentWaiting)]
        XCTAssertEqual(AOMIslandModel.newlyWaiting(waiting, announced: []).map(\.id), ["agent.1"])
        XCTAssertTrue(AOMIslandModel.newlyWaiting(waiting, announced: ["agent.1"]).isEmpty)
    }

    func testTransientValuesAndDuration() {
        let volume = AOMIslandTransient(key: "volume", symbol: "s", title: "Volume", value: 0.374, duration: 1.2)
        XCTAssertEqual(volume.trailing, "37")
        XCTAssertEqual(volume.duration, 1.6, "a value change stays at least 1.6 s")
        XCTAssertNil(AOMIslandTransient(key: "k", symbol: "s", title: "t", value: .nan).value)
        XCTAssertEqual(AOMIslandTransient(key: "k", symbol: "s", title: "Copied", detail: "3 files").trailing, "3 files")
    }

    func testClockSaysItsHours() {
        XCTAssertEqual(AOMIslandModel.clock(2530), "42:10")
        XCTAssertEqual(AOMIslandModel.clock(4503), "1:15:03")
        XCTAssertEqual(AOMIslandModel.clock(-5), "00:00")
    }

    /// On a 1512 × 982 display with a 37 pt notch 184 pt wide: the panel
    /// hangs from the top at the notch, compact is the notch plus 92 each
    /// side, minimal one 26 pt wing, expanded 400 for one thing and 500 for more,
    /// always as high (9.4).
    func testGeometryWithANotch() {
        let g = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 945,
                                        safeTop: 37, leftArea: 664, rightArea: 664)
        XCTAssertTrue(g.notched)
        XCTAssertEqual(g.panel.maxY, 982)
        XCTAssertEqual(g.notch.width, 184)
        XCTAssertEqual(g.panel.minX + g.notch.midX, 756, "centred on the notch")
        let compact = g.island(.compact)
        XCTAssertEqual(compact.width, 184 + 92 * 2)
        XCTAssertEqual(compact.height, 37)
        XCTAssertEqual(compact.midX, g.notch.midX)
        let minimal = g.island(.minimal)
        XCTAssertEqual(minimal.width, 184 + 26)
        XCTAssertEqual(minimal.minX, g.notch.minX, "one wing, on the right")
        let expanded = g.island(.expanded, rows: 4)
        XCTAssertEqual(expanded.width, 500)
        XCTAssertEqual(g.island(.expanded, rows: 1).width, 400)
        XCTAssertEqual(expanded.height, 37 + AOMIslandGeometry.heroHeight)
        XCTAssertEqual(g.island(.expanded, rows: 1).height, expanded.height)
        XCTAssertGreaterThanOrEqual(AOMIslandGeometry.heroHeight, 3 * AOMIslandGeometry.rowHeight, "three rows beside the figure")
        XCTAssertLessThanOrEqual(expanded.maxY, g.panel.height)
        XCTAssertLessThanOrEqual(g.detached(beside: compact).maxX, g.panel.width, "the circle fits in the panel")
        XCTAssertLessThanOrEqual(g.island(.transient, wing: AOMIslandGeometry.wing(for: String(repeating: "W", count: 40))).width,
                                 g.panel.width)
    }

    /// Menu bar items beside the notch keep their clicks: a closed island
    /// opens only from the notch itself.
    func testOnlyTheNotchOpensAClosedIsland() {
        let g = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 945,
                                        safeTop: 37, leftArea: 664, rightArea: 664)
        let zone = g.hoverZone(.compact, rows: 1)
        XCTAssertLessThan(zone.width, g.island(.compact).width)
        XCTAssertFalse(zone.contains(CGPoint(x: g.island(.compact).minX + 10, y: 10)), "a wing passes clicks through")
        XCTAssertTrue(zone.contains(CGPoint(x: g.notch.midX, y: 10)))
    }

    /// Without a notch the island is a capsule 8 pt under the menu bar's centre.
    func testGeometryWithoutANotch() {
        let g = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 958,
                                        safeTop: 0, leftArea: 0, rightArea: 0)
        XCTAssertFalse(g.notched)
        XCTAssertEqual(g.panel.maxY, 958)
        let compact = g.island(.compact)
        XCTAssertEqual(compact.minY, AOMIslandGeometry.pillGap)
        XCTAssertEqual(g.panel.minX + compact.midX, 756)
        XCTAssertLessThanOrEqual(g.island(.expanded, rows: 4).maxY, g.panel.height)
    }

    /// Screenshots and recordings never show it; it never takes focus.
    @MainActor func testPanelIsLeftOutOfCaptures() {
        let panel = AOMIslandPanel()
        XCTAssertEqual(panel.sharingType, .none)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.ignoresMouseEvents, "closed, clicks go to the menu bar")
        XCTAssertEqual(panel.level, .statusBar)
    }

    /// With the island off or separate HUDs on, the HUD keeps its window.
    @MainActor func testIslandDeclinesWhenNotStarted() {
        let change = AOMIslandTransient(key: "volume", symbol: "s", title: "Volume", value: 0.5)
        XCTAssertFalse(AOMIslandController.shared.show(change), "tests never start the island, so the HUD draws its own")
    }
}
