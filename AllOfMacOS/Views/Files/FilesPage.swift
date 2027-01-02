import AOMCore
import AppKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// Files (3.4): the Open and Save dialog helper, the Drop Shelf and recent
/// downloads and screenshots. Dashboard template (design-3.4.0 b.2).
struct FilesPage: View {
    @ObservedObject private var settings = FilesSettings.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @ObservedObject private var shelf = FilesShelfStore.shared
    @ObservedObject private var recent = FilesRecentModel.shared
    @StateObject private var toast = AOMToastModel()
    @StateObject private var tools = FileToolsModel()
    @AppStorage("AOMDiskImageTrashOnSuccess") private var trashInstalledDMG = false
    @State private var accessibilityTrusted = AOMPermissionCache.accessibilityTrusted
    @State private var finderPermission: FilesFinder.Permission?
    @State private var quickLookURL: URL?
    @State private var quickLookItems: [URL] = []
    /// Favorite folders' names and existence, read off the row bodies.
    @State private var favoriteInfo: [String: FilesPathInfo] = [:]
    @State private var favoriteInfoClock = AOMRefreshClock()
    @State private var favoriteInfoRead: Task<Void, Never>?
    /// What Restore Defaults would give; nil until it was read.
    @State private var defaultFavorites: [String]?
    /// Selecting the page again within this keeps the names already read.
    private static let favoriteInfoInterval: TimeInterval = 30
    /// Read in actions, not observed: a page change never re-renders this view.
    @Environment(\.aomPageActivity) private var pageActivity
    @Environment(\.undoManager) private var undoManager

    private var moduleOn: Bool { modules.isOn(.files) }

    /// The shelf can still open by button or shortcut with every gesture off.
    static func headerState(moduleOn: Bool, dialogHelper: Bool, shelfGestures: Bool) -> (title: String, subtitle: String) {
        guard moduleOn else { return ("Files is off", AOMMainTab.files.subtitle) }
        if !dialogHelper && !shelfGestures {
            return ("Drop Shelf is ready", "Its gestures and Open and Save helper are off.")
        }
        return ("Files is on", AOMMainTab.files.subtitle)
    }

