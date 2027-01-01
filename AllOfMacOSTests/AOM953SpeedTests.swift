import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.3: what is asked for often costs little.
@MainActor
final class AOM953SpeedTests: XCTestCase {
    /// A figure beside the rings moves every two seconds; the rings don't.
    func testTheRingsAreDrawnOnceForAReading() throws {
        var asked = 0
        let icon = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { frame in
            asked += 1
            NSColor.systemTeal.setFill()
            frame.fill()
            return true
        }
        let rings = [AgentRing(agent: .claude, percent: 40), AgentRing(agent: .codex, percent: nil)]
        let first = AOMAgentRings.flat(rings) { _ in icon }
        let drawn = asked
        XCTAssertGreaterThan(drawn, 0)
        XCTAssertTrue(AOMAgentRings.flat(rings) { _ in icon } === first)
        let canvas = NSImage(size: first.size)
        canvas.lockFocus()
        for _ in 0..<4 { first.draw(in: NSRect(origin: .zero, size: first.size)) }
        canvas.unlockFocus()
        XCTAssertEqual(asked, drawn, "the icon isn't scaled down again")

        XCTAssertEqual(first.size.width, AOMAgentRings.width(count: 2))
        XCTAssertFalse(first.isTemplate, "the icons keep their colours")
        XCTAssertEqual(first.representations.map(\.pixelsWide), [Int(first.size.width), Int(first.size.width) * 2])
        let pixels = try XCTUnwrap(first.representations.last as? NSBitmapImageRep)
        let middle = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsHigh / 2, y: pixels.pixelsHigh / 2))
        XCTAssertGreaterThan(middle.alphaComponent, 0.9, "the icon is in the ring")
        XCTAssertLessThan(try XCTUnwrap(pixels.colorAt(x: 0, y: 0)).alphaComponent, 0.1, "nothing around it")

        XCTAssertFalse(AOMAgentRings.flat([AgentRing(agent: .claude, percent: 41)]) { _ in icon } === first, "another reading")
        XCTAssertFalse(AOMAgentRings.flat(rings) { _ in nil } === first, "an app that went away")
    }

    /// Two frames for the panel to go, and longer only for an app that isn't
    /// in front yet.
    func testAChosenRowWaitsForItsAppOnly() {
        func waits(inFrontAfter arrival: TimeInterval) -> TimeInterval {
            var waited = 0.0
            while let wait = AOMLauncherController.settleWait(isInFront: waited >= arrival, waited: waited) { waited += wait }
            return waited
        }
        XCTAssertEqual(waits(inFrontAfter: 0), 0.034, accuracy: 0.0001)
        XCTAssertEqual(waits(inFrontAfter: 0.04), 0.047, accuracy: 0.0001)
        XCTAssertEqual(waits(inFrontAfter: 5), 0.06, accuracy: 0.0001, "as long as every row waited before")
    }

    // MARK: Looking through the clipboard

    private func clip(_ text: String, title: String? = nil, source: String = "Notes", note: String? = nil, tags: [String]? = nil) -> ClipboardEntry {
        var entry = ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                                            sourceName: source, sourceBundleID: "com.example.app", at: Date())
        if let title { entry.title = title }
        entry.note = note
        entry.tags = tags
        return entry
    }

    /// Every word finds in the prepared clips what it finds in the others.
    func testThePreparedClipsAnswerTheSame() {
        defer { ClipboardTextIndex.shared.forget() }
        let clips = [
            clip("Window Layout and COLOUR"), clip("한글 클립보드 검색"), clip("\u{1112}\u{1161}\u{11AB}글 자모"), clip("Un café très serré"),
            clip("cafe\u{301} ole"), clip("Straße 12"), clip("ﬁle ①②③ x² ¾"), clip("ＡＢＣ １２３"), clip("が ｶﾞ ガ"), clip("İstanbul ILIK"),
            clip("👨‍👩‍👧 family 👍🏽"), clip("so\u{AD}ft a\u{200D}b"), clip("Ελληνικά ᾳ ι"), clip("สวัสดี नमस्ते"), clip("100% _done_ [ok]"),
            clip("body", title: "A Title"), clip("body", source: "Safari"), clip("body", note: "Refund Note"), clip("body", tags: ["Receipt", "Größe"]),
        ]
        let words = ["window", "colour", "COLOUR", "layout and", "한글", "한", "클립", "ㅎ", "cafe", "café", "CAFÉ", "strasse", "straße", "file", "1", "①", "x2",
                     "²", "abc", "ＡＢＣ", "123", "가", "が", "か", "ガ", "istanbul", "ılık", "👨", "👨‍👩‍👧", "🏽", "soft", "ab", "ι", "ΕΛΛΗΝΙΚΑ", "สวัส", "नम", "%",
                     "[ok]", "title", "safari", "refund", "receipt", "#receipt", "#", "grosse", "größe", "nowhere", "없는말", "-window", "-nowhere", "\"layout and\""]
        func answers() -> [[Bool]] {
            words.map { word in
                let query = ClipboardSearchQuery(word)
                return clips.map { query.matches($0, boards: []) }
            }
        }
        ClipboardTextIndex.shared.forget()
        let slow = answers()
        ClipboardTextIndex.shared.make(clips)
        for (word, (before, now)) in zip(words, zip(slow, answers())) { XCTAssertEqual(before, now, "“\(word)”") }
        XCTAssertTrue(slow.contains { $0.contains(true) })
    }

    /// Most clips are told apart without a comparison of their text, and a
    /// clip that was changed since is compared as it is now.
    func testClipboardIndexCountsNotesAndFallsBackWhenFull() throws {
        let index = ClipboardTextIndex()
        let first = clip("first")
        let second = clip("second", note: String(repeating: "note ", count: 40))
        let needle = try XCTUnwrap(ClipboardTextIndex.needles(for: "absent"))
        index.make([first, second], byteLimit: 100)
        XCTAssertTrue(index.lacks(needle, first))
        XCTAssertFalse(index.lacks(needle, second), "over budget goes to the normal comparison")
        index.make([second])
        XCTAssertTrue(index.lacks(needle, second))
    }

    func testClipboardIndexExpiryUsesLastSearchDeadline() {
        // Indexed at 0, searched again at 1. The first check is at 60.
        XCTAssertEqual(ClipboardTextIndex.remainingLifetime(used: 1, now: 60), 1)
        XCTAssertEqual(ClipboardTextIndex.remainingLifetime(used: 1, now: 61), 0)
        XCTAssertEqual(ClipboardTextIndex.remainingLifetime(used: 1, now: 90), 0)
        XCTAssertEqual(ClipboardTextIndex.remainingLifetime(used: 60, now: 60), 60)
    }

    func testStaleClipboardBuildCannotReplaceNewerWords() throws {
        let index = ClipboardTextIndex()
        let entry = clip("new")
        let needles = try XCTUnwrap(ClipboardTextIndex.needles(for: "Invoice"))
        index.make([entry])
        XCTAssertTrue(index.lacks(needles, entry))
        index.make([], revision: 1)
        XCTAssertTrue(index.lacks(needles, entry))
    }

    func testKoreanActionCatalogKeepsOrderWhileTyping() {
        let actions = ActionType.allCases
        let words = ["창", "창왼", "창왼쪽", "음소거", "녹화", "찾을수없는동작"]
        Speed99.compare("services916-action-names", before: {
            words.map { word in
                actions.filter { action in
                    action.koreanName.localizedStandardContains(word)
                        || action.koreanName.replacingOccurrences(of: " ", with: "").localizedStandardContains(word)
                }
            }
        }, after: { words.map { word in actions.filter { $0.isCalled(word) } } })
    }

    func testTypingAcrossAppsActionsAndClipboard() {
        let apps = (0..<200).map { n in
            PaletteApplications.App(name: "Example \(n)", url: URL(fileURLWithPath: "/Synthetic/\(n).app"), others: ["예제 \(n)"])
        }
        let prototype = clip("synthetic")
        let entries = (0..<10_000).map { n -> ClipboardEntry in
            var row = prototype
            row.id = UUID()
            row.sourceName = apps[n % apps.count].name
            return row
        }
        func sample<T: Equatable>(_ label: String, _ words: [String], _ run: (String) -> T) {
            let reference = words.map(run)
            for (i, word) in words.enumerated() {
                var times: [Double] = []
                for _ in 0..<3 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let hits = run(word)
                    times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
                    XCTAssertEqual(hits, reference[i])
                }
                print("PROBE services916-\(label) chars=\(word.count) ms=\(times.sorted()[1])")
            }
        }
        sample("apps200", ["예", "예제", "예제 1"]) { PaletteApplications.matching($0, in: apps).map(\.name) }
        sample("actions", ["창", "창왼", "창왼쪽"]) { ActionSearch.results(for: $0).map(\.rawValue) }
        sample("clips10000", ["1", "19", "199"]) { word in
            let search = ClipboardSearchQuery("from:\"Example \(word)\"")
            return entries.filter { search.matches($0, boards: []) }.map(\.id)
        }
    }

    func testTenThousandClipTagSearch() {
        let prototype = clip("text")
        let entries = (0..<10_000).map { i -> ClipboardEntry in
            var entry = prototype
            entry.id = UUID()
            entry.tags = ["Office", i % 7 == 0 ? "Card Receipt" : "other"]
            return entry
        }
        let raw = "#Ｃard  receipt"
        let query = ClipboardSearchQuery("tag:\"\(raw)\"")
        let before = { entries.filter { item in item.tagList.contains { ClipboardTags.same($0, raw) } }.map(\.id) }
        let after = { entries.filter { query.matches($0, boards: []) }.map(\.id) }
        XCTAssertEqual(after().count, 1429)
        Speed99.compare("services916-clip-tags-10000", before: before, after: after)
    }

    func testAChangedClipIsNotAnsweredFromBefore() throws {
        defer { ClipboardTextIndex.shared.forget() }
        var entry = clip("an old draft")
        let needles = try XCTUnwrap(ClipboardTextIndex.needles(for: "Invoice"))
        XCTAssertFalse(ClipboardTextIndex.shared.lacks(needles, entry), "nothing is known of it yet")
        ClipboardTextIndex.shared.make([entry])
        XCTAssertTrue(ClipboardTextIndex.shared.lacks(needles, entry))
        entry.note = "with the invoice"
        XCTAssertFalse(ClipboardTextIndex.shared.lacks(needles, entry))
        XCTAssertTrue(ClipboardSearchQuery("invoice").matches(entry, boards: []))
        ClipboardTextIndex.shared.make([])
        entry.note = nil
        XCTAssertFalse(ClipboardTextIndex.shared.lacks(needles, entry), "a clip that is gone leaves nothing behind")
        XCTAssertNil(ClipboardTextIndex.needles(for: "\u{302}"), "a mark alone is compared the old way")
    }
}
