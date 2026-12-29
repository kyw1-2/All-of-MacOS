import Foundation

/// 8.13 (feature spec C01, after Pastebot's filters): named rewrites applied
/// to a clip's text on its way out — Paste As in the clipboard panel, Copy As
/// in the Clipboard page. The saved item never changes; only what is written
/// to the pasteboard for this one paste does. Pure Foundation, no regex the
/// person types: the recipes are fixed, so none can run away.
public enum ClipboardRecipe: String, CaseIterable, Identifiable, Sendable, Codable {
    case cleanText
    case hiddenCharacters
    case cleanLink
    case markdownLink
    /// 9.11: a Markdown table as cells for Numbers, Excel or Google Sheets.
    case spreadsheetCells
    case sortedLines
    case prettyJSON

    public var id: String { rawValue }

    /// Menu titles, title style as macOS menus set theirs.
    public var title: String {
        switch self {
        case .cleanText: return "Clean Text"
        case .hiddenCharacters: return "Without Hidden Characters"
        case .cleanLink: return "Link Without Tracking"
        case .markdownLink: return "Markdown Link"
        case .spreadsheetCells: return "Spreadsheet Cells"
        case .sortedLines: return "Sorted Lines Without Duplicates"
        case .prettyJSON: return "Formatted JSON"
        }
    }

    /// What it does, for the menu item's help and VoiceOver.
    public var help: String {
        switch self {
        case .cleanText: return "Removes HTML tags, hidden characters and repeated spaces"
        case .hiddenCharacters: return "Removes zero-width and text-direction characters"
        case .cleanLink: return "Removes utm_, fbclid and other tracking parameters"
        case .markdownLink: return "Writes the link as [site](link)"
        case .spreadsheetCells: return "Splits a Markdown table into cells to paste in a sheet"
        case .sortedLines: return "Sorts the lines A to Z and keeps one of each"
        case .prettyJSON: return "Indents JSON and sorts its keys"
        }
    }
}

public enum ClipboardRecipeError: Error, Equatable, LocalizedError {
    case tooLarge(limit: Int)
    case notText
    case notALink
    case notJSON
    case notATable

    public var errorDescription: String? {
        switch self {
        case .tooLarge(let limit): return "the text is larger than \(limit / 1_000_000) MB"
        case .notText: return "only text can be rewritten"
        case .notALink: return "it isn't a web link"
        case .notJSON: return "it isn't JSON"
        case .notATable: return "it has no Markdown table"
        }
    }
}

public enum ClipboardRecipeEngine {
    /// A clip larger than this isn't rewritten (the store's own item limit is larger).
    public static let maxInputBytes = 1_000_000

    public static func apply(_ recipe: ClipboardRecipe, to input: String) throws -> String {
        guard input.utf8.count <= maxInputBytes else { throw ClipboardRecipeError.tooLarge(limit: maxInputBytes) }
        switch recipe {
        case .cleanText:
            var text = normalizeLineEndings(input)
            text = removeHTMLTags(text)
            text = decodeEntities(text)
            text = removeHiddenCharacters(text)
            text = collapseSpaces(text)
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .hiddenCharacters:
            return removeHiddenCharacters(normalizeLineEndings(input))
        case .cleanLink:
            return removeHiddenCharacters(stripTrackers(in: input.trimmingCharacters(in: .whitespacesAndNewlines)))
        case .markdownLink:
            guard let link = markdownLink(from: input) else { throw ClipboardRecipeError.notALink }
            return link
        case .spreadsheetCells:
            guard let table = try? MarkdownCellTable.parse(input) else { throw ClipboardRecipeError.notATable }
            return table.tsv
        case .sortedLines:
            return sortedUniqueLines(input)
        case .prettyJSON:
            return try prettyJSON(input)
        }
    }

    // MARK: Characters

