import AppKit
import SwiftUI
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

    // MARK: The page under the pointer

    /// Built at the end, where a chosen page goes too, so choosing it moves nothing.
    func testAPageBuiltAheadKeepsItsPlaceWhenItIsChosen() {
        let visited: [AOMMainTab] = [.home, .clipboard, .capture]
        let ahead = AOMPageHost<EmptyView>.with(.files, visited)
        XCTAssertEqual(ahead, [.home, .clipboard, .capture, .files])
        XCTAssertEqual(AOMPageHost<EmptyView>.live(selecting: .files, after: visited, recent: visited), ahead)
        XCTAssertEqual(AOMPageHost<EmptyView>.with(.clipboard, visited), visited, "one that is there is not built twice")
        XCTAssertEqual(AOMPageHost<EmptyView>.with(nil, visited), visited)
        // With five kept, the oldest goes when the page is chosen, not before.
        let five: [AOMMainTab] = [.home, .clipboard, .capture, .audio, .tools]
        XCTAssertEqual(AOMPageHost<EmptyView>.with(.files, five).count, 6)
        XCTAssertEqual(AOMPageHost<EmptyView>.live(selecting: .files, after: five, recent: five, limit: 5), [.clipboard, .capture, .audio, .tools, .files])
    }

    func testOnlyAPointerThatRestsBuildsAPage() async throws {
        let ahead = AOMPageAhead()
        ahead.live = [.home]
        ahead.pointer(isOn: .files, true)
        ahead.pointer(isOn: .audio, true)
        ahead.pointer(isOn: .files, false)
        XCTAssertNil(ahead.page, "on its way past the rows")
        for _ in 0..<100 where ahead.page == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(ahead.page, .audio)

        ahead.pointer(isOn: .audio, false)
        XCTAssertEqual(ahead.page, .audio, "it stays for a while")
        ahead.live = [.home, .audio]
        XCTAssertNil(ahead.page, "chosen: it is one of the kept pages now")

        ahead.pointer(isOn: .home, true)
        ahead.pointer(isOn: .files, true)
        ahead.pointer(isOn: .files, false)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(ahead.page, "a page that is there, and a pointer that left")
    }
}
