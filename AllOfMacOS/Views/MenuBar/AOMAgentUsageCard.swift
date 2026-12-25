import AOMCore
import SwiftUI

/// 9.5: what is used of each coding agent's limits on the Now page: a ring and
/// a percentage for each limit, and how long until it begins anew. The agents
/// are asked as the card comes on the screen; nothing polls while it is there.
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
        let now = Date(), isPreview = PresetManager.isUIPreview
        let rows = isPreview ? AOMAgentUsage.rows(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
            : isOn ? AOMAgentUsage.rows(monitor.limits, troubles: monitor.troubles, present: monitor.present, now: now) : []
        Group {
            if !rows.isEmpty {
                Button {
                    close()
                    DispatchQueue.main.async { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
                } label: {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) { ForEach(rows) { AOMAgentUsageRow(row: $0) } }
                        .padding(AOMSpace.x3)
                        .aomPanelTile()
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
                .focusable(false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Agent Limits")
                .accessibilityValue(rows.map(\.spoken).joined(separator: ". "))
                .accessibilityAddTraits(.isButton)
                .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) {
                    [.settings("Agent Limits", at: AOMSettingsLink.agentLimits),
                     AOMBarAction(id: "agentLimits.ask", title: "Refresh", identity: .neutral("arrow.clockwise"), run: { monitor.ask(ifOlderThan: 0) })]
                }
            }
        }
        // Its rows may come once the panel is open.
        .onAppear {
            resized()
            if !isPreview { monitor.ask() }
        }
        .onChange(of: rows.map(\.id)) { _, _ in DispatchQueue.main.async(execute: resized) }
    }
}

/// The rows of the card, in words and numbers. Pure.
enum AOMAgentUsage {
    struct Ring: Identifiable, Equatable {
        let id: String
        /// "5h", and "1:40" until it begins anew.
        let title: String
        let left: String?
        /// nil where nobody has said it yet.
        let percent: Int?
        var tint: AOMTint { (percent ?? 0) >= 100 ? .red : (percent ?? 0) >= 90 ? .orange : .gray }
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String?
        let isWarning: Bool
        let rings: [Ring]
        var spoken: String {
            let limits = rings.map { ring in
                [ring.title, ring.percent.map { "\($0)% used" } ?? "not known", ring.left.map { "\($0) left" }].compactMap { $0 }.joined(separator: " ")
            }
            return ([title, detail].compactMap { $0 } + limits).joined(separator: ", ")
        }
    }

    /// One for each agent, or for each of its groups of models. An agent that
    /// is on this Mac and told nothing has its reason in place of a figure.
    static func rows(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble], present: Set<CodingAgent>, now: Date) -> [Row] {
        CodingAgent.allCases.flatMap { agent -> [Row] in
            let own = limits.filter { $0.agent == agent }
            let trouble = troubles[agent].map { AgentLimitsMonitor.words($0, of: agent) }
            guard !own.isEmpty else {
                guard present.contains(agent) else { return [] }
                return [Row(id: agent.rawValue, title: agent.name, detail: trouble ?? "Asking…", isWarning: false,
                            rings: [Ring(id: agent.rawValue, title: "", left: nil, percent: nil)])]
            }
            var groups: [String?] = []
            for limit in own where !groups.contains(limit.group) { groups.append(limit.group) }
            return groups.map { group in
                let these = own.filter { $0.group == group }
                let reached = these.first { $0.isReached && !$0.isOver(at: now) }
                let age = these.compactMap { AgentLimitsMonitor.age($0, now: now) }.first
                let detail = reached.flatMap(\.resets).map { "Back at \(AgentLimitsMonitor.clock($0, now: now))" }
                    ?? [group, age].compactMap { $0 }.joined(separator: ", ")
                return Row(id: [agent.rawValue, group].compactMap { $0 }.joined(separator: "."), title: agent.name,
                           detail: detail.isEmpty ? nil : detail.capitalizedFirst, isWarning: reached != nil,
                           rings: these.map { limit in
                               let isOver = limit.isOver(at: now)
                               return Ring(id: limit.id, title: limit.short, left: limit.timeLeft(at: now), percent: isOver ? nil : limit.percent)
                           })
            }
        }
    }

    static func sample(_ now: Date) -> [AgentLimit] {
        func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double, _ left: Double, _ group: String? = nil) -> AgentLimit {
            AgentLimit(agent: agent, minutes: minutes, used: used, resets: now.addingTimeInterval(left * 60), seen: now, group: group)
        }
        return [limit(.claude, 300, 62, 100), limit(.claude, 10_080, 18, 8_600), limit(.codex, 300, 0, 300), limit(.codex, 10_080, 35, 4_400),
                limit(.antigravity, 300, 92, 45, "Gemini"), limit(.antigravity, 10_080, 41, 7_300, "Gemini"),
                limit(.antigravity, 300, 0, 300, "Claude and GPT"), limit(.antigravity, 10_080, 7, 7_300, "Claude and GPT")]
    }
}

private struct AOMAgentUsageRow: View {
    let row: AOMAgentUsage.Row

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(1)
                if let detail = row.detail {
                    Text(detail).aomText(AOMFont.caption.monospacedDigit(), row.isWarning ? AOMColor.warningText : AOMColor.textGuide)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            ForEach(row.rings) { ring($0) }
        }
    }

    private func ring(_ ring: AOMAgentUsage.Ring) -> some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(ring.title).aomText(AOMFont.caption.weight(.semibold), AOMColor.text)
                if let left = ring.left { Text(left).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide) }
            }
            .lineLimit(1)
            .fixedSize()
            ZStack {
                AOMRing(fraction: Double(ring.percent ?? 0) / 100, tint: ring.tint, lineWidth: 4)
                Text(ring.percent.map { "\($0)%" } ?? "–").aomText(AOMFont.caption.weight(.semibold).monospacedDigit(), AOMColor.text)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, AOMSpace.x1)
            }
            .frame(width: AOMSize.usageRing, height: AOMSize.usageRing)
        }
    }
}
