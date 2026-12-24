import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.3.1, the line-by-line read of the menu bar, the island and the floating
/// panels: what each fix there promises, where it can be asked without a screen.
final class AOM931Read01Tests: XCTestCase {
    // MARK: What a notice without a kind is

    /// With Failures Only, the default, a refusal taken for a completion is
    /// not shown at all.
    func testARefusalIsNotTakenForACompletion() {
        let refusals: [(title: String, detail: String, kind: HUDFeedbackKind)] = [
            // macOS's own errors have a curly apostrophe.
            ("Dictation", "The operation couldn’t be completed. (com.apple.coreaudio.avfaudio error 560227702.)", .failure),
            ("Quick Access — Save All", "3 saved, 1 could not be saved", .failure),
            ("Cleaning Mode", "Allow Accessibility first", .permission),
            ("Mirror", "Allow Microphone in System Settings", .permission),
            ("Menu Bar", "Turn on Hide icons in Menu Bar › General.", .unsupported),
            ("Dropbox", "Isn't in the menu bar right now.", .unsupported),
            ("Timer", "8 timers are running already", .busy),
        ]
        for (title, detail, kind) in refusals {
            XCTAssertEqual(HUDPolicy.classifyLegacy(title: title, detail: detail), kind, title)
            XCTAssertTrue(HUDPolicy.allows(kind, preferences: HUDPreferences()), title)
        }
        for (title, detail) in [("Hold ⌘ On", "Hold ⌘ for 1 s to see an app's shortcuts."), ("Copied", "Image copied"),
                                ("Quick Access — Save All", "4 saved"), ("Caffeine", "ON — until turned off")] {
            XCTAssertEqual(HUDPolicy.classifyLegacy(title: title, detail: detail), .completed, title)
        }
    }

    // MARK: The island

    /// Without a notch the second activity's circle opens the island, as the
    /// pill beside it does; beside a notch the menu bar's icons keep their clicks.
    func testTheSecondActivitysCircleOpensTheIsland() {
        let plain = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleTop: 876,
                                            safeTop: 0, leftArea: 0, rightArea: 0)
        let circle = plain.detached(beside: plain.island(.compact))
        XCTAssertFalse(plain.hoverZone(.compact, rows: 1).contains(CGPoint(x: circle.midX, y: circle.midY)))
        let zone = plain.hoverZone(.compact, rows: 2, second: true)
        XCTAssertTrue(zone.contains(circle))
        XCTAssertTrue(plain.hoverZone(.expanded, rows: 2).contains(circle), "and it is under the pointer once open")
        let notched = AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 945,
                                              safeTop: 37, leftArea: 664, rightArea: 664)
        XCTAssertEqual(notched.hoverZone(.compact, rows: 2, second: true), notched.notch)
    }

    // MARK: Behind the menu bar

    /// The list of every window is asked for only where it is looked at.
    func testTheWindowListIsReadOnlyForADisplayThatKeepsNoRoom() {
        let main = MenuBarBackdropPlan.Display(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleTop: 876)
        let full = MenuBarBackdropPlan.Display(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visibleTop: 1080)
        XCTAssertFalse(MenuBarBackdropPlan.needsBars(displays: [main], separateSpaces: true))
        XCTAssertTrue(MenuBarBackdropPlan.needsBars(displays: [main, full], separateSpaces: true))
        XCTAssertFalse(MenuBarBackdropPlan.needsBars(displays: [main, full], separateSpaces: false), "only the first has a bar")
        // Without the list the answer is the same one.
        let bar = CGRect(x: 0, y: 870, width: 1440, height: 30)
        XCTAssertEqual(MenuBarBackdropPlan.frames(displays: [main], bars: [], separateSpaces: true),
                       MenuBarBackdropPlan.frames(displays: [main], bars: [bar], separateSpaces: true))
    }

    // MARK: The menu bar panel

    func testANoteInASentenceKeepsItsUnits() {
        XCTAssertEqual(AOMPanelStatus.clause("Free of 494 GB"), "free of 494 GB")
        XCTAssertEqual(AOMPanelStatus.clause(""), "")
        let memory = AOMPanelStatus.memory(.init(used: 8_589_934_592, total: 17_179_869_184, pressureLevel: nil))
        XCTAssertTrue(memory.spoken.contains(memory.note), memory.spoken)
        XCTAssertTrue(memory.note.contains("GB"), memory.note)
    }

    /// Paused with AOM, Drag to Snap says so under its key and takes no press.
    func testATileThatCanDoNothingNowSaysWhy() {
        func tile(engineOn: Bool) -> AOMTileState {
            AOMTileState(title: "Drag to Snap", subtitle: engineOn ? "On" : "AOM paused", symbol: "x", isOn: engineOn,
                         value: engineOn ? nil : "Paused", isEnabled: engineOn, run: {})
        }
        XCTAssertEqual(tile(engineOn: true).word, "On")
        XCTAssertEqual(tile(engineOn: false).word, "Paused")
        XCTAssertEqual(tile(engineOn: false).help, "Drag to Snap, AOM paused")
        XCTAssertTrue(AOMTileState(title: "Area", subtitle: "Capture", symbol: "x", run: {}).isEnabled, "on unless said otherwise")
    }
}
