import AOMCore
@testable import AllOfMacOS
import XCTest

/// 9.26: Today says what is so before it offers anything.
@MainActor
final class AOM926TodayTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()
    private var now: Date { calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 13, minute: 20))! }
    private let english = Locale(identifier: "en_US")

    private func event(_ title: String, _ from: Double, _ to: Double) -> AOMDayEvent {
        AOMDayEvent(id: title, title: title, start: now.addingTimeInterval(from * 60), end: now.addingTimeInterval(to * 60), place: "Room 204")
    }

    private func lead(_ events: [AOMDayEvent], deadlines: [(id: String, title: String, day: Date)] = [],
                      agents: [(id: String, name: String, detail: String)] = []) -> AOMTodayLead? {
        AOMTodayLead.of(AOMTodayBoard.rows(events: events, deadlines: deadlines, agents: agents, now: now, calendar: calendar),
                        ends: Dictionary(uniqueKeysWithValues: events.map { ("event." + $0.id, $0.end) }), now: now, calendar: calendar, locale: english)
    }

    func testTheLeadIsWhatIsOnThenWhatIsNext() throws {
        let both = try XCTUnwrap(lead([event("Dinner", 300, 360), event("Class", -50, 25)]))
        XCTAssertEqual(both.item.title, "Class")
        XCTAssertEqual(both.when, "25 min left")
        XCTAssertEqual(both.span, "12:30–13:45")
        let next = try XCTUnwrap(lead([event("Dinner", 300, 360), event("Class", -90, -10)]))
        XCTAssertEqual(next.item.title, "Dinner")
        XCTAssertEqual(next.when, "in 5 h")
        XCTAssertEqual(next.span, "18:20–19:20")
    }

    func testWhatWaitsOrIsOverIsNoLead() {
        XCTAssertNil(lead([event("Class", -90, -10)], agents: [(id: "1", name: "Codex", detail: "Needs approval")]))
        XCTAssertNil(lead([]))
    }

    func testADayToComeSaysItsDayAndHowFarOffItIs() throws {
        let day = try XCTUnwrap(calendar.date(byAdding: .day, value: 19, to: now))
        let lead = try XCTUnwrap(lead([], deadlines: [(id: "v", title: "Final video", day: day)]))
        XCTAssertEqual(lead.when, "D-19")
        XCTAssertEqual(lead.span, "Jan 21")
    }

    func testAnAgentSaysWhenItsTighterLimitBeginsAnew() throws {
        func cell(week: Double) throws -> AOMAgentUsage.Cell {
            let limits = [AgentLimit(agent: .codex, minutes: 300, used: 20, resets: now.addingTimeInterval(3_600), seen: now),
                          AgentLimit(agent: .codex, minutes: 10_080, used: week, resets: now.addingTimeInterval(3 * 86_400), seen: now)]
            return try XCTUnwrap(AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now).first)
        }
        let free = try XCTUnwrap(AOMAgentUsage.comesBack(cell(week: 40)))
        XCTAssertTrue(free.words.hasPrefix("5-hour limit resets "), free.words)
        XCTAssertFalse(free.isTight)
        let spent = try XCTUnwrap(AOMAgentUsage.comesBack(cell(week: 100)))
        XCTAssertTrue(spent.words.hasPrefix("Weekly limit resets "), spent.words)
        XCTAssertTrue(spent.isTight)
    }

    /// Who looked something up in All Tools met it under the name Today every day after.
    func testAOMStartsOnToday() throws {
        let suite = "AOM926Today-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: AOMWorkspaceDestination.key)
        AOMWorkspaceDestination.startOnToday(defaults)
        XCTAssertNil(defaults.object(forKey: AOMWorkspaceDestination.key), "nothing kept is Today, which every reader takes as its first value")
    }

    /// The quick actions left the page for the Start menu; none is lost.
    func testEveryQuickActionIsInTheStartMenu() throws {
        let suite = "AOM926Today-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let layout = AOMWorkspaceLayout(defaults: defaults)
        XCTAssertFalse(layout.shows(.quickActions))
        XCTAssertEqual(layout.visibleQuickActions, WorkspaceQuickActionKind.allCases)
    }
}
