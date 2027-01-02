import AOMCore
import AppKit

/// 9.4 (Save What's Open): opens again what a scene kept — only what isn't
/// open already, so a second run repairs what the first one couldn't do.
@MainActor
enum SceneOpener {
    typealias Outcome = SceneStepResult.Outcome

    // MARK: Pages

    static func pages(_ browser: SceneContents.Browser, launch: (SceneApp) async -> Outcome) async -> Outcome {
        guard !Task.isCancelled else { return .skipped("the scene was stopped") }
        guard let known = PaletteBrowserTabs.browsers.first(where: { $0.bundleID == browser.bundleID }) else {
            return .skipped("AOM can't open tabs in \(browser.name)")
        }
        let started = await launch(SceneApp(bundleID: browser.bundleID, name: browser.name))
        if case .failed = started { return started }
        guard !Task.isCancelled else { return .skipped("the scene was stopped") }
        let open: [String]
        switch await PaletteBrowserTabs.read(known) {
        case .success(let read):
            guard let keys = observedPageKeys(read) else { return .failed("Not all current browser windows could be checked; try again") }
            open = keys
        case .failure(let problem): return .failed(problem.message)
        }
        guard !Task.isCancelled else { return .skipped("the scene was stopped") }
        let missing = missing(browser.tabs, open: open)
        guard let script = SceneContents.openScript(missing, in: browser.bundleID) else { return .already }
        let result = await AOMProcessRunner.run("/usr/bin/osascript", ["-e", script], timeout: 30)
        guard result.succeeded else {
            if result.stderrText.contains("-1743") { return .failed("allow AOM in System Settings › Privacy & Security › Automation") }
            return .failed(result.timedOut ? "\(browser.name) didn't answer within 30 seconds"
                                           : result.stderrText.split(separator: "\n").last.map(String.init) ?? "\(browser.name) refused")
        }
        return .done(missing.count == browser.tabs.count ? nil : "\(missing.count) opened, the rest were open")
    }

    /// An incomplete read is not evidence that a saved page is missing.
    nonisolated static func observedPageKeys(_ read: PaletteBrowserTabs.Read) -> [String]? {
        guard !read.malformed, read.failedWindows == 0 else { return nil }
        return openPageKeys(read.tabs)
    }

    /// A browser window marked private is not evidence that a regular saved
    /// page was restored. Safari's scripting API doesn't expose that marker.
    nonisolated static func openPageKeys(_ tabs: [PaletteBrowserTabs.Tab]) -> [String] {
        tabs.filter { !$0.isPrivate && SceneContents.isPage($0.url) }.map { SceneContents.key($0.url) }
    }

    /// Pure: the tabs not open yet; the same page twice is two tabs.
    nonisolated static func missing(_ tabs: [SceneContents.Tab], open: [String]) -> [SceneContents.Tab] {
        var left = SceneContents.missing(tabs.map { SceneContents.key($0.url) }, present: open).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        // Kept in their order; of twins the later ones are the missing ones.
        return tabs.reversed().filter { tab in
            guard let count = left[SceneContents.key(tab.url)], count > 0 else { return false }
            left[SceneContents.key(tab.url)] = count - 1
            return true
        }.reversed()
    }

    // MARK: Folders and files

    static func folders(_ paths: [String]) async -> Outcome {
        let open: [String]
        switch await Task.detached(operation: { FilesFinder.windowFolders() }).value {
        case .success(let found): open = found
        // Without a word from the Finder each of them is opened.
        case .failure: open = []
        }
        return await openAgain(paths, open: open) { path in
            NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
        }
    }

