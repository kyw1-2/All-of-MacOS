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
    @State private var hovering = false
    @FocusState private var buttonsFocused: Bool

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
        let parts: [String?] = [exists ? nil : info.problem.rawValue, shortcut.map { "Shortcut \($0)" }]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }

    /// The row with its divider, drop target and menu.
    private var interactiveRow: some View {
        rowContent
            .overlay(alignment: .top) { if index > 0 { AOMRowDivider(inset: AOMSpace.rowSymbolInset + AOMSpace.x1) } }
            .contentShape(Rectangle())
            .aomDropTarget(targeted, radius: AOMRadius.well)
            .dropDestination(for: URL.self) { urls, _ in insert(urls) } isTargeted: { targeted = $0 }
            .aomActionMenu(ring: AOMRadius.well) { actions }
    }

    private var actions: [AOMBarAction] {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let folder = FileActionList(urls: [url], exist: exists && !FilesPageSamples.enabled,
                                    page: .init(open: { _ in select() }, say: { _, _ in }), live: { [url] })
        var up = AOMBarAction.choice("Move Up", symbol: "arrow.up", startsGroup: true) { move(index - 1) }
        up.isEnabled = index > 0
        var down = AOMBarAction.choice("Move Down", symbol: "arrow.down") { move(index + 1) }
        down.isEnabled = index < count - 1
        return folder.actions(only: [.open, .showInFinder, .copyPath, .copyPathAs, .linkedItems]) + [up, down,
            AOMBarAction(id: "remove", title: "Remove from Favorites", identity: .neutral("minus.circle"), run: remove, role: .destructive, startsGroup: true)]
    }

    private static let removal = "Take it off this list. The folder and its files stay where they are."

    private func open() {
        guard !FilesPageSamples.enabled, let folder = FilesPath.jumpFolder(for: path),
              folder.path == FilesPath.key(path) else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path)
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
                                .foregroundStyle(AOMColor.warningText)
                        }
                    }
                    .frame(width: AOMIcon.row, height: AOMIcon.row)
                    .accessibilityHidden(true)
                    // 7.67 (redesign P1): one quiet line — the name; the path
                    // is its tooltip and the inspector's (it was a second line
                    // as loud as a file's).
                    Text(name).font(AOMFont.body).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .padding(AOMSpace.x1)
                .foregroundStyle(AOMColor.text)
                .background { AOMRowPlate(selected: selected) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(info.abbreviated)
            .accessibilityLabel(name)
            .accessibilityValue(info.abbreviated)
            .accessibilityAddTraits(.aomSelected(selected))
            if !exists {
                AOMStatusPill(info.problem.rawValue, tone: .warning)
                if let relink {
                    Button(info.problem == .access ? "Choose Folder Again…" : "Relink…", action: relink)
                        .controlSize(.small)
                        .help("Choose where this folder is now; it keeps its place and shortcut")
                }
            }
            if let shortcut, exists {
                AOMKeycap(text: shortcut)
                    .accessibilityHidden(true)
            }
            // 9.16.0: by name where there is room; an arrow and a minus had to be tried.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x1) {
                    if exists { Button("Open", action: open).help("Open \(name) in Finder").accessibilityLabel("Open \(name) in Finder") }
                    Button("Remove", action: remove).help(Self.removal).accessibilityLabel("Remove \(name) from favorites")
                }
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.small)
                .fixedSize()
                HStack(spacing: AOMSpace.x1) {
                    if exists { AOMIconButton("arrow.up.forward.square", label: "Open \(name) in Finder", action: open) }
                    AOMIconButton("minus.circle", label: "Remove \(name) from favorites", help: Self.removal, action: remove)
                }
            }
            // Quiet until the pointer or the keyboard is on them; the
            // right-click menu and VoiceOver still carry both commands.
            .focused($buttonsFocused)
            .opacity(hovering || buttonsFocused ? 1 : 0)
            .allowsHitTesting(hovering || buttonsFocused)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x0_5)
        .frame(minHeight: AOMSize.rowStandard)
        .onHover { hovering = $0 }
    }
}

