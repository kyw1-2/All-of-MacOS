import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class GuidedSettingsTests: XCTestCase {
    func testMenuBarKeepsOneHomeForEachExistingControl() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        XCTAssertEqual(SettingsCategory(rawValue: "menuBar"), .menuBar)
        XCTAssertEqual(items.first { $0.category == .menuBar }?.id, "showMenuBarIcon")
        for id in ["showMenuBarIcon", "sensors", "panelCalendar"] {
            XCTAssertEqual(items.filter { $0.id == id }.map(\.category), [.menuBar], id)
        }
    }

    func testStatsSearchIncludesNamesOfToolsAndReadings() {
        let items = SettingsCatalog.menuBarItems()
        for query in ["Show CPU and RAM", "CPU + memory", "CPU/RAM", "iStat Menus", "Stats", "network speed", "memory usage",
                      "메뉴바에 CPU 표시", "CPU와 메모리 상시 표시", "메뉴 막대 메모리 사용량", "네트워크 속도", "cpu\tRAM"] {
            XCTAssertEqual(items.filter { $0.matchesSettingsQuery(query) }.map(\.id), ["showMenuBarIcon"], query)
        }
        XCTAssertTrue(SettingsCategory.menuBar.matchesDiscovery("istat cpu"))
        XCTAssertTrue(SettingsCategory.menuBar.matchesDiscovery("메뉴바 네트워크"))
    }

    func testMenuBarTasksGoToDistinctEditors() {
        let items = SettingsCatalog.menuBarItems()
        let intents = ["hide icons": "menuBarLayout", "아이콘 순서": "menuBarLayout", "메뉴바 아이콘 숨기기": "menuBarLayout",
                       "customize panel": "menuBarPanel", "패널 편집": "menuBarPanel",
                       "weather city": "menuBarWeather", "날씨": "menuBarWeather",
                       "menu bar hotkeys": "menuBarHotkeys", "메뉴바 단축키": "menuBarHotkeys"]
        for (query, id) in intents {
            XCTAssertEqual(items.filter { $0.matchesSettingsQuery(query) }.map(\.id), [id], query)
        }
    }

    func testSuggestionsAndTaskPhrasesLeadToSettings() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        for query in SettingsSearch.suggestions {
            XCTAssertTrue(items.contains { $0.matchesSettingsQuery(query) }, query)
        }
        let intents = ["where to save screenshots": "captureDetail", "자동 실행": "launchAtLogin",
                       "clipboard history": "clipboardStorage", "화면 기록 권한": "permissions",
                       "split screen": "titleBarSnap", "change dark mode": "appearance"]
        for (query, id) in intents {
            XCTAssertTrue(items.contains { $0.id == id && $0.matchesSettingsQuery(query) }, query)
        }
        XCTAssertFalse(items.contains { $0.matchesSettingsQuery("cpu nonexistent-setting") })
    }
}
