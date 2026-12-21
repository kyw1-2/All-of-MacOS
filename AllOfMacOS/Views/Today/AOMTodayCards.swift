import AOMCore
import AppKit
import SwiftUI

// 9.0 (second pass): the cells under Today's sky. Each says one thing and has
// one action (the bento rule): a Focus clock, how the Mac is doing, what was
// captured and copied last, what needs you, and ways to start something.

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

    var body: some View {
        let health = AOMPanelStatus.health(monitor)
        AOMBentoCard("This Mac", detail: "\(health.word), \(health.score) of 100", trailing: {
            Button { openPage() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Open System Tools")
        }) {
            AOMMeterRings(meters: AOMPanelStatus.meters(monitor, battery))
        }
        .aomOnPageVisibilityChange { visible in
            guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
            if visible { monitor.start() } else { monitor.stop() }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.mac", ["score": health.score, "word": health.word])
#endif
    }
}

/// Processor, memory, disk and battery as four small rings with their figures:
/// Today's This Mac card and System Tools' health card.
struct AOMMeterRings: View {
    let meters: [AOMPanelStatus.Meter]

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x2) {
            ForEach(meters) { meter in
                VStack(spacing: AOMSpace.x1) {
                    ZStack {
                        AOMRing(fraction: meter.fraction ?? 0, tint: AOMPanelMeterCell.tint(meter), lineWidth: 6)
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

// MARK: - Something to know, and what to do about it

/// One line of a Today card: something to fix, a session that runs, or an
/// idea, each with the one button that deals with it.
struct AOMTodayNote: Identifiable {
    enum Kind { case fixNow, session, suggestion }

    let id: String
    var kind: Kind = .fixNow
    let symbol: String
    let tint: AOMTint
    let title: String
    let detail: String
    let button: String
    let run: () -> Void
}

struct AOMTodayNoteRow: View {
    let note: AOMTodayNote
    /// Hides a suggestion; nil where a line can't be dismissed.
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(note.symbol, tint: note.tint, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(note.title).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                Text(note.detail).aomText(AOMFont.callout, AOMColor.textGuide)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(note.button, action: note.run)
                .buttonStyle(AOMSoftButtonStyle())
                .accessibilityLabel("\(note.button): \(note.title)")
            if let dismiss { AOMIconButton("xmark", label: "Hide “\(note.title)”", action: dismiss) }
        }
        .frame(minHeight: AOMSize.rowDouble)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Quick actions

/// How many quick actions sit side by side, and how many before Show All.
enum AOMTodayActionGrid {
    /// Pure: as many tiles as fit side by side, two to six.
    static func columns(width: CGFloat) -> Int {
        min(6, max(2, Int((width + AOMSpace.x3) / (AOMSize.todayChip + AOMSpace.x3))))
    }

    /// Pure: one row, or two where a row holds few.
    static func foldedCount(columns: Int) -> Int { columns >= 5 ? columns : columns * 2 }
}

/// Ways to start something, as Shortcuts draws its tiles.
struct AOMTodayActions<Tiles: View>: View {
    let total: Int
    let columns: Int
    /// Nil when everything already fits.
    var expanded: Binding<Bool>?
    @ViewBuilder let tiles: Tiles

    var body: some View {
        if total > 0 {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Quick Actions").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let expanded {
                        Button(expanded.wrappedValue ? "Show Less" : "Show All (\(total))") {
                            withAnimation(AOMMotion.inlineFold) { expanded.wrappedValue.toggle() }
                        }
                        .buttonStyle(.link)
                    }
                }
                .padding(.horizontal, AOMSpace.x1)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x3), count: columns),
                          alignment: .leading, spacing: AOMSpace.x3) { tiles }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Quick Actions")
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("workspace.actions", ["total": total, "columns": columns, "expanded": expanded?.wrappedValue ?? false])
#endif
        }
    }
}

/// One quick action: the icon, the name, and its keys or the tool it is from.
struct AOMTodayActionTile: View {
    let title: String
    let symbol: String
    let tint: AOMTint
    var active = true
    let note: String
    var state: AOMRunState = .idle
    let help: String
    let action: () -> Void

    private var failed: Bool { if case .failed = state { return true }; return false }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack {
                    AOMIconTile(symbol, tint: tint, size: AOMIcon.actionTile, active: active)
                    Spacer(minLength: 0)
                    if state == .running {
                        ProgressView().controlSize(.small)
                    } else if failed {
                        Image(systemName: AOMTone.danger.symbol).foregroundStyle(AOMColor.danger)
                    }
                }
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(title).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).minimumScaleFactor(0.85)
                    Text(state == .running ? "Running" : failed ? "Last run failed" : note)
                        .aomText(AOMFont.callout, failed ? AOMColor.dangerText : AOMColor.textGuide).lineLimit(1)
                }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(AOMCardButtonStyle())
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(state == .running ? "Running" : failed ? "Last run failed" : note)
    }
}

/// Drag a built-in action onto another to put it in front of it.
struct AOMQuickActionReorder: ViewModifier {
    let kind: WorkspaceQuickActionKind
    let drop: (WorkspaceQuickActionKind) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .aomDropTarget(targeted, radius: AOMRadius.card)
            .draggable(kind.rawValue)
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first.flatMap(WorkspaceQuickActionKind.init(rawValue:)), dragged != kind else { return false }
                drop(dragged)
                return true
            } isTargeted: { targeted = $0 }
    }
}
