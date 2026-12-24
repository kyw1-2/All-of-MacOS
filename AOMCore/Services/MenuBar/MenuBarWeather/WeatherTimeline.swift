import Foundation

/// 9.0: a day's forecast as Today's bar reads it — one hour per column on this
/// Mac's clock — and what to say about it in a few words. Pure.
public enum WeatherTimeline {
    /// The hours of `day` (0…24) by this Mac's clock. The forecast's times are
    /// the city's, so a city in another zone lands on the hour it is here.
    public static func hours(_ rows: [WeatherHour], zone: TimeZone, day: Date, calendar: Calendar = .current) -> [Int: WeatherHour] {
        let start = calendar.startOfDay(for: day)
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        var clock = Calendar(identifier: .gregorian)
        clock.timeZone = zone
        var found: [Int: WeatherHour] = [:]
        for row in rows {
            guard let date = date(row.time, calendar: clock) else { continue }
            // 9.3.1: the hour the clock shows. Hours since midnight are one off
            // from the moment a clock is put forward or back.
            guard date >= start, date < next.addingTimeInterval(3600) else { continue }
            let hour = date < next ? calendar.component(.hour, from: date) : 24
            if found[hour] == nil { found[hour] = row }
        }
        return found
    }

    /// "2026-12-22T14:15" as an hour of its own day: 14.25.
    public static func hour(of time: String?) -> Double? {
        guard let parts = time.flatMap(components), let hour = parts.hour, let minute = parts.minute else { return nil }
        return Double(hour) + Double(minute) / 60
    }

    private static func date(_ time: String, calendar: Calendar) -> Date? {
        components(time).flatMap { calendar.date(from: $0) }
    }

    /// Read by hand: a formatter for sixty rows on every reading is waste.
    private static func components(_ time: String) -> DateComponents? {
        let numbers = time.split { !$0.isNumber }.compactMap { Int($0) }
        guard numbers.count >= 5 else { return nil }
        return DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4])
    }

    /// What falls: nil when nothing does.
    public static func falling(_ code: Int) -> String? {
        switch code {
        case 51...67, 80...82: return "Rain"
        case 71...77, 85, 86: return "Snow"
        case 95...99: return "Storm"
        default: return nil
        }
    }

    /// The one thing about the rest of the day worth knowing: "Rain at 14:00",
    /// "Snow until 16:00", "Rain all day", "Dry today"; nil without a forecast.
    /// 9.3.1: at 23:00 it said "all day" too, whatever the day had been.
    public static func outlook(_ hours: [Int: WeatherHour], now: Double, code: Int) -> String? {
        let ahead = hours.filter { Double($0.key) > now && $0.key <= 24 }.sorted { $0.key < $1.key }
        guard !ahead.isEmpty else { return nil }
        func clock(_ hour: Int) -> String { String(format: "%02d:00", hour % 24) }
        if let word = falling(code) {
            guard let dry = ahead.first(where: { falling($0.value.code) == nil }) else {
                return word + (now >= 18 ? " all evening" : " all day")
            }
            return word + " until " + clock(dry.key)
        }
        if let wet = ahead.first(where: { falling($0.value.code) != nil }), let word = falling(wet.value.code) {
            return word + " at " + clock(wet.key)
        }
        return now >= 18 ? "Dry tonight" : "Dry today"
    }

    /// How much of the sky is covered, 0…1, for the colour behind Today.
    public static func cover(_ code: Int) -> Double {
        switch code {
        case 0: return 0
        case 1: return 0.12
        case 2: return 0.35
        case 3: return 0.8
        case 71...77, 85, 86: return 0.7
        case 45, 48, 51...67, 80...82: return 0.9
        case 95...99: return 1
        default: return 0
        }
    }
}
