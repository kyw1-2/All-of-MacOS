import AOMCore
import AppKit
import Combine
import SwiftUI

// The detail column of the Text Actions page: the bar itself, the excluded
// apps, or one action.

/// The one or two notices the page shows when the bar cannot appear:
/// Accessibility is off, or AOM is paused. Nothing shows while all is well.
struct TextActionsStatusNotices: View {
    let isOn: Bool
    @EnvironmentObject private var shell: AOMShellModel
    @ObservedObject private var suppression = TriggerSuppression.shared
    @State private var trusted = AOMPermissionCache.accessibilityTrusted

    var body: some View {
        Group {
            if !trusted {
                AOMNotice(.warning, "Accessibility is off, so Text Actions can't read the selection.",
                          detail: "Allow All of MacOS in Privacy & Security › Accessibility.") {
                    Button("Allow…") { _ = AOMPermission.accessibility.openSettings() }
                }
            } else if isOn && !shell.engineOn {
                AOMNotice(.info, "AOM is paused, so the bar doesn't appear.",
                          detail: suppression.pause.isGloballyPaused ? "Automations have a separate pause." : nil) {
                    Button("Resume AOM") { shell.resume() }
                }
            } else if isOn && suppression.pause.isGloballyPaused {
                TextActionsPauseNotice(message: "Automations are paused, so the bar doesn't appear.")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityLost)) { _ in trusted = false }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityRecovered)) { _ in trusted = true }
        // Read again each time the page is selected.
        .aomPageLifecycle(onActivate: {
            let now = AXIsProcessTrusted()
            if now != trusted { trusted = now }
        })
    }
}

/// Both tools respect a separate automation pause. Keep the notice tied to
/// the displayed pause, not whatever pause happens to be live on click.
@MainActor
struct TextActionsPauseNotice: View {
    let message: String
    @ObservedObject private var suppression = TriggerSuppression.shared
    @State private var recordingMacro = MacroRecorder.shared.isRecording

    var body: some View {
        Group {
            if let shown = suppression.snapshotOfGlobalPause(recordingMacro: recordingMacro) {
                AOMNotice(.info, message, detail: shown.detail) {
                    if !shown.recordingMacro {
                        Button("Resume Automations") {
                            Self.resume(shown, masterOn: AutomationGate.isOn, in: suppression)
                        }
                    }
                }
            }
        }
        // Subscribe only while paused and only to the recording edge, not
        // to each event added to the macro.
        .onReceive(MacroRecorder.shared.$isRecording.removeDuplicates()) { value in
            if recordingMacro != value { recordingMacro = value }
        }
    }

    @discardableResult
    static func resume(_ shown: TriggerSuppression.GlobalPause, masterOn: Bool,
                       in suppression: TriggerSuppression) -> Bool {
        masterOn && suppression.resumeGlobalPause(matching: shown)
    }
}

/// "Selection Bar": the master switch, the sample preview, the triggers, the
/// timing and placement, the Copy fallback and the shortcut.
struct TextActionsBarDetail: View {
    @Binding var settings: TextActionsSettings
    /// 7.36: the page's preview stage, drawn under the title (not above the
    /// page's band) so the page still opens on its name and state.
    var stage: AnyView? = nil
    @ObservedObject private var shortcuts = CaptureShortcuts.shared
    @AppStorage("AOMTextActionsMoreOptions") private var showsMore = false

