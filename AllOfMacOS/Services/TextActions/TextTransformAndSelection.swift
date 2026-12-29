import AOMCore
import AppKit
import ApplicationServices

/// Rewrites shared by Transform Selected Text and Transform Clipboard Text.
enum TextTransform: String, CaseIterable, Identifiable {
    case uppercase, lowercase, titleCase, sentenceCase
    case trimWhitespace, collapseSpaces, removeLineBreaks
    case camelCase, snakeCase, kebabCase
    case urlEncode, urlDecode
    case sortLines, reverseLines, removeDuplicateLines
    case plainText
    /// 7.22: dkssud ↔ 안녕 (the 2-set Korean layout).
    case koreanEnglishLayout

    var title: String {
        switch self {
        case .uppercase: return "UPPER CASE"
        case .lowercase: return "lower case"
        case .titleCase: return "Title Case"
        case .sentenceCase: return "Sentence case"
        case .trimWhitespace: return "Trim Whitespace"
        case .collapseSpaces: return "Collapse Repeated Spaces"
        case .removeLineBreaks: return "Join Lines"
        case .camelCase: return "camelCase"
        case .snakeCase: return "snake_case"
        case .kebabCase: return "kebab-case"
        case .urlEncode: return "URL Encode"
        case .urlDecode: return "URL Decode"
        case .sortLines: return "Sort Lines"
        case .reverseLines: return "Reverse Lines"
        case .removeDuplicateLines: return "Remove Duplicate Lines"
        case .plainText: return "Plain Text (remove formatting)"
        case .koreanEnglishLayout: return "Fix Korean/English Typing (dkssud ↔ 안녕)"
        }
    }

    /// RFC 3986 unreserved characters; everything else is percent-encoded.
    static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    func apply(_ text: String, locale: Locale = .current) -> String {
        switch self {
        case .uppercase: return text.uppercased(with: locale)
        case .lowercase: return text.lowercased(with: locale)
        case .titleCase: return text.capitalized(with: locale)
        case .sentenceCase: return Self.sentenceCased(text, locale: locale)
        case .trimWhitespace: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .collapseSpaces: return Self.collapsingSpaces(text)
        case .removeLineBreaks: return Self.joiningLines(text)
        case .camelCase:
            let words = Self.words(text)
            guard let first = words.first else { return text }
            return first.lowercased(with: locale)
                + words.dropFirst().map { $0.lowercased(with: locale).capitalized(with: locale) }.joined()
        case .snakeCase, .kebabCase:
            let words = Self.words(text)
            guard !words.isEmpty else { return text }
            return words.map { $0.lowercased(with: locale) }.joined(separator: self == .snakeCase ? "_" : "-")
        case .urlEncode: return text.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? text
        case .urlDecode: return text.removingPercentEncoding ?? text
        case .sortLines:
            return Self.mapLines(text) { $0.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
        case .reverseLines: return Self.mapLines(text) { $0.reversed() }
        case .removeDuplicateLines:
            return Self.mapLines(text) { lines in
                var seen = Set<String>()
                return lines.filter { seen.insert($0).inserted }
            }
        case .plainText: return text
        case .koreanEnglishLayout: return HangulLayoutConverter.convert(text)
        }
    }

    /// Words for the naming styles: split on anything that is not a letter or
    /// digit, and on a lower-to-upper case change ("fileName" → file, Name).
    static func words(_ text: String) -> [String] {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for character in text {
            if character.isLetter || character.isNumber {
                if let previous, !current.isEmpty, previous.isLowercase || previous.isNumber, character.isUppercase {
                    words.append(current); current = ""
                }
                current.append(character)
            } else if !current.isEmpty {
                words.append(current); current = ""
            }
            previous = character
        }
        if !current.isEmpty { words.append(current) }
        return words
    }

    static func sentenceCased(_ text: String, locale: Locale) -> String {
        var result = ""
        var capitalizeNext = true
        for character in text.lowercased(with: locale) {
            if capitalizeNext, character.isLetter {
                result += String(character).uppercased(with: locale)
                capitalizeNext = false
                continue
            }
            result.append(character)
            if ".!?".contains(character) || character.isNewline { capitalizeNext = true }
            else if character.isNumber { capitalizeNext = false }
        }
        return result
    }

    static func collapsingSpaces(_ text: String) -> String {
        var result = ""
        var lastWasSpace = false
        for character in text {
            let isSpace = character == " " || character == "\t"
            if isSpace && lastWasSpace { continue }
            result.append(isSpace ? " " : character)
            lastWasSpace = isSpace
        }
        return result
    }

    static func joiningLines(_ text: String) -> String {
        lines(text).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Applies a line operation while keeping one trailing line break in place,
    /// so sorting "b\na\n" gives "a\nb\n" rather than a leading empty line.
    static func mapLines(_ text: String, _ transform: ([String]) -> [String]) -> String {
        var all = lines(text)
        let trailingBreak = all.count > 1 && all.last == ""
        if trailingBreak { all.removeLast() }
        return transform(all).joined(separator: "\n") + (trailingBreak ? "\n" : "")
    }
}

// MARK: - Selected text

enum TextActionSupport {
    static let defaultSearchURL = "https://www.google.com/search?q={query}"
    static let searchPresets: [(name: String, url: String)] = [
        ("Google", defaultSearchURL),
        ("DuckDuckGo", "https://duckduckgo.com/?q={query}"),
        ("Naver", "https://search.naver.com/search.naver?query={query}"),
        ("Wikipedia", "https://en.wikipedia.org/w/index.php?search={query}"),
        ("Apple Developer", "https://developer.apple.com/search/?q={query}"),
        ("GitHub", "https://github.com/search?q={query}")
    ]

    /// Any URL scheme works (custom app schemes too); `{query}` is required.
    static func isValidSearchTemplate(_ template: String) -> Bool {
        guard template.contains("{query}"), !template.contains(where: \.isWhitespace) else { return false }
        return URL(string: template.replacingOccurrences(of: "{query}", with: "x"))?.scheme?.isEmpty == false
    }

    static func searchURL(template: String, query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isValidSearchTemplate(template),
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: TextTransform.unreserved) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{query}", with: encoded))
    }

    /// Workflow variables hold at most 512 characters.
    static func variableValue(_ text: String) -> String { String(text.prefix(512)) }
}

@MainActor
enum SelectedTextReader {
    /// Accessibility first, which has no clipboard side effects; ⌘C otherwise.
    static func read(_ completion: @escaping (String?) -> Void) {
        read(isCancelled: { false }, completion)
    }

