import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.1: a pattern may be left out of a search only when it can't match.
final class AOM91SecretHintsTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, options: [.withTransparentBounds], range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Fails when a pattern that matches `text` was left out.
    private func check(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let hints = ClipboardSecretHints(text)
        for (index, pattern) in ClipboardSecretScanner.patterns.enumerated() where matches(pattern, text) {
            XCTAssertTrue(hints.contains(.init(rawValue: 1 << UInt16(index))), "pattern \(index) in \(text.prefix(160))",
                          file: file, line: line)
        }
    }

    /// Made-up values in the shape each pattern looks for.
    private let samples: [(pattern: Int, text: String)] = [
        (0, "eyJ" + String(repeating: "a", count: 20) + "." + String(repeating: "b", count: 20) + "." + String(repeating: "c", count: 20)),
        (1, "sk-" + String(repeating: "x", count: 24)),
        (1, "ghp_" + String(repeating: "x", count: 24)),
        (1, "xoxb-" + String(repeating: "1", count: 12)),
        (1, "AKIA" + String(repeating: "B", count: 16)),
        (1, "AIza" + String(repeating: "b", count: 35)),
        (2, "github_pat_" + String(repeating: "x", count: 24)),
        (2, "ASIA" + String(repeating: "B1", count: 8)),
        (2, "rk_live_" + String(repeating: "x", count: 24)),
        (2, "whsec_" + String(repeating: "x", count: 24)),
        (2, "hf_" + String(repeating: "x", count: 32)),
        (2, "npm_" + String(repeating: "x", count: 36)),
        (2, "pypi-AgE" + String(repeating: "x", count: 44)),
        (2, "xapp-1-A1-2-abc"),
        (3, "password=abc"), (3, "PASSWORD : abc"), (3, "api_key: abc"), (3, "Access-Key = abc"), (3, "client_secret=abc"),
        (3, "\"pin\": \"1234\""), (3, "'token'\u{00A0}: 'abc'"), (3, "“auth”: “abc”"), (3, "\\\"credentials\\\": \\\"abc\\\""),
        (3, "pa\u{017F}\u{017F}word=abc"), (3, "pa\u{00DF}word=abc"), (3, "to\u{212A}en=abc"),
        (4, "\"accessToken\": \"abc\""), (4, "\"clientSecret\": \"abc\""), (4, "\"userPassword\": \"abc\""),
        (4, "'awsAccessKey' = 'abc'"),
        (5, "Bearer " + String(repeating: "x", count: 24)), (5, "Basic " + String(repeating: "x", count: 12)),
        (6, "-----BEGIN RSA PRIVATE KEY-----"), (6, "-----BEGIN PRIVATE KEY-----"),
        (7, "https://user:pw@example.com"), (7, "postgres://a:b@host/db"),
        (8, "https://example.com/?X-Amz-Signature=abcdef12"), (8, "https://example.com/?a=1&sig=abcdef12"),
        (8, "https://example.com/#SESSION_ID=abcdef12"), (8, "a?acce\u{017F}s_key=abcdef12"),
    ]

    func testEveryPatternsWordsAreSeen() {
        let patterns = ClipboardSecretScanner.patterns
        XCTAssertEqual(patterns.count, 9, "a new pattern needs a hint of its own")
        for sample in samples {
            // Alone, in the middle of a text, at the end of a line.
            for text in [sample.text, "안녕 " + sample.text + "\n끝", String(repeating: "lorem ipsum ", count: 40) + sample.text] {
                if text == sample.text, sample.pattern < 7 {
                    XCTAssertTrue(matches(patterns[sample.pattern], text) || sample.text.unicodeScalars.contains { $0.value > 0x7F },
                                  "the sample shows pattern \(sample.pattern): \(sample.text)")
                }
                check(text)
                XCTAssertEqual(ClipboardSecretScanner.matchesPattern(text), patterns.contains { matches($0, text) }, text)
            }
        }
    }

    func testNothingIsMissedInTextMadeOfTheirPieces() {
        let pieces = ["pass", "word", "Password", "pwd", "PIN", "private", "_key", "-key", "KEY", "secret", "Secret", "token", "Token",
                      "api", "Api", "access", "auth", "orization", "client", "credential", "s", "eyJ", ".", "sk-", "gh", "p_", "xox", "b-",
                      "AKIA", "AIza", "ASIA", "github_pat_", "sk_live_", "whsec_", "hf_", "npm_", "pypi-AgE", "xapp-1-", "Bearer ",
                      "Basic ", "-----BEGIN ", "PRIVATE KEY-----", "://", "user", ":", "=", "\"", "'", "\\\"", "“", "”", "’", " ", "\t", "\n",
                      "\u{00A0}", "\u{3000}", "\u{017F}", "\u{212A}", "\u{00DF}", "\u{1E9E}", "@", "/", "?", "&", "#", "sig", "sid", "session_id",
                      "signature", "null", "true", "***", "<your-token>", "a", "Z9", "0123456789", "abcdefghijklmnopqrst", "ABCDEFGH12345678",
                      "가나다", "é", "{", "}", "[", "]", ","]
        var dice = Dice(state: 91)
        var found = 0
        for _ in 0..<12_000 {
            let text = (0..<Int.random(in: 2...14, using: &dice)).map { _ in pieces.randomElement(using: &dice)! }.joined()
            check(text)
            if ClipboardSecretScanner.matchesPattern(text) { found += 1 }
        }
        XCTAssertGreaterThan(found, 100, "the pieces do make credentials")
    }

    func testPlainTextNeedsNoPattern() {
        let prose = """
        오늘 회의는 세 시에 시작합니다. 자료는 폴더에 있어요.
        The kernel reads disk pages in order; a task may ask for more. Prices rose 3.5% — see page 12.
        let total = items.reduce(0) { $0 + $1.count }
        """
        XCTAssertTrue(ClipboardSecretHints(prose).isEmpty)
        // A picture pasted into a page: megabytes of letters with no separator.
        var dice = Dice(state: 7)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        let base64 = String((0..<200_000).map { _ in alphabet.randomElement(using: &dice)! })
        XCTAssertTrue(ClipboardSecretHints(base64).isEmpty)
        // One long run is followed once, however many words it holds.
        let run = String(repeating: "api", count: 300_000)
        XCTAssertTrue(ClipboardSecretHints(run).isEmpty)
        XCTAssertFalse(ClipboardSecretHints(run + "=x").isEmpty)
    }

    func testDecodingNeedsItsOwnCharacters() {
        XCTAssertNil(ClipboardSecretScanner.percentDecoded("100 percent"))
        XCTAssertEqual(ClipboardSecretScanner.percentDecoded("a%3Db"), "a=b")
        XCTAssertNil(ClipboardSecretScanner.referenceDecoded("a and b"))
        XCTAssertEqual(ClipboardSecretScanner.referenceDecoded("a&equals;b"), "a=b")
        XCTAssertNil(ClipboardSecretScanner.normalized("안녕하세요"))
        XCTAssertEqual(ClipboardSecretScanner.normalized("to\u{200B}ken"), "token")
        XCTAssertEqual(ClipboardSecretScanner.normalized("ｔｏｋｅｎ"), "token")
        XCTAssertTrue(ClipboardSecretScanner.containsSecret(inText: "password%3Dabcdef"))
        XCTAssertTrue(ClipboardSecretScanner.containsSecret(inText: "to\u{200B}ken=abcdef"))
    }

    /// Code is told from prose as it was when each signal searched the whole string.
    func testCodeIsToldAsBefore() {
        func former(_ text: String) -> Bool {
            let lines = text.split(whereSeparator: \.isNewline)
            let signals = [";", "{", "}", "()", "=>", "->", "==", "!=", "&&", "||", "func ", "let ", "var ", "const ",
                           "def ", "import ", "return ", "class ", "#include", "</", "/>", "$ ", "sudo ", "git ", "npm ",
                           "swift ", "brew ", "cd ", "ls ", "--"]
            let hits = signals.reduce(0) { $0 + (text.contains($1) ? 1 : 0) }
            let indented = lines.filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
            return hits >= 2 || (lines.count > 2 && indented * 3 >= lines.count) ||
                (lines.count == 1 && hits >= 1 && text.count < 200 && text.first.map { !$0.isUppercase } == true)
        }
        let texts = ["", "one line", "let x = 1", "Let x = 1", "git status", "Git status -- now", "func a() {\n    return 1\n}",
                     "Dear team,\nThanks for the notes; see you.", "a\n\tb\n\tc", "a\n    b\nc\nd", "a\r\n    b\r\n    c\r\n",
                     "회의 자료 -> 폴더", "가나다\n    라마바\n사아", "\n\n    one\n\n", "cd ", String(repeating: "word ", count: 60) + "ls "]
        for text in texts { XCTAssertEqual(ClipboardItemClassifier.looksLikeCode(text), former(text), text) }
    }
}
