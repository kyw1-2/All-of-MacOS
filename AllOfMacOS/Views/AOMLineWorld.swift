import AOMCore
import AppKit
import SwiftUI

// 7.39 (Oracle design report, AOM 7.21 상용앱 역공학 §5.3): colour is one
// meaning. A tool's colour lives in its sidebar mark (and Workspace's hero),
// never as a band, rail or stations across the page; 7.34's "Line colours"
// decoration is retired. What stays here: Workspace's launcher field, the
// instrument plate (now a surface like any card) and the automation flow line.

// MARK: - Workspace: the launcher field

/// The first keystroke stays in Workspace. Suggestions here navigate only.
/// A wider search passes the complete query to the real Launcher.
enum WorkspaceLookup {
    static func matches(_ input: String) -> [AOMMainTab] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let matches = AOMFeatureSearch.results(query: query, group: nil)
        let folded = query.lowercased()
        let prefix = matches.filter { $0.title.lowercased().hasPrefix(folded) }
        return prefix + matches.filter { !prefix.contains($0) }
    }

    /// Moving back past either end restores the field's default Return action.
    static func move(_ selection: AOMMainTab?, in items: [AOMMainTab], down: Bool) -> AOMMainTab? {
        guard let selection, let index = items.firstIndex(of: selection) else {
            return down ? items.first : items.last
        }
        let next = index + (down ? 1 : -1)
        return items.indices.contains(next) ? items[next] : nil
    }

    /// A partial match, including a single one, must not take over Return
    /// from an app, file or command with a similar name.
    static func exact(_ input: String) -> AOMMainTab? {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        return AOMMainTab.allCases.first { $0 != .home && $0.title.caseInsensitiveCompare(query) == .orderedSame }
    }
}

struct AOMLauncherField: View {
    @ObservedObject private var hotKeys = GlobalHotKeyManager.shared
    @EnvironmentObject private var appState: AppState
    @Environment(\.aomPageActivity) private var pageActivity
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var selection: AOMMainTab?

    private var searchText: Binding<String> {
        Binding(get: { query }, set: { text in
            if query != text { selection = nil }
            query = text
        })
    }

    private var composing: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    private func navigate(_ items: [AOMMainTab], down: Bool) -> KeyPress.Result {
        guard pageActivity.isActive, focused, !composing, !items.isEmpty else { return .ignored }
        selection = WorkspaceLookup.move(selection, in: items, down: down)
        return .handled
    }

    private var keys: String {
        hotKeys.registeredLauncher?.displayString ?? AOMPaletteShortcut.current(appState.currentPreset).displayString
    }