// MARK: - Drop Shelf

/// The picker, a drop and the inspector share one receipt. add() returns
/// existing items too, including the same ID twice for a repeated URL.
@MainActor
enum FilesShelfPlacement {
    @discardableResult
    static func place(_ files: [URL], on shelf: FilesShelfStore, destination: UUID, toast: AOMToastModel) -> Bool {
        guard !PresetManager.isUIPreview, !files.isEmpty, files.allSatisfy(\.isFileURL) else { return false }
        guard destination == shelf.activeID, shelf.shelf(destination) != nil else {
            toast.show("Shelf changed. Choose the files again.", tone: .neutral)
            return false
        }
        let before = shelf.items.count
        let accepted = shelf.add(files, to: destination)
        guard let first = accepted.first else { return false }
        let added = shelf.items.count - before
        let total = Set(accepted.lazy.map(\.id)).count
        let name = (first.path as NSString).lastPathComponent
        if shelf.problem?.blocksSaving == true {
            toast.show("On the shelf for this session only. AOM can’t save the shelf.", tone: .warning)
        } else if added == 0 {
            toast.show(total == 1 ? "“\(name)” is already on the shelf"
                                  : "\(total) items are already on the shelf", tone: .neutral)
        } else if added == total {
            toast.show(added == 1 ? "Added “\(name)” to the shelf"
                                  : "Added \(added) items to the shelf")
        } else {
            toast.show("Added \(added) \(added == 1 ? "item" : "items"). \(total - added) already on the shelf.")
        }
        return true
    }
}

/// The Drop Shelf's settings and what is on it now.
struct FilesShelfSection: View {
    @ObservedObject var settings: FilesSettings
    @ObservedObject var shelf: FilesShelfStore
    let toast: AOMToastModel
    let openShortcutSettings: () -> Void
    let quickLook: ([URL], Int) -> Void
    @State private var targeted = false
    /// 9.3.1: what the disk says of the files, read as for the shelf itself: when
    /// they change or the page comes up, and when the pointer comes in. Each card
    /// asked on the main thread whenever it was drawn, a lost server included.
    @State private var facts = FilesShelfFacts()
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
        AOMModuleSection("How the Shelf Opens", detail: openingSummary) { openingRows }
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
        AOMSettingRow("Shake sensitivity", detail: sensitivityDetail, symbol: "waveform.path", indent: true) {
            AOMSegmented("Shake sensitivity", selection: $settings.sensitivity, fills: true, FilesShakeSensitivity.allCases) { Text($0.title).tag($0) }
            .frame(width: 210)
        }
        .disabled(!settings.shakeOpensShelf)
        AOMToggleRow("Shift while dragging opens it too", detail: "Press ⇧ during a file drag instead of shaking", symbol: "shift",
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
        let destination = shelf.activeID
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if !items.isEmpty || shelves.count > 1 {
                AOMSectionTitle(shelves.count > 1 ? "Drop Shelf" : "On the Shelf",
                                detail: items.isEmpty ? nil : items.count.formatted(),
                                help: "Drop files here, switch apps or desktops, then drag them out. Adding a file leaves the original in place.") {
                    if shelves.count > 1 {
                        AOMPopUp("Shelf", selection: Binding(get: { shelf.activeID }, set: { id in
                            guard !PresetManager.isUIPreview, shelf.shelf(id) != nil else { return }
                            FilesShelfPanelController.shared.switchTo(id)
                        }), fills: true) {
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
                            let ids = Set(items.filter { !$0.isPinned }.map(\.id))
                            let title = ids.count == items.count ? "Clear Shelf" : "Clear Unpinned Items"
                            Button(FilesShelfPanelController.shared.removalTitle(title, ids: ids), role: .destructive) {
                                guard !PresetManager.isUIPreview else { return }
                                FilesShelfPanelController.shared.clearUnpinned(ids, page: toast)
                            }.disabled(ids.isEmpty)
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
            }
            if items.isEmpty {
                FilesShelfDropZone(targeted: targeted,
                                   hint: Self.emptyMessage(shake: settings.shakeOpensShelf,
                                                           shift: settings.shiftOpensShelf,
                                                           edge: settings.edgeOpensShelf),
                                   actionTitle: "Add Files…", action: chooseFiles,
                                   opening: shelves.count > 1 ? nil : $openingShown)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: AOMSpace.x3) {
                        ForEach(items) { item in
                            FilesShelfItemRow(item: item, file: facts[item]) { shelfActions(item) }
                        }
                    }
                    .padding(.horizontal, AOMSpace.x1)
                    .padding(.vertical, AOMSpace.x2)
                }
                .frame(height: FilesShelfItemRow.height + AOMSpace.x4)
                .id(shelf.activeID)
                .accessibilityLabel("Files on the shelf")
                .onHover { inside in if inside { Task { await readFacts(of: shelf.items) } } }
            }
        }
        .aomVisibleTask(id: items.map(\.path)) { await readFacts(of: items) }
        .aomDropTarget(targeted)
        .dropDestination(for: URL.self) { urls, _ in
            FilesShelfPlacement.place(urls.filter(\.isFileURL), on: shelf, destination: destination, toast: toast)
        } isTargeted: { targeted = $0 }
    }

