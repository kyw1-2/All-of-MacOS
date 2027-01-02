import AOMCore
import SwiftUI

/// A displayed reading is not an assertion that a reset has actually happened.
/// In Settings only, expired or stale observations have text but no live bar.
struct AgentSettingsReading: Equatable {
    let status: String
    let fraction: Double?
    let warns: Bool

    init(_ limit: AgentLimit, now: Date) {
        guard limit.used.isFinite else {
            status = "Usage unavailable"
            fraction = nil
            warns = false
            return
        }
        if limit.isOver(at: now) {
            if let reset = limit.resets {
                status = "Reset scheduled \(AgentLimitsMonitor.clock(reset, now: now)) passed · Last read \(limit.percent)% used"
            } else {
                status = "Previous period: \(limit.percent)% used · Refresh to confirm"
            }
            fraction = nil
            warns = false
        } else if limit.isStale(at: now) {
            status = (["Last read: " + AgentLimitsMonitor.words(limit, now: now), AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }).joined(separator: " · ")
            fraction = nil
            warns = false
        } else {
            status = AgentLimitsMonitor.words(limit, now: now)
            fraction = min(1, max(0, limit.used / 100))
            warns = limit.used >= 90
        }
    }
}

enum AgentSettingsScope {
    static func primary(_ agent: CodingAgent) -> String {
        switch agent {
        case .codex: "Codex sign-in on this Mac"
        case .harness: "DeepSeek Harness sign-in (separate from Codex)"
        default: "Agent’s sign-in on this Mac"
        }
    }

    static func saved(_ agent: CodingAgent) -> String {
        agent == .codex ? "Saved account · not in use in Codex" : "Added account"
    }
}

/// Settings › AI & Agents › Agents & Usage. Current and saved accounts stay
/// in separate rows. Switching or signing in still uses the existing controls.
struct AgentLimitsRows: View {
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared
    @AppStorage private var isOn: Bool

