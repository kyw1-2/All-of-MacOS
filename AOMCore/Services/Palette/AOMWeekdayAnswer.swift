import Foundation

public enum AOMWeekdayAnswer {
    public static let maximumWeekdays = 100_000
    public static func offset(from: Date, by: Int, calendar: Calendar = .current) -> Date? { nil }
    public static func count(from: Date, until: Date, calendar: Calendar = .current) -> Int? { nil }
    public static func answer(_ query: String, now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = .current) -> AOMWorldAnswer? { nil }
}
