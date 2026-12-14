import AOMCore
import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Favorites

/// One favorite folder: the Finder icon, name and ~ path, its ⌘⌥ shortcut,
/// Remove. Finder folders dropped on the row are added before it; Move Up and
/// Move Down reorder (context menu and VoiceOver actions).
struct FilesFavoriteRow: View {
    /// 7.42 (U-07): the selection greys out while the window is in the background.
    @Environment(\.controlActiveState) private var activeState
    private var windowActive: Bool { activeState == .key || activeState == .active }
    let path: String
    /// The folder's name and whether it exists, read by the page.
    let info: FilesPathInfo
    let index: Int
    let count: Int
    let shortcut: String?
    let selected: Bool
    let select: () -> Void
    /// Moves this favorite so it ends up before the item at the index given.
    let move: (Int) -> Void
    let insert: ([URL]) -> Bool
    let remove: () -> Void
    /// 7.36 (Codex review, Files): a missing favorite is found again — the
    /// person points at where the folder is now; its place and shortcut stay.
    var relink: (() -> Void)? = nil
    @State private var targeted = false

    private var name: String { info.name }
    private var exists: Bool { info.exists }

    // 7.38: built in typed steps, as FilesRecentRow (1.3–1.9 s as one chain).
    var body: some View {
        interactiveRow
            .accessibilityElement(children: .contain)
            .accessibilityValue(accessibilityDetail)
            .accessibilityAction(named: "Move Up") { if index > 0 { move(index - 1) } }
            .accessibilityAction(named: "Move Down") { if index < count - 1 { move(index + 1) } }
            .accessibilityAction(named: "Remove", remove)
    }

