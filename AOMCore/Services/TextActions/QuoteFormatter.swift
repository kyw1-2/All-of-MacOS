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
    /// The text, a blank line, then title and address. Without both, the text alone.
    public static func text(_ body: String, title: String, address: String, as format: QuoteFormat) -> String { body }

    /// Whether a typed address can stand as a source: http(s), a host, no user name.
    public static func isAddress(_ text: String) -> Bool { false }

    /// A page's address as a source; nil when it can't be one.
    public static func source(title: String, url: String) -> QuoteSource? { nil }
}
