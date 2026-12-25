import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5: windows back on their monitor, workspaces, one brightness, pressed keys.
@MainActor
final class AOM95WindowsTests: XCTestCase {
    // MARK: Back on the monitor

    private func place(_ window: UInt32, _ display: String, x: CGFloat = 0.1, width: CGFloat = 0.5, pid: Int32 = 1) -> WindowReturnPlan.Place {
        .init(window: window, pid: pid, display: display, part: CGRect(x: x, y: 0.1, width: width, height: 0.5))
    }

    func testAPushedWindowGoesBack() {
        let before = [place(1, "monitor"), place(2, "mac")]
        let pushed = [place(1, "mac", x: 0.3), place(2, "mac")]
        XCTAssertEqual(WindowReturnPlan.moves(before: before, pushed: pushed, now: pushed, displays: ["mac", "monitor"]).map(\.window), [1])
        // Away again, or not there yet.
        XCTAssertTrue(WindowReturnPlan.moves(before: before, pushed: pushed, now: pushed, displays: ["mac"]).isEmpty)
        // It came back before anything was looked at.
        XCTAssertEqual(WindowReturnPlan.moves(before: before, pushed: nil, now: pushed, displays: ["mac", "monitor"]).map(\.window), [1])
    }

    func testWhatMacOSOrAHandPlacedStays() {
        let before = [place(1, "monitor"), place(2, "monitor"), place(3, "monitor"), place(4, "monitor"), place(5, "monitor")]
        let pushed = [place(1, "mac", x: 0.3), place(2, "mac", x: 0.3), place(3, "mac", x: 0.3), place(4, "mac", x: 0.3)]
        let now = [place(1, "monitor", x: 0.101), // macOS put it back
                   place(2, "mac", x: 0.45), // moved by hand since
                   place(3, "monitor", width: 0.3), // back, but smaller
                   place(4, "mac", x: 0.3, pid: 9), // the number is another app's now
                   place(5, "mac")] // opened since
        XCTAssertEqual(WindowReturnPlan.moves(before: before, pushed: pushed, now: now, displays: ["mac", "monitor"]).map(\.window), [3])
    }

    // MARK: Workspaces

    func testAWindowWaitsBehindACornerNoOtherDisplayHas() throws {
        let mac = CGRect(x: 0, y: 0, width: 1440, height: 900), window = CGRect(x: 100, y: 100, width: 800, height: 600)
        XCTAssertEqual(WorkspacePlan.parking(for: window, displays: [mac]), CGPoint(x: 1439, y: 899))
        // A monitor to the right that is taller: the left corner.
        let right = CGRect(x: 1440, y: 0, width: 2560, height: 1440)
        XCTAssertEqual(WorkspacePlan.parking(for: window, displays: [mac, right]), CGPoint(x: -799, y: 899))
        // Displays on every side: one point on its own display, none on another.
        let below = CGRect(x: -400, y: 900, width: 2400, height: 1200)
        for displays in [[mac, right], [mac, below], [mac, right, CGRect(x: -1920, y: 0, width: 1920, height: 1080)]] {
            let point = try XCTUnwrap(WorkspacePlan.parking(for: window, displays: displays))
            let parked = CGRect(origin: point, size: window.size)
            let seen = displays.map { $0.intersection(parked) }.filter { !$0.isNull && !$0.isEmpty }
            XCTAssertEqual(seen.map { $0.width * $0.height }, [1], "\(displays.count)")
        }
    }

    func testTheMenuListsUsedOnesAndOneFree() {
        XCTAssertEqual(WorkspacePlan.listed(occupied: [], current: 1), [1, 2])
        XCTAssertEqual(WorkspacePlan.listed(occupied: [2, 5], current: 1), [1, 2, 3, 5])
        XCTAssertEqual(WorkspacePlan.listed(occupied: Set(1...9), current: 4), Array(1...9))
    }

    /// Off, nothing is moved and no key is taken.
    func testWorkspacesDoNothingWhileOff() {
        XCTAssertFalse(Workspaces.shared.go(to: 2))
        XCTAssertFalse(Workspaces.shared.sendFront(to: 2))
        XCTAssertEqual(Workspaces.shared.current, 1)
        XCTAssertNil(Workspaces.menuItem())
        XCTAssertFalse(Workspaces.shared.isParked(1, at: .zero))
        XCTAssertEqual(Set(Workspaces.Keys.allCases.compactMap(\.flags)).count, 3)
        for type in [ActionType.goToWorkspace, .sendWindowToWorkspace, .togglePressedKeys] { XCTAssertTrue(Actions728.handles(type), type.rawValue) }
    }

    // MARK: Brightness

    func testDisplaysGoTogetherAndKeepTheirShare() {
        XCTAssertEqual(AllBrightness.level(of: [0.8, 0.4]), 0.6, accuracy: 0.0001)
        XCTAssertEqual(AllBrightness.moved([0.8, 0.4], to: 1), [1, 1])
        XCTAssertEqual(AllBrightness.moved([0.8, 0.4], to: 0), [0, 0])
        for level in stride(from: 0.0, through: 1, by: 0.1) {
            let new = AllBrightness.moved([0.8, 0.4], to: level)
            XCTAssertEqual(AllBrightness.level(of: new), level, accuracy: 0.0001, "the slider tells the truth")
            XCTAssertGreaterThanOrEqual(new[0], new[1])
            XCTAssertTrue(new.allSatisfy { (0...1).contains($0) })
        }
        XCTAssertEqual(AllBrightness.moved([0, 0], to: 0.5), [0.5, 0.5])
        XCTAssertEqual(AllBrightness.moved([1, 1], to: 1), [1, 1])
        XCTAssertTrue(AllBrightness.moved([], to: 1).isEmpty)
    }

    func testTheBrightnessTile() {
        XCTAssertTrue(AOMTileLayout.available.contains("brightness"))
        XCTAssertEqual(AOMBrightnessTileHost.state("62%", count: 2, isKnown: true).value, "62%")
        XCTAssertEqual(AOMBrightnessTileHost.state("Not available", count: 0, isKnown: false).word, "No display")
    }
}