    init() { _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key) }

    var body: some View {
        TimelineView(.everyMinute) { time in
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Text("Manage Accounts").aomText(AOMFont.section, AOMColor.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(isOn
                         ? "Usage is the last report from each agent. Adding an account does not change its current sign-in."
                         : "Tracking is off. Turn on Agent Limits above to add accounts, refresh or change an account.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    if isOn {
                        AOMAddAccountLine {
                            Button(monitor.isAsking ? "Refreshing…" : "Refresh Usage") {
                                monitor.askAll(ifOlderThan: 0)
                            }
                            .disabled(monitor.isAsking)
                            .accessibilityLabel("Refresh agent usage")
                        }
                        .controlSize(.small)
                        let unavailable = CodingAgent.allCases.filter { $0.takesAccounts && !accounts.canAdd($0) }.map(\.shortName)
                        if !unavailable.isEmpty {
                            Text("Adding accounts requires the CLI: " + unavailable.joined(separator: ", "))
                                .aomText(AOMFont.caption, AOMColor.textGuide)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.top, AOMSpace.x2)

                ForEach(agents, id: \.self) { agent in
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        AOMRowDivider(inset: AOMSpace.rowInset)
                        primaryRow(agent, now: time.date)
                        let saved = accounts.accounts(of: agent)
                        if !saved.isEmpty {
                            Text("Saved accounts").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.horizontal, AOMSpace.rowInset)
                            ForEach(saved) { account in
                                let own = monitor.limits.filter { $0.account == account.id }
                                AgentAccountRow(account: account, detail: detail(account, own, now: time.date), isOn: isOn) {
                                    ForEach(own) { bar($0, now: time.date) }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, AOMSpace.x3)
        }
        .onAppear { monitor.askAll() }
    }

    private func primaryRow(_ agent: CodingAgent, now: Date) -> some View {
        let limits = monitor.limits.filter { $0.agent == agent && $0.account == nil }
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(accounts.titles[agent] ?? agent.name)
                    .aomText(AOMFont.body.weight(.semibold), AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(AgentSettingsScope.primary(agent))
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let owner = accounts.owners[agent] {
                    Text("Last reported sign-in: \(owner)")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                } else if agent == .codex {
                    Text("Sign-in identity not reported yet")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                }
                if let detail = detail(agent, limits, now: now) {
                    Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if isOn {
                if agent != .harness {
                    AgentSetUpButtons(agent: agent,
                                      trouble: hasReading(limits, now: now) ? nil : monitor.troubles[agent],
                                      step: setUp.steps[agent])
                }
                ForEach(limits) { bar($0, now: now) }
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
    }

    private func detail(_ account: AgentAccount, _ limits: [AgentLimit], now: Date) -> String? {
        let state = accounts.state(of: account.id)
        guard isOn else { return nil }
        if let step = state.step { return AgentSetUp.words(step) }
        if let problem = state.problem { return problem }
        if hasReading(limits, now: now) { return pace(limits, now: now) }
        return state.isAsking ? "Refreshing…" : state.trouble.map { AgentLimitsMonitor.words($0, of: account.agent) } ?? AOMAgentUsage.reason(limits, now: now)
    }

    /// DeepSeek Harness only once its add-on told something: there is nothing to set up.
    private var agents: [CodingAgent] {
        let told = Set(monitor.limits.map(\.agent))
        return CodingAgent.allCases.filter { $0 != .harness || told.contains($0) }
    }

    private func hasReading(_ limits: [AgentLimit], now: Date) -> Bool {
        AgentLimits.tightest(limits.filter { !$0.isStale(at: now) && !$0.isOver(at: now) }, at: now) != nil
    }

    private func detail(_ agent: CodingAgent, _ limits: [AgentLimit], now: Date) -> String? {
        guard isOn else { return nil }
        if let step = setUp.steps[agent] { return AgentSetUp.words(step) }
        if hasReading(limits, now: now) { return pace(limits, now: now) }
        if let problem = setUp.problems[agent] { return problem }
        guard let trouble = monitor.troubles[agent] else {
            return monitor.asking.contains(agent) ? "Refreshing…" : limits.isEmpty && !monitor.present.contains(agent) ? "Not on this Mac" : AOMAgentUsage.reason(limits, now: now)
        }
        return AgentLimitsMonitor.words(trouble, of: agent)
    }

    /// Only project using a current reading. A last reading is not a forecast.
    private func pace(_ limits: [AgentLimit], now: Date) -> String? {
        for limit in limits where !limit.isOver(at: now) && !limit.isStale(at: now) {
            if let end = AgentLimits.runsOut(monitor.paces[limit.id] ?? [], resets: limit.resets, now: now) {
                return "At this pace the \(limit.name) is reached at \(AgentLimitsMonitor.clock(end, now: now))"
            }
        }
        return limits.compactMap { AgentLimitsMonitor.age($0, now: now) }.first.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }

    private func bar(_ limit: AgentLimit, now: Date) -> some View {
        let reading = AgentSettingsReading(limit, now: now)
        let title = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst
        let color = reading.warns ? AOMColor.warningText : AOMColor.textGuide
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) {
                    Text(title).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: AOMSpace.x2)
                    Text(reading.status).foregroundStyle(color).monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(title)
                    Text(reading.status).foregroundStyle(color).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(AOMFont.caption)
            if let fraction = reading.fraction {
                ProgressView(value: fraction)
                    .controlSize(.small)
                    .tint(reading.warns ? AOMColor.warning : AOMColor.accent)
                    .labelsHidden()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.owner), \(limit.name)")
        .accessibilityValue([reading.status, reading.fraction == nil ? nil : AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", "))
    }
}

/// An added account, with its main action before the readings. Renaming is
/// an explicit action instead of a name field in every row.
private struct AgentAccountRow<Bars: View>: View {
    let account: AgentAccount
    let detail: String?
    let isOn: Bool
    @ViewBuilder let bars: () -> Bars
    @State private var name = ""
    @State private var renaming = false
    @FocusState private var isNaming: Bool
    @ObservedObject private var accounts = AgentAccounts.shared

    private var isOut: Bool {
        let state = accounts.state(of: account.id)
        return state.isNew || state.step != nil || state.trouble == .signedOut
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMRowDivider(inset: 0)
            Text(account.title).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(AgentSettingsScope.saved(account.agent))
                .aomText(AOMFont.caption, AOMColor.textGuide)
            if let email = account.email {
                Text("Last reported sign-in: \(email)")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail {
                Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if isOn {
                if account.agent == .codex, !isOut { AOMCodexUseButton(account: account) }
                if renaming {
                    renameField
                } else {
                    HStack(spacing: AOMSpace.x2) {
                        Button("Rename…") {
                            name = account.name
                            renaming = true
                            DispatchQueue.main.async { isNaming = true }
                        }
                        .accessibilityLabel("Rename \(account.title)")
                        AgentAccountButtons(account: account)
                    }
                    .controlSize(.small)
                }
                bars()
            }
        }
        // Indentation shows that this is a saved account, not the active
        // sign-in; its buttons always precede its usage numbers.
        .padding(.leading, AOMSpace.rowInset + AOMSpace.x3)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .onChange(of: isOn) { _, on in
            if !on { renaming = false; isNaming = false }
        }
    }

    private var renameField: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            TextField("Account name", text: $name, prompt: Text(account.name))
                .textFieldStyle(.roundedBorder)
                .focused($isNaming)
                .onSubmit(keep)
                .accessibilityLabel("Name of \(account.title)")
            HStack(spacing: AOMSpace.x2) {
                Button("Save Name", action: keep)
                    .disabled(AgentAccount.cleanName(name) == nil)
                Button("Cancel") { renaming = false; isNaming = false }
            }
            .controlSize(.small)
        }
    }

    private func keep() {
        guard isOn, AgentAccount.cleanName(name) != nil else { return }
        AgentAccounts.shared.rename(account.id, name)
        name = AgentAccounts.shared.all.first { $0.id == account.id }?.name ?? account.name
        renaming = false
        isNaming = false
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
