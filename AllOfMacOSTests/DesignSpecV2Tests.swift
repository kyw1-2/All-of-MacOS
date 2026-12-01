import XCTest

/// 7.30 design spec v2 (docs/design-7.30.md): source conventions for
/// hierarchy, colour and copy, beyond the token rules in
/// `DesignTokenHygieneTests`. Text checks, not a Swift parser.
final class DesignSpecV2Tests: XCTestCase {
    private static let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("AllOfMacOS/Views")

    /// The tool windows rebuilt on `AOMToolScaffold` in 7.30.
    static let toolWindows = ["Files/ArchiveToolView.swift", "Files/MediaConvertView.swift",
                              "Files/FileCompareView.swift", "Vault/TwoFactorView.swift", "Links/LinkedItemsView.swift"]

    private func source(_ path: String) throws -> String {
        let text = try String(contentsOf: Self.views.appendingPathComponent(path), encoding: .utf8)
        // Line comments out, so a rule can be quoted in a comment.
        return text.components(separatedBy: .newlines).map { line in
            line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
        }.joined(separator: "\n")
    }

    private func matches(_ pattern: String, in text: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Pure: chrome problems in a tool window's source.
    static func toolWindowProblems(_ text: String) -> [String] {
        var problems: [String] = []
        let rules: [(String, String)] = [
            (#"\.padding\(\s*[1-9]"#, "a literal padding (use AOMSpace)"),
            (#"spacing:\s*[1-9]"#, "a literal spacing (use AOMSpace)"),
            (#"\.font\(\s*\.(caption|callout|headline|body|title\d?|subheadline)\b|\.font\(\s*\.system\(\s*(size:\s*\d|\.)"#, "a system font (use AOMFont)"),
            (#"\.foregroundStyle\(\s*(\.secondary|\.orange|Color\.orange|Color\.secondary|Color\.primary)"#, "a raw colour (use AOMColor)"),
            (#"\.listStyle\(\s*\.inset\b"#, "an inset list (lists sit in a section card)")
        ]
        for (pattern, message) in rules {
            let regex = try! NSRegularExpression(pattern: pattern)
            if regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil {
                problems.append(message)
            }
        }
        if !text.contains("AOMToolScaffold(") { problems.append("not on AOMToolScaffold") }
        return problems
    }

    /// Pure: a string literal's visible text, each `\\(…)` counted as one character.
    static func visibleText(_ literal: String) -> String {
        var result = ""
        var depth = 0
        var index = literal.startIndex
        while index < literal.endIndex {
            let character = literal[index]
            let next = literal.index(after: index)
            if depth == 0, character == "\\", next < literal.endIndex, literal[next] == "(" {
                result.append("X"); depth = 1; index = literal.index(after: next); continue
            }
            if depth > 0 {
                if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            } else {
                result.append(character)
            }
            index = next
        }
        return result
    }

    /// Pure: secondary-text literals longer than the chrome allows (60).
    static func longCaptions(_ text: String, styles: String = "caption|callout|badge", limit: Int = 60) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"Text\("((?:[^"\\]|\\.)*)"\)\s*\n?\s*\.font\(AOMFont\.("# + styles + #")\)"#)
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let literal = visibleText(ns.substring(with: match.range(at: 1)))
            return literal.count > limit ? literal : nil
        }
    }

    /// Copy (design spec v2): no caption sentence over 60 characters
    /// anywhere in the views; longer help goes behind ⓘ (`AOMFootnote`).
    func testNoCaptionSentencesOverSixtyCharacters() throws {
        let enumerator = FileManager.default.enumerator(at: Self.views, includingPropertiesForKeys: nil)!
        var found: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            found += Self.longCaptions(text, styles: "caption").map { "\(url.lastPathComponent): \($0.prefix(50))" }
        }
        XCTAssertEqual(found, [])
        XCTAssertEqual(Self.visibleText(#"\((a as NSString).b) → \(c)"#), "X → X")
        // The short line of every footnote keeps to the same limit.
        let footnote = try NSRegularExpression(pattern: #"AOMFootnote\("((?:[^"\\]|\\.)*)""#)
        var longFootnotes: [String] = []
        let walker = FileManager.default.enumerator(at: Self.views, includingPropertiesForKeys: nil)!
        for case let url as URL in walker where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8) as NSString
            for match in footnote.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                let visible = Self.visibleText(text.substring(with: match.range(at: 1)))
                if visible.count > 60 { longFootnotes.append("\(url.lastPathComponent): \(visible)") }
            }
        }
        XCTAssertEqual(longFootnotes, [])
        // Tooltips (HIG Offering help: "limit tooltip content to a maximum of
        // 60 to 75 characters"); longer explanations go behind ⓘ.
        let tooltip = try NSRegularExpression(pattern: #"\.help\("((?:[^"\\]|\\.)*)"\)"#)
        var longTooltips: [String] = []
        let tips = FileManager.default.enumerator(at: Self.views, includingPropertiesForKeys: nil)!
        for case let url as URL in tips where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8) as NSString
            for match in tooltip.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                let visible = Self.visibleText(text.substring(with: match.range(at: 1)))
                if visible.count > 75 { longTooltips.append("\(url.lastPathComponent): \(visible.prefix(50))") }
            }
        }
        XCTAssertEqual(longTooltips, [])
    }

    func testToolWindowsUseTheScaffoldAndTokens() throws {
        for path in Self.toolWindows {
            let text = try source(path)
            XCTAssertEqual(Self.toolWindowProblems(text), [], path)
            XCTAssertEqual(Self.longCaptions(text), [], path)
        }
    }

    func testTheRulesCatchWhatTheyName() {
        XCTAssertEqual(Self.toolWindowProblems("AOMToolScaffold(focus: nil) {}.padding(16)"), ["a literal padding (use AOMSpace)"])
        XCTAssertEqual(Self.toolWindowProblems("VStack(spacing: 12) {}"), ["a literal spacing (use AOMSpace)", "not on AOMToolScaffold"])
        XCTAssertEqual(Self.toolWindowProblems("AOMToolScaffold() { Text(x).font(.caption) }"), ["a system font (use AOMFont)"])
        XCTAssertEqual(Self.toolWindowProblems("AOMToolScaffold() { Text(x).foregroundStyle(.orange) }"), ["a raw colour (use AOMColor)"])
        XCTAssertEqual(Self.toolWindowProblems("AOMToolScaffold(spacing: AOMSpace.x2) {}.padding(AOMSpace.x4)"), [])
        XCTAssertEqual(Self.longCaptions(#"Text("Links and paths that would leave the folder aren't extracted, and more words").font(AOMFont.caption)"#).count, 1)
        XCTAssertEqual(Self.longCaptions(#"Text("\(count) files").font(AOMFont.caption)"#), [])
    }

    /// The brand gradient is the app icon's; module hue is the page header's
    /// and status's — and, since 7.34 (DESIGN.md, Line colours), the
    /// sidebar's, where each tool's line starts. Everything else draws marks
    /// neutral.
    func testBrandAndModuleHueStayWhereTheSpecPutsThem() throws {
        let enumerator = FileManager.default.enumerator(at: Self.views, includingPropertiesForKeys: nil)!
        var brand: [String] = [], colored: [String] = []
        let colouredAllowed: Set<String> = ["AOMComponents.swift", "HomeDashboardView.swift", "AOMModuleKit.swift", "MainShell.swift"]
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let name = url.lastPathComponent
            // 7.30.0 review: no file is exempt (the pair is no longer a token).
            if !matches(#"AOMBrand\.(start|end|gradient)\b|isBrand"#, in: text).isEmpty { brand.append(name) }
            if !colouredAllowed.contains(name), !matches(#"colored:\s*true"#, in: text).isEmpty { colored.append(name) }
        }
        XCTAssertEqual(brand, [], "brand colours outside the identity file")
        XCTAssertEqual(colored, [], "coloured marks outside header and status")
    }

    /// The page header's title is the page's one large element (7.34: bold,
    /// Large Title).
    func testThePageHeaderCarriesTheFocalSize() throws {
        let components = try source("AOMComponents.swift")
        XCTAssertTrue(components.contains("headline(font: AOMFont.pageDisplay)"))
        XCTAssertTrue(try source("AOMTokens.swift").contains("static let pageDisplay = Font.largeTitle.weight(.bold)"))
        let tokens = try source("AOMTokens.swift")
        XCTAssertTrue(tokens.contains("static let focus = Font.system(.title, design: .rounded).weight(.semibold)"),
                      "7.32: the focal line is Title in SF Pro Rounded")
    }
}