    /// "Missing" and the shortcut, for VoiceOver.
    private var accessibilityDetail: String {
        let parts: [String?] = [exists ? nil : "Missing", shortcut.map { "Shortcut \($0)" }]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    /// The row with its divider, drop target and menu.
    private var interactiveRow: some View {
        rowContent
            .overlay(alignment: .top) { if index > 0 { AOMRowDivider(inset: AOMSpace.rowSymbolInset + AOMSpace.x1) } }
            .contentShape(Rectangle())
            .aomDropTarget(targeted, radius: AOMRadius.well)
            .dropDestination(for: URL.self) { urls, _ in insert(urls) } isTargeted: { targeted = $0 }
            .contextMenu { menu }
    }

    @ViewBuilder private var menu: some View {
        Button("Show in Finder") { FilesFileActions.reveal([URL(fileURLWithPath: path)]) }
            .disabled(!exists || FilesPageSamples.enabled)
        Button("Copy Path") { FilesFileActions.copyPaths([URL(fileURLWithPath: path)]) }
        Divider()
        Button("Move Up") { move(index - 1) }.disabled(index == 0)
        Button("Move Down") { move(index + 1) }.disabled(index >= count - 1)
        Divider()
        Button("Remove", role: .destructive, action: remove)
    }

    /// The folder button, missing state, shortcut and Remove.
    private var rowContent: some View {
        HStack(spacing: AOMSpace.x2) {
            Button(action: select) {
                HStack(spacing: AOMSpace.x2) {
                    Group {
                        if exists {
                            // Use the folder's own Finder artwork, including special folders.
                            let icon = FilesPageSamples.enabled
                                ? NSWorkspace.shared.icon(for: .folder) : FilesIcons.icon(path)
                            Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
                        } else {
                            Image(systemName: "questionmark.folder").font(AOMFont.title)
                                .foregroundStyle(selected ? AOMColor.selectionInk(active: windowActive) : AOMColor.warningText)
                        }
                    }
                    .frame(width: AOMSize.rowStandard, height: AOMSize.rowStandard)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                        Text(info.abbreviated).font(AOMFont.callout).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(selected ? AOMColor.selectionInkSecondary(active: windowActive) : AOMColor.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(AOMSpace.x1)
                .foregroundStyle(selected ? AOMColor.selectionInk(active: windowActive) : AOMColor.text)
                .background(selected ? AOMColor.selectionFill(active: windowActive) : .clear, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(path)
            .accessibilityAddTraits(.aomSelected(selected))
            if !exists {
                AOMStatusPill("Missing", tone: .warning)
                if let relink {
                    Button("Relink…", action: relink)
                        .controlSize(.small)
                        .help("Choose where this folder is now; it keeps its place and shortcut")
                }
            }
            if let shortcut, exists {
                AOMKeycap(text: shortcut)
                    .accessibilityHidden(true)
            }
            if exists {
                AOMIconButton("arrow.up.forward.square", label: "Open \(name) in Finder") {
                    guard !FilesPageSamples.enabled, let folder = FilesPath.jumpFolder(for: path),
                          folder.path == FilesPath.key(path) else { return }
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
                }
                .disabled(FilesPageSamples.enabled)
            }
            AOMIconButton("minus.circle", label: "Remove \(name) from favorites", action: remove)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
    }
}

// MARK: - Drop Shelf

/// The Drop Shelf's settings and what is on it now.
struct FilesShelfSection: View {
    @ObservedObject var settings: FilesSettings
    @ObservedObject var shelf: FilesShelfStore
    let toast: AOMToastModel
    let openShortcutSettings: () -> Void
    let quickLook: ([URL], Int) -> Void
    @State private var targeted = false
    @ObservedObject private var shortcuts = CaptureShortcuts.shared
    /// 7.41 (UI/UX review F1): how the shelf opens folds under one row.
    @AppStorage("AOMFilesShelfOpeningShown") private var openingShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            itemsCard
            if openingShown { settingsCard }
        }
    }

    private var settingsCard: some View {
        AOMSection("How the Shelf Opens", detail: openingSummary) { openingRows }
    }

    private var openingSummary: String {
        Self.openingSummary(shake: settings.shakeOpensShelf, shift: settings.shiftOpensShelf,
                            edge: settings.edgeOpensShelf, shortcut: shortcuts.shortcut(for: .showDropShelf)?.displayString)
    }

    /// "Shake, ⇧ while dragging, screen edge, ⌥⌘D": the ways that are on, in the rows' order.
    static func openingSummary(shake: Bool, shift: Bool, edge: Bool, shortcut: String?) -> String {
        var ways: [String] = []
        if shake { ways.append("Shake") }
        if shift { ways.append("⇧ while dragging") }
        if edge { ways.append("screen edge") }
        if let shortcut, !shortcut.isEmpty { ways.append(shortcut) }
        guard !ways.isEmpty else { return "Only from Show Drop Shelf" }
        return ways.joined(separator: ", ")
    }

    @ViewBuilder
    private var openingRows: some View {
        AOMToggleRow("Shake while dragging opens the shelf", detail: "Shake the pointer left and right during a file drag",
                     symbol: "hand.draw", isOn: $settings.shakeOpensShelf)
        AOMSettingRow("Shake sensitivity", detail: sensitivityDetail, indent: true) {
            Picker("Shake sensitivity", selection: $settings.sensitivity) {
                ForEach(FilesShakeSensitivity.allCases) { Text($0.title).tag($0) }
            }
            .aomSegmented()
            .frame(width: 210)
        }
        .disabled(!settings.shakeOpensShelf)
        AOMToggleRow("Shift while dragging opens it too", detail: "Press ⇧ during a file drag instead of shaking",
                     indent: true, isOn: $settings.shiftOpensShelf)
        AOMToggleRow("Dragging to a screen edge opens it", detail: "Push a dragged file against the left or right edge of the screen",
                     symbol: "rectangle.righthalf.inset.filled.arrow.right", isOn: $settings.edgeOpensShelf)
        AOMToggleRow("Hide after dragging files out", detail: "Once another app takes them; never while the shelf is still working",
                     symbol: "eye.slash", isOn: $settings.hideShelfAfterDragOut)
        AOMSettingRow("Keyboard shortcut", detail: shortcutDetail, symbol: "command") {
            Button("Change…", action: openShortcutSettings)
        }
    }

    private var sensitivityDetail: String {
        switch settings.sensitivity {
        case .low: return "Four wide shakes"
        case .medium: return "Three quick shakes"
        case .high: return "Three small shakes"
        }
    }

    private var shortcutDetail: String {
        if let shortcut = shortcuts.shortcut(for: .showDropShelf) { return "\(shortcut.displayString) shows the shelf anywhere" }
        return "None yet; Settings › Shortcuts › Productivity"
    }

    private var itemsCard: some View {
        let shelves = shelf.shelves
        let items = shelf.items
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle(shelves.count > 1 ? "Drop Shelf" : "On the Shelf",
                            detail: items.isEmpty ? nil : items.count.formatted(),
                            help: "Drop files here, switch apps or desktops, then drag them out. Adding a file leaves the original in place.") {
                if shelves.count > 1 {
                    Picker("Shelf", selection: Binding(get: { shelf.activeID }, set: { id in
                        guard !PresetManager.isUIPreview, shelf.shelf(id) != nil else { return }
                        FilesShelfPanelController.shared.switchTo(id)
                    })) {
                        ForEach(shelves) { list in Text(list.name).tag(list.id) }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                    .help(shelf.activeShelf.name)
                }
                if !items.isEmpty {
                    Button("Add Files…", action: chooseFiles)
                        .controlSize(.small)
                }
                Menu {
                    Toggle("How the Shelf Opens", isOn: $openingShown)
                    if !items.isEmpty {
                        Divider()
                        Button("Clear Shelf", role: .destructive) { remove(items) }
                    }
                } label: {
                    Image(systemName: openingShown ? "gearshape.fill" : "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Shelf options")
                .help("How the shelf opens: \(openingSummary)")
            }
            if items.isEmpty {
                FilesShelfDropZone(targeted: targeted,
                                   hint: Self.emptyMessage(shake: settings.shakeOpensShelf,
                                                           shift: settings.shiftOpensShelf,
                                                           edge: settings.edgeOpensShelf),
                                   actionTitle: "Add Files…", action: chooseFiles)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: AOMSpace.x3) {
                        ForEach(items) { item in
                            FilesShelfItemRow(item: item, quickLook: {
                                let urls = shelf.items.filter(\.exists).map(\.url)
                                guard let selected = urls.firstIndex(of: item.url) else {
                                    toast.show("File unavailable. Choose it again.", tone: .danger)
                                    return
                                }
                                quickLook(urls, selected)
                            }, remove: { remove([item]) })
                        }
                    }
                    .padding(.horizontal, AOMSpace.x1)
                    .padding(.vertical, AOMSpace.x2)
                }
                .frame(height: FilesShelfItemRow.height + AOMSpace.x4)
                .id(shelf.activeID)
                .accessibilityLabel("Files on the shelf")
            }
        }
        .aomDropTarget(targeted)
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !PresetManager.isUIPreview, !files.isEmpty else { return false }
            shelf.add(files)
            toast.show(files.count == 1 ? "Added “\(files[0].lastPathComponent)” to the shelf" : "Added \(files.count) items to the shelf")
            return true
        } isTargeted: { targeted = $0 }
    }

    /// What an empty shelf says: dropping here always works; a drag gesture
    /// is named only when it is on in How the Shelf Opens.
    static func emptyMessage(shake: Bool, shift: Bool, edge: Bool) -> String {
        var ways: [String] = []
        if shake { ways.append("shake while dragging") }
        if shift { ways.append("press ⇧ while dragging") }
        if edge { ways.append("drag to a screen edge") }
        guard !ways.isEmpty else { return "Empty. Drop files here, or choose Add Files…" }
        let last = ways.removeLast()
        let joined = ways.isEmpty ? last : ways.joined(separator: ", ") + (ways.count > 1 ? ", or " : " or ") + last
        return "Empty. Drop files here, or \(joined) to open the shelf."
    }

    private func chooseFiles() {
        guard !PresetManager.isUIPreview else { return }
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = true
        open.allowsMultipleSelection = true
        open.prompt = "Add to Shelf"
        let destination = shelf.activeID
        open.begin { response in
            guard response == .OK, !open.urls.isEmpty else { return }
            let files = open.urls
            MainActor.assumeIsolated {
                guard shelf.activeID == destination else {
                    toast.show("Shelf changed. Choose the files again.", tone: .neutral)
                    return
                }
                shelf.add(files)
                toast.show(files.count == 1 ? "Added “\(files[0].lastPathComponent)” to the shelf" : "Added \(files.count) items to the shelf")
            }
        }
    }

    /// Off the shelf only; the files stay. The shelf's own received files go
    /// to the Trash through the shelf controller.
    private func remove(_ items: [FilesShelfItem]) {
        let controller = FilesShelfPanelController.shared
        let ids = Set(items.map(\.id))
        guard !PresetManager.isUIPreview, ids.isSubset(of: Set(shelf.items.map(\.id))) else { return }
        controller.remove(ids)
        let removedAll = shelf.items.isEmpty
        toast.show(removedAll && items.count > 1 ? "Cleared the shelf" : "Removed \(FilesShelfPanelController.count(items.count)) from the shelf",
                   action: { controller.model.undo?() })
    }
}

/// The empty shelf has the same footprint and drop target as a row of files.
private struct FilesShelfDropZone: View {
    let targeted: Bool
    let hint: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous)
        HStack(spacing: AOMSpace.x4) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                .font(AOMFont.hero)
                .imageScale(.large)
                .foregroundStyle(targeted ? AOMColor.accent : AOMColor.textGuide)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text("Drop Files Here")
                    .font(AOMFont.section)
                Text("Drag them out when you’re ready. Originals stay in place.")
                    .font(AOMFont.callout)
                    .foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(actionTitle, action: action)
                .controlSize(.regular)
                .fixedSize()
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, minHeight: FilesShelfItemRow.height)
        .background(targeted ? AOMColor.groupHover : AOMColor.group, in: shape)
        .overlay(shape.strokeBorder(AOMColor.strongLine, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        .contentShape(shape)
        .help(hint)
        .accessibilityElement(children: .contain)
        .accessibilityHint(hint)
    }
}

/// A draggable file on the shelf, with its Finder thumbnail or Quick Look preview.
struct FilesShelfItemRow: View {
    let item: FilesShelfItem
    let quickLook: () -> Void
    let remove: () -> Void
    static let height: CGFloat = 112

