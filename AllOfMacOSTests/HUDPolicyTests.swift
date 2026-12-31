import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

final class HUDPolicyTests: XCTestCase {
    /// 9.2: the island holds one short line. A failure or a file's name in it
    /// was cut in the middle, on the notch's display whatever Settings said.
    func testTheIslandTakesOnlyWhatFitsIt() {
        func takes(_ kind: HUDFeedbackKind, _ subject: HUDSubject? = nil, detail: String? = nil, value: Double? = nil) -> Bool {
            HUDPolicy.islandTakes(kind, subject: subject, detail: detail, value: value)
        }
        XCTAssertTrue(takes(.volume, detail: "37%", value: 0.37))
        XCTAssertTrue(takes(.brightness, value: 0.5))
        XCTAssertTrue(takes(.gesture, .snap))
        XCTAssertTrue(takes(.completed, .copy))
        XCTAssertFalse(takes(.volume), "no value to draw")
        XCTAssertFalse(takes(.completed, .copy, detail: "Quarterly report.pdf"), "the name has to be read")
        XCTAssertFalse(takes(.completed), "Wi-Fi On, 2 Disks Ejected")
        XCTAssertFalse(takes(.gesture, detail: "Maximize Window"), "a trigger names its action")
        for kind in [HUDFeedbackKind.failure, .permission, .unsupported, .busy, .explicit, .progress] {
            XCTAssertFalse(takes(kind, .snap), kind.rawValue)
        }
    }

    func testDefaultRefusesTwentyVisibleGestureBanners() {
        let policy = HUDPreferences()
        XCTAssertTrue((0..<20).allSatisfy { _ in !HUDPolicy.allows(.gesture, preferences: policy) })
        XCTAssertFalse(HUDPolicy.allows(.completed, preferences: policy))
        XCTAssertFalse(HUDPolicy.allows(.volume, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.failure, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.permission, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.unsupported, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.busy, preferences: policy))
    }

    func testBusyRefusalsShowWithFailuresOnlyButBackgroundStatusDoesNot() {
        for (title, detail) in [("Capture In Progress", "Finish or cancel the current capture first."),
                                ("Already recording", "Stop the current recording first."),
                                ("A Scene Is Running", "Wait for it, or cancel it first.")] {
            let kind = HUDPolicy.classifyLegacy(title: title, detail: detail)
            XCTAssertEqual(kind, .busy, title)
            XCTAssertTrue(HUDPolicy.allows(kind, preferences: HUDPreferences()), title)
        }
        let status = HUDPolicy.classifyLegacy(title: "Reconnecting Audio",
                                              detail: "AOM rebuilt its app audio; playback continues meanwhile.")
        XCTAssertEqual(status, .completed)
        XCTAssertFalse(HUDPolicy.allows(status, preferences: HUDPreferences()))
        XCTAssertTrue(HUDPolicy.allows(status, preferences: HUDPreferences(mode: .all)))
        XCTAssertFalse(HUDPolicy.allows(.busy, preferences: HUDPreferences(mode: .off)))
    }

    func testRealTimeAudioWarningsNeverBecomePopupFeedback() {
        XCTAssertTrue(HUDPolicy.isAudioOverload(title: "HomePod overload", detail: nil))
        XCTAssertTrue(HUDPolicy.isAudioOverload(title: "Audio", detail: "crackle risk"))
        XCTAssertFalse(HUDPolicy.isAudioOverload(title: "Audio Mix Warning", detail: "Original tracks kept"))
    }

    func testCaptureAndLockContextsOverrideAllFeedbackIncludingFailure() {
        let all = HUDPreferences(mode: .all)
        let contexts: [HUDPresentationContext] = [
            .init(locked: true), .init(recording: true), .init(presenting: true),
            .init(secureInput: true, recording: true)
        ]
        for context in contexts {
            for kind: HUDFeedbackKind in [.failure, .permission, .volume, .completed, .progress, .explicit] {
                XCTAssertFalse(HUDPolicy.allows(kind, preferences: all, context: context), kind.rawValue)
            }
        }
    }

    func testForegroundContextsKeepCountdownRefusalsAndPermissionPrompts() {
        let all = HUDPreferences(mode: .all)
        let contexts: [HUDPresentationContext] = [.init(secureInput: true), .init(fullScreen: true), .init(menuOpen: true)]
        for context in contexts {
            for kind: HUDFeedbackKind in [.progress, .permission, .failure] {
                XCTAssertTrue(HUDPolicy.allows(kind, preferences: HUDPreferences(), context: context), kind.rawValue)
                XCTAssertTrue(HUDPolicy.allows(kind, preferences: all, context: context), kind.rawValue)
            }
            for kind: HUDFeedbackKind in [.volume, .brightness, .gesture, .completed, .explicit] {
                XCTAssertFalse(HUDPolicy.allows(kind, preferences: all, context: context), kind.rawValue)
            }
        }
        // The countdown is user-directed output, so it passes even with Off.
        XCTAssertTrue(HUDPolicy.allows(.progress, preferences: HUDPreferences(mode: .off), context: .init(fullScreen: true)))
        XCTAssertFalse(HUDPolicy.allows(.failure, preferences: HUDPreferences(mode: .off), context: .init(fullScreen: true)))
    }

