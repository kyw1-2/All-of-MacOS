import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

@MainActor
final class FolderRulesPreviewDisplayTests: XCTestCase {
    func testPreviewScopesPreservePageOrderAndNeverCountBlockedPicks() {
        typealias Scope = FolderRulesPreviewPage.Scope
        let states: [FolderRulePreviewItem.State] = [.willRun, .waiting, .handled, .earlierRule("Images"),
                                                     .needsReview("Check name"), .cloudOnly(.skip), .noMatch, .willRun]
        let items = (0..<85).map { i in
            FolderRulePreviewItem(id: "\(i)", info: FolderRuleFileInfo(url: URL(fileURLWithPath: "/Sample/\(i).pdf")),
                                  state: states[i % states.count], steps: [], conditionResults: [])
        }
        let preview = FolderRulePreview(ruleID: UUID(), folderState: .ok(items: items.count),
                                        items: items, inProgress: 0, scanned: items.count)
        let picked = Set(stride(from: 0, to: 92, by: 2).map { String($0) })
        let tally = FolderPreviewTally(preview, picked: picked)
        let expected: [Scope: [FolderRulePreviewItem]] = [
            .all: items, .ready: preview.willRun,
            .other: items.filter { $0.state != .willRun },
            .picked: preview.willRun.filter { picked.contains($0.id) }
        ]
        for scope in Scope.allCases {
            let count = scope.count(total: items.count, tally: tally)
            var pages: [FolderRulePreviewItem] = []
            for start in stride(from: 0, to: count, by: FolderRulesPreviewPage.size) {
                let range = FolderRulesPreviewPage.range(page: start / FolderRulesPreviewPage.size, count: count)
                let rows = scope.items(in: preview, range: range, picked: picked)
                XCTAssertLessThanOrEqual(rows.count, FolderRulesPreviewPage.size)
                pages.append(contentsOf: rows)
            }
            XCTAssertEqual(count, pages.count)
            XCTAssertEqual(pages, expected[scope] ?? [])
        }
    }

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
