import AOMCore
import AppKit
import Combine
import EventKit
import Foundation

/// 9.0: what the Today home and the menu bar's Now page read — today's
/// calendar (only with the access Meeting Alerts or the launcher's schedule
/// already has; it never asks on its own), pinned D-days, the Focus round,
/// coding agents waiting and today's automation runs for the ribbon.
@MainActor
final class AOMTodaySource: ObservableObject {
    static let shared = AOMTodaySource()

    @Published private(set) var events: [AOMDayEvent] = []
    @Published private(set) var loadedAt: Date?
    /// The same events as the calendar has them, to open one.
    private var inCalendar: [String: PaletteSchedule.Event] = [:]
    /// The midnight `events` begin at.
    private var loadedDay: Date?
    /// The one a read under way begins at, and whether to read once more after it.
    private var loadingDay: Date?
    private var again = false
    private let schedule: PaletteSchedule
    private var observers: Set<AnyCancellable> = []
    private var requested = false

    init(schedule: PaletteSchedule? = nil) {
        self.schedule = schedule ?? .shared
        let center = NotificationCenter.default
        for name in [MeetingAlerts.didUpdate, FocusSession.didChange, AgentAlerts.didChange, AOMCombinedStatus.didChange, FileReturnStore.didChange] {
            center.publisher(for: name).sink { [weak self] _ in
                AOMMain.now { self?.objectWillChange.send() }
            }.store(in: &observers)
        }
        // 9.3.1: read again when a page next asks, not five minutes after the
        // last time: with a context chosen by hand nothing followed the calendar.
        center.publisher(for: .EKEventStoreChanged).sink { [weak self] _ in
            AOMMain.now {
                self?.loadedAt = nil
                if self?.loadingDay != nil { self?.again = true }
            }
        }.store(in: &observers)
        self.schedule.accessChanged.sink { [weak self] access in
            guard let self else { return }
            if access != .granted { self.clearCalendar() }
            else if self.requested { self.refresh(force: true) }
        }.store(in: &observers)
    }

    private func clearCalendar() {
        again = false
        loadedDay = nil
        inCalendar = [:]
        if loadedAt != nil { loadedAt = nil }
        if !events.isEmpty { events = [] }
    }

    /// Pure (9.3.1): whether the calendar is read again. Five minutes after the
    /// last time, and at once on another day, in another time zone or after the
    /// clock was set back: until then the day began with yesterday's events, so
    /// with none.
    nonisolated static func isDue(loadedAt: Date?, loadedDay: Date?, day: Date, now: Date) -> Bool {
        guard let loadedAt, loadedDay == day else { return true }
        return abs(now.timeIntervalSince(loadedAt)) >= 300
    }

    /// Reads today's events when access is already granted, at most every five minutes.
    func refresh(now: Date = Date(), force: Bool = false) {
        if PresetManager.isUIPreview {
            events = Self.sampleEvents(now: now)
            loadedAt = now
            return
        }
        requested = true
        guard schedule.checkAccess() == .granted else { clearCalendar(); return }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        guard force || Self.isDue(loadedAt: loadedAt, loadedDay: loadedDay, day: start, now: now) else { return }
        // What changed while a read is under way may not be in it (9.3.1).
        if let loadingDay {
            again = again || force || loadingDay != start
            return
        }
        loadingDay = start
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        Task { [weak self, schedule] in
            let read = await schedule.events(from: start, to: end)
            guard let self else { return }
            self.loadingDay = nil
            guard schedule.checkAccess() == .granted else { self.clearCalendar(); return }
            if self.again {
                self.again = false
                self.refresh(force: true)
                return
            }
            guard let read else { return }
            self.loadedAt = Date()
            self.loadedDay = start
            self.inCalendar = Dictionary(read.map { ($0.id, $0) }) { first, _ in first }
            self.events = read.filter { !$0.isFree }.map {
                AOMDayEvent(id: $0.id, title: $0.title, start: $0.start, end: $0.end,
                            place: $0.location ?? ($0.meetingLink == nil ? $0.calendar : "Online"), allDay: $0.isAllDay)
            }
        }
    }

    /// When each thing on the board is over, by the row's id (9.24).
    var ends: [String: Date] {
        var ends = Dictionary(events.map { ("event." + $0.id, $0.end) }) { first, _ in first }
        if let run = FocusSession.shared.run, !FocusSession.shared.awaitsNextRound { ends["focus"] = run.phaseEnd }
        return ends
    }

