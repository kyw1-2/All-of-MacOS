import AOMCore
import SwiftUI

// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §12, UX-07): Focus is the session.
// The dial shows the time left and the phase in words and a symbol.
// The controls sit beside it or below it, depending on the available width. Under it, today's
// sessions run along a time band that leaves empty what wasn't recorded. Only
// this stage follows the second; the band follows the minute.

/// The session in front: phase, time left, progress and its controls.
struct FocusStage: View {
    @ObservedObject var session: FocusSessionController
    let ticker: FocusTicker
    @ObservedObject var settings: FocusSettingsStore
    @StateObject private var tick: AOMPageObservation
    @Environment(\.aomPageActivity) private var pageActivity

    init(session: FocusSessionController, ticker: FocusTicker, settings: FocusSettingsStore) {
        self.session = session
        self.ticker = ticker
        self.settings = settings
        _tick = StateObject(wrappedValue: AOMPageObservation([ticker.aomChanges]))
    }

    @State private var sideBySide = false

    var body: some View {
        content
            .aomObserving(tick)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 654 } action: { sideBySide = $0 }
            .padding(.vertical, AOMSpace.x6)
    }

    @ViewBuilder private var content: some View {
        let now = ticker.now
        let timer = session.timer
        let plan = settings.settings.plan
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: AOMSpace.x8))
                                : AnyLayout(VStackLayout(spacing: AOMSpace.x4))
        layout {
            if let run = timer.run {
                dial(progress: run.progress(at: now)) {
                    phaseLabel(run.isPaused ? "\(run.phase.title), paused" : run.phase.title,
                               symbol: run.isPaused ? "pause.circle" : Self.symbol(for: run.phase))
                    Text(FocusDurationFormat.countdown(run.remaining(at: now)))
                        .font(AOMFont.focusStage)
                        .contentTransition(.numericText())
                        .accessibilityLabel("\(FocusDurationFormat.spoken(run.remaining(at: now))) left")
                }
                VStack(spacing: AOMSpace.x4) {
                    let detail = FocusSessionHeader.runningDetail(run: run, timer: timer, now: now)
                    if !detail.isEmpty {
                        Text(detail).font(AOMFont.headline).monospacedDigit()
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: AOMSpace.x2) {
                        if run.isPaused {
                            Button { session.resume() } label: { Label("Resume", systemImage: "play.fill") }
                                .aomPrimaryButton()
                                .help("Continues the \(run.phase.title.lowercased())")
                        } else {
                            Button { session.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                                .aomPrimaryButton()
                                .help("Pauses the countdown")
                        }
                        Button { session.skip() } label: {
                            Label(FocusSessionHeader.skipTitle(run: run, plan: timer.plan), systemImage: "forward.end.fill")
                        }
                        .help(run.phase.isBreak ? "Ends the break and starts the next focus"
                              : (timer.plan.breaksEnabled ? "Ends this focus early and starts the break" : "Ends this focus early"))
                        Button { session.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                            .help("Ends the session; focused minutes stay in the log")
                    }
                    .controlSize(.large)
                }
                .frame(maxWidth: 404)
            } else {
                dial(progress: nil) {
                    phaseLabel("Ready to focus", symbol: "hourglass")
                    Text(FocusDurationFormat.countdown(plan.length(of: .focus)))
                        .font(AOMFont.focusStage)
                        .accessibilityLabel("\(plan.focusMinutes) minutes")
                }
                idleControls(timer: timer, plan: plan)
                    .frame(maxWidth: 404)
            }
        }
    }

    private func idleControls(timer: FocusTimer, plan: FocusPlan) -> some View {
        VStack(spacing: AOMSpace.x4) {
            VStack(spacing: AOMSpace.x2) {
                FocusLengthPicker(session: session, settings: settings)
                    .controlSize(.regular)
                Text(FocusSessionHeader.idleDetail(plan: plan))
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .multilineTextAlignment(.center)
            }
            FocusSchedulePreview(timer: timer, plan: plan, activity: pageActivity)
            Button { session.start() } label: {
                HStack(spacing: AOMSpace.x3) {
                    Label("Start Focus", systemImage: "play.fill")
                    AOMKeycap(text: "⌘↩", onSelection: true).accessibilityHidden(true)
                }
                .padding(.horizontal, AOMSpace.x3)
            }
            .aomPrimaryButton()
            .controlSize(.extraLarge)
            .aomShortcut(.return, modifiers: [.command])
            .help("Starts a \(plan.focusMinutes) min focus (⌘↩)")
        }
    }

    /// Each tick represents one sixtieth of this phase. The empty dial is
    /// deliberately unfilled until the user starts a real session.
    private func dial<Face: View>(progress: Double?, @ViewBuilder face: () -> Face) -> some View {
        let diameter: CGFloat = sideBySide ? 252 : 214
        return ZStack {
            Circle().strokeBorder(AOMColor.track, lineWidth: 9)
            if let progress {
                Circle().inset(by: 4.5).trim(from: 0, to: CGFloat(progress))
                    .stroke(AOMModule.focus.hue, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                let radius = size.width / 2 - 14
                for index in 0..<60 {
                    let major = index.isMultiple(of: 5)
                    var tick = Path()
                    tick.move(to: CGPoint(x: 0, y: -radius))
                    tick.addLine(to: CGPoint(x: 0, y: -radius + (major ? 8 : 4)))
                    context.stroke(tick, with: .color(major ? AOMColor.textGuide : AOMColor.strongLine),
                                   lineWidth: major ? 1.5 : 1)
                    context.rotate(by: .degrees(6))
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: AOMSpace.x1) { face() }
                .foregroundStyle(AOMColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.54)
                .frame(width: diameter - 62)
        }
        .frame(width: diameter, height: diameter)
    }

    /// The phase in words and a symbol (not colour alone).
    private func phaseLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(AOMFont.headline)
            .foregroundStyle(AOMColor.text)
            .accessibilityAddTraits(.isHeader)
    }

    /// Pure: each phase's own symbol — a timer, a cup, a walk.
    static func symbol(for phase: FocusPhase) -> String {
        switch phase {
        case .focus: return "timer"
        case .shortBreak: return "cup.and.saucer"
        case .longBreak: return "figure.walk"
        }
    }
}

/// Project the same transition as Start on a value copy. This respects the
/// cycle reset after an absence, a pending long break and the current preset.
struct FocusSchedule: Equatable {
    let focusEnd: Date
    let rest: FocusPhase?
    let restEnd: Date?

    init?(timer: FocusTimer, plan: FocusPlan, now: Date) {
        guard timer.isIdle else { return nil }
        var preview = timer
        _ = preview.start(plan: plan, at: now)
        guard let end = preview.nextDeadline else { return nil }
        focusEnd = end
        _ = preview.advance(to: end)
        rest = preview.phase
        restEnd = preview.nextDeadline
    }
}

private struct FocusSchedulePreview: View {
    let timer: FocusTimer
    let plan: FocusPlan
    @ObservedObject var activity: AOMPageActivity

    var body: some View {
        if activity.isActive {
            TimelineView(.everyMinute) { context in
                if let schedule = FocusSchedule(timer: timer, plan: plan, now: context.date) {
                    HStack(spacing: AOMSpace.x3) {
                        milestone("Focus until", phase: .focus, end: schedule.focusEnd, now: context.date)
                        if let rest = schedule.rest, let end = schedule.restEnd {
                            Image(systemName: "arrow.right")
                                .foregroundStyle(AOMColor.textGuide)
                                .accessibilityHidden(true)
                            milestone(rest == .longBreak ? "Long break until" : "Break until",
                                      phase: rest, end: end, now: context.date)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func milestone(_ title: String, phase: FocusPhase, end: Date, now: Date) -> some View {
        let sameDay = Calendar.current.isDate(end, inSameDayAs: now)
        return VStack(spacing: AOMSpace.x1) {
            Label(title, systemImage: FocusStage.symbol(for: phase))
                .font(AOMFont.callout.weight(.medium))
            Text(end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened))
                .font(AOMFont.metricLarge)
                .foregroundStyle(AOMColor.text)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 154)
        .foregroundStyle(AOMColor.textGuide)
    }
}

/// Today's sessions along a time band: finished ones filled, stopped ones
/// outlined, and nothing where nothing was recorded.
struct FocusTodayBand: View {
    @ObservedObject var log: FocusLogStore

    var body: some View {
        AOMPageTimeline(every: 60) { context in
            let now = context.date
            let today = Self.today(log.entries, now: now)
            let axis = Self.axis(for: today, now: now)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack {
                    Text("Today").font(AOMFont.section)
                    Spacer()
                    Text(Self.caption(today)).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).monospacedDigit()
                }
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous).fill(AOMColor.track)
                        // Marks are hour boundaries, never inferred sessions.
                        let hours = max(1, Int(ceil(axis.duration / 3600)))
                        ForEach(1..<hours, id: \.self) { hour in
                            Rectangle().fill(AOMColor.hairline)
                                .frame(width: 1, height: 18)
                                .offset(x: width * CGFloat(Double(hour) * 3600 / axis.duration))
                                .accessibilityHidden(true)
                        }
                        ForEach(today) { entry in
                            let frame = Self.span(entry, axis: axis, width: width)
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(entry.completed ? AOMModule.focus.hue : AOMModule.focus.hue.opacity(0.25))
                                .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(AOMModule.focus.hue, style: StrokeStyle(lineWidth: 1, dash: entry.completed ? [] : [3, 2])))
                                .frame(width: max(2, frame.width), height: 18)
                                .offset(x: frame.minX)
                                .help("\(entry.start.formatted(date: .omitted, time: .shortened))–\(entry.end.formatted(date: .omitted, time: .shortened))\(entry.completed ? "" : ", stopped early")")
                        }
                    }
                    .frame(height: 18)
                }
                .frame(height: 18)
                HStack {
                    Text(axis.start.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(axis.end.formatted(date: .omitted, time: .shortened))
                }
                .font(AOMFont.caption.monospacedDigit())
                .foregroundStyle(AOMColor.textGuide)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Today's focus: \(Self.caption(today))")
        }
    }

    /// Pure: today's sessions (those that ended after midnight), oldest first.
    static func today(_ entries: [FocusLogEntry], now: Date, calendar: Calendar = .current) -> [FocusLogEntry] {
        let midnight = calendar.startOfDay(for: now)
        return entries.filter { $0.end > midnight && $0.start <= now }.sorted { $0.start < $1.start }
    }

    /// Pure: the band's hours — from the earlier of 8 am and the first session
    /// (on the hour) to the later of now and the last session (on the hour).
    static func axis(for entries: [FocusLogEntry], now: Date, calendar: Calendar = .current) -> DateInterval {
        let midnight = calendar.startOfDay(for: now)
        let morning = calendar.date(byAdding: .hour, value: 8, to: midnight) ?? midnight
        let first = entries.first.map { max(midnight, $0.start) } ?? morning
        let start = calendar.dateInterval(of: .hour, for: min(first, morning, now))?.start ?? midnight
        let last = max(now, entries.map(\.end).max() ?? now)
        let end = calendar.dateInterval(of: .hour, for: last)?.end ?? last
        return DateInterval(start: start, end: max(end, start.addingTimeInterval(3600)))
    }

    /// Pure: where a session sits on a band `width` wide.
    static func span(_ entry: FocusLogEntry, axis: DateInterval, width: CGFloat) -> (minX: CGFloat, width: CGFloat) {
        let total = axis.duration
        guard total > 0, width > 0 else { return (0, 0) }
        let from = max(axis.start, entry.start), to = min(axis.end, entry.end)
        let x = CGFloat(from.timeIntervalSince(axis.start) / total) * width
        return (x, max(0, CGFloat(to.timeIntervalSince(from) / total) * width))
    }

    static func caption(_ today: [FocusLogEntry]) -> String {
        let finished = today.filter(\.completed).count
        let minutes = Int(today.reduce(0) { $0 + $1.focusedSeconds } / 60)
        if today.isEmpty { return "No sessions yet" }
        return "\(finished) finished, \(FocusTodaySection.hours(minutes)) focused"
    }
}
