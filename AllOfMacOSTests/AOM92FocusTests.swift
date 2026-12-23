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

    /// 11-22: what macOS or AOM tells of isn't looked for.
    @MainActor func testIdleAppsAreLookedAtOnlyForWhatNothingTells() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let app = FocusRunningApp(pid: 7, bundleID: "com.example.editor", name: "Editor")
        let rule = FocusIdleRule(bundleID: app.bundleID, name: app.name)
        func next(_ exclusion: FocusIdleExclusion?, due: Bool = true, at threshold: Date? = nil, from: Date? = nil, isAsking: Bool = false) -> TimeInterval? {
            let decision = FocusIdleDecision(app: app, rule: rule, idleSeconds: 9_000, exclusion: exclusion, isDue: due, nextThreshold: threshold)
            return FocusIdleAppsController.nextLook([decision], now: now, mayActFrom: from, isAsking: isAsking)?.timeIntervalSince(now)
        }
        XCTAssertEqual(next(.playingAudio), 60, "nothing tells when a sound ends")
        for told in [FocusIdleExclusion.waitingToQuit, .aomPaused, .pausedForApp, .ruleOff] { XCTAssertNil(next(told)) }
        XCTAssertEqual(next(.waitingToQuit, isAsking: true), 30, "asked a moment ago: said once that it is still open")
        XCTAssertEqual(next(nil, due: false, at: now.addingTimeInterval(600)), 600)
        XCTAssertEqual(next(.waitingToQuit, at: now.addingTimeInterval(600)), 600)
        XCTAssertEqual(next(nil, from: now.addingTimeInterval(120)), 121)
    }
}
