import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class AwakeWhileAppMenuTests: XCTestCase {
    func testStopIsPrependedWithoutMovingOrInvokingAppItems() throws {
        let menu = NSMenu()
        var calls: [String] = []
        let first = SystemToolMenuItem(title: "Alpha") { calls.append("Alpha") }
        let second = SystemToolMenuItem(title: "Beta") { calls.append("Beta") }
        menu.addItem(first)
        menu.addItem(second)

        SystemToolsModel.prependAwakeStop(to: menu, appName: "Beta") { calls.append("Stop") }

        let items = menu.items
        guard items.count == 4 else { return XCTFail("Expected Stop, separator and two apps") }
        XCTAssertTrue(items.allSatisfy { $0.menu === menu })
        let stop = try XCTUnwrap(items[0] as? SystemToolMenuItem)
        XCTAssertEqual(stop.title, "Stop (Awake While Beta Runs)")
        XCTAssertTrue(items[1].isSeparatorItem)
        XCTAssertTrue(items[2] === first)
        XCTAssertTrue(items[3] === second)
        XCTAssertTrue(calls.isEmpty)
        guard stop.target === stop, second.target === second else {
            return XCTFail("Only the synthetic menu items may receive actions")
        }
        _ = NSApplication.shared
        menu.performActionForItem(at: 0)
        menu.performActionForItem(at: 3)
        XCTAssertEqual(calls, ["Stop", "Beta"])
    }

    func testInactiveMenuKeepsOnlyItsDisabledEmptyState() {
        let menu = NSMenu()
        let empty = NSMenuItem(title: "No other apps are open", action: nil, keyEquivalent: "")
        empty.isEnabled = false
        menu.addItem(empty)

        SystemToolsModel.prependAwakeStop(to: menu, appName: nil) { XCTFail("Unexpected stop") }

        XCTAssertEqual(menu.numberOfItems, 1)
        XCTAssertTrue(menu.items.first === empty)
        XCTAssertTrue(empty.menu === menu)
        XCTAssertFalse(empty.isEnabled)
    }
}
