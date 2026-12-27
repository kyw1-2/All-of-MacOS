import Foundation

/// 9.8 (Copy with Source): where a selection came from.
public struct QuoteSource: Equatable, Sendable {
    public var title: String
    /// http(s) without query and fragment; empty for a document on this Mac.
    public var address: String
    /// The whole address when something was left out of `address`.
    public var whole: String?

    public init(title: String, address: String = "", whole: String? = nil) {
        self.title = title
        self.address = address
        self.whole = whole
    }
}

public enum QuoteFormat: String, CaseIterable, Codable, Sendable {
    case plain, markdown

    public var title: String { self == .plain ? "Plain Text" : "Markdown" }
}

public enum QuoteFormatter {
    public static func text(_ body: String, title: String, address: String, as format: QuoteFormat) -> String {
        let label = line(title)
        let link = isAddress(address) ? address : ""
        guard !label.isEmpty || !link.isEmpty else { return body }
        if format == .plain {
            return body + "\n\n" + [label, link].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        let quote = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.isEmpty ? ">" : "> " + escape(String($0)) }.joined(separator: "\n")
        let name = escape(label.isEmpty ? link : label)
        let destination = link.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return quote + "\n\n— " + (link.isEmpty ? name : "[\(name)](\(destination))")
    }

    private static func line(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func escape(_ text: String) -> String {
        var result = ""
        for c in text {
            if "\\{}[]()*_#\u{60}<>!|~&".contains(c) || (result.isEmpty && "-+=".contains(c)) {
                result.append("\\")
            }
            result.append(c)
        }
        return result
    }

    public static func isAddress(_ text: String) -> Bool {
        guard !text.contains("\\"),
              text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: text, encodingInvalidCharacters: false),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, host != ".", !host.contains("@"),
              host.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              parts.user == nil, parts.password == nil else { return false }
        return parts.port.map { (1...65535).contains($0) } ?? true
    }

    public static func source(title: String, url: String) -> QuoteSource? {
        guard isAddress(url) else { return nil }
        let base = String(url.prefix { $0 != "?" && $0 != "#" })
        let name = line(title)
        // An untitled page can have its address as its title.
        return QuoteSource(title: name.contains(url) && base != url ? "" : name,
                           address: base, whole: base == url ? nil : url)
    }
}
