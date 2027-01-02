import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4 (new feature 1): the limits of Claude Code and Codex.
final class AOM94AgentLimitsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func freshFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOMAgentLimits-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
    private func limit(_ used: Double, minutes: Int = 300, agent: CodingAgent = .claude, resets: TimeInterval? = 6000, seen: TimeInterval = 0) -> AgentLimit {
        AgentLimit(agent: agent, minutes: minutes, used: used, resets: resets.map { now.addingTimeInterval($0) }, seen: now.addingTimeInterval(seen))
    }

    func testTheStatusLineOfClaudeCode() {
        let both = #"{"model":{"id":"x"},"cwd":"/secret","rate_limits":{"five_hour":{"used_percentage":62.4,"resets_at":1800006000},"seven_day":{"used_percentage":18,"resets_at":1800500000}}}"#
        let limits = AgentLimits.claudeStatus(Data(both.utf8), at: now)
        XCTAssertEqual(limits.map(\.minutes), [300, 10_080])
        XCTAssertEqual(limits[0].line(at: now), "5h 62% · 1:40")
        XCTAssertEqual(limits[1].line(at: now), "7d 18% · 6d")
        XCTAssertEqual(AgentLimits.claudeStatus(Data(#"{"rate_limits":{"seven_day":{"used_percentage":104}}}"#.utf8), at: now).map(\.percent), [100])
        for unknown in [#"{"rate_limits":{"five_hour":{"used_percentage":null}}}"#, #"{"rate_limits":null}"#, "{}", "", "[1]"] {
            XCTAssertTrue(AgentLimits.claudeStatus(Data(unknown.utf8), at: now).isEmpty, "unknown isn't 0 %: \(unknown)")
        }
    }

    func testCodexNamesALimitByItsLength() {
        func line(_ first: Int, _ second: Int, id: String = "codex") -> Data {
            Data(#"{"timestamp":"2026-12-15T03:38:35.587Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"\#(id)","primary":{"used_percent":15.0,"window_minutes":\#(first),"resets_at":1797318010},"secondary":{"used_percent":66.0,"window_minutes":\#(second),"resets_at":1797718060}}}}"#.utf8)
        }
        XCTAssertEqual(AgentLimits.codexRecord(line(300, 10_080)).map(\.short), ["5h", "7d"])
        let batch = [line(300, 10_080), line(300, 10_080, id: "other"), Data(#"{"rate_limits":null}"#.utf8)]
        XCTAssertEqual(AgentLimits.latestCodex(batch).map(\.short), ["5h", "7d"])
        XCTAssertTrue(AgentLimits.latestCodex(Array(batch.dropFirst())).isEmpty)
        XCTAssertEqual(AgentLimits.codexRecord(line(10_080, 300)).map(\.short), ["7d", "5h"])
        XCTAssertTrue(AgentLimits.codexRecord(line(300, 10_080, id: "codex_other_model")).isEmpty)
        XCTAssertTrue(AgentLimits.codexRecord(Data(#"{"timestamp":"2026-12-15T03:38:35.587Z","payload":{"type":"token_count","rate_limits":null}}"#.utf8)).isEmpty)
    }

    func testARefusedAnswerIsReadAndTalkOfOneIsNot() throws {
        let refused = #"{"type":"assistant","timestamp":"2026-12-24T08:58:35.939Z","isApiErrorMessage":true,"quotaLimits":{"status":"rejected","resetsAt":1798114200,"rateLimitType":"five_hour"}}"#
        let limit = try XCTUnwrap(AgentLimits.claudeRecord(Data(refused.utf8)))
        XCTAssertEqual(limit.resets, Date(timeIntervalSince1970: 1_798_114_200))
        XCTAssertTrue(limit.isReached)
        XCTAssertNil(AgentLimits.claudeRecord(Data(#"{"type":"user","timestamp":"2026-12-24T08:58:35.939Z","message":{"content":"\"quotaLimits\" is rejected"}}"#.utf8)))
        XCTAssertNil(AgentLimits.claudeRecord(Data(refused.replacingOccurrences(of: "rejected", with: "allowed").utf8)))
    }

    func testTheTightestIsShownAndOneThatBeganAnewIsNot() {
        let all = [limit(95, resets: -10), limit(40), limit(66, minutes: 10_080, agent: .codex, resets: 90_000)]
        XCTAssertEqual(AgentLimits.tightest(all, at: now)?.agent, .codex)
        XCTAssertNil(AgentLimits.tightest([limit(95, resets: -10)], at: now))
        XCTAssertEqual(AgentLimits.merged([limit(40)], [limit(38, seen: -60), limit(41, seen: 60)]).map(\.used), [41], "the newest word")
        XCTAssertTrue(limit(10, resets: nil, seen: -20_000).isOver(at: now))
        XCTAssertTrue(limit(10, seen: -700).isOld(at: now))
    }

    func testThePace() {
        func samples(_ values: [(Double, Double)]) -> [AgentLimits.Sample] { values.map { .init(at: now.addingTimeInterval($0.0), used: $0.1) } }
        let steady = samples([(-1200, 40), (-600, 50), (0, 60)])
        XCTAssertEqual(AgentLimits.runsOut(steady, resets: now.addingTimeInterval(9000), now: now)?.timeIntervalSince(now) ?? 0, 2400, accuracy: 1)
        XCTAssertNil(AgentLimits.runsOut(steady, resets: now.addingTimeInterval(1800), now: now), "it begins anew before")
        XCTAssertNil(AgentLimits.runsOut(Array(steady.dropFirst()), resets: nil, now: now), "two say nothing")
        XCTAssertNil(AgentLimits.runsOut(samples([(-1200, 60), (-600, 60), (0, 60)]), resets: nil, now: now))
        XCTAssertNil(AgentLimits.runsOut(samples([(-9000, 10), (-8000, 20), (0, 60)]), resets: nil, now: now), "only the last half hour counts")
        XCTAssertNil(AgentLimits.runsOut(samples([(-20, 80), (-10, 100), (0, 100)]), resets: nil, now: now))
    }

    func testEachStepIsToldOnceInARound() {
        var told: [String: AgentLimits.Told] = [:]
        XCTAssertNil(AgentLimits.step(for: limit(69.9), told: &told, now: now))
        XCTAssertEqual(AgentLimits.step(for: limit(71), told: &told, now: now), 70)
        XCTAssertNil(AgentLimits.step(for: limit(75, resets: 6004), told: &told, now: now), "the same round, four seconds off")
        XCTAssertEqual(AgentLimits.step(for: limit(100), told: &told, now: now), 100, "past 90 at once")
        XCTAssertNil(AgentLimits.step(for: limit(92), told: &told, now: now))
        XCTAssertEqual(AgentLimits.step(for: limit(92, resets: 24_000), told: &told, now: now), 90, "the next round")
        XCTAssertNil(AgentLimits.step(for: limit(100, resets: -1), told: &told, now: now), "a round that is over")
    }

    func testOnlyWhatWasAddedIsRead() throws {
        let folder = try freshFolder()
        let file = folder.appendingPathComponent("record.jsonl")
        try Data((String(repeating: "x", count: 300_000) + "\nold \"word\"\nother\nhalf \"wo").utf8).write(to: file)
        var tail = AgentRecordTail()
        XCTAssertEqual(tail.lines(of: file.path, with: "\"word\"").map { String(decoding: $0, as: UTF8.self) }, ["old \"word\""])
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("rd\" is whole\n\"word\" again\n".utf8))
        try handle.close()
        XCTAssertEqual(tail.lines(of: file.path, with: "\"word\"").map { String(decoding: $0, as: UTF8.self) }, ["half \"word\" is whole", "\"word\" again"])
        XCTAssertTrue(tail.lines(of: file.path, with: "\"word\"").isEmpty)
        try Data("\"word\" anew\n".utf8).write(to: file)
        XCTAssertEqual(tail.lines(of: file.path, with: "\"word\"").count, 1, "a record that is shorter is another one")
    }

    func testStatusLineTimeoutWhileInputPipeIsFull() {
        let start = ProcessInfo.processInfo.systemUptime
        let code = AgentLimitsCommand.pass(Data(count: 2 << 20), to: "exec /bin/sleep 12", output: .nullDevice, timeout: 0.2)
        XCTAssertEqual(code, 124)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 8)
    }

    func testInputWriterCancelsWithAnOpenUnreadPipe() {
        let pipe = Pipe()
        let writer = AOMProcessRunner.InputWriter(pipe.fileHandleForWriting)
        writer.send(Data(count: 2 << 20))
        let closed = expectation(description: "reader gets EOF")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
            writer.cancel()
            let received = pipe.fileHandleForReading.readDataToEndOfFile()
            XCTAssertLessThan(received.count, 2 << 20)
            closed.fulfill()
        }
        wait(for: [closed], timeout: 3)
    }

    func testTheStatusLineThatWasThereGoesOn() throws {
        let folder = try freshFolder()
        let out = folder.appendingPathComponent("out")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        let handle = try FileHandle(forWritingTo: out)
        let input = Data((#"{"it's":""# + String(repeating: "a", count: 200_000) + "\"}").utf8)
        XCTAssertEqual(AgentLimitsCommand.pass(input, to: "wc -c; exit 3", output: handle), 3)
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), "\(input.count)")
        XCTAssertEqual(AgentLimitsCommand.pass(input, to: "true", output: handle), 0, "a command that reads nothing")

        let line = AgentLimitsCommand.setting(present: "echo 'hi'", executable: "/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS")
        let setting = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("{\(line)}".utf8)) as? [String: [String: String]])
        let command = try XCTUnwrap(setting["statusLine"]?["command"])
        XCTAssertEqual(command, #"'/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS' limits --then 'echo '\''hi'\''"# + "'")
        XCTAssertTrue(AgentLimitsCommand.isSetUp(command))
        XCTAssertTrue(AgentLimitsCommand.setting(present: command, executable: "/x/AllOfMacOS").contains("--then"), "not wrapped twice")
        XCTAssertFalse(AgentLimitsCommand.setting(present: nil, executable: "/x/AllOfMacOS").contains("--then"))
    }

    func testOnlyTheLimitsAreKept() throws {
        let file = try freshFolder().appendingPathComponent("Agents/claude-limits.json")
        let limits = AgentLimits.claudeStatus(Data(#"{"cwd":"/secret","rate_limits":{"five_hour":{"used_percentage":62,"resets_at":1800006000}}}"#.utf8), at: now)
        AgentLimitsCommand.keep([], in: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        AgentLimitsCommand.keep(limits, in: file, now: now)
        XCTAssertEqual(AgentLimitsCommand.stored(in: file), limits)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("secret"))
        AgentLimitsCommand.keep(limits.map { var later = $0; later.seen = now.addingTimeInterval(20); return later }, in: file, now: now.addingTimeInterval(20))
        XCTAssertEqual(AgentLimitsCommand.stored(in: file), limits, "not written again within the minute")
    }
}
