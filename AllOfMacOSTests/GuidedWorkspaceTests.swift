import XCTest
@testable import AllOfMacOS

@MainActor
final class GuidedWorkspaceTests: XCTestCase {
    func testMenuBarGoalsComeFirstAndEveryRouteCanBeFoundByName() {
        let routes = AOMSetupRoute.matching("  ")
        XCTAssertEqual(Array(routes.prefix(3)), [.stats, .panel, .layout])
        XCTAssertEqual(routes, AOMSetupRoute.allCases)
        XCTAssertEqual(Set(routes.map(\.destination)).count, routes.count)
        for route in routes {
            XCTAssertFalse(route.nextStep.isEmpty)
            XCTAssertFalse(route.symbol.isEmpty)
            XCTAssertTrue(AOMSetupRoute.matching(route.destination).contains(route))
            XCTAssertTrue(AOMSetupRoute.matching(route.goal).contains(route))
        }
    }

    func testMonitoringSearchUnderstandsCommonNamesAndMixedScripts() {
        for query in ["iStat Menus", "ISTATMENUS", "아이 스탯", "메뉴 막대 CPU", "메뉴바 메모리",
                      "시스템 모니터", "속도", "network speed", "ram usage", "CPU + memory"] {
            XCTAssertEqual(AOMSetupRoute.matching(query).first, .stats, query)
        }
        XCTAssertEqual(AOMSetupRoute.matching("메뉴바 아이콘 숨기기"), [.layout])
        XCTAssertEqual(AOMSetupRoute.matching("패널 편집"), [.panel])
        XCTAssertEqual(AOMSetupRoute.matching("메뉴바 단축키"), [.hotkeys])
        XCTAssertEqual(AOMSetupRoute.matching("화면 밝기"), [.displays])
        XCTAssertTrue(AOMSetupRoute.matching("CPU no-such-tool").isEmpty)
    }
}
