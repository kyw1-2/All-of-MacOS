import CryptoKit
import Foundation

/// 7.27: formatters cached by their configuration. `DateFormatter` costs
/// tens of microseconds to make; several hot paths (folder-rule tokens,
/// remote file listings, logs) made one per value. Formatters are
/// thread-safe on macOS 10.9+, so one per configuration is shared.
public enum AOMFormatters {
    private static let lock = NSLock()

    /// 7.40: a running timer's clock — "05:03" under an hour, "1:15:03" past
    /// it. Recording, Workspace and Capture each wrote "%02d:%02d" and showed
    /// an hour as "75:00".
    public static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3_600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs)
                         : String(format: "%02d:%02d", minutes, secs)
    }

    /// File sizes the way Finder shows them (decimal units). 7.38: here, not
    /// in the app's System Tools status, so the core's archive and cleanup
    /// messages can say sizes too.
    public static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private static var dateFormatters: [String: DateFormatter] = [:]

    /// A POSIX-locale formatter for `format` in `timeZone` (and `calendar`).
    public static func date(_ format: String, timeZone: TimeZone = .current, calendar: Calendar? = nil) -> DateFormatter {
        let key = "\(format)|\(timeZone.identifier)|\(calendar.map { "\($0.identifier)" } ?? "-")"
        lock.lock(); defer { lock.unlock() }
        if let cached = dateFormatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if let calendar { formatter.calendar = calendar }
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        if dateFormatters.count > 64 { dateFormatters.removeAll() }
        dateFormatters[key] = formatter
        return formatter
    }

    private static var templateFormatters: [String: DateFormatter] = [:]

    /// A formatter for a localized template ("jmm", "EEE") in the user's
    /// locale, cached per template, locale and time zone.
    public static func template(_ template: String, timeZone: TimeZone = .current) -> DateFormatter {
        let locale = Locale.current
        let key = "\(template)|\(locale.identifier)|\(timeZone.identifier)"
        lock.lock(); defer { lock.unlock() }
        if let cached = templateFormatters[key] { return cached }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        if templateFormatters.count > 64 { templateFormatters.removeAll() }
        templateFormatters[key] = formatter
        return formatter
    }

    /// ISO 8601 with and without fractional seconds.
    public static let iso8601: ISO8601DateFormatter = ISO8601DateFormatter()
    public static let iso8601Fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// The same with fractional seconds in the local zone (diagnostic marks;
    /// 7.40: two files built their own).
    public static let iso8601FractionalLocal: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    /// RFC 1123 dates (HTTP, WebDAV `getlastmodified`).
    public static var rfc1123: DateFormatter { date("EEE, dd MMM yyyy HH:mm:ss zzz", timeZone: TimeZone(identifier: "GMT")!) }
}

extension Sequence where Element == UInt8 {
    /// The bytes as lower-case hex (9.2: without a format string for each).
    public var hex: String {
        let digits = Array("0123456789abcdef".utf8)
        var text: [UInt8] = []
        text.reserveCapacity(underestimatedCount * 2)
        for byte in self {
            text.append(digits[Int(byte >> 4)])
            text.append(digits[Int(byte & 15)])
        }
        return String(decoding: text, as: UTF8.self)
    }
}

extension String {
    /// Whether there are more characters than that, counted no further than
    /// it takes: `count` goes to the end of a long text (9.2).
    public func isLonger(than limit: Int) -> Bool {
        index(startIndex, offsetBy: limit, limitedBy: endIndex).map { $0 < endIndex } ?? false
    }
}

extension Data {
    /// Lower-case hex SHA-256.
    public var sha256Hex: String { SHA256.hash(data: self).hex }
}