    private func readFacts(of items: [FilesShelfItem]) async {
        let read = await FilesShelfFacts.read(items.map(\.path))
        guard !Task.isCancelled, read != facts else { return }
        facts = read
    }

    /// The file may be gone or taken off the shelf since its card was drawn.
    private func shelfActions(_ item: FilesShelfItem) -> FileActionList {
        FileActionList(urls: [item.url], exist: facts[item].exists, folders: [], page: .init(
            quickLook: { chosen in
                let urls = shelf.items.filter(\.exists).map(\.url)
                guard let index = chosen.first.flatMap({ urls.firstIndex(of: $0) }) else {
                    toast.show("File unavailable. Choose it again.", tone: .danger)
                    return
                }
                quickLook(urls, index)
            },
            opensTools: true,
            reminds: !facts[item].isFolder,
            pin: (item.isPinned, { if !PresetManager.isUIPreview { shelf.toggleItemPin(item.id) } }),
            remove: (item.received ? "Remove from Shelf…" : "Remove from Shelf", { remove([item]) }),
            say: { toast.show($0, tone: $1) }),
            live: { shelf.items.first { $0.id == item.id }.map { [$0.url] } })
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
        let open = AOMFilePicker.open(files: true, folders: true, multiple: true, prompt: "Add to Shelf")
        let destination = shelf.activeID
        AOMOverlayActivation.begin(open) { response in
            guard response == .OK, !open.urls.isEmpty else { return }
            let files = open.urls
            MainActor.assumeIsolated {
                _ = FilesShelfPlacement.place(files, on: shelf, destination: destination, toast: toast)
            }
        }
    }

    /// Off the shelf only; the files stay. The shelf's own received files go
    /// to the Trash through the shelf controller.
    private func remove(_ items: [FilesShelfItem]) {
        let controller = FilesShelfPanelController.shared
        let ids = Set(items.map(\.id))
        guard !PresetManager.isUIPreview, ids.isSubset(of: Set(shelf.items.map(\.id))) else { return }
        controller.remove(ids, page: toast)
    }
}

