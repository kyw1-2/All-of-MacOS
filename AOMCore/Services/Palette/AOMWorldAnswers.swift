import Foundation

/// 8.7 (from 8.5, Raycast's calculator: time zones, dates and currencies): answers a
/// launcher search shows above the results, like a sum. Closed grammars
/// only; anything else returns nil and the search stays a search.
public struct AOMWorldAnswer: Equatable, Sendable {
    /// The answer, shown large and copied: "3:42 PM", "9 days", "₩145,230".
    public let title: String
    /// The question as read, with context: "Tokyo · Wed, Dec 16".
    public let subtitle: String
    /// What Copy puts on the clipboard (plain digits for money).
    public let copy: String
    public let kind: Kind

    public enum Kind: String, Sendable { case time = "Time Zone", date = "Date", currency = "Currency" }
}

// MARK: Time zones

public enum AOMWorldClock {
    /// Korean and short names the time zone database doesn't spell.
    static let names: [String: String] = [
        "서울": "Asia/Seoul", "한국": "Asia/Seoul", "도쿄": "Asia/Tokyo", "일본": "Asia/Tokyo", "오사카": "Asia/Tokyo",
        "뉴욕": "America/New_York", "nyc": "America/New_York", "워싱턴": "America/New_York", "보스턴": "America/New_York",
        "la": "America/Los_Angeles", "엘에이": "America/Los_Angeles", "로스앤젤레스": "America/Los_Angeles",
        "sf": "America/Los_Angeles", "샌프란시스코": "America/Los_Angeles", "실리콘밸리": "America/Los_Angeles",
        "시애틀": "America/Los_Angeles", "시카고": "America/Chicago", "토론토": "America/Toronto", "밴쿠버": "America/Vancouver",
        "런던": "Europe/London", "영국": "Europe/London", "파리": "Europe/Paris", "프랑스": "Europe/Paris",
        "베를린": "Europe/Berlin", "독일": "Europe/Berlin", "로마": "Europe/Rome", "마드리드": "Europe/Madrid",
        "암스테르담": "Europe/Amsterdam", "모스크바": "Europe/Moscow", "이스탄불": "Europe/Istanbul", "두바이": "Asia/Dubai",
        "베이징": "Asia/Shanghai", "상하이": "Asia/Shanghai", "중국": "Asia/Shanghai", "홍콩": "Asia/Hong_Kong",
        "타이베이": "Asia/Taipei", "대만": "Asia/Taipei", "싱가포르": "Asia/Singapore", "방콕": "Asia/Bangkok",
        "하노이": "Asia/Ho_Chi_Minh", "호치민": "Asia/Ho_Chi_Minh", "베트남": "Asia/Ho_Chi_Minh", "자카르타": "Asia/Jakarta",
        "마닐라": "Asia/Manila", "인도": "Asia/Kolkata", "뭄바이": "Asia/Kolkata", "델리": "Asia/Kolkata",
        "시드니": "Australia/Sydney", "호주": "Australia/Sydney", "멜버른": "Australia/Melbourne",
        "오클랜드": "Pacific/Auckland", "하와이": "Pacific/Honolulu", "호놀룰루": "Pacific/Honolulu",
    ]

    /// A place or zone: "tokyo", "new york", "도쿄", "pst", "utc+9" is not read.
    public static func zone(named raw: String) -> TimeZone? {
        let key = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard key.count >= 2, key.count <= 32 else { return nil }
        if let id = names[key] { return TimeZone(identifier: id) }
        if key.count <= 4, key.allSatisfy(\.isLetter), let zone = TimeZone(abbreviation: key.uppercased()) { return zone }
        return cities[key.replacingOccurrences(of: " ", with: "_")].flatMap(TimeZone.init(identifier:))
    }

