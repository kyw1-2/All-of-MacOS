import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.28: the main window keeps one lead and limits what it shows beside it.
@MainActor
final class AOM928CalmMainTests: XCTestCase {
    func testTodayCapsSecondaryLists() {
        XCTAssertEqual(AOMTodayNext<EmptyView, EmptyView, EmptyView>.limit, 3)
        XCTAssertEqual(AOMMadeRow.limit, 4)
        XCTAssertEqual(AOMTodayWorkCard.limit, 3)
    }

    func testDeepSeekHarnessUsageIsNotAnAgent() {
        XCTAssertEqual(CodingAgent.allCases, [.claude, .codex, .antigravity])
        XCTAssertNil(CodingAgent(rawValue: "harness"))
        XCTAssertFalse(AOMAgentUsage.sample(Date()).contains { $0.agent.rawValue == "harness" })
    }
}
