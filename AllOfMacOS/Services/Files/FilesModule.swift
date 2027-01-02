import AOMCore
import AppKit
import Combine

/// Files (3.4): the Open and Save dialog helper (Default Folder X), the Drop
/// Shelf (Dropover, Yoink) and recent downloads and screenshots.
/// `AOMProductivityModules` calls `start()` once at launch and
/// `statusMenuItems()` for each status-menu click; the hotkey, the status menu
/// and Workspace call `showShelf()`.
@MainActor
enum FilesModule {
    private static var started = false
    private static var cancellables: Set<AnyCancellable> = []
    private static var observers: [NSObjectProtocol] = []
    /// Set after Downloads was read once, so later launches may read it again
    /// for the Workspace count without a first-time privacy prompt at launch.
    static let downloadsReadKey = "AOMFilesDownloadsRead"

    static func connectFileMoves() {
        FilesTransfer.onMoves = { moves in
            FilesShelfStore.shared.follow(moves)
            CaptureHistory.shared.follow(moves)
            ClipboardStore.shared.follow(moves)
            ItemLinks.shared.follow(moves)
            AOMJobs.shared.follow(moves)
            FilesActivityLog.shared.follow(moves)
            let recent = FilesRecentModel.shared
            if recent.loaded, moves.lazy.flatMap(\.individualMoves).contains(where: { move in
                [move.from, move.to].contains {
                    let folder = $0.deletingLastPathComponent().path
                    return folder == recent.downloadsFolder.path || folder == recent.screenshotFolder.path
                }
            }) { recent.refresh() }
        }
    }

    /// Called once at launch (never in UI previews or unit tests). Starts only
    /// what the saved settings turn on.
    static func start() {
        guard !started else { return }
        started = true
        connectFileMoves()
        FilesDialogHelper.shared.suspended = false
        let settings = FilesSettings.shared
        settings.didChange
            .debounce(for: .milliseconds(80), scheduler: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { applySettings() } }
            .store(in: &cancellables)
        FilesShakeMonitor.shared.onShake = { point in FilesShelfPanelController.shared.show(at: point) }
        FilesDialogHelper.shared.onChange = { publishStatus() }
        FilesRecentModel.shared.onChange = {
            if FilesRecentModel.shared.downloadsReadable { settings.defaults.set(true, forKey: downloadsReadKey) }
            publishStatus()
        }
        for name in [PermissionWatchdog.accessibilityRecovered, PermissionWatchdog.accessibilityLost] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { applySettings() }
            })
        }
        AOMModuleStatusBoard.files.setOn = { on in
            settings.dialogHelper = on
            settings.shakeOpensShelf = on
        }
        _ = FilesShelfPanelController.shared
        applySettings()
        if settings.defaults.bool(forKey: downloadsReadKey) { FilesRecentModel.shared.refreshDownloads {} }
    }

    /// 7.3 (module switch, the Codex report's pilot): everything start()
    /// set up goes — settings and permission observers, the dialog helper,
    /// the shake monitor and its callback (a late shake can't reopen the
    /// shelf), the shelf panel. The saved options stay for the next start.
    static func stop() {
        guard started else { return }
        started = false
        cancellables.removeAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        FilesShakeMonitor.shared.onShake = nil
        FilesShakeMonitor.shared.stop()
        FilesDialogHelper.shared.suspended = true
        FilesDialogHelper.shared.refresh()
        FilesDialogHelper.shared.onChange = nil
        FilesRecentModel.shared.onChange = nil
        FilesShelfPanelController.shared.hide()
        AOMModuleStatusBoard.files.setOn = nil
        let status = AOMModuleStatusBoard.files
        status.isOn = false
        status.detail = "Turned off in Settings › Modules"
        status.attention = nil
    }

    /// Shows the Drop Shelf beside the pointer (hotkey, menus, Workspace).
    static func showShelf() {
        guard AOMModuleSwitches.shared.allows(.files) else { return }
        FilesShelfPanelController.shared.show()
    }

    /// This module's items in the status menu's Productivity section.
    static func statusMenuItems() -> [NSMenuItem] {
        let shelf = QuickAccessMenuAction.item("Show Drop Shelf", symbol: "tray.and.arrow.down") {
            MainActor.assumeIsolated { FilesModule.showShelf() }
        }
        shelf.toolTip = "Opens the Drop Shelf, a place to hold files while you switch apps or desktops"
        let recent = NSMenuItem(title: "Recent Downloads", action: nil, keyEquivalent: "")
        recent.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
        let submenu = NSMenu(title: "Recent Downloads")
        submenu.delegate = FilesRecentDownloadsMenu.shared
        // One placeholder so the arrow shows; the delegate fills it on open.
        submenu.addItem(NSMenuItem(title: "Loading…", action: nil, keyEquivalent: ""))
        recent.submenu = submenu
        return [shelf, recent]
    }

    /// Opens the Files page in the main window.
    static func openPage() {
        AppDelegate.current?.showMainWindow(on: .files)
    }

    /// Starts and stops the parts the settings turn on.
    static func applySettings() {
        guard started else { return }
        let settings = FilesSettings.shared
        FilesDialogHelper.shared.refresh()
        if PresetManager.isUIPreview || PresetManager.isRunningTests {
            FilesShakeMonitor.shared.stop()
        } else {
            FilesShakeMonitor.shared.configure(shake: settings.shakeOpensShelf, shift: settings.shiftOpensShelf,
                                               edge: settings.edgeOpensShelf, sensitivity: settings.sensitivity,
                                               isExcluded: { settings.isExcluded($0) })
        }
        publishStatus()
    }

    /// Writes the live summary for Workspace and the sidebar.
    static func publishStatus() {
        let settings = FilesSettings.shared
        let status = AOMModuleStatusBoard.files
        let shelfCount = FilesShelfStore.shared.items.count
        let recent = FilesRecentModel.shared
        let summary = statusSummary(dialogHelper: settings.dialogHelper, shake: settings.shakeOpensShelf || settings.shiftOpensShelf || settings.edgeOpensShelf,
                                    needsAccessibility: settings.dialogHelper && !AXIsProcessTrusted(),
                                    shelfCount: shelfCount, downloadsToday: recent.loaded ? recent.downloadsToday : nil)
        if status.isOn != summary.isOn { status.isOn = summary.isOn }
        if status.count != summary.count { status.count = summary.count }
        if status.unit != summary.unit { status.unit = summary.unit }
        if status.detail != summary.detail { status.detail = summary.detail }
        if status.attention != summary.attention { status.attention = summary.attention }
    }

    struct StatusSummary: Equatable {
        var isOn: Bool
        var count: Int?
        var unit: String
        var detail: String
        var attention: String?
    }

    /// The tile's values from the module's state (pure, unit-tested).
    static func statusSummary(dialogHelper: Bool, shake: Bool, needsAccessibility: Bool,
                              shelfCount: Int, downloadsToday: Int?) -> StatusSummary {
        let detail: String
        switch (dialogHelper, shake) {
        case (true, true): detail = "Dialog helper and shake to open the shelf"
        case (true, false): detail = "Folders beside Open and Save dialogs"
        case (false, true): detail = "Shake while dragging opens the shelf"
        case (false, false): detail = "Dialog helper and shake are off"
        }
        var summary = StatusSummary(isOn: dialogHelper || shake, count: nil, unit: "", detail: detail,
                                    attention: needsAccessibility ? "Needs Accessibility for Open and Save dialogs" : nil)
        if shelfCount > 0 {
            summary.count = shelfCount
            summary.unit = shelfCount == 1 ? "item on the shelf" : "items on the shelf"
        } else if let downloadsToday {
            summary.count = downloadsToday
            summary.unit = downloadsToday == 1 ? "download today" : "downloads today"
        }
        return summary
    }
}