    /// "seoul" → "Asia/Seoul", made once (9.2, re-review 06-20): each letter
    /// typed lowercased all 440 identifiers, up to three times.
    private static let cities: [String: String] = {
        var cities: [String: String] = [:]
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            let parts = identifier.lowercased().split(separator: "/")
            for start in parts.indices.dropFirst() {
                let city = parts[start...].joined(separator: "/")
                if cities[city] == nil { cities[city] = identifier }
            }
        }
        return cities
    }()

    /// "3pm", "3:30 pm", "15:00", "오후 3시", "3시 반" → hour and minute.
    static func clock(_ raw: String) -> (hour: Int, minute: Int)? {
        var text = raw.lowercased().replacingOccurrences(of: " ", with: "")
        var offset = 0
        for (word, add) in [("오전", 0), ("오후", 12), ("am", 0), ("pm", 12)] where text.hasPrefix(word) || text.hasSuffix(word) {
            text = text.hasPrefix(word) ? String(text.dropFirst(word.count)) : String(text.dropLast(word.count))
            offset = add == 12 ? 12 : -1
            break
        }
        var minute = 0
        if text.hasSuffix("반") { guard text.hasSuffix("시반") else { return nil }; minute = 30; text.removeLast() }
        if text.hasSuffix("분"), let at = text.firstIndex(of: "시") {
            let digits = text[text.index(after: at)..<text.index(before: text.endIndex)]
            guard digits.allSatisfy(\.isNumber), let value = Int(digits) else { return nil }
            minute = value
            text = String(text[..<text.index(after: at)])
        }
        if text.hasSuffix("시") { text.removeLast() }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              var hour = Int(parts[0]) else { return nil }
        if parts.count == 2 { guard parts[1].count == 2, let value = Int(parts[1]) else { return nil }; minute = value }
        else if offset == 0, minute == 0, !raw.contains("시") { return nil }   // a bare number is not a time
        guard offset == 0 || (offset == -1 ? 0...12 : 1...12).contains(hour) else { return nil }   // "오전 0시" is midnight
        if offset == 12, hour < 12 { hour += 12 } else if offset == -1, hour == 12 { hour = 0 }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return (hour, minute)
    }

    /// "time in tokyo", "tokyo time", "도쿄 시간", "3pm pst in seoul",
    /// "9am in london", "seoul 3pm to new york", "뉴욕 오후 3시 서울".
    public static func answer(_ text: String, now: Date = Date(), here: TimeZone = .current,
                              locale: Locale = .aomClock) -> AOMWorldAnswer? {
        let query = plain(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased())
        guard query.count <= 64 else { return nil }
        for prefix in ["time in ", "what time is it in ", "current time in "] where query.hasPrefix(prefix) {
            return zone(named: String(query.dropFirst(prefix.count))).map { current(in: $0, now: now, here: here, locale: locale) }
        }
        for suffix in [" time", " 시간", " 시각", " 몇시", " 지금 몇시"] where query.hasSuffix(suffix) {
            if let zone = zone(named: String(query.dropLast(suffix.count))) { return current(in: zone, now: now, here: here, locale: locale) }
        }
        // A time somewhere, shown in another zone.
        let pieces: [String]
        if let range = query.range(of: " in ") ?? query.range(of: " to ") ?? query.range(of: " → ") {
            pieces = [String(query[..<range.lowerBound]), String(query[range.upperBound...])]
        } else {
            // "뉴욕 오후 3시 서울": a place, a time, a place.
            let words = query.split(separator: " ").map(String.init)
            guard words.count >= 3, let last = words.last, zone(named: last) != nil else { return nil }
            pieces = [words.dropLast().joined(separator: " "), last]
        }
        guard let target = zone(named: pieces[1]) else { return nil }
        let words = pieces[0].split(separator: " ").map(String.init)
        var source = here
        var time: (hour: Int, minute: Int)?
        // The place comes before or after the time, in one word or more
        // ("new york 3pm": 9.3.1, only "seoul 3pm" was read).
        for split in words.indices.dropFirst() {
            let left = words[..<split].joined(separator: " "), right = words[split...].joined(separator: " ")
            if let found = zone(named: right), let read = clock(left) { source = found; time = read; break }
            if let found = zone(named: left), let read = clock(right) { source = found; time = read; break }
        }
        if time == nil { time = clock(pieces[0]) }
        guard let time else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = source
        guard let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: now),
              calendar.isDate(date, inSameDayAs: now), calendar.component(.hour, from: date) == time.hour,
              calendar.component(.minute, from: date) == time.minute else { return nil }
        let shown = format(date, in: target, locale: locale, withDay: true)
        let asked = format(date, in: source, locale: locale, withDay: false)
        return AOMWorldAnswer(title: shown.time, subtitle: "\(asked.time) \(place(source)) → \(place(target)) · \(shown.day)",
                              copy: shown.time, kind: .time)
    }

    /// "뉴욕은 지금 몇 시야?" is "뉴욕 시간", and "뉴욕 오후 3시는 한국시간으로
    /// 몇 시" is "뉴욕 오후 3시 한국": the places and the time without their
    /// particles. Text with no Korean stays as it is.
    static func plain(_ query: String) -> String {
        guard AOMKoreanQuestion.isKorean(query) else { return query }
        var text = AOMKoreanQuestion.unmarked(query)
        var asks = false
        if let found = text.firstMatch(of: #/ ?몇 ?시(?:야|지|죠|니|냐|예요|에요|인가요?|일까)?$/#) {
            text.removeSubrange(found.range)
            asks = true
        }
        let words = text.split(separator: " ").map(String.init).filter { !["지금", "현재", "시간", "시각", "시간으로", "시각으로"].contains($0) || !asks }
            .map { word -> String in
                if zone(named: word) != nil { return word }
                for ending in ["시간으로", "시각으로", "시간은", "시간", "시각", "에서는", "에서", "으로", "에는", "은", "는", "이", "가", "의", "에", "로"]
                    where word.hasSuffix(ending) {
                    let name = String(word.dropLast(ending.count))
                    if zone(named: name) != nil || (ending.count == 1 && clock(name) != nil) { return name }
                }
                return word
            }
        let plain = words.joined(separator: " ")
        return asks && zone(named: plain) != nil ? plain + " 시간" : plain
    }

    static func current(in zone: TimeZone, now: Date, here: TimeZone, locale: Locale) -> AOMWorldAnswer {
        let shown = format(now, in: zone, locale: locale, withDay: true)
        let hours = Double(zone.secondsFromGMT(for: now) - here.secondsFromGMT(for: now)) / 3600
        let difference = hours == 0 ? "same as here"
            : (hours > 0 ? "+" : "−") + abs(hours).formatted(.number.precision(.fractionLength(0...1))) + "h from here"
        return AOMWorldAnswer(title: shown.time, subtitle: "\(place(zone)) · \(shown.day) · \(difference)", copy: shown.time, kind: .time)
    }

    static func place(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone.identifier
    }

    static func format(_ date: Date, in zone: TimeZone, locale: Locale, withDay: Bool) -> (time: String, day: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var day = Date.FormatStyle(locale: locale).weekday(.abbreviated).month(.abbreviated).day()
        day.timeZone = zone
        return (AOMDayRibbon.clock(of: date, calendar: calendar), date.formatted(day))
    }
}

