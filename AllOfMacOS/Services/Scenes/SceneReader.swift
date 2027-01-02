import AOMCore
import AppKit

/// 9.4 (Save What's Open): what is open now: the apps, their windows' places,
/// browser tabs, Finder folders, documents and the folders of terminals.
/// Read once, when the person asks.
@MainActor
enum SceneReader {
    struct Found: Equatable {
        var apps: [SceneApp] = []
        var contents = SceneContents()
        /// "Safari: allow AOM in …": what couldn't be read.
        var problems: [String] = []
    }

    static func read() async -> Found {
        if PresetManager.isUIPreview { return sample }
        var found = Found()
        let displaysBefore = WindowManager.shared.layoutDisplays()
        let open = await windows()
        guard !Task.isCancelled else { return Found(problems: ["Reading the scene was stopped"]) }
        let windows = open ?? []
        if open == nil { found.problems.append("Windows: the complete inventory is unavailable; read again in a moment") }
        if !AXIsProcessTrusted() { found.problems.append("Windows and documents: allow AOM in System Settings › Privacy & Security › Accessibility") }

        let displaysAfter = WindowManager.shared.layoutDisplays()
        if WindowManager.validLayoutDisplays(before: displaysBefore, after: displaysAfter) {
            let screens = displaysAfter.map { (frame: $0.frame, visible: $0.visible) }
            found.contents.windows = windows.compactMap { $0.placement(screens: screens, displayIDs: displaysAfter.map(\.id)) }
        } else if open != nil {
            found.problems.append("Windows: displays changed or couldn't be identified; window positions were not saved")
        }

        async let tabs = PaletteBrowserTabs.scan()
        async let finder = Task.detached { () -> Result<[String], FilesFinder.Failure> in
            guard FilesFinder.isRunning else { return .success([]) }
            // Asks for the permission the first time.
            _ = FilesFinder.permission(ask: true)
            return FilesFinder.windowFolders()
        }.value
        async let documents = documents(windows)
        let terminalApps = NSWorkspace.shared.runningApplications.filter { terminals.contains($0.bundleIdentifier ?? "") }
            .map { (id: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "Terminal", pid: $0.processIdentifier) }
        async let shells = Task.detached {
            let found = shellPaths(under: terminalApps.map(\.pid))
            return terminalPaths(apps: terminalApps, paths: found)
        }.value

        let scan = await tabs
        found.contents.browsers = browsers(scan.tabs)
        found.problems += scan.problems
        switch await finder {
        case .success(let folders): found.contents.folders = folders
        case .failure(.permission(.denied)), .failure(.permission(.notAsked)):
            found.problems.append("Finder: allow AOM in System Settings › Privacy & Security › Automation")
        case .failure: found.problems.append("Finder: it didn't answer")
        }
        found.contents.documents = await documents
        found.contents.terminals = await shells
        found.apps = apps(owners: await owners.owners(), windows: windows, contents: found.contents)
        return found
    }

    private static let owners = SceneWindows()

    static func windows() async -> [WindowManager.OpenWindow]? {
        await withCheckedContinuation { continuation in WindowManager.shared.readCompleteWindows { continuation.resume(returning: $0) } }
    }

    /// The Dock's apps that have a window, or something open; not AOM nor the
    /// Finder, which are always there.
    private static func apps(owners: Set<pid_t>, windows: [WindowManager.OpenWindow], contents: SceneContents) -> [SceneApp] {
        let withWindow = Set(windows.map(\.bundleID)).union(contents.opensApps)
        var seen = Set<String>()
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, !AOMApp.isOwn(id), id != FilesFinder.bundleID,
                  withWindow.contains(id) || owners.contains(app.processIdentifier), seen.insert(id).inserted else { return nil }
            return SceneApp(bundleID: id, name: app.localizedName ?? id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Pure: pages of the web, by browser; an incognito window stays private.
    nonisolated static func browsers(_ tabs: [PaletteBrowserTabs.Tab]) -> [SceneContents.Browser] {
        var order: [String] = [], groups: [String: SceneContents.Browser] = [:]
        for tab in tabs where !tab.isPrivate && SceneContents.isPage(tab.url) {
            let id = tab.browser.bundleID
            if groups[id] == nil { order.append(id); groups[id] = .init(bundleID: id, name: tab.browser.name, tabs: []) }
            groups[id]?.tabs.append(.init(title: tab.title, url: tab.url, window: tab.window))
        }
        return order.compactMap { groups[$0] }
    }

    /// The file each window shows, by app. Browsers, the Finder and terminals
    /// have their own ways.
    static func documents(_ windows: [WindowManager.OpenWindow]) async -> [SceneContents.Paths] {
        let others = Set(PaletteBrowserTabs.browsers.map(\.bundleID)).union(terminals).union([FilesFinder.bundleID])
        let names = Dictionary(NSWorkspace.shared.runningApplications.compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } },
                               uniquingKeysWith: { first, _ in first })
        let asked = windows.filter { !others.contains($0.bundleID) }.map { (id: $0.bundleID, window: $0.target.window) }
        return await Task.detached(priority: .userInitiated) {
            var order: [String] = [], paths: [String: [String]] = [:]
            for item in asked {
                AXUIElementSetMessagingTimeout(item.window, 0.4)
                defer { AXUIElementSetMessagingTimeout(item.window, 0) }
                guard let text = AOMAX.string(item.window, kAXDocumentAttribute), let url = URL(string: text), url.isFileURL,
                      FileManager.default.fileExists(atPath: url.path) else { continue }
                if paths[item.id] == nil { order.append(item.id) }
                if paths[item.id]?.contains(url.path) != true { paths[item.id, default: []].append(url.path) }
            }
            return order.map { SceneContents.Paths(bundleID: $0, name: names[$0] ?? $0, paths: paths[$0] ?? []) }
        }.value
    }