    var body: some View {
        let exists = item.exists
        let name = item.name
        let detail = exists ? FilesShelfView.detail(item) : "Not found"
        VStack(spacing: AOMSpace.x1) {
            FilesThumbnail(url: item.url, size: AOMFeatureSize.fileIconLarge)
                .opacity(exists ? 1 : 0.4)
            Text(name).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                .lineLimit(1).truncationMode(.middle)
            Text(detail)
                .font(AOMFont.caption)
                .foregroundStyle(exists ? AOMColor.textGuide : AOMColor.warningText)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(width: 146, height: Self.height)
        .overlay(alignment: .topTrailing) {
            AOMIconButton("minus.circle", label: "Remove \(name) from the shelf", action: remove)
                .padding(AOMSpace.x1)
        }
        .overlay(alignment: .topLeading) {
            if exists {
                AOMIconButton("eye", label: "Quick Look", action: quickLook)
                    .padding(AOMSpace.x1)
            }
        }
        .aomObjectCard(selected: false, dimSelection: false, radius: AOMRadius.object)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.object, style: .continuous))
        .background { if exists { FilesFileDragSource(urls: { [item.url] }) } }
        .onTapGesture {
            if exists, NSApp.currentEvent?.clickCount == 2 { openIfAvailable() }
        }
        .help(item.path)
        .contextMenu { shelfActions(exists: exists) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(detail)
        .accessibilityActions { shelfActions(exists: exists) }
    }

