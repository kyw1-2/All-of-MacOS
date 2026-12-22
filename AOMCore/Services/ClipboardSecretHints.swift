import Foundation

/// 9.1: which of `ClipboardSecretScanner.patterns` a text can match at all, told
/// from its bytes in one pass.
///
/// The patterns look at every character of a text, nine times over, and most of
/// what is copied holds none of the words they start from. AOM checks the whole
/// history once at launch, which took half a minute of a core for 80 MB of it.
/// Every test here asks for less than its pattern does, so a match is never
/// missed; the text is then searched with the patterns that are left, often none.
struct ClipboardSecretHints: OptionSet, Sendable {
    let rawValue: UInt16
    init(rawValue: UInt16) { self.rawValue = rawValue }

    // One bit for each pattern, in the order of `ClipboardSecretScanner.patterns`.
    static let webTokens = Self(rawValue: 1 << 0)
    static let providerKeys = Self(rawValue: 1 << 1)
    static let newerKeys = Self(rawValue: 1 << 2)
    static let namedValues = Self(rawValue: 1 << 3)
    static let camelNamedValues = Self(rawValue: 1 << 4)
    static let headers = Self(rawValue: 1 << 5)
    static let privateKeys = Self(rawValue: 1 << 6)
    static let addressPasswords = Self(rawValue: 1 << 7)
    static let signedAddresses = Self(rawValue: 1 << 8)

    init(_ text: String) {
        var text = text
        self = text.withUTF8 { bytes in
            Self.pairs.withUnsafeBufferPointer { pairs in
                var scan = Scan(bytes: bytes, pairs: pairs)
                return scan.run()
            }
        }
    }

    /// Two letters a word looked for can start with, as `first << 8 | second`.
    private static let pairs: [Bool] = {
        var table = [Bool](repeating: false, count: 1 << 16)
        func add(_ first: UInt8, _ second: UInt8) { table[Int(first) << 8 | Int(second)] = true }
        for word in ["ey", "sk", "rk", "gh", "gi", "xo", "xa", "AK", "AI", "AS", "wh", "hf", "np", "py", "Be", "Ba", ":/"] {
            let letters = Array(word.utf8)
            add(letters[0], letters[1])
        }
        // The names of credentials, in any case.
        for word in ["pa", "pw", "pi", "pr", "se", "to", "ap", "ac", "au", "cr"] {
            for first in [word.first!.lowercased(), word.first!.uppercased()] {
                for second in [word.last!.lowercased(), word.last!.uppercased()] { add(first.utf8.first!, second.utf8.first!) }
            }
        }
        for second in UInt8.min...UInt8.max { add(UInt8(ascii: "="), second) }
        // ß, ſ, ẞ and K, which a pattern that ignores case reads as ss, s and k.
        for (first, second) in [(0xC3, 0x9F), (0xC5, 0xBF), (0xE1, 0xBA), (0xE2, 0x84)] as [(UInt8, UInt8)] { add(first, second) }
        return table
    }()

    private struct Scan {
        let bytes: UnsafeBufferPointer<UInt8>
        let pairs: UnsafeBufferPointer<Bool>
        private var found: ClipboardSecretHints = []
        /// Ends of the runs last followed, so a long one is followed once.
        private var tokenEnd = 0
        private var nameEnd = 0

        init(bytes: UnsafeBufferPointer<UInt8>, pairs: UnsafeBufferPointer<Bool>) {
            self.bytes = bytes
            self.pairs = pairs
        }

        mutating func run() -> ClipboardSecretHints {
            var index = 0
            while index + 1 < bytes.count {
                if pairs[Int(bytes[index]) << 8 | Int(bytes[index + 1])] { look(at: index) }
                index += 1
            }
            return found
        }

        private mutating func look(at i: Int) {
            switch bytes[i] {
            case UInt8(ascii: "e"):
                if reads("eyJ", at: i) { webToken(from: i + 3) }
            case UInt8(ascii: "s"), UInt8(ascii: "S"), UInt8(ascii: "r"):
                if reads("sk-", at: i), hasRun(of: 16, at: i + 3, where: Self.isTokenByte) { found.insert(.providerKeys) }
                if reads("sk_live_", at: i) || reads("rk_live_", at: i) { found.insert(.newerKeys) }
                if reads("secret", at: i, anyCase: true) { name(endingAt: i + 6) }
            case UInt8(ascii: "g"):
                if i + 3 < bytes.count, bytes[i + 1] == UInt8(ascii: "h"), bytes[i + 3] == UInt8(ascii: "_") { found.insert(.providerKeys) }
                if reads("github_pat_", at: i) { found.insert(.newerKeys) }
            case UInt8(ascii: "x"):
                if reads("xox", at: i), i + 4 < bytes.count, bytes[i + 4] == UInt8(ascii: "-") { found.insert(.providerKeys) }
                if reads("xapp-", at: i) { found.insert(.newerKeys) }
            case UInt8(ascii: "A"), UInt8(ascii: "a"):
                if reads("AKIA", at: i), hasRun(of: 16, at: i + 4, where: Self.isCapitalOrDigit) { found.insert(.providerKeys) }
                if reads("AIza", at: i), hasRun(of: 30, at: i + 4, where: Self.isTokenByte) { found.insert(.providerKeys) }
                if reads("ASIA", at: i), hasRun(of: 16, at: i + 4, where: Self.isCapitalOrDigit) { found.insert(.newerKeys) }
                if reads("api", at: i, anyCase: true) { name(endingAt: i + 3) }
                if reads("access", at: i, anyCase: true) { name(endingAt: i + 6) }
                if reads("auth", at: i, anyCase: true) { name(endingAt: i + 4) }
            case UInt8(ascii: "w"):
                if reads("whsec_", at: i) { found.insert(.newerKeys) }
            case UInt8(ascii: "h"):
                if reads("hf_", at: i) { found.insert(.newerKeys) }
            case UInt8(ascii: "n"):
                if reads("npm_", at: i) { found.insert(.newerKeys) }
            case UInt8(ascii: "p"), UInt8(ascii: "P"):
                if reads("pypi-", at: i) { found.insert(.newerKeys) }
                if reads("PRIVATE KEY-----", at: i) { found.insert(.privateKeys) }
                if reads("pass", at: i, anyCase: true) { name(endingAt: i + 4) }
                if reads("pwd", at: i, anyCase: true) || reads("pin", at: i, anyCase: true) { name(endingAt: i + 3) }
                if reads("private", at: i, anyCase: true) { name(endingAt: i + 7) }
            case UInt8(ascii: "t"), UInt8(ascii: "T"):
                if reads("token", at: i, anyCase: true) { name(endingAt: i + 5) }
            case UInt8(ascii: "c"), UInt8(ascii: "C"):
                if reads("credential", at: i, anyCase: true) { name(endingAt: i + 10) }
            case UInt8(ascii: "B"):
                if reads("Bearer ", at: i) || reads("Basic ", at: i) { found.insert(.headers) }
            case UInt8(ascii: ":"):
                if reads("://", at: i) { address(from: i + 3) }
            case UInt8(ascii: "="):
                signature(endingAt: i)
            default:
                oddLetter(at: i)
            }
        }

