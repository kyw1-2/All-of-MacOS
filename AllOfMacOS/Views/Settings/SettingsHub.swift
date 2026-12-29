import AOMCore
import AppKit
import ServiceManagement
import SwiftUI
import os

private let settingsLog = AOMApp.log("settings")

// MARK: - Categories

enum SettingsCategory: String, CaseIterable, Identifiable {
    // 7.42 (U-06): General held 48 of 103 rows. Window tiling and the
    // trackpad's window gestures, and typing (input sources, dictation),
    // have panes of their own; the raw values of the rest stay.
    // 9.0-g: Appearance, Contexts and Modules join (System Settings' layout).
    // 9.4: Changed, what differs from its default, is the first.
    case changed
    case general, appearance, menuBar, windows, input, capture, clipboard, automation, ai, shortcuts, contexts, modules
    case permissions, data, about

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, symbol: String) {
        switch self {
        case .changed: return ("Changed", "arrow.uturn.backward")
        case .general: return ("General", "slider.horizontal.3")
        case .appearance: return ("Appearance", "paintpalette")
        case .contexts: return ("Contexts", "circle.hexagongrid")
        case .modules: return ("Modules", "square.grid.3x3")
        case .menuBar: return ("Menu Bar", "menubar.rectangle")
        case .windows: return ("Windows & Gestures", "rectangle.split.2x2")
        case .input: return ("Typing & Input", "keyboard")
        case .capture: return ("Capture", "camera.viewfinder")
        case .clipboard: return ("Clipboard", "doc.on.clipboard")
        case .automation: return ("Automation", "hand.draw")
        case .ai: return ("AI", AOMSymbol.ask)
        case .shortcuts: return ("Shortcuts", "command")
        case .permissions: return ("Privacy", "checkmark.shield")
        case .data: return ("Advanced", "externaldrive")
        case .about: return ("About", "info.circle")
        }
    }

    /// 7.42.1 (startup report U04): the sidebar's name. In a 900 pt window
    /// the sidebar showed "Windows &…" and "Typing & In…"; the two new panes
    /// take one word there, and the pane's title, the tooltip, VoiceOver
    /// and search keep the full name.
    var sidebarTitle: String {
        switch self {
        case .windows: "Windows"
        case .input: "Typing"
        default: title
        }
    }

    var symbol: String { aomTitleMetadata.symbol }


    /// Panes that are a complete view of their own (live status, recorders)
    /// rather than a list of rows; their rows still answer search.
    var isDashboard: Bool { self == .shortcuts || self == .permissions || self == .ai || self == .changed }

}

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

/// 9.3.1: the saved value a row's control shows. A row is made once, and nothing
/// told it of a change: a click on its name saved the new value and left the
/// switch where it was, and so did Reset Preferences and a tool's own page.
struct HubSaved<Value: Equatable, Row: View>: View {
    private let saved: Binding<Value>
    private let row: (Binding<Value>) -> Row
    @State private var shown: Value

    init(_ saved: Binding<Value>, @ViewBuilder row: @escaping (Binding<Value>) -> Row) {
        self.saved = saved
        self.row = row
        _shown = State(initialValue: saved.wrappedValue)
    }

    var body: some View {
        let value = shown
        row(Binding(get: { value }, set: { shown = $0; saved.wrappedValue = $0 }))
            .onAppear { look() }
            .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in look() }
    }

    private func look() {
        let now = saved.wrappedValue
        if now != shown { shown = now }
    }
}

struct ClipboardPreferenceRow: View {
    @ObservedObject private var prefs = ClipboardPreferences.shared
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let keyPath: ReferenceWritableKeyPath<ClipboardPreferences, Bool>

    var body: some View {
        let value = Binding(
            get: { prefs[keyPath: keyPath] },
            set: { prefs[keyPath: keyPath] = $0; NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
        )
        HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle,
                    onLabelTap: { value.wrappedValue.toggle() }) {
            Toggle("", isOn: value)
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .accessibilityLabel(title)
        }
    }
}

/// 9.3.1: the two modifiers of pasting, with the keys each can be, as on the
/// Clipboard page. All four were offered to both: ⇧ for quick paste, ⌘ for plain
/// text or the other one's key were put back without a word.
struct ClipboardModifierRow: View {
    enum Role { case quick, plain }

    @ObservedObject private var prefs = ClipboardPreferences.shared
    let role: Role
    let title: String
    let subtitle: String

    /// Pure: what `role` can be while quick paste has `quick`.
    static func choices(_ role: Role, quick: ClipboardPreferences.Modifier) -> [ClipboardPreferences.Modifier] {
        ClipboardPreferences.Modifier.allCases.filter { role == .quick ? $0 != .shift : $0 != .command && $0 != quick }
    }

    var body: some View {
        let value = Binding(get: { role == .quick ? prefs.quickModifier : prefs.plainModifier }, set: { new in
            if role == .quick { prefs.quickModifier = new } else { prefs.plainModifier = new }
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        })
        HubRowShell(icon: "command", tint: .indigo, title: title, subtitle: subtitle) {
            AOMPopUp(title, selection: value) {
                ForEach(Self.choices(role, quick: prefs.quickModifier)) { choice in
                    Text(choice.symbol + " " + choice.rawValue.capitalized).tag(choice)
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel(title)
        }
    }
}

/// Link cards fetch page titles and images only while private web previews
/// are on (clipboard P03), so the row is disabled and says why until then.
struct ClipboardLinkCardsRow: View {
    @ObservedObject private var prefs = ClipboardPreferences.shared

    var body: some View {
        ClipboardPreferenceRow(icon: "link.badge.plus", tint: .teal, title: "Link cards",
                               subtitle: prefs.networkPreviews ? "Show page titles and images on link cards"
                                                               : "Turn on Link previews to show page titles and images",
                               keyPath: \.linkCards)
            .dependentSetting(on: prefs.networkPreviews)
    }
}

// MARK: - Row chrome

struct HubRowShell<Control: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    /// A dependent option, indented under the row it depends on (e.3).
    var indent = false
    /// Clicking the label side performs this (a switch row flips its switch).
    var onLabelTap: (() -> Void)?
    let control: Control

    init(icon: String, tint: Color, title: String, subtitle: String, indent: Bool = false,
         onLabelTap: (() -> Void)? = nil, @ViewBuilder control: () -> Control) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.indent = indent
        self.onLabelTap = onLabelTap
        self.control = control()
    }

    /// 7.34 (spec UX-04): Settings rows are `AOMSettingRow`s, one row for
    /// every page. 9.0 (second pass): a control's row is its words and the
    /// control, as in System Settings; a grey glyph in front of every row
    /// said nothing and made the pane look like a wireframe. The pane's icon
    /// is in its header. (`icon` and `tint` stay for the call sites.)
    var body: some View {
        AOMSettingRow(title, detail: subtitle.isEmpty ? nil : subtitle, indent: indent,
                      showsDivider: false, onLabelTap: onLabelTap) {
            control
        }
    }
}

/// Choices with a few short labels read better side by side than behind a
/// pop-up (the CleanShot 5 settings critique): up to four options of up to
/// eight characters become a segmented control.
enum HubChoiceStyle {
    static func segmented(_ labels: [String]) -> Bool {
        labels.count >= 2 && labels.count <= 4 && labels.allSatisfy { $0.count <= 8 }
    }
}

/// Segments for a few short choices, a menu that sizes to its content for the
/// rest: a fixed width cuts long or localized labels.
struct HubChoicePicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(label: String, value: Value)]

    var body: some View {
        Group {
            if HubChoiceStyle.segmented(options.map(\.label)) {
                AOMSegmented(title, selection: $selection) { choices }
            } else {
                AOMPopUp(title, selection: $selection) { choices }.labelsHidden()
            }
        }
        .fixedSize()
        .accessibilityLabel(title)
    }

    private var choices: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { _, option in Text(option.label).tag(option.value) }
    }
}

struct HubToggleRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let key: String
    let fallback: Bool

    var body: some View {
        HubSaved(aomSettingBool(key, fallback)) { value in
            // The label is part of the control: clicking it flips the switch.
            HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle,
                        onLabelTap: { value.wrappedValue.toggle() }) {
                Toggle("", isOn: value)
                    .labelsHidden()
                    .toggleStyle(AOMRowSwitchStyle())
                    .accessibilityLabel(title)
            }
        }
    }
}

/// A row that says what it stores.
@MainActor
protocol SettingStoring {
    var stored: [SettingStored] { get }
}

extension HubToggleRow: SettingStoring {
    var stored: [SettingStored] { [.flag(key, fallback)] }
}

extension HubChoiceRow: SettingStoring {
    var stored: [SettingStored] { [.text(key, fallback, options)] }
}

extension HubIntChoiceRow: SettingStoring {
    var stored: [SettingStored] {
        [.init(key: key, usual: .number(Double(fallback)),
               names: Dictionary(options.map { (.number(Double($0.value)), $0.label) }, uniquingKeysWith: { first, _ in first }))]
    }
}

extension HubSliderRow: SettingStoring {
    var stored: [SettingStored] { [.number(key, fallback, percent: percent, decimals: decimals)] }
}

extension SnapOptionRow: SettingStoring {
    var stored: [SettingStored] { (row as? any SettingStoring)?.stored ?? [] }
}

extension HUDFeedbackChoiceRow: SettingStoring {
    var stored: [SettingStored] {
        let none = HUDPreferences.read(defaults: UserDefaults(suiteName: "com.kyw.allofmacos.nothing-saved") ?? .standard)
        return [.text(key, none[keyPath: fallback], options)]
    }
}

extension HUDFeedbackKindRow: SettingStoring {
    var stored: [SettingStored] { [.flag(key, true)] }
}

/// 9.3.1: an option of the title-bar snap, which does something only while Swipe
/// to snap is on. It could be set with the snap off, and nothing came of it.
struct SnapOptionRow<Row: View>: View {
    @AppStorage(TitleBarWindowSnap.enabledKey) private var isOn = false
    private let row: Row

    init(@ViewBuilder row: () -> Row) { self.row = row() }

    var body: some View {
        row.dependentSetting(on: isOn)
            .help(isOn ? "" : "Turn on Swipe to snap first")
    }
}

struct HubChoiceRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let key: String
    let fallback: String
    let options: [(label: String, value: String)]
    var width: CGFloat = 176

    var body: some View {
        HubSaved(aomSettingString(key, fallback)) { value in
            HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle) {
                HubChoicePicker(title: title, selection: value, options: options)
                    .frame(minWidth: width, alignment: .trailing)
            }
        }
    }
}

/// Resolve absent/invalid values through the same legacy-aware model as
/// the presenter. Creating or displaying a Settings row never saves a default.
private struct HUDFeedbackChoiceRow: View {
    let title: String
    let detail: String
    let symbol: String
    let key: String
    let options: [(label: String, value: String)]
    let fallback: KeyPath<HUDPreferences, String>
    @AppStorage private var value: String?

    init(title: String, detail: String, symbol: String, key: String,
         options: [(label: String, value: String)], fallback: KeyPath<HUDPreferences, String>) {
        self.title = title; self.detail = detail; self.symbol = symbol; self.key = key
        self.options = options; self.fallback = fallback
        _value = AppStorage(key)
    }

    var body: some View {
        let current = value.flatMap { candidate in options.contains { $0.value == candidate } ? candidate : nil }
            ?? HUDPreferences.read()[keyPath: fallback]
        let selection = Binding(get: { current }, set: { new in
            if key == HUDPreferences.modeKey, let mode = HUDFeedbackMode(rawValue: new) {
                HUDPreferences.setMode(mode)
                if mode == .off { GestureHUD.shared.dismiss() }
            } else {
                value = new
            }
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        })
        HubRowShell(icon: symbol, tint: .teal, title: title, subtitle: detail) {
            HubChoicePicker(title: title, selection: selection, options: options)
        }
    }
}

private struct HUDFeedbackKindRow: View {
    let title: String
    let symbol: String
    let key: String
    @AppStorage private var value: Bool?
    @AppStorage(HUDPreferences.modeKey) private var mode: String?

    init(title: String, symbol: String, key: String) {
        self.title = title; self.symbol = symbol; self.key = key
        _value = AppStorage(key)
    }

    var body: some View {
        let all = mode == HUDFeedbackMode.all.rawValue
        let selection = Binding(get: { value ?? true }, set: {
            value = $0
            NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        })
        HubRowShell(icon: symbol, tint: .teal, title: title,
                    subtitle: all ? "" : "Available with All Feedback",
                    onLabelTap: all ? { selection.wrappedValue.toggle() } : nil) {
            Toggle(title, isOn: selection)
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .accessibilityLabel(title)
        }
        .aomDependentRows(enabled: all)
    }
}

struct HubIntChoiceRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let key: String
    let fallback: Int
    let options: [(label: String, value: Int)]
    var width: CGFloat = 130
    /// What the choice does at once, for a value nothing listens to.
    var apply: () -> Void = {}

    var body: some View {
        HubSaved(aomSettingInt(key, fallback)) { value in
            HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle) {
                HubChoicePicker(title: title, selection: Binding(get: { value.wrappedValue },
                                                                 set: { value.wrappedValue = $0; apply() }), options: options)
                    .frame(minWidth: width, alignment: .trailing)
            }
        }
    }
}

struct HubSliderRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let key: String
    let fallback: Double
    let range: ClosedRange<Double>
    let step: Double
    let percent: Bool
    /// Digits after the point when not a percentage (3.3.3: 2 for 0.25 s and
    /// the 0.02–0.3 hysteresis, which one digit would round).
    var decimals = 1

    @State private var liveValue: Double?
    /// 9.2 (re-review 15-8): each step of a drag is written, so what reads the
    /// value shows it, but the parts of AOM that apply settings are told once,
    /// when the slider rests. Eight of them read theirs again at every step.
    @State private var notice = AOMTypingSave()

    /// The nearest step from the lower bound, as a stepped slider rounds
    /// (`AOMRowSlider` decides whether ticks are drawn).
    private func stepped(_ value: Double) -> Double {
        AOMRowSlider.snapped(value, range: range, step: step)
    }

    private func label(_ value: Double) -> String {
        percent ? AOMRowSlider.percent(value) : String(format: "%.\(decimals)f", value)
    }

    /// The shared row slider (`AOMRowSlider`: 160 pt track, 48 pt value in
    /// Caption digits), so these line up with the Audio and Capture pages.
    var body: some View {
        let value = liveValue ?? aomSettingDouble(key, fallback).wrappedValue
        HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle) {
            AOMRowSlider(title, value: Binding(
                get: { value },
                set: { newValue in
                    let snapped = stepped(newValue)
                    // A free slider reports every pixel; write once per step.
                    guard snapped != (liveValue ?? value) else { return }
                    liveValue = snapped
                    // Persist on the fly so other surfaces observe it too;
                    // the label updates from liveValue without waiting.
                    UserDefaults.standard.set(snapped, forKey: key)
                    notice.soon(after: 0.2) { NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
                }), in: range, step: step > 0 ? step : nil, format: { label($0) })
                .labelsHidden()
        }
        .onAppear { look() }
        .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in look() }
    }

    /// 9.3.1: a slider nobody had moved didn't follow a change made elsewhere.
    private func look() {
        let saved = aomSettingDouble(key, fallback).wrappedValue
        if liveValue != saved { liveValue = saved }
    }
}

