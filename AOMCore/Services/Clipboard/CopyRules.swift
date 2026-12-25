import Foundation

/// 9.5: what happens to a copy by itself when it is made: a Paste Recipe
/// rewrites its text, an automation gets it, or both. The conditions are those
/// of a pinboard's Smart Rules.
public struct CopyRule: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var isEnabled: Bool
    /// `true`: every condition must pass. `false`: one is enough.
    public var matchAll: Bool
    public var conditions: [SmartPinboardCondition]
    /// The Paste Recipe that rewrites the text.
    public var recipeID: UUID?
    /// The automation that runs afterwards, and its name for when it is gone.
    public var automationID: UUID?
    public var automationName: String

    public init(id: UUID = UUID(), name: String, isEnabled: Bool = true, matchAll: Bool = true, conditions: [SmartPinboardCondition],
                recipeID: UUID? = nil, automationID: UUID? = nil, automationName: String = "") {
        (self.id, self.name, self.isEnabled, self.matchAll, self.conditions) = (id, name, isEnabled, matchAll, conditions)
        (self.recipeID, self.automationID, self.automationName) = (recipeID, automationID, automationName)
    }

    /// Its conditions as the engine of the pinboards' rules reads them.
    public var test: SmartPinboardRule {
        SmartPinboardRule(id: id, name: name, boardID: id, isEnabled: isEnabled, matchAll: matchAll, conditions: conditions)
    }
}

public enum CopyRuleEngine {
    /// The variables an automation finds the copy in.
    public static let textVariable = "CopiedText"
    public static let sourceVariable = "CopiedFrom"

    /// The first rule that is for `copy` and does something.
    public static func rule(for copy: SmartPinboardCandidate, in rules: [CopyRule]) -> CopyRule? {
        rules.first { ($0.recipeID != nil || $0.automationID != nil) && SmartPinboardEngine.verdict($0.test, copy) == .matched }
    }

    /// A picture or a file stays what it is; its name is no text to rewrite.
    public static func isText(_ kind: ClipboardEntry.Kind) -> Bool {
        switch kind {
        case .text, .link, .color: true
        case .image, .file: false
        }
    }

    /// The rewritten text, nil when the recipe leaves it as it is.
    public static func rewritten(_ text: String, with recipe: PasteRecipe) throws -> String? {
        let clean = try PasteRecipeEngine.apply(recipe, to: text)
        return clean == text || clean.isEmpty ? nil : clean
    }

    /// What keeps a rule from working, for its editor.
    public static func problem(in rule: CopyRule, recipes: [PasteRecipe], automations: Set<UUID>) -> String? {
        if let problem = SmartPinboardEngine.problem(in: rule.test) ?? SmartPinboardEngine.gap(in: rule.test) { return problem }
        if rule.recipeID == nil, rule.automationID == nil { return "Choose a recipe or an automation" }
        if let id = rule.recipeID {
            guard let recipe = recipes.first(where: { $0.id == id }) else { return "Its recipe was deleted" }
            if let problem = PasteRecipeEngine.problem(in: recipe) { return "Its recipe can’t run: \(problem.localizedDescription)" }
        }
        if let id = rule.automationID, !automations.contains(id) {
            return rule.automationName.isEmpty ? "Its automation was deleted" : "“\(rule.automationName)” was deleted"
        }
        return nil
    }
}
