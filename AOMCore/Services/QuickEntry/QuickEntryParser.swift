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
        func take(_ pattern: String) -> [String]? {
            guard let regex = AOMRegexCache.regex(pattern, options: [.caseInsensitive]) else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, range: range), let whole = Range(match.range, in: text) else { return nil }
            var groups: [String] = []
            for index in 1..<max(1, match.numberOfRanges) {
                let r = match.range(at: index)
                groups.append(r.location == NSNotFound ? "" : (Range(r, in: text).map { String(text[$0]) } ?? ""))
            }
            text.replaceSubrange(whole, with: " ")
            return groups
        }

        var monthDay: (month: Int, day: Int)?
        var dayOffset: Int?
        /// `weeks` ahead: 1 for "다음 주", 2 for "다다음 주", 0 for the next one there is.
        var weekday: (value: Int, weeks: Int)?
        var hour: Int?
        var minute = 0
        var meridiem: Meridiem?
        var koreanHour = false
        /// 7.27: "밤 12시" and "자정" are midnight, at the end of the day.
        var midnightWord = false
        var tonight = false

        if let g = take(#"(\d{1,2})\s*월\s*(\d{1,2})\s*일(?:에|날)?"#) {
            monthDay = (Int(g[0]) ?? 0, Int(g[1]) ?? 0)
        } else if let g = take(#"(?<![\d/.])(\d{1,2})/(\d{1,2})(?![\d/.])"#) {
            monthDay = (Int(g[0]) ?? 0, Int(g[1]) ?? 0)
        }
        if monthDay == nil {
            // 9.3.1: "내일모레" is one word for the day after tomorrow; it was read as tomorrow.
            if let g = take(#"(내일\s*모레|오늘|내일|모레|글피)(?:은|에)?(?=\s|$|[가-힣])"#) {
                dayOffset = g[0].hasSuffix("모레") ? 2 : ["오늘": 0, "내일": 1, "글피": 3][g[0]]
            } else if let g = take(#"\b(today|tonight|tomorrow)\b"#) {
                dayOffset = g[0].lowercased() == "tomorrow" ? 1 : 0
                if g[0].lowercased() == "tonight" { tonight = true; meridiem = .pm; midnightWord = true; hour = 20 }
            }
        }
        if monthDay == nil, dayOffset == nil {
            let korean = ["일": 1, "월": 2, "화": 3, "수": 4, "목": 5, "금": 6, "토": 7]
            if let g = take(#"(다다음\s*주|다음\s*주|담주|이번\s*주)?\s*(월|화|수|목|금|토|일)(?:요일|욜)(?:에|날)?"#) {
                weekday = (korean[g[1]] ?? 2, g[0].hasPrefix("다다") ? 2 : (g[0].hasPrefix("다") || g[0].hasPrefix("담") ? 1 : 0))
            } else if let g = take(#"\b(?:on\s+)?(next\s+)?(sunday|monday|tuesday|wednesday|thursday|friday|saturday)\b"#) {
                let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
                weekday = ((names.firstIndex(of: g[1].lowercased()) ?? 1) + 1, g[0].isEmpty ? 0 : 1)
            }
        }

        // 7.61 (line audit W18): a whole word, so "밤하늘" or "아침밥" stays in the title.
        if let g = take(#"(?<![가-힣])(오전|오후|아침|저녁|밤|새벽|낮)(?=에?(?:\s|$|\d))"#) {
            meridiem = ["오전", "아침", "새벽"].contains(g[0]) ? .am : .pm
            if g[0] == "낮" { meridiem = .pm }
            midnightWord = g[0] == "밤"
        }
        if take(#"자정"#) != nil { hour = 12; meridiem = .pm; midnightWord = true }
        // 9.3.1: "3시간 공부" is three hours, not three o'clock (nor are a season
        // or a series), and in "3시 반납" the 반 belongs to the title.
        if let g = take(#"(\d{1,2})\s*시(?!간|즌|리즈)(?:\s*(\d{1,2})\s*분|(반|\s+반(?=(?:에|부터|까지|쯤|경)?(?:\s|$))))?(?:에|부터|까지)?"#) {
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

        // 9.3.1: "tonight" alone is 8 PM and "tonight 21:00" is on the 24-hour
        // clock; the check for "3 pm" below refused both.
        if tonight, let h = hour, h > 12 { meridiem = nil }

        // A time of day on its own ("저녁 장보기") is not a date or a time.
        guard monthDay != nil || dayOffset != nil || weekday != nil || hour != nil else { return nil }
        if let h = hour, !(0...23).contains(h) || !(0...59).contains(minute) { return nil }
        // 7.27: "오전 15시" or "3 pm" past 12 is not a time ("오후" only
        // takes 1–12); it used to pass as 15:00.
        if let h = hour, meridiem != nil, !(0...12).contains(h) { return nil }

        // The title is what is left, without connecting words.
        let filler: Set<String> = ["에", "에서", "at", "on", "for", "-", "–", ",", "·"]
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init).filter { !filler.contains($0.lowercased()) }
        let title = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.-–·"))
        guard title.contains(where: \.isLetter) else { return nil }

        // The day.
        let today = calendar.startOfDay(for: now)
        var day: Date
        if let monthDay {
            guard (1...12).contains(monthDay.month), (1...31).contains(monthDay.day) else { return nil }
            var parts = calendar.dateComponents([.year], from: now)
            parts.month = monthDay.month; parts.day = monthDay.day
            guard let thisYear = calendar.date(from: parts), let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
            // 7.27: a day the month doesn't have ("2월 31일") was rolled into
            // the next month by Calendar; it is not a date.
            func exists(_ date: Date) -> Bool {
                let read = calendar.dateComponents([.month, .day], from: date)
                return read.month == monthDay.month && read.day == monthDay.day
            }
            if thisYear < yesterday {
                var next = parts
                next.year = (parts.year ?? 0) + 1
                guard let nextYear = calendar.date(from: next), exists(nextYear) else { return nil }
                day = nextYear
            } else {
                guard exists(thisYear) else { return nil }
                day = thisYear
            }
        } else if let weekday {
            let current = calendar.component(.weekday, from: today)
            if weekday.weeks > 0 {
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

        guard var resolved = hour else {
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
        if monthDay == nil, weekday == nil, dayOffset == nil, date <= now {
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            date = next
        }
        return QuickEntrySentence(title: title, date: date, hasTime: true)
    }

    /// "Tomorrow 3:00 PM", "Fri 28 Nov" — the preview line.
    public static func describe(_ sentence: QuickEntrySentence, now: Date = Date(), calendar: Calendar = .current) -> String {
        let dayText: String
        if calendar.isDate(sentence.date, inSameDayAs: now) { dayText = "Today" }
        else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(sentence.date, inSameDayAs: tomorrow) { dayText = "Tomorrow" }
        else { dayText = sentence.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
        return sentence.hasTime ? "\(dayText) \(sentence.date.formatted(date: .omitted, time: .shortened))" : "\(dayText) · all day"
    }
}
