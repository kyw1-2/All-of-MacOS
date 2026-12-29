import XCTest
@testable import AOMCore

@MainActor
final class PaletteKnowledge913Tests: XCTestCase {
    func testPicksShareAWriteAndAreImmediatelyRanked() async throws {
        let suite = "Palette.913." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PaletteKnowledgeStore(defaults: defaults, settle: .zero)
        for n in 0..<40 { store.record(itemID: "tool.\(n)", query: "test") }
        XCTAssertEqual(store.knowledge.pick(for: "test"), "tool.39")
        XCTAssertNil(defaults.data(forKey: PaletteKnowledgeStore.defaultsKey))
        await store.saving?.value
        XCTAssertEqual(PaletteKnowledgeStore(defaults: defaults).knowledge, store.knowledge)
    }

    func testQuitFlushAndForgetInvalidateScheduledSnapshots() async throws {
        let suite = "Palette.913." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PaletteKnowledgeStore(defaults: defaults, settle: .seconds(60))
        store.record(itemID: "tool.old", query: "a")
        let old = store.saving
        store.flush()
        XCTAssertEqual(PaletteKnowledgeStore(defaults: defaults).knowledge.pick(for: "a"), "tool.old")
        store.record(itemID: "tool.other", query: "b")
        let latest = store.saving
        store.forget("tool.old")
        await old?.value
        await latest?.value
        let restored = PaletteKnowledgeStore(defaults: defaults).knowledge
        XCTAssertNil(restored.pick(for: "a"))
        XCTAssertEqual(restored.pick(for: "b"), "tool.other")
        XCTAssertEqual(restored, store.knowledge)
    }
}
