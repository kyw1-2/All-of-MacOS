import XCTest
import AOMCore
@testable import AllOfMacOS

@MainActor
final class SetupRouteTests: XCTestCase {
    func testGuideDestinationsMatchActualPageAndPaneNames() throws {
        for route in AOMSetupRoute.allCases {
            if route == .launcherShortcut {
                XCTAssertNil(route.page)
                XCTAssertNil(route.menuPane)
                XCTAssertEqual(route.destination, "Settings › " + SettingsCategory.shortcuts.title)
                continue
            }
            let page = try XCTUnwrap(route.page)
            // 9.15: the page has its first panes as buttons and the others in its Settings menu, by their full names.
            let target = route.menuPane.map { MenuBarSettingsTab.quickPanes.contains($0) ? $0.shortTitle : "Settings › " + $0.title }
                ?? (route == .displays ? SystemToolGroup.display.name : nil)
            XCTAssertEqual(route.destination, [page.title, target].compactMap { $0 }.joined(separator: " › "))
            XCTAssertEqual(route.menuPane != nil, route.page == .menuBar)
        }
        XCTAssertTrue(MenuBarSettingsTab.quickPanes.contains(.stats))
        XCTAssertEqual(AOMSetupRoute.stats.menuPane, .stats)
        XCTAssertEqual(AOMSetupRoute.panel.menuPane, .aomMenu)
    }

    func testLauncherChordsAndNamesLeadToShortcutSettingsOnly() {
        for query in ["⌘Space", "⌘ Spacebar", "cmd+space", "command-space", "커맨드 스페이스", "커맨드 스페이스바"] {
            XCTAssertEqual(SettingsSearch.literalShortcutID(query), "launcherShortcut", query)
            XCTAssertEqual(AOMSetupRoute.matching(query), [.launcherShortcut], query)
        }
        for query in SettingsSearch.launcherNames {
            XCTAssertEqual(AOMSetupRoute.matching(query).first, .launcherShortcut, query)
        }
        XCTAssertEqual(AOMSetupRoute.matching("메뉴바 단축키"), [.hotkeys])
        XCTAssertFalse(AOMSetupRoute.matching("ctrl+opt+n").contains(.launcherShortcut))
    }

    func testReadoutChoicesTravelWithPreferencesButSamplesStayLocal() {
        for key in [AOMMenuBarStatus.pinnedKey, AOMMenuBarStatus.previousKey, AOMMenuBarStatus.showsLiveKey,
                    MenuBarWeather.combinedKey] {
            XCTAssertTrue(PresetManager.isBackedUpSetting(key), key)
        }
        XCTAssertFalse(PresetManager.isBackedUpSetting(SensorHistory.snapshotKey))
    }

    func testTheLastToolRequestIsConsumedOnce() {
        let requests = AOMToolsDestination()
        requests.request(.displays)
        requests.request(.systemTools)
        requests.request(.panel)
        XCTAssertEqual(requests.take(), .init(route: .systemTools))
        XCTAssertNil(requests.take())
        requests.request(.displays)
        XCTAssertEqual(requests.take(), .init(route: .displays))
        XCTAssertNil(requests.take())
        // 9.4.1: the sensor in the menu bar opens what it is about.
        requests.request(.systemTools, part: SensorMenuMetric.fan.part)
        XCTAssertEqual(requests.take(), .init(route: .systemTools, part: .heat))
        XCTAssertEqual(SensorMenuMetric.charging.part, .battery)
    }
}
