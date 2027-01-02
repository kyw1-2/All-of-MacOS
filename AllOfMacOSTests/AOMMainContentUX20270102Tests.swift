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
        XCTAssertTrue(primary.contains("text"))
        XCTAssertTrue(primary.contains("record"))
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
}
