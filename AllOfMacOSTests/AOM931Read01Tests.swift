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
}
