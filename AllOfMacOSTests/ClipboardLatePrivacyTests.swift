import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Only synthetic destination metadata, an isolated store, and an injected verdict.
/// No window, screen, model, user clipboard or real app is consulted.
@MainActor
final class ClipboardLatePrivacyTests: XCTestCase {
    private let target = ClipboardSuggestionTarget(pid: 1, bundleID: "example.target", appName: "Notes")

    private func fixture(review: @escaping @MainActor () async -> ClipboardIntelligence.WindowReview?)
        async throws -> (ClipboardIntelligence, ClipboardStore, UUID) {
        guard PresetManager.isRunningTests else { throw CocoaError(.featureUnsupported) }
        let suite = "AOM.Synthetic.Review." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        addTeardownBlock {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = ClipboardStore(directory: directory, defaults: defaults)
        await store.ready()
        let id = try XCTUnwrap(store.createTextItem("Reference notes")).id
        await store.flush()
        let intelligence = ClipboardIntelligence(defaults: defaults, isolatedWindowReview: review)
        intelligence.readsDestinationScreen = true
        intelligence.secureInputProbe = { false }
        intelligence.classifier = { _ in .link }
        intelligence.destinationReader = { pid, bundleID, appName, _ in
            .init(bundleID: bundleID, appName: appName, windowTitle: "Draft", kind: .search,
                  fieldHint: "example", source: pid == 1 ? .appCategory : .accessibility)
        }
        return (intelligence, store, id)
    }

    private func assertWithdrawn(_ review: ClipboardIntelligence.WindowReview,
                                 expected: ClipboardDestinationContext) async throws {
        let (intelligence, store, _) = try await fixture { review }
        let withdrawn = expectation(description: "initial answer withdrawn")
        var replies: [[UUID]] = []
        intelligence.suggestionsAsync(for: target, store: store) { ids in
            replies.append(ids)
            if ids.isEmpty { withdrawn.fulfill() }
        }
        await fulfillment(of: [withdrawn], timeout: 5)
        XCTAssertEqual(replies, [[]], "9.6.2: nothing is suggested before the window is judged")
        XCTAssertEqual(intelligence.lastContext, expected, "No app name, window title or field hint survives")
        XCTAssertTrue(intelligence.lastContext.blocksSuggestions)
        XCTAssertFalse(ClipboardIntelligence.allowsScreenRefinement(intelligence.lastContext))
        intelligence.isEnabled = false
        XCTAssertEqual(replies.count, 1, "A retired answer must not notify twice")
    }

    func testLatePasswordVerdictWithdrawsAndForgetsContext() async throws {
        try await assertWithdrawn(.kind(.password),
            expected: .init(bundleID: target.bundleID, kind: .password, source: .model))
    }

    func testLateSensitiveWindowWithdrawsWithoutClaimingSecureInput() async throws {
        try await assertWithdrawn(.sensitive, expected: .init(bundleID: target.bundleID, isSensitiveWindow: true))
    }

    func testAllowedRefinementCanStillPublish() async throws {
        let (intelligence, store, id) = try await fixture { .kind(.chat) }
        let refined = expectation(description: "refined")
        var replies: [[UUID]] = []
        intelligence.suggestionsAsync(for: target, store: store) { ids in
            replies.append(ids)
            if replies.count == 1 { refined.fulfill() }
        }
        await fulfillment(of: [refined], timeout: 5)
        XCTAssertEqual(replies, [[id]])
        XCTAssertEqual(intelligence.lastContext.kind, .chat)
        XCTAssertFalse(intelligence.lastContext.blocksSuggestions)
    }

    func testSupersededPasswordReviewCannotWithdrawNewAnswer() async throws {
        var changeDestination: (@MainActor () -> Void)?
        let (intelligence, store, id) = try await fixture {
            changeDestination?()
            return .kind(.password)
        }
        let newer = expectation(description: "new destination")
        var old: [[UUID]] = []
        let next = ClipboardSuggestionTarget(pid: 2, bundleID: "example.new", appName: "New")
        changeDestination = { [weak intelligence] in
            intelligence?.suggestionsAsync(for: next, store: store) { ids in
                XCTAssertEqual(ids, [id])
                newer.fulfill()
            }
        }
        intelligence.suggestionsAsync(for: target, store: store) { old.append($0) }
        await fulfillment(of: [newer], timeout: 5)
        XCTAssertEqual(old, [])
        XCTAssertEqual(intelligence.lastContext.bundleID, next.bundleID)
        XCTAssertFalse(intelligence.lastContext.blocksSuggestions)
    }

    func testRevocationDuringTheReviewPublishesNothing() async throws {
        var revoke: (@MainActor () -> Void)?
        let (intelligence, store, _) = try await fixture {
            revoke?()
            return .kind(.chat)
        }
        let removed = expectation(description: "disabled while the window was looked at")
        var replies: [[UUID]] = []
        revoke = { [weak intelligence] in intelligence?.isEnabled = false }
        intelligence.suggestionsAsync(for: target, store: store) { ids in
            replies.append(ids)
            removed.fulfill()
        }
        await fulfillment(of: [removed], timeout: 5)
        XCTAssertEqual(replies, [[]])
    }
}