/// Fills the status menu's Recent Downloads when it opens (not when the
/// status menu opens), so Downloads is read only when someone looks. 9.2
/// (re-review 10-31): with what is known, and again once Downloads was read,
/// away from the main thread; the menu waited for a folder of any size.
@MainActor
final class FilesRecentDownloadsMenu: NSObject, NSMenuDelegate {
    static let shared = FilesRecentDownloadsMenu()

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
        let model = FilesRecentModel.shared
        let shown = model.found
        model.refreshDownloads { [weak menu] in
            if model.downloadsReadable { FilesSettings.shared.defaults.set(true, forKey: FilesModule.downloadsReadKey) }
            if let menu, model.found != shown { self.fill(menu) }
        }
    }

    private func fill(_ menu: NSMenu) {
        menu.removeAllItems()
        let model = FilesRecentModel.shared
        let files = model.downloads.prefix(10)
        if files.isEmpty {
            let title = !model.downloadsRead ? "Reading Downloads…" : model.downloadsReadable ? "No Recent Downloads" : "Downloads Can't Be Read"
            let empty = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            empty.isEnabled = false
            if model.downloadsRead, !model.downloadsReadable {
                empty.toolTip = "Allow All of MacOS to read the Downloads folder in System Settings › Privacy & Security › Files and Folders"
            }
            menu.addItem(empty)
        }
        for file in files {
            let url = file.url
            let item = QuickAccessMenuAction.item(file.name, symbol: nil) {
                MainActor.assumeIsolated { _ = FilesFileActions.open([url]) }
            }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            item.toolTip = "\(FilesPath.abbreviated(url.path)) · added \(AOMRelativeTime.string(file.added).lowercased())"
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let folder = model.downloadsFolder
        menu.addItem(QuickAccessMenuAction.item("Show Downloads in Finder", symbol: nil) {
            MainActor.assumeIsolated { _ = NSWorkspace.shared.open(folder) }
        })
        menu.addItem(QuickAccessMenuAction.item("Open Files…", symbol: nil) {
            MainActor.assumeIsolated { FilesModule.openPage() }
        })
    }
}
