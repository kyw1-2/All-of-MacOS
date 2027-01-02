import AOMCore
import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendSceneRestore20270102Tests: XCTestCase {
    func testSceneOnlyNormalizesRootSlashAndDoesNotCountPrivateTab() {
        let origin = "https://example.invalid"
        XCTAssertEqual(SceneContents.key(origin), SceneContents.key(origin + "/"))
        XCTAssertNotEqual(SceneContents.key(origin + "/folder"), SceneContents.key(origin + "/folder/"))
        XCTAssertEqual(SceneContents.key(origin + "/?q=/"), origin + "/?q=/")
        let browser = PaletteBrowserTabs.browsers[1]
        let tabs: [PaletteBrowserTabs.Tab] = [
            .init(browser: browser, window: 1, index: 1, title: "Normal", url: origin + "/folder"),
            .init(browser: browser, window: 2, index: 1, title: "Private", url: origin + "/folder/", isPrivate: true)
        ]
        let keys = SceneOpener.openPageKeys(tabs)
        let wanted = [SceneContents.Tab(title: "One", url: origin + "/folder", window: 1),
                      SceneContents.Tab(title: "Two", url: origin + "/folder/", window: 1)]
        XCTAssertEqual(keys, [origin + "/folder"])
        XCTAssertEqual(SceneOpener.missing(wanted, open: keys), [wanted[1]])
    }

    func testUnobservedBrowserWindowsCannotAuthorizeOpeningMissingTabs() {
        let browser = PaletteBrowserTabs.browsers[1]
        let broken = PaletteBrowserTabs.parse("not json", browser: browser)
        XCTAssertTrue(broken.malformed)
        XCTAssertNil(SceneOpener.observedPageKeys(broken))
        let partial = PaletteBrowserTabs.parse(#"{"windows":[{"index":1,"titles":["One"],"urls":["https://example.invalid"]},{"index":2,"error":"unreadable"}]}"#, browser: browser)
        XCTAssertEqual(partial.tabs.count, 1)
        XCTAssertNil(SceneOpener.observedPageKeys(partial))
        let empty = PaletteBrowserTabs.parse(#"{"windows":[]}"#, browser: browser)
        XCTAssertEqual(SceneOpener.observedPageKeys(empty), [])
    }

    func testMissingDisplayMakesWindowStepRetryable() {
        XCTAssertEqual(SceneOpener.outcome(total: 2, byOrder: 0, missing: 0, failed: 0, noDisplay: 1),
                       .failed("1 was on a display that isn't connected"))
    }

    func testTerminalProcessGraphAssignsFirstShellsToNearestSeparateTerminal() {
        let processes: [pid_t: (parent: pid_t, name: String)] = [
            10: (1, "Terminal"), 11: (10, "login"), 12: (11, "-zsh"), 13: (12, "zsh"),
            20: (1, "Terminal"), 21: (20, "zsh"), 30: (1, "Other"), 31: (30, "fish")
        ]
        let owners = SceneReader.firstShellOwners(under: [10, 20], processes: processes)
        XCTAssertEqual(owners.map(\.shell), [12, 21])
        XCTAssertEqual(owners.map(\.terminal), [10, 20])
        let apps: [(id: String, name: String, pid: pid_t)] = [
            ("fixture.terminal", "Terminal", 10), ("fixture.terminal", "Terminal", 20), ("fixture.other", "Other", 30)
        ]
        let paths = SceneReader.terminalPaths(apps: apps, paths: [
            .init(terminal: 10, path: "/fixture/one"), .init(terminal: 20, path: "/fixture/two")
        ])
        XCTAssertEqual(paths.count, 1)
        XCTAssertEqual(paths.first?.paths, ["/fixture/one", "/fixture/two"])
    }
}