        // MARK: What follows a word

        /// `eyJ…` counts when the run it starts ends at a dot.
        private mutating func webToken(from start: Int) {
            if start > tokenEnd {
                tokenEnd = start
                while tokenEnd < bytes.count, Self.isTokenByte(bytes[tokenEnd]) { tokenEnd += 1 }
            }
            if tokenEnd < bytes.count, bytes[tokenEnd] == UInt8(ascii: ".") { found.insert(.webTokens) }
        }

        /// A name counts when, past the rest of its word (`word`, `_key`) and
        /// any space, a separator or a quote follows.
        private mutating func name(endingAt start: Int) {
            if start > nameEnd {
                nameEnd = start
                while nameEnd < bytes.count, Self.isNameByte(bytes[nameEnd]) { nameEnd += 1 }
            }
            var next = nameEnd
            while next < bytes.count, Self.isSpace(bytes[next]) { next += 1 }
            guard next < bytes.count else { return }
            switch bytes[next] {
            case UInt8(ascii: ":"), UInt8(ascii: "="):
                found.insert(.namedValues)
            case UInt8(ascii: "\""), UInt8(ascii: "'"), UInt8(ascii: "\\"), 0x80...:
                // Typographic quotes, and spaces that aren't ASCII.
                found.formUnion([.namedValues, .camelNamedValues])
            default:
                break
            }
        }

        /// `://` counts when an @ comes before the address's first part ends.
        private mutating func address(from start: Int) {
            var next = start
            while next < bytes.count {
                switch bytes[next] {
                case UInt8(ascii: "@"): found.insert(.addressPasswords); return
                case UInt8(ascii: "/"), UInt8(ascii: "?"), UInt8(ascii: "#"): return
                case let byte where Self.isSpace(byte): return
                default: next += 1
                }
            }
        }

        private static let signatureNames: [StaticString] = [
            "signature", "credential", "sessionid", "session_id", "authkey", "auth_key", "accesskey", "access_key",
            "secretkey", "secret_key", "sig", "sid", "auth"
        ]

        private mutating func signature(endingAt end: Int) {
            for word in Self.signatureNames {
                let start = end - word.utf8CodeUnitCount
                if start > 0, reads(word, at: start, anyCase: true) { found.insert(.signedAddresses); return }
            }
        }

        private mutating func oddLetter(at i: Int) {
            let odd: Bool
            switch bytes[i] {
            case 0xC3, 0xC5: odd = true
            case 0xE1: odd = i + 2 < bytes.count && bytes[i + 2] == 0x9E
            case 0xE2: odd = i + 2 < bytes.count && bytes[i + 2] == 0xAA
            default: odd = false
            }
            if odd { found.formUnion([.namedValues, .camelNamedValues, .signedAddresses]) }
        }

        // MARK: Bytes

        private func reads(_ word: StaticString, at start: Int, anyCase: Bool = false) -> Bool {
            let length = word.utf8CodeUnitCount
            guard start + length <= bytes.count else { return false }
            let letters = word.utf8Start
            for offset in 0..<length {
                var byte = bytes[start + offset]
                if anyCase, byte >= 65, byte <= 90 { byte |= 0x20 }
                if byte != letters[offset] { return false }
            }
            return true
        }

        private func hasRun(of length: Int, at start: Int, where belongs: (UInt8) -> Bool) -> Bool {
            guard start + length <= bytes.count else { return false }
            for offset in 0..<length where !belongs(bytes[start + offset]) { return false }
            return true
        }

        private static func isLetter(_ byte: UInt8) -> Bool { (byte | 0x20) >= 97 && (byte | 0x20) <= 122 }
        private static func isDigit(_ byte: UInt8) -> Bool { byte >= 48 && byte <= 57 }
        private static func isNameByte(_ byte: UInt8) -> Bool {
            isLetter(byte) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: "-")
        }
        private static func isTokenByte(_ byte: UInt8) -> Bool { isNameByte(byte) || isDigit(byte) }
        private static func isCapitalOrDigit(_ byte: UInt8) -> Bool { (byte >= 65 && byte <= 90) || isDigit(byte) }
        private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (byte >= 0x09 && byte <= 0x0D) }
    }
}
