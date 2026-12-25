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
    @ObservedObject private var setUp = AgentSetUp.shared
    @AppStorage private var isOn: Bool

    init(close: @escaping () -> Void, resized: @escaping () -> Void) {
        (self.close, self.resized) = (close, resized)
        _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key)
    }

    var body: some View {
        TimelineView(.everyMinute) { time in content(now: time.date) }
    }

    private func content(now: Date) -> some View {
        let isPreview = PresetManager.isUIPreview, limits = isPreview ? AOMAgentUsage.sample(now) : monitor.limits
        let cells = isPreview ? AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now) : isOn ? monitor.cells(now: now) : []
        let note = cells.isEmpty ? nil : AOMAgentUsage.note(limits, now: now)
        return VStack(spacing: 0) {
            if !cells.isEmpty { AOMAgentUsageLine(cells: cells, note: note, open: open, refresh: { monitor.ask(ifOlderThan: 0) }) }
        }
        // It may come once the panel is open.
        .onAppear {
            resized()
            if !isPreview { monitor.ask() }
        }
        .onChange(of: cells.isEmpty) { _, _ in DispatchQueue.main.async(execute: resized) }
        .onChange(of: note == nil) { _, _ in DispatchQueue.main.async(execute: resized) }
    }

    private func open() {
        close()
        DispatchQueue.main.async { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
    }
}

/// The agents side by side.
struct AOMAgentUsageLine: View {
    let cells: [AOMAgentUsage.Cell]
    var note: String?
    let open: () -> Void
    let refresh: () -> Void

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            HStack(spacing: 0) {
                ForEach(cells) { cell in
                    AOMAgentUsageButton(cell: cell, style: AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale), open: open)
                        .frame(maxWidth: .infinity)
                }
            }
            if let note {
                Text(note).aomText(AOMFont.caption, AOMColor.warningText).lineLimit(2).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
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

/// One agent to press: what helps it where it tells nothing, else the settings.
struct AOMAgentUsageButton<Style: ButtonStyle>: View {
    let cell: AOMAgentUsage.Cell
    let style: Style
    let open: () -> Void

    var body: some View {
        Button { if cell.canSetUp { AgentSetUp.shared.begin(cell.agent) } else { open() } } label: { AOMAgentUsageCell(cell: cell) }
            .buttonStyle(style)
            .help(cell.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.canSetUp ? "\(cell.word ?? "Set Up"), \(cell.agent.name)" : "\(cell.agent.name) limits")
            .accessibilityValue(cell.help)
            .accessibilityAddTraits(.isButton)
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
        var isTight: Bool { (percent ?? 0) >= 90 }
    }

    struct Cell: Identifiable, Equatable {
        let agent: CodingAgent
        /// Of the limit with the least left, as in the menu bar. nil: nobody
        /// told it lately, and the ring is dotted.
        let percent: Int?
        let lines: [Line]
        /// In place of the lines, when an agent told nothing.
        let word: String?
        /// A press does what the word says.
        let canSetUp: Bool
        /// All its limits, with their times.
        let help: String
        var id: String { agent.rawValue }
    }

    /// One for each agent. Where it counts its models apart, the fullest
    /// stands for each length; the others are in the help.
    static func cells(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble], present: Set<CodingAgent>,
                      steps: [CodingAgent: AgentSetUp.Step] = [:], now: Date) -> [Cell] {
        CodingAgent.allCases.compactMap { agent in
            let own = limits.filter { $0.agent == agent }, trouble = troubles[agent]
            guard !own.isEmpty || present.contains(agent) else { return nil }
            let known = own.map { limit in
                let name = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst
                return [name + ": " + AgentLimitsMonitor.words(limit, now: now), AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", ")
            }
            let fresh = own.filter { !$0.isStale(at: now) }
            guard let lead = AgentLimits.tightest(fresh, at: now) else {
                let why = steps[agent].map(AgentSetUp.words) ?? trouble.map { AgentLimitsMonitor.words($0, of: agent) }
                return Cell(agent: agent, percent: nil, lines: [], word: steps[agent].map(word) ?? trouble.map(word) ?? "Asking…",
                            canSetUp: steps[agent] == nil && AgentSetUp.title(trouble, of: agent) != nil,
                            help: ([agent.name, why].compactMap { $0 } + known).joined(separator: "\n"))
            }
            let lines = Set(fresh.map(\.minutes)).sorted().compactMap { minutes -> Line? in
                let these = fresh.filter { $0.minutes == minutes }
                guard let shown = AgentLimits.tightest(these, at: now) ?? these.first else { return nil }
                return Line(id: minutes, title: shown.short, percent: shown.isOver(at: now) ? nil : shown.percent, isLead: lead.minutes == minutes)
            }
            return Cell(agent: agent, percent: lead.percent, lines: lines, word: nil, canSetUp: false, help: ([agent.name] + known).joined(separator: "\n"))
        }
    }

    /// Only once little is left: which limit it is, and when it begins anew.
    static func note(_ limits: [AgentLimit], now: Date) -> String? {
        guard let limit = AgentLimits.tightest(limits.filter { !$0.isStale(at: now) }, at: now), limit.percent >= 90, let resets = limit.resets else { return nil }
        return "\(limit.owner) \(limit.name) resets \(AgentLimitsMonitor.clock(resets, now: now))"
    }

    /// Short enough for its place beside a ring.
    static func word(_ trouble: AgentTrouble) -> String {
        switch trouble {
        case .missing: "Set Up"
        case .signedOut: "Sign In"
        case .old: "Update"
        case .none: "No limits"
        case .silent: "No answer"
        }
    }

    static func word(_ step: AgentSetUp.Step) -> String {
        switch step {
        case .getting(let part): part.map { "Get \(Int($0 * 100))%" } ?? "Getting…"
        case .browser: "Browser…"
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
                if let percent = cell.percent {
                    AOMRing(fraction: Double(percent) / 100, tint: cell.agent.tint, lineWidth: 4)
                } else {
                    // Dots: there is no reading, which isn't 0 %.
                    Circle().inset(by: 1).stroke(cell.agent.tint.bottomColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4]))
                }
                AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageRingIcon, height: AOMSize.usageRingIcon)
            }
            .frame(width: AOMSize.usageRing, height: AOMSize.usageRing)
            VStack(alignment: .leading, spacing: 1) {
                if let word = cell.word { Text(word).aomText(AOMFont.caption.weight(cell.canSetUp ? .semibold : .regular), cell.canSetUp ? AOMColor.accent : AOMColor.textGuide) }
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
