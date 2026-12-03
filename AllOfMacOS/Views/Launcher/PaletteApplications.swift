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
    }

    struct Snapshot {
        let apps: [App]
        /// Standardized paths of the listed apps and the paths their symlinks point to.
        let known: Set<String>
        /// `url.path` → `PaletteAppControl.installedKey` (the resolved path).
        let keys: [String: String]
        /// `url.path` → bundle identifier.
        let bundleIDs: [String: String]
        let at: Date

        /// Reads the disk (symlinks, Info.plists): background only.
        init(apps: [App], at: Date = Date()) {
            self.apps = apps
            var known = Set<String>(), keys: [String: String] = [:], bundleIDs: [String: String] = [:]
            for app in apps {
                let resolved = app.url.resolvingSymlinksInPath().standardizedFileURL.path
                known.insert(app.url.standardizedFileURL.path)
                known.insert(resolved)
                keys[app.url.path] = resolved
                if let id = Bundle(url: app.url)?.bundleIdentifier { bundleIDs[app.url.path] = id }
            }
            self.known = known
            self.keys = keys
            self.bundleIDs = bundleIDs
            self.at = at
        }

        /// The same snapshot without one app (after it was uninstalled).
        func removing(_ url: URL) -> Snapshot {
            Snapshot(apps: apps.filter { $0.url.standardizedFileURL.path != url.standardizedFileURL.path },
                     known: known, keys: keys, bundleIDs: bundleIDs, at: at)
        }

        private init(apps: [App], known: Set<String>, keys: [String: String], bundleIDs: [String: String], at: Date) {
            self.apps = apps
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
    static var scanner: @Sendable () -> [App] = { scan(folders) }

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
        DispatchQueue.global(qos: .utility).async { runRefresh() }
    }

    private static func runRefresh() {
        let fresh = Snapshot(apps: scanner())
        lock.lock()
        snapshot = fresh
        scans += 1
        let again = refreshAgain
        refreshAgain = false
        refreshing = again
        lock.unlock()
        DispatchQueue.main.async { NotificationCenter.default.post(name: didRefresh, object: nil) }
        if again { runRefresh() }
    }

    /// 6.7: after an uninstall the list is read again. 7.37: the removed app
    /// leaves the list at once, and the read runs in the background.
    static func invalidate(removing url: URL? = nil) {
        lock.lock()
        if let url, let current = snapshot { snapshot = current.removing(url) }
        bundleIDCache.removeAll()
        lock.unlock()
        if url != nil { DispatchQueue.main.async { NotificationCenter.default.post(name: didRefresh, object: nil) } }
        refresh(again: true)
    }

    /// Tests: forget the snapshot (a refresh still running finishes into it).
    static func reset() {
        lock.lock()
        snapshot = nil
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
        let id = Bundle(url: url)?.bundleIdentifier
        lock.lock()
        if bundleIDCache.count > 512 { bundleIDCache.removeAll() }
        bundleIDCache[url.path] = id
        lock.unlock()
        return id
    }

    /// The installed list plus running apps that live outside the scanned
    /// folders (an external volume, Downloads), each copy once. Pure.
    /// 6.7 (report L2): a running app is dropped only when that very copy
    /// is listed already (by its path or the path a listed symlink points
    /// to), not because it sits somewhere under a scanned folder — an app
    /// in /Applications/Vendor/ used to vanish from the list.
    static func merged(_ installed: [App], running: [URL], folders: [URL] = folders) -> [App] {
        var known = Set(installed.map { $0.url.standardizedFileURL.path })
        known.formUnion(installed.map { $0.url.resolvingSymlinksInPath().standardizedFileURL.path })
        return merged(installed, running: running, known: known)
    }

    /// Pure, no disk: `known` are the installed apps' paths (a snapshot's).
    static func merged(_ installed: [App], running: [URL], known: Set<String>) -> [App] {
        var known = known
        var extra: [App] = []
        for url in running where url.pathExtension == "app" {
            let path = url.standardizedFileURL.path
            // The system's own apps are listed from /System/Applications; an
            // app inside another app's bundle is that app's helper.
            guard !path.hasPrefix("/System/"), !isInsideAnotherBundle(path), known.insert(path).inserted else { continue }
            extra.append(App(name: url.deletingPathExtension().lastPathComponent, url: url))
        }
        return extra.isEmpty ? installed : installed + extra
    }

    /// Pure: "/Applications/Xcode.app/Contents/Applications/Simulator.app".
    static func isInsideAnotherBundle(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingLastPathComponent().pathComponents.contains { $0.lowercased().hasSuffix(".app") }
    }

    /// The folders' apps and, one level down, apps in plain subfolders
    /// ("/Applications/Adobe Photoshop 2026/Adobe Photoshop 2026.app").
    static func scan(_ folders: [URL]) -> [App] {
        var seen = Set<URL>()
        var apps: [App] = []
        func add(_ url: URL) {
            let name = url.deletingPathExtension().lastPathComponent
            guard seen.insert(url.resolvingSymlinksInPath().standardizedFileURL).inserted else { return }
            apps.append(App(name: name, url: url))
        }
        let scannedPaths = Set(folders.map { $0.standardizedFileURL.path })
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])) ?? []
            for url in urls {
                if url.pathExtension == "app" { add(url); continue }
                // Utilities is scanned on its own; packages are not folders.
                guard !scannedPaths.contains(url.standardizedFileURL.path), url.pathExtension.isEmpty,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                let inner = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil,
                                                                          options: [.skipsHiddenFiles])) ?? []
                for app in inner where app.pathExtension == "app" { add(app) }
            }
        }
        return apps.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.url.path < $1.url.path : order == .orderedAscending
        }
    }

    /// Name prefix first, then any word that starts with the query, then
    /// anywhere in the name; at most eight, so commands are not crowded out.
    static func matching(_ query: String, in apps: [App]? = nil) -> [App] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let fuzzyQuery = PaletteFuzzy.Query(needle) else { return [] }
        func rank(_ app: App) -> Int? {
            let name = app.name
            if name.range(of: needle, options: [.caseInsensitive, .anchored, .diacriticInsensitive]) != nil { return 0 }
            if name.split(separator: " ").contains(where: { $0.range(of: needle, options: [.caseInsensitive, .anchored]) != nil }) { return 1 }
            if name.localizedCaseInsensitiveContains(needle) { return 2 }
            guard let score = PaletteFuzzy.score(fuzzyQuery, PaletteFuzzy.Candidate(name)),
                  score >= PaletteFuzzy.subsequenceFloor + 40 else { return nil }
            return 3 + PaletteFuzzy.exactScore - score
        }
        let ranked: [(app: App, rank: Int)] = (apps ?? all()).compactMap { app in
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
    static let actionPanelWidth: CGFloat = 280
    static let actionBarHeight: CGFloat = 38
    static let launcherSearchHeight: CGFloat = 56
    static let launcherQueryFont = Font.title.weight(.regular)
    /// 6.8: Raycast's rounder panel and rows (was 16 and 9).
    static let panelRadius: CGFloat = 26
    static let rowRadius: CGFloat = 12
}