// MARK: Dates

public enum AOMDateMath {
    private static let dates = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    /// "days until 12/25", "크리스마스까지", "d-day 2027-01-01", "100일 후",
    /// "in 3 weeks", "today + 30 days", "오늘부터 100일", "두 달 뒤",
    /// "5월 5일은 무슨 요일", "1월 1일부터 3월 1일까지".
    public static func answer(_ text: String, now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = .current) -> AOMWorldAnswer? {
        var query = AOMKoreanQuestion.unmarked(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased())
        guard query.count <= 48 else { return nil }
        let today = calendar.startOfDay(for: now)
        var weekday = false
        if let asked = query.firstMatch(of: #/(?:은|는|이)? ?(?:무슨|어떤) ?요일(?:이야|이지|이죠|이에요|인가요?|일까)?$/#) {
            query.removeSubrange(asked.range)
            weekday = true
        }
        if let range = days(between: query, today: today, calendar: calendar, locale: locale) { return range }
        var full = Date.FormatStyle(date: .complete, time: .omitted, locale: locale)
        full.timeZone = calendar.timeZone
        full.calendar = calendar
        if let found = offset(query), let date = calendar.date(byAdding: found.1, value: found.0, to: today) {
            let (count, unit) = found
            let unitName = unit == .day ? "day" : unit == .weekOfYear ? "week" : unit == .month ? "month" : "year"
            return AOMWorldAnswer(title: date.formatted(full),
                                  subtitle: "\(abs(count)) \(unitName)\(abs(count) == 1 ? "" : "s") \(count < 0 ? "before" : "from") today",
                                  copy: isoDay(date, calendar: calendar), kind: .date)
        }
        // 9.16: "다음 주 금요일", "모레", "추석": the day itself, counted from
        // today. "오늘" alone looks for the Today page.
        if weekday || query != "오늘", let date = weekday ? day(query, today: today, calendar: calendar)
            : AOMKoreanDays.day(query, today: today, calendar: calendar) {
            let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
            let distance = days == 0 ? "Today" : "\(abs(days)) day\(abs(days) == 1 ? "" : "s") \(days < 0 ? "ago" : "from today")"
            return AOMWorldAnswer(title: date.formatted(full),
                                  subtitle: distance, copy: isoDay(date, calendar: calendar), kind: .date)
        }
        var target: String?
        // 9.3.1: "since 12/20" is the last one, not the next.
        var past = false
        for prefix in ["days until ", "days till ", "until ", "d-day ", "디데이 ", "days since ", "since "] where query.hasPrefix(prefix) {
            target = String(query.dropFirst(prefix.count))
            past = prefix.hasSuffix("since ")
        }
        if target == nil, let named = AOMKoreanQuestion.countedDay(query) { (target, past) = named }
        guard let target, let date = day(target, today: today, calendar: calendar, past: past) else { return nil }
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale).weekday(.abbreviated)
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        let title = days == 0 ? "Today" : "\(abs(days)) day\(abs(days) == 1 ? "" : "s")\(days < 0 ? " ago" : "")"
        let dday = days == 0 ? "D-Day" : days > 0 ? "D-\(days)" : "D+\(-days)"
        return AOMWorldAnswer(title: title, subtitle: "\(date.formatted(style)) · \(dday)", copy: String(abs(days)), kind: .date)
    }

    /// 8.18 (spec U04): the day a "d-day 2027-01-01" or "크리스마스까지"
    /// question counts to, and the words that named it, so the launcher can
    /// pin it beside AOM's icon. nil for offsets ("100일 후") and past days.
    public static func pinnableDay(_ text: String, now: Date = Date(),
                                   calendar: Calendar = .current) -> (name: String, day: Date)? {
        let query = AOMKoreanQuestion.unmarked(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased())
        guard query.count <= 48, offset(query) == nil else { return nil }
        let today = calendar.startOfDay(for: now)
        var target: String?
        for prefix in ["days until ", "days till ", "until ", "d-day ", "디데이 "] where query.hasPrefix(prefix) {
            target = String(query.dropFirst(prefix.count))
        }
        if target == nil, let named = AOMKoreanQuestion.countedDay(query), !named.past { target = named.day }
        guard let target, let date = day(target, today: today, calendar: calendar) else { return nil }
        let day = calendar.startOfDay(for: date)
        guard day >= today else { return nil }
        // A date typed as digits names nothing; a word ("christmas") is its own name.
        let name = target.contains(where: \.isLetter) ? target.prefix(1).uppercased() + target.dropFirst() : ""
        return (name, day)
    }

    /// "1월 1일부터 3월 1일까지": the days from one to the other.
    private static func days(between query: String, today: Date, calendar: Calendar, locale: Locale) -> AOMWorldAnswer? {
        guard let asked = query.wholeMatch(of: #/(.+?)(?:부터|에서) ?(.+?)까지(?: ?(?:는|은))?(?: ?(?:며칠|몇 ?일)(?:이야|이지|이에요|인가요?)?)?/#),
              let first = day(String(asked.1), today: today, calendar: calendar),
              let last = day(String(asked.2), today: AOMKoreanDays.relativeToToday(String(asked.2)) ? today : first, calendar: calendar) else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: calendar.startOfDay(for: last)).day ?? 0
        guard days > 0 else { return nil }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale).weekday(.abbreviated)
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        return AOMWorldAnswer(title: "\(days) day\(days == 1 ? "" : "s")",
                              subtitle: "\(first.formatted(style)) → \(last.formatted(style)) · \(days + 1) with both days",
                              copy: String(days), kind: .date)
    }

    static func isoDay(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "100일 후", "in 3 weeks", "today + 30 days", "2 months from now" → a count and unit.
    static func offset(_ query: String) -> (Int, Calendar.Component)? {
        var text = query
        var sign = 1
        for prefix in ["today + ", "today+", "오늘 + ", "오늘+", "오늘부터 ", "in "] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)); break
        }
        for prefix in ["today - ", "today-", "오늘 - ", "오늘-"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)); sign = -1; break
        }
        let explicit = text != query
        for suffix in [" from now", " later", " ago", " 후", "후", " 뒤", "뒤", " 전", "전"] where text.hasSuffix(suffix) {
            if suffix.contains("ago") || suffix.contains("전") { sign = -1 }
            text = String(text.dropLast(suffix.count)); break
        }
        guard explicit || text != query.trimmingCharacters(in: .whitespaces) else { return nil }
        if let named = AOMKoreanQuestion.length(text) { return (sign * named.0, named.1) }
        let digits = text.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 5, let count = Int(digits) else { return nil }
        let unit = text.dropFirst(digits.count).trimmingCharacters(in: .whitespaces)
        switch unit {
        case "d", "day", "days", "일": return (sign * count, .day)
        case "w", "week", "weeks", "주", "주일": return (sign * count, .weekOfYear)
        case "month", "months", "개월", "달": return (sign * count, .month)
        case "y", "year", "years", "년": return (sign * count, .year)
        default: return nil
        }
    }

    /// "12/25", "12.25", "2027-01-01", "12월 25일", "dec 25", "christmas", "새해".
    /// Without a year it is the next such day, or with `past` the last one.
    static func day(_ raw: String, today: Date, calendar: Calendar, past: Bool = false) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let year = calendar.component(.year, from: today)
        /// nil for a day there is none of. 9.3.1: "until 13/45", and half of
        /// "until 2027-01-01" while it was typed, were answered with a day
        /// years away, as `Calendar` carries what is too much over.
        func dated(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            guard (1...12).contains(month), (1...31).contains(day),
                  let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: date) == day else { return nil }
            return date
        }
        func nearest(_ month: Int, _ day: Int) -> Date? {
            // February 29 can be eight years off.
            for step in 0...8 {
                guard let date = dated(past ? year - step : year + step, month, day),
                      past ? date <= today : date >= today else { continue }
                return date
            }
            return nil
        }
        /// Month first, unless only the second number can be the month ("25/12").
        func monthAndDay(_ first: Int, _ second: Int) -> (month: Int, day: Int) {
            first > 12 && second <= 12 ? (second, first) : (first, second)
        }
        switch text {
        case "christmas": return nearest(12, 25)
        case "new year", "new year's day": return nearest(1, 1)
        default: break
        }
        if let date = AOMKoreanDays.day(text, today: today, calendar: calendar, past: past) { return date }
        let numbers = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if text.contains("월") {
            guard let match = text.wholeMatch(of: #/(?:(\d{4})년 *)?(\d{1,2}) *월 *(\d{1,2}) *일?/#),
                  let month = Int(match.2), let number = Int(match.3) else { return nil }
            if let year = match.1.flatMap({ Int($0) }) { return dated(year, month, number) }
            return nearest(month, number)
        }
        if text.allSatisfy({ $0.isNumber || "/.-년월일 ".contains($0) }) {
            switch numbers.count {
            case 2:
                let (month, day) = monthAndDay(numbers[0], numbers[1])
                return nearest(month, day)
            case 3 where numbers[0] > 31: return dated(numbers[0], numbers[1], numbers[2])
            case 3 where numbers[2] > 31:
                let (month, day) = monthAndDay(numbers[0], numbers[1])
                return dated(numbers[2], month, day)
            default: return nil
            }
        }
        guard let match = dates?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.range.length == (text as NSString).length, let date = match.date else { return nil }
        return onTheAskedSide(date, of: today, hasYear: numbers.contains { $0 > 31 }, hasDay: !numbers.isEmpty,
                              past: past, calendar: calendar)
    }

    /// Pure: "jan 5" names no year, and the system's reading of it may be the
    /// one on the other side of today.
    static func onTheAskedSide(_ date: Date, of today: Date, hasYear: Bool, hasDay: Bool, past: Bool, calendar: Calendar) -> Date {
        guard hasDay, !hasYear else { return date }
        let day = calendar.startOfDay(for: date)
        if past, day > today { return calendar.date(byAdding: .year, value: -1, to: date) ?? date }
        if !past, day < today { return calendar.date(byAdding: .year, value: 1, to: date) ?? date }
        return date
    }
}

