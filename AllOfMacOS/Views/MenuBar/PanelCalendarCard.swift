import AOMCore
import AppKit
import SwiftUI

/// 7.28 (DeepSeek roadmap-16 §3.2, Dato): a month at a glance and the time
/// in other cities, in the menu bar panel. The full-screen meeting alert
/// has been there since 7.4 (MeetingAlerts); this adds what was missing.
/// Days with events get a dot; only start and end times are read (the same
/// busy-time read as Free Times), never titles. Off until turned on.
enum PanelCalendar {
    static let enabledKey = "AOMPanelCalendarEnabled"
    static let clocksKey = "AOMWorldClocks"
    static let maximumClocks = 3

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var clocks: [String] {
        get { (UserDefaults.standard.stringArray(forKey: clocksKey) ?? []).filter { TimeZone(identifier: $0) != nil } }
        set { UserDefaults.standard.set(Array(newValue.prefix(maximumClocks)), forKey: clocksKey) }
    }

    /// The month's cells, weeks in rows: nil before the first day, padded
    /// to whole weeks. Follows the calendar's first weekday.
    static func cells(for month: Date, calendar: Calendar = .current) -> [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
              let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: interval.start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        var cells: [Date?] = Array(repeating: nil, count: leading)
        for offset in 0..<days.count {
            cells.append(calendar.date(byAdding: .day, value: offset, to: interval.start))
        }
        while cells.count % 7 != 0 { cells.append(nil) }
        return cells
    }

