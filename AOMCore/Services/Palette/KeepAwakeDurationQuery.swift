import Foundation

/// 7.69 (UI/UX spec from the Ghidra pass, item 3; KeepingYouAwake's duration
/// menu, its `Caffeinate for…` list): a launcher search that names Keep Awake
/// and one duration — "깨우기 45분", "awake 2h", "잠자기 방지 1시간 반",
/// "keep display on for 90 min" — is that exact session, offered above the
/// results. Before, only 30 minutes and 1 hour were rows; any other length
/// meant the Keep Awake screen.
///
/// The grammar is closed: a trigger word, an optional display word, fillers
/// ("for", "동안", "만", "and") and one duration. Any other word ("awake
/// reasons", "awake app") leaves the search as it was, so the parser never
/// takes a search away from the commands it would have found.
public enum KeepAwakeDurationQuery {
    public struct Request: Equatable, Sendable {
        /// Whole minutes, 1 through `maximumMinutes`.
        public let minutes: Int
        /// The display stays on too ("화면", "display", "screen").
        public let keepDisplay: Bool

        public init(minutes: Int, keepDisplay: Bool) {
            self.minutes = minutes
            self.keepDisplay = keepDisplay
        }
    }

    /// One day. A longer session is "until turned off", which the toggle row offers.
    public static let maximumMinutes = 24 * 60
    /// Longer text is never this command (and bounds the work).
    static let maximumLength = 64

    /// Match the complete name before abbreviated triggers like "awake".
    static let triggers = ["keep display on", "keep awake", "keep-awake", "caffeinate", "amphetamine", "caffeine",
                           "awake", "깨어 있기", "깨어있기", "잠자기 방지", "잠자기방지", "깨우기", "카페인"]
    static let displayWords = ["화면 켜기", "화면 켜두기", "화면", "display", "screen"]
    static let fillers: Set<String> = ["for", "and", "동안", "만", "그리고", "on"]
    static let hourUnits: Set<String> = ["h", "hr", "hrs", "hour", "hours", "시간"]
    static let minuteUnits: Set<String> = ["m", "min", "mins", "minute", "minutes", "분"]

    /// The session a search asks for, or nil when it is not one.
    public static func parse(_ text: String) -> Request? {
        guard text.utf8.count <= maximumLength * 4 else { return nil }
        var rest = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard !rest.isEmpty, rest.count <= maximumLength,
              let trigger = triggers.first(where: { rest.contains($0) }),
              let range = rest.range(of: trigger) else { return nil }
        // Remove a single trigger. A second one isn't part of one session.
        rest.replaceSubrange(range, with: " ")
        var keepDisplay = trigger == "keep display on"
        if !keepDisplay, let word = displayWords.first(where: { rest.contains($0) }),
           let range = rest.range(of: word) {
            rest.replaceSubrange(range, with: " ")
            keepDisplay = true
        }
        var compact = ""
        for raw in rest.split(whereSeparator: \.isWhitespace) {
            var token = String(raw)
            // "30분동안", "1시간만": the particle rides on the duration.
            for suffix in ["동안", "만"] where token.count > suffix.count && token.hasSuffix(suffix) {
                token.removeLast(suffix.count)
            }
            if fillers.contains(token) { continue }
            // "1 hour 5 minutes" belongs together; "1 5" must never become 15.
            if let last = compact.last, let first = token.first,
               (last.isNumber || last == "."), (first.isNumber || first == ".") { return nil }
            compact += token
        }
        guard let minutes = minutes(in: compact) else { return nil }
        return Request(minutes: minutes, keepDisplay: keepDisplay)
    }

    /// 8.7 (from 8.5, Raycast Focus): the same closed grammar for a Focus session —
    /// a Focus word first, then one duration ("focus 50m", "집중 1시간",
    /// "pomodoro 25"). Nil when either is missing or another word is there.
    static let focusTriggers = ["focus session", "focus", "pomodoro", "집중 모드", "집중모드", "집중", "포커스", "뽀모도로"]

    public static func focusMinutes(_ text: String) -> Int? {
        let rest = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        guard rest.count <= maximumLength, let trigger = focusTriggers.first(where: { rest.hasPrefix($0) }) else { return nil }
        var compact = ""
        for raw in rest.dropFirst(trigger.count).split(whereSeparator: \.isWhitespace) {
            var token = String(raw)
            for suffix in ["동안", "만"] where token.count > suffix.count && token.hasSuffix(suffix) {
                token.removeLast(suffix.count)
            }
            if fillers.contains(token) { continue }
            if let last = compact.last, let first = token.first,
               (last.isNumber || last == "."), (first.isNumber || first == ".") { return nil }
            compact += token
        }
        return minutes(in: compact)
    }

    /// "1h30m", "1시간반", "90", "1.5h" → minutes; nil for anything else.
    /// Hours come before minutes, each at most once; decimals only in hours;
    /// a bare number is minutes, or the minutes after an hour ("1h30").
    static func minutes(in compact: String) -> Int? {
        let characters = Array(compact)
        var index = 0
        var hours: Double?
        var mins: Int?
        func isDigit(_ c: Character) -> Bool { ("0"..."9").contains(c) }
        while index < characters.count {
            var number = ""
            while index < characters.count, isDigit(characters[index]) || characters[index] == "." {
                number.append(characters[index]); index += 1
            }
            guard !number.isEmpty, number.count <= 6, let value = Double(number), value > 0 else { return nil }
            var unit = ""
            while index < characters.count, !isDigit(characters[index]), characters[index] != "." {
                unit.append(characters[index]); index += 1
            }
            var half = false
            if unit.hasSuffix("반") { unit.removeLast(); half = true }
            if hourUnits.contains(unit) {
                guard hours == nil, mins == nil else { return nil }
                hours = value + (half ? 0.5 : 0)
            } else if minuteUnits.contains(unit) || (unit.isEmpty && index == characters.count) {
                guard !half, mins == nil, !number.contains("."), let whole = Int(number) else { return nil }
                mins = whole
            } else {
                return nil
            }
        }
        let total = (hours ?? 0) * 60 + Double(mins ?? 0)
        guard total.isFinite, total <= Double(maximumMinutes) else { return nil }
        let rounded = Int(total.rounded())
        guard (1...maximumMinutes).contains(rounded) else { return nil }
        return rounded
    }

    /// The row's span in title style: "45 Minutes", "1 Hour", "1 Hour 30 Minutes".
    public static func title(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        var parts: [String] = []
        if hours > 0 { parts.append(hours == 1 ? "1 Hour" : "\(hours) Hours") }
        if rest > 0 || hours == 0 { parts.append(rest == 1 ? "1 Minute" : "\(rest) Minutes") }
        return parts.joined(separator: " ")
    }
}
