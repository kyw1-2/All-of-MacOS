import AOMCore
import SwiftUI

/// 9.4 (new feature 1), in Settings › AI: a bar for each limit.
struct AgentLimitsRows: View {
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @AppStorage private var isOn: Bool

    init() { _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key) }

    var body: some View {
        TimelineView(.everyMinute) { time in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(CodingAgent.allCases, id: \.self) { agent in
                    let limits = monitor.limits.filter { $0.agent == agent }
                    AOMSettingRow(agent.name, detail: limits.isEmpty ? nothing(agent) : pace(limits, now: time.date), indent: true) {
                        VStack(alignment: .trailing, spacing: AOMSpace.x2) {
                            ForEach(limits) { bar($0, now: time.date) }
                            if agent == .antigravity, limits.isEmpty, isOn, monitor.troubles[agent] != nil {
                                Button("How to Set Up") { AOMAgentCommandGuide.open() }.controlSize(.small)
                                    .help("The Antigravity app tells other apps nothing, and Google’s terms forbid using its sign-in. Google’s agy command tells it, once you signed in with it.")
                            }
                        }
                    }
                }
            }
        }
        .onAppear { monitor.ask() }
    }

    private func nothing(_ agent: CodingAgent) -> String {
        guard isOn else { return "Off" }
        guard let trouble = monitor.troubles[agent] else { return monitor.present.contains(agent) ? "Asking…" : "Not on this Mac" }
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
        let isOver = limit.isOver(at: now), words = AgentLimitsMonitor.words(limit, now: now)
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
        .opacity(limit.isOld(at: now) || isOver ? 0.7 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(limit.owner), \(limit.name)")
        .accessibilityValue(words)
    }
}

/// 9.5.1: one press, and Claude's desktop app tells its percentages.
struct ClaudeAppRow: View {
    @State private var isConnected = ClaudeAppLink.isConnected()
    @State private var trouble: String?

    var body: some View {
        AOMSettingRow("Claude’s desktop app",
                      detail: trouble ?? (isConnected ? "Connected, for conversations you open from now on" : "Tells the percentages while you work in the app"),
                      indent: true,
                      help: "Connect puts a small extension into ~/.claude/skills/\(ClaudeExtension.name). Claude Code loads it in the app’s Code tab and in Terminal, and after an answer it writes your plan’s two percentages, and when each begins anew, into a file for AOM. It reads nothing else and sends nothing. None of Claude Code’s settings change, and Disconnect takes it away. Without it AOM reads the percentages the app noted last, which can be hours old.") {
            Button(isConnected ? "Disconnect" : "Connect") { change() }
                .controlSize(.small)
                .disabled(!isConnected && !ClaudeAppLink.isPossible())
        }
        .onAppear { isConnected = ClaudeAppLink.isConnected() }
    }

    private func change() {
        do {
            if isConnected { try ClaudeAppLink.disconnect(); ClaudeAppLink.end() } else { try ClaudeAppLink.connect(); ClaudeAppLink.begin() }
            trouble = nil
        } catch { trouble = error.localizedDescription }
        isConnected = ClaudeAppLink.isConnected()
    }
}

/// Google's own page on installing `agy`.
enum AOMAgentCommandGuide {
    static let page = "https://antigravity.google/docs/install?tab=cli"
    @MainActor static func open() { URL(string: page).map { _ = NSWorkspace.shared.open($0) } }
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