    var body: some View {
        AOMPage(maxWidth: AOMSize.readableWidth) {
            AOMPageHeader("Selection Bar", subtitle: settings.isOn ? "Shows actions when you select text" : "Changes are saved while the bar is off",
                          help: "Select text in any app and a bar appears above it: copy, search, translate, look up, calculate and more. It never takes the keyboard, and it stays out of password fields and the apps you exclude.") {
                Toggle("Text Actions", isOn: $settings.isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help(settings.isOn ? "Stop showing the bar over selected text" : "Show the bar over selected text")
                    .accessibilityLabel("Text Actions")
            }
            presentationControls
            if let stage { stage }
            TextActionsStatusNotices(isOn: settings.isOn)
            // 7.67 (redesign P1): under the preview only what changes the bar
            // — its place, its names and, while it is on, when it shows; the
            // timing, the Copy fallback and the shortcut fold into More
            // Options (with the bar off, the triggers too).
            if settings.isOn { triggers }
            DisclosureGroup(isExpanded: $showsMore) {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    if !settings.isOn { triggers }
                    timing
                    copyFallback
                    shortcut
                }
            } label: {
                Text("More Options")
            }
            .disclosureGroupStyle(AOMDisclosureCardStyle(detail: settings.isOn ? "Timing, apps that hide their selection, shortcut"
                                                                               : "When the bar shows, timing, shortcut"))
        }
    }

    private var triggers: some View {
        // 7.38 (review): the rows dim while Text Actions is off (inside the
        // section, as `aomDependentRows` asks); the title and the line
        // that tells them from the preview keep their contrast.
        AOMModuleSection("Show the Bar When",
                   footer: settings.isOn ? nil : "Turn on the selection bar to use these triggers.") {
            Group {
                AOMToggleRow("Dragging across text", symbol: "cursorarrow.motionlines", isOn: $settings.showsOnDrag)
                AOMToggleRow("Double- or triple-clicking text", detail: "A word, a line or a paragraph", symbol: "cursorarrow.click.2", isOn: $settings.showsOnDoubleClick)
                AOMToggleRow("Selecting with ⇧ and the arrow keys", detail: "Once the keys rest for a moment", symbol: "shift",
                             isOn: $settings.showsOnKeyboardSelection)
            }
            .aomDependentRows(enabled: settings.isOn)
        }
    }

    private var timing: some View {
        AOMModuleSection("Timing") {
            AOMSettingRow("Show after", symbol: "timer") {
                AOMRowSlider("Show after", value: $settings.showDelay, in: TextActionsSettings.showDelayRange, step: 0.05,
                             format: AOMRowSlider.seconds)
            }
            AOMSettingRow("Hide after", detail: "Once the pointer is away from the bar", symbol: "eye.slash") {
                AOMRowSlider("Hide after", value: $settings.hideDelay, in: TextActionsSettings.hideDelayRange, step: 0.5,
                             format: AOMRowSlider.seconds)
            }
        }
        .aomDependentRows(enabled: settings.isOn)
    }

    private var copyFallback: some View {
        AOMModuleSection("Apps That Hide Their Selection",
                   footer: "Some web views and Electron apps don't share the selection with Accessibility. This is off until you turn it on.") {
            AOMToggleRow("Use Copy to read the selection",
                         detail: "Presses ⌘C, then puts the clipboard back; clipboard history skips it", symbol: "doc.on.doc",
                         help: "Only when an app shares nothing, never in password fields or under secure keyboard entry. File selections in Finder are ignored.",
                         isOn: $settings.readsWithCopy)
        }
        .aomDependentRows(enabled: settings.isOn)
    }

    private var shortcut: some View {
        AOMModuleSection("Shortcut") {
            AOMSettingRow("Show Text Actions", detail: shortcutDetail, symbol: "command") {
                Button("Change…") { showShortcutSettings() }
                    .help("Set the shortcut in Settings › Shortcuts")
            }
        }
    }

    /// Layout and labels change the stage itself. They are safe to
    /// configure before the system-wide selection monitor is enabled.
    private var presentationControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x4) {
                placement
                Spacer(minLength: 0)
                names
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                placement
                names
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x2)
        .overlay(alignment: .bottom) { Divider() }
    }

    private var placement: some View {
        AOMSegmented("Position", selection: $settings.position) {
            Text("Above").tag(TextActionBarPosition.above)
            Text("Below").tag(TextActionBarPosition.below)
        }
        .fixedSize()
        .accessibilityLabel("Position relative to selection")
    }

    private var names: some View {
        Toggle("Show action names", isOn: $settings.showsNames)
            .toggleStyle(.checkbox)
            .fixedSize()
    }

    private var shortcutDetail: String {
        if let shortcut = shortcuts.shortcut(for: .showTextActions) {
            return "\(shortcut.displayString) shows the bar for the selection, even with the switch off"
        }
        return "No shortcut yet; one shows the bar for the selection, even with the switch off"
    }

    private func showShortcutSettings() {
        guard !PresetManager.isUIPreview else { return }
        AOMSettingsLink.open(AOMSettingsLink.captureShortcuts)
    }
}

