import AOMCore
import SwiftUI

// MARK: - Tool tiles

/// A pin has its own hit area. Clicking it must never invoke the tool, even
/// when the neighboring action is a one-click system switch.
private struct SystemToolFavoriteButton: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: selected ? "star.fill" : "star")
                .foregroundStyle(selected ? AOMColor.accent : AOMColor.textTertiary)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(AOMPressStyle())
        .help(selected ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityLabel(selected ? "Remove \(title) from Favorites" : "Add \(title) to Favorites")
    }
}

/// 9.16.0: what a press does, told before it: a switch turns on or off, ▶ does
/// it at once, and an arrow opens a window in which nothing has happened yet.
enum SystemToolPress: Equatable {
    case toggles(Bool), runs, opens

    /// `isOn`: nil where it isn't known, so no switch says that it is.
    init(_ kind: SystemToolKind, picks: Bool, isOn: Bool?) {
        if picks { self = .opens; return }
        switch kind {
        case .sheet: self = .opens
        case .toggle: self = isOn.map(SystemToolPress.toggles) ?? .runs
        case .command: self = .runs
        }
    }

    var words: String {
        switch self {
        case .toggles(true): return "Turns off"
        case .toggles(false): return "Turns on"
        case .runs: return "Runs at once"
        case .opens: return "Opens a window first"
        }
    }
}

/// Drawn only: the whole tile is the button.
private struct SystemToolPressMark: View {
    let press: SystemToolPress