/// 7.67 (redesign P1): the empty shelf is one line, about 84 pt, so the
/// downloads start higher; it opens to a row of files' height while
/// something is dragged over it, and closes again if the drag goes away.
private struct FilesShelfDropZone: View {
    /// 9.12: the page's largest part: a place to drop on is met by hand.
    static let emptyHeight: CGFloat = AOMSize.module * 1.5
    let targeted: Bool
    let hint: String
    let actionTitle: String
    let action: () -> Void
    let opening: Binding<Bool>?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        HStack(spacing: AOMSpace.x4) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                .font(AOMFont.hero).imageScale(.small)
                .foregroundStyle(targeted ? AOMColor.accent : AOMColor.text)
                .frame(width: AOMSize.leadDisc, height: AOMSize.leadDisc)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(targeted ? "Release to Add to Shelf" : "Drop Files Here").aomText(AOMFont.cardTitle, AOMColor.text)
                Text("Originals stay in place. Taking one off the shelf deletes nothing.").aomText(AOMFont.callout, AOMColor.textGuide)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            Button(actionTitle, action: action)
                .controlSize(.regular)
                .fixedSize()
            if let opening {
                Button { opening.wrappedValue.toggle() } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Shelf Options", systemImage: opening.wrappedValue ? "chevron.up" : "chevron.down")
                            .fixedSize()
                        Image(systemName: opening.wrappedValue ? "gearshape.fill" : "gearshape")
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    }
                    .font(AOMFont.body)
                    .foregroundStyle(AOMColor.text)
                    .frame(minHeight: AOMSpace.x7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .accessibilityLabel(opening.wrappedValue ? "Hide Shelf Options" : "Show Shelf Options")
                .help("How the shelf opens")
            }
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x2)
        .frame(maxWidth: .infinity, minHeight: Self.emptyHeight)
        .help("Drag between apps. Originals stay in place.")
        .aomAnimation(.quick, value: targeted)
        .background((targeted ? AOMColor.groupHover : AOMColor.group).clipShape(shape).padding(.vertical, targeted ? -AOMSpace.x1 : 0))
        .overlay {
            shape.strokeBorder(targeted ? AOMColor.strongLine : AOMColor.hairline, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        }
        .contentShape(shape)
        .help(hint)
        .accessibilityElement(children: .contain)
        .accessibilityHint(hint)
    }
}

/// A draggable file on the shelf, with its Finder thumbnail or Quick Look preview.
struct FilesShelfItemRow: View {
    let item: FilesShelfItem
    let file: FilesShelfFacts.File
    /// What can be done to it (`FileActionList`), asked for when it is needed.
    let list: @MainActor () -> FileActionList
    static let height: CGFloat = 112
    @State private var isHovering = false
    @State private var isMenuOpen = false

