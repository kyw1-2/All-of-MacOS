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
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            let days = Int(monitor.uptime / 86_400)
            let system = "macOS \(SystemInfo.versionText(ProcessInfo.processInfo.operatingSystemVersion)) · \(SystemToolCatalog.available.count) tools"
            AOMPageHeader("This Mac", subtitle: days > 0 ? system + (days == 1 ? " · 1 day up" : " · \(days) days up") : system,
                          status: healthStatus(health), help: "Open a reading to see its tools, or view the system diagram and chart for details.") {
                Button { AOMSetupRoute.stats.open() } label: {
                    Label("Menu Bar Stats", systemImage: "cpu")
                }
                .help("Show CPU, memory or network speed beside the AOM icon")
            }

            // Outstanding warnings never disappear when the diagram or the
            // score is closed. Show the measured finding and its next step.
            attention(health)
            // A simple list/grid of current readings is always visible and
            // actionable; the spatial illustration is a detail, not the
            // user's only way to discover the hardware tools.
            summaryReadings(plan)
            AOMFlowLayout(spacing: AOMSpace.x2, lineSpacing: AOMSpace.x2) {
                AOMFoldButton("System Details", isExpanded: $expanded)
                    .help("Open the Mac diagram and health score calculation")
                Button(showsChart ? "Hide Chart" : "Show Chart") {
                    withAnimation(reduceMotion ? nil : AOMMotion.standard) { showsChart.toggle() }
                }
                .help("The processor's last minute, the memory or the startup disk, with its processes")
                .accessibilityValue(showsChart ? "Chart shown" : "Chart hidden")
            }
            .buttonStyle(AOMSoftButtonStyle())
            if expanded || showsScore {
                diagram(plan, health)
            }
        }
        .onAppear { if showsScore { expanded = true } }
        .onChange(of: expanded) { _, shown in
            if !shown { showsScore = false }
        }
        .aomOnPageVisibilityChange { visible in if visible { care.appear() } else { care.disappear() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tools.health", ["score": health.score, "findings": health.findings.count, "parts": plan.meters.count,
                                            "care": plan.care.count, "part": chosen?.rawValue ?? "", "showsScore": showsScore])
#endif
    }

    private func healthStatus(_ health: AOMMacHealth) -> AOMStatus {
        let count = health.findings.filter { $0.area != .uptime }.count
        if count > 0 { return AOMStatus(count == 1 ? "1 finding" : "\(count) findings", tone: .warning) }
        if !missingReadings.isEmpty { return AOMStatus("Readings incomplete", tone: .neutral) }
        // A health score is not a device-wide diagnostic. Only say what
        // these particular readings have, not "All good" or "Healthy".
        return AOMStatus("No urgent findings", tone: .neutral)
    }

    @ViewBuilder private func attention(_ health: AOMMacHealth) -> some View {
        let findings = health.findings.filter { $0.area != .uptime }
        let missing = missingReadings
        if !findings.isEmpty || !missing.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                AOMSectionTitle("Needs attention")
                if !missing.isEmpty {
                    AOMNotice(.info, "Some readings are not available",
                              detail: missing.formatted(.list(type: .and))) {
                        Button("Check Again") { monitor.refreshReadings() }
                    }
                }
                ForEach(findings) { finding in
                    AOMNotice(.warning, finding.title, detail: finding.detail) {
                        if let next = action(finding.area) {
                            Button(next.title) { resolve(finding.area) }.help(next.help)
                        }
                    }
                }
            }
        }
    }

    /// What leads the page: whatever is out of its usual range, then the
    /// processor, memory, disk and battery.
    static func leading(_ parts: [AOMMacPart], warns: (AOMMacPart) -> Bool) -> [AOMMacPart] {
        let abnormal = parts.filter(warns)
        return abnormal + parts.filter { !warns($0) }.prefix(max(0, 4 - abnormal.count))
    }

    /// Four figures read at a glance, and one quiet line for the others. Each
    /// is a button for its part's tools.
    private func summaryReadings(_ plan: AOMMacPlan) -> some View {
        let order: [AOMMacPart] = [.cpu, .memory, .disk, .battery, .heat, .network, .display]
        let parts = order.filter { plan.meters[$0] != nil }
        let lead = Self.leading(parts) { plan.meters[$0]?.level != .normal }
        let rest = parts.filter { !lead.contains($0) }
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x4, alignment: .topLeading), count: max(1, min(4, lead.count))),
                      alignment: .leading, spacing: AOMSpace.x2) {
                ForEach(lead) { part in
                    if let meter = plan.meters[part] { reading(part, meter) { leadingFigure(part, meter) } }
                }
            }
            if !rest.isEmpty {
                AOMDivider()
                AOMFlowLayout(spacing: AOMSpace.x6, lineSpacing: AOMSpace.x1) {
                    ForEach(rest) { part in
                        if let meter = plan.meters[part] {
                            reading(part, meter) {
                                HStack(spacing: AOMSpace.x2) {
                                    Text(meter.title).aomText(AOMFont.callout, AOMColor.textGuide)
                                    Text(meter.value).aomText(AOMFont.callout.weight(.medium).monospacedDigit(), AOMColor.text)
                                    if chosen == part { chosenMark }
                                }
                                .frame(minHeight: AOMIcon.hitArea)
                            }
                        }
                    }
                }
            }
        }
    }

    private func leadingFigure(_ part: AOMMacPart, _ meter: AOMPanelStatus.Meter) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x1) {
                Text(meter.title).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                if chosen == part { chosenMark }
            }
            Text(meter.value).aomText(AOMFont.display, AOMColor.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(meter.note).aomText(AOMFont.callout, meter.level == .normal ? AOMColor.textGuide : AOMColor.warningText).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chosenMark: some View {
        Image(systemName: "checkmark").aomText(AOMFont.caption.weight(.semibold), AOMColor.accent).accessibilityHidden(true)
    }

    private func reading<Face: View>(_ part: AOMMacPart, _ meter: AOMPanelStatus.Meter, @ViewBuilder face: () -> Face) -> some View {
        Button { choose(part) } label: {
            face().padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1).contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .padding(.horizontal, -AOMSpace.x2)
        .help("\(meter.title): \(meter.note)")
        .accessibilityLabel(meter.spoken)
        .accessibilityHint(chosen == part ? "Return to overview tools" : "Open \(part.title) tools")
        .accessibilityAddTraits(.aomSelected(chosen == part, base: .isButton))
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
                ForEach(health.findings.filter { $0.area == .uptime }) { finding in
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
