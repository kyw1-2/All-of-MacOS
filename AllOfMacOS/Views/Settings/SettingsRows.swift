import AOMCore
import AppKit
import ServiceManagement
import SwiftUI
import os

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
        HubSwitch(icon: icon, tint: tint, title: title, subtitle: subtitle, isOn: value)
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
            HubSwitch(icon: icon, tint: tint, title: title, subtitle: subtitle, isOn: value)
        }
    }
}

/// A settings row with a switch. The label is part of the control: clicking it
/// flips the switch.
private struct HubSwitch: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    let isOn: Binding<Bool>

    var body: some View {
        HubRowShell(icon: icon, tint: tint, title: title, subtitle: subtitle, onLabelTap: { isOn.wrappedValue.toggle() }) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(AOMRowSwitchStyle())
                .accessibilityLabel(title)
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
struct HUDFeedbackChoiceRow: View {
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

struct HUDFeedbackKindRow: View {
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
                        Label { Text(theme.name) } icon: { Image(nsImage: AOMLauncherThemeSwatch.image(theme, side: 14, gap: 5)) }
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
                    .buttonStyle(LauncherChipPressStyle())
                    .help(choice.rawValue.capitalized)
                    .accessibilityLabel(choice.rawValue.capitalized)
                    .accessibilityAddTraits(.aomSelected(selected))
                }
            }
        }
    }
}
