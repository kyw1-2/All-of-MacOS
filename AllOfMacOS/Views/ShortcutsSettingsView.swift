import AOMCore
import SwiftUI
import AppKit
import Carbon.HIToolbox

/// CleanShot X-style dedicated Shortcuts Settings View.
///
/// Provides interactive keyboard shortcut configuration for all capture tools,
/// allowing individual hotkey recording, clearing, and restoring CleanShot X defaults.
struct ShortcutsSettingsView: View {
    /// The page header; Settings' own pane header names the page there.
    var showsBanner = true
    var visit: ShortcutSettingsDestination.Visit?
    @State private var confirmingCaptureReset = false
    @ObservedObject private var shortcuts = CaptureShortcuts.shared
    @State private var recordingAction: CaptureShortcutAction? = nil
    @State private var eventMonitor: Any? = nil
    @State private var recordingConflict: String?

    /// Derived from the enum's own category metadata, so a new action can
    /// never ship registered-but-invisible again (the audit's completeness gap:
    /// pauseRecording, allInOne and openProject were missing from the lists).
    private static let groupOrder = ["Screen Capture", "Tools & Utilities", "Productivity", "Always on Top",
                                     "System & Switching"]

    private var groups: [(name: String, actions: [CaptureShortcutAction])] {
        Self.groupOrder.compactMap { name in
            let actions = CaptureShortcutAction.allCases.filter { $0.categoryName == name }
            return actions.isEmpty ? nil : (name, actions)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            shortcutsList
                .onAppear {
                    if let destination = visit?.destination {
                        DispatchQueue.main.async { proxy.scrollTo(destination, anchor: .center) }
                    }
                }
        }
        .onDisappear { stopRecording() }
    }

    private var shortcutsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                if showsBanner { headerBanner }
                LauncherShortcutSettings(visit: visit)

