import AOMCore
import Charts
import SwiftUI

/// Activity: live gesture statistics plus an overview of what is configured,
/// so the page is informative from the first launch, not a blank chart.
struct StatisticsView: View {
    @FocusState private var chartFocused: Bool
    @State private var projection = ActivityProjection()
    @State private var recapSource = AOMRecapSource()
    @State private var automations: ActivityAutomationsSource
    /// Observed through `observation`: GestureStatistics publishes on every
    /// detection, which a hidden Activity page must not render.
    let stats = GestureStatistics.shared
    @StateObject private var observation = AOMPageObservation([GestureStatistics.shared.aomChanges])
    @State private var confirmingReset = false
    @AppStorage("AOMInsightsPeriod") private var period: Period = .week
    /// The bar under the pointer (or clicked): its exact value is shown on
    /// the chart (design-3.4.0 #169).
    @State private var selectedBucket: Date?
    /// 9.0-h: the heatmap's chosen hour; the log narrows to it.
    @State private var heatHour: AOMRecap.Slot?
    /// 9.4 (U14): the hours in figures instead of dots.
    @AppStorage("AOMInsightsHoursAsTable") private var hoursAsTable = false
    @Environment(\.colorScheme) private var colorScheme
    @State private var requestEventFind = false
    @State private var eventQuery = ""
    private enum Anchor { static let log = "recap.log", numbers = "recap.numbers" }
    /// D30: the event log shows runs only, or every input.
    @AppStorage("AOMInsightsLogRunsOnly") private var logRunsOnly = true
    @AppStorage("AOMInsightsShowsHours") private var showsHours = false
    /// 7.36 (spec §08): the totals and most-used inputs fold under the log.
    @AppStorage("AOMInsightsShowsTotals") private var showsTotals = false
    @State private var showsSuggestions = false
    @StateObject private var toast = AOMToastModel()
    /// 7.25: gestures (the page until now) or where the time went.
    @AppStorage("AOMInsightsMode") private var mode: Mode = .gestures

    enum Mode: String, CaseIterable, Identifiable {
        case gestures = "Gestures", time = "Time"
        var title: String { self == .gestures ? "Activity" : "App Time" }
    }

    init(appState: AppState) {
        _automations = State(initialValue: ActivityAutomationsSource(appState))
    }

    /// The question each figure answers is scoped to one period.
    enum Period: String, CaseIterable, Identifiable {
        case day = "Last 24 Hours", week = "Last 7 Days", all = "All Time"
        /// Keep saved raw values stable. App time is calendar-day/90-day
        /// based, unlike the rolling automation event log.
        func title(for mode: Mode) -> String {
            guard mode == .time else { return rawValue }
            return switch self {
            case .day: "Today"
            case .week: "Last 7 Days"
            case .all: "Last 90 Days"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .day: return 86_400
            case .week: return 7 * 86_400
            case .all: return nil
            }
        }
        var span: AOMRecap.Span {
            switch self {
            case .day: .day
            case .week: .week
            case .all: .all
            }
        }
    }

    /// Figures for the chosen period. Day and week come from the recent
    /// event log (the latest \(GestureStatistics.recentEventLimit) events);
    /// all time uses the running totals.
    struct Figures {
        var detected: Int
        var fired: Int
        var distinct: Int
        var entries: [GestureStatEntry]
        var unmatched: Int { max(0, detected - fired) }
    }

    /// One local snapshot for chart scrubbing: the period's totals and
    /// buckets and, while More Numbers is open, its inputs. 9.2 (re-review
    /// 12-12): with that open, or for All Time, everything was counted and
    /// sorted again for each drawing.
    @MainActor final class ActivityProjection {
        final class Snapshot {
            let figures: Figures
            let series: ActivitySeries
            let partial: Bool

            init(figures: Figures, series: ActivitySeries, partial: Bool) {
                self.figures = figures
                self.series = series
                self.partial = partial
            }
        }

        private struct LogKey: Hashable {
            let date: Date?
            let runsOnly: Bool
        }

        // Only offsets for the visible chart bins, never the events or titles.
        // Built lazily: the opening chart doesn't scan or index the entire
        // history just because the user might browse an empty day.
        private var visited: [LogKey: [Int]] = [:]
        private weak var source: GestureStatistics?
        private var last: (revision: UInt64, calendar: Calendar, period: Period, hasBreakdown: Bool, valid: Range<Date>, snapshot: Snapshot)?

        func read(_ stats: GestureStatistics, period: Period, now: Date, includesBreakdown: Bool,
                  calendar: Calendar = .current) -> Snapshot {
            if source === stats, let last, last.hasBreakdown || !includesBreakdown,
               last.revision == stats.eventRevision, last.period == period, last.calendar == calendar,
               last.valid.contains(now) { return last.snapshot }
            last = nil
            visited.removeAll(keepingCapacity: true)
            let events = stats.events
            let series = StatisticsView.activitySeries(events: events, period: period, now: now, calendar: calendar)
            let made = period.interval.map {
                rolling(events, series: series, interval: $0, now: now, includesBreakdown: includesBreakdown, calendar: calendar)
            } ?? allTime(stats, events: events, series: series, now: now, includesBreakdown: includesBreakdown, calendar: calendar)
            if made.until > now {
                source = stats
                last = (stats.eventRevision, calendar, period, includesBreakdown, now..<made.until, made.snapshot)
            }
            return made.snapshot
        }

        /// The totals kept since the beginning and the bars of the log, good
        /// until a new bar begins, an event of the future is due or the
        /// history outgrows its unit.
        private func allTime(_ stats: GestureStatistics, events: [GestureEvent], series: ActivitySeries, now: Date,
                             includesBreakdown: Bool, calendar: Calendar) -> (snapshot: Snapshot, until: Date) {
            let totals = Figures(detected: stats.totalGestures, fired: stats.totalFired,
                                 distinct: stats.uniqueGesturesCount, entries: includesBreakdown ? stats.sortedEntries : [])
            var oldest: Date?, firstFuture = Date.distantFuture
            for event in events {
                if event.timestamp > now { firstFuture = min(firstFuture, event.timestamp) } else { oldest = min(oldest ?? event.timestamp, event.timestamp) }
            }
            let outgrown = StatisticsView.allTimeUnits.first { $0.unit == series.unit }.flatMap { limit in
                oldest?.addingTimeInterval(limit.days * 86_400)
            } ?? .distantFuture
            let barEnds = calendar.dateInterval(of: series.unit, for: now)?.end ?? now
            return (Snapshot(figures: totals, series: series, partial: false), min(barEnds, firstFuture, outgrown))
        }