    func testAllModeHasSeparateValueGestureAndCompletionSwitches() {
        let all = HUDPreferences(mode: .all, valuesEnabled: false, gesturesEnabled: false, completionsEnabled: true)
        XCTAssertFalse(HUDPolicy.allows(.volume, preferences: all))
        XCTAssertFalse(HUDPolicy.allows(.brightness, preferences: all))
        XCTAssertFalse(HUDPolicy.allows(.gesture, preferences: all))
        XCTAssertTrue(HUDPolicy.allows(.completed, preferences: all))
    }

    func testOffMigrationAndQuickToggleRetainLastMode() throws {
        let suite = "HUDTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HUDPreferences.read(defaults: defaults).mode, .failuresOnly)
        // The legacy toggle only silenced gesture banners: failures stay visible.
        defaults.set(false, forKey: AOMDefaultsKey.hudEnabled)
        XCTAssertEqual(HUDPreferences.read(defaults: defaults).mode, .failuresOnly)
        XCTAssertFalse(HUDPolicy.allows(.gesture, preferences: HUDPreferences.read(defaults: defaults)))
        XCTAssertTrue(HUDPolicy.allows(.failure, preferences: HUDPreferences.read(defaults: defaults)))
        defaults.set(true, forKey: HUDPreferences.legacyNotchKey)
        XCTAssertEqual(HUDPreferences.read(defaults: defaults).placement, .topCenter)
        XCTAssertTrue(HUDPreferences.keys.allSatisfy(PresetManager.isBackedUpSetting))
        HUDPreferences.setMode(.all, defaults: defaults)
        XCTAssertEqual(HUDPreferences.toggleQuickMode(defaults: defaults), .off)
        XCTAssertEqual(HUDPreferences.toggleQuickMode(defaults: defaults), .all)
    }
    func testOffStillShowsUserDirectedOutputButNoAutomaticFeedback() {
        let off = HUDPreferences(mode: .off)
        XCTAssertTrue(HUDPolicy.allows(.explicit, preferences: off))
        XCTAssertTrue(HUDPolicy.allows(.progress, preferences: off))
        for kind: HUDFeedbackKind in [.failure, .permission, .unsupported, .completed, .gesture, .volume] {
            XCTAssertFalse(HUDPolicy.allows(kind, preferences: off), kind.rawValue)
        }
        XCTAssertFalse(HUDPolicy.allows(.explicit, preferences: off, context: .init(menuOpen: true)))
    }

    func testUntypedRefusalsStayVisibleWithFailuresOnly() {
        let refusals: [(String, String?, HUDFeedbackKind)] = [
            ("Accessibility Needed", "Allow All of MacOS in Privacy & Security › Accessibility.", .permission),
            ("Could Not Pin", nil, .failure), ("Could Not Open", nil, .failure), ("Couldn't Open", "The clipboard didn't take the text.", .failure),
            ("Can't record", nil, .failure), ("Snippet Not Inserted", nil, .failure),
            ("Recording Interrupted", nil, .failure), ("Import Rejected", "Select a regular media file.", .failure),
            ("Video Unavailable", "The recording is missing or could not be verified.", .unsupported),
            ("Tab Gestures Aren't Available Here", nil, .unsupported), ("Focus Is Off", nil, .unsupported),
            ("No Text Found", nil, .unsupported), ("Nothing to paste", "The clipboard has no text.", .unsupported),
            ("AirPods battery low", nil, .failure),
        ]
        for (title, detail, expected) in refusals {
            let kind = HUDPolicy.classifyLegacy(title: title, detail: detail)
            XCTAssertEqual(kind, expected, title)
            XCTAssertTrue(HUDPolicy.allows(kind, preferences: HUDPreferences()), title)
        }
        for (title, detail) in [("Copied", "Press ⌘V to paste it"), ("Saved", nil), ("Keep Awake Off", "Battery at 20%"),
                                ("Background Removed", "Added as a new capture; the original is kept"),
                                ("AI Prompt Ready", "Nothing was sent automatically.")] {
            XCTAssertEqual(HUDPolicy.classifyLegacy(title: title, detail: detail), .completed, title)
        }
    }
}