    /// Zero-width spaces, the soft hyphen, the byte-order mark and the
    /// text-direction overrides (the "Trojan Source" characters). The zero-width
    /// joiner and non-joiner stay: emoji sequences and several scripts need them.
    static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF, 0x00AD:
            return true
        default:
            return scalar.properties.generalCategory == .control && scalar != "\n" && scalar != "\t"
        }
    }

    static func removeHiddenCharacters(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !isHidden(scalar) { scalars.append(scalar) }
        return String(scalars)
    }

    static func normalizeLineEndings(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    static func collapseSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: "[\t \u{00A0}\u{3000}]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
    }

    // MARK: HTML

    static func removeHTMLTags(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "(?is)<(script|style)\\b[^>]*>.*?</\\1\\s*>", with: "",
                                             options: .regularExpression)
        result = result.replacingOccurrences(of: "(?i)<br\\s*/?>|</(p|div|li|tr|h[1-6]|blockquote|section|article)\\s*>",
                                             with: "\n", options: .regularExpression)
        // A tag is "<name …>" or "</name>"; "a < b" and "x<3" stay.
        return result.replacingOccurrences(of: "</?[a-zA-Z][a-zA-Z0-9:-]*(\\s[^<>]*)?/?>|<![^<>]*>", with: "",
                                           options: .regularExpression)
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "ndash": "–", "mdash": "—", "hellip": "…", "copy": "©", "reg": "®", "trade": "™",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "bull": "•", "middot": "·",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var output = ""
        output.reserveCapacity(text.count)
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            guard character == "&", let end = text[index...].prefix(12).firstIndex(of: ";") else {
                output.append(character)
                index = text.index(after: index)
                continue
            }
            let body = text[text.index(after: index)..<end]
            var decoded: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                decoded = UInt32(body.dropFirst(2), radix: 16).flatMap { Unicode.Scalar($0) }.map { String($0) }
            } else if body.hasPrefix("#") {
                decoded = UInt32(body.dropFirst()).flatMap { Unicode.Scalar($0) }.map { String($0) }
            } else {
                decoded = namedEntities[body.lowercased()]
            }
            if let decoded {
                output += decoded
                index = text.index(after: end)
            } else {
                output.append(character)
                index = text.index(after: index)
            }
        }
        return output
    }

    // MARK: Links

    /// Parameter names that only say where a click came from.
    static let trackerNames: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "igshid",
        "_hsenc", "_hsmi", "mkt_tok", "yclid", "twclid", "ttclid", "rb_clickid", "s_cid", "vero_id",
        "oly_enc_id", "oly_anon_id", "wickedid", "zanpid", "ref_src", "ref_url",
    ]

    static func isTracker(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("utm_") || trackerNames.contains(lower)
    }

    /// Every http(s) link in the text loses its tracking parameters; the rest
    /// of the text and every other parameter stay as they were.
    static func stripTrackers(in text: String) -> String {
        guard let detector = try? NSRegularExpression(pattern: "https?://[^\\s<>\"']+", options: [.caseInsensitive]) else {
            return text
        }
        let source = text as NSString
        let matches = detector.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let output = NSMutableString(string: text)
        for match in matches.reversed() {
            let (link, tail) = peelTrailingPunctuation(source.substring(with: match.range))
            let cleaned = cleanURL(link)
            if cleaned != link { output.replaceCharacters(in: match.range, with: cleaned + tail) }
        }
        return output as String
    }

    static func cleanURL(_ string: String) -> String {
        guard var components = URLComponents(string: string),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              // 9.3.1: as they are written. Decoded and written again, %2B in
              // a token or a phone number became a bare +, which means a space.
              let items = components.percentEncodedQueryItems, !items.isEmpty else { return string }
        let kept = items.filter { !isTracker($0.name.removingPercentEncoding ?? $0.name) }
        guard kept.count != items.count else { return string }
        components.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        return components.string ?? string
    }

    /// "(see https://a.b/c)." keeps its ")" and "." outside the link.
    private static func peelTrailingPunctuation(_ candidate: String) -> (String, String) {
        var core = candidate
        var tail = ""
        while let last = core.last {
            if ".,;:!?".contains(last) {
                tail.insert(last, at: tail.startIndex)
                core.removeLast()
                continue
            }
            let pairs: [Character: Character] = [")": "(", "]": "[", "}": "{"]
            if let open = pairs[last], core.filter({ $0 == last }).count > core.filter({ $0 == open }).count {
                tail.insert(last, at: tail.startIndex)
                core.removeLast()
                continue
            }
            break
        }
        return (core, tail)
    }

    static func markdownLink(from raw: String) -> String? {
        let link = stripTrackers(in: raw.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !link.contains(where: \.isWhitespace), let url = URL(string: link),
              let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        let label: String
        if let host = url.host, !host.isEmpty {
            label = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        } else {
            label = link.replacingOccurrences(of: "mailto:", with: "")
        }
        return markdownLink(label: label, destination: link)
    }

    /// Paste As and Text Actions must quote literal labels and URL delimiters alike.
    public static func markdownLink(label: String, destination link: String) -> String {
        let escaped = label.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
        let destination = link.contains("(") || link.contains(")") ? "<\(link)>" : link
        return "[\(escaped)](\(destination))"
    }

    // MARK: Lines and JSON

    /// A to Z (numbers in numeric order, case ignored), one of each line; a
    /// final line break stays if there was one. Empty lines go.
    static func sortedUniqueLines(_ text: String) -> String {
        let normalized = normalizeLineEndings(text)
        let trailing = normalized.hasSuffix("\n")
        var seen = Set<String>()
        let lines = normalized.components(separatedBy: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .filter { seen.insert($0).inserted }
            .enumerated()
            .sorted { lhs, rhs in
                // No locale: the POSIX collation orders by code point and
                // ignores .caseInsensitive ("Item" came before "apple").
                let order = lhs.element.compare(rhs.element, options: [.caseInsensitive, .numeric])
                return order == .orderedSame ? lhs.offset < rhs.offset : order == .orderedAscending
            }
            .map(\.element)
        return lines.joined(separator: "\n") + (trailing && !lines.isEmpty ? "\n" : "")
    }

    static func prettyJSON(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[",
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(object),
              let output = try? JSONSerialization.data(withJSONObject: object,
                                                       options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: output, encoding: .utf8) else { throw ClipboardRecipeError.notJSON }
        return string
    }
}