        private func rolling(_ events: [GestureEvent], series: ActivitySeries, interval: TimeInterval, now: Date,
                             includesBreakdown: Bool, calendar: Calendar) -> (snapshot: Snapshot, until: Date) {
            let since = now.addingTimeInterval(-interval)
            var byGesture: [String: GestureStatEntry] = [:]
            var detected = 0, fired = 0
            var oldest = Date.distantFuture, firstVisible = Date.distantFuture, firstFuture = Date.distantFuture
            for event in events {
                oldest = min(event.timestamp, oldest)
                if event.timestamp > now {
                    firstFuture = min(firstFuture, event.timestamp)
                    continue
                }
                guard event.timestamp >= since else { continue }
                firstVisible = min(firstVisible, event.timestamp)
                if event.fired { fired += 1 } else { detected += 1 }
                guard includesBreakdown else { continue }
                var entry = byGesture[event.gesture] ?? GestureStatEntry(gesture: event.gesture, totalCount: 0, firedCount: 0)
                if event.fired { entry.firedCount += 1 } else { entry.totalCount += 1 }
                entry.lastDetected = max(entry.lastDetected ?? .distantPast, event.timestamp)
                byGesture[event.gesture] = entry
            }
            let entries = byGesture.values.sorted { ($0.totalCount, $0.firedCount) > ($1.totalCount, $1.firedCount) }
            let figures = Figures(detected: detected, fired: fired, distinct: byGesture.count, entries: entries)
            let full = events.count >= GestureStatistics.recentEventLimit
            let snapshot = Snapshot(figures: figures, series: series, partial: full && oldest > since)
            // Either end of a rolling interval can cross a calendar boundary
            // before the other (especially on a 23/25-hour day). Imported or
            // clock-corrected future events may also enter without a write.
            guard let leading = calendar.dateInterval(of: series.unit, for: since),
                  let trailing = calendar.dateInterval(of: series.unit, for: now) else { return (snapshot, now) }
            return (snapshot, min(leading.end.addingTimeInterval(interval), trailing.end, firstFuture,
                                  firstVisible.addingTimeInterval(interval)))
        }

        func log(_ stats: GestureStatistics, snapshot: Snapshot, period: Period, now: Date, bucketStart: Date?,
                 runsOnly: Bool, calendar: Calendar = .current, query: String = "") -> [GestureEvent] {
            let events = stats.events
            let unit = snapshot.series.unit
            // Never search just the 50 cached offsets or retain user queries
            // in the chart cache. Search the full in-scope log before capping.
            guard query.isEmpty, let last, source === stats, last.snapshot === snapshot,
                  last.revision == stats.eventRevision, last.period == period,
                  last.calendar == calendar, last.valid.contains(now),
                  bucketStart == nil || snapshot.series.buckets.contains(where: { $0.start == bucketStart }) else {
                return AOMActivityLog.events(events, now: now, within: period.interval, bucketStart: bucketStart,
                                             hourly: unit == .hour, runsOnly: runsOnly, calendar: calendar,
                                             bucketUnit: unit, query: query)
            }
            let key = LogKey(date: bucketStart, runsOnly: runsOnly)
            if let offsets = visited[key] { return offsets.map { events[$0] } }
            let offsets = AOMActivityLog.recent(events, now: now, within: period.interval, bucketStart: bucketStart,
                                                 unit: unit, runsOnly: runsOnly, calendar: calendar) { $0 }
            visited[key] = offsets
            return offsets.map { events[$0] }
        }
    }

    /// How the area under the figures is divided at a given page width.
    enum Layout: Equatable {
        /// Most used, inputs and configuration side by side.
        case threeColumns
        /// Most used beside one "Your Setup" column.
        case twoColumns
        /// Everything in one column; the page scrolls.
        case stacked

        init(width: CGFloat) {
            if width >= 1060 { self = .threeColumns } else if width >= 900 { self = .twoColumns } else { self = .stacked }
        }
    }

    private var modeControl: some View {
        AOMScopeBar(items: Mode.allCases.map { AOMScopeItem(id: $0, title: $0.title,
                    symbol: $0 == .gestures ? "chart.bar" : "clock") },
                    selection: $mode, accessibilityLabel: "Recap report", wrapsLabels: true)
    }

