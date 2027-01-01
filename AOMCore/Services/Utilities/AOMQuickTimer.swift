import Foundation

/// 9.0: a countdown started from the launcher or the menu bar ("timer 10 tea",
/// "타이머 3분 라면"; Horo, Gestimer, Timey). It keeps its end time, not a tick,
/// so sleep and a quit don't lose any of it. Pure; `AOMTimers` runs them.
public struct AOMQuickTimer: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var label: String
    /// The whole length, in seconds.
    public var length: TimeInterval
    /// When it rings; nil while paused.
    public var end: Date?
    /// What was left when it was paused.
    public var left: TimeInterval

    public init(id: UUID = UUID(), label: String = "", length: TimeInterval, now: Date) {
        self.id = id
        self.label = label
        self.length = max(1, length)
        self.end = now.addingTimeInterval(max(1, length))
        self.left = max(1, length)
    }

    public var isPaused: Bool { end == nil }
    public func remaining(at now: Date) -> TimeInterval { max(0, end.map { $0.timeIntervalSince(now) } ?? left) }
    public func isDone(at now: Date) -> Bool { end.map { $0 <= now } ?? false }
    public func progress(at now: Date) -> Double { min(1, max(0, 1 - remaining(at: now) / length)) }

    public mutating func pause(at now: Date) {
        guard end != nil else { return }
        left = remaining(at: now)
        end = nil
    }

    public mutating func resume(at now: Date) {
        guard end == nil else { return }
        end = now.addingTimeInterval(left)
    }

    /// One more minute (or `seconds`), running or paused.
    public mutating func add(_ seconds: TimeInterval, at now: Date) {
        length += seconds
        if let end { self.end = max(end, now).addingTimeInterval(seconds) } else { left += seconds }
    }

    public var title: String { label.isEmpty ? "Timer" : label }
}

/// The closed grammar of a typed timer: the word timer (or 타이머) anywhere,
/// one length, and whatever is left as its name. A bare number is minutes;
/// "1:30" is a minute and a half, as every kitchen timer reads it.
public enum AOMTimerQuery {
    public struct Request: Equatable, Sendable {
        public let seconds: Int
        public let label: String
    }

    public static let range = 1...86_400
    /// Offered when only the word is typed, in minutes.
    public static let presets = [1, 3, 5, 10, 15, 25, 45, 60]
    static let triggers: Set<String> = ["timer", "timers", "countdown", "타이머", "카운트다운"]
    static let fillers: Set<String> = ["for", "a", "in", "of"]
    private static let units: [(names: Set<String>, seconds: Double)] = [
        (["h", "hr", "hrs", "hour", "hours", "시간"], 3_600),
        (["m", "min", "mins", "minute", "minutes", "분"], 60),
        (["s", "sec", "secs", "second", "seconds", "초"], 1),
    ]
    /// "10분뒤", "10분짜리": particles that ride on a length.
    private static let particles = ["짜리", "동안", "뒤에", "후에", "뒤", "후", "만"]
    /// "10분 뒤 알려줘" asks for a timer without its name.
    private static let calls: Set<String> = ["알려줘", "알려줘요", "알림", "깨워줘", "깨워줘요"]

    private static func call(in words: [String]) -> Int? {
        guard let last = words.last, calls.contains(last), words.contains(where: { word in
            ["뒤", "후", "뒤에", "후에"].contains { word.hasSuffix($0) }
        }) else { return nil }
        return words.count - 1
    }

