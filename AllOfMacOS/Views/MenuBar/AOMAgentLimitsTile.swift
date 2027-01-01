import AOMCore
import SwiftUI

/// The limits of the coding agents on the Tools page (9.4, feature 1): the
/// tightest one on a small tile, a bar for each on the large one. The monitor
/// tells of a change by itself; the agents are asked as the tile appears (9.5).
struct AOMAgentLimitsTileHost: View {
    let spec: AOMTileSpec
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @AppStorage private var isOn: Bool

    init(spec: AOMTileSpec, editing: Bool, resize: @escaping () -> Void, remove: @escaping () -> Void, actions: @escaping () -> [AOMBarAction]) {
        (self.spec, self.editing, self.resize, self.remove, self.actions) = (spec, editing, resize, remove, actions)
        _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key)
    }

    var body: some View {
        AOMTileView(spec: spec, state: PresetManager.isUIPreview ? Self.state(Self.sample, isOn: true) : Self.state(monitor.limits, isOn: isOn),
                    editing: editing, resize: resize, remove: remove, actions: actions)
            .onAppear { if !PresetManager.isUIPreview { monitor.askAll() } }
    }

    static func state(_ limits: [AgentLimit], isOn: Bool, now: Date = Date()) -> AOMTileState {
        // 9.6.2: as in the panel's line: an old figure isn't the one of now.
        let fresh = limits.filter { !$0.isStale(at: now) }, tight = AgentLimits.tightest(fresh, at: now)
        // 9.16: both presses went to Settings. Off, it is switched on here; on,
        // the list of the accounts opens on the page beside this one.
        let run: @MainActor () -> Void = { AOMAgentUsageList.wish() }
        guard isOn else {
            return AOMTileState(title: "Agent Limits", subtitle: "Press to turn on", symbol: AOMExtra.agentLimits.symbol,
                                needsStep: true, reason: "Off", run: { AOMExtras.shared.set(.agentLimits, on: true) })
        }
        return AOMTileState(title: "Agent Limits",
                            subtitle: tight.map { "\($0.brief) \($0.short)" + ($0.resets.map { ", resets \(AgentLimitsMonitor.clock($0, now: now))" } ?? "") }
                                ?? "Known after the next answer",
                            symbol: AOMExtra.agentLimits.symbol, fraction: tight.map { min(1, $0.used / 100) },
                            value: tight.map { "\($0.percent)%" },
                            bars: fresh.filter { !$0.isOver(at: now) }.sorted { $0.used > $1.used }.prefix(4).map {
                                .init(id: $0.id, title: "\($0.brief) \($0.short)", value: "\($0.percent)%",
                                      fraction: min(1, $0.used / 100), isHigh: $0.used >= 90)
                            }, run: run)
    }

    static let sample: [AgentLimit] = [
        .init(agent: .claude, minutes: 300, used: 62, resets: nil, seen: Date()),
        .init(agent: .claude, minutes: 10_080, used: 91, resets: nil, seen: Date()),
        .init(agent: .codex, minutes: 300, used: 18, resets: nil, seen: Date()),
    ]
}
