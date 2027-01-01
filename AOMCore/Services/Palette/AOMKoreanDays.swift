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

    private static let months: [(name: String, offset: Int)] = [("다다음달", 2), ("다음달", 1), ("담달", 1), ("지난달", -1), ("저번달", -1), ("이번달", 0), ("이달", 0)]

    /// "월말", "다음 달 말일", "이번 달 25일", "연말".
    private static func inMonth(_ name: String, today: Date, calendar: Calendar) -> Date? {
        let year = calendar.component(.year, from: today)
        if ["연말", "올해말", "올해말일"].contains(name) { return calendar.date(from: DateComponents(year: year, month: 12, day: 31)) }
        let month = months.first { name.hasPrefix($0.name) }
        let word = month.map { String(name.dropFirst($0.name.count)) } ?? name
        guard let first = calendar.dateInterval(of: .month, for: today)?.start,
              let start = calendar.date(byAdding: .month, value: month?.offset ?? 0, to: first),
              let length = calendar.range(of: .day, in: .month, for: start)?.count else { return nil }
        let day: Int?
        if word == "말일" || word == (month == nil ? "월말" : "말") {
            day = length
        } else {
            day = month != nil && word.hasSuffix("일") ? Int(word.dropLast()) : nil
        }
        guard let day, (1...length).contains(day) else { return nil }
        return calendar.date(byAdding: .day, value: day - 1, to: start)
    }

    /// The day `text` names, or nil. A holiday is the next one, today
    /// included; with `past` the last one. A bare weekday is the coming one,
    /// and with a week ("다음 주 금요일") weeks begin on Monday.
    public static func day(_ text: String, today: Date, calendar: Calendar, past: Bool = false) -> Date? {
        let name = text.filter { !$0.isWhitespace }
        guard (1...12).contains(name.count) else { return nil }
        func shifted(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: today)) }
        if let days = relative[name] { return shifted(days) }
        if let day = weekday(name, today: today, calendar: calendar, past: past) { return shifted(day) }
        if let date = inMonth(name, today: today, calendar: calendar) { return date }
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

    static func relativeToToday(_ text: String) -> Bool {
        let name = text.filter { !$0.isWhitespace }
        return relative[name] != nil || weeks.contains { name.hasPrefix($0.name) }
            || months.contains { name.hasPrefix($0.name) } || ["월말", "말일", "연말", "올해말", "올해말일"].contains(name)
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

/// The words around a question asked in Korean, which the launcher's answers
/// (time, dates, money) read the same way.
enum AOMKoreanQuestion {
    static func isKorean(_ text: String) -> Bool { text.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }

    /// Without the marks at its end: "뉴욕 몇 시?".
    static func unmarked(_ text: String) -> String {
        var text = Substring(text)
        while let last = text.last, "?!. ".contains(last) { text.removeLast() }
        return String(text)
    }

    /// The day counted to ("크리스마스까지 며칠 남았어", "추석 며칠 남았지")
    /// or from ("3월 1일부터 며칠 지났어").
    static func countedDay(_ query: String) -> (day: String, past: Bool)? {
        let count = #/^(.+?)(까지|부터)(?:는|은)?(?: ?(?:며칠|몇 ?일))?(?: ?(?:이나 )?(?:남았|남음|남은|지났|지남|됐|되었)[가-힣 ]{0,5})?$/#
        if let asked = query.wholeMatch(of: count) { return (String(asked.1), asked.2 == "부터") }
        let left = #/^(.+?)(?:은|는|이|가)? (?:며칠|몇 ?일)(?:이나)? ?(남|지)(?:았|음|은|났|남)[가-힣]{0,3}$/#
        return query.wholeMatch(of: left).map { (String($0.1), $0.2 == "지") }
    }

    private static let days = ["하루": 1, "이틀": 2, "사흘": 3, "나흘": 4, "닷새": 5, "엿새": 6, "이레": 7, "여드레": 8, "아흐레": 9, "열흘": 10, "보름": 15]
    private static let counts = ["한": 1, "두": 2, "세": 3, "석": 3, "네": 4, "넉": 4, "다섯": 5, "여섯": 6, "일곱": 7, "여덟": 8, "아홉": 9, "열": 10]

    /// "이틀", "일주일", "두 달", "반년", "한 해".
    static func length(_ text: String) -> (Int, Calendar.Component)? {
        let name = text.filter { $0 != " " }
        if let days = days[name] { return (days, .day) }
        if name == "일주일" { return (1, .weekOfYear) }
        if name == "반년" { return (6, .month) }
        for (unit, component) in [("주", Calendar.Component.weekOfYear), ("달", .month), ("해", .year)] where name.hasSuffix(unit) {
            return counts[String(name.dropLast())].map { ($0, component) }
        }
        return nil
    }
}