    /// 7.38 (review): the inspector shows what was selected and folds while
    /// nothing is; Esc or Close Inspector clears the selection.
    @State private var selection: FilesLocationSelection? = FilesPageSamples.preselected
    @State private var recentScope: FilesRecentScope = .downloads
    enum Area: String, CaseIterable, Identifiable {
        case workspace = "Workspace", tools = "File Tools", setup = "Finder & Setup", activity = "Activity"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .workspace: "tray.and.arrow.down"
            case .tools: "wrench.and.screwdriver"
            case .setup: "gearshape"
            case .activity: "clock.arrow.circlepath"
            }
        }
    }
    @State private var area: Area = .workspace
    @State private var arrangement: AOMWorkbenchArrangement = .listDetail
    @State private var available: CGFloat = 0
    @State private var illustrationExpanded: Bool?
    @AppStorage("AOMFilesInspector") private var showsInspector = true
    /// 7.36 (spec §11): the helper, exclusions and disk images fold below the files.
    @AppStorage("AOMFilesShowsOptions") private var showsOptions = false
    @AOMStoredWidth("AOMFilesInspectorWidth") private var inspectorWidth = Double(AOMSize.inspectorIdeal)
    private static let pageMinimum: CGFloat = 440
    private static let inspectorRange = Double(AOMSize.inspectorWidth.lowerBound)...Double(AOMSize.inspectorWidth.upperBound)

    private var inspectorReserved: CGFloat { Self.pageMinimum + 2 * AOMWorkbenchPolicy.dividerAllowance }

    private func updateArrangement() {
        guard available > 0 else { return }
        arrangement = AOMWorkbenchArrangement.resolve(
            available: available, listMinimum: 0, detailMinimum: Self.pageMinimum,
            inspectorMinimum: AOMSize.inspectorWidth.lowerBound,
            inspectorRequested: showsInspector && area == .workspace, current: arrangement)
    }

    private var favorites: [String] { FilesPageSamples.enabled ? FilesPageSamples.favorites : settings.favorites }

    /// The same bounded snapshot drives selection and rendering. Do not
    /// query Finder or parse a second directory when switching the list.
    private var recentFiles: [FilesRecentFile] {
        switch recentScope {
        case .downloads: FilesPageSamples.enabled ? FilesPageSamples.downloads : recent.downloads
        case .screenshots: FilesPageSamples.enabled ? FilesPageSamples.screenshots : recent.screenshots
        }
    }

    private var recentShown: [URL] {
        recentFiles.prefix(FilesRecentList.limit).map(\.url)
    }

    private var recentBinding: Binding<FilesRecentScope> {
        Binding(get: { recentScope }, set: { scope in
            guard scope != recentScope else { return }
            selection = scope.reconcile(selection, visible: [])
            recentScope = scope
        })
    }

    private var illustrationBinding: Binding<Bool> {
        Binding(get: { illustrationExpanded ?? !(settings.dialogHelper || FilesPageSamples.enabled) },
                set: { illustrationExpanded = $0 })
    }

    /// The workspace, file tools, settings and recent activity are distinct
    /// tasks. Keep their destinations visible above the scrolling content.
    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMScopeBar(items: Area.allCases.map { AOMScopeItem(id: $0, title: $0.rawValue, symbol: $0.symbol) },
                        selection: $area, accessibilityLabel: "Files section", wrapsLabels: true)
                .padding(.horizontal, AOMSpace.pageMargin)
                .padding(.top, AOMSpace.pageTop)
                .padding(.bottom, AOMSpace.x2)
            AOMDivider()
            AOMPage {
                AOMModuleOffNotice(.files)
                switch area {
                case .workspace:
                    workspaceContent
                case .tools:
                    FilesPart("Work on Files", detail: "Find a task by name. Each tool asks what to use and opens the relevant chooser or window.")
                    FilesToolDirectory(model: tools)
                case .setup:
                    setupContent
                case .activity:
                    FilesActivityArea { area = .workspace }
                }
            }
            .id(area)
        }
        .onChange(of: area) { _, _ in
            // A hidden recent-file selection must not silently become a
            // file-tool input. Context menus still act on a selected path.
            selection = nil
            tools.selectedURL = nil
            quickLookURL = nil
            quickLookItems = []
        }
    }

    private var workspaceContent: some View {
        let gestures = settings.shakeOpensShelf || settings.shiftOpensShelf || settings.edgeOpensShelf
        let state = Self.headerState(moduleOn: moduleOn, dialogHelper: settings.dialogHelper, shelfGestures: gestures)
        let status = moduleOn ? nil : AOMStatus("Off", tone: .neutral)
        return VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            AOMPageHeader("Drop Shelf", subtitle: moduleOn ? nil : state.subtitle, status: status,
                          help: "Hold files here while you switch apps. The originals remain in place.") {
                Button { FilesModule.showShelf() } label: { Label("Show Shelf", systemImage: "tray.and.arrow.down") }
                    .aomPrimaryButton()
                    .help(shortcutHelp)
                    .disabled(!moduleOn)
                Button("Two-Pane", systemImage: "rectangle.split.2x1") {
                    guard !PresetManager.isUIPreview else { return }
                    tools.run(.dualPane)
                }
                .buttonStyle(AOMSoftButtonStyle())
                .help("Browse two folders side by side and transfer files")
            }
            FilesShelfSection(settings: settings, shelf: shelf, toast: toast, openShortcutSettings: openShortcutSettings,
                              quickLook: quickLook)
            FilesPart("Open Files & Folders", detail: "Recent downloads, screenshots and your favorite locations.")
            if let selection { selectedPathActions(selection) }
            FilesAdaptiveColumns(minimumColumnWidth: 316, spacing: AOMSpace.x3) {
                FilesRecentSection(recent: recent, scope: recentBinding, files: recentFiles,
                                   toast: toast, quickLook: quickLook,
                                   selection: selection, onSelect: { selection = $0 })
                favoritesSection
            }
        }
    }

    /// The old Tools menu could use the selected workspace item for Compare
    /// and Convert Media. Retain that shortcut in an explicitly named local
    /// action strip, instead of carrying a hidden path into File Tools.
    private func selectedPathActions(_ source: FilesLocationSelection) -> some View {
        let isFolder: Bool = {
            if case .favorite = source { return true }
            return source.url.hasDirectoryPath
        }()
        return AOMFlowLayout(spacing: AOMSpace.x2) {
            Text("Selected: \(source.url.lastPathComponent)")
                .aomText(AOMFont.callout, AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Button(isFolder ? "Compare Folder…" : "Compare File…") {
                guard !FilesPageSamples.enabled, pageActivity.isActive,
                      selection == source, recentScope.reconcile(source, visible: recentShown) == source else { return }
                if case .favorite(let path) = source, !settings.favorites.contains(path) { return }
                tools.selectedURL = isFolder ? URL(fileURLWithPath: source.url.path, isDirectory: true) : source.url
                tools.run(isFolder ? .folderCompare : .fileCompare)
            }
            .buttonStyle(AOMSoftButtonStyle())
            if !isFolder {
                Button("Convert Media…") {
                    guard !FilesPageSamples.enabled, pageActivity.isActive,
                          selection == source, recentScope.reconcile(source, visible: recentShown) == source else { return }
                    tools.selectedURL = source.url
                    tools.run(.convertMedia)
                }
                .buttonStyle(AOMSoftButtonStyle())
            }
            Button("Clear Selection") { selection = nil }
                .buttonStyle(AOMSoftButtonStyle())
        }
    }

    private var setupContent: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            FilesPart("Finder & Open and Save", detail: "Configure the controls AOM adds to Finder and file dialogs.")
            if settings.dialogHelper && !accessibilityTrusted {
                AOMNotice(.warning, "The Open and Save helper needs Accessibility",
                          detail: "Allow All of MacOS in System Settings › Privacy & Security › Accessibility so it can see dialogs and go to folders.") {
                    Button("Open Settings") { _ = AOMPermission.accessibility.openSettings() }
                }
            }
            InFinderSection()
            dialogSection
            DisclosureGroup(isExpanded: $showsOptions) {
                excludedSection
            } label: { Text("Dialog Exclusions") }
                .disclosureGroupStyle(AOMDisclosureCardStyle(detail: "Choose where the Open and Save helper does not appear"))
            diskImageSection
        }
    }

    var body: some View {
        let inspectorURL = showsInspector && area == .workspace ? selection?.url : nil
        let width = AOMPaneWidth.effective(stored: inspectorWidth, range: Self.inspectorRange,
                                           fallback: Double(AOMSize.inspectorIdeal),
                                           available: available, reserved: inspectorReserved)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    page.onChange(of: selection, initial: true) { _, selected in
                        tools.selectedURL = FilesPageSamples.enabled ? nil : selected?.url
                        guard pageActivity.isActive, AOMFocusVisibility.shared.keyboardDriven,
                              let selected, recentScope.selection(for: selected.url) == selected,
                              recentShown.contains(selected.url) else { return }
                        // The inspector may take the bottom of a short window.
                        // Reveal only as much of the current row as needed.
                        proxy.scrollTo(selected.url)
                    }
                }
                if arrangement.showsInspectorBeside, let inspectorURL {
                    AOMResizeDivider(width: $inspectorWidth, range: Self.inspectorRange,
                                     displayed: width, maximum: available - inspectorReserved)
                    inspector(inspectorURL)
                        .frame(maxHeight: .infinity)
                        .frame(width: width)
                }
            }
            if !arrangement.showsInspectorBeside, let inspectorURL {
                inspector(inspectorURL).frame(height: 180).aomPaneLine(.top)
            }
        }
        .aomPageGround()
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            available = width
            updateArrangement()
        }
        .onChange(of: showsInspector) { _, _ in updateArrangement() }
        .onChange(of: area) { _, _ in updateArrangement() }
        // Esc from the lists clears the selection, which folds the inspector.
        .onKeyPress(.escape) {
            guard selection != nil else { return .ignored }
            selection = nil
            return .handled
        }
        // A recent file that left its list (moved, trashed, or past the
        // eight shown) is no longer selected; the inspector folds.
        .onChange(of: recentShown) { _, shown in
            selection = recentScope.reconcile(selection, visible: shown)
        }
        .aomPage("Files")
        .aomPageToolbar {
            ToolbarItem(placement: .automatic) {
                Button { showsInspector.toggle() } label: {
                    Label(showsInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .help("Select a file or favorite in Workspace to inspect it (⌥⌘I)")
                .disabled(area != .workspace)
            }
        }
        .aomToast(toast)
        .filesToolPresentation(tools)
        .quickLookPreview($quickLookURL, in: quickLookItems)
        // When the page is selected (at most every 30 s; returning to AOM
        // also refreshes): the status, the Finder permission and the
        // favorites, which may have been renamed or removed since.
        .aomPageLifecycle(minimumInterval: Self.favoriteInfoInterval, onActivate: {
            FilesModule.publishStatus()
            refreshFavoriteInfo(ifStale: true)
            Task { await refreshFinderPermission() }
        })
        .onChange(of: settings.favorites) { _, paths in
            if case .favorite(let path) = selection, !paths.contains(path) { selection = nil }
            refreshFavoriteInfo()
        }
        .onChange(of: settings.dialogHelper) { _, enabled in
            if enabled { illustrationExpanded = false }
        }
        // The recent lists watch their folders while the page is selected and on screen.
        .aomOnPageVisibilityChange { visible in
            guard !FilesPageSamples.enabled else { return }
            if visible { recent.beginWatching() } else { recent.endWatching() }
        }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityRecovered)) { _ in
            refreshAccessibility()
        }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityLost)) { _ in
            refreshAccessibility()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccessibility()
            guard pageActivity.isActive else { return }
            refreshFavoriteInfo(ifStale: true)
            Task { await refreshFinderPermission() }
        }
    }

    private func inspector(_ url: URL) -> some View {
        let destination = shelf.activeID
        let source = selection
        return FilesInfoInspector(url: url, sampleInfo: FilesPageSamples.info(for: url),
                           quickLook: { quickLook([url], 0) }, addToShelf: {
                               guard !PresetManager.isUIPreview, !FilesPageSamples.enabled, pageActivity.isActive,
                                     selection == source, source?.url == url, destination == shelf.activeID,
                                     recentScope.reconcile(source, visible: recentShown) == source else { return }
                               FilesShelfPlacement.place([url], on: shelf, destination: destination, toast: toast)
                           }, say: { toast.show($0, tone: .neutral) }, close: { selection = nil })
            .id(url)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Selected Path Inspector")
    }

    /// Written only on a change, so a hidden page is not re-rendered.
    private func refreshAccessibility() {
        let trusted = AXIsProcessTrusted()
        if trusted != accessibilityTrusted { accessibilityTrusted = trusted }
    }

    /// `ifStale`: skipped while the favorites are the ones last read and the
    /// read is less than 30 s old. 9.2 (re-review 10-39): in the background; a
    /// favorite on a sleeping disk or a lost server held the page.
    private func refreshFavoriteInfo(ifStale: Bool = false) {
        guard !FilesPageSamples.enabled else { return }
        let paths = Set(settings.favorites)
        if ifStale, Set(favoriteInfo.keys) == paths,
           favoriteInfoClock.remaining(of: Self.favoriteInfoInterval) > 0 { return }
        favoriteInfoClock.mark()
        favoriteInfoRead?.cancel()
        favoriteInfoRead = Task {
            let read = await Task.detached(priority: .userInitiated) {
                (info: Dictionary(uniqueKeysWithValues: paths.map { ($0, FilesPathInfo($0)) }),
                 defaults: FilesPath.defaultFavorites())
            }.value
            guard !Task.isCancelled else { return }
            if read.info != favoriteInfo { favoriteInfo = read.info }
            if read.defaults != defaultFavorites { defaultFavorites = read.defaults }
        }
    }

    private var shortcutHelp: String {
        if let shortcut = CaptureShortcuts.shared.shortcut(for: .showDropShelf) {
            return "Opens the Drop Shelf beside the pointer (\(shortcut.displayString))"
        }
        return "Opens the Drop Shelf beside the pointer"
    }

    private func quickLook(_ urls: [URL], _ index: Int) {
        guard urls.indices.contains(index) else { return }
        quickLookItems = urls
        quickLookURL = quickLookURL == urls[index] ? nil : urls[index]
    }

    private func openShortcutSettings() { AOMSettingsLink.open(AOMSettingsLink.captureShortcuts) }

    private func refreshFinderPermission() async {
        guard settings.dialogHelper, settings.showsFinderWindows, !PresetManager.isUIPreview else {
            let fixed: FilesFinder.Permission? = PresetManager.isUIPreview ? .granted : nil
            if fixed != finderPermission { finderPermission = fixed }
            return
        }
        let permission = await Task.detached(priority: .utility) { FilesFinder.permission(ask: false) }.value
        if permission != finderPermission { finderPermission = permission }
    }

    // MARK: Disk images

    private var diskImageSection: some View {
        AOMModuleSection("Install from DMG",
                   help: "Right-click a .dmg in Finder, choose Open With, then All of MacOS. AOM mounts the image in the background, finds the app and copies it into Applications. Existing apps ask before replacement.") {
            AOMSettingRow("Install a Mac app", detail: "Use Open With in Finder or choose a disk image here", symbol: "shippingbox") {
                Button("Choose DMG…") {
                    let panel = AOMFilePicker.open(folders: false, multiple: false, types: [UTType(filenameExtension: "dmg") ?? .data])
                    if AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url {
                        DMGQuickInstaller.open(url)
                    }
                }
            }
            AOMToggleRow("Move source DMG to Trash after installation",
                         detail: "Off by default. The DMG is kept if installation fails.",
                         symbol: "trash", isOn: $trashInstalledDMG)
        }
    }

    // MARK: Open and Save dialogs

    private var dialogSection: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMModuleSection("Open and Save Dialogs",
                       help: "When an Open or Save dialog is in front, a panel beside it lists folders. A click presses ⌘⇧G in the dialog, enters the folder's path and presses Return, then checks that the dialog went there.") {
                AOMToggleRow("Show folders beside Open and Save dialogs",
                             detail: "Finder windows, favorites, recent folders and files, and the clipboard's path",
                             symbol: "macwindow.on.rectangle", isOn: $settings.dialogHelper)
                Group {
                    AOMToggleRow("Finder windows", detail: "The folders open in the Finder, front to back", symbol: "macwindow", indent: true,
                                 isOn: $settings.showsFinderWindows)
                    if settings.showsFinderWindows, let permission = finderPermission, permission != .granted {
                        AOMSettingRow(permission == .denied ? "Finder access is turned off" : "Finder access",
                                      detail: finderPermissionDetail(permission), indent: true) {
                            Button(permission == .denied ? "Open Settings" : "Allow…") { allowFinder(permission) }
                        }
                    }
                    AOMToggleRow("Recent folders", detail: "Folders you went to, and where the newest downloads are", symbol: "clock.arrow.circlepath", indent: true,
                                 isOn: $settings.showsRecentFolders)
                    if settings.showsRecentFolders, !settings.hiddenRecents.isEmpty {
                        AOMSettingRow("Hidden from Recent", detail: Self.hiddenRecentsDetail(settings.hiddenRecents), symbol: "eye.slash", indent: true) {
                            Menu("Show Again") {
                                ForEach(settings.hiddenRecents, id: \.self) { path in
                                    Button(FilesPath.abbreviated(path)) { settings.showRecent(path) }
                                }
                                Divider()
                                Button("Show All") { settings.showAllRecents() }
                            }
                            .menuStyle(.aomSoft)
                        }
                    }
                    AOMToggleRow("The clipboard's path", detail: "When the clipboard holds a file or a path to one", symbol: "doc.on.clipboard", indent: true,
                                 isOn: $settings.showsClipboardPath)
                    AOMToggleRow("Recent files", detail: "New downloads and screenshots, to select in an Open dialog", symbol: "doc.badge.clock", indent: true,
                                 isOn: $settings.showsRecentFiles)
                    AOMToggleRow("⌘⌥1 to ⌘⌥9 go to favorites", detail: "While a dialog is in front", symbol: "star", indent: true,
                                 isOn: $settings.favoriteShortcuts)
                }
                .disabled(!settings.dialogHelper)
            }
            DisclosureGroup("See the dialog panel", isExpanded: illustrationBinding) {
                FilesDialogIllustration(active: settings.dialogHelper)
                    .padding(.vertical, AOMSpace.x2)
            }
            .font(AOMFont.callout)
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
        }
    }

    static func hiddenRecentsDetail(_ paths: [String]) -> String {
        let names = paths.prefix(2).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        return paths.count > 2 ? "\(names) and \(paths.count - 2) more" : names
    }

    private func finderPermissionDetail(_ permission: FilesFinder.Permission) -> String {
        switch permission {
        case .denied: return "Allow All of MacOS to control Finder in Privacy & Security › Automation"
        case .notAsked: return "macOS asks once whether All of MacOS may read the Finder's windows"
        case .finderNotRunning: return "The Finder isn't running"
        case .granted, .unknown: return "macOS hasn't answered yet"
        }
    }

    private func allowFinder(_ permission: FilesFinder.Permission) {
        guard permission != .denied else {
            NSWorkspace.shared.open(FilesFinder.automationSettingsURL)
            return
        }
        Task {
            finderPermission = await Task.detached(priority: .userInitiated) { FilesFinder.permission(ask: true) }.value
            if finderPermission == .granted { toast.show("Finder access allowed") }
        }
    }

    // MARK: Favorites

    /// The picker runs a nested event loop: a removed or reordered favorite
    /// must never become a different Relink (or Undo) target.
    static func relinked(_ paths: [String], at index: Int, from expected: String, to replacement: String) -> [String]? {
        guard paths.indices.contains(index), paths[index].utf8.elementsEqual(expected.utf8),
              !paths.contains(replacement) else { return nil }
        var result = paths
        result[index] = replacement
        return result
    }

    private func relinkFavorite(at index: Int, path: String) {
        guard !PresetManager.isUIPreview, !FilesPageSamples.enabled, pageActivity.isActive,
              settings.favorites.indices.contains(index), settings.favorites[index] == path else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false,
                                       message: "Choose where “\((path as NSString).lastPathComponent)” is now.",
                                       prompt: "Relink")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url, pageActivity.isActive else { return }
        let next = FilesPath.key(url.path)
        guard !settings.isFavorite(next) else { toast.show("That folder is already a favorite"); return }
        guard let changed = Self.relinked(settings.favorites, at: index, from: path, to: next) else {
            toast.show("Favorites changed. Choose the missing folder again.")
            return
        }
        settings.favorites = changed
        if selection == .favorite(path) { selection = .favorite(next) }
        toast.show("Relinked to \(FilesPath.abbreviated(next))", action: {
            guard !settings.isFavorite(path),
                  let original = Self.relinked(settings.favorites, at: index, from: next, to: path) else {
                toast.show("Favorites changed. The folder wasn’t replaced.")
                return
            }
            settings.favorites = original
            if selection == .favorite(next) { selection = .favorite(path) }
        })
    }

    private var favoritesSection: some View {
        AOMSection("Favorites", detail: favorites.isEmpty ? nil : "\(favorites.count)",
                   help: "Removing one takes it off this list; the folder and its files stay. The dialog panel lists these folders in this order. With the shortcut option on, ⌘⌥1 goes to the first, ⌘⌥2 to the second and so on.") {
            if favorites.isEmpty {
                AOMInlineEmpty(symbol: "star", message: "No favorites yet. Drag a folder here.")
            }
            ForEach(Array(favorites.enumerated()), id: \.element) { index, path in
                FilesFavoriteRow(path: path, info: favoriteInfo[path] ?? FilesPathInfo(placeholder: path,
                                    exists: !FilesPageSamples.enabled || path != FilesPageSamples.favorites.last),
                                 index: index, count: favorites.count,
                                 shortcut: settings.favoriteShortcuts && index < 9 ? "⌘⌥\(index + 1)" : nil,
                                 selected: selection == .favorite(path), select: { selection = .favorite(path) },
                                 move: {
                                     guard !FilesPageSamples.enabled, pageActivity.isActive,
                                           settings.favorites.indices.contains(index),
                                           settings.favorites[index] == path else { return }
                                     settings.moveFavorite(from: index, to: $0)
                                 },
                                 insert: { folders in insertFavorites(folders, at: index) },
                                 remove: { removeFavorite(path) },
                                 relink: { relinkFavorite(at: index, path: path) })
            }
            HStack(spacing: AOMSpace.x2) {
                Button("Add Folder…") { addFavorite() }
                Spacer()
                Button("Restore Defaults") {
                    // 7.40.2: on ⌘Z too, not only in the 6-second toast.
                    let previous = settings.favorites
                    let change = AOMUndo.change("Restore Default Favorites", undoManager: undoManager,
                                                perform: { settings.resetFavorites() },
                                                revert: { settings.favorites = previous })
                    toast.show("Favorites restored", undoRegistered: true, action: { change.undo() })
                }
                .disabled(FilesPageSamples.enabled || defaultFavorites.map { $0 == settings.favorites } ?? true)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .overlay(alignment: .top) { AOMRowDivider() }
        }
        .dropDestination(for: URL.self) { urls, _ in
            insertFavorites(urls, at: settings.favorites.count)
        }
    }

    /// Adds dropped Finder folders (a file adds its folder) at `index`.
    @discardableResult
    private func insertFavorites(_ urls: [URL], at index: Int) -> Bool {
        guard !FilesPageSamples.enabled else { return false }
        let there = urls.filter(\.isFileURL).compactMap { FilesPath.jumpFolder(for: $0.path) }
        let folders = there.filter { !settings.isFavorite($0.path) }
        guard !folders.isEmpty else {
            // 9.3.1: the drop did nothing, and nothing said why.
            if !there.isEmpty { toast.show(there.count == 1 ? "That folder is already a favorite" : "Those folders are already favorites", tone: .neutral) }
            return false
        }
        var list = settings.favorites
        list.insert(contentsOf: FilesFolderLists.unique(folders.map(\.path)), at: min(index, list.count))
        settings.favorites = list
        toast.show(folders.count == 1 ? "Added “\(FilesPath.displayName(folders[0].path))” to favorites" : "Added \(folders.count) favorites")
        return true
    }

    private func addFavorite() {
        guard !PresetManager.isUIPreview else { return }
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: true, createsFolders: true,
                                       message: "Choose folders for the dialog panel's favorites.", prompt: "Add")
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated { for url in panel.urls { settings.addFavorite(url) } }
        }
        AOMOverlayActivation.beginSheet(panel, handler)
    }

    private func removeFavorite(_ path: String) {
        guard !FilesPageSamples.enabled, let index = settings.favorites.firstIndex(of: path) else { return }
        let restore: @MainActor () -> Void = {
            guard !settings.favorites.contains(path) else { return }
            var list = settings.favorites
            list.insert(path, at: min(index, list.count))
            settings.favorites = list
        }
        let name = favoriteInfo[path]?.name ?? FilesPathInfo(placeholder: path).name
        // 9.3.1: the toast takes back this change, not whatever was done last.
        let change = AOMUndo.change("Remove Favorite", undoManager: undoManager, perform: {
            settings.removeFavorite(path)
        }, revert: restore)
        toast.show("Removed “\(name)” from favorites", undoRegistered: true, action: { change.undo() })
    }

    // MARK: Excluded apps

    private var excludedSection: some View {
        AOMSection("Excluded Apps", detail: settings.excludedApps.isEmpty ? nil : "\(settings.excludedApps.count)",
                   help: "In these apps the dialog panel never appears and shaking a drag doesn't open the shelf.") {
            if settings.excludedApps.isEmpty {
                AOMInlineEmpty(symbol: "app.dashed", message: "Files works in every app.", actionTitle: "Add App…") { addExcludedApp() }
            } else {
                ForEach(Array(settings.excludedApps.enumerated()), id: \.element) { index, bundleID in
                    FilesAppRow(bundleID: bundleID, showsDivider: index > 0) {
                        // 7.40.2: on ⌘Z too, not only in the 6-second toast.
                        let change = AOMUndo.change("Remove Excluded App", undoManager: undoManager,
                                                    perform: { settings.excludedApps.removeAll { $0 == bundleID } },
                                                    revert: { settings.exclude(bundleID) })
                        toast.show("\(AOMAppDisplayName.name(bundleID)) is no longer excluded", undoRegistered: true,
                                   action: { change.undo() })
                    }
                }
                HStack {
                    Button("Add App…") { addExcludedApp() }
                    Spacer()
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
                .overlay(alignment: .top) { AOMRowDivider() }
            }
        }
    }

    private func addExcludedApp() {
        guard !PresetManager.isUIPreview else { return }
        let panel = AOMFilePicker.open(multiple: true, types: [.application], directory: URL(fileURLWithPath: "/Applications"), prompt: "Exclude")
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            MainActor.assumeIsolated {
                for url in panel.urls {
                    if let id = Bundle(url: url)?.bundleIdentifier { settings.exclude(id) }
                }
            }
        }
        AOMOverlayActivation.beginSheet(panel, handler)
    }
}