struct HubActionRow<Actions: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let actions: Actions

    init(icon: String, tint: Color, title: String, subtitle: String, @ViewBuilder actions: () -> Actions) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle) { actions }
    }
}

// MARK: - Special rows

/// 7.8: the launcher theme, with each theme's swatch, and a way to see it.
struct LauncherThemeRow: View {
    @ObservedObject private var look = AOMLauncherAppearance.shared

    var body: some View {
        HubRowShell(icon: "paintpalette", tint: .indigo, title: "Launcher theme", subtitle: look.theme.schemeLabel) {
            HStack(spacing: AOMSpace.x2) {
                AOMPopUp("", selection: Binding(get: { look.theme.id },
                                              set: { look.setTheme(AOMLauncherTheme.named($0)) })) {
                    ForEach(AOMLauncherTheme.all) { theme in
                        Label { Text(theme.name) } icon: { Image(nsImage: AOMLauncherThemeSwatch.image(theme, side: 14)) }
                            .tag(theme.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Launcher theme")
                Button("Try in Launcher") { AOMLauncherController.shared.show(route: .themes) }
                    .help("Opens the launcher's Theme screen: ↑↓ tries each theme")
            }
        }
    }
}

struct LaunchAtLoginRow: View {
    /// 9.2 (re-review 15-12): asked for as the row appears. As this property's
    /// first value it asked another process each time the row was made.
    @State private var enabled = false
    /// 9.3.1: why it isn't what was asked for. macOS takes the change and keeps
    /// AOM out all the same once it was turned off in Login Items; the switch
    /// said on, and a refusal was only in the log.
    @State private var hold: Hold?
    /// Counted so that the row is drawn after each: a switch macOS didn't take
    /// has the value it had, and stayed as the click left it.
    @State private var changes = 0

    enum Hold: Equatable {
        case needsApproval, refused(String)

        /// Pure: what stands between what was asked for and how it is.
        static func after(asking wanted: Bool, status: SMAppService.Status, error: String?) -> Hold? {
            guard (status == .enabled) != wanted else { return nil }
            if wanted, status == .requiresApproval { return .needsApproval }
            return .refused(error ?? "macOS gave no reason.")
        }

        var words: String {
            switch self {
            case .needsApproval: "Allow All of MacOS in System Settings › General › Login Items"
            case .refused(let reason): "macOS didn’t change it: \(reason)"
            }
        }
    }

    var body: some View {
        let _ = changes
        HubRowShell(icon: "power", tint: .blue, title: "Launch at login",
                    subtitle: hold?.words ?? "", onLabelTap: { change(to: !enabled) }) {
            HStack(spacing: AOMSpace.x2) {
                if hold == .needsApproval {
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(AOMSoftButtonStyle())
                }
                Toggle("", isOn: Binding(get: { enabled }, set: { change(to: $0) }))
                    .labelsHidden()
                    .toggleStyle(AOMRowSwitchStyle())
                    .accessibilityLabel("Launch at login")
            }
        }
        .onAppear { look() }
        // It can be turned off in System Settings › General › Login Items.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() {
        let status = SMAppService.mainApp.status, now = status == .enabled
        if now != enabled { enabled = now }
        // 9.6.2: one that waits for the person says so whenever it is looked at.
        if status == .requiresApproval { hold = .needsApproval } else if now || hold == .needsApproval { hold = nil }
    }

    private func change(to wanted: Bool) {
        var problem: String?
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            settingsLog.error("Failed to update login item: \(error.localizedDescription, privacy: .public)")
            problem = error.localizedDescription
        }
        look()
        changes &+= 1
        hold = Hold.after(asking: wanted, status: SMAppService.mainApp.status, error: problem)
        if hold == nil { NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
    }
}

/// The accent swatches: the palette-row dot size, the shared selection ring.
struct AccentColorRow: View {
    @EnvironmentObject private var shell: AOMShellModel

    var body: some View {
        HubRowShell(icon: "paintpalette.fill", tint: .pink, title: "Highlight color", subtitle: "") {
            HStack(spacing: AOMSpace.x2) {
                ForEach(AccentColorChoice.allCases) { choice in
                    let selected = shell.accent == choice
                    Button {
                        shell.choose(choice)
                    } label: {
                        Circle()
                            .fill(choice.color)
                            .frame(width: AOMFeatureSize.swatchSmall, height: AOMFeatureSize.swatchSmall)
                            .overlay {
                                Circle().strokeBorder(selected ? Color.primary.opacity(AOMDim.behind) : AOMFill.page(.pressed),
                                                      lineWidth: selected ? AOMFeatureSize.swatchRing : 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .help(choice.rawValue.capitalized)
                    .accessibilityLabel(choice.rawValue.capitalized)
                    .accessibilityAddTraits(.aomSelected(selected))
                }
            }
        }
    }
}

// MARK: - Catalog

enum AdvancedSheet: String, Identifiable {
    case gestures, shortcuts, permissions, backups, clipboardDetail, captureDetail, linkRules
    var title: String {
        switch self {
        case .gestures: "Automation Inputs"
        case .shortcuts: "Shortcut Recorder"
        case .permissions: "Permissions"
        case .backups: "Backups"
        case .clipboardDetail: "Clipboard Storage"
        case .captureDetail: "Capture Options"
        case .linkRules: "Link Rules"
        }
    }
}

@MainActor
enum SettingsCatalog {
    /// 8.3 (UI pass): the requirement is named only on a Mac that lacks it
    /// (it read "needs macOS 26" on macOS 26 and later too).
    static var launcherMaterialNote: String {
        if #available(macOS 26, *) { return "Frosted blur or Liquid Glass" }
        return "Liquid Glass needs macOS 26"
    }

    static func items(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        generalItems(sheet: sheet) + menuBarItems() + captureItems() + clipboardItems(sheet: sheet)
            + automationItems(sheet: sheet) + permissionItems(sheet: sheet)
            + aiItems() + dataItems(sheet: sheet) + aboutItems() + extraItems()
    }

    /// A search-only dashboard row cannot clear the query or change panes
    /// on its own. Click, Return and the context menu all use reveal().
    private static func destination(_ id: String, _ category: SettingsCategory, _ title: String,
                                    _ detail: String, _ keywords: [String], _ symbol: String) -> SettingItem {
        let label = SettingsDashboardResult(id: id, title: title, detail: detail, symbol: symbol)
        return SettingItem(id: id, category: category, title: title, subtitle: detail, keywords: keywords,
                           content: AnyView(label), group: groups[id], navigationOnly: true)
    }

    private static func aiItems() -> [SettingItem] {
        [
            destination("ai-providers", .ai, "AI Providers", "API keys and local models for Ask AI",
                        ["ai", "provider", "api key", "ollama", "claude", "openai", "인공지능", "모델", "키"], AOMSymbol.ask),
            destination("ai-model", .ai, "Ask AI Model", "Model and effort for Ask AI in the launcher",
                        ["ask ai", "model", "effort", "launcher", "모델", "질문"], "text.bubble"),
            destination("ai-instructions", .ai, "AI Instructions", "Added to every question",
                        ["instructions", "prompt", "tone", "language", "지시", "프롬프트"], "text.quote"),
            destination("ai-records", .ai, "AI Records Access", "What a question may read (@mentions)",
                        ["records", "mentions", "@mac", "wiki", "privacy", "기록", "개인정보"], "lock.doc"),
            destination("ai-agents", .ai, "Agents", "Claude Code and Codex in the launcher",
                        ["agent", "claude code", "codex", "cli", "에이전트"], "terminal"),
        ]
    }

    private static func item(_ id: String, _ category: SettingsCategory, _ title: String,
                             _ subtitle: String, _ keywords: [String], _ content: Content) -> SettingItem {
        SettingItem(id: id, category: category, title: title, subtitle: subtitle, keywords: keywords, content: content.view,
                    group: groups[id], stored: SettingKeys.special[id] ?? content.stored)
    }

    /// A row's view with what it stores, as the row itself knows.
    struct Content {
        let view: AnyView
        let stored: [SettingStored]
    }

    private static func made(_ view: some View) -> Content {
        Content(view: AnyView(view), stored: (view as? any SettingStoring)?.stored ?? [])
    }

    /// Groups inside each category, in display order of first appearance.
    /// Titles are sentence case like every section title (c.2).
    private static let groups: [String: String] = [
        "launchAtLogin": "Startup", "shortcutsUsed": "Startup",
        "appearance": "Theme", "theme": "Theme", "accentColor": "Theme",
        "translucentWindow": "Glass", "translucentLevel": "Glass",
        "contexts": "Contexts", "modules": "On and off", "moduleSettings": "Settings for each tool",
        "launcherTheme": "Launcher", "launcherInput": "Launcher", "launcherOpacity": "Launcher", "launcherMaterial": "Launcher",
        "launcherFavorites": "Launcher",
        "hud": "Feedback", "hudPosition": "Feedback", "hudSize": "Feedback", "hudScreen": "Feedback",
        "hudValues": "Feedback", "hudGestures": "Feedback", "hudCompleted": "Feedback",
        "inputSourcesAtOnce": "Input Sources", "inputSourcesSwitch": "Input Sources", "inputSourcesRules": "Input Sources",
        "inputSourcesRemember": "Input Sources", "inputSourcesFallback": "Input Sources", "typingAutoFix": "Input Sources",
        "appKeys": "Apps from the Keyboard",
        "linkRules": "Links", "wholeFileNames": "Files", "finderPictures": "Files",
        // 7.28
        "windowDim": "Focus and Presenting", "presenter": "Focus and Presenting", "scratchpad": "Focus and Presenting",
        "soundOutputOrder": "Connections and Devices", "connectionAlerts": "Connections and Devices",
        // The window-tiling rows mirror the Window Tiling page and use its
        // row names, in boxes of 8 rows or fewer (e.2).
        "titleBarSnap": "Window Tiling", "titleBarSnapGrid": "Window Tiling", "titleBarSnapAlmost": "Window Tiling",
        "titleBarSnapNativeTiling": "Window Tiling", "titleBarSnapHotkeys": "Window Tiling",
        "titleBarSnapTooltip": "Window Tiling", "snapAssist": "Window Tiling", "stashWindows": "Stash and Reopen", "reopenClosed": "Stash and Reopen",
        "titleBarSnapHoldCancel": "Title-bar Gestures", "titleBarSnapSensitivity": "Title-bar Gestures",
        "titleBarSnapMotionPause": "Title-bar Gestures", "titleBarSnapTabs": "Title-bar Gestures",
        "titleBarSnapSuperAnywhere": "Title-bar Gestures",
        "spaceSwipe": "Dock & Menu Bar", "dockPinchQuit": "Dock & Menu Bar", "dockGestures": "Dock & Menu Bar",
        "dockDoublePinch": "Dock & Menu Bar", "appMenuGestures": "Dock & Menu Bar",
        "menuBarGestures": "Dock & Menu Bar", "menuBarScrollToTop": "Dock & Menu Bar",
        "mcButtons": "Mission Control", "missionControlGestures": "Mission Control",
        "groupByFolder": "Automation List",
        "captureFormat": "Screenshots", "captureQuality": "Screenshots", "showsCursor": "Screenshots",
        "windowShadow": "Screenshots", "playsSound": "Screenshots", "selfTimer": "Screenshots",
        "pixelSnap": "Selecting", "snapSelection": "Selecting", "captureParts": "Selecting", "freezeScreen": "Selecting",
        "crosshair": "Selecting", "magnifier": "Selecting",
        "overlay": "After Capture", "ocrLineBreaks": "After Capture", "captureDetail": "After Capture",
        "historyCapacity": "History", "historyRetention": "History",
        "recordingFPS": "Recording", "recordingFormat": "Recording", "recordingAudio": "Recording",
        "recordingScaleTo1x": "Recording", "recordingHidesDesktopIcons": "Recording",
        "clickIndicators": "Recording Overlays", "recordingCursorHighlight": "Recording Overlays",
        "cameraOverlay": "Recording Overlays", "keystrokeOverlay": "Recording Overlays",
        "clipboardCompact": "Shelf", "clipboardCapture": "Shelf", "clipboardPreviews": "Shelf",
        "clipboardLinkCards": "Shelf",
        "clipboardQuickModifier": "Pasting", "clipboardPlainModifier": "Pasting",
        "clipboardStorage": "History",
        "gestures": "Automations", "forceTouchStageHysteresis": "Force Touch",
        "hyperKey": "Keyboard & Mouse", "keyRemaps": "Keyboard & Mouse", "reverseWheel": "Keyboard & Mouse", "buttonDrag": "Keyboard & Mouse", "mouseNavigationAssist": "Keyboard & Mouse",
        "launcherShortcut": "From Any App", "quickEntryShortcut": "From Any App",
        "launcherRows": "Launcher", "launcherHotkeys": "Launcher", "shortcutRecorder": "Screen Capture",
        "permissions": "Access", "privacySettings": "Access",
        "backups": "Your Data", "reset": "Your Data", "tutorial": "Help",
    ]

    private static func feedbackItems() -> [SettingItem] {
        let terms = ["feedback", "hud", "overlay", "오버레이", "알림"]

        func choice(_ id: String, _ title: String, _ detail: String, symbol: String, key: String,
                    variants: [(label: String, value: String)], fallback: KeyPath<HUDPreferences, String>,
                    words: [String] = []) -> SettingItem {
            item(id, .general, title, detail, terms + words,
                 made(HUDFeedbackChoiceRow(title: title, detail: detail, symbol: symbol, key: key,
                                             options: variants, fallback: fallback)))
        }
        func toggle(_ id: String, _ title: String, symbol: String, key: String, words: [String]) -> SettingItem {
            item(id, .general, title, "Available with All Feedback", terms + words,
                 made(HUDFeedbackKindRow(title: title, symbol: symbol, key: key)))
        }

        return [
            choice("hud", "On-screen feedback", "Affects AOM only. macOS feedback is unchanged.",
                   symbol: "rectangle.on.rectangle", key: HUDPreferences.modeKey,
                   variants: HUDFeedbackMode.allCases.map { ($0.title, $0.rawValue) }, fallback: \.mode.rawValue,
                   words: ["notifications", "failures", "errors", "off", "실패"]),
            choice("hudPosition", "Feedback position", "Uses the top of the display if the AOM menu item is hidden.",
                   symbol: "rectangle.topthird.inset.filled", key: HUDPreferences.positionKey,
                   variants: HUDPlacement.allCases.map { ($0.title, $0.rawValue) }, fallback: \.placement.rawValue,
                   words: ["menu bar", "notch", "노치", "위치"]),
            choice("hudSize", "Feedback size", "", symbol: "arrow.up.left.and.arrow.down.right", key: HUDPreferences.sizeKey,
                   variants: HUDSize.allCases.map { ($0.title, $0.rawValue) }, fallback: \.size.rawValue,
                   words: ["compact", "크기"]),
            choice("hudScreen", "Display for feedback", "", symbol: "display.2", key: HUDPreferences.screenKey,
                   variants: HUDScreenTarget.allCases.map { ($0.title, $0.rawValue) }, fallback: \.screen.rawValue,
                   words: ["screen", "cursor", "pointer", "화면"]),
            toggle("hudValues", "Volume and brightness changes", symbol: "speaker.wave.2", key: HUDPreferences.valueKey,
                   words: ["volume", "brightness", "볼륨", "밝기"]),
            toggle("hudGestures", "Gesture hints", symbol: "hand.draw", key: HUDPreferences.gestureKey,
                   words: ["gesture", "제스처"]),
            toggle("hudCompleted", "Completed actions", symbol: "checkmark.circle", key: HUDPreferences.completedKey,
                   words: ["success", "completed", "완료"])
        ]
    }

    private static func generalItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            // 7.36 (§14): the window in each appearance, chosen by looking.
            // 7.68 (redesign P2): one row; the samples open on request.
            // 9.0-g: these open the Appearance page, with the theme's numbers.
            item("appearance", .appearance, "Appearance", "Match the system or choose a theme", AppearanceSampleRow.keywords, made(AppearanceSampleRow())),
            item("theme", .appearance, "Theme", "Surface hue and contrast, previewed in Light and Dark", AOMThemeSettingsRow.keywords, made(AOMThemeSettingsRow())),
            // 6.5: the main window as one glass sheet over the desktop (Raycast).
            item("translucentWindow", .appearance, "Translucent window", "Let the desktop show through the main window", ["투명", "반투명", "유리", "glass", "vibrancy", "translucent", "raycast"], made(VStack(spacing: 0) { HubToggleRow(icon: "square.on.square.dashed", tint: .indigo, title: "Translucent window", subtitle: "The desktop's color shows through the main window", key: AOMTranslucency.defaultsKey, fallback: AOMTranslucency.defaultOn); GlassSolidNote(setting: .window) })),
            // 7.8 (Codex WIN-01): how much of the desktop comes through.
            item("translucentLevel", .appearance, "Window glass", "How much of the desktop shows through the main window", ["투명도", "유리", "glass", "opacity", "투명", "clear", "subtle"], made(VStack(spacing: 0) { HubChoiceRow(icon: "circle.lefthalf.striped.horizontal", tint: .indigo, title: "Window glass", subtitle: "Subtle shows a little of the desktop; Clear shows the most", key: AOMTranslucency.levelKey, fallback: AOMTranslucency.Level.balanced.rawValue, options: AOMTranslucency.Level.allCases.map { ($0.title, $0.rawValue) }); GlassSolidNote(setting: .level) })),
            item("accentColor", .appearance, "Highlight color", "Accent for buttons and selections", ["색", "컬러", "accent"], made(AccentColorRow())),
            item("launchAtLogin", .general, "Launch at login", "Start automatically at login", ["Start", "로그인", "부팅", "startup"], made(LaunchAtLoginRow())),
            // 9.3 (U8): on the first page, as a key that does two things is found by accident otherwise.
            item("shortcutsUsed", .general, "Shortcuts", "How many are set, and which do more than one thing", ["conflict", "overlap", "hotkey", "keyboard", "충돌", "겹침", "단축키"], made(AOMKeyOverlapsRow())),
            // 7.8: the launcher's theme (Raycast), opacity and material.
            item("launcherFavorites", .general, "Launcher favorites", "Reorder or remove saved apps and commands",
                 ["favorites", "favourites", "pins", "star", "즐겨찾기", "런처", "런치바", "고정", "순서", "해제"],
                 made(LauncherFavoritesRow())),
            item("launcherTheme", .general, "Launcher theme", "Colors for the launcher", ["theme", "테마", "런처", "launcher", "raycast", "dark", "light", "midnight", "ocean", "다크", "라이트"], made(LauncherThemeRow())),
            // 9.5.9: it was on since 6.8 and could be turned off only in Terminal.
            item("launcherInput", .general, "Type in English in the launcher", "The launcher opens in English and gives your input source back", ["input source", "입력 소스", "한영", "한/영", "한글", "영어", "런처", "런치바", "launcher", "english", "korean", "ime", "keyboard"], made(HubToggleRow(icon: "character.cursor.ibeam", tint: .indigo, title: "Type in English in the launcher", subtitle: "Your input source comes back when it closes", key: PaletteInputSource.defaultsKey, fallback: true))),
            item("launcherOpacity", .general, "Launcher opacity", "How much of the theme color lies over the blurred desktop", ["투명도", "불투명도", "opacity", "transparency", "런처", "launcher", "blur", "블러"], made(HubSliderRow(icon: "square.lefthalf.filled", tint: .indigo, title: "Launcher opacity", subtitle: "Lower shows more of the desktop behind", key: AOMLauncherAppearance.opacityKey, fallback: AOMLauncherAppearance.defaultOpacity, range: AOMLauncherAppearance.opacityRange, step: 0.02, percent: true))),
            item("launcherMaterial", .general, "Launcher material", "Frosted blur or Liquid Glass", ["glass", "liquid glass", "frosted", "blur", "유리", "블러", "런처", "launcher"], made(HubChoiceRow(icon: "drop.halffull", tint: .indigo, title: "Launcher material", subtitle: Self.launcherMaterialNote, key: AOMLauncherAppearance.materialKey, fallback: AOMLauncherMaterial.frosted.rawValue, options: AOMLauncherMaterial.allCases.map { ($0.title, $0.rawValue) }))),
        ] + feedbackItems() + [
            // 7.3: module switches.
            item("modules", .modules, "Modules", "Turn off the parts of AOM you don't use", ["module", "모듈", "끄기", "켜기", "off", "on", "files", "folder rules", "text actions", "focus", "mic", "input source", "ruler", "click hints", "성능", "performance"], made(AOMModuleSwitchesRows())),
            item("moduleSettings", .modules, "Tool settings", "Open the settings of each tool", AOMModuleSettingsLinks.keywords, made(AOMModuleSettingsLinks())),
            item("contexts", .contexts, "Contexts", "Class, Build and Everyday, and what turns each on", AOMContextSettingsRows.keywords, made(AOMContextSettingsRows())),
            // Per-app input sources (Input Source Pro parity).
            item("dictation", .input, "Dictation", "Speak into the focused field using on-device recognition", ["voice", "microphone", "받아쓰기"], made(DictationSettingsView())),
            // 7.28 (DeepSeek roadmap-16): dimming, presenting, the scratchpad, connections.
            item("windowDim", .general, "Dim behind the front window", "Everything but the window you're in gets darker", ["hazeover", "dim", "focus", "창 딤", "어둡게", "집중"], made(WindowDimSettingsView())),
            item("presenter", .general, "Presenting", "Draw on screen, spotlight or highlight the pointer", ["presentify", "draw", "annotate", "spotlight", "pointer", "발표", "필기", "스포트라이트", "keystrokes", "keys", "누른 키"], made(PresenterSettingsView())),
            item("scratchpad", .general, "Scratchpad", "Notes at the edge of the screen", ["sidenotes", "notes", "memo", "scratch", "메모", "스크래치"], made(ScratchpadSettingsView())),
            item("soundOutputOrder", .general, SoundOutputOrderRow.title, SoundOutputOrderRow.detail, ["sound", "audio", "output", "speaker", "airpods", "headphones", "소리", "출력", "스피커", "에어팟", "이어폰", "우선순위", "순서", "모니터"], made(SoundOutputOrderRow())),
            item("connectionAlerts", .general, "Connections and devices", "New-connection alerts, Bluetooth batteries, 2FA codes and linked items", ["little snitch", "firewall", "airbuddy", "battery", "2fa", "totp", "hookmark", "방화벽", "배터리", "인증"], made(ConnectionAlertsSettingsView())),
            item("inputSourcesAtOnce", .input, QuickInputSwitchRow.title, QuickInputSwitchRow.detail, ["input source", "입력 소스", "한영", "한/영", "한영 전환", "씹힘", "캡스락", "caps lock", "korean", "english", "right command", "오른쪽 커맨드"], made(QuickInputSwitchRow())),
            item("appKeys", .input, AppKeysRow.title, AppKeysRow.detail, ["rcmd", "right command", "오른쪽 커맨드", "앱 열기", "앱 전환", "letter", "글자", "switch app", "카카오톡", "launch"], made(AppKeysRow())),
            item("inputSourcesSwitch", .input, "Switch input sources by app", "Each app types in the input source you choose", ["input source", "입력 소스", "한영", "한/영", "한글", "영어", "korean", "english", "keyboard", "자판", "input source pro"], made(InputSourcesSwitchRow())),
            item("inputSourcesBadge", .input, "Show the input source when it changes", "A 한 or A badge beside the cursor", ["input source", "입력 소스", "한영", "한/영", "badge", "배지", "indicator", "표시", "cursor", "커서", "input source pro", "showyedge"], made(InputSourcesBadgeRow())),
            item("inputSourcesRules", .input, "Apps and their input sources", "Terminal in English, KakaoTalk in Korean", ["input source", "입력 소스", "한영", "terminal", "터미널", "kakaotalk", "카카오톡", "app", "앱"], made(InputSourcesRulesRows())),
            item("inputSourcesRemember", .input, "Remember in other apps", "Apps without a rule get back the input source they used last", ["remember", "기억", "input source", "입력 소스", "한영"], made(InputSourcesRememberRow())),
            item("typingAutoFix", .input, "Fix Korean typed in English", "dkssud becomes 안녕 as you press Space", ["한영 자동", "자동 변환", "오타", "dkssud", "korean", "english", "layout", "typing", "input source", "입력 소스"], made(TypingAutoFixRow())),
            item("inputSourcesFallback", .input, "Other apps", "The input source for apps without a rule", ["default", "기본", "input source", "입력 소스", "한영"], made(InputSourcesFallbackRow())),
            // Link rules (Velja/Choosy): which browser opens which link, tracking parameters removed.
            item("finderPictures", .general, FinderPicturesRow.title, FinderPicturesRow.detail, ["finder", "paste", "image", "picture", "clipboard", "파인더", "그림", "붙여넣기", "이미지", "파일로"], made(FinderPicturesRow())),
            item("wholeFileNames", .general, WholeFileNamesRow.title, WholeFileNamesRow.detail, ["korean", "한글", "파일 이름", "자소", "깨짐", "ㅎㅏㄴ", "nfc", "nfd", "windows", "윈도우", "zip", "압축"], made(WholeFileNamesRow())),
            item("linkRules", .general, "Link rules", "Open links in the browser you choose and remove tracking parameters", ["link", "링크", "browser", "브라우저", "default browser", "기본 브라우저", "safari", "chrome", "utm", "fbclid", "tracking", "추적", "velja", "choosy", "router", "라우터"], made(HubActionRow(icon: "arrow.triangle.branch", tint: .blue, title: "Link rules", subtitle: "Open links in the browser you choose, without tracking parameters") {
                Button("Edit Link Rules…") { sheet.wrappedValue = .linkRules }
            })),
            // Window tiling: the Window Tiling page's row names. Words of the
            // old titles stay searchable as keywords ("title-bar", "snap").
            item("titleBarSnap", .windows, "Swipe to snap", "Swipe two fingers on a title bar to snap the window", ["snap", "swish", "스냅", "창", "트랙패드", "trackpad", "title-bar"], made(HubToggleRow(icon: "hand.draw", tint: .indigo, title: "Swipe to snap", subtitle: "Swipe two fingers on a title bar to snap the window", key: TitleBarWindowSnap.enabledKey, fallback: false))),
            item("titleBarSnapGrid", .windows, "Grid", "2 × 2 halves and quarters, 3 × 2 thirds and sixths, or 3 × 3 ninths", ["grid", "thirds", "sixths", "ninths", "3분할", "삼분할", "6분할", "9분할", "격자", "그리드", "swish", "스냅", "title-bar", "snap"], made(SnapOptionRow { HubChoiceRow(icon: "square.grid.3x3", tint: .indigo, title: "Grid", subtitle: "2 × 2 keeps halves and quarters only", key: TitleBarWindowSnap.gridKey, fallback: TitleBarWindowSnap.grid().rawValue, options: SwishSnap.Grid.allCases.map { (label: $0.rawValue.replacingOccurrences(of: "x", with: " × "), value: $0.rawValue) }) })),
            item("titleBarSnapAlmost", .windows, "Almost maximize", "Swipe up to fill almost the whole screen; swipe up again to maximize", ["almost", "maximize", "최대화", "거의", "여백", "swish", "스냅"], made(SnapOptionRow { HubToggleRow(icon: "arrow.up.left.and.arrow.down.right", tint: .indigo, title: "Almost maximize", subtitle: "Swipe up again to maximize", key: TitleBarWindowSnap.almostKey, fallback: false) })),
            item("titleBarSnapNativeTiling", .windows, "Native window tiling", "Halves, quarters and Fill use macOS's own tiling where the app offers Window › Move & Resize (macOS 15 or later); other places use AOM's engine", ["native", "tiling", "타일링", "창 타일링", "네이티브", "기본", "macos", "move & resize", "이동 및 크기 조절", "fill", "채우기", "swish", "스냅"], made(HubToggleRow(icon: "rectangle.split.2x2", tint: .indigo, title: "Native window tiling", subtitle: "Use macOS tiling for halves, quarters and Fill", key: TitleBarWindowSnap.nativeTilingKey, fallback: false))),
            item("titleBarSnapHotkeys", .windows, "Keyboard shortcuts", "⌃⌥ with the arrows, WASD, IJKL, HJKL or ,AOE moves the front window like a swipe; add ⌘ for the display that way or ⇧ for the 3 × 2 grid", ["hotkey", "keyboard", "shortcut", "단축키", "키보드", "arrows", "화살표", "wasd", "ijkl", "hjkl", ",aoe", "aoe", "dvorak", "드보락", "swish", "스냅", "snap"], made(SnapOptionRow { HubChoiceRow(icon: "keyboard", tint: .indigo, title: "Keyboard shortcuts", subtitle: "⌃⌥ and four keys swipe the front window", key: TitleBarWindowSnap.hotkeysKey, fallback: SwishSnap.HotkeyScheme.off.rawValue, options: [("Off", "off"), ("⌃⌥ Arrows", "arrows"), ("⌃⌥ WASD", "wasd"), ("⌃⌥ IJKL", "ijkl"), ("⌃⌥ HJKL", "hjkl"), ("⌃⌥ ,AOE", SwishSnap.HotkeyScheme.dvorak.rawValue)]) })),
            item("titleBarSnapTooltip", .windows, "Gesture tooltip", "Name where the window goes beside the pointer while you swipe", ["tooltip", "툴팁", "label", "이름", "pointer", "포인터", "preview", "미리보기", "swish", "스냅"], made(HubToggleRow(icon: "text.bubble", tint: .indigo, title: "Gesture tooltip", subtitle: "Name where the window goes beside the pointer", key: TitleBarWindowSnap.tooltipKey, fallback: true))),
            item("snapAssist", .windows, "Fill the other side", "The other windows show beside one you snap; click one to put it there", ["snap assist", "스냅 어시스트", "나머지", "반쪽", "half", "split", "분할", "tiling", "창"], made(HubToggleRow(icon: "rectangle.righthalf.inset.filled.arrow.right", tint: .blue, title: "Fill the other side", subtitle: "The other windows show beside one you snap; click one to put it there", key: EverydaySettings.snapAssistKey, fallback: false))),
            item("titleBarSnapHoldCancel", .windows, "Hold still to cancel", "Seconds of resting fingers that cancel a title-bar, top-bar or Dock gesture (0 = off)", ["cancel", "취소", "hold", "가만히", "swish", "2초"], made(HubSliderRow(icon: "hand.raised", tint: .indigo, title: "Hold still to cancel", subtitle: "Seconds of resting fingers (0 = off)", key: TitleBarWindowSnap.holdCancelKey, fallback: TitleBarWindowSnap.holdCancelDefault, range: 0...3, step: 0.5, percent: false))),
            item("titleBarSnapSensitivity", .windows, "Swipe sensitivity", "How little travel starts a title-bar swipe (1 = 3.3.1, higher reacts sooner)", ["sensitivity", "민감도", "반응", "속도", "swish", "스냅", "snap"], made(SnapOptionRow { HubSliderRow(icon: "speedometer", tint: .indigo, title: "Swipe sensitivity", subtitle: "Higher reacts after less travel", key: TitleBarWindowSnap.sensitivityKey, fallback: TitleBarWindowSnap.sensitivityDefault, range: 0.5...2, step: 0.05, percent: false, decimals: 2) })),
            item("titleBarSnapMotionPause", .windows, "Multi-motion pause", "Rest briefly on a swipe or pinch, then move again to start another gesture without lifting (0 = off)", ["multi", "motion", "pause", "chain", "멀티", "연속", "제스처", "멈춤", "쉬기", "swish", "스냅"], made(SnapOptionRow { HubSliderRow(icon: "pause.circle", tint: .indigo, title: "Multi-motion pause", subtitle: "Seconds of rest before the next gesture (0 = off)", key: TitleBarWindowSnap.motionPauseKey, fallback: TitleBarWindowSnap.motionPauseDefault, range: 0...1, step: 0.25, percent: false, decimals: 2) })),
            item("titleBarSnapTabs", .windows, "Tab gestures", "Pinch in on a tab to close it; tap and hold a native or Safari tab, then lift, to move it to a new window", ["tab", "tabs", "탭", "탭 닫기", "close tab", "detach", "분리", "새 윈도우", "새 창", "new window", "safari", "finder", "swish", "스냅"], made(SnapOptionRow { HubToggleRow(icon: "square.on.square", tint: .indigo, title: "Tab gestures", subtitle: "Pinch in to close a tab; tap and hold to move it to a new window", key: TitleBarWindowSnap.tabGesturesKey, fallback: true) })),
            item("titleBarSnapSuperAnywhere", .windows, "Super key: whole window", "Hold the Super key to start window gestures anywhere on a window, not only its title bar", ["super", "modifier", "보조 키", "수정자", "fn", "globe", "지구본", "anywhere", "어디서나", "창 전체", "swish", "스냅"], made(HubToggleRow(icon: "macwindow", tint: .indigo, title: "Super key: whole window", subtitle: "Hold Super to start gestures anywhere on a window", key: TitleBarWindowSnap.superAnywhereKey, fallback: false))),
            item("stashWindows", .windows, StashWindowsRow.title, StashWindowsRow.detail, ["stash", "hide window", "edge", "side", "숨기기", "가장자리", "옆", "치우기", "창"], made(StashWindowsRow())),
            item("reopenClosed", .windows, ReopenClosedRow.title, ReopenClosedRow.detail, ["reopen", "undo close", "closed", "다시 열기", "닫은 창", "되살리기", "복구", "window", "app"], made(ReopenClosedRow())),
            item("spaceSwipe", .windows, "Top-bar Space swipe", "Two fingers at the top of the screen switch Spaces", ["space", "스페이스", "화면"], made(HubToggleRow(icon: "rectangle.split.2x1", tint: .blue, title: "Top-bar Space swipe", subtitle: "Two fingers at the top of the screen switch Spaces", key: "AOMTopBarSpaceSwipe", fallback: true))),
            item("dockPinchQuit", .windows, "Dock pinch to quit", "Pinch in on a Dock icon to quit that app", ["dock", "독", "핀치"], made(HubToggleRow(icon: "dock.rectangle", tint: .pink, title: "Dock pinch to quit", subtitle: "Pinch in on a Dock icon to quit that app", key: "AOMDockPinchQuit", fallback: true))),
            item("dockGestures", .windows, "Dock gestures", "Two fingers on a Dock icon: tap and hold to activate, swipe sideways through windows, down to minimize, up to unminimize, double tap to hide, pinch out for a new window", ["dock", "독", "swish", "minimize", "최소화", "hide", "숨기기", "window", "창"], made(HubToggleRow(icon: "dock.arrow.up.rectangle", tint: .pink, title: "Dock gestures", subtitle: "Swipe, tap and hold, double tap or pinch out on a Dock icon", key: TrackpadUtilityGestures.dockGesturesKey, fallback: true))),
            item("dockDoublePinch", .windows, "Dock: pinch twice", "Pinch in twice on a Dock icon to minimize all of its windows, out twice to bring them back", ["dock", "독", "pinch", "핀치", "twice", "두 번", "minimize", "최소화", "swish"], made(HubToggleRow(icon: "dock.arrow.down.rectangle", tint: .pink, title: "Dock: pinch twice", subtitle: "Pinch in twice to minimize an app's windows, out twice to bring them back", key: TrackpadUtilityGestures.dockDoublePinchKey, fallback: true))),
            item("appMenuGestures", .windows, "Dock gestures on the app's menu", "The Dock gestures also work on the front app's own menu, its name next to the Apple menu", ["dock", "독", "app menu", "앱 메뉴", "menu bar", "메뉴 막대", "메뉴바", "swish"], made(HubToggleRow(icon: "menubar.arrow.up.rectangle", tint: .pink, title: "Dock gestures on the app's menu", subtitle: "Use the Dock gestures on the front app's name in the menu bar", key: TrackpadUtilityGestures.appMenuGesturesKey, fallback: false))),
            item("menuBarGestures", .windows, "Menu-bar gestures", "Two fingers at the top of the screen: tap and hold for the window switcher or to switch apps, double tap to unsnap, swipe down to minimize all, up to bring them back, ⌘ swipe to move snapped windows to another display", ["menu bar", "메뉴 막대", "메뉴바", "swish", "minimize", "최소화", "unsnap", "앱 전환", "app switch"], made(HubToggleRow(icon: "menubar.rectangle", tint: .blue, title: "Menu-bar gestures", subtitle: "Tap and hold, double tap, swipe up or down at the top of the screen", key: TrackpadUtilityGestures.menuBarGesturesKey, fallback: true))),
            item("menuBarScrollToTop", .windows, "Menu bar: tap to scroll to the top", "A two-finger tap on the empty part of the menu bar scrolls the front window to the top", ["scroll", "스크롤", "top", "맨 위", "위로", "menu bar", "메뉴 막대", "메뉴바", "tap", "탭", "swish"], made(HubToggleRow(icon: "arrow.up.to.line", tint: .blue, title: "Menu bar: tap to scroll to the top", subtitle: "A two-finger tap on the empty menu bar scrolls the front window up", key: TrackpadUtilityGestures.menuBarScrollToTopKey, fallback: false))),
            item("mcButtons", .windows, "Close buttons in Mission Control", "A close button on every Mission Control tile", ["mission", "미션컨트롤", "미션 컨트롤"], made(HubToggleRow(icon: "rectangle.on.rectangle", tint: .teal, title: "Close buttons in Mission Control", subtitle: MissionControlOverlayService.otherAppHandlesMissionControl() ? "Mission Control Plus is running, so AOM leaves Mission Control to it" : "Close windows straight from Mission Control", key: "AOMMissionControlButtons", fallback: true))),
            item("missionControlGestures", .windows, "Mission Control gestures", "In Mission Control and App Exposé, pinch in on a window to close it (twice: quit its app), swipe down to minimize it", ["mission", "미션 컨트롤", "미션컨트롤", "exposé", "expose", "앱 엑스포제", "close", "닫기", "minimize", "최소화", "swish"], made(HubToggleRow(icon: "rectangle.3.group", tint: .teal, title: "Mission Control gestures", subtitle: "Pinch in on a window to close it, swipe down to minimize it", key: TrackpadUtilityGestures.missionControlGesturesKey, fallback: false))),
            item("groupByFolder", .automation, "Group triggers by folder", "Organize gestures into folders", ["폴더", "그룹", "정렬"], made(HubToggleRow(icon: "folder", tint: .orange, title: "Group triggers by folder", subtitle: "Organize gestures into folders", key: "AOMGroupTriggersByFolder", fallback: false))),
        ]
    }

    private static func captureItems() -> [SettingItem] {
        let formats = CaptureFormat.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        let crosshairs = CrosshairMode.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        let audio = RecordingAudioSource.allCases.map { (label: $0.displayName, value: $0.rawValue) }
        return [
            item("captureUpload", .capture, "Upload screenshots", "Copy a share link after capture", ["upload", "share", "업로드"], made(CaptureUploadSettingsRow())),
            item("captureFormat", .capture, "Image format", "PNG is lossless; JPEG and HEIC use less space", ["포맷", "png", "jpeg", "heic"], made(HubChoiceRow(icon: "doc", tint: .blue, title: "Image format", subtitle: "PNG is lossless; JPEG and HEIC use less space", key: "AOMCaptureFormat", fallback: CaptureFormat.png.rawValue, options: formats, width: 120))),
            item("captureQuality", .capture, "Image quality", "Higher quality produces larger files", ["품질", "quality", "압축"], made(HubSliderRow(icon: "slider.horizontal.3", tint: .indigo, title: "Image quality", subtitle: "Higher quality produces larger files", key: "AOMCaptureQuality", fallback: 0.9, range: 0.3...1.0, step: 0.05, percent: true))),
            item("showsCursor", .capture, "Show cursor", "Include the pointer in captures", ["커서", "포인터"], made(HubToggleRow(icon: "cursorarrow", tint: .teal, title: "Show cursor", subtitle: "", key: "AOMCaptureShowsCursor", fallback: false))),
            item("windowShadow", .capture, "Window shadow", "Keep window shadows", ["그림자", "shadow"], made(HubToggleRow(icon: "macwindow", tint: .purple, title: "Window shadow", subtitle: "", key: "AOMCaptureWindowShadow", fallback: true))),
            item("pixelSnap", .capture, "Pixel snap", "Align selections to pixels", ["픽셀", "정렬"], made(HubToggleRow(icon: "square.grid.2x2", tint: .gray, title: "Pixel snap", subtitle: "Align selections to pixels", key: "AOMCapturePixelSnap", fallback: true))),
            item("snapSelection", .capture, "Snap selection to windows", "Edges stick to window and screen edges; hold ⌃ to place freely", ["스냅", "창", "가장자리", "snap"], made(HubToggleRow(icon: "rectangle.dashed", tint: .blue, title: "Snap selection to windows", subtitle: "Edges stick to window and screen edges; hold ⌃ to place freely", key: "AOMCaptureSnapSelection", fallback: true))),
            item("captureParts", .capture, "Capture one part of a window", "Press ⇥ while selecting to pick a button, a list or a picture", ["part", "element", "button", "단추", "버튼", "부분", "요소", "캡처"], made(HubToggleRow(icon: "cursorarrow.and.square.on.square.dashed", tint: .orange, title: "Capture one part of a window", subtitle: "Press ⇥ while selecting to pick a button, a list or a picture", key: "AOMCapturePicksParts", fallback: true))),
            item("freezeScreen", .capture, "Freeze screen", "Freeze the screen while selecting", ["고정", "freeze"], made(HubToggleRow(icon: "snowflake", tint: .cyan, title: "Freeze screen", subtitle: "", key: "AOMCaptureFreezeScreen", fallback: false))),
            item("crosshair", .capture, "Crosshair mode", "Guides for selecting a region", ["십자", "가이드"], made(HubChoiceRow(icon: "plus.viewfinder", tint: .indigo, title: "Crosshair mode", subtitle: "Guides for selecting a region", key: "AOMCaptureCrosshairMode", fallback: CrosshairMode.always.rawValue, options: crosshairs, width: 200))),
            item("magnifier", .capture, "Show magnifier", "Show a magnifier beside the pointer", ["돋보기", "확대"], made(HubToggleRow(icon: "magnifyingglass", tint: .teal, title: "Show magnifier", subtitle: "Hold Shift to show the pixel magnifier", key: "AOMCaptureShowsMagnifier", fallback: false))),
            item("playsSound", .capture, "Play sound", "Play a sound when capturing", ["소리", "사운드"], made(HubToggleRow(icon: "speaker.wave.2", tint: .green, title: "Play sound", subtitle: "", key: "AOMCapturePlaysSound", fallback: true))),
            item("selfTimer", .capture, "Delay every capture", "Delay before each capture", ["타이머", "지연", "딜레이"], made(HubIntChoiceRow(icon: "timer.circle", tint: .orange, title: "Delay every capture", subtitle: "", key: "AOMCaptureSelfTimer", fallback: 0, options: [("Off", 0), ("3 s", 3), ("5 s", 5), ("10 s", 10)], width: 100))),
            item("historyCapacity", .capture, "History capacity", "Maximum number of saved captures", ["히스토리", "개수"], made(HubIntChoiceRow(icon: "tray.full", tint: .brown, title: "History capacity", subtitle: "Maximum number of saved captures", key: "AOMCaptureHistoryCapacity", fallback: 40, options: CaptureHistoryChoices.capacities, width: 110, apply: { CaptureHistory.shared.applyRetention() }))),
            item("historyRetention", .capture, "Keep history for", "How long to keep captures", ["보관", "기간"], made(HubIntChoiceRow(icon: "calendar", tint: .brown, title: "Keep history for", subtitle: "", key: CaptureSettings.PreferenceKey.historyRetentionDays, fallback: 30, options: CaptureHistoryChoices.retention, width: 130, apply: { CaptureHistory.shared.applyRetention() }))),
            item("recordingFPS", .capture, "Recording frame rate", "Lower frame rates use less space", ["녹화", "fps"], made(HubIntChoiceRow(icon: "speedometer", tint: .indigo, title: "Recording frame rate", subtitle: "Lower frame rates use less space", key: "AOMCaptureRecordingFPS", fallback: 30, options: [("15 fps", 15), ("30 fps", 30), ("60 fps", 60)], width: 110))),
            item("recordingFormat", .capture, "Recording format", "GIF does not include audio", ["녹화", "gif", "mp4"], made(HubChoiceRow(icon: "film", tint: .blue, title: "Recording format", subtitle: "GIF does not include audio", key: CaptureSettings.PreferenceKey.recordingOutputFormat, fallback: "mp4", options: [("MP4", "mp4"), ("GIF", "gif")], width: 110))),
            item("recordingAudio", .capture, "Audio source", "System audio, microphone, or both", ["오디오", "마이크", "소리"], made(HubChoiceRow(icon: "speaker.wave.2.fill", tint: .blue, title: "Audio source", subtitle: "", key: "AOMCaptureRecordingAudioSource", fallback: RecordingAudioSource.off.rawValue, options: audio, width: 190))),
            item("recordingScaleTo1x", .capture, "Scale Retina videos to 1x", "Half the width and height on Retina displays; smaller files", ["retina", "레티나", "1x", "scale", "크기", "해상도", "resolution", "파일 크기", "녹화", "recording"], made(HubToggleRow(icon: "arrow.down.right.and.arrow.up.left", tint: .blue, title: "Scale Retina videos to 1x", subtitle: "Half the width and height on Retina displays; smaller files", key: CaptureSettings.RecordingKey.scalesTo1x, fallback: false))),
            item("recordingHidesDesktopIcons", .capture, "Hide desktop icons while recording", "Restarts Finder when a recording starts and ends; if AOM quits unexpectedly, the icons come back at the next launch", ["desktop", "데스크탑", "바탕화면", "icons", "아이콘", "hide", "숨기기", "finder", "녹화", "recording"], made(HubToggleRow(icon: "eye.slash", tint: .gray, title: "Hide desktop icons while recording", subtitle: "Restarts Finder when a recording starts and ends", key: CaptureSettings.RecordingKey.hidesDesktopIcons, fallback: false))),
            item("clickIndicators", .capture, "Show mouse clicks", "Highlight clicks in recordings", ["클릭", "마우스"], made(HubToggleRow(icon: "cursorarrow.click.2", tint: .orange, title: "Show mouse clicks", subtitle: "Highlight clicks in recordings", key: "AOMCaptureRecordingClickIndicators", fallback: false))),
            item("recordingCursorHighlight", .capture, "Highlight cursor", "A soft circle around the pointer in the saved video", ["cursor", "커서", "highlight", "강조", "하이라이트", "pointer", "포인터", "녹화", "recording"], made(HubToggleRow(icon: "cursorarrow.rays", tint: .yellow, title: "Highlight cursor", subtitle: "A soft circle around the pointer in the saved video", key: CaptureSettings.RecordingKey.cursorHighlight, fallback: false))),
            item("cameraOverlay", .capture, "Camera overlay", "Save an editable camera layer", ["카메라", "얼굴"], made(HubToggleRow(icon: "video.fill", tint: .green, title: "Camera overlay", subtitle: "Save an editable camera layer", key: CaptureSettings.PreferenceKey.recordingCameraOverlay, fallback: false))),
            item("keystrokeOverlay", .capture, "Show keystrokes", "Display keystrokes in recordings", ["키보드", "단축키", "녹화", "키스트로크"], made(HubToggleRow(icon: "keyboard", tint: .purple, title: "Show keystrokes", subtitle: "", key: CaptureSettings.PreferenceKey.recordingKeystrokeOverlay, fallback: false))),
            item("overlay", .capture, "Floating overlay", "Show a preview after capturing", ["오버레이", "미리보기"], made(HubToggleRow(icon: "rectangle.on.rectangle.angled", tint: .purple, title: "Floating overlay", subtitle: "Show a preview after capturing", key: "AOMCaptureOverlayEnabled", fallback: true))),
            item("ocrLineBreaks", .capture, "Keep OCR line breaks", "Preserve line breaks in recognized text", ["ocr", "텍스트"], made(HubToggleRow(icon: "text.viewfinder", tint: .teal, title: "Keep OCR line breaks", subtitle: "", key: "AOMOCRKeepsLineBreaks", fallback: true))),
            item("captureDetail", .capture, "All capture options", "Quick Access, save location, file names, text recognition and shortcuts",
                 ["quick access", "저장", "위치", "파일", "이름", "ocr", "언어", "after capture", "단축키", "오버레이"],
                 made(HubActionRow(icon: "ellipsis.circle", tint: .gray, title: "All capture options",
                                      subtitle: "Quick Access, save location, file names, text recognition and shortcuts") {
                Button("Show Capture Options") { NotificationCenter.default.post(name: .aomOpenCaptureOptions, object: nil) }
            })),
        ]
    }

    private static func clipboardItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("compressClipboard", .clipboard, "Compress images", "Shrink large images copied to the clipboard", ["compression", "압축"], made(CompressionSettingsView())),
            item("clipboardCompact", .clipboard, "Compact shelf", "Use a smaller clipboard shelf", ["컴팩트", "선반", "shelf"], made(ClipboardPreferenceRow(icon: "rectangle.compress.vertical", tint: .blue, title: "Compact shelf", subtitle: "", keyPath: \.compact))),
            item("clipboardCapture", .clipboard, "Visible in screen capture", "Include clipboard windows in screen sharing", ["캡처", "공유", "녹화"], made(ClipboardPreferenceRow(icon: "eye", tint: .purple, title: "Visible in screen capture", subtitle: "Include clipboard windows in screen sharing", keyPath: \.showInScreenCapture))),
            item("clipboardPreviews", .clipboard, "Link previews", "Private web previews on link cards", ["링크", "미리보기"], made(ClipboardPreferenceRow(icon: "link", tint: .teal, title: "Link previews", subtitle: "Private link previews, off by default", keyPath: \.networkPreviews))),
            item("clipboardLinkCards", .clipboard, "Link cards", "Show page titles and images on link cards; needs Link previews", ["link", "링크", "card", "카드", "title", "제목", "image", "이미지", "preview", "미리보기", "web", "웹"], made(ClipboardLinkCardsRow())),
            item("clipboardQuickModifier", .clipboard, "Quick paste modifier", "Modifier for quick paste with keys 1–9", ["붙여넣기", "단축키"], made(ClipboardModifierRow(role: .quick, title: "Quick paste modifier", subtitle: "Modifier for quick paste with keys 1–9"))),
            item("clipboardPlainModifier", .clipboard, "Plain text modifier", "Modifier for pasting without formatting", ["텍스트", "서식"], made(ClipboardModifierRow(role: .plain, title: "Plain text modifier", subtitle: "Modifier for pasting without formatting"))),
            item("clipboardStorage", .clipboard, "Storage & retention", "Retention, storage limits and excluded apps", ["저장", "용량", "보관", "히스토리", "shortcut", "hotkey", "단축키"], made(HubActionRow(icon: "externaldrive", tint: .brown, title: "Storage & retention", subtitle: "Retention, storage limits and excluded apps") {
                Button("Edit Storage…") { sheet.wrappedValue = .clipboardDetail }
            })),
        ]
    }

    private static func automationItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("gestures", .automation, "Gestures & triggers", "Edit gestures, actions and profiles", ["제스처", "트리거", "동작"], made(HubActionRow(icon: "hand.draw", tint: .orange, title: "Gestures & triggers", subtitle: "Edit gestures, actions and profiles") {
                Button("Edit Gestures…") { sheet.wrappedValue = .gestures }
            })),
            destination("launcherShortcut", .shortcuts, "Launcher shortcut", "Search apps, files and commands from any app",
                        ["⌘Space", "⌥Space", "command space", "cmd", "spacebar", "hotkey", "keyboard", "launchbar", "spotlight", "raycast",
                         "런치바", "런처", "실행기", "단축키", "커맨드스페이스바", "스포트라이트"], "magnifyingglass"),
            destination("quickEntryShortcut", .shortcuts, "Quick Entry shortcut", "Save a clipboard note, reminder or event",
                        ["quickentry", "⌃⌥N", "⌃⌥J", "⌥⇧Space", "hotkey", "keyboard", "빠른 입력", "빠른 메모", "빠른입력",
                         "퀵엔트리", "즉시 입력", "미리 알림", "일정", "클립보드 메모", "단축키"], "square.and.pencil"),
            destination("shortcutRecorder", .shortcuts, "Capture shortcuts", "Record and change capture and tool shortcuts",
                        ["캡처", "캡쳐", "스크린샷", "단축키", "키보드", "hotkey", "shortcut"], "command"),
            destination("launcherRows", .shortcuts, "Launcher row size", "Fit more results or use more space",
                        ["compact", "spacious", "density", "런치바", "런처", "행 크기", "간격", "밀도"], "list.bullet"),
            destination("launcherHotkeys", .shortcuts, "Launcher command keys", "Review or remove shortcuts for individual commands",
                        ["hotkeys", "command shortcuts", "런치바", "런처", "명령 키", "개별 명령", "바로가기"], "keyboard"),
            // 7.25: Keyboard Maestro's conflict palette.
            item("conflictPalette", .automation, "Ask when a shortcut runs several automations", "Pick one with 1–9, or A for all; off runs them all", ["conflict", "충돌", "palette", "팔레트", "shortcut", "단축키", "duplicate", "중복", "keyboard maestro"], made(HubToggleRow(icon: "list.number", tint: .orange, title: "Ask when a shortcut runs several automations", subtitle: "Pick one with 1–9, or A for all; off runs them all", key: ConflictPaletteSettings.key, fallback: true))),
            item("forceTouchStageHysteresis", .automation, "Force Touch stage hysteresis", "How far the pressure must ease off before a Force Touch stage can fire again", ["force touch", "포스 터치", "pressure", "압력", "stage", "단계", "hysteresis", "히스테리시스", "deep press", "강한 클릭"], made(HubSliderRow(icon: "hand.tap", tint: .orange, title: "Force Touch stage hysteresis", subtitle: "How far pressure eases off before a stage fires again", key: PressureStageTracker.hysteresisKey, fallback: PressureStageTracker.defaultHysteresis, range: PressureStageTracker.hysteresisRange, step: 0.01, percent: false, decimals: 2))),
            item("hyperKey", .automation, "Hyper key", "Hold Caps Lock or another key for ⌃⌥⇧⌘", ["hyper", "caps lock", "캡스락", "하이퍼", "modifier"], made(HyperKeyRow())),
            item("keyRemaps", .automation, "Remap keys", "Turn one key into another", ["remap", "리맵", "키 변경", "karabiner", "키보드"], made(KeyRemapRow())),
            item("reverseWheel", .automation, "Scroll direction", "Set mouse and trackpad direction with app exceptions", ["scroll", "wheel controls", "horizontal wheel", "스크롤", "휠", "마우스", "reverse", "natural"], made(ReverseWheelRow())),
            item("mouseNavigationAssist", .automation, "Mouse Back and Forward",
                 "Choose browser clicks or keyboard shortcuts for side buttons in Chrome and Safari",
                 ["mouse", "마우스", "뒤로가기", "앞으로가기", "사이드 버튼", "측면 버튼", "button 4", "button 5",
                  "navigation", "browser", "브라우저", "크롬", "사파리", "UGREEN", "유그린", "⌃←", "⌃→", "⌘[", "⌘]",
                  "Finder", "VS Code", "Xcode", "Slack", "everywhere"], made(MouseNavigationSettingsRow())),
            item("buttonDrag", .automation, "Drag with a mouse button", "Hold the middle or a side button and move to scroll or switch desktops",
                 ["mouse", "middle button", "side button", "drag", "scroll", "grab", "hand", "desktop", "space", "mission control", "마우스", "휠 버튼", "가운데 버튼", "끌어서 스크롤", "드래그", "데스크탑", "데스크톱 전환"],
                 made(ButtonDragRow())),
            item("pointerEngine", .automation, "Mouse movement", "Speed of each mouse and trackpad, linear movement and smooth wheel scrolling", ["mouse", "pointer", "speed", "tracking speed", "trackpad", "속도", "포인터 속도", "트랙패드", "linear", "smooth", "wheel controls", "smoothing exceptions", "가속도", "마우스"], made(PointerOptionsRow())),
        ]
    }

