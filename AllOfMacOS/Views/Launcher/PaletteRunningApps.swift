import AOMCore
import AppKit
import Combine
import CoreGraphics
import SwiftUI

/// The Apps scope is a list of processes, not windows or installed copies.
struct PaletteRunningApps {
    struct ID: Hashable, Sendable {
        let bundleID: String?
        let pid: pid_t

        init(bundleID: String?, pid: pid_t) {
            self.bundleID = bundleID.flatMap { $0.isEmpty ? nil : $0 }
            self.pid = pid
        }
    }

    struct Instance: Equatable, Identifiable, Sendable {
        let id: ID
        let name: String
        let url: URL
        let launchDate: Date?
        private let observed: NSRunningApplication?

        init(id: ID, name: String, url: URL, launchDate: Date?, observed: NSRunningApplication? = nil) {
            self.id = id; self.name = name; self.url = url; self.launchDate = launchDate
            self.observed = observed
        }

        var path: String { url.standardizedFileURL.path }
        // A relaunched process must not inherit the old row's selection/count.
        var rowID: String {
            "app.live.\(id.pid).\(launchDate?.timeIntervalSince1970 ?? 0).\(id.bundleID ?? "")"
        }
        var learningID: String { "app.\(url.path)" }

        @MainActor
        func resolve() -> NSRunningApplication? {
            // AppKit lifetime equality is stronger than reusing the PID;
            // launchDate can be nil for apps started outside Launch Services.
            guard let observed, !observed.isTerminated,
                  let app = NSRunningApplication(processIdentifier: id.pid), !app.isTerminated, observed.isEqual(app),
                  matches(id: ID(bundleID: app.bundleIdentifier, pid: app.processIdentifier),
                          launchDate: app.launchDate, path: PaletteAppControl.runningKey(app)) else { return nil }
            return app
        }

        func matches(id: ID, launchDate: Date?, path: String?) -> Bool {
            self.id == id && self.launchDate == launchDate && self.path == path
        }
    }

    let instances: [Instance]

    init(_ observed: [Instance]) {
        var seen = Set<ID>()
        instances = observed.filter { $0.id.pid > 0 && seen.insert($0.id).inserted }
    }

    @MainActor
    static func read() -> Self {
        Self(NSWorkspace.shared.runningApplications.compactMap { app in
            guard !app.isTerminated, app.activationPolicy == .regular,
                  let url = app.bundleURL else { return nil }
            return Instance(id: ID(bundleID: app.bundleIdentifier, pid: app.processIdentifier),
                            name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                            url: url, launchDate: app.launchDate, observed: app)
        })
    }

    /// The idle opener only needs copy identities. Don't load each app's
    /// display name, launch date, icon, or window metadata to check a habit.
    @MainActor
    static func runningCopyIDs() -> [String: Set<ID>] {
        NSWorkspace.shared.runningApplications.reduce(into: [:]) { copies, app in
            guard !app.isTerminated, let key = PaletteAppControl.runningKey(app) else { return }
            copies[key, default: []].insert(ID(bundleID: app.bundleIdentifier, pid: app.processIdentifier))
        }
    }

    /// Suggestions identify copies by resolved path, not by display name or
    /// bundle ID alone. Match an available bundle ID too: a different app can
    /// replace an old bundle at the same path while it is still running.
    static func suggestions(in apps: [PaletteApplications.App], runningCopies: [String: Set<ID>],
                            knowledge: PaletteKnowledge, now: Date = Date(), key: (URL) -> String,
                            bundleID: (URL) -> String?) -> [PaletteApplications.App] {
        var candidates: [String] = []
        var byID: [String: PaletteApplications.App] = [:]
        for app in apps {
            let id = "app.\(app.url.path)"
            guard knowledge.uses[id] != nil, byID[id] == nil else { continue }
            if let running = runningCopies[key(app.url)] {
                let knownID = bundleID(app.url)
                if running.contains(where: { knownID == nil || $0.bundleID == knownID }) { continue }
            }
            candidates.append(id)
            byID[id] = app
        }
        // Running copies are removed before ranking so lower-ranked habits
        // can fill the five slots. Typed searches do not use this filter.
        return knowledge.suggestions(among: candidates, limit: 5, now: now).compactMap { byID[$0] }
    }

    struct Window: Equatable {
        let id: CGWindowID
        let pid: pid_t
        let bounds: CGRect
        let layer: Int
        let alpha: Double
    }

