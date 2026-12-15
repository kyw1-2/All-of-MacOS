import Dispatch
import XCTest
@testable import AOMCore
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

    func testRankedResultsPreserveTiesFieldsAndProfilesAcrossPageBoundaries() {
        let data = catalog(count: 93)
        for query in ["open", "doc", "ss", "cafe", "ㅋㅋㅇㅌ", "문서", "File ›", "zzmissing"] {
            for limit in [0, 1, 2, 8, 30, Int.max] {
                XCTAssertEqual(PaletteMenuSearch.results(data.menus, query: query, limit: limit),
                               fullMenuSort(data.menus, query, limit), "\(query), limit \(limit)")
                XCTAssertEqual(PaletteBookmarkSearch.results(data.bookmarks, query: query, limit: limit),
                               fullBookmarkSort(data.bookmarks, query, limit), "\(query), limit \(limit)")
            }
        }
    }

    func testHigherScoringDuplicateReplacesWinnerButOtherProfilesStay() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/a"))
        let rows = ["Open drafts", "Open work", "Open new", "Open links", "Open", "Open", "Open"].enumerated().map { i, title in
            PaletteBookmark(id: String(i), title: title, url: url, folder: [], browser: .safari,
                            profileDirectory: (i == 4 || i == 6) ? "0" : String(i), profileName: nil)
        }
        // First four fill two pages. #4 replaces #0, #5 is a different
        // profile, #6 ties #4 and must not replace it.
        XCTAssertEqual(PaletteBookmarkSearch.results(rows, query: "open", limit: 2).map(\.id), ["4", "5"])
        XCTAssertEqual(PaletteBookmarkSearch.results(rows, query: "open", limit: 3).map(\.id), ["4", "5", "2"])
    }

    func testExactWinnersBoundTheScanAndSkipUncompetitivePaths() throws {
        let query = try XCTUnwrap(PaletteFuzzy.Query("open"))
        var scored = 0, paths = 0
        func path() -> String { paths += 1; return "File › Open" }
        let winners = PaletteFuzzy.ranked(Array(0..<2_000), matching: query, limit: 8) { _, match in
            scored += 1
            match.consider("Open")
            match.consider(path(), penalty: 60)
        }
        XCTAssertEqual(winners, Array(0..<8))
        XCTAssertLessThanOrEqual(scored, 16)
        XCTAssertEqual(paths, 0)
    }

    func testOnlyAnExactAlternativeCanBeatAStrongTitlePrefix() throws {
        let query = try XCTUnwrap(PaletteFuzzy.Query("cafe"))
        let alternatives = ["Cafe Plus", "Cafe\u{301}", "ＣＡＦＥ", "Café ", "Café"]
        let winners = PaletteFuzzy.ranked(alternatives, matching: query, limit: 4) { text, match in
            match.consider("Café Bar")
            match.consider(text, penalty: 40)
        }
        XCTAssertEqual(winners, [alternatives[1], alternatives[2], alternatives[4], alternatives[0]])
    }

    /// The wall clock is diagnostic only. The old and new rankings run
    /// in the same process, on the same fixture and shared fuzzy scorer.
    /// Each A/B pair must return identical ordered values.
    func testLauncherRankingAB() {
        let data = catalog(count: 2_000)
        for query in ["doc", "zzmissing"] {
            compareRanking("menu query=\(query) n=2000 k=8",
                           before: { self.fullMenuSort(data.menus, query, 8) },
                           after: { PaletteMenuSearch.results(data.menus, query: query, limit: 8) })
            compareRanking("bookmarks query=\(query) n=2000 k=8",
                           before: { self.fullBookmarkSort(data.bookmarks, query, 8) },
                           after: { PaletteBookmarkSearch.results(data.bookmarks, query: query, limit: 8) })
        }
    }

    private func compareRanking<T: Equatable>(_ label: String, before: () -> [T], after: () -> [T]) {
        let expected = before()
        XCTAssertEqual(after(), expected)
        func timed(_ body: () -> [T]) -> UInt64 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = body()
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            XCTAssertEqual(result, expected)
            return elapsed
        }
        let old1 = timed(before), new1 = timed(after)
        let new2 = timed(after), old2 = timed(before)
        print("AOM-RANK-AB \(label) hits=\(expected.count) full_mean_us=\((old1 + old2) / 2_000) bounded_mean_us=\((new1 + new2) / 2_000)")
    }

    private func catalog(count: Int) -> (menus: [PaletteMenuItem], bookmarks: [PaletteBookmark]) {
        let titles = ["Document", "Open", "New Document", "카카오톡", "문서", "Café", "Ｃａｆｅ", "Save Settings", "Reopen"]
        let path = ["File", "Documents"]
        var menus: [PaletteMenuItem] = []
        var bookmarks: [PaletteBookmark] = []
        for i in 0..<count {
            let title = titles[i % titles.count] + (i % 7 == 0 ? "" : " \(i)")
            menus.append(PaletteMenuItem(id: String(i), title: title, path: path, shortcut: nil,
                                         isEnabled: i % 6 != 0, isChecked: false))
            let url = URL(string: "https://docs.example.invalid/\(i % 467)")!
            bookmarks.append(PaletteBookmark(id: String(i), title: title, url: url, folder: path, browser: .safari,
                                             profileDirectory: String(i % 2), profileName: nil))
        }
        return (menus, bookmarks)
    }

    // 7.69 ranking reference: score all fields, sort every match, then
    // deduplicate the complete bookmark result before taking its prefix.
    private func fullMenuSort(_ items: [PaletteMenuItem], _ query: String, _ limit: Int) -> [PaletteMenuItem] {
        guard let prepared = PaletteFuzzy.Query(query) else { return [] }
        let scored: [(item: PaletteMenuItem, score: Int, order: Int)] = items.enumerated().compactMap { order, item in
            guard var score = PaletteFuzzy.bestScore(prepared, fields: [(item.title, 0), (item.fullPath, 60)]) else { return nil }
            if !item.isEnabled { score -= 400 }
            return (item, score, order)
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            .prefix(limit).map(\.item)
    }

    private func fullBookmarkSort(_ rows: [PaletteBookmark], _ query: String, _ limit: Int) -> [PaletteBookmark] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, let prepared = PaletteFuzzy.Query(trimmed) else { return [] }
        var seen = Set<String>()
        let scored: [(PaletteBookmark, Int, Int)] = rows.enumerated().compactMap { order, bookmark in
            guard let score = PaletteFuzzy.bestScore(prepared, fields: [
                (bookmark.title, 0), (bookmark.url.host ?? "", 40), (bookmark.folderPath, 120),
            ]), score >= PaletteFuzzy.subsequenceFloor + 40 else { return nil }
            return (bookmark, score, order)
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
            .filter { seen.insert("\($0.url.absoluteString)|\($0.browser.bundleID)|\($0.profileDirectory ?? "")").inserted }
            .prefix(limit).map { $0 }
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