    // MARK: Terminals

    nonisolated static let terminals: Set<String> = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable",
                                                     "net.kovidgoyal.kitty", "com.github.wez.wezterm", "org.alacritty"]
    nonisolated static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "tcsh", "nu", "ksh", "dash"]

    /// The folder of each tab's shell: the first shell under the terminal, not
    /// one that a program inside it started.
    nonisolated static func shellFolders(under terminals: [pid_t]) -> [String] {
        shellPaths(under: terminals).map(\.path)
    }

    struct ShellPath: Equatable {
        var terminal: pid_t
        var path: String
    }

    /// Shared process graph, rather than re-enumerating the entire Mac once
    /// for each terminal app or process. Pin the shell launch before and
    /// after reading its working folder so a recycled PID isn't saved.
    nonisolated static func shellPaths(under terminals: [pid_t]) -> [ShellPath] {
        guard !terminals.isEmpty else { return [] }
        let user = getuid()
        var processes: [pid_t: (parent: pid_t, name: String)] = [:]
        var starts: [pid_t: UInt64] = [:]
        for pid in PaletteProcesses.allPIDs() where pid > 1 {
            guard !Task.isCancelled else { return [] }
            // login, between Terminal and the shell, is root's.
            guard let process = PaletteProcesses.bsd(pid), !process.zombie else { continue }
            processes[pid] = (process.ppid, process.uid == user || process.name == "login" ? process.name : "")
            if process.uid == user, process.started != 0 { starts[pid] = process.started }
        }
        return firstShellOwners(under: Set(terminals), processes: processes).compactMap { pair in
            guard !Task.isCancelled, let start = starts[pair.shell],
                  PaletteProcesses.bsd(pair.shell)?.started == start,
                  let path = AgentProcessPeek.workingFolder(pair.shell),
                  PaletteProcesses.bsd(pair.shell)?.started == start else { return nil }
            return ShellPath(terminal: pair.terminal, path: path)
        }
    }

    /// Several processes of one terminal app form one scene step. Preserve
    /// its first name and order, then append its window paths.
    nonisolated static func terminalPaths(apps: [(id: String, name: String, pid: pid_t)], paths: [ShellPath]) -> [SceneContents.Paths] {
        let byPID = Dictionary(grouping: paths, by: \.terminal)
        var groups: [SceneContents.Paths] = [], indexes: [String: Int] = [:]
        for app in apps {
            guard let seen = byPID[app.pid], !seen.isEmpty else { continue }
            if let index = indexes[app.id] {
                groups[index].paths.append(contentsOf: seen.map(\.path))
            } else {
                indexes[app.id] = groups.count
                groups.append(.init(bundleID: app.id, name: app.name, paths: seen.map(\.path)))
            }
        }
        return groups
    }

    /// Pure.
    nonisolated static func firstShells(under terminals: Set<pid_t>, processes: [pid_t: (parent: pid_t, name: String)]) -> [pid_t] {
        firstShellOwners(under: terminals, processes: processes).map(\.shell)
    }

    nonisolated static func firstShellOwners(under terminals: Set<pid_t>, processes: [pid_t: (parent: pid_t, name: String)])
        -> [(shell: pid_t, terminal: pid_t)] {
        func isShell(_ name: String) -> Bool { shells.contains(name.hasPrefix("-") ? String(name.dropFirst()) : name) }
        return processes.keys.sorted().compactMap { pid in
            guard let process = processes[pid], isShell(process.name) else { return nil }
            var parent = process.parent
            for _ in 0..<16 {
                if terminals.contains(parent) { return (pid, parent) }
                guard let next = processes[parent], !isShell(next.name) else { return nil }
                parent = next.parent
            }
            return nil
        }
    }

    // MARK: Sample

    static let sample: Found = {
        var found = Found()
        found.apps = [("com.microsoft.VSCode", "Code"), ("com.apple.Notes", "Notes"), ("com.apple.Preview", "Preview"), ("com.apple.Safari", "Safari"), ("com.apple.Terminal", "Terminal")]
            .map { SceneApp(bundleID: $0.0, name: $0.1) }
        found.contents.browsers = [.init(bundleID: "com.apple.Safari", name: "Safari", tabs: [
            .init(title: "Vision | Apple Developer Documentation", url: "https://developer.apple.com/documentation/vision", window: 1),
            .init(title: "운영체제 강의자료", url: "https://example.edu/os/week12", window: 1),
            .init(title: "Pull requests", url: "https://github.com/pulls", window: 2)])]
        found.contents.folders = [NSHomeDirectory() + "/Documents/과제"]
        found.contents.documents = [.init(bundleID: "com.apple.Preview", name: "Preview", paths: ["/Users/me/Documents/과제/3장 요약.pdf"])]
        found.contents.terminals = [.init(bundleID: "com.apple.Terminal", name: "Terminal", paths: ["/Users/me/dev/my-app", "/Users/me/dev/server"])]
        found.contents.windows = found.apps.map { SavedWindowPlacement(bundleID: $0.bundleID, title: $0.name, identifier: "", displayID: "1", normalizedFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1)) }
        found.problems = ["Chrome: allow AOM in System Settings › Privacy & Security › Automation"]
        return found
    }()
}
