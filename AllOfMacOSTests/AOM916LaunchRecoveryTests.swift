import AppKit
import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM916LaunchRecoveryTests: XCTestCase {
    func testDictationTapRequiresTheFormatAfterAnalyzerStartup() throws {
        let prepared = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        XCTAssertEqual(try DictationTap.frames(prepared: prepared, current: prepared), 960)
        let rate = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let channels = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        for changed in [rate, channels] {
            XCTAssertThrowsError(try DictationTap.frames(prepared: prepared, current: changed)) { error in
                guard case DictationError.inputChanged = error else { return XCTFail("Expected an input change") }
            }
        }
    }
}
