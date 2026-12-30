import AppKit
import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 03-1): every letter typed into the clipboard search told
/// the secrets apart in the whole history again.
@MainActor
final class AOM92ClipboardSearchTests: XCTestCase {
    private func clip(_ text: String) -> ClipboardEntry {
        ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                                sourceName: "Notes", sourceBundleID: "com.apple.Notes", at: Date())
    }

    /// The classifier with a list of the items it was asked about, put back
    /// afterwards. Other tests' stores may still be asking about theirs.
    private func counting(_ body: (AOMLocked<[UUID]>) async throws -> Void) async rethrows {
        let intelligence = ClipboardIntelligence.shared, original = intelligence.classifier, calls = AOMLocked([UUID]())
        intelligence.forgetClasses()
        intelligence.classifier = { entry in calls.withValue { $0.append(entry.id) }; return original(entry) }
        defer { intelligence.classifier = original; intelligence.forgetClasses() }
        try await body(calls)
    }

    func testOnlyAnItemThatHasTheWordIsAskedWhetherItIsHidden() {
        var asked: [String] = []
        let query = ClipboardSearchQuery("invoice"), clips = ["invoice 12", "lunch at noon", "an old invoice"].map(clip)
        let found = clips.filter { query.matches($0, boards: [], contentHidden: { asked.append($0.title); return $0.title == "an old invoice" }) }
        XCTAssertEqual(found.map(\.title), ["invoice 12"])
        XCTAssertEqual(asked, ["invoice 12", "an old invoice"])
    }

    func testAHiddenItemStillAnswersNoWordAndNoExclusion() {
        let entry = clip("token sk-test")
        XCTAssertFalse(ClipboardSearchQuery("sk-test").matches(entry, boards: [], contentHidden: { _ in true }))
        XCTAssertTrue(ClipboardSearchQuery("-sk-test").matches(entry, boards: [], contentHidden: { _ in true }), "an excluded word tells nothing either")
        XCTAssertTrue(ClipboardSearchQuery("-lunch").matches(entry, boards: [], contentHidden: { _ in true }))
        XCTAssertFalse(ClipboardSearchQuery("-sk-test").matches(entry, boards: [], contentHidden: { _ in false }))
    }

    /// 9.4.1: nothing in the clipboard is told apart as a secret, so there is no filter for it.
    func testThereIsNoFilterForSecrets() {
        XCTAssertEqual(ClipboardSearchQuery.filterTokens(in: "is:pinned is:secret is:hidden "), ["is:pinned"])
    }

    func testMeaningKeepsAWordInTheTighterClipboardHeader() {
        XCTAssertEqual(ClipboardStudioView.meaningTitle(short: false), "By Meaning")
        XCTAssertEqual(ClipboardStudioView.meaningTitle(short: true), "Meaning")
    }

    func testASearchTakesTheVerdictsAlongAndKeepsTheOnesItMakes() async throws {
        try await counting { calls in
            let intelligence = ClipboardIntelligence.shared
            let known = clip("ghp_" + String(repeating: "a1", count: 18)), unknown = clip("lunch at noon")
            func asked() -> Int { calls.value.filter { $0 == known.id || $0 == unknown.id }.count }
            XCTAssertEqual(intelligence.itemClass(known), .secret)
            XCTAssertEqual(asked(), 1)
            let classOf = intelligence.verdictLookup()
            let answers = await Task.detached { [classOf(known), classOf(unknown)] }.value
            XCTAssertEqual(answers.first, .secret)
            XCTAssertEqual(asked(), 2, "looked up, and worked out once")
            for _ in 0..<100 where intelligence.cachedClass(unknown) == nil { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(intelligence.cachedClass(unknown), answers.last)
            _ = intelligence.itemClass(unknown)
            XCTAssertEqual(asked(), 2, "the card asks nothing again")
        }
    }
}
