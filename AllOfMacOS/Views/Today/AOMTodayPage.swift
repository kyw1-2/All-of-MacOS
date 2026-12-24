import AOMCore
import AppKit
import SwiftUI

/// The home (9.0-p; N014, N023, N025, N310, P426, P473): one line for the
/// moment — who, the weather, the time — and two lists, what is on now with
/// the next three things, and what waits for the person. A dashboard answers
/// two questions; the rest of what this page could show is folded until it is
/// turned on in Customize Today. Reading order, Tab order and screen order
/// are the same.
///
/// 9.4: with The Day on, as it is from the start, the page opens on the day
/// itself, a ruler on its own sky, and on what was made by the moment its line
/// stands at. Without it, the sky at this hour in one line, as before.
struct AOMTodaySection<Live: View, Folded: View>: View {
    let listsSideBySide: Bool
    /// The Day, from Customize Today.
    let showsDay: Bool
    /// Whether `live` draws a line: a recording, Keep Awake, a muted mic.
    let hasLive: Bool
    /// Why AOM isn't doing its work, first among what waits.
    let blocker: AOMTodayNote?
    let fixes: [AOMTodayNote]
    /// The last line's words: which cards there still are.
    let customizeTitle: String
    let openPage: (AOMMainTab) -> Void
    let customize: () -> Void
    let say: (String, AOMTone) -> Void
    @ViewBuilder let live: Live
    @ViewBuilder let folded: Folded

    /// Followed only while Today is on screen (9.2): a page that was opened
    /// once stays alive behind the others.
    private let source = AOMTodaySource.shared
    @StateObject private var observation = AOMPageObservation([AOMTodaySource.shared.aomChanges])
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
            if showsDay {
                // The store's day can be yesterday's just after midnight.
                let marks = made.value.marks.filter { Calendar.current.isDate($0.date, inSameDayAs: clock) }
                AOMDayRulerView(now: clock, greeting: greeting, rows: rows, marks: marks, look: $look) { takesFirst += 1 }
                AOMMadeRow(marks: marks, now: clock, look: $look, takesFirst: takesFirst, openPage: openPage, say: say)
            } else {
                AOMSkyBand(now: clock, greeting: greeting)
            }
            if listsSideBySide {
                HStack(alignment: .top, spacing: Self.gap) {
                    board(rows)
                    waiting(rows).frame(maxWidth: AOMSize.todayWaiting)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                board(rows)
                waiting(rows)
            }
            folded
            AOMCardLink(customizeTitle, symbol: nil, action: customize)
                .aomCoachAnchor("home.customize")
        }
        .aomObserving(observation)
        .onAppear {
            source.refresh(now: clock, force: true)
            if PresetManager.isUIPreview { MenuBarWeather.shared.loadSample(now: clock) }
        }
        // Pages stay alive behind the selected one: the clock, the weather and
        // the calendar are read only while Today is on screen.
        .aomOnPageVisibilityChange { isVisible = $0 }
        .task(id: isVisible) {
            while isVisible, !Task.isCancelled {
                clock = Date()
                source.refresh(now: clock)
                MenuBarWeather.shared.refreshForToday(now: clock)
                // On the minute, so the time in the band is the menu bar's.
                let rest = 60 - clock.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)
                do { try await Task.sleep(for: .seconds(rest), tolerance: .milliseconds(200)) } catch { break }
            }
        }
    }

    private var greeting: String {
        let name = PresetManager.isUIPreview ? nil : WorkspaceGreeting.name(NSFullUserName())
        return WorkspaceGreeting.greeting(at: clock) + (name.map { ", \($0)" } ?? "")
    }

    // MARK: Now and next

    private func board(_ rows: [AOMBoardItem]) -> some View {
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
            if shown.isEmpty, !hasLive {
                // What is left out here has passed.
                nothing(AOMTodayBoard.nothingLeft(rows), short.more > 0 ? "\(short.more) \(short.more == 1 ? "event has" : "events have") passed"
                        : PaletteSchedule.shared.access == .granted ? "Events, D-days and Focus rounds show here"
                        : "Calendar events show here once Meeting Alerts can read them")
            } else {
                VStack(spacing: 0) {
                    live
                    ForEach(shown) { item in AOMBoardRow(item: item, now: clock, open: opener(of: item)) }
                }
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.board", ["rows": rows.count, "shown": shown.count, "live": hasLive])
#endif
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

    // MARK: Waiting for you

    /// What stops AOM, then who is waiting right now, then what to fix.
    private func waiting(_ rows: [AOMBoardItem]) -> some View {
        let asking = rows.filter { $0.status == .waiting }.map { item in
            item.kind == .focus
                ? AOMTodayNote(id: item.id, symbol: "timer", tint: AOMTint.Day.focus.tint, title: "The break is over", detail: item.title, button: "Start") {
                    FocusSession.shared.startNextRound()
                }
                : AOMTodayNote(id: item.id, symbol: "terminal.fill", tint: AOMTint.Day.agent.tint, title: item.title, detail: item.detail, button: "Open") { opener(of: item)?() }
        }
        let notes = [blocker].compactMap { $0 } + asking + fixes
        return AOMBentoCard("Waiting for You", detail: notes.count > 1 ? "\(notes.count)" : nil, trailing: {
            if notes.count > Self.waitingLimit {
                Button(showsAllWaiting ? "Show Less" : "Show All") {
                    withAnimation(AOMMotion.rowChange(AOMMotion.inlineFold, reduceMotion: reduceMotion)) { showsAllWaiting.toggle() }
                }
                    .controlSize(.small)
            }
        }) {
            if notes.isEmpty {
                nothing("Nothing needs you", "Coding agents, permissions and conflicts show here")
            } else {
                VStack(spacing: AOMSpace.x1) {
                    ForEach(showsAllWaiting ? notes : Array(notes.prefix(Self.waitingLimit))) { AOMTodayNoteRow(note: $0) }
                }
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.waiting", ["count": notes.count])
#endif
    }

    private func nothing(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(title).aomText(AOMFont.headline, AOMColor.text)
            Text(detail).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, AOMSpace.x2)
        .accessibilityElement(children: .combine)
    }
}

/// How Today shares its width.
struct AOMTodayLayout: Equatable {
    /// The two lists side by side, or what is next over what waits.
    let listsSideBySide: Bool
    /// Focus beside This Mac.
    let cardsSideBySide: Bool
    /// The quick actions in one row.
    let actionColumns: Int

    nonisolated init(width: CGFloat) {
        listsSideBySide = width >= AOMSize.todayTwoColumns
        cardsSideBySide = width >= AOMSize.todayPair
        actionColumns = AOMTodayActionGrid.columns(width: width)
    }
}