                // Restore sits on the first section's title row, the recorder
                // tips under the last card; no separate Defaults card.
                ForEach(groups, id: \.name) { group in
                    AOMSection(group.name,
                               detail: "\(group.actions.filter { shortcuts.shortcut(for: $0) != nil }.count) of \(group.actions.count) set",
                               footer: group.name == groups.last?.name ? Self.recorderTips : nil,
                               accessory: {
                                   if group.name == groups.first?.name { restoreDefaultsLink }
                               }) {
                        ForEach(group.actions) { action in
                            if action == .captureArea {
                                shortcutRow(for: action).shortcutDestination(.capture, visit: visit)
                            } else {
                                shortcutRow(for: action)
                            }
                        }
                    }
                }
                // Hold ⌘ for the front app's shortcuts (KeyClu).
                PaletteShortcutSheetSettings()
            }
            .aomSettingsSheetContent()
        }.scrollIndicators(.aomQuiet)
        // Isolated previews only (`--aom-preview-scroll-bottom`); nil otherwise.
        .defaultScrollAnchor(PreviewScrollAnchor.current)
    }

    private static let recorderTips = "Escape cancels recording; Delete clears a shortcut. To use ⇧⌘3 or ⇧⌘4, "
        + "turn them off in System Settings › Keyboard › Keyboard Shortcuts."

    /// Scoped: Screen Capture and Tools & Utilities only; pinning, switching
    /// and Keep Awake assignments survive (`resetCaptureDefaults`).
    private var restoreDefaultsLink: some View {
        let changed = CaptureShortcutAction.allCases.filter {
            ($0.categoryName == "Screen Capture" || $0.categoryName == "Tools & Utilities")
                && shortcuts.shortcut(for: $0) != $0.defaultShortcut
        }.count
        return AOMCardLink("Restore Capture Defaults…", symbol: nil) {
            stopRecording()
            confirmingCaptureReset = true
        }
        .disabled(changed == 0)
        .accessibilityHint("Only Screen Capture and Tools & Utilities shortcuts will change")
        .confirmationDialog("Restore Capture Defaults?", isPresented: $confirmingCaptureReset, titleVisibility: .visible) {
            Button("Restore Defaults", role: .destructive) { shortcuts.resetCaptureDefaults() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restore \(changed) changed shortcut\(changed == 1 ? "" : "s") in Screen Capture and Tools & Utilities. All other shortcuts stay as they are.")
        }
    }

    // MARK: - Header

    private var headerBanner: some View {
        AOMPageHeader("Shortcuts", subtitle: "Open the launcher, take a note or capture your screen",
                      help: "Click a shortcut, then press the new keys with at least one modifier. Escape cancels, and Delete clears the shortcut.")
    }

    // MARK: - Shortcut Row

    @ViewBuilder
    private func shortcutRow(for action: CaptureShortcutAction) -> some View {
        AOMInlineSettingRow(action.displayName, detail: subtitle(for: action), symbol: action.iconName) {
            shortcutRecorder(for: action)
        }
        if recordingAction == action, let recordingConflict {
            Label(recordingConflict, systemImage: "exclamationmark.circle")
                .aomText(AOMFont.callout, AOMColor.warningText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.rowInset)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private func shortcutRecorder(for action: CaptureShortcutAction) -> some View {
        let isRecording = (recordingAction == action)
        let currentShortcut = shortcuts.shortcut(for: action)
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)

        return HStack(spacing: AOMSpace.x2) {
            Button {
                if isRecording {
                    stopRecording()
                } else {
                    startRecording(for: action)
                }
            } label: {
                if isRecording {
                    HStack(spacing: AOMSpace.x1) {
                        Circle()
                            .fill(AOMColor.accent)
                            .frame(width: AOMIcon.dot, height: AOMIcon.dot)
                        Text("Type shortcut…")
                            .aomText(AOMFont.caption.weight(.medium), AOMColor.accent)
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.vertical, AOMSpace.x1)
                    .background(shape.fill(AOMColor.accent.opacity(0.12)))
                    .overlay(shape.strokeBorder(AOMColor.accent, lineWidth: 1.5))
                } else if let shortcut = currentShortcut {
                    // One keycap per key, the shared keycap style.
                    HStack(spacing: AOMSpace.x0_5 + 1) {
                        ForEach(modifierSymbols(for: shortcut.modifiers), id: \.self) { sym in
                            AOMKeycap(text: sym)
                        }
                        AOMKeycap(text: keyCodeToString(shortcut.keyCode))
                    }
                } else {
                    Text("Record Shortcut")
                        .aomText(AOMFont.caption, AOMColor.textSecondary)
                        .padding(.horizontal, AOMSpace.x2)
                        .padding(.vertical, AOMSpace.x1)
                        .background(shape.fill(AOMColor.track))
                }
            }
            .buttonStyle(.plain)
            .help(isRecording ? "Press the new shortcut, or Escape to cancel" : "Click to record a new shortcut")

            // Clear button
            if !isRecording && currentShortcut != nil {
                Button {
                    shortcuts.setShortcut(nil, for: action)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Clear Shortcut")
                .accessibilityLabel("Clear the \(action.displayName) shortcut")
            }
        }
    }

    // MARK: - Recording Logic

    private func startRecording(for action: CaptureShortcutAction) {
        stopRecording()
        recordingAction = action
        KeyboardMonitor.beginShortcutRecording()

        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            guard !event.isARepeat else { return nil }
            // ESC always cancels; only bare Delete clears the previous value.
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }

            let shortcut = KeyboardShortcut(keyCode: event.keyCode, modifiers: event.modifierFlags)
            if shortcut.modifiers.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
                shortcuts.setShortcut(nil, for: action)
                stopRecording()
                return nil
            }
            guard !shortcut.modifiers.subtracting(.function).isEmpty else { return nil }
            if let reason = Self.typingConflict(shortcut) {
                recordingConflict = reason
                return nil
            }
            let currentOwners = CaptureShortcutAction.allCases.compactMap { other -> String? in
                guard other != action, shortcuts.shortcut(for: other) == shortcut else { return nil }
                return other.displayName
            }
            let preset = AppState.current?.currentPreset
            let uses = PaletteHotkeyStore.shared.usages(of: shortcut, triggers: preset?.triggers ?? [],
                                                        groups: preset?.activationGroups ?? [])
            let otherOwners = uses.compactMap { usage -> String? in
                guard usage.kind != .aomShortcut, usage.isEnabled else { return nil }
                return usage.title
            }
            let textOwner = TextCaptureShortcuts.shared.matchingAction(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
            let owners = currentOwners + otherOwners + [textOwner?.displayName].compactMap { $0 }
            guard owners.isEmpty else {
                recordingConflict = "\(shortcut.displayString) is in use: \(owners.formatted(.list(type: .and)))."
                return nil
            }
            shortcuts.setShortcut(shortcut, for: action)
            stopRecording()
            return nil
        }
    }

    /// 8.3 (UI pass; MASShortcutValidator and KeyboardShortcuts reject
    /// these, and Shortcat's recorder in the Ghidra set, shard 0002200
    /// row 42, counts only ⌘ ⌃ ⌥ ⇧ as modifiers): ⇧ or ⌥ without ⌘ or ⌃
    /// is how people type capitals, symbols and select text, so such a
    /// shortcut would take that key from every app. F-keys stay free.
    static func typingConflict(_ shortcut: KeyboardShortcut) -> String? {
        let mods = shortcut.modifiers.intersection([.command, .control, .option, .shift])
        guard !mods.isEmpty, mods.isDisjoint(with: [.command, .control]),
              !functionKeys.contains(Int(shortcut.keyCode)) else { return nil }
        return "\(shortcut.displayString) is used for typing in other apps. Add ⌘ or ⌃."
    }

    static let functionKeys: Set<Int> = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]

    private func stopRecording() {
        if recordingAction != nil { KeyboardMonitor.endShortcutRecording() }
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        recordingAction = nil
        recordingConflict = nil
    }

    // MARK: - Helpers

    private func modifierSymbols(for flags: NSEvent.ModifierFlags) -> [String] {
        var result: [String] = []
        if flags.contains(.control) { result.append("⌃") }
        if flags.contains(.option) { result.append("⌥") }
        if flags.contains(.shift) { result.append("⇧") }
        if flags.contains(.command) { result.append("⌘") }
        if flags.contains(.function) { result.append("fn") }
        return result
    }

    private func subtitle(for action: CaptureShortcutAction) -> String {
        switch action {
        case .captureArea: return "Drag a rectangular selection"
        case .captureFullscreen: return "The display under the pointer"
        case .captureWindow: return "Pick a window to capture"
        case .recordScreen: return "Record the screen or an area"
        case .pauseRecording: return "Pause or resume the current recording"
        case .allInOne: return "Choose the capture mode in one overlay"
        case .openProject: return "Reopen editable screenshot annotations"
        case .capturePreviousArea: return "Repeat the last selected capture area"
        case .scrollingCapture: return "Capture tall web pages and documents"
        case .ocr: return "Recognize text in a region and copy it"
        case .history: return "Open Capture History; again to close it"
        case .toggleDesktopIcons: return "Hide or restore icons on the desktop"
        case .pinLast: return "Float the latest capture above all windows"
        case .choosePinnedWindow: return "Pick a live window from thumbnail previews"
        case .selectPinnedWindow: return "Point at a window, then click to pin or unpin"
        case .togglePinFrontWindow: return "Keep the front window on top, or release it"
        case .togglePinWindowUnderCursor: return "Keep the window under the pointer on top, or release it"
        case .unpinAllWindows: return "Release every pinned window; the windows stay open"
        case .windowSwitcher: return "Switch windows with thumbnails"
        case .keepAwake: return "Keep the Mac awake, or let it sleep again"
        case .appAudioMixer: return "Per-app volume and mute panel (macOS 14.2+)"
        case .muteFrontAppAudio: return "Mute or unmute the front app's audio"
        case .measureScreen: return "Measure distances and sizes on screen"
        case .showDropShelf: return "Open the shelf that holds dragged files"
        case .toggleMicMute: return "Mute or unmute the microphone in every app"
        case .showTextActions: return "Show the action bar for the selected text"
        case .showClickHints: return "Type the letters on a button or link to click it"
        }
    }
}



