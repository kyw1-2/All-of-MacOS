import Foundation

public struct TriggerTimeWindow: Codable, Hashable {
    public var weekdays: [Int] = Array(1...7)
    public var startMinute = 0
    public var endMinute = 1439
    public var firstDate: Date?
    public var lastDate: Date?

    /// Inclusive local date bounds and minute bounds. An overnight interval
    /// (22:00–06:00) belongs to its starting weekday, including the next morning.
    public func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard (0...1439).contains(startMinute), (0...1439).contains(endMinute) else { return false }
        if let firstDate, date < calendar.startOfDay(for: firstDate) { return false }
        if let lastDate, date >= (calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDate)) ?? .distantPast) { return false }
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        var weekday = parts.weekday ?? 0
        if startMinute <= endMinute { return weekdays.contains(weekday) && (startMinute...endMinute).contains(minute) }
        if minute <= endMinute { weekday = weekday == 1 ? 7 : weekday - 1 }
        return weekdays.contains(weekday) && (minute >= startMinute || minute <= endMinute)
    }

    public init(weekdays: [Int] = Array(1...7), startMinute: Int = 0, endMinute: Int = 1439, firstDate: Date? = nil,
                lastDate: Date? = nil) {
        self.weekdays = weekdays; self.startMinute = startMinute; self.endMinute = endMinute; self.firstDate = firstDate
        self.lastDate = lastDate
    }
}
