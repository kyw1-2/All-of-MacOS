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
    /// sections, bundled so the panel works offline. Newest first. 7.65: the
    /// releases from 7.55 on; Full Release Notes has the rest.
    static let items: [Item] = [
        // 9.30
        Item(version: "9.30.0", symbol: "photo.badge.arrow.down", title: "Converted Photos Keep Their Date",
             detail: "The day a photo was taken, its camera and its resolution go along when it is converted. A transparent background is white in a JPEG.",
             note: "Improved"),
        Item(version: "9.30.0", symbol: "macwindow.on.rectangle", title: "No Window Left Behind",
             detail: "If AOM ended while windows waited in another workspace or at the edge, they come back also when their app was slow to answer or the monitor is gone.",
             note: "Improved"),
        // 9.29.1
        Item(version: "9.29.1", symbol: "text.viewfinder", title: "Capture Text with Live Text",
             detail: "Press ⇧⌘2 and drag over text to copy it. Instant capture tries macOS Live Text first for supported languages. Vision takes over if needed.",
             note: "New default"),
        // 9.29
        Item(version: "9.29.0", symbol: "stop.circle", title: "Automations Stop Whole",
             detail: "Stopping one also stops the script it started and lets go of the window it was moving. Repeated typing stays in the app where it began.",
             note: "Improved"),
        Item(version: "9.29.0", symbol: "calendar.badge.clock", title: "Schedules Keep Their Time",
             detail: "Sleep, another time zone and daylight saving no longer make a daily automation run twice or not at all.",
             note: "Improved"),
        // 9.28
        Item(version: "9.28.0", symbol: "macwindow", title: "One Thing Leads Each Page",
             detail: "Pictures, lists and readings start higher, with fewer buttons over them. In Capture the other ways to capture are in More; in Menu Bar six settings are in All Settings; in Recap two actions are in the ··· menu.",
             note: "Improved"),
        Item(version: "9.28.0", symbol: "rectangle.3.group", title: "Today, Quieter",
             detail: "Next leads. Agent Limits shows one figure per agent, This Mac shows three readings, and the secondary lists are shorter. The full details stay in the menu bar and Settings.",
             note: "Improved"),
        Item(version: "9.28.0", symbol: "chart.bar", title: "No DeepSeek Harness Usage",
             detail: "AOM no longer reads or shows the DSH add-on's Codex usage. Claude Code, Codex and Antigravity are the agents in the limits table.",
             note: "Removed"),
        // 9.27
        Item(version: "9.27.0", symbol: "folder.badge.plus", title: "Automations in Folders",
             detail: "Choose several in the Automations list and put them into a folder at once. Your folders fold, and nothing about how the automations run changes.",
             note: "New"),
        // 9.26
        Item(version: "9.26.0", symbol: "sun.max", title: "Today Reads at a Glance",
             detail: "What comes next, your agents' usage and when it resets, this Mac and what you made are on the page, without a press. AOM opens here now.",
             note: "New"),
        Item(version: "9.26.0", symbol: "play.circle", title: "Quick Actions Are in Start",
             detail: "Focus, Keep Awake, New Automation and your pinned automations are in the Start menu at the top. Customize puts the card of quick actions back.",
             note: "Moved"),
        Item(version: "9.26.0", symbol: "point.3.connected.trianglepath.dotted", title: "Moved Files Are Found",
             detail: "Move or rename a file with AOM, and the clipboard history, captures, the shelf and linked items follow it.",
             note: "Improved"),
        Item(version: "9.26.0", symbol: "arrow.triangle.branch", title: "Automations Keep Their Own Capture",
             detail: "The steps after a capture or recording wait until it is saved and use that one.",
             note: "Improved"),
        // 9.23
        Item(version: "9.23.0", symbol: "square.grid.2x2", title: "All Tools in the Sidebar",
             detail: "Every page and utility, listed by what you want to do, in a row of its own under Today.",
             note: "New"),
        Item(version: "9.23.0", symbol: "rectangle.split.1x2", title: "Each Page Shows Its Parts",
             detail: "Files, Focus, automations, folder rules and Menu Bar name what they hold near the top, so less waits further down or in a menu.",
             note: "Improved"),
        Item(version: "9.23.0", symbol: "person.2.badge.gearshape", title: "AI & Agents, Data & Backup",
             detail: "Two Settings pages have names that say what is in them. Agent accounts and their usage are in the first.",
             note: "Renamed"),
        Item(version: "9.23.0", symbol: "doc.badge.plus", title: "Clips as Files, Pictures Ready to Share",
             detail: "Save a picture or text from the clipboard as a file, or drag it into an app. Prepare Sharing Copies makes new pictures without the place and camera details."),
        Item(version: "9.23.0", symbol: "doc.on.doc", title: "Compare Before You Replace",
             detail: "When a name is taken, Compare shows whether the two files are the same. Download Source shows where a file came from."),
        Item(version: "9.23.0", symbol: "text.viewfinder", title: "Check Screen Text Before It Is Copied",
             detail: "Review Text Before Copying shows the picture beside the words, so you can correct a number first."),
        Item(version: "9.23.0", symbol: "questionmark.circle", title: "Why It Didn't Work",
             detail: "Eject tells you what macOS said, Explain This Shortcut shows what became of a press, and Network Connections shows open ports and traffic too."),
        // 9.22
        Item(version: "9.22.0", symbol: "lock.rotation", title: "Two-Factor Codes Lock with the Screen",
             detail: "The codes lock as soon as your screen does, and a QR scan that was still running then adds nothing.",
             note: "Improved"),
        Item(version: "9.22.0", symbol: "rectangle.stack", title: "Scenes Know What Is Open",
             detail: "A page open only in a private window is opened again, and nothing opens twice when a browser couldn't be read in full.",
             note: "Improved"),
        // 9.21
        Item(version: "9.21.0", symbol: "eye.slash", title: "Private Stays Private",
             detail: "What you copied as private stays so through every kind of paste, and connected agents no longer see hidden or expired items.",
             note: "Improved"),
        Item(version: "9.21.0", symbol: "checkmark.shield", title: "It Looks Again Before It Acts",
             detail: "Folder rules, folder copies and passwords from the Keychain stop when the file, folder or field is another one by then.",
             note: "Improved"),
        // 9.20
        Item(version: "9.20.0", symbol: "externaldrive.badge.checkmark", title: "Moves and Backups Check Twice",
             detail: "Moving to another disk removes the original only when everything in the copy is there. A backup leaves alone what changed meanwhile.",
             note: "Improved"),
        Item(version: "9.20.0", symbol: "person.crop.circle.badge.checkmark", title: "Codex Sign-In Followed",
             detail: "When you sign Codex in to another account outside AOM, its name and limits change here too.",
             note: "Fixed"),
        // 9.19
        Item(version: "9.19.0", symbol: "scroll", title: "Pages Keep Their Width",
             detail: "With scroll bars that always show, going from page to page no longer waits after the Menu Bar page was open.",
             note: "Fixed"),
        Item(version: "9.19.0", symbol: "moon.zzz", title: "Quiet When Nobody Is There",
             detail: "While the screen is locked AOM looks for less, and it waits for fewer files when it starts.",
             note: "Improved"),
        // 9.18
        Item(version: "9.18.0", symbol: "menubar.rectangle", title: "The Panel Opens at Its Size",
             detail: "It no longer grows step by step while it fills in, and unfolding the Codex or Claude list brings no scroll bar.",
             note: "Faster"),
        Item(version: "9.18.0", symbol: "hare", title: "Pages Come Back at Once",
             detail: "Going back to a page you had open no longer draws every other open page with it.",
             note: "Faster"),
        Item(version: "9.18.0", symbol: "sidebar.left", title: "Seven Pages First",
             detail: "The other six are under More Pages, with the keys they had. View › Show All Pages in Sidebar brings every page back.",
             note: "New default"),
        Item(version: "9.18.0", symbol: "gauge.with.dots.needle.50percent", title: "A Calmer Reading",
             detail: "Processor, memory and network in the menu bar are read every 5 seconds. Settings › Menu Bar has 2 and 10 seconds too.",
             note: "New default"),
        Item(version: "9.18.0", symbol: "person.2", title: "Another Codex Account in One Press",
             detail: "Use in Codex, in the menu bar panel’s list of accounts. The account that was there is kept.",
             note: "New"),
        Item(version: "9.18.0", symbol: "waveform.path.ecg", title: "What AOM Is Doing",
             detail: "Settings › Modules shows AOM’s own use of the Mac, and which parts work now, each with its switch.",
             note: "New"),
        // 9.17
        Item(version: "9.17.0", symbol: "lock.doc", title: "Nothing Written Over",
             detail: "Notes, folder rules and histories that can’t be read are kept as they are, never replaced by an empty one.",
             note: "Fixed"),
        Item(version: "9.17.0", symbol: "macwindow.on.rectangle", title: "Windows Find Their Way Back",
             detail: "The place of a stashed window is written down before it moves, and kept until the window is back.",
             note: "Fixed"),
        Item(version: "9.17.0", symbol: "photo.on.rectangle", title: "Captures Stay",
             detail: "One just taken or edited is still there after a crash, and saving a video never replaces a file that came meanwhile.",
             note: "Fixed"),
        // 9.16
        Item(version: "9.16.0", symbol: "gauge.with.dots.needle.67percent", title: "Every Account’s Usage",
             detail: "Press the rings in the menu bar panel: all your Claude Code and Codex accounts, with Add Account and Sign In in the same list.",
             note: "New"),
        Item(version: "9.16.0", symbol: "checkmark.circle", title: "On, and Working",
             detail: "A feature that is on but waits for a permission, a device or an app says what it waits for."),
        Item(version: "9.16.0", symbol: "folder.badge.gearshape", title: "Run All, Before and After",
             detail: "Folder Rules show what they would do first, and what was done, skipped and failed afterwards."),
        Item(version: "9.16.0", symbol: "eye.slash", title: "Hide Contents",
             detail: "Covers your clips while you share the screen. Off until you turn it on.",
             note: "New"),
        Item(version: "9.16.0", symbol: "wand.and.stars", title: "New Automation, Step by Step",
             detail: "What sets it off, what it does, and a review that says where it works and what it conflicts with.",
             note: "Changed"),
        Item(version: "9.16.0", symbol: "magnifyingglass", title: "Ask in Korean",
             detail: "The launcher reads sums, dates, timers, apps and commands by their Korean names, also with the wrong input source on."),
        // 9.15
        Item(version: "9.15.0", symbol: "calendar", title: "Press a Day",
             detail: "In the menu bar panel’s month, a day says when you are busy on it. Titles stay out."),
        Item(version: "9.15.0", symbol: "clock", title: "One Clock",
             detail: "Every page writes a time the same way, 18:30.",
             note: "Changed"),
        Item(version: "9.15.0", symbol: "gearshape", title: "Settings That Say Their Name",
             detail: "Dictation, the mouse, clipboard images and world clocks are rows like the rest, under their own titles.",
             note: "Changed"),
        Item(version: "9.15.0", symbol: "macwindow", title: "What Was Found",
             detail: "App Updates, Repositories and the other tool windows open with the answer: “2 Updates”.",
             note: "Changed"),
        // 9.14.1
        Item(version: "9.14.1", symbol: "checkmark.circle", title: "Words That Fit",
             detail: "The closed notch island says “Approval” whole when an agent waits. Open it for the rest.",
             note: "Fixed"),
        Item(version: "9.14.1", symbol: "line.3.horizontal.decrease", title: "The Filter Says Its Choice",
             detail: "Over the Automation list it is the app's or group's own name.",
             note: "Fixed"),
        // 9.14
        Item(version: "9.14.0", symbol: "textformat", title: "Names on the Buttons",
             detail: "Window places, the Audio views and the buttons that add a rule or an automation say what they do.",
             note: "Changed"),
        Item(version: "9.14.0", symbol: "text.magnifyingglass", title: "Search by Meaning, by Name",
             detail: "In Clipboard it is a button beside the search field, no longer a second magnifier in the toolbar.",
             note: "Changed"),
        Item(version: "9.14.0", symbol: "menubar.rectangle", title: "Where an Icon Went",
             detail: "Menu Bar says whether an icon is behind the notch, cut off at the edge or not found.",
             note: "Changed"),
        Item(version: "9.14.0", symbol: "checkmark.circle", title: "Needs Approval",
             detail: "The notch island shows the whole words when an agent waits for you.",
             note: "Fixed"),
        // 9.13.1
        Item(version: "9.13.1", symbol: "note.text", title: "Edit One Calculation",
             detail: "In Scratchpad, changing a line no longer calculates all the unchanged formulas again."),
        Item(version: "9.13.1", symbol: "key", title: "A Key Stays With Its Server",
             detail: "If you already use a custom AI server, save its key once in Settings → AI. Default servers and DeepSeek Harness keep working without this step.",
             note: "Changed"),
        // 9.13
        Item(version: "9.13.0", symbol: "stop.circle", title: "Stop Means Stop",
             detail: "Exports, scroll captures, archives and transfers end at once when you stop them, and leave no half files.",
             note: "Fixed"),
        Item(version: "9.13.0", symbol: "arrow.down.doc", title: "Only Whole Files",
             detail: "A download that breaks off never replaces your file, and an archive never holds a cut one.",
             note: "Fixed"),
        Item(version: "9.13.0", symbol: "circle.dotted.circle", title: "A Ring for DeepSeek Harness",
             detail: "The Codex account you use in DeepSeek Harness stands beside the other agents, with its own limits.",
             note: "New"),
        Item(version: "9.13.0", symbol: "bolt", title: "Automations Say What Happened",
             detail: "A late answer no longer changes a stopped run, and a click or copy that failed is reported as failed.",
             note: "Fixed"),
        // 9.12
        Item(version: "9.12.0", symbol: "square.on.circle", title: "Calmer Pages",
             detail: "White glass instead of grey slabs, one large main tool on a page, and color only where it says something.",
             note: "Changed"),
        Item(version: "9.12.0", symbol: "calendar", title: "Today Starts with What Is Next",
             detail: "Your schedule and agent usage come before how the Mac is. Focus and Keep Awake are beside the title.",
             note: "Changed"),
        Item(version: "9.12.0", symbol: "checkmark.circle", title: "Twelve Faults Mended",
             detail: "Undo in files and pinboards, long scroll captures, Paste As with several tables, minimized windows and more.",
             note: "Fixed"),
        Item(version: "9.12.0", symbol: "minus.circle", title: "Ten Features Fewer",
             detail: "Dock previews, Touch Bar controls, server watch and seven more are gone. Automations keep their other steps.",
             note: "Removed"),
        // 9.11
        Item(version: "9.11.0", symbol: "sum", title: "The Total of What You Selected",
             detail: "Select a list of amounts and Text Actions shows what they come to. Press it to copy the total.",
             note: "New"),
        Item(version: "9.11.0", symbol: "list.number", title: "Pictures as Steps",
             detail: "Select several captures or pictures and copy them as one, numbered and under each other, ready to paste.",
             note: "New"),
        Item(version: "9.11.0", symbol: "tablecells", title: "Tables That Arrive Whole",
             detail: "A Markdown table pastes as cells, and a CSV whose Korean breaks in Excel gets a copy that opens correctly.",
             note: "New"),
        Item(version: "9.11.0", symbol: "calendar", title: "Count Weekdays",
             detail: "Type “10 weekdays from today” or “평일 10일 후” in the launcher. Weekends are skipped, holidays are not.",
             note: "New"),
        // 9.10
        Item(version: "9.10.0", symbol: "switch.2", title: "Press It Anywhere",
             detail: "Switches and tools are big capsules, as in Control Center: symbol, name and state in one, lit while on."),
        Item(version: "9.10.0", symbol: "gauge.with.dots.needle.50percent", title: "A Fuller Menu Bar Panel",
             detail: "System shows the connection, the busiest apps, battery time and heat. Tools has sliders, Wi-Fi, Bluetooth, Dark and more."),
        Item(version: "9.10.0", symbol: "macwindow", title: "A See-Through Page",
             detail: "The main window lets the desktop through, with fewer lines and more room. Reduce Transparency keeps it solid."),
        Item(version: "9.10.0", symbol: "speaker.wave.2", title: "Sound That Keeps to Your Choice",
             detail: "The volume limit only turns down, music you muted stays muted, and recordings follow an app that restarts."),
        // 9.9
        Item(version: "9.9.0", symbol: "hare", title: "It Answers First",
             detail: "The sidebar changes with your press, and a page not opened before follows. Pages you pass on the way are no longer built."),
        Item(version: "9.9.0", symbol: "folder.badge.gearshape", title: "Less Work Behind It",
             detail: "Folder Rules, recent files, file search, Paste Once and receipts do the same with far less work on long lists."),
        // 9.8
        Item(version: "9.8.0", symbol: "bell", title: "Come Back to a File",
             detail: "Remind Me, in the Drop Shelf's menu, brings a file back in 30 minutes, tomorrow or when you say. Today keeps it until it's done.",
             note: "New"),
        Item(version: "9.8.0", symbol: "tablecells", title: "Receipts as Rows",
             detail: "Scan receipts with your iPhone and copy date, merchant, amount and currency into a spreadsheet, checked beside the picture.",
             note: "New"),
        Item(version: "9.8.0", symbol: "quote.opening", title: "Copy with Source",
             detail: "Text Actions can copy a selection with the title and address of its page. The launcher also finds tabs that are open twice.",
             note: "New"),
        // 9.7
        Item(version: "9.7.0", symbol: "checklist", title: "Ready to Hand In?",
             detail: "Check Submission, in the Drop Shelf's menu, says whether the files are all there, fit a limit together and clash by name.",
             note: "New"),
        // 9.6
        Item(version: "9.6.3", symbol: "folder", title: "Check Each File Before Syncing",
             detail: "Even in large server folders, sync checks the next file before uploading or deleting. If someone added a file there since the preview, it stays in place."),
        Item(version: "9.6.2", symbol: "calendar.day.timeline.left", title: "The Day Comes First",
             detail: "The menu bar panel has the weather and what comes next in one place, and Today leads with your agenda on a busy day."),
        Item(version: "9.6.2", symbol: "checkmark.shield", title: "Files Stay Whole",
             detail: "Archives, received files, backups and exports never take the place of one that is there, and Undo changes only what it did."),
        Item(version: "9.6.2", symbol: "magnifyingglass", title: "Every Tool by Name",
             detail: "The search in All Features finds utilities too, in English and Korean: try mirror, 용량 or 카메라."),
        Item(version: "9.6.1", symbol: "cloud.sun", title: "The Hours Ahead",
             detail: "With nothing planned, Now in the menu bar panel shows the weather hour by hour, with the chance of rain.",
             note: "New"),
        Item(version: "9.6.1", symbol: "battery.75percent", title: "This Mac on One Line",
             detail: "Battery time left, free storage and the emptiest connected device stand under the agents. Press a ring to see when its limit resets."),
        // 9.6.0
        Item(version: "9.6.0", symbol: "text.magnifyingglass", title: "Find on Screen",
             detail: "Run Find on Screen in the launcher and type a word: every match in the front window is marked, even in a picture. Return goes to the next.",
             note: "New"),
        Item(version: "9.6.0", symbol: "paperclip", title: "Attach What You Just Downloaded",
             detail: "The panel beside an Open dialog lists new downloads and screenshots. A press selects one there."),
        Item(version: "9.6.0", symbol: "arrow.right.to.line", title: "Go to the Window Beside",
             detail: "Focus Window Left, Right, Above and Below bring the keyboard there. Run them in the launcher or give them shortcuts."),
        Item(version: "9.6.0", symbol: "eye.slash", title: "Cover Faces",
             detail: "The screenshot editor puts a solid cover on each face it finds, to check and change before you share."),
        // 9.5.9
        Item(version: "9.5.9", symbol: "checkmark.circle", title: "Presses That Do What They Say",
             detail: "Focus never replaces a running session, layouts are never saved over each other, and Run to Here asks only when a step would run twice.",
             note: "New"),
        Item(version: "9.5.9", symbol: "arrow.counterclockwise", title: "Nothing Lost on the Way",
             detail: "A failed export keeps your edits, scans take more pages, pinboard rules can be undone, and a repository that couldn’t be read says so."),
        // 9.5.8
        Item(version: "9.5.8", symbol: "circle.circle", title: "100% in Full",
             detail: "A limit that is used up shows its whole figure beside the ring in the menu bar panel. Pop-up menus are gray on every page, and tool windows line up.",
             note: "New"),
        Item(version: "9.5.8", symbol: "folder", title: "Hide a Recent Folder",
             detail: "Beside an Open or Save dialog, right-click a recent folder and choose Hide from Recent. Undo is right there, and Files can show it again."),
        // 9.5.7
        Item(version: "9.5.7", symbol: "macwindow", title: "Quieter Pages",
             detail: "Every page shares one set of margins and text sizes. A chosen row is a soft gray, small text is easier to read, and buttons are easier to hit.",
             note: "New"),
        Item(version: "9.5.7", symbol: "sun.max", title: "Today in One Look",
             detail: "Agent usage and what is next stand first, with recent activity beside them and the day’s figures in a line under the date."),
        // 9.5.6
        Item(version: "9.5.6", symbol: "chart.pie", title: "Usage Details",
             detail: "Open a ring in Now or a row in Today to see each model, reset time and last reading. Refresh one agent or all three. Installing agy asks once, then goes on to Google’s sign-in.",
             note: "New"),
        Item(version: "9.5.6", symbol: "macwindow", title: "Review Before Applying",
             detail: "Check matching files before a one-time run, see which windows can move when your displays changed, and inspect an automation run step by step."),
        // 9.5.5
        Item(version: "9.5.5", symbol: "circle.circle", title: "Agent Rings in the Panel",
             detail: "The menu bar panel shows Claude Code, Codex and Antigravity on one line again: a ring with the app’s icon and its two percentages beside it.",
             note: "New"),
        // 9.5.4
        Item(version: "9.5.4", symbol: "macwindow", title: "Calmer Pages",
             detail: "Today, Automation, Recap and System Tools begin with what you do there. Charts, the forecast and long sentences open with one press and stay as you leave them.",
             note: "New"),
        Item(version: "9.5.4", symbol: "tablecells", title: "Agent Usage by Name",
             detail: "Claude Code, Codex and Antigravity have a row each on Today, with five hours and seven days side by side."),
        // 9.5.3
        Item(version: "9.5.3", symbol: "bolt", title: "Answers Sooner",
             detail: "What you choose in the launcher runs as the launcher goes away. A clipboard search keeps up with your typing in a long history."),
        // 9.5.2
        Item(version: "9.5.2", symbol: "link", title: "Connect the Coding Agents Here",
             detail: "Set Up gets Google’s command for Antigravity and opens its sign-in. Sign In does the same for Claude and Codex. Nothing to type in Terminal.",
             note: "New"),
        Item(version: "9.5.2", symbol: "rectangle.compress.vertical", title: "More Room in Small Windows",
             detail: "Recap’s poster, long automation sentences and Clipboard’s filters take less room in a low or narrow window."),
        // 9.5.1
        Item(version: "9.5.1", symbol: "circle.circle", title: "A Ring for Each Agent",
             detail: "Claude, Codex and Antigravity stand beside AOM’s icon, each app’s own icon in a ring that fills as it is used. In the panel they are one line, with the five hours and the week beside them.",
             note: "New"),
        Item(version: "9.5.1", symbol: "link", title: "Claude’s Desktop App Tells Its Limits",
             detail: "Press Connect in Settings › AI, and the app hands AOM its percentages while you work in it. No sign-in in Terminal.",
             note: "New"),
        // 9.5.0
        Item(version: "9.5.0", symbol: "gauge.with.dots.needle.33percent", title: "Rings for the Coding Agents",
             detail: "The menu bar panel shows what is used of Claude Code’s, Codex’s and Antigravity’s limits. Codex answers before its first session too.",
             note: "New"),
        Item(version: "9.5.0", symbol: "macwindow.on.rectangle", title: "Windows Find Their Way Back",
             detail: "Plug a monitor in again and its windows return to their places. Workspaces bring up another group of windows with a number.",
             note: "New"),
        Item(version: "9.5.0", symbol: "doc.text.magnifyingglass", title: "Any File by Its Name",
             detail: "Type / and a name in the launcher. Also new: searchable PDFs, a word when a download is done, similar photos and App Updates.",
             note: "New"),
        Item(version: "9.5.0", symbol: "record.circle", title: "Record What an App Plays",
             detail: "One app’s sound, or the whole Mac’s, goes into a file without the microphone.",
             note: "New"),
        Item(version: "9.5.0", symbol: "arrow.triangle.branch", title: "Copy Rules",
             detail: "What you copy is cleaned up or handed to an automation, by what it is and where it comes from.",
             module: .clipboard, note: "New"),
        Item(version: "9.5.0", symbol: "moon.zzz", title: "Apps Rest in the Background",
             detail: "Apps you choose slow down or stop while another one is in front. Switch it on in Settings › General.",
             note: "New"),
        // 9.4.1
        Item(version: "9.4.1", symbol: "doc.on.clipboard", title: "Every Copy Is Shown",
             detail: "Copies that look like passwords or keys are no longer hidden or deleted after a day. What password managers mark as confidential is still never recorded.",
             module: .clipboard, note: "Changed"),
        // 9.4.0
        Item(version: "9.4.0", symbol: "tablecells", title: "Copy Table",
             detail: "Select a table on the screen and paste its cells into Numbers, Excel or Google Sheets. It is in More Capture Modes, the launcher and every capture's menu.",
             note: "New"),
        Item(version: "9.4.0", symbol: "selection.pin.in.out", title: "Finish on the Selection",
             detail: "Copy, Save, Annotate or Pin with ⌘C, ⌘S, ⌘E and ⌘P before the picture is taken. 1, 2 and 3 draw an arrow, a box and a cover on it.",
             note: "New"),
        Item(version: "9.4.0", symbol: "timeline.selection", title: "A Timeline for Recordings",
             detail: "Trim, move shortcut labels and zooms, and see the pauses before they are cut, all under the player. ⌘Z takes back every edit.",
             note: "New"),
        Item(version: "9.4.0", symbol: "square.stack.3d.up", title: "Save What's Open",
             detail: "Apps, windows, tabs, folders and documents become a scene. Running it opens only what isn't open and says what it did.",
             note: "New"),
        Item(version: "9.4.0", symbol: "server.rack", title: "Local Servers and Repositories",
             detail: "Which project answers on which port, and what isn't committed or pushed yet. Both look only while their window is open.",
             note: "New"),
        Item(version: "9.4.0", symbol: "switch.2", title: "Small Helpers, Off at First",
             detail: "Drag windows from anywhere, move files with ⌘X, a volume limit and more. Search for them in Settings.",
             note: "New"),
        Item(version: "9.4.0", symbol: "speaker.wave.2", title: "App Volume Goes by Ear",
             detail: "A step sounds the same at any height, as with the main volume. The number beside an app can differ from before; its sound does not.",
             note: "Changed"),
        // 9.3.0
        Item(version: "9.3.0", symbol: "list.bullet.rectangle", title: "One List of Tasks",
             detail: "Backups, transfers, conversions and archives go on when their window is closed. A list in the toolbar and in the menu bar panel shows how far each is, with Stop and Retry.",
             note: "New"),
        Item(version: "9.3.0", symbol: "ellipsis.circle", title: "The Same Actions Everywhere",
             detail: "The bar at the foot, the right-click menu and “…” have the same words, order and keys. Choose several captures, clips, automations or files and do it to all of them.",
             note: "Improved"),
        Item(version: "9.3.0", symbol: "space", title: "Space Chooses in the Galleries",
             detail: "Space starts choosing captures or clips, and ⌘Y shows one large. The icon sidebar moved to ⌥⌘S, as ⌘S saves.",
             note: "Changed"),
        Item(version: "9.3.0", symbol: "arrow.uturn.backward", title: "Undo Instead of a Question",
             detail: "What can come back is deleted at once, with Undo. A display mode or a fan setting waits 15 seconds to be kept.",
             note: "Improved"),
        Item(version: "9.3.0", symbol: "app.badge.checkmark", title: "Pick an App by Its Name",
             detail: "Every field that asked for a bundle identifier has one list of open and installed apps. In a step's text, type / to use what the steps before it found.",
             note: "New"),
        Item(version: "9.3.0", symbol: "command", title: "Shortcuts That Don't Collide",
             detail: "Settings says how many shortcuts do two things, and you give them new keys right there. F6 goes from the sidebar to the list, the inspector and the bar.",
             note: "New"),
        // 9.2.1
        Item(version: "9.2.1", symbol: "photo.on.rectangle.angled", title: "Captures Along the Top",
             detail: "⇧⌘6 shows recent captures in a strip at the top of the screen, as ⇧⌘V shows clips at the bottom. Return pastes one, Space shows it large.",
             note: "Changed"),
        Item(version: "9.2.1", symbol: "menubar.rectangle", title: "A Menu Bar You Can See",
             detail: "The menu bar stands apart from a white picture or window under it. Choose how much, or turn it off, in Menu Bar, General.",
             note: "New"),
        // 9.2.0
        Item(version: "9.2.0", symbol: "macwindow.on.rectangle", title: "AOM Stays Behind",
             detail: "Its window no longer comes up with the launcher, after a capture, with a question or at login. Opening AOM from Finder or Spotlight always shows it.",
             note: "Fixed"),
        Item(version: "9.2.0", symbol: "bolt.fill", title: "Out of Your Way",
             detail: "Typing, scrolling and moving windows no longer wait for AOM, long lists stay quick, and what you can't see rests.",
             note: "Improved"),
        Item(version: "9.2.0", symbol: "keyboard", title: "Keys macOS Doesn't Take",
             detail: "⌥1 to ⌥9 run a numbered launcher row, and ⌃⌥1 to ⌃⌥3 choose a context. macOS keeps ⌃1 to ⌃9 for its desktops.",
             note: "Changed"),
        Item(version: "9.2.0", symbol: "record.circle", title: "Recordings Finish",
             detail: "The Mac stays awake while you record, and closing the lid saves what there is. A recording with your voice and the Mac's sound is ready sooner.",
             note: "Improved"),
        Item(version: "9.2.0", symbol: "archivebox.fill", title: "Archives Keep Everything",
             detail: "An app or script out of a ZIP, 7z or tar.xz opens again: the right to run and the links inside are kept, both ways.",
             note: "Fixed"),
        Item(version: "9.2.0", symbol: "sun.horizon.fill", title: "A Day You Can Open",
             detail: "Every event under Now and Next opens its call or Calendar, each kind of event has one color everywhere, and the weather has its own switch.",
             note: "Improved"),
        // 9.1.0
        Item(version: "9.1.0", symbol: "square.on.square", title: "A Quieter Look",
             detail: "macOS's own fields and pop-ups, four corner sizes, flat colors and plain titles. The gradients and glows are gone. Every page reads better with Increase Contrast.",
             note: "Changed"),
        Item(version: "9.1.0", symbol: "sun.horizon.fill", title: "Today Is Two Lists",
             detail: "Now and Next beside Waiting for You, then the day with every hour's weather. Quick Actions, Focus, This Mac and Recent are cards to turn on in Customize Today.",
             note: "Changed"),
        Item(version: "9.1.0", symbol: "checkmark.circle", title: "States as They Are",
             detail: "Record says what it's missing before you start. A charge limit or brightness macOS didn't take shows both figures. Empty text recognition leaves your last copy alone.",
             note: "New"),
        Item(version: "9.1.0", symbol: "bolt.fill", title: "Lighter All Day",
             detail: "Typing no longer passes through AOM's main thread, moving the pointer costs it nothing, and launching with a long clipboard history takes a fraction of the work.",
             note: "Improved"),
        // 9.0.0
        Item(version: "9.0.0", symbol: "paintbrush.fill", title: "A New Look",
             detail: "Round cards on a plain page, the system's glass sidebar, and one icon for each tool wherever it appears. Settings › Appearance has the hue, the highlight color and the contrast.",
             note: "New"),
        Item(version: "9.0.0", symbol: "sun.horizon.fill", title: "Today and Recap",
             detail: "Today opens on the sky outside, with what comes next and the weather of every hour under your day. Recap is your week on one poster, against your own last week.",
             note: "New"),
        Item(version: "9.0.0", symbol: "switch.2", title: "A Panel Like Control Center",
             detail: "Now, System and Tools pages in the menu bar panel. Resize, reorder, remove and add tiles with Edit Controls; each page can have its own menu bar icon.",
             note: "New"),
        Item(version: "9.0.0", symbol: "magnifyingglass", title: "Launcher Scopes and Quick Keys",
             detail: "Scopes sit under the search on ⌘0 to ⌘5, so running a numbered row is now ⌥1 to ⌥9. A Quick Key puts its command first. The launcher opens compact until you type.",
             note: "Changed"),
        Item(version: "9.0.0", symbol: "timer", title: "Timers, Mirror, Colors and Codes",
             detail: "Type “timer 10m”, “qr” and a link, or “password 20”. Mirror checks your camera, Color Studio copies a color in six formats, and Cleaning Mode locks the keys while you wipe them.",
             note: "New"),
        Item(version: "9.0.0", symbol: "capsule.portrait.fill", title: "One Island",
             detail: "What's running, and the volume or capture you just changed, grows from the notch as one black island. Hover to open it; Settings › Menu Bar has separate HUD windows.",
             note: "New"),
        Item(version: "9.0.0", symbol: "textformat", title: "Quiet Text Reads Better",
             detail: "Second lines and hints are darker on every page, and on Today's sky they read at every hour.",
             note: "Fixed"),
        // 8.18.0
        Item(version: "8.18.0", symbol: "capsule.portrait", title: "The Live Strip",
             detail: "What's running hangs from the notch: a Focus round, a recording, a class about to start, a coding agent waiting. Hover to see four, click to go there.",
             note: "New"),
        Item(version: "8.18.0", symbol: "terminal", title: "Coding Agent Alerts",
             detail: "Copy the hook from Menu Bar › Live Strip into Claude Code or Codex. When an agent waits for approval, the strip says which tab, and a click brings it forward.",
             note: "New"),
        Item(version: "8.18.0", symbol: "timer", title: "Focus Plans, Tokens and D-Days",
             detail: "Focus runs a plan of rounds and breaks with a ring and a note after each round. Beside AOM's icon: Focus time, the next event and a D-day you pin from the Launcher.",
             module: .focus, note: "New"),
        Item(version: "8.18.0", symbol: "key.viewfinder", title: "Type Text from the Keychain",
             detail: "A Type Text step can type a login Keychain item instead of saved text. Move Text to Keychain clears the preset and its backups. Activity adds a week recap and Ready to Turn On.",
             note: "New"),
        // 8.17.0
        Item(version: "8.17.0", symbol: "key", title: "No More Password Prompt for Paste History",
             detail: "The key that locks clipboard history now lives in AOM's own folder, readable only by your account. Updates stop asking for your login password; the first launch of 8.17 asks one last time.",
             note: "Fixed"),
        Item(version: "8.17.0", symbol: "trash", title: "Uninstall Sentinel",
             detail: "Turn on Offer Cleanup in System Tools › Uninstall: when an app goes to the Trash, AOM lists what it left behind. Nothing is checked or moved until you choose.",
             note: "New"),
        Item(version: "8.17.0", symbol: "wand.and.rays", title: "Paste Recipes, Notes and Tags",
             detail: "Chain cleanup steps into a recipe, try it on a sample, and have it run for chosen apps. Give clips a note and tags, then search with tag:, note: or has:.",
             note: "New"),
        Item(version: "8.17.0", symbol: "tag", title: "Finder Tags and Workspaces in Files",
             detail: "Add, remove and filter Finder tags in Files, with Undo. Save both panes' folders as a workspace. Storage Map gains a Collector and explains hidden space."),
        // 8.16.0
        Item(version: "8.16.0", symbol: "scope", title: "Show Me Where",
             detail: "Type a command in the Launcher and choose Show Me Where: AOM opens its page and rings the control, without pressing it. Walk Me Through tours a few in order.",
             note: "New"),
        Item(version: "8.16.0", symbol: "list.number", title: "Paste Runbooks",
             detail: "Save a Paste Stack with a name for each step, then run it again: the stack says “2 of 5” and shows which field comes next. Secrets are left out.",
             note: "New"),
        Item(version: "8.16.0", symbol: "note.text", title: "Reference Cards and Spring-Loaded Drops",
             detail: "Pin text, code, links or colours as cards over other apps. Hold a dragged item over a pinboard or a folder and it opens for the drop.",
             note: "New"),
        Item(version: "8.16.0", symbol: "waveform.path", title: "Signal Path and Smart Guides",
             detail: "Audio shows what an app's sound passes through, block by block. The capture editor snaps moved objects to edges, centres, spacing and text."),
        // 8.15.0
        Item(version: "8.15.0", symbol: "wand.and.stars", title: "Smart Rules for Pinboards",
             detail: "Right-click a pinboard and choose Smart Rules… to pin new copies there by kind, app, text, pattern, site or length. Secrets are never filed.",
             note: "New"),
        Item(version: "8.15.0", symbol: "eye", title: "Quick Look in the Launcher",
             detail: "Select a file and press ⌘Y, or Space from the list, to preview it. The preview follows the arrow keys; Space or Esc closes it.",
             note: "New"),
        Item(version: "8.15.0", symbol: "menubar.rectangle", title: "Presets That Switch Themselves",
             detail: "Menu Bar › Presets › Switch Automatically… applies a preset on battery, with an external display, when an app is in front or during work hours.",
             note: "New"),
        Item(version: "8.15.0", symbol: "sun.max", title: "A Livelier Workspace",
             detail: "Workspace greets you with the date and today's work, shows each figure's week as small bars, and shows Today and This Mac together on wide windows."),
        // 8.13.0
        Item(version: "8.13.0", symbol: "gauge.with.dots.needle.33percent", title: "Status in the Menu Bar Panel",
             detail: "The panel now opens with CPU, memory, disk and battery. Click a meter for System Tools, or the battery for its charge limit. Only Save Copies and Drag to Snap remain as tiles.",
             note: "New"),
        Item(version: "8.13.0", symbol: "wand.and.stars", title: "Paste As and Copy As",
             detail: "Right-click a copy to paste it as clean text, a link without tracking, a Markdown link, sorted lines or formatted JSON. Files also have Copy Path As.",
             note: "New"),
        Item(version: "8.13.0", symbol: "eye.slash", title: "Hide Private Info",
             detail: "In the capture editor, Hide Private Info finds email addresses, phone numbers, card numbers and keys in the image and covers them with Secure Blur.",
             note: "New"),
        // 8.12.0
        Item(version: "8.12.0", symbol: "square.grid.2x2.fill", title: "A New Menu Bar Panel",
             detail: "Your tools are now big tiles that light up while they are on; click a tile to switch it. Sound is one thick bar to click or drag, and quick actions are round keys.",
             note: "New"),
        // 8.11.0
        Item(version: "8.11.0", symbol: "switch.2", title: "Clearer Menu Bar Panel",
             detail: "Each tool in the menu bar panel has a round switch that lights in the accent colour while it is on. Pause and Open All of MacOS are now real buttons that dip when pressed.",
             note: "Improved"),
        Item(version: "8.11.0", symbol: "sun.horizon.fill", title: "Display Warmth and Presets",
             detail: "Warm the screen to 4500 K or 2700 K, or only from 20:00 to 07:00, from the menu bar panel or the display menu. Display Presets save each screen's resolution and brightness and bring them back.",
             note: "New"),
        Item(version: "8.11.0", symbol: "checklist", title: "Why a Folder Rule Matched",
             detail: "In a rule's test results, Check Conditions shows which conditions are met and the file's own value. The launcher now reports a finished command in its footer.",
             note: "New"),
        // 8.10.0
        Item(version: "8.10.0", symbol: "power", title: "Cleaner Quit",
             detail: "Quitting, or ending AOM from Terminal, now waits briefly for audio taps and AirPlay streams to close, so nothing is left running behind it.",
             note: "Improved"),
        Item(version: "8.10.0", symbol: "speaker.slash", title: "Mutes That Stay Muted",
             detail: "A muted app is checked each pass and its mute is rebuilt if macOS dropped it. AOM also lets go of apps that stay silent for an hour until they play again.",
             note: "Improved"),
        // 8.9.0
        Item(version: "8.9.0", symbol: "lock.fill", title: "Locked Pinboards",
             detail: "Right-click a pinboard and choose Lock with Touch ID. Its items stay out of history, search, the launcher and AI tools until you open it with Touch ID.",
             note: "New"),
        Item(version: "8.9.0", symbol: "airplay.audio", title: "Audio Permission Recovery",
             detail: "When macOS refuses audio capture, the Audio page offers Try Again, the privacy setting and Relaunch AOM. Relaunch AOM is also in Settings › About.",
             note: "Improved"),
        Item(version: "8.9.0", symbol: "list.bullet", title: "Calmer Lists",
             detail: "List and settings rows no longer light up under the pointer; selection and press still show. Show in History takes a search result back to the full history.",
             note: "Improved"),
        // 8.8.0
        Item(version: "8.8.0", symbol: "eye.slash", title: "Don't Show Again in Free Up Space",
             detail: "Right-click a cache, leftover or other row and choose Don't Show Again. It stays out of later scans until you pick Show Again from Hidden Items. Nothing on disk changes.",
             note: "New"),
        Item(version: "8.8.0", symbol: "hourglass", title: "Clipboard Search While It Loads",
             detail: "Opening Clipboard in the launcher right after launch says the history is being read instead of showing an empty list.",
             note: "Improved"),
        Item(version: "8.8.0", symbol: "sidebar.left", title: "Sidebar Icons on macOS 27",
             detail: "On macOS 27 the sidebar icons take your accent colour, as in Finder and Mail. The menu bar map also says when it shows app icons because Screen Recording is off.",
             note: "Improved"),
        // 8.7.0
        Item(version: "8.7.0", symbol: "globe", title: "Time Zones, Dates and Currencies",
             detail: "Type “time in tokyo”, “3pm pst in seoul”, “크리스마스까지”, “100일 후” or “100 usd in krw”. The answer shows above the results, and Return copies it.",
             note: "New"),
        Item(version: "8.7.0", symbol: "moon.fill", title: "Focus Sessions",
             detail: "Start Focus Session, or type “focus 50m” or “집중 1시간”. Messaging, social and video apps stay hidden until the session ends.",
             module: .focus, note: "New"),
        Item(version: "8.7.0", symbol: "terminal", title: "Script Arguments in the Search",
             detail: "Type a script's name, a space and its argument, then press Return once. The argument screen still opens for the name alone.",
             note: "Improved"),
        // 8.6.0
        Item(version: "8.6.0", symbol: "star", title: "Manage Launcher Favorites",
             detail: "Star the selected app or command, spot saved favorites while searching, or reorder and remove them in Settings without running them.",
             note: "Improved"),
        Item(version: "8.6.0", symbol: "magnifyingglass", title: "Find Earlier Activity",
             detail: "Search the event log within the current period or chart selection, including records beyond the first 50 shown.",
             note: "Improved"),
        Item(version: "8.6.0", symbol: "rectangle.split.2x2", title: "Review Display Profile Changes",
             detail: "Confirm profile replacement or removal for the displays you reviewed. Saving does not turn on automatic switching.",
             note: "Improved"),
        Item(version: "8.6.0", symbol: "line.3.horizontal.decrease", title: "See the Scope Before You Act",
             detail: "Clipboard shows the search scope, Folder Rules separates preview states, and Audio distinguishes saved settings from applied effects.",
             note: "Improved"),
        // 8.5.0
        Item(version: "8.5.0", symbol: "star", title: "Launcher Favorites",
             detail: "Open Actions (⌘K) to pin, remove or move an app or supported command. Favorites sit above Suggestions before you start typing.",
             note: "New"),
        Item(version: "8.5.0", symbol: "return", title: "Return After Korean Composition",
             detail: "When the last Hangul syllable commits and the selected app or page still matches, Return can open it. Other actions still need a separate Return.",
             note: "Improved"),
        // 8.4.0
        Item(version: "8.4.0", symbol: "hand.tap", title: "Buttons That Answer a Press",
             detail: "Buttons and tiles dip when you press them and spring back. Page buttons are a size larger, icon buttons are 28 pt, and an empty page starts with a large button.",
             note: "Improved"),
        Item(version: "8.4.0", symbol: "textformat.size", title: "Larger Details",
             detail: "Row descriptions, counts and times are 12 pt and badges 11 pt. Nothing in AOM is set smaller.",
             note: "Improved"),
        Item(version: "8.4.0", symbol: "slider.horizontal.3", title: "Roomier Setting Rows",
             detail: "Setting rows are taller, with regular menus and steppers and larger switches. Inspectors, popovers and the menu bar panel stay compact.",
             note: "Improved"),
        Item(version: "8.4.0", symbol: "cursorarrow.rays", title: "Actions Without Hovering",
             detail: "Page shortcuts are always shown, and a selected clipboard card keeps Copy, Pin, Delete and Rename in view.",
             module: .clipboard, note: "Improved"),
        // 8.3.0
        Item(version: "8.3.0", symbol: "keyboard", title: "Shortcuts That Leave Typing Alone",
             detail: "Every shortcut recorder and the launcher refuse keys that type or select text, like ⇧A or ⌥E. F-keys and ⌥Space stay free.",
             note: "Improved"),
        Item(version: "8.3.0", symbol: "eye", title: "Breaks Wait for Calls and Talks",
             detail: "Eye and stand reminders hold during a call, a presentation or a full-screen app, and show once it ends.",
             module: .focus, note: "Improved"),
        Item(version: "8.3.0", symbol: "fan", title: "System Tools Offer Only What Works",
             detail: "Battery & Power has one heading, fan controls wait for the hardware helper, and sensor settings use the page's switches and menus.",
             module: .systemTools, note: "Improved"),
        Item(version: "8.3.0", symbol: "textformat.size", title: "Easier-to-Read Details",
             detail: "Small text across AOM meets 4.5:1 contrast, audio effects read as rows, and file names keep their extensions when space is short.",
             note: "Improved"),
        // 8.2.0
        Item(version: "8.2.0", symbol: "rectangle.3.group", title: "Workspace Leads with Recent Work",
             detail: "Workspace opens on recent work with explicit commands and live destinations, and sidebar customization now has undo.",
             note: "Improved"),
        Item(version: "8.2.0", symbol: "speaker.wave.2", title: "Mute Does What It Shows",
             detail: "Output and mute are rechecked when you click, so a stale menu never reverses a change made by a key or another app.",
             module: .audio, note: "Fixed"),
        Item(version: "8.2.0", symbol: "doc.on.clipboard", title: "Safer Clipboard Actions",
             detail: "Send To, Paste Once and saved collections check the clip you see when you act, and the library filters beside the search field.",
             module: .clipboard, note: "Improved"),
        Item(version: "8.2.0", symbol: "play.circle", title: "Resume Only What You Paused",
             detail: "Resume buttons end only the pause they show, keep per-app pauses, and tell AOM pauses apart from automation pauses.",
             note: "Fixed"),
        // 8.1.1
        Item(version: "8.1.1", symbol: "bubble.left", title: "Clearer On-Screen Feedback",
             detail: "Choose Off, Failures Only or All Feedback. Window moves and Space gestures stay quiet, and failures stay up long enough to read.",
             note: "Improved"),
        Item(version: "8.1.1", symbol: "sidebar.left", title: "Native Sidebar and Launcher Actions",
             detail: "The main window uses the system sidebar. The launcher's action panel groups and searches actions, and you can set shortcuts and aliases inline.",
             note: "New"),
        Item(version: "8.1.1", symbol: "speaker.wave.2", title: "Steadier Volume and Mute",
             detail: "Volume keys no longer merge across a rejected step, mute recovery runs one at a time, and an app moves off an output that changed.",
             module: .audio, note: "Fixed"),
        Item(version: "8.1.1", symbol: "command", title: "Launcher Keeps the Main Window Hidden",
             detail: "Toggling the launcher with its shortcut no longer brings back a hidden main window.",
             note: "Fixed"),
        // 8.1.0
        Item(version: "8.1.0", symbol: "magnifyingglass", title: "Open Search, Not the Main Window",
             detail: "View › Search opens the launcher on its own. Awake While App Runs keeps the app choices together in one menu.",
             note: "Fixed"),
        Item(version: "8.1.0", symbol: "viewfinder", title: "Timed Capture Keeps Your Window",
             detail: "The timer and barcode reader stay with the window you picked. The gallery keeps records for files it can't currently read.",
             module: .capture, note: "Fixed"),
        Item(version: "8.1.0", symbol: "pencil.tip", title: "Confirmed Clipboard Image Edits",
             detail: "The editor closes only after it confirms the history update. Drawing a long annotation no longer rechecks every earlier point with each new one.",
             module: .clipboard, note: "Improved"),
        Item(version: "8.1.0", symbol: "checkmark.shield", title: "File Changes Stay With Your Review",
             detail: "Sync explains skipped names and holds changed files for review. Preset restore uses the contents you approved, not a later copy.",
             module: .files, note: "Safer"),
        // 8.0.2
        Item(version: "8.0.2", symbol: "scroll", title: "Separate Scroll Settings",
             detail: "Choose a horizontal direction and tell AOM which apps should not use smooth scrolling.",
             note: "New"),
        Item(version: "8.0.2", symbol: "textformat", title: "Plain Text for Selected Apps",
             detail: "Choose which apps receive plain text when pasting. Copy keeps the original formatting.",
             module: .clipboard, note: "New"),
        Item(version: "8.0.2", symbol: "arrow.uturn.backward", title: "Undo After Cleanup",
             detail: "Put files back when the original location is free and the item in the Trash still matches.",
             module: .systemTools, note: "New"),
        // 8.0.1
        Item(version: "8.0.1", symbol: "speaker.wave.2", title: "Safer Audio Recovery",
             detail: "On wake or reconnect, App Audio waits for the output to settle. A delayed change no longer follows you to a different device.",
             module: .audio, note: "Safer"),
        Item(version: "8.0.1", symbol: "slider.horizontal.3", title: "Know What Is Live",
             detail: "When mixing is off, app rows show saved settings. System Output remains a separate live control.",
             module: .audio, note: "Changed"),
        // 8.0.0
        Item(version: "8.0.0", symbol: "rectangle.split.2x1", title: "A Workbench for Everyday Tasks",
             detail: "Start a tool or continue recent work without searching through a dashboard. Selection actions stay next to their target and fold away as a window narrows.",
             note: "Redesigned"),
        Item(version: "8.0.0", symbol: "magnifyingglass", title: "Search and Actions, Side by Side",
             detail: "Open Actions without losing your search. The selected action and Return do the same thing; Tab still opens an unsent AI draft.",
             note: "Redesigned"),
        Item(version: "8.0.0", symbol: "waveform", title: "Controls Where You Need Them",
             detail: "See the current output first in Audio and keep the important menu bar controls in easy reach.",
             module: .audio, note: "Changed"),
        Item(version: "8.0.0", symbol: "viewfinder", title: "More Room for What You Captured",
             detail: "Capture and Clipboard keep the content in sight, with fewer controls competing with the preview.",
             module: .capture, note: "Changed"),
        // 7.69.0
        Item(version: "7.69.0", symbol: "zzz", title: "Keep Awake From Search",
             detail: "Type a duration such as awake 45m or 깨우기 30분 to start a timer from the launcher.",
             module: .systemTools, note: "New"),
        Item(version: "7.69.0", symbol: "tray", title: "Clearer File and Rule Actions",
             detail: "The shelf names what removal affects, and a running rule keeps its applied settings until you apply the draft.",
             module: .folderRules, note: "Safer"),
        Item(version: "7.69.0", symbol: "paintpalette", title: "Quieter Clipboard Details",
             detail: "See a text clip's character count, show a file clip in Finder, and read swatch labels with clearer contrast.",
             module: .clipboard, note: "Changed"),
        // 7.68.0
        Item(version: "7.68.0", symbol: "timer", title: "Your Next Break, Large",
             detail: "While a break reminder is on, Focus starts with the next one and the time left. With both off, it says what an eye break does and turns them on in one click.",
             module: .focus, note: "New"),
        Item(version: "7.68.0", symbol: "wrench.and.screwdriver", title: "Categories Beside the Tools",
             detail: "System Tools lists its categories down the side and starts with the quick toggles; the Mac's figures are one line under them, the processor chart behind Show Chart. A search looks through every category.",
             module: .systemTools, note: "Changed"),
        Item(version: "7.68.0", symbol: "rectangle.split.2x2", title: "Zone Sets Under the Map",
             detail: "With no zones yet, the zone sets are a choice under the display map; the one picked is drawn on the display and Use saves it. The drag options appear once Drag to Snap is on.",
             module: .tiling, note: "Changed"),
        Item(version: "7.68.0", symbol: "chart.bar", title: "The Period Beside the Chart",
             detail: "Activity shows the period and its total beside the chart, and the log under it lists the same span. The busiest bar is a line under the total.",
             note: "Changed"),
        Item(version: "7.68.0", symbol: "circle.lefthalf.filled", title: "Appearance in One Row",
             detail: "System, Light and Dark are one row with the window samples behind Preview. When Accessibility keeps the window solid, the reason sits under the glass setting with your saved choice.",
             note: "Changed"),
        // 7.67.0
        Item(version: "7.67.0", symbol: "square.grid.2x2", title: "A Quieter Workspace",
             detail: "Three quick actions of one width in your order, today's counts beside your recent work, and Pause in the status menu with All Tools and Insights. View › Show Tool Groups brings the tool grids back.",
             note: "Changed"),
        Item(version: "7.67.0", symbol: "magnifyingglass", title: "Launcher and Panel, Less in the Way",
             detail: "The launcher's search scope is a menu at the end of the search line, so results start right under it. The menu bar panel shows one row of quick actions and its tools as switch rows.",
             note: "Changed"),
        Item(version: "7.67.0", symbol: "arrow.triangle.branch", title: "Steps as One List",
             detail: "An automation's steps are one list: a step inside an If sits further in, with Then and Else in words, and the step inspector shows its path. The input is a filter menu beside the scope.",
             module: .automation, note: "Changed"),
        Item(version: "7.67.0", symbol: "folder.badge.gearshape", title: "Rules Read First",
             detail: "A folder rule shows its If and Then lines with the files they match right under them. Run Selected… ends in a last look with the counts and any names that clash.",
             module: .folderRules, note: "Safer"),
        Item(version: "7.67.0", symbol: "menubar.rectangle", title: "Shorter Menu Bar Lanes",
             detail: "Shown, Hidden and Always Hidden are short lanes that fit together, the selected icon's moves open under them, and ⌥← or ⌥→ on the map moves an icon one section.",
             note: "Changed"),
        // 7.66.0
        Item(version: "7.66.0", symbol: "list.bullet.rectangle", title: "Clipboard Opens as a List",
             detail: "Each item shows its app's icon, its title and when you copied it, with the item beside the list. Gallery still shows cards, without the coloured header.",
             module: .clipboard, note: "New default"),
        Item(version: "7.66.0", symbol: "viewfinder", title: "Capture Area First",
             detail: "Capture's bar starts with Capture Area, Window and Full Screen; the other modes are under More. Selected captures keep Copy, Save As… and Annotate at the bottom.",
             module: .capture, note: "Changed"),
        Item(version: "7.66.0", symbol: "slider.horizontal.3", title: "Audio as a Table",
             detail: "The system output is one line with a device menu. Apps show their output, volume and options in columns; Channels is still a choice.",
             module: .audio, note: "New default"),
        // 7.65.1
        Item(version: "7.65.1", symbol: "clock.arrow.circlepath", title: "Capture History in Its Own Window",
             detail: "⇧⌘6 opens recent captures in a window of their own and leaves the main window as it was. Press it again to close it.",
             module: .capture, note: "Changed"),
        Item(version: "7.65.1", symbol: "display.2", title: "Two Displays Changed, Both Kept or Both Reverted",
             detail: "Change two displays within 15 seconds and one card asks for both; Revert or the countdown takes both back.",
             note: "Fixed"),
        // 7.65.0
        Item(version: "7.65.0", symbol: "rectangle.split.2x1", title: "One Compare Window",
             detail: "Files, folders and PDFs compare in one window with a switch at the top. Two PDFs chosen as files turn it to PDFs.",
             module: .files, note: "Changed"),
        Item(version: "7.65.0", symbol: "questionmark.circle", title: "One Place to Find Everything",
             detail: "The Setup Guide is a scope of Workspace's tool list, beside All Tools and the groups. The ? in the sidebar opens it there."),
        Item(version: "7.65.0", symbol: "photo.stack", title: "Recent Captures Live in the Gallery",
             detail: "The shelf along the top edge is gone; Capture's gallery holds recent captures. Meeting recording and BetterTouchTool preset import are gone too.",
             module: .capture, note: "Changed"),
        Item(version: "7.65.0", symbol: "textformat.size", title: "Calmer, More Consistent Windows",
             detail: "Every window uses one type scale and one kind of section card, and no words are smaller than 11 pt. Extract from ZIP looks like the other tools."),
        // 7.64.0
        Item(version: "7.64.0", symbol: "plus.magnifyingglass", title: "A Magnifier Lens for Presenting",
             detail: "Magnifier Lens shows the screen under the pointer twice as large, in a circle that follows it. It is as big as the spotlight; Esc ends it.",
             note: "New"),
        // 7.63.0
        Item(version: "7.63.0", symbol: "plus.magnifyingglass", title: "Smart Zoom Follows Typing",
             detail: "Suggest Smart Zooms zooms in where you typed and scrolled, not only where you clicked. A recording keeps when and where, never the keys.",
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
        Item(version: "7.55.0", symbol: "rectangle.on.rectangle", title: "Panels Fade In and Out",
             detail: "The menu bar panel, What's New, the window switcher and other floating windows no longer pop or vanish.", note: "Changed"),
        Item(version: "7.55.0", symbol: "arrow.up.and.down", title: "The Menu Bar Panel Grows Smoothly",
             detail: "Opening a tool's choices eases the panel taller instead of jumping. Reduce Motion keeps the jump.", note: "Changed"),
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
        // 9.3.1: at an ordinary start nothing makes the list (every release
        // since 7.55), which then stayed in memory for the day.
        let hasNews = shouldShow(lastSeen: lastSeen, current: current) && !items(since: lastSeen, upTo: current).isEmpty
        switch launchStep(lastSeen: lastSeen, current: current, hasNews: hasNews) {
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
        // 9.3.1: opened again from Help over the one an update showed, closing it
        // still counts as seen; it came back at the next start.
        if let onClose { self.onClose = onClose }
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
                        AOMCatalogCardRow(showsDivider: index > 0) {
                            AOMCatalogRow(item.title, symbol: item.symbol, note: item.note, detail: item.detail)
                        }
                    }
                }
            }
            // 9.3.1: only when one is; it stood under every list and spoke of
            // marks that none of its items had.
            if items.contains(where: { $0.note == "New default" }) {
                Text("Items marked New default change how something you already use behaves; each one says where to turn it off.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, AOMSpace.x1)
            }
        }
        .padding(.bottom, AOMSpace.x1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(alignment: .center, spacing: AOMSpace.x3) {
                AOMTitleMark("newspaper")
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("What's New")
                        .aomText(AOMFont.pageStatus, AOMColor.text)
                    Text("All of MacOS \(version)")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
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
                .buttonStyle(AOMPressStyle())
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
            .aomButtonDefaults()
        }
        .padding(AOMSpace.x5)
        .frame(width: Self.width)
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
    }
}
