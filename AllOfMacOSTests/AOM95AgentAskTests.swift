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

    private let usage = "### Session\\n- Context: 0 / 1048576 tokens (0%)\\n- Total tokens: 0\\n\\n### Quota\\n- **Gemini Models**\\n  - Weekly Limit Remaining: 75% (resets 2027-02-01 12:00 UTC)\\n  - Five Hour Limit Remaining: 20% (resets 2027-01-15 12:00 UTC)\\n- **Claude and GPT models**\\n  - Weekly Limit Remaining: 100%\\n  - Five Hour Limit Remaining: disabled"
    private let offer = #"{"method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"plan"},{"name":"usage"}]}}}"#

    func testAntigravityOverACP() {
        for commandsFirst in [false, true] {
            var talk = AntigravityTalk(folder: "/tmp/empty", now: now)
            XCTAssertEqual(methods(talk.opening), ["initialize"])
            XCTAssertEqual(methods(talk.hear(object(#"{"id":0,"result":{"agentInfo":{"name":"Antigravity ACP Server","version":"1.6.4"}}}"#))), ["session/new"])
            let session = #"{"id":1,"result":{"sessionId":"s"}}"#
            XCTAssertTrue(talk.hear(object(commandsFirst ? offer : session)).isEmpty)
            let asked = talk.hear(object(commandsFirst ? session : offer))
            XCTAssertEqual(methods(asked), ["session/prompt"])
            XCTAssertTrue(asked.first.map { String(decoding: $0, as: UTF8.self).contains(#""text":"/usage""#) } ?? false)
            XCTAssertTrue(talk.hear(object(offer)).isEmpty, "asked once")
            let half = usage.index(usage.startIndex, offsetBy: 150)
            for part in [usage[..<half], usage[half...]] {
                _ = talk.hear(object(#"{"method":"session/update","params":{"update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":""# + part + #""}}}}"#))
            }
            XCTAssertNil(talk.answer)
            _ = talk.hear(object(#"{"id":2,"result":{"stopReason":"end_turn"}}"#))
            guard case .limits(let limits)? = talk.answer else { return XCTFail("\(String(describing: talk.answer))") }
            XCTAssertEqual(limits.map { "\($0.group ?? "") \($0.short) \($0.percent)" }, ["Gemini 7d 25", "Gemini 5h 80", "Claude and GPT 7d 0"])
            XCTAssertEqual(limits[0].resets, ISO8601DateFormatter().date(from: "2027-02-01T12:00:00Z"))
            XCTAssertNil(limits[2].resets, "a round that hasn't begun")
        }
    }

    /// Handed to a model, the word would use up what is asked for.
    func testAnAntigravityThatDoesNotOfferUsageIsNotAsked() {
        var old = AntigravityTalk(folder: "/tmp/empty", now: now)
        XCTAssertTrue(old.hear(object(#"{"id":0,"result":{"agentInfo":{"version":"1.5.30"}}}"#)).isEmpty)
        XCTAssertEqual(old.answer, .trouble(.old))
        var other = AntigravityTalk(folder: "/tmp/empty", now: now)
        _ = other.hear(object(#"{"id":0,"result":{}}"#))
        _ = other.hear(object(#"{"id":1,"result":{"sessionId":"s"}}"#))
        XCTAssertTrue(other.hear(object(offer.replacingOccurrences(of: "usage\"}", with: "learn\"}"))).isEmpty)
        XCTAssertEqual(other.answer, .trouble(.old))
        var out = AntigravityTalk(folder: "/tmp/empty", now: now)
        _ = out.hear(object(#"{"id":0,"result":{}}"#))
        _ = out.hear(object(#"{"id":1,"error":{"code":-32000,"message":"Authentication required"}}"#))
        XCTAssertEqual(out.answer, .trouble(.signedOut))
        XCTAssertEqual(["1.5.31", "1.6.0", "2.0", "1.5.9", "0.9"].map(AntigravityTalk.isOld), [false, false, false, true, true])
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
        XCTAssertEqual(cells.map(\.word), ["Set Up", nil, nil])
        XCTAssertEqual(cells.map(\.percent), [0, 0, 100], "the ring is the menu bar's")
        XCTAssertEqual(cells[0].help, "Claude Code\nConnect the Claude app in Settings")
        XCTAssertEqual(cells[1].lines.map(\.title), ["5h", "7d"])
        XCTAssertEqual(cells[1].lines.map(\.percent), [0, nil], "a round that ended says nothing of the next")
        XCTAssertEqual(cells[1].lines.map(\.isLead), [true, false])
        XCTAssertEqual(cells[2].lines.map(\.percent), [100, 41], "the fullest of its models")
        XCTAssertEqual(cells[2].lines.map(\.isTight), [true, false])
        XCTAssertTrue(cells[2].help.contains("Gemini 5-hour limit: 92% used"), cells[2].help)
        XCTAssertTrue(cells[2].help.contains("Claude and GPT 5-hour limit: Limit reached"), cells[2].help)
        XCTAssertEqual(Set(CodingAgent.allCases.map(\.tint)).count, 3)
    }

    func testAnAgentThatIsNotHereHasNoCell() {
        XCTAssertTrue(AOMAgentUsage.cells([], troubles: [.antigravity: .missing], present: [], now: now).isEmpty)
        let cells = AOMAgentUsage.cells([], troubles: [.antigravity: .missing], present: [.antigravity], now: now)
        XCTAssertEqual(cells.map(\.word), ["Set Up"])
        XCTAssertEqual(cells.map(\.help), ["Antigravity\nNeeds the agy command"])
        XCTAssertEqual(AOMAgentUsage.cells([], troubles: [:], present: [.codex], now: now).map(\.word), ["Asking…"])
    }

    func testTheOwnerOfALimit() {
        XCTAssertEqual(limit(.antigravity, 300, 1, group: "Gemini").owner, "Antigravity Gemini")
        XCTAssertEqual(limit(.codex, 300, 1).owner, "Codex")
        XCTAssertTrue(AgentLimitsMonitor.commands(of: .antigravity, home: "/h").contains("/h/.local/bin/agy"))
    }
}
