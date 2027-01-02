import AOMCore
import AppKit
import Combine
import SwiftUI

/// Today says things before it offers any (9.24). The date with the weather,
/// what waits for an answer, what is next beside the agents' usage, the Mac in
/// figures, what was made: each can be read without a press. What can be
/// started is in one menu in the toolbar (`AOMHomeView.startMenu`), and what is
/// rarely changed is in Customize Today.
struct AOMTodaySection<Live: View, Actions: View, Folded: View>: View {
    let fit: AOMTodayLayout
    /// From Customize Today.
    let shows: (AOMWorkspaceLayout.Part) -> Bool
    /// Whether `live` draws a line: a recording, Keep Awake, a muted mic.
    let hasLive: Bool
    /// Why AOM isn't doing its work, first among what waits.
    let blocker: AOMTodayNote?
    let statusText: String
    let fixes: [AOMTodayNote]
    /// The last line's words: which cards there still are.
    let customizeTitle: String
    let showsInvitation: Bool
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
    /// The work model changes on every copy, capture and automation. The page
    /// only hands it to the two small views that show it, so those changes
    /// don't rebuild the board, the agents or the Mac's figures.
    private let work = AOMWorkToday.shared
    @State private var clock = Date()
    @State private var isVisible = false
    @State private var showsWholeDay = false
    @State private var showsAllWaiting = false
    @AppStorage("AOMTodayTimelineExpanded") private var showsTimeline = false
    /// The hour the day's line is held at; nil at now. Held as a reference the
    /// page doesn't observe: dragging the line redraws only the line and the
    /// row it looks back at.
    @State private var look = AOMTodayLook()
    @AppStorage(AOMTodayDetails.showsAgents) private var showsAgents = true
    /// Goes up when Return asks for the first thing in the row.
    @State private var takesFirst = 0
    @Environment(\.aomReduceMotion) private var reduceMotion


