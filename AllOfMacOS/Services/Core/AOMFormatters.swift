import CryptoKit
import Foundation

/// 7.27: formatters cached by their configuration. `DateFormatter` costs
/// tens of microseconds to make; several hot paths (folder-rule tokens,
/// remote file listings, logs) made one per value. Formatters are
/// thread-safe on macOS 10.9+, so one per configuration is shared.
enum AOMFormatters {
    private static let lock = NSLock()
    private static var dateFormatters: [String: DateFormatter] = [:]

    /// A POSIX-locale formatter for `format` in `timeZone` (and `calendar`).
    static func date(_ format: String, timeZone: TimeZone = .current, calendar: Calendar? = nil) -> DateFormatter {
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
    static func template(_ template: String, timeZone: TimeZone = .current) -> DateFormatter {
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
    static let iso8601: ISO8601DateFormatter = ISO8601DateFormatter()
    static let iso8601Fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// RFC 1123 dates (HTTP, WebDAV `getlastmodified`).
    static var rfc1123: DateFormatter { date("EEE, dd MMM yyyy HH:mm:ss zzz", timeZone: TimeZone(identifier: "GMT")!) }

    static let fileBytes: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()
}

extension Data {
    /// Lower-case hex SHA-256.
    var sha256Hex: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
