import AOMCore
import AppKit

/// 9.18: Codex works with another account after one press. Codex's app has no
/// way to do that yet, so it is closed, the two sign-ins change places
/// (`CodexExchange`) and it opens again. What Codex has under way is never cut
/// off: the change waits for it. Nothing here happens by itself, least of all
/// at a limit.
@MainActor
final class CodexSwitch: ObservableObject {
    static let shared = CodexSwitch()

    enum Phase: Equatable {
        case waiting(CodexWork), checking, closing, changing, opening

        var words: String {
            switch self {
            case .waiting(let work): work.words
            case .checking: "Checking this account…"
            case .closing: "Closing Codex…"
            case .changing: "Changing the account…"
            case .opening: "Opening Codex…"
            }
        }

        /// From then on it goes to its end.
        var canCancel: Bool { switch self { case .waiting, .checking: true; default: false } }
    }

    enum Closing: Equatable, Sendable { case closed, stillOpen, commandRuns }

    /// What it needs of the Mac. Tests hand in their own.
    struct Mac {
        var isOpen: @MainActor () -> Bool
        var work: @MainActor () async -> CodexWork
        var close: @MainActor () async -> Closing
        var open: @MainActor () async -> Bool
        /// Between two looks while it waits.
        var pause: @MainActor () async -> Void
    }

    /// The account Codex is to work with next.
    @Published private(set) var target: String?
    @Published private(set) var phase: Phase?
    /// Why it came to nothing, and what to do next.
    @Published private(set) var problems: [String: String] = [:]
    private let accounts: AgentAccounts
    private let mac: Mac
    /// Which press is under way; another number calls it off.
    private var turn = 0

    init(accounts: AgentAccounts? = nil, mac: Mac? = nil) { (self.accounts, self.mac) = (accounts ?? .shared, mac ?? .this) }

    /// One press. A second one while it waits changes nothing.
    func use(_ id: String) {
        guard target == nil, !PresetManager.isUIPreview, let account = accounts.accounts(of: .codex).first(where: { $0.id == id }) else { return }
        turn += 1
        (target, phase) = (id, .checking)
        problems.removeAll()
        let turn = turn
        Task {
            let problem = await run(account, turn)
            guard turn == self.turn else { return }
            (target, phase) = (nil, nil)
            if let problem { problems[id] = problem }
        }
    }

    func cancel() {
        guard phase?.canCancel == true else { return }
        turn += 1
        (target, phase) = (nil, nil)
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    /// For the pictures AOM takes of itself.
    func showSample(_ id: String, _ phase: Phase) { if PresetManager.isUIPreview { (target, self.phase) = (id, phase) } }
    #endif

    /// nil: done, or called off.
    private func run(_ account: AgentAccount, _ turn: Int) async -> String? {
        repeat {
            if let problem = await waitForQuiet(turn) { return problem }
            if turn != self.turn { return nil }
            phase = .checking
            // Codex isn't closed for an account it couldn't work with.
            if await accounts.isSignedOut(account.id) { return CodexExchangeTrouble.signedOut.words }
            if turn != self.turn { return nil }
            // Something may have begun while the maker was asked.
        } while await mac.work() != .none
        if turn != self.turn { return nil }

        let wasOpen = mac.isOpen()
        phase = .closing
        switch await mac.close() {
        case .closed: break
        case .stillOpen: return "Codex didn’t close, so nothing changed. Close it yourself, then press again."
        case .commandRuns:
            if wasOpen { _ = await mac.open() }
            return "A Codex command went on after its app had closed, so nothing changed. Press again once it has ended."
        }
        phase = .changing
        do { try await accounts.exchange(account.id) } catch {
            if wasOpen { _ = await mac.open() }
            return (error as? CodexExchangeTrouble ?? .notWritten).words
        }
        phase = .opening
        guard await mac.open() else { return "Codex has this account now, but didn’t open. Open it from the Dock or Applications." }
        AOMExtraNotice.say("Codex works with \(account.title)", account.email ?? "", symbol: "person.crop.circle.badge.checkmark", key: "codexSwitch", for: 4)
        return nil
    }

    /// One queued message after the other: once it was at work, quiet means quiet twice.
    private func waitForQuiet(_ turn: Int) async -> String? {
        var waited = false, quiet = 0
        while turn == self.turn {
            let work = await mac.work()
            if turn != self.turn { break }
            switch work {
            case .none:
                quiet += 1
                if !waited || quiet > 1 { return nil }
            case .unreadable: return work.words
            case .chats, .elsewhere:
                (waited, quiet) = (true, 0)
                if phase != .waiting(work) { phase = .waiting(work) }
            }
            await mac.pause()
        }
        return nil
    }
}

// MARK: This Mac

extension CodexSwitch.Mac {
    @MainActor static var this: CodexSwitch.Mac {
        CodexSwitch.Mac(
            isOpen: { !CodexProcesses.apps.isEmpty },
            work: {
                let apps = Set(CodexProcesses.apps.map(\.processIdentifier))
                return await CodexProcesses.onAskQueue { CodexProcesses.work(apps: apps) }
            },
            close: {
                let apps = CodexProcesses.apps
                for app in apps { app.terminate() }
                // It may ask something first; then it is the person's to answer.
                for _ in 0..<80 where !apps.allSatisfy(\.isTerminated) { try? await Task.sleep(nanoseconds: 250_000_000) }
                guard CodexProcesses.apps.isEmpty else { return .stillOpen }
                let isQuiet = await CodexProcesses.onAskQueue {
                    for _ in 0..<40 {
                        if CodexProcesses.all().isEmpty { return true }
                        usleep(250_000)
                    }
                    return false
                }
                return isQuiet ? .closed : .commandRuns
            },
            open: {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: CodingAgent.codex.appID) else { return false }
                return (try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())) != nil
            },
            pause: { try? await Task.sleep(nanoseconds: 5_000_000_000) })
    }
}