    private var periodControl: some View {
        AOMScopeBar(items: Period.allCases.map { AOMScopeItem(id: $0, title: $0.title(for: mode)) },
                    selection: $period, accessibilityLabel: "Report period", wrapsLabels: true)
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x4) { modeControl; Spacer(minLength: 0); periodControl }
                VStack(alignment: .leading, spacing: AOMSpace.x2) { modeControl; periodControl }
            }
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.vertical, AOMSpace.x2)
            AOMDivider()
            Group {
                if mode == .time {
                    TimeReportView(period: period)
                } else {
                    gesturesPage
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aomPage("Recap")
        .aomObserving(observation)
        .onChange(of: period) { _, _ in selectedBucket = nil; heatHour = nil }
        .onChange(of: heatHour) { _, hour in if hour != nil { selectedBucket = nil } }
        .onChange(of: selectedBucket) { _, bucket in if bucket != nil { heatHour = nil } }
        .confirmationDialog("Reset gesture statistics?", isPresented: $confirmingReset) {
            Button("Reset Statistics", role: .destructive) {
                selectedBucket = nil
                eventQuery = ""
                stats.reset()
                toast.show("Statistics reset; counting starts again now")
            }
        } message: {
            Text("Counts start again from zero. Your gestures and actions are not changed.")
        }
        .aomToast(toast)
    }

    private var gesturesPage: some View {
        GeometryReader { geometry in
            let layout = Layout(width: geometry.size.width)
            let now = Date()
            let snapshot = projection.read(stats, period: period, now: now, includesBreakdown: showsTotals)
            let figures = snapshot.figures
            let series = snapshot.series
            let hasInputs = period == .all && series.buckets.isEmpty
                ? stats.events.contains(where: { !$0.fired && $0.timestamp <= now })
                : figures.detected > 0
            let hasLog = !series.buckets.isEmpty || (hasInputs && !logRunsOnly) || heatHour != nil
            ScrollViewReader { reader in
                gesturesContent(snapshot, layout: layout, now: now, width: geometry.size.width,
                                isLow: geometry.size.height < AOMSize.lowPage, hasInputs: hasInputs, hasLog: hasLog,
                                jumpToLog: { reader.scrollTo(Anchor.log, anchor: .top) }) {
                    // 9.3.1: they open at the foot of the page, out of sight
                    // of the button that asks for them.
                    showsTotals = true
                    DispatchQueue.main.async { reader.scrollTo(Anchor.numbers, anchor: .top) }
                }
                    .background {
                        // The log can be outside the lazy stack after Run Counts
                        // is expanded. Publish Find even before its field exists.
                        if hasLog {
                            Color.clear.aomPageFocusedSceneValue(\.pageFind, AOMPageFind {
                                requestEventFind = true
                                reader.scrollTo(Anchor.log, anchor: .top)
                            })
                        }
                    }
                    .onChange(of: hasLog) { _, present in
                        if !present { requestEventFind = false; eventQuery = "" }
                    }
                    .onDisappear { requestEventFind = false }
            }
        }
    }

    private func gesturesContent(_ snapshot: ActivityProjection.Snapshot, layout: Layout, now: Date,
                                 width: CGFloat, isLow: Bool, hasInputs: Bool, hasLog: Bool,
                                 jumpToLog: @escaping () -> Void, showNumbers: @escaping () -> Void) -> some View {
        let figures = snapshot.figures
        let series = snapshot.series
        let week = recapSource.week(period.span, now: now)
        let recap = week.recap
        return AOMPage {
            AOMRecapPoster(recap: recap, isLow: isLow, selectedDay: bucket(at: selectedBucket, in: series)?.start,
                           chooseDay: recap.span == .week && !series.buckets.isEmpty ? { day in
                selectedBucket = selectedBucket == day ? nil : day
            } : nil, showsHours: $showsHours, jumpToLog: hasLog ? jumpToLog : nil) {
                AOMRecapPoster.saveImage(recap, scheme: colorScheme) { saved in
                    toast.show(saved ? "Saved the poster" : "Couldn't save the poster")
                }
            }
            .onExitCommand { selectedBucket = nil; heatHour = nil }
            .onChange(of: showsHours) { _, expanded in
                if !expanded { heatHour = nil }
            }
            if showsHours { whatRanSection(week.heat, now: now) }
            if series.buckets.isEmpty, heatHour == nil {
                if logRunsOnly || !hasInputs { noRuns(figures, hasInputs: hasInputs, showNumbers: showNumbers) }
            }
            if hasLog {
                eventLogSection(snapshot, heat: week.heat, now: now, narrow: width < 620)
                    .id(Anchor.log)
            }
            DisclosureGroup(isExpanded: $showsTotals) {
                if showsTotals {
                    VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                        if !series.buckets.isEmpty {
                            activitySection(snapshot, now: now, wide: width >= AOMSize.readableText + AOMSpace.pageMargin * 2)
                        }
                        AOMSection("Overview", detail: snapshot.partial ? "Partial history" : nil, padding: AOMSpace.x1) {
                            if snapshot.partial {
                                AOMInfoButton("The log kept only the latest \(GestureStatistics.recentEventLimit.formatted()) events. All Time uses the full totals.", topic: "Partial history")
                            }
                            Button("Reset Statistics…") { confirmingReset = true }
                                .controlSize(.small)
                                .disabled(stats.totalGestures == 0 && stats.totalFired == 0)
                                .help("Start counting again from zero")
                        } content: {
                            overviewStrip(figures)
                        }
                        switch layout {
                        case .threeColumns, .twoColumns:
                            HStack(alignment: .top, spacing: AOMSpace.sectionGap) {
                                mostUsedSection(figures)
                                    .fixedSize(horizontal: false, vertical: true)
                                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                                    inputsSection
                                    configurationSection
                                }
                                .frame(width: layout == .threeColumns ? AOMSize.tileMax : AOMSize.drawerWidth.lowerBound)
                            }
                        case .stacked:
                            mostUsedSection(figures)
                            inputsSection
                            configurationSection
                        }
                    }
                }
            } label: {
                Text("Automation Details")
            }
            .disclosureGroupStyle(AOMDisclosureCardStyle(detail: "Run chart, totals and most-used inputs", isQuiet: true))
            .id(Anchor.numbers)
            // Recommendations are not the report. Keep them available in
            // their own named section rather than a promotional card wall.
            DisclosureGroup(isExpanded: $showsSuggestions) {
                if showsSuggestions { ReadyToTurnOnSection() }
            } label: {
                Text("Explore Other Tools")
            }
            .disclosureGroupStyle(AOMDisclosureCardStyle(detail: "Features you can set up or turn on", isQuiet: true))
            .id("insights.ready")
        }
    }

    // Only the side readout states the selected count. A retained chart
    // isn't a lifetime total; give its coverage and the lifetime figure
    // separate labels even when no recent runs remain.
    private func coverage(_ snapshot: ActivityProjection.Snapshot, now: Date) -> String {
        let figures = snapshot.figures
        guard let interval = period.interval else {
            let start = stats.sessionStart.formatted(date: .abbreviated, time: .omitted)
            let count = figures.fired.formatted()
            return "\(count) lifetime \(figures.fired == 1 ? "run" : "runs") since \(start)"
        }
        let start = now.addingTimeInterval(-interval)
        let from = start.aomStamp
        let to = now.aomStamp
        // 8.3 (UI pass): "33 inputs" beside "26 runs" read as two counts
        // of one thing; inputs are what was detected, runs what matched.
        return "\(from) – \(to) · \(figures.detected.formatted()) \(figures.detected == 1 ? "input" : "inputs") detected"
    }

    // MARK: - Activity chart (design-336 #26–28, #70, #84)

    struct ActivityBucket: Identifiable, Equatable {
        let start: Date
        var runs: Int
        var id: Date { start }
    }

    struct ActivitySeries {
        let buckets: [ActivityBucket]
        let unit: Calendar.Component
        var total: Int { buckets.reduce(0) { $0 + $1.runs } }

        /// Ties go to the most recent bucket, so the jump lands on
        /// the newest matching events in the log.
        var busiest: ActivityBucket? {
            guard let peak = buckets.map(\.runs).max(), peak > 0 else { return nil }
            return buckets.last { $0.runs == peak }
        }

        /// Sample both ends, so the most recent bar always has a date,
        /// including the partial eighth day in a rolling seven-day range.
        func axisDates(limit: Int) -> [Date] {
            guard !buckets.isEmpty, limit > 0 else { return [] }
            let count = min(limit, buckets.count)
            guard count > 1 else { return buckets.suffix(1).map(\.start) }
            let stride = Double(buckets.count - 1) / Double(count - 1)
            return (0..<count).map { buckets[Int((Double($0) * stride).rounded())].start }
        }

        /// BarMark uses calendar bins. Swift Charts' centered axis labels
        /// sit *between successive ticks*, so a final tick with no successor
        /// loses its label and sparse labels drift between bars. Put a real
        /// tick at each sampled bin's midpoint instead, including short days.
        func axisTicks(limit: Int, calendar: Calendar = .current) -> [Date] {
            axisDates(limit: limit).map { date in
                guard let bin = calendar.dateInterval(of: unit, for: date) else { return date }
                return bin.start.addingTimeInterval(bin.duration / 2)
            }
        }

        /// A fallback hour can have two identically named bars. Distinguish
        /// their readouts and VoiceOver names without adding noise otherwise.
        func repeatedHourSuffix(_ date: Date, calendar: Calendar = .current) -> String {
            let zone = calendar.timeZone
            guard unit == .hour, let first = buckets.first, let last = buckets.last,
                  zone.secondsFromGMT(for: first.start) > zone.secondsFromGMT(for: last.start) else { return "" }
            let offset = zone.secondsFromGMT(for: date)
            let wall = date.addingTimeInterval(Double(offset))
            guard buckets.contains(where: {
                $0.start != date && $0.start.addingTimeInterval(Double(zone.secondsFromGMT(for: $0.start))) == wall
            }) else { return "" }
            let minute = abs(offset) / 60 % 60
            let fraction = minute == 0 ? "" : String(format: ":%02d", minute)
            return " GMT\(offset < 0 ? "−" : "+")\(abs(offset) / 3600)\(fraction)"
        }

        func detailLabel(for date: Date) -> String {
            if unit == .hour {
                return date.aomStamp + repeatedHourSuffix(date)
            }
            return label(for: date)
        }

        func label(for date: Date) -> String {
            switch unit {
            case .hour: date.aomTime
            case .month: date.formatted(.dateTime.month(.abbreviated).year(.twoDigits))
            case .year: date.formatted(.dateTime.year())
            default: date.formatted(.dateTime.month(.abbreviated).day())
            }
        }
    }

    /// All Time draws hours for up to a day of history, days for a month and
    /// months for two years, then years.
    nonisolated static let allTimeUnits: [(unit: Calendar.Component, days: Double)] = [(.hour, 1), (.day, 31), (.month, 730)]

    /// Calendar-aligned bars include both partial edge bins, but count only
    /// events within the exact rolling period used by the figures and log.
    /// All Time uses the available event history, not a mislabeled 7-day chart.
    nonisolated static func activitySeries(events: [GestureEvent], period: Period, now: Date,
                                           calendar: Calendar = .current) -> ActivitySeries {
        let since = period.interval.map { now.addingTimeInterval(-$0) }
            ?? events.lazy.map(\.timestamp).filter { $0 <= now }.min() ?? now
        let days = now.timeIntervalSince(since) / 86_400
        let unit: Calendar.Component = switch period {
        case .day: .hour
        case .week: .day
        case .all: allTimeUnits.first { days <= $0.days }?.unit ?? .year
        }
        // The axis already needs every real calendar boundary. Build these
        // once (including DST transitions) and count directly into those
        // same half-open intervals. No per-event calendar calls or date keys.
        guard let first = events.firstIndex(where: { $0.fired && $0.timestamp >= since && $0.timestamp <= now }),
              var bin = calendar.dateInterval(of: unit, for: since) else {
            return ActivitySeries(buckets: [], unit: unit)
        }
        var buckets: [ActivityBucket] = []
        while bin.start <= now {
            buckets.append(ActivityBucket(start: bin.start, runs: 0))
            guard bin.end <= now, let next = calendar.dateInterval(of: unit, for: bin.end),
                  next.start > bin.start else { break }
            bin = next
        }
        let axis = AOMCalendarAxis(starts: buckets.map(\.start), end: bin.end)
        var hint = 0
        for event in events[first...] where event.fired && event.timestamp >= since && event.timestamp <= now {
            if let index = axis.index(of: event.timestamp, near: hint) {
                buckets[index].runs += 1
                hint = index
            }
        }
        return ActivitySeries(buckets: buckets, unit: unit)
    }

    /// A bar's colour: the page's line, the accent when chosen, the line
    /// faded behind a chosen one.
    static func barColor(isSelected: Bool, anySelected: Bool) -> Color {
        let line = AOMMainTab.insights.identity.color
        if isSelected { return AOMColor.accent }
        return anySelected ? line.opacity(AOMDim.off) : line
    }

    enum EmptyRoute {
        case inputs, totals, automation
        init(hasInputs: Bool, olderRuns: Bool) {
            // Lifetime totals may survive past the last run in the retained
            // log. Keep the remaining inputs reachable in that state.
            self = hasInputs ? .inputs : olderRuns ? .totals : .automation
        }
    }

    private func noRuns(_ figures: Figures, hasInputs: Bool, showNumbers: @escaping () -> Void) -> some View {
        let olderRuns = period == .all && figures.fired > 0
        let message = olderRuns ? "The recent log has no runs. Automation Details counts all \(figures.fired.formatted())."
            : hasInputs ? "Review the inputs AOM detected in this period."
            : "Run a shortcut or gesture to see it on the chart."
        return AOMEmptyState(olderRuns ? "No Recent Runs" : hasInputs ? "Inputs Detected" : "Try an Automation",
                             systemImage: "bolt.horizontal.circle", message: message) {
            switch EmptyRoute(hasInputs: hasInputs, olderRuns: olderRuns) {
            case .inputs:
                Button("Show Inputs") { logRunsOnly = false }.aomPrimaryButton()
            case .totals:
                Button("Show Automation Details", action: showNumbers).aomPrimaryButton()
            case .automation:
                Button("Open Automation") { AOMSetupRoute.automation.open() }
                    .aomPrimaryButton()
                    .disabled(PresetManager.isUIPreview)
            }
        }
        .padding(.vertical, AOMSpace.x5)
    }

    private func activitySection(_ snapshot: ActivityProjection.Snapshot, now: Date, wide: Bool) -> some View {
        let series = snapshot.series
        let selected = bucket(at: selectedBucket, in: series)
        let layout = wide ? AnyLayout(HStackLayout(spacing: AOMSpace.x5))
                          : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x3))
        let title = period == .all ? "Recorded Runs" : "Automation Runs"
        return AOMSection(title, detail: coverage(snapshot, now: now), padding: AOMSpace.x4) {
            if snapshot.partial {
                Label("Partial history", systemImage: "clock.badge.exclamationmark")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize()
            }
            AOMInfoButton("The chart counts runs, not successes. The log keeps the latest \(GestureStatistics.recentEventLimit.formatted()) events on this Mac. All Time totals include older runs.", topic: title)
        } content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                layout {
                    if let focus = selected ?? series.busiest {
                        chartReadout(series, focus: focus, selected: selected != nil, wide: wide)
                    }
                    activityChart(series)
                        .frame(maxWidth: .infinity)
                }
                DisclosureGroup("Run Counts") {
                    ForEach(series.buckets) { bucket in
                        Button { selectedBucket = bucket.start } label: {
                            HStack {
                                Text(series.detailLabel(for: bucket.start))
                                Spacer()
                                Text("\(bucket.runs.formatted()) \(bucket.runs == 1 ? "run" : "runs")").monospacedDigit()
                                if selected?.id == bucket.id {
                                    Image(systemName: "checkmark").accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(AOMRowButtonStyle())
                        .accessibilityAddTraits(.aomSelected(selected?.id == bucket.id))
                    }
                }
                .font(AOMFont.callout)
            }
        }
    }

    private func chartReadout(_ series: ActivitySeries, focus: ActivityBucket, selected: Bool, wide: Bool) -> some View {
        let unit = String(describing: series.unit)
        let runs = selected ? focus.runs : series.total
        let layout = wide ? AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x4))
                          : AnyLayout(HStackLayout(spacing: AOMSpace.x4))
        let scope = period == .all ? "Recent log" : period.rawValue
        return layout {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(selected ? series.detailLabel(for: focus.start) : scope)
                    .aomText(AOMFont.headline.monospacedDigit(), AOMColor.textGuide)
                Text("\(runs.formatted()) \(runs == 1 ? "run" : "runs")")
                    .font(AOMFont.focusNumber)
                if selected {
                    Text("Filtering the event log")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                } else {
                    Text("Busiest \(unit): \(series.detailLabel(for: focus.start))")
                        .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: AOMSpace.x2) {
                if selected {
                    Button("Show All") { selectedBucket = nil }
                        .help("Show the whole period (Esc on the chart)")
                } else {
                    Button("Show Busiest") { selectedBucket = focus.start }
                        .help("Filter the log to \(series.detailLabel(for: focus.start)): \(focus.runs.formatted()) runs")
                }
                ControlGroup {
                    Button { browse(from: focus, by: -1, in: series) } label: {
                        Label("Previous \(unit)", systemImage: "chevron.left")
                    }
                    .disabled(focus.id == series.buckets.first?.id)
                    Button { browse(from: focus, by: 1, in: series) } label: {
                        Label("Next \(unit)", systemImage: "chevron.right")
                    }
                    .disabled(focus.id == series.buckets.last?.id)
                }
                .labelStyle(.iconOnly)
                .help("Use ← and → on the chart to browse, Esc to clear")
            }
            .fixedSize()
        }
        .frame(width: wide ? AOMSize.toolCardMin : nil, alignment: .leading)
        .controlSize(.regular)
    }

    /// The buttons move relative to the value next to them. The keyboard's
    /// initial move still starts at the newest bar when nothing is selected.
    private func browse(from focus: ActivityBucket, by step: Int, in series: ActivitySeries) {
        guard let current = series.buckets.firstIndex(where: { $0.id == focus.id }) else { return }
        let index = Self.step(from: current, by: step, count: series.buckets.count)
        selectedBucket = series.buckets[index].start
    }

    // MARK: Event log (D30)

    private var eventFilter: Binding<Bool> {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if Self.previewPeak { return .constant(false) }
#endif
        return $logRunsOnly
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private static var previewPeak: Bool {
        AOMPreviewSection.enabled && ProcessInfo.processInfo.arguments.contains("--aom-preview-activity-peak")
    }
#endif

    /// 9.0-h: the heatmap, and the way back to every hour once one is chosen.
    private func whatRanSection(_ heat: AOMRecap.Heat, now: Date) -> some View {
        let detail = heatHour.map { "Log shows \(heat.name($0))" } ?? (period == .all ? "Every kept run, by weekday and hour" : "\(period.rawValue), by hour")
        return AOMSection("What Ran", detail: detail, padding: AOMSpace.x4) {
            if heatHour != nil {
                Button("Show All Hours") { heatHour = nil }
                    .controlSize(.small)
                    .help("Show the whole log again")
            }
            Button(hoursAsTable ? "Show as Dots" : "Show as Table") { hoursAsTable.toggle() }
                .controlSize(.small)
        } content: {
            AOMRecapHeatmap(heat: heat, chosen: $heatHour, isTable: hoursAsTable)
        }
    }

    private func eventLogSection(_ snapshot: ActivityProjection.Snapshot, heat: AOMRecap.Heat, now: Date, narrow: Bool) -> some View {
        let series = snapshot.series
        let bucketStart = bucket(at: selectedBucket, in: series)?.start
        let scope = heatHour.map(heat.name)
            ?? bucketStart.map(series.detailLabel(for:)) ?? (period == .all ? "Recent log" : period.rawValue)
        let hour = heatHour
        return EventLog(query: $eventQuery, requestFind: $requestEventFind, runsOnly: eventFilter,
                        scope: scope, now: now, narrow: narrow, focused: bucketStart != nil || hour != nil,
                        clearFilter: { selectedBucket = nil; heatHour = nil }) { runs, query in
            if let hour {
                return AOMActivityLog.events(stats.events.filter { heat.holds($0.timestamp, in: hour) }, now: now, within: nil,
                                             bucketStart: nil, hourly: true, runsOnly: runs, query: query)
            }
            return projection.log(stats, snapshot: snapshot, period: period, now: now,
                                  bucketStart: bucketStart, runsOnly: runs, query: query)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if Self.previewPeak { selectedBucket = series.busiest?.start }
        }
#endif
    }

    /// Only the list reads query while typing; do not recompute charts or
    /// lifetime totals per keystroke. No query is persisted or logged.
    private struct EventLog: View {
        @Binding var query: String
        @Binding var requestFind: Bool
        @Binding var runsOnly: Bool
        let scope: String
        let now: Date
        let narrow: Bool
        let focused: Bool
        let clearFilter: () -> Void
        let events: (Bool, String) -> [GestureEvent]
        /// 9.0-h: days folded shut in the log.
        @State private var folded: Set<Date> = []

        var body: some View {
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = events(runsOnly, term)
            let days = AOMActivityLog.days(shown)
            let unit = term.isEmpty ? (shown.count == 1 ? "event" : "events") : (shown.count == 1 ? "match" : "matches")
            let count = "\(shown.count == AOMActivityLog.limit ? "Latest " : "")\(shown.count.formatted()) \(unit)"
            let controls = narrow ? AnyLayout(VStackLayout(alignment: .trailing, spacing: AOMSpace.x1))
                                  : AnyLayout(HStackLayout(spacing: AOMSpace.x2))
            return AOMSection("Event Log", detail: "\(scope) · \(count)",
                              help: "Shows up to \(AOMActivityLog.limit) recent matches. Search filters this log, not the chart.") {
                controls {
                    AOMPageSearchField(text: $query, prompt: "Filter events", focusRequest: $requestFind)
                        .frame(width: narrow ? 160 : 194)
                        .accessibilityLabel("Filter events by input or automation name")
                        .aomCoachAnchor("activity.filter")
                        .help("Find an input or automation in this period (⌘F)")
                    AOMSegmented("Event type", selection: $runsOnly) {
                        Text("Runs").tag(true)
                        Text("All Events").tag(false)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.regular)
                    .help("All Events includes both detected inputs and automation runs.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("activity.scope", [
                        "focused": focused, "runsOnly": runsOnly, "events": shown.count,
                        "hasDetections": shown.contains { !$0.fired }, "hasRuns": shown.contains { $0.fired }
                    ])
#endif
                }
            } content: {
                if focused {
                    AOMFlowLayout(spacing: AOMSpace.x2) {
                        Text("Showing \(scope)").aomText(AOMFont.callout, AOMColor.text)
                        Button("Clear Date / Hour Filter", action: clearFilter).buttonStyle(AOMSoftButtonStyle())
                    }
                }
                if shown.isEmpty, !term.isEmpty {
                    AOMInlineEmpty(symbol: "magnifyingglass",
                                   message: runsOnly ? "No matching runs in this range." : "No matching events in this range.",
                                   actionTitle: "Clear Search") { query = "" }
                } else if shown.isEmpty {
                    AOMInlineEmpty(symbol: "list.bullet.rectangle",
                                   message: runsOnly ? "No runs recorded in this range." : "No events recorded in this range.")
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        // Imported events can return to a previous day. These rows
                        // hold no state; use the section position, not a repeated date.
                        ForEach(Array(days.enumerated()), id: \.offset) { dayIndex, day in
                            dayHeader(day, now: now)
                                .padding(.top, dayIndex == 0 ? AOMSpace.x1 : AOMSpace.x2)
                            if !folded.contains(day.start) {
                                ForEach(Array(day.lines.enumerated()), id: \.offset) { index, line in
                                    eventLine(line, showsDivider: index > 0)
                                }
                            }
                        }
                    }
                }
            }
        }

        /// 9.0-h (spec §7): a day's title folds its lines away and back.
        private func dayHeader(_ day: AOMActivityLog.Day, now: Date) -> some View {
            let shut = folded.contains(day.start)
            let count = day.lines.reduce(0) { $0 + $1.count }
            return Button {
                withAnimation(AOMMotion.hoverCurve) {
                    if shut { folded.remove(day.start) } else { folded.insert(day.start) }
                }
            } label: {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(shut ? 0 : 90))
                        .foregroundStyle(AOMColor.textGuide)
                        .accessibilityHidden(true)
                    Text(AOMActivityLog.dayTitle(day.start, now: now))
                        .aomText(AOMFont.callout.weight(.semibold), AOMColor.text)
                    Text("\(count.formatted()) \(count == 1 ? "event" : "events")")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x1)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMRowButtonStyle())
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(shut ? "Folded" : "Open")
            .help(shut ? "Show this day's events" : "Fold this day's events")
        }

        /// One line of the log: the time (or the span of a run), the input, how
        /// many times in a row, and the result.
        private func eventLine(_ line: AOMActivityLog.Line, showsDivider: Bool) -> some View {
            HStack(spacing: AOMSpace.x3) {
                Text(AOMActivityLog.timeText(line))
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    .frame(minWidth: 72, alignment: .leading)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(line.title)
                        .font(AOMFont.body.weight(.medium))
                        .lineLimit(1).truncationMode(.middle).help(line.title)
                    if let detail = line.detail {
                        Text(detail).aomText(AOMFont.caption, AOMColor.textGuide)
                            .lineLimit(1).truncationMode(.middle).help(detail)
                    }
                }
                .padding(.vertical, AOMSpace.x1)
                if line.count > 1 {
                    Text("\(line.count.formatted()) times")
                        .aomText(AOMFont.caption.weight(.medium).monospacedDigit(), AOMColor.textGuide)
                        .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
                        .padding(.vertical, AOMSpace.x0_5)
                        .background(AOMColor.sunken, in: Capsule())
                }
                Spacer(minLength: AOMSpace.x2)
                Label(line.status, systemImage: line.fired ? "play.circle" : "waveform.path")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize()
            }
            .frame(minHeight: AOMSize.rowSingle + AOMSpace.x2)
            .padding(.horizontal, AOMSpace.rowInset)
            .overlay(alignment: .top) { if showsDivider { AOMRowDivider(inset: AOMSpace.rowInset) } }
            .accessibilityElement(children: .combine)
        }
    }

    /// The span next to the chosen one (from the newest when none is chosen).
    private func moveSelection(_ step: Int, in series: ActivitySeries) -> KeyPress.Result {
        guard !series.buckets.isEmpty else { return .ignored }
        let current = bucket(at: selectedBucket, in: series).flatMap { chosen in series.buckets.firstIndex { $0.id == chosen.id } }
        let next = Self.step(from: current, by: step, count: series.buckets.count)
        selectedBucket = series.buckets[next].start
        return .handled
    }

    /// Pure: the index `step` away from `current` (the last when nothing is
    /// chosen), kept inside the axis.
    nonisolated static func step(from current: Int?, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        guard let current else { return count - 1 }
        return min(max(current + step, 0), count - 1)
    }

    /// The bucket a chart selection falls in (the selection is a date inside it).
    private func bucket(at date: Date?, in series: ActivitySeries) -> ActivityBucket? {
        guard let date, let start = Calendar.current.dateInterval(of: series.unit, for: date)?.start else { return nil }
        return series.buckets.first { $0.start == start }
    }

    private func activityChart(_ series: ActivitySeries) -> some View {
        let selected = bucket(at: selectedBucket, in: series)
        let unit = String(describing: series.unit).capitalized
        let peak = series.buckets.map(\.runs).max() ?? 0
        let tickStep = max(1, Int(ceil(Double(peak) / 3)))
        let top = max(1, (peak + tickStep - 1) / tickStep) * tickStep
        let ticks = Array(stride(from: 0, through: top, by: tickStep))
        let dates = series.axisTicks(limit: series.unit == .day ? 8 : 6)
        return Chart {
            ForEach(series.buckets) { bucket in
                // 7.36: Activity's own series wears its line colour; a chosen
                // span is the accent and the rest step back.
                BarMark(x: .value(unit, bucket.start, unit: series.unit),
                        y: .value("Runs", bucket.runs), width: .ratio(0.65))
                    .foregroundStyle(Self.barColor(isSelected: bucket.id == selected?.id, anySelected: selected != nil))
                    .cornerRadius(AOMRadius.control)
                    .accessibilityLabel(series.detailLabel(for: bucket.start))
                    .accessibilityValue("\(bucket.runs) run\(bucket.runs == 1 ? "" : "s")")
            }
            if let selected {
                RuleMark(x: .value(unit, selected.start, unit: series.unit))
                    .foregroundStyle(AOMColor.textGuide)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        // Dragging within a single hour/day must not rebuild the event log
        // at pointer frequency. Only a different real calendar bin is a change.
        .chartXSelection(value: Binding<Date?>(
            get: { selectedBucket },
            set: { date in
                let start = bucket(at: date, in: series)?.start
                if start != selectedBucket { selectedBucket = start }
            }
        ))
        // 7.36 (spec §08): the keyboard chooses a span too — ←/→ move along
        // the axis, Esc returns to the whole period. 7.46: ring for the keyboard only.
        .focusable()
        .focusEffectDisabled()
        .focused($chartFocused)
        .aomFocusRing(chartFocused, radius: AOMRadius.well)
        .onKeyPress(.leftArrow) { moveSelection(-1, in: series) }
        .onKeyPress(.rightArrow) { moveSelection(1, in: series) }
        .onKeyPress(.escape) {
            guard selectedBucket != nil else { return .ignored }
            selectedBucket = nil
            return .handled
        }
        .chartYScale(domain: 0...top)
        .chartYAxisLabel("Runs", position: .leading)
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { _ in
                AxisGridLine()
                AxisValueLabel().font(AOMFont.caption.monospacedDigit())
            }
        }
        .chartXAxis {
            AxisMarks(values: dates) { value in
                let alignEdges = series.buckets.count > 10
                let anchor: UnitPoint = !alignEdges ? .top
                    : value.index == 0 ? .topLeading : value.index == dates.count - 1 ? .topTrailing : .top
                AxisValueLabel(centered: false, anchor: anchor) {
                    if let tick = value.as(Date.self),
                       let bin = Calendar.current.dateInterval(of: series.unit, for: tick) {
                        Text(series.label(for: bin.start)).font(AOMFont.caption.monospacedDigit())
                    }
                }
            }
        }
        .frame(height: StatisticsMetrics.chartHeight)
        // Room above the top grid line for its label.
        .padding(.top, AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Automation runs per \(unit.lowercased())")
        .accessibilityValue("\(series.total) recorded runs · \(period.rawValue)")
        .accessibilityHint("Use the arrow keys to filter the log. Escape shows all events.")
    }

    private func mostUsedSection(_ figures: Figures) -> some View {
        AOMSection("Most Used",
                   detail: figures.entries.isEmpty ? nil
                   : "\(figures.entries.count) input\(figures.entries.count == 1 ? "" : "s") · \(period.rawValue.lowercased())") {
            gestureBreakdown(figures)
        }
    }

    private var inputsSection: some View {
        AOMSection("Inputs", detail: "Automations on, by input") {
            ActivityInputsList(automations: automations.shown)
        }
    }

    private var configurationSection: some View {
        AOMSection("Configuration") {
            ActivityConfigurationList(automations: automations.shown)
        }
    }

    // MARK: - Overview Cards

    /// 7.46: the totals read as a plain list, one figure per line, not as
    /// tinted stat tiles: the chart above is the page's one dominant figure.
    private func overviewStrip(_ figures: Figures) -> some View {
        let rows: [(title: String, value: Int)] = [
            ("Automations run", figures.fired),
            ("Inputs recognized", figures.detected),
            ("Estimated unmatched inputs", figures.unmatched),
            ("Different inputs", figures.distinct)
        ]
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { AOMRowDivider() }
                HStack(spacing: AOMSpace.x2) {
                    Text(row.title)
                        .aomText(AOMFont.body, AOMColor.text)
                    Spacer(minLength: AOMSpace.x2)
                    Text(row.value.formatted())
                        .aomText(AOMFont.body.weight(.semibold).monospacedDigit(), AOMColor.text)
                }
                .padding(.vertical, AOMSpace.x2)
                .padding(.horizontal, AOMSpace.rowInset)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - Gesture Breakdown

    private func gestureBreakdown(_ figures: Figures) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if figures.entries.isEmpty {
                // design-336 b.9: one row in the card, one button.
                AOMInlineEmpty(symbol: "hand.tap", message: "No inputs recorded in this period.")
            } else {
                let maxCount = max(1, figures.entries.map(\.totalCount).max() ?? 1)
                ForEach(Array(figures.entries.prefix(25).enumerated()), id: \.element.id) { index, entry in
                    GestureStatRow(rank: index + 1, entry: entry, maxCount: maxCount)
                        .contentShape(Rectangle())
                        .contextMenu { MostUsedMenu(automations: automations.shown, input: entry.gesture, toast: toast) }
                        .overlay(alignment: .top) {
                            if index > 0 { AOMRowDivider(inset: AOMSpace.rowInset + StatisticsMetrics.rankColumn + AOMSpace.x3) }
                        }
                }
            }
        }
    }

    /// Lifetime summaries are by input name, not by automation. Never
    /// substitute an arbitrary first assignment when several share it.
    static func uniqueOwner(of input: String, among candidates: [Trigger]) -> Trigger? {
        var owner: Trigger?
        for candidate in candidates where candidate.input.displayName == input {
            guard owner == nil else { return nil }
            owner = candidate
        }
        return owner
    }

}

