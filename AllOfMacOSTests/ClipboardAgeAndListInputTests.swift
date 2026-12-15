import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

final class ClipboardAgeAndListInputTests: XCTestCase {
    func testListStartsOnlyFromPlainLettersAndDigits() {
        XCTAssertEqual(AOMListTypeToFilter.seed("a", modifiers: []), "a")
        XCTAssertEqual(AOMListTypeToFilter.seed("Å", modifiers: .shift), "Å")
        XCTAssertEqual(AOMListTypeToFilter.seed("e\u{0301}", modifiers: []), "e\u{0301}")
        XCTAssertEqual(AOMListTypeToFilter.seed("1", modifiers: []), "1")
        for text in ["", " ", "\n", "\u{1B}", "\u{F700}", "\u{0301}", "ab", "🔒", "."] {
            XCTAssertNil(AOMListTypeToFilter.seed(text, modifiers: []))
        }
        let reserved: [SwiftUI.EventModifiers] = [.command, .option, .control, [.command, .shift]]
        for mods in reserved { XCTAssertNil(AOMListTypeToFilter.seed("c", modifiers: mods)) }
    }

    func testGroupingNeverRunsForSearchFiltersOrManualPinboards() {
        XCTAssertTrue(ClipboardLibraryAge.usesSections(.oneDay, hasQueryOrFilters: false, hasPinboard: false))
        XCTAssertFalse(ClipboardLibraryAge.usesSections(.ungrouped, hasQueryOrFilters: false, hasPinboard: false))
        XCTAssertFalse(ClipboardLibraryAge.usesSections(.sevenDays, hasQueryOrFilters: true, hasPinboard: false))
        XCTAssertFalse(ClipboardLibraryAge.usesSections(.sevenDays, hasQueryOrFilters: false, hasPinboard: true))
    }

    func testAgeSectionsKeepEveryIdentityAndOrderWithCalendarCutoffs() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // Includes a daylight-saving transition, not fixed 24-hour steps.
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
        let today = calendar.startOfDay(for: now)
        let yesterday = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let aWeekAgo = try XCTUnwrap(calendar.date(byAdding: .day, value: -7, to: today))
        func entry(_ date: Date, pin: Bool = false, created: Date? = nil) -> ClipboardEntry {
            .init(title: "Same visible title", kind: .text, createdAt: created ?? date,
                  lastCopiedAt: date, pinboardIDs: pin ? [UUID()] : [], items: [])
        }
        let pinned = entry(aWeekAgo, pin: true)
        let recent = entry(yesterday)
        let early = entry(aWeekAgo)
        let current = entry(today, created: aWeekAgo)
        let entries = [current, recent, pinned, early]
        let one = ClipboardLibraryAge.oneDay.sectionRange(now: now, calendar: calendar)
        let groups = ClipboardLibraryAge.sections(entries, today: one.today, recentStart: one.recentStart)
        XCTAssertEqual(groups.map(\.id), [.pinned, .today, .archive])
        XCTAssertEqual(groups.flatMap(\.rows).map(\.id), [pinned.id, current.id, recent.id, early.id])
        XCTAssertEqual(groups.flatMap(\.rows).map { entries[$0.offset].id }, groups.flatMap(\.rows).map(\.id))

        let week = ClipboardLibraryAge.sevenDays.sectionRange(now: now, calendar: calendar)
        let shifted = ClipboardLibraryAge.sections(entries, today: week.today, recentStart: week.recentStart)
        XCTAssertEqual(shifted.map(\.id), [.pinned, .today, .recent, .archive])
        XCTAssertEqual(shifted.first { $0.id == .recent }?.rows.map(\.id), [recent.id])
        XCTAssertEqual(shifted.first { $0.id == .archive }?.rows.map(\.id), [early.id])
        XCTAssertEqual(Set(shifted.flatMap(\.rows).map(\.id)), Set(entries.map(\.id)))
    }

    @MainActor
    func testAgeCacheRebuildsWhenTheSameRevisionIsReordered() {
        let now = Date()
        func entry(pin: Bool) -> ClipboardEntry {
            .init(title: "Clip", kind: .text, createdAt: now, lastCopiedAt: now,
                  pinboardIDs: pin ? [UUID()] : [], items: [])
        }
        let pinned = entry(pin: true), plain = entry(pin: false)
        let cache = ClipboardLibraryAgeCache()
        _ = cache.sections([pinned, plain], revision: 7, age: .oneDay, now: now)
        // A promoted suggestion moves rows without a new store revision.
        let reordered = [plain, pinned]
        let sections = cache.sections(reordered, revision: 7, age: .oneDay, now: now)
        XCTAssertEqual(sections.first { $0.id == .pinned }?.rows.map(\.id), [pinned.id])
        XCTAssertTrue(ClipboardLibraryAgeCache.addresses(sections, reordered))
    }

    func testCaptureOverlaySupportsReturnAndKeypadEnterButNotCommandEnter() {
        XCTAssertEqual(QuickAccessPolicy.shortcut(keyCode: 36, command: false), .save)
        XCTAssertEqual(QuickAccessPolicy.shortcut(keyCode: 76, command: false), .save)
        XCTAssertNil(QuickAccessPolicy.shortcut(keyCode: 76, command: true))
    }
}
