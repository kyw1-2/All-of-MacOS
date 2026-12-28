import CoreAudio
import XCTest
@testable import AllOfMacOS

final class ProcessOwner910Tests: XCTestCase {
    @available(macOS 14.2, *)
    func testAReadSpanningTheRestartCannotRepopulateOldPIDs() {
        AppAudioEngine.forgetProcessIDs()
        defer { AppAudioEngine.forgetProcessIDs() }
        _ = AppAudioEngine.processIDs(of: [71]) { _ in
            AppAudioEngine.forgetProcessIDs()
            return 120
        }
        let next = AppAudioEngine.processIDs(of: [71]) { _ in 440 }
        XCTAssertEqual(next[71], 440)
    }

    @available(macOS 14.2, *)
    func testOlderHelperListCannotUndoACompletedReplacement() {
        AppAudioEngine.forgetProcessIDs()
        defer { AppAudioEngine.forgetProcessIDs() }
        _ = AppAudioEngine.processIDs(of: [71]) { _ in 120 }
        _ = AppAudioEngine.processIDs(of: [71, 72]) { _ in
            _ = AppAudioEngine.processIDs(of: [72]) { _ in 240 }
            return 240
        }
        let next = AppAudioEngine.processIDs(of: [71, 72]) { $0 == 71 ? 440 : 240 }
        XCTAssertEqual(next[71], 440)
        XCTAssertEqual(next[72], 240)
    }
}
