import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2.1: ⇧⌘6 is a strip along the top again, and the menu bar has a
/// background of its own.
@MainActor
final class AOM921Tests: XCTestCase {
    private func sample(_ kind: CaptureKind = .area, title: String? = nil) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(image: try XCTUnwrap(context.makeImage()), kind: kind,
                                   capturedAt: Date(), windowTitle: title, fileURL: nil)
    }

    // MARK: The strip of captures

    func testTheStripLiesAlongTheTopAsHighAsTheClipboards() {
        let visible = CGRect(x: 0, y: 60, width: 1440, height: 810), height: CGFloat = 326
        let frame = CaptureShelfController.frame(in: visible, height: height)
        XCTAssertEqual(frame, CGRect(x: 8, y: 870 - 8 - height, width: 1424, height: height))
        XCTAssertEqual(ClipboardPanelController.clampedHeight(height, visibleHeight: visible.height), height)
        // It comes down from above, never from past the display's own top edge
        // (a display may lie above this one).
        let start = CaptureShelfController.start(of: frame, on: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(start.minY, frame.minY + 28)
        let low = CaptureShelfController.start(of: frame, on: CGRect(x: 0, y: 0, width: 1440, height: 875))
        XCTAssertEqual(low.maxY, 875)
        XCTAssertEqual(CaptureShelfController.start(of: frame, on: CGRect(x: 0, y: 0, width: 1440, height: 800)), frame)
    }

    func testArrowsMoveAndShiftTakesThoseOnTheWay() throws {
        let state = CaptureShelfState(), shown = try (0..<5).map { _ in try sample() }, ids = shown.map(\.id)
        state.move(1, in: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), [ids[0]], "the first key lands on the newest")
        state.move(1, in: shown)
        state.move(1, extending: true, in: shown)
        state.move(1, extending: true, in: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), Array(ids[1...3]))
        XCTAssertEqual(state.scrollTarget, ids[3])
        state.move(-1, extending: true, in: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), Array(ids[1...2]), "and gives back what ⇧ took too far")
        state.move(shown.count, in: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), [ids[4]])
        state.move(1, in: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), [ids[4]], "the last stays the last")
    }

    func testEscClearsBeforeItCloses() throws {
        let state = CaptureShelfState(), shown = try [sample(title: "Safari"), sample()]
        state.chooseAll(in: shown)
        state.query = "saf"
        XCTAssertTrue(state.stepBack())
        XCTAssertEqual(state.query, "")
        XCTAssertEqual(state.count, 2)
        XCTAssertTrue(state.stepBack())
        XCTAssertEqual(state.count, 0)
        XCTAssertFalse(state.stepBack(), "the strip itself closes")
    }

    func testWhatIsNotShownIsNotChosen() throws {
        let state = CaptureShelfState()
        let picture = try sample(title: "Safari"), movie = try sample(.videoRecording), all = [picture, movie]
        state.chooseAll(in: all)
        state.filter = .recordings
        XCTAssertEqual(state.entries(in: all).map(\.id), [movie.id])
        state.reconcile(with: state.entries(in: all))
        XCTAssertEqual(state.chosenEntries(in: all).map(\.id), [movie.id], "Delete never reaches a capture out of sight")
        state.filter = .all
        state.query = "safari"
        XCTAssertEqual(state.entries(in: all).map(\.id), [picture.id])
        state.reconcile(with: state.entries(in: all))
        XCTAssertEqual(state.count, 0, "the recording went out of sight, and the picture was never clicked again")
    }

    func testTheCardAfterARemovedOneTakesItsPlace() throws {
        let state = CaptureShelfState(), shown = try (0..<4).map { _ in try sample() }, ids = shown.map(\.id)
        state.click(ids[1], in: shown)
        state.willRemove([ids[1]], from: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), [ids[2]])
        state.click(ids[0], in: shown)
        state.click(ids[3], command: true, in: shown)
        state.willRemove([ids[0], ids[3]], from: shown)
        XCTAssertEqual(state.chosenEntries(in: shown).map(\.id), [ids[2]], "9.3: as in every list")
    }

    /// Esc is held back from the app in front while the strip shows.
    func testEscIsTheStripsWhileItShows() {
        XCTAssertFalse(KeyTap.escapeCloses)
        KeyTap.set(.captureShelf, takesKeys: true)
        XCTAssertTrue(KeyTap.escapeCloses)
        KeyTap.set(.captureShelf, takesKeys: false)
        XCTAssertFalse(KeyTap.escapeCloses)
    }

    // MARK: Behind the menu bar

    private let main = MenuBarBackdropPlan.Display(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visibleTop: 1049)
    private let above = CGRect(x: 480, y: 1080, width: 1440, height: 900)

    func testEachDisplaysBarGetsABackground() {
        let second = MenuBarBackdropPlan.Display(frame: above, visibleTop: above.maxY - 31)
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main, second], bars: [], separateSpaces: true),
                       [CGRect(x: 0, y: 1049, width: 1920, height: 31), CGRect(x: 480, y: 1949, width: 1440, height: 31)])
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main, second], bars: [], separateSpaces: false).count, 1,
                       "with one Space for all, only the first display has a bar")
    }

    func testADisplayThatKeepsNoRoomFreeGoesByItsBar() {
        // A full-screen Space, or a display macOS has not laid out yet.
        let full = MenuBarBackdropPlan.Display(frame: above, visibleTop: above.maxY)
        let bar = CGRect(x: 480, y: above.maxY - 24, width: 1440, height: 24)
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main, full], bars: [bar], separateSpaces: true)[1].height, 25)
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main, full], bars: [], separateSpaces: true)[1].height, 31, "as on the other display")
        var notch = full
        notch.safeTop = 37
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main, notch], bars: [], separateSpaces: true)[1].height, 38)
    }

    func testTheWindowServersBarsAreFoundOnEachDisplay() {
        // Its list counts down from the top of the first display.
        let windows: [(layer: Int, bounds: CGRect)] = [
            (24, CGRect(x: 0, y: 0, width: 1920, height: 30)), (24, CGRect(x: 480, y: -900, width: 1440, height: 30)),
            (25, CGRect(x: 1500, y: 0, width: 40, height: 30)), (24, CGRect(x: 0, y: -30, width: 1920, height: 30)),
        ]
        XCTAssertEqual(MenuBarBackdropPlan.bars(in: windows, menuBarLayer: 24, displays: [main.frame, above]),
                       [CGRect(x: 0, y: 1050, width: 1920, height: 30), CGRect(x: 480, y: 1950, width: 1440, height: 30)],
                       "an icon isn't a bar, nor is one that has slid away")
    }

    func testNothingIsDrawnWithoutABarToStandBehind() {
        XCTAssertTrue(MenuBarBackdropPlan.isShown(isOn: true, barHides: false, appHidesBar: false, solidBar: false))
        XCTAssertFalse(MenuBarBackdropPlan.isShown(isOn: false, barHides: false, appHidesBar: false, solidBar: false))
        XCTAssertFalse(MenuBarBackdropPlan.isShown(isOn: true, barHides: true, appHidesBar: false, solidBar: false))
        XCTAssertFalse(MenuBarBackdropPlan.isShown(isOn: true, barHides: false, appHidesBar: true, solidBar: false))
        XCTAssertFalse(MenuBarBackdropPlan.isShown(isOn: true, barHides: false, appHidesBar: false, solidBar: true))
    }

    /// Over white the bar is told apart, and the words on it stay easy to read.
    func testTheBarIsSeenOverWhiteAndItsWordsStayReadable() {
        func luminance(_ grey: Double) -> Double { grey <= 0.04045 ? grey / 12.92 : pow((grey + 0.055) / 1.055, 2.4) }
        func contrast(_ a: Double, _ b: Double) -> Double {
            let (x, y) = (luminance(a), luminance(b))
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        var last = 1.0
        for strength in MenuBarBackdropPlan.Strength.allCases {
            let bar = 1 - MenuBarBackdropPlan.tint(strength, whiteWords: false)
            XCTAssertLessThan(bar, last, "\(strength) is darker than the one before")
            XCTAssertGreaterThanOrEqual(contrast(bar, 0), 7)
            last = bar
            // White words over a light picture gain from it.
            XCTAssertGreaterThan(contrast(1 - MenuBarBackdropPlan.tint(strength, whiteWords: true), 1), contrast(bar, 1))
        }
        let (white, alpha) = MenuBarBackdropPlan.line(whiteWords: false)
        XCTAssertGreaterThan(contrast(1 - alpha, 1), 1.7, "the line under the bar")
        XCTAssertEqual(white, 0)
    }

    func testTheBackgroundIsOnUntilItIsTurnedOff() {
        let defaults = UserDefaults.standard, on = defaults.object(forKey: MenuBarBackdrop.enabledKey), strength = defaults.object(forKey: MenuBarBackdrop.strengthKey)
        defer { defaults.set(on, forKey: MenuBarBackdrop.enabledKey); defaults.set(strength, forKey: MenuBarBackdrop.strengthKey) }
        defaults.removeObject(forKey: MenuBarBackdrop.enabledKey)
        defaults.removeObject(forKey: MenuBarBackdrop.strengthKey)
        XCTAssertTrue(MenuBarBackdrop.isOn)
        XCTAssertEqual(MenuBarBackdrop.strength, .medium)
        MenuBarBackdrop.isOn = false
        MenuBarBackdrop.strength = .strong
        XCTAssertFalse(MenuBarBackdrop.isOn)
        XCTAssertEqual(MenuBarBackdrop.strength, .strong)
        defaults.set("something else", forKey: MenuBarBackdrop.strengthKey)
        XCTAssertEqual(MenuBarBackdrop.strength, .medium)
    }
}
