import AOMCore
import AppKit
import SwiftUI

// One way to show an automation in a list, used by Workspace and Automation.

extension Trigger {
    /// The first enabled action with its key value ("Send Keyboard Shortcut · ⌃→  +1").
    var aomActionSummary: String { ActionSummary.summary(actions) }

    /// Whether the automation has a name of its own. Unnamed automations are
    /// titled by their input, so the input must not be repeated beneath.
    var aomHasCustomName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.caseInsensitiveCompare(input.displayName) != .orderedSame
    }

    /// The second line of a row: the input only when the title is a custom
    /// name (keyboard shortcuts show as key caps instead), then the actions.
    /// 7.34: the input a row's flow starts from; nil when the name already
    /// is the input, and for shortcuts, whose keys show as caps.
    var aomListTitle: String {
        guard !aomHasCustomName, requiredModifiers != nil else { return displayName }
        return "\(modifierLabel) \(displayName)"
    }

    var aomFlowInput: String? {
        if case .keyboardShortcut = input { return nil }
        guard aomHasCustomName else { return nil }
        var name = input.displayName
        if requiredModifiers != nil { name = "\(modifierLabel) \(name)" }
        return name
    }

    var aomRowDetail: String {
        var input = input.displayName
        if requiredModifiers != nil { input = "\(modifierLabel) \(input)" }
        if case .keyboardShortcut = self.input { return aomActionSummary }
        return aomHasCustomName ? "\(input) → \(aomActionSummary)" : aomActionSummary
    }

    /// Whether running this from a list could type stored text (a password)
    /// into whatever has focus — those run only from their editor's Test.
    var aomTypesText: Bool { ActionTree.contains(.typeText, in: actions) }
}

