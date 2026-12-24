import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4: capturing one part of a window.
final class WindowPartsTests: XCTestCase {
    private let window = CGRect(x: 100, y: 100, width: 800, height: 600)
    private let button = CGRect(x: 220, y: 140, width: 80, height: 28)

    func testFromTheButtonOutToTheWindow() {
        let bar = CGRect(x: 100, y: 128, width: 800, height: 52)
        let steps = WindowParts.steps([.init(frame: button), .init(frame: button.insetBy(dx: -1, dy: -1)), .init(frame: bar), .init(frame: window)], in: window)
        XCTAssertEqual(steps, [button, bar, window], "what looks the same is one step")
        XCTAssertEqual(WindowParts.steps([], in: window), [window], "an app that doesn't answer leaves the window")
        XCTAssertEqual(WindowParts.steps([.init(frame: window.insetBy(dx: 1, dy: 1))], in: window), [window])
    }

    func testHairlinesAndEmptyOnesAreNoParts() {
        XCTAssertEqual(WindowParts.steps([.init(frame: CGRect(x: 220, y: 140, width: 80, height: 1)), .init(frame: .zero), .init(frame: button)], in: window), [button, window])
    }

    /// A page is taller than the window; what shows of it is a part.
    func testOnlyWhatShowsOfALongPage() {
        let paragraph = CGRect(x: 320, y: -400, width: 500, height: 2000), page = CGRect(x: 300, y: 180, width: 600, height: 520)
        XCTAssertEqual(WindowParts.steps([.init(frame: paragraph), .init(frame: page, clips: true)], in: window),
                       [CGRect(x: 320, y: 180, width: 500, height: 520), page, window])
        XCTAssertEqual(WindowParts.steps([.init(frame: CGRect(x: 300, y: 650, width: 700, height: 300))], in: window),
                       [CGRect(x: 300, y: 650, width: 600, height: 50), window])
    }

    func testTheChosenSizeStaysWhileThePointerIsOnIt() {
        let bar = CGRect(x: 100, y: 128, width: 800, height: 52)
        XCTAssertEqual(WindowParts.kept(bar, in: [button, bar, window]), 1)
        XCTAssertEqual(WindowParts.kept(CGRect(x: 0, y: 0, width: 9, height: 9), in: [button, bar, window]), 0)
        XCTAssertEqual(WindowParts.kept(nil, in: [button, window]), 0)
        XCTAssertEqual(WindowParts.moved(0, by: -1, of: 3), 0)
        XCTAssertEqual(WindowParts.moved(1, by: 1, of: 3), 2)
        XCTAssertEqual(WindowParts.moved(2, by: 1, of: 3), 2)
    }

    func testTheHintNamesTheKeyOnlyWhileItWorks() {
        let before = CaptureSettings.picksParts
        defer { CaptureSettings.picksParts = before }
        CaptureSettings.picksParts = true
        XCTAssertTrue(SelectionOverlayScope.areaOrWindow.areaShortcuts.contains("⇥"))
        XCTAssertFalse(SelectionOverlayScope.scrollingArea.areaShortcuts.contains("⇥"))
        CaptureSettings.picksParts = false
        XCTAssertFalse(SelectionOverlayScope.areaOrWindow.areaShortcuts.contains("⇥"))
        XCTAssertTrue(CaptureSettings.backedUpKeys.contains("AOMCapturePicksParts"))
    }
}