    private static func permissionItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            destination("permissions", .permissions, "Permission dashboard", "Accessibility, Screen Recording and Input Monitoring",
                        // 9.0-g: the page is Privacy now; "permissions" still finds it.
                        ["permissions", "privacy", "권한", "개인정보", "접근성", "손쉬운 사용", "입력 모니터링", "화면 기록"], "checkmark.shield"),
            item("privacySettings", .permissions, "Open System Settings", "Open macOS privacy settings", ["시스템 설정", "개인정보"], made(HubActionRow(icon: "gearshape.2", tint: .gray, title: "Open System Settings", subtitle: "Privacy & Security") {
                Button("Open System Settings") { AOMSystemSettings.open(.privacy) }
            })),
        ]
    }

    private static func dataItems(sheet: Binding<AdvancedSheet?>) -> [SettingItem] {
        [
            item("backups", .data, "Backups", "Automatic backups, retention and restore", ["백업", "복원", "스냅샷"], made(HubActionRow(icon: "clock.arrow.circlepath", tint: .orange, title: "Backups", subtitle: "Automatic backups, retention and restore") {
                Button("Manage Backups…") { sheet.wrappedValue = .backups }
            })),
            item("tutorial", .data, "Show Welcome Again", "The first-run welcome, its access and its shortcuts", ["welcome", "환영", "튜토리얼", "안내", "온보딩", "onboarding", "tour", "단축키"], made(HubActionRow(icon: "hand.wave", tint: .pink, title: "Show Welcome Again", subtitle: "The first-run welcome, its access and its shortcuts") {
                Button("Show") { NotificationCenter.default.post(name: .aomRestartTutorial, object: nil) }
            })),
            item("reset", .data, "Reset Preferences", "Restore default preferences", ["Reset", "리셋"], made(HubActionRow(icon: "arrow.counterclockwise", tint: .red, title: "Reset Preferences", subtitle: "Restore default preferences; keep automations and data") {
                Button("Restore Defaults…", role: .destructive) { NotificationCenter.default.post(name: .aomResetPreferences, object: nil) }
            })),
        ]
    }

    private static func aboutItems() -> [SettingItem] {
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?")
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
        return [
            item("version", .about, "Version", "\(version) (build \(build))", ["버전", "빌드"], made(HubActionRow(icon: "app.badge", tint: .blue, title: "Version", subtitle: "\(version) (build \(build))") {
                Button("Release Notes") { NotificationCenter.default.post(name: .aomOpenReleaseNotes, object: nil) }
            })),
            // 8.9 (R-191): a permission macOS applies only to a new process.
            item("relaunch", .about, "Relaunch AOM", "Quit and reopen, for example after allowing a permission",
                 ["재시작", "다시 실행", "restart"], made(HubActionRow(icon: "arrow.triangle.2.circlepath", tint: .gray, title: "Relaunch AOM",
                                                                     subtitle: "Quit and reopen, for example after allowing a permission") {
                Button("Relaunch") { AOMRelaunch.relaunch() }
            })),
            // 9.4: Hancom's own words, which products made with its published format have to show.
            item("hangulNotice", .about, "Hangul documents", HangulDocument.notice, ["hwp", "hancom", "한글", "한컴", "고지"],
                 made(HubActionRow(icon: "doc.richtext", tint: .gray, title: "Hangul documents", subtitle: HangulDocument.notice) { EmptyView() })),
        ]
    }
}

