import AOMCore
import AppKit
@testable import AllOfMacOS
import XCTest

@MainActor
final class AOMWorkspaceDiscoverabilityUXTests: XCTestCase {
    func testTwoWorkspaceDestinationsKeepTheExistingPreference() {
        XCTAssertEqual(AOMWorkspaceDestination.key, "AOMWorkspaceShowsNow")
        XCTAssertEqual(AOMWorkspaceDestination(showingToday: true), .today)
        XCTAssertEqual(AOMWorkspaceDestination(showingToday: false), .allTools)
        XCTAssertEqual(AOMWorkspaceDestination.allCases.map(\.title), ["Today", "All Tools"])
        for destination in AOMWorkspaceDestination.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: destination.symbol, accessibilityDescription: nil))
        }
    }

    func testAnExplicitWorkspaceModeInvalidatesAQueuedOldListSelection() throws {
        let navigation = AOMNavigation(history: AOMNavigationHistory(), persistsLastPage: false)
        let pending = AOMSidebarSelection()
        let old = try XCTUnwrap(pending.request(.files, from: .home, in: navigation))
        pending.invalidate()
        old()
        XCTAssertEqual(navigation.selected, .home)
    }

    func testGroupScopeStaysHonestAndKeyboardSubmitRequiresExactlyOneNavigation() {
        XCTAssertTrue(AOMDirectoryScope.all.searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.group(.make).searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.utilities.searchesSettings)
        XCTAssertFalse(AOMDirectoryScope.setup.searchesSettings)
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 1, utilities: 1, topics: 0, settings: 0), .page)
        XCTAssertNil(AOMDirectoryReturn.target(pages: 2, utilities: 0, topics: 0, settings: 0))
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 0, utilities: 1, topics: 0, settings: 0), .utility)
        XCTAssertNil(AOMDirectoryReturn.target(pages: 0, utilities: 1, topics: 0, settings: 0, utilityStarts: true))
        XCTAssertEqual(AOMDirectoryReturn.target(pages: 0, utilities: 0, topics: 0, settings: 2), .settings)
        let utilities = AOMUtilityLink.all
        XCTAssertEqual(Set(utilities.map(\.id)).count, utilities.count)
        XCTAssertEqual(utilities.filter(\.startsAtOnce).map(\.id), ["cleaning", "reviewScreenText"])
        XCTAssertEqual(utilities.first { $0.id == "convert" }?.group, .make)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 500), 1)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 1000), 2)
        XCTAssertEqual(AOMDirectoryColumnPolicy.columns(width: 1700), 2)
    }

    func testIntegratedUtilitiesAreSearchableAndContextualActionsDoNotRun() {
        let expected: [String: String] = [
            "클립보드 파일 저장": "clipFile", "파일 비교 이름 충돌": "compareConflict",
            "다운로드 출처": "downloadSource", "공유 사본 준비": "sharePreparation",
            "화면 글자 검토": "reviewScreenText", "디스크 추출 실패": "ejectDiagnostics",
            "단축키 충돌 진단": "explainShortcut", "네트워크 연결 포트": "networkConnections"
        ]
        for (query, id) in expected {
            XCTAssertTrue(AOMUtilityLink.matching(query).contains { $0.id == id }, query)
        }
        XCTAssertEqual(AOMUtilityLink.all.count, 26)
        for (id, tab) in [("clipFile", AOMMainTab.clipboard), ("compareConflict", AOMMainTab.files)] {
            guard let item = AOMUtilityLink.all.first(where: { $0.id == id }),
                  case .page(let destination) = item.target else {
                XCTFail("Contextual action must navigate, not execute: \(id)"); continue
            }
            XCTAssertEqual(destination, tab)
        }
        let review = AOMUtilityLink.all.first { $0.id == "reviewScreenText" }
        XCTAssertEqual(review?.startsAtOnce, true)
        XCTAssertNil(AOMDirectoryReturn.target(pages: 0, utilities: 1, topics: 0, settings: 0,
                                               utilityStarts: review?.startsAtOnce == true))
    }

    func testOnlyThePermissionAlreadyShownInTheTopBlockerIsOmittedFromAttention() {
        let missing: [AOMPermission] = [.accessibility, .inputMonitoring, .screenRecording]
        XCTAssertEqual(WorkspaceHeroState.blocked(.accessibility, count: 3).additionalPermissions(missing),
                       [.inputMonitoring, .screenRecording])
        XCTAssertEqual(WorkspaceHeroState.running.additionalPermissions(missing), missing)
    }

    func testCriticalAttentionCannotBeHiddenByRoutineDisclosure() {
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 7, expanded: false), 7)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 2, expanded: false), 4)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 9, critical: 7, expanded: true), 9)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 1, critical: 2, expanded: false), 1)
        XCTAssertEqual(AOMTodayAttentionPolicy.visibleCount(total: 0, critical: 0, expanded: false), 0)
    }
}