/// An automation as a list row: input glyph, title, what it does, and its
/// key caps / pin / switch on the trailing edge.
///
/// It reads no app state: the list passes whether it is selected and how to
/// switch it, and `==` compares only what it draws. Before, every row
/// observed AppState, so selecting, searching or toggling one automation
/// redrew all of them.
struct AOMAutomationRow: View, Equatable {
    let trigger: Trigger
    var isSelected = false
    var showsSwitch = true
    /// 6.1 (status-first rows): when it last ran, from the statistics.
    var lastRun: Date?
    /// 6.1: the row says what it does on a second line.
    var showsDetail = false
    /// Where it applies when not everywhere ("Finder", "Group: Coding").
    var scope: String?
    let setEnabled: (Bool) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.trigger == rhs.trigger && lhs.isSelected == rhs.isSelected && lhs.showsSwitch == rhs.showsSwitch
            && lhs.lastRun == rhs.lastRun && lhs.showsDetail == rhs.showsDetail && lhs.scope == rhs.scope
    }

    /// "Ran 3 min ago", "Ran yesterday" — nil when it never ran. 7.40: the
    /// phrases go through the string catalogue like the rest of the row (they
    /// were the only plain English literals left in it), and a clock set back
    /// says "just now" rather than a negative count.
    static func lastRunText(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return String(localized: "Ran just now") }
        if seconds < 3600 { return String(localized: "Ran \(Int(seconds / 60)) min ago") }
        if seconds < 86_400 { return String(localized: "Ran \(Int(seconds / 3600)) h ago") }
        if seconds < 172_800 { return String(localized: "Ran yesterday") }
        return String(localized: "Ran \(Int(seconds / 86_400)) days ago")
    }

    private var detail: String? {
        guard showsDetail else { return nil }
        var parts: [String] = []
        let does = trigger.aomRowDetail
        if !does.isEmpty { parts.append(does) }
        if let scope, !scope.isEmpty { parts.append(scope) }
        if let ran = Self.lastRunText(lastRun) { parts.append(ran) }
        return parts.isEmpty ? nil : parts.aomMetaLine()
    }

    var body: some View {
        // The name, then what it does and when it last ran; the input glyph
        // and the trailing keys say the rest.
        AOMListRow(trigger.aomListTitle, detail: detail, dimmed: !trigger.isEnabled) {
            // A neutral input glyph (6.0): the list is about names, not colour.
            Image(systemName: AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category))
                .help(trigger.input.category.rawValue)
        } trailing: {
            HStack(spacing: AOMSpace.x2) {
                if trigger.isFavorite {
                    // Hierarchical, so List selection turns it white with the
                    // row; tertiary at 9.5 pt all but vanished in light mode.
                    Image(systemName: "pin.fill").font(AOMFont.badge).foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
                if case .keyboardShortcut(let shortcut) = trigger.input {
                    AOMShortcutKeys(shortcut: shortcut, onSelection: isSelected)
                }
                if showsSwitch {
                    Toggle("Enabled", isOn: Binding(get: { trigger.isEnabled }, set: setEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(trigger.valueBindingIssue != nil)
                        .accessibilityLabel("Enable \(trigger.aomListTitle)")
                }
            }
        }
    }
}

// MARK: - 6.2 list row

/// The editor can show a row that is not a keyboard command target.
struct AutomationPreviewIndicator: View {
    var body: some View {
        Image(systemName: "eye")
            .aomText(AOMFont.caption, AOMColor.textGuide)
            .help("Shown in the editor. Select this automation to use Run or Delete shortcuts.")
            .accessibilityLabel("Shown in editor, not selected")
    }
}

/// Source row: a custom name where present, then the actual input,
/// its action and a trailing switch. A preview never implies selection.
struct AutomationListRow: View, Equatable {
    let trigger: Trigger
    let isSelected: Bool
    var isPreviewed = false
    var sharedInput = false
    var lastRun: Date?
    var scope: String?
    let setEnabled: (Bool) -> Void
    @State private var hovering = false
    @Environment(\.controlActiveState) private var activeState

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.trigger == rhs.trigger && lhs.isSelected == rhs.isSelected
            && lhs.lastRun == rhs.lastRun && lhs.scope == rhs.scope
            && lhs.isPreviewed == rhs.isPreviewed && lhs.sharedInput == rhs.sharedInput
    }

    /// 6.11: the gesture itself for trackpad and mouse rows (BTT), the
    /// category's mark for the rest.
    private var symbol: String {
        let glyph = AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category)
        return glyph == trigger.input.category.iconName ? AddTriggerSheet.railSymbol(trigger.input.category) : glyph
    }

    /// Where and when, after the flow.
    private var flowMeta: String? {
        let parts = [scope, AOMAutomationRow.lastRunText(lastRun)].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// What it does, then where and when — never the input again when the
    /// name already says it.
    private var detail: String {
        // The input → what it does (the input is left out when the name is
        // the input itself, and for shortcuts, whose keys show as caps).
        var parts = [trigger.aomRowDetail]
        if let scope, !scope.isEmpty { parts.append(scope) }
        if let ran = AOMAutomationRow.lastRunText(lastRun) { parts.append(ran) }
        return parts.filter { !$0.isEmpty }.aomMetaLine()
    }

    private var active: Bool { activeState != .inactive }
    private var ink: Color {
        isSelected ? AOMColor.selectionInk(active: active) : (trigger.isEnabled ? AOMColor.text : AOMColor.textGuide)
    }
    private var secondary: Color {
        isSelected ? AOMColor.selectionInkSecondary(active: active) : AOMColor.textGuide
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        let enabled = trigger.isEnabled
        HStack(alignment: .center, spacing: AOMSpace.x2) {
            Image(systemName: symbol)
                .aomText(AOMFont.title, ink)
                .frame(width: AOMIcon.hitArea)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
                    if trigger.isFavorite {
                        Image(systemName: "pin.fill").font(AOMFont.caption)
                            .accessibilityLabel("Pinned")
                    }
                    if !trigger.aomHasCustomName, case .keyboardShortcut(let shortcut) = trigger.input {
                        AOMShortcutKeys(shortcut: shortcut, onSelection: isSelected && active)
                    } else {
                        Text(trigger.aomListTitle)
                            .font(AOMFont.body.weight(isSelected || isPreviewed ? .semibold : .medium))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if isPreviewed { AutomationPreviewIndicator() }
                    if sharedInput {
                        Image(systemName: "exclamationmark.triangle")
                            .help("Another enabled automation uses this input in the same scope")
                            .accessibilityLabel("Shared input")
                    }
                }
                .foregroundStyle(ink)
                flow
                if let flowMeta {
                    Text(flowMeta)
                        .aomText(AOMFont.caption, secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Enabled", isOn: Binding(get: { enabled }, set: setEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(trigger.valueBindingIssue != nil)
                .accessibilityLabel("Enable \(trigger.aomListTitle)")
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.vertical, AOMSpace.x2 + AOMSpace.x0_5)
        .background {
            if isSelected {
                shape.fill(AOMColor.selectionFill(active: active))
            } else if isPreviewed {
                // 8.9 (R-13): no hover fill on list rows; a previewed row keeps it.
                shape.fill(AOMColor.rowHover)
            }
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .help(detail)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(trigger.aomListTitle)
        .accessibilityValue("\(isPreviewed ? "Shown in editor, not selected, " : "")\(enabled ? "On" : "Off"), \(detail)\(sharedInput ? ", shared input" : "")")
        .accessibilityAddTraits(.aomSelected(isSelected, base: .isButton))
    }

    private var flow: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            if trigger.aomHasCustomName {
                if case .keyboardShortcut(let shortcut) = trigger.input {
                    AOMShortcutKeys(shortcut: shortcut, onSelection: isSelected && active)
                } else if let input = trigger.aomFlowInput {
                    Text(input).lineLimit(2).truncationMode(.middle)
                }
            }
            Image(systemName: "arrow.right").font(AOMFont.caption)
                .accessibilityHidden(true)
            Text(trigger.aomActionSummary)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .aomText(AOMFont.callout, secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 6.11 (BTT's trigger list): the gesture itself, not one hand for every
/// trackpad row — swipe direction, pinch, rotation, corner, tap, force click.
enum AOMTriggerGlyph {
    static func symbol(name: String, category: TriggerCategory) -> String {
        guard category == .trackpad || category == .normalMouse else { return category.iconName }
        let n = name.lowercased()
        func has(_ part: String) -> Bool { n.contains(part) }
        // 7.46: the mouse's side buttons read as Back and Forward (macOS's
        // own assignment for buttons 4 and 5, as UGREEN mice send them).
        if has("button 4") { return "arrow.backward.circle" }
        if has("button 5") { return "arrow.forward.circle" }
        if has("corner") {
            if has("top left") { return "arrow.up.left.square" }
            if has("top right") { return "arrow.up.right.square" }
            if has("bottom left") { return "arrow.down.left.square" }
            if has("bottom right") { return "arrow.down.right.square" }
        }
        if has("pinch in") { return "arrow.down.right.and.arrow.up.left" }
        if has("pinch out") { return "arrow.up.left.and.arrow.down.right" }
        if has("rotate left") { return "arrow.counterclockwise" }
        if has("rotate") { return "arrow.clockwise" }
        if has("swipe up") { return "arrow.up" }
        if has("swipe down") { return "arrow.down" }
        if has("swipe left") { return "arrow.left" }
        if has("swipe right") { return "arrow.right" }
        if has("tiptap") { return has("left") ? "hand.point.left" : has("right") ? "hand.point.right" : "hand.point.up.left" }
        if has("force") { return "hand.point.up.braille" }
        if has("double tap") || has("double click") { return "hand.tap.fill" }
        if has("tap") { return "hand.tap" }
        if has("click") { return "cursorarrow.click" }
        if has("scroll") { return "scroll" }
        return category.iconName
    }
}