// MARK: - What follows the automations

// 9.2 (re-review 12-12): these alone follow the automations. The page did, and
// was drawn again for every change to any automation, selection or setting.

/// What Recap shows of the automations themselves. The views below are drawn
/// again when one of these numbers changes, not for every edit (9.2, 15-27).
struct ActivityAutomations: Equatable {
    struct Count: Equatable { var on = 0, all = 0 }

    let preset: UUID
    let inputs: [TriggerCategory: Count]
    let profiles: Int
    let groups: Int
    let zones: Int
    let actions: Int
    /// The automation of each input, by its name, that only one has.
    let owners: [String: UUID]

    init(_ preset: Preset, displays: [String]) {
        self.preset = preset.id
        var inputs: [TriggerCategory: Count] = [:]
        var owners: [String: UUID?] = [:]
        for trigger in preset.triggers {
            inputs[trigger.input.category, default: Count()].all += 1
            if trigger.isEnabled { inputs[trigger.input.category, default: Count()].on += 1 }
            let name = trigger.input.displayName
            owners.updateValue(owners.keys.contains(name) ? nil : trigger.id, forKey: name)
        }
        self.inputs = inputs
        self.owners = owners.compactMapValues { $0 }
        profiles = preset.appTargets.filter { !$0.isGlobal }.count
        groups = preset.activationGroups.count
        zones = SnapProfileDraft(preset: preset, displays: displays).zones.filter(\.isEnabled).count
        actions = preset.triggers.reduce(0) { $0 + $1.actions.count }
    }
}