extension Notification.Name {
    static let aomOpenCaptureOptions = Notification.Name("AOMSettingsOpenCaptureOptions")
    static let aomShowSettingsCategory = Notification.Name("AOMSettingsShowCategory")
    static let aomRestartTutorial = Notification.Name("AOMSettingsRestartTutorial")
    static let aomResetPreferences = Notification.Name("AOMSettingsResetPreferences")
    static let aomOpenReleaseNotes = Notification.Name("AOMSettingsOpenReleaseNotes")
}

/// Quiet live summary beside the permission dashboard's Review action, so a
/// search hit shows the state without opening the sheet.
struct PermissionSummaryBadge: View {
    /// The sidebar form: only a warning dot while something is missing.
    var compact = false
    /// Drawn on the selected (accent) sidebar row.
    var onAccent = false
    @State private var review: PermissionSetupProgress?

    var body: some View {
        Group {
            if let review, !review.isChecking {
                let complete = review.complete
                if compact {
                    if !complete {
                        Image(systemName: "exclamationmark.circle.fill")
                            .aomText(AOMFont.caption.weight(.semibold), onAccent ? Color.white : AOMColor.warning)
                            .help("\(review.unresolved.count) permission(s) need attention")
                            .accessibilityLabel("Permissions need attention")
                    }
                } else {
                    // A text style rather than a fixed 10.5 pt, so it stays
                    // readable and follows the system text size.
                    Label(complete ? "All allowed" : review.summary,
                          systemImage: complete ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .aomText(AOMFont.badge, complete ? AOMColor.success : AOMColor.warning)
                        .fixedSize()
                }
            }
        }
        // Keep the sidebar and search result aligned with Settings after
        // a visit to Privacy & Security. Never inspect optional access here.
        .task { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .aomSettingChanged)) { _ in
            if review?.required != AOMPermission.required { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private func refresh() {
        review = PermissionSetupProgress(required: AOMPermission.required, statuses: PermissionSetupProgress.check(.core))
    }
}

// MARK: - Hub

/// Category history stays in this window. A search has its own return
/// position and takes precedence over pane navigation until it is dismissed.
struct SettingsPaneHistory {
    private(set) var previous: [SettingsCategory] = []
    private(set) var next: [SettingsCategory] = []
    private(set) var current: SettingsCategory

    init(_ first: SettingsCategory = .general) { current = first }

    mutating func visit(_ category: SettingsCategory) {
        guard category != current else { return }
        previous.append(current)
        if previous.count > 32 { previous.removeFirst() }
        current = category
        next.removeAll()
    }

    mutating func back() -> SettingsCategory {
        guard let category = previous.popLast() else { return current }
        next.append(current)
        current = category
        return current
    }

    mutating func forward() -> SettingsCategory {
        guard let category = next.popLast() else { return current }
        previous.append(current)
        current = category
        return current
    }
}

/// 9.0-g (System Settings, Raycast 2.0's own window): General, Appearance,
/// Shortcuts, Contexts; Modules with each tool's pane under it; then
/// Privacy, AI, Advanced and About.
enum SettingsPaneGroup: String, CaseIterable {
    case essentials = "Essentials"
    case modules = "Modules"
    case system = "System"

    var categories: [SettingsCategory] {
        switch self {
        case .essentials: [.changed, .general, .appearance, .shortcuts, .contexts]
        case .modules: [.modules, .menuBar, .windows, .input, .capture, .clipboard, .automation]
        case .system: [.permissions, .ai, .data, .about]
        }
    }

    /// Only the tools' group is titled; the other two read as System
    /// Settings' untitled runs.
    var header: String? { self == .modules ? rawValue : nil }
}

/// This strip shares the pane controls' fixed position. The actual query
/// remains in the native sidebar field (and its field editor) throughout.
private struct SettingsSearchStrip: View {
    let results: SettingsSearch.Results
    let choose: (SettingsCategory?) -> Void

    private var countLabel: String {
        if results.scope != nil { return "\(results.count) of \(results.total) results" }
        return results.total == 1 ? "1 result" : "\(results.total) results"
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if results.offersFilter { filter }
            Text(countLabel).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .fixedSize()
            Spacer(minLength: AOMSpace.x1)
            if results.count > 0 { hints }
        }
        .frame(maxWidth: AOMSize.settingsColumn, minHeight: AOMSize.rowStandard, alignment: .leading)
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.top, AOMSpace.x2)
        .frame(maxWidth: .infinity, alignment: .center)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.scope", [
            "scope": results.scope?.rawValue ?? "all", "hasAlternatives": results.counts.count > 1,
            "narrowed": results.count > 0 && results.count < results.total,
            "inPane": !results.sections.isEmpty && results.sections.allSatisfy { $0.category == results.scope }
        ])
#endif
    }

    private var filter: some View {
        Menu {
            Picker("Filter by Pane", selection: Binding(get: { results.scope }, set: choose)) {
                Text("All Settings (\(results.total))").tag(SettingsCategory?.none)
                ForEach(SettingsPaneGroup.allCases.flatMap(\.categories)) { category in
                    if let count = results.counts[category] {
                        Text("\(category.title) (\(count))").tag(Optional(category))
                    } else if category == results.scope {
                        Text("\(category.title) (0)").tag(Optional(category))
                    }
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(results.scope?.sidebarTitle ?? "All Settings", systemImage: "line.3.horizontal.decrease.circle")
        }
        .fixedSize()
        .help("Show matching settings in one pane")
        .accessibilityLabel("Filter by pane")
        .accessibilityValue(results.scope?.title ?? "All Settings")
    }

    private var hints: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x3) {
                if results.count > 1 { hint("↑↓", "Select") }
                hint("↩", "Open")
                hint("esc", "Clear")
            }.fixedSize()
            hint("↩", "Open").fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In the search field, use the arrow keys to select, Return to open, Escape to clear")
    }

    private func hint(_ key: String, _ verb: String) -> some View {
        HStack(spacing: AOMSpace.x1) {
            AOMKeycap(text: key)
            Text(verb).aomText(AOMFont.caption, AOMColor.textGuide)
        }
    }
}

