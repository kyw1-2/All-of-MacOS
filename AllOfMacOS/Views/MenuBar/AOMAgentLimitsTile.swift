import AOMCore
import SwiftUI

/// The limits of the coding agents on the Tools page (9.4, feature 1): the
/// tightest one on a small tile, a bar for each on the large one. The monitor
/// tells of a change by itself, so the tile reads nothing.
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
    }

    static func state(_ limits: [AgentLimit], isOn: Bool, now: Date = Date()) -> AOMTileState {
        let tight = AgentLimits.tightest(limits, at: now)
        let run: @MainActor () -> Void = { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
        guard isOn else {
            return AOMTileState(title: "Agent Limits", subtitle: "Turn on in Settings", symbol: AOMExtra.agentLimits.symbol,
                                needsStep: true, reason: "Off", run: run)
        }
        return AOMTileState(title: "Agent Limits",
                            subtitle: tight.map { "\($0.agent.name) \($0.short)" + ($0.resets.map { ", resets \(AgentLimitsMonitor.clock($0, now: now))" } ?? "") }
                                ?? "Known after the next answer",
                            symbol: AOMExtra.agentLimits.symbol, fraction: tight.map { min(1, $0.used / 100) },
                            value: tight.map { "\($0.percent)%" },
                            bars: limits.filter { !$0.isOver(at: now) }.sorted { $0.used > $1.used }.prefix(4).map {
                                .init(id: $0.id, title: "\($0.agent.name) \($0.short)", value: "\($0.percent)%",
                                      fraction: min(1, $0.used / 100), isHigh: $0.used >= 90)
                            }, run: run)
    }

    static let sample: [AgentLimit] = {
        let now = Date(timeIntervalSinceReferenceDate: 820_000_000), later = Date.distantFuture
        return [.init(agent: .claude, minutes: 300, used: 62, resets: nil, seen: now), .init(agent: .claude, minutes: 10_080, used: 91, resets: nil, seen: now),
                .init(agent: .codex, minutes: 300, used: 18, resets: nil, seen: now)].map { limit in
            var limit = limit
            limit.seen = min(later, Date())
            return limit
        }
    }()
}
