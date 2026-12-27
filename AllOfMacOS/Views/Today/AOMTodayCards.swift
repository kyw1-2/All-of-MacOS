import AOMCore
import AppKit
import SwiftUI

// What stands on Today beside its headline and instruments: ways to start
// something, what AOM did, and the cards a person turns on in Customize Today —
// a Focus clock, what was captured and copied last. Each says one thing. And
// the lines its lists share.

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
                Text(awaits ? "Break over" : run.isPaused(at: now) ? FocusSessionSection.openWords(run)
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

/// Processor, memory, disk and battery as four small rings in a row with their
/// figures under them: System Tools' health card.
struct AOMMeterRings: View {
    let meters: [AOMPanelStatus.Meter]

    var body: some View {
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

// MARK: - What AOM did

/// The automations that ran, the files the rules sorted, the captures and the
/// copies of today, the latest first and each once with how often; on a day
/// without any, the week's (9.4). Over them the tasks that take a while. With
/// nothing at all, three things to begin with.
struct AOMTodayWorkCard: View {
    let work: AOMWorkToday.Work
    let now: Date
    var compact = false
    @State private var expandedActivity = false
    @Environment(\.aomReduceMotion) private var reduceMotion
    let openPage: (AOMMainTab) -> Void
    let newAutomation: () -> Void
    @ObservedObject private var jobs = AOMJobs.shared

    static let limit = 6
    static let jobLimit = 2

    var body: some View {
        let tasks = Array(jobs.listed.prefix(Self.jobLimit))
        let capacity = Self.limit - tasks.count * 2
        let shown = Array(work.lines.prefix(compact && !expandedActivity ? min(3, capacity) : capacity))
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text(work.lines.isEmpty ? "Get Started" : work.isToday ? "Recent Activity" : "This Week")
                    .aomText(AOMFont.cardTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Recap") { openPage(.insights) }.controlSize(.small).accessibilityLabel("Open Recap")
            }
            if !tasks.isEmpty { VStack(spacing: AOMSpace.x3) { ForEach(tasks) { AOMJobRow(job: $0) } } }
            if shown.isEmpty, tasks.isEmpty {
                VStack(spacing: AOMSpace.x1) { ForEach(starters) { AOMTodayNoteRow(note: $0) } }
            } else {
                // A row's own margin stands outside the card's, so its words
                // begin under the title.
                VStack(spacing: 0) { ForEach(shown) { row($0) } }.padding(.horizontal, -AOMSpace.x2)
                if compact && min(capacity, work.lines.count) > 3 {
                    Button(expandedActivity ? "Show Less" : "Show All (\(min(capacity, work.lines.count)))") {
                        withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { expandedActivity.toggle() }
                    }
                    .buttonStyle(.link)
                }
            }
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.work", ["lines": work.lines.count, "shown": shown.count, "today": work.isToday])
#endif
    }

    private func row(_ line: AOMWorkLine) -> some View {
        let module = Self.module(line.kind), detail = Self.detail(line)
        return Button { openPage(line.kind == .automation ? .insights : module.tab) } label: {
            AOMBoardLine(time: work.isToday ? AOMDayRibbon.clock(AOMDayRibbon.hour(line.last, day: now)) : line.last.formatted(.dateTime.weekday(.abbreviated)),
                         title: line.title) {
                Text(detail).aomText(AOMFont.callout.monospacedDigit(), line.failed > 0 ? AOMColor.dangerText : AOMColor.textGuide).lineLimit(1)
            }
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("\(line.title): \(detail). Show it in \(line.kind == .automation ? "Recap" : module.title)")
    }

    static func module(_ kind: AOMWorkLine.Kind) -> AOMModule {
        switch kind {
        case .automation: .automation
        case .files: .folderRules
        case .capture: .capture
        case .clip: .clipboard
        }
    }

    /// Pure: "14 times", "4 files, 1 failed", "26 copies".
    static func detail(_ line: AOMWorkLine) -> String {
        let one = line.count == 1
        let words = switch line.kind {
        case .automation: one ? "once" : "\(line.count) times"
        case .files: one ? "1 file" : "\(line.count) files"
        case .capture: one ? "1 taken" : "\(line.count) taken"
        case .clip: one ? "1 copy" : "\(line.count) copies"
        }
        return line.failed > 0 ? "\(words), \(line.failed) failed" : words
    }

    private var starters: [AOMTodayNote] {
        let keys = ClipboardShortcuts.shared.shortcut(for: .history)?.displayString
        return [
            AOMTodayNote(id: "start.automation", symbol: "bolt.fill", tint: .amber, title: "Give a gesture or a key something to do",
                         detail: "Swipe or press, and AOM runs it", button: "New…", run: newAutomation),
            AOMTodayNote(id: "start.clipboard", symbol: AOMModule.clipboard.identity.symbol, tint: AOMModule.clipboard.tint, title: "What you copy is kept",
                         detail: keys.map { "\($0) brings any of it back" } ?? "Clipboard History brings any of it back", button: "Open") {
                ClipboardPanelController.shared.show()
            },
            AOMTodayNote(id: "start.rules", symbol: AOMModule.folderRules.identity.symbol, tint: AOMModule.folderRules.tint, title: "Let a folder sort itself",
                         detail: "New files go where your rule says", button: "Set Up") { openPage(.folderRules) },
        ]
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
            .accessibilityLabel(note.button.hasSuffix(note.title) ? note.button : "\(note.button), \(note.title)")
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
        AOMBoardLine(time: AOMBoardItem.Status.now.word, title: note.title, detail: note.detail) {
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
        AOMBoardLine(time: AOMFormatters.clock(recording.elapsedSeconds), title: paused ? "Recording paused" : "Recording the screen") {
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
    /// Reserve the disclosure even before deciding how many actions to fold.
    /// The grid itself has x2 gaps, and the disclosure sits x1 away from it.
    static func columns(width: CGFloat) -> Int {
        let available = max(0, width - AOMIcon.hitArea - AOMSpace.x1)
        return min(6, max(2, Int((available + AOMSpace.x2) / (AOMSize.todayChip + AOMSpace.x2))))
    }

    /// Pure: one row, or two where a row holds few.
    static func foldedCount(columns: Int) -> Int { columns >= 5 ? columns : columns * 2 }
}

/// Ways to start something, one row of buttons under the Mac's instruments;
/// a chevron at its end shows the rest.
struct AOMTodayActions<Tiles: View>: View {
    let total: Int
    let columns: Int
    /// Nil when everything already fits.
    var expanded: Binding<Bool>?
    @ViewBuilder let tiles: Tiles
    @Environment(\.aomReduceMotion) private var reduceMotion

    var body: some View {
        if total > 0 {
            HStack(alignment: .top, spacing: AOMSpace.x1) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x2), count: columns),
                          alignment: .leading, spacing: AOMSpace.x2) { tiles }
                    .layoutPriority(1)
                if let expanded {
                    AOMIconButton(expanded.wrappedValue ? "chevron.up" : "ellipsis",
                                  label: expanded.wrappedValue ? "Show Fewer Quick Actions" : "Show All \(total) Quick Actions") {
                        withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { expanded.wrappedValue.toggle() }
                    }
                    .frame(width: AOMIcon.hitArea, height: AOMSize.actionRow)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Quick Actions")
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("workspace.actions", ["total": total, "columns": columns, "expanded": expanded?.wrappedValue ?? false])
#endif
        }
    }
}

/// One quick action: its symbol, the name, and its keys or the tool it is from.
struct AOMTodayActionTile: View {
    let title: String
    let symbol: String
    let tint: Color
    var active = true
    let note: String
    var state: AOMRunState = .idle
    let help: String
    let action: () -> Void

    private var failed: Bool { if case .failed = state { return true }; return false }
    private var words: String { state == .running ? "Running" : failed ? "Last run failed" : note }

    private func name(lines: Int) -> some View {
        Text(title).aomText(AOMFont.headline, AOMColor.text).lineLimit(lines).multilineTextAlignment(.leading)
    }

    private var nameAndNote: some View {
        VStack(alignment: .leading, spacing: 0) {
            name(lines: 1)
            Text(words).aomText(AOMFont.callout, failed ? AOMColor.dangerText : AOMColor.textGuide).lineLimit(1)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Group {
                    if state == .running {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: failed ? AOMTone.danger.symbol : symbol)
                            .font(AOMFont.section)
                            .foregroundStyle(failed ? AOMColor.danger : active ? tint : AOMColor.textSecondary)
                    }
                }
                .frame(width: AOMIcon.tileBadge)
                // A name too long for one line takes the second line as well: with
                // the note under it, three lines touched the button's edges.
                ViewThatFits(in: .horizontal) {
                    nameAndNote
                    if state == .running || failed { nameAndNote } else { name(lines: 2) }
                }
            }
            .padding(.horizontal, AOMSpace.x2 + AOMSpace.x0_5)
            .frame(maxWidth: .infinity, minHeight: AOMSize.actionRow, alignment: .leading)
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.well, dips: true))
        .help(help)
        .accessibilityLabel(title)
        .accessibilityValue(words)
    }
}

/// Drag a built-in action onto another to put it in front of it.
struct AOMQuickActionReorder: ViewModifier {
    let kind: WorkspaceQuickActionKind
    let drop: (WorkspaceQuickActionKind) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .aomDropTarget(targeted, radius: AOMRadius.well)
            .draggable(kind.rawValue)
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first.flatMap(WorkspaceQuickActionKind.init(rawValue:)), dragged != kind else { return false }
                drop(dragged)
                return true
            } isTargeted: { targeted = $0 }
    }
}
