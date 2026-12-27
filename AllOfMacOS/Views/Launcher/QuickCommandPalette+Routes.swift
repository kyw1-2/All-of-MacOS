import AOMCore
import AppKit
import SwiftUI

extension PaletteRoute {
    /// These screens only edit a draft. Neither entry nor dismissal should
    /// touch a provider, even when the composer opens directly without text.
    func runScreenEffect(_ effect: (PaletteRoute) -> Void) {
        switch self {
        case .ai, .aiModels, .aiRecords: return
        default: effect(self)
        }
    }
}

extension QuickCommandPalette {
    // MARK: Screens

    func push(_ route: PaletteRoute) { push(route, inPlaceOf: nil) }

    /// Another screen in this one's place (the next Homebrew list, the
    /// enclosing folder): Back still leads to the row this one was opened
    /// from. 9.3.1: closing this one and opening the other noted this one's
    /// row instead, so Back landed on the first result.
    func replaceScreen(with route: PaletteRoute) {
        guard let left = navigation.pop() else { push(route); return }
        left.route.runScreenEffect { leave($0) }
        push(route, inPlaceOf: left)
    }

    private func push(_ route: PaletteRoute, inPlaceOf left: PaletteFrame?) {
        navigation.push(route, query: left?.returnQuery ?? query,
                        selection: left == nil ? selectedID ?? results.first?.id : left?.returnSelection)
        pendingSelection = nil
        let hadQuery = !query.isEmpty
        query = ""
        selectedID = nil
        // 7.8: the Theme screen opens on the theme in use.
        if route == .themes {
            let current = Self.themeRowPrefix + AOMLauncherAppearance.shared.theme.id
            if hadQuery { pendingSelection = current } else { selectedID = current }
        }
        actionTarget = nil
        route.runScreenEffect { enter($0) }
        isFieldFocused = true
        remakeRows()
    }

    func pop() {
        guard let frame = navigation.pop() else { return }
        frame.route.runScreenEffect { leave($0) }
        actionTarget = nil
        if frame.returnQuery == query {
            selectedID = frame.returnSelection
        } else {
            pendingSelection = frame.returnSelection
            query = frame.returnQuery
        }
        // 9.3.1: one folder is kept at a time, the last one read. Back in the
        // folder above it, nothing but Enclosing Folder was listed.
        if let folder = Self.folderToRead(navigation.current, kept: data.folder?.url) { data.browse(folder) }
        isFieldFocused = true
        remakeRows()
    }

    /// Pure: the folder a screen shows, when another one was read since.
    static func folderToRead(_ route: PaletteRoute?, kept: URL?) -> URL? {
        guard case .folder(let url)? = route, url != kept else { return nil }
        return url
    }

    /// What a screen starts when it opens.
    private func enter(_ route: PaletteRoute) {
        enter72(route)
        switch route {
        case .tool(.brew(let tab, let term)):
            let brew = HomebrewModel.shared
            brew.prepare(tab, refresh: true)
            if tab == .search {
                brew.searchText = term
                if !term.isEmpty { brew.whenIdle { if brew.searchText == term, brew.tab == .search { brew.search() } } }
            }
        case .tool, .automationCatalog, .folder, .rulePreview, .emoji, .symbols, .snippets, .newSnippet, .scripts, .scriptOutput,
             .scriptArgument, .snippetArguments, .schedule, .contacts, .sendTo, .hotkey, .themes, .saveSearch,
             .clipboardCompare, .clipboardDiff, .fileReminders: break
        case .availability: enterAvailability()
        case .hotkeyFinder: PaletteHotkeyFinder.shared.shortcut = nil
        case .killApps: screens.watchApps(true)
        case .killProcess: screens.watchProcesses(true)
        case .uninstallReview(let app): screens.beginUninstall(app)
        case .soundDevices: screens.loadSound()
        // Read once when the screen opens, never per keystroke.
        case .battery: HardwareCareModel.shared.refreshBattery()
        case .menuBarItems: screens.loadMenuBarItems()
        case .browserTabs: screens.loadBrowserTabs()
        case .sameTabs: screens.loadSameTabs()
        case .uninstallApps, .clipboard, .windowLayouts, .keepAwake, .system, .ai, .aiModels, .aiRecords, .confirm: break
        }
    }

    /// What it stops when it goes (a screen still lower on the stack keeps its own).
    private func leave(_ route: PaletteRoute) {
        leave72(route)
        switch route {
        case .killApps where !navigation.frames.contains { $0.route == .killApps }:
            screens.watchApps(false)
        case .killProcess where !navigation.frames.contains { $0.route == .killProcess }:
            screens.watchProcesses(false)
        case .uninstallReview:
            screens.endUninstall()
        case .sendTo:
            sendingClip = nil
        case .soundDevices:
            screens.clearSound()
        case .browserTabs:
            screens.clearBrowserTabs()
        case .sameTabs:
            screens.clearSameTabs()
        case .menuBarItems:
            screens.clearMenuBarItems()
        case .confirm:
            confirmation = nil
        case .clipboardDiff:
            PaletteDiffJob.shared.clear()
        case .themes:
            // A theme only tried on goes back to the saved one.
            AOMLauncherAppearance.shared.preview(nil)
        default:
            break
        }
    }
}
