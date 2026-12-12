import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class PermissionSetupProgressTests: XCTestCase {
    private let core: [AOMPermission] = [.accessibility, .inputMonitoring, .screenRecording]

    func testPartialSetupKeepsTheMissingFeatureVisibleAndOptionalAccessOutOfTheCount() {
        let values: [AOMPermission: AOMPermissionStatus] = [
            .accessibility: .granted, .inputMonitoring: .denied, .screenRecording: .granted,
            .automation: .manualReview, .microphone: .notDetermined
        ]
        let state = PermissionSetupProgress(required: core, statuses: values)
        XCTAssertEqual(state.summary, "2 of 3 allowed")
        XCTAssertEqual(state.unresolved, [.inputMonitoring])
        XCTAssertEqual(state.allowed, [.accessibility, .screenRecording])
        XCTAssertTrue(state.nextStep.contains("Input Monitoring"))
        XCTAssertFalse(state.nextStep.contains("Microphone"))
        XCTAssertFalse(state.complete)
        let withAudio = PermissionSetupProgress(required: core + [.microphone], statuses: values)
        XCTAssertEqual(withAudio.summary, "2 of 4 allowed")
        XCTAssertEqual(withAudio.unresolved, [.inputMonitoring, .microphone])
        XCTAssertTrue(withAudio.nextStep.contains("Microphone"))
    }

    func testMissingAnswersOrManualReviewNeverReportReady() {
        var values = Dictionary(uniqueKeysWithValues: core.map { ($0, AOMPermissionStatus.granted) })
        let complete = PermissionSetupProgress(required: core, statuses: values)
        XCTAssertTrue(complete.complete)
        XCTAssertTrue(complete.unresolved.isEmpty)
        XCTAssertEqual(complete.summary, "3 of 3 allowed")
        values[.screenRecording] = .manualReview
        XCTAssertFalse(PermissionSetupProgress(required: core, statuses: values).complete)
        values[.screenRecording] = nil
        let stillReading = PermissionSetupProgress(required: core, statuses: values)
        XCTAssertFalse(stillReading.complete)
        XCTAssertTrue(stillReading.isChecking)
        XCTAssertFalse(PermissionSetupProgress(required: [], statuses: [:]).complete)
    }

    func testCollapsedDisclosureNeverReadsOptionalPermissions() {
        var requested: [AOMPermission] = []
        let values = PermissionSetupProgress.read(required: core, optional: [.fullDiskAccess, .microphone],
                                                  scope: .core) { item in
            requested.append(item)
            return .granted
        }
        XCTAssertEqual(requested, core)
        XCTAssertEqual(values.count, 3)
        XCTAssertNil(values[.fullDiskAccess])
        XCTAssertNil(values[.microphone])
    }

    func testExpandedWelcomeDoesNotProbeProtectedFilesAndSettingsKeepsReadOnlyChecks() {
        let optional: [AOMPermission] = [.fullDiskAccess, .microphone, .automation]
        var requested: [AOMPermission] = []
        let welcome = PermissionSetupProgress.read(required: core, optional: optional,
                                                   scope: .welcomeExpanded) { item in
            requested.append(item)
            return .notDetermined
        }
        XCTAssertEqual(requested, core + [.microphone, .automation])
        XCTAssertEqual(welcome[.fullDiskAccess], .manualReview)
        requested.removeAll()
        let settings = PermissionSetupProgress.read(required: core, optional: optional,
                                                    scope: .settingsExpanded) { item in
            requested.append(item)
            return .manualReview
        }
        XCTAssertEqual(requested, core + optional)
        XCTAssertEqual(settings[.automation], .manualReview)
    }
}
