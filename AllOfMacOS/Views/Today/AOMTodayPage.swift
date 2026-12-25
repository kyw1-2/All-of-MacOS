import AOMCore
import AppKit
import SwiftUI

/// The home. 9.4 (the owner: "there is no information on it, it is a weather
/// page"): it says what AOM is doing and what the person can do next, with
/// what this Mac has to tell, from top to bottom in the order it is looked
/// for — one sentence, how the Mac is doing, what can be started, what AOM did
/// beside what is next, and the day with what was made in it. All of it has
/// something to show on a new Mac without a calendar. The weather is one small
/// button in the headline. Every card but the two lists' first can be turned
/// off, and more turned on, in Customize Today. Reading order, Tab order and
/// screen order are the same.
struct AOMTodaySection<Live: View, Actions: View, Folded: View>: View {
    let fit: AOMTodayLayout
    /// From Customize Today.
    let shows: (AOMWorkspaceLayout.Part) -> Bool
    /// Whether `live` draws a line: a recording, Keep Awake, a muted mic.
    let hasLive: Bool
    /// Why AOM isn't doing its work, first among what waits.
    let blocker: AOMTodayNote?
    let fixes: [AOMTodayNote]
    /// The last line's words: which cards there still are.
    let customizeTitle: String
    let openPage: (AOMMainTab) -> Void
    let newAutomation: () -> Void
    let customize: () -> Void
    let say: (String, AOMTone) -> Void
    @ViewBuilder let live: Live
    @ViewBuilder let actions: Actions
    @ViewBuilder let folded: Folded

    /// Followed only while Today is on screen (9.2): a page that was opened
    /// once stays alive behind the others.
    private let source = AOMTodaySource.shared
    @StateObject private var observation = AOMPageObservation([AOMTodaySource.shared.aomChanges, KeepAwakeService.shared.aomChanges])
    @StateObject private var work = AOMWorkToday()
    @ObservedObject private var jobs = AOMJobs.shared
    @State private var clock = Date()
    @State private var isVisible = false
    @State private var showsWholeDay = false
    @State private var showsAllWaiting = false
    /// The hour the day's line is held at; nil at now.
    @State private var look: Double?
    /// Goes up when Return asks for the first thing in the row.
    @State private var takesFirst = 0
    @StateObject private var made = WorkspaceValueProjection(clipboard: ClipboardStore.shared, captures: CaptureHistory.shared)
    @Environment(\.aomReduceMotion) private var reduceMotion

    private static var gap: CGFloat { AOMSpace.x4 }
    private static var waitingLimit: Int { 4 }

    var body: some View {
        let rows = source.board(now: clock)
        VStack(alignment: .leading, spacing: Self.gap) {
            head(rows)
            if shows(.thisMac) { AOMTodayMacStrip(inOneRow: fit.cardsSideBySide) { openPage(.tools) } }
            if shows(.quickActions) { actions }
            lists(rows)
            if shows(.day) { day }
            if shows(.weather) { AOMTodayWeatherCard(now: clock) }
            folded
            AOMCardLink(customizeTitle, symbol: nil, action: customize)
                .aomCoachAnchor("home.customize")
        }
        .aomObserving(observation)
        .onAppear {
            // Now, not when this view was made (9.3.1).
            source.refresh(force: true)
            if PresetManager.isUIPreview { MenuBarWeather.shared.loadSample(now: clock) }
        }
        // Pages stay alive behind the selected one: the clock, the weather,
        // the calendar and AOM's own work are read only while Today is on
        // screen.
        .aomOnPageVisibilityChange { visible in
            isVisible = visible
            work.follow(visible)
        }
        .task(id: isVisible) {
            while isVisible, !Task.isCancelled {
                clock = Date()
                source.refresh(now: clock)
                work.look(now: clock)
                MenuBarWeather.shared.refreshForToday(now: clock)
                // On the minute, so what is next counts down with the menu
                // bar's clock.
                let rest = 60 - clock.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(rest), tolerance: .milliseconds(200)) } catch { break }
            }
        }
    }

    // MARK: The headline

    /// What matters most this minute, the date, and the weather.
    private func head(_ rows: [AOMBoardItem]) -> some View {
        var facts = AOMTodayHeadline.Facts()
        facts.blocker = blocker.map { ($0.title, $0.detail) }
        facts.waiting = asking(rows).map { $0.id == "focus" ? $0.title : "\($0.title) is waiting for you" }
        if jobs.glance.running > 0, let job = jobs.all.first(where: { !$0.state.isEnded }) {
            facts.doing = (job.title, jobs.glance.fraction.map { "\(Int(($0 * 100).rounded()))%" } ?? "in progress")
        }
        facts.next = AOMDayRuler.headline(rows, now: clock, within: 3_600)
        facts.tally = work.work.tally
        let words = AOMTodayHeadline.words(facts)
        let date = clock.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return HStack(alignment: .center, spacing: AOMSpace.x5) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(words.title).aomText(AOMFont.toolTitle, AOMColor.text).lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)
                Text([date, words.detail].compactMap { $0 }.joined(separator: AOMMeta.separator)).aomText(AOMFont.body, AOMColor.textGuide).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            AOMWeatherChip()
        }
        .padding(.horizontal, AOMSpace.x1)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.head", ["runs": work.work.tally.runs, "today": work.work.isToday])
