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

    public static func words(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "Today"
        } else if calendar.isDate(date, inSameDayAs: tomorrow(now, calendar: calendar)) {
            day = "Tomorrow"
        } else {
            f.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd")
            day = f.string(from: date)
        }
        f.setLocalizedDateFormatFromTemplate(calendar.timeZone.identifier == TimeZone.current.identifier ? "jm" : "jmz")
        return day + ", " + f.string(from: date)
    }
}