    static func files(_ files: SceneContents.Paths) async -> Outcome {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: files.bundleID) else { return .failed("\(files.name) isn't installed") }
        return await openAgain(files.paths, open: await documents(of: files.bundleID)) { await open($0, isFolder: false, with: app) }
    }

    static func terminals(_ folders: SceneContents.Paths) async -> Outcome {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: folders.bundleID) else { return .failed("\(folders.name) isn't installed") }
        let bundleID = folders.bundleID
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map(\.processIdentifier)
        let open = await Task.detached { SceneReader.shellFolders(under: pids) }.value
        return await openAgain(folders.paths, open: open) { await self.open($0, isFolder: true, with: app) }
    }

    /// The back one first, so that the front one is in front again.
    private static func openAgain(_ paths: [String], open: [String], _ body: (String) async -> Bool) async -> Outcome {
        guard !Task.isCancelled else { return .skipped("the scene was stopped") }
        let there = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !there.isEmpty else { return .skipped(paths.count == 1 ? "it isn't there any more" : "none of them is there any more") }
        let missing = SceneContents.missing(there, present: open)
        var refused = 0
        for path in missing.reversed() {
            guard !Task.isCancelled else { return .skipped("the scene was stopped") }
            if await !body(path) { refused += 1 }
        }
        let gone = paths.count - there.count
        if refused > 0 { return .failed(refused == 1 ? "1 of \(paths.count) didn't open" : "\(refused) of \(paths.count) didn't open") }
        if gone > 0 { return .done(gone == 1 ? "1 isn't there any more" : "\(gone) aren't there any more") }
        return missing.isEmpty ? .already : .done(nil)
    }

    private static func open(_ path: String, isFolder: Bool, with app: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.open([URL(fileURLWithPath: path, isDirectory: isFolder)], withApplicationAt: app,
                                    configuration: NSWorkspace.OpenConfiguration()) { app, _ in
                continuation.resume(returning: app != nil)
            }
        }
    }

    private static func documents(of bundleID: String) async -> [String] {
        let windows = await SceneReader.windows() ?? []
        return await SceneReader.documents(windows.filter { $0.bundleID == bundleID }).flatMap(\.paths)
    }

    // MARK: Windows

    /// Waits until each app has as many windows as it had (8 s at most), then
    /// puts them where they were.
    static func place(_ saved: [SavedWindowPlacement]) async -> Outcome {
        guard AXIsProcessTrusted() else { return .failed("allow AOM in System Settings › Privacy & Security › Accessibility") }
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var windows: [WindowManager.OpenWindow]? = nil
        let wanted = Dictionary(grouping: saved, by: \.bundleID).mapValues(\.count)
        while true {
            // A busy/error reply is not a fresh observation. Do not apply an
            // earlier list after later reads failed.
            windows = await SceneReader.windows()
            let there = Dictionary(grouping: windows ?? [], by: \.bundleID).mapValues(\.count)
            if (windows != nil && wanted.allSatisfy({ (there[$0.key] ?? 0) >= $0.value }))
                || ProcessInfo.processInfo.systemUptime >= deadline || Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(300))
        }
        // 9.6.2: stopped while it waited, it went on to move the windows.
        guard !Task.isCancelled else { return .skipped("the scene was stopped") }
        guard AXIsProcessTrusted() else { return .failed("allow AOM in System Settings › Privacy & Security › Accessibility") }
        guard let windows else { return .failed("The current windows couldn't be checked; try again") }
        let screens = WindowManager.shared.screens(), ids = NSScreen.screens.map { DisplayTopology.identifier($0) ?? "" }
        let candidates = windows.map { window in
            window.placement(screens: screens, displayIDs: ids)
                ?? SavedWindowPlacement(bundleID: window.bundleID, title: window.title, identifier: window.identifier, displayID: "", normalizedFrame: .zero)
        }
        let plan = SceneWindowPlan.make(saved, candidates: candidates)
        var moves: [(WindowManager.Target, CGRect)] = [], noDisplay = 0
        for match in plan.matches {
            guard let frame = SceneWindowPlan.frame(of: saved[match.saved], displayIDs: ids, visibleFrames: screens.map(\.visible)) else { noDisplay += 1; continue }
            moves.append((windows[match.candidate].target, frame))
        }
        guard !moves.isEmpty else {
            return noDisplay > 0 ? .failed("the display they were on isn't connected") : .failed("none of the windows is open")
        }
        let failed: Int = await withCheckedContinuation { continuation in
            WindowManager.shared.applyPlacements(moves) { _, failed in continuation.resume(returning: failed) }
        }
        return outcome(total: saved.count, byOrder: plan.matches.filter(\.isByOrder).count, missing: plan.missing.count, failed: failed, noDisplay: noDisplay)
    }

    /// Pure: what became of the windows, in words.
    nonisolated static func outcome(total: Int, byOrder: Int, missing: Int, failed: Int, noDisplay: Int) -> Outcome {
        var notes: [String] = []
        if byOrder > 0 { notes.append(byOrder == 1 ? "1 had another name and was placed by its order" : "\(byOrder) had another name and were placed by their order") }
        if noDisplay > 0 { notes.append(noDisplay == 1 ? "1 was on a display that isn't connected" : "\(noDisplay) were on a display that isn't connected") }
        if failed > 0 { notes.append(failed == 1 ? "1 didn't move" : "\(failed) didn't move") }
        if missing > 0 { notes.append(missing == 1 ? "1 isn't open" : "\(missing) aren't open") }
        let text = notes.isEmpty ? nil : notes.joined(separator: "; ")
        return failed + missing + noDisplay > 0 ? .failed(text ?? "") : .done(text)
    }
}