/// An app in a list: its icon, its name and its bundle identifier, with Remove.
struct FilesAppRow: View {
    let bundleID: String
    var showsDivider = true
    let remove: () -> Void

    var body: some View {
        let name = AOMAppDisplayName.name(bundleID)
        HStack(spacing: AOMSpace.x2) {
            Group {
                if let icon = AppMetadataCache.shared.icon(for: bundleID) {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "app").foregroundStyle(AOMColor.textTertiary)
                }
            }
            .frame(width: AOMIcon.row + AOMSpace.x1, height: AOMIcon.row + AOMSpace.x1)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(AOMFont.body).foregroundStyle(AOMColor.text).lineLimit(1)
                Text(bundleID).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x2)
            AOMIconButton("minus.circle", label: "Stop excluding \(name)", action: remove)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
        .overlay(alignment: .top) { if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset + AOMSpace.x1) } }
        .contextMenu { Button("Remove", role: .destructive, action: remove) }
        .accessibilityElement(children: .contain)
    }
}

/// Observe activity in its own section so a completion while this page is
/// showing its empty state is immediately visible.
private struct FilesActivityArea: View {
    @ObservedObject private var log = FilesActivityLog.shared
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
            if log.entries.isEmpty {
                AOMEmptyState("No file activity yet", systemImage: "clock.arrow.circlepath",
                              message: "File operations started in AOM appear here with their result.") {
                    Button("Back to Workspace", action: onBack)
                }
            } else { FilesActivitySection(log: log) }
        }
    }
}
