import AOMCore
import AppKit
import SwiftUI

/// Installed applications for the palette's launcher results.
///
/// 7.37 (F3): one complete, read-only snapshot — the apps, every path each
/// is known by (its own and the one its symlink points to), its comparable
/// key and bundle ID — is built off the main thread. Typing only reads the
/// last complete snapshot: no folder listing, no symlink resolution, no
/// Info.plist. A missing or stale snapshot starts one background refresh
/// (never two at once) and the palette rebuilds its rows when it lands
/// (`didRefresh`); until then commands and running apps show on their own.
enum PaletteApplications {
    struct App: Equatable {
        let name: String
        let url: URL
        /// Its Korean names (`PaletteAppNames`).
        var others: [String] = []
    }

    struct Snapshot {
        let apps: [App]
        /// Name → Korean names, so a search through many clips looks each up once.
        let others: [String: [String]]
        /// Standardized paths of the listed apps and the paths their symlinks point to.
        let known: Set<String>
        /// `url.path` → `PaletteAppControl.installedKey` (the resolved path).
        let keys: [String: String]
        /// `url.path` → bundle identifier.
        let bundleIDs: [String: String]
        let at: Date

        /// Reads the disk (symlinks, Info.plists): background only.
        init(apps: [App], at: Date = Date()) {
            var known = Set<String>(), keys: [String: String] = [:], bundleIDs: [String: String] = [:]
            for app in apps {
                let resolved = app.url.resolvingSymlinksInPath().standardizedFileURL.path
                known.insert(app.url.standardizedFileURL.path)
                known.insert(resolved)
                keys[app.url.path] = resolved
                if let id = PaletteApplications.readBundleID(app.url) { bundleIDs[app.url.path] = id }
            }
            self.init(apps: apps, known: known, keys: keys, bundleIDs: bundleIDs, at: at)
        }

        /// The same apps, looked at again just now.
        func seen(at date: Date) -> Snapshot {
            Snapshot(apps: apps, known: known, keys: keys, bundleIDs: bundleIDs, at: date)
        }

        func lists(theSameAs other: Snapshot) -> Bool {
            apps == other.apps && keys == other.keys && bundleIDs == other.bundleIDs
        }

        /// The same snapshot without one app (after it was uninstalled).
        func removing(_ url: URL) -> Snapshot {
            Snapshot(apps: apps.filter { $0.url.standardizedFileURL.path != url.standardizedFileURL.path },
                     known: known, keys: keys, bundleIDs: bundleIDs, at: at)
        }

        private init(apps: [App], known: Set<String>, keys: [String: String], bundleIDs: [String: String], at: Date) {
            self.apps = apps
            others = Dictionary(apps.map { ($0.name, $0.others) }, uniquingKeysWith: { first, _ in first })
            self.known = known
            self.keys = keys
            self.bundleIDs = bundleIDs
            self.at = at
        }
    }

    /// Posted on the main thread when a new snapshot is ready.
    static let didRefresh = Notification.Name("AOMPaletteApplicationsDidRefresh")
    /// A snapshot is used this long before a search refreshes it.
    static let lifetime: TimeInterval = 300
    /// Opening the launcher refreshes a snapshot older than this.
    static let openRefreshAge: TimeInterval = 60

    static let lock = NSLock()
    private static var snapshot: Snapshot?
    /// The folders the snapshot was read from, as they were (`FolderStamps`).
    private static var readFolders: FolderStamps = [:]
    // A refresh can coalesce a second pass; the group leaves only after the
    // complete sequence. Waiting never holds this lock or polls the disk.
    private static let activeReads = DispatchGroup()
    static func whenIdle(_ ready: @escaping @Sendable () -> Void) {
        activeReads.notify(queue: .main, execute: ready)
    }
    private static var refreshing = false
    private static var refreshAgain = false
    private static var bundleIDCache: [String: String?] = [:]
    /// Scans finished (tests).
    private(set) static var scans = 0
    /// A scan is running (tests).
    static var isRefreshing: Bool {
        lock.lock()
        defer { lock.unlock() }
        return refreshing
    }
    /// What a refresh lists; tests pass a slow or counting one.
    static var scanner: @Sendable () -> (apps: [App], folders: FolderStamps) = { read(folders) }
    /// Each folder's path and what it was like before it was read. An app
    /// added, removed, renamed or replaced by its update changes its folder.
    typealias FolderStamps = [String: String]

