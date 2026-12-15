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
        var prefix: [AOMMainTab] = []
        var remaining: [AOMMainTab] = []
        for tab in matches {
            if tab.title.lowercased().hasPrefix(folded) { prefix.append(tab) } else { remaining.append(tab) }
        }
        return prefix + remaining
    }

    /// A stale highlighted row must never override a newly typed command.
    static func destination(_ query: String, selected: AOMMainTab?, visible: [AOMMainTab]) -> AOMMainTab? {
        selected.flatMap { visible.contains($0) ? $0 : nil } ?? exact(query)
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
    @Environment(\.controlActiveState) private var activeState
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

    var body: some View {
        let matches = Array(WorkspaceLookup.matches(query).prefix(5))
        let target = WorkspaceLookup.destination(query, selected: selection, visible: matches)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: "magnifyingglass")
                    .aomText(AOMFont.command.weight(.medium), focused ? AOMColor.accent : AOMColor.textGuide)
                    .accessibilityHidden(true)
                TextField("", text: searchText)
                    .background(alignment: .leading) {
                        if query.isEmpty {
                            HStack(spacing: AOMSpace.x2) {
                                Text("Find a tool or command")
                                    .aomText(AOMFont.command, AOMColor.textGuide)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                AOMKeycap(text: "⌘F", prominent: true)
                            }
                            .padding(.trailing, AOMSpace.x2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .font(AOMFont.command)
                    .textFieldStyle(.plain).focusEffectDisabled()
                    .focused($focused)
                    .accessibilityLabel("Search Workspace and Launcher")
                    .accessibilityHint("Find with Command F. Return opens a selected page or exact title. Otherwise it searches Launcher.")
                    .onKeyPress(.downArrow) { navigate(matches, down: true) }
                    .onKeyPress(.upArrow) { navigate(matches, down: false) }
                    .onChange(of: focused) { _, active in if !active { selection = nil } }
                    .onSubmit {
                        guard pageActivity.isActive, !composing else { return }
                        let visible = Array(WorkspaceLookup.matches(query).prefix(5))
                        if let tab = WorkspaceLookup.destination(query, selected: selection, visible: visible) {
                            open(tab)
                        } else {
                            launch()
                        }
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
                    // At rest the shell owns Launcher. With a query this is
                    // a different command: hand this text to wider search.
                    Button(action: launch) {
                        HStack(spacing: AOMSpace.x1) {
                            Text("Launcher").font(AOMFont.callout.weight(.medium))
                            Image(systemName: "arrow.up.forward").accessibilityHidden(true)
                        }
                        .foregroundStyle(AOMColor.textGuide)
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(minHeight: AOMSize.rowStandard)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle())
                    .fixedSize()
                    .help("Open Launcher with this search")
                    .accessibilityLabel("Search in Launcher")
                }
            }
            .padding(.leading, AOMSpace.x4)
            .padding(.trailing, AOMSpace.x2)
            .frame(height: AOMSize.commandField)
            if !matches.isEmpty {
                AOMDivider()
                VStack(spacing: 0) {
                    ForEach(matches, id: \.self) { tab in
                        let selected = selection == tab
                        let active = activeState != .inactive
                        Button { open(tab) } label: {
                            HStack(spacing: AOMSpace.x3) {
                                Image(systemName: tab.identity.outlineSymbol)
                                    .frame(width: AOMIcon.sidebarGlyph)
                                    .accessibilityHidden(true)
                                Text(tab.title).font(AOMFont.headline)
                                Spacer(minLength: AOMSpace.x1)
                                if target == tab {
                                    AOMKeycap(text: "↩", onSelection: selected && active)
                                } else if let keys = tab.pageShortcutLabel {
                                    AOMKeycap(text: keys)
                                }
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(selected ? AOMColor.selectionInkSecondary(active: active) : AOMColor.textGuide)
                                    .accessibilityHidden(true)
                            }
                            .foregroundStyle(selected ? AOMColor.selectionInk(active: active) : AOMColor.text)
                            .padding(.horizontal, AOMSpace.x3)
                            .frame(minHeight: AOMSize.rowDetail)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AOMRowButtonStyle())
                        .background(selected ? AOMColor.selectionFill(active: active) : Color.clear,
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

// MARK: - Automation: a row as a flow

