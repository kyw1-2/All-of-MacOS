import AppKit
import Foundation

/// How a copied item's words are drawn where it shows as itself (9.4).
public enum AOMClipWords {
    /// The first lines without the empty ones around them: a copy from a page
    /// often opens with several.
    public static func opening(_ text: String, limit: Int = 600) -> String {
        String(text.prefix(limit * 2).drop { $0.isWhitespace }.prefix(limit))
    }

    /// Without the empty lines in it: a row three lines high spent one of them
    /// on the gap after a heading (9.9).
    public static func closed(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
    }

    /// Lines that end or stand as code does. Prose with a semicolon in it is
    /// not code: more than a third of the lines have to be.
    public static func looksLikeCode(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", maxSplits: 24, omittingEmptySubsequences: true).prefix(24).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.isEmpty else { return false }
        let starts = ["$ ", "func ", "let ", "var ", "import ", "#include", "def ", "class ", "return ", "if (", "for (", "const ", "SELECT ", "<", "git ", "sudo ", "brew ", "cd ", "//", "@"]
        let ends = ["{", "}", ";", ");", "};", ",", "\\", "=>", "/>"]
        let code = lines.filter { line in starts.contains { line.hasPrefix($0) } || ends.contains { line.hasSuffix($0) && line.count > 1 || line == $0 } }.count
        return Double(code) / Double(lines.count) > 1.0 / 3
    }

    /// "developer.apple.com" of a link.
    public static func site(_ link: String?) -> String? {
        guard let link = link?.trimmingCharacters(in: .whitespacesAndNewlines), let host = URL(string: link)?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// The way to the page on its site, "design/human-interface-guidelines";
    /// nil for the site's own page.
    public static func way(_ link: String?) -> String? {
        guard let link = link?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: link), url.host() != nil else { return nil }
        let way = (url.path(percentEncoded: false) + (url.query(percentEncoded: false).map { "?" + $0 } ?? ""))
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return way.isEmpty ? nil : way
    }

    /// Whether white words read better on a colour than black ones.
    public static func prefersWhite(on color: NSColor) -> Bool {
        guard let rgb = color.usingColorSpace(.sRGB) else { return true }
        let ink = AOMRGB(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        return AOMColorMath.contrast(AOMRGB(1, 1, 1), ink) >= AOMColorMath.contrast(AOMRGB(0, 0, 0), ink)
    }
}