/// 9.3.1: lets the page of a closed Settings window go after a minute; its
/// switches, sliders and lists stayed in memory until AOM quit. The sidebar, the
/// pane it was at and a search stay, and the page is made again as the window
/// comes back.
@MainActor
final class SettingsPageRest: ObservableObject {
    @Published private(set) var isResting = false
    private var timer: Task<Void, Never>?
    private let delay: Duration

    init(after delay: Duration = .seconds(60)) { self.delay = delay }

    func windowClosed() {
        timer?.cancel()
        timer = Task { [weak self, delay] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard !Task.isCancelled else { return }
            self?.isResting = true
        }
    }

    func windowShown() {
        timer?.cancel()
        timer = nil
        if isResting { isResting = false }
    }
}

/// Tells of its window closing and coming back.
private struct SettingsWindowWatch: NSViewRepresentable {
    let rest: SettingsPageRest

    final class Probe: NSView {
        weak var rest: SettingsPageRest?
        private weak var watched: NSWindow?
        private static let shownNames = [NSWindow.didBecomeKeyNotification, NSWindow.didExposeNotification,
                                         NSWindow.didChangeOcclusionStateNotification]

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window !== watched else { return }
            let center = NotificationCenter.default
            if let watched {
                for name in Self.shownNames + [NSWindow.willCloseNotification] { center.removeObserver(self, name: name, object: watched) }
            }
            watched = window
            guard let window else { return }
            center.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: window)
            for name in Self.shownNames { center.addObserver(self, selector: #selector(shown), name: name, object: window) }
        }

        @objc private func closed() { rest?.windowClosed() }
        /// Closing changes the occlusion too; the window isn't there then.
        @objc private func shown() { if window?.isVisible == true { rest?.windowShown() } }
    }

