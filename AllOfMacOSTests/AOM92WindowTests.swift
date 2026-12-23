import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 09): placing windows, displays and scenes.
@MainActor
final class AOM92WindowTests: XCTestCase {
    func testActionsUnderTheCursorNeedNoWindowOfTheAppInFront() {
        let actions = ActionType.allCases.filter { "\($0)".hasSuffix("WindowUnderCursor") && $0.category == .windowManagement
            && $0 != .togglePinWindowUnderCursor }
        XCTAssertEqual(Set(actions), Set(WindowManager.underPointer.keys))
        for action in actions { XCTAssertFalse(action.needsFocusedWindow, action.rawValue) }
    }

    func testABatchOfWindowsGoesAppByApp() {
        func saved(_ pid: pid_t, _ x: CGFloat) -> WindowManager.Saved {
            .init(target: .init(window: AXUIElementCreateApplication(pid), pid: pid), frame: CGRect(x: x, y: 0, width: 10, height: 10))
        }
        let groups = WindowManager.byApp([saved(7, 1), saved(3, 2), saved(7, 3), saved(9, 4), saved(3, 5)])
        XCTAssertEqual(groups.map { $0.map(\.frame.minX) }, [[1, 3], [2, 5], [4]])
        XCTAssertTrue(WindowManager.byApp([]).isEmpty)
    }
}
