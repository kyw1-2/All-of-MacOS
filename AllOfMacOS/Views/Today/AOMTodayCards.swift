import AOMCore
import AppKit
import SwiftUI

// 9.0 (second pass): the cells under Today's sky. Each says one thing and has
// one action (the bento rule): a Focus clock, how the Mac is doing, what was
// captured and copied last, and six ways to start something.

/// The Focus clock: the ring and one button. While a round runs it counts
/// down once a second, only while the page is on screen.
struct AOMTodayFocusCard: View {
    let openPage: () -> Void
    @State private var revision = 0
    @State private var isVisible = false

    var body: some View {
        let session = FocusSession.shared
        AOMBentoCard("Focus", trailing: {
            Button { openPage() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open Focus")
        }) {
            if let run = session.run, isVisible {
                TimelineView(.periodic(from: .now, by: 1)) { context in running(run, now: context.date, awaits: session.awaitsNextRound) }
            } else if let run = session.run {
                running(run, now: Date(), awaits: session.awaitsNextRound)
            } else {
                idle(FocusSession.plan)
            }
        }
        .id(revision)
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in revision += 1 }
        .aomOnPageVisibilityChange { isVisible = $0 }
    }

    private func idle(_ plan: FocusSessionPlan) -> some View {
        HStack(spacing: AOMSpace.x4) {
            ring(0, value: "\(plan.focusMinutes)", unit: "min", isBreak: false)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(plan.rounds > 1 ? "\(plan.rounds) rounds, \(plan.breakMinutes) min breaks" : "One round")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Start") { FocusSession.shared.startPlan() }
                    .aomPrimaryButton()
            }
            Spacer(minLength: 0)
        }
    }

    private func running(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        let session = FocusSession.shared
        return HStack(spacing: AOMSpace.x4) {
            ring(awaits ? 1 : run.progress(at: now),
                 value: awaits ? "0:00" : AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))), unit: nil, isBreak: run.phase.isBreak)
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(awaits ? "Break over" : run.isPaused(at: now) ? "Paused, apps open"
                     : [run.phase.title, run.roundText].compactMap { $0 }.joined(separator: " "))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                if awaits {
                    Button("Start Round \(run.round)") { session.startNextRound() }.aomPrimaryButton()
                } else if session.canInterrupt {
                    Button("End") { session.stop(announce: true) }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func ring(_ share: Double, value: String, unit: String?, isBreak: Bool) -> some View {
        ZStack {
            FocusRing(progress: share, lineWidth: 9, isBreak: isBreak)
            VStack(spacing: 0) {
                Text(value).aomText(AOMFont.metricLarge, AOMColor.text).minimumScaleFactor(0.7).lineLimit(1)
                if let unit { Text(unit).aomText(AOMFont.caption, AOMColor.textGuide) }
            }
            .padding(.horizontal, AOMSpace.x3)
        }
        .frame(width: AOMSize.ringCard, height: AOMSize.ringCard)
        .accessibilityElement(children: .combine)
    }
}

/// How the Mac is doing: the health score in a word, then four rings with
/// their figures. Sampled every two seconds only while the page is on screen.
struct AOMTodayMacCard: View {
    let openPage: () -> Void
    @StateObject private var monitor = SystemStatusMonitor()
    @ObservedObject private var battery = HardwareCareModel.shared

    private static let tints: [String: AOMTint] = ["cpu": .blue, "memory": .purple, "disk": .orange, "battery": .green, "network": .teal]

