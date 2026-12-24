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
                        }
                    }
                }
            }
        }
    }

    private func nothing(_ agent: CodingAgent) -> String {
        guard isOn else { return "Off" }
        return agent == .claude ? "Not known yet; its status line says it" : "Not known yet; it says so with its next answer"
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
                Text(AgentLimitsMonitor.title(limit))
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
        .accessibilityLabel("\(limit.agent.name), \(limit.name)")
        .accessibilityValue(words)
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
                      help: "Claude Code tells its limits to its status line only, in the terminal. In its desktop app there is none, and AOM learns only of a limit that was reached. AOM keeps the two percentages and their times, and nothing else of what the line is handed.") {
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