/// The page holds this; the views that show it follow it by themselves.
@MainActor
final class ActivityAutomationsSource {
    private let appState: AppState
    private(set) lazy var shown = WorkspaceValueProjection(appState) { ActivityAutomations($0, displays: $1) }

    init(_ appState: AppState) { self.appState = appState }
}

/// The menu of an input in Most Used. Flat, unavailable items hidden (b.4).
private struct MostUsedMenu: View {
    @ObservedObject var automations: WorkspaceValueProjection<ActivityAutomations>
    let input: String
    let toast: AOMToastModel

    var body: some View {
        let shown = automations.value
        if let owner = shown.owners[input] {
            Button("Show in Automation") {
                guard !PresetManager.isUIPreview, let appState = AppState.current, shown.preset == appState.currentPreset.id,
                      let current = StatisticsView.uniqueOwner(of: input, among: appState.currentPreset.triggers),
                      current.id == owner else {
                    toast.show("The automation changed. Choose the input again.")
                    return
                }
                show(current, in: appState)
            }
        }
        Button("Copy Input Name") {
            AOMPlainText.write(input)
            toast.show("Copied “\(input)”")
        }
    }

    /// Opens the Automation page on this automation, in its own scope.
    private func show(_ trigger: Trigger, in appState: AppState) {
        if let group = trigger.activationGroupID {
            appState.selectedActivationGroupID = group
        } else {
            appState.selectedActivationGroupID = nil
            appState.selectedAppTarget = trigger.appBundleID.flatMap { id in
                appState.currentPreset.appTargets.first { $0.bundleID == id }
            } ?? .allApps
        }
        appState.selectedTrigger = trigger
        appState.selectedMainTab = .gestures
    }
}