    func makeNSView(context: Context) -> Probe { Probe(frame: .zero) }
    func updateNSView(_ view: Probe, context: Context) { view.rest = rest }
}

struct SettingsHubView: View {
    /// For the sheets and in actions; not observed.
    let appState: AppState
    @StateObject private var rows = SettingsRows()
    @StateObject private var rest = SettingsPageRest()
    @StateObject private var changed = SettingsChangedModel()
    @State private var query = ""
    @State private var category: SettingsCategory = .general
    @State private var history = SettingsPaneHistory()
    @State private var groupJump: GroupJump?

    private struct GroupJump: Equatable {
        let category: SettingsCategory
        let row: String
        let token = UUID()
    }
    private var sheet: AdvancedSheet? {
        get { rows.sheet }
        nonmutating set { rows.sheet = newValue }
    }
    /// D31: the row a search result was revealed at, marked for a moment.
    @State private var revealedRowID: String?
    @State private var revealTask: Task<Void, Never>?
    /// Bumped on each reveal: the revealed row focuses its control.
    @State private var revealFocusToken = 0
    @AppStorage("AOMAppearance") private var appearance = "system"
    /// 7.36 (§14): the search a result was opened from, to go back to, and
    /// the row it was opened at; kept with the pane across closing Settings.
    @State private var returnQuery: String?
    @State private var returnRowID: String?
    @AppStorage("AOMSettingsLastCategory") private var storedCategory = SettingsCategory.general.rawValue
    @AppStorage("AOMSettingsReturnQuery") private var storedReturnQuery = ""

    @State private var searchScope: SettingsCategory?
    @State private var returnScope: SettingsCategory?
    @Environment(\.locale) private var locale
    @State private var searchSelection: SettingsSearchNavigation.Selection?
    private var searchSelectionID: String? { searchSelection?.rowID(for: query) }
    @Environment(\.controlActiveState) private var controlActiveState

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The category's rows in their groups, in catalog order.
    private func groups(_ rows: [SettingItem]) -> [(title: String?, rows: [SettingItem])] {
        var result: [(title: String?, rows: [SettingItem])] = []
        for row in rows {
            if let index = result.firstIndex(where: { $0.title == row.group }) {
                result[index].rows.append(row)
            } else {
                result.append((row.group, [row]))
            }
        }
        return result
    }

    private var sidebarSelection: Binding<SettingsCategory?> {
        Binding(get: { isSearching ? nil : category },
                set: {
                    guard let next = $0 else { return }
                    // 7.36 (§14): leaving results for a pane keeps the way back.
                    if isSearching { setReturn(query.trimmingCharacters(in: .whitespacesAndNewlines), row: nil) }
                    query = ""
                    category = next
                })
    }