    /// The file may have disappeared since the row was drawn. Quick Look
    /// revalidates against the current shelf in its selection handler too.
    private func openIfAvailable() {
        guard item.exists else { return }
        FilesFileActions.open([item.url])
    }

    /// Both the menu and VoiceOver use the row's availability snapshot.
    @ViewBuilder private func shelfActions(exists: Bool) -> some View {
        if exists {
            Button("Open", action: openIfAvailable)
            Button("Quick Look", action: quickLook)
            Button("Show in Finder") { if item.exists { FilesFileActions.reveal([item.url]) } }
        }
        Button("Copy Path") { FilesFileActions.copyPaths([item.url]) }
        Divider()
        Button("Remove from Shelf", role: .destructive, action: remove)
    }
}

// MARK: - Recent downloads and screenshots

struct FilesRecentSection: View {
    @ObservedObject var recent: FilesRecentModel
    let toast: AOMToastModel
    let quickLook: ([URL], Int) -> Void
    let selection: FilesLocationSelection?
    let onSelect: (FilesLocationSelection) -> Void

    private var selectedDownload: URL? {
        if case .download(let url) = selection { return url }
        return nil
    }

    private var selectedScreenshot: URL? {
        if case .screenshot(let url) = selection { return url }
        return nil
    }

    var body: some View {
        FilesAdaptiveColumns(minimumColumnWidth: 316) {
            downloads
            screenshots
        }
    }

