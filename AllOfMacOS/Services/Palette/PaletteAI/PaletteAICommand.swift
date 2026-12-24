import AppKit
import Combine

/// Raycast's AI Commands on the selected text ({selection}).
struct PaletteAICommand: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let template: String
    var aliases: [String] = []

    static let all: [PaletteAICommand] = [
        .init(id: "ai.summarize", title: "Summarize Selection", symbol: "text.append",
              template: "Summarize this in three short bullet points, in the language it is written in:\n\n\"\"\"\n{selection}\n\"\"\"",
              aliases: ["summarize", "요약"]),
        .init(id: "ai.fix", title: "Fix Spelling and Grammar", symbol: "textformat.abc",
              template: "Fix spelling and grammar. Keep the meaning, tone and language. Reply with the corrected text only:\n\n\"\"\"\n{selection}\n\"\"\"",
              aliases: ["fix spelling", "grammar", "맞춤법"]),
        .init(id: "ai.english", title: "Translate Selection to English", symbol: "character.bubble",
              template: "Translate into natural English. Reply with the translation only:\n\n\"\"\"\n{selection}\n\"\"\"",
              aliases: ["translate english", "영어로", "영어 번역"]),
        .init(id: "ai.korean", title: "Translate Selection to Korean", symbol: "character.bubble.fill",
              template: "Translate into natural Korean. Reply with the translation only:\n\n\"\"\"\n{selection}\n\"\"\"",
              aliases: ["translate korean", "한국어로", "한글 번역", "번역"]),
        .init(id: "ai.explain", title: "Explain Selection", symbol: "questionmark.bubble",
              template: "Explain this clearly and briefly (code: what it does and any bug you see):\n\n\"\"\"\n{selection}\n\"\"\"",
              aliases: ["explain", "설명"]),
        .init(id: "ai.clipboard", title: "Ask AI About the Clipboard", symbol: "doc.on.clipboard",
              template: "Help me with this (summarize it if it's long):\n\n\"\"\"\n{clipboard}\n\"\"\"",
              aliases: ["clipboard ai", "클립보드 질문"]),
    ]

    var needsSelection: Bool { template.contains("{selection}") }

    /// Pure: the prompt with its placeholders filled, nil when one is empty.
    /// 9.3.1: only the template's own. Selected text that holds the word
    /// "{clipboard}" (a script, a template) had the clipboard put into it.
    static func fill(_ template: String, selection: String?, clipboard: String?) -> String? {
        func usable(_ text: String?) -> String? {
            text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
        let selected = usable(selection), copied = usable(clipboard)
        if template.contains("{selection}"), selected == nil { return nil }
        if template.contains("{clipboard}"), copied == nil { return nil }
        return template.components(separatedBy: "{selection}")
            .map { $0.replacingOccurrences(of: "{clipboard}", with: copied ?? "") }
            .joined(separator: selected ?? "")
    }

    /// The front app's selected text through Accessibility, never from a
    /// password field. Off the main thread (AX can stall).
    static func selectedText(in app: NSRunningApplication?) async -> String? {
        guard let pid = app?.processIdentifier, AXIsProcessTrusted() else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> String? in
            guard let read = TextSelectionReader.readAttributes(pid: pid) else { return nil }
            let attributes = read.attributes
            if TextActionsGate.isPasswordField(role: attributes.role, subrole: attributes.subrole) { return nil }
            return attributes.selectedText
        }.value
    }
}