    /// System Settings arrangement: a system sidebar (Liquid Glass on
    /// macOS 26) with search at its top, the selected pane titled in the
    /// window toolbar, grouped boxes on the system canvas.
    // 7.38: built in typed steps (sidebar, detail, the split view, then its
    // notifications and sheet); one chain took 1.8–4.2 s to type-check.
    var body: some View {
        splitView
            .onReceive(NotificationCenter.default.publisher(for: .aomRestartTutorial)) { _ in startTutorial() }
            .onReceive(NotificationCenter.default.publisher(for: .aomResetPreferences)) { _ in confirmReset() }
            .onReceive(NotificationCenter.default.publisher(for: .aomOpenReleaseNotes)) { _ in openReleaseNotes() }
            .onReceive(NotificationCenter.default.publisher(for: .aomOpenCaptureOptions)) { _ in sheet = .captureDetail }
            .onReceive(NotificationCenter.default.publisher(for: .aomShowSettingsCategory)) { note in
                show(note.object as? String ?? AOMSettingsLink.take())
            }
            .onAppear {
                // Isolated previews can open one pane for review (`--aom-preview-settings-pane permissions`).
                let args = ProcessInfo.processInfo.arguments
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-pane"),
                   args.indices.contains(index + 1), let pane = SettingsCategory(rawValue: args[index + 1]) {
                    category = pane
                }
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-query"),
                   args.indices.contains(index + 1) { query = args[index + 1] }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-scope"),
                   args.indices.contains(index + 1) { searchScope = SettingsCategory(rawValue: args[index + 1]) }
#endif
                // …and one of its sheets (`--aom-preview-settings-sheet linkRules`).
                if PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-settings-sheet"),
                   args.indices.contains(index + 1), let preview = AdvancedSheet(rawValue: args[index + 1]) {
                    sheet = preview
                }
            }
            .aomSheet(item: $rows.sheet) { sheet in
                // Resizable from a sensible minimum, so long lists and editors
                // (shortcuts, presets) can use a larger Settings window.
                SettingsSheetHost(sheet: sheet)
                    .environmentObject(appState)
                    .frame(minWidth: AOMSize.readableWidth, idealWidth: AOMSize.readableWidth, maxWidth: .infinity,
                           minHeight: SettingsHubMetrics.sheetMinHeight, idealHeight: SettingsHubMetrics.sheetIdealHeight,
                           maxHeight: .infinity)
            }
    }

    /// A section by its name, or one of the sheets ("sheet:linkRules").
    private func show(_ place: String?) {
        guard let place else { return }
        if let hash = place.firstIndex(of: "#") {
            sheet = nil
            let id = place[place.index(after: hash)...]
            if let row = rows.items.first(where: { $0.id == id }) { go(to: row) } else { return show(String(place[..<hash])) }
        } else if place.hasPrefix("sheet:"), let target = AdvancedSheet(rawValue: String(place.dropFirst(6))) {
            sheet = target
            category = .general
        } else if let target = SettingsCategory(rawValue: place) {
            // 9.3.1: the section came up behind a sheet that was open.
            sheet = nil
            category = target
        } else { return }
        query = ""
        // A window that is only now appearing opens at the stored one.
        storedCategory = category.rawValue
    }

    /// The window's own colour scheme when Appearance is not System.
    private var colorScheme: ColorScheme? {
        appearance == "system" ? nil : (appearance == "dark" ? .dark : .light)
    }