    var body: some View {
        Group {
            switch press {
            case .toggles(let isOn):
                Toggle("", isOn: .constant(isOn)).labelsHidden().toggleStyle(.switch).controlSize(.mini)
            case .runs:
                Image(systemName: "play.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            case .opens:
                Image(systemName: "chevron.right").font(AOMFont.callout.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 7.46 (Paste's and CleanShot's objects): a tool as a tile of its own — a
/// monochrome glyph, the name, its live reading in words, and one action at
/// the foot ("Run", "Show", "Choose App…"). Favourites show a star at the top.
struct SystemToolTile: View {
    let info: SystemToolInfo
    let state: SystemToolState?
    let isRunning: Bool
    let isFavorite: Bool
    let run: () -> Void
    let toggleFavorite: () -> Void
    /// Tools that take a dropped app (Uninstall App…): the tile is a drop
    /// target with the accent ring while an app hovers over it.
    var dropApp: ((URL) -> Void)?
    @State private var dropTargeted = false

    private var actionTitle: String {
        if dropApp != nil { return "Choose App…" }
        if info.id == .bluetooth { return "Choose Device…" }
        switch info.kind {
        case .sheet: return "Open Details…"
        case .toggle: return "Toggle"
        case .command: return "Run Now"
        }
    }

    /// The live reading in words. A tool with no reading says what it takes,
    /// and while an app hovers over a drop target it says so.
    private var reading: String? {
        if isRunning { return "Working…" }
        if let state { return state.text }
        if dropApp != nil { return dropTargeted ? "Release to review it" : "Drop an app here" }
        return nil
    }

    /// 9.10: the whole module is the button; what a press does stands under the name.
    var body: some View {
        let press = SystemToolPress(info.kind, picks: dropApp != nil || info.id == .bluetooth, isOn: nil)
        Button(action: run) {
            AOMModuleFace(title: info.title, detail: reading ?? actionTitle, symbol: info.symbol, isBusy: isRunning,
                          detailInk: state?.tone == .success && !isRunning ? AOMColor.successText : nil) {
                SystemToolPressMark(press: press)
                Color.clear.frame(width: AOMIcon.hitArea, height: 1)
            }
        }
        .buttonStyle(AOMModuleButtonStyle())
        .disabled(isRunning)
        .help([info.help, reading, press.words + "."].compactMap { $0 }.joined(separator: "\n"))
        .accessibilityLabel("\(actionTitle) \(info.title)")
        .accessibilityValue(reading ?? "")
        .accessibilityHint(info.help)
        .overlay(alignment: .trailing) {
            SystemToolFavoriteButton(title: info.title, selected: isFavorite, action: toggleFavorite).padding(.trailing, AOMSpace.x2)
        }
        .aomDropTarget(dropTargeted, radius: AOMSize.module / 2)
        .modifier(SystemToolDropModifier(dropApp: dropApp, targeted: $dropTargeted))
        .contextMenu {
            Button(actionTitle) { run() }.disabled(isRunning)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", action: toggleFavorite)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: isFavorite ? "Remove from Favorites" : "Add to Favorites", toggleFavorite)
    }
}

/// A switch of the Mac's: what has a confirmed on or off state is announced as one.
struct SystemToggleTile: View {
    let info: SystemToolInfo
    let state: SystemToolState?
    let isRunning: Bool
    let isFavorite: Bool
    let run: () -> Void
    let toggleFavorite: () -> Void

    private var isOn: Bool { state?.tone == .success }

    /// A reading or device picker is not a two-state control. Never let
    /// VoiceOver announce an unknown reading as a confirmed Off state.
    static func exposesToggle(_ id: SystemToolID, state: SystemToolState?) -> Bool {
        guard id != .bluetooth else { return false }
        switch state {
        case .on?, .off?: return true
        case .value?, nil: return false
        }
    }

    private var stateLine: String {
        if isRunning { return "Working…" }
        if let state { return state.text }
        switch info.id {
        case .bluetooth: return "Choose a device"
        default: return "Status unavailable"
        }
    }

    /// 9.10: Control Center's module: pressed anywhere, lit while it is on.
    var body: some View {
        let toggles = Self.exposesToggle(info.id, state: state), lit = toggles && isOn
        let press = SystemToolPress(.toggle, picks: info.id == .bluetooth, isOn: toggles ? isOn : nil)
        Button(action: run) {
            AOMModuleFace(title: info.title, detail: stateLine, symbol: info.symbol, lit: lit, isBusy: isRunning) {
                SystemToolPressMark(press: press)
                Color.clear.frame(width: AOMIcon.hitArea, height: 1)
            }
        }
        .buttonStyle(AOMModuleButtonStyle(lit: lit))
        .disabled(isRunning)
        .help("\(info.help)\n\(press.words).")
        .contextMenu {
            Button("Run Now") { run() }.disabled(isRunning)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", action: toggleFavorite)
        }
        .accessibilityLabel(info.title)
        .accessibilityValue(stateLine)
        .accessibilityHint(info.help)
        .accessibilityAddTraits(.aomIf(toggles, .isToggle))
        .accessibilityAction(named: isFavorite ? "Remove from Favorites" : "Add to Favorites", toggleFavorite)
        .overlay(alignment: .trailing) {
            SystemToolFavoriteButton(title: info.title, selected: isFavorite, action: toggleFavorite).padding(.trailing, AOMSpace.x2)
        }
    }
}

/// The same switch as a row of the overview's list: its name, its state in
/// words only where the switch can't show it, and the switch at the end.
struct SystemToggleRow: View {
    let info: SystemToolInfo
    let state: SystemToolState?
    let isRunning: Bool
    let isFavorite: Bool
    let run: () -> Void
    let toggleFavorite: () -> Void
    @State private var hovering = false

    var body: some View {
        let toggles = SystemToggleTile.exposesToggle(info.id, state: state), isOn = state?.tone == .success
        let press = SystemToolPress(.toggle, picks: info.id == .bluetooth, isOn: toggles ? isOn : nil)
        Button(action: run) {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: info.symbol)
                    .font(AOMFont.body.weight(.medium))
                    .foregroundStyle(toggles && isOn ? AOMColor.accent : AOMColor.textSecondary)
                    .frame(width: AOMIcon.row)
                    .accessibilityHidden(true)
                Text(info.title).aomText(AOMFont.body, AOMColor.text).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 0)
                if isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    if let words { Text(words).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1) }
                    Color.clear.frame(width: AOMIcon.hitArea, height: 1)
                    SystemToolPressMark(press: press).frame(width: AOMSpace.x8, alignment: .trailing)
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .disabled(isRunning)
        .help("\(info.help)\n\(press.words).")
        .contextMenu {
            Button("Run Now") { run() }.disabled(isRunning)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", action: toggleFavorite)
        }
        .accessibilityLabel(info.title)
        .accessibilityValue(isRunning ? "Working…" : state?.text ?? words ?? "")
        .accessibilityHint(info.help)
        .accessibilityAddTraits(.aomIf(toggles, .isToggle))
        .accessibilityAction(named: isFavorite ? "Remove from Favorites" : "Add to Favorites", toggleFavorite)
        // The star waits for the pointer beside the switch; the right-click
        // menu and VoiceOver carry it too.
        .overlay(alignment: .trailing) {
            if hovering, !isRunning {
                SystemToolFavoriteButton(title: info.title, selected: isFavorite, action: toggleFavorite)
                    .padding(.trailing, AOMSpace.x8 + AOMSpace.x3 + AOMSpace.x2)
            }
        }
        .onHover { hovering = $0 }
    }

    /// What the switch alone doesn't say: a device's name, a time, no reading.
    private var words: String? {
        switch state {
        case .on(let text)?: text == "On" ? nil : text
        case .off(let text)?: text == "Off" ? nil : text
        case .value(let text)?: text
        // The arrow already says that a list opens.
        case nil: info.id == .bluetooth ? nil : "Status unavailable"
        }
    }
}

/// Accepts one dropped app bundle when the tile takes one.
private struct SystemToolDropModifier: ViewModifier {
    let dropApp: ((URL) -> Void)?
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        if let dropApp {
            content.dropDestination(for: URL.self) { urls, _ in
                guard let app = urls.first(where: { $0.pathExtension == "app" }) else { return false }
                dropApp(app)
                return true
            } isTargeted: { targeted = $0 }
        } else {
            content
        }
    }
}

/// A tool's value beside its name: plain secondary text, in the success
/// colour only when it means "on".
struct SystemToolValue: View {
    let state: SystemToolState

    var body: some View {
        Text(state.text)
            .aomText(AOMFont.caption.monospacedDigit(), state.tone == .success ? AOMColor.successText : AOMColor.textGuide)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - This Mac strip

// MARK: - Review sheets

/// The preview every scan (and the uninstaller) shows before anything moves:
/// checkboxes, sizes, Show in Finder, and one Move to Trash button.
struct CleanupReviewSheet: View {
    let review: CleanupReview
    let onTrash: (CleanupReview) -> Void
    let onCancel: () -> Void

    var body: some View {
        CleanupReviewContent(review: review, onTrash: onTrash, onCancel: onCancel)
            .padding(AOMSpace.x4)
            .frame(width: 640, height: review.groupsByNote ? 540 : 480)
    }
}

/// The review list itself, so the Free Up Space sheet can show it in place.
struct CleanupReviewContent: View {
    let review: CleanupReview
    let onTrash: (CleanupReview) -> Void
    let onCancel: () -> Void
    /// 8.8 (R-110): Don't Show Again, for reviews that allow it.
    let onIgnore: ((CleanupCandidate) -> Void)?
    @State private var selected: Set<String>
    /// 8.11 (spec UX-12, R-211): the row the keyboard is on; Space checks it.
    @State private var cursor: String?
    private let listing: Listing

    /// What the rows and the total need of the whole list, gone through once
    /// for it. 9.2 (re-review 12-20): every row went through all of it for its
    /// place, and each check for the sections and the size.
    struct Listing {
        let ids: [String]
        /// Each item's place in the list, from 0.
        let places: [String: Int]
        let sizes: [String: Int64]
        /// Sections in first-seen order of their note (the uninstaller lists
        /// the app, then Application Support, Caches, Preferences …).
        let sections: [(title: String, items: [CleanupCandidate])]

        init(_ candidates: [CleanupCandidate], inSections: Bool) {
            ids = candidates.map(\.id)
            places = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            sizes = Dictionary(zip(ids, candidates.map(\.size)), uniquingKeysWith: { first, _ in first })
            var order: [String] = []
            var grouped: [String: [CleanupCandidate]] = [:]
            for item in inSections ? candidates : [] {
                if grouped[item.note] == nil { order.append(item.note) }
                grouped[item.note, default: []].append(item)
            }
            sections = order.map { ($0, grouped[$0] ?? []) }
        }

        func size(of selected: Set<String>) -> Int64 { selected.reduce(0) { $0 + (sizes[$1] ?? 0) } }

        /// VoiceOver: "3 of 12".
        func position(of id: String) -> String { places[id].map { "\($0 + 1) of \(ids.count)" } ?? "" }
    }

    init(review: CleanupReview, onTrash: @escaping (CleanupReview) -> Void, onCancel: @escaping () -> Void,
         onIgnore: ((CleanupCandidate) -> Void)? = nil) {
        self.review = review
        self.onTrash = onTrash
        self.onCancel = onCancel
        self.onIgnore = onIgnore
        listing = Listing(review.candidates, inSections: review.groupsByNote)
        _selected = State(initialValue: review.selected)
    }

    @ViewBuilder
    private func row(_ item: CleanupCandidate) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if review.allowsTrash {
                Toggle(item.url.lastPathComponent, isOn: Binding(get: { selected.contains(item.id) },
                                                                 set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .accessibilityHint(listing.position(of: item.id))
            }
            Image(nsImage: AOMIconCache.file(item.url.path))
                .resizable().frame(width: AOMIcon.row - 4, height: AOMIcon.row - 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.url.lastPathComponent).font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                let second = review.hints[item.id] ?? (review.groupsByNote ? item.url.deletingLastPathComponent().path
                    .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~") : item.note)
                Text(second)
                    .aomText(AOMFont.caption, review.hints[item.id] == nil ? AOMColor.textGuide : AOMColor.warningText)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x2)
            Text(SystemStatus.size(item.size)).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
            AOMIconButton("magnifyingglass", label: "Show \(item.url.lastPathComponent) in Finder") {
                AOMFileOpening.show([item.url])
            }
        }
        .help(item.url.path)
        .contextMenu {
            Button("Show in Finder") { AOMFileOpening.show([item.url]) }
            Button("Copy Path") {
                AOMPlainText.write(item.url.path)
            }
            if review.allowsIgnore, let onIgnore {
                Divider()
                Button("Don't Show Again") {
                    selected.remove(item.id)
                    onIgnore(item)
                }
                .help("Leave \(item.url.lastPathComponent) out of this and later scans. Nothing on disk changes.")
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x2) {
                    Text(review.title).font(AOMFont.title).lineLimit(1)
                    AOMInfoButton(review.detail, topic: review.title)
                }
                if review.allowsTrash {
                    Text(SystemToolUndoNote.trashRecovery)
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.hiddenByIgnoreList > 0 {
                    Label("\(review.hiddenByIgnoreList) item\(review.hiddenByIgnoreList == 1 ? "" : "s") you chose not to see again \(review.hiddenByIgnoreList == 1 ? "isn't" : "aren't") listed",
                          systemImage: "eye.slash")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                if let note = review.skippedNote {
                    Label(note, systemImage: "lock")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .help(review.skipped.prefix(12).joined(separator: ", ") + (review.skipped.count > 12 ? ", …" : ""))
                }
            }
            List(selection: $cursor) {
                if review.groupsByNote {
                    ForEach(listing.sections, id: \.title) { section in
                        Section(section.title) {
                            ForEach(section.items) { row($0) }
                        }
                    }
                } else {
                    ForEach(review.candidates) { row($0) }
                }
            }
            .aomListWell(alternatesRows: !review.groupsByNote)
            .focusEffectDisabled()
            .frame(minHeight: 240)
            // 8.11 (UX-12): ↑↓ move, Space checks the row, ⌘↩ runs; Return
            // alone neither checks nor runs.
            .onKeyPress(.space) {
                guard review.allowsTrash, let cursor else { return .ignored }
                selected = Self.toggling(cursor, in: selected)
                return .handled
            }
            HStack(spacing: AOMSpace.x2) {
                if review.allowsTrash {
                    Button("Select All") { selected = Set(listing.ids) }
                    Button("Select None") { selected = [] }
                    Text("\(selected.count) of \(review.candidates.count) · \(SystemStatus.size(listing.size(of: selected)))")
                        .font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                        .contentTransition(.numericText())
                    Spacer()
                    if review.safeDefault {
                        Button("Move \(selected.count) to Trash", role: .destructive) { trash() }
                            .disabled(selected.isEmpty)
                        Button("Cancel", role: .cancel, action: onCancel)
                            .keyboardShortcut(.defaultAction).aomPrimaryButton()
                    } else {
                        Button("Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                        Button("Move \(selected.count) to Trash") { trash() }
                            .keyboardShortcut(Self.runShortcut).aomPrimaryButton()
                            .disabled(!Self.canRun(selected: selected, listed: listing.ids))
                            .help("Move the checked items to the Trash (⌘↩)")
                    }
                } else {
                    Text("\(review.candidates.count) item\(review.candidates.count == 1 ? "" : "s")").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                    Spacer()
                    Button("Done", action: onCancel).keyboardShortcut(.defaultAction).aomPrimaryButton()
                }
            }
            .controlSize(.regular)
        }
        .onExitCommand(perform: onCancel)
    }

    private func trash() {
        var chosen = review
        // Only rows still listed run, whatever was checked before.
        chosen.selected = selected.intersection(listing.ids)
        onTrash(chosen)
    }

    /// 8.11 (UX-12): ⌘↩ runs a checklist; Return alone never does.
    static let runShortcut = SwiftUI.KeyboardShortcut(.return, modifiers: .command)

    static func toggling(_ id: String, in selected: Set<String>) -> Set<String> {
        var next = selected
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        return next
    }

    /// Runs only with at least one checked row that is still listed.
    static func canRun(selected: Set<String>, listed: [String]) -> Bool {
        !selected.isDisjoint(with: listed)
    }
}

/// Processes in a sheet, each with Quit (asks first); Activity adds the
/// CPU/Memory sort.
struct ProcessReviewSheet: View {
    let review: ProcessReview
    let onQuit: (ProcessReview.Row) -> Void
    let onSort: (ProcessTools.Order) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                Text(review.title).font(AOMFont.title)
                Spacer()
                if let sort = review.sort {
                    AOMSegmented("Sort", selection: Binding(get: { sort }, set: onSort), fills: true) {
                        Text("CPU").tag(ProcessTools.Order.cpu)
                        Text("Memory").tag(ProcessTools.Order.memory)
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
            }
            List(review.rows) { row in
                HStack(spacing: AOMSpace.x2) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.command).font(AOMFont.headline).lineLimit(1)
                        Text(row.detail).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: AOMSpace.x2)
                    Button("Quit…") { onQuit(row) }
                }
                .help(row.detail)
            }
            .aomListWell(alternatesRows: true)
            .focusEffectDisabled()
            .frame(minHeight: 160)
            HStack {
                AOMFootnote("Quit sends SIGTERM; other users' processes stay", detail: "Quit asks the process to stop (SIGTERM). Processes of other users can't be stopped from here.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button("Done", action: onClose).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .controlSize(.regular)
        }
        .padding(AOMSpace.x4)
        .frame(width: 560, height: 380)
    }
}
