import AOMCore
import AppKit
import SwiftUI

/// CleanShot's "What's New" after an update: shown once per new version, in a
/// non-activating floating panel so it never takes focus from the app in use.
/// A first install records the version silently (the tutorial covers that).
enum WhatsNew {
    static let lastSeenKey = "AOMLastSeenVersion"

    struct Item: Identifiable {
        /// 7.40.2: the version the item shipped in. The panel shows only the
        /// items newer than the version last seen; before, a 7.40.1 update
        /// showed the 7.32 list, retired rules included.
        let version: String
        let symbol: String
        let title: String
        let detail: String
        /// The page the item belongs to: the panel groups by it and the badge
        /// takes its hue. nil: the whole app.
        var module: AOMModule? = nil
        /// A pill beside the title, for an item that changes how something
        /// people already use behaves ("New default").
        var note: String? = nil
        var id: String { version + title }
    }

    /// Highlights by version, from CHANGELOG.md's Screens and Safety
    /// sections, bundled so the panel works offline. Newest first.
    static let items: [Item] = [
        // 7.64.0
        Item(version: "7.64.0", symbol: "plus.magnifyingglass", title: "A Magnifier Lens for Presenting",
             detail: "Magnifier Lens shows the screen under the pointer twice as large, in a circle that follows it. It is as big as the spotlight; Esc ends it.",
             note: "New"),
        // 7.63.0
        Item(version: "7.63.0", symbol: "plus.magnifyingglass", title: "Smart Zoom Follows Typing",
             detail: "Suggest Smart Zooms zooms in where you typed and scrolled, not only where you clicked. A recording keeps when and where, never the keys.",
             module: .capture, note: "New"),
        Item(version: "7.63.0", symbol: "phone.down", title: "Meeting Notes Stop With the Call",
             detail: "A meeting recording stops two minutes after the call app lets go of the microphone. An in-person meeting records until you stop it.",
             module: .capture, note: "New"),
        Item(version: "7.63.0", symbol: "arrow.triangle.branch", title: "Link Rules by the App a Link Came From",
             detail: "A link rule can take only the links opened from one app, so Slack's links can open in your work browser.",
             note: "New"),
        Item(version: "7.63.0", symbol: "arrow.uturn.backward", title: "Undo, Numbers and Links Where You Work",
             detail: "Undo a menu bar icon move, type a snap zone in percent, read text from the last area again, and see a file's links in Files.",
             note: "Improved"),
        // 7.62.0
        Item(version: "7.62.0", symbol: "wifi.exclamationmark", title: "Connection Errors Say Why",
             detail: "Remote files and share uploads name the cause when a connection fails: offline, server not found, refused, the clock off, a refused key.",
             module: .files, note: "Fixed"),
        Item(version: "7.62.0", symbol: "rectangle.3.group", title: "Layouts Say When They Replace",
             detail: "Saving windows under a name already in Saved Windows now reads Replace Saved Layout, and a removal that can't be stored keeps the layout.",
             module: .tiling, note: "Fixed"),
        Item(version: "7.62.0", symbol: "gauge.with.dots.needle.67percent", title: "Steadier Home and Faster Checks",
             detail: "Home's Recent Activity stops flickering as runs arrive, a text comparison you moved on from stops, and a PDF that several folder rules read is opened once.",
             note: "Improved"),
        // 7.61.0
        Item(version: "7.61.0", symbol: "terminal", title: "Your Scripts in the Menu Bar",
             detail: "Approve a script in Menu Bar › Scripts and what it prints becomes a menu bar item with its own menu. Most SwiftBar and xbar plugins run as they are.",
             note: "New"),
        Item(version: "7.61.0", symbol: "display", title: "Display Changes Wait to Be Kept",
             detail: "A new resolution, refresh rate or HiDPI setting goes back by itself after 15 seconds unless you keep it, so a dark screen fixes itself.",
             module: .systemTools, note: "Safer"),
        Item(version: "7.61.0", symbol: "checkmark.shield", title: "Choices Act on What You Saw",
             detail: "Replacing selected text, picking from the trigger chooser, saving snap zones and deleting an activation group stop if what they showed changed meanwhile.",
             note: "Safer"),
        // 7.60.0
        Item(version: "7.60.0", symbol: "checkmark.shield", title: "Approvals Run What You Saw",
             detail: "An approval acts only on the items its card showed. If more arrived meanwhile, the card asks again.",
             module: .folderRules, note: "Safer"),
        Item(version: "7.60.0", symbol: "arrow.triangle.2.circlepath", title: "A New Server Syncs From Scratch",
             detail: "Pointing a connection at another server, account or bucket no longer turns files missing there into deletions here.",
             module: .files, note: "Safer"),
        Item(version: "7.60.0", symbol: "lock.doc", title: "Attachments Stay Where You Sent Them",
             detail: "After you switch AI providers, Ask Again sends only the question's words, not the text attached for the first one.",
             note: "Safer"),
        // 7.59.0
        Item(version: "7.59.0", symbol: "archivebox", title: "A Failed Archive Keeps Your File",
             detail: "A new archive replaces a file of the same name only once it is complete. Cancelling leaves the old file as it was.",
             module: .files, note: "Safer"),
        Item(version: "7.59.0", symbol: "trash", title: "Discarded Recordings Go to the Trash",
             detail: "Discard in the interrupted-recording prompt moves the takes to the Trash instead of deleting them.",
             module: .capture, note: "Safer"),
        Item(version: "7.59.0", symbol: "arrow.uturn.backward", title: "Undo Delete Brings Back Images",
             detail: "Undoing a delete in Clipboard restores images, files and other large items, even after the history was saved.",
             module: .clipboard, note: "Fixed"),
        // 7.58.0
        Item(version: "7.58.0", symbol: "eye", title: "Focus Without the Session Timer",
             detail: "Focus quits apps you left idle, saves memory and reminds you to rest. The Pomodoro timer, its countdown and its shortcut are gone.",
             module: .focus, note: "Changed"),
        // 7.57.0
        Item(version: "7.57.0", symbol: "paintpalette", title: "One Family of Colors",
             detail: "Every tool's color has the same weight in Light and Dark, reads on the sidebar, and none looks like a warning.", note: "Changed"),
        // 7.56.0
        Item(version: "7.56.0", symbol: "cursorarrow.click", title: "Closing Panels Let Go at Once",
             detail: "A panel on its way out no longer takes the click or key you meant for the window behind it.", note: "Fixed"),
        Item(version: "7.56.0", symbol: "scroll", title: "Scroll Bars Follow Your Setting",
             detail: "With Show scroll bars set to Always in System Settings, AOM's lists keep their scroll bars.", note: "Fixed"),
        Item(version: "7.56.0", symbol: "menubar.rectangle", title: "The Panel Opens Under Its Icon",
             detail: "On any display, or with the menu bar hidden, the menu bar panel opens under its icon and fits the screen.", note: "Fixed"),
        // 7.55.0
        Item(version: "7.55.0", symbol: "sparkles", title: "Panels Fade In and Out",
             detail: "The menu bar panel, What's New, the window switcher and other floating windows no longer pop or vanish.", note: "Changed"),
        Item(version: "7.55.0", symbol: "arrow.up.and.down", title: "The Menu Bar Panel Grows Smoothly",
             detail: "Opening a tool's choices eases the panel taller instead of jumping. Reduce Motion keeps the jump.", note: "Changed"),
        // 7.54.1
        Item(version: "7.54.1", symbol: "arrow.up.arrow.down", title: "Arrow Keys Follow the Tiles",
             detail: "In the menu bar panel, ↑ ↓ move down a column and ← → along a row, and the Drop Shelf is one stop.", note: "Fixed"),
        Item(version: "7.54.1", symbol: "arrow.clockwise", title: "Retry Is a Button Again",
             detail: "When saving copies stops, Retry or Settings… shows on the tile instead of hiding behind its icon.", note: "Fixed"),
        Item(version: "7.54.1", symbol: "speaker.wave.2", title: "The Volume Slider Stays Put",
             detail: "Clicking the knob no longer lowers the volume, and the slider takes the arrow keys. The panel is shorter.", note: "Fixed"),
        // 7.54.0
        Item(version: "7.54.0", symbol: "switch.2", title: "A Menu Bar Panel Like Control Center",
             detail: "Tools are tiles two to a row. Click a tile's round badge to turn it on or off, or its name for its choices.", note: "New"),
        Item(version: "7.54.0", symbol: "speaker.wave.3", title: "Sound Gets Its Own Card",
             detail: "The output, the mixer and the volume sit together. Quick actions are round buttons; the Drop Shelf is a tile.", note: "Changed"),
        Item(version: "7.54.0", symbol: "square.dashed", title: "No More Square Corners",
             detail: "Floating panels drop the dark square outline around their rounded shape, and scroll bars stay thin.", note: "Fixed"),
        Item(version: "7.54.0", symbol: "magnifyingglass", title: "Every Launcher Row Has Its Icon",
             detail: "Tile Window Left Half, Right Half and Dim Behind Front Window no longer show a blank space for their icon.", note: "Fixed"),
        // 7.53.8 (A59: the list had stopped at 7.45)
        Item(version: "7.53.8", symbol: "keyboard", title: "Pick a Tool with the Arrow Keys",
             detail: "In Workspace search, press ↑ or ↓ to choose a tool and Return to open it. Esc clears the choice, then the search.", note: "New"),
        Item(version: "7.53.8", symbol: "speaker.wave.2", title: "Output Changes Say What Happened",
             detail: "The menu bar panel says while it switches the sound output, and names the output still in use if the switch fails.", note: "Changed"),
        // 7.53.7
        Item(version: "7.53.7", symbol: "checkmark.shield", title: "Replace Checks Again Before the Trash",
             detail: "Two-Pane Replace stops if the file in the destination or the one you chose changed while the copy was being prepared.", note: "Safer"),
        Item(version: "7.53.7", symbol: "camera.viewfinder", title: "Check File",
             detail: "Capture marks a saved file that was replaced or is on a disk that isn't connected, and warns before you remove the last copy.", note: "Safer"),
        Item(version: "7.53.7", symbol: "arrow.triangle.2.circlepath", title: "Retry Only What Failed",
             detail: "Convert Media keeps failed files apart. Retry them on purpose; Convert takes only new files.", note: "Changed"),
        // 7.53.6
        Item(version: "7.53.6", symbol: "folder.badge.gearshape", title: "Approvals Show Every Step",
             detail: "Folder Rules lists every step a rule will take before you approve it, and asks again if the rule changes.", note: "Safer"),
        // 7.53.0
        Item(version: "7.53.0", symbol: "magnifyingglass", title: "A Launcher That Takes Typing",
             detail: "Keys you type while the Launcher opens go into its search field, without bringing AOM forward.", note: "Changed"),
        // 7.52.0
        Item(version: "7.52.0", symbol: "rectangle.split.2x2", title: "Window Tiling Shows Where Windows Go",
             detail: "See display profiles, drop areas and destinations, and undo a supported snap from Window Tiling."),
        // 7.51.0
        Item(version: "7.51.0", symbol: "rectangle.3.group", title: "Run or Open, Told Apart",
             detail: "Workspace separates commands that run at once from links that open a tool."),
        // 7.50.0
        Item(version: "7.50.0", symbol: "computermouse", title: "Back and Forward per Browser",
             detail: "Choose mouse clicks or keyboard shortcuts for Back and Forward separately in Chrome and Safari.", note: "New"),
        // 7.45.0
        Item(version: "7.45.0", symbol: "chart.xyaxis.line", title: "Live Stats in the Menu Bar",
             detail: "Click the AOM icon and choose Set Up › System Stats to show CPU, memory or network speed beside the icon.", note: "New"),
        Item(version: "7.45.0", symbol: "book", title: "Find a Task in Setup Guide",
             detail: "Open Setup Guide from the sidebar or Workspace. Search in English or Korean to see what to click next and open the right pane.", note: "New"),
        Item(version: "7.45.0", symbol: "magnifyingglass", title: "Search Settings in Your Own Words",
             detail: "Try “Show CPU and RAM” or “Hide icons” in Settings to find the controls for your menu bar."),
        // 7.44.0
        Item(version: "7.44.0", symbol: "magnifyingglass", title: "A Simpler Launcher",
             detail: "Search results use the full width. Open a preview or choose Ask AI only when you want it; Tab does not send the search.", note: "Changed"),
        Item(version: "7.44.0", symbol: "rectangle.3.group", title: "Everyday Actions in Reach",
             detail: "Workspace gives Quick Actions and active sessions more room and keeps optional suggestions out of Needs Attention.", note: "Changed"),
        Item(version: "7.44.0", symbol: "menubar.rectangle", title: "Arrange Icons or Customize the Panel",
             detail: "The panel opens the right editor for each. Layout distinguishes normally hidden icons from Always Hidden icons.", note: "Changed"),
        Item(version: "7.44.0", symbol: "display", title: "See What Will Change on Each Display",
             detail: "Check the logical and rendered sizes, review the brightness draft, and see the display that Picture in Picture uses.", module: .systemTools),
        Item(version: "7.44.0", symbol: "checkmark.shield", title: "Review Before Removing",
             detail: "Confirm exactly what to move to the Trash or remove from Capture history after reviewing what would be lost.", note: "Safer"),
        // 7.43.2
        Item(version: "7.43.2", symbol: "line.3.horizontal.decrease", title: "Clipboard Filters by Name",
             detail: "The type filters show their names, the match count sits beside them, and Clear Filters keeps the pinboard you are in.",
             note: "Changed"),
        Item(version: "7.43.2", symbol: "timer", title: "See When Focus Ends",
             detail: "Before you start, Focus shows when the session and its break would end; the length sits above the timer.",
             note: "New"),
        Item(version: "7.43.2", symbol: "cpu", title: "Processor Low and Peak",
             detail: "System Tools' processor chart shows its low and peak, and the categories keep their names on a second line.",
             note: "Changed"),
        // 7.43.1
        Item(version: "7.43.1", symbol: "menubar.rectangle", title: "A Calmer Menu Bar Panel",
             detail: "One switch on top, then what is running, the quick actions as round buttons, the sound output with the Drop Shelf, and the tools as one column: a mark, the name and its switch.",
             note: "Changed"),
        Item(version: "7.43.1", symbol: "camera.viewfinder", title: "Capture Leaves the Main Window Alone",
             detail: "Starting a capture no longer brings All of MacOS's window up, and after the capture the app you were in has the keyboard again.",
             note: "Fixed"),
        Item(version: "7.43.1", symbol: "trash", title: "Review an App in the Launcher",
             detail: "Uninstall App shows the app and related files in the launcher. The current version asks for final confirmation before moving them to the Trash.",
             note: "Changed"),
        // 7.43.0
        Item(version: "7.43.0", symbol: "display", title: "Control Each Display",
             detail: "Open System Tools › Display to check size, brightness and refresh rate or preview a screen in Picture in Picture. Displays is also in the menu bar panel.", module: .systemTools),
        Item(version: "7.43.0", symbol: "menubar.rectangle", title: "Find Menu Bar Icons by Name",
             detail: "Switch panes above the map. Select an icon to see what you can do with it. Restore Default now waits for Apply."),
        Item(version: "7.43.0", symbol: "rectangle.3.group", title: "A Workspace That Fits",
             detail: "Open the mixer, displays and shortcuts beside the launcher. Use View for a single column or to fold tools and recent activity."),
        // 7.42.3
        Item(version: "7.42.3", symbol: "pin", title: "A Pinned Window Doesn't Take Your Typing",
             detail: "With a window pinned, the cursor passing over it no longer leaves its app in front: the launcher gets what you type, and the mouse's Back reaches the browser. A click or a key inside the pin keeps it in front as before.",
             note: "Fixed"),
        // 7.42.2
        Item(version: "7.42.2", symbol: "menubar.rectangle", title: "What Is Running, Beside AOM's Icon",
             detail: "A recording shows REC 04m, Focus 18m, and the icon stands alone when nothing runs. Keep one value there too: the weather, the shelf, the volume or the battery (Settings › Menu Bar › AOM Menu).",
             note: "New"),
        Item(version: "7.42.2", symbol: "rectangle.portrait.topthird.inset.filled", title: "A Panel That Shows Its Order",
             detail: "Stop and Save leads while you record, a tool's choices open in place, the Drop Shelf sits under the sound output, and the bottom says Open All of MacOS and All Commands.",
             note: "Changed"),
        Item(version: "7.42.2", symbol: "keyboard", title: "Keys That Do What You See",
             detail: "Return with nothing found searches the launcher, Esc steps back one level at a time, the Launcher button shows ⌘K, and a welcome shortcut another action uses asks to move.",
             note: "Fixed"),
        // 7.42.1
        Item(version: "7.42.1", symbol: "bolt", title: "No Wait After Launch",
             detail: "With a long clipboard history, the window answered only after up to half a minute while old copies were checked for passwords and keys. That check now runs in the background.",
             module: .clipboard, note: "Fixed"),
        Item(version: "7.42.1", symbol: "keyboard", title: "Arrow Keys in the Panel's Choices",
             detail: "In the menu bar panel, → moves into a tool's choices, ↑ ↓ pick one, Return runs it and ← or Esc go back to the tool. Settings shows Windows and Typing whole in a narrow sidebar, and the main sidebar's group titles are easier to read.",
             note: "Fixed"),
        // 7.42.0
        Item(version: "7.42.0", symbol: "command", title: "The Right Shortcuts in the Launcher",
             detail: "Go to a page in ⌘K shows the ⌘ number the View menu really uses, in sidebar order. Help › Keyboard Shortcuts and Show Cheat Sheet open them from the main window.",
             note: "Fixed"),
        Item(version: "7.42.0", symbol: "slider.horizontal.3", title: "Settings in Smaller Panes",
             detail: "Window snapping and trackpad gestures moved to Windows & Gestures, and input sources and dictation to Typing & Input, so General is a short list again.",
             note: "Changed"),
        Item(version: "7.42.0", symbol: "menubar.rectangle", title: "Menu Bar Items Say What Is Going On",
             detail: "The pane's button reads Read Icons Again, ⌘F goes to the filter, and an empty list says whether nothing matched, a read is running or no icons were read yet.",
             note: "Improved"),
        Item(version: "7.42.0", symbol: "arrow.up.arrow.down", title: "The Menu Bar Panel Takes the Arrow Keys",
             detail: "↑ ↓ move through the modules, Return turns one on or off, → opens its choices and Esc steps back. Off is an outline, on a filled circle.",
             note: "New"),
        Item(version: "7.42.0", symbol: "textformat.size", title: "Captions You Can Read",
             detail: "Small descriptions across the app use the 4.5:1 guide color, Files' selection greys when the window is in the background, and dialogs name what their button does.",
             note: "Improved"),
        Item(version: "7.42.0", symbol: "keyboard", title: "Set Shortcuts in the Welcome",
             detail: "The welcome's shortcut rows record a new shortcut in place, and Esc goes back a page.",
             note: "New"),
        // 7.41.0
        Item(version: "7.41.0", symbol: "photo.on.rectangle", title: "One Capture on Screen",
             detail: "The stage, the strip and the inspector show the same capture, and VoiceOver names each one by when it was taken and its size.",
             module: .capture, note: "Fixed"),
        Item(version: "7.41.0", symbol: "return", title: "Return Stays on This Mac",
             detail: "When nothing on this Mac matches, the launcher says so and Return searches your files. Ask AI is a separate action; use the arrows to select it.",
             note: "New default"),
        Item(version: "7.41.0", symbol: "tray", title: "The Shelf First",
             detail: "Files opens on what is on the Drop Shelf; the ways to open it fold under it.",
             module: .files, note: "Changed"),
        Item(version: "7.41.0", symbol: "slider.vertical.3", title: "Apps Before Devices",
             detail: "Audio lists the playing apps right under the output, with the device cards after them even when Devices is open.",
             module: .audio, note: "Changed"),
        Item(version: "7.41.0", symbol: "arrow.clockwise", title: "Read Icons Again Where It Is Asked For",
             detail: "Every Menu Bar pane offers the retry beside “scan incomplete”, and help buttons click across their whole square.",
             note: "Improved"),
        Item(version: "7.41.0", symbol: "hifispeaker", title: "A HomePod History That Lasts",
             detail: "Dropouts, missed deadlines and a run that ended while streaming are kept for 14 days; ⌘K › Check HomePod Audio sums them up.",
             module: .audio, note: "New"),
        // 7.40.2
        Item(version: "7.40.2", symbol: "globe", title: "Input Sources Hold After the Launcher",
             detail: "An app opened from the launcher types in its own input source again, even when it was already in front, and letting go of ⌘ no longer stops the switch.",
             note: "Fixed"),
        Item(version: "7.40.2", symbol: "record.circle", title: "Stopping a Recording Tells the Truth",
             detail: "Stopping from Workspace says “Added to Capture history”, or why the take couldn't be saved, in red.",
             module: .capture, note: "Fixed"),
        Item(version: "7.40.2", symbol: "xmark.octagon", title: "Failures Look Like Failures",
             detail: "An automation run or a copy that fails shows red, and Workspace marks the automation until it runs again.",
             module: .automation, note: "Fixed"),
        Item(version: "7.40.2", symbol: "doc.on.clipboard", title: "Clipboard Says When It Isn't Saving",
             detail: "Workspace and the menu bar say “Paused with AOM” or “Locked, Try Again” instead of “Saving history”.",
             module: .clipboard, note: "Fixed"),
        Item(version: "7.40.2", symbol: "power", title: "Pages Say When Their Module Is Off",
             detail: "Files and Folder Rules show “Turned Off in Settings › Modules” with Turn On, instead of “is on”.",
             module: .files, note: "Fixed"),
        Item(version: "7.40.2", symbol: "magnifyingglass", title: "One Find Command",
             detail: "Edit › Find… (⌘F) goes to the search on every page that has one, and every keyboard area shows where the keys go.",
             note: "Changed"),
        Item(version: "7.40.2", symbol: "arrow.uturn.backward", title: "Undo That Lasts",
             detail: "Files' Restore Defaults and excluded apps undo with ⌘Z after the toast is gone; deleting a menu bar preset asks first.",
             note: "Improved"),
        // 7.40.1
        Item(version: "7.40.1", symbol: "externaldrive.badge.xmark", title: "Remote Deletes Stay on Their Server",
             detail: "Delete… names the server and the full path, and is withdrawn when the server, folder or row changes.",
             module: .files, note: "Fixed"),
        Item(version: "7.40.1", symbol: "lock.doc", title: "Hidden Secrets Stay Hidden",
             detail: "A search by meaning no longer finds a concealed secret, and toasts name it by its lock label.",
             module: .clipboard, note: "Fixed"),
        Item(version: "7.40.1", symbol: "trash", title: "A Recording Isn't Lost to One Click",
             detail: "Discard… asks first, with the time recorded so far.",
             module: .capture, note: "Fixed"),
        Item(version: "7.40.1", symbol: "sparkle.magnifyingglass", title: "Search by Meaning on the Clipboard Page",
             detail: "The sparkle switch from the shelf is on the library's toolbar too.",
             module: .clipboard, note: "New"),
        Item(version: "7.40.1", symbol: "menubar.rectangle", title: "Find a Menu Bar Icon by Its App",
             detail: "A field above the layout map finds icons by app or name.",
             note: "New"),
        // 7.40.0
        Item(version: "7.40.0", symbol: "timer", title: "Timers Past an Hour",
             detail: "Recording clocks say 1:15:00 instead of 75:00, and VoiceOver reads the time in words.",
             module: .capture, note: "Fixed"),
        Item(version: "7.40.0", symbol: "pause.circle", title: "The Menu Bar Panel Says When AOM Is Paused",
             detail: "A first line “All of MacOS is paused” with Resume beside it.",
             note: "Improved"),
        Item(version: "7.40.0", symbol: "keyboard", title: "Sheets Answer Esc and Return",
             detail: "Zone editing, Restore Layout and other sheets cancel with Esc and confirm with Return.",
             note: "Improved"),
        Item(version: "7.40.0", symbol: "hand.raised", title: "Logs Keep Private Things Private",
             detail: "Typed keys, paths and the app in front are no longer kept in the system log.",
             note: "Improved"),
    ]

