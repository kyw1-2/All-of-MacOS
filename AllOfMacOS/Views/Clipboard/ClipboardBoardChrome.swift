import AOMCore
import AppKit
import SwiftUI

// 7.48: the Clipboard page's chrome and the card parts the page and the shelf
// share (PASTE-UIUX-SPEC §1). The page opens on one large search bar, then a
// row of pinboard tabs (a colour dot and a name, as Paste's tab bar), then the
// type choices with their app and time menus above the gallery.

// MARK: - Card header (page and shelf)

/// A card's title: the name the person gave it, else what it is ("Text",
/// "Link", "File", "3 Files"), as Paste's header. A hidden secret shows the
/// lock label, never a title derived from its value.
@MainActor
enum ClipboardCardTitle {
    /// Emphasise only positive, literal words in the *displayed* row label.
    /// Parse once per list, not once for every clip. A semantic search has
    /// no literal match to promise; a concealed value never reaches this path.
    static func highlightTerms(_ query: String) -> [String] {
        guard !query.isEmpty, !ClipboardPanelState.asksForMeaning(query) else { return [] }
        return ClipboardSearchQuery(query).highlightValues
    }

    static func list(_ entry: ClipboardEntry, matching terms: [String]) -> AttributedString {
        let title = ClipboardSecretDisplay.title(entry)
        var result = AttributedString(title)
        guard !terms.isEmpty, !ClipboardSecretDisplay.conceals(entry) else { return result }
        for word in terms {
            guard let range = title.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]),
                  !range.isEmpty, let start = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[start..<end].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }

    static func header(_ entry: ClipboardEntry, concealed: Bool) -> String {
        if concealed { return ClipboardSecretDisplay.rowLabel }
        if let text = entry.text {
            return entry.title == ClipboardCardText.automaticTitle(text) ? entry.kind.displayName : entry.title
        }
        if entry.kind == .file {
            let files = entry.fileURLs
            if !files.isEmpty, entry.title == files.map(\.lastPathComponent).joined(separator: ", ") {
                return files.count == 1 ? "File" : "\(files.count) Files"
            }
        }
        return entry.title.isEmpty ? entry.kind.displayName : entry.title
    }
}

/// The coloured head of a card: the source app's colour edge to edge, the
/// title over the time on the leading side. The source icon sits inside
/// the trailing edge with enough breathing room for its shape. The colour and
/// its ink come from `ClipboardBannerStyle`, so the text always reads.
struct ClipboardCardHeader<Title: View>: View {
    let style: ClipboardBannerStyle
    let icon: NSImage?
    var iconHelp: String?
    let height: CGFloat
    let iconSide: CGFloat
    let title: Title

    init(style: ClipboardBannerStyle, icon: NSImage?, iconHelp: String? = nil, height: CGFloat, iconSide: CGFloat,
         @ViewBuilder title: () -> Title) {
        self.style = style
        self.icon = icon
        self.iconHelp = iconHelp
        self.height = height
        self.iconSide = iconSide
        self.title = title()
    }

    var body: some View {
        let side = min(iconSide, height - AOMSpace.x1)
        HStack(spacing: AOMSpace.x1) {
            VStack(alignment: .leading, spacing: 1) { title }
                .frame(maxWidth: .infinity, alignment: .leading)
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: side, height: side)
                    .help(iconHelp ?? "")
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(style.ink)
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, icon == nil ? AOMSpace.x3 : AOMSpace.x1)
        .frame(height: height)
        .background(style.fill)
        .clipped()
    }
}

/// Keep first paint bounded. Only longer text needs an asynchronous count.
enum ClipboardCardSnippet {
    static func immediateCount(_ text: String?) -> Int? {
        guard let text, text.utf8.prefix(513).count <= 512 else { return nil }
        return text.count
    }

    static func isShort(_ text: String) -> Bool {
        !text.isEmpty && text.prefix(37).count <= 36 && !text.contains(where: \.isNewline)
    }
}

// MARK: - Search bar (page)