    var body: some View {
        let rows = source.board(now: clock)
        let urgent = [blocker].compactMap { $0 } + fixes.filter { !$0.id.hasPrefix("suggest.") }
        let other = asking(rows) + fixes.filter { $0.id.hasPrefix("suggest.") }
        let notes = urgent + other
        let hasAgents = showsAgents && AOMTodayAgentCard.hasAny
        return VStack(alignment: .leading, spacing: AOMSpace.x4) {
            head
            if !notes.isEmpty { waitingRows(notes, criticalCount: urgent.count) }
            AOMTodayJobsCard()
            lead(rows, hasAgents: hasAgents)
            if shows(.thisMac) { AOMTodayMacStrip(inOneRow: fit.cardsSideBySide) { openPage(.tools) } }
            if shows(.day) {
                AOMTodayMadeRowLive(look: look, now: clock, takesFirst: takesFirst,
                                    openPage: openPage, say: say)
            }
            if shows(.quickActions) { actions }
            // Without agents it stands beside what is next.
            if shows(.work), hasAgents { workCard }
            folded
            if shows(.day) || shows(.weather) { timelineDetails }
            if showsInvitation { Button(customizeTitle, action: customize).buttonStyle(AOMSoftButtonStyle()) }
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

    private var head: some View {
        HStack(alignment: .top, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(clock.formatted(.dateTime.weekday(.wide).month(.wide).day())).aomText(AOMFont.hero, AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                // Why AOM stands still is the first line under this, with its button.
                if blocker == nil {
                    AOMTodayStatusText(work: work, showsWork: shows(.work), statusText: statusText)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            AOMWeatherChip()
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.head", ["runs": work.work.tally.runs, "today": work.work.isToday])
#endif
    }

    private var workCard: some View {
        AOMTodayWorkCardLive(work: work, now: clock, openPage: openPage, newAutomation: newAutomation)
    }

    // MARK: What is next, and the agents

    /// Side by side wherever two readable columns fit, as high as each other.
    @ViewBuilder private func lead(_ rows: [AOMBoardItem], hasAgents: Bool) -> some View {
        let asksForCalendar = PaletteSchedule.shared.access != .granted && !PresetManager.isUIPreview
        let next = AOMTodayNext(rows: rows, ends: source.ends, now: clock, hasLive: hasLive, showsWholeDay: $showsWholeDay,
                                opener: { opener(of: $0) }, actions: { source.actions(of: $0) },
                                showCalendar: asksForCalendar ? { showCalendar() } : nil) { live }
        if fit.cardsSideBySide, hasAgents || shows(.work) {
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                next
                if hasAgents { AOMTodayAgentCard(now: clock) } else { workCard }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            next
            if hasAgents { AOMTodayAgentCard(now: clock) } else if shows(.work) { workCard }
        }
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
    private func opener(of item: AOMBoardItem) -> (() -> Void)? { source.opener(of: item, openPage: openPage) }

    /// Who is waiting right now: a coding agent, a Focus round to start.
    private func asking(_ rows: [AOMBoardItem]) -> [AOMTodayNote] {
        rows.filter { $0.status == .waiting }.map { item in
            item.kind == .focus
                ? AOMTodayNote(id: item.id, symbol: "timer", tint: AOMTint.Day.focus.tint, title: "The break is over", detail: item.title, button: "Start") {
                    FocusSession.shared.startNextRound()
                }
                : AOMTodayNote(id: item.id, symbol: "terminal.fill", tint: AOMTint.Day.agent.tint, title: item.title, detail: item.detail, button: item.title.count <= 16 ? "Open \(item.title)" : "Open") { opener(of: item)?() }
        }
    }

    /// Actual failures and access requests remain visible. Only additional
    /// routine requests/suggestions can fold under a named control.
    private func waitingRows(_ notes: [AOMTodayNote], criticalCount: Int) -> some View {
        let foldedCount = AOMTodayAttentionPolicy.visibleCount(total: notes.count, critical: criticalCount, expanded: false)
        let shownCount = AOMTodayAttentionPolicy.visibleCount(total: notes.count, critical: criticalCount, expanded: showsAllWaiting)
        // 9.24: no title over it: each line says what it wants, and a page
        // with nothing to answer has no such card.
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(notes.prefix(shownCount))) { AOMTodayNoteRow(note: $0) }
            if notes.count > foldedCount {
                AOMCardLink(showsAllWaiting ? "Show Less" : "\(notes.count - foldedCount) More", symbol: showsAllWaiting ? "chevron.up" : "chevron.down") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsAllWaiting.toggle() }
                }
            }
        }
        .padding(.horizontal, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x2)
        .aomCardBackground()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Needs Attention")
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.waiting", ["count": notes.count])
#endif
    }

    private var timelineExpanded: Bool {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-today-cards") { return true }
#endif
        return showsTimeline
    }

    private var timelineDetails: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Button {
                withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) {
                    showsTimeline.toggle()
                    // Folded, its line looks back at nothing.
                    if !showsTimeline { look.hour = nil }
                }
            } label: {
                HStack {
                    Label(shows(.day) && shows(.weather) ? "Day Timeline & Weather" : shows(.day) ? "Day Timeline" : "Weather",
                          systemImage: "calendar.day.timeline.left")
                        .aomText(AOMFont.section, AOMColor.text)
                    Spacer()
                    Text(timelineExpanded ? "Hide Details" : "Show Details").aomText(AOMFont.callout, AOMColor.textGuide)
                    Image(systemName: timelineExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMRowButtonStyle())
            .accessibilityValue(timelineExpanded ? "Expanded" : "Collapsed")
            if timelineExpanded {
                if shows(.day) {
                    AOMTodayDayRulerLive(look: look, now: clock) { takesFirst += 1 }
                }
                if shows(.weather) { AOMTodayWeatherCard(now: clock) }
            }
        }
    }
}

/// The hour the day's row and ruler look back at. A reference the page keeps
/// in `@State` without observing it: the two children that draw the line hear
/// each move and redraw themselves, not the page.
@MainActor
final class AOMTodayLook: ObservableObject {
    @Published var hour: Double?
}

/// Today's view of what was captured and copied today, read once for both
/// places that show it. Only the two children observe it; the page never does.
@MainActor
enum AOMTodayMade {
    static let shared = WorkspaceValueProjection<AOMMadeDay>(clipboard: ClipboardStore.shared, captures: CaptureHistory.shared)
}

/// The one-line summary of what AOM did. It hears the work model, so the rest
/// of the page doesn't redraw when a copy or a capture lands.
private struct AOMTodayStatusText: View {
    @ObservedObject var work: AOMWorkToday
    let showsWork: Bool
    let statusText: String

