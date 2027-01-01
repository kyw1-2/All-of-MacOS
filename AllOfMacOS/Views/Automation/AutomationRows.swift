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

/// When an automation last ran, in words.
enum AOMAutomationRun {
    /// "Ran 3 min ago", "Ran yesterday" — nil when it never ran. 7.40: the
    /// phrases go through the string catalogue like the rest of the row (they
    /// were the only plain English literals left in it), and a clock set back
    /// says "just now" rather than a negative count.
    ///
    /// 9.3.1: yesterday and the days are the calendar's. They were runs of 24
    /// hours: on Wednesday at 10 a run of Monday noon still read "yesterday".
    /// 9.16.0: and how it went, where it didn't simply run.
    static func text(_ date: Date?, outcome: AutomationRun.Outcome?, now: Date = Date()) -> String? {
        guard let date, let outcome, outcome != .ran, outcome != .kept else { return text(date, now: now) }
        let ago = AOMRelativeTime.string(date, now: now)
        return "\(outcome.title), \(ago.prefix(1).lowercased() + ago.dropFirst())"
    }

    static func text(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return String(localized: "Ran just now") }
        if seconds < 3600 { return String(localized: "Ran \(Int(seconds / 60)) min ago") }
        if seconds < 86_400 { return String(localized: "Ran \(Int(seconds / 3600)) h ago") }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day
            ?? Int(seconds / 86_400)
        if days < 2 { return String(localized: "Ran yesterday") }
        return String(localized: "Ran \(days) days ago")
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
    /// Whether it is among those being picked; nil: nothing is.
    var mark: Bool?
    /// The keys are on it while others are picked.
    var isAtCursor = false
    var isPreviewed = false
    var sharedInput = false
    /// When it last ran, in words. 9.3.1: they are compared, not the date, so
    /// "Ran just now" doesn't stand there for an hour.
    let ran: String?
    var scope: String?
    let setEnabled: (Bool) -> Void
    /// The menu.
    let actions: @MainActor () -> [AOMBarAction]
    @State private var isHovered = false
    @State private var isMenuOpen = false
    /// "…" is.
    @State private var isListOpen = false

    init(trigger: Trigger, isSelected: Bool, mark: Bool? = nil, isAtCursor: Bool = false, isPreviewed: Bool = false,
         sharedInput: Bool = false, lastRun: Date? = nil, outcome: AutomationRun.Outcome? = nil, scope: String? = nil,
         setEnabled: @escaping (Bool) -> Void, actions: @escaping @MainActor () -> [AOMBarAction]) {
        self.trigger = trigger
        self.isSelected = isSelected
        self.mark = mark
        self.isAtCursor = isAtCursor
        self.isPreviewed = isPreviewed
        self.sharedInput = sharedInput
        ran = AOMAutomationRun.text(lastRun, outcome: outcome)
        self.scope = scope
        self.setEnabled = setEnabled
        self.actions = actions
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.trigger == rhs.trigger && lhs.isSelected == rhs.isSelected
            && lhs.ran == rhs.ran && lhs.scope == rhs.scope
            && lhs.isPreviewed == rhs.isPreviewed && lhs.sharedInput == rhs.sharedInput
            && lhs.mark == rhs.mark && lhs.isAtCursor == rhs.isAtCursor
    }

    /// 6.11: the gesture itself for trackpad and mouse rows (BTT), the
    /// category's mark for the rest.
    private var symbol: String {
        let glyph = AOMTriggerGlyph.symbol(name: trigger.input.displayName, category: trigger.input.category)
        return glyph == trigger.input.category.iconName ? AddTriggerSheet.railSymbol(trigger.input.category) : glyph
    }

    /// Where and when, after the flow.
    private var flowMeta: String? {
        let parts = [scope, ran ?? String(localized: "Hasn’t run")].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.aomMetaLine()
    }

    /// What it does, then where and when — never the input again when the
    /// name already says it.
    private var detail: String {
        // The input → what it does (the input is left out when the name is
        // the input itself, and for shortcuts, whose keys show as caps).
        var parts = [trigger.aomRowDetail]
        if let scope, !scope.isEmpty { parts.append(scope) }
        if let ran { parts.append(ran) }
        return parts.filter { !$0.isEmpty }.aomMetaLine()
    }


    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        let enabled = trigger.isEnabled
        HStack(alignment: .center, spacing: AOMSpace.x3) {
            AOMIconTile(symbol, tint: trigger.input.category.tint, size: AOMIcon.launcherTile, active: enabled)
                .overlay(alignment: .bottomTrailing) { AOMPickMark(isPicked: mark).offset(x: AOMSpace.x1, y: AOMSpace.x1) }
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
                    if trigger.isFavorite {
                        Image(systemName: "pin.fill").font(AOMFont.caption)
                            .accessibilityLabel("Pinned")
                    }
                    if !trigger.aomHasCustomName, case .keyboardShortcut(let shortcut) = trigger.input {
                        AOMShortcutKeys(shortcut: shortcut)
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
                .foregroundStyle(enabled ? AOMColor.text : AOMColor.textGuide)
                flow
                if let flowMeta {
                    Text(flowMeta)
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch is always there, so "…" lies over the end of the words.
            .overlay(alignment: .trailing) {
                if mark == nil, isHovered || isListOpen {
                    AOMRowActions(target: "Automation", isOpen: $isListOpen, actions: actions)
                        .background(AOMColor.raised, in: Circle())
                }
            }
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
                AOMRowPlate(selected: true)
            } else if isPreviewed {
                // 8.9 (R-13): no hover fill on list rows; a previewed row keeps it.
                shape.fill(AOMColor.rowHover)
            }
        }
        .overlay {
            if isMenuOpen || isAtCursor { shape.strokeBorder(AOMColor.accent, lineWidth: 2) }
        }
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .help(detail)
        .accessibilityElement(children: .combine)
        .aomActionMenu(isOpen: $isMenuOpen, actions)
        .accessibilityLabel(trigger.aomListTitle)
        .accessibilityValue("\(isPreviewed ? "Shown in editor, not selected, " : "")\(enabled ? "On" : "Off"), \(detail)\(sharedInput ? ", shared input" : "")")
        .accessibilityAddTraits(.aomSelected(isSelected, base: .isButton))
    }

    private var flow: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1) {
            if trigger.aomHasCustomName {
                if case .keyboardShortcut(let shortcut) = trigger.input {
                    AOMShortcutKeys(shortcut: shortcut)
                } else if let input = trigger.aomFlowInput {
                    // 9.15: a usual input is read whole and the action gives way;
                    // "4 Finge…inch Out → Maximi…dow" was neither.
                    Text(input).lineLimit(1).truncationMode(.middle)
                        .layoutPriority(input.count <= 24 ? 1 : 0)
                }
            }
            Image(systemName: "arrow.right").font(AOMFont.caption)
                .accessibilityHidden(true)
            // One line: the count of further steps ("+1") is the last word and
            // stood alone on a second one.
            Text(trigger.aomActionSummary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .aomText(AOMFont.callout, AOMColor.textGuide)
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
