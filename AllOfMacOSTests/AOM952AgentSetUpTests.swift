import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.2: an agent is set up from AOM: its command, and its sign-in.
final class AOM952AgentSetUpTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: The sign-in

    func testOnlyTheMakersOwnPageIsOpened() {
        let claude = "Opening browser to sign in…\nIf the browser didn't open, visit: https://claude.ai/oauth/authorize?code=true&state=x\n"
        XCTAssertEqual(AgentSignIn.page(in: claude, of: .claude)?.host, "claude.ai")
        XCTAssertNil(AgentSignIn.page(in: claude, of: .codex))
        XCTAssertEqual(AgentSignIn.page(in: "see https://example.com/a then <https://accounts.google.com/o/oauth2/auth?x=1>", of: .antigravity)?.absoluteString, "https://accounts.google.com/o/oauth2/auth?x=1")
        for text in ["https://accounts.google.com.example.com/", "https://a@accounts.google.com/", "http://accounts.google.com/", "https://accounts.google.com:81/", ""] {
            XCTAssertNil(AgentSignIn.page(in: text, of: .antigravity), text)
        }
    }

    /// The sign-in made from AOM has a place of its own, and what Terminal is
    /// told doesn't reach it.
    func testWhatACommandIsStartedWith() {
        let all = ["PATH": "/bin", "ANTHROPIC_BASE_URL": "http://localhost:1", "CLAUDE_CODE_OAUTH_TOKEN": "x", "AGY_ADC_AUTH": "true"]
        let own = AgentSignIn.environment(all, for: .claude, claudeFolder: folder)
        XCTAssertEqual(own.keys.sorted(), ["AGY_ADC_AUTH", "CLAUDE_CONFIG_DIR", "PATH"])
        XCTAssertEqual(own["CLAUDE_CONFIG_DIR"], folder.path)
        XCTAssertEqual(AgentSignIn.environment(all, for: .claude), all, "asked as in Terminal")
        XCTAssertNil(AgentSignIn.environment(all, for: .antigravity)["AGY_ADC_AUTH"], "with it Google tells no limits")
        XCTAssertEqual(CodingAgent.allCases.map { AgentSignIn.arguments($0).last }, ["--claudeai", "login", "login", "login"])
    }

    private func signIn(_ script: String, timeout: TimeInterval = 20, then: ((AgentSignInRun, URL) -> Void)? = nil) -> (end: AgentSignInRun.End?, page: URL?) {
        let run = AgentSignInRun(), told = AOMLocked<(AgentSignInRun.End?, URL?)>((nil, nil)), done = expectation(description: "ended")
        run.begin(.antigravity, with: "/bin/sh", ["-c", script], environment: ["PATH": "/usr/bin:/bin"], folder: folder, timeout: timeout) { page in
            told.withValue { $0.1 = page }
            then?(run, page)
        } end: { end in
            told.withValue { $0.0 = end }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return told.value
    }

    func testASignInWaitsForTheBrowser() {
        let page = "echo 'Go to https://accounts.google.com/o/oauth2/auth?x=1 to sign in'; "
        let good = signIn(page + "exit 0")
        XCTAssertEqual(good.end, .signedIn)
        XCTAssertEqual(good.page?.host, "accounts.google.com")
        // Told in its last breath, with no line end.
        XCTAssertEqual(signIn("printf 'https://accounts.google.com/o/oauth2/auth?x=2'; exit 0").page?.query, "x=2")
        XCTAssertEqual(signIn("exit 3").end, .failed)
        // It may read a code by hand: its input stays open for as long as it runs.
        let begun = Date()
        XCTAssertEqual(signIn(page + "read code; exit 0") { run, _ in run.stop() }.end, .stopped)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 15)
        XCTAssertEqual(signIn("exec sleep 60", timeout: 0.5).end, .stopped, "nobody signed in")
        let nowhere = expectation(description: "no command")
        AgentSignInRun().begin(.codex, with: "/nowhere/codex", environment: [:], folder: folder, page: { _ in }, end: { XCTAssertEqual($0, .failed); nowhere.fulfill() })
        wait(for: [nowhere], timeout: 5)
    }

    // MARK: Claude's command

    func testTheNewestCommandOfClaudesApp() throws {
        XCTAssertNil(ClaudeAppLink.command(home: folder))
        for place in ["2.1.99/claude.app", "2.1.358/2e91923ba1d1/claude.app", "2.1.360"] {
            let program = folder.appendingPathComponent("Library/Application Support/Claude/claude-code/\(place)/Contents/MacOS/claude")
            try FileManager.default.createDirectory(at: place.hasSuffix(".app") ? program.deletingLastPathComponent() : program, withIntermediateDirectories: true)
            if place.hasSuffix(".app") { FileManager.default.createFile(atPath: program.path, contents: Data(), attributes: [.posixPermissions: 0o755]) }
        }
        XCTAssertEqual(ClaudeAppLink.command(home: folder)?.contains("/2.1.358/2e91923ba1d1/claude.app/Contents/MacOS/claude"), true)
    }

    // MARK: Google's command

    private func archive(_ name: String) throws -> URL {
        let inside = folder.appendingPathComponent("in-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try "#!/bin/sh\necho 1.6.4\n".write(to: inside.appendingPathComponent(name), atomically: true, encoding: .utf8)
        try "read me".write(to: inside.appendingPathComponent("LICENSE"), atomically: true, encoding: .utf8)
        let archive = folder.appendingPathComponent("\(name).tar.gz")
        XCTAssertTrue(AOMProcessRunner.run("/usr/bin/tar", ["-czf", archive.path, "-C", inside.path, "."], timeout: 20).succeeded)
        return archive
    }

    func testTheCommandIsPutInItsPlaceOnceItIsKnownWhoseItIs() throws {
        let place = folder.appendingPathComponent("home/.local/bin/agy")
        func unpack(_ archive: URL, _ isGoogles: Bool) throws {
            try AntigravityCommand.unpack(archive, in: folder.appendingPathComponent(UUID().uuidString), to: place) { _ in isGoogles }
        }
        XCTAssertThrowsError(try unpack(archive("antigravity"), false)) { XCTAssertEqual($0 as? AntigravityCommand.Failure, .notGoogles) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
        XCTAssertThrowsError(try unpack(archive("other"), true)) { XCTAssertEqual($0 as? AntigravityCommand.Failure, .broken) }
        let text = folder.appendingPathComponent("no.tar.gz")
        try "not an archive".write(to: text, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try unpack(text, true)) { XCTAssertEqual($0 as? AntigravityCommand.Failure, .broken) }
        try unpack(archive("antigravity"), true)
        XCTAssertEqual(AOMProcessRunner.run(place.path, [], timeout: 10).stdoutText, "1.6.4\n")
        try unpack(archive("agy"), true)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: place.path), "a newer one takes its place")
    }

    func testAnotherFileInItsPlaceStays() async throws {
        let place = folder.appendingPathComponent("agy")
        try "mine".write(to: place, atomically: true, encoding: .utf8)
        do {
            try await AntigravityCommand.install(replacing: false, from: folder.appendingPathComponent("never"), to: place) { _, _ in }
            XCTFail("it was replaced")
        } catch { XCTAssertEqual(error as? AntigravityCommand.Failure, .inTheWay) }
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "mine")
    }

    func testASignatureIsItsMakers() {
        let apples = URL(fileURLWithPath: "/bin/ls")
        XCTAssertTrue(AOMCodeSignature.isValid(apples))
        XCTAssertFalse(AOMCodeSignature.isValid(apples, team: AntigravityCommand.team), "Apple's own isn't Google's")
        XCTAssertFalse(AOMCodeSignature.isValid(apples, team: "\" or anchor apple"))
    }

    // MARK: What is offered

    func testEachTroubleHasItsButton() {
        XCTAssertEqual([.missing, .old, .signedOut, AgentTrouble.none, .silent].map { AgentSetUp.title($0, of: .antigravity) }, ["Set Up", "Update", "Sign In", nil, nil])
        XCTAssertEqual(AgentSetUp.title(.missing, of: .claude), "How to Get It")
        XCTAssertNil(AgentSetUp.title(nil, of: .codex))
        let cells = AOMAgentUsage.cells([], troubles: [.claude: .signedOut, .codex: .silent, .antigravity: .missing], present: [.claude, .codex, .antigravity],
                                        steps: [.claude: .browser(nil), .antigravity: .getting(0.456)], now: now)
        XCTAssertEqual(cells.map(\.word), ["Browser…", "No answer", "Get 45%"])
        XCTAssertEqual(cells.map(\.canSetUp), [false, false, false])
        XCTAssertTrue(cells[0].help.contains("in your browser"))
    }

    /// Only once little is left: which limit, and when it begins anew.
    func testTheLimitThatRunsOutIsNamed() {
        func limit(_ used: Double, resets: Double? = 45) -> AgentLimit {
            AgentLimit(agent: .antigravity, minutes: 300, used: used, resets: resets.map { now.addingTimeInterval($0 * 60) }, seen: now, group: "Gemini")
        }
        XCTAssertNil(AOMAgentUsage.note([limit(89.9)], now: now))
        XCTAssertNil(AOMAgentUsage.note([limit(95, resets: nil)], now: now))
        XCTAssertEqual(AOMAgentUsage.note([limit(92)], now: now), "Antigravity Gemini 5-hour limit resets \(AgentLimitsMonitor.clock(now.addingTimeInterval(2_700), now: now))")
    }
}