    /// What pressing a row does, on Today and in the menu bar's Now (9.5.9:
    /// there an event, a D-day and an automation only led to Today). nil when
    /// there is nothing to open.
    func opener(of item: AOMBoardItem, openPage: @escaping (AOMMainTab) -> Void) -> (() -> Void)? {
        switch item.kind {
        case .agent: return { AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count))) }
        case .focus: return { openPage(.focus) }
        case .dday: return { openPage(.menuBar) }
        case .automation: return { openPage(.insights) }
        case .file: return file(of: item).map { kept in { FileReminders.show(kept.id) } }
        case .classwork, .event:
            guard let event = event(of: item) else { return nil }
            return { [weak self] in
                guard let self, self.schedule.checkAccess() == .granted, self.event(of: item) == event else { return }
                guard self.loadedAt != nil else { self.refresh(); return }
                MeetingAlerts.joins(event, now: Date()) ? MeetingAlerts.open(event) : PaletteSchedule.open(event)
            }
        }
    }

    /// 9.8: the file a row stands for, and what can be done about it.
    func file(of item: AOMBoardItem) -> FileReturn? {
        guard item.kind == .file else { return nil }
        let id = item.id.dropFirst("file.".count)
        return files.first { $0.id.uuidString == id }
    }

    private var files: [FileReturn] {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-file-reminder") { return FileReturn.samples }
#endif
        return PresetManager.isUIPreview ? [] : FileReturnStore.shared.items
    }

    /// The calendar's event a row stands for.
    func event(of item: AOMBoardItem) -> PaletteSchedule.Event? {
        item.id.hasPrefix("event.") ? inCalendar[String(item.id.dropFirst("event.".count))] : nil
    }

    func board(now: Date = Date()) -> [AOMBoardItem] {
        let focus = FocusSession.shared
        var focusRow: (start: Date, title: String, detail: String, status: AOMBoardItem.Status)?
        if let run = focus.run {
            let line = Self.focusLine(run, awaits: focus.awaitsNextRound, now: now)
            focusRow = (run.phaseStart, line.title, line.detail, focus.awaitsNextRound ? .waiting : .now)
        }
        var agents = AgentAlerts.shared.board.lines.filter { $0.signal.state == .waiting }
            .map { (id: $0.id, name: $0.signal.agentName, detail: [$0.signal.state.words, $0.place].filter { !$0.isEmpty }
                .joined(separator: AOMMeta.separator)) }
        if PresetManager.isUIPreview { agents = Self.previewsEmptyDay ? [] : [(id: "sample", name: "Codex", detail: "Needs approval · Terminal 2")] }
        let pins = PresetManager.isUIPreview ? Self.samplePins(now: now) : MenuBarDDays.pins
        return AOMTodayBoard.rows(events: events, deadlines: pins.map { (id: $0.id.uuidString, title: $0.name, day: $0.day) },
                                  focus: focusRow, agents: agents,
                                  files: FileReturnPlan.today(files, now: now).map { (id: $0.id.uuidString, name: $0.name, due: $0.due) }, now: now)
    }

    /// Pure: what runs of a Focus plan and how it stands. 9.3.1: a break had a
    /// round's length and "can pause", and so had a round that runs until it ends.
    nonisolated static func focusLine(_ run: FocusRun, awaits: Bool, now: Date) -> (title: String, detail: String) {
        let minutes = Int((run.phaseEnd.timeIntervalSince(run.phaseStart) / 60).rounded())
        let state: String? = awaits || run.phase.isBreak ? nil
            : run.isPaused(at: now) ? "paused" : run.plan.protection == .snoozable ? "can pause" : "until it ends"
        return (run.phase.isBreak ? run.phase.title : run.roundText.map { "Focus round \($0)" } ?? "Focus",
                ["\(minutes) min", state].compactMap { $0 }.joined(separator: AOMMetaSeparator.value))
    }

    func ribbon(now: Date = Date()) -> [AOMRibbonBlock] {
        var focusBlocks: [(start: Date, end: Date)] = []
        var focusTitle: String?
        // 9.3.1: by its own name (a break, and the third round, were "Focus 1");
        // a round that waits for its Start has not begun.
        if let run = FocusSession.shared.run, !FocusSession.shared.awaitsNextRound {
            focusBlocks.append((run.phaseStart, run.phaseEnd))
            focusTitle = run.phase.isBreak ? run.phase.title : run.roundText == nil ? "Focus" : "Focus \(run.round)"
        }
        if PresetManager.isUIPreview {
            let day = Calendar.current.startOfDay(for: now)
            focusBlocks = [(day.addingTimeInterval(13 * 3600), day.addingTimeInterval(14.5 * 3600)),
                           (day.addingTimeInterval(14 * 3600), day.addingTimeInterval(15.5 * 3600))]
            focusTitle = nil
        }
        return AOMDayRibbon.blocks(events: events, focus: focusBlocks, focusTitle: focusTitle, day: now)
    }

    /// Which app each part of the day went to (9.4); nothing while Time
    /// Tracking is off.
    func appRuns(now: Date = Date()) -> [AOMDayAppRun] {
        let samples: [AOMDayAppRun]
        if PresetManager.isUIPreview {
            samples = Self.sampleApps(until: nowHour(now))
        } else {
            let tracker = TimeTracker.shared
            guard tracker.isEnabled else { return [] }
            samples = (tracker.segments(on: [TimeTracker.dayKey(now)]).first ?? []).map {
                AOMDayAppRun(bundleID: $0.bundleID, app: $0.app, start: AOMDayRibbon.hour($0.start, day: now), end: AOMDayRibbon.hour($0.end, day: now))
            }
        }
        return AOMDayRuler.runs(samples).filter { $0.end > AOMDayRibbon.hours.lowerBound }
    }

    /// Where "now" sits on the ribbon, 06–24.
    func nowHour(_ now: Date = Date()) -> Double { AOMDayRibbon.hour(now, day: now) }

    // MARK: Preview samples (UI previews only; never the person's data)

    /// A day without a plan or a question, for its picture.
    static var previewsEmptyDay: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-today-empty")
    }

    static func sampleEvents(now: Date) -> [AOMDayEvent] {
        if previewsEmptyDay { return [] }
        let day = Calendar.current.startOfDay(for: now)
        func at(_ hour: Double) -> Date { day.addingTimeInterval(hour * 3600) }
        return [
            AOMDayEvent(id: "s1", title: "English class", start: at(10), end: at(11.5), place: "Room 204"),
            AOMDayEvent(id: "s2", title: "Dinner", start: at(18.5), end: at(19.5), place: "Home"),
            AOMDayEvent(id: "s3", title: "English homework", start: at(22.5), end: at(23), place: "Upload to the class page"),
            AOMDayEvent(id: "s4", title: "Codex task review", start: at(23.6), end: at(23.9), place: "Terminal 2"),
        ]
    }

    static func sampleApps(until now: Double) -> [AOMDayAppRun] {
        let day: [(String, String, Double, Double)] = [
            ("com.apple.mail", "Mail", 6.2, 6.6), ("com.apple.Safari", "Safari", 6.7, 8.1), ("com.apple.Notes", "Notes", 8.4, 9.3),
            ("com.apple.TextEdit", "TextEdit", 9.4, 10.2), ("com.apple.Safari", "Safari", 10.3, 11.4), ("com.apple.Preview", "Preview", 12.1, 13.4),
            ("com.apple.Notes", "Notes", 13.6, 15.2), ("com.apple.Safari", "Safari", 15.3, 17), ("com.apple.mail", "Mail", 17.2, 18),
        ]
        return day.filter { $0.2 < now }.map { AOMDayAppRun(bundleID: $0.0, app: $0.1, start: $0.2, end: min($0.3, now)) }
    }

    static func samplePins(now: Date) -> [DDayPin] {
        if previewsEmptyDay { return [] }
        let day = Calendar.current.startOfDay(for: now)
        return [DDayPin(name: "Final video", day: Calendar.current.date(byAdding: .day, value: 19, to: day) ?? day)]
    }
}

extension AOMTodaySource {
    /// Nil for a row that only opens.
    func actions(of item: AOMBoardItem) -> (@MainActor () -> [AOMBarAction])? {
        file(of: item).map { kept in { FileReminders.actions(for: kept) } }
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
extension FileReturn {
    /// UI preview only. Made once: a row finds its file by its number.
    static let samples: [FileReturn] = {
        let now = Date(), day = Calendar.current.startOfDay(for: now)
        return [FileReturn(name: "계약서_초안_검토용.pdf", due: now.addingTimeInterval(-20 * 60)),
                FileReturn(name: "Portfolio.pdf", due: day.addingTimeInterval(33 * 3600))]
    }()
}
#endif
