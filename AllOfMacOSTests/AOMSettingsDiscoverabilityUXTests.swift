import XCTest
import SwiftUI
@testable import AOMCore
@testable import AllOfMacOS

/// Pure source tests for the new Settings task hierarchy; no account/key,
/// authentication, external process, or live preference is changed.
@MainActor
final class AOMSettingsDiscoverabilityUXTests: XCTestCase {
    func testEveryExistingAIDeepLinkSelectsTheCorrectTask() {
        XCTAssertEqual(AOMSettingsLink.agentLimits, "ai#agentLimits")
        XCTAssertEqual(AOMSettingsLink.agentAccounts, "ai#agentLimitsNow")
        XCTAssertEqual(AOMAISettingsArea.destination(for: "agentLimits"), .agents)
        XCTAssertEqual(AOMAISettingsArea.destination(for: "agentLimitsNow"), .agents)
        XCTAssertEqual(AOMAISettingsArea.destination(for: "ai-agents"), .agents)
        XCTAssertEqual(AOMAISettingsArea.destination(for: "terminalCommand"), .askAI)
        XCTAssertEqual(AOMAISettingsArea.destination(for: "ai-provider-import"), .askAI)
        for section in AOMAISettingsSection.allCases where section != .agents {
            XCTAssertEqual(AOMAISettingsArea.destination(for: section.rawValue), .askAI)
        }
        for row in SettingsSearchReveal.aiHelperRows {
            XCTAssertNotNil(AOMAISettingsArea.destination(for: row), row)
            XCTAssertEqual(SettingsSearchReveal.target(category: .ai, rowID: row, sheetOpen: false)?.rowID, row)
        }
        XCTAssertNil(AOMAISettingsArea.destination(for: "unknown"))
        XCTAssertNil(AOMAISettingsArea.destination(for: nil))
    }

    func testSearchPrefersManageAccountsInsteadOfProviderSetup() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let index = SettingsSearch.Index(items)
        for query in ["manage accounts", "manage codex accounts", "switch codex account",
                      "코덱스 계정 변경", "계정 전환"] {
            let result = index.sections(query: query, category: .general).flatMap(\.items)
            XCTAssertEqual(result.first?.id, "agentLimitsNow", query)
            XCTAssertEqual(result.first?.title, "Manage Accounts", query)
        }
        for query in ["Agent usage", "코덱스 사용량", "usage limits"] {
            XCTAssertEqual(index.sections(query: query, category: .general).flatMap(\.items).first?.id,
                           "agentLimits", query)
        }
        XCTAssertEqual(index.sections(query: "import from shell", category: .general).flatMap(\.items).first?.id, "ai-provider-import")
        // Account controls are not live nested controls in a search result.
        XCTAssertTrue(AOMAISettingsArea.showsSearchDestination("agentLimitsNow"))
        XCTAssertTrue(AOMAISettingsArea.showsSearchDestination("agentLimitsClaudeApp"))
        XCTAssertFalse(AOMAISettingsArea.showsSearchDestination("agentLimits"))
    }

    func testFreshReadingHasARealFractionWhileExpiredOrStaleIsNotZero() {
        let now = Date(timeIntervalSince1970: 100_000)
        let fresh = AgentLimit(agent: .codex, minutes: 300, used: 72, resets: now.addingTimeInterval(3_600),
                               seen: now.addingTimeInterval(-20))
        let current = AgentSettingsReading(fresh, now: now)
        XCTAssertEqual(current.fraction, 0.72)
        XCTAssertTrue(current.status.contains("72%"))
        XCTAssertFalse(current.warns)

        let expired = AgentLimit(agent: .codex, minutes: 300, used: 95, resets: now.addingTimeInterval(-60),
                                 seen: now.addingTimeInterval(-1_000))
        let previous = AgentSettingsReading(expired, now: now)
        XCTAssertNil(previous.fraction)
        XCTAssertTrue(previous.status.contains("Last read 95%"))
        XCTAssertFalse(previous.warns)

        let stale = AgentLimit(agent: .codex, minutes: 10_080, used: 60, resets: now.addingTimeInterval(3_600),
                               seen: now.addingTimeInterval(-6 * 3_600))
        XCTAssertNil(AgentSettingsReading(stale, now: now).fraction)
        XCTAssertTrue(AgentSettingsReading(stale, now: now).status.hasPrefix("Last read:"))

        let invalid = AgentLimit(agent: .codex, minutes: 300, used: .nan, resets: nil, seen: now)
        XCTAssertNil(AgentSettingsReading(invalid, now: now).fraction)
        XCTAssertEqual(AgentSettingsReading(invalid, now: now).status, "Usage unavailable")
    }

    func testAccountScopesSeparateCurrentCodexFromSavedAndHarness() {
        XCTAssertNotEqual(AgentSettingsScope.primary(.codex), AgentSettingsScope.saved(.codex))
        XCTAssertTrue(AgentSettingsScope.saved(.codex).contains("not in use"))
        XCTAssertTrue(AgentSettingsScope.primary(.harness).contains("separate"))
    }

    func testDataAndAccountLabelsDoNotChangeCategoryRawKeysOrActions() {
        XCTAssertEqual(SettingsCategory.ai.rawValue, "ai")
        XCTAssertEqual(SettingsCategory.data.rawValue, "data")
        XCTAssertEqual(SettingsCategory.general.title, "General")
        XCTAssertEqual(SettingsPaneGroup.essentials.categories.first, .general)
        XCTAssertTrue(SettingsPaneGroup.essentials.categories.contains(.ai))
        let dataRows = SettingsCatalog.items(sheet: .constant(nil)).filter { $0.category == .data }
        XCTAssertEqual(Set(dataRows.map(\.id)), ["backups", "tutorial", "reset"])
        XCTAssertNotEqual(dataRows.first(where: { $0.id == "reset" })?.group,
                          dataRows.first(where: { $0.id == "backups" })?.group)
    }
}
