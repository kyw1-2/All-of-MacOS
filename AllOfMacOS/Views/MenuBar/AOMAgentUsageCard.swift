import AOMCore
import SwiftUI

/// 9.5: what is used of each coding agent's limits on the Now page. 9.5.1: one
/// line, a ring for each agent with its app's icon inside, and beside it the
/// percentages of its five hours and its week; the rest is a pointer's rest
/// away. The agents are asked as the card comes on the screen; nothing polls
/// while it is there.
struct AOMAgentUsageCard: View {
    let close: () -> Void
    let resized: () -> Void
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @AppStorage private var isOn: Bool

    init(close: @escaping () -> Void, resized: @escaping () -> Void) {
        (self.close, self.resized) = (close, resized)
        _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key)
    }

    var body: some View {
        TimelineView(.everyMinute) { time in
            content(now: time.date)
        }
    }

    private func content(now: Date) -> some View {
        let isPreview = PresetManager.isUIPreview
        let cells = isPreview ? AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
            : isOn ? monitor.cells(now: now) : []
        return VStack(spacing: 0) {
            if !cells.isEmpty { AOMAgentUsageLine(cells: cells, open: open, refresh: { monitor.ask(ifOlderThan: 0) }) }
        }
        // It may come once the panel is open.
        .onAppear {
            resized()
            if !isPreview { monitor.ask() }
        }
        .onChange(of: cells.isEmpty) { _, _ in DispatchQueue.main.async(execute: resized) }
    }

    private func open() {
        close()
        DispatchQueue.main.async { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
    }
}

/// The agents side by side.
struct AOMAgentUsageLine: View {
    let cells: [AOMAgentUsage.Cell]
    let open: () -> Void
    let refresh: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(cells) { cell in
                Button(action: open) { AOMAgentUsageCell(cell: cell) }
                    .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
                    .help(cell.help)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(cell.agent.name) limits")
                    .accessibilityValue(cell.help)
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.vertical, AOMSpace.x3)
        .padding(.horizontal, AOMSpace.x2)
        .aomPanelTile()
        .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) {
            [.settings("Agent Limits", at: AOMSettingsLink.agentLimits),
             AOMBarAction(id: "agentLimits.ask", title: "Refresh", identity: .neutral("arrow.clockwise"), run: refresh)]
        }
    }
}

/// What the line shows, in words and numbers. Pure.
enum AOMAgentUsage {
    /// "5h 62%".
    struct Line: Identifiable, Equatable {
        /// Its length in minutes.
        let id: Int
        let title: String
        /// nil since it began anew: nobody has said it yet.
        let percent: Int?
        /// The one the ring shows.
        let isLead: Bool
        let isOld: Bool
        var isTight: Bool { (percent ?? 0) >= 90 }
    }

    struct Cell: Identifiable, Equatable {
        let agent: CodingAgent
        /// Of the limit with the least left, as in the menu bar.
        let percent: Int
        let lines: [Line]
        /// In place of the lines, when an agent told nothing.
        let word: String?
        /// All its limits, with their times.
        let help: String
        var id: String { agent.rawValue }
    }