/// The page's first control: one large search bar. It sits in a rounded bar,
/// so the bar shows the focus (DESIGN.md rule 5); Return or ↓ moves into the
/// cards, Escape clears the text and then gives the keyboard back.
struct ClipboardSearchBar: View {
    @Binding var text: String
    var focus: FocusState<Bool>.Binding
    /// "12 matches" while a search or filter narrows the board.
    var resultLabel: String?
    var indexing: Bool
    var onMoveToResults: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false

    static let height: CGFloat = 36
    static let prompt = "Search clipboard"

    var body: some View {
        let focused = focus.wrappedValue
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "magnifyingglass")
                .font(AOMFont.title.weight(.regular))
                .foregroundStyle(focused ? AOMColor.text : AOMColor.textSecondary)
                .accessibilityHidden(true)
            TextField("Search clipboard", text: $text, prompt: Text(Self.prompt))
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.entry)
                .focused(focus)
                .onSubmit { onMoveToResults() }
                .onKeyPress(.downArrow) {
                    guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true,
                          NSEvent.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty else {
                        return .ignored
                    }
                    onMoveToResults()
                    return .handled
                }
                .onExitCommand {
                    if text.isEmpty { focus.wrappedValue = false } else { text = "" }
                }
                .accessibilityLabel("Search clipboard")
                .help("Search text, links, files and text in images (⌘F)")
            if indexing {
                ProgressView().controlSize(.mini)
                    .help("Reading the text in images")
                    .accessibilityLabel("Reading the text in images")
            }
            if let resultLabel {
                Text(resultLabel)
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !text.isEmpty {
                Button {
                    text = ""
                    focus.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AOMColor.textTertiary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear search")
            }
            if !focused && text.isEmpty {
                HStack(spacing: AOMSpace.x0_5) {
                    AOMKeycap(text: "⌘")
                    AOMKeycap(text: "F")
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, AOMSpace.x2)
        .frame(height: Self.height)
        .background(focused ? AOMColor.object : (hovering ? AOMColor.groupHover : AOMColor.group), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(focused ? AOMColor.focusRing : (contrast == .increased ? AOMColor.strongLine : Color.clear),
                              lineWidth: focused ? 2 : 1)
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onTapGesture { focus.wrappedValue = true }
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: focused)
    }

}

// MARK: - Pinboard tabs (page)

/// Paste's tab bar on the page: History first, then each pinboard as its
/// colour dot and name, then + for a new one. A card dragged onto a tab is
/// pinned there; a tab's menu renames, recolours or deletes it.
struct ClipboardPinboardTabs: View {
    let boards: [ClipboardPinboard]
    let counts: [UUID: Int]
    let historyCount: Int
    let selection: UUID?
    var paused = false
    let onSelect: (UUID?) -> Void
    let onNew: () -> Void
    let onRename: (ClipboardPinboard) -> Void
    let onRecolor: (ClipboardPinboard, String) -> Void
    let onDelete: (ClipboardPinboard) -> Void
    let onPin: (UUID, ClipboardPinboard) -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            tabs
            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(AOMFont.body)
                    .foregroundStyle(AOMColor.textGuide)
                    .frame(width: ClipboardBoardTab.height, height: ClipboardBoardTab.height)
                    .background(AOMColor.group, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("New Pinboard")
            .accessibilityLabel("New Pinboard")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pinboards")
    }

    // Keep New reachable even when the active pinboard is scrolled into view.
    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: AOMSpace.x1) {
                    ClipboardBoardTab(title: "History", count: historyCount, symbol: paused ? "pause.circle" : "clock.arrow.circlepath",
                                      dot: nil, selected: selection == nil, dropTarget: false) { onSelect(nil) }
                        .id("history")
                    ForEach(boards) { board in
                        ClipboardDroppableBoardTab(board: board, count: counts[board.id] ?? 0,
                                                   selected: selection == board.id,
                                                   onSelect: { onSelect(board.id) },
                                                   onPin: { id in onPin(id, board) })
                            .id(board.id.uuidString)
                            .contextMenu {
                                Button("Rename…") { onRename(board) }
                                Menu("Color") {
                                    ForEach(PasteClipboardPalette.boardColors, id: \.self) { color in
                                        Button { onRecolor(board, color) } label: {
                                            Label {
                                                Text(color.capitalized)
                                            } icon: {
                                                Image(nsImage: PasteClipboardPalette.swatch(color, selected: board.color == color))
                                            }
                                        }
                                    }
                                }
                                Divider()
                                Button("Delete Pinboard…", role: .destructive) { onDelete(board) }
                            }
                    }
                }
                .padding(.vertical, AOMSpace.x0_5)
            }
            .scrollIndicators(.aomQuiet)
            .onChange(of: selection, initial: true) { _, id in
                proxy.scrollTo(id?.uuidString ?? "history")
            }
            .onChange(of: boards.map(\.id)) { _, _ in
                if let selection { proxy.scrollTo(selection.uuidString) }
            }
        }
        .frame(height: ClipboardBoardTab.height + AOMSpace.x1)
    }
}

