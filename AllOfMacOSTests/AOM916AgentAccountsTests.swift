import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.16: several accounts of one agent, and the short way to their usage. A
/// script stands in for the agent's command; nobody is signed in to anything.
@MainActor
final class AOM916AgentAccountsTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var folders: AgentAccountFolders { AgentAccountFolders(root: folder.appendingPathComponent("accounts", isDirectory: true)) }
    private var log: String { (try? String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8)) ?? "" }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("home/.codex"), withIntermediateDirectories: true)
        try "mine".write(to: folder.appendingPathComponent("home/.codex/auth.json"), atomically: true, encoding: .utf8)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    /// What `codex` does, as far as AOM asks it: a sign-in that waits for a
    /// file named go, and answers from the folder it is given.
    private func accounts() throws -> AgentAccounts {
        let script = folder.appendingPathComponent("codex")
        try #"""
        #!/bin/sh
        home="${CODEX_HOME:-$OWN}"
        echo "$1 $home ${OPENAI_API_KEY:-none}" >> "$T/log"
        case "$1" in
        login)
          echo "Go to https://auth.openai.com/oauth/authorize?x=1 to sign in"
          while [ ! -f "$T/go" ]; do sleep 0.05; done
          word="$(cat "$T/go")"; rm -f "$T/go"
          [ "$word" = no ] && exit 1
          echo "$word" > "$home/who" ;;
        logout) echo "had $(cat "$home/who")" >> "$T/log"; rm -f "$home/who" ;;
        app-server)
          while read -r line; do
            case "$line" in
            *'"initialize"'*) echo '{"id":0,"result":{}}' ;;
            *account/read*) echo "{\"id\":1,\"result\":{\"account\":{\"type\":\"chatgpt\",\"email\":\"$(cat "$home/who")\"}}}" ;;
            *account/rateLimits/read*)
              if [ -f "$home/who" ]; then echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":42,"windowDurationMins":300}}}}'
              else echo '{"id":1,"error":{"code":-32000,"message":"sign in"}}'; fi ;;
            esac
          done ;;
        esac
        """#.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try "me@example.com\n".write(to: folder.appendingPathComponent("home/.codex/who"), atomically: true, encoding: .utf8)
        let environment = ["PATH": "/usr/bin:/bin", "T": folder.path, "OWN": folder.appendingPathComponent("home/.codex").path, "OPENAI_API_KEY": "k"], command = script.path
        let accounts = AgentAccounts(folders: folders, queue: DispatchQueue(label: "test"), environment: { environment }, commands: { $0 == .codex ? [command] : [] })
        accounts.start()
        return accounts
    }

    private func go(_ word: String) throws { try word.write(to: folder.appendingPathComponent("go"), atomically: true, encoding: .utf8) }

    private func until(_ what: String, _ seconds: TimeInterval = 20, _ isSo: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !isSo(), Date() < end { try await Task.sleep(nanoseconds: 30_000_000) }
        XCTAssertTrue(isSo(), what)
    }

    // MARK: Adding, asking, taking away

    func testOnePressAddsAnAccountAndItsFiguresComeByThemselves() async throws {
        let accounts = try accounts()
        XCTAssertTrue(accounts.canAdd(.codex))
        XCTAssertFalse(accounts.canAdd(.antigravity))
        XCTAssertFalse(accounts.canAdd(.claude), "its command isn’t here")
        accounts.add(.antigravity)
        XCTAssertTrue(accounts.all.isEmpty)
        accounts.add(.codex)
        let id = try XCTUnwrap(accounts.all.first?.id)
        XCTAssertEqual(accounts.all.map(\.title), ["Codex 2"])
        XCTAssertTrue(folders.read().isEmpty, "nobody has signed in yet")
        try await until("its page is known") { if case .browser(.some) = accounts.state(of: id).step { true } else { false } }
        try go("work@example.com")
        try await until("its figures are asked for") { accounts.all.first?.email != nil && accounts.state(of: id) == .init() && self.log.components(separatedBy: "app-server").count >= 4 }
        XCTAssertEqual(accounts.all.first?.email, "work@example.com")
        XCTAssertEqual(accounts.owners[.codex], "me@example.com")
        XCTAssertEqual(folders.read(), accounts.all)
        let own = try XCTUnwrap(folders.folder(of: id))
        XCTAssertTrue(log.contains("login \(own.path) none"), "in its own folder, without Terminal’s key")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: own.path)[.posixPermissions] as? Int, 0o700)

        accounts.rename(id, "  Work  ")
        XCTAssertEqual(accounts.all.first?.title, "Codex · Work")
        accounts.rename(id, "  ")
        XCTAssertEqual(folders.read().first?.name, "Work", "an empty name changes nothing")

        accounts.remove(id)
        XCTAssertTrue(accounts.all.isEmpty)
        try await until("its folder goes") { !FileManager.default.fileExists(atPath: own.path) }
        XCTAssertTrue(log.contains("logout \(own.path) none\nhad work@example.com"), "the command ends its sign-in first")
        XCTAssertTrue(folders.read().isEmpty)
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("home/.codex/auth.json"), encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("home/.codex/who"), encoding: .utf8), "me@example.com\n", "Codex itself stays signed in")
    }

    func testASignInThatCameToNothingSaysWhatToDo() async throws {
        let accounts = try accounts()
        accounts.add(.codex)
        let id = try XCTUnwrap(accounts.all.first?.id)
        try go("no")
        try await until("it failed") { accounts.state(of: id).problem != nil }
        XCTAssertEqual(accounts.state(of: id).problem, "The sign-in didn’t finish. Press Sign In to open the page again.")
        let cell = try XCTUnwrap(AOMAgentUsage.cells(of: accounts.all, [], states: accounts.states, now: Date()).first)
        XCTAssertTrue(cell.signsIn)
        XCTAssertEqual(cell.reason, accounts.state(of: id).problem)
        XCTAssertTrue(folders.read().isEmpty)
        // A second press takes up the same row.
        accounts.add(.codex)
        XCTAssertEqual(accounts.all.map(\.id), [id])
        try await until("it runs again") { self.log.components(separatedBy: "login").count >= 3 }
        accounts.cancel(id)
        try await until("called off, it leaves nothing") { accounts.all.isEmpty }
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(folders.folder(of: id)).path))
        XCTAssertEqual(AgentSetUp.words(.stopped, calledOff: false), "Nobody signed in within 15 minutes. Press Sign In to open the page again.")
        XCTAssertNil(AgentSetUp.words(.signedIn, calledOff: false))
    }

    /// The browser is often signed in to the account the agent has already.
    func testTheSameAccountTwiceIsSaid() async throws {
        let accounts = try accounts()
        accounts.add(.codex)
        let id = try XCTUnwrap(accounts.all.first?.id)
        try go("ME@example.com")
        try await until("it is noticed") { accounts.state(of: id).problem != nil }
        XCTAssertTrue(accounts.state(of: id).problem?.hasPrefix("The same account as Codex on this Mac.") == true)
    }

    func testOnlyAOMsOwnFoldersEverGo() throws {
        let folders = folders, manager = FileManager.default
        for bad in ["", "..", "../home", "home/.codex", "ABCDEF01", "0000000", "000000000", "0000000g"] {
            XCTAssertNil(folders.folder(of: bad), bad)
            XCTAssertThrowsError(try folders.remove(bad), bad)
        }
        // A link in its place goes; what it points to stays.
        try manager.createDirectory(at: folders.root, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: folders.root.appendingPathComponent("0000000a"), withDestinationURL: folder.appendingPathComponent("home/.codex"))
        try folders.remove("0000000a")
        XCTAssertTrue(manager.fileExists(atPath: folder.appendingPathComponent("home/.codex/auth.json").path))
        XCTAssertNoThrow(try folders.remove("0000000a"), "gone already")
        // A sign-in nobody finished before AOM quit.
        _ = try folders.make("0000000b")
        try folders.write([AgentAccount(id: "0000000c", agent: .claude, name: "Work")])
        try manager.createDirectory(at: folders.root.appendingPathComponent("notes"), withIntermediateDirectories: true)
        XCTAssertEqual(folders.unfinished(folders.read()), ["0000000b"])
        // While the list can't be read, every folder may be one of its accounts.
        let list = folders.root.appendingPathComponent("accounts.json")
        try Data("{".utf8).write(to: list)
        XCTAssertEqual(folders.read(), [])
        XCTAssertEqual(folders.unfinished([]), [])
        try folders.write([AgentAccount(id: "0000000d", agent: .codex, name: "Home")])
        XCTAssertEqual(folders.read().map(\.name), ["Home"])
        XCTAssertEqual(folders.unfinished(folders.read()), [], "the list that couldn’t be read is kept beside the new one")
        XCTAssertEqual(try Data(contentsOf: folders.root.appendingPathComponent("accounts-unreadable.json")), Data("{".utf8))
    }

    // MARK: Names and figures

    func testAccountsHaveAPlaceAndANameOfTheirOwn() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = AgentAccountFolders.newID(at: now, among: []), second = AgentAccountFolders.newID(at: now, among: [first])
        XCTAssertTrue(AgentAccountFolders.isID(first))
        XCTAssertLessThan(first, second)
        let two = AgentAccount(id: first, agent: .codex, name: "Codex 2")
        XCTAssertEqual(AgentAccount.freeName(for: .codex, among: [two]), "Codex 3")
        XCTAssertEqual(AgentAccount.freeName(for: .claude, among: [two]), "Claude 2")
        XCTAssertEqual(AgentAccount(id: second, agent: .claude, name: "Work").title, "Claude · Work")
        XCTAssertEqual(CodingAgent.allCases.filter(\.takesAccounts), [.claude, .codex])
        XCTAssertTrue(CodingAgent.allCases.allSatisfy { $0.takesAccounts == ($0.oneAccountReason == nil) })
        XCTAssertEqual(AgentIdentity.claude(Data(#"{"loggedIn":true,"email":"a@b.co"}"#.utf8)), "a@b.co")
        XCTAssertNil(AgentIdentity.claude(Data(#"{"loggedIn":false}"#.utf8)))
    }

    func testAnAccountsLimitsStandApart() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000), work = AgentAccount(id: "0000000a", agent: .codex, name: "Work")
        func limit(_ used: Double, _ minutes: Int = 300) -> AgentLimit { AgentLimit(agent: .codex, minutes: minutes, used: used, resets: now.addingTimeInterval(3_600), seen: now) }
        XCTAssertEqual(limit(1).id, "codex.300", "what was told of the agent before still holds")
        let all = AgentLimits.merged([limit(90)], [limit(20).of(work), limit(5, 10_080).of(work)])
        XCTAssertEqual(all.map(\.id), ["codex.300", "codex.#0000000a.300", "codex.#0000000a.10080"])
        XCTAssertEqual(all.map(\.owner), ["Codex", "Codex · Work", "Codex · Work"])
        XCTAssertEqual(AgentLimits.answered(all, by: .codex, [limit(91)]).map(\.used), [91, 20, 5], "an answer of Codex leaves the account’s alone")
        XCTAssertEqual(AgentLimits.answered(all, by: .codex, account: work.id, [limit(30).of(work)]).map(\.used), [90, 30])
        XCTAssertEqual(AgentLimits.rings(all, at: now), [AgentRing(agent: .codex, percent: 90)], "beside AOM’s icon is the one Codex works with")
        let cells = AOMAgentUsage.cells(all, troubles: [:], present: [], now: now) + AOMAgentUsage.cells(of: [work], all, states: [:], now: now)
        XCTAssertEqual(cells.map(\.id), ["codex", "codex.#0000000a"])
        XCTAssertEqual(cells.map(\.percent), [90, 20])
        let unread = AgentAccount(id: "0000000b", agent: .claude, name: "Claude 2")
        let more = AOMAgentUsage.cells(of: [unread], [], states: [unread.id: .init(trouble: .signedOut)], now: now)
        XCTAssertEqual(more.map(\.word), ["Sign In"], "never 0 %")
        XCTAssertEqual(AOMAgentUsage.ranked(more + [cells[1], cells[0]]).map(\.title), ["Codex", "Codex · Work", "Claude 2"])
        XCTAssertEqual(AOMAgentUsage.inOrder(cells + more).map(\.title), ["Claude 2", "Codex", "Codex · Work"])
    }

    // MARK: The way there

    func testUsageShowsByItselfUntilSomebodySaysNo() throws {
        let name = "aom-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name)), key = AOMExtra.agentLimits.key
        defer { defaults.removePersistentDomain(forName: name) }
        AgentLimitsMonitor.showByItself(in: defaults) { _ in false }
        XCTAssertNil(defaults.object(forKey: key), "no agent on this Mac")
        AgentLimitsMonitor.showByItself(in: defaults) { $0 == .codex }
        XCTAssertTrue(defaults.bool(forKey: key))
        defaults.set(false, forKey: key)
        AgentLimitsMonitor.showByItself(in: defaults) { _ in true }
        XCTAssertFalse(defaults.bool(forKey: key), "switched off, it stays off")
    }

    /// Four agents and the added accounts stay on the one line of the panel,
    /// and its list stays as wide as the panel.
    func testTheLineAndTheListFitThePanel() {
        let now = Date(), room = AOMSize.menuPanelWidth - AOMSpace.x3 * 2
        let accounts = [AgentAccount(id: "0000000a", agent: .codex, name: "The account of the whole department for Mondays"), AgentAccount(id: "0000000b", agent: .claude, name: "Claude 2")]
        let limits = [300, 10_080].map { AgentLimit(agent: .codex, minutes: $0, used: 100, resets: now.addingTimeInterval(90_000), seen: now).of(accounts[0]) }
        let cells = AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
            + AOMAgentUsage.cells(of: accounts, limits, states: [accounts[1].id: .init(problem: "The sign-in didn’t finish. Press Sign In to open the page again.", isNew: true)], now: now)
        func size<V: View>(_ view: V) -> CGSize { NSHostingView(rootView: view.frame(width: room)).fittingSize }
        func own<V: View>(_ view: V) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
        let agents = cells.filter { $0.account == nil }
        XCTAssertEqual(size(AOMAgentUsageLine(cells: cells, open: {}, refresh: {})).height, size(AOMAgentUsageLine(cells: agents, open: {}, refresh: {})).height, accuracy: 0.5)
        let rings = agents.enumerated().map { own(AOMAgentRingCell(cell: $0.element, isNarrow: true, hasTitles: $0.offset == 0)) }.reduce(0, +)
            + own(AOMAgentRingCell(cell: cells[4], isNarrow: true, hasTitles: false, more: 2))
        XCTAssertLessThanOrEqual(rings + AOMSpace.x2 * 4, room - AOMSpace.x1 * 2, "with air between the figures of two neighbours")
        for cell in cells {
            XCTAssertLessThanOrEqual(own(AOMAgentUsageListRow(cell: cell, isOpen: false, press: {}).frame(maxWidth: room - AOMSpace.x3 * 2)), room - AOMSpace.x3 * 2 + 0.5, cell.title)
        }
        let list = AOMAgentUsageList(cells: cells, selected: .constant(nil), refresh: {}, close: {}, open: {})
        XCTAssertLessThanOrEqual(own(list.frame(maxWidth: room - AOMSpace.x3 * 2)), room - AOMSpace.x3 * 2 + 0.5)
        XCTAssertLessThanOrEqual(own(AOMAddAccountLine { Color.clear.frame(width: AOMIcon.hitArea) }.controlSize(.small)), room - AOMSpace.x3 * 2)
    }

    func testTheTileDoesItInPlace() {
        let off = AOMAgentLimitsTileHost.state([], isOn: false)
        XCTAssertEqual([off.word, off.subtitle], ["Off", "Press to turn on"])
        XCTAssertFalse(AOMAgentUsageList.takeWish())
        AOMAgentLimitsTileHost.state([], isOn: true).run()
        XCTAssertTrue(AOMAgentUsageList.takeWish(), "the list of the accounts, not Settings")
        XCTAssertTrue(AOMSettingsLink.rows.contains(AOMSettingsLink.agentAccounts))
    }
}