    static func countVisible(_ windows: [Window], owners: Set<pid_t>) -> [pid_t: Int] {
        var seen = Set<CGWindowID>()
        var counts: [pid_t: Int] = [:]
        let minimum = SwitcherWindowList.minimumSize
        for window in windows where window.id != kCGNullWindowID && owners.contains(window.pid)
                && window.layer == 0 && window.alpha > 0
                && window.bounds.width >= minimum.width && window.bounds.height >= minimum.height
                && seen.insert(window.id).inserted {
            counts[window.pid, default: 0] += 1
        }
        return counts
    }

    /// One window-server snapshot on entry to Apps, off the main thread.
    /// Doesn't inspect window titles, capture images, use AX, or poll.
    /// A nil read is different from a successful zero-window result.
    static func visibleWindowCounts(owners: Set<pid_t>) -> [pid_t: Int]? {
        guard !owners.isEmpty else { return [:] }
        guard let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return nil }
        return decodeVisibleWindowCounts(rows, owners: owners)
    }

    static func decodeVisibleWindowCounts(_ rows: [[String: Any]], owners: Set<pid_t>) -> [pid_t: Int]? {
        var windows: [Window] = []
        var incomplete = Set<pid_t>()
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t else { return nil }
            guard owners.contains(pid) else { continue }
            guard let layer = row[kCGWindowLayer as String] as? Int else {
                incomplete.insert(pid)
                continue
            }
            guard layer == 0 else { continue }
            guard let id = row[kCGWindowNumber as String] as? CGWindowID, id != kCGNullWindowID,
                  let raw = row[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  let alpha = row[kCGWindowAlpha as String] as? Double, alpha.isFinite else {
                incomplete.insert(pid)
                continue
            }
            windows.append(Window(id: id, pid: pid, bounds: bounds, layer: layer, alpha: alpha))
        }
        let counted = countVisible(windows, owners: owners)
        return owners.reduce(into: [:]) { result, pid in
            if !incomplete.contains(pid) { result[pid] = counted[pid, default: 0] }
        }
    }

    static func windowLabel(_ count: Int?) -> String {
        switch count {
        case nil: "Running"
        case 0: "No visible windows"
        case 1: "1 visible window"
        case let count?: "\(count) visible windows"
        }
    }
}

/// Keep lifecycle wiring out of the launcher's hot search body. Only the
/// explicitly opened Apps list reads a window snapshot; app launch/quit
/// events only invalidate the visible idle results, never read windows.
@MainActor
struct AppBrowseLifecycle: ViewModifier {
    let palette: QuickCommandPalette

    private static let applicationChanges = {
        let center = NSWorkspace.shared.notificationCenter
        return center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: DispatchQueue.main)
    }()

    private var isVisibleRoot: Bool {
        palette.navigation.isRoot && (palette.host == .window ? palette.isPresented : palette.launcherVisible)
    }

    private var browsing: Bool { isVisibleRoot && palette.searchScope == .apps && !palette.isSearching }

    func body(content: Content) -> some View {
        content
            .onReceive(Self.applicationChanges) { _ in
                guard isVisibleRoot, !palette.isSearching else { return }
                if palette.searchScope == .apps {
                    // The entry snapshot doesn't describe the new process set.
                    // Invalidate any late result rather than scanning again.
                    palette.runningWindowsRevision &+= 1
                    palette.runningWindowCounts = [:]
                    palette.sourcesChanged()
                } else if palette.searchScope == .all && palette.hasLearnedAppPicks {
                    palette.sourcesChanged()
                }
            }
            .task(id: browsing) {
                if browsing { await readVisibleWindows() }
                else { publishCounts([:]) }
            }
    }

    private func readVisibleWindows() async {
        guard !PresetManager.isUIPreview, !Task.isCancelled else { return }
        let revision = palette.runningWindowsRevision
        let apps = PaletteRunningApps.read().instances.filter { $0.launchDate != nil }
        let pids = Set(apps.map { $0.id.pid })
        let counts = await Task.detached(priority: .utility) {
            PaletteRunningApps.visibleWindowCounts(owners: pids)
        }.value
        guard !Task.isCancelled, revision == palette.runningWindowsRevision else { return }
        let next: [String: Int]? = counts.map { counts in
            Dictionary(uniqueKeysWithValues: apps.compactMap { app in
                guard let count = counts[app.id.pid], app.resolve() != nil else { return nil }
                return (app.rowID, count)
            })
        }
        publishCounts(next ?? [:])
    }

    private func publishCounts(_ counts: [String: Int]) {
        guard palette.runningWindowCounts != counts else { return }
        palette.runningWindowCounts = counts
        palette.generation &+= 1
    }
}
