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
            let target = route.menuPane?.shortTitle ?? (route == .displays ? SystemToolGroup.display.name : nil)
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
            XCTAssertLessThan(AOMMenuBarPanelSearch.setupRank(.launcherShortcut, query: query), 0)
        }
        for query in SettingsSearch.launcherNames {
            XCTAssertEqual(AOMSetupRoute.matching(query).first, .launcherShortcut, query)
        }
        XCTAssertEqual(AOMSetupRoute.matching("메뉴바 단축키"), [.hotkeys])
        XCTAssertFalse(AOMSetupRoute.matching("ctrl+opt+n").contains(.launcherShortcut))
    }

    func testAnExactDestinationComesBeforeAnAction() {
        let rank = AOMMenuBarPanelSearch.setupRank(.automation, query: "automation")
        XCTAssertLessThan(rank, AOMMenuBarPanelSearch.score("Pause Automation", query: "automation") ?? 0)
        XCTAssertLessThan(rank, AOMMenuBarPanelSearch.score("Automation", query: "automation") ?? 0)
    }

    func testReadoutChoicesTravelWithPreferencesButSamplesStayLocal() {
        for key in [AOMMenuBarStatus.pinnedKey, AOMMenuBarStatus.previousKey, AOMMenuBarStatus.showsLiveKey,
                    MenuBarWeather.combinedKey, "AOMSetupGuideLanguage"] {
            XCTAssertTrue(PresetManager.isBackedUpSetting(key), key)
        }
        XCTAssertFalse(PresetManager.isBackedUpSetting(SensorHistory.snapshotKey))
    }

    func testTheLastToolRequestIsConsumedOnce() {
        let requests = AOMToolsDestination()
        requests.request(.displays)
        requests.request(.systemTools)
        requests.request(.panel)
        XCTAssertEqual(requests.take(), .systemTools)
        XCTAssertNil(requests.take())
        requests.request(.displays)
        XCTAssertEqual(requests.take(), .displays)
        XCTAssertNil(requests.take())
    }
}
