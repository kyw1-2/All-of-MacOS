import Foundation

// 7.23 (DeepSeek design reference 2026-11-25 §2.1–2.2, Things Quick Entry and
// Fantastical's add popover): one sentence — "내일 3시 회의", "meeting
// friday 4pm" — becomes a title and a time. Pure and clock-free (the caller
// passes `now` and the calendar), so every rule is unit-tested. A sentence
// that doesn't parse is not an error: the launcher keeps searching and
// Quick Entry saves the text as it is.

/// What a sentence names: a title and when.
public struct QuickEntrySentence: Equatable {
    public var title: String
    public var date: Date
    /// False for a day without a time ("내일 장보기"): an all-day event, a
    /// reminder due that day.
    public var hasTime: Bool
    public var duration: TimeInterval = 3_600
}

public enum QuickEntryParser {
    private enum Meridiem { case am, pm }

    /// Longest accepted sentence; longer text is a note, not an event.
    public static let maximumLength = 200

    public static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> QuickEntrySentence? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3, trimmed.count <= maximumLength, !trimmed.contains("\n") else { return nil }
        var text = " " + trimmed + " "

        /// Removes the first match of `pattern` and returns its groups ("" for
        /// a group that took no part).
        func take(_ pattern: String, beforeEnd: Bool = false) -> [String]? {
            guard let regex = AOMRegexCache.regex(pattern, options: [.caseInsensitive]) else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: range), let whole = Range(match.range, in: text) else { return nil }
            if beforeEnd {
                // Only after a time: "내일부터 오후 3시" and "회의 - 오전 3시" say when it starts.
                var prefix = text[..<whole.lowerBound].trimmingCharacters(in: .whitespaces)
                let marks = prefix.hasSuffix("부터") ? 2 : prefix.last.map { "-–~".contains($0) } == true ? 1 : 0
                prefix = prefix.dropLast(marks).trimmingCharacters(in: .whitespaces)
                if marks > 0, prefix.range(of: #"(?:\d|\d\s*[시분]|시\s*반|정오|자정)$"#, options: .regularExpression) != nil { return nil }
            }
            var groups: [String] = []
            for index in 1..<max(1, match.numberOfRanges) {
                let r = match.range(at: index)
                groups.append(r.location == NSNotFound ? "" : (Range(r, in: text).map { String(text[$0]) } ?? ""))
            }
            text.replaceSubrange(whole, with: " ")
            return groups
        }

