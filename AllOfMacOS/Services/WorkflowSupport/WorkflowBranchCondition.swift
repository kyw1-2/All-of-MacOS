import AOMCore
import AppKit
import SwiftUI
import IOKit.ps

/// Evaluates an If/Else action at execution time, independently of its
/// Run Only When filter. Both branches have normal ordering and cancellation.
enum WorkflowBranchCondition {
    /// Operators, in the order the editor lists them. The first six are the
    /// original set and keep their exact meaning (equals is case-sensitive).
    /// `is` / `isNot` compare case-insensitively, and numerically when both sides
    /// are numbers (so "3" is "3.0"). `like` takes `*` and `?` wildcards and must
    /// match the whole text.
    static let operators: [(id: String, title: String)] = [
        ("equals", "equals"), ("notEquals", "does not equal"), ("contains", "contains"),
        ("regex", "matches regex"), ("greater", "is greater than"), ("less", "is less than"),
        ("is", "is"), ("isNot", "is not"), ("notContains", "does not contain"),
        ("beginsWith", "begins with"), ("endsWith", "ends with"), ("like", "is like (* ?)"),
        ("greaterOrEqual", "is at least"), ("lessOrEqual", "is at most")]

    static func wildcardMatches(_ pattern: String, _ source: String) -> Bool {
        // Bounded dynamic programming avoids regex backtracking for patterns
        // such as *a*a*...b. Never accept a truncated prefix as a whole match.
        let patternCharacters = Array(pattern.prefix(257))
        let characters = Array(source.prefix(1025))
        guard patternCharacters.count <= 256, characters.count <= 1024 else { return false }
        let literals = characters.map(String.init)
        var previous = [Bool](repeating: false, count: characters.count + 1)
        previous[0] = true
        for token in patternCharacters {
            let literal = String(token)
            var current = [Bool](repeating: false, count: characters.count + 1)
            current[0] = token == "*" && previous[0]
            for index in characters.indices {
                if token == "*" { current[index + 1] = previous[index + 1] || current[index] }
                else if previous[index] && (token == "?" || literal.caseInsensitiveCompare(literals[index]) == .orderedSame) {
                    current[index + 1] = true
                }
            }
            previous = current
        }
        return previous[characters.count]
    }
    /// Search only the first 1,024 characters, but let the matcher see
    /// the boundary and whether a newline there is really the final one.
    /// Keep lookahead bounded even for very large clipboard values.
    static func regexMatches(_ source: String, pattern: String) -> Bool {
        guard pattern.count <= 256,
              let expression = AOMRegexCache.userRegex(pattern, options: [.caseInsensitive]) else { return false }
        let prefix = source.prefix(1024)
        let end = source.index(prefix.endIndex, offsetBy: 2, limitedBy: source.endIndex) ?? source.endIndex
        let text = String(source[..<end])
        let range = NSRange(location: 0, length: prefix.utf16.count)
        return expression.firstMatch(in: text, options: [.withoutAnchoringBounds, .withTransparentBounds], range: range) != nil
    }

    static func compare(_ source: String, with value: String, operation: String) -> Bool {
        func numbers() -> (Double, Double)? {
            guard let a = WorkflowVariables.number(source), let b = WorkflowVariables.number(value),
                  a.isFinite, b.isFinite else { return nil }
            return (a, b)
        }
        switch operation {
        case "equals": return source == value
        case "notEquals": return source != value
        case "contains": return source.localizedCaseInsensitiveContains(value)
        case "notContains": return !source.localizedCaseInsensitiveContains(value)
        case "regex": return regexMatches(source, pattern: value)
        case "is", "isNot":
            let same = numbers().map { $0 == $1 } ?? (source.caseInsensitiveCompare(value) == .orderedSame)
            return operation == "is" ? same : !same
        case "beginsWith": return !value.isEmpty && source.lowercased().hasPrefix(value.lowercased())
        case "endsWith": return !value.isEmpty && source.lowercased().hasSuffix(value.lowercased())
        case "like": return wildcardMatches(value, source)
        case "greater": return numbers().map { $0 > $1 } ?? false
        case "less": return numbers().map { $0 < $1 } ?? false
        case "greaterOrEqual": return numbers().map { $0 >= $1 } ?? false
        case "lessOrEqual": return numbers().map { $0 <= $1 } ?? false
        default: return false
        }
    }
    static func matches(_ parameters: ActionParameters, app: String, title: String,
                        mouseX: Double, mouseY: Double, variable: (String) -> String?,
                        clipboard: () -> String? = { nil }, appName: String = "") -> Bool {
        let source: String
        switch parameters.conditionKind ?? "variable" {
        case "variable":
            guard let name = parameters.variableName, let result = variable(name) else { return false }
            source = result
        case "app": source = app
        case "appName": source = appName
        case "window": source = title
        case "clipboard": source = clipboard() ?? ""
        case "mouseX": source = String(mouseX)
        case "mouseY": source = String(mouseY)
        default: return false
        }
        return compare(source, with: parameters.conditionValue ?? "", operation: parameters.conditionOperator ?? "equals")
    }
    static func cursorFraction() -> (x: Double, y: Double) {
        let point = NSEvent.mouseLocation
        return fraction(of: point, on: NSScreen.screens.map(\.frame))
    }
    /// Pure: how far across and down its display `point` is. The pointer's
    /// topmost place is the display's upper edge itself, which `contains` counts
    /// with the display above or with none: there the condition read -1 (9.3.1).
    static func fraction(of point: CGPoint, on displays: [CGRect]) -> (x: Double, y: Double) {
        guard let frame = displays.first(where: { NSMouseInRect(point, $0, false) }) ?? displays.first(where: { $0.contains(point) }),
              frame.width > 0, frame.height > 0 else { return (-1, -1) }
        return (Double((point.x - frame.minX) / frame.width), Double((frame.maxY - point.y) / frame.height))
    }
}
