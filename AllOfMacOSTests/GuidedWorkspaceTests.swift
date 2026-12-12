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

    func testGuideChoosesTheFirstSupportedPreferredLanguage() {
        XCTAssertEqual(SetupGuideLanguage.preferred(["ko-KR", "en-US"]), .korean)
        XCTAssertEqual(SetupGuideLanguage.preferred(["en-GB", "ko"]), .english)
        XCTAssertEqual(SetupGuideLanguage.preferred(["ja-JP", "ko"]), .korean)
        XCTAssertEqual(SetupGuideLanguage.preferred(["fr-FR"]), .english)
        XCTAssertEqual(SetupGuideLanguage.preferred([]), .english)
    }

    func testBothLanguagesSearchTheSameTasksAndKeepControlNames() {
        for route in AOMSetupRoute.allCases {
            let english = route.guideCopy(in: .english)
            let korean = route.guideCopy(in: .korean)
            XCTAssertEqual(english.goal, route.goal)
            XCTAssertEqual(english.nextStep, route.nextStep)
            XCTAssertNotEqual(korean.goal, english.goal)
            XCTAssertNotEqual(korean.nextStep, english.nextStep)
            XCTAssertEqual(AOMSetupRoute.matching(korean.goal).first, route)
            XCTAssertTrue(AOMSetupRoute.matching(korean.nextStep).contains(route))
        }
        for language in [SetupGuideLanguage.english, .korean] {
            let layout = AOMSetupRoute.layout.guideCopy(in: language)
            XCTAssertTrue(layout.nextStep.contains("Turn On"))
            XCTAssertTrue(layout.nextStep.contains("Accessibility"))
            let bar = AOMSetupRoute.textActions.guideCopy(in: language)
            for control in ["Selection Bar", "Text Actions", "Show the Bar When"] {
                XCTAssertTrue(bar.nextStep.contains(control))
            }
        }
        XCTAssertEqual(AOMSetupRoute.matching("아이콘").first, .layout)
        XCTAssertEqual(AOMSetupRoute.matching("메뉴 막대").first, .stats)
        XCTAssertEqual(AOMSetupRoute.matching("손쉬운 사용"), [.layout])
        XCTAssertEqual(AOMSetupRoute.matching("키 조합"), [.hotkeys])
    }

    func testOnlyAnEmptySearchShowsAllTasks() {
        XCTAssertEqual(AOMSetupRoute.matching(""), AOMSetupRoute.allCases)
        XCTAssertEqual(AOMSetupRoute.matching(" \t\n"), AOMSetupRoute.allCases)
        XCTAssertTrue(AOMSetupRoute.matching("?").isEmpty)
        XCTAssertTrue(AOMSetupRoute.matching(" + / … ").isEmpty)
        XCTAssertEqual(AOMSetupRoute.matching("CPU?").first, .stats)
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
