import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ShortcutSettingsJourneyTests: XCTestCase {
    private typealias Target = ShortcutSettingsDestination
    private typealias Summary = ShortcutRegistrationSummary

    func testKoreanAndEnglishQueriesLeadToTheActualShortcutControl() throws {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let index = SettingsSearch.Index(items)
        let cases: [(Target, [String])] = [
            (.launcher, ["런처", "런치바", "실행기", "런처 단축키", "Launcher", "cmd+space"]),
            (.quickEntry, ["빠른 입력", "빠른입력", "빠른 메모", "퀵엔트리", "미리 알림 단축키",
                           "Quick Entry", "⌃⌥N", "ctrl+opt+j", "⌥⇧Space"]),
            (.capture, ["캡처 단축키", "스크린샷 단축키", "Capture shortcuts"]),
            (.density, ["런처 행 크기", "런치바 밀도", "Launcher row size"]),
            (.commands, ["런처 개별 명령", "런치바 명령 키", "Launcher command keys"])
        ]
        for (expected, phrases) in cases {
            for phrase in phrases {
                let hits = index.sections(query: phrase, category: .general).flatMap(\.items)
                let hit = try XCTUnwrap(hits.first, phrase)
                XCTAssertEqual(hit.id, expected.rawValue, phrase)
                XCTAssertTrue(hit.navigationOnly, phrase)
                let target = try XCTUnwrap(SettingsSearchReveal.target(category: hit.category, rowID: hit.id, sheetOpen: false))
                XCTAssertEqual(Target.Visit(rowID: target.rowID, token: 9)?.destination, expected)
                XCTAssertNil(SettingsSearchReveal.target(category: hit.category, rowID: hit.id, sheetOpen: true))
            }
        }
        let launcher = index.sections(query: "런처", category: .general).flatMap(\.items)
        XCTAssertTrue(launcher.contains { $0.id == "launcherTheme" }, "keep appearance results too")
        XCTAssertEqual(items.filter { $0.category == .shortcuts }.count, Target.allCases.count)
    }

    func testDashboardLinksPreserveActionsAndFallbacks() throws {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        for id in ["permissions", "ai-model", "ai-records", "launcherShortcut", "quickEntryShortcut"] {
            XCTAssertTrue(try XCTUnwrap(items.first { $0.id == id }).navigationOnly)
        }
        // This is the existing, explicit external Open action, not Show.
        XCTAssertFalse(try XCTUnwrap(items.first { $0.id == "privacySettings" }).navigationOnly)
        XCTAssertNil(SettingsSearchReveal.target(category: .permissions, rowID: "permissions", sheetOpen: false)?.rowID)
        XCTAssertNil(SettingsSearchReveal.target(category: .shortcuts, rowID: "unknown", sheetOpen: false)?.rowID)
        XCTAssertNil(Target.Visit(rowID: "unknown", token: 1))
        XCTAssertNil(Target.Visit(rowID: nil, token: 1))
    }

    func testEscapeGoesBackToTheSelectedHitThenClearsUnlessComposingOrBlocked() {
        typealias Navigation = SettingsSearchNavigation
        XCTAssertEqual(Navigation.escape(searching: false, hasReturn: true, blocked: false), .results)
        let row = Navigation.Selection(query: "단축키", id: Target.quickEntry.rawValue)
        XCTAssertEqual(row.rowID(for: "단축키"), "quickEntryShortcut")
        XCTAssertNil(row.rowID(for: "단축키 변경"))
        XCTAssertEqual(Navigation.escape(searching: true, hasReturn: false, blocked: false), .clear)
        XCTAssertNil(Navigation.escape(searching: false, hasReturn: false, blocked: false))
        XCTAssertNil(Navigation.escape(searching: false, hasReturn: true, blocked: true))
        XCTAssertNil(Navigation.escape(searching: true, hasReturn: false, blocked: true))
    }

    func testLiveRegistrationNotSavedChoiceDrivesStatusAndChangedCount() {
        let missing = Summary.launcher(saved: .commandSpace, registered: nil)
        XCTAssertEqual(missing.label, "Not registered")
        XCTAssertTrue(missing.modified)
        let fallback = Summary.launcher(saved: .commandSpace, registered: .optionSpace)
        XCTAssertEqual(fallback.label, "⌥Space")
        XCTAssertTrue(fallback.status.contains("Using ⌥Space"))
        XCTAssertTrue(fallback.status.contains("Saved: ⌘Space"))
        let normal = Summary.quickEntry(saved: .controlOptionN, registered: .controlOptionN)
        XCTAssertFalse(normal.modified)
        XCTAssertEqual(normal.spokenValue, "Registered: ⌃⌥N")
        XCTAssertEqual(Summary.sectionDetail([missing, normal]), "1 of 2 registered · 1 changed")
        let off = Summary.quickEntry(saved: .off, registered: nil)
        XCTAssertEqual(off.label, "Off")
        XCTAssertTrue(off.spokenValue.contains("Changed from ⌃⌥N"))
        XCTAssertEqual(Summary.sectionDetail([missing, off]), "0 of 2 registered · 2 changed")
    }
}
