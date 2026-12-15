import Foundation
import XCTest
@testable import AllOfMacOS

/// Text and scope values only: no records, window capture, model or tool calls.
final class AIRecordMentionTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/fixture", isDirectory: true)

    func testAdjacentMentionsAtEndShareOneGap() {
        for (typed, question) in [
            ("@wiki @docs", ""),
            ("@wiki @docs @wiki", ""),
            ("한글 👩🏽‍💻 @wiki @docs?", "한글 👩🏽‍💻?"),
            ("Café @wiki\t@docs!", "Café!"),
            ("a @wiki @docs b", "a b"),
            ("@wiki @docs, check", "check"),
            ("@wiki  @docs", "")
        ] {
            let parsed = AOMAIRecordScope.parse(typed, home: home)
            XCTAssertEqual(parsed.question, question, typed)
            XCTAssertEqual(parsed.scope.sources, [.wiki, .docs])
            XCTAssertTrue(parsed.unknown.isEmpty)
        }
    }

    func testOneLineDoesNotConsumeTheNextLineOrUnknownMentions() {
        let typed = "📎 요약 @wiki @docs\n    let  e = “hi@example.org”\n@someone"
        let parsed = AOMAIRecordScope.parse(typed, home: home)
        XCTAssertEqual(parsed.question, "📎 요약\n    let  e = “hi@example.org”\n@someone")
        XCTAssertEqual(parsed.unknown, ["@someone"])
        XCTAssertEqual(parsed.scope.sources, [.wiki, .docs])
    }

    func testTypingPrefixesKeepsChosenScopeAndDraftIndependent() {
        let draft = "사료 🔎 @wiki @docs @clip"
        let chosen = AOMAIRecordScope(sources: [.memories, .files], folders: ["/fixture/projects"])
        for end in draft.indices {
            let prefix = String(draft[...end])
            let parsed = AOMAIRecordScope.parse(prefix, home: home)
            let preview = parsed.scope.union(chosen)
            XCTAssertTrue(preview.sources.isSuperset(of: chosen.sources))
            XCTAssertEqual(preview.folders, chosen.folders)
        }
        let final = AOMAIRecordScope.parse(draft, home: home)
        XCTAssertEqual(Array(final.question.utf16), Array("사료 🔎".utf16))
        XCTAssertEqual(final.scope.attachments, [.clip])
        XCTAssertEqual(final.scope.union(chosen).sources, [.wiki, .docs, .clip, .memories, .files])
        XCTAssertEqual(chosen.sources, [.memories, .files])
    }
}
