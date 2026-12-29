import AOMCore
import AppKit
import SwiftUI
import IOKit.ps

/// Small named string state shared by workflows. Writes are event-driven, not polled.
/// Persist only explicitly configured variables; cap storage to prevent unbounded growth.
enum WorkflowVariables {
    private static let lock = NSLock()
    private static let defaults = TriggerSuppression.defaultsForCurrentProcess(tag: "Variables")
    private static let key = "AOMWorkflowVariables"
    /// Never a copy cached at launch (3.4.0 audit): it outlived Restore Backup,
    /// and the next write put the old variables back over the restored ones.
    /// 7.27: read from defaults once per change of the defaults (each
    /// lookup decoded the whole dictionary), written through.
    private static var cached: (generation: UInt64, value: [String: String])?
    private static var values: [String: String] {
        get {
            let generation = AOMDefaultsGeneration.current
            if let cached, cached.generation == generation { return cached.value }
            let value = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
            cached = (generation, value)
            return value
        }
        set {
            defaults.set(newValue, forKey: key)
            cached = (AOMDefaultsGeneration.current, newValue)
        }
    }
    static let changed = Notification.Name("AOMWorkflowVariablesChanged")

    static func snapshot() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
    static func remove(_ name: String) {
        lock.lock()
        var stored = values
        let removed = stored.removeValue(forKey: name) != nil
        if removed { values = stored }
        lock.unlock()
        if removed { notify() }
    }
    private static func notify() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// BTT's "place variables into string": `{{var:name}}` becomes the
    /// variable's value, so one action's result (a script's output, an image
    /// match, Ask for Input) feeds the next action's text, URL or message.
    /// Unknown names are left exactly as written, and nothing is replaced
    /// without the explicit `var:` prefix, so existing text is unchanged.
    static func interpolate(_ text: String, lookup: (String) -> String? = { value($0) }) -> String {
        guard text.contains("{{var:"), let expression = interpolationExpression else { return text }
        let range = NSRange(text.startIndex..., in: text)
        // A replacement can start with a combining mark and join the
        // previous closing brace. Keep the original UTF-16 match offsets.
        let result = NSMutableString(string: text)
        for match in expression.matches(in: text, range: range).reversed() {
            guard let nameRange = Range(match.range(at: 1), in: text),
                  let replacement = lookup(String(text[nameRange])) else { continue }
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
    private static let interpolationExpression = try? NSRegularExpression(pattern: #"\{\{var:([A-Za-z0-9_]{1,64})\}\}"#)

    /// The action with variables placed into its text-bearing parameters.
    static func interpolated(_ action: TriggerAction, lookup: (String) -> String? = { value($0) }) -> TriggerAction {
        var result = action
        func apply(_ key: WritableKeyPath<ActionParameters, String?>) {
            if let text = result.parameters[keyPath: key], text.contains("{{var:") {
                result.parameters[keyPath: key] = interpolate(text, lookup: lookup)
            }
        }
        apply(\.text); apply(\.url); apply(\.hudText); apply(\.notificationTitle); apply(\.variableValue)
        apply(\.menuPath); apply(\.windowTitleQuery)
        return result
    }

    /// A script's trailing newline is not part of the number. Always accept
    /// AOM's stored dot notation and the current decimal mark, never parse
    /// just a prefix or silently join separate lines.
    static func number(_ raw: String, locale: Locale = .current) -> Double? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(text) { return value }
        guard let mark = locale.decimalSeparator, !mark.isEmpty, mark != ".",
              text.contains(mark), !text.contains(".") else { return nil }
        return Double(text.replacingOccurrences(of: mark, with: "."))
    }

    static func value(_ name: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[name]
    }
    @discardableResult
    static func set(_ name: String, value: String) -> Bool { set([(name, value)]) }

    /// Several at once: saved and told of once, and only when one of them is
    /// new (9.2). False when one was refused; the others are kept.
    @discardableResult
    static func set(_ variables: [(name: String, value: String)]) -> Bool {
        store(variables, requireAll: false)
    }

    /// A match is one result. Never publish true alongside missing or
    /// previous coordinates when the variable limit interrupts a write.
    static func setMatch(_ name: String, point: CGPoint, score: Double? = nil) -> Bool {
        let format = score == nil ? "%.1f" : "%.2f"
        var entries = [(name, "true"), (name + "_x", String(format: format, point.x)),
                       (name + "_y", String(format: format, point.y))]
        if let score { entries.append((name + "_score", String(format: "%.6f", score))) }
        return store(entries, requireAll: true)
    }

    private static func store(_ variables: [(name: String, value: String)], requireAll: Bool) -> Bool {
        lock.lock()
        let before = values
        var stored = before
        var tookAll = true
        for (name, value) in variables {
            if isValid(name: name, value: value), stored[name] != nil || stored.count < 128 { stored[name] = value }
            else { tookAll = false }
        }
        let isNew = (tookAll || !requireAll) && stored != before
        if isNew { values = stored }
        lock.unlock()
        if isNew { notify() }
        return tookAll
    }

    /// What `set` accepts: a name of up to 64 ASCII letters, digits or _,
    /// and a value of up to 512 characters.
    static func isValid(name: String, value: String = "") -> Bool {
        !name.isEmpty && name.count <= 64 && value.count <= 512
            && name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
    }
}
