import AOMCore
import SwiftUI

/// One quiet line for each coding agent: the limit with the least room, and a
/// word only when it wants attention. The two periods, every reset and the
/// rest are one press away in Settings and in the menu bar.
struct AOMTodayAgentCard: View {
    let now: Date
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared

    /// Whether the card has a line to draw. Cheap enough for the page's own
    /// body: it doesn't build every account's words just to learn they exist.
    @MainActor static var hasAny: Bool {
        PresetManager.isUIPreview || AgentLimitsMonitor.shared.hasCells
    }

    /// Read while the page draws itself; the card hears of the rest.
    @MainActor static func cells(_ now: Date) -> [AOMAgentUsage.Cell] {
        PresetManager.isUIPreview ? AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
            : AgentLimitsMonitor.shared.cells(now: now)
    }

    private func openSettings() { AOMSettingsLink.open(AOMSettingsLink.agentAccounts) }

    var body: some View {
        let cells = AOMAgentUsage.inOrder(Self.cells(now))
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Agent Limits").aomText(AOMFont.section, AOMColor.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                if monitor.isAsking { ProgressView().controlSize(.small).accessibilityLabel("Refreshing usage") } else { menu(cells) }
                Spacer(minLength: 0)
            }
            .frame(minHeight: AOMIcon.hitArea)
            VStack(spacing: 0) {
                ForEach(cells) { cell in
                    AOMAgentUsageButton(cell: cell, style: AOMRowButtonStyle(radius: AOMRadius.control, dips: true), open: openSettings) {
                        AOMTodayAgentRow(cell: cell)
                    }
                }
            }
            .padding(.horizontal, -AOMSpace.x2)
        }
        .padding(.horizontal, AOMSpace.x1)
        .padding(.vertical, AOMSpace.x1)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent Limits")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.agents", ["cells": cells.count])
#endif
    }

    private func menu(_ cells: [AOMAgentUsage.Cell]) -> some View {
        AOMIconMenu(label: "Agent Options", help: "Refresh, add an account, and the agents' settings") {
            if let seen = cells.flatMap(\.readings).map(\.seen).max() { Text("Read at \(seen.aomTime)") }
            Button("Refresh All") { monitor.askAll(ifOlderThan: 0) }.disabled(PresetManager.isUIPreview)
            Divider()
            ForEach(CodingAgent.allCases.filter(\.takesAccounts), id: \.self) { agent in
                Button("Add \(agent.shortName) Account") { accounts.add(agent) }.disabled(!accounts.canAdd(agent))
            }
            Text(AOMAddAccount.others)
            Divider()
            Button("Manage Accounts…", action: openSettings)
        }
    }
}

/// One account: its name, and one figure for the limit with the least room.
private struct AOMTodayAgentRow: View {
    let cell: AOMAgentUsage.Cell

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
            VStack(alignment: .leading, spacing: 0) {
                Text(cell.title).aomText(AOMFont.body.weight(.medium), AOMColor.text).truncationMode(.middle)
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            if let word = cell.word {
                Text(cell.canSetUp ? (AgentSetUp.actionTitle(cell.trouble, of: cell.agent) ?? word) : word)
                    .aomText(AOMFont.callout.weight(.medium), cell.canSetUp ? AOMColor.accent : AOMColor.textGuide).fixedSize()
            } else {
                if let reset = AOMAgentUsage.shortReset(cell) {
                    Text(reset.words)
                        .aomText(AOMFont.caption.monospacedDigit(), reset.isTight ? AOMColor.warningText : AOMColor.textGuide)
                        .fixedSize()
                }
                used
            }
        }
        .lineLimit(1)
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowStandard)
        .contentShape(Rectangle())
    }

    /// The bar and the figure keep their own columns, so four agents read
    /// down the page as one small chart.
    @ViewBuilder private var used: some View {
        let percent = cell.percent
        let isTight = (percent ?? 0) >= 90
        AOMTodayBar(share: Double(percent ?? 0) / 100,
                    color: isTight ? AOMColor.warning : cell.agent.tint.bottomColor)
            .frame(width: AOMSize.usageBar)
        Text(percent.map { $0 >= 100 ? "Used up" : "\($0)%" } ?? "—")
            .aomText(AOMFont.headline.monospacedDigit(), isTight ? AOMColor.warningText : AOMColor.text)
            .frame(width: AOMSize.usageFigures, alignment: .trailing)
    }
}

/// How much of something, as a thin line beside its figure.
struct AOMTodayBar: View {
    let share: Double
    let color: Color

    var body: some View {
        GeometryReader { geometry in
            let full = min(1, max(0, share.isFinite ? share : 0)) * geometry.size.width
            Capsule().fill(AOMColor.track)
            // A little is seen as a little, and nothing as nothing.
            if full > 0 { Capsule().fill(color).frame(width: max(full, geometry.size.height)) }
        }
        .frame(height: AOMSpace.x1)
        .accessibilityHidden(true)
    }
}

extension AOMAgentUsage {
    /// The next reset, short enough for one row beside the agent's name:
    /// "resets 07:10" or "resets Tue 06:50" when it is another day.
    static func shortReset(_ cell: Cell) -> (words: String, isTight: Bool)? {
        let known = cell.readings.filter { !$0.isOver(at: cell.now) && !$0.isStale(at: cell.now) && $0.resets != nil }
        let tight = known.max { $0.used < $1.used }
        guard let limit = tight ?? known.min(by: { ($0.resets ?? .distantFuture) < ($1.resets ?? .distantFuture) }),
              let resets = limit.resets else { return nil }
        return ("resets \(AgentLimitsMonitor.clock(resets, now: cell.now))", limit.percent >= 90)
    }

    /// "Weekly limit resets Tue 05:05": of the limit that is nearly used up,
    /// else of the one that begins anew first. Pure.
    static func comesBack(_ cell: Cell) -> (words: String, isTight: Bool)? {
        let known = cell.readings.filter { !$0.isOver(at: cell.now) && !$0.isStale(at: cell.now) && $0.resets != nil }
        let tight = known.filter { $0.percent >= 90 }.max { $0.used < $1.used }
        guard let limit = tight ?? known.min(by: { ($0.resets ?? .distantFuture) < ($1.resets ?? .distantFuture) }), let resets = limit.resets else { return nil }
        return ("\(limit.name.capitalizedFirst) resets \(AgentLimitsMonitor.clock(resets, now: cell.now))", tight != nil)
    }
}
