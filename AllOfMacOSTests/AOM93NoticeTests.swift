import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.3 (U4): what went wrong comes with the button that puts it right.
@MainActor
final class AOM93NoticeTests: XCTestCase {
    private func sources() throws -> [(name: String, text: String)] {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return try files.filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    /// The compiler sees to `AOMNotice`: `init(info:)` is the only one without
    /// a button. The one-line kind can't be told apart by its type.
    func testAWarningInARowHasAButton() throws {
        var bare: [String] = []
        for (name, text) in try sources() {
            for call in text.components(separatedBy: "AOMInlineEmpty(").dropFirst()
            where call.hasPrefix("symbol: \"exclamationmark.triangle") || call.hasPrefix("symbol: \"lock") {
                if !call.prefix(420).contains("actionTitle:") { bare.append("\(name): \(call.prefix(90))") }
            }
        }
        XCTAssertEqual(bare, [])
    }

    func testARuleOffersWhatNeedsNoAnswer() {
        var rule = FolderRule(folderID: UUID(), name: "Rule")
        rule.conditions = []
        rule.actions = []
        XCTAssertEqual(rule.repairs, [.addCondition, .addAction])
        rule.apply(.addCondition)
        rule.apply(.addAction)
        XCTAssertEqual(rule.conditions.count, 1)
        XCTAssertEqual(rule.actions.count, 1)

        let good = FolderRuleCondition(attribute: .fileExtension, values: ["pdf"])
        let tag = FolderRuleAction(kind: .addTags, tags: ["Read"])
        let trash = FolderRuleAction(kind: .moveToTrash)
        rule.conditions = [good, FolderRuleCondition(attribute: .fileExtension, values: [])]
        rule.actions = [trash, tag]
        XCTAssertEqual(rule.repairs, [.lastActionLast, .removeUnfinished])
        rule.apply(.lastActionLast)
        XCTAssertEqual(rule.actions.map(\.id), [tag.id, trash.id])
        rule.apply(.removeUnfinished)
        XCTAssertEqual(rule.conditions, [good])
        XCTAssertEqual(rule.problems, [])
        XCTAssertEqual(rule.repairs, [])
    }

    func testARecordingIsTrimmedOverItsRanges() {
        let clips = [AOMStudioClip(start: 10, end: 90), AOMStudioClip(start: 200, end: 300), AOMStudioClip(start: 0, end: 5)]
        let kept = RecordingExportEditor.first(120, of: clips)
        XCTAssertEqual(kept.map(\.start), [10, 200])
        XCTAssertEqual(kept.map(\.end), [90, 240])
        XCTAssertEqual(RecordingExportEditor.first(500, of: clips), clips)
    }
}