/// "Excluded Apps": where the bar never appears.
struct TextActionsExcludedAppsDetail: View {
    @Binding var settings: TextActionsSettings

    var body: some View {
        AOMPage(maxWidth: AOMSize.readableWidth) {
            AOMPageHeader("Excluded Apps", subtitle: settings.excludedApps.isEmpty ? "The bar can appear in every app"
                                                                  : "The bar never appears in \(Self.count(settings.excludedApps.count))", identity: false)
            AOMSection("Apps", help: "Password managers start on the list. The bar always stays out of password fields and secure keyboard entry, and while AOM is paused.") {
                TextActionsAppList(bundleIDs: $settings.excludedApps)
            }
        }
    }

    static func count(_ apps: Int) -> String { apps == 1 ? "1 app" : "\(apps) apps" }
}

/// One action: its switch, what it does, its options and a preview with a
/// sample that brings it out.
struct TextActionDetail: View {
    let id: TextActionID
    @Binding var settings: TextActionsSettings
    /// 7.36: the preview stage, under the action's title.
    var stage: AnyView? = nil

    private var isOn: Binding<Bool> {
        Binding(get: { settings.isOn(id) }, set: { settings.setAction(id, isOn: $0) })
    }

    var body: some View {
        AOMPage(maxWidth: AOMSize.readableWidth) {
            AOMPageHeader(id.title, subtitle: id.detail, identity: false) {
                Toggle(id.title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help(settings.isOn(id) ? "Leave \(id.title) off the bar" : "Put \(id.title) on the bar")
                    .accessibilityLabel(id.title)
            }
            if !settings.isOn {
                AOMNotice(.info, "Text Actions is off", detail: "The saved options apply when you turn on the Selection Bar.") {
                    Button("Turn On") { settings.isOn = true }
                }
            }
            if let stage { stage }
            options.aomDependentRows(enabled: settings.isOn)
        }
    }

    @ViewBuilder
    private var options: some View {
        switch id {
        case .search:
            AOMSection("Search With") {
                AOMSettingRow("Search engine") {
                    AOMPopUp("Search engine", selection: $settings.searchEngine, TextSearchEngine.allCases) { Text($0.title).tag($0) }
                }
                if settings.searchEngine == .custom {
                    AOMSettingRow("Address", detail: customDetail) {
                        TextField("Address", text: $settings.customSearchURL, prompt: Text("https://example.com/?q={query}"))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: AOMRowControlMetrics.fieldWidth)
                    }
                }
            }
        case .translate:
            AOMSection("Translate With", footer: "With Detect Language, text already in the target language goes to English (or from English to the other language you use).") {
                AOMSettingRow("Translator") {
                    AOMPopUp("Translator", selection: $settings.translator, TextTranslator.allCases) { Text($0.title).tag($0) }
                }
                AOMSettingRow("From") {
                    AOMPopUp("From", selection: $settings.translateFrom) {
                        Text(TextTranslateLanguage.automatic.name).tag(TextTranslateLanguage.automatic.code)
                        Divider()
                        ForEach(TextTranslateLanguage.all) { Text($0.name).tag($0.code) }
                    }
                }
                AOMSettingRow("To") {
                    AOMPopUp("To", selection: $settings.translateTo, TextTranslateLanguage.all) { Text($0.name).tag($0.code) }
                }
            }
        case .pinToClipboard:
            AOMSection("Pin To", footer: "The text is kept as a Clipboard item on this pinboard, even when Clipboard history is paused. Apps Clipboard never records stay unrecorded.") {
                AOMSettingRow("Pinboard") {
                    TextActionPinboardPicker(selection: $settings.pinboardID)
                }
            }
        case .askChatGPT:
            AOMSection("ChatGPT", footer: "The selected text is never uploaded automatically. Click Ask ChatGPT, review the clipboard, then paste. Leave the instruction empty to copy the original selection.") {
                AOMSettingRow("ChatGPT app", detail: TextActionPerformer.chatGPTApplicationURL() == nil
                              ? "Not installed: the action appears once it is" : "Installed") {
                    EmptyView()
                }
                AOMSettingRow("Custom AI instruction", detail: "Use {text} where the selection should appear. Without it, text is appended.") {
                    TextField("e.g. Explain in Korean: {text}", text: $settings.customChatGPTPrompt, axis: .vertical)
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: AOMRowControlMetrics.fieldWidth)
                }
            }
        case .copyWithSource:
            AOMSection("Copy As", footer: "Where AOM isn’t sure which page the text is from, a small window asks for the title and the address. Private windows are never read.") {
                AOMSettingRow("Format") {
                    AOMSegmented("Format", selection: $settings.quoteFormat) {
                        ForEach(QuoteFormat.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }
        case .calculate:
            AOMSection("Result") {
                AOMSettingRow("Click", detail: "Copies the result") { EmptyView() }
                AOMSettingRow("⌥-click", detail: "Replaces the selection with the result, in text you can edit") { EmptyView() }
            }
        case .changeCase, .formatJSON, .urlCoding, .base64, .markdown:
            AOMSection("Result", footer: "In text you can't edit, the result is copied instead.") {
                AOMSettingRow("Click", detail: "Replaces the selection") { EmptyView() }
                AOMSettingRow("⌥-click", detail: "Copies the result and leaves the text as it is") { EmptyView() }
            }
        default:
            EmptyView()
        }
    }

    private var customDetail: String {
        settings.customSearchURL.isEmpty || TextActionURLs.isValidTemplate(settings.customSearchURL)
            ? "{query} becomes the selected text"
            : "Needs {query} and no spaces"
    }

    /// When an action shows on the bar.
    static func appearsWhen(_ id: TextActionID) -> String {
        switch id {
        case .cut, .paste: return "Appears in text you can edit."
        case .openLink: return "Appears when the selection is a web address, such as naver.com or https://…"
        case .newEmail: return "Appears when the selection is an email address."
        case .lookUp: return "Appears for a word or a short phrase."
        case .translate: return "Appears for text with letters."
        case .calculate: return "Appears for a sum or a unit conversion, such as 12 × 7 or 10 km to mi."
        case .askChatGPT: return "Appears when the ChatGPT app is installed."
        case .changeCase: return "Appears for text with upper- and lowercase letters."
        case .formatJSON: return "Appears when the selection is valid JSON."
        case .urlCoding: return "Decode appears when the text holds %-escapes."
        case .base64: return "Decode appears when the text is Base64."
        default: return "Appears for any selected text."
        }
    }
}

/// Other action editors don't use Clipboard. Even here, observe only the
/// destination list, not incoming clips or the history's pause state.
private struct TextActionPinboardPicker: View {
    @Binding var selection: UUID?
    @State private var boards = ClipboardStore.shared.boards
    /// The pinboards have been read from disk.
    @State private var isReady = false

    var body: some View {
        AOMPopUp("Pinboard", selection: $selection) {
            Text("Text Actions (made when needed)").tag(UUID?.none)
            if !boards.isEmpty { Divider() }
            ForEach(boards) { board in Text(board.name).tag(Optional(board.id)) }
            // 9.3.1: the pop-up was blank; pins go to Text Actions then.
            if isReady, let selection, !boards.contains(where: { $0.id == selection }) {
                Text("Text Actions (the pinboard chosen here was deleted)").tag(Optional(selection))
            }
        }
        .task {
            await ClipboardStore.shared.ready()
            isReady = true
        }
        .onReceive(ClipboardStore.shared.$boards.removeDuplicates()) { boards = $0 }
    }
}