    /// One for each agent. Where it counts its models apart, the fullest
    /// stands for each length; the others are in the help.
    static func cells(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble], present: Set<CodingAgent>, now: Date, waitingForClaude: Bool = false) -> [Cell] {
        CodingAgent.allCases.compactMap { agent in
            let own = limits.filter { $0.agent == agent }
            guard !own.isEmpty else {
                guard present.contains(agent) else { return nil }
                if agent == .claude && waitingForClaude {
                    return Cell(agent: agent, percent: 0, lines: [], word: "Waiting",
                                help: "Claude Code\nWaiting for the first reply in a new Code conversation")
                }
                let trouble = troubles[agent]
                return Cell(agent: agent, percent: 0, lines: [], word: trouble.map(word) ?? "Asking…",
                            help: [agent.name, trouble.map { AgentLimitsMonitor.words($0, of: agent) }].compactMap { $0 }.joined(separator: "\n"))
            }
            let lead = AgentLimits.tightest(own, at: now)
            let lines = Set(own.map(\.minutes)).sorted().compactMap { minutes -> Line? in
                let these = own.filter { $0.minutes == minutes }
                guard let shown = AgentLimits.tightest(these, at: now) ?? these.first else { return nil }
                return Line(id: minutes, title: shown.short, percent: shown.isOver(at: now) ? nil : shown.percent, isLead: lead?.minutes == minutes,
                            isOld: !shown.isOver(at: now) && shown.isOld(at: now))
            }
            let all = own.map { limit in
                let name = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst
                return [name + ": " + AgentLimitsMonitor.words(limit, now: now), AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", ")
            }
            var note: [String] = []
            if agent == .claude && waitingForClaude {
                note = ["Waiting for a reply in a new Code conversation"]
            } else if lead == nil || lead?.isOld(at: now) == true, let trouble = troubles[agent], agent != .claude {
                note = [AgentLimitsMonitor.words(trouble, of: agent)]
            }
            return Cell(agent: agent, percent: lead?.percent ?? 0, lines: lines, word: nil, help: ([agent.name] + all + note).joined(separator: "\n"))
        }
    }

    /// Short enough for its place beside a ring.
    static func word(_ trouble: AgentTrouble) -> String {
        switch trouble {
        case .missing, .signedOut: "Set Up"
        case .old: "Update"
        case .none: "No limits"
        case .silent: "Timeout"
        }
    }

    static func sample(_ now: Date) -> [AgentLimit] {
        func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double, _ left: Double, _ group: String? = nil) -> AgentLimit {
            AgentLimit(agent: agent, minutes: minutes, used: used, resets: now.addingTimeInterval(left * 60), seen: now, group: group)
        }
        return [limit(.claude, 300, 15, 100), limit(.claude, 10_080, 29, 6_600), limit(.codex, 300, 0, 300), limit(.codex, 10_080, 35, 4_400),
                limit(.antigravity, 300, 92, 45, "Gemini"), limit(.antigravity, 10_080, 41, 7_300, "Gemini"),
                limit(.antigravity, 300, 0, 300, "Claude and GPT"), limit(.antigravity, 10_080, 7, 7_300, "Claude and GPT")]
    }
}

struct AOMAgentUsageCell: View {
    let cell: AOMAgentUsage.Cell

    var body: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            ZStack {
                if cell.lines.contains(where: { $0.percent != nil }) {
                    if cell.percent == 0 {
                        Circle().strokeBorder(cell.agent.tint.bottomColor, lineWidth: 2)
                    } else {
                        AOMRing(fraction: Double(cell.percent) / 100, tint: cell.agent.tint, lineWidth: 4)
                    }
                } else {
                    Circle().strokeBorder(cell.agent.tint.bottomColor, style: StrokeStyle(lineWidth: 2, dash: [3, 3]))
                }
                AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageRingIcon, height: AOMSize.usageRingIcon)
            }
            .frame(width: AOMSize.usageRing, height: AOMSize.usageRing)
            .overlay(alignment: .bottomTrailing) {
                if cell.lines.contains(where: { $0.isOld }) {
                    Image(systemName: "clock.fill").font(AOMFont.caption).foregroundStyle(AOMColor.text)
                        .background(Circle().fill(AOMColor.canvas))
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                if let word = cell.word { Text(word).aomText(AOMFont.caption, AOMColor.textGuide) }
                ForEach(cell.lines) { line in
                    HStack(spacing: AOMSpace.x1) {
                        Text(line.title).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                        Text(line.percent.map { "\($0)%" } ?? "–")
                            .aomText(AOMFont.caption.weight(line.isLead ? .semibold : .regular).monospacedDigit(), line.isTight ? AOMColor.warningText : AOMColor.text)
                    }
                }
            }
            .lineLimit(1)
            .fixedSize()
            // The rings stand still while the figures change.
            .frame(width: AOMSize.usageFigures, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }
}

/// An agent by its app's own icon, as it is in the Dock. Without the app, a
/// plain symbol in the agent's colour.
struct AOMAgentMark: View {
    let agent: CodingAgent
    @MainActor static var icons: [CodingAgent: NSImage] = [:]

    var body: some View {
        if let icon = Self.icon(agent) {
            Image(nsImage: icon).resizable().accessibilityHidden(true)
        } else {
            Image(systemName: agent.symbol).font(AOMFont.headline.weight(.semibold)).foregroundStyle(agent.tint.bottomColor).accessibilityHidden(true)
        }
    }

    @MainActor static func icon(_ agent: CodingAgent) -> NSImage? {
        if let known = icons[agent] { return known }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.appID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icons[agent] = icon
        return icon
    }
}

extension CodingAgent {
    /// The desktop app it comes in.
    var appID: String {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .codex: "com.openai.codex"
        case .antigravity: "com.google.antigravity"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .antigravity: "triangle"
        }
    }
}