    var body: some View {
        let matches = Array(WorkspaceLookup.matches(query).prefix(5))
        let target = selection.flatMap { matches.contains($0) ? $0 : nil } ?? WorkspaceLookup.exact(query)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: "magnifyingglass")
                    .font(AOMFont.command.weight(.medium))
                    .foregroundStyle(focused ? AOMColor.accent : AOMColor.textGuide)
                    .accessibilityHidden(true)
                TextField("", text: searchText)
                    .background(alignment: .leading) {
                        if query.isEmpty {
                            Text("Find tools or run a command")
                                .font(AOMFont.command)
                                .foregroundStyle(AOMColor.textGuide)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .font(AOMFont.command)
                    .textFieldStyle(.plain).focusEffectDisabled()
                    .focused($focused)
                    .accessibilityLabel("Search Workspace and Launcher")
                    .onKeyPress(.downArrow) { navigate(matches, down: true) }
                    .onKeyPress(.upArrow) { navigate(matches, down: false) }
                    .onChange(of: focused) { _, active in if !active { selection = nil } }
                    .onSubmit {
                        guard pageActivity.isActive, !composing else { return }
                        if let tab = selection ?? WorkspaceLookup.exact(query) { open(tab) }
                        else { launch() }
                    }
                    .onExitCommand {
                        guard !composing else { return }
                        if selection != nil { selection = nil }
                        else if query.isEmpty { focused = false }
                        else { query = "" }
                    }
                if !query.isEmpty {
                    Button { selection = nil; query = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textGuide)
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
                Button(action: launch) {
                    HStack(spacing: AOMSpace.x2) {
                        Text("Launcher").font(AOMFont.callout.weight(.medium))
                        if query.isEmpty { AOMKeycap(text: keys, prominent: true) }
                        else { Image(systemName: "arrow.up.forward") }
                    }
                    .foregroundStyle(AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(minHeight: AOMSize.rowStandard)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .fixedSize()
                .help("Open Launcher with this search")
            }
            .padding(.leading, AOMSpace.x4)
            .padding(.trailing, AOMSpace.x2)
            .frame(height: AOMSize.commandField)
            if !matches.isEmpty {
                AOMDivider()
                VStack(spacing: 0) {
                    ForEach(matches, id: \.self) { tab in
                        Button { open(tab) } label: {
                            HStack(spacing: AOMSpace.x3) {
                                AOMToolGlyph(tab)
                                Text(tab.title).font(AOMFont.headline)
                                Spacer(minLength: AOMSpace.x1)
                                if target == tab {
                                    AOMKeycap(text: "↩")
                                } else if let keys = tab.pageShortcutLabel {
                                    AOMKeycap(text: keys)
                                }
                                Image(systemName: "chevron.right").foregroundStyle(AOMColor.textGuide)
                            }
                            .padding(.horizontal, AOMSpace.x3)
                            .frame(minHeight: AOMSize.rowDetail)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AOMRowButtonStyle())
                        .background(selection == tab ? AOMColor.accent.opacity(0.12) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                        .accessibilityAddTraits(.aomSelected(selection == tab))
                        .accessibilityLabel("Open \(tab.title)")
                    }
                }
                .padding(AOMSpace.x1)
            }
        }
        .aomObjectCard(radius: AOMRadius.panel)
        .modifier(AOMFocusRingModifier(isFocused: focused, radius: AOMRadius.panel))
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { focused = true })
    }

    private func open(_ tab: AOMMainTab) {
        focused = false
        selection = nil
        query = ""
        appState.selectedMainTab = tab
    }

    private func launch() {
        focused = false
        AOMLauncherController.shared.show(query: query)
    }
}

// MARK: - Instrument pages: the display plate

/// 7.34 (Braun's display, Audio Hijack's meters): an instrument page opens
/// on a dark plate that reads its live state at a glance. The plate keeps
/// its dark ground in both appearances, like the display of a device.
struct AOMDisplayPlate<Content: View>: View {
    /// One line (a master strip) instead of stacked figures.
    var compact = false
    let content: Content

    init(compact: Bool = false, @ViewBuilder content: () -> Content) {
        self.compact = compact
        self.content = content()
    }

    var body: some View {
        // 7.39: a card surface in both appearances (the black plate read as a
        // foreign object on the light canvas).
        HStack(alignment: compact ? .center : .bottom, spacing: AOMSpace.x5) { content }
            .padding(.horizontal, compact ? AOMSpace.x4 : AOMSpace.x5)
            .padding(.vertical, compact ? AOMSpace.x2 + AOMSpace.x0_5 : AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomCard(padding: 0)
            .accessibilityElement(children: .contain)
    }
}

/// One reading on a master strip: the label, then its value, on one line.
struct AOMPlateReading: View {
    let label: String
    let value: String
    var live: Color?
    var emphasized = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            if let live {
                Circle().fill(live).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(AOMFont.caption)
                .foregroundStyle(AOMColor.textSecondary)
            Text(value)
                .font(emphasized ? AOMFont.headline : AOMFont.metric)
                .foregroundStyle(AOMColor.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Automation: a row as a flow

/// 7.34 (Shortcuts, BetterTouchTool): an automation row reads as its flow,
/// the input that starts it, an arrow, and what it runs, then where and when.
struct AutomationFlowLine: View {
    let input: String?
    let action: String
    let meta: String?
    let enabled: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if let input {
                chip(input, fill: AOMModule.automation.hue.opacity(enabled ? 0.16 : 0.08))
                Image(systemName: "arrow.right")
                    .font(AOMFont.badge)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
            }
            chip(action, fill: AOMColor.track)
            if let meta, !meta.isEmpty {
                Text(meta)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([input.map { "\($0), then" }, action, meta].compactMap { $0 }.joined(separator: " "))
    }

    private func chip(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(AOMFont.caption.weight(.medium))
            .foregroundStyle(enabled ? AOMColor.text : AOMColor.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
            .frame(height: AOMIcon.row + AOMSpace.x0_5)
            .background(fill, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
    }
}
