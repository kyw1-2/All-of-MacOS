import AOMCore
import SwiftUI

/// 9.4 (new feature 1), in Settings › AI: a bar for each limit. 9.5.2: and
/// beside an agent that tells nothing, the button that sets it up.
struct AgentLimitsRows: View {
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared
    @AppStorage private var isOn: Bool

    init() { _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key) }

    var body: some View {
        TimelineView(.everyMinute) { time in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(agents, id: \.self) { agent in
                    let limits = monitor.limits.filter { $0.agent == agent && $0.account == nil }
                    AOMSettingRow(accounts.titles[agent] ?? agent.name, detail: detail(agent, limits, now: time.date), indent: true) {
                        VStack(alignment: .trailing, spacing: AOMSpace.x2) {
                            ForEach(limits) { bar($0, now: time.date) }
                            if isOn { AgentSetUpButtons(agent: agent, trouble: hasReading(limits, now: time.date) ? nil : monitor.troubles[agent], step: setUp.steps[agent]) }
                        }
                    }
                    ForEach(accounts.accounts(of: agent)) { account in
                        let own = monitor.limits.filter { $0.account == account.id }
                        AgentAccountRow(account: account, detail: detail(account, own, now: time.date)) { ForEach(own) { bar($0, now: time.date) } }
                    }
                }
                if isOn {
                    AOMAddAccountLine {
                        Button(monitor.isAsking ? "Asking…" : "Refresh") { monitor.askAll(ifOlderThan: 0) }.disabled(monitor.isAsking)
                    }
                    .controlSize(.small)
                    .padding(.leading, AOMSpace.x4)
                    .padding(.vertical, AOMSpace.x1)
                }
            }
        }
        .onAppear { monitor.askAll() }
    }

    private func detail(_ account: AgentAccount, _ limits: [AgentLimit], now: Date) -> String? {
        let state = accounts.state(of: account.id)
        guard isOn else { return "Off" }
        if let step = state.step { return AgentSetUp.words(step) }
        if let problem = state.problem { return problem }
        if hasReading(limits, now: now) { return [account.email, pace(limits, now: now)].compactMap { $0 }.joined(separator: " · ") }
        return state.isAsking ? "Asking…" : state.trouble.map { AgentLimitsMonitor.words($0, of: account.agent) } ?? AOMAgentUsage.reason(limits, now: now)
    }

    /// DeepSeek Harness only once its add-on told something: there is nothing to set up.
    private var agents: [CodingAgent] {
        let told = Set(monitor.limits.map(\.agent))
        return CodingAgent.allCases.filter { $0 != .harness || told.contains($0) }
    }

    private func hasReading(_ limits: [AgentLimit], now: Date) -> Bool { AgentLimits.tightest(limits.filter { !$0.isStale(at: now) }, at: now) != nil }

    private func detail(_ agent: CodingAgent, _ limits: [AgentLimit], now: Date) -> String? {
        guard isOn else { return "Off" }
        if let step = setUp.steps[agent] { return AgentSetUp.words(step) }
        if hasReading(limits, now: now) { return pace(limits, now: now) }
        if let problem = setUp.problems[agent] { return problem }
        guard let trouble = monitor.troubles[agent] else { 
            return monitor.asking.contains(agent) ? "Asking…" : limits.isEmpty && !monitor.present.contains(agent) ? "Not on this Mac" : AOMAgentUsage.reason(limits, now: now)
        }
        return AgentLimitsMonitor.words(trouble, of: agent)
    }

    /// Only what goes on being used at the present pace.
    private func pace(_ limits: [AgentLimit], now: Date) -> String? {
        for limit in limits where !limit.isOver(at: now) {
            if let end = AgentLimits.runsOut(monitor.paces[limit.id] ?? [], resets: limit.resets, now: now) {
                return "At this pace the \(limit.name) is reached at \(AgentLimitsMonitor.clock(end, now: now))"
            }
        }
        return limits.compactMap { AgentLimitsMonitor.age($0, now: now) }.first.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    private func bar(_ limit: AgentLimit, now: Date) -> some View {
        let isOver = limit.isOver(at: now), words = (limit.isStale(at: now) && !isOver ? "Last read: " : "") + AgentLimitsMonitor.words(limit, now: now)
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                Text([limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst)
                Spacer(minLength: AOMSpace.x2)
                Text(words).foregroundStyle(limit.isReached && !isOver ? AOMColor.warningText : AOMColor.textGuide).monospacedDigit()
            }
            .font(AOMFont.caption)
            ProgressView(value: isOver ? 0 : min(1, limit.used / 100))
                .controlSize(.small)
                .tint(limit.used >= 90 ? AOMColor.warning : AOMColor.accent)
                .labelsHidden()
        }
        .frame(width: AOMSize.agentLimitBar)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.owner), \(limit.name)")
        .accessibilityValue([words, AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", "))
    }
}

/// An added account: its name is a person's to give, and it goes from here.
private struct AgentAccountRow<Bars: View>: View {
    let account: AgentAccount
    let detail: String?
    @ViewBuilder let bars: () -> Bars
    @State private var name = ""
    @FocusState private var isNaming: Bool
    @ObservedObject private var accounts = AgentAccounts.shared
    /// Nobody is signed in to it: then only Sign In helps.
    private var isOut: Bool {
        let state = accounts.state(of: account.id)
        return state.isNew || state.step != nil || state.trouble == .signedOut
    }

