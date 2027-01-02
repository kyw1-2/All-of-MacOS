import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.28: the main window keeps one lead and limits what it shows beside it.
@MainActor
final class AOM928CalmMainTests: XCTestCase {
    func testTodayCapsSecondaryLists() {
        XCTAssertEqual(AOMTodayNext<EmptyView>.limit, 3)
        XCTAssertEqual(AOMMadeRow.limit, 4)
        XCTAssertEqual(AOMTodayWorkCard.limit, 3)
    }

    func testDeepSeekHarnessUsageIsNotAnAgent() {
        XCTAssertEqual(CodingAgent.allCases, [.claude, .codex, .antigravity])
        XCTAssertNil(CodingAgent(rawValue: "harness"))
        XCTAssertFalse(AOMAgentUsage.sample(Date()).contains { $0.agent.rawValue == "harness" })
    }

    func testAbnormalReadingsLeadSystemTools() {
        let parts: [AOMMacPart] = [.cpu, .memory, .disk, .battery, .heat, .network, .display]
        XCTAssertEqual(SystemHealthCard.leading(parts) { _ in false }, [.cpu, .memory, .disk, .battery])
        XCTAssertEqual(SystemHealthCard.leading(parts) { $0 == .heat }, [.heat, .cpu, .memory, .disk])
    }

    func testEveryToggleStaysOnTheOverviewWithTheFrequentOnesFirst() {
        let toggles = SystemToolCatalog.available.filter { $0.group == .toggles && $0.groupedInto == nil }
        let shown = SystemToolsView.frequentFirst(toggles)
        XCTAssertEqual(Set(shown.map(\.id)), Set(toggles.map(\.id)))
        XCTAssertEqual(shown.count, toggles.count)
        XCTAssertEqual(shown.first?.id, .darkMode)
    }

    func testDiskSpeaksInTheSidebarOnlyWhenItRunsShort() {
        XCTAssertFalse(AOMSidebarDisk.runsShort(free: 96_000_000_000, total: 500_000_000_000))
        XCTAssertTrue(AOMSidebarDisk.runsShort(free: 40_000_000_000, total: 500_000_000_000))
        XCTAssertTrue(AOMSidebarDisk.runsShort(free: 14_000_000_000, total: 128_000_000_000))
        XCTAssertFalse(AOMSidebarDisk.runsShort(free: 0, total: 0))
    }
}
