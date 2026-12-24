import AppKit
import FinderSync

/// AOM's items in Finder's right-click menu (9.4). It does none of the work: it
/// reads AOM's plan, and hands what was chosen to AOM in the background. While
/// the plan is off or missing Finder's menu is as it was.
@objc(FinderMenu)
final class FinderMenu: FIFinderSync {
    /// Finder gives an item back by its tag only.
    private var requests: [FinderMenuRequest] = []

    override init() {
        super.init()
        // Every folder: the menu belongs to Finder, not to one place.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
    }

    override func menu(for kind: FIMenuKind) -> NSMenu? {
        guard kind == .contextualMenuForItems || kind == .contextualMenuForContainer, let plan = FinderMenuPlan.read(), plan.isOn else { return nil }
        let controller = FIFinderSyncController.default()
        let files = kind == .contextualMenuForItems ? controller.selectedItemURLs() ?? [] : []
        let place = FinderMenuPlan.Place(files: files, folder: controller.targetedURL())
        requests = []
        let menu = NSMenu(title: "")
        for item in plan.shown(at: place) {
            let paths = place.files.map(\.path), folder = place.folder?.path
            func request(_ choice: String? = nil) -> FinderMenuRequest { FinderMenuRequest(item: item, files: paths, folder: folder, choice: choice) }
            switch item {
            case .newFile:
                let kinds = plan.fileTypes
                if kinds.count == 1 {
                    menu.addItem(entry("New .\(kinds[0]) File", item.symbol, request(kinds[0])))
                } else {
                    menu.addItem(submenu(item, kinds.map { entry(".\($0)", nil, request($0)) }))
                }
            case .copyTo, .moveTo:
                menu.addItem(submenu(item, plan.folders.prefix(FinderMenuPlan.mostFolders).map { path in
                    entry(FileManager.default.displayName(atPath: path), nil, request(path))
                }))
            case .terminal: menu.addItem(entry("Open in \(plan.terminalName)", item.symbol, request()))
            case .copyPath, .compress, .annotate: menu.addItem(entry(item.title, item.symbol, request()))
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func entry(_ title: String, _ symbol: String?, _ request: FinderMenuRequest) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.tag = requests.count
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        requests.append(request)
        return item
    }

    private func submenu(_ item: FinderMenuPlan.Item, _ entries: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        let menu = NSMenu(title: item.title)
        entries.forEach(menu.addItem)
        parent.submenu = menu
        return parent
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard requests.indices.contains(sender.tag), let key = FinderMenuPlan.key(), let link = requests[sender.tag].link(key: key) else { NSSound.beep(); return }
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        quietly.addsToRecentItems = false
        // AOM, and not whatever else says it opens these links: the app this is inside of.
        let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        NSWorkspace.shared.open([link], withApplicationAt: app, configuration: quietly) { _, error in
            if error != nil { NSWorkspace.shared.open(link, configuration: quietly) }
        }
    }
}
