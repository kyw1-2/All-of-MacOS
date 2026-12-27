import AOMCore
@testable import AllOfMacOS
import SwiftUI
import XCTest

/// 9.2 (the 9.1 review's second finding): what 9.0's new menu bar panel had
/// lost of 8.18 — the last three copies, Retry, and "Actions per row".
@MainActor
final class AOM92PanelTests: XCTestCase {
    func testTheLastThreeCopiesLeaveOutExpiredOnes() {
        let now = Date(timeIntervalSinceReferenceDate: 50)
        var entries = (0..<8).map { ClipboardEntry(title: "Item \($0)", items: []) }
        entries[0].expiresAt = now
        entries[2].expiresAt = now.addingTimeInterval(-10)
        XCTAssertEqual(AOMMenuBarPanelClips.rows(entries, now: now).map(\.id), [1, 3, 4].map { entries[$0].id })
    }

    /// A row pastes what the person saw, or nothing.
    func testARowNeverPastesAnItemThatChangedUnderIt() {
        let now = Date(timeIntervalSinceReferenceDate: 50)
        var original = ClipboardEntry(title: "payload", items: [])
        original.expiresAt = now.addingTimeInterval(10)
        let row = ClipboardLibraryIntent(original)
        XCTAssertNotNil(row.resolve(original, now: now))
        XCTAssertNil(row.resolve(nil, now: now))
        XCTAssertNil(row.resolve(original, now: now.addingTimeInterval(10)), "it expired")
        var edited = original, once = original
        edited.contentRevision = UUID()
        once.burnAfterPaste = true
        for changed in [edited, once] { XCTAssertNil(row.resolve(changed, now: now)) }
    }

    func testPanelRechecksVisibilityAfterChoosingACopy() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: path) }
        let store = ClipboardStore(directory: path)
        await store.ready()
        let item = try XCTUnwrap(store.createTextItem("a note"))
        let board = store.createBoard(name: "Notes")
        store.pin(entryID: item.id, boardID: board.id)
        let intent = ClipboardLibraryIntent(try XCTUnwrap(store.visibleEntries().first { $0.id == item.id }))
        XCTAssertNotNil(AOMMenuBarPanelClips.current(intent, in: store))
        store.setBoardLocked(id: board.id, locked: true)
        XCTAssertNil(AOMMenuBarPanelClips.current(intent, in: store))
        store.markBoardUnlocked(id: board.id)
        XCTAssertNil(AOMMenuBarPanelClips.current(intent, in: store), "Only the board may reveal this item")
    }

    func testAPasteBelongsToThePanelItCameFrom() {
        typealias Panel = AOMStatusPanelController
        XCTAssertTrue(Panel.ownsClipboardRequest(4, current: 4, isShown: false, closedForRequest: true, overlayOwnsKeys: false))
        XCTAssertFalse(Panel.ownsClipboardRequest(4, current: 5, isShown: false, closedForRequest: true, overlayOwnsKeys: false), "a newer one")
        XCTAssertFalse(Panel.ownsClipboardRequest(4, current: 4, isShown: true, closedForRequest: true, overlayOwnsKeys: false), "the panel is back")
        XCTAssertFalse(Panel.ownsClipboardRequest(4, current: 4, isShown: false, closedForRequest: true, overlayOwnsKeys: true), "the launcher has the keys")
        XCTAssertTrue(Panel.ownsClipboardRequest(4, current: 4, isShown: true, closedForRequest: false, overlayOwnsKeys: true), "Copy keeps the panel")
    }

    func testManualPasteIsOfferedOnlyForTheSameCopy() {
        XCTAssertFalse(AOMMenuBarPanelClips.mayOfferManualPaste(.clipboardChanged, sameVersion: true))
        XCTAssertFalse(AOMMenuBarPanelClips.mayOfferManualPaste(.unavailable, sameVersion: false))
        XCTAssertTrue(AOMMenuBarPanelClips.mayOfferManualPaste(.activationTimedOut, sameVersion: true))
    }

    func testAgeInWords() {
        let now = Date()
        XCTAssertEqual([10, 720, 10_800, 180_000].map { AOMMenuBarPanelClips.ago(now.addingTimeInterval(-$0), now: now) }, ["now", "12 min", "3 h", "2 d"])
    }

    /// A locked or unreadable history says so with its button; a history that
    /// is off, paused or still opening is no problem.
    func testOnlyAHistoryThatCannotBeSavedIsAProblem() {
        func state(_ status: ClipboardSavingStatus, enabled: Bool = true, loading: Bool = false) -> AOMPanelClipboardState {
            AOMPanelClipboardState(status: status, enabled: enabled, loading: loading, expiring: 0)
        }
        XCTAssertTrue(state(.locked).hasProblem)
        XCTAssertEqual(state(.locked).control, .retry)
        XCTAssertTrue(state(.unreadable).hasProblem)
        XCTAssertEqual(state(.unreadable).control, .settings)
        for fine in [state(.saving), state(.paused(resumesSoon: false)), state(.historyOff), state(.loading, loading: true),
                     state(.locked, loading: true), state(.unreadable, enabled: false)] {
            XCTAssertFalse(fine.hasProblem)
        }
    }

    /// A page taller than the screen scrolls between the page bar and the
    /// footer; a shorter one is exactly as tall as it is.
    func testALongPageScrollsInsteadOfLosingItsFoot() {
        XCTAssertEqual(AOMPanelColumn.pageHeight(400, others: 100, limit: 800), 400)
        XCTAssertEqual(AOMPanelColumn.pageHeight(900, others: 100, limit: 800), 700)
        XCTAssertEqual(AOMPanelColumn.pageHeight(900, others: 100, limit: 60), 0)
        func height(_ page: CGFloat, limit: CGFloat) -> CGFloat {
            NSHostingView(rootView: AOMPanelColumn(limit: limit, spacing: 10) {
                Color.clear.frame(height: 30)
                ScrollView { Color.clear.frame(height: page) }
                Color.clear.frame(height: 20)
            }.frame(width: 300)).fittingSize.height
        }
        XCTAssertEqual(height(200, limit: 600), 270, accuracy: 1, "a scroll view is as tall as what is in it")
        XCTAssertEqual(height(2_000, limit: 600), 600, accuracy: 1)
    }
}
