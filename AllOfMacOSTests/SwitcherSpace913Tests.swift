import XCTest
@testable import AllOfMacOS

final class SwitcherSpace913Tests: XCTestCase {
    func testWindowMenuEntryCannotVouchForBothAVisibleAndClosedWindow() {
        let frame = CGRect(x: 40, y: 60, width: 540, height: 410)
        let live = SwitcherServerWindow(windowID: 1, pid: 3, title: "Report", frame: frame, layer: 0, isOnScreen: true, alpha: 1)
        let old = SwitcherServerWindow(windowID: 2, pid: 3, title: "Report", frame: frame, layer: 0, isOnScreen: false, alpha: 1)
        var app = SwitcherApp(pid: 3, name: "Test", bundleID: nil, isHidden: false, axWindows: [], windowMenu: [("Report", nil)])
        for list in [[live, old], [old, live]] {
            XCTAssertEqual(SwitcherWindowList.build(server: list, apps: [3: app], recentApps: []).map(\.windowID), [1])
        }
        app.axWindows = [.init(title: "Report", frame: frame, isMinimized: false, element: nil)]
        var untitled = live
        untitled.title = ""
        XCTAssertEqual(SwitcherWindowList.build(server: [old, untitled], apps: [3: app], recentApps: []).map(\.windowID), [1])
        app.windowMenu.append(("Report", nil))
        XCTAssertEqual(SwitcherWindowList.build(server: [old, live], apps: [3: app], recentApps: []).map(\.state), [.normal, .otherSpace])
    }
}