/// The Codex commands that run now: the ones in its app, in Terminal, in an editor.
enum CodexProcesses {
    struct Process: Equatable { let pid: pid_t, parent: pid_t, path: String, started: Date }

    @MainActor static var apps: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: CodingAgent.codex.appID).filter { !$0.isTerminated }
    }

    /// AOM's own questions go one after the other there, so none of them runs meanwhile.
    static func onAskQueue<Value: Sendable>(_ work: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { done in AgentLimitsMonitor.askQueue.async { done.resume(returning: work()) } }
    }

    /// `codex`, and as it is called where it comes for one kind of Mac. Not
    /// `codex-code-mode-host` and the like, which have no sign-in.
    static func isCommand(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        return name == "codex" || name.hasPrefix("codex-") && name.hasSuffix("-apple-darwin")
    }

    static func all() -> [Process] { everything().filter { isCommand($0.path) } }

    private static func everything() -> [Process] {
        let own = getuid()
        return PaletteProcesses.allPIDs().compactMap { pid in
            guard let info = PaletteProcesses.bsd(pid), info.uid == own, !info.zombie, let path = PaletteProcesses.path(pid) else { return nil }
            return Process(pid: pid, parent: info.ppid, path: path, started: Date(timeIntervalSince1970: Double(info.started) / 1_000_000))
        }
    }

    static func work(apps: Set<pid_t>) -> CodexWork {
        let sessions = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true)
        return work(everything(), apps: apps) { CodexRecords.open(in: sessions, since: $0) }
    }

    /// Pure but for `records`. No command, no work; one that no app of Codex's
    /// began is somebody else's to end.
    static func work(_ all: [Process], apps: Set<pid_t>, records: (Date) -> Int?) -> CodexWork {
        let commands = all.filter { isCommand($0.path) }
        guard let first = commands.map(\.started).min() else { return .none }
        let parents = Dictionary(all.map { ($0.pid, $0.parent) }, uniquingKeysWith: { one, _ in one })
        func isInApp(_ pid: pid_t) -> Bool {
            var pid = pid, steps = 0
            while let parent = parents[pid], steps < 32 {
                if apps.contains(parent) { return true }
                (pid, steps) = (parent, steps + 1)
            }
            return false
        }
        guard commands.allSatisfy({ isInApp($0.pid) }) else { return .elsewhere }
        guard let open = records(first) else { return .unreadable }
        return open > 0 ? .chats(open) : .none
    }
}
