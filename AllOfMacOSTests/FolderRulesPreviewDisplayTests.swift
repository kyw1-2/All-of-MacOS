import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

@MainActor
final class FolderRulesPreviewDisplayTests: XCTestCase {
    func testSameNameUnderDifferentParentsHasADistinctSpokenSource() {
        var file = FolderRuleFileInfo(url: URL(fileURLWithPath: "/Sample/Inbox/April/영수증.pdf"), name: "영수증.pdf")
        let top = FolderPreviewSource(file)
        XCTAssertNil(top.parent)
        XCTAssertTrue(top.checkboxLabel.contains("영수증.pdf"))
        file.depth = 1
        let april = FolderPreviewSource(file)
        file.url = URL(fileURLWithPath: "/Sample/Inbox/May/영수증.pdf")
        let may = FolderPreviewSource(file)
        XCTAssertEqual(april.name, may.name)
        XCTAssertTrue(april.checkboxLabel.contains("April"))
        XCTAssertTrue(may.checkboxLabel.contains("May"))
        XCTAssertNotEqual(april.checkboxLabel, may.checkboxLabel)
    }

    func testDisplayCountMatchesLiveSelectionFilteringIncludingStaleAndDuplicateKeys() {
        let states: [FolderRulePreviewItem.State] = [.willRun, .waiting, .handled, .earlierRule("Another"), .noMatch,
                                                     .needsReview("Unreadable"), .cloudOnly(.skip), .willRun, .willRun]
        let items = states.enumerated().map { index, state in
            FolderRulePreviewItem(id: index == 7 ? "0" : String(index),
                                  info: FolderRuleFileInfo(url: URL(fileURLWithPath: "/Fixture/\(index).pdf")),
                                  state: state, steps: ["Move to Folder"], conditionResults: [])
        }
        let preview = FolderRulePreview(ruleID: UUID(), folderState: .ok(items: items.count),
                                        items: items, inProgress: 0, scanned: items.count)
        for mask in 0..<(1 << states.count) {
            var picked = Set(states.indices.filter { (mask & (1 << $0)) != 0 }.map { String($0) })
            picked.insert("no-longer-present")
            let tally = FolderPreviewTally(preview, picked: picked)
            let actual = preview.willRun.filter { picked.contains($0.id) }
            XCTAssertEqual(tally.ready, preview.willRun.count)
            XCTAssertEqual(tally.pickedReady, actual.count)
            for loading in [true, false] {
                for stale in [true, false] {
                    XCTAssertEqual(FolderRulesPreviewFreshness.canRun(picked: tally.pickedReady, loading: loading, stale: stale),
                                   !actual.isEmpty && !loading && !stale)
                }
            }
        }
    }
}
