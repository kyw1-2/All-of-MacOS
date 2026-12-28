import XCTest
@testable import AOMCore

final class FolderRuleDecisionTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    private func sample(_ text: String) -> FolderRuleFileInfo {
        var info = FolderRuleFileInfo(url: URL(fileURLWithPath: "/fictional/report.pdf", isDirectory: false),
                                      contentType: "com.adobe.pdf", size: 100)
        info.pdf = FolderRulePDFContent(state: .read, text: text)
        return info
    }

    private func rule(_ conditions: [FolderRuleCondition]) -> FolderRule {
        FolderRule(folderID: UUID(), name: "Example", conditions: conditions, actions: [.init(kind: .moveToTrash)])
    }

    private func previous(_ rule: FolderRule, _ info: FolderRuleFileInfo) -> Bool {
        guard rule.includeSubfolders || info.depth == 0, !rule.conditions.isEmpty else { return false }
        let visible = info.seen(by: rule).seen(by: rule)
        let results = rule.conditions.map { FolderRuleMatcher.matches($0, visible, now: now) }
        switch rule.match {
        case .all: return results.allSatisfy { $0 }
        case .any: return results.contains(true)
        case .none: return !results.contains(true) && !rule.conditions.contains { FolderRuleMatcher.isUntold($0, info) }
        }
    }

    func testDecisionAndInspectorMatchAllConditions() {
        let size = FolderRuleCondition(attribute: .size, comparison: .greaterThan, amount: 8)
        let name = FolderRuleCondition.fileExtension(.is, ["pdf"])
        let missing = FolderRuleCondition(attribute: .pdfText, values: ["absent"])
        let found = FolderRuleCondition(attribute: .pdfText, values: ["청구서 total"])
        let lists: [[FolderRuleCondition]] = [[], [size], [size,missing], [name,missing,found], [found,name,size], [missing,found]]
        for list in lists {
            var r = rule(list)
            for mode in FolderRuleMatch.allCases {
                r.match = mode
                for flags in 0..<16 {
                    var item = sample("청구서\n  total".decomposedStringWithCanonicalMapping)
                    item.sizeIsWhole = flags & 1 == 0
                    item.pdf?.recognized = flags & 2 != 0
                    r.recognizesScans = flags & 4 != 0
                    if flags & 8 != 0 { item.pdf?.state = .unreadable }
                    XCTAssertEqual(FolderRuleMatcher.matches(r, item, now: now), previous(r, item))
                    let seen = item.seen(by: r)
                    XCTAssertEqual(FolderRuleMatcher.evaluate(r, item, now: now),
                                   list.map { FolderRuleMatcher.matches($0, seen, now: now) })
                }
            }
        }
    }

    func testVerdictCost() {
        let page = sample(String(repeating: "청구서\n  Total   reference   entry ", count: 250))
        let conditions = ["청구서 total", "reference", "entry", "total"].map {
            FolderRuleCondition(attribute: .pdfText, values: [$0])
        }
        for ext in ["txt","pdf"] {
            var r = rule([.fileExtension(.is, [ext])] + conditions)
            r.match = .all
            Speed99.compare("folder-rule-\(ext)-x4", before: {
                (0..<4).map { _ in self.previous(r, page) }
            }, after: {
                (0..<4).map { _ in FolderRuleMatcher.matches(r, page, now: self.now) }
            })
        }
    }
}
