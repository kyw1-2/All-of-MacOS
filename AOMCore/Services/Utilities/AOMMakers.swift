import Foundation

/// 9.0: two things the launcher makes from a typed line — a QR code ("qr
/// https://…") and a password ("password 20", "비밀번호 16"). DevUtils and
/// Raycast need an extension for each; here they are answers like the
/// calculator's. Pure: nothing is sent anywhere.
public enum AOMMakerQuery {
    public enum Request: Equatable, Sendable {
        case qr(String)
        case password(length: Int, symbols: Bool)
    }

    static let qrWords = ["qr code", "qrcode", "qr", "큐알코드", "큐알"]
    static let passwordWords = ["generate password", "password", "passcode", "비밀번호", "암호 생성", "암호"]

    public static func parse(_ text: String) -> Request? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if let word = qrWords.first(where: { lower.hasPrefix($0 + " ") }) {
            let payload = trimmed.dropFirst(word.count).trimmingCharacters(in: .whitespacesAndNewlines)
            // Version 40 at the lowest correction holds 2,953 bytes.
            return payload.isEmpty || payload.utf8.count > 2_000 ? nil : .qr(payload)
        }
        guard let word = passwordWords.first(where: { lower == $0 || lower.hasPrefix($0 + " ") }) else { return nil }
        var length = AOMPasswordMaker.standardLength
        var symbols = true
        for token in lower.dropFirst(word.count).split(whereSeparator: \.isWhitespace) {
            if let value = Int(token.trimmingCharacters(in: CharacterSet(charactersIn: "자리"))) {
                guard AOMPasswordMaker.lengths.contains(value) else { return nil }
                length = value
            } else if ["simple", "plain", "letters", "no-symbols", "기호없이"].contains(String(token)) {
                symbols = false
            } else {
                return nil
            }
        }
        return .password(length: length, symbols: symbols)
    }
}

/// A random password with every kind of character it promises, and none that
/// is read wrong (no 0/O, 1/l/I). `SystemRandomNumberGenerator` is
/// cryptographically secure on Apple platforms.
public enum AOMPasswordMaker {
    public static let lengths = 8...64
    public static let standardLength = 20
    static let lower = Array("abcdefghijkmnopqrstuvwxyz")
    static let upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
    static let digits = Array("23456789")
    static let symbolSet = Array("!@#$%&*-_=+?")

    public static func make(length: Int, symbols: Bool) -> String {
        var generator = SystemRandomNumberGenerator()
        return make(length: length, symbols: symbols, using: &generator)
    }

    public static func make<G: RandomNumberGenerator>(length: Int, symbols: Bool, using generator: inout G) -> String {
        let count = min(lengths.upperBound, max(lengths.lowerBound, length))
        let kinds = [lower, upper, digits] + (symbols ? [symbolSet] : [])
        let all = kinds.flatMap { $0 }
        var characters = kinds.map { $0.randomElement(using: &generator)! }
        while characters.count < count { characters.append(all.randomElement(using: &generator)!) }
        characters.shuffle(using: &generator)
        return String(characters)
    }

    /// Bits of entropy, rounded down: what "strong" means here.
    public static func bits(length: Int, symbols: Bool) -> Int {
        let alphabet = lower.count + upper.count + digits.count + (symbols ? symbolSet.count : 0)
        return Int(Double(length) * log2(Double(alphabet)))
    }
}
