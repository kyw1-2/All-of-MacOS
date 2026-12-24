import AOMCore
import AppKit
import Combine
import UniformTypeIdentifiers

/// One-shot requests for the System Tools page (aom://open-free-up-space).
/// 7.29: the 6.5 uninstall request left — ⌘K runs its own Uninstall flow
/// (PaletteUninstallFlow) and nothing called it any more.
@MainActor
final class SystemToolsRequests: ObservableObject {
    static let shared = SystemToolsRequests()
    @Published private(set) var pendingFreeUpSpace = false

    func requestFreeUpSpace() { pendingFreeUpSpace = true }
    func takeFreeUpSpace() -> Bool {
        defer { pendingFreeUpSpace = false }
        return pendingFreeUpSpace
    }

    /// 8.17 (U06): the Trash watcher's Review… — the leftovers of an app
    /// that went to the Trash outside AOM.
    @Published private(set) var pendingTrashedApp: UninstallSentinel.Offer?
    func requestTrashedAppReview(_ offer: UninstallSentinel.Offer) { pendingTrashedApp = offer }
    func takeTrashedApp() -> UninstallSentinel.Offer? {
        defer { pendingTrashedApp = nil }
        return pendingTrashedApp
    }
}

/// The app uninstaller: choose an app (or drop one on the tile), quit it
/// after asking if it is running, then review it with its leftovers grouped
/// by folder.
extension SystemToolsModel {
    /// Choose an app (or take one dropped on the tile), quit it after asking
    /// if it is running, then review it with its leftovers grouped by folder.
    func reviewUninstall(_ dropped: URL?) {
        let app: URL
        if let dropped {
            app = dropped
        } else {
            let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"),
                                           message: "Choose an app. You'll see it with its leftovers before anything moves to the Trash.",
                                           prompt: "Review")
            guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
            app = url
        }
        guard !self.running.contains(.uninstall) else { return }
        let bundleID: String
        do { bundleID = try CleanupTools.uninstallIdentity(for: app).id }
        catch { fail(.uninstall, error); return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard !running.isEmpty else { reviewUninstall(app); return }
        let target = app.resolvingSymlinksInPath().standardizedFileURL
        guard running.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == target.path }) else {
            fail(.uninstall, "Another Copy Is Running", "Quit the other copy before reviewing shared app data.")
            return
        }
        let name = running.first?.localizedName ?? app.deletingPathExtension().lastPathComponent
        guard confirm("Quit \(name) First?", "\(name) is open. AOM asks it to quit the normal way (it can still ask to save), then shows what would move to the Trash.",
                      button: "Quit and Review", destructive: false) else { return }
        running.forEach { $0.terminate() }
        self.running.insert(.uninstall)
        waitForQuit(running, app: app, name: name, triesLeft: 20)
    }

    private func waitForQuit(_ apps: [NSRunningApplication], app: URL, name: String, triesLeft: Int) {
        if apps.allSatisfy(\.isTerminated) {
            running.remove(.uninstall)
            reviewUninstall(app)
        } else if triesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.waitForQuit(apps, app: app, name: name, triesLeft: triesLeft - 1) }
        } else {
            running.remove(.uninstall)
            fail(.uninstall, "\(name) Didn't Quit", "\(name) is still open. Answer its save dialog if it shows one, then try again. Nothing was moved.")
        }
    }

    private func reviewUninstall(_ app: URL) {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        runInBackground(.uninstall, { try CleanupTools.uninstallReview(for: app, library: library) }) { review in
            let name = app.deletingPathExtension().lastPathComponent
            let nameOnly = review.items.count - review.preselected.count
            self.cleanupTool = .uninstall
            self.cleanupReview = CleanupReview(
                title: "Uninstall \(name)",
                detail: "The app and the files it left in ~/Library, by folder. Files named with its bundle ID are checked"
                    + (nameOnly > 0 ? "; \(nameOnly) that only share its name are not, because other apps may use them" : "")
                    + ". Everything goes to the Trash, so Finder's Put Back works."
                    + (AOMPermission.fullDiskAccessGranted == false
                       ? " Full Disk Access is off for All of MacOS, so some leftovers in protected folders may stay behind (System Settings › Privacy & Security › Full Disk Access)."
                       : ""),
                candidates: review.items, selected: review.preselected, groupsByNote: true, safeDefault: true,
                hints: Dictionary(uniqueKeysWithValues: review.nameOnly.map { ($0, "Matches the app's name only; check it if it's this app's") }),
                uninstallTarget: (app, review.bundleID))
        }
    }

    /// 8.17 (U06): the Uninstall tile's menu. Choose an App… is the old
    /// action; the rest is the Trash watcher (off until turned on) and the
    /// apps it saw lately.
    func uninstallMenu() {
        let watcher = UninstallSentinelWatcher.shared
        // 9.3.1: looks again when it couldn't read the Trash: with Full Disk
        // Access given since, the menu went on asking for it.
        watcher.refresh()
        let menu = NSMenu()
        menu.addItem(SystemToolMenuItem(title: "Choose an App…") { self.reviewUninstall(nil) })
        menu.addItem(.separator())
        let toggle = SystemToolMenuItem(title: "Offer Cleanup When an App Goes to the Trash") {
            if !watcher.isEnabled {
                guard self.confirm("Watch the Trash?",
                                   "When an app is moved to the Trash outside AOM (Finder, Launchpad), AOM looks at your Trash folder and offers, once, to review what the app left in ~/Library. Nothing is deleted without your review. Reading the Trash needs Full Disk Access; nothing leaves this Mac.",
                                   button: "Turn On", destructive: false) else { return }
            }
            watcher.setEnabled(!watcher.isEnabled)
            self.succeed(.uninstall, watcher.status.line)
        }
        toggle.state = watcher.isEnabled ? .on : .off
        menu.addItem(toggle)
        let status = NSMenuItem(title: watcher.status.line, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        if watcher.status == .trashUnreadable {
            menu.addItem(SystemToolMenuItem(title: "Open Full Disk Access Settings…") {
                NSWorkspace.shared.open(PaletteBookmarkOpener.fullDiskAccessURL)
            })
        }
        let recent = watcher.state.recent
        if !recent.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "Recently Trashed", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for offer in recent {
                let title: String
                switch offer.outcome {
                case .nothingLeft: title = "\(offer.name) — nothing left behind"
                case .unsigned: title = "\(offer.name) — not offered: its signature couldn't be checked"
                case .ignored: title = "\(offer.name) — ignored"
                default: title = "\(offer.name) — \(offer.summary)"
                }
                if offer.outcome == .nothingLeft || offer.outcome == .unsigned {
                    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    item.isEnabled = false
                    menu.addItem(item)
                } else if offer.outcome == .ignored {
                    menu.addItem(SystemToolMenuItem(title: title + " (Offer Again)") { watcher.unignore(offer.bundleID) })
                } else {
                    menu.addItem(SystemToolMenuItem(title: title + "…") { self.reviewTrashedApp(offer) })
                }
            }
            menu.addItem(SystemToolMenuItem(title: "Clear This List") { watcher.clearRecent() })
        }
        popUp(menu)
    }

    /// The leftovers of an app already in the Trash: the uninstaller's
    /// review, grouped by folder, with nothing checked. Cancel moves nothing.
    func reviewTrashedApp(_ offer: UninstallSentinel.Offer) {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        runInBackground(.uninstall, {
            CleanupTools.leftoverScan(bundleID: offer.bundleID, appName: offer.name, library: library)
        }) { scan in
            guard !scan.matches.isEmpty else {
                self.succeed(.uninstall, "\(offer.name) has nothing left in ~/Library.")
                return
            }
            let nameOnly = scan.matches.filter { $0.kind == .name }.map(\.candidate.id)
            var notes: [String] = []
            if CleanupTools.isInstalledOrRunning(offer.bundleID) {
                notes.append("\(offer.name) is installed or open again, so these files may still be in use.")
            }
            if !scan.unreadable.isEmpty {
                notes.append("Not read: \(scan.unreadable.joined(separator: ", ")).")
            }
            if AOMPermission.fullDiskAccessGranted == false {
                notes.append("Full Disk Access is off for All of MacOS, so some leftovers in protected folders may not be listed.")
            }
            self.cleanupTool = .uninstall
            self.cleanupReview = CleanupReview(
                title: "Leftovers of \(offer.name)",
                detail: "\(offer.name) went to the Trash. These are the files it left in ~/Library, by folder. Nothing is checked: check what you want gone, then choose Move to Trash. Finder's Put Back works for everything moved."
                    + (notes.isEmpty ? "" : " " + notes.joined(separator: " ")),
                candidates: scan.matches.map(\.candidate), selected: [], groupsByNote: true, safeDefault: true,
                hints: Dictionary(uniqueKeysWithValues: nameOnly.map { ($0, "Matches the app's name only; check it if it's this app's") }))
        }
    }
}
