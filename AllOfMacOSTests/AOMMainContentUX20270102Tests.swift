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
}
