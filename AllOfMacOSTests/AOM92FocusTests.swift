import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.2: what VoiceOver says of the Focus ring (the 9.1 review: it read
/// "42:10" and nothing else).
final class AOM92FocusTests: XCTestCase {
    func testTheClockIsASentence() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var run = FocusRun(plan: FocusSessionPlan(), start: start, minutes: 45)
        let now = start.addingTimeInterval(170)
        let left = FocusDurationFormat.spoken(45 * 60 - 170)
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: false), "Focus, \(left) left")
        run.pausedUntil = now.addingTimeInterval(300)
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: false), "Focus, paused, \(left) left")
        run.round = 2
        XCTAssertEqual(FocusSessionSection.spoken(run, now: now, awaits: true), "Break over. Round 2 waits for its start")
    }

    func testAPauseIsAMomentOfItsOwn() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var run = FocusRun(plan: FocusSessionPlan(), start: start, minutes: 25)
        XCTAssertEqual(run.nextMoment(after: start), run.phaseEnd)
        let until = start.addingTimeInterval(600)
        run.pausedUntil = until
        XCTAssertEqual(run.nextMoment(after: start.addingTimeInterval(300)), until)
        XCTAssertEqual(run.nextMoment(after: until), run.phaseEnd, "it is over")
        run.pausedUntil = run.phaseEnd.addingTimeInterval(60)
        XCTAssertEqual(run.nextMoment(after: start), run.phaseEnd, "a pause ends with its round")
    }
}
