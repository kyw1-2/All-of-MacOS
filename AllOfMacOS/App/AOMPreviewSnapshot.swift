#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// Isolated previews only (`--aom-preview-snapshot <folder>`): once the
/// windows have settled (`--aom-preview-snapshot-delay <seconds>`, 4 by
/// default) every visible window draws its own view hierarchy into
/// `<folder>/window-<n>.png`, so a review needs no Screen Recording
/// permission for another process. The image is AppKit's own rendering
/// (`cacheDisplay`): the behind-window blur and system glass are not in it,
/// so it shows layout, type, panes and colours over a transparent backdrop.
/// The folder must be inside the temporary directory, like the preview's.
/// The delay counts from `start`, the end of any `--aom-preview-visit`.
@MainActor
enum AOMPreviewSnapshot {
    static func scheduleIfRequested(after start: TimeInterval = 0) {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-snapshot"),
              args.indices.contains(index + 1) else { return }
        let folder = URL(fileURLWithPath: args[index + 1]).resolvingSymlinksInPath().standardizedFileURL
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard folder.path.hasPrefix(temporary) else { return }
        var delay: TimeInterval = 4
        if let i = args.firstIndex(of: "--aom-preview-snapshot-delay"), args.indices.contains(i + 1),
           let value = Double(args[i + 1]), (0.5...60).contains(value) { delay = value }
        DispatchQueue.main.asyncAfter(deadline: .now() + start + delay) {
            MainActor.assumeIsolated {
                // 7.37 (D6): the main window at the size asked for again
                // (showing it may have fitted it to CI's smaller screen), and
                // a moment for the pages to lay out at that width.
                AOMPreviewWindowFrame.apply()
                AOMPreviewWindowFrame.applySettingsWidthIfRequested()
                DispatchQueue.main.asyncAfter(deadline: .now() + settle) {
                    MainActor.assumeIsolated { write(to: folder) }
                }
            }
        }
    }

    /// Time for SwiftUI to lay the pages out again after a resize.
    static let settle: TimeInterval = 1.2

    private static func write(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 200 && $0.frame.height > 32 }
        for (number, window) in windows.enumerated() {
            // The frame view includes the toolbar and title bar.
            guard let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            // 7.37 (D6): beside each picture, the size it was asked for and
            // the size it is (written first: the matrix waits for a PNG).
            if let data = try? JSONSerialization.data(withJSONObject: report(window, rep, view), options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: folder.appendingPathComponent("window-\(number).json"))
            }
            try? rep.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("window-\(number).png"))
        }
    }

    /// Requested size, NSWindow frame and content layout rect (pt), backing
    /// scale and PNG size (px); for the main window whether it has the frame
    /// asked for (the contract: the window's frame, title bar and toolbar
    /// included) or was held at its minimum. For every window the layout the
    /// pages chose and noted, and where its lists are scrolled.
    private static func report(_ window: NSWindow, _ rep: NSBitmapImageRep, _ view: NSView) -> [String: Any] {
        var info: [String: Any] = [
            "title": window.title,
            "frame": [Double(window.frame.width), Double(window.frame.height)],
            "contentLayoutRect": [Double(window.contentLayoutRect.width), Double(window.contentLayoutRect.height)],
            "backingScaleFactor": Double(window.backingScaleFactor),
            "png": [rep.pixelsWide, rep.pixelsHigh],
            "contract": "frame",
            "accessibility": AOMPreviewAccessibility.report,
            "layout": AOMPreviewLayoutReport.pages,
            "tables": tables(in: view),
        ]
        let sections = AOMPreviewSection.read(in: view)
        if !sections.isEmpty { info["sections"] = sections }
        let replay = AOMLauncherPreviewReplay.shared
        if replay.stage != "idle" { info["launcherReplayStage"] = replay.stage }
        if !replay.inactive.isEmpty { info["launcherInactive"] = replay.inactive }
        if let launcher = window as? AOMLauncherPanel {
            info["launcherKeyboard"] = [
                "globalEditorKept": replay.editorKept,
                "sameHost": replay.sameHost(launcher),
                "active": NSApp.isActive,
                "front": NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier,
                "key": launcher.isKeyWindow && NSApp.keyWindow === launcher,
                "visible": launcher.alphaValue == 1,
                "editor": launcher.queryOwnsEditor
            ] as [String: Any]
        }
        if let requested = AOMPreviewWindowFrame.requested(for: window) {
            info["requested"] = [Double(requested.width), Double(requested.height)]
            info["reached"] = AOMPreviewWindowFrame.reached(frame: window.frame.size, requested: requested)
            info["fit"] = AOMPreviewWindowFrame.fit(frame: window.frame.size, requested: requested).rawValue
        }
        // 7.38 (review): the menu bar sample's lanes, so every tab can be
        // checked for the same 18 items (a real read used to replace them).
        if MenuBarLayoutModel.showsSample {
            let lanes = MenuBarLayoutModel.shared.lanes
            info["menuBarSample"] = [
                "shown": (lanes[.shown] ?? []).map(\.id),
                "hidden": (lanes[.hidden] ?? []).map(\.id),
                "alwaysHidden": (lanes[.alwaysHidden] ?? []).map(\.id),
            ]
        }
        return info
    }

    /// Every table's row count and the rows inside its visible rect (a
    /// SwiftUI List on macOS is a table), so a check reads where a list is
    /// scrolled instead of reading the picture.
    private static func tables(in root: NSView) -> [[String: Any]] {
        var found: [[String: Any]] = []
        func walk(_ view: NSView) {
            if let table = view as? NSTableView {
                var facts: [String: Any] = ["rows": table.numberOfRows]
                let visible = table.rows(in: table.visibleRect)
                if visible.length > 0 { facts["visible"] = [visible.location, visible.location + visible.length - 1] }
                found.append(facts)
            }
            view.subviews.forEach(walk)
        }
        walk(root)
        return found
    }
}

/// Isolated previews only. `--aom-preview-visit 2,5,6,2` selects those pages
/// (1-based, as `--aom-preview-tab`) 0.8 s apart, ending on the last, so a
/// review sees pages that were kept alive. `--aom-preview-search <text>` then
/// types the text into the selected page's toolbar search field.
@MainActor
enum AOMPreviewVisit {
    static let interval: TimeInterval = 0.8
    /// Time for the last page's toolbar to appear before searching.
    static let searchDelay: TimeInterval = 0.4

    static var pages: [AOMMainTab] {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-visit"),
              args.indices.contains(index + 1) else { return [] }
        return args[index + 1].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            .filter { AOMMainTab.allCases.indices.contains($0 - 1) }
            .map { AOMMainTab.allCases[$0 - 1] }
    }

    static var searchText: String? {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, let index = args.firstIndex(of: "--aom-preview-search"),
              args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    /// Starts the visits and the search; returns when the sequence ends,
    /// in seconds from now.
    static func runIfRequested(_ appState: AppState) -> TimeInterval {
        let pages = pages
        for (position, tab) in pages.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(position) * interval) {
                MainActor.assumeIsolated { appState.selectedMainTab = tab }
            }
        }
        var end = pages.isEmpty ? 0 : Double(pages.count - 1) * interval
        if let text = searchText {
            end += searchDelay
            DispatchQueue.main.asyncAfter(deadline: .now() + end) {
                NotificationCenter.default.post(name: AOMToolbarSearchField.previewSearch, object: text)
            }
        }
        return end
    }
}
#endif
