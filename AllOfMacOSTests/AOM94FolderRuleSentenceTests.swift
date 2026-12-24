@testable import AllOfMacOS
import AOMCore
import XCTest

/// 9.4: a folder rule as a sentence, and what each file becomes.
final class AOM94FolderRuleSentenceTests: XCTestCase {
    private func sentence(_ rule: FolderRule) -> String { AutomationSentence.text(FolderRuleSentence.parts(rule, folder: "Inbox")) }

    func testARuleIsOneSentence() {
        let folder = UUID()
        var rule = FolderRule(folderID: folder, name: "Invoices",
                              conditions: [FolderRuleCondition(attribute: .name, values: ["invoice", "receipt"]), FolderRuleCondition(attribute: .kind)],
                              actions: [FolderRuleAction(kind: .move, folderPath: "/Sample/Invoices"), FolderRuleAction(kind: .addTags, tags: ["Paid", "2026"])])
        rule.conditions[1].kind = .pdf
        rule.match = .all
        XCTAssertEqual(sentence(rule), "For each item in Inbox, if its name contains “invoice” or “receipt” and it is a PDF, move it to /Sample/Invoices and tag it “Paid” and “2026”.")
        rule.match = .none
        XCTAssertTrue(sentence(rule).contains("unless its name contains “invoice” or “receipt” or it is a PDF,"))
        rule.conditions = []
        rule.actions = []
        XCTAssertEqual(sentence(rule), "For each item in Inbox, with no condition yet, nothing happens yet.")
    }

    func testALongRuleEndsEarly() {
        let conditions = (0..<9).map { FolderRuleCondition(attribute: .name, values: ["\($0)"]) }
        let rule = FolderRule(folderID: UUID(), name: "Many", conditions: conditions, actions: [FolderRuleAction(kind: .moveToTrash)])
        XCTAssertTrue(sentence(rule).contains("its name contains “4”, and 4 more, move it to the Trash."), sentence(rule))
        // Every kind has words of its own.
        for attribute in FolderRuleAttribute.allCases { XCTAssertFalse(FolderRuleSentence.condition(FolderRuleCondition(attribute: attribute, values: ["a"])).isEmpty) }
        for kind in FolderRuleActionKind.allCases { XCTAssertFalse(FolderRuleSentence.action(FolderRuleAction(kind: kind)).isEmpty) }
    }

    func testAFileShowsTheNameAndThePlaceItGets() {
        let info = FolderRuleFileInfo(url: URL(fileURLWithPath: "/Sample/Inbox/scan.pdf"), name: "scan.pdf")
        func change(_ actions: [FolderRuleAction]) -> FolderRuleChange {
            FolderRulePlanDescriber.plan(FolderRule(folderID: UUID(), name: "", conditions: [], actions: actions), info: info, now: Date(), counter: 1).change
        }
        let move = FolderRuleAction(kind: .move, folderPath: "/Sample/Invoices")
        var rename = FolderRuleAction(kind: .rename)
        rename.pattern = "Invoice {name}"
        let both = change([rename, move, FolderRuleAction(kind: .addTags, tags: ["Paid"])])
        XCTAssertEqual(both.words.first, "Invoice scan.pdf")
        XCTAssertEqual(both.words.rest, "in /Sample/Invoices, add the tag “Paid”")
        XCTAssertEqual(change([move]).words.first, "/Sample/Invoices")
        XCTAssertNil(change([move]).words.rest)
        XCTAssertEqual(change([FolderRuleAction(kind: .moveToTrash)]).words.first, "the Trash")
        XCTAssertEqual(change([]).words.first, "Nothing changes")
    }

    func testWhatIsLeftAloneIsOneLine() {
        func preview(_ scanned: Int) -> FolderRulePreview {
            FolderRulePreview(ruleID: UUID(), folderState: .ok(items: 0), items: [], inProgress: 0, scanned: scanned)
        }
        XCTAssertNil(FolderRulesText.staying(preview(0)))
        XCTAssertEqual(FolderRulesText.staying(preview(1)), "1 other file stays")
        XCTAssertEqual(FolderRulesText.staying(preview(41)), "41 other files stay")
        XCTAssertEqual(FolderRulesText.runTitle(1), "Do It for This One")
        XCTAssertEqual(FolderRulesText.runTitle(6), "Do It for These 6")
    }
}
