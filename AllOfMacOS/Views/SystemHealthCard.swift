import AOMCore
import SwiftUI

/// 9.0: how the Mac is doing, at the head of System Tools — the score as a
/// ring, a word for it, and every point it lost with the button that settles
/// it (CleanMyMac's Smart Care and Sensei show a score; neither says why).
struct SystemHealthCard: View {
    @ObservedObject var monitor: SystemStatusMonitor
    @ObservedObject private var battery = HardwareCareModel.shared
    let resolve: (AOMMacHealth.Area) -> Void

    init(monitor: SystemStatusMonitor, resolve: @escaping (AOMMacHealth.Area) -> Void) {
        self.monitor = monitor
        self.resolve = resolve
    }

    var body: some View {
        let health = AOMPanelStatus.health(monitor)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: AOMSpace.x6) {
                score(health).frame(minWidth: AOMSize.detailMinimum)
                AOMMeterRings(meters: AOMPanelStatus.meters(monitor, battery)).frame(width: AOMSize.healthMeters)
            }
            score(health)
        }
        .padding(AOMSpace.x5)
        .aomCardBackground(radius: AOMRadius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mac Health, \(health.score) of 100, \(health.word)")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tools.health", ["score": health.score, "findings": health.findings.count])
#endif
    }

    /// The ring, the word, and what costs points.
    private func score(_ health: AOMMacHealth) -> some View {
        HStack(alignment: .center, spacing: AOMSpace.x6) {
            ZStack {
                AOMRing(fraction: Double(health.score) / 100, tint: tint(health.score), lineWidth: 12)
                VStack(spacing: 0) {
                    Text("\(health.score)").aomText(AOMFont.recapNumber, AOMColor.text).contentTransition(.numericText())
                    Text("of 100").aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
            .frame(width: AOMSize.ringHealth, height: AOMSize.ringHealth)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(health.word).aomText(AOMFont.focus, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Text(health.findings.isEmpty ? "Disk, memory, heat and battery are all fine"
                         : "\(health.findings.count) thing\(health.findings.count == 1 ? "" : "s") to look at")
                        .aomText(AOMFont.body, AOMColor.textGuide)
                }
                // 9.3.1: as many as the line above counts (five at most); the fourth was left out.
                ForEach(health.findings) { finding in row(finding) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ finding: AOMMacHealth.Finding) -> some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(symbol(finding.area), tint: finding.points >= 20 ? .red : .amber, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(finding.title).aomText(AOMFont.headline, AOMColor.text)
                Text(finding.detail).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: AOMSpace.x2)
            if let action = action(finding.area) {
                Button(action) { resolve(finding.area) }.fixedSize()
            }
        }
    }

    private func tint(_ score: Int) -> AOMTint { score >= 75 ? .green : score >= 55 ? .amber : .red }

    private func symbol(_ area: AOMMacHealth.Area) -> String {
        switch area {
        case .storage: "internaldrive.fill"
        case .memory: "memorychip.fill"
        case .heat: "thermometer.high"
        case .battery: "battery.25percent"
        case .uptime: "clock.arrow.circlepath"
        }
    }

    /// Restarting stays in the Apple menu; a button here would be one click
    /// from losing work.
    private func action(_ area: AOMMacHealth.Area) -> String? {
        switch area {
        case .storage: "Free Up Space"
        case .memory, .heat: "See Processes"
        case .battery: "Battery"
        case .uptime: nil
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
