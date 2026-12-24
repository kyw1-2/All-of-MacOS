import AOMCore
import AppKit
import SwiftUI

// The cards a person turns on in Customize Today: a Focus clock, how the Mac
// is doing, what was captured and copied last, and ways to start something.
// Each says one thing and has one action. And the lines the two lists above
// them share.

/// The Focus clock: the ring and one button. While a round runs it counts
/// down once a second, only while the page is on screen.
struct AOMTodayFocusCard: View {
    let openPage: () -> Void
    @State private var revision = 0
    @State private var isVisible = false

    var body: some View {
        let session = FocusSession.shared
        AOMBentoCard("Focus", trailing: { AOMCardOpenButton("Open Focus", action: openPage) }) {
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
            ring(0, value: "\(plan.focusMinutes)", unit: "min", isBreak: false, spoken: "\(plan.focusMinutes) minutes of focus")
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(plan.rounds > 1 ? "\(plan.rounds) rounds\n\(plan.breakMinutes) min breaks" : "One round")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                start("Start") { FocusSession.shared.startPlan() }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    private func running(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        let session = FocusSession.shared
        return HStack(spacing: AOMSpace.x4) {
            ring(awaits ? 1 : run.progress(at: now),
                 value: awaits ? "0:00" : AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))), unit: nil, isBreak: run.phase.isBreak,
                 spoken: FocusSessionSection.spoken(run, now: now, awaits: awaits))
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(awaits ? "Break over" : run.isPaused(at: now) ? "Paused, apps open"
                     : [run.phase.title, run.roundText].compactMap { $0 }.joined(separator: " "))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                if awaits {
                    start("Start Round \(run.round)") { session.startNextRound() }
                } else if session.canInterrupt {
                    Button("End") { session.stop(announce: true) }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
    }

    /// The one button of the card, in the ring's own colour.
    private func start(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(title, action: run)
            .aomPrimaryButton()
            .accentColor(AOMTint.Day.focus.color)
    }

    private func ring(_ share: Double, value: String, unit: String?, isBreak: Bool, spoken: String) -> some View {
        ZStack {
            FocusRing(progress: share, lineWidth: 13, isBreak: isBreak)
            VStack(spacing: 0) {
                Text(value).aomText(AOMFont.display, AOMColor.text).minimumScaleFactor(0.7).lineLimit(1)
                if let unit { Text(unit).aomText(AOMFont.caption, AOMColor.textGuide) }
            }
            .padding(.horizontal, AOMSpace.x3)
        }
        .frame(width: AOMSize.ringToday, height: AOMSize.ringToday)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// How the Mac is doing: the health score in a word, then four rings with
/// their figures. Sampled every two seconds only while the page is on screen.
struct AOMTodayMacCard: View {
    let openPage: () -> Void
    private let monitor = SystemStatusMonitor.shared
    private let battery = HardwareCareModel.shared
    /// Heard only while Today is on screen (9.3.1): with figures in the menu bar
    /// the card was drawn every two seconds behind another page.
    @StateObject private var observation = AOMPageObservation([SystemStatusMonitor.shared.aomChanges, HardwareCareModel.shared.aomChanges])

    var body: some View {
        let health = AOMPanelStatus.health(monitor)
        AOMBentoCard("This Mac", detail: health.word, trailing: { AOMCardOpenButton("Open System Tools", action: openPage) }) {
            AOMMeterRings(meters: AOMPanelStatus.meters(monitor, battery), beside: true).frame(maxHeight: .infinity)
        }
        .aomOnPageVisibilityChange { visible in
            guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
            monitor.follow("Today", visible)
        }
        .aomObserving(observation)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.mac", ["score": health.score, "word": health.word])
#endif
    }
}

/// Processor, memory, disk and battery as four small rings with their figures:
/// Today's This Mac card (two by two, the figure beside its ring) and System
/// Tools' health card (in a row, the figure under it).
struct AOMMeterRings: View {
    let meters: [AOMPanelStatus.Meter]
    var beside = false

    var body: some View {
        if beside {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x3), count: 2), alignment: .leading, spacing: AOMSpace.x4) {
                ForEach(meters) { meter in
                    HStack(spacing: AOMSpace.x3) {
                        ring(meter)
                        VStack(alignment: .leading, spacing: 0) { figures(meter) }
                        Spacer(minLength: 0)
                    }
                    .modifier(Spoken(meter: meter))
                }
            }
        } else {
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                ForEach(meters) { meter in
                    VStack(spacing: AOMSpace.x0_5) {
                        ring(meter).padding(.bottom, AOMSpace.x0_5)
                        figures(meter)
                    }
                    .frame(maxWidth: .infinity)
                    .modifier(Spoken(meter: meter))
                }
            }
        }
    }

    private func ring(_ meter: AOMPanelStatus.Meter) -> some View {
        ZStack {
            AOMRing(fraction: meter.fraction ?? 0, tint: AOMPanelMeterCell.tint(meter), lineWidth: 6)
            Image(systemName: meter.level == .normal ? meter.symbol : "exclamationmark.triangle.fill")
                .foregroundStyle(meter.level == .normal ? AOMColor.textGuide : AOMColor.warningText)
                .imageScale(.medium)
        }
        .frame(width: AOMSize.ringSmall, height: AOMSize.ringSmall)
    }

    @ViewBuilder private func figures(_ meter: AOMPanelStatus.Meter) -> some View {
        Text(meter.value).aomText(AOMFont.metric, AOMColor.text).lineLimit(1).minimumScaleFactor(0.7)
        Text(meter.title).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1).minimumScaleFactor(0.85)
    }

    private struct Spoken: ViewModifier {
        let meter: AOMPanelStatus.Meter
        func body(content: Content) -> some View {
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(meter.spoken)
                .help(meter.title + ": " + meter.value + ", " + meter.note.lowercased())
        }
    }
}