/// Enabled automations per input device.
private struct ActivityInputsList: View {
    @ObservedObject var automations: WorkspaceValueProjection<ActivityAutomations>

    var body: some View {
        ForEach(TriggerCategory.inputCategories, id: \.self) { category in
            let count = automations.value.inputs[category] ?? .init()
            ActivitySummaryRow(title: category.insightsTitle, value: "\(count.on) of \(count.all)", symbol: category.iconName)
        }
    }
}

/// Profiles, groups, zones and the size of the action library.
private struct ActivityConfigurationList: View {
    @ObservedObject var automations: WorkspaceValueProjection<ActivityAutomations>

    var body: some View {
        let shown = automations.value
        ActivitySummaryRow(title: "Application profiles", value: "\(shown.profiles)", symbol: "app.badge")
        ActivitySummaryRow(title: "Activation groups", value: "\(shown.groups)", symbol: "square.stack.3d.up")
        ActivitySummaryRow(title: "Snap zones", value: "\(shown.zones)", symbol: "rectangle.split.2x2")
        ActivitySummaryRow(title: "Total actions", value: "\(shown.actions)", symbol: "bolt")
    }
}

private struct ActivitySummaryRow: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        AOMSettingRow(title, symbol: symbol) {
            Text(value)
                .font(AOMFont.body)
                .monospacedDigit()
                .foregroundStyle(AOMColor.textGuide)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Input names

private extension TriggerCategory {
    /// The input kinds in the words of Automation's "Start with" list, in
    /// sentence case. `rawValue` is persisted, so it stays as it is.
    var insightsTitle: String {
        switch self {
        case .all: return "All inputs"
        case .trackpad: return "Trackpad gesture"
        case .keyboard: return "Keyboard shortcut"
        case .normalMouse: return "Mouse button"
        case .drawings: return "Drawing"
        case .otherTriggers: return "Other trigger"
        }
    }
}

// MARK: - Gesture Row

/// One input in Most used: rank, name, when it was last used, how often it
/// ran an automation and its count on one line, the usage bar under it.
private struct GestureStatRow: View {
    let rank: Int
    let entry: GestureStatEntry
    let maxCount: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
            Text("\(rank)")
                .aomText(AOMFont.headline.monospacedDigit(), AOMColor.textGuide)
                .frame(width: StatisticsMetrics.rankColumn, alignment: .trailing)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(entry.gesture).font(AOMFont.body).foregroundStyle(AOMColor.text).lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: AOMSpace.x2)
                    if let last = entry.lastDetected {
                        // "Last used 3 min. ago", not the long "3 min, 12 sec ago";
                        // mid-sentence, so "Just now" starts lower case.
                        let when = AOMRelativeTime.string(last)
                        Text("Last used \(when.prefix(1).lowercased() + when.dropFirst())")
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .lineLimit(1)
                    }
                    if entry.firedCount > 0 {
                        // 9.3.1: a run, as everywhere else on the page.
                        Text("\(entry.firedCount.formatted()) \(entry.firedCount == 1 ? "run" : "runs")")
                            .aomText(AOMFont.caption.weight(.medium).monospacedDigit(), AOMColor.textGuide)
                            .lineLimit(1)
                    }
                    Text(entry.totalCount.formatted())
                        .aomText(AOMFont.headline.monospacedDigit(), AOMColor.text)
                }
                GeometryReader { geo in
                    let fraction = CGFloat(entry.totalCount) / CGFloat(maxCount)
                    ZStack(alignment: .leading) {
                        Capsule().fill(AOMColor.track)
                        Capsule().fill(AOMColor.textTertiary).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: AOMFeatureSize.meter)
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .accessibilityElement(children: .combine)
    }
}

