import Foundation

/// 9.3 (U7): the values a step can use, for the fields that take them: what the
/// steps before it set, and the variables that are saved already.
enum WorkflowValues {
    struct Value: Identifiable, Equatable {
        let name: String
        /// "Step 2 · Ask For Input", "Saved variable".
        let from: String
        var id: String { name }
        var token: String { "{{var:\(name)}}" }
    }

    /// What `action` sets when it runs.
    static func names(setBy action: TriggerAction) -> [String] {
        let p = action.parameters
        func named(_ name: String?, _ usual: String? = nil) -> [String] {
            [name.flatMap { $0.isEmpty ? nil : $0 } ?? usual].compactMap { $0 }.filter { WorkflowVariables.isValid(name: $0) }
        }
        var names: [String]
        switch action.actionType {
        // Reads a variable, sets none.
        case .ifElse: return []
        case .saveSelectedText: names = named(p.variableName, "selection")
        case .recognizeScreenText: names = named(p.variableName, "screenText")
        default: names = named(p.variableName)
        }
        names += named(p.scriptResultVariable).flatMap { [$0, $0 + "_exitCode", $0 + "_timedOut"] }
        names += named(p.imageMatchVariable).flatMap { [$0, $0 + "_x", $0 + "_y", $0 + "_score"] }
        return names
    }

    /// In the order they run; a value that is set twice is the last one's.
    /// 9.3.1: a step that is off sets nothing, and an If's Then sets nothing
    /// for its Else: only one of the two runs. A toggle's On does for its Off,
    /// which runs after it the next time.
    static func before(_ id: UUID, in actions: [TriggerAction], saved: [String] = []) -> [Value] {
        var values: [Value] = []
        var number = 0
        func walk(_ list: [TriggerAction]) -> Bool {
            for action in list {
                if action.id == id { return true }
                number += 1
                let from = "Step \(number) · \(action.actionType.rawValue)"
                let before = values
                for name in names(setBy: action) {
                    values.removeAll { $0.name == name }
                    values.append(Value(name: name, from: from))
                }
                let start = values
                if walk(action.parameters.children ?? []) { return true }
                let then = values
                if action.actionType == .ifElse { values = start }
                if walk(action.parameters.elseChildren ?? []) { return true }
                // After both, either may have run.
                if action.actionType == .ifElse {
                    let otherwise = values.filter { !start.contains($0) }
                    values = then.filter { value in !otherwise.contains { $0.name == value.name } } + otherwise
                }
                if !action.isEnabled { values = before }
            }
            return false
        }
        _ = walk(actions)
        return values.reversed() + saved.sorted().filter { name in !values.contains { $0.name == name } }.map { Value(name: $0, from: "Saved variable") }
    }

    /// Values that `text` asks for and nothing sets, once each.
    static func missing(in text: String, values: [Value]) -> [String] {
        guard text.contains("{{var:"), let expression = try? NSRegularExpression(pattern: #"\{\{var:([A-Za-z0-9_]{1,64})\}\}"#) else { return [] }
        var seen = Set(values.map(\.name))
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text), seen.insert(String(text[range])).inserted else { return nil }
            return String(text[range])
        }
    }

    /// A slash that begins a word asks for the list; the one in an address doesn't.
    static func asksForList(_ old: String, _ new: String) -> Bool {
        guard new.count == old.count + 1, new.hasSuffix("/"), new.dropLast() == old[...] else { return false }
        return old.last.map { $0.isWhitespace } ?? true
    }
}
