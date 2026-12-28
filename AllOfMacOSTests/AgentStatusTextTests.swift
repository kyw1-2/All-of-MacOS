import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AgentStatusTextTests: XCTestCase {
    private func readings(_ now: Date) -> [AgentLimit] {
        CodingAgent.allCases.flatMap { agent in
            [300, 10080].map { minutes in
                AgentLimit(agent: agent, minutes: minutes, used: 62, resets: now.addingTimeInterval(Double(minutes) * 60), seen: now)
            }
        }
    }

    func testEachTimeBoundaryAndInputChange() {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86390)
        var limits = readings(now)
        limits[0].resets = now.addingTimeInterval(15)
        var cache = AgentLimitsMonitor.StatusText()
        let present = Set(CodingAgent.allCases)
        for offset in [0, 2, 9, 10, 14, 15, 16, 12, 600, 601, 1000, 20000, 400000] {
            let instant = now.addingTimeInterval(Double(offset))
            let before = AOMAgentUsage.cells(limits, troubles: [:], present: present, now: instant)
            XCTAssertEqual(cache.help(limits, troubles: [:], present: present, steps: [:], asking: [], now: instant),
                           before.map(\.help).joined(separator: "\n\n"))
        }
        for i in 0..<4 {
            limits[1].used += 1
            let subset = Array(limits.prefix(2))
            let steps: [CodingAgent: AgentSetUp.Step] = i == 2 ? [.antigravity: .getting(0.3)] : [:]
            let asking: Set<CodingAgent> = i == 1 ? [.claude] : []
            let problems: [CodingAgent: AgentTrouble] = i == 3 ? [.claude: .silent] : [:]
            let before = AOMAgentUsage.cells(subset, troubles: problems, present: present, steps: steps, asking: asking, now: now)
            XCTAssertEqual(cache.help(subset, troubles: problems, present: present, steps: steps, asking: asking, now: now),
                           before.map(\.help).joined(separator: "\n\n"))
        }
    }

    func testHelpBesideLiveReading() {
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval(300)
        let limits = readings(now)
        let present = Set(CodingAgent.allCases)
        let times = (0..<30).map { now.addingTimeInterval(Double($0) * 2) }
        Speed99.compare("agent-help-30-ticks", before: {
            times.map { AOMAgentUsage.cells(limits, troubles: [:], present: present, now: $0).map(\.help).joined(separator: "\n\n") }
        }, after: {
            var cache = AgentLimitsMonitor.StatusText()
            return times.map { cache.help(limits, troubles: [:], present: present, steps: [:], asking: [], now: $0) }
        })
    }
}