/// Activity sizes the shared scale does not name.
private enum StatisticsMetrics {
    /// The activity chart: tall enough for three grid lines over 13 pt labels.
    static let chartHeight: CGFloat = 172
    /// The rank column in Most used (two digits of Headline).
    static let rankColumn: CGFloat = 24
}

/// D30: which logged inputs the event log lists — inside the page's period,
/// inside the chart's selected hour or day when one is selected, runs only
/// if asked — newest first, at most `limit`.
enum AOMActivityLog {
    static let limit = 50

    static func events(_ events: [GestureEvent], now: Date, within interval: TimeInterval?, bucketStart: Date?,
                       hourly: Bool, runsOnly: Bool, calendar: Calendar = .current,
                       bucketUnit: Calendar.Component? = nil, query: String = "") -> [GestureEvent] {
        recent(events, now: now, within: interval, bucketStart: bucketStart,
               unit: bucketUnit ?? (hourly ? .hour : .day), runsOnly: runsOnly, calendar: calendar,
               query: query.trimmingCharacters(in: .whitespacesAndNewlines)) { events[$0] }
    }

    fileprivate static func recent<T>(_ events: [GestureEvent], now: Date, within interval: TimeInterval?, bucketStart: Date?,
                                      unit: Calendar.Component, runsOnly: Bool, calendar: Calendar,
                                      query: String = "", collect: (Int) -> T) -> [T] {
        let earliest = interval.map { now.addingTimeInterval(-$0) }
        let bin = bucketStart.flatMap { calendar.dateInterval(of: unit, for: $0) }
        // 9.16: a gesture by its words, in Korean too ("세 손가락 위").
        let gestures = query.isEmpty ? [] : Set(TrackpadGesture.found(query).map(\.rawValue))
        var result: [T] = []
        for i in events.indices.reversed() {
            let event = events[i]
            if let earliest, event.timestamp < earliest { continue }
            guard event.timestamp <= now else { continue }
            if runsOnly && !event.fired { continue }
            if let bin, !(bin.start..<bin.end).contains(event.timestamp) { continue }
            if !query.isEmpty, !gestures.contains(event.gesture), !event.gesture.localizedStandardContains(query),
               !(event.fired && event.triggerName?.localizedStandardContains(query) == true) { continue }
            result.append(collect(i))
            if result.count == limit { break }
        }
        return result
    }