struct LauncherShortcutSettings: View {
    var visit: ShortcutSettingsDestination.Visit?
    @ObservedObject private var manager = GlobalHotKeyManager.shared
    @AppStorage(AOMLauncherShortcut.defaultsKey) private var launcher = AOMLauncherShortcut.optionSpace
    @AppStorage(QuickEntryShortcut.defaultsKey) private var entry = QuickEntryShortcut.controlOptionN

    var body: some View {
        let summary = ShortcutRegistrationSummary.sectionDetail([
            .launcher(saved: launcher, registered: manager.registeredLauncher),
            .quickEntry(saved: entry, registered: manager.registeredQuickEntry)
        ])
        AOMSection("From Any App", detail: summary, accessory: {
            Button {
                guard !PresetManager.isUIPreview else { return }
                AOMLauncherController.shared.show(query: "")
            } label: {
                Label("Open Launcher", systemImage: "magnifyingglass")
            }
            .controlSize(.small)
            .help("Open the launcher directly, even when its global shortcut is unavailable")
        }) {
            LauncherShortcutSection(embedded: true, visit: visit)
            AOMDivider().padding(.leading, AOMSpace.rowSymbolInset)
            QuickEntryShortcutSettings(visit: visit)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.shortcuts", [
            "launcherRegistered": manager.registeredLauncher != nil,
            "entryRegistered": manager.registeredQuickEntry != nil
        ])
#endif
        LauncherOptionsSettings(visit: visit)
    }
}

