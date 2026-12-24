import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 11): gestures, keys and the pointer.
@MainActor
final class AOM931Read11Tests: XCTestCase {
    // MARK: When an automation last ran

    /// A gesture made where its automation doesn't apply is no run of it.
    func testAGestureThatOnlyWasSeenIsNoRun() {
        let ran = Date(timeIntervalSince1970: 1_800_000_000), seen = ran.addingTimeInterval(600)
        let stats = GestureStatistics(testEvents: [GestureEvent(gesture: "4 Finger Tap", timestamp: ran, fired: true),
                                                   GestureEvent(gesture: "4 Finger Tap", timestamp: seen, fired: false)])
        XCTAssertEqual(stats.lastFired("4 Finger Tap"), ran)
        XCTAssertEqual(stats.lastRun(of: UUID(), input: "4 Finger Tap", sharedInput: false), ran)
    }

    /// Files from before the run times had one of their own.
    func testOldEntriesGetTheRunTheLogKnows() throws {
        let old = #"{"gesture":"Tap","totalCount":9,"firedCount":2,"lastDetected":600}"#
        let entry = try JSONDecoder().decode(GestureStatEntry.self, from: Data(old.utf8))
        XCTAssertNil(entry.lastFired)
        let ran = Date(timeIntervalSinceReferenceDate: 60)
        let known = GestureStatistics.datingRuns(["Tap": entry], by: [
            GestureEvent(gesture: "Tap", timestamp: ran.addingTimeInterval(-30), fired: true),
            GestureEvent(gesture: "Tap", timestamp: ran, fired: true),
            GestureEvent(gesture: "Tap", timestamp: ran.addingTimeInterval(30), fired: false)])
        XCTAssertEqual(known["Tap"]?.lastFired, ran)
        XCTAssertEqual(GestureStatistics.datingRuns(["Tap": entry], by: [])["Tap"]?.lastFired, entry.lastDetected, "as it was shown")
        var never = entry
        never.firedCount = 0
        XCTAssertNil(GestureStatistics.datingRuns(["Tap": never], by: [])["Tap"]?.lastFired)
    }
}
