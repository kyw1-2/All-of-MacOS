import AOMCore
import Foundation
import XCTest

@MainActor
final class BackendShortcutDiagnosis20270102Tests: XCTestCase {
    func testOnlyChosenBindingAndCurrentGenerationAreObserved() {
        let clock = 10.0
        let recorder = ShortcutDiagnosticSession()
        let id = UUID(), other = UUID()
        let first = recorder.begin(.automation(id), now: clock)
        XCTAssertNil(recorder.forAutomation(other))
        XCTAssertNil(recorder.forCarbon(14))
        recorder.note(recorder.forAutomation(other), .matched, now: clock + 1)
        XCTAssertTrue(recorder.rows.isEmpty)
        recorder.note(recorder.forAutomation(id), .matched, now: clock + 1)
        XCTAssertEqual(recorder.rows.map(\.stage), [.matched])
        let replacement = recorder.begin(.launcher(14), now: clock + 2)
        recorder.note(first, .completed, now: clock + 3)
        XCTAssertNil(recorder.forCarbon(13))
        XCTAssertTrue(recorder.rows.isEmpty)
        recorder.note(recorder.forCarbon(14), .dispatched, now: clock + 4)
        XCTAssertEqual(recorder.rows.map(\.stage), [.dispatched])
        recorder.note(replacement, .matched, now: clock + 22)
        XCTAssertEqual(recorder.rows.count, 1, "the deadline is enforced without a UI timer")
        recorder.clear()
        recorder.note(replacement, .dispatched, now: clock + 5)
        XCTAssertTrue(recorder.rows.isEmpty)
        XCTAssertFalse(recorder.running)
    }

    func testLimitStopsCaptureAndReportIsClearedOnClose() {
        let recorder = ShortcutDiagnosticSession()
        let ticket = recorder.begin(.quickEntry(4), now: 0)
        for _ in 0..<120 { recorder.note(ticket, .matched, now: 1) }
        XCTAssertEqual(recorder.rows.count, 100)
        XCTAssertFalse(recorder.running)
        XCTAssertNil(recorder.forCarbon(4))
        recorder.clear()
        XCTAssertTrue(recorder.rows.isEmpty)
    }
}
