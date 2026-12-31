import Foundation

/// 9.8 (Remind Me About This File): one file to come back to, and when.
/// Kept on this Mac only.
public struct FileReturn: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    /// Goes up with every change of the time: a notification of an older one is ignored.
    public var version: Int
    /// The file's name when it was last found.
    public var name: String
    public var bookmark: Data
    /// A fixed moment, also after the time zone changes.
    public var due: Date
    /// Where "tomorrow at 9" was meant.
    public var timeZone: String
    /// False: macOS doesn't tell it, Today shows it.
    public var notifies: Bool
    public var created: Date

    public init(id: UUID = UUID(), version: Int = 1, name: String, bookmark: Data = Data(), due: Date,
                timeZone: String = TimeZone.current.identifier, notifies: Bool = true, created: Date = Date()) {
        self.id = id
        self.version = version
        self.name = name
        self.bookmark = bookmark
        self.due = due
        self.timeZone = timeZone
        self.notifies = notifies
        self.created = created
    }
}

public enum FileReturnPlan {
    /// "In 30 Minutes".
    public static func soon(_ now: Date) -> Date { now.addingTimeInterval(30 * 60) }

    /// "Tomorrow at 9:00" by the calendar and time zone of now.
    public static func tomorrow(_ now: Date, calendar: Calendar = .current) -> Date {
        let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            ?? now.addingTimeInterval(86400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next) ?? next
    }

    public static func today(_ items: [FileReturn], now: Date, calendar: Calendar = .current) -> [FileReturn] {
        items.filter { $0.due <= now || calendar.isDate($0.due, inSameDayAs: now) }
            .sorted { ($0.due, $0.created, $0.id.uuidString) < ($1.due, $1.created, $1.id.uuidString) }
    }

    // The launcher asks once per row. Only formats are cached, never dates
    // or file names. In particular, the same row can become "Today" at midnight.
    private struct Format: Hashable {
        let calendar: Calendar
        let locale: Locale
        let pattern: String
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var formats: [Format: DateFormatter] = [:]
    private static let changes = NotificationCenter.default.addObserver(
        forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil
    ) { _ in
        lock.lock()
        formats.removeAll()
        lock.unlock()
    }

    private static func formatter(_ pattern: String, _ calendar: Calendar, _ locale: Locale) -> DateFormatter {
        _ = changes
        let key = Format(calendar: calendar, locale: locale, pattern: pattern)
        lock.lock()
        defer { lock.unlock() }
        if let existing = formats[key] { return existing }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(pattern)
        if formats.count >= 16 { formats.removeAll(keepingCapacity: true) }
        formats[key] = f
        return f
    }

    public static func words(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "Today"
        } else if calendar.isDate(date, inSameDayAs: tomorrow(now, calendar: calendar)) {
            day = "Tomorrow"
        } else {
            let pattern = calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd"
            day = formatter(pattern, calendar, locale).string(from: date)
        }
        // 9.16: the app's one clock. This still said "7:51 PM" (9.15).
        let zone = calendar.timeZone
        let place = zone.identifier == TimeZone.current.identifier ? "" : " " + (zone.abbreviation(for: date) ?? zone.identifier)
        return day + ", " + AOMDayRibbon.clock(of: date, calendar: calendar) + place
    }
}
