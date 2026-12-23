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
}