/// The registration AOM still has and the replacement it rejected are
/// different things. Returning from System Settings only rechecks macOS;
/// no timer or notification may take a key, change defaults or retry it.
struct LauncherShortcutReview {
    struct Notice {
        let title: String
        let detail: String
        var informational = false
    }

    let saved: AOMLauncherShortcut
    let registration: GlobalHotKeyManager.Status
    private(set) var requested: AOMLauncherShortcut
    private(set) var result: GlobalHotKeyManager.Status
    private(set) var reserved: Bool?
    private var didReadReservation = false
    private var sawReservation = false

    init(saved: AOMLauncherShortcut, registration: GlobalHotKeyManager.Status,
         attempt: (key: AOMLauncherShortcut, result: GlobalHotKeyManager.Status)? = nil) {
        self.saved = saved
        self.registration = registration
        requested = attempt?.key ?? saved
        result = attempt?.result ?? registration
    }

    mutating func refresh(saved: AOMLauncherShortcut, registration: GlobalHotKeyManager.Status,
                          checkSystem: () -> Bool?) {
        if saved != self.saved || registration != self.registration {
            self = Self(saved: saved, registration: registration)
        }
        guard requested == .commandSpace else { return }
        reserved = checkSystem()
        didReadReservation = true
        if reserved == true { sawReservation = true }
    }

    var isActive: Bool { registration == .active && saved != .off }
    var shouldRetry: Bool {
        if case .failed = result { return true }
        return false
    }
    var stateLabel: String {
        if isActive {
            if saved == .commandSpace && reserved == true { return "Conflict" }
            return "Registered: \(saved.displayString)"
        }
        return saved == .off ? "Off" : "Not registered"
    }
    var detail: String {
        if !isActive { return "You can still open the launcher inside AOM." }
        if saved == .commandSpace && reserved == true { return "Choose another key or change the macOS shortcut." }
        if shouldRetry { return "\(saved.displayString) still opens the launcher." }
        return "Opens the launcher over the app you're using."
    }
    var notice: Notice? {
        if requested == .commandSpace {
            if reserved == true {
                return Notice(title: "macOS uses ⌘Space",
                              detail: "In Keyboard Shortcuts, check Spotlight and Input Sources. Change the conflicting key and return here.")
            }
            if didReadReservation && reserved == nil && (isActive || shouldRetry) {
                return Notice(title: "Couldn’t check ⌘Space",
                              detail: "Review Keyboard Shortcuts in System Settings, then check again.")
            }
            if case .failed(let code) = result, code == OSStatus(eventHotKeyExistsErr) {
                if sawReservation {
                    return Notice(title: "macOS no longer reserves ⌘Space",
                                  detail: "Retry to register it with AOM. Your shortcut hasn’t changed.", informational: true)
                }
                return Notice(title: "⌘Space isn’t registered",
                              detail: "macOS doesn’t reserve it. Check other launchers for this key, then retry.")
            }
        }
        guard let clash = ShortcutClashMessage.make(requested.displayString, status: result) else { return nil }
        return Notice(title: clash.title, detail: "\(clash.why) \(clash.fix).")
    }
}

