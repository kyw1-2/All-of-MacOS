import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherSearchMenuTests: XCTestCase {
    func testViewSearchAndReopenUseOnlyTheStandaloneLauncher() {
        var calls: [String] = []
        let item = AOMSearchMenuItem(showLauncher: { calls.append("panel") },
                                     showPreview: { calls.append("main") })
        item.open()
        item.open()
        XCTAssertEqual(calls, ["panel", "panel"])
    }

    func testIsolatedPreviewKeepsTheInWindowPalette() {
        var shown = 0
        let item = AOMSearchMenuItem(showLauncher: { XCTFail("Preview must stay in the main window") },
                                     showPreview: { shown += 1 })
        item.open(isPreview: true)
        XCTAssertEqual(shown, 1)
    }
}