    private var downloads: some View {
        AOMSection("Recent Downloads", detail: FilesPath.abbreviated((FilesPageSamples.enabled ? FilesPageSamples.downloadsFolder : recent.downloadsFolder).path),
                   help: "The newest items in Downloads by the date they arrived. Drag one out, press Space for Quick Look, double-click to open.") {
            refreshButton
        } content: {
            FilesRecentList(files: FilesPageSamples.enabled ? FilesPageSamples.downloads : recent.downloads,
                            loaded: FilesPageSamples.enabled || recent.loaded, readable: FilesPageSamples.enabled || recent.downloadsReadable,
                            emptyMessage: "No downloads yet.", emptySymbol: "arrow.down.circle",
                            toast: toast, quickLook: quickLook, refresh: { recent.refresh() },
                            selection: selectedDownload, onSelect: { onSelect(.download($0)) })
        }
    }

    private var screenshots: some View {
        AOMSection("Recent Screenshots", detail: FilesPath.abbreviated((FilesPageSamples.enabled ? FilesPageSamples.screenshotFolder : recent.screenshotFolder).path),
                   help: "Screenshots in the folder the Screenshot app saves to (Options › Save to), or the Desktop. Files are recognised by the screenshot mark macOS gives them.") {
            EmptyView()
        } content: {
            FilesRecentList(files: FilesPageSamples.enabled ? FilesPageSamples.screenshots : recent.screenshots,
                            loaded: FilesPageSamples.enabled || recent.loaded, readable: true,
                            emptyMessage: "No screenshots here yet.", emptySymbol: "camera.viewfinder",
                            toast: toast, quickLook: quickLook, refresh: { recent.refresh() },
                            selection: selectedScreenshot, onSelect: { onSelect(.screenshot($0)) })
        }
    }

    private var refreshButton: some View {
        AOMIconButton("arrow.clockwise", label: "Refresh") { recent.refresh() }
            .disabled(FilesPageSamples.enabled)
    }
}

/// Up to eight recent files with selection: click selects, double-click
/// opens, Space shows Quick Look, ↑ ↓ move, Return opens.
struct FilesRecentList: View {
    let files: [FilesRecentFile]
    let loaded: Bool
    let readable: Bool
    let emptyMessage: String
    let emptySymbol: String
    let toast: AOMToastModel
    let quickLook: ([URL], Int) -> Void
    let refresh: () -> Void
    let selection: URL?
    let onSelect: (URL) -> Void
    @FocusState private var focused: Bool

    private var shown: [FilesRecentFile] { Array(files.prefix(8)) }