/// The last captures as pictures and the last copies as lines: click one to
/// open the capture or copy the text again. It reads the two stores itself, so
/// a page without this card doesn't listen to them.
struct AOMTodayRecentCard: View {
    let openPage: (AOMMainTab) -> Void
    let say: (String, AOMTone) -> Void
    @StateObject private var clips = WorkspaceValueProjection(clipboard: ClipboardStore.shared)
    @StateObject private var captures = WorkspaceValueProjection(captures: CaptureHistory.shared)
    @State private var copyGate = WorkspaceCopyGate()
    /// Read in actions, not observed.
    @Environment(\.aomPageActivity) private var pageActivity

    static let captureLimit = 4
    static let clipLimit = 3
    /// How far back a click still finds what its line showed.
    static let reach = 5

    var body: some View {
        let captures = captures.value.head, clips = clips.value.head
        if !captures.isEmpty || !clips.isEmpty {
            AOMBentoCard("Recent", trailing: {
                HStack(spacing: AOMSpace.x2) {
                    if !captures.isEmpty { Button("Captures") { openPage(.capture) } }
                    if !clips.isEmpty { Button("Clipboard") { openPage(.clipboard) } }
                }
                .controlSize(.small)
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
    }

    private func openCapture(_ entry: WorkspaceCaptureSummary.Item) {
        guard !PresetManager.isUIPreview, pageActivity.isActive else { return }
        guard let live = entry.resolve(in: CaptureHistory.shared.entries, limit: Self.reach) else {
            say("This capture changed. Choose it again.", .warning)
            return
        }
        CaptureItemActions.edit(live)
    }

    private func copyClip(_ entry: WorkspaceClipboardSummary.Item) {
        let store = ClipboardStore.shared
        guard !PresetManager.isUIPreview, let current = copyGate.begin(on: pageActivity) else { return }
        Task {
            do {
                let title = try await entry.intent.write(to: store) {
                    guard current() else { return nil }
                    return entry.candidate(in: store.visibleEntries(), limit: Self.reach)
                }
                if current() { say("Copied “\(title)”", .success) }
            } catch is CancellationError {
                if !Task.isCancelled, current() { say("This copy changed or expired.", .warning) }
            } catch {
                if current() { say("Could not copy: \(error.localizedDescription)", .danger) }
            }
        }
    }

    private func captureButton(_ capture: WorkspaceCaptureSummary.Item) -> some View {
        Button { openCapture(capture) } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Group {
                    if let live = capture.resolve(in: CaptureHistory.shared.entries, limit: Self.reach) {
                        CaptureThumbnailView(entry: live, interpolation: .high, contentMode: .fill)
                    } else {
                        AOMColor.sunken
                    }
                }
                .frame(width: AOMSize.recentThumb.width, height: AOMSize.recentThumb.height)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5)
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
        .help("Copy again: \(clip.title)")
        .accessibilityLabel("Copy again: \(clip.title)")
    }
}

// MARK: - Something to know, and what to do about it

/// Something that waits, runs or could be tried, with the one button that
/// deals with it.
struct AOMTodayNote: Identifiable {
    let id: String
    let symbol: String
    let tint: AOMTint
    let title: String
    let detail: String
    let button: String
    /// The page's one filled button: AOM can't work without it.
    var prominent = false
    let run: () -> Void
    /// Hides it for good; nil where it can't be dismissed.
    var dismiss: (() -> Void)?
}

struct AOMTodayNoteRow: View {
    let note: AOMTodayNote

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(note.symbol, tint: note.tint, size: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(note.title).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                Text(note.detail).aomText(AOMFont.callout, AOMColor.textGuide)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if note.prominent {
                    Button(note.button, action: note.run).aomPrimaryButton()
                } else {
                    Button(note.button, action: note.run).buttonStyle(AOMSoftButtonStyle())
                }
            }
            .fixedSize()
            .accessibilityLabel("\(note.button): \(note.title)")
            if let dismiss = note.dismiss { AOMIconButton("xmark", label: "Hide “\(note.title)”", action: dismiss) }
        }
        .frame(minHeight: AOMSize.rowDouble)
        .accessibilityElement(children: .contain)
    }
}

