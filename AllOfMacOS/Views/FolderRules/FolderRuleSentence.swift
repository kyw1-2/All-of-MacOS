import AOMCore
import Foundation

/// 9.4: a rule as one sentence. "For each item in Inbox, if its name contains
/// “invoice” and it is a PDF, move it to ~/Invoices and tag it “Paid”."
enum FolderRuleSentence {
    private typealias Part = AutomationSentence.Part

    /// More of either would be a paragraph.
    static let most = 5

    static func parts(_ rule: FolderRule, folder: String?) -> [AutomationSentence.Part] {
        var parts = [words("For each item in"), Part(kind: .step(rule.folderID), text: folder ?? "its folder", mark: ",")]
        if rule.conditions.isEmpty {
            parts.append(words("with no condition yet", ","))
        } else {
            parts.append(words(rule.match == .none ? "unless" : "if"))
            parts += list(rule.conditions.map { ($0.id, condition($0)) }, joiner: rule.match == .all ? "and" : "or")
            parts[parts.count - 1].mark = ","
        }
        parts += rule.actions.isEmpty ? [words("nothing happens yet")] : list(rule.actions.map { ($0.id, action($0)) }, joiner: "and")
        parts[parts.count - 1].mark = "."
        return parts
    }

    private static func words(_ text: String, _ mark: String = "") -> Part { Part(kind: .words, text: text, mark: mark) }

    private static func list(_ all: [(id: UUID, text: String)], joiner: String) -> [Part] {
        // One too many is said, not counted.
        let shown = all.count <= most + 1 ? all : Array(all.prefix(most))
        var parts: [Part] = []
        for (index, item) in shown.enumerated() {
            let isLast = index == shown.count - 1 && shown.count == all.count
            if index > 0, isLast { parts.append(words(joiner)) }
            parts.append(Part(kind: .step(item.id), text: item.text, mark: index < shown.count - 2 || (index < shown.count - 1 && shown.count < all.count) ? "," : ""))
        }
        if shown.count < all.count { parts.append(words("\(joiner) \(all.count - shown.count) more")) }
        return parts
    }

    private static func quoted(_ values: [String], _ joiner: String, _ quotes: Bool = true) -> String {
        let values = values.map { quotes ? "“\($0)”" : $0 }
        guard let last = values.last else { return "…" }
        return values.count == 1 ? last : values.dropLast().joined(separator: ", ") + " \(joiner) " + last
    }

    static func condition(_ condition: FolderRuleCondition) -> String {
        let no = condition.comparison.isNegative
        let values = quoted(condition.cleanValues, "or")
        let time = "\(condition.amount.formatted()) \(condition.timeUnit.title(condition.amount))"
        func when(_ verb: String) -> String {
            condition.comparison == .olderThan ? "it was \(verb) more than \(time) ago" : "it was \(verb) in the last \(time)"
        }
        switch condition.attribute {
        case .name:
            if condition.comparison == .matchesRegex { return "its name matches the pattern \(condition.pattern)" }
            return "its name \(no && condition.comparison == .doesNotContain ? "doesn't contain" : condition.comparison.title) \(values)"
        case .fileExtension:
            return "its extension \(no ? "isn't" : "is") \(quoted(condition.cleanValues, "or", false))"
        case .kind: return "it \(no ? "isn't" : "is") \(aKind(condition.kind))"
        case .dateAdded: return when("added")
        case .dateCreated: return when("made")
        case .dateModified: return when("changed")
        case .dateLastOpened: return when("opened")
        case .size: return "it is \(condition.comparison == .lessThan ? "smaller" : "larger") than \(condition.amount.formatted()) \(condition.sizeUnit.rawValue)"
        case .downloadedFrom: return "it \(no ? "didn't come" : "came") from \(values)"
        case .tags: return "it \(no ? "doesn't have" : "has") the tag \(values)"
        case .pdfText: return "its first page \(no ? "doesn't say" : "says") \(values)"
        }
    }

    private static func aKind(_ kind: FolderRuleKind) -> String {
        switch kind {
        case .image: "an image"
        case .screenshot: "a screenshot"
        case .movie: "a movie"
        case .audio: "a sound"
        case .pdf: "a PDF"
        case .archive: "an archive"
        case .diskImage: "a disk image"
        case .installerPackage: "an installer package"
        case .document: "a document"
        case .folder: "a folder"
        case .application: "an app"
        }
    }

    static func action(_ action: FolderRuleAction) -> String {
        let original = action.trashOriginal ? " and trash the original" : ""
        switch action.kind {
        case .move, .copy:
            let verb = action.kind == .move ? "move it to" : "copy it to"
            guard !action.folderPath.isEmpty else { return "\(verb) a folder" }
            let base = FolderRulesSafety.display(URL(fileURLWithPath: (action.folderPath as NSString).expandingTildeInPath))
            return "\(verb) \(action.subfolderPattern.isEmpty ? base : base + "/" + action.subfolderPattern)"
        case .rename: return action.pattern.isEmpty ? "rename it" : "rename it to “\(action.pattern)”"
        case .addTags:
            let tags = action.tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return tags.isEmpty ? "tag it" : "tag it \(quoted(tags, "and"))"
        case .setColorLabel:
            return action.colorLabel == .none ? "take its color label off" : "give it the \(action.colorLabel.title.lowercased()) label"
        case .moveToTrash: return "move it to the Trash"
        case .compress: return "compress it" + original
        case .extract: return "extract it" + original
        case .optimizeImage: return "make its picture smaller"
        case .installApp: return "install its app"
        case .openWith:
            return action.appPath.isEmpty ? "open it" : "open it with \(URL(fileURLWithPath: action.appPath).deletingPathExtension().lastPathComponent)"
        case .notify: return "show a notification"
        case .runAutomation: return action.automationName.isEmpty ? "run an automation" : "run “\(action.automationName)”"
        case .runShortcut:
            let name = action.shortcutName.trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? "run a shortcut" : "run the shortcut “\(name)”"
        }
    }
}
