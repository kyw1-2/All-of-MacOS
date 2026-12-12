import AOMCore
import SwiftUI

// 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §12, UX-07): Focus is the session.
// The time left sits large in the middle of the page with the phase named in
// words and a symbol (so focus, break and waiting differ without colour), and
// the start or the running controls stay in that same place. Under it, today's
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

    var body: some View {
        content
            .aomObserving(tick)
            .frame(maxWidth: .infinity)
            .padding(.vertical, AOMSpace.x6)
            .padding(.horizontal, AOMSpace.x4)
            .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
    }

    @ViewBuilder private var content: some View {
        let now = ticker.now
        let timer = session.timer
        let plan = settings.settings.plan
        VStack(spacing: AOMSpace.x3) {
            if let run = timer.run {
                phaseLabel(run.isPaused ? "\(run.phase.title), paused" : run.phase.title,
                           symbol: run.isPaused ? "pause.circle" : Self.symbol(for: run.phase))
                Text(FocusDurationFormat.countdown(run.remaining(at: now)))
                    .font(AOMFont.focusStage)
                    .foregroundStyle(AOMColor.text)
                    .contentTransition(.numericText())
                    .accessibilityLabel("\(FocusDurationFormat.spoken(run.remaining(at: now))) left")
                ProgressView(value: run.progress(at: now))
                    .progressViewStyle(.linear)
                    .tint(AOMModule.focus.hue)
                    .frame(maxWidth: 320)
                    .accessibilityHidden(true)
                let detail = FocusSessionHeader.runningDetail(run: run, timer: timer, now: now)
                if !detail.isEmpty {
                    Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).monospacedDigit()
                }
                HStack(spacing: AOMSpace.x2) {
                    if run.isPaused {
                        Button { session.resume() } label: { Label("Resume", systemImage: "play.fill") }
                            .aomPrimaryButton()
                            .help("Continues the \(run.phase.title.lowercased())")
                    } else {
                        Button { session.pause() } label: { Label("Pause", systemImage: "pause.fill") }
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
            } else {
                phaseLabel("Ready to focus", symbol: "hourglass")
                FocusLengthPicker(session: session, settings: settings)
                Text(FocusDurationFormat.countdown(plan.length(of: .focus)))
                    .font(AOMFont.focusStage)
                    .foregroundStyle(AOMColor.text)
                    .accessibilityLabel("\(plan.focusMinutes) minutes")
                // 7.41 (UI/UX review, contrast): the focus and break cycle
                // measured 3.95:1 on the light stage; guide text holds 4.5:1.
                Text(FocusSessionHeader.idleDetail(plan: plan))
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .multilineTextAlignment(.center)
                FocusSchedulePreview(timer: timer, plan: plan, activity: pageActivity)
                Button { session.start() } label: { Label("Start Focus", systemImage: "play.fill") }
                    .aomPrimaryButton()
                    .controlSize(.large)
                    .aomShortcut(.return, modifiers: [.command])
                    .help("Starts a \(plan.focusMinutes) min focus (⌘↩)")
            }
        }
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
        return HStack(spacing: AOMSpace.x1) {
            Image(systemName: FocusStage.symbol(for: phase)).accessibilityHidden(true)
            Text(title).font(AOMFont.callout)
            Text(end.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened))
                .font(AOMFont.metric)
                .foregroundStyle(AOMColor.text)
        }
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
                    Text(Self.caption(today)).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).monospacedDigit()
                }
                GeometryReader { proxy in
                    let width = proxy.size.width
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous).fill(AOMColor.track)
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
                .foregroundStyle(AOMColor.textTertiary)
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
