import Foundation
@testable import AllOfMacOS
import XCTest

final class AOMWorkflowAutomation20270102Tests: XCTestCase {
    func testAutomationHasDistinctWorkflowHistoryAndOptions() {
        XCTAssertEqual(AutomationEditorArea.allCases, [.workflow, .runs, .options])
        let step = UUID()
        XCTAssertEqual(AutomationEditorArea.workflow.visibleStep(step), step)
        XCTAssertNil(AutomationEditorArea.runs.visibleStep(step))
        XCTAssertNil(AutomationEditorArea.options.visibleStep(step))
        var draft = AutomationEditorDraft()
        draft.inspectedStep = step
        draft.area = .runs
        XCTAssertNil(draft.area.visibleStep(draft.inspectedStep))
        draft.area = .workflow
        XCTAssertEqual(draft.area.visibleStep(draft.inspectedStep), step, "switching History must not discard the step editor")
    }
}
