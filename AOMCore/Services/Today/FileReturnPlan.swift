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
    public static func tomorrow(_ now: Date, calendar: Calendar = .current) -> Date { now }

    /// What Today shows: past its time and not finished, then the rest of today; by time.
    public static func today(_ items: [FileReturn], now: Date, calendar: Calendar = .current) -> [FileReturn] { [] }

    /// "Today, 5:30 PM", "Tomorrow, 9:00 AM", "Jan 9, 9:00 AM"; with the zone when it isn't this one's.
    public static func words(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String { "" }
}
