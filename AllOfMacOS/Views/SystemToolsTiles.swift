import AOMCore
import SwiftUI

// MARK: - Tile button style

/// The press and hover fills shared by every tile on the page (HIG Buttons:
/// custom buttons need a press state). Tiles are opaque surfaces on the
/// canvas, one level deep, never inside another card.
struct SystemTileButtonStyle: ButtonStyle {
    var radius: CGFloat = AOMRadius.well

    func makeBody(configuration: Configuration) -> some View {
        SystemTileButtonBody(configuration: configuration, radius: radius)
    }
}

/// A frosted tile without an edge (Control Center modules); hover and press
/// shift the fill. The hover state lives in a view, where `@State` works.
private struct SystemTileButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let radius: CGFloat
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        configuration.label
            .background(configuration.isPressed ? AOMColor.surfacePressed : hovering ? AOMColor.surfaceHover : AOMColor.surface, in: shape)
            .contentShape(shape)
            .aomPressDip(configuration.isPressed)
            .onHover { hovering = $0 }
            .aomAnimation(.quick, value: hovering)
    }
}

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
                .foregroundStyle(selected ? AOMColor.accent : AOMColor.textGuide)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(selected ? "Remove from Favorites" : "Add to Favorites")
        .accessibilityLabel(selected ? "Remove \(title) from Favorites" : "Add \(title) to Favorites")
    }
}

/// 7.46 (Paste's and CleanShot's objects): a tool as a tile of its own — a
/// monochrome glyph, the name, its live reading in words, and one action at
/// the foot ("Run", "Open…", "Choose…"). Favourites show a star at the top.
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
        case .sheet: return "Open…"
        case .toggle: return "Toggle"
        case .command: return "Run"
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

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x3) {
                AOMIconTile(info.symbol, tint: info.group.tint, size: AOMIcon.launcherTile)
                Text(info.title)
                    .aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                SystemToolFavoriteButton(title: info.title, selected: isFavorite, action: toggleFavorite)
            }
            HStack(spacing: AOMSpace.x2) {
                if let reading {
                    Text(reading)
                        .aomText(AOMFont.callout, state?.tone == .success && !isRunning ? AOMColor.successText : AOMColor.textGuide)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(reading)
                }
                Spacer(minLength: 0)
                if isRunning {
                    ProgressView().controlSize(.small).accessibilityLabel("Working on \(info.title)")
                } else {
                    Button(actionTitle, action: run)
                        .fixedSize()
                        .help(info.help)
                        .accessibilityLabel("\(actionTitle) \(info.title)")
                        .accessibilityHint(info.help)
                }
            }
            .frame(minHeight: AOMSize.rowStandard)
        }
        .padding(AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .aomObjectCard()
        .aomDropTarget(dropTargeted, radius: AOMRadius.card)
        .modifier(SystemToolDropModifier(dropApp: dropApp, targeted: $dropTargeted))
        .contextMenu {
            Button(actionTitle) { run() }.disabled(isRunning)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", action: toggleFavorite)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: isFavorite ? "Remove from Favorites" : "Add to Favorites", toggleFavorite)
    }
}

/// A compact switch tile (Control Center's): the round glyph fills with its
/// colour while the setting is on, and the live value sits beside the name.
struct SystemToggleTile: View {
    let info: SystemToolInfo
    let state: SystemToolState?
    let isRunning: Bool
    let isFavorite: Bool
    let run: () -> Void
    let toggleFavorite: () -> Void

    static let height: CGFloat = 64
    private static let glyph: CGFloat = 36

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

    var body: some View {
        HStack(spacing: 0) {
            primaryAction
            SystemToolFavoriteButton(title: info.title, selected: isFavorite, action: toggleFavorite)
                .padding(.trailing, AOMSpace.x1)
        }
        .aomCardBackground(radius: AOMRadius.card)
        .accessibilityElement(children: .contain)
    }

