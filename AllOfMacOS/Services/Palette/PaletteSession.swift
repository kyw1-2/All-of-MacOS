import AOMCore
import AppKit
import Foundation

/// 9.3.1: one word of an app's Info.plist. Foundation keeps every `Bundle` it
/// has made and what each has read: one stayed for each app the launcher was
/// opened over, and went on giving the version from before an update, by which
/// the app's menus are kept. One is asked only where the file can't be read by
/// itself.
enum PaletteAppInfo {
    static func value(_ key: String, of app: URL) -> String? {
        if let info = CFBundleCopyInfoDictionaryInDirectory(app as CFURL) as? [String: Any], !info.isEmpty { return info[key] as? String }
        return Bundle(url: app)?.object(forInfoDictionaryKey: key) as? String
    }
}

/// What one opening of the ⌘K palette reads: the app that was in front
/// before it (for menu search and Copy Link), that app's menus, the
/// browsers' bookmarks and recent files. Everything starts when the palette
/// opens and stops when it closes; nothing runs while it is closed.
@MainActor
final class PaletteSession: ObservableObject {
    struct TargetApp: Equatable {
        let pid: pid_t
        let name: String
        let bundleID: String?
        let version: String?
        let url: URL?
    }

    enum MenuState {
        case idle
        case loading
        case ready(PaletteMenuSnapshot)
        case failed(PaletteMenuIndex.Failure)
    }

    @Published private(set) var target: TargetApp?
    @Published private(set) var menu: MenuState = .idle
    @Published private(set) var bookmarks: [PaletteBookmark] = []
    @Published private(set) var safariAccess: PaletteBookmarkLoader.SafariAccess = .readable
    /// Folder favorites whose folder isn't there any more, by path.
    @Published private(set) var goneFolders: Set<String> = []
    private var tasks: [Task<Void, Never>] = []

    /// The most recently active app other than AOM.
    static func previousApp() -> NSRunningApplication? {
        let own = ProcessInfo.processInfo.processIdentifier
        for pid in AppActivationHistory.shared.recentPIDs() where pid != own {
            if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, app.activationPolicy == .regular {
                return app
            }
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own,
           front.activationPolicy == .regular {
            return front
        }
        return nil
    }

    func begin(frontApp: NSRunningApplication? = nil) {
        if PresetManager.isUIPreview {
            loadPreviewSamples()
            return
        }
        guard !AOMSupportDirectory.isRunningTests else { return }
        if let app = frontApp ?? Self.previousApp() {
            let version = app.bundleURL.flatMap { PaletteAppInfo.value("CFBundleShortVersionString", of: $0) }
            let target = TargetApp(pid: app.processIdentifier, name: app.localizedName ?? "App", bundleID: app.bundleIdentifier,
                                   version: version, url: app.bundleURL)
            self.target = target
        }
    }

    /// The menus and bookmarks that typing finds. 9.2: read with the first
    /// letter or ↓, not each time the launcher opened: collapsed, it shows
    /// none of them, and most openings end without a search.
    func readSources() {
        guard tasks.isEmpty, !PresetManager.isUIPreview, !AOMSupportDirectory.isRunningTests else { return }
        if let target {
            // Shown again as it was, its menus stay until they are read again.
            if menuSnapshot == nil { menu = .loading }
            let read = Task.detached(priority: .userInitiated) {
                PaletteMenuIndex.shared.snapshot(pid: target.pid, appName: target.name, bundleID: target.bundleID,
                                                 version: target.version)
            }
            // Ended with the launcher, not up to a second and a half later.
            tasks.append(Task { [weak self] in
                let result = await withTaskCancellationHandler { await read.value } onCancel: { read.cancel() }
                guard let self, !Task.isCancelled else { return }
                switch result {
                case .success(let snapshot): self.menu = .ready(snapshot)
                case .failure(let failure): self.menu = .failed(failure)
                }
            })
        }
        tasks.append(Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { PaletteBookmarkLoader.shared.load() }.value
            guard let self, !Task.isCancelled else { return }
            self.bookmarks = snapshot.bookmarks
            self.safariAccess = snapshot.safari
        })
        // Asked once and in the background: a favorite on a network volume
        // that is away takes seconds to say no, and each letter asked again.
        let favorites = PaletteFolderFavorites.shared.items
        guard !favorites.isEmpty else { return }
        tasks.append(Task { [weak self] in
            let gone = await Task.detached(priority: .userInitiated) { Set(favorites.filter { !$0.exists }.map(\.path)) }.value
            guard let self, !Task.isCancelled, gone != self.goneFolders else { return }
            self.goneFolders = gone
        })
    }

    func end() {
        tasks.forEach { $0.cancel() }
        tasks.removeAll()
    }

    var menuSnapshot: PaletteMenuSnapshot? {
        if case .ready(let snapshot) = menu { return snapshot }
        return nil
    }

    // MARK: Actions (the palette has closed when these run)