    /// Only the word itself: show the presets.
    public static func isBare(_ text: String) -> Bool {
        triggers.contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func parse(_ text: String) -> Request? {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard (2...14).contains(words.count), text.count <= 120,
              let trigger = words.firstIndex(where: { triggers.contains($0.lowercased()) }) ?? call(in: words) else { return nil }
        words.remove(at: trigger)
        var seconds = 0.0
        var started = false, running = false
        var label: [String] = []
        var index = 0
        while index < words.count {
            let word = bare(words[index])
            // 9.16: "-3분 20초" is no length; the 20 seconds ran with "-3분" as the name.
            if let sign = word.first, "-−".contains(sign), length(String(word.dropFirst()), next: next, first: false) != nil { return nil }
            let next = index + 1 < words.count ? bare(words[index + 1]) : nil
            if !started || running, let part = length(word, next: next, first: !started) {
                seconds += part.seconds
                index += part.words
                // A separate 반 belongs to the preceding Korean unit, never
                // to a bare number, a clock or a label starting with 반.
                if index < words.count, bare(words[index]) == "반",
                   let scale = koreanUnitSuffix(bare(words[index - 1])) {
                    seconds += scale / 2
                    index += 1
                }
                started = true
                running = true
                continue
            }
            running = false
            if !(label.isEmpty && fillers.contains(word)), !particles.contains(word) { label.append(words[index]) }
            index += 1
        }
        let total = Int(seconds.rounded())
        guard started, range.contains(total) else { return nil }
        return Request(seconds: total, label: String(label.joined(separator: " ").prefix(60)))
    }

    private static func bare(_ word: String) -> String {
        let lower = word.lowercased()
        for particle in particles where lower.count > particle.count && lower.hasSuffix(particle) {
            return String(lower.dropLast(particle.count))
        }
        return lower
    }

    private static func unit(_ name: String) -> Double? { units.first { $0.names.contains(name) }?.seconds }

    private static func koreanUnitSuffix(_ word: String) -> Double? {
        ["시간", "분", "초"].first(where: { word.hasSuffix($0) }).flatMap(unit)
    }

    /// The length at a word: "1:30", "10" (the first number only), "10 min",
    /// "1h30m", "1시간반". nil when the word is not one.
    private static func length(_ word: String, next: String?, first: Bool) -> (seconds: Double, words: Int)? {
        let clock = word.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if clock.count == 2 || clock.count == 3, clock.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isASCIIDigit) }) {
            return (clock.reduce(0) { $0 * 60 + (Double($1) ?? 0) }, 1)
        }
        if let number = number(word) {
            if let next, let scale = unit(next) { return (number * scale, 2) }
            if let next, next.hasSuffix("반"), let scale = unit(String(next.dropLast())) {
                return ((number + 0.5) * scale, 2)
            }
            return first ? (number * 60, 1) : nil
        }
        var total = 0.0
        var rest = Substring(word)
        while !rest.isEmpty {
            let digits = rest.prefix { $0.isASCIIDigit || $0 == "." }
            guard let value = number(String(digits)) else { return nil }
            rest = rest.dropFirst(digits.count)
            var name = String(rest.prefix { !$0.isASCIIDigit && $0 != "." })
            rest = rest.dropFirst(name.count)
            var half = 0.0
            if name.count > 1, name.hasSuffix("반") { name.removeLast(); half = 0.5 }
            // "1h30": the number after an hour is minutes.
            guard let scale = name.isEmpty && total >= 3_600 ? 60 : unit(name) else { return nil }
            total += (value + half) * scale
        }
        return total > 0 ? (total, 1) : nil
    }

    private static func number(_ text: String) -> Double? {
        guard !text.isEmpty, text.count <= 6, text.allSatisfy({ $0.isASCIIDigit || $0 == "." }) else { return nil }
        return Double(text)
    }

    /// "10 min", "1 h 30 min", "90 s": a length in words.
    public static func words(_ seconds: Int) -> String {
        let h = seconds / 3_600, m = seconds % 3_600 / 60, s = seconds % 60
        let parts = [h > 0 ? "\(h) h" : nil, m > 0 ? "\(m) min" : nil, s > 0 ? "\(s) s" : nil].compactMap { $0 }
        return parts.isEmpty ? "0 s" : parts.joined(separator: " ")
    }
}