    /// 7.40.2: the items newer than `lastSeen`, up to `current`. Without a
    /// last-seen version (the preview) it is the current release line.
    static func items(since lastSeen: String?, upTo current: String) -> [Item] {
        items.filter { item in
            guard compare(item.version, current) != .orderedDescending else { return false }
            if let lastSeen, !lastSeen.isEmpty { return compare(item.version, lastSeen) == .orderedDescending }
            return item.version.split(separator: ".").prefix(2) == current.split(separator: ".").prefix(2)
        }
    }

    /// Numeric dotted-version order ("7.40.10" after "7.40.9").
    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    /// Pure decision: show for an update, never for a first install or a re-launch.
    static func shouldShow(lastSeen: String?, current: String) -> Bool {
        guard let lastSeen, !lastSeen.isEmpty else { return false }
        return lastSeen != current
    }

    @MainActor
    static func presentIfUpdated(defaults: UserDefaults = .standard) {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard !current.isEmpty else { return }
        // Isolated previews can show the panel for review
        // (`--aom-preview-whats-new`) without reading or recording the
        // last-seen version; real launches never take this path.
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-whats-new") {
            WhatsNewPanelController.shared.show(version: current, items: items(since: nil, upTo: current))
            return
        }
        let lastSeen = defaults.string(forKey: lastSeenKey)
        switch launchStep(lastSeen: lastSeen, current: current, hasNews: !items(since: lastSeen, upTo: current).isEmpty) {
        case .record:
            defaults.set(current, forKey: lastSeenKey)
        case .keep:
            break
        case .show:
            // 7.53.8 (A59): the version counts as seen once the panel is
            // closed, not before anything was shown.
            WhatsNewPanelController.shared.show(version: current, items: items(since: lastSeen, upTo: current)) {
                defaults.set(current, forKey: lastSeenKey)
            }
        }
    }

    enum LaunchStep: Equatable { case record, keep, show }

    /// Pure (A59): a first install or a re-launch records the version; an
    /// update with nothing to show leaves the last seen one, so the next
    /// release with news lists everything since.
    static func launchStep(lastSeen: String?, current: String, hasNews: Bool) -> LaunchStep {
        guard shouldShow(lastSeen: lastSeen, current: current) else { return .record }
        return hasNews ? .show : .keep
    }

    /// Help › What's New: this release line, any time.
    @MainActor
    static func presentFromHelp() {
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let line = items(since: nil, upTo: current)
        WhatsNewPanelController.shared.show(version: current, items: line.isEmpty ? Array(items.prefix(6)) : line)
    }
}