    var body: some View {
        VStack(spacing: 0) {
            if !loaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
                    .accessibilityLabel("Loading")
            } else if !readable {
                AOMInlineEmpty(symbol: "lock", message: "macOS doesn't let All of MacOS read this folder.",
                               actionTitle: "Open Settings") { _ = AOMPermission.filesAndFolders.openSettings() }
            } else if files.isEmpty {
                AOMInlineEmpty(symbol: emptySymbol, message: emptyMessage)
            } else {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, file in
                    FilesRecentRow(file: file, selected: selection == file.url, showsDivider: index > 0,
                                   select: { onSelect(file.url); focused = true },
                                   open: { if !FilesPageSamples.enabled { FilesFileActions.open([file.url]) } },
                                   quickLook: { lookAt(file) },
                                   trash: { trash(file) })
                }
            }
        }
        .focusable(loaded && !files.isEmpty)
        .focused($focused)
        .focusEffectDisabled()
        // 7.46: no ring around the list; the selected row carries the selection.
        .onKeyPress(.space) {
            guard let file = selected else { return .ignored }
            lookAt(file)
            return .handled
        }
        .onKeyPress(.return) {
            guard !FilesPageSamples.enabled, let file = selected else { return .ignored }
            FilesFileActions.open([file.url])
            return .handled
        }
        .onKeyPress(.downArrow) { step(1) }
        .onKeyPress(.upArrow) { step(-1) }
    }

    private var selected: FilesRecentFile? { shown.first { $0.url == selection } }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard !shown.isEmpty else { return .ignored }
        let index = shown.firstIndex { $0.url == selection } ?? (delta > 0 ? -1 : shown.count)
        let next = min(max(index + delta, 0), shown.count - 1)
        onSelect(shown[next].url)
        return .handled
    }

    private func lookAt(_ file: FilesRecentFile) {
        guard !FilesPageSamples.enabled else { return }
        let urls = shown.map(\.url)
        guard let selected = urls.firstIndex(of: file.url) else {
            toast.show("File unavailable. Choose it again.", tone: .danger)
            return
        }
        quickLook(urls, selected)
    }

    private func trash(_ file: FilesRecentFile) {
        guard !PresetManager.isUIPreview else { return }
        Task {
            let result = await FilesFileActions.trash([file.url])
            if let failure = result.failures.first {
                toast.show("Couldn't move “\(file.name)” to the Trash because \(failure.reason)", tone: .danger)
            } else {
                let moves = result.trashed
                toast.show("Moved “\(file.name)” to the Trash", actionTitle: "Undo") {
                    Task {
                        let back = await FilesFileActions.moveBack(moves)
                        if let failure = back.failures.first {
                            toast.show("Couldn't put “\(file.name)” back because \(failure.reason)", tone: .danger)
                        }
                        refresh()
                    }
                }
            }
            refresh()
        }
    }
}

/// One recent file: thumbnail, name, when it arrived and its size.
struct FilesRecentRow: View {
    /// 7.42 (U-07): the selection greys out while the window is in the background.
    @Environment(\.controlActiveState) private var activeState
    private var windowActive: Bool { activeState == .key || activeState == .active }
    let file: FilesRecentFile
    let selected: Bool
    let showsDivider: Bool
    let select: () -> Void
    let open: () -> Void
    let quickLook: () -> Void
    let trash: () -> Void

    /// 7.36 (spec §11): where it is, then when — two files of one name in
    /// different folders read apart.
    private var detail: String {
        let place = Self.location(file.url)
        let when = AOMRelativeTime.string(file.added)
        guard let size = file.size else { return file.isFolder ? "\(place) · \(when) · Folder" : "\(place) · \(when)" }
        return "\(place) · \(when) · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
    }

    /// Pure: the folder a file is in, home as ~.
    static func location(_ url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    // 7.38: built in three typed steps (the content, its interaction, its
    // accessibility). One chain took 3–6 s to type-check on every clean build.
    var body: some View {
        interactiveRow
            .accessibilityElement(children: .combine)
            .accessibilityLabel(file.name)
            .accessibilityValue(detail)
            .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
            .accessibilityAction(.default, select)
            .accessibilityAction(named: "Open", open)
            .accessibilityAction(named: "Quick Look", quickLook)
            .accessibilityAction(named: "Show in Finder") { FilesFileActions.reveal([file.url]) }
            .accessibilityAction(named: "Move to Trash", trash)
    }

    /// The row with its selection, divider, hover, drag source, clicks and menu.
    private var interactiveRow: some View {
        rowContent
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(AOMColor.selectionFill(active: windowActive))
                        .padding(.horizontal, AOMSpace.x1)
                }
            }
            .overlay(alignment: .top) { if showsDivider && !selected { AOMRowDivider(inset: AOMSpace.rowSymbolInset + AOMSpace.x2) } }
            .aomHoverHighlight(radius: AOMRadius.well, enabled: !selected)
            .contentShape(Rectangle())
            .background { FilesFileDragSource(urls: { [file.url] }) }
            .onTapGesture {
                if NSApp.currentEvent?.clickCount == 2 { open() } else { select() }
            }
            .help(file.url.path)
            .contextMenu { menu }
    }

    /// Thumbnail, name and detail.
    private var rowContent: some View {
        HStack(spacing: AOMSpace.x2) {
            if FilesPageSamples.enabled {
                Image(systemName: file.url.pathExtension == "png" ? "photo" : "doc.text")
                    .foregroundStyle(selected ? AOMColor.selectionInk(active: windowActive) : AOMColor.textSecondary)
                    .frame(width: AOMIcon.row + AOMSpace.x2)
                    .accessibilityHidden(true)
            } else {
                FilesThumbnail(url: file.url, size: AOMIcon.row + AOMSpace.x2)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name)
                    .font(AOMFont.body)
                    .foregroundStyle(selected ? AOMColor.selectionInk(active: windowActive) : AOMColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(AOMFont.callout)
                    .foregroundStyle(selected ? AOMColor.selectionInkSecondary(active: windowActive) : AOMColor.textSecondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
    }

    @ViewBuilder private var menu: some View {
        Button("Open", action: open)
        Button("Quick Look", action: quickLook)
        Button("Show in Finder") { FilesFileActions.reveal([file.url]) }
        Button("Copy") { FilesFileActions.copyFiles([file.url]) }
        Button("Copy Path") { FilesFileActions.copyPaths([file.url]) }
        Divider()
        Button("Move to Trash", role: .destructive, action: trash)
    }
}

/// A Quick Look thumbnail for images and documents, the Finder icon until it
/// arrives (and for files without one).
struct FilesThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: FilesIcons.icon(url.path)).resizable().interpolation(.high)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: image == nil ? 0 : AOMRadius.keycap, style: .continuous))
        .accessibilityHidden(true)
        .task(id: url) { image = await FilesThumbnails.thumbnail(for: url, size: size, scale: scale) }
    }
}