    /// Activates the app the item belongs to and chooses the item.
    func choose(_ item: PaletteMenuItem) {
        guard let snapshot = menuSnapshot, let target else { return }
        guard !PresetManager.isUIPreview else { return }
        let app = NSRunningApplication(processIdentifier: target.pid)
        app?.activate(options: [])
        Task.detached(priority: .userInitiated) {
            // 9.5.3: until the app is in front and has its window back, not
            // 0.18 s each time. The launcher leaves it in front as a rule.
            try? await Task.sleep(for: .milliseconds(50))
            for _ in 0..<13 {
                guard let app, await !ClipboardStackPasteMonitor.isFrontmost(app) else { break }
                try? await Task.sleep(for: .milliseconds(10))
            }
            let result = PaletteMenuIndex.shared.press(item, in: snapshot)
            guard result != .success else { return }
            await MainActor.run {
                GestureHUD.shared.show(title: "Couldn't Choose “\(item.title)”",
                                       detail: "Because \(PaletteMenuIndex.failureReason(result)).")
            }
        }
    }

    /// Copies a link to the item in front of the palette (a tab, files, a
    /// message, a document or the app).
    func copyLink(style: PaletteLinkFormat.Style) {
        guard let target, !PresetManager.isUIPreview else {
            GestureHUD.shared.show(title: "No Item to Link", detail: "Open a page, a file or a message first.")
            return
        }
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                await PaletteLinkResolver.resolve(pid: target.pid, bundleID: target.bundleID, appName: target.name,
                                                  appURL: target.url)
            }.value
            guard !outcome.links.isEmpty, PaletteLinkFormat.write(outcome.links, style: style) else {
                GestureHUD.shared.show(title: "Couldn't Copy a Link", detail: outcome.note.map { "Because \($0)." })
                return
            }
            let what = outcome.links.count == 1 ? "“\(outcome.links[0].title)”" : "\(outcome.links.count) items"
            let detail = [what, outcome.note.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
            GestureHUD.shared.show(title: style == .plainURL ? "Copied URL" : "Copied Link", detail: detail)
        }
    }

    // MARK: Preview

    /// Isolated screenshots show made-up menus, bookmarks and files, never
    /// the user's.
    private func loadPreviewSamples() {
        target = TargetApp(pid: 0, name: "Safari", bundleID: "com.apple.Safari", version: nil,
                           url: URL(fileURLWithPath: "/Applications/Safari.app"))
        let nodes = [
            PaletteMenuNode(title: "File", children: [
                PaletteMenuNode(title: "New Window", commandCharacter: "N"),
                PaletteMenuNode(title: "New Private Window", commandCharacter: "N", commandModifiers: 1),
                PaletteMenuNode(title: "Export", children: [PaletteMenuNode(title: "Export as PDF…")]),
                PaletteMenuNode(title: "Print…", commandCharacter: "P"),
            ]),
            PaletteMenuNode(title: "Edit", children: [
                PaletteMenuNode(title: "Copy", commandCharacter: "C"),
                PaletteMenuNode(title: "Paste and Match Style", commandCharacter: "V", commandModifiers: 3),
            ]),
            PaletteMenuNode(title: "View", children: [
                PaletteMenuNode(title: "Show Tab Overview", commandCharacter: "\\", commandModifiers: 1),
                PaletteMenuNode(title: "Enter Full Screen", commandCharacter: "F", commandModifiers: 4),
            ]),
            PaletteMenuNode(title: "History", children: [PaletteMenuNode(title: "Show All History", commandCharacter: "Y")]),
            PaletteMenuNode(title: "Bookmarks", children: [
                PaletteMenuNode(title: "Add Bookmark…", commandCharacter: "D"),
                PaletteMenuNode(title: "Edit Bookmarks", commandCharacter: "B", commandModifiers: 2),
            ]),
        ]
        let items = PaletteMenuFlattener.flatten(nodes).map(\.item)
        menu = .ready(PaletteMenuSnapshot(pid: 0, appName: "Safari", bundleID: "com.apple.Safari", version: nil,
                                          items: items, elements: [:], readAt: Date()))
        let chrome = PaletteBrowser.chromiumFamily[0]
        func sample(_ title: String, _ url: String, _ folder: [String], _ browser: PaletteBrowser, _ profile: String?) -> PaletteBookmark {
            PaletteBookmark(id: url, title: title, url: URL(string: url)!, folder: folder, browser: browser,
                            profileDirectory: browser.isChromium ? "Default" : nil, profileName: profile)
        }
        bookmarks = [
            sample("University of Seoul Portal", "https://portal.uos.ac.kr/", ["Favorites", "School"], .safari, nil),
            sample("GitHub", "https://github.com/", ["Bookmarks bar"], chrome, "Work"),
            sample("Swift Forums", "https://forums.swift.org/", ["Bookmarks bar", "Dev"], chrome, "Work"),
            sample("Naver", "https://www.naver.com/", ["Bookmarks bar"], chrome, "Personal"),
        ]
        safariAccess = .readable
    }
}
