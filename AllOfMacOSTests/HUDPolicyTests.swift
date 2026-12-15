import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

final class HUDPolicyTests: XCTestCase {
    func testDefaultRefusesTwentyVisibleGestureBanners() {
        let policy = HUDPreferences()
        XCTAssertTrue((0..<20).allSatisfy { _ in !HUDPolicy.allows(.gesture, preferences: policy) })
        XCTAssertFalse(HUDPolicy.allows(.completed, preferences: policy))
        XCTAssertFalse(HUDPolicy.allows(.volume, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.failure, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.permission, preferences: policy))
        XCTAssertTrue(HUDPolicy.allows(.unsupported, preferences: policy))
    }

    func testRealTimeAudioWarningsNeverBecomePopupFeedback() {
        XCTAssertTrue(HUDPolicy.isAudioOverload(title: "HomePod overload", detail: nil))
        XCTAssertTrue(HUDPolicy.isAudioOverload(title: "Audio", detail: "crackle risk"))
        XCTAssertFalse(HUDPolicy.isAudioOverload(title: "Audio Mix Warning", detail: "Original tracks kept"))
    }

    func testSensitiveContextsOverrideAllFeedbackIncludingFailure() {
        let all = HUDPreferences(mode: .all)
        let contexts: [HUDPresentationContext] = [
            .init(secureInput: true), .init(fullScreen: true), .init(recording: true),
            .init(screenSharing: true), .init(presenting: true), .init(menuOpen: true), .init(ownToggle: true)
        ]
        for context in contexts {
            for kind: HUDFeedbackKind in [.failure, .volume, .completed, .progress] {
                XCTAssertFalse(HUDPolicy.allows(kind, preferences: all, context: context))
            }
        }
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
        defaults.set(false, forKey: AOMDefaultsKey.hudEnabled)
        XCTAssertEqual(HUDPreferences.read(defaults: defaults).mode, .off)
        defaults.set(true, forKey: HUDPreferences.legacyNotchKey)
        XCTAssertEqual(HUDPreferences.read(defaults: defaults).placement, .topCenter)
        XCTAssertTrue(HUDPreferences.keys.allSatisfy(PresetManager.isBackedUpSetting))
        HUDPreferences.setMode(.all, defaults: defaults)
        XCTAssertEqual(HUDPreferences.toggleQuickMode(defaults: defaults), .off)
        XCTAssertEqual(HUDPreferences.toggleQuickMode(defaults: defaults), .all)
    }
}
