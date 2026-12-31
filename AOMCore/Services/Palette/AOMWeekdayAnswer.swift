import Foundation

public enum AOMWeekdayAnswer {
    public static let maximumWeekdays = 100_000
    private static let note = "Weekends skipped, holidays not"

    // Calendar.weekday always starts at Sunday = 1, independent of firstWeekday.
    private static func mondayIndex(_ day: Date, _ calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: day) + 5) % 7
    }

    /// Start at zero. In the direction of travel, Mon…Fri (or Fri…Mon) are 0…4.
    /// Move a weekend origin back to the preceding workday in that numbering.
    public static func offset(from: Date, by: Int, calendar: Calendar = .current) -> Date? {
        guard (-maximumWeekdays...maximumWeekdays).contains(by), from.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let today = calendar.startOfDay(for: from)
        guard by != 0 else { return today }
        let index = mondayIndex(today, calendar)
        let position = by > 0 ? index : (11 - index) % 7
        let steps = abs(by)
        let weekends = (min(position, 4) + steps) / 5
        let days = steps + 2 * weekends - max(0, position - 4)
        return calendar.date(byAdding: .day, value: by > 0 ? days : -days, to: today)
    }

    /// Counts (from, until], never yesterday's deadline. Subtract two Monday-based
    /// cumulative counts, using calendar days rather than seconds across DST.
    public static func count(from: Date, until: Date, calendar: Calendar = .current) -> Int? {
        guard from.timeIntervalSinceReferenceDate.isFinite, until.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let today = calendar.startOfDay(for: from), end = calendar.startOfDay(for: until)
        guard let days = calendar.dateComponents([.day], from: today, to: end).day,
              (0...maximumWeekdays * 7 / 5 + 2).contains(days) else { return nil }
        let start = mondayIndex(today, calendar) + 1
        let finish = start + days
        let result = finish / 7 * 5 + min(finish % 7, 5) - min(start, 5)
        return result <= maximumWeekdays ? result : nil
    }

    public static func answer(_ query: String, now: Date = Date(), calendar: Calendar = .current,
                              locale: Locale = .current) -> AOMWorldAnswer? {
        guard query.utf8.prefix(193).count <= 192, now.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let text = query.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard text.count <= 64 else { return nil }
        let today = calendar.startOfDay(for: now)
        var style = Date.FormatStyle(date: .complete, time: .omitted, locale: locale)
        style.timeZone = calendar.timeZone
        style.calendar = calendar
        if let delta = distance(text), let date = offset(from: today, by: delta, calendar: calendar) {
            let direction = delta < 0 ? "ago" : "from today"
            return AOMWorldAnswer(title: date.formatted(style), subtitle: "\(words(abs(delta))) \(direction) · \(note)",
                                  copy: AOMDateMath.isoDay(date, calendar: calendar), kind: .date)
        }
        guard let target = deadline(text), let date = AOMDateMath.day(target, today: today, calendar: calendar),
              let days = count(from: today, until: date, calendar: calendar) else { return nil }
        return AOMWorldAnswer(title: words(days), subtitle: "Through \(date.formatted(style)) · \(note)",
                              copy: String(days), kind: .date)
    }

    private static func words(_ number: Int) -> String { "\(number) weekday" + (number == 1 ? "" : "s") }

    private static func distance(_ text: String) -> Int? {
        func amount(_ digits: Substring) -> Int? {
            guard digits.count <= 6, digits.allSatisfy(\.isNumber), let n = Int(digits), n <= maximumWeekdays else { return nil }
            return n
        }
        for unit in ["평일", "영업일"] where text.hasPrefix(unit) {
            let rest = text.dropFirst(unit.count).trimmingCharacters(in: .whitespaces)
            let digits = rest.prefix(while: \.isNumber)
            guard let n = amount(digits) else { return nil }
            switch rest.dropFirst(digits.count).trimmingCharacters(in: .whitespaces) {
            case "일 후", "일후", "일 뒤", "일뒤": return n
            case "일 전", "일전": return -n
            default: return nil
            }
        }
        // "5영업일 뒤", "3 평일 전".
        if let asked = text.wholeMatch(of: #/([0-9]{1,6}) ?(?:영업일|평일) ?(후|뒤|전)에?/#) {
            return amount(asked.1).map { asked.2 == "전" ? -$0 : $0 }
        }
        let parts = text.split(separator: " ")
        let future = parts.first == "in"
        let index = future ? 1 : 0
        guard parts.count >= 3, let n = amount(parts[index]) else { return nil }
        var rest = parts.dropFirst(index + 1)
        if rest.first == "business" {
            guard rest.dropFirst().first == "days" || rest.dropFirst().first == "day" else { return nil }
            rest = rest.dropFirst(2)
        } else {
            guard rest.first == "weekdays" || rest.first == "weekday" else { return nil }
            rest = rest.dropFirst()
        }
        if future { return rest.isEmpty ? n : nil }
        if rest.elementsEqual(["ago"]) { return -n }
        return rest.elementsEqual(["from", "today"]) || rest.elementsEqual(["from", "now"]) ? n : nil
    }

    private static func deadline(_ text: String) -> String? {
        let target: String
        if text.hasPrefix("weekdays until ") {
            target = String(text.dropFirst("weekdays until ".count))
        } else if text.hasSuffix("까지 평일") {
            target = String(text.dropLast("까지 평일".count)).trimmingCharacters(in: .whitespaces)
        } else { return nil }
        // day(_:) also understands free text. Don't let a partially typed number,
        // unrelated command or trailing punctuation become a date.
        guard !target.isEmpty, target.count <= 48 else { return nil }
        if target.contains("월") || target.first?.isNumber == true {
            guard target.wholeMatch(of: #/(?:[0-9]{4}년 ?)?(?:0?[1-9]|1[0-2])월 ?[0-9]{1,2}일/#) != nil ||
                    target.wholeMatch(of: #/(?:[0-9]{4}[./-])?[0-9]{1,2}[./-][0-9]{1,2}/#) != nil else { return nil }
        }
        return target
    }
}