    static func read(isCancelled: @escaping () -> Bool, _ completion: @escaping (String?) -> Void) {
        guard !isCancelled() else { completion(nil); return }
        resolve(accessibilitySelection(), isCancelled: isCancelled,
                copy: { copySelection(isCancelled: isCancelled, $0) }, completion)
    }

    static func resolve(_ selection: String?, isCancelled: @escaping () -> Bool,
                        copy: (@escaping (String?) -> Void) -> Void, _ completion: @escaping (String?) -> Void) {
        guard !isCancelled() else { completion(nil); return }
        if let selection, !selection.isEmpty { completion(selection); return }
        // A copy already sent must still restore the snapshot and release
        // suppression, but its answer no longer belongs to a live action.
        copy { text in completion(isCancelled() ? nil : text) }
    }

    static func accessibilitySelection() -> String? {
        guard AXIsProcessTrusted(), let focused = AOMAX.focusedElement(timeout: 0.25) else { return nil }
        return AOMAX.string(focused, kAXSelectedTextAttribute)
    }

    // On the main thread only, like everything here.
    nonisolated(unsafe) private static var isCopying = false

    /// Pure: whether what is on the clipboard now can be the answer to the ⌘C.
    nonisolated static func isAnswer(types: [NSPasteboard.PasteboardType], asked: pid_t?, front: pid_t?) -> Bool {
        front == asked && !types.contains(.init("com.apple.is-remote-clipboard"))
    }

    /// For apps that do not expose AXSelectedText (many Electron apps and web
    /// views): press ⌘C, read the string, then put the user's clipboard back.
    /// AOM's own history is paused around the probe so neither write is kept.
    static func copySelection(_ completion: @escaping (String?) -> Void) {
        copySelection(isCancelled: { false }, completion)
    }

    private static func copySelection(isCancelled: @escaping () -> Bool, _ completion: @escaping (String?) -> Void) {
        let pasteboard = NSPasteboard.general
        // One at a time: a second one would take the first one's copy for the
        // user's clipboard.
        guard !isCopying else { completion(nil); return }
        isCopying = true
        let asked = NSWorkspace.shared.frontmostApplication?.processIdentifier
        PasteboardSnapshot.capture(pasteboard) { snapshot in
            guard let snapshot, !isCancelled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == asked else {
                isCopying = false
                completion(nil); return
            }
            let before = pasteboard.changeCount
            // 7.27: a counted hold, so the user's own pause is never touched.
            let release = ClipboardStore.shared.beginInternalSuppression()
            // 9.6.2: the clipboard is put back over the answer to this ⌘C and
            // nothing else. A copy that came from another device or after the
            // front app changed is the user's own: it stays, and isn't used.
            func finish(_ text: String?, answer: Int? = nil) {
                if let answer, pasteboard.changeCount == answer { snapshot.restore(to: pasteboard) }
                release()
                isCopying = false
                completion(text)
            }
            guard SyntheticInput.key(8, flags: .maskCommand) else { finish(nil); return }
            var attempts = 0
            func poll() {
                let change = pasteboard.changeCount
                if change != before {
                    guard isAnswer(types: pasteboard.types ?? [], asked: asked,
                                   front: NSWorkspace.shared.frontmostApplication?.processIdentifier) else { finish(nil); return }
                    let text = pasteboard.string(forType: .string)
                    // 9.3.1: an app empties the clipboard before it writes. A
                    // look in between found no text and put the old clipboard
                    // back, and what the app then wrote stayed there.
                    if text != nil || pasteboard.types?.isEmpty == false {
                        // Something newer came between the two looks.
                        finish(pasteboard.changeCount == change ? text : nil, answer: change)
                        return
                    }
                }
                attempts += 1
                guard attempts < 15 else { finish(nil, answer: change == before ? nil : change); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { poll() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { poll() }
        }
    }
}