    var body: some View {
        Text(showsWork && work.work.isToday ? work.work.tally.sentence ?? statusText : statusText)
            .aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The work card, hearing the shared model itself.
private struct AOMTodayWorkCardLive: View {
    @ObservedObject var work: AOMWorkToday
    let now: Date
    let openPage: (AOMMainTab) -> Void
    let newAutomation: () -> Void

    var body: some View {
        AOMTodayWorkCard(work: work.work, now: now, openPage: openPage, newAutomation: newAutomation)
    }
}

/// What was captured and copied today, as itself. The projection and the
/// chosen hour are observed here only: a new copy redraws this row, not Today.
private struct AOMTodayMadeRowLive: View {
    @ObservedObject private var made = AOMTodayMade.shared
    @ObservedObject var look: AOMTodayLook
    @AppStorage(AOMTodayDetails.hidesPreviews) private var hidePreviews = false
    let now: Date
    let takesFirst: Int
    let openPage: (AOMMainTab) -> Void
    let say: (String, AOMTone) -> Void

    private var hour: Binding<Double?> {
        Binding(get: { look.hour }, set: { look.hour = $0 })
    }

    /// The store's day can be yesterday's just after midnight.
    private var marks: [AOMMadeMark] {
        made.value.marks.filter { Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    @ViewBuilder var body: some View {
        let marks = marks
        if !marks.isEmpty {
            if hidePreviews {
                HStack(spacing: AOMSpace.x2) {
                    Text("Made Today").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                    Text("\(marks.count) items · Previews hidden").aomText(AOMFont.callout, AOMColor.textGuide)
                    Spacer()
                    AOMCardLink("Show", symbol: nil) { hidePreviews = false }.accessibilityLabel("Show Previews")
                }
                .padding(.horizontal, AOMSpace.x1)
            } else {
                AOMMadeRow(marks: marks, now: now, look: hour, takesFirst: takesFirst,
                           hidePreviews: { look.hour = nil; hidePreviews = true }, openPage: openPage, say: say)
            }
        }
    }
}

/// The day as a ruler, whose line looks back over what was made. 9.6.2: the
/// day's events and apps aren't previews.
private struct AOMTodayDayRulerLive: View {
    @ObservedObject private var made = AOMTodayMade.shared
    @ObservedObject var look: AOMTodayLook
    @AppStorage(AOMTodayDetails.hidesPreviews) private var hidePreviews = false
    let now: Date
    let takesFirst: () -> Void

    private var hour: Binding<Double?> {
        Binding(get: { look.hour }, set: { look.hour = $0 })
    }

    private var marks: [AOMMadeMark] {
        made.value.marks.filter { Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    var body: some View {
        AOMDayRulerView(now: now, marks: hidePreviews ? [] : marks, look: hour, takeFirst: takesFirst)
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

    /// What is to come, in a column of its own.
    nonisolated static let agendaLimit = 5
    /// The agenda has the first column to itself from three lines on, with the
    /// agents' usage over the activity. Under that it would stand half empty.
    nonisolated static func agendaLeads(rows: Int, hasLive: Bool) -> Bool { rows + (hasLive ? 1 : 0) >= 3 }

    /// Critical requests use a dedicated section at every width.
    nonisolated func inlineRequest(count: Int) -> Bool { false }

    nonisolated init(width: CGFloat) {
        listsSideBySide = width >= AOMSize.todayTwoColumns
        cardsSideBySide = width >= AOMSize.todayPair
        actionColumns = AOMTodayActionGrid.columns(width: width)
    }
}

/// What Customize Today can turn on and off beside the cards.
enum AOMTodayDetails {
    static let hidesPreviews = "AOMTodayHidePreviews"
    static let showsAgents = "AOMTodayAgentUsageDetails"
}

/// Preserve critical failures under all widths and disclosure states; only
/// the noncritical tail can be abbreviated.
enum AOMTodayAttentionPolicy {
    static func visibleCount(total: Int, critical: Int, expanded: Bool) -> Int {
        let total = max(0, total)
        return expanded ? total : min(total, max(4, critical))
    }
}
