import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class AOMWorkflowFolderRules20270102Tests: XCTestCase {
    func testRuleEditingAndReadOnlyMatchPreviewAreDifferentDestinations() {
        XCTAssertEqual(FolderRuleEditorArea.allCases, [.rule, .matches])
        XCTAssertEqual(FolderRuleEditorArea.initial(incomplete: true, newRule: false, prefersEdit: false, readOnly: false), .rule)
        XCTAssertEqual(FolderRuleEditorArea.initial(incomplete: false, newRule: true, prefersEdit: false, readOnly: false), .rule)
        XCTAssertEqual(FolderRuleEditorArea.initial(incomplete: false, newRule: false, prefersEdit: false, readOnly: false), .matches)
        XCTAssertEqual(FolderRuleEditorArea.initial(incomplete: true, newRule: true, prefersEdit: true, readOnly: true), .matches)
    }

    func testFolderRuleSelectionDescribesExactReviewScope() {
        let none = FolderRuleEditorArea.previewSelection(picked: 0, ready: 24)
        XCTAssertTrue(none.contains("all 24"))
        XCTAssertTrue(none.contains("before confirming"))
        let picked = FolderRuleEditorArea.previewSelection(picked: 3, ready: 24)
        XCTAssertTrue(picked.contains("3 selected"))
        XCTAssertTrue(picked.contains("only those eligible files"))
        XCTAssertTrue(picked.contains("until you confirm"))
        XCTAssertFalse(picked.contains("all 24"))
    }

    func testCompactLayoutAndAttentionSummary() {
        XCTAssertEqual(FolderRulesPage.layout(width: 100, list: 240, current: .listDetail), .drillIn)
        XCTAssertEqual(FolderRulesPage.layout(width: 2000, list: 240, current: .drillIn), .listDetailInspector)
        let summary = FolderRulesAttentionSummary(approvals: 2, denied: 1, cloudSkipped: 3, cloudDownloading: 4,
                                                  memoryProblem: true, savesBlocked: true, recoveredRules: false)
        XCTAssertTrue(summary.isBlocking)
        XCTAssertEqual(summary.parts.count, 6)
        XCTAssertEqual(summary.parts.first, "Cannot save rule changes")
        XCTAssertTrue(summary.parts.contains("2 approvals waiting"))
        XCTAssertTrue(summary.parts.contains("1 folder without access"))
        XCTAssertTrue(summary.parts.contains("3 cloud-only skipped"))
        XCTAssertTrue(summary.parts.contains("4 cloud-only downloading"))
        let clean = FolderRulesAttentionSummary(approvals: 0, denied: 0, cloudSkipped: 0, cloudDownloading: 0,
                                                memoryProblem: false, savesBlocked: false, recoveredRules: false)
        XCTAssertFalse(clean.isBlocking)
        XCTAssertTrue(clean.parts.isEmpty)
    }
}