/// One tab: a symbol or a colour dot, the name and its count. The selected
/// tab sits on a soft label fill; nothing else is coloured but the dot.
struct ClipboardBoardTab: View {
    let title: String
    let count: Int
    var symbol: String?
    var dot: Color?
    let selected: Bool
    var dropTarget: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    static let height: CGFloat = 30

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                if let dot {
                    Circle().fill(dot)
                        .frame(width: AOMFeatureSize.chipDot + 1, height: AOMFeatureSize.chipDot + 1)
                        .overlay {
                            if differentiateWithoutColor { Circle().strokeBorder(AOMColor.text.opacity(0.5), lineWidth: 1) }
                        }
                        .accessibilityHidden(true)
                } else if let symbol {
                    Image(systemName: symbol)
                        .font(AOMFont.callout)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(AOMFont.body.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 158)
                Text(count.formatted())
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x1)
                    .frame(minWidth: AOMIcon.row)
                    .background(selected ? AOMColor.object : AOMColor.group, in: Capsule())
            }
            .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x3 - AOMSpace.x0_5)
            .frame(height: Self.height)
            .background(selected ? AOMColor.labelFill(scheme) : (hovering ? AOMColor.track : Color.clear), in: Capsule())
            .overlay {
                if dropTarget {
                    Capsule().strokeBorder(AOMColor.accent, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help(title)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(.aomSelected(selected))
    }
}

/// A pinboard's tab that takes a card dropped on it (Paste: drag a card onto
/// a pinboard tab to pin it).
private struct ClipboardDroppableBoardTab: View {
    let board: ClipboardPinboard
    let count: Int
    let selected: Bool
    let onSelect: () -> Void
    let onPin: (UUID) -> Void
    @State private var targeted = false

    var body: some View {
        ClipboardBoardTab(title: board.name, count: count, dot: clipboardBoardColor(board.color),
                          selected: selected, dropTarget: targeted, action: onSelect)
            .onDrop(of: [PasteClipboardDrag.entryType], isTargeted: $targeted) { providers in
                guard let provider = providers.first(where: {
                    $0.hasItemConformingToTypeIdentifier(PasteClipboardDrag.entryType)
                }) else { return false }
                provider.loadDataRepresentation(forTypeIdentifier: PasteClipboardDrag.entryType) { data, _ in
                    guard let data, data.count == 36, let raw = String(data: data, encoding: .utf8),
                          let id = UUID(uuidString: raw) else { return }
                    Task { @MainActor in onPin(id) }
                }
                return true
            }
    }
}

// MARK: - Quiet filters (page)

/// Every type is one click away. The long app and date lists stay in
/// their own menus, which name the current choice even when collapsed.
struct ClipboardFilterMenus: View {
    @Binding var kind: ClipboardEntry.Kind?
    @Binding var source: String?
    @Binding var recentDays: Int
    let sources: [ClipboardStore.AppSource]
    let narrowed: Bool
    let onClear: () -> Void

    private var appTitle: String? {
        source.map { value in sources.first(where: { $0.filterValue == value })?.name ?? AOMAppDisplayName.name(value) }
    }

    private static let types: [AOMScopeItem<ClipboardEntry.Kind?>] =
        [AOMScopeItem<ClipboardEntry.Kind?>(id: nil, title: "All Types", symbol: "square.grid.2x2")]
        + ClipboardEntry.Kind.allCases.map { AOMScopeItem(id: Optional($0), title: $0.displayName, symbol: $0.symbol) }

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            AOMScopeBar(items: Self.types, selection: $kind, accessibilityLabel: "Type")
            AOMDivider(axis: .vertical)
                .frame(height: AOMIcon.row)
                .padding(.horizontal, AOMSpace.x1)
            menu(appTitle ?? "Any App", symbol: "app", active: source != nil, help: "Filter by the app it was copied from") {
                Picker("App", selection: $source) {
                    Text("Any App").tag(String?.none)
                    ForEach(sources) { source in
                        Text(source.name).tag(Optional(source.filterValue))
                    }
                }
                .pickerStyle(.inline)
            }
            menu(recentDays == 0 ? "Any Time" : ClipboardPanelState.dateFilterTitle(recentDays), symbol: "calendar",
                 active: recentDays != 0, help: "Filter by when it was copied") {
                Picker("Date", selection: $recentDays) {
                    Text("Any Time").tag(0)
                    ForEach(ClipboardPanelState.dateFilters, id: \.code) { filter in
                        Text(filter.title).tag(filter.code)
                    }
                }
                .pickerStyle(.inline)
            }
            if narrowed {
                AOMIconButton("xmark.circle.fill", label: "Clear Filters", action: onClear)
                    .help("Remove type, app and date filters without changing the search or pinboard")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func menu<Content: View>(_ title: String, symbol: String?, active: Bool, help: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        Menu {
            content()
        } label: {
            HStack(spacing: AOMSpace.x1) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1).frame(maxWidth: 112)
                Image(systemName: "chevron.down")
                    .font(AOMFont.badge)
                    .foregroundStyle(AOMColor.textTertiary)
            }
            .font(AOMFont.callout.weight(active ? .semibold : .regular))
            .foregroundStyle(active ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMFeatureSize.chip)
            .background(active ? AOMColor.groupHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("\(help): \(title)")
        .accessibilityLabel(help)
        .accessibilityValue(title)
    }
}

// MARK: - Empty board (page)

/// An empty history is an invitation: the cards it will hold, drawn as quiet
/// outlines, what to do, and the actions that start it.
struct ClipboardEmptyBoard<Actions: View>: View {
    let title: String
    let message: String
    let actions: Actions

    init(_ title: String, message: String, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: AOMSpace.x6) {
            HStack(spacing: -AOMSpace.x3) {
                ForEach(0..<3, id: \.self) { index in
                    ghost
                        .rotationEffect(.degrees(Double(index - 1) * 6))
                        .offset(y: index == 1 ? -AOMSpace.x2 : 0)
                        .zIndex(index == 1 ? 1 : 0)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: AOMSpace.x2) {
                Text(title)
                    .font(AOMFont.section)
                    .foregroundStyle(AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(AOMFont.body)
                    .foregroundStyle(AOMColor.textGuide)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: AOMSize.readableText * 0.7)
            }
            HStack(spacing: AOMSpace.x2) { actions }
        }
        .padding(AOMSpace.pageMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Quiet outlines only: no invented source colours on an empty history.
    private var ghost: some View {
        let side: CGFloat = 104
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Rectangle()
                .fill(AOMColor.track)
                .frame(height: AOMSpace.x6)
            ForEach(0..<3, id: \.self) { line in
                Capsule()
                    .fill(AOMColor.track)
                    .frame(width: side * (line == 2 ? 0.42 : 0.72), height: AOMSpace.x1 + AOMSpace.x0_5)
                    .padding(.leading, AOMSpace.x2)
            }
            Spacer(minLength: 0)
        }
        .frame(width: side, height: side)
        .background(AOMColor.object)
        .clipShape(shape)
        .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
    }
}
