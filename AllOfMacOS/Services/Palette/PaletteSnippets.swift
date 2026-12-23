import Foundation

// AOM 7.2 (Oracle report 05 §3-F, checked against the code): AOM already
// expands typed abbreviations — Automation's "Typed String" trigger with a
// replacement (espanso-style, KeyboardMonitor + TypedStringEngine). What was
// missing is Raycast's Snippets in the launcher: find one by its keyword or
// text, paste it into the app in front, and make a new one from the
// clipboard without opening the editor. A launcher snippet is that same
// trigger, so it also expands as you type.

enum PaletteSnippets {
    struct Snippet: Identifiable, Hashable {
        let id: UUID
        let abbreviation: String
        let text: String
        let name: String
        let isEnabled: Bool
        /// 7.3: placeholders on (TypedStringSpec.syntax).
        var syntax: Int? = nil

        var usesPlaceholders: Bool { syntax == SnippetTemplate.currentSyntax }

        /// The snippet a typed string that types text is; nil for any other
        /// automation.
        init?(_ trigger: Trigger) {
            guard case .typedString(let spec) = trigger.input, !spec.replacement.isEmpty else { return nil }
            id = trigger.id
            abbreviation = spec.abbreviation
            text = spec.replacement
            name = trigger.name.hasPrefix(namePrefix) ? String(trigger.name.dropFirst(namePrefix.count)) : trigger.name
            isEnabled = trigger.isEnabled
            syntax = spec.syntax
        }
    }

    static let namePrefix = "Snippet: "

    /// Pure: the preset's typed strings that type text.
    static func snippets(in triggers: [Trigger]) -> [Snippet] {
        triggers.compactMap(Snippet.init)
            .sorted { $0.abbreviation.localizedStandardCompare($1.abbreviation) == .orderedAscending }
    }

    /// Pure: why `abbreviation` can't be used, or nil. Two to 32 characters
    /// without spaces, not taken by another typed string.
    static func problem(with abbreviation: String, existing triggers: [Trigger]) -> String? {
        let text = abbreviation.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { return "Type a keyword of at least two characters, such as ;sig" }
        guard text.count <= 32 else { return "Keep the keyword to 32 characters" }
        guard !text.contains(where: \.isWhitespace) else { return "A keyword has no spaces" }
        // The matcher ignores case, so ";Ab" and ";ab" are one keyword (7.3, Codex probe).
        let taken = triggers.contains { trigger in
            if case .typedString(let spec) = trigger.input { return spec.abbreviation.caseInsensitiveCompare(text) == .orderedSame }
            return false
        }
        return taken ? "“\(text)” is already a typed string" : nil
    }

    /// A typed-string trigger that types `text` after `abbreviation`.
    static func trigger(abbreviation: String, text: String, placeholders: Bool = false) -> Trigger {
        let keyword = abbreviation.trimmingCharacters(in: .whitespaces)
        let firstLine = text.split(separator: "\n").first.map { String($0.prefix(40)) } ?? keyword
        return Trigger(name: namePrefix + firstLine, input: .typedString(TypedStringSpec(abbreviation: keyword, replacement: text,
                                                                                         syntax: placeholders ? SnippetTemplate.currentSyntax : nil)))
    }

    /// What a snippet would insert now, or what is wrong with it and where.
    struct Preview: Equatable {
        var text = ""
        var problem: String?
        /// One or the other, on one line: the first, and how many follow it.
        var line: String {
            let lines = (problem ?? text).split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count > 1, let first = lines.first else { return problem ?? text }
            return "\(first) · \(lines.count - 1) more line\(lines.count == 2 ? "" : "s")"
        }
    }

    /// 7.3: the snippet test — what it would insert now, or what is wrong
    /// with the template and where.
    static func preview(_ snippet: Snippet, arguments: [String: String] = [:]) -> Preview {
        preview(text: snippet.text, syntax: snippet.syntax, arguments: arguments)
    }

    /// Missing fields show as ‹name›, the clipboard as [clipboard], the
    /// cursor as ▏; choices and sections not answered yet show their defaults.
    static func preview(text: String, syntax: Int?, arguments: [String: String] = [:], now: Date = Date()) -> Preview {
        guard syntax == SnippetTemplate.currentSyntax else { return Preview(text: text) }
        return preview(SnippetTemplate.parse(text), arguments: arguments, now: now)
    }

    /// The same for a template that has been read.
    static func preview(_ template: Result<[SnippetToken], SnippetTemplateError>, arguments: [String: String] = [:],
                        now: Date = Date()) -> Preview {
        switch template {
        case .success(let tokens):
            var filled = arguments
            for name in SnippetTemplate.argumentNames(tokens) where (filled[name] ?? "").isEmpty { filled[name] = "‹\(name)›" }
            let render = SnippetTemplate.render(tokens, context: .init(now: now, clipboard: { "[clipboard]" }, arguments: filled))
            var shown = render.text
            if let after = render.charactersAfterCursor { shown.insert("▏", at: shown.index(shown.endIndex, offsetBy: -after)) }
            return Preview(text: shown)
        case .failure(let error):
            return Preview(problem: "\(error.message) (at character \(error.offset + 1))")
        }
    }
}