    var body: some View {
        let exists = file.exists
        let name = file.name
        let detail = exists ? item.detail : "Original missing"
        VStack(spacing: AOMSpace.x1) {
            if exists {
                FilesThumbnail(url: item.url, size: AOMFeatureSize.fileIconLarge)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .font(AOMFont.title).foregroundStyle(AOMColor.warningText)
                    .frame(width: AOMFeatureSize.fileIconLarge, height: AOMFeatureSize.fileIconLarge)
            }
            Text(name).font(AOMFont.headline).foregroundStyle(AOMColor.text)
                .lineLimit(1).truncationMode(.middle)
            Text(detail)
                .aomText(AOMFont.caption, exists ? AOMColor.textGuide : AOMColor.warningText)
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(width: 146, height: Self.height)
        .overlay(alignment: .topLeading) {
            if item.isPinned {
                Image(systemName: "pin.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                    .padding(AOMSpace.x2).help("Pinned: Clear Unpinned Items leaves it").accessibilityHidden(true)
            }
        }
        .aomObjectCard(selected: false, dimSelection: false, radius: AOMRadius.card)
        .contentShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .background { if exists { FilesFileDragSource(urls: { [item.url] }) } }
        .onTapGesture {
            if exists, NSApp.currentEvent?.clickCount == 2 { list().actions(only: [.open]).first?.run() }
        }
        .help(item.path)
        .aomActionMenu(ring: AOMRadius.card, isOpen: $isMenuOpen) { list().actions }
        .overlay(alignment: .topTrailing) {
            if isHovering || isMenuOpen {
                AOMRowActions(target: "File", symbols: list().actions(only: [.quickLook, .removeFromShelf]), isOpen: $isMenuOpen) { list().actions }
                    .background(AOMColor.raised, in: Capsule())
                    .overlay(Capsule().strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                    .padding(AOMSpace.x1)
            }
        }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(item.isPinned ? "Pinned, \(detail)" : detail)
        .accessibilityActions { AOMSpokenActions { list().actions } }
    }
}

// MARK: - Recent downloads and screenshots

/// The source is the scope AND the folder. During a refresh the screenshot
/// preference can change before the old result rows have been replaced.
struct FilesRecentSource: Equatable {
    let scope: FilesRecentScope
    let folder: URL

    func contains(_ file: FilesRecentFile) -> Bool {
        file.url.isFileURL && file.url.deletingLastPathComponent().path.utf8.elementsEqual(folder.path.utf8)
    }

    /// An action belongs to the visible file revision, never "row n". Build
    /// Quick Look's order from the live, bounded list, not from a menu capture.
    func targets(for file: FilesRecentFile, live: Self, files: [FilesRecentFile],
                 readable: Bool) -> (urls: [URL], index: Int)? {
        guard self == live, readable else { return nil }
        let shown = files.prefix(Self.limit)
        guard let index = shown.firstIndex(of: file), shown.allSatisfy(contains) else { return nil }
        return (shown.map(\.url), index)
    }

    static let limit = 8

    /// Select only a visible file. A stale URL behaves like no selection:
    /// Down begins at the top, Up at the bottom. Nothing opens implicitly.
    static func destination(for key: KeyEquivalent, selection: URL?, in files: [FilesRecentFile]) -> URL? {
        let rows = files.prefix(limit)
        guard !rows.isEmpty else { return nil }
        if key == .home { return rows.first?.url }
        if key == .end { return rows.last?.url }
        guard key == .upArrow || key == .downArrow else { return nil }
        let delta = key == .downArrow ? 1 : -1
        let index = rows.firstIndex { $0.url == selection } ?? (delta > 0 ? -1 : rows.count)
        return rows[min(max(index + delta, 0), rows.count - 1)].url
    }
}

struct FilesRecentSection: View {
    @ObservedObject var recent: FilesRecentModel
    @Binding var scope: FilesRecentScope
    let files: [FilesRecentFile]
    let toast: AOMToastModel
    let quickLook: ([URL], Int) -> Void
    let selection: FilesLocationSelection?
    let onSelect: (FilesLocationSelection) -> Void
    @Environment(\.aomPageActivity) private var pageActivity

    private var folder: URL {
        switch scope {
        case .downloads: FilesPageSamples.enabled ? FilesPageSamples.downloadsFolder : recent.downloadsFolder
        case .screenshots: FilesPageSamples.enabled ? FilesPageSamples.screenshotFolder : recent.screenshotFolder
        }
    }

    private var selectedFile: URL? {
        guard let selection, scope.selection(for: selection.url) == selection else { return nil }
        return selection.url
    }

    private var source: FilesRecentSource { FilesRecentSource(scope: scope, folder: folder) }

    var body: some View {
        let downloads = scope == .downloads
        let shown = source
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            HStack(spacing: AOMSpace.x2) {
                AOMSegmented("Recent files", selection: $scope) {
                    Text("Downloads").tag(FilesRecentScope.downloads)
                    Text("Screenshots").tag(FilesRecentScope.screenshots)
                }
                .labelsHidden().fixedSize()
                .help("Choose a recent folder. Space previews a file; Return opens it.")
                .accessibilityIdentifier("FilesRecentScope")
                Spacer(minLength: 0)
                openFolder(shown)
                AOMIconButton("arrow.clockwise", label: "Refresh Recent Files") {
                    guard !FilesPageSamples.enabled, pageActivity.isActive else { return }
                    recent.refresh()
                }
                .disabled(FilesPageSamples.enabled)
            }
            .padding(.horizontal, AOMSpace.x1)
            // Only Downloads reports read permission. An empty Spotlight
            // result is not evidence that the screenshot folder is empty.
            FilesRecentList(source: shown, files: files, loaded: FilesPageSamples.enabled || recent.loaded,
                            readable: FilesPageSamples.enabled || !downloads || recent.downloadsReadable,
                            emptyMessage: downloads ? "No downloads yet." : "No recent screenshots found.",
                            emptySymbol: downloads ? "arrow.down.circle" : "photo",
                            targets: { file in
                                guard recent.loaded else { return nil }
                                return shown.targets(for: file, live: source,
                                                     files: downloads ? recent.downloads : recent.screenshots,
                                                     readable: !downloads || recent.downloadsReadable)
                            },
                            toast: toast, quickLook: quickLook, refresh: { recent.refresh() },
                            selection: selectedFile, onSelect: { url in
                                guard source == shown else { return }
                                onSelect(shown.scope.selection(for: url))
                            })
                .id(shown.scope)
                .padding(.vertical, AOMSpace.x0_5)
                .aomCard(padding: 0)
        }
    }

    private func openFolder(_ shown: FilesRecentSource) -> some View {
        let path = FilesPath.abbreviated(shown.folder.path)
        return Button {
            guard !PresetManager.isUIPreview, !FilesPageSamples.enabled,
                  pageActivity.isActive, source == shown else { return }
            NSWorkspace.shared.open(shown.folder)
        } label: {
            HStack(spacing: AOMSpace.x1) {
                Image(systemName: "folder")
                Text(path).lineLimit(1).truncationMode(.middle)
            }
            .font(AOMFont.callout)
            .foregroundStyle(AOMColor.textGuide)
            .frame(minHeight: AOMIcon.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(shown.scope.rawValue) Folder in Finder")
        .accessibilityValue(path)
        .help("Open \(path) in Finder")
    }
}

/// Up to eight recent files with selection: click selects, double-click
/// opens, Space shows Quick Look, ↑ ↓ move, Return opens.
struct FilesRecentList: View {
    let source: FilesRecentSource
    let files: [FilesRecentFile]
    let loaded: Bool
    let readable: Bool
    let emptyMessage: String
    let emptySymbol: String
    var canTrash: Bool { source.scope == .downloads }
    let targets: (FilesRecentFile) -> (urls: [URL], index: Int)?
    @Environment(\.aomPageActivity) private var pageActivity
    let toast: AOMToastModel
    let quickLook: ([URL], Int) -> Void
    let refresh: () -> Void
    let selection: URL?
    let onSelect: (URL) -> Void
    @FocusState private var focused: Bool

    static let limit = FilesRecentSource.limit
    private var shown: ArraySlice<FilesRecentFile> { files.prefix(Self.limit) }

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
                ForEach(shown) { file in
                    FilesRecentRow(file: file, source: source, selected: selection == file.url,
                                   showsDivider: file.id != shown.first?.id,
                                   select: { onSelect(file.url); focused = true },
                                   list: { list(file) })
                        .id(file.url)
                }
                AOMDivider()
                keyboardGuide
            }
        }
        .focusable(loaded && readable && !files.isEmpty)
        .focused($focused)
        .focusEffectDisabled()
        // 7.46: no ring around the list; the selected row carries the selection.
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
            guard accepts(press), !FilesPageSamples.enabled, let file = selected else { return .ignored }
            list(file).actions(only: [press.key == .space ? .quickLook : .open]).first?.run()
            return .handled
        }
        // The keys that the menu shows.
        .onKeyPress(phases: .down) { press in
            guard focused, pageActivity.isActive, !FilesPageSamples.enabled, let file = selected else { return .ignored }
            return list(file).actions.answer(press) ? .handled : .ignored
        }
        .onKeyPress(keys: [.downArrow, .upArrow, .home, .end]) { press in
            guard accepts(press), let url = FilesRecentSource.destination(for: press.key,
                selection: selection, in: files) else { return .ignored }
            onSelect(url)
            return .handled
        }
    }

