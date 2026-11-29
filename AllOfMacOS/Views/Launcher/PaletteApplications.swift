import AppKit
import SwiftUI

/// Installed applications for the palette's launcher results. The folders are
/// listed once and cached for five minutes, so typing never touches the disk.
enum PaletteApplications {
    struct App: Equatable {
        let name: String
        let url: URL
    }

    private static var cache: (apps: [App], at: Date)?
    static let lock = NSLock()

    static var folders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } + [home.appendingPathComponent("Applications", isDirectory: true)]
    }

    static func all(now: Date = Date()) -> [App] {
        lock.lock(); defer { lock.unlock() }
        if let cache, now.timeIntervalSince(cache.at) < 300 { return cache.apps }
        let apps = scan(folders)
        cache = (apps, now)
        return apps
    }

    /// 6.7: after an uninstall the list is read again on the next search.
    static func invalidate() {
        lock.lock(); defer { lock.unlock() }
        cache = nil
        bundleIDs.removeAll()
    }

    private static var bundleIDs: [String: String?] = [:]

    /// Read once per path (the Info.plist), never a Library scan.
    static func bundleID(for url: URL) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = bundleIDs[url.path] { return cached }
        let id = Bundle(url: url)?.bundleIdentifier
        if bundleIDs.count > 512 { bundleIDs.removeAll() }
        bundleIDs[url.path] = id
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
    static let launcherQueryFont = Font.system(size: 20, weight: .regular)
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
