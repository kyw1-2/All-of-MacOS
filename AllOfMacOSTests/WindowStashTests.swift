import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.4: windows behind the edge of the display.
final class WindowStashTests: XCTestCase {
    @MainActor
    func testStashRecoveryKeepsUnreadableRecordsAndOnlyConsumesSuccessfulMatches() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let broken = Data("[{".utf8)
        defaults.set(broken, forKey: "AOMStashedWindows")
        WindowStash(defaults: defaults).recover()
        XCTAssertEqual(defaults.data(forKey: "AOMStashedWindows"), broken)

        let hidden = CGRect(x: -490, y: 0, width: 500, height: 400)
        let saved = [10, 20, 30].map { x in
            WindowStash.Saved(pid: getpid(), bundleID: "demo", hidden: hidden, original: hidden.offsetBy(dx: CGFloat(x), dy: 0))
        }
        let target = WindowManager.Target(window: AXUIElementCreateApplication(getpid()), pid: getpid())
        let windows = ["a", "b"].map {
            WindowManager.OpenWindow(target: target, bundleID: "demo", title: "", identifier: $0, frame: hidden)
        }
        var tried: [String] = []
        let pending = WindowStash.restore(saved, from: windows) { _, window in
            tried.append(window.identifier)
            return window.identifier == "b"
        }
        XCTAssertEqual(tried, ["a", "b"])
        XCTAssertEqual(pending.map { $0.original }, [saved[0].original, saved[2].original])
    }

    @MainActor
    func testStashRecordsTheHomeBeforeTheFirstSlide() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stash = WindowStash(defaults: defaults)
        let target = WindowManager.Target(window: AXUIElementCreateApplication(getpid()), pid: getpid())
        let home = CGRect(x: 80, y: 60, width: 600, height: 400)
        let hidden = WindowStashPlan.hidden(home, on: mac, side: .left)
        stash.beginSlide(.init(target: target, appName: "Demo", bundleID: "demo", title: "", original: home,
                               side: .left, display: mac, hidden: hidden, shown: home, closes: nil))
        XCTAssertTrue(stash.holds(target))
        XCTAssertTrue(stash.items.isEmpty)
        let bytes = try XCTUnwrap(defaults.data(forKey: "AOMStashedWindows"))
        let records = try JSONDecoder().decode([WindowStash.Saved].self, from: bytes)
        XCTAssertEqual(records.map { $0.original }, [home])
        XCTAssertEqual(records.map { $0.hidden }, [hidden])
    }

    private let mac = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let television = CGRect(x: 1440, y: -100, width: 1920, height: 1080)

    func testTheNearerFreeSide() {
        let left = CGRect(x: 100, y: 100, width: 600, height: 500), right = CGRect(x: 800, y: 100, width: 600, height: 500)
        XCTAssertEqual(WindowStashPlan.side(for: left, on: mac, others: []), .left)
        XCTAssertEqual(WindowStashPlan.side(for: right, on: mac, others: []), .right)
        XCTAssertEqual(WindowStashPlan.side(for: right, on: mac, others: [television]), .left, "it would show on the television")
        XCTAssertEqual(WindowStashPlan.side(for: right, on: mac, others: [television.offsetBy(dx: 0, dy: 900)]), .right, "the television is further down")
        XCTAssertNil(WindowStashPlan.side(for: right, on: mac, others: [television, television.offsetBy(dx: -3360, dy: 0)]))
    }

    func testAStripStaysAndTheWindowComesBackToTheEdge() {
        let window = CGRect(x: 500, y: 700, width: 600, height: 400)
        XCTAssertEqual(WindowStashPlan.hidden(window, on: mac, side: .right).minX, 1440 - WindowStashPlan.sliver)
        XCTAssertEqual(WindowStashPlan.hidden(window, on: mac, side: .left).maxX, WindowStashPlan.sliver)
        XCTAssertEqual(WindowStashPlan.hidden(window, on: mac, side: .left).size, window.size)
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 805)
        XCTAssertEqual(WindowStashPlan.shown(window, in: visible, side: .right), CGRect(x: 840, y: 430, width: 600, height: 400))
        XCTAssertEqual(WindowStashPlan.shown(window, in: visible, side: .left).minX, 0)
        XCTAssertEqual(WindowStashPlan.shown(CGRect(x: 0, y: 0, width: 2000, height: 1000), in: visible, side: .right).origin, CGPoint(x: 0, y: 25))
    }

    func testThePointerMeansTheWindowBesideIt() {
        let windows = [CGRect(x: 1430, y: 100, width: 10, height: 500), CGRect(x: 1430, y: 400, width: 10, height: 400)]
        XCTAssertEqual(WindowStashPlan.pick(150, among: windows), 0)
        XCTAssertEqual(WindowStashPlan.pick(560, among: windows), 1)
        XCTAssertNil(WindowStashPlan.pick(50, among: windows))
    }

    func testTheSlideArrives() {
        XCTAssertEqual(WindowStashPlan.eased(0), 0)
        XCTAssertEqual(WindowStashPlan.eased(1), 1)
        XCTAssertEqual(WindowStashPlan.eased(4), 1)
        XCTAssertGreaterThan(WindowStashPlan.eased(0.5), 0.8)
    }

    /// Every sign the new tools use is one macOS has.
    @MainActor func testTheSymbolsExist() {
        let used = EverydayCommand.allCases.map(\.symbol) + (0...4).map { SoundOutputOrderService.Row(uid: "", name: "", kind: $0).symbol }
            + ["sidebar.squares.left", "sidebar.squares.right", "bolt.fill", "capslock", "keyboard", "a.square", "character.book.closed", "photo.badge.plus",
               "rectangle.righthalf.inset.filled.arrow.right", "hifispeaker.2", "arrow.triangle.swap", "hand.raised", "speaker.slash", "pc",
               "character.cursor.ibeam", "doc.zipper", "textformat", "questionmark.app", "questionmark.folder", "app.badge", "minus.circle", "cursorarrow.and.square.on.square.dashed"]
        for name in used { XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name) }
    }
}
