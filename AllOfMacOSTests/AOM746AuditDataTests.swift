import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 data audit: quit-time writes and state that a capture or dictation
/// can leave behind. The behaviour needs the running app (quit, Finder,
/// the microphone), so these pin the source the fixes live in.
@MainActor
final class AOM746AuditDataTests: XCTestCase, AOMSourceReading {

    /// AVAudioEngine stops when the input device changes; the recognizer then hears silence
    /// while the HUD still says Listening. Dictation must stop and say so.
    func testDictationStopsWhenMicrophoneChanges() throws {
        let controller = try source("AllOfMacOS/Services/Dictation/DictationController.swift")
        XCTAssertTrue(controller.contains("forName: .AVAudioEngineConfigurationChange, object: engine"))
        XCTAssertTrue(controller.contains("self?.failed(DictationError.inputChanged, id: id)"))
        let stop = try XCTUnwrap(controller.range(of: "private func stopCapture()"))
        XCTAssertTrue(controller[stop.lowerBound...].prefix(400).contains("removeObserver(configurationObserver)"))
        XCTAssertFalse(DictationError.inputChanged.localizedDescription.isEmpty)
    }
}
