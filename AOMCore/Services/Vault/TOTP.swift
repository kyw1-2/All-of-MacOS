import CryptoKit
import Foundation

/// 7.28 (DeepSeek roadmap-16 §2.5, Step Two): RFC 6238 time-based one-time
/// passwords. Pure: no storage, no clock of its own, so the RFC's test
/// vectors pin it down.
public enum TOTPAlgorithm: String, Codable, CaseIterable {
    case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512"
}

public enum TOTP {
    public static let defaultPeriod = 30
    public static let defaultDigits = 6

    /// RFC 4648 base32, upper or lower case; spaces, hyphens and `=` padding
    /// are ignored. Nil for any other character or a dangling partial byte
    /// that isn't zero bits.
    public static func base32Decode(_ text: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".utf8)
        var lookup = [UInt8: UInt8]()
        for (index, character) in alphabet.enumerated() { lookup[character] = UInt8(index) }
        var buffer: UInt32 = 0
        var bits = 0
        var output = [UInt8]()
        for scalar in text.uppercased().utf8 {
            if scalar == UInt8(ascii: " ") || scalar == UInt8(ascii: "-") || scalar == UInt8(ascii: "=") { continue }
            guard let value = lookup[scalar] else { return nil }
            buffer = (buffer << 5) | UInt32(value)
            bits += 5
            if bits >= 8 {
                bits -= 8
                output.append(UInt8((buffer >> UInt32(bits)) & 0xFF))
            }
        }
        // 7.29 (DeepSeek D2): left-over bits must be padding zeros and fewer
        // than a character's five; otherwise the secret was cut or mistyped
        // and would only ever give wrong codes.
        guard bits < 5, buffer & ((UInt32(1) << UInt32(bits)) - 1) == 0 else { return nil }
        guard !output.isEmpty else { return nil }
        return Data(output)
    }

    public static func counter(at date: Date, period: Int = defaultPeriod) -> UInt64 {
        let seconds = max(0, date.timeIntervalSince1970)
        return UInt64(seconds) / UInt64(max(1, period))
    }

    /// Seconds until the code changes (1…period).
    public static func remaining(at date: Date, period: Int = defaultPeriod) -> Int {
        let step = max(1, period)
        let elapsed = Int(UInt64(max(0, date.timeIntervalSince1970)) % UInt64(step))
        return step - elapsed
    }

    public static func code(secret: Data, at date: Date, period: Int = defaultPeriod, digits: Int = defaultDigits,
                     algorithm: TOTPAlgorithm = .sha1) -> String {
        hotp(secret: secret, counter: counter(at: date, period: period), digits: digits, algorithm: algorithm)
    }

    /// RFC 4226 HOTP with dynamic truncation.
    public static func hotp(secret: Data, counter: UInt64, digits: Int = defaultDigits, algorithm: TOTPAlgorithm = .sha1) -> String {
        var big = counter.bigEndian
        let message = Data(bytes: &big, count: MemoryLayout<UInt64>.size)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0F)
        let binary = (UInt32(mac[offset] & 0x7F) << 24) | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8) | UInt32(mac[offset + 3])
        let width = min(10, max(6, digits))
        var modulus: UInt64 = 1
        for _ in 0..<width { modulus *= 10 }
        let value = UInt64(binary) % modulus
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }

    /// "123 456" for six digits, "1234 5678" for eight.
    public static func grouped(_ code: String) -> String {
        guard code.count >= 6 else { return code }
        let half = code.count / 2
        return String(code.prefix(half)) + " " + String(code.suffix(code.count - half))
    }

    /// What an `otpauth://totp/…` link describes.
    public struct Parsed: Equatable {
        public var issuer: String
        public var account: String
        public var secret: Data
        public var algorithm: TOTPAlgorithm
        public var digits: Int
        public var period: Int

        public init(issuer: String, account: String, secret: Data, algorithm: TOTPAlgorithm, digits: Int, period: Int) {
            self.issuer = issuer; self.account = account; self.secret = secret; self.algorithm = algorithm
            self.digits = digits; self.period = period
        }
    }

    /// Parses `otpauth://totp/Issuer:account?secret=…&issuer=…&algorithm=…&digits=…&period=…`.
    /// HOTP links, an undecodable secret, digits outside 6…8 or a period
    /// outside 10…300 seconds give nil.
    public static func parse(_ text: String) -> Parsed? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "otpauth", components.host?.lowercased() == "totp" else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name.lowercased()] = item.value ?? "" }
        guard let secretText = query["secret"], let secret = base32Decode(secretText), secret.count >= 5 else { return nil }
        let label = String(components.path.drop(while: { $0 == "/" }))
        var issuer = query["issuer"]?.trimmingCharacters(in: .whitespaces) ?? ""
        var account = label
        if let colon = label.firstIndex(of: ":") {
            let prefix = String(label[..<colon]).trimmingCharacters(in: .whitespaces)
            account = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if issuer.isEmpty { issuer = prefix }
        }
        let algorithm = query["algorithm"].flatMap { TOTPAlgorithm(rawValue: $0.uppercased()) } ?? (query["algorithm"] == nil ? .sha1 : nil)
        guard let algorithm else { return nil }
        let digits = query["digits"].flatMap(Int.init) ?? defaultDigits
        let period = query["period"].flatMap(Int.init) ?? defaultPeriod
        guard (6...8).contains(digits), (10...300).contains(period) else { return nil }
        return Parsed(issuer: issuer, account: account, secret: secret, algorithm: algorithm, digits: digits, period: period)
    }

    /// Ranks accounts for a launcher query ("2fa git" → GitHub): issuer or
    /// account names that start with the query first, then ones containing it.
    public static func matches<T>(_ items: [T], query: String, name: (T) -> String) -> [T] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return items }
        let prefix = items.filter { name($0).lowercased().hasPrefix(needle) }
        let contains = items.filter { !name($0).lowercased().hasPrefix(needle) && name($0).lowercased().contains(needle) }
        return prefix + contains
    }
}