    /// Short weekday symbols starting at the calendar's first weekday.
    static func weekdaySymbols(calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    /// "Asia/Seoul" → "Seoul", "America/Los_Angeles" → "Los Angeles".
    static func city(_ identifier: String) -> String {
        (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ")
    }

    /// Pure (9.3.1): time zones under their region, both in the order of the
    /// alphabet; the few without one ("GMT") come last, as Other.
    static func regions(_ identifiers: [String]) -> [(name: String, zones: [String])] {
        let other = "Other"
        let groups = Dictionary(grouping: identifiers) { id in
            id.contains("/") ? String(id.prefix { $0 != "/" }) : other
        }
        return groups.map { (name: $0.key, zones: $0.value.sorted { place($0) < place($1) }) }
            .sorted { ($0.name == other ? 1 : 0, $0.name) < ($1.name == other ? 1 : 0, $1.name) }
    }

    /// The city without its region, and what tells two apart: "America/
    /// Indiana/Knox" → "Knox, Indiana".
    static func place(_ identifier: String) -> String {
        let parts = identifier.replacingOccurrences(of: "_", with: " ").split(separator: "/").map(String.init)
        return parts.count > 1 ? parts.dropFirst().reversed().joined(separator: ", ") : identifier
    }

    /// Pure (9.15): what a picked day says under the month: its busy times in
    /// their order, an all-day event first. Titles are never read.
    static func summary(of day: Date, _ busy: [PaletteFreeSlots.Busy], calendar: Calendar = .current,
                        time: (Date) -> String) -> String {
        guard let whole = calendar.dateInterval(of: .day, for: day) else { return "" }
        let here = busy.filter { $0.start < whole.end && max($0.end, $0.start.addingTimeInterval(1)) > whole.start }
        guard !here.isEmpty else { return "Nothing planned" }
        let allDay = here.contains { $0.isAllDay || ($0.start <= whole.start && $0.end >= whole.end) }
        let times = here.filter { !$0.isAllDay && !($0.start <= whole.start && $0.end >= whole.end) }.sorted { $0.start < $1.start }.map { item in
            item.start < whole.start ? "Until \(time(item.end))" : item.end > whole.end ? "From \(time(item.start))"
                : item.end <= item.start ? time(item.start) : "\(time(item.start))–\(time(item.end))"
        }
        return ((allDay ? ["All day"] : []) + times).joined(separator: ", ")
    }

    /// The days (start of day) that hold any part of an event.
    static func busyDays(_ busy: [PaletteFreeSlots.Busy], within month: DateInterval? = nil, calendar: Calendar = .current) -> Set<Date> {
        var days = Set<Date>()
        for item in busy {
            // 9.6.2: one that began long before the month still marks its days.
            var day = calendar.startOfDay(for: max(item.start, month?.start ?? item.start))
            var last = item.end > item.start ? item.end.addingTimeInterval(-1) : item.start
            if let month { last = min(last, month.end.addingTimeInterval(-1)) }
            var guardCount = 0
            while day <= last, guardCount < 62 {
                days.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
                guardCount += 1
            }
        }
        return days
    }
}

struct PanelCalendarCard: View {
    @State private var month = Date()
    @State private var busy: Set<Date> = []
    @State private var events: [PaletteFreeSlots.Busy] = []
    /// 9.15: the day pressed, as in Calendar's small month. A dot said a day
    /// had something, and pressing it said nothing.
    @State private var picked: Date?
    var resized: () -> Void = {}
    let onOpenSchedule: () -> Void

    private var calendar: Calendar { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(AOMFont.callout.weight(.semibold))
                Spacer()
                AOMIconButton("chevron.left", label: "Previous Month") { shift(-1) }
                Button("Today") { month = Date(); picked = nil; load() }
                    .controlSize(.small)
                    .disabled(calendar.isDate(month, equalTo: Date(), toGranularity: .month) && picked == nil)
                AOMIconButton("chevron.right", label: "Next Month") { shift(1) }
            }
            let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(PanelCalendar.weekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(AOMFont.badge).foregroundStyle(AOMCraftColor.inkSecondary)
                }
                ForEach(Array(PanelCalendar.cells(for: month).enumerated()), id: \.offset) { _, day in
                    dayCell(day)
                }
            }
            if let picked { pickedLine(picked) }
            clocks
        }
        .padding(AOMSpace.x3)
        .aomPanelTile()
        .onAppear(perform: load)
        // A month of six weeks is a row taller; the panel cut it off.
        .onChange(of: PanelCalendar.cells(for: month).count) { _, _ in resized() }
        .onChange(of: picked.map { said($0).count } ?? -1) { _, _ in resized() }
    }

    private func said(_ day: Date) -> String {
        guard PaletteSchedule.shared.access == .granted else { return "Turn on calendar access to see this day" }
        return PanelCalendar.summary(of: day, events) { $0.aomTime }
    }

    private func pickedLine(_ day: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Text(day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .aomText(AOMFont.callout.weight(.semibold), AOMColor.text).fixedSize()
            Text(said(day)).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func dayCell(_ day: Date?) -> some View {
        if let day {
            let isToday = calendar.isDateInToday(day)
            let isPicked = picked.map { calendar.isDate($0, inSameDayAs: day) } == true
            let hasEvents = busy.contains(calendar.startOfDay(for: day))
            let cell = VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day))")
                    .aomText(AOMFont.callout.monospacedDigit().weight(isToday ? .bold : .regular), isToday ? Color.white : AOMColor.text)
                    .frame(width: AOMSpace.x6, height: AOMSpace.x6)
                    .background(isToday ? AnyShapeStyle(AOMTint.red.tile) : AnyShapeStyle(isPicked ? AOMColor.rowHover : .clear), in: Circle())
                    .overlay { if isPicked { Circle().strokeBorder(AOMColor.text, lineWidth: 1.5)} }
                Circle().fill(hasEvents ? Color.accentColor : Color.clear).frame(width: 4, height: 4)
            }
            let name = Text(day, format: .dateTime.month(.wide).day()) + Text(hasEvents ? ", has events" : "")
            // Today has a page of its own to open; another day says its times here.
            Button { if isToday { onOpenSchedule() } else { AOMStatusPanelController.unfold { picked = isPicked ? nil : day } } } label: {
                cell.frame(maxWidth: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(AOMPressStyle())
            .help(isToday ? "Open Today" : "")
            .accessibilityLabel(name)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
        } else {
            Color.clear.frame(height: AOMSpace.x6 + AOMSpace.x1)
        }
    }

    @ViewBuilder private var clocks: some View {
        let zones = PanelCalendar.clocks
        if !zones.isEmpty {
            // 9.3.1: as the minute turns. Every 30 s from the panel's opening
            // the clocks were up to half a minute behind the menu bar's.
            TimelineView(.everyMinute) { context in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(zones, id: \.self) { identifier in
                        if let zone = TimeZone(identifier: identifier) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(PanelCalendar.city(identifier)).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
                                Text(Self.time(context.date, zone)).aomText(AOMFont.badge.monospacedDigit().weight(.semibold), AOMColor.text)
                                if let day = Self.day(context.date, zone) {
                                    Text(day).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    static func time(_ date: Date, _ zone: TimeZone, local: TimeZone = .current) -> String {
        // One formatter per zone, not a new one every 30 s (7.29); 7.40: from
        // the shared, locked cache instead of an unguarded static dictionary.
        let formatter = AOMFormatters.date("HH:mm", timeZone: zone)
        let offset = offsetText(seconds: zone.secondsFromGMT(for: date) - local.secondsFromGMT(for: date))
        return formatter.string(from: date) + (offset.isEmpty ? "" : " " + offset)
    }

    /// 9.6.2: "Tomorrow" or "Yesterday" there, nil on the same day. A dot stood
    /// for both.
    static func day(_ date: Date, _ zone: TimeZone, local: TimeZone = .current) -> String? {
        func number(_ zone: TimeZone) -> Int { Int(((date.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: date))) / 86_400).rounded(.down)) }
        let ahead = number(zone) - number(local)
        return ahead == 0 ? nil : ahead > 0 ? "Tomorrow" : "Yesterday"
    }

    /// Pure (DeepSeek D4): "+5:30", "-3:30", "+9h", "" for the same offset —
    /// half-hour zones (Kolkata, Adelaide) were cut to whole hours.
    static func offsetText(seconds: Int) -> String {
        guard seconds != 0 else { return "" }
        let sign = seconds < 0 ? "-" : "+"
        let minutes = abs(seconds) / 60
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(sign)\(hours)h" : String(format: "%@%d:%02d", sign, hours, rest)
    }

    private func shift(_ months: Int) {
        month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        picked = nil
        load()
    }

    private func load() {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return }
        let shown = month
        Task { @MainActor in
            var items: [PaletteFreeSlots.Busy]?
            if PaletteSchedule.shared.access == .granted {
                items = await PaletteSchedule.shared.busyTimes(from: interval.start, to: interval.end)
            }
            // 9.3.1: also a month that couldn't be read says nothing about
            // the one on screen now.
            guard calendar.isDate(shown, equalTo: month, toGranularity: .month) else { return }
            events = items ?? []
            if PresetManager.isUIPreview {
                // Its made-up day once more, on the day the pictures press.
                let step: TimeInterval = calendar.isDate(shown + 86_400, equalTo: shown, toGranularity: .month) ? 86_400 : -86_400
                events += events.map { .init(start: $0.start + step, end: $0.end + step, isAllDay: $0.isAllDay, isFree: $0.isFree) }
                picked = shown + step
            }
            busy = PanelCalendar.busyDays(events, within: interval)
        }
    }
}

/// Settings › General: the card's switch and up to three cities.
struct PanelCalendarSettingsView: View {
    @AppStorage(PanelCalendar.enabledKey) private var enabled = false
    @State private var zones = PanelCalendar.clocks
    @State private var mayRead = PaletteSchedule.shared.access == .granted

    private static let suggestions = ["America/Los_Angeles", "America/New_York", "Europe/London", "Europe/Paris",
                                      "Asia/Seoul", "Asia/Tokyo", "Asia/Shanghai", "Asia/Singapore", "Australia/Sydney", "UTC"]
    /// 9.3.1: by region. They were one list of four hundred lines.
    private static let regions = PanelCalendar.regions(TimeZone.knownTimeZoneIdentifiers.filter { !suggestions.contains($0) })

    private func add(_ zone: String) {
        guard zones.count < PanelCalendar.maximumClocks, !zones.contains(zone) else { return }
        zones.append(zone)
        PanelCalendar.clocks = zones
    }

    private func look() { mayRead = PaletteSchedule.shared.access == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Month and world clocks", detail: "At the end of the panel’s Now page", showsDivider: false, onLabelTap: { enabled.toggle() }) {
                Toggle("Month and world clocks", isOn: $enabled)
            }
            if !mayRead {
                AOMSettingRow("Calendar access", detail: "Without it the month shows no event dots") {
                    Button("Allow Calendar Access…") { Task { _ = await PaletteSchedule.shared.requestAccess(); look() } }
                }
            }
            ForEach(zones, id: \.self) { zone in
                AOMSettingRow(PanelCalendar.city(zone), detail: zone) {
                    AOMIconButton("minus.circle", label: "Remove \(PanelCalendar.city(zone))") { zones.removeAll { $0 == zone }; PanelCalendar.clocks = zones }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("World clocks").aomText(AOMFont.body, AOMColor.text)
                    Text(zones.count < PanelCalendar.maximumClocks ? "Up to three cities" : "Three cities fit in the panel. Remove one to add another.")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                }
                Spacer(minLength: AOMSpace.x2)
                if zones.count < PanelCalendar.maximumClocks {
                    Menu("Add a City") {
                        ForEach(Self.suggestions.filter { !zones.contains($0) }, id: \.self) { zone in
                            Button(PanelCalendar.city(zone)) { add(zone) }
                        }
                        Divider()
                        ForEach(Self.regions, id: \.name) { region in
                            Menu(region.name) {
                                ForEach(region.zones.filter { !zones.contains($0) }, id: \.self) { zone in
                                    Button(PanelCalendar.place(zone)) { add(zone) }
                                }
                            }
                        }
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.rowPadding)
            .frame(minHeight: AOMSize.rowDetail)
            .overlay(alignment: .top) { AOMRowDivider() }
        }
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }
}