    /// Sidebar and pane with search, the remembered pane and the window size.
    private var splitView: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detailPane
        }
        // The native field can be very narrow at 900 pt. Keep its prompt
        // intact; the pane title already identifies this as Settings.
        .searchable(text: $query, placement: .sidebar, prompt: "Search")
        .searchSuggestions {
            if !isSearching {
                ForEach(SettingsSearch.suggestions, id: \.self) { term in
                    Text(term).searchCompletion(term)
                }
            }
        }
        .onChange(of: locale) { _, _ in
            rows.make()
            changed.follow(rows.items)
        }
        .onChange(of: rest.isResting, initial: true) { _, isResting in
            if isResting { changed.rest() } else { changed.follow(rows.items) }
        }
        .onAppear {
            // 7.36 (§14): Settings opens where it was left, with its way back
            // to the results. Isolated previews always open on General.
            guard !PresetManager.isUIPreview else {
                if ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-settings") { category = .menuBar }
                return
            }
            if let last = SettingsCategory(rawValue: storedCategory) {
                category = last
                history = SettingsPaneHistory(last)
            }
            if !storedReturnQuery.isEmpty { returnQuery = storedReturnQuery }
            show(AOMSettingsLink.take())
        }
        .onChange(of: category) { _, next in
            history.visit(next)
            storedCategory = next.rawValue
        }
        .onChange(of: query) { _, next in
            // A fresh search starts at its best match. Back to Results
            // explicitly restores the old row instead.
            if searchSelection?.query != next { searchSelection = nil }
            if !isSearching { searchScope = nil }
            // A new search replaces the one to go back to.
            if !next.isEmpty, next != returnQuery { setReturn(nil, row: nil) }
        }
        .onExitCommand {
            let composing = (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
            switch SettingsSearchNavigation.escape(searching: isSearching, hasReturn: returnQuery != nil,
                                                   blocked: composing || sheet != nil || NSApp.modalWindow != nil) {
            case .results: backToResults()
            case .clear: query = ""
            case nil: break
            }
        }
        .frame(minWidth: SettingsHubMetrics.windowMinWidth, idealWidth: SettingsHubMetrics.windowIdealWidth,
               maxWidth: .infinity, minHeight: SettingsHubMetrics.windowMinHeight,
               idealHeight: SettingsHubMetrics.windowIdealHeight, maxHeight: .infinity)
        .preferredColorScheme(colorScheme)
        .background(AOMUnifiedToolbar())
        .background(SettingsWindowWatch(rest: rest))
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.window", ["category": category.rawValue, "search": isSearching])
#endif
    }

    private var sidebar: some View {
        List(selection: sidebarSelection) {
            ForEach(SettingsPaneGroup.allCases, id: \.self) { group in
                Section {
                    ForEach(group.categories) { cat in
                        HStack(spacing: AOMSpace.x1) {
                            Label { Text(cat.sidebarTitle).lineLimit(1) } icon: {
                                AOMIconTile(identity: cat.identity, size: AOMIcon.identityRow)
                            }
                            .help("\(cat.title)\n\(cat.purpose)")
                            .accessibilityLabel(cat.title)
                            .accessibilityHint(cat.purpose)
                            Spacer(minLength: 0)
                            if cat == .permissions { PermissionSummaryBadge(compact: true, onAccent: false) }
                            if cat == .changed, !changed.rows.isEmpty {
                                Text("\(changed.rows.count)").aomText(AOMFont.caption, AOMColor.textGuide).monospacedDigit()
                                    .accessibilityLabel(changed.rows.count == 1 ? "1 setting" : "\(changed.rows.count) settings")
                            }
                        }
                        .frame(minHeight: AOMSize.rowSingle)
                        .contentShape(Rectangle())
                        .tag(cat)
                        .aomRowPlate(category == cat && !isSearching)
                    }
                } header: {
                    if let header = group.header {
                        Text(header).font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textGuide)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .aomSoftSelection()
        // Row size and text follow the system sidebar size (design-336 b.10).
        // 9.0-g: a fixed 200 pt sidebar, as in System Settings.
        .navigationSplitViewColumnWidth(min: AOMSize.settingsSidebar, ideal: AOMSize.settingsSidebar, max: AOMSize.settingsSidebar)
        .toolbar(removing: .sidebarToggle)
    }

    private var searchContext: SettingsSearchNavigation.Context {
        .init(query: query, scope: searchScope, generation: rows.index.generation)
    }

    private var detailPane: some View {
        let results = rows.index.results(query: query, category: category, scope: searchScope)
        let displayed = searchContext
        return VStack(spacing: 0) {
            if isSearching {
                SettingsSearchStrip(results: results) { scope in
                    guard displayed == searchContext, sheet == nil, searchScope != scope else { return }
                    searchSelection = nil
                    searchScope = scope
                }
            }
            if rest.isResting {
                Color.clear
            } else {
                content(results, from: displayed)
            }
        }
            .aomButtonDefaults()
            // The Settings window is not under MainShell, so it sets the
            // shell's content default itself: Body text, regular controls.
            .font(AOMFont.body)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // 9.2: a pane never asks for a taller window. Privacy's header, whose
            // lines may wrap, asked for 550 points: a low window then had an
            // empty strip at its foot, or lost ten points of the page.
            .frame(minHeight: 0, alignment: .top)
            .aomPageGround()
            // Translucent window is the main window's; Settings stays solid.
            .background { AOMColor.canvas.ignoresSafeArea() }
            .navigationTitle(isSearching ? "Search Results" : category.title)
            .toolbar {
                // 9.0 (second pass): Back and Forward sit beside the title and
                // the jump list at the end, as in System Settings; the pane
                // itself starts with its icon, name and purpose.
                ToolbarItemGroup(placement: .navigation) { paneNavigation }
                ToolbarItem(placement: .automatic) { jumpMenu(results.sections) }
                ToolbarItem(placement: .automatic) { SettingsSavedMark() }
            }
    }

    @ViewBuilder private var paneNavigation: some View {
        if let returnQuery, !isSearching {
            Button { backToResults() } label: {
                Label("Back to Results", systemImage: "chevron.backward").labelStyle(.titleAndIcon)
            }
            .help("Back to the results for “\(returnQuery)”")
            .accessibilityLabel("Back to the results for \(returnQuery)")
            .keyboardShortcut("[", modifiers: .command)
        } else {
            Button { category = history.back() } label: { Label("Back", systemImage: "chevron.backward") }
                .disabled(history.previous.isEmpty)
                .keyboardShortcut("[", modifiers: .command)
                .help(history.previous.last.map { "Back to \($0.title) (⌘[)" } ?? "Back")
                .accessibilityLabel("Previous settings pane")
            Button { category = history.forward() } label: { Label("Forward", systemImage: "chevron.forward") }
                .disabled(history.next.isEmpty)
                .keyboardShortcut("]", modifiers: .command)
                .help(history.next.last.map { "Forward to \($0.title) (⌘])" } ?? "Forward")
                .accessibilityLabel("Next settings pane")
        }
    }

    /// The pane's groups by name, when it has more than one screen of them.
    @ViewBuilder private func jumpMenu(_ sections: [SettingsSectionGroup]) -> some View {
        let destinations = isSearching || category.isDashboard ? [] : groups(sections.flatMap(\.items))
        if destinations.count > 2 {
            Menu {
                ForEach(Array(destinations.enumerated()), id: \.offset) { _, group in
                    if let row = group.rows.first {
                        Button(group.title ?? row.title) {
                            guard row.category == category, !isSearching else { return }
                            groupJump = GroupJump(category: category, row: row.id)
                        }
                    }
                }
            } label: {
                Label("Jump To", systemImage: "list.bullet").labelStyle(.iconOnly)
            }
            .help("Go to a section in \(category.title)")
            .accessibilityLabel("Jump to a section")
        }
    }

    // Navigation owns the title and the sidebar owns the icon. Keep a
    // single line of orientation at the top of the scrolling content.
    private var paneHero: some View {
        Text(category.purpose)
            .aomText(AOMFont.body, AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AOMSpace.rowInset)
            .accessibilityLabel(category.title + ". " + category.purpose)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func content(_ results: SettingsSearch.Results, from displayed: SettingsSearchNavigation.Context) -> some View {
        let sections = results.sections
        if !isSearching && category.isDashboard {
            // The panes bring their own 16 pt margins and column, like the rest.
            VStack(spacing: 0) {
                paneHero
                    .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.top, AOMSpace.x4)
                    .frame(maxWidth: .infinity, alignment: .center)
                switch category {
                case .shortcuts:
                    ShortcutsSettingsView(showsBanner: false,
                                          visit: ShortcutSettingsDestination.Visit(rowID: revealedRowID, token: revealFocusToken))
                case .ai:
                    AOMAISettingsView(visit: revealedRowID, helpers: AnyView(VStack(alignment: .leading, spacing: AOMSpace.x6) {
                        ForEach(Array(groups(SettingsCatalog.helperItems(on: .ai)).enumerated()), id: \.offset) { _, group in
                            groupView(group.title, rows: group.rows)
                        }
                    }))
                case .changed:
                    SettingsChangedPane(changed: changed, show: { go(to: $0) }) {
                        ForEach(SettingsCategory.allCases) { pane in
                            let differing = rows.items.filter { $0.category == pane && changed.rows.contains($0.id) }
                            if !differing.isEmpty { groupView(pane.title, rows: differing) }
                        }
                    }
                default: PermissionsSettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if sections.isEmpty, let scope = results.scope {
            ContentUnavailableView {
                Label("No Results in " + scope.title, systemImage: "magnifyingglass")
            } description: {
                Text(results.total > 0 ? "Other panes have matching settings." : "Try a different search.")
            } actions: {
                Button(results.total > 0 ? "Show All Results" : "Clear Filter") {
                    guard displayed == searchContext, sheet == nil else { return }
                    searchSelection = nil
                    searchScope = nil
                }
            }
            .frame(maxHeight: .infinity)
        } else if sections.isEmpty {
            VStack(spacing: AOMSpace.x4) {
                ContentUnavailableView.search(text: query)
                    .fixedSize(horizontal: false, vertical: true)
                Menu("Try Another Search") {
                    ForEach(SettingsSearch.suggestions, id: \.self) { term in
                        Button(term) { if displayed == searchContext, sheet == nil { query = term } }
                    }
                }
                .fixedSize()
                Button("Clear Search") { if displayed == searchContext, sheet == nil { query = "" } }
                    .buttonStyle(.link)
            }
            .frame(maxHeight: .infinity)
        } else {
            let hits = isSearching ? sections.flatMap(\.items) : []
            let selected = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID)
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if !isSearching { paneHero }
                    ForEach(sections) { section in
                        if isSearching {
                            // 7.36 (§14): each result group names its way there.
                            groupView(SettingsSearchPath.title(section.category, group: section.items.first?.group),
                                      rows: section.items, from: displayed, selectedID: selected?.id)
                        } else {
                            ForEach(Array(groups(section.items).enumerated()), id: \.offset) { _, group in
                                groupView(group.title, rows: group.rows)
                                    .id("settings.group." + (group.rows.first?.id ?? ""))
                            }
                        }
                    }
                }
                // One column, as the Shortcuts and Permissions panes, so
                // switching panes never moves the cards.
                .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.top, AOMSpace.x4)
                .frame(maxWidth: .infinity, alignment: .center)
                if !isSearching || hits.contains(where: { !$0.navigationOnly }) {
                    footer
                        .frame(maxWidth: AOMSize.settingsColumn, alignment: .leading)
                        .padding(.horizontal, AOMSpace.pageMargin)
                        .padding(.bottom, AOMSpace.x6)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .scrollIndicators(.aomQuiet)
            .background {
                if isSearching {
                    // The existing local bridge is scoped to this window,
                    // excludes sheets and lets marked text keep its keys.
                    PaletteNavigationKeys(handle: { event in
                        navigateSearch(event, hits: hits, from: displayed, proxy: proxy)
                    })
                }
            }
            // A link to a row of the pane that is open already.
            .onChange(of: revealFocusToken) { _, _ in
                guard !isSearching, let row = revealedRowID else { return }
                DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
            }
            .onChange(of: groupJump) { _, request in
                guard let request, !isSearching, request.category == category else { return }
                proxy.scrollTo("settings.group." + request.row, anchor: .top)
            }
            .onChange(of: query) { _, _ in
                if isSearching, let first = hits.first, searchSelectionID == nil {
                    proxy.scrollTo(first.id, anchor: .center)
                }
            }
            .onChange(of: searchScope) { _, _ in
                if isSearching, let first = hits.first, searchSelectionID == nil {
                    proxy.scrollTo(first.id, anchor: .center)
                }
            }
            // Isolated previews only: `--aom-preview-scroll-bottom` or
            // `--aom-preview-scroll-fraction` open a long pane part-way down.
            .defaultScrollAnchor(PreviewScrollAnchor.current)
            .onAppear {
                // Back in the results: the row they were left at.
                if isSearching, let row = searchSelectionID {
                    DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
                    return
                }
                // A revealed result: scroll its row into the middle.
                guard !isSearching, let row = revealedRowID else { return }
                DispatchQueue.main.async { proxy.scrollTo(row, anchor: .center) }
            }
            }
            // Replace the lazy results of a partial search when the full
            // shortcut arrives. The sidebar search field keeps its identity.
            .id(isSearching ? (SettingsSearch.literalShortcutID(query) ?? "search") : category.id)
        }
    }

    private func navigateSearch(_ event: NSEvent, hits: [SettingItem],
                                from displayed: SettingsSearchNavigation.Context, proxy: ScrollViewProxy) -> Bool {
        guard displayed == searchContext, sheet == nil, isSearching,
              let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let action = SettingsSearchNavigation.action(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                          isRepeat: event.isARepeat, composing: editor.hasMarkedText()),
              let field = editor.delegate as? NSSearchField, field.currentEditor() === editor,
              field.window === event.window, editor.string == query else { return false }
        switch action {
        case .move(let step):
            guard let next = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID, step: step) else { return false }
            searchSelection = .init(query: query, id: next.id)
            proxy.scrollTo(next.id, anchor: .center)
        case .reveal:
            guard let row = SettingsSearchNavigation.row(in: hits, selected: searchSelectionID) else { return false }
            reveal(row, from: displayed)
        }
        return true
    }

    /// D31: from a search result to its place — the category in the sidebar,
    /// the row scrolled into view and marked for a moment.
    private func reveal(_ row: SettingItem, from displayed: SettingsSearchNavigation.Context?) {
        guard let target = displayed?.target(for: row, current: searchContext, sheetOpen: sheet != nil) else { return }
        revealTask?.cancel()
        revealedRowID = target.rowID
        revealFocusToken &+= 1
        setReturn(query.trimmingCharacters(in: .whitespacesAndNewlines), row: row.id)
        query = ""
        category = target.category
        forgetReveal()
    }

    /// To a row, from Changed or from a link elsewhere in AOM ("capture#captureFormat").
    private func go(to row: SettingItem) {
        guard let target = SettingsSearchReveal.target(category: row.category, rowID: row.id, sheetOpen: false) else { return }
        revealTask?.cancel()
        query = ""
        revealedRowID = target.rowID
        category = target.category
        revealFocusToken &+= 1
        forgetReveal()
    }

    private func forgetReveal() {
        revealTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { withAnimation(AOMMotion.resolve(.easeIn(duration: 0.2))) { revealedRowID = nil } }
        }
    }

    /// 7.36 (§14): back to the results a setting was opened from (the
    /// toolbar's Back to Results or Esc), at the row it was opened at.
    private func backToResults() {
        guard let saved = returnQuery, !saved.isEmpty else { return }
        searchSelection = returnRowID.map { .init(query: saved, id: $0) }
        searchScope = returnScope
        query = saved
        setReturn(nil, row: nil)
    }

    private func setReturn(_ text: String?, row: String?) {
        returnQuery = (text?.isEmpty ?? true) ? nil : text
        returnRowID = returnQuery == nil ? nil : row
        returnScope = returnQuery == nil ? nil : searchScope
        storedReturnQuery = returnQuery ?? ""
    }

    /// e.2: the title above the card in the Section style every main-window
    /// page uses, the rows inside with dividers inset to the title text.
    private func groupView(_ title: String?, rows: [SettingItem], from displayed: SettingsSearchNavigation.Context? = nil,
                           selectedID: String? = nil) -> some View {
        let revealCategory = displayed == nil ? nil : rows.first?.category
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            if let title {
                if let revealCategory, !revealCategory.isDashboard, let first = rows.first {
                    // One path is also the link; don't repeat the pane name at the other edge.
                    Button { reveal(first, from: displayed) } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text(title).aomText(AOMFont.section, AOMColor.text)
                            Image(systemName: "chevron.forward")
                                .aomText(AOMFont.caption, AOMColor.textGuide)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, AOMSpace.rowInset)
                        .frame(minHeight: AOMSize.rowStandard)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .disabled(sheet != nil)
                    .help("Show \(first.title) in \(revealCategory.title)")
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint("Opens this section in \(revealCategory.title)")
                } else {
                    AOMSectionTitle(title)
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    Group {
                        if let revealCategory, row.navigationOnly {
                            Button { reveal(row, from: displayed) } label: {
                                row.content.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(sheet != nil)
                            .help("Open \(row.title) in \(revealCategory.title)")
                            .accessibilityHint("Opens \(revealCategory.title). Escape returns to these results.")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                            .aomPreviewSection("settings.hit." + row.id, ["selected": row.id == selectedID])
#endif
                            .accessibilityAddTraits(.aomSelected(row.id == selectedID))
                            .background { if row.id == selectedID { searchHighlight } }
                            .contextMenu {
                                Button("Show in \(revealCategory.title)") { reveal(row, from: displayed) }
                                    .disabled(sheet != nil)
                            }
                        } else if let revealCategory {
                            // 7.19 (R08): every result has its own way to its place.
                            HStack(spacing: 0) {
                                row.content
                                Button { reveal(row, from: displayed) } label: {
                                    Image(systemName: row.id == selectedID ? "return" : "chevron.forward")
                                        .foregroundStyle(row.id == selectedID ? AOMColor.text : AOMColor.textSecondary)
                                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .disabled(sheet != nil)
                                .help("Show \(row.title) in \(revealCategory.title)")
                                .accessibilityLabel("Show \(row.title) in \(revealCategory.title)")
                                .accessibilityAddTraits(.aomSelected(row.id == selectedID))
                                .padding(.trailing, AOMSpace.x1)
                            }
                            .background { if row.id == selectedID { searchHighlight } }
                            .contextMenu {
                                Button("Show in \(revealCategory.title)") { reveal(row, from: displayed) }
                                    .disabled(sheet != nil)
                            }
                        } else {
                            row.content
                                .id(changed.turn(row.id))
                                .modifier(SettingChangedMark(title: row.title, keepsValue: !row.stored.isEmpty,
                                                             isChanged: changed.rows.contains(row.id)) { changed.putBack(row) })
                                .background(revealedRowID == row.id ? AOMColor.accent.opacity(0.12) : Color.clear)
                                // D31: the revealed row's control takes keyboard focus.
                                .background {
                                    if revealedRowID == row.id { AOMFocusFirstControl(token: revealFocusToken) }
                                }
                        }
                    }
                    .id(row.id)
                    if index < rows.count - 1 {
                        // Inset to the title text, as `AOMSettingRow` draws it.
                        AOMRowDivider(inset: AOMSpace.rowSymbolInset)
                    }
                }
            }
            .aomCard(padding: 0)
        }
    }

    /// Live switches keep their own system contrast. The outline identifies
    /// the keyboard destination even with a grey accent or without colour.
    private var searchHighlight: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return shape.fill(AOMColor.selectionFill(active: controlActiveState != .inactive).opacity(AOMDim.wash))
            .overlay { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
            .allowsHitTesting(false)
    }

    private var footer: some View {
        Label("Changes are applied and saved automatically.", systemImage: "checkmark.circle")
            .aomText(AOMFont.caption, AOMColor.textGuide)
            .padding(.leading, AOMSpace.x1)
            .padding(.top, AOMSpace.x2)
    }

    private func startTutorial() {
        let window = NSApp.keyWindow
        AppDelegate.current?.showMainWindow()
        window?.close()
        appState.showTutorialRequested = true
    }

    private func openReleaseNotes() {
        if let url = URL(string: "https://github.com/kyw1-2/All-of-MacOS/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Settings › Advanced › Reset Preferences (3.3.3, N333-07): every preference
    /// `PreferenceResetRegistry` names, not nine fixed keys; the alert says
    /// what is kept before anything changes. The title-bar snap and the Dock
    /// and menu-bar gestures read their settings when they act, and the
    /// change notice refreshes the rest that listens; the parts that read
    /// their settings at launch need a reopen, as after a restore.
    private func confirmReset() {
        let alert = NSAlert()
        alert.messageText = "Reset Preferences?"
        alert.informativeText = "Every preference goes back to its default: general, gestures (title bar, Dock and menu bar), "
            + "capture and recording, clipboard, audio and shortcuts.\n\n"
            + "Kept: automations and presets; favorites, aliases, saved searches and link rules; servers, folder backups "
            + "and saved colors; D-days, world clocks and names you gave; clipboard history, pinboards and the apps it "
            + "ignores; captures, recordings and how long their history keeps them; saved window layouts, floating menus, "
            + "key remaps, EQ curves and annotation styles; access granted to AI tools; backups; and whether AOM is paused."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        SettingsChangeLog.shared.by(.reset)
        let removed = PreferenceResetRegistry.reset(.standard)
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        appState.presetOperationReporter("Preferences Reset", removed.isEmpty
            ? "Every preference was already at its default."
            : "\(removed.count) preference\(removed.count == 1 ? "" : "s") went back to the default. "
                + "Quit and reopen All of MacOS so every part uses the defaults.", .actionNeeded)
    }
}

struct SettingsSectionGroup: Identifiable {
    let category: SettingsCategory
    var items: [SettingItem]
    // A ranked search can return to the same pane further down the list.
    var id: String { category.id + ":" + (items.first?.id ?? "") }
}

/// Settings window sizes the shared scale does not name.
/// One toolbar row with the pane's title at its leading edge, as in System
/// Settings. A SwiftUI `Settings` scene gives its window the preference style
/// (a centred title over a second row) whatever the scene asks for.
private struct AOMUnifiedToolbar: NSViewRepresentable {
    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
            // The scene sets its own style once more after the view arrives.
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }
        func apply() { if let window, window.toolbarStyle != .unified { window.toolbarStyle = .unified } }
    }

    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.apply() }
}

enum SettingsHubMetrics {
    // 9.0-g: 780 × 560, down to 680 × 480 (System Settings' proportions).
    static let windowMinWidth: CGFloat = AOMSize.settingsWindowMin.width
    static let windowIdealWidth: CGFloat = AOMSize.settingsWindow.width
    static let windowMinHeight: CGFloat = AOMSize.settingsWindowMin.height
    static let windowIdealHeight: CGFloat = AOMSize.settingsWindow.height
    static let sheetMinHeight: CGFloat = 560
    static let sheetIdealHeight: CGFloat = 620
}

struct SettingsSheetHost: View {
    let sheet: AdvancedSheet
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(sheet.title).font(AOMFont.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
            AOMDivider()
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .gestures: GestureSettingsView()
        case .shortcuts: ShortcutsSettingsView()
        case .permissions: PermissionsSettingsView()
        case .backups: BackupSettingsView()
        case .clipboardDetail: ClipboardSettingsView()
        case .captureDetail: CaptureSettingsView()
        case .linkRules:
            ScrollView {
                PaletteLinkRouterSettingsView()
                    .padding(AOMSpace.x5)
                    .frame(maxWidth: AOMSize.readableWidth, alignment: .leading)
            }
        }
    }
}

extension SettingsCategory {
    /// Settings panes borrow the hue of the tool they configure; the rest
    /// take System Settings' conventions (graphite General, blue Privacy).
    var identity: AOMIdentity {
        switch self {
        case .changed: return .neutral("arrow.uturn.backward")
        case .general: return .neutral("gearshape.fill")
        case .appearance: return AOMIdentity(symbol: "circle.lefthalf.filled", color: AOMBrand.graphite, tint: .ink)
        case .contexts: return AOMIdentity(symbol: "circle.hexagongrid.fill", color: AOMBrand.graphite, tint: .sunrise)
        case .modules: return AOMIdentity(symbol: "square.grid.2x2.fill", color: AOMBrand.graphite, tint: .indigo)
        case .menuBar: return AOMMainTab.menuBar.identity
        case .windows: return AOMMainTab.snapping.identity
        case .input: return AOMIdentity(symbol: "keyboard.fill", color: AOMBrand.graphite, tint: .steel)
        case .capture: return AOMMainTab.capture.identity
        case .clipboard: return AOMMainTab.clipboard.identity
        case .automation: return AOMIdentity(symbol: "hand.draw.fill", color: AOMModule.automation.hue, tint: .amber)
        case .ai: return AOMIdentity(symbol: AOMSymbol.ask, color: AOMModule.capture.hue, tint: .fuchsia)
        case .shortcuts: return AOMIdentity(symbol: "command", color: AOMBrand.graphite, tint: .teal)
        case .permissions: return AOMIdentity(symbol: "hand.raised.fill", color: AOMModule.tiling.hue, tint: .blue)
        case .data: return AOMIdentity(symbol: "externaldrive.fill", color: AOMModule.folderRules.hue, tint: .green)
        case .about: return .neutral("info")
        }
    }
}
