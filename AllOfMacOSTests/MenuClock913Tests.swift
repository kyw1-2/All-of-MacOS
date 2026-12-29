import XCTest
@testable import AllOfMacOS

final class MenuClock913Tests: XCTestCase {
    func testRecordingDoesNotPollAllServicesEverySecond() {
        var last = 0.0, full: [Int] = []
        for s in 1...15 where AOMMenuBarPanelModel.needsFullRead(recording: true, last: last, now: Double(s)) {
            full.append(s); last = Double(s)
        }
        XCTAssertEqual(full, [5, 10, 15])
        XCTAssertTrue(AOMMenuBarPanelModel.needsFullRead(recording: false, last: 14, now: 15))
        XCTAssertFalse(AOMMenuBarPanelModel.needsFullRead(recording: true, last: 14, now: 15),
                       "a real transition already refreshed status")
    }
}
