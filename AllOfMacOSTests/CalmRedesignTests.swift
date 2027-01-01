import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// AOM 6.0 "Calm": bounded page retention, contextual action-bar keys and
/// the button scale.
final class CalmRedesignTests: XCTestCase {
    typealias Host = AOMPageHost<EmptyView>

    func testLivePagesAreCappedAndKeepTheirOrder() {
        let order: [AOMMainTab] = [.home, .gestures, .snapping, .capture, .clipboard, .tools, .files]
        var visited: [AOMMainTab] = []
        var recent: [AOMMainTab] = []
        for tab in order {
            visited = Host.live(selecting: tab, after: visited, recent: recent)
            recent.append(tab)
        }
        XCTAssertEqual(visited, order, "up to the cap nothing is evicted")
        // One more page evicts the least recently selected one (Workspace).
        visited = Host.live(selecting: .audio, after: visited, recent: recent)
        recent.append(.audio)
        XCTAssertEqual(visited, [.gestures, .snapping, .capture, .clipboard, .tools, .files, .audio])
        // Revisiting a live page changes nothing; the selected page is never evicted.
        XCTAssertEqual(Host.live(selecting: .gestures, after: visited, recent: recent), visited)
        XCTAssertEqual(visited.count, AOMPageRetention.keepAlive)
    }

    func testRecentlySelectedPagesSurviveEviction() {
        let visited: [AOMMainTab] = [.home, .gestures, .snapping, .capture, .clipboard, .tools, .files]
        // Workspace was selected most recently before Audio: Automation goes.
        let recent: [AOMMainTab] = [.gestures, .snapping, .capture, .clipboard, .tools, .files, .home]
        XCTAssertEqual(Host.live(selecting: .audio, after: visited, recent: recent),
                       [.home, .snapping, .capture, .clipboard, .tools, .files, .audio])
    }

    @MainActor
    func testBarActionKeysText() {
        let identity = AOMIdentity.neutral("play.fill")
        let test = AOMBarAction(id: "t", title: "Test", identity: identity, run: {},
                                key: SwiftUI.KeyboardShortcut(.return, modifiers: .command))
        XCTAssertEqual(test.keysText, "⌘↩")
        let delete = AOMBarAction(id: "d", title: "Delete", identity: identity, shortcut: "⌫", run: {})
        XCTAssertEqual(delete.keysText, "⌫")
        let copy = AOMBarAction(id: "c", title: "Copy", identity: identity, run: {},
                                key: SwiftUI.KeyboardShortcut("c", modifiers: [.command, .shift]))
        XCTAssertEqual(copy.keysText, "⇧⌘C")
    }

    func testButtonScaleGrowsWithControlSize() {
        let sizes: [ControlSize] = [.mini, .small, .regular, .large]
        let heights = sizes.map(AOMButtonMetrics.height)
        XCTAssertEqual(heights, heights.sorted())
        XCTAssertEqual(Set(heights).count, heights.count)
        XCTAssertGreaterThanOrEqual(AOMButtonMetrics.height(.regular), 24)
    }

    @MainActor
    func testSubtitleStorePublishesOnlyChanges() {
        let store = AOMToolbarSubtitles.shared
        store.set("A", for: .files)
        let before = store.values
        store.set("A", for: .files)
        XCTAssertEqual(store.values, before)
        store.set("B", for: .files)
        XCTAssertEqual(store.values[.files], "B")
    }
}

/// AOM 6.1: status-first automation rows and the input rail.
final class AutomationStatusTests: XCTestCase {
    func testLastRunText() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        // A Wednesday, 10:00.
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10)))
        func text(_ seconds: TimeInterval) -> String? {
            AOMAutomationRun.text(now.addingTimeInterval(-seconds), now: now, calendar: calendar)
        }
        XCTAssertNil(AOMAutomationRun.text(nil, now: now, calendar: calendar))
        XCTAssertEqual(text(20), "Ran just now")
        XCTAssertEqual(text(-20), "Ran just now", "a clock set back")
        XCTAssertEqual(text(180), "Ran 3 min ago")
        XCTAssertEqual(text(7_200), "Ran 2 h ago")
        XCTAssertEqual(text(100_000), "Ran yesterday")
        XCTAssertEqual(text(33 * 3_600), "Ran yesterday", "Tuesday, 01:00")
        XCTAssertEqual(text(46 * 3_600), "Ran 2 days ago", "Monday noon was not yesterday")
        XCTAssertEqual(text(59 * 3_600), "Ran 3 days ago", "Sunday, 23:00")
        XCTAssertEqual(text(3 * 86_400), "Ran 3 days ago")
    }

    @MainActor
    func testLastFiredIgnoresDetectionsWithoutARun() {
        let earlier = Date(timeIntervalSinceNow: -600)
        let later = Date(timeIntervalSinceNow: -60)
        let stats = GestureStatistics(testEvents: [
            GestureEvent(gesture: "4 Finger Tap", timestamp: earlier, fired: true),
            GestureEvent(gesture: "4 Finger Tap", timestamp: later, fired: false),
            GestureEvent(gesture: "Unused", timestamp: later, fired: false)
        ])
        XCTAssertEqual(stats.lastFired("4 Finger Tap"), earlier, "the run, not the later detection")
        XCTAssertNil(stats.lastFired("Unused"))
        XCTAssertNil(stats.lastFired("Never seen"))
    }

    func testEveryInputKindHasARailEntry() {
        for category in TriggerCategory.inputCategories {
            XCTAssertFalse(AddTriggerSheet.railDetail(category).isEmpty, "\(category)")
            XCTAssertNotNil(NSImage(systemSymbolName: AddTriggerSheet.railSymbol(category), accessibilityDescription: nil))
        }
    }
}
