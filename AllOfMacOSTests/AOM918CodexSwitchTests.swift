import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.18: Codex works with another account after one press. Every sign-in here
/// is made up and lies in a test folder; no Codex is closed or opened.
@MainActor
final class AOM918CodexSwitchTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let manager = FileManager.default
    private var home: URL { folder.appendingPathComponent("home/.codex", isDirectory: true) }
    private var folders: AgentAccountFolders { AgentAccountFolders(root: folder.appendingPathComponent("accounts", isDirectory: true)) }
    private var exchange: CodexExchange { CodexExchange(home: home, folders: folders) }
    private var live: URL { home.appendingPathComponent("auth.json") }
    private let first = "0000000a", second = "0000000b"

    override func setUp() async throws {
        folder = manager.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try manager.createDirectory(at: home, withIntermediateDirectories: true)
        try manager.createDirectory(at: folders.root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? manager.removeItem(at: folder) }

    /// A file as Codex writes it, for nobody.
    private func login(_ who: String, renewed: Int = 0, _ more: [String: Any] = [:]) throws -> Data {
        func part(_ object: [String: Any]) throws -> String {
            try JSONSerialization.data(withJSONObject: object, options: .sortedKeys).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let token = try part(["alg": "none"]) + "." + part(["email": "\(who)@example.com", "https://api.openai.com/auth": ["chatgpt_user_id": "user-\(who)", "chatgpt_account_id": "space-\(who)"]]) + ".x"
        var all: [String: Any] = ["auth_mode": "chatgpt", "OPENAI_API_KEY": NSNull(), "last_refresh": "2027-01-01T00:00:0\(renewed)Z",
                                  "tokens": ["id_token": token, "access_token": "made-up-\(who)", "refresh_token": "made-up-\(who)-\(renewed)", "account_id": "space-\(who)"]]
        all.merge(more) { $1 }
        return try JSONSerialization.data(withJSONObject: all, options: [.sortedKeys, .prettyPrinted])
    }

    private func file(_ id: String) -> URL { folders.root.appendingPathComponent(id + "/auth.json") }
    private func signIn(_ id: String, _ data: Data) throws {
        _ = try folders.make(id)
        try data.write(to: file(id))
    }

    /// Everything in the folder, and whose sign-in lies where.
    private func places(_ root: URL) throws -> [String: [String]] {
        var found: [String: [String]] = [:]
        let all = try XCTUnwrap(manager.enumerator(at: root, includingPropertiesForKeys: nil, options: []))
        for case let url as URL in all {
            guard let data = try? Data(contentsOf: url), let who = (try? CodexLogin(data))?.email else { continue }
            // The enumerator says /private/var where the folder was /var.
            found[who, default: []].append(url.path.components(separatedBy: root.lastPathComponent).last ?? url.path)
        }
        return found
    }

    private func mode(_ url: URL) throws -> Int? { try manager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }

    // MARK: The exchange

    func testTheTwoChangePlacesWholeAndBack() throws {
        let mine = try login("me"), work = try login("work")
        try mine.write(to: live)
        try signIn(second, work)
        XCTAssertEqual(try exchange.place(for: second, among: []), .new(email: "me@example.com"))
        try exchange.run(arriving: second, leaving: first, isNew: true)
        XCTAssertEqual(try Data(contentsOf: live), work)
        XCTAssertEqual(try Data(contentsOf: file(first)), mine)
        XCTAssertFalse(manager.fileExists(atPath: file(second).path), "no second copy stays: the renewal of one would end the other")
        XCTAssertEqual([try mode(live), try mode(file(first)), try mode(folders.root.appendingPathComponent(first))], [0o600, 0o600, 0o700])
        XCTAssertTrue(exchange.isUnderWay, "until the list says the same")
        exchange.finish()

        // Codex renewed it while it was in use. The newest goes back into its folder.
        let renewed = try login("work", renewed: 1)
        try renewed.write(to: live)
        let accounts = [AgentAccount(id: first, agent: .codex, name: "Codex 1", email: "me@example.com"),
                        AgentAccount(id: second, agent: .codex, name: "Work", email: "work@example.com", inCodexSince: Date())]
        XCTAssertEqual(try exchange.place(for: first, among: accounts), .known(second))
        try exchange.run(arriving: first, leaving: second, isNew: false)
        XCTAssertEqual(try Data(contentsOf: live), mine)
        XCTAssertEqual(try Data(contentsOf: file(second)), renewed)
        XCTAssertFalse(manager.fileExists(atPath: file(first).path))
        let hidden = try manager.contentsOfDirectory(atPath: home.path).filter { $0.hasPrefix(".auth-") }
        XCTAssertEqual(hidden, [])
    }

    func testWhateverFailsCodexHasWhatItHad() throws {
        struct Broken: Error {}
        for step in [CodexExchange.Step.noted, .saved, .placed] {
            let mine = try login("me"), work = try login("work")
            try mine.write(to: live)
            try signIn(second, work)
            XCTAssertThrowsError(try exchange.run(arriving: second, leaving: first, isNew: true) { if $0 == step { throw Broken() } }, "\(step)") {
                XCTAssertEqual($0 as? CodexExchangeTrouble, .notWritten)
            }
            XCTAssertEqual(try Data(contentsOf: live), mine, "\(step)")
            XCTAssertEqual(try Data(contentsOf: file(second)), work, "\(step)")
            XCTAssertFalse(manager.fileExists(atPath: file(first).path), "\(step)")
            XCTAssertFalse(exchange.isUnderWay)
        }
        // A folder nobody can write in.
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folders.root.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folders.root.path) }
        XCTAssertThrowsError(try exchange.run(arriving: second, leaving: "0000000c", isNew: true))
        XCTAssertEqual(try Data(contentsOf: live), try login("me"))
    }

    /// The Mac loses its power after each step: the next start finishes it or
    /// undoes it, and each sign-in is in one place.
    func testBrokenOffAnywhereItIsPutRight() throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        var pictures: [(CodexExchange.Step, URL)] = []
        try exchange.run(arriving: second, leaving: first, isNew: true) { step in
            let picture = folder.appendingPathComponent("after-\(step)", isDirectory: true)
            try manager.createDirectory(at: picture, withIntermediateDirectories: true)
            try manager.copyItem(at: home, to: picture.appendingPathComponent("codex"))
            try manager.copyItem(at: folders.root, to: picture.appendingPathComponent("accounts"))
            pictures.append((step, picture))
        }
        XCTAssertEqual(pictures.map(\.0), CodexExchange.Step.allCases)
        for (step, picture) in pictures {
            let then = CodexExchange(home: picture.appendingPathComponent("codex"), folders: AgentAccountFolders(root: picture.appendingPathComponent("accounts")))
            let hasMoved = step == .placed || step == .cleared
            XCTAssertEqual(then.recover(), hasMoved ? .moved(arriving: second, leaving: first) : .stayed(made: first), "\(step)")
            XCTAssertEqual(try places(picture), hasMoved ? ["work@example.com": ["/codex/auth.json"], "me@example.com": ["/accounts/\(first)/auth.json"]]
                : ["me@example.com": ["/codex/auth.json"], "work@example.com": ["/accounts/\(second)/auth.json"]], "\(step)")
            then.finish()
            XCTAssertEqual(then.recover(), .nothing)
        }
    }

    func testAThirdAccountInCodexLosesNobody() throws {
        struct Stop: Error {}
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        try signIn(first, try login("me"))
        try JSONEncoder().encode(CodexExchange.Note(arriving: second, leaving: first, isNew: true)).write(to: folders.root.appendingPathComponent("exchange.json"))
        try login("someone").write(to: live)
        XCTAssertEqual(exchange.recover(), .unclear(leaving: first))
        XCTAssertEqual(try places(folder).count, 3)
    }

    func testWhatIsntItsToMoveStays() throws {
        func refused(_ trouble: CodexExchangeTrouble, _ line: UInt = #line) throws {
            let before = try? Data(contentsOf: live), coming = try? Data(contentsOf: file(second))
            XCTAssertThrowsError(try exchange.place(for: second, among: []), line: line) { XCTAssertEqual($0 as? CodexExchangeTrouble, trouble, line: line) }
            XCTAssertThrowsError(try exchange.run(arriving: second, leaving: first, isNew: true), line: line) { XCTAssertEqual($0 as? CodexExchangeTrouble, trouble, line: line) }
            XCTAssertEqual(try? Data(contentsOf: live), before, line: line)
            XCTAssertEqual(try? Data(contentsOf: file(second)), coming, line: line)
            XCTAssertFalse(exchange.isUnderWay, line: line)
            XCTAssertFalse(manager.fileExists(atPath: file(first).path), line: line)
        }
        try login("me").write(to: live)
        try refused(.signedOut)
        try signIn(second, try login("me"))
        try refused(.same)
        try signIn(second, try login("work"))
        try login("me", ["other_sessions": [["tokens": [:]]]]).write(to: live)
        try refused(.codexKeepsTwo)
        try login("me", ["auth_mode": "apikey", "OPENAI_API_KEY": "made-up"]).write(to: live)
        try refused(.otherKind)
        try Data("{".utf8).write(to: live)
        try refused(.unreadable)
        try login("me").write(to: live)
        let config = home.appendingPathComponent("config.toml")
        try "model = \"x\"\ncli_auth_credentials_store = \"auto\"\n".write(to: config, atomically: true, encoding: .utf8)
        try refused(.keptElsewhere)
        try "cli_auth_credentials_store = \"file\" # here\n[other]\ncli_auth_credentials_store = \"keyring\"\n".write(to: config, atomically: true, encoding: .utf8)
        XCTAssertNoThrow(try exchange.place(for: second, among: []))
        // A second name for the file, then a link in its place.
        let other = folder.appendingPathComponent("other.json")
        try manager.linkItem(at: live, to: other)
        try refused(.keptElsewhere)
        try manager.removeItem(at: live)
        try manager.createSymbolicLink(at: live, withDestinationURL: other)
        try refused(.keptElsewhere)
        for trouble in [CodexExchangeTrouble.signedOut, .same, .unreadable, .otherKind, .codexKeepsTwo, .keptElsewhere, .locked, .notWritten, .brokenOff] {
            XCTAssertFalse(trouble.words.isEmpty)
        }
    }

    /// Codex takes the same locks while it renews a sign-in.
    func testCodexsOwnLockHolds() throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        for name in ["auth.lock", "auth.json.lock"] {
            let descriptor = open(home.appendingPathComponent(name).path, O_CREAT | O_RDWR, 0o600)
            XCTAssertEqual(flock(descriptor, LOCK_EX), 0)
            XCTAssertThrowsError(try exchange.run(arriving: second, leaving: first, isNew: true, wait: 0.1) { _ in }) { XCTAssertEqual($0 as? CodexExchangeTrouble, .locked) }
            XCTAssertEqual(try Data(contentsOf: live), try login("me"))
            close(descriptor)
        }
        XCTAssertNoThrow(try exchange.run(arriving: second, leaving: first, isNew: true))
    }

    func testNobodySignedInLeavesNobody() throws {
        try signIn(second, try login("work"))
        XCTAssertEqual(try exchange.place(for: second, among: []), .nobody)
        try exchange.run(arriving: second, leaving: nil, isNew: false)
        XCTAssertEqual(try places(folder), ["work@example.com": ["/home/.codex/auth.json"]])
    }

    // MARK: Whether Codex is at work

    private func record(_ name: String, _ lines: [String], changed: Date = Date()) throws -> URL {
        let url = home.appendingPathComponent("sessions/2027/01/01/\(name).jsonl")
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        try manager.setAttributes([.modificationDate: changed], ofItemAtPath: url.path)
        return url
    }

    func testAChatIsOpenUntilItsTurnEnds() throws {
        func event(_ type: String) -> String { #"{"timestamp":"2027-01-01T00:00:00Z","type":"event_msg","payload":{"type":"\#(type)","turn_id":"1"}}"# }
        let filler = #"{"type":"response_item","payload":{"text":"\"type\":\"task_complete\" \#(String(repeating: "x", count: 700))"}}"#
        let start = Date(timeIntervalSinceNow: -3600), sessions = home.appendingPathComponent("sessions")
        XCTAssertEqual(CodexRecords.open(in: sessions, since: start), 0, "it was never used")
        let long = try record("long", [event("task_complete"), event("task_started")] + Array(repeating: filler, count: 900))
        _ = try record("done", [event("task_started"), event("task_complete")])
        _ = try record("stopped", [event("turn_started"), event("turn_aborted")])
        _ = try record("before", [event("task_started")], changed: start.addingTimeInterval(-60))
        XCTAssertEqual(CodexRecords.open(in: sessions, since: start), 1, "only the one that goes on, far behind its end")
        // Wherever a piece begins, a mark cut in two is still seen.
        for chunk in [7, 50, 51, 64, 97, 200] { XCTAssertEqual(CodexRecords.isOpen(try record("short", [event("task_complete"), event("task_started"), filler]), chunk: chunk), true, "\(chunk)") }
        XCTAssertEqual(CodexRecords.isOpen(long, chunk: 4096), true)
        XCTAssertEqual(CodexRecords.isOpen(try record("empty", ["{}"])), false)
        XCTAssertNil(CodexRecords.isOpen(home.appendingPathComponent("sessions/none.jsonl")))
    }

    func testWhoseCodexItIs() {
        func process(_ pid: pid_t, _ parent: pid_t, _ path: String, _ started: Double = 100) -> CodexProcesses.Process {
            .init(pid: pid, parent: parent, path: path, started: Date(timeIntervalSince1970: started))
        }
        let app = process(10, 1, "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"), helper = process(11, 10, "/x/Codex (Aperitif)")
        let inside = process(12, 11, "/x/CodexCLI.app/Contents/MacOS/codex", 200), host = process(13, 12, "/x/codex-code-mode-host", 50)
        let shell = process(20, 1, "/bin/zsh"), terminal = process(21, 20, "/opt/homebrew/lib/codex-aarch64-apple-darwin")
        var asked: Date?
        func work(_ all: [CodexProcesses.Process], _ open: Int?) -> CodexWork { CodexProcesses.work(all, apps: [10]) { asked = $0; return open } }
        XCTAssertEqual(work([app, helper, host], 3), .none, "no command of Codex's runs")
        XCTAssertNil(asked)
        XCTAssertEqual(work([app, helper, inside, host], 2), .chats(2))
        XCTAssertEqual(asked, Date(timeIntervalSince1970: 200))
        XCTAssertEqual(work([app, helper, inside], 0), .none)
        XCTAssertEqual(work([app, helper, inside], nil), .unreadable)
        XCTAssertEqual(work([app, helper, inside, shell, terminal], 0), .elsewhere)
        XCTAssertEqual(CodexProcesses.work([inside], apps: []) { _ in 0 }, .elsewhere)
    }

    // MARK: One press

    private final class Stage {
        var isOpen = true, closing = CodexSwitch.Closing.closed, works: [CodexWork] = [.none], log: [String] = []
        var onPause: () -> Void = {}
        var mac: CodexSwitch.Mac {
            CodexSwitch.Mac(isOpen: { self.isOpen },
                            work: { self.works.count > 1 ? self.works.removeFirst() : self.works[0] },
                            close: { self.log.append("close"); if self.closing != .stillOpen { self.isOpen = false }; return self.closing },
                            open: { self.log.append("open"); self.isOpen = true; return true },
                            pause: { self.log.append("pause"); self.onPause(); await Task.yield() })
        }
    }

    /// The command says who is signed in to the folder it is given.
    private func accounts(_ list: [AgentAccount]) throws -> AgentAccounts {
        let script = folder.appendingPathComponent("codex")
        try #"""
        #!/bin/sh
        home="${CODEX_HOME:-$OWN}"
        while read -r line; do
          case "$line" in
          *'"initialize"'*) echo '{"id":0,"result":{}}' ;;
          *account/rateLimits/read*)
            if grep -q refresh_token "$home/auth.json" 2>/dev/null; then echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300}}}}'
            else echo '{"id":1,"error":{"code":-32000,"message":"sign in"}}'; fi ;;
          esac
        done
        """#.write(to: script, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try folders.write(list)
        let environment = ["PATH": "/usr/bin:/bin", "OWN": home.path], command = script.path
        return AgentAccounts(folders: folders, codexHome: home, queue: DispatchQueue(label: "test"), environment: { environment }, commands: { $0 == .codex ? [command] : [] })
    }

    private func until(_ what: String, _ isSo: () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !isSo(), Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(isSo(), what)
    }

    func testExternalLoginRefreshesOwnerWithoutMovingEitherSignIn() async throws {
        let work = AgentAccount(id: second, agent: .codex, name: "Work", email: "work@example.com")
        let original = try login("work"), renewed = try login("work", renewed: 1)
        try signIn(second, original)
        try login("me").write(to: live)
        let accounts = try accounts([work])
        accounts.start()
        defer { accounts.stop() }
        var changes = 0
        accounts.watchCodex { _ in changes += 1 }
        try await until("first owner") { accounts.owners[.codex] == "me@example.com" }
        let initial = changes
        try renewed.write(to: live, options: .atomic)
        try await until("replacement observed without Refresh") { accounts.inCodex?.id == self.second }
        XCTAssertEqual(changes, initial + 1)
        XCTAssertEqual(accounts.titles[.codex], "Codex · Work")
        XCTAssertTrue(accounts.accounts(of: .codex).isEmpty)
        XCTAssertEqual(folders.read(), [work])
        XCTAssertEqual(try Data(contentsOf: live), renewed)
        XCTAssertEqual(try Data(contentsOf: file(second)), original)
        let stage = Stage(), change = CodexSwitch(accounts: accounts, mac: stage.mac)
        change.use(second)
        XCTAssertNil(change.target)
        XCTAssertTrue(stage.log.isEmpty)

        try login("work", renewed: 2).write(to: live, options: .atomic)
        accounts.ask(ifOlderThan: 0)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(changes, initial + 1, "rotation alone is not a change of owner")
        try login("work", renewed: 0, ["tokens": try otherWorkspace()]).write(to: live, options: .atomic)
        accounts.ask(ifOlderThan: 0)
        try await until("same address, another workspace") { accounts.added == [work] && changes == initial + 2 }
        XCTAssertNil(accounts.inCodex)
        try manager.removeItem(at: live)
        try await until("signed out") { accounts.owners[.codex] == nil }
        XCTAssertEqual(accounts.added, [work])
        XCTAssertEqual(try Data(contentsOf: file(second)), original)
    }

    private func otherWorkspace() throws -> [String: Any] {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: login("work")) as? [String: Any])
        var parts = try XCTUnwrap(json["tokens"] as? [String: Any])
        parts["account_id"] = "another-space"
        return parts
    }

    func testOnePressClosesChangesAndOpens() async throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        let work = AgentAccount(id: second, agent: .codex, name: "Work", email: "work@example.com")
        let accounts = try accounts([work]), stage = Stage(), codex = CodexSwitch(accounts: accounts, mac: stage.mac)
        stage.works = [.chats(2), .elsewhere, .none, .chats(1), .none, .none]
        var said: [String] = []
        stage.onPause = { said.append(codex.phase?.words ?? "-") }
        codex.use(second)
        XCTAssertEqual(codex.target, second)
        codex.use(second)
        try await until("it is done") { codex.target == nil }
        XCTAssertEqual(codex.problems, [:])
        XCTAssertEqual(said.prefix(2), ["Waits until Codex is done with 2 chats", "Waits until Codex ends in Terminal or another app"])
        XCTAssertEqual(stage.log, ["pause", "pause", "pause", "pause", "pause", "close", "open"], "quiet twice before it closes, and once each")
        XCTAssertEqual(try Data(contentsOf: live), try login("work"))

        // The one it had is an account now, and both are as they say.
        XCTAssertEqual(accounts.inCodex?.id, second)
        XCTAssertEqual(accounts.titles, [.codex: "Codex · Work"])
        XCTAssertEqual(accounts.added.map(\.name), ["Codex 1"])
        XCTAssertEqual(accounts.added.first?.email, "me@example.com")
        XCTAssertEqual(accounts.owners[.codex], "work@example.com")
        XCTAssertFalse(exchange.isUnderWay)
        XCTAssertEqual(folders.read(), accounts.all)

        // And back, into the folder it came from.
        let back = try XCTUnwrap(accounts.added.first?.id)
        stage.log = []
        codex.use(back)
        try await until("it is back") { codex.target == nil }
        XCTAssertEqual(stage.log, ["close", "open"])
        XCTAssertEqual(try places(folder), ["me@example.com": ["/home/.codex/auth.json"], "work@example.com": ["/accounts/\(second)/auth.json"]])
        XCTAssertEqual(accounts.all.map(\.id).sorted(), [second, back].sorted(), "nobody is added a second time")
        XCTAssertEqual(accounts.titles, [.codex: "Codex 1"])

        // A new start reads the same.
        let again = AgentAccounts(folders: folders, codexHome: home, queue: DispatchQueue(label: "again"), environment: { [:] }, commands: { _ in [] })
        again.start()
        XCTAssertEqual(again.inCodex?.id, back)
        XCTAssertEqual(again.added.map(\.id), [second])
    }

    func testNothingChangesWhenCodexStaysOpenOrTheAccountIsOut() async throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        let out = AgentAccount(id: first, agent: .codex, name: "Out")
        _ = try folders.make(first)
        let accounts = try accounts([out, AgentAccount(id: second, agent: .codex, name: "Work")]), stage = Stage(), codex = CodexSwitch(accounts: accounts, mac: stage.mac)
        func press(_ id: String) async throws -> String? {
            stage.log = []
            codex.use(id)
            try await until("it ends") { codex.target == nil }
            XCTAssertEqual(try places(folder), ["me@example.com": ["/home/.codex/auth.json"], "work@example.com": ["/accounts/\(second)/auth.json"]])
            return codex.problems[id]
        }
        var problem = try await press(first)
        XCTAssertEqual(problem, CodexExchangeTrouble.signedOut.words)
        XCTAssertEqual(stage.log, [], "Codex isn’t closed for it")
        stage.closing = .stillOpen
        problem = try await press(second)
        XCTAssertEqual(problem, "Codex didn’t close, so nothing changed. Close it yourself, then press again.")
        XCTAssertEqual(stage.log, ["close"])
        stage.closing = .commandRuns
        problem = try await press(second)
        XCTAssertEqual(stage.log, ["close", "open"], "its app is there again")
        XCTAssertNotNil(problem)
        stage.works = [.unreadable]
        problem = try await press(second)
        XCTAssertEqual(problem, CodexWork.unreadable.words)
        XCTAssertEqual(stage.log, [])
        // The exchange itself is refused: Codex opens again as it was.
        (stage.works, stage.closing) = ([.none], .closed)
        try login("me", ["other_sessions": [["tokens": [:]]]]).write(to: live)
        codex.use(second)
        try await until("it ends") { codex.target == nil }
        XCTAssertEqual(codex.problems[second], CodexExchangeTrouble.codexKeepsTwo.words)
        XCTAssertEqual(stage.log, ["close", "open"])
        XCTAssertEqual(accounts.all.map(\.id), [first, second])
    }

    func testCalledOffWhileItWaits() async throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        let accounts = try accounts([AgentAccount(id: second, agent: .codex, name: "Work")]), stage = Stage(), codex = CodexSwitch(accounts: accounts, mac: stage.mac)
        stage.works = [.chats(1)]
        codex.use(second)
        try await until("it waits") { codex.phase == .waiting(.chats(1)) }
        codex.cancel()
        XCTAssertNil(codex.target)
        stage.works = [.none]
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(stage.log.filter { $0 != "pause" }, [])
        XCTAssertEqual(try Data(contentsOf: live), try login("me"))
    }

    /// AOM ended in the middle of it: the start puts the list right too.
    func testTheNextStartPutsTheListRight() throws {
        try login("me").write(to: live)
        try signIn(second, try login("work"))
        let work = AgentAccount(id: second, agent: .codex, name: "Work", email: "work@example.com"), made = AgentAccount(id: first, agent: .codex, name: "Codex 1", email: "me@example.com")
        try exchange.run(arriving: second, leaving: first, isNew: true)
        let accounts = try accounts([made, work])
        accounts.start()
        XCTAssertEqual(accounts.inCodex?.id, second)
        XCTAssertEqual(accounts.added.map(\.id), [first])
        XCTAssertFalse(exchange.isUnderWay)
        XCTAssertTrue(manager.fileExists(atPath: file(first).path))
        // Before anything had moved: what was made for it goes again.
        struct Stop: Error {}
        let third = "0000000c"
        try JSONEncoder().encode(CodexExchange.Note(arriving: first, leaving: third, isNew: true)).write(to: folders.root.appendingPathComponent("exchange.json"))
        _ = try folders.make(third)
        try folders.write(accounts.all + [AgentAccount(id: third, agent: .codex, name: "Codex 2")])
        let next = try self.accounts(folders.read())
        next.start()
        XCTAssertEqual(next.all.map(\.id), [first, second])
        XCTAssertEqual(next.inCodex?.id, second)
        XCTAssertFalse(manager.fileExists(atPath: folders.root.appendingPathComponent(third).path))
    }

    // MARK: Figures and words

    func testTheFiguresGoWithTheAccount() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let work = AgentAccount(id: second, agent: .codex, name: "Work"), mine = AgentAccount(id: first, agent: .codex, name: "Codex 1")
        func limit(_ agent: CodingAgent, _ used: Double) -> AgentLimit { AgentLimit(agent: agent, minutes: 300, used: used, resets: now.addingTimeInterval(3_600), seen: now) }
        let moved = AgentLimits.exchanged([limit(.claude, 1), limit(.codex, 90), limit(.codex, 20).of(work)], arriving: work, leaving: mine)
        XCTAssertEqual(moved.map(\.id), ["claude.300", "codex.300", "codex.#\(first).300"])
        XCTAssertEqual(moved.map(\.used), [1, 20, 90])
        XCTAssertEqual(moved.map(\.owner), ["Claude Code", "Codex", "Codex 1"])
        XCTAssertEqual(AgentLimits.exchanged(["claude.300": 1, "codex.300": 90, "codex.#\(second).300": 20], arriving: second, leaving: first),
                       ["claude.300": 1, "codex.300": 20, "codex.#\(first).300": 90])
        XCTAssertEqual(AgentLimits.exchanged(["codex.300": 90], arriving: second, leaving: nil), [:])
        let cell = try XCTUnwrap(AOMAgentUsage.cells(moved, troubles: [:], present: [], titles: [.codex: "Codex · Work"], now: now).first { $0.agent == .codex })
        XCTAssertEqual(cell.title, "Codex · Work")
        XCTAssertTrue(cell.help.hasPrefix("Codex · Work"))
        // A list an older AOM wrote.
        let old = Data(#"[{"agent":"codex","id":"0000000a","name":"Work"}]"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode([AgentAccount].self, from: old), [AgentAccount(id: first, agent: .codex, name: "Work")])
        XCTAssertEqual(AgentAccount.firstName(among: [mine]), "Codex 2")
    }
}

extension AOM918CodexSwitchTests {
    func testOwnerWithoutAdditionalAccountsUsesCommandAndCoalescesRefresh() async throws {
        // No real Codex or credentials: a synthetic identity source and a marker
        // whose replacement stands for an external login event.
        let queue = DispatchQueue(label: "test.owner.single")
        let reads = AOMLocked(0), value = AOMLocked<CodexWho.Owner?>(.named("first@example.com"))
        let accounts = AgentAccounts(folders: folders, codexHome: home, queue: queue, environment: { [:] },
                                     commands: { $0 == .codex ? ["/usr/bin/true"] : [] },
                                     readStandalone: { _, _ in reads.withValue { $0 += 1 }; return value.value })
        accounts.start()
        defer { accounts.stop() }
        var changes = 0
        queue.suspend()
        accounts.watchCodex { _ in changes += 1 }
        for _ in 0..<20 { accounts.ask(ifOlderThan: 0) }
        queue.resume()
        try await until("latest owner from the coalesced refresh") { accounts.owners[.codex] == "first@example.com" }
        XCTAssertEqual(reads.value, 2)
        XCTAssertEqual(changes, 0)
        value.withValue { $0 = .named("second@example.com") }
        try Data("event only".utf8).write(to: live, options: .atomic)
        try await until("external owner observed with no added accounts") { accounts.owners[.codex] == "second@example.com" }
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(accounts.all.isEmpty)
        XCTAssertNil(accounts.inCodex)
        value.withValue { $0 = nil }
        accounts.ask(ifOlderThan: 0)
        try await until("unavailable answer shown as unknown") { accounts.owners[.codex] == nil }
        XCTAssertEqual(changes, 1, "unavailable is not a confirmed sign-out")
        value.withValue { $0 = .signedOut }
        accounts.ask(ifOlderThan: 0)
        try await until("confirmed sign-out invalidates the prior owner's reading") { changes == 2 }
    }

    func testAccountReadDistinguishesNoReplyFromSignOutAndNamedAccount() {
        func owner(_ result: [String: Any], id: Int = 1) -> CodexWho.Owner? {
            var who = CodexWho()
            _ = who.hear(["id": id, "result": result])
            return who.owner
        }
        XCTAssertNil(owner([:]))
        XCTAssertNil(owner(["account": ["type": "chatgpt"]]))
        XCTAssertNil(owner(["account": NSNull()], id: 2))
        XCTAssertEqual(owner(["account": NSNull()]), .signedOut)
        XCTAssertEqual(owner(["account": ["type": "chatgpt", "email": "Me@Example.com"]]), .named("me@example.com"))
        XCTAssertEqual(owner(["account": ["type": "apiKey"]]), .other)
    }
}

extension AOM918CodexSwitchTests {
    func testExternalOwnerAlertsFollowAliasesButNotOtherAgents() {
        let before = ["codex.300": 90, "codex.#aa.300": 70, "codex.#bb.300": 100, "codex.#other.300": 42,
                      "antigravity.300": 71, "claude.300": 75]
        let next = AgentLimits.ownerChanged(before, leaving: "aa", arriving: "bb")
        XCTAssertEqual(next, ["codex.300": 100, "codex.#aa.300": 90, "codex.#other.300": 42,
                              "antigravity.300": 71, "claude.300": 75])
        let unknown = AgentLimits.ownerChanged(before, leaving: nil, arriving: nil)
        XCTAssertNil(unknown["codex.300"])
        XCTAssertEqual(unknown.count, before.count - 1)
    }
}
