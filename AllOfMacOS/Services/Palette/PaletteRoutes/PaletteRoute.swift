import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

/// One screen the launcher pushes over the root search.
enum PaletteRoute: Hashable {
    case tool(LauncherTool)
    case automationCatalog
    case killApps
    /// 7.11: every process, force quit with one Return (Raycast's Kill Process).
    case killProcess
    case uninstallApps
    case uninstallReview(URL)
    case soundDevices
    case clipboard
    case windowLayouts
    case keepAwake
    case system
    /// 6.10: AlDente's controls.
    case battery
    /// 6.11: every app's menu bar item (Ice's search).
    case menuBarItems
    /// 7.4: open tabs of the running browsers.
    case browserTabs
    /// 9.8: tabs of normal windows whose address is open twice.
    case sameTabs
    /// 9.8: files to come back to.
    case fileReminders
    /// 6.9: Quick AI on Claude Code or Codex; 7.0 every model.
    case ai
    /// 7.0: the model picker (⌘P on Ask AI).
    case aiModels
    /// 7.3: what the next question may read (@wiki, @files …).
    case aiRecords
    /// The pending in-panel confirmation (one at a time).
    case confirm
    // 7.2 (Oracle report 05 and the Codex 7.2 review).
    /// A folder's contents (Alfred's and Raycast's file browsing).
    case folder(URL)
    /// One folder rule's dry run.
    case rulePreview(UUID)
    case emoji
    /// 7.23: box drawing, arrows, maths, shapes and currency.
    case symbols
    case snippets
    /// The field takes the new snippet's keyword; the text is fixed.
    case newSnippet(String)
    case scripts
    /// A script's whole output (mode fullOutput).
    case scriptOutput(String)
    /// The field takes a script's argument before it runs.
    case scriptArgument(String)
    /// 7.3: the field takes a snippet's {arg:…} fields, one at a time.
    case snippetArguments(UUID)
    case schedule
    case contacts
    /// LaunchBar's Instant Send: what to do with a row's text.
    case sendTo(PaletteSendPayload)
    /// Waiting for the key a row's hotkey becomes.
    case hotkey(itemID: String, title: String)
    /// 7.3: press a key combination to see everything that uses it.
    case hotkeyFinder
    /// 7.8: the launcher's own look (theme, opacity, material).
    case themes
    /// 7.12 (Codex 30-app #1): naming Search Files' conditions.
    case saveSearch(String)
    /// 7.12 (#2): pick the clipboard text to compare `UUID` with.
    case clipboardCompare(UUID)
    /// 7.12 (#2): the older text against the newer one.
    case clipboardDiff(UUID, UUID)
    /// 7.12 (#3): free times in your calendars, copied as text.
    case availability

    var title: String {
        switch self {
        case .tool(let tool): return tool.title
        case .automationCatalog: return "Configure Automation"
        case .killApps: return "Quit App"
        case .killProcess: return "Kill Process"
        case .uninstallApps: return "Uninstall App"
        case .uninstallReview(let url): return "Uninstall \(url.deletingPathExtension().lastPathComponent)"
        case .soundDevices: return "Sound Devices"
        case .clipboard: return "Clipboard History"
        case .windowLayouts: return "Window Management"
        case .keepAwake: return "Keep Awake"
        case .system: return "System Commands"
        case .battery: return "Battery"
        case .menuBarItems: return "Menu Bar Items"
        case .browserTabs: return "Browser Tabs"
        case .sameTabs: return "Tabs with the Same Address"
        case .fileReminders: return "File Reminders"
        case .ai: return "Ask AI"
        case .aiModels: return "Choose Model"
        case .aiRecords: return "Records for the Next Question"
        case .confirm: return "Confirm"
        case .folder(let url): return url.path == "/" ? "Macintosh HD" : url.lastPathComponent
        case .rulePreview: return "Rule Preview"
        case .emoji: return "Emoji & Symbols"
        case .symbols: return "Symbols"
        case .snippets: return "Snippets"
        case .newSnippet: return "New Snippet"
        case .scripts: return "Script Commands"
        case .scriptOutput: return "Output"
        case .scriptArgument: return "Run Script"
        case .snippetArguments: return "Fill In Snippet"
        case .schedule: return "My Schedule"
        case .contacts: return "Contacts"
        case .sendTo: return "Send To"
        case .hotkey: return "Set Hotkey"
        case .hotkeyFinder: return "Find a Shortcut"
        case .themes: return "Launcher Theme"
        case .saveSearch: return "Save Search"
        case .clipboardCompare: return "Compare With…"
        case .clipboardDiff: return "Compare Clipboard Texts"
        case .availability: return "Copy Free Times"
        }
    }