@MainActor
enum FilesThumbnails {
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "tif", "webp", "pdf", "mov", "mp4"]

    static func thumbnail(for url: URL, size: CGFloat, scale: CGFloat) async -> NSImage? {
        guard imageTypes.contains(url.pathExtension.lowercased()) else { return nil }
        // 7.60 (line audit W15): the file's revision and the display scale are
        // part of the key, so a file saved again under its name shows its new pixels.
        let revision = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = "\(url.path)#\(Int(size))@\(scale)#\(revision?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)-\(revision?.fileSize ?? 0)"
        if let cached = AOMIconCache.thumbnail(forKey: key) { return cached }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: max(1, scale), representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        let image = representation.nsImage
        AOMIconCache.setThumbnail(image, forKey: key)
        return image
    }
}

/// 7.3 (Codex 7.2.3 report, recommended feature 1): this session's file
/// actions — shelf moves and copies, received files, renames and
/// conversions — with what failed and why, and Undo while it still applies.
struct FilesActivitySection: View {
    @ObservedObject var log: FilesActivityLog

    var body: some View {
        if !log.entries.isEmpty {
            AOMSection("Recent File Activity", detail: "This session",
                       help: "What the Drop Shelf, Batch Rename and the converters did since All of MacOS opened. Undo puts back only the files that are still the ones it changed.") {
                ForEach(log.entries.prefix(8)) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                        Image(systemName: entry.failures.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle(entry.failures.isEmpty ? AOMColor.successText : AOMColor.warningText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).font(AOMFont.body).lineLimit(2)
                            Text("\(entry.tool) · \(AOMRelativeTime.string(entry.date)) · \(entry.summary)")
                                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            ForEach(Array(entry.failures.prefix(3).enumerated()), id: \.offset) { _, failure in
                                Text("\(failure.url.lastPathComponent): \(failure.reason)")
                                    .font(AOMFont.caption).foregroundStyle(AOMColor.dangerText)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        Spacer(minLength: AOMSpace.x2)
                        if entry.undo != nil { Button("Undo") { log.run(entry.id, retry: false) } }
                        if entry.retry != nil { Button("Retry Failed") { log.run(entry.id, retry: true) } }
                        if let file = (entry.failures.map(\.url) + entry.files).first {
                            Button { NSWorkspace.shared.activateFileViewerSelecting(entry.failures.isEmpty ? entry.files : entry.failures.map(\.url)) } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(.borderless)
                            .help("Show in Finder (\((file.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath))")
                            .accessibilityLabel("Show in Finder")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(entry.failures.isEmpty ? "\(entry.title), \(entry.tool)"
                                        : "\(entry.title), \(entry.files.count) done, \(entry.failures.count) failed, \(entry.tool)")
                }
                if log.entries.count > 8 {
                    Text("\(log.entries.count - 8) earlier").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            }
        }
    }
}