    var body: some View {
        AOMSettingRow(account.title, detail: detail, indent: true) {
            VStack(alignment: .trailing, spacing: AOMSpace.x2) {
                TextField("Name", text: $name, prompt: Text(account.name))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: AOMSize.agentLimitBar)
                    .focused($isNaming)
                    .onSubmit(keep)
                    .accessibilityLabel("Name of \(account.title)")
                bars()
                if account.agent == .codex, !isOut { AOMCodexUseButton(account: account) }
                AgentAccountButtons(account: account)
            }
        }
        .onAppear { name = account.name }
        .onChange(of: account.name) { _, new in if !isNaming { name = new } }
        .onChange(of: isNaming) { _, naming in if !naming { keep() } }
    }

    private func keep() {
        AgentAccounts.shared.rename(account.id, name)
        name = AgentAccounts.shared.all.first { $0.id == account.id }?.name ?? account.name
    }
}

/// What helps an agent that tells nothing: one button, and while its sign-in is
/// open in the browser, the page again and a way out.
struct AgentSetUpButtons: View {
    let agent: CodingAgent
    let trouble: AgentTrouble?
    let step: AgentSetUp.Step?

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if let step {
                if case .browser(let page?) = step { Button("Open Page Again") { NSWorkspace.shared.open(page) } }
                Button("Cancel") { AgentSetUp.shared.cancel(agent) }
            } else if let title = AgentSetUp.actionTitle(trouble, of: agent) {
                Button(title) { AgentSetUp.shared.begin(agent) }.accessibilityLabel("\(title), \(agent.name)").help(help)
            } else if agent == .claude, FileManager.default.fileExists(atPath: ClaudeAppLink.signInMark.path) {
                Button("Sign Out") { AgentSetUp.shared.signOutOfClaude() }
                    .help("Ends the sign-in made here. The Claude app and Claude Code in Terminal stay signed in.")
            }
        }
        .controlSize(.small)
    }

    private var help: String {
        if trouble == .missing || trouble == .old { return AgentLimitsMonitor.words(trouble ?? .missing, of: agent) }
        return switch agent {
        case .claude: "Opens Claude’s sign-in in your browser. Claude Code keeps it in your keychain, apart from the one in Terminal, and AOM asks it for your limits. AOM sees no password and no token."
        case .codex: "Opens ChatGPT’s sign-in in your browser. Codex keeps it, and AOM asks Codex for your limits. AOM sees no password and no token."
        case .antigravity: "Opens Google’s sign-in in your browser. Google Cloud isn’t needed. AOM sees no password and no token."
        case .harness: ""
        }
    }
}

/// Installing the extension and receiving a reading are separate steps.
struct ClaudeAppRow: View {
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    private var isConnected: Bool { monitor.claudeInstalled }
    private var linkDetail: String {
        if !isConnected { return "Optional · Update after each reply in Claude Code" }
        return monitor.claudeReceived ? "Usage received from Claude Code" : "Connected · Updates after the next reply in a new Code conversation"
    }
    @State private var trouble: String?

    var body: some View {
        AOMSettingRow("Claude desktop updates",
                      detail: trouble ?? linkDetail,
                      indent: true,
                      help: "Connect puts a small extension into ~/.claude/skills/\(ClaudeExtension.name). Claude Code loads it in the app’s Code tab and in Terminal, and after an answer it writes your plan’s two percentages, and when each begins anew, into a file for AOM. It reads nothing else and sends nothing. None of Claude Code’s settings change, and Disconnect takes it away. Signed in above, AOM asks Claude Code itself and doesn’t need it.") {
            Button(isConnected ? "Disconnect" : "Connect") { change() }
                .controlSize(.small)
                .disabled(!isConnected && !ClaudeAppLink.isPossible())
        }
        .onAppear { monitor.updateClaudeLink() }
    }

    private func change() {
        do {
            if isConnected { try ClaudeAppLink.disconnect(); ClaudeAppLink.end() } else { try ClaudeAppLink.connect(); ClaudeAppLink.begin() }
            trouble = nil
        } catch { trouble = error.localizedDescription }
        monitor.updateClaudeLink()
    }
}

/// `aom` as a word in the terminal, for people and for agents.
struct AOMTerminalCommandRow: View {
    @State private var copied = false

    var body: some View {
        AOMSettingRow("The aom command", detail: "aom read prints a Hangul document as Markdown",
                      help: "Paste the line at the end of ~/.zshrc. Then “aom read plan.hwp” prints the document’s words and tables, for you or for a coding agent. The files stay on this Mac.") {
            Button(copied ? "Copied" : "Copy Alias") {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(HangulReadCommand.alias(), forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            }
            .controlSize(.small)
        }
    }
}

/// The line to paste into Claude Code's settings.
struct AgentStatusLineRow: View {
    @State private var present: String?
    @State private var copied = false

    var body: some View {
        let isSetUp = AgentLimitsCommand.isSetUp(present)
        AOMSettingRow("Claude Code’s status line", detail: isSetUp ? "Set up" : present == nil ? "Add to ~/.claude/settings.json" : "Replaces the one there, which goes on showing",
                      indent: true,
                      help: "Claude Code tells its status line the percentages after each answer. Without it AOM asks Claude Code itself, which knows them once you signed in to your plan in Terminal; for the desktop app’s sign-in use the row above. AOM keeps the two percentages and their times, and nothing else of what the line is handed.") {
            Button(copied ? "Copied" : "Copy Setting") {
                let board = NSPasteboard.general
                board.clearContents()
                board.setString(AgentLimitsCommand.setting(present: present), forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
            }
            .controlSize(.small)
        }
        .task { present = AgentLimitsCommand.present() }
    }
}