/// A result row's button with its own hover state, so the pointer moving
/// over the list redraws only the rows it crosses. The selected row is the
/// accent with a faint top light (Raycast's raised selection).
struct PaletteRowButton<Label: View>: View {
    let selected: Bool
    /// The selection colour when not neutral (a destructive answer).
    var tint: Color? = nil
    /// 7.0: rows that draw their own selection (the calculator card).
    var plain = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.aomLauncherSelection) var launcherSelection

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous)
        Button(action: action) {
            label()
                .padding(.horizontal, AOMSpace.x2 + 2)
                .background {
                    if plain {
                        EmptyView()
                    } else if selected {
                        // Raycast v2: a quiet neutral fill and a hairline, never the accent.
                        shape.fill(tint.map { $0.opacity(0.14) } ?? launcherSelection)
                            .overlay(shape.strokeBorder(contrast == .increased ? AOMColor.strongLine : AOMCraftColor.selectionEdge,
                                                        lineWidth: contrast == .increased ? 1 : 0.5))
                    } else if hovering {
                        shape.fill(AOMCraftColor.rowHover)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(AOMCraftMotion.resolve(AOMCraftMotion.hoverFill, reduceMotion: reduceMotion), value: hovering)
        .onHover { hovering = $0 }
    }
}

/// The ranked rows for one (query, refresh, generation), kept across
/// renders that change neither (hover, selection, the actions panel).
final class PaletteResultsCache: ObservableObject {
    struct Key: Equatable {
        let query: String
        let refresh: Int
        let generation: Int
        /// 6.7: the launcher screen the rows belong to ("" at the root).
        var route: String = ""
    }
    var key: Key?
    var items: [QuickCommandPalette.PaletteItem] = []
    private(set) var builds = 0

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
