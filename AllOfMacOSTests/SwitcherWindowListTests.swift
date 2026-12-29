import AppKit
import XCTest
@testable import AllOfMacOS

final class SwitcherWindowListTests: XCTestCase {
    func testVisibleWindowCannotClaimMinimizedTwin() {
        let frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        let app = SwitcherApp(pid: 7, name: "App", bundleID: nil, isHidden: false, axWindows: [
            .init(title: "Dock", frame: frame, isMinimized: true, element: nil),
            .init(title: "Live", frame: frame, isMinimized: false, element: nil)
        ], windowMenu: [])
        let visible = SwitcherServerWindow(windowID: 1, pid: 7, title: "", frame: frame, layer: 0, isOnScreen: true, alpha: 1)
        let rows = SwitcherWindowList.build(server: [visible], apps: [7: app], recentApps: [])
        XCTAssertEqual(rows.map(\.title), ["Live", "Dock"])
        XCTAssertEqual(rows.map(\.state), [.normal, .minimized])
    }
}
