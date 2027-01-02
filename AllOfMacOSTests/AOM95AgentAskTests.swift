import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5: the agents are asked for their limits, and shown as rings.
final class AOM95AgentAskTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:] }
    private func methods(_ lines: [Data]) -> [String] { lines.compactMap { object(String(decoding: $0, as: UTF8.self))["method"] as? String } }

    // MARK: Codex

    /// A round nobody worked in is told as well: 0 %, not nothing.
    func testCodexTellsARoundThatHasNotBegun() {
        var talk = CodexTalk(now: now)
        XCTAssertEqual(methods(talk.opening), ["initialize"])
        XCTAssertEqual(methods(talk.hear(object(#"{"id":0,"result":{}}"#))), ["initialized", "account/rateLimits/read"])
        XCTAssertTrue(talk.hear(object(#"{"method":"account/updated","params":{}}"#)).isEmpty)
        XCTAssertNil(talk.answer)
        _ = talk.hear(object(#"{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1800018000},"secondary":{"usedPercent":35,"windowDurationMins":10080,"resetsAt":1800525530}}}}"#))
        guard case .limits(let limits)? = talk.answer else { return XCTFail("\(String(describing: talk.answer))") }
        XCTAssertEqual(limits.map { "\($0.short) \($0.percent)" }, ["5h 0", "7d 35"])
    }

    func testCodexOnAFreePlanHasOneMonth() {
        let limits = CodexTalk.limits(object(#"{"rateLimits":null,"rateLimitsByLimitId":{"other":{"primary":{"usedPercent":99,"windowDurationMins":300}},"codex":{"primary":{"usedPercent":35,"windowDurationMins":43200,"resetsAt":1800525530},"secondary":null}}}"#), at: now)
        XCTAssertEqual(limits.map(\.name), ["monthly limit"])
        XCTAssertEqual(limits.map(\.short), ["30d"])
    }

    func testCodexThatIsNotSignedIn() {
        var talk = CodexTalk(now: now)
        _ = talk.hear(object(#"{"id":0,"result":{}}"#))
        _ = talk.hear(object(#"{"id":1,"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}"#))
        XCTAssertEqual(talk.answer, .trouble(.signedOut))
    }

    // MARK: Claude Code

    func testClaudeTellsItsRows() {
        var talk = ClaudeTalk(now: now)
        XCTAssertEqual(object(String(decoding: talk.opening[0], as: UTF8.self))["type"] as? String, "control_request")
        XCTAssertTrue(talk.hear(object(#"{"type":"system","subtype":"init"}"#)).isEmpty)
        XCTAssertNil(talk.answer)
        _ = talk.hear(object(#"{"type":"control_response","response":{"subtype":"success","request_id":"aom-usage","response":{"subscription_type":"max","rate_limits":{"limits":[{"kind":"session","percent":3,"resets_at":"2027-01-15T19:19:59.661431+00:00"},{"kind":"weekly_all","percent":86,"percent_precise":86.4,"resets_at":null},{"kind":"weekly_scoped","percent":2,"scope":{"model":{"display_name":"Fable"}}},{"kind":"something_new","percent":50}]}}}}"#))
        guard case .limits(let limits)? = talk.answer else { return XCTFail("\(String(describing: talk.answer))") }
        XCTAssertEqual(limits.map(\.id), ["claude.300", "claude.10080", "claude.Fable.10080"])
        XCTAssertEqual(limits[1].used, 86.4)
        XCTAssertNotNil(limits[0].resets)
        XCTAssertEqual(ClaudeTalk.limits(object(#"{"five_hour":{"utilization":85,"resets_at":null},"seven_day":{"utilization":null}}"#), at: now).map(\.percent), [85])
    }

    /// The sign-in of the desktop app isn't the one of the command.
    func testClaudeWithoutAPlan() {
        var talk = ClaudeTalk(now: now)
        _ = talk.hear(object(#"{"type":"control_response","response":{"subtype":"success","request_id":"aom-usage","response":{"subscription_type":null,"rate_limits_available":false,"rate_limits":null}}}"#))
        XCTAssertEqual(talk.answer, .trouble(.signedOut))
        XCTAssertFalse(ClaudeTalk.arguments.contains("--dangerously-skip-permissions"))
        XCTAssertTrue(ClaudeTalk.arguments.contains("--no-session-persistence"))
    }

    // MARK: Antigravity

    private func usage(_ buckets: String, group: String = "Gemini Models") -> Data {
        Data(#"{"conversation_id":"","status":"SUCCESS","response":"","command":{"name":"usage","data":{"groups":[{"name":"\#(group)","buckets":[\#(buckets)]}]}}}"#.utf8)
    }

    /// 9.5.2: `agy usage --json`, as 1.6.4 answers. Its words name the times in
    /// the Mac's own zone, which AOM took for none.
    func testAntigravityTellsItsUsage() {
        let answer = AntigravityUsage.answer(usage(#"{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.28208640217781067,"reset_time":"2027-01-01T09:26:55Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1},{"id":"x","window":"daily"},{"id":"y","window":"monthly","remaining_fraction":0.5,"disabled":true}"#), error: "", at: now)
        guard case .limits(let limits)? = answer else { return XCTFail("\(String(describing: answer))") }
        XCTAssertEqual(limits.map { "\($0.group ?? "") \($0.short) \($0.percent)" }, ["Gemini 7d 71", "Gemini 5h 0"])
        XCTAssertEqual(limits[0].resets, ISO8601DateFormatter().date(from: "2027-01-01T09:26:55Z"))
        XCTAssertNil(limits[1].resets, "a round that hasn't begun")
        XCTAssertEqual(AntigravityUsage.answer(usage(#"{"name":"Five Hour Limit Remaining","remaining_fraction":0.25}"#, group: "Claude and GPT models"), error: "", at: now),
                       .limits([AgentLimit(agent: .antigravity, minutes: 300, used: 75, resets: nil, seen: now, group: "Claude and GPT")]))
    }

    func testAnAntigravityThatTellsNothing() {
        func answer(_ error: String) -> AgentAnswer? { AntigravityUsage.answer(Data(), error: error, at: now) }
        XCTAssertEqual(answer("Error: no quota summary is available for this account"), .trouble(.none), "signed in through Google Cloud")
        XCTAssertEqual(answer("Error: unknown flag: --json"), .trouble(.old))
        XCTAssertEqual(answer("Error: not signed in. Run agy login"), .trouble(.signedOut))
        XCTAssertNil(answer("something else"), "then it is asked whether it is signed in")
        XCTAssertEqual(AntigravityUsage.answer(usage(""), error: "", at: now), .trouble(.none))
    }

    // MARK: Holding one

    private func hold(_ script: String, timeout: TimeInterval = 10) -> AgentAnswer {
        AgentAsk.hold(CodexTalk(now: now), with: "/bin/sh", ["-c", script], environment: [:], folder: FileManager.default.temporaryDirectory, timeout: timeout)
    }

    func testAConversationIsHeldAndEnds() {
        let answers = #"read a; echo '{"id":0,"result":{}}'; read b; read c; echo 'no json'; echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":7,"windowDurationMins":300}}}}'; cat > /dev/null"#
        XCTAssertEqual(hold(answers), .limits([AgentLimit(agent: .codex, minutes: 300, used: 7, resets: nil, seen: now)]))
        XCTAssertEqual(hold("exit 1"), .trouble(.silent), "it ended without a word")
        let begun = Date()
        XCTAssertEqual(hold("exec sleep 60", timeout: 0.5), .trouble(.silent))
        XCTAssertLessThan(Date().timeIntervalSince(begun), 10)
        XCTAssertEqual(AgentAsk.hold(CodexTalk(), with: "/nowhere/codex", [], environment: [:], folder: FileManager.default.temporaryDirectory), .trouble(.missing))
    }

    // MARK: What is kept and shown

    private func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double, resets: TimeInterval? = 6000, group: String? = nil) -> AgentLimit {
        AgentLimit(agent: agent, minutes: minutes, used: used, resets: resets.map { now.addingTimeInterval($0) }, seen: now, group: group)
    }

    /// A plan that ended left its five hours and its week behind.
    func testAnAnswerReplacesWhatTheAgentHadBefore() {
        let known = [limit(.claude, 300, 5), limit(.codex, 300, 15, resets: -10), limit(.codex, 10_080, 66)]
        let next = AgentLimits.answered(known, by: .codex, [limit(.codex, 43_200, 35)])
        XCTAssertEqual(next.map(\.id), ["claude.300", "codex.43200"])
    }

    /// 9.5.1: one line, a ring for each agent and its percentages beside it.
    func testOneCellForEachAgent() {
        let cells = AOMAgentUsage.cells([limit(.codex, 300, 0), limit(.codex, 10_080, 35, resets: -5), limit(.antigravity, 300, 92, group: "Gemini"),
                                         limit(.antigravity, 300, 100, group: "Claude and GPT"), limit(.antigravity, 10_080, 41, group: "Gemini")],
                                        troubles: [.claude: .signedOut], present: [.claude, .codex, .antigravity], now: now)
        XCTAssertEqual(cells.map(\.agent), [.claude, .codex, .antigravity])
        XCTAssertEqual(cells.map(\.word), ["Sign In", nil, nil])
        XCTAssertEqual(cells.map(\.canSetUp), [true, false, false])
        XCTAssertEqual(cells.map(\.percent), [nil, 0, 100], "the ring is the menu bar's")
        XCTAssertEqual(cells[0].help, "Claude Code\nSign in to see its limits")
        XCTAssertEqual(cells[1].lines.map(\.title), ["5h", "7d"])
        XCTAssertEqual(cells[1].lines.map(\.percent), [0, nil], "a round that ended says nothing of the next")
        XCTAssertEqual(cells[1].lines.map(\.isLead), [true, false])
        XCTAssertEqual(cells[2].lines.map(\.percent), [100, 41], "the fullest of its models")
        XCTAssertEqual(cells[2].lines.map(\.isTight), [true, false])
        XCTAssertTrue(cells[2].help.contains("Gemini 5-hour limit: 92% used"), cells[2].help)
        XCTAssertTrue(cells[2].help.contains("Claude and GPT 5-hour limit: Limit reached"), cells[2].help)
        XCTAssertEqual(Set(CodingAgent.allCases.map(\.tint)).count, CodingAgent.allCases.count)
    }

    func testAnAgentThatIsNotHereHasNoCell() {
        XCTAssertTrue(AOMAgentUsage.cells([], troubles: [.antigravity: .missing], present: [], now: now).isEmpty)
        let cells = AOMAgentUsage.cells([], troubles: [.antigravity: .missing], present: [.antigravity], now: now)
        XCTAssertEqual(cells.map(\.word), ["Set Up"])
        XCTAssertEqual(cells.map(\.help), ["Antigravity\nFor a direct reading, connect Google’s agy command"])
        XCTAssertEqual(AgentSetUp.actionTitle(.missing, of: .antigravity), "Install agy…")
        let local = AOMAgentUsage.cells([limit(.antigravity, 10_080, 0)], troubles: [.antigravity: .missing],
                                        present: [.antigravity], now: now)
        XCTAssertEqual(local.map(\.canSetUp), [false])
        XCTAssertEqual(local.first?.percentage(for: 10_080), "0%")
        XCTAssertFalse(local.first?.help.contains("agy") ?? true)
        XCTAssertEqual(AOMAgentUsage.cells([], troubles: [:], present: [.codex], now: now).map(\.word), ["Not read"])
    }

    func testTheOwnerOfALimit() {
        XCTAssertEqual(limit(.antigravity, 300, 1, group: "Gemini").owner, "Antigravity Gemini")
        XCTAssertEqual(limit(.codex, 300, 1).owner, "Codex")
        XCTAssertTrue(AgentLimitsMonitor.commands(of: .antigravity, home: "/h").contains("/h/.local/bin/agy"))
    }
}