        // "30분 뒤 전화", "2시간 반 뒤에 회의", "call mom in 20 minutes".
        var wait: Int?
        if let g = take(#"(?<![가-힣\d.−-])(?:(\d{1,2})\s*시간(?:\s*(\d{1,2})\s*분|\s*(반))?|(\d{1,3})\s*분)\s*(?:뒤|후)에?(?=\s)"#) {
            wait = (Int(g[0]) ?? 0) * 60 + (g[2].isEmpty ? Int(g[1]) ?? 0 : 30) + (Int(g[3]) ?? 0)
        } else if let g = take(#"\bin\s+(\d{1,3})\s*(?:(m|mins?|minutes?)|h|hrs?|hours?)(?=\s)"#) {
            wait = (Int(g[0]) ?? 0) * (g[1].isEmpty ? 60 : 1)
        }
        /// "내일 하루 종일 워크숍": no time is meant.
        let wholeDay = take(#"(?<![가-힣])(?:하루\s*종일|종일)(?=\s)"#) != nil
        // "3시부터 2시간 회의", "3시 회의 90분 동안": how long it is.
        var lasting: TimeInterval?
        if let g = take(#"(?<=부터)\s*(?:(\d{1,2})\s*시간(?:\s*(\d{1,2})\s*분|\s*(반)(?=\s))?|(\d{1,3})\s*분)(?:\s*동안|간)?(?=\s)"#)
            ?? take(#"(?<![가-힣\d.−-])(?:(\d{1,2})\s*시간(?:\s*(\d{1,2})\s*분|\s*(반))?|(\d{1,3})\s*분)\s*동안(?=\s)"#) {
            let minutes = (Int(g[0]) ?? 0) * 60 + (g[2].isEmpty ? Int(g[1]) ?? 0 : 30) + (Int(g[3]) ?? 0)
            if minutes > 0 { lasting = TimeInterval(minutes * 60) }
        }

        var year: Int?
        var monthDay: (month: Int, day: Int)?
        var dayOffset: Int?
        /// `weeks` ahead: 1 for "다음 주", 2 for "다다음 주", 0 for the next one there is.
        var weekday: (value: Int, weeks: Int)?
        var thisWeek = false
        var hour: Int?
        var minute = 0
        var meridiem: Meridiem?
        var koreanHour = false
        /// 7.27: "밤 12시" and "자정" are midnight, at the end of the day.
        var midnightWord = false
        var tonight = false
        /// 9.16: "3시~5시", "3시부터 5시까지", "14:00-15:30": the end as it was said.
        var end: (hour: Int, minute: Int, meridiem: Meridiem?)?
        var endOn24HourClock = false
        var dayOfMonth: Int?
        var monthOffset: Int?
        /// "다음 달 5일", "이번 달 말일", "월말까지": no day is the last one.
        var inMonth: (ahead: Int, day: Int?)?

        if let g = take(#"(?<![\d−-])(?:(\d+)\s*년\s*)?(\d+)\s*월\s*(\d+)\s*일(?:에|날)?"#) {
            if !g[0].isEmpty {
                // "27년 3월 5일" is 2027.
                guard g[0].count == 4 || g[0].count == 2, let stated = Int(g[0]), stated > 0 else { return nil }
                year = g[0].count == 2 ? 2000 + stated : stated
            }
            monthDay = (Int(g[1]) ?? 0, Int(g[2]) ?? 0)
        } else if let g = take(#"(?<![\d/.])(\d{1,2})/(\d{1,2})(?![\d/.])"#) {
            monthDay = (Int(g[0]) ?? 0, Int(g[1]) ?? 0)
        }
        if monthDay == nil, let g = take(#"(?<![가-힣])(?:(이번|다음|다다음)\s*달|이달|담달)\s*(?:(\d{1,2})\s*일|말일?)(?:에|까지|날)?(?=\s|\()"#) {
            inMonth = (["다음": 1, "다다음": 2][g[0]] ?? (trimmed.contains("담달") ? 1 : 0), Int(g[1]))
        } else if monthDay == nil, take(#"(?<![가-힣])(?:월말(?:에|까지)|말일(?:에|까지)?)(?=\s)"#) != nil {
            inMonth = (0, nil)
        }
        if monthDay == nil, inMonth == nil {
            // 9.3.1: "내일모레" is one word for the day after tomorrow; it was read as tomorrow.
            if let g = take(#"(내일\s*모레|오늘|내일|모레|글피)(?:은|에|부터|까지)?(?=\s|$|[가-힣])"#) {
                dayOffset = g[0].hasSuffix("모레") ? 2 : ["오늘": 0, "내일": 1, "글피": 3][g[0]]
            } else if let g = take(#"\b(today|tonight|tomorrow)\b"#) {
                dayOffset = g[0].lowercased() == "tomorrow" ? 1 : 0
                if g[0].lowercased() == "tonight" { tonight = true; meridiem = .pm; midnightWord = true; hour = 20 }
            } else if let g = take(#"(?<![가-힣\d−-])(?:(\d{1,3})\s*(일|주일|주|달|개월)|(이틀|사흘|나흘|일주일|열흘|보름|한\s*달|두\s*달))\s*(?:뒤|후)(?:에)?(?=\s)"#) {
                // 9.16: "2주 뒤 점검", "사흘 뒤에 반납".
                let count = Int(g[0]) ?? 0
                switch g[1] {
                case "일": dayOffset = count
                case "주", "주일": dayOffset = 7 * count
                case "달", "개월": monthOffset = count
                default:
                    let word = g[2].filter { !$0.isWhitespace }
                    dayOffset = ["이틀": 2, "사흘": 3, "나흘": 4, "일주일": 7, "열흘": 10, "보름": 15][word]
                    if dayOffset == nil { monthOffset = word == "두달" ? 2 : 1 }
                }
            } else if let g = take(#"(?<![가-힣\d/.−-])(?<!박\s)(\d{1,2})\s*일(?:에|날)?(?=\s|\()(?!\s*(?:동안|간|연속|차|치|뒤|후|전|정도|만에)(?:\s|에))"#) {
                // 9.16: "25일 치과": the next 25th.
                dayOfMonth = Int(g[0])
            }
        }
        // "1월 15일(금)", "25일 금요일": the date is said twice.
        if monthDay != nil || dayOfMonth != nil || inMonth != nil {
            _ = take(#"\((?:월|화|수|목|금|토|일)(?:요일)?\)|(?<=\s)(?:월|화|수|목|금|토|일)요일(?:에)?(?=\s)"#)
        }
        if monthDay == nil, dayOffset == nil, monthOffset == nil, dayOfMonth == nil, inMonth == nil {
            let korean = ["일": 1, "월": 2, "화": 3, "수": 4, "목": 5, "금": 6, "토": 7]
            if let g = take(#"(다다음\s*주|다음\s*주|담주|이번\s*주)?\s*(월|화|수|목|금|토|일)(?:요일|욜)(?:에|날)?"#) {
                thisWeek = g[0].hasPrefix("이번")
                weekday = (korean[g[1]] ?? 2, g[0].hasPrefix("다다") ? 2 : (g[0].hasPrefix("다") || g[0].hasPrefix("담") ? 1 : 0))
            } else if let g = take(#"\b(?:on\s+)?(next\s+)?(sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b"#) {
                let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                weekday = ((names.firstIndex(of: g[1].lowercased()) ?? 1) + 1, g[0].isEmpty ? 0 : 1)
            }
        }

        // 7.61 (line audit W18): a whole word, so "밤하늘" or "아침밥" stays in the title.
        if let g = take(#"(?<![가-힣])(오전|오후|아침|저녁|밤|새벽|낮)(?=에?(?:\s|$|\d))"#, beforeEnd: true) {
            meridiem = ["오전", "아침", "새벽"].contains(g[0]) ? .am : .pm
            if g[0] == "낮" { meridiem = .pm }
            midnightWord = g[0] == "밤"
        }
        if take(#"자정"#) != nil { hour = 12; meridiem = .pm; midnightWord = true }
        if let g = take(#"(?<![\d:/.])(\d{1,2})\s*[-–~]\s*(\d{1,2})\s*(am|pm)(?=\s)"#) {
            // "3-5pm": both are afternoon unless only the end can be ("11-1pm").
            let last: Meridiem = g[2].lowercased() == "am" ? .am : .pm
            let from = Int(g[0]) ?? 0, to = Int(g[1]) ?? 0
            hour = from
            meridiem = from % 12 < to % 12 ? last : (last == .pm ? .am : .pm)
            end = (to, 0, last)
        }
        // 9.3.1: "3시간 공부" is three hours, not three o'clock (nor are a season
        // or a series), and in "3시 반납" the 반 belongs to the title.
        if end != nil {
            // Read above.
        } else if let g = take(#"(?<![\d−-])(\d{1,2})\s*시(?!간|즌|리즈)(?:\s*(\d{1,2})\s*분|(반|\s+반(?=(?:에|부터|까지|쯤|경)?(?:\s|$))))?(?:에|부터|까지)?"#) {
            hour = Int(g[0]); minute = g[2].isEmpty ? (Int(g[1]) ?? 0) : 30; koreanHour = true
        } else if let g = take(#"(?<![\d:])(\d{1,2}):(\d{2})\s*(am|pm|a\.m\.|p\.m\.)?(?![\d:])"#) {
            hour = Int(g[0]); minute = Int(g[1]) ?? 0
            if !g[2].isEmpty { meridiem = g[2].lowercased().hasPrefix("a") ? .am : .pm }
        } else if let g = take(#"\b(?:at\s+)?(\d{1,2})\s*(am|pm|a\.m\.|p\.m\.)(?=\s|$)"#) {
            hour = Int(g[0]); meridiem = g[1].lowercased().hasPrefix("a") ? .am : .pm
        } else if take(#"\bnoon\b|정오"#) != nil {
            hour = 12; meridiem = .pm
        } else if let g = take(#"\bat\s+(\d{1,2})\b"#) {
            hour = Int(g[0]); koreanHour = true
        }

        if hour != nil, end == nil {
            func half(_ word: String) -> Meridiem? { word.isEmpty ? nil : ["오전", "아침", "새벽", "am"].contains(word.lowercased()) ? .am : .pm }
            if let g = take(#"(?:[-–~]\s*(오전|오후|아침|저녁|밤|새벽|낮)?\s*(\d{1,2})\s*시(?!간|즌|리즈)(?:\s*(\d{1,2})\s*분|\s*(반)(?=\s|까지))?(?:까지)?)(?=\s)"#)
                ?? take(#"(?:(오전|오후|아침|저녁|밤|새벽|낮)\s*)?(\d{1,2})\s*시(?:\s*(\d{1,2})\s*분|\s*(반))?\s*까지(?=\s)"#) {
                end = (Int(g[1]) ?? -1, g[3].isEmpty ? (Int(g[2]) ?? 0) : 30, g[0] == "밤" && g[1] == "12" ? .am : half(g[0]))
            } else if let g = take(#"(?:[-–~]|\bto\b|\buntil\b)\s*(\d{1,2}):(\d{2})\s*(am|pm)?(?=\s)"#) {
                end = (Int(g[0]) ?? -1, Int(g[1]) ?? 0, half(g[2]))
                endOn24HourClock = g[2].isEmpty && (g[0].hasPrefix("0") || (hour ?? 0) > 12 && meridiem == nil)
            }
        }

        // 9.3.1: "tonight" alone is 8 PM and "tonight 21:00" is on the 24-hour
        // clock; the check for "3 pm" below refused both.
        if tonight, let h = hour, h > 12 { meridiem = nil }

        // A time of day on its own ("저녁 장보기") is not a date or a time.
        guard monthDay != nil || dayOffset != nil || monthOffset != nil || dayOfMonth != nil || inMonth != nil || weekday != nil
                || hour != nil || wait != nil else { return nil }
        if let h = hour, !(0...23).contains(h) || !(0...59).contains(minute) { return nil }
        // 7.27: "오전 15시" or "3 pm" past 12 is not a time ("오후" only
        // takes 1–12); it used to pass as 15:00.
        if let h = hour, meridiem != nil, !(0...12).contains(h) { return nil }

        // The title is what is left, without connecting words.
        let filler: Set<String> = ["에", "에서", "at", "on", "for", "-", "–", ",", "·"]
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !filler.contains($0.lowercased()) }
        let title = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.-–·"))
        guard title.contains(where: \.isLetter) else { return nil }

        if let wait {
            guard wait > 0, let minute = calendar.dateInterval(of: .minute, for: now)?.start else { return nil }
            var sentence = QuickEntrySentence(title: title, date: minute.addingTimeInterval(TimeInterval(wait * 60)), hasTime: true)
            if let lasting { sentence.duration = lasting }
            return sentence
        }

        // The day.
        let today = calendar.startOfDay(for: now)
        var day: Date
        if let monthDay {
            guard (1...12).contains(monthDay.month), (1...31).contains(monthDay.day) else { return nil }
            var parts = calendar.dateComponents([.year], from: now)
            if let year { parts.year = year }
            parts.month = monthDay.month; parts.day = monthDay.day
            guard let thisYear = calendar.date(from: parts), let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
            // 7.27: a day the month doesn't have ("2월 31일") was rolled into
            // the next month by Calendar; it is not a date.
            func exists(_ date: Date) -> Bool {
                let read = calendar.dateComponents([.month, .day], from: date)
                return read.month == monthDay.month && read.day == monthDay.day
            }
            if year == nil, thisYear < yesterday {
                var next = parts
                next.year = (parts.year ?? 0) + 1
                guard let nextYear = calendar.date(from: next), exists(nextYear) else { return nil }
                day = nextYear
            } else {
                guard exists(thisYear) else { return nil }
                day = thisYear
            }
        } else if let dayOfMonth {
            // The next month that has it, this one until the day is over.
            var found: Date?
            for ahead in 0...2 where found == nil {
                guard let month = calendar.date(byAdding: .month, value: ahead, to: today) else { break }
                var parts = calendar.dateComponents([.year, .month], from: month)
                parts.day = dayOfMonth
                if (1...31).contains(dayOfMonth), let date = calendar.date(from: parts), calendar.component(.day, from: date) == dayOfMonth, date >= today {
                    found = date
                }
            }
            guard let found else { return nil }
            day = found
        } else if let inMonth {
            guard let first = calendar.dateInterval(of: .month, for: today)?.start,
                  let month = calendar.date(byAdding: .month, value: inMonth.ahead, to: first),
                  let length = calendar.range(of: .day, in: .month, for: month)?.count,
                  (1...length).contains(inMonth.day ?? length),
                  let found = calendar.date(byAdding: .day, value: (inMonth.day ?? length) - 1, to: month) else { return nil }
            day = found
        } else if let monthOffset {
            guard let found = calendar.date(byAdding: .month, value: monthOffset, to: today) else { return nil }
            day = found
        } else if let weekday {
            let current = calendar.component(.weekday, from: today)
            if thisWeek || weekday.weeks > 0 {
                // Monday-based weeks: "다음 주 수요일" on a Tuesday is eight days on.
                let sinceMonday = (current + 5) % 7
                guard let nextMonday = calendar.date(byAdding: .day, value: 7 * weekday.weeks - sinceMonday, to: today),
                      let found = calendar.date(byAdding: .day, value: (weekday.value + 5) % 7, to: nextMonday) else { return nil }
                day = found
            } else {
                var ahead = (weekday.value - current + 7) % 7
                if ahead == 0 { ahead = 7 }
                guard let found = calendar.date(byAdding: .day, value: ahead, to: today) else { return nil }
                day = found
            }
        } else {
            guard let found = calendar.date(byAdding: .day, value: dayOffset ?? 0, to: today) else { return nil }
            day = found
        }

        guard var resolved = hour, !wholeDay else {
            return QuickEntrySentence(title: title, date: day, hasTime: false)
        }
        switch meridiem {
        case .pm? where resolved == 12 && midnightWord:
            // Midnight ending this day: 0:00 of the next.
            resolved = 0
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        case .pm?: if resolved < 12 { resolved += 12 }
        case .am?: if resolved == 12 { resolved = 0 }
        case nil:
            // "3시 회의" is three in the afternoon: an unmarked 1–6 o'clock is PM.
            if koreanHour, (1...6).contains(resolved) { resolved += 12 }
        }
        guard var date = calendar.date(bySettingHour: resolved, minute: minute, second: 0, of: day) else { return nil }
        // Only a time, already past today: the next one.
        if monthDay == nil, weekday == nil, dayOffset == nil, monthOffset == nil, dayOfMonth == nil, inMonth == nil, date <= now {
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            date = next
        }
        var sentence = QuickEntrySentence(title: title, date: date, hasTime: true)
        if let lasting { sentence.duration = lasting }
        if let end {
            guard let endMinute = finishMinute(from: resolved * 60 + minute, to: end.hour, end.minute, end.meridiem, explicitClock: endOn24HourClock),
                  let finish = calendar.date(byAdding: .day, value: endMinute / 1440, to: date) else { return nil }
            let clock = endMinute % 1440
            guard let until = calendar.date(bySettingHour: clock / 60, minute: clock % 60, second: 0, of: finish),
                  calendar.component(.hour, from: until) == clock / 60, until > date else { return nil }
            sentence.duration = until.timeIntervalSince(date)
        }
        return sentence
    }

    /// From a start in minutes of the day to an end as it was said. Unmarked,
    /// the end is the first such time after the start: "9시~6시" ends at 18:00,
    /// "밤 11시~1시" the next day.
    private static func finishMinute(from start: Int, to hour: Int, _ minute: Int, _ meridiem: Meridiem?, explicitClock: Bool) -> Int? {
        guard (0...24).contains(hour), (0...59).contains(minute), hour != 24 || minute == 0,
              meridiem == nil || (meridiem == .am ? 0...12 : 1...12).contains(hour) else { return nil }
        let said: [Int]
        switch meridiem {
        case .am?: said = [hour % 12]
        case .pm?: said = [hour > 12 ? hour : hour % 12 + 12]
        case nil: said = !explicitClock && (1...12).contains(hour) ? [hour, hour + 12] : [hour]
        }
        let ends = (said + said.map { $0 + 24 }).map { $0 * 60 + minute }
        return ends.filter { $0 > start }.min()
    }

    /// "Tomorrow 15:00", "Fri 28 Nov" — the preview line.
    public static func describe(_ sentence: QuickEntrySentence, now: Date = Date(), calendar: Calendar = .current) -> String {
        let dayText: String
        if calendar.isDate(sentence.date, inSameDayAs: now) { dayText = "Today" }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(sentence.date, inSameDayAs: tomorrow) { dayText = "Tomorrow" }
        else { dayText = sentence.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        guard sentence.hasTime else { return "\(dayText) · all day" }
        // The end shows when it was said; an hour is what an event gets by itself.
        let end = sentence.duration == 3_600 ? "" : "–" + sentence.date.addingTimeInterval(sentence.duration).aomTime
        return "\(dayText) \(sentence.date.aomTime)\(end)"
    }
}
