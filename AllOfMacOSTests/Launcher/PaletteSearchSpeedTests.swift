import XCTest
@testable import AOMCore
import AOMTextProcessing
@testable import AllOfMacOS

/// The launcher's search and Compare got faster without changing an answer:
/// a text is turned away before it is folded, and the line table compares
/// numbers. These hold the answers.
final class PaletteSearchSpeedTests: XCTestCase {
    func testScoringATextEqualsScoringItsFoldedCandidate() {
        let queries = ["gc", "pms", "paste", "show tool", "ㅋㅋㅇㅌ", "cafe", "ｇ", "e", "zz", "설정", "a b"]
        let texts = ["Google Chrome", "Big cache", "Paste and Match Style", "Pick Color from Screen", "Show Toolbar",
                     "카카오톡", "Café", "Cafe\u{301} au lait", "Ｇｏｏｇｌｅ", "", "\u{301}", "설정 › 일반", "a-b_c.d", "E"]
        for query in queries {
            guard let prepared = PaletteFuzzy.Query(query) else { return XCTFail("\(query) should prepare") }
            for text in texts {
                XCTAssertEqual(PaletteFuzzy.score(prepared, text: text), PaletteFuzzy.score(prepared, PaletteFuzzy.Candidate(text)),
                               "\(query) in \(text)")
                XCTAssertEqual(PaletteFuzzy.score(query, text), PaletteFuzzy.score(prepared, PaletteFuzzy.Candidate(text)),
                               "\(query) in \(text)")
            }
        }
        XCTAssertNotNil(PaletteFuzzy.score("ㅋㅋㅇㅌ", "카카오톡"))
        XCTAssertNotNil(PaletteFuzzy.score("cafe", "Cafe\u{301} au lait"), "a decomposed accent is skipped, not a mismatch")
        XCTAssertNil(PaletteFuzzy.score("gc", "Big cache"), "the letters are there, but not from a word start")
        XCTAssertNil(PaletteFuzzy.score("e", "\u{301}"), "a text of marks alone folds to nothing")
    }

    func testBestScoreStillTakesTheBestFieldAfterItsPenalty() {
        guard let query = PaletteFuzzy.Query("paste") else { return XCTFail("paste should prepare") }
        XCTAssertEqual(PaletteFuzzy.bestScore(query, fields: [("Edit", 0), ("Edit › Paste", 60)]),
                       PaletteFuzzy.score(query, PaletteFuzzy.Candidate("Edit › Paste")).map { $0 - 60 })
        XCTAssertEqual(PaletteFuzzy.bestScore(query, fields: [("Paste", 0), ("Edit › Paste", 60)]), PaletteFuzzy.exactScore)
        XCTAssertNil(PaletteFuzzy.bestScore(query, fields: [("Edit", 0), ("View", 60)]))
    }

    func testRepeatedAndEquivalentLinesCompareAsBefore() {
        // Repeated lines pair up the way the table always paired them.
        XCTAssertEqual(PaletteTextDiff.lines("a\nb\na\nc\na", "a\na\nb\nc"),
                       [.same("a"), .removed("b"), .same("a"), .added("b"), .same("c"), .removed("a")])
        // Lines that are equal as strings are one line, however they are encoded.
        XCTAssertEqual(PaletteTextDiff.changes("x\ncaf\u{E9}\ny", "z\ncafe\u{301}\ny"),
                       [.changed(old: "x", new: "z", oldSpan: 0..<1, newSpan: 0..<1)])
        XCTAssertEqual(PaletteTextDiff.changes("one\ntwo\nthree", "one\n2\nthree\nfour"),
                       [.changed(old: "two", new: "2", oldSpan: 0..<3, newSpan: 0..<1), .added("four")])
    }
}