@MainActor
final class WhatsNewPanelController {
    static let shared = WhatsNewPanelController()
    private var panel: NSPanel?
    private var onClose: (() -> Void)?

    func show(version: String, items: [WhatsNew.Item], onClose: (() -> Void)? = nil) {
        self.onClose = onClose
        let hosting = NSHostingView(rootView: WhatsNewView(version: version, items: items) { [weak self] in self?.close() })
        // As tall as the list, up to `maxHeight`; a longer list scrolls, a
        // short one leaves no empty glass under it.
        let fitting = hosting.fittingSize.height
        let height = fitting.isFinite && fitting > 0
            ? min(WhatsNewView.maxHeight, max(WhatsNewView.minHeight, ceil(fitting))) : WhatsNewView.maxHeight
        let size = NSSize(width: WhatsNewView.width, height: height)
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .floating
            AOMHUDWindow.configure(p)
            p.isMovableByWindowBackground = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            return p
        }()
        panel.contentView = hosting
        self.panel = panel
        guard let screen = NSScreen.underPointer else { return }
        let visible = screen.visibleFrame
        let margin = AOMSpace.x5
        panel.setFrame(NSRect(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin,
                              width: size.width, height: size.height), display: true)
        AOMHUDWindow.present(panel)
    }

    func close() {
        if let panel { AOMHUDWindow.dismiss(panel) }
        panel = nil
        let done = onClose
        onClose = nil
        done?()
    }
}

