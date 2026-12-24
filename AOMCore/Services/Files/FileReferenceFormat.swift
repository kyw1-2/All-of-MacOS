import AppKit
import Foundation

/// 8.13 (feature spec E22, after ForkLift's Copy Path variants): the ways a
/// file's location is written for the place it is going — a Terminal, a
/// document, a chat. Copy Path keeps writing the plain path; Copy Path As
/// offers the rest. Nothing on disk is read or changed.
public enum FileReferenceFormat: String, CaseIterable, Identifiable, Sendable {
    case path
    case homeRelative
    case fileURL
    case shellQuoted
    case markdownLink

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .path: return "Path"
        case .homeRelative: return "Path with ~"
        case .fileURL: return "File URL"
        case .shellQuoted: return "Quoted for Terminal"
        case .markdownLink: return "Markdown Link"
        }
    }

    /// One example, for the menu item's help.
    public var example: String {
        switch self {
        case .path: return "/Users/me/My File.txt"
        case .homeRelative: return "~/My File.txt"
        case .fileURL: return "file:///Users/me/My%20File.txt"
        case .shellQuoted: return "'/Users/me/My File.txt'"
        case .markdownLink: return "[My File.txt](file:///Users/me/My%20File.txt)"
        }
    }
}

public enum FileReferenceFormatter {
    public static func string(for url: URL, format: FileReferenceFormat, home: String = NSHomeDirectory()) -> String {
        let path = url.isFileURL ? url.standardizedFileURL.path : url.path
        switch format {
        case .path:
            return path
        case .homeRelative:
            return abbreviate(path, home: home)
        case .fileURL:
            return url.isFileURL ? url.standardizedFileURL.absoluteString : url.absoluteString
        case .shellQuoted:
            return shellQuote(path)
        case .markdownLink:
            let name = url.lastPathComponent.isEmpty ? path : url.lastPathComponent
            let label = name.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
            // 9.3.1: a ")" in the address ended the link there ("Report (1).pdf").
            let destination = (url.isFileURL ? url.standardizedFileURL.absoluteString : url.absoluteString)
                .replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
            return "[\(label)](\(destination))"
        }
    }

    /// Several files: one per line, except Terminal arguments, which go on one
    /// line separated by spaces so they paste as one command's arguments.
    public static func string(for urls: [URL], format: FileReferenceFormat, home: String = NSHomeDirectory()) -> String {
        urls.map { string(for: $0, format: format, home: home) }
            .joined(separator: format == .shellQuoted ? " " : "\n")
    }

    /// POSIX single quotes: everything inside is literal ($, `, !, spaces,
    /// new lines); a quote in the name is closed, escaped and reopened.
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// "~/x" only for paths inside the home folder; "/Users/meow" is not
    /// inside "/Users/me".
    public static func abbreviate(_ path: String, home: String) -> String {
        let base = home.hasSuffix("/") ? String(home.dropLast()) : home
        guard !base.isEmpty else { return path }
        if path == base { return "~" }
        if path.hasPrefix(base + "/") { return "~" + path.dropFirst(base.count) }
        return path
    }
}

extension FilesFileActions {
    /// Copy Path As: the chosen format on the general pasteboard as text.
    @MainActor
    public static func copyPaths(_ urls: [URL], as format: FileReferenceFormat) {
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(FileReferenceFormatter.string(for: urls, format: format), forType: .string)
    }
}