    /// An input detection and a run are separate records. A detection alone
    /// says nothing about whether any automation matched, succeeded or failed.
    struct Line: Equatable {
        let gesture: String
        let fired: Bool
        let triggerID: UUID?
        let triggerName: String?
        var latest: Date
        var earliest: Date
        var count: Int

        var status: String { fired ? "Ran" : "Detected" }
        var title: String {
            guard fired, let name = triggerName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { return gesture }
            return name
        }
        var detail: String? { title == gesture ? nil : gesture }

        func matches(_ event: GestureEvent) -> Bool {
            gesture == event.gesture && fired == event.fired &&
                triggerID == event.triggerID && triggerName == event.triggerName
        }
    }

    /// 7.36: the lines of one day.
    struct Day: Equatable {
        let start: Date
        let lines: [Line]
    }

    /// Pure: `events` (newest first) under their days; neighbours with the
    /// same input and result on the same day become one line with a count.
    static func days(_ events: [GestureEvent], calendar: Calendar = .current) -> [Day] {
        var days: [Day] = []
        var lines: [Line] = []
        var dayStart: Date?
        for event in events {
            let start = calendar.startOfDay(for: event.timestamp)
            if start != dayStart {
                if let dayStart, !lines.isEmpty { days.append(Day(start: dayStart, lines: lines)) }
                lines = []
                dayStart = start
            }
            if let last = lines.last, last.matches(event) {
                let index = lines.count - 1
                lines[index].earliest = min(last.earliest, event.timestamp)
                lines[index].latest = max(last.latest, event.timestamp)
                lines[index].count += 1
            } else {
                lines.append(Line(gesture: event.gesture, fired: event.fired,
                                  triggerID: event.triggerID, triggerName: event.triggerName,
                                  latest: event.timestamp, earliest: event.timestamp, count: 1))
            }
        }
        if let dayStart, !lines.isEmpty { days.append(Day(start: dayStart, lines: lines)) }
        return days
    }

    /// "Today", "Yesterday", or the weekday and date.
    static func dayTitle(_ start: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(start, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(start, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return start.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    /// The time of a line: one time, or the first and last of a run that
    /// spans more than a minute ("02:10–02:15").
    static func timeText(_ line: Line, calendar: Calendar = .current) -> String {
        let latest = line.latest.aomTime
        guard line.count > 1,
              calendar.dateInterval(of: .minute, for: line.earliest)?.start != calendar.dateInterval(of: .minute, for: line.latest)?.start
        else { return latest }
        return AOMDayRibbon.clock(of: line.earliest..<line.latest, calendar: calendar)
    }
}
