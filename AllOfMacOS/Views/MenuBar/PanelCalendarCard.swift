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

    /// The days (start of day) that hold any part of an event.
    static func busyDays(_ busy: [PaletteFreeSlots.Busy], calendar: Calendar = .current) -> Set<Date> {
        var days = Set<Date>()
        for item in busy {
            var day = calendar.startOfDay(for: item.start)
            let last = item.end > item.start ? item.end.addingTimeInterval(-1) : item.start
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
    let onOpenSchedule: () -> Void

    private var calendar: Calendar { .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(AOMFont.callout.weight(.semibold))
                Spacer()
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).accessibilityLabel("Previous month")
                Button("Today") { month = Date(); load() }.buttonStyle(.borderless).font(AOMFont.caption)
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).accessibilityLabel("Next month")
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
            clocks
        }
        .padding(AOMSpace.x3)
        .aomPanelTile()
        .onAppear(perform: load)
    }

    @ViewBuilder private func dayCell(_ day: Date?) -> some View {
        if let day {
            let isToday = calendar.isDateInToday(day)
            let hasEvents = busy.contains(calendar.startOfDay(for: day))
            Button(action: onOpenSchedule) {
                VStack(spacing: 1) {
                    Text("\(calendar.component(.day, from: day))")
                        .aomText(AOMFont.callout.monospacedDigit().weight(isToday ? .bold : .regular), isToday ? Color.white : AOMColor.text)
                        .frame(width: AOMSpace.x6, height: AOMSpace.x6)
                        .background(isToday ? AnyShapeStyle(AOMTint.red.tile) : AnyShapeStyle(.clear), in: Circle())
                    Circle().fill(hasEvents ? Color.accentColor : Color.clear).frame(width: 4, height: 4)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(day, format: .dateTime.month(.wide).day()) + Text(hasEvents ? ", has events" : ""))
        } else {
            Color.clear.frame(height: AOMSpace.x6 + AOMSpace.x1)
        }
    }

    @ViewBuilder private var clocks: some View {
        let zones = PanelCalendar.clocks
        if !zones.isEmpty {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                HStack(spacing: 10) {
                    ForEach(zones, id: \.self) { identifier in
                        if let zone = TimeZone(identifier: identifier) {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(PanelCalendar.city(identifier)).font(AOMFont.caption).foregroundStyle(AOMCraftColor.inkSecondary).lineLimit(1)
                                Text(Self.time(context.date, zone)).font(AOMFont.badge.monospacedDigit().weight(.semibold))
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
        let day = Calendar.current.dateComponents(in: zone, from: date).day != Calendar.current.dateComponents(in: local, from: date).day
        let offset = offsetText(seconds: zone.secondsFromGMT(for: date) - local.secondsFromGMT(for: date))
        return formatter.string(from: date) + (offset.isEmpty ? "" : " " + offset) + (day ? " ·" : "")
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
        load()
    }

    private func load() {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return }
        let shown = month
        Task { @MainActor in
            guard PaletteSchedule.shared.access == .granted,
                  let items = await PaletteSchedule.shared.busyTimes(from: interval.start, to: interval.end) else { busy = []; return }
            guard calendar.isDate(shown, equalTo: month, toGranularity: .month) else { return }
            busy = PanelCalendar.busyDays(items)
        }
    }
}

/// Settings › General: the card's switch and up to three cities.
struct PanelCalendarSettingsView: View {
    @AppStorage(PanelCalendar.enabledKey) private var enabled = false
    @State private var zones = PanelCalendar.clocks
    @State private var adding = ""
    @State private var mayRead = PaletteSchedule.shared.access == .granted

    private static let suggestions = ["America/Los_Angeles", "America/New_York", "Europe/London", "Europe/Paris",
                                      "Asia/Seoul", "Asia/Tokyo", "Asia/Shanghai", "Asia/Singapore", "Australia/Sydney", "UTC"]
    private static let others = TimeZone.knownTimeZoneIdentifiers.filter { !suggestions.contains($0) }

    private func look() { mayRead = PaletteSchedule.shared.access == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Month and world clocks in the menu bar panel", isOn: $enabled)
            if !mayRead {
                Button("Allow Calendar Access…") { Task { _ = await PaletteSchedule.shared.requestAccess(); look() } }
                Text("Without it the month shows no event dots.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            ForEach(zones, id: \.self) { zone in
                HStack {
                    Text(PanelCalendar.city(zone))
                    Text(zone).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    Spacer()
                    Button("Remove") { zones.removeAll { $0 == zone }; PanelCalendar.clocks = zones }
                }
            }
            if zones.count < PanelCalendar.maximumClocks {
                AOMPopUp("Add a city", selection: $adding) {
                    Text("Choose…").tag("")
                    ForEach(Self.suggestions.filter { !zones.contains($0) }, id: \.self) { Text(PanelCalendar.city($0)).tag($0) }
                    Divider()
                    ForEach(Self.others.filter { !zones.contains($0) }, id: \.self) {
                        Text($0).tag($0)
                    }
                }
                .onChange(of: adding) { _, value in
                    guard !value.isEmpty else { return }
                    zones.append(value)
                    PanelCalendar.clocks = zones
                    adding = ""
                }
            }
        }
        .padding()
        .onAppear(perform: look)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }
}
