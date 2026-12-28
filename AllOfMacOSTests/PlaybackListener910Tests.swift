import CoreAudio
import XCTest
@testable import AllOfMacOS

final class PlaybackListener910Tests: XCTestCase {
    @available(macOS 14.2, *)
    func testHelperExitDoesNotProbeTheVanishedObject() {
        var listeners: [AudioObjectID: Int] = [7: 100, 8: 101]
        var forgotten: [Int] = []
        for _ in 0..<2 {
            AppAudioEngine.retireMissing(&listeners, live: [8]) { forgotten.append($0) }
        }
        XCTAssertEqual(forgotten, [100])
        XCTAssertEqual(listeners, [8: 101])
    }
}
