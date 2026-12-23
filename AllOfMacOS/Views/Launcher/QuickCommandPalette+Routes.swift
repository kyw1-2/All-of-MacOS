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

    func push(_ route: PaletteRoute) {
        navigation.push(route, query: query, selection: selectedID ?? results.first?.id)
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
        generation &+= 1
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
        isFieldFocused = true
        generation &+= 1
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
             .clipboardCompare, .clipboardDiff: break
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
