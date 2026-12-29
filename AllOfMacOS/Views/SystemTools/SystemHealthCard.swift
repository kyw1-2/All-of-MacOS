import AOMCore
import SwiftUI

/// Keep warnings visible while the hardware diagram is closed.
struct SystemHealthCard: View {
    @ObservedObject var monitor: SystemStatusMonitor
    @ObservedObject private var care = HardwareCareModel.shared
    let chosen: AOMMacPart?
    @Binding var showsChart: Bool
    let choose: (AOMMacPart) -> Void
    let resolve: (AOMMacHealth.Area) -> Void
    @State private var showsScore = ProcessInfo.processInfo.arguments.contains("--aom-preview-mac-score") && PresetManager.isUIPreview
    @AppStorage("AOMToolsShowsOverview") private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let health = AOMPanelStatus.health(monitor), plan = AOMMacPlan.now(monitor, care)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            let days = Int(monitor.uptime / 86_400)
            let system = "macOS \(SystemInfo.versionText(ProcessInfo.processInfo.operatingSystemVersion)) · \(SystemToolCatalog.available.count) tools"
            AOMPageHeader("This Mac", subtitle: days > 0 ? system + (days == 1 ? " · 1 day up" : " · \(days) days up") : system,
                          help: "Search all categories. Star a tool to keep it at the top.") {
                AOMFoldButton("System Overview", isExpanded: $expanded)
                Button(showsChart ? "Hide Chart" : "Show Chart") {
                    withAnimation(reduceMotion ? nil : AOMMotion.standard) { showsChart.toggle() }
                }
                .help("The processor's last minute, the memory or the startup disk, with its processes")
                Button { AOMSetupRoute.stats.open() } label: {
                    Label("Menu Bar Stats", systemImage: "cpu")
                }
                .help("Show CPU, memory or network speed beside the AOM icon")
            }
            if expanded || showsScore || chosen != nil {
                diagram(plan, health)
            } else {
                ForEach(health.findings.filter { $0.area != .uptime }) { finding in
                    HStack {
                        Text(finding.title).aomText(AOMFont.body, AOMColor.warningText)
                        Spacer()
                        if let action = action(finding.area) {
                            Button(action.title) { resolve(finding.area) }.help(action.help)
                        }
                    }
                }
            }
        }
        .onAppear { if showsScore || chosen != nil { expanded = true } }
        .onChange(of: chosen) { _, part in if part != nil { expanded = true } }
        .onChange(of: expanded) { _, shown in
            if !shown {
                showsScore = false
                if let chosen { choose(chosen) }
            }
        }
        .aomOnPageVisibilityChange { visible in if visible { care.appear() } else { care.disappear() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tools.health", ["score": health.score, "findings": health.findings.count, "parts": plan.meters.count,
                                            "care": plan.care.count, "part": chosen?.rawValue ?? "", "showsScore": showsScore])
#endif
    }

    private func diagram(_ plan: AOMMacPlan, _ health: AOMMacHealth) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: AOMSpace.x8) {
                AOMMacDrawing(plan: plan, chosen: chosen, choose: choose)
                // ViewThatFits measures the ideal width. Allow the headline to
                // wrap before moving the entire drawing below it.
                words(health).frame(minWidth: AOMSize.detailMinimum, idealWidth: AOMSize.detailMinimum,
                                    maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x5) {
                words(health)
                AOMMacDrawing(plan: plan, chosen: chosen, choose: choose)
            }
        }
    }

    private var missingReadings: [String] {
        guard !PresetManager.isUIPreview else { return [] }
        var names: [String] = []
        if (monitor.disk?.total ?? 0) <= 0 { names.append("Startup disk") }
        if monitor.memory?.pressureLevel == nil { names.append("Memory pressure") }
        return names
    }

    private func words(_ health: AOMMacHealth) -> some View {
        let missing = missingReadings
        return VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Button { withAnimation(reduceMotion ? nil : AOMMotion.standard) { showsScore.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(missing.isEmpty ? "Mac Health · \(health.score)/100" : monitor.disk == nil ? "Mac Health · Checking…" : "Mac Health · Unavailable").aomText(AOMFont.section, AOMColor.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.right").aomText(AOMFont.callout.weight(.bold), AOMColor.textGuide)
                        .rotationEffect(.degrees(showsScore ? 90 : 0)).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showsScore ? "Hide how this is worked out" : "Show how this is worked out")
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(showsScore ? "Expanded" : "Collapsed")
            if showsScore {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    if missing.isEmpty {
                        Text(health.arithmetic).aomText(AOMFont.headline.monospacedDigit(), AOMColor.text)
                            .accessibilityLabel("Mac Health, \(health.score) of 100, \(health.word)")
                    } else {
                        Text("No reading for \(missing.formatted(.list(type: .and))).")
                            .aomText(AOMFont.callout, AOMColor.textGuide)
                        Button("Check Again") { monitor.refreshReadings() }
                    }
                    ForEach(health.findings) { row($0) }
                }
                .transition(.opacity)
            }
            AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
                ForEach(health.findings) { finding in
                    if let action = action(finding.area) {
                        Button(action.title) { resolve(finding.area) }.help(action.help)
                    }
                }
            }
            .buttonStyle(AOMSoftButtonStyle())
        }
    }

    private func row(_ finding: AOMMacHealth.Finding) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
            Text("−\(finding.points)").aomText(AOMFont.headline.monospacedDigit(), AOMColor.textGuide)
                .frame(minWidth: AOMSpace.x6, alignment: .trailing)
            VStack(alignment: .leading, spacing: 0) {
                Text(finding.title).aomText(AOMFont.body, AOMColor.text)
                Text(finding.detail).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(finding.points) points for \(finding.title). \(finding.detail)")
    }

    private func action(_ area: AOMMacHealth.Area) -> (title: String, help: String)? {
        switch area {
        case .storage: ("Free Up Space…", "Look for what can go")
        case .memory: ("See What Uses Memory…", "The apps by their memory")
        case .heat: ("See What Is Busy…", "The apps by their share of the processor")
        case .battery: ("Battery", "Its health and how it is charged")
        case .uptime: ("Restart…", "macOS asks before anything quits")
        }
    }
}

extension SystemToolGroup {
    var tint: AOMTint {
        switch self {
        case .toggles: .indigo
        case .display: .blue
        case .power: .green
        case .apps: .purple
        case .storage: .orange
        case .network: .sky
        case .homebrew: .amber
        case .fixIt: .red
        case .tweaks: .steel
        }
    }
}