    var placeholder: String {
        switch self {
        case .tool(let tool): return tool.placeholder
        case .automationCatalog: return "Find an automation action…"
        case .killApps: return "Search running apps…"
        case .killProcess: return "Search processes by name or PID…"
        case .uninstallApps: return "Search installed apps…"
        case .uninstallReview: return "Filter the items to remove…"
        case .soundDevices: return "Search outputs, inputs and volume…"
        case .clipboard: return "Search clipboard history…"
        case .windowLayouts: return "Search layouts…"
        case .keepAwake: return "Search durations…"
        case .system: return "Search system commands…"
        case .battery: return "Search battery controls…"
        case .menuBarItems: return "Search menu bar items, even those behind the notch…"
        case .browserTabs: return "Search open tabs by title or address…"
        case .sameTabs: return "Search tabs that are open twice…"
        case .fileReminders: return "Search files to come back to…"
        case .ai: return "Ask anything…"
        case .aiModels: return "Search models…"
        case .aiRecords: return "Filter sources — ↩ adds or removes one"
        case .confirm: return "↑↓ to choose, ↩ to confirm, esc to go back"
        case .folder: return "Filter this folder…"
        case .rulePreview: return "Filter the files…"
        case .emoji: return "Search emoji and symbols — fire, heart, 불, 하트…"
        case .symbols: return "Search symbols — arrow, box, sum, won, 화살표…"
        case .snippets: return "Search snippets by keyword or text…"
        case .newSnippet: return "Type the keyword that expands it, such as ;sig"
        case .scripts: return "Search script commands…"
        case .scriptOutput: return "Filter the output…"
        case .scriptArgument: return "Type the argument, then ↩"
        case .snippetArguments: return "Type the field or pick a row, then ↩ (esc leaves the text as it was)"
        case .schedule: return "Search the next seven days…"
        case .contacts: return "Search names, companies, addresses or numbers…"
        case .sendTo: return "Where should it go?"
        case .hotkey: return "Press the new shortcut (esc cancels)"
        case .hotkeyFinder: return "Press a shortcut to see what uses it (esc goes back)"
        case .themes: return "↑↓ tries a theme on the launcher, ↩ keeps it"
        case .saveSearch: return "Name this search, such as 이번 주 견적서"
        case .clipboardCompare: return "Search the text to compare with…"
        case .clipboardDiff: return "↑↓ goes from change to change"
        case .availability: return "Type 30, 45, 60 or 90 for the meeting's minutes…"
        }
    }

    var symbol: String {
        switch self {
        case .tool(let tool): return tool.symbol
        case .automationCatalog: return "bolt"
        case .killApps: return "xmark.octagon"
        case .killProcess: return "bolt.horizontal.circle"
        case .uninstallApps, .uninstallReview: return "trash"
        case .soundDevices: return "hifispeaker.2"
        case .clipboard: return "doc.on.clipboard"
        case .windowLayouts: return "rectangle.split.3x1"
        case .keepAwake: return "cup.and.saucer"
        case .system: return "gearshape.2"
        case .battery: return "battery.75percent"
        case .menuBarItems: return "menubar.rectangle"
        case .browserTabs, .sameTabs: return "square.on.square"
        case .fileReminders: return "bell"
        case .ai: return AOMSymbol.ask
        case .aiModels: return "cpu"
        case .aiRecords: return "tray.full"
        case .confirm: return "exclamationmark.triangle"
        case .folder: return "folder"
        case .rulePreview: return "folder.badge.gearshape"
        case .emoji: return "face.smiling"
        case .symbols: return "function"
        case .snippets, .newSnippet, .snippetArguments: return "text.badge.plus"
        case .scripts, .scriptOutput, .scriptArgument: return "terminal"
        case .schedule: return "calendar"
        case .contacts: return "person.crop.circle"
        case .sendTo: return "paperplane"
        case .hotkey, .hotkeyFinder: return "keyboard"
        case .themes: return "paintpalette"
        case .saveSearch: return "magnifyingglass.circle"
        case .clipboardCompare, .clipboardDiff: return "arrow.left.arrow.right.square"
        case .availability: return "calendar.badge.clock"
        }
    }

    /// Typing filters this screen's rows (a confirmation has two fixed rows).
    var isSearchable: Bool {
        switch self {
        case .confirm, .hotkey, .hotkeyFinder: return false
        default: return true
        }
    }

    /// 7.2: ⌘1…⌘9 run a row at once only where no row quits, trashes or
    /// changes the Mac (the root, Emoji, Snippets, Clipboard, files, models).
    var allowsQuickRun: Bool {
        switch self {
        case .emoji, .symbols, .snippets, .clipboard, .folder, .aiModels, .windowLayouts, .soundDevices, .sendTo, .contacts, .schedule,
             .clipboardCompare:
            return true
        case .tool(let tool):
            if case .files = tool { return true }
            return tool == .network
        default:
            return false
        }
    }
}