#endif
    }

    // MARK: The two lists

    @ViewBuilder private func lists(_ rows: [AOMBoardItem]) -> some View {
        if !shows(.work) {
            nowAndNext(rows)
        } else if fit.listsSideBySide {
            HStack(alignment: .top, spacing: Self.gap) {
                workCard
                nowAndNext(rows)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            nowAndNext(rows)
            workCard
        }
    }

    private var workCard: some View {
        AOMTodayWorkCard(work: work.work, now: clock, openPage: openPage, newAutomation: newAutomation)
    }

    /// What needs the person, what is on, and what comes next, with something
    /// to start under them.
    private func nowAndNext(_ rows: [AOMBoardItem]) -> some View {
        let notes = waiting(rows)
        let short = AOMTodayBoard.nowAndNext(rows)
        let shown = showsWholeDay ? rows.filter { $0.status != .waiting } : short.rows
        return AOMBentoCard("Now and Next", trailing: {
            if short.more > 0 {
                Button(showsWholeDay ? "Show Less" : "Show All (\(short.rows.count + short.more))") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsWholeDay.toggle() }
                }
                .controlSize(.small)
            }
        }) {
            if !notes.isEmpty { waitingRows(notes) }
            if !shown.isEmpty || hasLive {
                VStack(spacing: 0) {
                    live
                    ForEach(shown) { item in AOMBoardRow(item: item, now: clock, open: opener(of: item)) }
                }
                .padding(.horizontal, -AOMSpace.x2)
            } else if notes.isEmpty {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(AOMTodayBoard.nothingLeft(rows)).aomText(AOMFont.headline, AOMColor.text)
                    Text(PaletteSchedule.shared.access == .granted ? "Events, D-days and Focus rounds show here"
                        : "Your calendar's events can show here too")
                        .aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            AOMTodayAgentLine(now: clock)
            offers
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.count, "live": hasLive])
#endif
    }

    /// What can be started from here, only while it isn't on already.
    private var offers: some View {
        let access = PaletteSchedule.shared.access
        return HStack(spacing: AOMSpace.x2) {
            if FocusSession.shared.run == nil {
                Button { FocusSession.shared.startPlan() } label: { Label("Focus \(FocusSession.plan.focusMinutes) min", systemImage: "timer") }
                    .help("Starts a Focus round of \(FocusSession.plan.focusMinutes) minutes")
            }
            if !KeepAwakeService.shared.isActive {
                Button { KeepAwakeService.shared.start(minutes: nil, keepDisplay: false) } label: { Label("Keep Awake", systemImage: "cup.and.saucer") }
                    .help("Keeps the Mac awake until you turn it off")
            }
            if access != .granted {
                Button(action: showCalendar) { Label("Show Calendar…", systemImage: "calendar") }
                    .help(access == .notDetermined ? "Asks macOS for your calendars. They are only read, and only on this Mac."
                          : "Calendars are off for AOM. This opens System Settings.")
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(AOMSoftButtonStyle())
        .lineLimit(1)
        // Not under 12 points.
        .minimumScaleFactor(0.93)
    }

    private func showCalendar() {
        guard PaletteSchedule.shared.access == .notDetermined else { QuickEntryStore.openPrivacy(for: .event); return }
        Task {
            guard await PaletteSchedule.shared.requestAccess() else { say("Calendar access wasn't given", .warning); return }
            source.refresh(now: Date(), force: true)
        }
    }

    /// What pressing a row does; nil when there is nothing to open. An event
    /// opens in Calendar, or its call when that is on or near (9.2, re-review
    /// 11-33: only the next one did anything).
    private func opener(of item: AOMBoardItem) -> (() -> Void)? {
        switch item.kind {
        case .agent: return { AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count))) }
        case .focus: return { openPage(.focus) }
        case .dday: return { openPage(.menuBar) }
        case .automation: return { openPage(.insights) }
        case .classwork, .event:
            guard let event = source.event(of: item) else { return nil }
            return { MeetingAlerts.joins(event, now: Date()) ? MeetingAlerts.open(event) : PaletteSchedule.open(event) }
        }
    }

    /// Who is waiting right now: a coding agent, a Focus round to start.
    private func asking(_ rows: [AOMBoardItem]) -> [AOMTodayNote] {
        rows.filter { $0.status == .waiting }.map { item in
            item.kind == .focus
                ? AOMTodayNote(id: item.id, symbol: "timer", tint: AOMTint.Day.focus.tint, title: "The break is over", detail: item.title, button: "Start") {
                    FocusSession.shared.startNextRound()
                }
                : AOMTodayNote(id: item.id, symbol: "terminal.fill", tint: AOMTint.Day.agent.tint, title: item.title, detail: item.detail, button: "Open") { opener(of: item)?() }
        }
    }

    /// What stops AOM, then who is waiting, then what to fix.
    private func waiting(_ rows: [AOMBoardItem]) -> [AOMTodayNote] { [blocker].compactMap { $0 } + asking(rows) + fixes }

    private func waitingRows(_ notes: [AOMTodayNote]) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ForEach(showsAllWaiting ? notes : Array(notes.prefix(Self.waitingLimit))) { AOMTodayNoteRow(note: $0) }
            if notes.count > Self.waitingLimit {
                AOMCardLink(showsAllWaiting ? "Show Less" : "\(notes.count - Self.waitingLimit) more", symbol: showsAllWaiting ? "chevron.up" : "chevron.down") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsAllWaiting.toggle() }
                }
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.waiting", ["count": notes.count])
#endif
    }

    // MARK: The day

    /// What was made, as itself, over the day it was made in.
    private var day: some View {
        // The store's day can be yesterday's just after midnight.
        let marks = made.value.marks.filter { Calendar.current.isDate($0.date, inSameDayAs: clock) }
        return VStack(alignment: .leading, spacing: AOMSpace.x4) {
            AOMMadeRow(marks: marks, now: clock, look: $look, takesFirst: takesFirst, openPage: openPage, say: say)
            AOMDayRulerView(now: clock, marks: marks, look: $look) { takesFirst += 1 }
        }
        .padding(AOMSpace.x5)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
    }
}

