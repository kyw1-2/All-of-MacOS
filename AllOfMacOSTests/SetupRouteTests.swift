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
