import XCTest
import AOMCore
@testable import AllOfMacOS

@MainActor
final class SetupRouteTests: XCTestCase {
    func testGuideDestinationsMatchActualPageAndPaneNames() {
        for route in AOMSetupRoute.allCases {
            let target = route.menuPane?.shortTitle ?? (route == .displays ? SystemToolGroup.display.name : nil)
            XCTAssertEqual(route.destination, [route.page.title, target].compactMap { $0 }.joined(separator: " › "))
            XCTAssertEqual(route.menuPane != nil, route.page == .menuBar)
        }
        XCTAssertTrue(MenuBarSettingsTab.quickPanes.contains(.stats))
        XCTAssertEqual(AOMSetupRoute.stats.menuPane, .stats)
        XCTAssertEqual(AOMSetupRoute.panel.menuPane, .aomMenu)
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