/// How Today shares its width.
struct AOMTodayLayout: Equatable {
    /// The two lists side by side, or what is next over what waits.
    let listsSideBySide: Bool
    /// Focus beside Recent, and This Mac's instruments in one row.
    let cardsSideBySide: Bool
    /// The quick actions in one row.
    let actionColumns: Int

    nonisolated init(width: CGFloat) {
        listsSideBySide = width >= AOMSize.todayTwoColumns
        cardsSideBySide = width >= AOMSize.todayPair
        actionColumns = AOMTodayActionGrid.columns(width: width)
    }
}

/// An overview only. Today already has a minute clock. Showing the readings
/// never launches a command and never starts another watcher.
private struct AOMTodayAgentLine: View {
    let now: Date
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared

    var body: some View {
        let cells = PresetManager.isUIPreview ? AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now) : monitor.cells(now: now)
        if !cells.isEmpty {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text("Agent Limits").aomText(AOMFont.headline, AOMColor.text)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x2) { readings(cells) }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { readings(cells) }
                }
            }
        }
    }

    private func readings(_ cells: [AOMAgentUsage.Cell]) -> some View {
        ForEach(cells) { cell in
            AOMAgentUsageButton(cell: cell, style: AOMRowButtonStyle(radius: AOMRadius.control, dips: true)) { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
        }
    }
}
