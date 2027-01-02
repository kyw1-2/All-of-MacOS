import AOMCore
import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class AOMWorkflowFocus20270102Tests: XCTestCase {
    func testFocusDestinationsAndExistingPreviewEntryPoints() {
        XCTAssertEqual(FocusWorkspaceArea.allCases, [.session, .timers, .reminders, .apps, .activity])
        XCTAssertEqual(FocusWorkspaceArea.initial(previewSection: nil, scrollsToBottom: false), .session)
        XCTAssertEqual(FocusWorkspaceArea.initial(previewSection: "focus.idle", scrollsToBottom: false), .apps)
        XCTAssertEqual(FocusWorkspaceArea.initial(previewSection: "focus.memory", scrollsToBottom: false), .apps)
        XCTAssertEqual(FocusWorkspaceArea.initial(previewSection: nil, scrollsToBottom: true), .activity)
        for area in FocusWorkspaceArea.allCases {
            XCTAssertFalse(area.title.isEmpty)
            XCTAssertFalse(area.description.isEmpty)
        }
    }

    func testPlanSummaryIncludesFinalBreakAndManualWaitIsNotAPromisedFinish() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var plan = FocusSessionPlan(focusMinutes: 25, breakMinutes: 5, rounds: 4)
        plan.longBreakMinutes = 15
        plan.longBreaksEnabled = true
        plan.autoStartsNext = false
        XCTAssertEqual(FocusSessionSection.focusMinutes(plan), 100)
        XCTAssertEqual(FocusSessionSection.breakMinutes(plan), 30)
        XCTAssertEqual(FocusSessionSection.finish(plan, from: now), now.addingTimeInterval(130 * 60))
        XCTAssertEqual(FocusSessionSection.finishCaption(plan), "Earliest finish")
        XCTAssertTrue(FocusSessionSection.optionsSummary(plan).contains("15 min final break"))

        plan.longBreaksEnabled = false
        plan.autoStartsNext = true
        XCTAssertEqual(FocusSessionSection.breakMinutes(plan), 15)
        XCTAssertEqual(FocusSessionSection.finishCaption(plan), "Estimated finish")

        plan.rounds = 1
        plan.longBreaksEnabled = true
        plan.autoStartsNext = false
        XCTAssertEqual(FocusSessionSection.breakMinutes(plan), 0)
        XCTAssertEqual(FocusSessionSection.finish(plan, from: now), now.addingTimeInterval(25 * 60))
        XCTAssertEqual(FocusSessionSection.finishCaption(plan), "Estimated finish")
    }
}
