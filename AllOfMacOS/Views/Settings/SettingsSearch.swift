import AOMCore
import AppKit
import ServiceManagement
import SwiftUI
import os

// MARK: - Search

enum SettingsSearch {
    /// A literal chord is one intent. Splitting it into "cmd" and "space"
    /// lets an earlier section win on independent substrings (e.g. workspace).
    /// Leave mixed queries and other "+" searches such as CPU + RAM alone.
    static func literalShortcutID(_ query: String) -> String? {
        let chord = query.lowercased().filter { !$0.isWhitespace && $0 != "+" && $0 != "-" }
        switch chord {
        case "cmdspace", "commandspace", "⌘space", "cmdspacebar", "commandspacebar", "⌘spacebar",
             "커맨드스페이스", "커맨드스페이스바":
            return "launcherShortcut"
        case "⌃⌥n", "⌃⌥j", "⌥⇧space", "ctrloptn", "ctrloptj", "controloptionn", "controloptionj":
            return "quickEntryShortcut"
        default: return nil
        }
    }

    static func sections(in items: [SettingItem], query: String, category: SettingsCategory) -> [SettingsSectionGroup] {
        Index(items).sections(query: query, category: category)
    }

    /// Every whitespace-separated token must appear in the row's title,
    /// subtitle or keywords. Pure, so it is unit-tested without a window.
    static func matches(query: String, title: String, subtitle: String, keywords: [String]) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }
        let haystack = ([title, subtitle] + keywords).joined(separator: " ").lowercased()
        return trimmed.split(whereSeparator: { $0.isWhitespace }).allSatisfy { haystack.contains($0) }
    }
}

// MARK: - Item model

struct SettingItem: Identifiable {
    let id: String
    let category: SettingsCategory
    let title: String
    let subtitle: String
    let keywords: [String]
    let content: AnyView
    /// The titled group inside the category ("Screenshots", "Recording").
    var group: String?
    /// This catalog row is a link, not an independently editable control.
    var navigationOnly = false
    /// What it keeps, and what each is when nobody has chosen (9.4).
    var stored: [SettingStored] = []
}

/// 7.36 (§14): a search result group's title is its way there,
/// "General › Appearance" (the category alone for rows without a group).
enum SettingsSearchPath {
    static func title(_ category: SettingsCategory, group: String?) -> String {
        guard let group, !group.isEmpty else { return category.title }
        return "\(category.title) › \(group)"
    }
}

/// Workbench 2 (D31): where a search result's "Show in <Category>" goes.
enum SettingsSearchReveal {
    /// The rows of helpers on the AI page (`SettingsCatalog.helperItems`).
    static let aiHelperRows: Set<String> = ["agentLimits", "agentLimitsNow", "agentLimitsClaudeApp", "agentLimitsStatusLine", "agentLimitsAlerts", "terminalCommand"]

    struct Target: Equatable {
        let category: SettingsCategory
        /// A regular settings row or a known dashboard anchor; nil when
        /// the destination has no addressable control and opens at the top.
        let rowID: String?
    }

    /// The result's category and row. Nothing while a sheet is open: moving
    /// the pane under a sheet would leave its unsaved edits behind.
    static func target(category: SettingsCategory, rowID: String, sheetOpen: Bool) -> Target? {
        guard !sheetOpen else { return nil }
        let anchored = category == .shortcuts && ShortcutSettingsDestination(rawValue: rowID) != nil
            // 9.3.1: AI's five results all opened its page at the top.
            || category == .ai && (AOMAISettingsSection(rawValue: rowID) != nil || aiHelperRows.contains(rowID))
        return Target(category: category, rowID: category.isDashboard && !anchored ? nil : rowID)
    }
}

// MARK: - Bindings that write immediately

func aomSettingBool(_ key: String, _ fallback: Bool) -> Binding<Bool> {
    Binding(
        get: { UserDefaults.standard.object(forKey: key) as? Bool ?? fallback },
        set: { UserDefaults.standard.set($0, forKey: key); NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
    )
}

func aomSettingString(_ key: String, _ fallback: String) -> Binding<String> {
    Binding(
        get: { UserDefaults.standard.string(forKey: key) ?? fallback },
        set: { UserDefaults.standard.set($0, forKey: key); NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
    )
}

func aomSettingDouble(_ key: String, _ fallback: Double) -> Binding<Double> {
    Binding(
        get: { UserDefaults.standard.object(forKey: key) as? Double ?? fallback },
        set: { UserDefaults.standard.set($0, forKey: key); NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
    )
}

func aomSettingInt(_ key: String, _ fallback: Int) -> Binding<Int> {
    Binding(
        get: { UserDefaults.standard.object(forKey: key) as? Int ?? fallback },
        set: { UserDefaults.standard.set($0, forKey: key); NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
    )
}
