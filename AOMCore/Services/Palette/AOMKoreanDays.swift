import Foundation

/// Days as they are named in Korean: "모레", "다음 주 금요일", "어린이날",
/// "추석". The system's date reader knows none of them on an English Mac.
public enum AOMKoreanDays {
    private static let weekdays: [Character: Int] = ["월": 0, "화": 1, "수": 2, "목": 3, "금": 4, "토": 5, "일": 6]
    private static let relative: [String: Int] = ["그제": -2, "그저께": -2, "어제": -1, "오늘": 0, "내일": 1, "모레": 2, "글피": 3]
    /// Longest first: "다다음주" starts with "다".
    private static let weeks: [(name: String, offset: Int)] = [("다다음주", 2), ("지지난주", -2), ("다음주", 1), ("담주", 1), ("지난주", -1), ("저번주", -1),
                                                               ("이번주", 0), ("금주", 0)]
    private static let fixed: [String: (month: Int, day: Int)] = [
        "새해": (1, 1), "신정": (1, 1), "발렌타인데이": (2, 14), "밸런타인데이": (2, 14), "삼일절": (3, 1), "3.1절": (3, 1), "화이트데이": (3, 14),
        "식목일": (4, 5), "근로자의날": (5, 1), "노동절": (5, 1), "어린이날": (5, 5), "어버이날": (5, 8), "스승의날": (5, 15), "현충일": (6, 6),
        "제헌절": (7, 17), "광복절": (8, 15), "개천절": (10, 3), "한글날": (10, 9), "할로윈": (10, 31), "핼러윈": (10, 31),
        "크리스마스이브": (12, 24), "크리스마스": (12, 25), "성탄절": (12, 25),
    ]
    /// The lunar holidays by the Korean calendar, which is a day off the
    /// Chinese one in 2028 and 2030. 2026 to 2028 as the Korea Astronomy and
    /// Space Science Institute publishes them; none is guessed after 2035.
    private static let lunar: [String: [String]] = [
        "설날": ["2025-01-29", "2026-02-17", "2027-02-07", "2028-01-27", "2029-02-13", "2030-02-03", "2031-01-23", "2032-02-11",
               "2033-01-31", "2034-02-19", "2035-02-08"],
        "부처님오신날": ["2025-05-05", "2026-05-24", "2027-05-13", "2028-05-02", "2029-05-20", "2030-05-09", "2031-05-28", "2032-05-16",
                   "2033-05-06", "2034-05-25", "2035-05-15"],
        "추석": ["2025-10-06", "2026-09-25", "2027-09-15", "2028-10-03", "2029-09-22", "2030-09-12", "2031-10-01", "2032-09-19",
               "2033-09-08", "2034-09-27", "2035-09-16"],
    ]
    private static let otherNames = ["설": "설날", "구정": "설날", "한가위": "추석", "석가탄신일": "부처님오신날", "초파일": "부처님오신날"]

    /// The day `text` names, or nil. A holiday is the next one, today
    /// included; with `past` the last one. A bare weekday is the coming one,
    /// and with a week ("다음 주 금요일") weeks begin on Monday.
    public static func day(_ text: String, today: Date, calendar: Calendar, past: Bool = false) -> Date? {
        let name = text.filter { !$0.isWhitespace }
        guard (1...12).contains(name.count) else { return nil }
        func shifted(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: today)) }
        if let days = relative[name] { return shifted(days) }
        if let day = weekday(name, today: today, calendar: calendar, past: past) { return shifted(day) }
        if let (month, day) = fixed[name] {
            let year = calendar.component(.year, from: today)
            for step in 0...1 {
                guard let date = calendar.date(from: DateComponents(year: past ? year - step : year + step, month: month, day: day)) else { return nil }
                if past ? date <= today : date >= calendar.startOfDay(for: today) { return date }
            }
            return nil
        }
        let dates = (lunar[otherNames[name] ?? name] ?? []).compactMap { iso -> Date? in
            let parts = iso.split(separator: "-").compactMap { Int($0) }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
        return past ? dates.last { $0 <= today } : dates.first { $0 >= calendar.startOfDay(for: today) }
    }

    /// Days from today to "금요일" or "다음주금요일".
    private static func weekday(_ name: String, today: Date, calendar: Calendar, past: Bool) -> Int? {
        let week = weeks.first { name.hasPrefix($0.name) }
        let word = name.dropFirst(week?.name.count ?? 0)
        guard let first = word.first, let wanted = weekdays[first], word == "\(first)요일" || (week != nil && word.count == 1) else { return nil }
        let now = (calendar.component(.weekday, from: today) + 5) % 7
        if let week { return wanted - now + 7 * week.offset }
        let ahead = (wanted - now + 7) % 7
        return past && ahead > 0 ? ahead - 7 : ahead
    }
}
