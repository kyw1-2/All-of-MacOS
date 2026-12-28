@testable import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.0-c: the menu bar's three pages, the Tools grid, and the board and
/// ribbon the Now page shares with Today (redesign spec, "메뉴 바" and
/// "Today" acceptance criteria).
final class AOM90MenuBarTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AOM90MenuBarTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    // MARK: Pages and icons

    /// One icon on (the default) is 8.18's single AOM icon; the panel's page
    /// buttons reach System and Tools from it.
    func testOneIconByDefault() {
        let icons = AOMPanelIcons.load(defaults)
        XCTAssertEqual(icons.icons, [.now])
        XCTAssertTrue(icons.has(.now))
        XCTAssertFalse(icons.has(.system))
        XCTAssertFalse(icons.has(.tools))
        XCTAssertEqual(AOMPanelPage.allCases, [.now, .system, .tools])
    }

    func testIconsPersistAndNowCannotBeRemoved() {
        AOMPanelIcons(separate: [.tools, .now]).save(defaults)
        let read = AOMPanelIcons.load(defaults)
        XCTAssertEqual(read.icons, [.now, .tools])
        XCTAssertFalse(read.separate.contains(.now))
        AOMPanelIcons(separate: [.system, .tools]).save(defaults)
        XCTAssertEqual(AOMPanelIcons.load(defaults).icons.count, 3)
    }

    func testPageIconsHaveTheirOwnPlaceNames() {
        XCTAssertEqual(Set(AOMStatusItemName.all).count, 4)
        XCTAssertTrue(AOMStatusItemName.all.contains(AOMStatusItemName.system))
        XCTAssertTrue(AOMStatusItemName.all.contains(AOMStatusItemName.tools))
    }

    // MARK: Tools grid

    /// The quick actions under the tiles leave out what a tile already does.
    func testNoActionIsOfferedTwice() {
        XCTAssertTrue(AOMTileLayout.standard.covers(command: "qa.captureArea"))
        XCTAssertTrue(AOMTileLayout.standard.covers(command: "qa.dropShelf"))
        XCTAssertFalse(AOMTileLayout.standard.covers(command: "qa.recordScreen"), "no Record tile on the standard page")
        XCTAssertFalse(AOMTileLayout(tiles: []).covers(command: "qa.captureArea"))
        for id in AOMTileLayout.sameAs.keys { XCTAssertTrue(AOMTileLayout.available.contains(id), id) }
    }

    func testStandardLayoutMatchesTheMockup() {
        let layout = AOMTileLayout.load(defaults)
        XCTAssertEqual(layout, AOMTileLayout.standard)
        let placed = layout.placed()
        // Memory 2×2 at the left, Drag to Snap and Save Copies 2×1 beside it,
        // the two sliders, then three full rows of round keys (9.10).
        XCTAssertEqual(placed.first { $0.spec.id == "memory" }.map { [$0.column, $0.row] }, [0, 0])
        XCTAssertEqual(placed.first { $0.spec.id == "snap" }.map { [$0.column, $0.row] }, [2, 0])
        XCTAssertEqual(placed.first { $0.spec.id == "saveCopies" }.map { [$0.column, $0.row] }, [2, 1])
        XCTAssertEqual(["volume", "brightness"].map { id in placed.first { $0.spec.id == id }?.row }, [2, 2])
        XCTAssertEqual(placed.filter { $0.spec.size == .unit }.map(\.row), [3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5])
        XCTAssertEqual(layout.rowCount, 6)
    }

    /// Tile size and order persist.
    func testResizeReorderAndPersist() {
        var layout = AOMTileLayout.standard
        layout.resize("captureArea")
        XCTAssertEqual(layout.tiles.first { $0.id == "captureArea" }?.size, .wide)
        layout.move("shelf", by: -layout.tiles.count)
        XCTAssertEqual(layout.tiles.first?.id, "shelf")
        layout.remove("warmth")
        XCTAssertFalse(layout.contains("warmth"))
        layout.add("mirror")
        XCTAssertTrue(layout.contains("mirror"))
        layout.add("mirror")
        XCTAssertEqual(layout.tiles.filter { $0.id == "mirror" }.count, 1)
        layout.save(defaults)
        XCTAssertEqual(AOMTileLayout.load(defaults), layout)
    }

    func testUnknownAndDuplicateTilesAreDropped() {
        let layout = AOMTileLayout(encoded: "memory:large,nothing:unit,memory:unit,snap:huge,shelf:unit")
        XCTAssertEqual(layout.tiles.map(\.id), ["memory", "shelf"])
    }

    func testResizeCyclesThroughThreeSizes() {
        XCTAssertEqual(AOMTileSize.unit.next, .wide)
        XCTAssertEqual(AOMTileSize.wide.next, .large)
        XCTAssertEqual(AOMTileSize.large.next, .unit)
    }

    /// 1×1 76, 2×1 and 2×2 160 wide, in rows of 88; four columns fit the 360 pt panel.
    func testTileFrames() {
        func frame(_ column: Int, _ size: AOMTileSize) -> CGRect {
            AOMTileLayout.frame(column: column, row: 0, size: size, unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
        }
        XCTAssertEqual(frame(0, .unit).size, CGSize(width: 76, height: 88))
        XCTAssertEqual(frame(2, .wide).size, CGSize(width: 160, height: 88))
        XCTAssertEqual(frame(0, .large).size, CGSize(width: 160, height: 2 * 88 + AOMSpace.tileGap))
        XCTAssertLessThanOrEqual(frame(2, .wide).maxX, AOMSize.menuPanelWidth - AOMSpace.x3 * 2)
    }

    /// 9.0-q: a round key says its state in a word, never by its colour alone,
    /// and the tip holds the whole name.
    func testATileSaysItsState() {
        func tile(isOn: Bool? = nil, value: String? = nil, fraction: Double? = nil, needsStep: Bool = false) -> AOMTileState {
            AOMTileState(title: "Drag to Snap", subtitle: "3 areas", symbol: "x", isOn: isOn, fraction: fraction, value: value,
                         needsStep: needsStep, run: {})
        }
        XCTAssertEqual(tile(isOn: true).word, "On")
        XCTAssertEqual(tile(isOn: false).word, "Off")
        XCTAssertEqual(tile(isOn: true, value: "12:04").word, "12:04")
        XCTAssertEqual(tile(isOn: false, needsStep: true).word, "Set up")
        XCTAssertNil(tile().word, "an action has no state")
        XCTAssertEqual(tile().help, "Drag to Snap, 3 areas")
        XCTAssertEqual(tile(value: "56%", fraction: 0.56).help, "Drag to Snap, 56%, 3 areas")
    }

    func testGridNeverOverlaps() {
        let layout = AOMTileLayout(tiles: AOMTileLayout.available.enumerated().map {
            AOMTileSpec(id: $0.element, size: AOMTileSize.allCases[$0.offset % 3])
        })
        var cells = Set<[Int]>()
        for entry in layout.placed() {
            XCTAssertLessThanOrEqual(entry.column + entry.spec.size.columns, AOMTileLayout.columns)
            for r in 0..<entry.spec.size.rows {
                for c in 0..<entry.spec.size.columns {
                    XCTAssertTrue(cells.insert([entry.column + c, entry.row + r]).inserted, entry.spec.id)
                }
            }
        }
    }

    // MARK: Board (Now page and Today)

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    private func at(_ hour: Double, day offset: Int = 0) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 21))!
        return calendar.date(byAdding: .day, value: offset, to: base)!.addingTimeInterval(hour * 3600)
    }

    func testBoardOrderAndWords() {
        let now = at(22)
        let rows = AOMTodayBoard.rows(
            events: [AOMDayEvent(id: "hw", title: "English homework", start: at(22.5), end: at(23)),
                     AOMDayEvent(id: "class", title: "English class", start: at(10), end: at(11.5)),
                     AOMDayEvent(id: "call", title: "Call", start: at(21.5), end: at(22.25))],
            deadlines: [(id: "v", title: "Final video", day: at(0, day: 19))],
            focus: (start: at(23), title: "Focus round 3 of 4", detail: "25 min", status: .planned),
            agents: [(id: "1", name: "Codex task", detail: "Waiting · Terminal 2")],
            now: now, calendar: calendar)
        XCTAssertEqual(rows.first?.status, .waiting)
        XCTAssertEqual(rows.last?.status, .past)
        XCTAssertEqual(rows.first { $0.title == "Call" }?.status, .now)
        XCTAssertEqual(rows.first { $0.title == "Final video" }?.detail, "D-19")
        // Status is always a word.
        XCTAssertTrue(rows.allSatisfy { !$0.status.word.isEmpty })
        XCTAssertEqual(rows.first { $0.title == "English homework" }?.timeLabel(now: now, calendar: calendar), "22:30")
    }

    /// The Now page shows three of what isn't over.
    func testBoardLimits() {
        let rows = (0..<9).map { AOMBoardItem(id: "\($0)", kind: .event, date: at(10 + Double($0)), title: "\($0)", status: .planned) }
        XCTAssertEqual(AOMTodayBoard.shown(rows, limit: AOMTodayBoard.panelLimit).rows.count, 3)
        XCTAssertEqual(AOMTodayBoard.shown(rows, limit: AOMTodayBoard.panelLimit).more, 6)
    }

    // MARK: Ribbon

    func testRibbonClipsAndStacksOverlaps() {
        let blocks = AOMDayRibbon.blocks(
            events: [AOMDayEvent(id: "a", title: "English class", start: at(5), end: at(10)),
                     AOMDayEvent(id: "b", title: "Team call", start: at(9.5), end: at(10.5)),
                     AOMDayEvent(id: "c", title: "Late", start: at(23.5), end: at(25))],
            focus: [(start: at(13), end: at(14))], day: at(12), calendar: calendar)
        let a = blocks.first { $0.id == "event.a" }
        XCTAssertEqual(a?.kind, .classwork)
        XCTAssertEqual(a?.start, 6)
        XCTAssertEqual(blocks.first { $0.id == "event.b" }?.lane, 1)
        XCTAssertEqual(blocks.first { $0.id == "focus.0" }?.lane, 0)
        XCTAssertTrue(blocks.allSatisfy { $0.lane < AOMDayRibbon.laneLimit })
        XCTAssertEqual(AOMDayRibbon.position(6), 0)
        XCTAssertEqual(AOMDayRibbon.position(2), 0)
        XCTAssertEqual(AOMDayRibbon.position(24), 1)
        XCTAssertEqual(AOMDayRibbon.position(30), 1)
    }

    // MARK: Context dot

    /// The dot is the context's colour at full strength, and off with
    /// Increase Contrast.
    func testContextDotFollowsContrast() {
        XCTAssertEqual(AOMContextKind.alpha(.menuDot, increaseContrast: false), 1)
        XCTAssertEqual(AOMContextKind.alpha(.menuDot, increaseContrast: true), 0)
        XCTAssertEqual(AOMSize.menuContextDot, 4)
    }
}