// MARK: Currencies

public enum AOMCurrency {
    public struct Request: Equatable, Sendable {
        public let amount: Double
        public let from: String
        public let to: String?
    }

    static let words: [String: String] = [
        "$": "USD", "dollar": "USD", "dollars": "USD", "달러": "USD", "불": "USD", "₩": "KRW", "원": "KRW", "won": "KRW",
        "원화": "KRW", "¥": "JPY", "엔": "JPY", "yen": "JPY", "엔화": "JPY", "€": "EUR", "euro": "EUR", "euros": "EUR",
        "유로": "EUR", "£": "GBP", "pound": "GBP", "pounds": "GBP", "파운드": "GBP", "위안": "CNY", "yuan": "CNY",
        "rmb": "CNY", "위안화": "CNY", "한국돈": "KRW", "우리돈": "KRW", "미국돈": "USD", "일본돈": "JPY", "중국돈": "CNY", "홍콩달러": "HKD", "대만달러": "TWD", "바트": "THB", "동": "VND", "루피": "INR",
    ]
    static let multipliers: [String: Double] = ["k": 1e3, "천": 1e3, "만": 1e4, "백만": 1e6, "m": 1e6, "억": 1e8]

    /// "100 usd", "$100 in krw", "100달러", "10만원 to usd", "50 eur → jpy",
    /// "100달러 원화로". `known`: the codes rates exist for; any other three
    /// letters are not money.
    public static func parse(_ text: String, known: Set<String>) -> Request? {
        var query = AOMKoreanQuestion.unmarked(text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "))
        guard query.count <= 40, !known.isEmpty else { return nil }
        if AOMKoreanQuestion.isKorean(query) {
            // "100달러 얼마야", "100달러는 한국 돈으로 얼마", "1만 엔은 몇 원이야".
            query = query.replacing(#/ 돈/#, with: "돈")
                .replacing(#/(?:은|는|이|가)? ?얼마(?:야|지|죠|예요|에요|인가요?|일까)?$/#, with: "")
                .replacing(#/(?:은|는|이|가|을|를)? 몇 ?/#, with: " ")
                .replacing(#/(원|엔|달러|유로|위안|돈)(?:이야|야|이지|이에요|예요|인가요?)$/#, with: { String($0.1) })
        }
        func request(_ left: String, _ target: String?) -> Request? {
            guard let found = money(left, known: known), found.1 != target else { return nil }
            return Request(amount: found.0, from: found.1, to: target)
        }
        for separator in [" in ", " to ", " → ", " -> ", " = "] {
            guard let range = query.range(of: separator, options: .backwards),
                  let target = code(String(query[range.upperBound...]), known: known) else { continue }
            return request(String(query[..<range.lowerBound]), target)
        }
        if let last = query.last, "은는을를".contains(last), let found = request(String(query.dropLast()), nil) { return found }
        if let space = query.lastIndex(of: " ") {
            var tail = String(query[query.index(after: space)...])
            if code(tail, known: known) == nil {
                for particle in ["으로", "로"] where tail.hasSuffix(particle) { tail.removeLast(particle.count); break }
            }
            if let target = code(tail, known: known), let found = request(String(query[..<space]).replacing(#/(?:은|는|을|를)$/#, with: ""), target) { return found }
        }
        return request(query, nil)
    }

    /// Pure. 9.6.2: the number with a point for its decimals and nothing between
    /// its thousands. Every comma was dropped, and 12,50 € counted as 1,250 €.
    /// Nil for one that can't be read ("12,34,5").
    static func plainNumber(_ text: String) -> String? {
        let isPart: (Character) -> Bool = { $0.isNumber || $0 == "." || $0 == "," }
        guard let start = text.firstIndex(where: isPart) else { return text }
        let end = text[start...].firstIndex { !isPart($0) } ?? text.endIndex
        let number = String(text[start..<end])
        guard number.contains(",") else { return text }
        func groups(_ part: Substring, _ separator: Character) -> String? {
            let parts = part.split(separator: separator, omittingEmptySubsequences: false)
            guard parts.count > 1 else { return String(part) }
            guard let first = parts.first, (1...3).contains(first.count), parts.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            return parts.joined()
        }
        var plain: String?
        if let comma = number.lastIndex(of: ","), let point = number.lastIndex(of: ".") {
            // The last of the two is the decimal one.
            let (mark, other): (String.Index, Character) = comma > point ? (comma, ".") : (point, ",")
            let decimals = number[number.index(after: mark)...]
            if let whole = groups(number[..<mark], other), whole.allSatisfy(\.isNumber), decimals.allSatisfy(\.isNumber) { plain = whole + "." + decimals }
        } else if let whole = groups(number[...], ",") {
            plain = whole
        } else if number.filter({ $0 == "," }).count == 1 {
            plain = number.replacingOccurrences(of: ",", with: ".")
        }
        return plain.map { text[..<start] + $0 + text[end...] }
    }

    /// "$100", "usd 100", "100usd", "100 달러", "10만원", "3k eur" → amount and code.
    static func money(_ raw: String, known: Set<String>) -> (Double, String)? {
        guard let text = plainNumber(raw.replacingOccurrences(of: " ", with: "")) else { return nil }
        let isDigit: (Character) -> Bool = { $0.isNumber || $0 == "." }
        guard let first = text.first else { return nil }
        if !isDigit(first) {
            let word = text.prefix(while: { !isDigit($0) })
            guard let amount = Double(text.dropFirst(word.count)), amount.isFinite, let from = code(String(word), known: known)
            else { return nil }
            return (amount, from)
        }
        // "3만5천원", "1억2000만원": the steps the calculator reads.
        if let end = text.lastIndex(where: { isDigit($0) || "십백천만억조".contains($0) }), "십백천만억조".contains(where: text[...end].contains),
           let from = code(String(text[text.index(after: end)...]), known: known), let tokens = try? AOMCalcLexer.tokens(String(text[...end]), localeDecimal: "."),
           tokens.count == 2, case .number(let amount) = tokens[0].kind {
            return (amount, from)
        }
        let number = text.prefix(while: isDigit)
        guard var amount = Double(number), amount.isFinite else { return nil }
        var rest = String(text.dropFirst(number.count))
        // "10만원", "3k usd": a multiplier rides on the number.
        for (word, factor) in multipliers.sorted(by: { $0.key.count > $1.key.count }) where rest.hasPrefix(word) {
            let after = String(rest.dropFirst(word.count))
            if code(after, known: known) != nil { amount *= factor; rest = after; break }
        }
        return code(rest, known: known).map { (amount, $0) }
    }

    static func code(_ raw: String, known: Set<String>) -> String? {
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if let code = words[text] { return known.contains(code) ? code : nil }
        let upper = text.uppercased()
        return upper.count == 3 && upper.allSatisfy(\.isLetter) && known.contains(upper) ? upper : nil
    }

    /// `rates`: units per euro (the ECB's reference rates), EUR included.
    public static func convert(_ request: Request, to code: String, rates: [String: Double]) -> Double? {
        guard let from = rates[request.from], let to = rates[code], from.isFinite, from > 0, to.isFinite, to > 0 else { return nil }
        let result = request.amount / from * to
        return result.isFinite ? result : nil
    }

    /// The ECB's daily reference rates (eurofxref-daily.xml): code → rate, EUR = 1.
    public static func rates(fromECB data: Data) -> [String: Double] {
        guard let xml = String(data: data, encoding: .utf8) else { return [:] }
        var rates: [String: Double] = ["EUR": 1]
        for part in xml.components(separatedBy: "currency='").dropFirst() {
            let code = String(part.prefix(3))
            guard let start = part.range(of: "rate='"), let end = part[start.upperBound...].firstIndex(of: "'"),
                  let rate = Double(part[start.upperBound..<end]), rate > 0, code.allSatisfy(\.isLetter) else { continue }
            rates[code] = rate
        }
        return rates.count > 1 ? rates : [:]
    }

    public static func answer(_ request: Request, home: String, rates: [String: Double], date: String?,
                              locale: Locale = .current) -> AOMWorldAnswer? {
        // 9.3.1: in a region whose money the ECB has no rate for (Vietnam,
        // Taiwan) the launcher said "Getting Exchange Rates…" for good.
        let home = rates[home] == nil ? "USD" : home
        let target = request.to ?? (request.from == home ? (home == "USD" ? "EUR" : "USD") : home)
        guard let value = convert(request, to: target, rates: rates) else { return nil }
        let digits = target == "KRW" || target == "JPY" ? 0 : 2
        let title = value.formatted(.currency(code: target).precision(.fractionLength(digits)).locale(locale))
        let asked = request.amount.formatted(.currency(code: request.from).precision(.fractionLength(0...2)).locale(locale))
        let copy = value.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
        return AOMWorldAnswer(title: title, subtitle: "\(asked) → \(target) · ECB rate\(date.map { " of \($0)" } ?? "")",
                              copy: copy, kind: .currency)
    }
}