/// The panel: a page-style header, one section card per module with a row
/// per item (module badge, title, optional pill, detail), and the actions.
/// Floating chrome outside, opaque cards inside, as on every AOM page.
private struct WhatsNewView: View {
    /// 380 → 460 wide, 500 → 600 tall at most, for 13 pt text.
    static let width: CGFloat = 460
    /// The panel grows with its list up to this height, then the list scrolls.
    static let maxHeight: CGFloat = 600
    /// A floor for the measured height (the header, one row and the buttons).
    static let minHeight: CGFloat = 200

    let version: String
    let items: [WhatsNew.Item]
    let close: () -> Void

    /// The items in their order, grouped by module (the app-wide ones first).
    private var sections: [(title: String, items: [WhatsNew.Item])] {
        var titles: [String] = []
        var grouped: [String: [WhatsNew.Item]] = [:]
        for item in items {
            let title = item.module?.title ?? "Everywhere"
            if grouped[title] == nil { titles.append(title) }
            grouped[title, default: []].append(item)
        }
        return titles.map { ($0, grouped[$0] ?? []) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x5) {
            ForEach(sections, id: \.title) { section in
                // A card group, not `AOMSection`: the section's first-divider
                // cover is drawn past the card's corners and showed as a
                // white line on the panel's glass.
                AOMCardGroup(section.title) {
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { index, item in
                        WhatsNewRow(item: item, showsDivider: index > 0)
                    }
                }
            }
            Text("Items marked New default change how something you already use behaves; each one says where to turn it off.")
                .aomText(AOMFont.callout, AOMColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.x1)
        }
        .padding(.bottom, AOMSpace.x1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(alignment: .center, spacing: AOMSpace.x3) {
                // The panel's identity, like the page headers: a squircle
                // with the release's glyph.
                AOMModuleBadge(symbol: "sparkles", size: AOMIcon.headerBadge)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("What's New")
                        .aomText(AOMFont.pageStatus, AOMColor.text)
                    Text("All of MacOS \(version)")
                        .aomText(AOMFont.callout, AOMColor.textSecondary)
                }
                Spacer(minLength: AOMSpace.x2)
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(AOMFont.title.weight(.regular))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("Close")
                .accessibilityLabel("Close What's New")
            }
            // The whole list when it fits (the panel is then exactly as tall
            // as it), a scroll view once the panel reaches `maxHeight`.
            ViewThatFits(in: .vertical) {
                list
                // No scroller: with "Show scroll bars: Always" a legacy
                // scroller drew a black track on the panel's glass, and
                // `.hidden` still shows it under that setting; `.never` doesn't.
                ScrollView { list }
                    .scrollIndicators(.aomQuiet)
            }
            HStack(spacing: AOMSpace.x2) {
                Button("Full Release Notes") {
                    if let url = URL(string: "https://github.com/kyw1-2/All-of-MacOS/releases") { NSWorkspace.shared.open(url) }
                }
                Spacer(minLength: AOMSpace.x2)
                Button("Continue", action: close)
                    .keyboardShortcut(.defaultAction)
                    .aomPrimaryButton()
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: Self.width)
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
    }
}

/// One highlight as a section row: the module badge, the title with its
/// pill, and the detail in full (rows elsewhere keep to one line; these are
/// read once, so nothing is truncated).
private struct WhatsNewRow: View {
    let item: WhatsNew.Item
    var showsDivider = true
    /// The row's module squircle: the Workspace tile size (design-336 b.7).
    static let badge: CGFloat = AOMIcon.tileBadge

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            AOMModuleBadge(symbol: item.symbol, size: Self.badge)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(item.title)
                        .aomText(AOMFont.headline, AOMColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note = item.note { AOMStatusPill(note, tone: .info) }
                }
                Text(item.detail)
                    .aomText(AOMFont.callout, AOMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x3)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowInset + Self.badge + AOMSpace.x3) }
        }
        .accessibilityElement(children: .combine)
    }
}