    var body: some View {
        let health = AOMPanelStatus.health(monitor)
        AOMBentoCard("This Mac", detail: "\(health.word), \(health.score) of 100", trailing: {
            Button { openPage() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open System Tools")
        }) {
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                ForEach(AOMPanelStatus.meters(monitor, battery)) { meter in
                    VStack(spacing: AOMSpace.x1) {
                        ZStack {
                            AOMRing(fraction: meter.fraction ?? 0, tint: tint(meter), lineWidth: 6)
                            Image(systemName: meter.level == .normal ? meter.symbol : "exclamationmark.triangle.fill")
                                .foregroundStyle(meter.level == .normal ? AOMColor.textGuide : AOMColor.warningText)
                                .imageScale(.medium)
                        }
                        .frame(width: AOMSize.ringSmall, height: AOMSize.ringSmall)
                        Text(meter.value).aomText(AOMFont.metric, AOMColor.text).lineLimit(1).minimumScaleFactor(0.7)
                        Text(meter.title).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(meter.spoken)
                    .help(meter.title + ": " + meter.value + ", " + meter.note.lowercased())
                }
            }
        }
        .aomOnPageVisibilityChange { visible in
            guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
            if visible { monitor.start() } else { monitor.stop() }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.mac", ["score": health.score, "word": health.word])
#endif
    }

    private func tint(_ meter: AOMPanelStatus.Meter) -> AOMTint {
        switch meter.level {
        case .normal: Self.tints[meter.id] ?? .blue
        case .high: .amber
        case .critical: .red
        }
    }
}

/// The last captures as pictures and the last copies as lines: click one to
/// open the capture or copy the text again.
struct AOMTodayRecentCard: View {
    let captures: [WorkspaceCaptureSummary.Item]
    let clips: [WorkspaceClipboardSummary.Item]
    let picture: (WorkspaceCaptureSummary.Item) -> NSImage?
    let openCapture: (WorkspaceCaptureSummary.Item) -> Void
    let copyClip: (WorkspaceClipboardSummary.Item) -> Void
    let openPage: (AOMMainTab) -> Void

    static let captureLimit = 4
    static let clipLimit = 3

    var body: some View {
        AOMBentoCard("Recent", trailing: {
            HStack(spacing: AOMSpace.x3) {
                if !captures.isEmpty { Button("Captures") { openPage(.capture) } }
                if !clips.isEmpty { Button("Clipboard") { openPage(.clipboard) } }
            }
            .buttonStyle(.link)
        }) {
            if !captures.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        ForEach(captures.prefix(Self.captureLimit), id: \.id) { capture in captureButton(capture) }
                    }
                }
                .scrollIndicators(.never)
            }
            if !clips.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(clips.prefix(Self.clipLimit).enumerated()), id: \.element.id) { index, clip in
                        if index > 0 { AOMDivider().padding(.leading, AOMSpace.x2) }
                        clipRow(clip)
                    }
                }
            }
        }
    }

    private func captureButton(_ capture: WorkspaceCaptureSummary.Item) -> some View {
        Button { openCapture(capture) } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Group {
                    if let image = picture(capture) {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    } else {
                        AOMColor.sunken
                    }
                }
                .frame(width: AOMSize.recentThumb.width, height: AOMSize.recentThumb.height)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.dropZone, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AOMRadius.dropZone, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5)
                }
                Text(capture.displayName).aomText(AOMFont.callout, AOMColor.text).lineLimit(1).truncationMode(.middle)
                    .frame(width: AOMSize.recentThumb.width, alignment: .leading)
            }
        }
        .buttonStyle(LauncherChipPressStyle())
        .help("Edit \(capture.displayName)")
        .accessibilityLabel("Edit capture \(capture.displayName)")
    }

    private func clipRow(_ clip: WorkspaceClipboardSummary.Item) -> some View {
        Button { copyClip(clip) } label: {
            HStack(spacing: AOMSpace.x2) {
                Text(clip.title).aomText(AOMFont.body, AOMColor.text).lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                if let source = clip.sourceName { Text(source).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1) }
                Image(systemName: "doc.on.doc").foregroundStyle(AOMColor.textGuide).imageScale(.small).accessibilityHidden(true)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("Copy again")
        .accessibilityLabel("Copy again: \(clip.title)")
    }
}

/// Six ways to start something, as Shortcuts draws its tiles: the tool's icon,
/// the name and its keys.
struct AOMTodayActions: View {
    static let kinds: [WorkspaceQuickActionKind] = [.captureArea, .recordScreen, .copyText, .clipboardHistory, .windowSwitcher, .dropShelf]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: AOMSize.todayChip), spacing: AOMSpace.x3)], alignment: .leading, spacing: AOMSpace.x3) {
            ForEach(Self.kinds) { kind in
                Button { kind.run() } label: {
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        AOMIconTile(kind.symbol, tint: kind.module.tint, size: AOMIcon.actionTile)
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(kind.title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).minimumScaleFactor(0.85)
                            Text(kind.shortcut ?? " ").aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                        }
                    }
                    .padding(AOMSpace.x3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(AOMCardButtonStyle())
                .help(kind.help + (kind.shortcut.map { " (\($0))" } ?? ""))
                .accessibilityLabel(kind.title)
            }
        }
    }
}
