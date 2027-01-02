import AOMCore
@testable import AllOfMacOS
import XCTest

/// Pure main-window information architecture contracts. No app, screen
/// capture, clipboard, or real user data is needed to check the mappings.
@MainActor
final class AOMMainContentUX20270102Tests: XCTestCase {
    func testCaptureCompactModesRetainEveryPrimaryCommand() {
        let primary = Set(CaptureStudioView.persistentActionIDs)
        let modes = Set(CaptureStudioView.screenshotModeIDs)
        XCTAssertTrue(primary.isDisjoint(with: modes))
        XCTAssertEqual(primary.union(modes), Set(CaptureStudioView.tileIDs))
        XCTAssertEqual(CaptureStudioView.persistentActionIDs.first, "area")
        XCTAssertTrue(primary.contains("record"))
        // 9.28: two stand out, text is the last of the modes in More.
        XCTAssertEqual(primary.count, 2)
        XCTAssertTrue(modes.contains("text"))
    }

    func testClipboardResponsiveHeaderChoosesStableStackedLayoutAtNarrowWidths() {
        XCTAssertFalse(ClipboardStudioView.wideSearchHeader(440))
        XCTAssertTrue(ClipboardStudioView.wideSearchHeader(760))
        XCTAssertFalse(ClipboardStudioView.wideBoardHeader(760))
        XCTAssertTrue(ClipboardStudioView.wideBoardHeader(1200))
        XCTAssertEqual(ClipboardStudioView.meaningTitle(short: false), "By Meaning")
    }
    func testEveryFileToolHasOneNamedSearchableEntry() {
        let tools = FilesToolDirectory.groups.flatMap { $0.tools.map(\.tool) }
        XCTAssertEqual(Set(tools), Set(FileToolsModel.Tool.allCases))
        XCTAssertEqual(tools.count, Set(tools).count)
        XCTAssertEqual(FilesToolDirectory.matching("compare folders").flatMap(\.tools).map(\.tool), [.folderCompare])
        XCTAssertTrue(FilesToolDirectory.matching("압축").flatMap(\.tools).contains { $0.tool == .zipExtract })
        XCTAssertTrue(FilesToolDirectory.matching("unmatchable-test-term").isEmpty)
        XCTAssertEqual(FilesPage.Area.allCases, [.workspace, .tools, .setup, .activity])
    }
    func testRecapScopeNamesRespectCalendarDayAndRetainedHistory() {
        XCTAssertEqual(StatisticsView.Mode.gestures.rawValue, "Gestures")
        XCTAssertEqual(StatisticsView.Mode.gestures.title, "Activity")
        XCTAssertEqual(StatisticsView.Period.day.title(for: .gestures), "Last 24 Hours")
        XCTAssertEqual(StatisticsView.Period.day.title(for: .time), "Today")
        XCTAssertEqual(StatisticsView.Period.all.title(for: .time), "Last 90 Days")
        XCTAssertEqual(AOMRecapPoster.periodTitle(.week), "Today and the previous 6 days")
        XCTAssertEqual(AOMRecapPoster.chartTitle(.all), "Recent weeks of activity")
    }
    func testTextActionsSearchIncludesWhatAnActionActuallyDoes() {
        XCTAssertTrue(TextActionsPage.matches(.copyWithSource, query: "page address"))
        XCTAssertTrue(TextActionsPage.matches(.formatJSON, query: "JSON"))
        XCTAssertFalse(TextActionsPage.matches(.formatJSON, query: "speak"))
        XCTAssertTrue(TextActionID.allCases.allSatisfy { TextActionsPage.matches($0, query: " ") })
    }
}