    private var selected: FilesRecentFile? {
        guard loaded, readable else { return nil }
        return shown.first { $0.url == selection }
    }

    private func accepts(_ press: KeyPress) -> Bool {
        focused && pageActivity.isActive && loaded && readable &&
        press.modifiers.intersection([.command, .option, .shift, .control]).isEmpty &&
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true
    }

    /// A small legend, not another row of actions. Tab can find the list
    /// without selecting a file or arming Return on the first one.
    private var keyboardGuide: some View {
        let count = files.count > shown.count ? "Latest \(shown.count)"
            : shown.count == 1 ? "1 item" : "\(shown.count) items"
        let hasSelection = selected != nil
        return HStack(spacing: AOMSpace.x1) {
            Text(count).monospacedDigit()
            Spacer(minLength: AOMSpace.x1)
            if !hasSelection {
                AOMKeycap(text: "↑↓")
                Text("Select")
                Spacer().frame(width: AOMSpace.x1)
            }
            AOMKeycap(text: "Space")
            Text("Quick Look")
            if hasSelection {
                Spacer().frame(width: AOMSpace.x1)
                AOMKeycap(text: "↩")
                Text("Open")
            }
        }
        .aomText(AOMFont.callout, AOMColor.textGuide)
        .padding(.horizontal, AOMSpace.rowInset)
        .frame(minHeight: AOMSize.rowStandard)
        .aomFocusRing(focused && !hasSelection, radius: AOMRadius.well)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count). Use Up and Down to select, Space to preview and Return to open.")
        .help("Up and Down select a file. Home and End jump to the first and last. Space shows Quick Look. Return opens.")
    }

    /// It acts on the file as the list shows it now, never on "row n": a menu
    /// can stay open over a refresh.
    private func list(_ file: FilesRecentFile) -> FileActionList {
        var page = FileActionList.Page(say: { message, tone in toast.show(message, tone: tone) })
        page.quickLook = { _ in
            if let target = targets(file) { quickLook(target.urls, target.index) }
        }
        page.opensTools = true
        page.reminds = true
        if canTrash { page.trash = { trash(file) } }
        return FileActionList(urls: [file.url], folders: file.isFolder ? [file.url] : [], page: page) {
            guard !PresetManager.isUIPreview, !FilesPageSamples.enabled, pageActivity.isActive, loaded, readable,
                  targets(file) != nil else { return nil }
            return [file.url]
        }
    }

    private func trash(_ file: FilesRecentFile) {
        guard canTrash else { return }
        Task {
            guard pageActivity.isActive, targets(file) != nil else { return }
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

/// The file name and arrival time lead. Size and the one-click preview stay
/// aligned, outside the draggable region. Never dispatch a file by row index.
struct FilesRecentRow: View {
    let file: FilesRecentFile
    let source: FilesRecentSource
    let selected: Bool
    let showsDivider: Bool
    let select: () -> Void
    /// What can be done to it, asked for when it is needed.
    let list: @MainActor () -> FileActionList
    @State private var isHovering = false
    @State private var isMenuOpen = false

    /// Pure: the folder a file is in, home as ~.
    static func location(_ url: URL) -> String {
        (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    /// Keep the file extension visible and avoid asking Finder for display
    /// names from the render path. The full path stays in help and VoiceOver.
    var body: some View {
        let name = file.url.lastPathComponent
        let place = Self.location(file.url)
        let shared = source.contains(file)
        let when = AOMRelativeTime.string(file.added)
        let size = file.isFolder ? "Folder" : file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        let detail = "\(place) · \(when)" + (size.map { " · \($0)" } ?? "")
        let row = HStack(spacing: AOMSpace.x1) {
            interactiveRow(name, detail: shared ? when : "\(place) · \(when)", size: size)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(name)
                .accessibilityValue(detail)
                .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
                .accessibilityAction(.default, select)
                .accessibilityActions { AOMSpokenActions { list().actions } }
            if selected || isHovering || isMenuOpen {
                AOMRowActions(target: "File", symbols: list().actions(only: [.quickLook]), isOpen: $isMenuOpen) { list().actions }
            }
        }
        .padding(.trailing, AOMSpace.rowInset)
        .onHover { isHovering = $0 }
        .overlay(alignment: .top) {
            if showsDivider && !selected { AOMRowDivider(inset: AOMSpace.rowSymbolInset + AOMSpace.x2) }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if selected && AOMPreviewSection.enabled {
            row.aomPreviewSection("files.recent", [
                "selected": selected, "sourceInHeader": shared, "hasSize": file.size != nil, "isFolder": file.isFolder
            ])
        } else {
            row
        }
#else
        row
#endif
    }

    private func interactiveRow(_ name: String, detail: String, size: String?) -> some View {
        rowContent(name, detail: detail, size: size)
            .background { AOMRowPlate(selected: selected, inset: AOMSpace.x1) }
            .contentShape(Rectangle())
            .background { FilesFileDragSource(urls: { [file.url] }) }
            .onTapGesture {
                if NSApp.currentEvent?.clickCount == 2 { list().actions(only: [.open]).first?.run() } else { select() }
            }
            .help(file.url.path)
            .aomActionMenu(ring: selected ? nil : AOMRadius.well, isOpen: $isMenuOpen) { list().actions }
    }

    private func rowContent(_ name: String, detail: String, size: String?) -> some View {
        let ink = AOMColor.text, secondary = AOMColor.textGuide
        return HStack(spacing: AOMSpace.x2) {
            if FilesPageSamples.enabled {
                Image(systemName: file.url.pathExtension == "png" ? "photo" : "doc.text")
                    .font(AOMFont.title)
                    .foregroundStyle(secondary)
                    .frame(width: AOMIcon.tileBadge)
                    .accessibilityHidden(true)
            } else {
                FilesThumbnail(url: file.url, size: AOMIcon.tileBadge, recent: file)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(name)
                    .aomText(AOMFont.headline, ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .aomText(AOMFont.callout, secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            LinkedItemsMark(url: file.url)
            if let size {
                Text(size).aomText(AOMFont.callout.monospacedDigit(), secondary)
                    .lineLimit(1).fixedSize()
            }
        }
        .padding(.leading, AOMSpace.rowInset)
        .padding(.trailing, AOMSpace.x2)
        .padding(.vertical, AOMSpace.x1)
        .aomListRow(hasDetail: true)
    }
}

/// A Quick Look thumbnail for images and documents, the Finder icon until it
/// arrives (and for files without one).
struct FilesThumbnail: View {
    let url: URL
    let size: CGFloat
    var recent: FilesRecentFile? = nil
    private struct Request: Equatable {
        let url: URL
        let size: CGFloat
        let scale: CGFloat
        let recent: FilesRecentFile?
    }
    @State private var loaded: (request: Request, image: NSImage)?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let request = Request(url: url, size: size, scale: scale, recent: recent)
        let image = loaded?.request == request ? loaded?.image : nil
        return Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: FilesIcons.icon(url.path)).resizable().interpolation(.high)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: image == nil ? 0 : AOMRadius.control, style: .continuous))
        .accessibilityHidden(true)
        .aomVisibleTask(id: request) {
            let result = await FilesThumbnails.thumbnail(for: url, size: size, scale: scale)
            guard !Task.isCancelled else { return }
            loaded = result.map { (request, $0) }
        }
    }
}

@MainActor
enum FilesThumbnails {
    static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "gif", "tiff", "tif", "webp", "pdf", "mov", "mp4"]

    static func thumbnail(for url: URL, size: CGFloat, scale: CGFloat) async -> NSImage? {
        guard imageTypes.contains(url.pathExtension.lowercased()) else { return nil }
        // 7.60 (line audit W15): the file's revision and the display scale are
        // part of the key, so a file saved again under its name shows its new pixels.
        guard !Task.isCancelled else { return nil }
        let revision = await Task.detached(priority: .utility) {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return "\(values?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0)-\(values?.fileSize ?? 0)"
        }.value
        guard !Task.isCancelled else { return nil }
        let key = "\(url.path)#\(Int(size))@\(scale)#\(revision)"
        if let cached = AOMIconCache.thumbnail(forKey: key) { return cached }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: max(1, scale), representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
              !Task.isCancelled else { return nil }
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
                            Button { AOMFileOpening.show(entry.failures.isEmpty ? entry.files : entry.failures.map(\.url)) } label: {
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
