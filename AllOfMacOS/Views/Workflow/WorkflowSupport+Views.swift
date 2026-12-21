import AOMCore
import AppKit
import SwiftUI

/// Bounded visual payload. Never passed to SwiftUI until the presentation
/// policy has approved this notice in the current context.
struct HUDContent: Equatable {
    let title: String
    let detail: String?
    let icon: String?
    let kind: HUDFeedbackKind
    let value: Double?

    var symbol: String {
        if let icon, !icon.isEmpty { return icon }
        switch kind {
        case .failure: return "exclamationmark.triangle"
        case .permission: return "lock.shield"
        case .unsupported: return "nosign"
        case .busy, .progress: return "clock"
        case .completed: return "checkmark"
        case .gesture: return "hand.tap"
        case .volume: return "speaker.wave.2"
        case .brightness: return "sun.max"
        case .explicit: return "info.circle"
        }
    }

    var percentage: String? { value.map { $0.formatted(.percent.precision(.fractionLength(0))) } }

    var announcement: String {
        [title, detail, percentage].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct HUDFeedbackView: View {
    let content: HUDContent?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder
    var body: some View {
        if let content {
            let label = feedback(content).accessibilityHidden(true).allowsHitTesting(false)
            if reduceTransparency || contrast == .increased {
                let shape = RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
                label.background(AOMColor.raised, in: shape)
                    .overlay(shape.strokeBorder(AOMColor.strongLine, lineWidth: 1))
                    .allowsHitTesting(false)
            } else {
                label.aomFloatingSurface(.hud)
            }
        }
    }

    private func feedback(_ content: HUDContent) -> some View {
        HStack(spacing: AOMSpace.x3) {
            Image(systemName: content.symbol)
                .font(AOMFont.section)
                .foregroundStyle(content.kind.isFailure ? AOMColor.dangerText : AOMColor.text)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: AOMSpace.x2) {
                    Text(content.title).font(AOMFont.body.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let percentage = content.percentage {
                        Text(percentage).font(AOMFont.caption.monospacedDigit()).lineLimit(1)
                    }
                }
                if let detail = content.detail, !detail.isEmpty {
                    Text(detail)
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textGuide)
                        .lineLimit(content.value == nil ? 2 : 1)
                }
                if let value = content.value {
                    GeometryReader { geometry in
                        Capsule().fill(AOMColor.text.opacity(0.13))
                            .overlay(alignment: .leading) {
                                Capsule().fill(AOMColor.accent).frame(width: geometry.size.width * CGFloat(value))
                            }
                    }
                    .frame(height: 4)
                }
            }
            .foregroundStyle(AOMColor.text)
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 9.0 (KeyCue, KeyClu): every shortcut that works here, in one searchable
/// sheet — AOM's own gestures and keys first, then the app's menu shortcuts,
/// grouped by menu. A click on one runs it. Until 8.18 the sheet listed AOM's
/// triggers only, and in most apps it was an empty window.
struct CheatSheetView: View {
    let triggers: [Trigger]
    let app: String
    let bundleID: String?
    let close: () -> Void
    @State private var groups: [(menu: String, items: [PaletteMenuItem])] = []
    @State private var snapshot: PaletteMenuSnapshot?
    @State private var note: String?
    @State private var query = ""
    @FocusState private var searching: Bool

    private var running: NSRunningApplication? {
        bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                let shownTriggers = Self.filter(triggers, query: query)
                let shownGroups = Self.filter(groups, query: query)
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    if !shownTriggers.isEmpty { card("All of MacOS") { ForEach(shownTriggers) { row($0) } } }
                    if let note, groups.isEmpty { Text(note).aomText(AOMFont.body, AOMColor.textGuide).padding(.horizontal, AOMSpace.x1) }
                    if shownTriggers.isEmpty, shownGroups.isEmpty, note == nil, !query.isEmpty {
                        Text("Nothing matches “\(query)”").aomText(AOMFont.body, AOMColor.textGuide).padding(.horizontal, AOMSpace.x1)
                    }
                    // Two stacks, each menu under the shorter one, so a short
                    // menu leaves no hole beside a long one.
                    HStack(alignment: .top, spacing: AOMSpace.x4) {
                        ForEach(Array(Self.columns(shownGroups).enumerated()), id: \.offset) { _, column in
                            LazyVStack(spacing: AOMSpace.x4) {
                                ForEach(column, id: \.menu) { group in card(group.menu) { ForEach(group.items) { row($0) } } }
                            }
                        }
                    }
                }
                .padding(AOMSpace.x4)
            }
            .scrollIndicators(.aomQuiet)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AOMColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.hero, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: AOMRadius.hero, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5) }
        .task { await load() }
        .onAppear { DispatchQueue.main.async { searching = true } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("cheat.sheet", ["triggers": triggers.count, "menus": groups.count])
#endif
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x3) {
            if let icon = running?.icon {
                Image(nsImage: icon).resizable().frame(width: AOMIcon.actionTile, height: AOMIcon.actionTile).accessibilityHidden(true)
            } else {
                AOMIconTile("command", tint: .teal, size: AOMIcon.actionTile)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Shortcuts").aomText(AOMFont.pageTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                Text("Scope: \(app)").help(bundleID ?? app).aomText(AOMFont.callout, AOMColor.textGuide)
            }
            Spacer(minLength: AOMSpace.x3)
            TextField("Search", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .frame(width: AOMSize.themeSlider)
                .focused($searching)
            Button(action: close) { Image(systemName: "xmark").font(AOMFont.callout.weight(.bold)).foregroundStyle(AOMColor.textGuide)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea).background(AOMColor.sunken, in: Circle()) }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close (Esc)")
                .accessibilityLabel("Close")
        }
        .padding(AOMSpace.x4)
    }

    private func card<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text(title).aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide).padding(.horizontal, AOMSpace.x2)
            rows()
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .aomCardBackground()
    }

    private func row(_ trigger: Trigger) -> some View {
        HStack(spacing: AOMSpace.x3) {
            AOMIconTile(trigger.input.category.iconName, tint: trigger.input.category.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(trigger.actions.filter(\.isEnabled).map(\.displayName).joined(separator: ", "))
                    .aomText(AOMFont.body, AOMColor.text).lineLimit(2)
                if let scope = trigger.appBundleID { Text(AOMAppDisplayName.name(scope)).aomText(AOMFont.callout, AOMColor.textGuide) }
            }
            Spacer(minLength: AOMSpace.x2)
            AOMKeycap(text: trigger.input.displayName)
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowStandard)
        .accessibilityElement(children: .combine)
    }

    private func row(_ item: PaletteMenuItem) -> some View {
        Button { run(item) } label: {
            HStack(spacing: AOMSpace.x2) {
                Text(item.title).aomText(AOMFont.body, item.isEnabled ? AOMColor.text : AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x2)
                AOMKeycap(text: item.shortcut ?? "")
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMIcon.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .disabled(!item.isEnabled)
        .help(item.fullPath)
        .accessibilityLabel("\(item.title), \(item.shortcut ?? "")")
    }

    private func load() async {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { groups = Self.sample; return }
#endif
        guard let target = running else { note = bundleID == nil ? nil : "\(app) isn't running"; return }
        let pid = target.processIdentifier, name = app, bundle = bundleID
        let version = target.bundleURL.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String }
        let result = await Task.detached(priority: .userInitiated) {
            PaletteMenuIndex.shared.snapshot(pid: pid, appName: name, bundleID: bundle, version: version, maxAge: PaletteMenuIndex.sheetLifetime)
        }.value
        switch result {
        case .success(let read):
            snapshot = read
            groups = PaletteMenuSearch.shortcutGroups(read.items)
            if groups.isEmpty { note = "\(app) has no menu shortcuts" }
        case .failure(.notTrusted): note = "Allow Accessibility to list \(app)'s menu shortcuts"
        case .failure(.unreadable): note = "\(app) didn't answer"
        }
    }

    private func run(_ item: PaletteMenuItem) {
        guard let snapshot else { return }
        close()
        running?.activate(options: [])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            let error = PaletteMenuIndex.shared.press(item, in: snapshot)
            if error != .success { GestureHUD.shared.show(title: "Menu Item Not Run", detail: PaletteMenuIndex.failureReason(error)) }
        }
    }

    /// Pure: the menus dealt into two columns, each to the one with fewer rows.
    static func columns(_ groups: [(menu: String, items: [PaletteMenuItem])]) -> [[(menu: String, items: [PaletteMenuItem])]] {
        var columns: [[(menu: String, items: [PaletteMenuItem])]] = [[], []]
        var rows = [0, 0]
        for group in groups {
            let shorter = rows[1] < rows[0] ? 1 : 0
            columns[shorter].append(group)
            rows[shorter] += group.items.count + 2
        }
        return columns
    }

    /// Pure: what the search keeps — a title, a menu's name or the keys.
    static func filter(_ groups: [(menu: String, items: [PaletteMenuItem])], query: String) -> [(menu: String, items: [PaletteMenuItem])] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return groups }
        return groups.compactMap { group in
            if group.menu.localizedCaseInsensitiveContains(text) { return group }
            let items = group.items.filter { $0.title.localizedCaseInsensitiveContains(text) || ($0.shortcut ?? "").localizedCaseInsensitiveContains(text) }
            return items.isEmpty ? nil : (group.menu, items)
        }
    }

    static func filter(_ triggers: [Trigger], query: String) -> [Trigger] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return triggers }
        return triggers.filter { trigger in
            trigger.input.displayName.localizedCaseInsensitiveContains(text)
                || trigger.actions.contains { $0.displayName.localizedCaseInsensitiveContains(text) }
        }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private static let sample: [(menu: String, items: [PaletteMenuItem])] = [
        ("File", [("New Window", "⌘N"), ("New Private Window", "⇧⌘N"), ("New Tab", "⌘T"), ("Close Tab", "⌘W"), ("Save As…", "⌘S"), ("Print…", "⌘P")]),
        ("Edit", [("Undo", "⌘Z"), ("Redo", "⇧⌘Z"), ("Find…", "⌘F"), ("Find Next", "⌘G")]),
        ("View", [("Show Reader", "⇧⌘R"), ("Reload Page", "⌘R"), ("Actual Size", "⌘0"), ("Zoom In", "⌘+"), ("Zoom Out", "⌘−")]),
        ("History", [("Back", "⌘["), ("Forward", "⌘]"), ("Reopen Last Closed Tab", "⇧⌘T")]),
    ].map { menu, rows in
        (menu, rows.map { PaletteMenuItem(id: menu + $0.0, title: $0.0, path: [menu], shortcut: $0.1, isEnabled: true, isChecked: false) })
    }
#endif
}