/// Keep the same binding transaction and recovery actions in both places.
struct LauncherShortcutSection: View {
    var embedded = false
    var visit: ShortcutSettingsDestination.Visit?
    @ObservedObject private var manager = GlobalHotKeyManager.shared
    @State private var review = LauncherShortcutReview(saved: .current, registration: GlobalHotKeyManager.shared.status)

    @AppStorage(AOMLauncherShortcut.defaultsKey) private var savedKey = AOMLauncherShortcut.optionSpace.rawValue
    @ObservedObject private var capture = CaptureShortcuts.shared
    @ObservedObject private var clipboard = ClipboardShortcuts.shared

    /// These actions use the event monitor, not Carbon. macOS accepting a
    /// registration therefore does not mean it has a unique owner in AOM.
    static func otherAction(for choice: AOMLauncherShortcut, capture: CaptureShortcuts,
                            clipboard: ClipboardShortcuts) -> String? {
        guard let key = PaletteHotkeyRules.launcherShortcut(choice) else { return nil }
        return capture.matchingAction(keyCode: key.keyCode, modifiers: key.modifiers)?.displayName
            ?? clipboard.matchingCommand(keyCode: key.keyCode, modifiers: key.modifiers)?.title
    }

    private func select(_ shortcut: AOMLauncherShortcut) {
        let result = GlobalHotKeyManager.shared.apply(shortcut)
        review = LauncherShortcutReview(saved: .current, registration: GlobalHotKeyManager.shared.status,
                                        attempt: (shortcut, result))
        refresh()
    }

    private func refresh() {
        review.refresh(saved: .current, registration: GlobalHotKeyManager.shared.status,
                       checkSystem: { AOMLauncherShortcut.systemReservesCommandSpace })
    }