    private var primaryAction: some View {
        Button(action: run) {
            HStack(spacing: AOMSpace.x3) {
                ZStack {
                    // On is the accent here as on every switch.
                    Circle().fill(isOn && !isRunning ? AOMColor.accent : AOMColor.sunken)
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: info.symbol)
                            .font(AOMFont.headline)
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(isOn ? AOMColor.onAccent(AOMColor.accent) : AOMColor.textSecondary)
                    }
                }
                .frame(width: Self.glyph, height: Self.glyph)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(info.title)
                        .aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                        .lineLimit(2)
                    Text(stateLine)
                        .aomText(AOMFont.callout, isOn && !isRunning ? AOMColor.successText : AOMColor.textGuide)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .help(stateLine)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.leading, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
        }
        .buttonStyle(SystemTileButtonStyle(radius: AOMRadius.card))
        .disabled(isRunning)
        .help(info.help)
        .contextMenu {
            Button("Run") { run() }.disabled(isRunning)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", action: toggleFavorite)
        }
        .accessibilityLabel(info.title)
        .accessibilityValue(stateLine)
        .accessibilityHint(info.help)
        .accessibilityAddTraits(.aomIf(Self.exposesToggle(info.id, state: state), .isToggle))
        .accessibilityAction(named: isFavorite ? "Remove from Favorites" : "Add to Favorites", toggleFavorite)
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

/// The live strip on top of the page, one line of figures (Activity Monitor's
/// toolbar and Battery settings): model and macOS, battery percentage and
/// health, startup disk free space, memory pressure, network and uptime.
/// Battery, disk and network open their detail sheet.
struct SystemStatusStrip: View {
    @ObservedObject var monitor: SystemStatusMonitor
    let openBattery: () -> Void
    let openFreeUpSpace: () -> Void
    let openNetworkInfo: () -> Void

    private struct Figure: Identifiable {
        let id: String
        let title: String
        let value: String
        let symbol: String
        var action: (() -> Void)?
    }

    private var figures: [Figure] {
        var figures: [Figure] = []
        let os = SystemInfo.versionText(ProcessInfo.processInfo.operatingSystemVersion)
        figures.append(Figure(id: "mac", title: "This Mac", value: "macOS \(os)", symbol: "laptopcomputer"))
        if let battery = monitor.battery {
            let health = battery.healthPercent.map { ", \($0)% health" } ?? ""
            figures.append(Figure(id: "battery", title: "Battery", value: "\(battery.percent)%\(health)", symbol: "battery.75percent",
                                  action: openBattery))
        }
        if let disk = monitor.disk {
            figures.append(Figure(id: "disk", title: "Startup Disk", value: "\(SystemStatus.size(disk.available)) free",
                                  symbol: "internaldrive", action: openFreeUpSpace))
        }
        if let memory = monitor.memory {
            figures.append(Figure(id: "memory", title: "Memory", value: memory.pressure, symbol: "memorychip"))
        }
        figures.append(Figure(id: "network", title: "Network", value: networkText, symbol: "network", action: openNetworkInfo))
        figures.append(Figure(id: "uptime", title: "Uptime", value: SystemStatus.uptimeText(monitor.uptime), symbol: "clock"))
        return figures
    }

    private var networkText: String {
        if VPNModel.shared.lastServices?.contains(where: { $0.state == .connected }) == true { return "VPN" }
        guard let address = monitor.address else { return "Offline" }
        // 7.36: the interface's kind from SystemConfiguration ("Ethernet" on a
        // Mac mini's en0), not "Wi-Fi" for whatever en0 is.
        return SystemStatus.networkLabel(ssid: monitor.wifiSSID, kind: monitor.networkKind, interface: address.interface)
    }

    /// One row of equal figures across the page when it fits (no ragged
    /// gap at the end, no truncated values); a wrapping grid otherwise.
    var body: some View {
        let figures = figures
        // 7.46: one soft group, its figures divided by hairlines; no card per figure.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(figures.enumerated()), id: \.element.id) { index, figure in
                    if index > 0 { AOMDivider(axis: .vertical) }
                    cell(figure).frame(minWidth: 132, maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: AOMSpace.x1)], alignment: .leading,
                      spacing: AOMSpace.x1) {
                ForEach(figures) { figure in cell(figure) }
            }
        }
        .padding(AOMSpace.x1)
        .background {
            RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.group)
        }
    }

    @ViewBuilder
    private func cell(_ figure: Figure) -> some View {
        let content = HStack(spacing: AOMSpace.x2) {
            Image(systemName: figure.symbol)
                .foregroundStyle(AOMColor.textSecondary)
                .frame(width: AOMIcon.row)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: AOMSpace.x1) {
                    Text(figure.title).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                    if figure.action != nil {
                        Image(systemName: "chevron.right")
                            .font(AOMFont.caption.weight(.medium))
                            .foregroundStyle(AOMColor.textGuide)
                            .accessibilityHidden(true)
                    }
                }
                Text(figure.value).font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.text)
                    .lineLimit(1).truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowDetail)
        if let action = figure.action {
            Button(action: action) { content }
                .buttonStyle(SystemTileButtonStyle())
                .help("\(figure.title): \(figure.value). Show details.")
                .accessibilityLabel("\(figure.title), \(figure.value)")
                .accessibilityHint("Show details")
        } else {
            content
                .help("\(figure.title): \(figure.value)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(figure.title), \(figure.value)")
        }
    }
}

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
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
        .help(item.url.path)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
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
                    Text("\(review.candidates.count) items").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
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
