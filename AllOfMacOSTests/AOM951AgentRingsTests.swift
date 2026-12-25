import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.1: the limits from Claude's desktop app, and a ring for each agent in
/// the menu bar.
final class AOM951AgentRingsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var millis: Int { Int(now.timeIntervalSince1970) * 1000 }

    private func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double, resets: Double? = 100, seen: Double = 0, group: String? = nil) -> AgentLimit {
        AgentLimit(agent: agent, minutes: minutes, used: used, resets: resets.map { now.addingTimeInterval($0 * 60) }, seen: now.addingTimeInterval(seen * 60), group: group)
    }

    // MARK: Claude's app

    func testTheLastReadingOfTheAppsHistory() {
        let text = #"{"version":2,"samples":[{"t":\#(millis - 60_000),"org":"x","u":{"fh":41.5,"sd":6,"so":80}},{"t":\#(millis - 900_000),"org":"x","u":{"fh":12,"sd":5}},{"t":\#(millis + 9_000_000),"org":"x","u":{"fh":99,"sd":99}}]}"#
        let limits = AgentLimits.claudeHistory(Data(text.utf8), now: now)
        XCTAssertEqual(limits.map(\.id), ["claude.300", "claude.10080"])
        XCTAssertEqual(limits.map(\.used), [41.5, 6])
        XCTAssertEqual(limits.map(\.seen), Array(repeating: now.addingTimeInterval(-60), count: 2))
        XCTAssertEqual(limits.map(\.resets), [nil, nil])
        let first = #"{"version":1,"samples":[{"t":\#(millis),"fh":7,"sd":null}]}"#
        XCTAssertEqual(AgentLimits.claudeHistory(Data(first.utf8), now: now).map(\.percent), [7], "the form it had before")
        for text in ["", "[]", "{}", #"{"samples":[]}"#, #"{"samples":[{"t":"soon","u":{"fh":1}}]}"#] {
            XCTAssertTrue(AgentLimits.claudeHistory(Data(text.utf8), now: now).isEmpty, text)
        }
    }

    func testWhatTheExtensionWrote() {
        let text = #"{"version":1,"seen":\#(millis),"limits":[{"kind":"five_hour","percentUsed":15,"resetsAt":"2027-01-15T10:20:00.000Z"},{"kind":"seven_day","percentUsed":29.4},{"kind":"spend_limit","percentUsed":3}]}"#
        let limits = AgentLimits.claudeExtension(Data(text.utf8), now: now)
        XCTAssertEqual(limits.map(\.id), ["claude.300", "claude.10080"])
        XCTAssertEqual(limits.map(\.percent), [15, 29])
        XCTAssertNotNil(limits[0].resets)
        XCTAssertNil(limits[1].resets)
        XCTAssertTrue(AgentLimits.claudeExtension(Data("{}".utf8), now: now).isEmpty, "as AOM lays it out")
    }

    /// The history has no word of a reset, which doesn't undo one that was told.
    func testAKnownResetHolds() {
        let known = [limit(.claude, 300, 15, resets: 60, seen: -20)]
        let next = AgentLimits.merged(known, [limit(.claude, 300, 22, resets: nil)])
        XCTAssertEqual(next.map(\.used), [22])
        XCTAssertEqual(next.map(\.resets), known.map(\.resets))
        XCTAssertNil(AgentLimits.merged([limit(.claude, 300, 90, resets: -5, seen: -20)], [limit(.claude, 300, 2, resets: nil)])[0].resets, "that round is over")
        XCTAssertEqual(AgentLimits.merged(known, [limit(.claude, 300, 3, resets: nil, seen: -600)]).map(\.used), [15], "an older word is none")
    }

    // MARK: The extension

    private func home() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude/skills/other"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    func testConnectingAndTakingItAway() throws {
        let home = try home(), folder = ClaudeAppLink.folder(home: home), target = home.appendingPathComponent("a \"b\"/claude-app.json")
        XCTAssertTrue(ClaudeAppLink.isPossible(home: home))
        ClaudeAppLink.begin(home: home, target: target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "nothing while it isn't connected")

        try ClaudeAppLink.connect(home: home, target: target)
        XCTAssertTrue(ClaudeAppLink.isConnected(home: home))
        ClaudeAppLink.begin(home: home, target: target)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(".claude-plugin/plugin.json"))) as? [String: Any]
        XCTAssertEqual(manifest?["name"] as? String, folder.lastPathComponent)
        let hooks = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("hooks/hooks.json"))) as? [String: Any]
        XCTAssertEqual(hooks?["modules"] as? [String], ["./register.ts"])
        let module = try String(contentsOf: folder.appendingPathComponent("hooks/register.ts"), encoding: .utf8)
        XCTAssertTrue(module.contains(#"a \"b\"/claude-app.json""#), "its path is quoted")

        // One from an earlier version is brought up to date.
        try "old".write(to: folder.appendingPathComponent("hooks/register.ts"), atomically: true, encoding: .utf8)
        ClaudeAppLink.begin(home: home, target: target)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("hooks/register.ts"), encoding: .utf8), module)

        ClaudeAppLink.end(target: target)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try ClaudeAppLink.disconnect(home: home)
        XCTAssertFalse(ClaudeAppLink.isConnected(home: home))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(".claude/skills").path), ["other"])
    }

    /// What somebody else put into its folder stays.
    func testDisconnectingLeavesOtherFiles() throws {
        let home = try home(), folder = ClaudeAppLink.folder(home: home)
        try ClaudeAppLink.connect(home: home, target: home.appendingPathComponent("x.json"))
        try "mine".write(to: folder.appendingPathComponent("hooks/notes.txt"), atomically: true, encoding: .utf8)
        try ClaudeAppLink.disconnect(home: home)
        XCTAssertFalse(ClaudeAppLink.isConnected(home: home))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("hooks").path), ["notes.txt"])
    }

    func testExplicitRefreshSkipsBackoff() {
        for issue: AgentTrouble in [.missing, .old, .signedOut, .none, .silent] {
            XCTAssertEqual(AgentLimitsMonitor.retryDelay(age: 0, trouble: issue), 0)
        }
        XCTAssertEqual(AgentLimitsMonitor.retryDelay(age: 120, trouble: .signedOut), 600)
        XCTAssertEqual(AgentLimitsMonitor.retryDelay(age: 120, trouble: .silent), 120)
    }

    func testARealZeroIsDifferentFromNoReading() {
        let valid = limit(.codex, 300, 0)
        let rings = AgentLimits.rings([valid], at: now, present: [.claude, .codex, .antigravity])
        XCTAssertEqual(rings.map(\.agent), [.claude, .codex, .antigravity])
        XCTAssertEqual(rings.map(\.hasReading), [false, true, false])
        let old = limit(.claude, 300, 3, resets: nil, seen: -780)
        XCTAssertEqual(old.validUntil, now.addingTimeInterval(-480 * 60))
        XCTAssertEqual(AgentLimitsMonitor.words(old, now: now), "Reading expired")
        let week = limit(.claude, 10_080, 0, resets: nil, seen: -780)
        let cells = AOMAgentUsage.cells([old, week], troubles: [:], present: [], now: now)
        XCTAssertEqual(cells.first?.lines.map(\.percent), [nil, 0])
        XCTAssertEqual(cells.first?.lines.map(\.isOld), [false, true])
    }

    func testClaudeWaitsForTheFirstReply() {
        let cells = AOMAgentUsage.cells([], troubles: [.claude: .missing], present: [.claude], now: now, waitingForClaude: true)
        XCTAssertEqual(cells.map(\.word), ["Waiting"])
        XCTAssertFalse(cells[0].help.contains("Connect"))
    }

    // MARK: The rings

    @MainActor func testAttachmentUsesItsRenderedWidth() {
        XCTAssertEqual(AOMAgentRings.width(count: 0), 0)
        XCTAssertEqual(AOMAgentRings.width(count: 3), 62)
        let tokens: [(MenuBarToken, String)] = [(.agentLimits, AOMAgentRings.mark), (.dday, "D-3")]
        let composed = MenuBarTokenLine.compose(live: nil, tokens: tokens, pinned: nil, budget: 66) { value in
            value.replacingOccurrences(of: AOMAgentRings.mark, with: String(repeating: "x", count: 62)).count
        }
        XCTAssertEqual(composed.folded, [.dday])
        XCTAssertEqual(composed.text, " " + AOMAgentRings.mark)
    }

    func testARingForEachAgent() {
        let limits = AgentLimits.merged([], [limit(.antigravity, 300, 92, group: "Gemini"), limit(.antigravity, 300, 7, group: "Claude and GPT"),
                                             limit(.claude, 300, 15), limit(.claude, 10_080, 29.6), limit(.codex, 300, 80, resets: -5)])
        let rings = AgentLimits.rings(limits, at: now)
        XCTAssertEqual(rings.map(\.agent), [.claude, .codex, .antigravity])
        XCTAssertEqual(rings.map(\.percent), [29, 0, 92])
        XCTAssertEqual(rings.map(\.hasReading), [true, false, true])
        XCTAssertTrue(AgentLimits.rings([], at: now).isEmpty)
        XCTAssertEqual(AgentLimits.rings([limit(.claude, 10_080, 29, seen: -400)], at: now).map(\.isOld), [true])
        XCTAssertEqual(AgentLimits.summary(limits, at: now), "Claude Code 5h 15%, 7d 29% · Codex 5h new · Antigravity Gemini 5h 92% · Antigravity Claude and GPT 5h 7%")
    }

    @MainActor func testTheRingsStandInTheTitle() throws {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let rings = [AgentRing(agent: .claude, percent: 29), AgentRing(agent: .codex, percent: 0)]
        let composed = MenuBarTokenLine.compose(live: "REC 04m", tokens: [(.agentLimits, AOMAgentRings.mark)], pinned: "3°").text
        let title = AOMAgentRings.title(composed, rings: rings, font: font)
        XCTAssertEqual(title.string, " REC 04m | \u{FFFC} | 3°")
        let attachment = try XCTUnwrap(title.attribute(.attachment, at: (title.string as NSString).range(of: "\u{FFFC}").location, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.bounds.size, CGSize(width: 40, height: 18))
        XCTAssertEqual(attachment.image?.isTemplate, false)
        XCTAssertNil(AOMAgentRings.title(" 3°", rings: rings, font: font).attribute(.attachment, at: 0, effectiveRange: nil))
    }

    /// As full as it is used, from the top and clockwise, in the agent's colour.
    @MainActor func testHowARingFills() throws {
        func pixels(_ percent: Int, icon: NSImage? = nil) throws -> NSBitmapImageRep {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 140, pixelsHigh: 140, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            AOMAgentRings.image([.init(agent: .claude, percent: percent)], icon: { _ in icon }).draw(in: NSRect(x: 0, y: 0, width: 140, height: 140))
            return rep
        }
        func alpha(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        let quarter = try pixels(29)
        XCTAssertGreaterThan(alpha(quarter, 132, 70), 0.9, "three o'clock is past")
        XCTAssertLessThan(alpha(quarter, 8, 70), 0.5, "nine o'clock is still to come")
        XCTAssertGreaterThan(alpha(quarter, 8, 70), 0.1, "its track is seen")
        XCTAssertLessThan(alpha(quarter, 70, 70), 0.1)
        let zero = try pixels(0)
        XCTAssertGreaterThan(alpha(zero, 132, 70), 0.9, "zero has a visible outline")
        XCTAssertLessThan(alpha(zero, 126, 70), 0.5, "zero is thinner than a full ring")
        XCTAssertGreaterThan(alpha(quarter, 126, 70), 0.9)
        XCTAssertGreaterThan(alpha(try pixels(100), 70, 70), 0.9, "at the limit its middle fills")
        // The app's own icon stands in it as it is, and leaves the ring free.
        let blue = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.blue.setFill(); $0.fill(); return true }
        let full = try pixels(100, icon: blue)
        XCTAssertGreaterThan(try XCTUnwrap(full.colorAt(x: 70, y: 70)).blueComponent, 0.9)
        XCTAssertGreaterThan(try XCTUnwrap(full.colorAt(x: 132, y: 70)).redComponent, 0.7)
        let color = try XCTUnwrap(quarter.colorAt(x: 132, y: 70))
        XCTAssertGreaterThan(color.redComponent, color.blueComponent + 0.2)
        XCTAssertEqual(Set(CodingAgent.allCases.map(\.tint)).count, CodingAgent.allCases.count)
    }

    /// WCAG's 3:1 for what isn't text, on a light menu bar and on a dark one.
    func testTheColoursAreSeenOnBoth() {
        for agent in CodingAgent.allCases {
            let parts = [agent.tint.bottom >> 16 & 0xFF, agent.tint.bottom >> 8 & 0xFF, agent.tint.bottom & 0xFF].map { part -> Double in
                let value = Double(part) / 255
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            let light = 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
            let rgb = AOMRGB(Double(agent.tint.bottom >> 16 & 255) / 255,
                             Double(agent.tint.bottom >> 8 & 255) / 255, Double(agent.tint.bottom & 255) / 255)
            for background in [AOMRGB(242.0 / 255, 242.0 / 255, 247.0 / 255), AOMRGB(28.0 / 255, 28.0 / 255, 30.0 / 255)] {
                XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(rgb, background), 3, agent.name)
            }
            XCTAssertGreaterThanOrEqual(1.05 / (light + 0.05), 3, agent.name)
            XCTAssertGreaterThanOrEqual((light + 0.05) / 0.05, 3, agent.name)
        }
    }
}
