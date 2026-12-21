import AOMCore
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
        XCTAssertEqual(AOMPanelPage.allCases.filter(\.defaultIcon), [.now])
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

    /// Metering only while the panel is open on System, every 2 s.
    func testMeteringOnlyWhileSystemShows() {
        XCTAssertEqual(AOMPanelMetering.interval, 2)
        XCTAssertTrue(AOMPanelMetering.runs(panelShown: true, page: .system))
        XCTAssertFalse(AOMPanelMetering.runs(panelShown: false, page: .system))
        XCTAssertFalse(AOMPanelMetering.runs(panelShown: true, page: .now))
        XCTAssertFalse(AOMPanelMetering.runs(panelShown: true, page: .tools))
    }

    // MARK: Tools grid

    func testStandardLayoutMatchesTheMockup() {
        let layout = AOMTileLayout.load(defaults)
        XCTAssertEqual(layout, AOMTileLayout.standard)
        let placed = layout.placed()
        // Memory 2×2 at the left, Drag to Snap and Save Copies 2×1 beside it,
        // then four round keys in one row.
        XCTAssertEqual(placed.first { $0.spec.id == "memory" }.map { [$0.column, $0.row] }, [0, 0])
        XCTAssertEqual(placed.first { $0.spec.id == "snap" }.map { [$0.column, $0.row] }, [2, 0])
        XCTAssertEqual(placed.first { $0.spec.id == "saveCopies" }.map { [$0.column, $0.row] }, [2, 1])
        XCTAssertEqual(placed.filter { $0.spec.size == .unit }.map(\.row), [2, 2, 2, 2])
        XCTAssertEqual(layout.rowCount, 3)
    }

    /// Tile size and order persist.
    func testResizeReorderAndPersist() {
        var layout = AOMTileLayout.standard
        layout.resize("captureArea")
        XCTAssertEqual(layout.tiles.first { $0.id == "captureArea" }?.size, .wide)
        layout.move("shelf", by: -10)
        XCTAssertEqual(layout.tiles.first?.id, "shelf")
        layout.remove("warmth")
        XCTAssertFalse(layout.contains("warmth"))
        layout.add("keepAwake")
        XCTAssertTrue(layout.contains("keepAwake"))
        layout.add("keepAwake")
        XCTAssertEqual(layout.tiles.filter { $0.id == "keepAwake" }.count, 1)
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

    /// 1×1 76, 2×1 160 × 76, 2×2 160; four columns fit the 360 pt panel.
    func testTileFrames() {
        let unit = AOMTileLayout.frame(column: 0, row: 0, size: .unit, unit: AOMSize.tileUnit, gap: AOMSpace.tileGap)
        let wide = AOMTileLayout.frame(column: 2, row: 0, size: .wide, unit: AOMSize.tileUnit, gap: AOMSpace.tileGap)
        let large = AOMTileLayout.frame(column: 0, row: 0, size: .large, unit: AOMSize.tileUnit, gap: AOMSpace.tileGap)
        XCTAssertEqual(unit.size, CGSize(width: 76, height: 76))
        XCTAssertEqual(wide.size, CGSize(width: AOMSize.tileWide, height: 76))
        XCTAssertEqual(large.size, CGSize(width: AOMSize.tileWide, height: AOMSize.tileWide))
        XCTAssertLessThanOrEqual(wide.maxX, AOMSize.menuPanelWidth - AOMSpace.x3 * 2)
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
            focus: (start: at(23), title: "Focus round 3 of 4", detail: "25 min", running: false),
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

    /// The Now page shows three; Today six, then "Show All".
    func testBoardLimits() {
        let rows = (0..<9).map { AOMBoardItem(id: "\($0)", kind: .event, date: at(10 + Double($0)), title: "\($0)", status: .planned) }
        XCTAssertEqual(AOMTodayBoard.shown(rows, limit: AOMTodayBoard.panelLimit).rows.count, 3)
        let today = AOMTodayBoard.shown(rows, limit: AOMTodayBoard.todayLimit)
        XCTAssertEqual(today.rows.count, 6)
        XCTAssertEqual(today.more, 3)
    }

    // MARK: Ribbon

    func testRibbonClipsAndStacksOverlaps() {
        let blocks = AOMDayRibbon.blocks(
            events: [AOMDayEvent(id: "a", title: "English class", start: at(8), end: at(10)),
                     AOMDayEvent(id: "b", title: "Team call", start: at(9.5), end: at(10.5)),
                     AOMDayEvent(id: "c", title: "Late", start: at(23.5), end: at(25))],
            focus: [(start: at(13), end: at(14))], day: at(12), calendar: calendar)
        let a = blocks.first { $0.id == "event.a" }
        XCTAssertEqual(a?.kind, .classwork)
        XCTAssertEqual(a?.start, 9)
        XCTAssertEqual(blocks.first { $0.id == "event.b" }?.lane, 1)
        XCTAssertEqual(blocks.first { $0.id == "focus.0" }?.lane, 0)
        XCTAssertTrue(blocks.allSatisfy { $0.lane < AOMDayRibbon.laneLimit })
        XCTAssertEqual(AOMDayRibbon.position(9), 0)
        XCTAssertEqual(AOMDayRibbon.position(24), 1)
        XCTAssertEqual(AOMDayRibbon.position(30), 1)
    }

    /// The ribbon hides under 900 pt.
    func testRibbonHidesWhenNarrow() {
        XCTAssertFalse(AOMDayRibbon.shows(width: 899))
        XCTAssertTrue(AOMDayRibbon.shows(width: AOMSize.dayRibbonMinWidth))
    }

    // MARK: Context dot

    /// The dot is the context's colour at full strength, and off with
    /// Increase Contrast.
    func testContextDotFollowsContrast() {
        for kind in AOMContextKind.allCases {
            XCTAssertEqual(kind.alpha(.menuDot, increaseContrast: false), 1)
            XCTAssertEqual(kind.alpha(.menuDot, increaseContrast: true), 0)
        }
        XCTAssertEqual(AOMSize.menuContextDot, 4)
    }
}