/// How many built-in features are still off, and the way to them. 9.3.1:
/// counted each time Today comes on screen, and only what is off, as the list
/// it opens does: it said how many there are in all, for good.
struct AOMTodayReadyCard: View {
    let openPage: () -> Void
    @State private var count = 0

    var body: some View {
        // A stack is there while it is empty, so it hears that it is shown.
        VStack(spacing: 0) {
            if count > 0 {
                Button(action: openPage) {
                    HStack(spacing: AOMSpace.x3) {
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(count == 1 ? "1 feature is ready to turn on" : "\(count) features are ready to turn on")
                                .aomText(AOMFont.headline, AOMColor.text)
                            Text("Nothing turns on until you choose it").aomText(AOMFont.callout, AOMColor.textGuide)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(AOMFont.callout.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .padding(.horizontal, AOMSpace.x5)
                    .padding(.vertical, AOMSpace.x3)
                }
                .buttonStyle(AOMCardButtonStyle())
            }
        }
        .onAppear(perform: recount)
        .aomOnPageVisibilityChange { visible in if visible { recount() } }
    }

    private func recount() { count = DormantFeature.all().filter { !$0.isOn }.count }
}

// MARK: - What runs now

/// A session among what is on now, with the way to end it.
struct AOMTodayLiveLine: View {
    let note: AOMTodayNote

    var body: some View {
        AOMBoardLine(time: AOMBoardItem.Status.now.word, color: note.tint.tile, title: note.title, detail: note.detail) {
            Button(note.button, action: note.run).controlSize(.small).accessibilityLabel("\(note.button): \(note.title)")
        }
        .help(note.detail)
        .accessibilityElement(children: .contain)
    }
}

/// The recording: how long it is, Pause and Stop. Only this line redraws each
/// second (7.53).
struct AOMTodayRecordingLine: View {
    let stop: () -> Void
    @ObservedObject private var recording = ScreenRecordingService.shared

    var body: some View {
        let paused = recording.isPaused
        AOMBoardLine(time: AOMFormatters.clock(recording.elapsedSeconds), color: AOMTint.Day.recording.color,
                     title: paused ? "Recording paused" : "Recording the screen") {
            HStack(spacing: AOMSpace.x2) {
                Button(paused ? "Resume" : "Pause") { recording.togglePause() }
                Button("Stop", action: stop).aomPrimaryButton().tint(AOMColor.recording)
            }
            .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording, \(FocusDurationFormat.spoken(TimeInterval(recording.elapsedSeconds)))")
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
    @Environment(\.aomReduceMotion) private var reduceMotion

    var body: some View {
        if total > 0 {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack {
                    Text("Quick Actions").aomText(AOMFont.cardTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let expanded {
                        Button(expanded.wrappedValue ? "Show Less" : "Show All (\(total))") {
                            withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { expanded.wrappedValue.toggle() }
                        }
                        .controlSize(.small)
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
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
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
                    Text(title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text).lineLimit(1).minimumScaleFactor(0.85)
                    Text(state == .running ? "Running" : failed ? "Last run failed" : note)
                        .aomText(AOMFont.callout, failed ? AOMColor.dangerText : AOMColor.textGuide).lineLimit(1)
                }
            }
            .padding(AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(AOMCardButtonStyle(radius: AOMRadius.card))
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
