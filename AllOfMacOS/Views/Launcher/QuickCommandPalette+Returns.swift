import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// 9.8: two screens of the launcher, the files to come back to and the tabs
// that are open twice.

extension QuickCommandPalette {
    // MARK: Files to come back to

    var fileReminders: [FileReturn] {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { return FileReturn.samples }
#endif
        return FileReturnStore.shared.items
    }

    /// The later ones too; Today has only its own day.
    func fileReminderRows() -> [PaletteItem] {
        let now = Date()
        return fileReminders.map { item in
            let place = FileReminders.actions(for: item, now: now)
            return screenRow("return.\(item.id)", item.name, FileReturnPlan.words(item.due, now: now), icon: "doc",
                             group: item.due <= now ? "Due" : "Coming Up",
                             primary: PaletteAction(title: "Show in Finder", symbol: "folder") { FileReminders.show(item.id) },
                             // The same list as on Today, without what the first press does.
                             secondaries: place.filter { $0.title != "Show in Finder" }.map { action in
                                 PaletteAction(title: action.title, symbol: action.identity.symbol,
                                               effect: action.title == "Done" ? .stay : .close) { action.run() }
                             },
                             image: NSWorkspace.shared.icon(for: UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data))
        }
    }

    // MARK: Tabs with the same address

    func sameTabRows() -> [PaletteItem] {
        guard let read = screens.sameTabs else { return [] }
        var used: [String: Int] = [:]
        var rows = ExactTabGroups.groups(read.tabs).flatMap { group -> [PaletteItem] in
            var heading = "\(group.tabs.count) × \(group.host)"
            // Two addresses that differ only in what isn't shown.
            used[heading, default: 0] += 1
            if let count = used[heading], count > 1 { heading += " (\(count))" }
            return group.tabs.map { tab in
                var row = screenRow("same.\(tab.id)", tab.title, Self.place(of: tab), icon: "globe", group: heading,
                                    primary: PaletteAction(title: "Show Tab", symbol: "arrow.up.forward.app") { show(tab) },
                                    secondaries: [PaletteAction(title: "Read Again", symbol: "arrow.clockwise", effect: .stay) { screens.loadSameTabs() }],
                                    image: AOMIconCache.app(tab.browserID))
                row.keywords = group.host
                return row
            }
        }
        for problem in read.problems {
            rows.append(screenRow("same.problem.\(problem)", "Couldn’t Read All Tabs", problem, icon: "exclamationmark.triangle", group: "Not read",
                                  primary: read.isRefused
                                    ? PaletteAction(title: "Open Automation Settings") {
                                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
                                    }
                                    : PaletteAction(title: "Read Again", symbol: "arrow.clockwise", effect: .stay) { screens.loadSameTabs() }))
        }
        return rows
    }

    static func place(of tab: OpenTab) -> String { [tab.browser, "Window \(tab.window)", "Tab \(tab.index)"].aomMetaLine() }

    private func show(_ tab: OpenTab) {
        Task { @MainActor in
            switch await NormalWindowTabReader.show(tab) {
            case .shown: break
            case .changed: GestureHUD.shared.show(title: "The Tab Changed", detail: "It was closed, moved or went to another page. Open the list again.", icon: "square.on.square")
            case .failed(let reason): GestureHUD.shared.show(title: "Couldn’t Show the Tab", detail: "\(tab.browser): \(reason)", kind: .failure)
            }
        }
    }

    /// What the two screens say while they have no rows.
    var returnsHeader: RouteHeader? {
        switch navigation.current {
        case .fileReminders? where fileReminders.isEmpty:
            return RouteHeader(symbol: "bell", tint: AOMBrand.graphite, title: "No File Reminders",
                               detail: "On the Drop Shelf, right-click a file and choose Remind Me.")
        case .sameTabs? where screens.sameTabs == nil:
            return RouteHeader(symbol: "square.on.square", tint: AOMBrand.graphite, title: "Looking for Tabs Open Twice…",
                               detail: "Each running browser is asked once; the first time, macOS asks to let AOM control it.", busy: true)
        case .sameTabs?:
            guard let read = screens.sameTabs, read.problems.isEmpty, ExactTabGroups.groups(read.tabs).isEmpty else { return nil }
            let words = Self.nothingTwice(read, running: NormalWindowTabReader.running())
            return RouteHeader(symbol: "square.on.square", tint: AOMBrand.graphite, title: words.title, detail: words.detail)
        default: return nil
        }
    }

    /// Pure. "Nothing open twice" is only said of what was read.
    static func nothingTwice(_ read: NormalWindowTabReader.Read, running: [String]) -> (title: String, detail: String) {
        let safari = "Safari doesn’t say which windows are private, so it isn’t read."
        guard !running.isEmpty || read.windows > 0 else {
            return ("No Browser to Read", "Open Chrome, Arc, Edge, Brave or Vivaldi. " + safari)
        }
        return ("No Address Is Open Twice", "\(read.tabs.count.formatted()) \(read.tabs.count == 1 ? "tab" : "tabs") in \(read.windows.formatted()) \(read.windows == 1 ? "window" : "windows") compared. Private windows are left out. " + safari)
    }
}

#if DEBUG || AOM_INTERNAL_PREVIEWS
extension NormalWindowTabReader.Read {
    /// UI preview only.
    static var sample: Self {
        func tab(_ n: Int, _ title: String, _ url: String, _ window: Int, _ index: Int) -> OpenTab {
            OpenTab(browserID: "com.google.Chrome", browser: "Chrome", session: "1", windowID: "\(window)", tabID: "\(n)", window: window, index: index, title: title, url: url)
        }
        return .init(tabs: [tab(1, "2026학년도 2학기 수강신청 안내", "https://example.ac.kr/notice/1024?page=2", 1, 2),
                            tab(2, "Swift Charts", "https://example.org/documentation/charts", 1, 5),
                            tab(3, "2026학년도 2학기 수강신청 안내", "https://example.ac.kr/notice/1024?page=2", 2, 7),
                            tab(4, "Swift Charts", "https://example.org/documentation/charts", 2, 1),
                            tab(5, "2026학년도 2학기 수강신청 안내", "https://example.ac.kr/notice/1024?page=2", 3, 1)],
                     windows: 3)
    }
}
#endif
