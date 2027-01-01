import AppKit
import Carbon.HIToolbox
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Snapshots and an isolated defaults suite only. No live keyboard,
/// TCC, Carbon registration or user preferences are changed.
final class ShortcutOnboardingTests: XCTestCase {
    private let busy = GlobalHotKeyManager.Status.failed(OSStatus(eventHotKeyExistsErr))

    @MainActor
    func testLaunchConflictPreferenceReadLeavesMainThread() async {
        let shortcut = ShortcutConflicts.alternativeHistoryShortcut
        let found = await ShortcutConflicts.readConflict(for: shortcut) { key in
            XCTAssertFalse(Thread.isMainThread)
            return .init(appName: "Example", bundleID: "test.example", shortcut: key)
        }
        XCTAssertEqual(found?.shortcut, shortcut)
    }

    func testReturnAfterReleasingSystemKeyStillRequiresAnExplicitRetry() {
        var review = LauncherShortcutReview(saved: .optionSpace, registration: .active,
                                            attempt: (.commandSpace, busy))
        var checks = 0
        review.refresh(saved: .optionSpace, registration: .active) { checks += 1; return true }
        XCTAssertEqual(review.notice?.title, "macOS uses ⌘Space")
        XCTAssertTrue(review.notice?.detail.contains("Spotlight") == true)
        XCTAssertTrue(review.notice?.detail.contains("Input Sources") == true)
        XCTAssertTrue(review.detail.contains("⌥Space"))
        review.refresh(saved: .optionSpace, registration: .active) { checks += 1; return false }
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(review.saved, .optionSpace)
        XCTAssertEqual(review.requested, .commandSpace)
        XCTAssertEqual(review.registration, .active)
        XCTAssertTrue(review.shouldRetry)
        XCTAssertEqual(review.notice?.informational, true)
        XCTAssertTrue(review.notice?.detail.contains("Retry") == true)
        // A change in another AOM window cancels this pending failure.
        review.refresh(saved: .off, registration: .off) { XCTFail("No ⌘Space request"); return true }
        XCTAssertEqual(review.stateLabel, "Off")
        XCTAssertNil(review.notice)
        XCTAssertFalse(review.shouldRetry)
    }

    func testUnknownOwnerIsNotAttributedToSpotlight() {
        var review = LauncherShortcutReview(saved: .off, registration: .off, attempt: (.commandSpace, busy))
        review.refresh(saved: .off, registration: .off) { false }
        XCTAssertEqual(review.saved, .off)
        XCTAssertFalse(review.isActive)
        XCTAssertTrue(review.notice?.detail.contains("other launchers") == true)
        XCTAssertFalse(review.notice?.detail.contains("Spotlight") == true)
        review.refresh(saved: .off, registration: .off) { nil }
        XCTAssertTrue(review.notice?.title.contains("Couldn’t check") == true)
        XCTAssertFalse(review.notice?.informational == true)
    }

    func testActiveKeyDoesNotNeedRegistrationAgainAfterSettingsChange() {
        var review = LauncherShortcutReview(saved: .commandSpace, registration: .active)
        review.refresh(saved: .commandSpace, registration: .active) { true }
        XCTAssertEqual(review.stateLabel, "Conflict")
        XCTAssertFalse(review.shouldRetry)
        review.refresh(saved: .commandSpace, registration: .active) { false }
        XCTAssertNil(review.notice)
        XCTAssertTrue(review.isActive)
        XCTAssertEqual(review.saved, .commandSpace)
    }

    func testSystemQueryOnlyRunsForCommandSpaceAndErrorsRemainDistinct() {
        var review = LauncherShortcutReview(saved: .optionSpace, registration: .active)
        review.refresh(saved: .optionSpace, registration: .active) { XCTFail("Not ⌘Space"); return nil }
        XCTAssertNil(review.notice)
        review.refresh(saved: .commandSpace, registration: .failed(OSStatus(paramErr))) { false }
        XCTAssertTrue(review.notice?.detail.contains(String(paramErr)) == true)
        XCTAssertEqual(review.stateLabel, "Not registered")
    }

    @MainActor
    func testLocalOverlapUsesActualCustomizedKeysWithoutMutatingThem() throws {
        let suite = "AOMShortcutOnboarding-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = CaptureShortcuts(defaults: defaults)
        let clipboard = ClipboardShortcuts(defaults: defaults)
        @MainActor func owner(_ key: AOMLauncherShortcut) -> String? {
            LauncherShortcutSection.otherAction(for: key, capture: capture, clipboard: clipboard)
        }
        XCTAssertEqual(owner(.commandShiftSpace), CaptureShortcutAction.showClickHints.displayName)
        XCTAssertNil(owner(.off))
        capture.setShortcut(nil, for: .showClickHints)
        XCTAssertNil(owner(.commandShiftSpace))
        let key = try XCTUnwrap(PaletteHotkeyRules.launcherShortcut(.commandSpace))
        clipboard.setShortcut(key, for: .history)
        XCTAssertEqual(owner(.commandSpace), ClipboardShortcuts.Command.history.title)
        XCTAssertNil(capture.shortcut(for: .showClickHints))
        XCTAssertEqual(clipboard.shortcut(for: .history)?.keyCode, key.keyCode)
    }

    @MainActor
    func testWelcomeCountsOnlyTheRequiredPermissionsIncludingOptionalMicrophoneWhenSelected() {
        let core: [AOMPermission] = [.accessibility, .inputMonitoring, .screenRecording]
        let values: [AOMPermission: AOMPermissionStatus] = [
            .accessibility: .granted, .screenRecording: .granted, .inputMonitoring: .denied,
            .microphone: .granted, .filesAndFolders: .manualReview
        ]
        XCTAssertEqual(PermissionSetupProgress(required: core, statuses: values).summary, "2 of 3 allowed")
        XCTAssertEqual(PermissionSetupProgress(required: core + [.microphone], statuses: values).summary, "3 of 4 allowed")
    }

    @MainActor
    func testManualReviewDoesNotPretendAccessWasDenied() {
        XCTAssertEqual(PermissionsSettingsView.action(.manualReview), "Review…")
        XCTAssertNil(PermissionsSettingsView.action(.granted))
        XCTAssertEqual(PermissionsSettingsView.action(.denied), "Allow…")
        let text = PermissionsSettingsView.detail(.filesAndFolders, status: .manualReview)
        XCTAssertEqual(text, AOMPermission.filesAndFolders.explanation)
        XCTAssertTrue(PermissionsSettingsView.detail(.filesAndFolders, status: .denied).contains("Without it:"))
    }
}
