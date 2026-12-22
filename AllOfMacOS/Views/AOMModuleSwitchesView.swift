import AOMCore
import SwiftUI

/// 7.3: Settings › Modules — each module's switch, what it does,
/// and the launcher shown as always on (DeepSeek v2 §5.2: no switch to
/// turn off the launcher, Ask AI, snippets and Kill Apps by mistake).
struct AOMModuleSwitchesRows: View {
    @ObservedObject private var switches = AOMModuleSwitches.shared
    @State private var refusal: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                AOMIconTile("magnifyingglass", tint: .graphite)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Launcher").font(AOMFont.body)
                    AOMFootnote("⌥Space, Ask AI, snippets and Kill Apps", detail: "⌥Space, Ask AI, snippets, Kill Apps — the rest of AOM is reached through it")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                Spacer(minLength: AOMSpace.x3)
                Text("Always on").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(AOMColor.textSecondary.opacity(0.12)))
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .accessibilityElement(children: .combine)
            ForEach(AOMModuleSwitch.allCases) { module in
                row(module)
                    .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowInset + AOMIcon.sidebarTile + AOMSpace.x2) }
            }
            if let refusal {
                Text(refusal).font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                    .padding(.horizontal, AOMSpace.rowInset).padding(.bottom, AOMSpace.x2)
            }
            AOMFootnote("Off stops a module at once; its settings are kept", detail: "Off stops what the module watches and runs in the background, at once and without a restart; its settings are kept for when you turn it back on.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.rowInset).padding(.vertical, AOMSpace.x2)
        }
    }

    private func row(_ module: AOMModuleSwitch) -> some View {
        HStack(spacing: AOMSpace.x2) {
            AOMIconTile(module.symbol, tint: module.tint, active: switches.isOn(module))
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title).font(AOMFont.body)
                Text(guide: module.detail + (module.runsInBackground ? "" : " · nothing runs until you use it"))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                #if DEBUG
                if let counter = switches.counters[module] {
                    Text("started \(counter.starts) · stopped \(counter.stops)").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                #endif
            }
            Spacer(minLength: AOMSpace.x3)
            Toggle(module.title, isOn: Binding(get: { switches.isOn(module) }, set: { on in
                refusal = switches.set(module, on: on)
            }))
            .labelsHidden()
            .toggleStyle(AOMRowSwitchStyle())
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
    }
}

extension AOMModuleSwitch {
    /// 9.0: each module's icon tile, dealt from the same family as the tools'.
    var tint: AOMTint {
        let family: [AOMTint] = [.blue, .orange, .teal, .indigo, .rose, .green, .amber, .sky, .purple, .fuchsia, .steel, .red]
        let index = Self.allCases.firstIndex(of: self) ?? 0
        return family[index % family.count]
    }
}