    var body: some View {
        let value = ShortcutRegistrationSummary.launcher(saved: review.saved, registered: manager.registeredLauncher)
        let owner = Self.otherAction(for: review.saved, capture: capture, clipboard: clipboard)
        let conflict = owner.map { "\($0) also uses \(review.saved.displayString). Choose a different shortcut." }
        Group {
            if embedded {
                rows(value, conflict: conflict)
            } else {
                AOMSection("Launcher", detail: conflict == nil ? value.label : "Conflict") {
                    rows(value, conflict: conflict)
                }
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: savedKey) { _, _ in refresh() }
        .onChange(of: manager.registeredLauncher) { _, _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    @ViewBuilder
    private func rows(_ value: ShortcutRegistrationSummary, conflict: String?) -> some View {
        let hint = value.registered == nil ? "Open it inside AOM." : "Search apps, files and commands."
        let fallback = review.shouldRetry ? value.registered.map { "\($0) is still registered." } : nil
        let detail = conflict ?? fallback ?? "\(value.status) · \(hint)"
        AOMSettingRow(embedded ? "Launcher" : "Open the launcher from any app", detail: detail,
                      symbol: "magnifyingglass", showsDivider: false) {
            HStack(spacing: AOMSpace.x2) {
                if value.modified { ShortcutChangedMark(defaultKey: value.defaultKey) }
                Picker("", selection: Binding(get: { review.saved }, set: select)) {
                    ForEach(AOMLauncherShortcut.allCases) { key in
                        let other = Self.otherAction(for: key, capture: capture, clipboard: clipboard)
                        Text(other.map { "\(key.displayString) · \($0)" } ?? key.displayString).tag(key)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
                .accessibilityLabel("Launcher shortcut")
                .accessibilityHint(review.notice.map { "\($0.title). \($0.detail)" } ?? detail)
            }
        }
        .shortcutDestination(.launcher, visit: visit)
        if let notice = review.notice {
            AOMNotice(notice.informational ? .info : .warning, notice.title, detail: notice.detail) {
                if review.requested == .commandSpace && !notice.informational {
                    Button("Keyboard Settings…") { TrackpadReadiness.open(.keyboardShortcuts) }
                }
                if review.shouldRetry {
                    Button("Retry") { select(review.requested) }
                        .accessibilityLabel("Retry \(review.requested.displayString)")
                } else {
                    Button("Check Again") { refresh() }
                }
            }
        }
    }
}

/// 7.23: the Quick Entry key, with Things' three-part message when it
/// can't be registered (what, why, what to do).
struct QuickEntryShortcutSettings: View {
    var visit: ShortcutSettingsDestination.Visit?
    @ObservedObject private var manager = GlobalHotKeyManager.shared
    @AppStorage(QuickEntryShortcut.defaultsKey) private var saved = QuickEntryShortcut.controlOptionN
    @State private var rejected: (key: QuickEntryShortcut, result: GlobalHotKeyManager.Status)?

    private func select(_ key: QuickEntryShortcut) {
        let result = manager.applyQuickEntry(key)
        if case .failed = result { rejected = (key, result) } else { rejected = nil }
    }

    var body: some View {
        let requested = rejected?.key ?? saved
        let status = rejected?.result ?? manager.quickEntryStatus
        let value = ShortcutRegistrationSummary.quickEntry(saved: saved, registered: manager.registeredQuickEntry)
        let hint = value.registered == nil ? "Open it in the launcher." : "⌘↩ saves a note, reminder or event."
        AOMSettingRow("Quick Entry", detail: "\(value.status) · \(hint)", symbol: "square.and.pencil") {
            HStack(spacing: AOMSpace.x2) {
                if value.modified { ShortcutChangedMark(defaultKey: value.defaultKey) }
                AOMPicker("", selection: Binding(get: { saved }, set: select), QuickEntryShortcut.allCases) { Text($0.displayString).tag($0) }
                .labelsHidden()
                .frame(width: 140)
                .accessibilityLabel("Quick Entry shortcut")
                .accessibilityHint("\(value.status). \(hint)")
            }
        }
        .shortcutDestination(.quickEntry, visit: visit)
        .onChange(of: manager.registeredQuickEntry) { _, _ in rejected = nil }
        if let clash = ShortcutClashMessage.make(requested.displayString, status: status) {
            AOMNotice(.warning, clash.title, detail: "\(clash.why) \(clash.fix).") {
                Button("Retry") { select(requested) }
                    .accessibilityLabel("Retry \(requested.displayString)")
            }
        }
    }
}

/// Compare actual row heights in place. The selected option and the
/// launcher read the same preference, including changes made with ⌘- or ⌘=.
private struct LauncherDensityChoices: View {
    @Binding var density: AOMLauncherDensity

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                ForEach(AOMLauncherDensity.allCases) { option in
                    let active = option == density
                    Button {
                        density = option
                    } label: {
                        VStack(spacing: AOMSpace.x1) {
                            HStack(spacing: AOMSpace.x2) {
                                Image(systemName: "macwindow")
                                    .font(AOMFont.body)
                                    .frame(width: option.badge, height: option.badge)
                                    .foregroundStyle(AOMColor.textGuide)
                                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                                    Text("Window Tiling").font(AOMFont.body.weight(.medium))
                                    if option != .compact {
                                        Text("Workspace").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                                    }
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, AOMSpace.x2)
                            .frame(maxWidth: .infinity)
                            .frame(height: option.rowHeight)
                            .background(AOMColor.groupHover, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                            .frame(height: AOMLauncherDensity.spacious.rowHeight)
                            HStack(spacing: AOMSpace.x1) {
                                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(active ? AOMColor.accent : AOMColor.textGuide)
                                Text(option.title).font(AOMFont.callout.weight(active ? .semibold : .regular))
                                Text("\(Int(option.rowHeight)) pt")
                                    .font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                            }
                        }
                        .padding(AOMSpace.x1)
                        .frame(minWidth: 145, maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .aomCalmHover(radius: AOMRadius.well)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(option.title), \(Int(option.rowHeight)) points")
                    .accessibilityAddTraits(.aomSelected(active, base: .isButton))
                }
            }
            AOMPicker("Row size", selection: $density, AOMLauncherDensity.allCases) { Text($0.title).tag($0) }
            .aomSegmented()
        }
        .padding(AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Launcher row size")
        .help("Change row size here or with ⌘- and ⌘= in the launcher")
    }
}

/// 7.2: the launcher's row size and the hotkeys its rows were given
/// (⌘K › Set Hotkey… in the launcher).
struct LauncherOptionsSettings: View {
    var visit: ShortcutSettingsDestination.Visit?
    @AppStorage(AOMLauncherDensity.key) private var density = AOMLauncherDensity.regular
    @ObservedObject private var hotkeys = PaletteHotkeyStore.shared

    var body: some View {
        AOMSection("Launcher Rows", detail: density.title, accessory: {
            Button("Try in Launcher") {
                guard !PresetManager.isUIPreview else { return }
                AOMLauncherController.shared.show(query: "window")
            }
            .controlSize(.small)
            .help("Preview the selected row size with a search for “window”")
        }) {
            LauncherDensityChoices(density: $density)
        }
        .shortcutDestination(.density, visit: visit)
        .onChange(of: density) { _, value in AOMLauncherDensity.current = value }
        AOMSection("Launcher Hotkeys", detail: hotkeys.bindings.isEmpty ? nil : "\(hotkeys.bindings.count)") {
            if hotkeys.bindings.isEmpty {
                HubRowShell(icon: "keyboard", tint: .indigo, title: "No hotkeys yet",
                            subtitle: "In the launcher, select a command, app, quicklink, script or snippet and choose ⌘K › Set Hotkey…") { EmptyView() }
            } else {
                ForEach(hotkeys.bindings.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { binding in
                    HubRowShell(icon: "keyboard", tint: .indigo, title: binding.title, subtitle: "Works from any app") {
                        HStack(spacing: 8) {
                            HStack(spacing: 3) {
                                ForEach(Array(AOMShortcutKeys.parts(binding.display).enumerated()), id: \.offset) { AOMKeycap(text: $0.element) }
                            }
                            Button("Remove") { hotkeys.remove(binding.itemID) }
                                .accessibilityLabel("Remove the hotkey for \(binding.title)")
                        }
                    }
                }
            }
        }
        .shortcutDestination(.commands, visit: visit)
        FreeTimesHoursSettings()
    }
}

/// 7.13: the working hours ⌘K › Free Times offers (until now only a
/// defaults value). Times are minutes from midnight, as the launcher reads them.
struct FreeTimesHoursSettings: View {
    @AppStorage("AOMFreeTimesStart") private var start = 540
    @AppStorage("AOMFreeTimesEnd") private var end = 1080

    var body: some View {
        AOMSection("Free Times", detail: "\(Self.clock(start))–\(Self.clock(end))") {
            HubRowShell(icon: "calendar.badge.clock", tint: .indigo, title: "Working hours",
                        subtitle: "⌘K › Free Times offers weekday times between these. Only when you're busy is read — no titles or people.") {
                HStack(spacing: 6) {
                    DatePicker("", selection: Self.time($start), displayedComponents: .hourAndMinute)
                        .labelsHidden().accessibilityLabel("Working hours start")
                    Text("–").foregroundStyle(AOMColor.textSecondary)
                    DatePicker("", selection: Self.time($end), displayedComponents: .hourAndMinute)
                        .labelsHidden().accessibilityLabel("Working hours end")
                }
            }
        }
        // At least half an hour between them, as the launcher needs.
        .onChange(of: start) { _, value in if end < value + 30 { end = min(1439, value + 30) } }
        .onChange(of: end) { _, value in if value < start + 30 { start = max(0, value - 30) } }
    }

    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", min(max(minutes, 0), 1440) / 60, min(max(minutes, 0), 1440) % 60)
    }

    /// A minutes-from-midnight value as today's time, and back.
    private static func time(_ minutes: Binding<Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(min(max(minutes.wrappedValue, 0), 1439) * 60))
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            minutes.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        })
    }
}
