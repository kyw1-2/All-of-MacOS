import AppKit
import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.0-t: what was asked for and what is in force are two things, a missing
/// step is said before the start, and an empty result takes nothing's place.
@MainActor
final class AOM90HonestStateTests: XCTestCase {
    private func steps(audio: RecordingAudioSource = .off, gif: Bool = false, camera: Bool = false,
                       microphone: AVAuthorizationStatus = .authorized, cameraAccess: AVAuthorizationStatus = .authorized,
                       supported: Bool = true, free: Int64? = 50_000_000_000) -> [RecordingStep] {
        RecordingStep.missing(audio: audio, gif: gif, camera: camera, microphoneAccess: microphone, cameraAccess: cameraAccess,
                              microphoneSupported: supported, freeBytes: free)
    }

    func testARecordingSaysWhatIsMissingBeforeItStarts() {
        XCTAssertEqual(steps(), [])
        XCTAssertEqual(steps(audio: .microphone, microphone: .denied), [.microphone])
        XCTAssertEqual(steps(audio: .computerAndMicrophone, camera: true, microphone: .restricted, cameraAccess: .denied), [.microphone, .camera])
        XCTAssertEqual(steps(audio: .microphone, microphone: .notDetermined), [], "starting asks macOS")
        XCTAssertEqual(steps(audio: .computer, microphone: .denied), [], "the computer's sound needs no microphone")
        XCTAssertEqual(steps(audio: .microphone, gif: true, microphone: .denied), [], "a GIF has no sound")
        XCTAssertEqual(steps(audio: .microphone, microphone: .denied, supported: false), [.microphoneSystem])
        XCTAssertEqual(steps(free: 1_000_000_000), [.space])
        XCTAssertEqual(steps(free: nil), [], "an unknown volume doesn't stop anyone")
        for step in RecordingStep.allCases {
            XCTAssertFalse(step.title.isEmpty)
            XCTAssertGreaterThan(step.detail.count, step.title.count)
        }
    }

    func testAnEmptyResultIsNeverCopied() {
        XCTAssertNil(TextCaptureController.worthCopying(""))
        XCTAssertNil(TextCaptureController.worthCopying(" \n\t\n "))
        XCTAssertEqual(TextCaptureController.worthCopying("\n Total 12,500 \n"), "Total 12,500")
    }

    func testTheBatterySaysWhenItIsAboveItsLimit() {
        var power = BatteryTelemetry()
        power.percent = 93
        power.externalConnected = true
        XCTAssertEqual(BatteryCareSection.stateLine(power: power, limit: 80, discharging: nil, topUp: false),
                       "Not charging: above the 80% limit until it is used down")
        power.percent = 81
        XCTAssertEqual(BatteryCareSection.stateLine(power: power, limit: 80, discharging: nil, topUp: false),
                       "Not charging — held at 80%, running on the adapter")
    }

    func testADisplayThatTookAnotherLevelSaysBoth() {
        let reading = DisplayBrightnessReading(path: .backlight, level: 68)
        XCTAssertEqual(reading.shortfall(asked: 72), "Asked for 72%; the display reports 68%.")
        XCTAssertNil(reading.shortfall(asked: 69), "rounding")
        XCTAssertNil(DisplayBrightnessReading(path: .backlight, level: nil).shortfall(asked: 72))
    }

    /// A panel that takes the keys by itself leaves the app at work in front.
    func testOnlyOrdinaryWindowsBringAOMForward() {
        XCTAssertFalse(AOMOverlayActivation.activatesApp(isPanel: true, styleMask: [.titled, .nonactivatingPanel]))
        XCTAssertTrue(AOMOverlayActivation.activatesApp(isPanel: true, styleMask: [.titled]))
        XCTAssertTrue(AOMOverlayActivation.activatesApp(isPanel: false, styleMask: [.titled, .closable]))
        let picker = WindowPickerPanel(windows: []) { _ in }
        XCTAssertEqual(picker.window?.styleMask.contains(.nonactivatingPanel), true)
        XCTAssertEqual(picker.window?.hidesOnDeactivate, false, "it must show while another app is in front")
    }
}