    static var folders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } + [home.appendingPathComponent("Applications", isDirectory: true)]
    }

    /// The last complete snapshot, or nil before the first scan finished.
    /// Never touches the disk; a missing or stale one starts a refresh.
    static func current(now: Date = Date()) -> Snapshot? {
        lock.lock()
        let snapshot = self.snapshot
        lock.unlock()
        if snapshot.map({ now.timeIntervalSince($0.at) >= lifetime }) ?? true { refresh() }
        return snapshot
    }

    /// The installed apps of the last complete snapshot (empty before the first).
    static func all(now: Date = Date()) -> [App] {
        current(now: now)?.apps ?? []
    }

    /// The snapshot's apps plus running apps outside it, each copy once —
    /// string work only, safe while typing.
    static func listed(running: [URL], now: Date = Date()) -> [App] {
        guard let snapshot = current(now: now) else { return merged([], running: running, known: []) }
        return merged(snapshot.apps, running: running, known: snapshot.known)
    }

    /// The Korean names of an app known only by its name (a window's owner).
    static func others(named name: String) -> [String] {
        lock.lock()
        let listed = snapshot?.others[name]
        lock.unlock()
        return listed ?? PaletteAppNames.others(name)
    }

    /// A list of apps filtered by a name: English, Korean ("크롬"), or its identifier.
    static func isCalled(_ name: String, id: String = "", _ query: String) -> Bool {
        if name.localizedStandardContains(query) || id.localizedStandardContains(query) { return true }
        return PaletteAppNames.isKorean(query) && others(named: name).contains { $0.localizedStandardContains(query) }
    }

    /// Opening the launcher: a snapshot older than a minute is read again
    /// in the background (an app installed meanwhile shows up).
    static func prewarm(now: Date = Date()) {
        lock.lock()
        let age = snapshot.map { now.timeIntervalSince($0.at) }
        lock.unlock()
        if age.map({ $0 >= openRefreshAge }) ?? true { refresh() }
    }

    /// Starts one background scan unless one runs; `again` (after an
    /// uninstall) scans once more after a scan that may have read the
    /// folders before the change.
    static func refresh(again: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if refreshing {
            if again { refreshAgain = true }
            return
        }
        refreshing = true
        activeReads.enter()
        DispatchQueue.global(qos: .utility).async { runRefresh() }
    }

    private static func runRefresh() {
        lock.lock()
        let last = snapshot, folders = readFolders
        lock.unlock()
        // 9.2 (re-review 06-12): with the folders as they were, their apps
        // are too; each opening read every Info.plist again.
        let fresh = last != nil && !folders.isEmpty && folders.allSatisfy { stamp($0.key) == $0.value } ? nil : scanner()
        let read = fresh.map { Snapshot(apps: $0.apps) }
        lock.lock()
        let changed = read.map { read in !(snapshot.map(read.lists(theSameAs:)) ?? false) } ?? false
        if let fresh, let read {
            snapshot = read
            readFolders = fresh.folders
            scans += 1
        } else {
            snapshot = snapshot?.seen(at: Date())
        }
        let again = refreshAgain
        refreshAgain = false
        refreshing = again
        lock.unlock()
        if changed { DispatchQueue.main.async { NotificationCenter.default.post(name: didRefresh, object: nil) } }
        if again { runRefresh() } else { activeReads.leave() }
    }

    /// 6.7: after an uninstall the list is read again. 7.37: the removed app
    /// leaves the list at once, and the read runs in the background.
    static func invalidate(removing url: URL? = nil) {
        lock.lock()
        if let url, let current = snapshot { snapshot = current.removing(url) }
        readFolders = [:]
        bundleIDCache.removeAll()
        lock.unlock()
        if url != nil { DispatchQueue.main.async { NotificationCenter.default.post(name: didRefresh, object: nil) } }
        refresh(again: true)
    }

    /// Tests: forget the snapshot (a refresh still running finishes into it).
    static func reset() {
        lock.lock()
        snapshot = nil
        readFolders = [:]
        bundleIDCache.removeAll()
        lock.unlock()
    }

    /// The comparable key of a listed app (the snapshot's resolved path);
    /// a running app outside the snapshot is keyed by its own path, which
    /// LaunchServices reports resolved already.
    static func key(for url: URL) -> String {
        lock.lock()
        let key = snapshot?.keys[url.path]
        lock.unlock()
        return key ?? url.standardizedFileURL.path
    }

    /// From the snapshot; otherwise read once per path (the Info.plist), never a Library scan.
    static func bundleID(for url: URL) -> String? {
        lock.lock()
        if let id = snapshot?.bundleIDs[url.path] { lock.unlock(); return id }
        if let cached = bundleIDCache[url.path] { lock.unlock(); return cached }
        lock.unlock()
        let id = readBundleID(url)
        lock.lock()
        if bundleIDCache.count > 512 { bundleIDCache.removeAll() }
        bundleIDCache[url.path] = id
        lock.unlock()
        return id
    }

    /// 9.3.1: the Info.plist alone. Foundation keeps what a `Bundle` has read,
    /// so one made for each installed app left some two hundred of these files
    /// in memory, as they were before the app's next update. It is asked only
    /// where the file can't be read by itself.
    static func readBundleID(_ url: URL) -> String? {
        let info = CFBundleCopyInfoDictionaryInDirectory(url as CFURL) as? [String: Any]
        return info?["CFBundleIdentifier"] as? String ?? Bundle(url: url)?.bundleIdentifier
    }

    /// The installed list plus running apps that live outside the scanned
    /// folders (an external volume, Downloads), each copy once. Pure.
    /// 6.7 (report L2): a running app is dropped only when that very copy
    /// is listed already (by its path or the path a listed symlink points
    /// to), not because it sits somewhere under a scanned folder — an app
    /// in /Applications/Vendor/ used to vanish from the list.

    /// Pure, no disk: `known` are the installed apps' paths (a snapshot's).
    static func merged(_ installed: [App], running: [URL], known: Set<String>) -> [App] {
        // Most running apps are already listed. Only split unknown
        // paths into components, and never copy the installed path set.
        var added = Set<String>()
        var extra: [App] = []
        for url in running where url.pathExtension == "app" {
            let path = url.standardizedFileURL.path
            // The system's own apps are listed from /System/Applications; an
            // app inside another app's bundle is that app's helper.
            guard !path.hasPrefix("/System/"), !known.contains(path),
                  !isInsideAnotherBundle(path), added.insert(path).inserted else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            extra.append(App(name: name, url: url, others: PaletteAppNames.others(name)))
        }
        return extra.isEmpty ? installed : installed + extra
    }

    /// Pure: "/Applications/Xcode.app/Contents/Applications/Simulator.app".
    static func isInsideAnotherBundle(_ path: String) -> Bool {
        // `URL(fileURLWithPath:)` asks the disk whether it is a folder.
        ((path as NSString).deletingLastPathComponent as NSString).pathComponents.contains { $0.lowercased().hasSuffix(".app") }
    }

    /// The folders' apps and, one level down, apps in plain subfolders
    /// ("/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app").
    static func scan(_ folders: [URL]) -> [App] { read(folders).apps }

    /// Empty for a folder that isn't there.
    private static func stamp(_ path: String) -> String { PaletteScripts.stamp(URL(fileURLWithPath: path)) ?? "" }

    static func read(_ folders: [URL]) -> (apps: [App], folders: FolderStamps) {
        var seen = Set<URL>()
        var apps: [App] = []
        var stamps: FolderStamps = [:]
        func add(_ url: URL) {
            let name = url.deletingPathExtension().lastPathComponent
            guard seen.insert(url.resolvingSymlinksInPath().standardizedFileURL).inserted else { return }
            apps.append(App(name: name, url: url, others: PaletteAppNames.others(name, own: PaletteAppNames.own(url))))
        }
        let scannedPaths = Set(folders.map { $0.standardizedFileURL.path })
        for folder in folders {
            stamps[folder.path] = stamp(folder.path)
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])) ?? []
            for url in urls {
                if url.pathExtension == "app" { add(url); continue }
                // Utilities is scanned on its own; packages are not folders.
                guard !scannedPaths.contains(url.standardizedFileURL.path), url.pathExtension.isEmpty,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                stamps[url.path] = stamp(url.path)
                let inner = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                          options: [.skipsHiddenFiles])) ?? []
                for app in inner where app.pathExtension == "app" { add(app) }
            }
        }
        apps.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
        return (apps, stamps)
    }

    /// Name prefix first, then any word that starts with the query, then
    /// anywhere in the name; at most eight, so commands are not crowded out.
    static func matching(_ query: String, in apps: [App]? = nil) -> [App] {
        let apps = apps ?? all()
        return HangulLayoutConverter.found(query.trimmingCharacters(in: .whitespacesAndNewlines)) { named($0, in: apps) }
    }

    private static func named(_ needle: String, in apps: [App]) -> [App] {
        guard let fuzzyQuery = PaletteFuzzy.Query(needle) else { return [] }
        let korean = PaletteAppNames.isKorean(needle)
        func rank(_ app: App) -> Int? {
            let own = rank(app.name)
            guard korean, own != 0, !app.others.isEmpty else { return own }
            return (app.others.compactMap(rank) + [own].compactMap { $0 }).min()
        }
        func rank(_ name: String) -> Int? {
            // 9.3.1: most names don't hold the letters in order at all. For a
            // plain name one pass says so, before the comparisons below, each
            // of which goes through Foundation for every app and every letter.
            let score = PaletteFuzzy.score(fuzzyQuery, text: name)
            if score == nil, name.utf8.allSatisfy({ $0 < 0x80 }) { return nil }
            if name.range(of: needle, options: [.caseInsensitive, .anchored, .diacriticInsensitive]) != nil { return 0 }
            if name.split(separator: " ").contains(where: { $0.range(of: needle, options: [.caseInsensitive, .anchored]) != nil }) { return 1 }
            if name.localizedCaseInsensitiveContains(needle) { return 2 }
            guard let score, score >= PaletteFuzzy.subsequenceFloor + 40 else { return nil }
            return 3 + PaletteFuzzy.exactScore - score
        }
        let ranked: [(app: App, rank: Int)] = apps.compactMap { app in
            guard let value = rank(app) else { return nil }
            return (app, value)
        }
        let ordered = ranked.sorted { lhs, rhs in
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.app.name.count < rhs.app.name.count
        }
        return ordered.prefix(8).map { $0.app }
    }
}

