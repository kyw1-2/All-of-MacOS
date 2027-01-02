import AOMCore
import AppKit
import Combine

/// What AOM did today, for Today's headline and its list (9.4): automations
/// that ran, files the rules sorted, captures and copies. Nothing is recorded
/// for it; the tools keep all of it already. On a day with nothing yet it is
/// the last seven days. Read while Today is on screen, at most once a second.
@MainActor
final class AOMWorkToday: ObservableObject {
    /// One page's work model. The Today page hands it to the small views that
    /// show it, so a copy or a capture doesn't redraw the whole page.
    static let shared = AOMWorkToday()

    struct Work: Equatable {
        var lines: [AOMWorkLine] = []
        /// Of today, also while the lines are the week's.
        var tally = AOMWorkTally()
        var isToday = true
    }

    @Published private(set) var work = Work()
    private var changes: AnyCancellable?

    static let captures = "Captures", clips = "Clipboard"

    private init() {}

    func follow(_ follows: Bool) {
        guard follows else { changes = nil; return }
        look()
        guard changes == nil else { return }
        changes = Publishers.MergeMany([
            GestureStatistics.shared.firedEventsChanged.eraseToAnyPublisher(),
            FolderRulesEngine.shared.$activity.map { _ in }.eraseToAnyPublisher(),
            ClipboardStore.shared.overviewChanges.map { _ in }.eraseToAnyPublisher(),
            CaptureHistory.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
        ])
        .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
        .sink { [weak self] in MainActor.assumeIsolated { self?.look() } }
    }

    /// Also each minute, so yesterday ends at midnight.
    func look(now: Date = Date()) {
        let next = Self.work(entries(since: Self.windowStart(now: now)), now: now)
        if next != work { work = next }
    }

    /// The oldest thing Today can show: the start of the seventh day back,
    /// which is what `work` uses when today has nothing yet. Reading every
    /// store's whole history and throwing the older part away afterwards was
    /// the expensive part of a redraw.
    nonisolated static func windowStart(now: Date, calendar: Calendar = .current) -> Date {
        let morning = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -6, to: morning) ?? morning
    }

    /// Pure: today's work, or the week's on a day without any.
    static func work(_ entries: [AOMWorkLine.Kind: [AOMTodayWork.Entry]], now: Date, calendar: Calendar = .current) -> Work {
        let morning = calendar.startOfDay(for: now)
        let today = AOMTodayWork.lines(entries, since: morning)
        guard today.isEmpty else { return Work(lines: today, tally: AOMTodayWork.tally(entries, since: morning)) }
        let week = calendar.date(byAdding: .day, value: -6, to: morning) ?? morning
        return Work(lines: AOMTodayWork.lines(entries, since: week), isToday: false)
    }

    private func entries(since start: Date) -> [AOMWorkLine.Kind: [AOMTodayWork.Entry]] {
        let captures = CaptureHistory.shared.entries.filter { $0.capturedAt >= start }
            .map { AOMTodayWork.Entry(title: Self.captures, date: $0.capturedAt) }
        let clips = ClipboardStore.shared.visibleEntries().filter { $0.lastCopiedAt >= start }
            .map { AOMTodayWork.Entry(title: Self.clips, date: $0.lastCopiedAt) }
        if PresetManager.isUIPreview {
            var sample = Self.sample(now: Date())
            sample[.capture] = captures
            sample[.clip] = clips
            return sample
        }
        let names = Dictionary((AppState.current?.currentPreset.triggers ?? []).map { ($0.id, $0.displayName) }) { first, _ in first }
        return [
            .automation: GestureStatistics.shared.events.filter { $0.fired && $0.timestamp >= start }.map {
                .init(title: $0.triggerID.flatMap { names[$0] } ?? $0.triggerName ?? $0.gesture, date: $0.timestamp)
            },
            .files: FolderRulesEngine.shared.activity.filter {
                ($0.result == .succeeded || $0.result == .failed) && !$0.undone && $0.date >= start
            }.map {
                .init(title: $0.ruleName, date: $0.date, failed: $0.result == .failed)
            },
            .capture: captures,
            .clip: clips,
        ]
    }

    /// For UI snapshots only.
    private static func sample(now: Date) -> [AOMWorkLine.Kind: [AOMTodayWork.Entry]] {
        func times(_ title: String, _ count: Int, _ minutesAgo: Double) -> [AOMTodayWork.Entry] {
            (0..<count).map { .init(title: title, date: now.addingTimeInterval(-(minutesAgo + Double($0) * 9) * 60)) }
        }
        return [.automation: times("Move window to the left half", 14, 4) + times("Open Notes beside the browser", 5, 31), .files: times("Screenshots by month", 4, 58)]
    }
}