/// The palette's rows, Spotlight-sized (3.3.6; 3.3.5 had an 18 pt badge on
/// 24 pt rows): a 28 pt badge on a 40 pt row; the calculator's answer row
/// is taller.
enum PaletteMetrics {
    /// Report 04 §5.1 (Raycast's 46 pt rows on AOM's 13 pt type): 44.
    /// 7.2 (report 05 §4): ⌘- and ⌘= pick 36, 44 or 52 (Settings too).
    static var rowBadge: CGFloat { AOMLauncherDensity.current.badge }
    static var rowHeight: CGFloat { AOMLauncherDensity.current.rowHeight }
    /// 9.0-f: the action bar is 34 (Raycast's bar under the results).
    static let actionBarHeight: CGFloat = AOMSize.actionBarHeight
    static let launcherSearchHeight: CGFloat = 56
    static let launcherQueryFont = AOMFont.hero.weight(.regular)
    static let panelRadius = AOMRadius.panel
    static let rowRadius = AOMRadius.well
}

/// A result row's button. Selection keeps the active theme; only Increase
/// Contrast draws a border.
/// 9.3.1: no hover state. Nothing has been drawn under the pointer since 8.9,
/// but each row it crossed, or that scrolled under it, was still built twice.
struct PaletteRowButton<Label: View>: View {
    let selected: Bool
    /// The selection colour when not neutral (a destructive answer).
    var tint: Color? = nil
    /// 7.0: rows that draw their own selection (the calculator card).
    var plain = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.aomContrast) var contrast
    @Environment(\.aomLauncherSelection) var launcherSelection

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous)
        Button(action: action) {
            label()
                .padding(.horizontal, AOMSpace.x2)
                .background {
                    if plain {
                        EmptyView()
                    } else if selected {
                        shape.fill(tint.map { $0.opacity(AOMDim.wash) } ?? launcherSelection)
                        if contrast == .increased { shape.strokeBorder(AOMColor.strongLine, lineWidth: 1) }
                    }
                    // 8.9 (R-13): result rows show no hover fill; the
                    // keyboard selection is the only highlight.
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The ranked rows for one (query, refresh, generation), kept across
/// renders that change neither (hover, selection, the actions panel).
final class PaletteResultsCache: ObservableObject {
    struct Key: Equatable {
        let query: String
        let refresh: Int
        let generation: Int
        /// 6.7: the launcher screen the rows belong to (nil at the root).
        var route: PaletteRoute?
        var scope: QuickCommandPalette.SearchScope = .all
        var favoritesRevision: UInt = 0
    }
    var key: Key?
    var items: [QuickCommandPalette.PaletteItem] = []
    private(set) var builds = 0

    /// What the rows that don't depend on the letters typed are made from.
    struct FixedKey: Equatable {
        let refresh: Int
        let generation: Int
        let isSearching: Bool
        /// Some say how long ago or how long still.
        let minute: Int
    }
    private var fixedKey: FixedKey?
    private var fixed: [String: [QuickCommandPalette.PaletteItem]] = [:]

    /// Those rows, made once until a source changes (9.2, re-review 07-5):
    /// some 400 commands, pages and automations, with their actions, were
    /// made again for each letter.
    func fixed(_ part: String, for key: FixedKey,
               build: () -> [QuickCommandPalette.PaletteItem]) -> [QuickCommandPalette.PaletteItem] {
        if key != fixedKey { fixedKey = key; fixed.removeAll(keepingCapacity: true) }
        if let kept = fixed[part] { return kept }
        let rows = build()
        fixed[part] = rows
        return rows
    }

    /// What the clipboard screen's rows are made from, besides their clip.
    struct ClipKey: Equatable {
        /// `ClipboardStore.revision`.
        let revision: Int
        /// "2 minutes ago".
        let minute: Int
        let pasteTitle: String
        let target: pid_t?
    }
    private var clipKey: ClipKey?
    private var clips: [UUID: QuickCommandPalette.PaletteItem] = [:]

    /// A row per clip, made once until a clip or one of these changes (9.2,
    /// re-review 07-14: up to 300 rows, each with its actions, were made
    /// again for each letter).
    func rows(for entries: [ClipboardEntry], key: ClipKey,
              make: (ClipboardEntry) -> QuickCommandPalette.PaletteItem) -> [QuickCommandPalette.PaletteItem] {
        if key != clipKey { clipKey = key; clips.removeAll(keepingCapacity: true) }
        return entries.map { entry in
            if let kept = clips[entry.id] { return kept }
            let row = make(entry)
            if clips.count >= 600 {
                // One minute of unrelated queries can visit the full archive.
                // At two pages, retain hits on the current page, not old actions.
                let keptIDs = Set(entries.prefix(300).map(\.id))
                clips = clips.filter { keptIDs.contains($0.key) }
            }
            clips[entry.id] = row
            return row
        }
    }

    private var copied: (change: Int, text: String?)?

    /// The clipboard's text, nil when there is none or it looks like a
    /// password: read and looked through once per copy (9.2, re-review 07-13:
    /// all of it, for each letter typed on the Snippets screen).
    func copiedText(on board: NSPasteboard = .general) -> String? {
        let change = board.changeCount
        if let copied, copied.change == change { return copied.text }
        var text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let found = text, found.isEmpty || ClipboardSecretScanner.containsSecret(inText: found) { text = nil }
        copied = (change, text)
        return text
    }

    func items(for key: Key, build: () -> [QuickCommandPalette.PaletteItem]) -> [QuickCommandPalette.PaletteItem] {
        if key == self.key { return items }
        items = build()
        self.key = key
        builds += 1
        return items
    }
}

/// Where a launcher row's action runs (pure, for tests): rows that open a
/// sheet keep the panel; rows that open AOM's window bring AOM forward; the
/// rest give the front app its focus back first (menus, tiling, links).
enum PaletteLauncherRouting {
    static func keepsPanel(_ id: String) -> Bool {
        id == "quicklinks.edit" || id == "links.router"
    }

    static func restoresFocus(id: String, section: QuickCommandPalette.Section, action: String) -> Bool {
        if section == .navigation { return false }
        if id.hasPrefix("action.") { return false }
        if id.hasPrefix("trigger."), action == "Open in Editor" { return false }
        if id.hasPrefix("app."), ["Uninstall…", "Force Quit…", "Open"].contains(action) { return false }
        if ["audio.restartCoreAudio", "menus.edit"].contains(id) { return false }
        return true
    }
}
