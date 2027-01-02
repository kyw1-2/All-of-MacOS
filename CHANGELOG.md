## [9.30.0] - 2027-01-02 — Nothing is left behind

- **A converted picture keeps its day.** Convert keeps the date a photo was taken, its camera and its resolution; the place stays out. What is transparent in a PNG is white in the JPEG, as in Folder Rules, not black.
- **Windows come back after a crash.** A window that waited in another workspace is no longer forgotten when its app was hidden or slow to answer at the next start: it comes back when the app does. If its monitor is gone by then, it comes to the display that is left; a window stashed at the edge does too.
- **Top Up gives the limit back.** After charging to 100% once, AOM sets the charge limit from before again, unless another one was chosen in System Settings meanwhile. Top Up pressed twice no longer takes 100% for the limit to go back to.

## [9.29.1] - 2027-01-02 — Capture Text with macOS Live Text

- **Select and copy with ⇧⌘2.** Instant capture now asks the Mac's Live Text recognizer first for any supported primary language, not just Korean, Japanese and Chinese. If Live Text is unsupported, returns no text, or takes more than two seconds, AOM uses local Vision instead.
- **Your options still apply.** Automatic uses Vision for custom words and disabled language correction. Explicit Vision and detailed recognition keep their existing paths. Esc or an empty selection leaves the clipboard alone.

## [9.29.0] - 2027-01-02 — What belongs together ends together

- **Automations stop whole.** Stopping an automation also stops the script it started, and a late result no longer changes a variable. A wait ends at its own time limit even when a disk doesn't answer. Up to 32 scripts run side by side, as the helper always allowed; AOM refused the third.
- **Typing stays where it began.** A Type Text or Paste step that repeats or retries stops when another app comes to the front.
- **Move Window to Desktop lets go.** The held window is released when the automation is stopped or the Mac is locked, and the shortcut isn't pressed in another app.
- **Schedules keep their time** through sleep, a change of time zone and daylight saving: a daily automation runs once that day, and an interval goes on from where it was.
- **Window layouts** saved in a backup show at once after Restore, and the next edit no longer writes the old list over them. Putting many windows back leaves the rest of AOM free to answer.
- **Backups:** only a settings file this version knows can clear a setting. A preset is read back in its saved form before it replaces the one in use.
- **Batch Rename is followed.** Files renamed together, and the undo of it, are followed by the clipboard history, captures, the shelf and linked items, also when names are exchanged.
- **Automation runs are counted once**, Run Now and tools too, and a run that was turned away because too many were in progress is listed with the reason.
- **Ask AI and AOM's tools for agents** hide a whole credential, not only its beginning, and AOM's own access tokens too. Provider errors that repeat an API key are not shown or logged. An agent's answer is complete as soon as the agent ends.

## [9.28.0] - 2027-01-02 — One thing leads each page

- **DeepSeek Harness usage is gone from AOM.** Agent Limits, the menu bar rings, Settings, samples and the usage reader no longer include the DSH add-on or its `dsh-codex.json` file. Claude Code, Codex and Antigravity remain.
- **Today leads with one thing.** The header no longer repeats the day's totals. Next stays the focus block; secondary lines under it lose their coloured dots.
- **Agent Limits is one figure per agent.** The tightest limit is shown with a single bar. The two periods, every reset and the full table stay in the menu bar and Settings, and a reset is written on Today only when a limit is nearly used up.
- **This Mac is three readings, not five.** Processor, memory and the battery (or storage) sit in a plain section; storage, network and charts stay in System Tools.
- **Less at once:** Next lists three items before More, Made Today shows four tiles, Recent Activity shows three lines, and both secondary columns are borderless.
- **Sidebar:** unselected icons use one quiet ink; only the selected page carries its colour. The last copy time, today's captures and the playing app leave the row. Recording, paused, locked, review and waiting agents remain, and so do the minutes left of a Focus round; free space shows once the disk runs short.
- **Capture:** everything over the pictures is on one line. Capture Area and Record Screen stand out; Window, Full Screen, Scrolling, Text, the timer, QR Code and Measure Screen are in **More**. What is shown and how large are two pop-ups. **Select … Unsaved** is in the Capture Options menu.
- **Clipboard:** Copy is the one filled button. The board row keeps Open Shelf and Clipboard Tools. Save/Pause History and Hide/Show Contents live in History Options; search and filters share the next row.
- **Automation:** a list row is its name and one line with its trigger, a shortcut's keys too, and what it does. Scope, last run and the full flow stay in the editor/inspector and in the row help.
- **System Tools:** four large readings lead, whatever is out of its usual range first; fans, network and display are one quiet line. All quick toggles are one list with their switches, and the categories are a plain list with how many tools each holds.
- **All Tools and Files:** All Tools uses small monochrome icons and one-line descriptions in two columns, and **Setup Guide** is beside the search field. Files favorite rows reveal Open/Remove under the pointer or the keyboard and keep them in the right-click menu and VoiceOver actions.
- **Menu Bar:** the map starts higher. Arrange Icons, Apps and Icons, Panel and Menu and System Stats are on one row; the other six settings are in **All Settings** beside them.
- **Audio:** the two work areas, the layout and the apps to show share one line; Add App is the + at its end.
- **Recap, Focus and Text Actions:** Runs by Hour and Save as Image are in Recap's ··· menu, and its two closing sections are plain rows. Focus says its options once. The bar's position and names are setting rows.

## [9.27.0] - 2027-01-02 — Automations in folders

- **Several automations go into a folder at once.** Choose them in the Automations list, then **Move to Folder**: a new one that you name, or one there is. The button is beside − under the list, in the middle of the page while several are chosen, and in the right-click and ··· menus.
- **Your folders fold** like Ulanzi Deck and UGREEN Mouse. They are listed by name under those two. A right-click on one renames it, or removes it and keeps its automations.
- **Automations that AOM sorts by device can be moved too**, and taken out. The folder you choose wins over the name.
- **Nothing else changes.** What an automation does, its name, the apps it works in and the order they run in stay. One Undo takes a whole move back. Activation groups, which say where an automation runs, are a different thing and are left alone.

### Follow-ups

- **Hangul documents**: the unrelated attribution line is gone from Settings › About, the source and the README. The document reader itself is unchanged.
- **Today redraws less**: a copy, capture or automation result now redraws only the small rows that show it; the board, the agents' card and the Mac's figures stay put. The day ruler and its looked-back hour redraw only themselves, the work history is cut to its seven-day window before it is sorted, and the page asks whether any agent has a line without building every account's words.
- **Weather on a free day**: the days ahead begin at the first day after today. A forecast that starts at tomorrow no longer skips it or calls the day after it “Tomorrow”.

## [9.26.0] - 2027-01-02 — Today at a glance, and parts that know of each other

The first page says what is so before it offers anything. It had 45 things to press, and it has 21 now.

- **Next** is the largest thing on the page: what comes next or is going on, with the time until it starts or ends, and the day's other events under it as plain lines. A free day shows the weather of the coming hours and days.
- **Agent Usage** stands beside it: each agent's 5-hour and weekly use, and when the limits reset. Refresh All, Add Account and Manage Accounts are in its ··· menu.
- **This Mac** is five readings in one card. One press opens System Tools; the charts can be turned on in Customize Today.
- **Made Today** shows your captures and clips without buttons over them.
- **AOM opens on Today.** Before, it came back to All Tools once that list had been shown there. All Tools is in the sidebar and in the View menu.
- **Nothing is gone.** Focus, Keep Awake, New Automation, pinned automations and the quick actions are in the **Start** menu. Customize Today brings the card of quick actions back, and has switches for Agent Usage, the previews and the charts.

### Other pages

- **Window Tiling** starts with the map of your displays again. In 9.23 it had gone to the bottom of the page. The list of windows is under it.
- **Automations**: the D200's dials stand in the Ulanzi Deck group, folded with the rest until you open it.
- **Focus, Folder Rules and Recap** say less around their controls.

### One part knows what another did

Looked at AOM's parts together: what one of them changes, the others follow.

- **Files you move** with AOM (also by a folder rule, and when you undo it) are found at their new place by the clipboard history, captures, the shelf, linked items and the task list. Pasting a file that is gone says so and leaves your clipboard as it was.
- **Automations with a capture or recording** wait until it is taken and saved, and the next steps use that one, also when another capture comes in between. Copy Last Capture waits for a recording that is still being saved.
- **Text read from a picture** is copied the same way from captures, iPhone scans and the clipboard history, and never over something you copied meanwhile.
- **Menu bar layouts of a situation** go back to the layout you had before, and not over a change you made yourself.
- **A pinned window** that you or a scene moved meanwhile stays where it is when you unpin it.
- **Sound and microphone**: the panel, Today and the Audio page read one and the same level and mute state, also after sleep or another device. An automation for a changed output runs only when the output is really another one.
- **Battery and power automations** go by one reading.
- **Calendar**: a changed or removed event goes from the alert, the Island and Today together, and its old link no longer opens. Taking away calendar access clears all three.
- **Automation history** counts Named Triggers however they are started, and notes one that was refused because it was still running.
- **Connected agents**: a cut or malformed request changes nothing, and answers stop when you take access away.
- **Archives, file name search, recent files, processor and memory readings, holding a mouse button, scripts**: each acts only on what it has just read, and a wrong reading is no longer shown as a value.
- **@screen** in AI questions leaves out AOM's own windows, also one that opens at that moment.
- **Replace and Cut in text actions** work again in apps that don't tell AOM what is selected. 9.25 had stopped them there.

## [9.25.0] - 2027-01-02 — Checked before acting

9.23's pages and its eight tools, with these changes behind them:

- **Files and search**: a ZIP extraction checks that its destination is still the same folder and carries the download's quarantine to the extracted files. A damaged file name index is refused.
- **Clipboard and agents**: malformed requests from a connected agent don't run tools, and a connection you took away gets no late answer.
- **Window and menu bar state**: a saved layout isn't replaced by a partial read, and a window or menu item of a process that has closed isn't taken for a new one.
- **Sound and system readings**: processor and memory warnings use current readings only.

## [9.23.0] - 2027-01-02 — Each page shows its parts, and eight small tools

The main window, page by page: what a page holds is named near its top instead of waiting further down or in a menu.

- **All Tools** has its own row in the sidebar, under Today, and an item in the View menu. Pages and the smaller utilities are listed together by what you want to do, and search covers both.
- **Today** says every permission that is missing, not only the first, and never folds something urgent away. Quick actions have room for their whole names and keys.
- **Files** is in four parts: Workspace, File Tools, Finder & Setup and Activity. All thirty tools are on the page and can be searched.
- **Automation**: the name, Run and the parts (Steps, Runs, Options) stay in place while the steps scroll. Runs lists what happened before, a run that is going can be opened from any part, and a missing permission or a pause shows over the whole page.
- **Folder Rules**: a rule has two parts, its settings and what it would match, with a file test beside them. A narrow window shows the list and the rule one after the other. Three or more things that need you fold into one line.
- **Focus** is in five parts: session, timers, break reminders, apps and memory, activity. The plan says when it will end.
- **Window Tiling and Menu Bar**: windows and icons can also be handled as a list beside the map and the lanes. Every Menu Bar setting is named on the page.
- **Clipboard, Capture and Text Actions**: a text action shows its keys and a preview in the list, ⌘F searches them, and the actions for a clip are named.
- **Audio**: devices by task (everyday sound, microphone, system, advanced). The headphone curve says whether it is really applied to what plays.
- **System Tools** opens on the current readings. A battery value macOS didn't confirm says so.
- **Recap**: the kind of recap and the period are on the page, and the event log is one press away.
- **Settings**: AI & Agents has the questions you ask and the agents' usage side by side, with the accounts under Manage Accounts. Advanced is called Data & Backup.

**Eight small tools, where you already are.** Nothing here runs by itself: each of these starts when you choose it, and the launcher finds them all.

- **Clipboard › Save as File, Drag as File**: a picture or text from the history becomes a file, without opening another app first. Locked and private items aren't offered.
- **Compare in the question about a taken name**: when a file is already there, Compare shows whether the two are the same, and the two texts or pictures side by side, before you choose Keep Both, Skip or Replace.
- **Files › Download Source**: shows the addresses macOS noted when a file was downloaded. Nothing is opened until you choose to, and the part of an address that can hold a key is left out.
- **Prepare Sharing Copies**, in Check Submission, the picture editor and the launcher: makes new PNG copies of pictures and checks the known details for place, time and device. The originals stay as they are. It doesn't promise that nothing private is left in the picture.
- **Capture › Review Text Before Copying**: shows the part of the screen beside the words that were read, so a wrong number can be corrected first. Capture Text works as before.
- **Eject**: shows the disk, what macOS answered, and AOM's own copies and backups that use that disk. It never forces a disk out.
- **Diagnostics › Explain This Shortcut**: watches one of AOM's own shortcuts for 20 seconds and shows what became of a press. The shortcut still does its work meanwhile.
- **Network Connections** has three lists: connected, listening, and the traffic of the last seconds by app.

## [9.22.0] - 2027-01-02 — Half an answer isn't one

Looked through what AOM does with an answer that came late, came only in part, or belonged to an earlier question.

- **Two-factor codes** lock as soon as the screen locks or sleeps. A QR scan that was still running then adds nothing, and accounts are added and removed only while the codes are unlocked.
- **Scenes**: a page open only in a private window no longer counts as open. When a browser's windows couldn't all be read, AOM says so instead of opening pages a second time. Several windows of the same terminal are one step, and the list of processes is read once for all terminals. When the open windows can't be read, they aren't moved by an older list.
- **Repositories, connections, traffic by app and Bluetooth batteries**: an answer that was cut short is no longer shown as complete. A repository whose state couldn't be read in full says so instead of looking up to date.
- **The launcher's and Quick Entry's shortcut**: a press of the old keys that was still on its way when you changed them does nothing.
- **Reading text from pictures**: when many pictures come at once, the next ones wait for a free place, also those from tables, iPhone scans and quick text capture. One you stopped keeps its place until macOS is done with it.
- **Screen capture**: a list of windows read before a display came or went isn't used afterwards; it is read once more.
- **Names with Hangul in pieces**: two files that are the same one under two spellings are left alone, a folder that couldn't be read to its end is reported, and links to folders aren't followed.
- **Changed permissions** are looked for one reading at a time, also when the screen locks and unlocks in between.

## [9.21.0] - 2027-01-02 — What you looked at is what it acts on

Looked through the parts of AOM that act a moment after you asked: the file, app or account may have changed by then.

- **Clipboard**: what you copied as private, or to be forgotten, stays so through a paste that changes it or puts the old clipboard back. An item that expired meanwhile isn't pasted. Agents connected to AOM no longer see hidden or expired items, and words that look like passwords are covered in what they read.
- **Typing a password from the Keychain** stops when the cursor went to another field of the same app while you confirmed with Touch ID.
- **Codex with a single account**: signing in to another one outside AOM is noticed here as well, and warnings about limits stay with the account they are about.
- **Backup**: a folder that couldn't be read for a moment is tried again an hour later instead of at the next turn, and files marked for another check keep that mark until they are checked. A link and a file with the same contents are no longer taken for each other.
- **Server files and sync**: in a one-way sync, a file edited on both sides in the same minute is sent again. A folder the server lists only in part says so, and uploading into it asks before it replaces anything.
- **Folder Rules**: a file changed after you approved it is shown again first. Files still in iCloud are asked for less often, and a failed download says why. Undoing Optimize Image makes sure that it is your original in the Trash.
- **Compare Folders** stops copying when the folder it copies into was replaced meanwhile.
- **Archives**: names that differ only in capitals, or in how Hangul is written, stay apart for Windows in folders too. Quick Look shows the part it could read of a large or damaged archive and says so.
- **Searching file names**: files in a folder that was deleted or moved no longer take places in the results.
- **Jobs**: Try Again starts one job however often it is pressed, and an answer goes only to the question it was shown for.
- **Quitting idle apps**: an app you quit yourself isn't reported as quit by AOM, and one you used again meanwhile is left alone.
- **Apps at rest**: an app you come back to while AOM is still looking at its helpers isn't put to rest, and one that AOM asks something stays up until the last question is answered.
- **Lid Awake** asks its helper again only when the last answer is there, and says when none comes.
- **Hide Private Info and Cover Faces** look again when a cover was moved or taken away while the picture was being read.
- **Text Actions and automations** read a selection one at a time, so one can't put the other's copy on your clipboard.
- **Sound**: the volume shown follows outputs that have only one main volume.
- **Waiting less**: recent agent sessions, file reminders, running servers, the window list and the search for app updates read once where they read several times at the same moment.

## [9.20.0] - 2027-01-02 — Nothing lost on the way

Looked through everything in AOM that moves, replaces or removes a file.

- **Moving to another disk** removes the original only when every name and size in the copy is there, and not when you pressed Stop or something in the folder couldn't be read.
- **Backup**: a file in the backup that changed since it was read is left alone, and so is one that came back in the original meanwhile. A file you saved again during the backup is copied as it is now.
- **Server sync**: a file that arrived with another size than listed, or was edited on both sides within a minute, no longer counts as the same on both, so a later sync can't take it for deleted. A record older than a year is not used for that either.
- **Server files**: deleting asks the server first whether it is still the file you chose, and a download that ends early no longer replaces yours.
- **Uninstalling an app** no longer has data checked that it shares with other apps of the same maker; you can still pick it. Settings of an installed sister app stay with any kind of app name.
- **Archives**: an archive can't be written over one of the files in it, and damaged ZIP files no longer make AOM quit.
- **PDF and video**: splitting, merging and converting keep a file that came under the same name meanwhile. A PDF with an impossible page size is refused.
- **Hangul files**: damaged ones end with a message, and no text is read twice.
- **Emptying the Trash** stops when the Trash is a link to another folder, and leaves an item with a disk mounted in it.
- **Codex**: signing in to another account outside AOM is noticed, and the account's name and limits follow.

## [9.19.0] - 2027-01-02 — Quiet when nobody is there

- **Page to page with scroll bars that always show** (System Settings › Appearance): after the Menu Bar page was opened, each of the next presses in the sidebar took about a second. The bar took its width from the page, the page became shorter, the bar went and the page grew again, over and over, behind other pages too. A page now keeps its width, with a bar or without one.
- **Starting AOM** waits for less: the day's time record and the history of changed settings are read beside the part that answers keys and clicks. What is counted or changed meanwhile is kept and added in order.
- **While the screen is locked or the Mac sleeps**, AOM no longer looks for changed permissions, new connections in an open Connections window, or the app in front for shortcuts over password fields. It looks again at once when you are back.
- **Folder Rules**: a watched folder that is a link, or lies behind one, is resolved beside the part that answers keys and clicks, so a slow disk no longer holds AOM up.
- **Fewer files written**: opening the recent captures no longer writes their list anew when nothing changed, and a timer is saved only when it changed.

## [9.18.0] - 2027-01-01 — Lighter to the touch

- **The menu bar panel opens at its size.** It opened small and grew step by step while its tiles filled in. It now opens as high as that page was last time, asks for a new height once a frame at most, and starts its live readings when the page is drawn.
- **Going back to a page** you had open shows it at once. Every press in the sidebar drew up each open page anew, seen or not, and took the toolbar apart before the page could be seen. Now only the page you chose is drawn, its toolbar follows a frame later, and seven pages stay open instead of five.
- **No scroll bar when something unfolds in the panel.** Pressing Codex, a day of the calendar or a running job made the page taller than the window for a moment, and with a mouse connected macOS put a scroll bar beside it: it took its width from the tiles, their lines broke anew and the bar stayed. The panel now grows with what unfolds and the tiles keep their width. A page higher than the screen still scrolls, with a bar that lies over the page's edge.
- **Menu bar reading**: processor, memory and network are read every 5 seconds instead of 2, since macOS draws the whole icon again each time, on every display. Settings › Menu Bar › System Stats has Often (2 sec), Normally (5 sec) and Rarely (10 sec).
- **Sidebar**: Today, Capture, Clipboard, Window Tiling, Menu Bar, Automation and Audio stand first; the other six pages are under More Pages. Their keys, links and searches open them as before. Sidebar Options › Pages Above More picks which pages stand first, and View › Show All Pages in Sidebar brings the five groups back.
- **Another Codex account in one press**: the list of accounts in the menu bar panel has Use in Codex. AOM quits Codex, puts the account's sign-in in its place, keeps the one that was there, and opens Codex again. It never switches by itself.
- **Sound**: an output that takes its time to start, such as a Bluetooth headset, no longer holds up keys, clicks and gestures. An app plays on where it is until its new output runs.
- **Pinned windows**: the live picture no longer goes through the part of AOM that answers keys and clicks.
- **What AOM is doing** (Settings › Modules, or Window › What AOM Is Doing…): how much of the processor and memory AOM uses now, which of its parts work, wait or are off, when each last did something, and a switch for each.
- **Menu bar presets and rules** that can't be saved, applied or deleted say so in place, with Try Again, and what you typed stays. Some of them said nothing.
- **The keys stay where you are**: the arrow keys go on through the panel's pages, and a closed usage window no longer takes the keys back from where you clicked.
- **Lighter**: app icons in the panel and in App Updates are read once, an agent without its app is looked for every ten minutes instead of with every reading, and the list of busy apps waits longer when macOS can't give it.

## [9.17.0] - 2027-01-01 — Nothing written over

- **What can't be read is kept.** Notes, folder rules and their activity, recent folders, rest and settings history, display presets, the recording log and the last sync comparison are no longer replaced by an empty file when the disk, a permission or a broken link gets in the way. A damaged file is set aside under a name of its own, and one from a newer AOM is left alone.
- **Quitting** saves the last edit of a chat and of a note, also when the disk was full a moment before. Windows of other workspaces return before AOM ends, without holding up the Mac.
- **Stashed windows**: the place is written down before the window slides and kept until it is back. One that couldn't return keeps its strip instead of being forgotten.
- **Pinned windows** can be parked again after their saved places were damaged.
- **Captures**: one just taken or edited is still in the history after a crash before the list was saved, and one you removed doesn't come back. A capture that can't be read says so instead of copying nothing or opening an empty table. Removed ones no longer return to Quick Access.
- **Save As** for a capture or a video replaces only the file you chose. One that got the same name while it was written is left alone, and AOM says so.
- **Recording**: discarding a take removes only the files it made itself. While it is paused, pointer sampling and drawing rest. Mixing the sound of a long take never replaces a movie that changed meanwhile. Desktop icons come back after a crash even when the note about them is damaged, and Focus is turned off again at the next launch if it failed the first time, three times at most.
- **Screens that don't answer** no longer hold up a recording or a window pick: after 20 seconds AOM says so.
- **Brightness** that follows the built-in display stops at once when you turn it off, without one last change.
- **Dictation** checks the microphone once more right before it listens. One that changed just then is told, and nothing crashes.
- **Finder**: ⌘V saves the picture that was on the clipboard when you pressed it, never one copied just after.
- **Folder Rules** can't move a folder into itself through a link, and stop before the next file when what was done can't be saved.
- **Reopen what you closed**: a list you cleared stays clear, and a window that changes its title often is asked once.
- **Lighter**: the first window comes before the notes, the rest history and the Services list are read. Clipboard search lets go of its text one minute after the last search, wallpapers of the window desk go when it closes, and a burst of new connections is counted in one pass.

## [9.16.0] - 2027-01-01 — Every press answers

- **Agent usage, every account**: press the rings in the menu bar panel and the list of all accounts opens right there, the one with the least left first, with a bar for each limit and when it begins anew. Refresh, Sign In and Add Account are in the same list, so nothing of it needs Settings.
- **More than one account** of Claude Code and Codex, each with a name of its own. Add Account opens the sign-in in your browser; the figures appear once you signed in. Each sign-in stays in a folder of AOM's own with the agent's command, so the account you work with, `~/.codex` and `~/.claude` stay as they are. AOM sees no password and no token. Antigravity keeps one sign-in for the whole Mac.
- **Usage shows by itself** when Claude Code, Codex or Antigravity is on this Mac. Switched off in Settings › AI, it stays off. A sign-in that was canceled or didn't finish says what to do next in its row.
- **Audio** says where an effect works: on this device, on one app, or not at all and why. Every effect that is on but does nothing now says so.
- **Folder Rules**: Run All first shows what each rule would do, and afterwards what was done, skipped and failed, with the reasons. Cancel the list and no file changes.
- **On and working** are two things on every page now: a feature that is on but waits for a permission, a device or an app says what it waits for.
- **Finding your way**: the sidebar's pages say what is in them, a search says what it covers, and All Tools is sorted by what you want to do.
- **Captures** say where they are kept and which have no file yet, with Save and Remove for all of those at once.
- **Clipboard**: Hide Contents covers what is in your clips while you share the screen; each can still be shown with a press. It is off until you turn it on.
- **Automation**: New Automation goes from what sets it off to what it does to a review that says where it works and what it conflicts with. Add Now still does it in one press. The list shows where each works and how its last run went, and Run Now is a real run.
- **Window Tiling** lists the open windows by display with a search, names the window and the display it will move to, and says why a window couldn't be moved, with Try Again.
- **Menu Bar** says how many icons were read, how many couldn't be, and when, with Read Icons Again beside it. Icons can be moved without a mouse.
- **Files** has four parts: kept, open, work on files and set up. System Tools show what a press does: switch something, run something, or open its details.
- **Buttons**: actions in AOM's small windows, the welcome pages, reviews and the selection bar are capsules like the rest. More than forty tiles and icon buttons now answer a press, and the tiny ones take a larger click.
- **Today**: the Focus card starts a 15, 30 or 45 minute round in one press. Remind Me picks a day from the same month as the menu bar panel.
- **Settings**: pages begin with their settings, rows start on one line, and search results have no empty strip on top.
- **Dark Mode**: the selection bar at the bottom of a list is easy to read. With three agents the usage row no longer runs together.
- **Captures**: a narrow window shows every type at a glance.
- **When something fails**, AOM says why, once, in the same words everywhere. A copied file that was moved or deleted says so instead of not opening.
- **Sleep, lock and displays**: calendar checks, battery reads, brightness, the lens, key monitors and dictation pause while the screen is away and start clean after it. Meeting alerts you had not dismissed are checked again on return.
- **Sound**: an unreadable output list never changes the output. The pinned microphone is found again when inputs return, and headphones that stayed connected say nothing at unlock.
- **Recording**: a sound file is closed properly when macOS drops the recording.
- **Clipboard**: text changed for pasting goes only to the app it was meant for, also after a wait. Erasing history touches only its own files.
- **Files**: a copy from Finder that was canceled or replaced no longer moves files later.
- **Time**: a day that cannot be read is kept, and new time is saved beside it.
- **Drawing gestures**: a certainty under 70% counts now; the lower half of the slider changed nothing. Record and Test are one choice, and a test says how close the drawing was.
- **Lists and choices** in Folder Rules, storage, Free Up Space, servers, Homebrew, archives, comparing and the charge limit are kept once macOS is done drawing them. macOS logged that as undefined behavior each time.
- **Backups** keep the keyboard's double-press time, the hours for free times, smart guides and Today's hidden previews too.
- **Gestures**: TipTap and press-drag have one range on both of their pages, and Force Click's pressure ends at 1.00, where readings do.
- **Launcher sums** read Korean numbers and units ("3만 5천 + 2만", "3만원의 10%", "10인치") and questions about them ("10킬로를 파운드로", "30평은 몇 제곱미터", "화씨 100도", "시속 100킬로"). Long answers have commas to look at; Copy still gives plain digits.
- **Launcher dates** know days named in Korean: "다음 주 금요일", "모레", "어린이날까지", "추석까지". Lunar holidays follow the Korean calendar until 2035.
- **Questions asked in Korean** get an answer in the launcher: "뉴욕 몇 시", "뉴욕 오후 3시는 한국 몇 시", "두 달 뒤", "5월 5일은 무슨 요일", "추석 며칠 남았지", "1월 1일부터 3월 1일까지", "3만 5천원 달러로", "1만 엔은 몇 원".
- **Quick Entry** reads an end ("3시부터 5시까지 회의", "3-5pm"), a day of the month ("25일 치과") and a count of days ("2주 뒤 점검"). The preview shows the end, and the event is that long. It also reads "30분 뒤 전화", "다음 달 5일 월세", "말일까지 신고", "내일 하루 종일 워크숍" and "3시부터 2시간 회의".
- **Timers** can be asked for without the word: "10분 뒤 알려줘", "30분 뒤에 빨래 알려줘".
- **Everyday commands by their Korean names** in the launcher: "캡처", "녹화", "글자 복사", "창 왼쪽 절반", "창 최대화", "창 고정", "클립보드 기록" and "설정" found nothing of the kind before.
- **Actions in Korean**: Browse Actions and the gesture list find all 273 actions by their Korean names ("창 왼쪽 절반", "음소거", "한영 전환"), with or without spaces, the plainest one first.
- **Apps by their Korean names**: the launcher, the window switcher and the app picker find Calculator by "계산기" (or ㄱㅅㄱ), Chrome by "크롬", KakaoTalk by "카톡". Before, only the English file name was looked at.
- **Searches by a site’s Korean name**: "네이버 환율", "유튜브 뉴진스", "지도 강남역" search there (also typed with English on). "w 서울" opens the Korean Wikipedia, and Papago turns Korean into English instead of into Korean.
- **macOS settings pages in the launcher**: "블루투스 설정", "해상도", "full disk access" open that page of System Settings (45 pages, in English and Korean).
- **Trackpad gestures by their words** in any order: "세 손가락 왼쪽 쓸기", "swipe left 4". It needed the exact English name.
- **Searching with the wrong input source on** works: "skfTl" finds Weather (날씨) and "ㅊㅗ개ㅡㄷ" finds Chrome. The launcher, Clipboard History, All Tools, Settings, the app lists, the menu bar map, the menu editor, paste recipes and the window switcher all do it, only when the text as typed finds nothing.
- **Korean words in every other search**: tools, menu commands, recipe steps, menu bar items and the event log. Clipboard filters take type:이미지, on:어제 and from:크롬.
- **Lists are searched word by word**: captures ("영역 may", "녹화"), the window picker ("크롬 뉴스"), calendar events, an app's shortcuts, repositories and Homebrew packages.
- **Undo** for the last two deletes that had none: a headphone EQ curve and a background preset.
- **Limits are said before something goes**: the newest 60 AI chats are kept, and a full list of background presets no longer drops the oldest.
- **Open, Show in Finder** and the launcher say so when the file or app was moved or deleted.
- **Local Servers** copies a database's address (localhost:5432) instead of opening it in a browser.
- **Small things**: file reminders, the weather's hours and world times say 18:30 too, one item reads "1 item", and a dead volume slider says to set the volume on the device.
- **Losing and regaining a permission** no longer leaves things half on: dictation, push to talk, window grabbing, snap zones, pins, the magnifier and Bluetooth batteries stop cleanly and come back by themselves.
- **Workspaces** keep the record of a window that could not be brought back and try again, also after a restart.
- **Sound** follows a device that was unplugged and returned, and a short recording is kept when the output changes its rate.
- A damaged menu bar preset or scene is left as it is instead of being replaced by an empty one.
- **Quick Entry** knows "내일부터 오전 5시 수영", "27년 3월 5일" and "오전 0시"; a dash or 부터 with no time after it stays in the title.
- **A menu bar change that could not be saved** says so, and settings that cannot be read are kept beside the new ones instead of being replaced.
- **Long clipboard histories** answer a search by an app's Korean name without going through the app list for every clip.
- **Every list's search looks and clears the same**: a capsule with a magnifier and a clear button in 2FA Codes, the shortcut sheet, the app picker, Connections, Homebrew and ten more.
- **Copy Rules and Paste Recipes** open without the first name selected, so a stray key no longer replaces it.
- **Record Shortcut** looks and presses like every other button.
- **The drawing editor's top bar** has the same round buttons as the rest of AOM, and they dip when pressed.
- **Every button answers a press the same way**, among them the calendar's days, the capture shelf's tabs and the selection bar; one that can't be used is dimmed.

## [9.15.1] - 2026-12-31 — A HomePod that comes back

- **Audio over AirPlay**: when a HomePod dropped out for a moment and the Mac slept or it reconnected right then, the next short gap no longer ends its sound at once. It gets the full 1.5 seconds again.

## [9.15.0] - 2026-12-31 — One clock, one edge

- **Time** is written one way in the whole app, 18:30. Today and the panel had a 24-hour clock while Focus, Recap, Files, the launcher and backups said 6:30 PM of the same evening.
- **Menu bar panel**: press a day in the month to see when you are busy on it; today opens Today. Titles stay out of the panel. The controls and the commands under them share one right edge, the capture tiles say their keys, and the badges in Edit Controls no longer cover names.
- **Settings**: Dictation, the mouse and trackpad, scrolling, sensors, clipboard images and the world clocks are rows like every other setting, under a title of their own. “Global shortcut” didn't say of what, and the sentence about passwords was cut. Uploading a screenshot stands with what follows a capture. Dimming, Presenting and Scratchpad were one unnamed block with cut buttons (“Draw on Scr…”); each has its title, and the buttons their whole names.
- **Automation**: what sets an automation off is read whole in the list. It was “4 Finge…inch Out”.
- **Files**: what is in an archive is listed in Finder's order, and the folder part of a path is dim.
- **Tool windows** (App Updates, Local Servers, Repositories, Copy Table, Scan, Bluetooth Batteries): the big line says what was found, such as “2 Updates”, instead of the window's name again.
- **Recording editor**: the buttons and the ground of the app's other windows, and the name of the movie.
- **Audio**: while app mixing is off, an app's saved effects are said once.
- **Setup Guide and notices** send you to pages by the names they have now.
- **Folder Rules**: a copy or an archive gets its name only when it is whole, and never over a file that came there meanwhile. A file that changes while it is being compressed, unpacked or optimized is left alone.
- **Backup**: nothing is copied, moved or pruned through a link that leads out of the destination folder, and a source folder can't take SafetyNet's own name.
- **PDF and downloads**: a new PDF is checked before it gets its name. A download you allowed to replace a file replaces that file only, also after a wait or another try.
- **Clipboard history**: a picture whose stored copy was cut short is written again. Clearing up touches only AOM's own payload files.
- **Automation**: stopping a run drops the step it was waiting for, and quitting waits until the run history is written.
- **Windows**: a workspace keeps its windows when a display comes or goes during a move, and puts back those of an earlier start as well. A window drag that macOS broke off lets the window go.
- **Recording**: a new take never uses the name of a camera or pointer file that is there already. When a restarted take couldn't be finished it is kept for recovery, and the notice says so. A display that goes away while recording begins stops it with the reason.
- **Captures**: when you copy something else while a capture is still being encoded or read, what you copied stays.
- **App Rest, quieter music, built-in display**: an answer that comes late, after sleep, a call or switching the feature off, changes nothing any more.

## [9.14.1] - 2026-12-30 — Words that fit

- **Notch island**: an agent that waits for you says “Approval” in the closed island. In 9.14.0 “Needs approval” was wider than its side and was cut off. The open island and VoiceOver keep “Needs approval”, and VoiceOver no longer says it twice.
- **Automation**: the filter over the list shows what it is set to: the app's or the group's own name. A group was called “App”.
- **Menu Bar**: when some apps couldn't be read, the page says “Some icons weren’t checked” instead of “Every shown icon can be seen”.
- **Clipboard**: searching by meaning keeps a word on its button in a narrower window, “Meaning”, and the header has the room for it.
- **Window Tiling**: the line about keys says what they do. ↑ fills the screen, and Return works with two displays as well.
- **Text Actions**: while the Selection Bar is off, the count says how many are chosen, not how many are on.

## [9.14.0] - 2026-12-30 — A word where a picture isn't enough

- **Window Tiling**: the six places have their names under the pictures: Left, Right, Top, Bottom, Center, Fill.
- **Lists**: the button under Folder Rules, Automation and Text Actions says what it adds, such as “New Rule”, instead of a bare plus.
- **Clipboard**: searching by meaning is a named button beside the search field, no longer a second magnifier in the toolbar. Open Shelf has its name.
- **Audio**: Lines, List and Channels are words. The page says when app mixing is off and that the settings below aren't applied yet. Floating Mixer and Record have their names in a wide window, and a small one keeps its search field.
- **Recap**: Ready to Turn On shows six features first. Show All opens the rest.
- **System Tools**: one line says which readings couldn't be taken, with Turn On Hardware Helper beside it.
- **Menu Bar**: icons are “behind the notch”, “cut off at the edge” or “not found” instead of overlapping or missing in the app's own terms.
- **Notch island**: an agent that waits for you says “Needs approval”. Before, the words were cut to “Waiting for a…”.
- **Automation, Text Actions and Folder Rules**: plainer words for what a rule covers and for what is kept while it is off.

## [9.13.1] - 2026-12-29 — Less work between changes

- **System panel and Scratchpad**: the same four busiest apps are ranked without reading every process's memory when its CPU use is below the cutoff. Editing one line in a long note reuses the answers to unchanged calculations. In the recording panel, updating the clock no longer refreshes all other controls each second.
- **Repositories and the launcher**: file changes that arrive together share one refresh. Recent launcher choices are saved together. Forgetting choices and quitting still save the final state.
- **App Rest and clipboard**: recovery checks that a PID still belongs to the same app. Opening a clipboard history key verifies that it is a private file before reading it. An unexpected key file is left in place.
- **Clipboard link previews**: optional titles and images are fetched only on a direct public HTTPS route. When a link needs a proxy or only serves HTTP, the copied link still works; AOM leaves out the network preview.
- **AI settings**: a provider key stays with the server address approved for it. If you already use a custom address, save its key once in Settings → AI. Existing keys for default providers and the separate signed DeepSeek Harness login do not need to be entered again.
- **Inside**: signed releases and pull requests use the same compiler selection and loopback checks. Light and dark previews can share one build. Batching the optimized Core as well as the app cut the median paired cold build by 185 seconds on three CI hosts; one pair was slower. See [verification and limits](docs/9.13.1-verification.md) for what is measured and what still needs real hardware.

## [9.13.0] - 2026-12-29 — Stop means stop

- **Stop** ends a recording's export, a scroll capture, text recognition, making or opening an archive and fitting a picture or PDF to a size, and leaves no half file. A transfer that was stopped doesn't start again by itself.
- **Movie to GIF** keeps one picture in memory at a time instead of all of them.
- **Servers**: a download that came in part is not taken for the file, and the file it would replace stays until the new one is whole. An upload replaces the file with exactly its name when the server has several that differ in case, and asks first when an S3 folder's list came cut short. A folder that couldn't be made over SFTP is no longer reported as made.
- **Archives and PDFs**: a file that got shorter while it was packed fails the archive instead of being filled up with zeros. A smaller PDF is only offered with all its pages.
- **Automation**: an answer or a selection that arrives after a run was stopped is dropped. A press replaced by a newer one ends even inside a loop with Continue on Failure. A click on a found picture, a picked color and a full list of variables report a failure as one. Numbers with a line break or a decimal comma are read as numbers.
- **Folder Rules** leave a folder alone while something in it is still being downloaded, and a new name no longer lands on another link to the same file.
- **Named triggers over MCP** answer whether the run was really taken on. A link's trigger that was edited or switched off while AOM asked about it doesn't run.
- **Agent usage**: the Codex account in DeepSeek Harness has its own ring, once its usage add-on writes the figures for AOM. AOM reads the percentages and reset times, and no token. A spent limit says “Used up” in the panel, where “100%” was read as all of it left.
- **Displays**: a preset still sets the brightness when its resolution isn’t there any more, and going back to the earlier resolution never uses another monitor’s. Warmth and menu bar scenes follow a clock that jumps, as with a change of time zone.
- **Pinned windows**: an app that doesn’t answer no longer holds AOM up while a window is pinned, and a minimized window isn’t taken for the open one.
- **Microphone**: Push to Talk mutes again when the Mac sleeps, the account is switched or AOM quits while the key is held.
- **Input**: keys typed while the input source was changing no longer land in the app you went to next. A key mapping you had before AOM is still there after AOM gives the keys back, also when it quits in the middle of a change.
- **App volumes**: after a failed start they are tried again when you choose another output, without unplugging anything.
- **Launcher → file names**: the number of files found is right after files were moved or renamed, and an older answer no longer replaces a newer one.
- **Repositories** you left out don't come back when a reading that was under way ends.
- **Uninstall suggestions** and the hotspot saver stop at once when you switch them off.
- **Agent usage, less work**: files are read twice instead of five times at the start, and a finished agent is looked at once instead of every ten seconds. Figures in a file that was replaced or began in the middle of a line are read right.
- **Breaks and idle apps**: break reminders rest while the screen is locked or asleep. An app you came back to isn’t quit for low memory.
- **Windows**: a window of the same name on another Space is found in the switcher. A window's old place isn't given to another app's window. **Focus**: the week counts right where a day starts at 01:00. **Drop Shelf**: a shelf brought back by Undo gets a free name.
- **Inside**: 307 loose source files are in folders by what they do, and the largest are split. Nothing you see or use changes by that.

## [9.12.0] - 2026-12-29 — Calmer, and ten features fewer

- **One material**: tools and switches in the main window are white glass like the panes beside them, not grey slabs on them. What is on is brighter, with its disc in the accent color.
- **One thing leads a page**: Capture Area in Capture, the drop place in Files, the preview in Text Actions. Lists and the sidebar have plain symbols instead of colored squares, and a chosen row is neutral.
- **Today** shows what is next and the agents' usage before how the Mac is. Focus and Keep Awake stand beside the title.
- **System Tools** has its categories as one row over the tools instead of a second sidebar, so eight switches stand four by four.
- **Menu bar panel → Tools**: the commands end in one full line, with Edit Controls as its last key.
- **Folder Rules**: a copy that a rule makes and renames is no longer taken up again by the same rule.
- **Files**: undoing a move of a folder and of something in it brings both back. Undo in the Drop Shelf no longer adds a file twice.
- **Capture**: a slow save no longer takes the place of a newer Save As. Scroll capture finds the right step in lists whose rows look alike. A code inside a longer number is kept beside the text.
- **Clipboard**: a recipe that returns nothing leaves the clipboard alone. Paste As works on several links, JSON texts and tables at once, in order. Undo for pinboards leaves later changes alone.
- **Capture history**: a picture's file is deleted only after the list without it is saved. If that save failed, the list came back at the next start without its pictures.
- **Pinboards**: one made while AOM was still loading 100 saved ones can no longer keep the clipboard history from being read.
- **Window switcher**: a minimized window with the same frame as an open one is told apart from it.
- **Text Actions**: Markdown links keep brackets in names and addresses. **Launcher**: “1시간 반” is 90 minutes.
- **Removed**: Touch Bar controls; previews in the Dock; hiding, minimizing or cycling with a click in the Dock; quitting with the last window; holding or doubling ⌘Q; stopping Music from opening by itself; server watch; and the automation steps Launchpad, Send OSC Message and Post Distributed Notification. A saved automation keeps such a step as “No longer in AOM”, skips it and runs the rest. Why each one: docs/removed-9.12.0.md.

## [9.11.0] - 2026-12-29 — Five small helpers

- **Text Actions → Calculate** also adds up a list. Select amounts in lines or cells and the bar shows their total, such as “Total 23,500원”; a press copies it. How many there are and their average are in its help. A selection with two currencies, or with a line it can't be sure of, gets no total instead of a guess.
- **Copy as Steps**: several captures or pictures under each other in one picture, each with its number, ready to paste into a message or a document. Captures go oldest first, files by name. In the menus of Capture and of files, under Files → Tools and in the launcher (**Pictures as Steps**).
- **Launcher → weekdays**: “10 weekdays from today”, “weekdays until 12/31”, “평일 10일 후” and “12/31까지 평일”. Weekends are skipped; holidays are not, and the answer says so.
- **Clipboard → Paste As → Spreadsheet Cells**: a Markdown table pastes as cells into Numbers, Excel or Google Sheets.
- **Make a Copy for Excel**: a CSV whose Korean is broken in Excel, as a copy beside it that opens correctly. The original is never written to. If its encoding can't be told, no copy is made. In a file's menu, under Files → Tools and in the launcher (**CSV for Excel**).
- **Less work** for the launcher's list, clipboard search, large pinboards and the menu bar panel; the results are the same. The measured parts are in docs/design-9.11.0.md; they are parts, not the whole app.

## [9.10.0] - 2026-12-28 — Big, and see-through

- **Capsules you press anywhere**: switches and tools in the main window are large modules as in Control Center, with a symbol, a name and how it stands now. What is on is lit. The small switches at the end of long lines are gone from the pages.
- **A see-through page**: the desktop's colour comes through, and panes stand a step lighter on it. Reduce Transparency and Increase Contrast keep everything solid.
- **Capture** has eight capsules with their keys, the self-timer and More among them. **Window Tiling**'s places are three times as large, and **Audio** has App mixing beside a big system output.
- **Choices** such as sensitivity, grid or how long are a capsule too: press it anywhere and pick. The parts of a page (Mixer, Layout, By App…) are large tabs with a symbol.
- **Today** has this Mac on one pane, and what is next, agent usage and recent activity on another, instead of a card each.
- **Menu bar panel → System** goes on below its meters: the connection by the second with its address, the four busiest apps with their processor and memory (press one to show it, right-click to quit it), how long the battery lasts, power, heat, battery health and time since the last restart, and the batteries of connected devices. It reads only while you look at it.
- **Menu bar panel → Tools** comes with 17 controls instead of 7: volume and brightness sliders, Wi-Fi, Bluetooth, Dark Mode, Copy Text, Focus, Awake, Mic and App Audio. Lock is new in Edit Controls. A page you arranged yourself stays as it is.
- **Fewer lines**: rows on a page are parted by space, and lists stand at the page's full height instead of floating as cards.
- **Buttons, pop-ups and segments** share one capsule shape and are a little larger.
- **Sound, seven faults mended**: the volume limit after waking or unplugging only ever turns down; music you muted by hand during a call stays muted after it; an app that went quiet comes back at the volume of the output it now plays on; a new volume or mute is no longer undone by a reading begun before it. After Core Audio restarts, apps are told apart correctly again. A recording follows an app whose process was replaced, and a change of channels no longer breaks it.
- **Less work for sound**: an equalizer curve several apps share is worked out once, and a level that stands still is applied once per block. The sound is the same, bit for bit. Measured parts are in docs/design-9.10.0.md.
- **Less work elsewhere**: automation conditions, sync checks, backup plans and the menu bar's app list do the same with less.
- **CPU and memory in the menu bar** are drawn again when they move by three points or after ten seconds, not for every point. Most of what AOM used at rest was macOS drawing its icon again.

## [9.9.0] - 2026-12-28 — It answers first

- **Pages**: the sidebar and the title change with the press. A page that isn't open yet follows a frame later, and pages passed on the way with the arrow keys are no longer built.
- **Less work on long lists**: Folder Rules, recent files, file search, picking clips to paste, Paste Once, file reminders and receipts find the same results with less work. The measured parts are in docs/design-9.9.0.md; they are parts, not the whole app.
- **The island** keeps its title in place when there is nothing more to count. On a Mac without a notch it was off centre.
- **The capture viewer** has its name and controls in the window's own bar; the empty strip over them is gone.
- **Reviews** before a folder rule, a layout or a repeated step are as high as what they list, and their list no longer has a broken outline.
- **Today, the panel and the weather** write their times the way the schedule does, such as 18:05.
- **Clipboard rows** spend no line on an empty line, so more of the text shows.
- **Edit Controls**: the resize badge no longer covers a small tile's words.

## [9.8.0] - 2026-12-28 — Back to it

- **Drop Shelf → Remind Me**: come back to a file in 30 minutes, tomorrow at 9:00 or at a time you pick. macOS tells you without naming the file, as that can stand on a locked screen, and a press shows it in Finder. Today keeps it on its list until you press **Done**; **File Reminders** in the launcher has the later ones too. A file that is moved, renamed or saved again is still found. With notifications off for AOM, Today shows it.
- **Text Actions → Copy with Source**: the selected text with the title and address of its page, as plain text or Markdown. Where the page is certain it is copied at once; otherwise a small window asks. What follows “?” in an address is left out unless you keep it. Off until you switch it on.
- **Launcher → Tabs with the Same Address**: tabs open twice or more in Chrome, Arc, Edge, Brave and Vivaldi, with their window and place. Pressing one goes there; none is closed. Private windows are never read. Safari doesn’t say which windows are private, so it isn’t read.
- **Scan with iPhone → Receipt Rows…**: date, merchant, amount and currency of each scanned receipt as rows for Numbers, Excel or Google Sheets, or as CSV. The page stands beside them with the line each value came from. Only what is in doubt is marked, such as 03/04 or two totals. It is read on this Mac.

## [9.7.0] - 2026-12-28 — Ready to hand in

- **Drop Shelf → Check Submission…**: can these files be sent together? It says how many there are, how much they come to and by how much that is over a limit you type, such as 25 MB. Under **More Limits**: the size of each file, their number and the accepted types.
- A file that was deleted, is on a disk that isn't connected, is only online or can't be read keeps its row and says why. Files with one name in two folders, or one name on a Windows PC, are pointed out.
- **Fit to a Size…** stands beside a file that is too large. A file saved or replaced meanwhile is looked at again when you come back to the window, and its row says so.
- The check reads sizes and names only. It opens, sends and changes nothing, and keeps no record. Up to 200 files at once.

## [9.6.3] - 2026-12-28 — Check each server file before syncing

- **Files → Sync**: before each upload or remote deletion, AOM reads the destination folder again, including folders with more than 200 entries. If someone adds the next file during an earlier upload, AOM leaves their file alone and asks you to compare again.
- If the folder listing is incomplete or the exact file name cannot be verified, AOM skips the change. Large batches may take longer. This checks the state immediately before the request; it does not lock the server during the transfer.

## [9.6.2] - 2026-12-27 — As it says

An audit of 9.6.0 named 190 places. 164 are done here; the rest and why are in docs/audit-9.6.2.md. Now and Today are arranged anew after 55 apps of their kind (docs/AOM-9.6.1-Now-Today-UI-References.md).

- **Now** has the weather and what comes next in one place under the search field, and **Open AOM** beside the pages. The day's line says its hours.
- **Today** leads with the agenda on a busy day: up to five lines, a place under each name, with the agents' usage over Recent Activity. A quiet day keeps the usage first, so neither column stands empty.
- **Recent copies** in the panel say Copy where pasting directly is off, and stop when their board is locked meanwhile.
- **Dark**: "AOM is on" and the title of a running recording are readable in the panel.
- **Files**: a new archive, a received file, a PDF or an export never takes the place of one that is there. When a server can't list a folder or a transfer fails, nothing there is removed. Undo of a tag takes back only that tag. A backup that fails its check is tried again.
- **Recordings**: a pause leaves nothing of the pause in the film. Restart puts the first take in the Trash. A key pressed on another display isn't shown. Whatever is saved can be opened again.
- **Hiding**: Hide Personal Data covers the whole of a key or a block, and looks at the picture as it will be shared. "Copy without location" copies nothing when the location can't be taken out.
- **Clipboard**: an item deleted or made private no longer shows in previews, the paste queue or connected AI tools. A timer or a cut never touches something copied since.
- **Typing**: a snippet, a password from the Keychain or a changed keyboard goes to the app it was meant for, or nowhere.
- **Automations**: a retry doesn't repeat steps that ran. What a rule turned off stays off, and one that was cancelled doesn't arrange windows later.
- **Sound**: recording says when it didn't start or was cut. The volume you drag stays with the device you began on.
- **All Features** finds utilities by name, in English and Korean. "Show More" lists files past the first 200.
- **Status**: a battery that is plugged in isn't "On battery", a speed not measured yet isn't 0, a server that answered in part isn't healthy, and a repository with commits to pull isn't up to date.
- **Text** on buttons and chips reads on every accent color, yellow and orange included.
- **Hangul and kana**: Return, Esc and the arrows finish the word first in the clipboard, capture and snippet panels.
- **World clocks** say Tomorrow or Yesterday. **Weather** hours stand at their own time when one is missing.
- **Currency**: "12,50" is twelve and a half, not 1,250.
- **VoiceOver** reaches every day in the capture gallery, and closing or minimizing a window from the Dock preview.

No decompiled code was used.

## [9.6.1] - 2026-12-27 — Now, with something in it

- **Hourly weather**: when nothing is planned, Now in the menu bar panel shows the next eight hours in that place, with the chance of rain and what the rest of the day brings. With something planned, the events stand there as before and the arrow opens the hours.
- **This Mac on one line**: how long the battery lasts, free storage, and the connected Bluetooth device with the least battery, or the memory in use when none is connected. It takes the place of the line about an agent's reset time. A figure turns orange when it is low. Press one for the System page or Bluetooth Settings.
- **Reset times**: press an agent's ring to see them, as before. Today still names a limit that is nearly used up.
- **Forecast**: the hours stand on the panel's own surface instead of a colored sky.

No decompiled code was used.

## [9.6.0] - 2026-12-27 — Four tools for one moment

- **Recent files in Open dialogs**: the panel beside an Open dialog lists the newest finished downloads and screenshots. A press selects the file in the dialog; Open or Attach stays yours to press. Files › Open and Save Dialogs has the switch.
- **Focus Window Left, Right, Above and Below**: the keyboard goes to the window that lies that way. No window moves. In the launcher and as Automation actions, without a shortcut until you choose one.
- **Find on Screen**: type a word in the launcher's Find on Screen and every match in the front window is marked, even in a picture or a video. Return or ⌘G goes to the next, Esc closes. Nothing is saved or copied.
- **Cover Faces**: the screenshot editor finds faces on this Mac and puts a solid cover on each. Move, delete or add covers before you share; Undo takes them all back.
- **Open and Save dialogs**: closing Go to Folder during a jump cancels it.

No decompiled code was used.

## [9.5.9] - 2026-12-27 — Presses that do what they say

- **Focus**: Start never replaces a session that is running. The button reads View Focus or Next Round then. Apps opened for five minutes can be blocked again early, and the end time is shown.
- **Scenes**: new automations are marked "Added on Save" and are made only when the scene is saved, one for each event.
- **Window Tiling**: two layouts saved in the same minute are both kept. The message names the layout and has Undo. At 20 layouts, the list opens instead.
- **Automation**: Run to Here asks first only when steps that already ran would run again, and names them.
- **Recap**: Export CSV offers a summary, sessions, or sessions with window titles. Titles are left out unless you choose them. Show All lists every app.
- **Agent usage**: an old figure reads "Was 61%", a finished period "New period", and one never read "Not read". The last figure stays while a new one is asked for.
- **Repositories**: one that couldn't be read has its own section with Retry and no longer counts as up to date.
- **Clipboard**: a pinboard's rules show how many copies they will pin, and Undo takes back only those.
- **Recording editor**: a failed export leaves the window and the edits in place.
- **Scan with iPhone**: Add Pages keeps the pages already scanned. Choose the page a table is read from, or copy the text of all.
- **Folder Rules**: files with the same name show their folder in the review.
- **Tasks**: Clear Finished keeps what failed. Dismiss Failed is separate.
- **Audio**: the arrow keys skip an output that can't be chosen.
- **Notch**: "N more" shows the other activities.
- **Compare**: ⌘[ and ⌘] go from change to change.
- **Launcher**: Type in English is a setting. A snippet with a mistake offers Fix Snippet.
- **Local Servers**: Force Stop names the port, the project, the folder and the process.

No decompiled code was used.

## [9.5.8] - 2026-12-27 — Figures that fit

- **Menu bar panel**: a limit at 100% is shown whole beside its ring. It was cut to "10…". A longer word such as No answer no longer runs into the next ring.
- **Open and Save dialogs**: Hide from Recent leaves a folder out of the recent ones, with Undo right there and Show Again in Files. When the list is longer than the panel, the names of its parts stand over it and a press goes there.
- **Settings, Audio, Menu Bar**: pop-up menus are gray, as on the other pages.
- **Tool windows**: titles and rows begin on one line, and the empty row above Compare is gone. Compare shows longer file names.
- **System Tools**: cards in a row are the same height.
- **Archives, Color Studio**: rows line up with their title, and a color's code is shown whole.

No decompiled code was used.

## [9.5.7] - 2026-12-27 — Quieter pages

One set of margins, text sizes and list styles on every page. Nothing was taken away.

- **Everywhere**: a chosen row or card is marked in gray or with a dark edge, not in the page's colour or blue. The keyboard's focus ring is still there when you move with the keys. Keys, badges and times are 12 pt, small buttons are larger, and a press shows at once.
- **Today**: agent usage and what is next come first, recent activity stands beside them, and a line under the date counts the day's runs, captures and copies.
- **Menu bar panel**: an agent's details take less room and no longer repeat the warning above them. The entry field has a button that clears it.
- **Clipboard**: pinboards and the search share one line where there is room. Clear Filters stays in sight while the filters scroll.
- **Menu Bar, System Tools, Recap, Files**: what stood in a second header is in the first, so the page's work begins higher.
- **Text Actions, Focus**: the bar's place comes before its preview. Start Focus is beside the minutes, with when the whole plan ends.
- **Notch**: a running clock stays in view under the pointer.
- **Review sheets**: file rules, window layouts and rewritten clips share one form, with the buttons always at the bottom.

## [9.5.6] - 2026-12-27 — Usage details and clearer actions

- Now and Today share per-agent details, refresh, and fixed five-hour and weekly slots. A ring that says Sign In still signs in at one press. Installing agy asks once and then goes on to Google's sign-in.
- Today can hide previews. The menu bar groups incomplete readings. Audio marks saved routes. Folder Rules reviews the exact selection without changing it.
- Inspect an automation invocation, review a window restore when the displays changed, filter the weekly log by day and verify system toggles.
- Compact clipboard controls, selection-aware capture and file tools, simpler Text Actions previews and clearer Focus ticks.

## [9.5.5] - 2026-12-26 — The rings are back in the panel

- **Menu bar panel**: agent usage is one line again, a ring for each app with its own icon inside and small five-hour and seven-day percentages beside it. It stays right under the search field. Today keeps its table by name.

## [9.5.4] - 2026-12-26 — Calmer pages

The pages begin with what is done on them. What only introduced them is folded, and a fold stays as it was left.

- **Today**: a waiting request and its Open button stand at the top. The quick actions and this Mac's figures share one card; the charts open under them. Agent usage has a row for each app, with five hours and seven days in columns.
- **Menu bar panel**: agent usage is right under the search field, by name. The weather is one line and the hours open with a press. The rings beside AOM's icon are as before.
- **Automation**: the input, where it applies and the steps come first. The whole sentence opens with Full Sentence.
- **Recap**: figures and a small chart in place of the coloured poster, which is what Save as Image still draws. Focus time reads 8h 35m. Runs by Hour opens under it.
- **System Tools**: the quick toggles are a list with switches, and the whole row can be pressed. The drawing of the Mac, its health and Restart… are in System Overview.
- **Clipboard**: two columns to begin with; the inspector opens from the toolbar, and a choice made before is kept.
- **Window Tiling**: Save Layout is beside the window's places. The strip of layouts shows once one is saved.
- **Files**: recent files and favorites come before the four tools.
- **Audio**: with the mixer off the page begins as a list. A layout chosen before is kept.

## [9.5.3] - 2026-12-26 — Answers sooner

Nothing looks or works differently; it takes less time.

- **Launcher**: what you choose runs as the launcher goes away. Before, the launcher faded first and the action waited behind it. A menu item is chosen as soon as its app is in front, and a snippet is typed right away.
- **Clipboard search**: in a long history the results keep up with typing, in the clipboard strip, on the page and in the launcher. The same clips are found as before.
- **Menu bar**: the rings of the coding agents are drawn once for a reading, not again with every new figure beside them.
- **Today**: a new network figure redraws its own instrument, not the page around it.

## [9.5.2] - 2026-12-26 — The coding agents are connected from AOM

**Coding agents**

- **Antigravity**: press Set Up in the panel, on Today or in Settings › AI. AOM gets Google's `agy` command, checks Google's signature on it, and opens Google's sign-in in your browser. Nothing has to be typed in Terminal.
- **Claude**: press Sign In. AOM starts the sign-in of the `claude` command that comes inside Claude's desktop app and opens your browser. From then on it asks that command for the limits; no conversation has to run first. The sign-in is AOM's own and leaves the app's and the one in Terminal as they are. Sign Out in Settings ends it.
- **Codex**: Sign In opens its sign-in in the browser as well.
- Antigravity's limits come from the command's own `usage` answer, in about three seconds and without a model.
- An agent AOM has no reading for has a dotted ring. Before, it looked the same as one of which nothing was used.
- A reading that is too old to go by is marked as old.
- The browser opens only when you press a button. AOM reads no password, token or cookie.

**Screens**

- **Today**: names have two lines, and the usage line says what each agent needs.
- **Recap**: in a low window the poster is about half as high and says the total once.
- **Clipboard**: in a narrow window App and Date share one menu.
- **Folder Rules**: a rule's line begins with what it does and where things go.
- **Automation**: a long sentence folds to two lines in a low window. New Automation is a button of its own, with a menu beside it; Folder Rules and Clipboard have the same.
- **Text Actions**: actions can be chosen and put in order while the bar is off.
- **Window Tiling**: the place a button stands for is shown on the display before you press it, and the keys are named beside the window.
- **Audio**: each line names its output. A line that is only kept is dotted, and the chosen one stands out.
- **Menu Bar, Capture, Files, Focus, System Tools**: clearer names, and words that are no longer cut off.

## [9.5.1] - 2026-12-25 — A ring for each agent, and Claude's app

- **Menu bar**: each coding agent has its app's own icon beside AOM's, in a small ring that is as full as its limit is used. Claude's ring is orange, Codex's green, Antigravity's blue. The pointer on it says every figure.
- **Panel**: the limits are one line now. Three rings with the apps' icons, and beside each its percentage of the five hours and of the week.
- **Claude's desktop app**: press Connect in Settings › AI › Agent Limits, and the app tells its percentages while you work in it. No sign-in in Terminal is needed. AOM puts a small extension into Claude Code's folder and changes none of its settings; Disconnect takes it away.
- Without Connect, AOM shows the percentages Claude's app noted last, with their age.
- Antigravity still needs Google's `agy` command. Its app tells other apps nothing, and Google's terms forbid using the app's sign-in for it.

## [9.5.0] - 2026-12-25 — Twenty tools more, and rings for the coding agents

Everything with a switch is off until you switch it on, and does nothing while it is off.

**Coding agents**

- The menu bar panel shows a ring and a percentage for each limit of Claude Code, Codex and Antigravity.
- Codex is asked for its limits itself. They used to appear only once a session had run in the current period.
- Antigravity is new. AOM asks Google's `agy` command (1.5.31 or later, signed in once); the Antigravity app itself tells other apps nothing.
- No model runs for this, and AOM reads no password, token or cookie.

**Windows and displays**

- **Put windows back on a monitor**: plugged in again or after sleep, each window goes to the place it had there. One you moved yourself stays.
- **Workspaces**: a number brings up another group of windows at once, without the slide. With ⇧ the window in front goes there.
- **All Displays**: one slider makes every display brighter or darker by its share, in the panel, the Displays menu and System Tools.
- **Show Pressed Keys**: large at the bottom of the screen while you present, not only in a recording. Never in a password field.

**Files**

- **Find any file by its name**: type / and a name in the launcher. Hidden files and those inside apps are found too.
- **Make a PDF Searchable**: the words on a scan are read on this Mac and laid unseen over its pages.
- **Tell me when a download is done**: the island says so, with Open and Put on Shelf.
- **Similar photos**: Free Up Space finds one picture in several sizes and pictures taken in a row.
- **App Updates**: which apps have a newer version, from their own feeds, the App Store and Homebrew. AOM installs nothing itself.
- **Copy Photos Without Location**: copies to send on. The photos stay as they are.

**Sound**

- **Record a sound**: what one app plays, or the whole Mac, goes into a file without the microphone. It is in an app's menu on the Sound page and in the launcher.
- An automation can start when an app starts or stops playing sound.

**Keyboard and mouse**

- Click Hints can scroll: choose a part of the window and move it with the keys.
- Hold a mouse button and move to scroll or to switch desktops, by button.
- Each mouse and trackpad can have a pointer speed of its own, set whenever it is connected.
- Macros record and repeat drags and scrolling.

**Automation and the Mac**

- **Copy Rules**: what you copy is cleaned up, or handed to an automation, by what it is and where it comes from.
- A schedule can run later when its time passed while the Mac slept or AOM was closed.
- **Let apps rest in the background**: apps you choose slow down or stop while another one is in front, and are back when you go to them. Not while they play or record sound.
- **SSD Health**: life left, the amount written, temperature and errors, in System Tools › Disk.

## [9.4.1] - 2026-12-25 — Copies are just copies

**Clipboard**

- A copy that looks like a password or a key is a copy like the others: shown, found by its words, dragged, pinned and pasted without "Hidden secret" or Show Secret, in the clipboard window, the panel, the launcher, the menu bar and Today.
- It also stays as long as the others. It used to be deleted after 24 hours. Give one a time yourself with Expire in its menu.
- "Hide items that look like passwords or keys", "Delete unpinned secrets after" and the `is:secret` filter are gone from Settings and the search.
- As before, what an app marks as confidential, as password managers do, is never recorded, the history is encrypted on this Mac, and AI tools are never given a copy that looks like a password or a key.
- The coloured header of a file or link card in the clipboard panel is as tall as the others. The picture under it was too large and pushed its top out of the card.

**Fewer surprises**

- Scrolling Capture: Esc saves once there are more than two pictures, as Finish does. It threw everything away. Cancel still does.
- Putting in AirPods during a call no longer counts as the end of the call and a new one, so automations at either end run once.
- The Margin of Window Tiling is kept by shortcuts, commands and Side by Side too, not by swipes only. A zone you drew stays as you drew it. The margin is 0 until you set one.
- A click on the sensor in the menu bar opens System Tools where it is explained. It did nothing.

## [9.4.0] - 2026-12-25 — See it, then change it

**New tools**

- **Copy Table**: select a table on the screen and get its cells. They open in a window where each can be corrected, a row can join the one above it, and one press copies them for Numbers, Excel or Google Sheets, or as CSV or Markdown. Blank cells stay blank, so no column moves over. It is in More Capture Modes, in the launcher and in the menu of every capture; a copied picture works too. macOS 26 and later reads the cells itself; before that AOM sorts the text by where it stands and says that cells may be wrong.
- **Local Servers**: which of your projects answers on which port, since when, and whether other devices can reach it, with Open, Copy URL and Stop. Stop names the program and its folder first. It looks only while its window can be seen.
- **Repositories**: what isn't committed or pushed yet, over the folders you add and those Claude Code and Codex worked in. git runs only while the window is open and never holds up another git.
- **Save What's Open**: the open apps, their windows' places, browser tabs, Finder folders, documents and terminal folders become a scene; take out what you don't want first. Running it opens only what isn't open, says for each step what it did and tries again only what didn't work. Incognito pages are never kept.
- **Scan with iPhone**: in the File menu, the capture menu and the launcher. The pages come into your captures, ready to copy as text or as a table.
- **HWP to Text**: a Hangul document as Markdown, tables included, without Hangul installed.

**Everyday helpers**

Those with a switch are off until you switch them on in Settings, and do nothing while they are off.

- **Input**: letters typed while the input source switches arrive in the right language. Right ⌘ and a letter opens an app. Hold ⌘Q to quit in the apps you choose.
- **Windows**: snap one window and the others are offered for the other side. A key puts a window behind the edge of the display and the pointer brings it back. Drag a window from anywhere in it with ⌃⌘; the right button resizes it.
- **Finder**: ⌘X, then ⌘V moves files. A copied picture becomes a file with ⌘V. New File, Copy Path, Open in Terminal and your folders are on a right-click, and Space on a zip or tar shows what is inside.
- **Files**: Korean names arrive whole, in a ZIP for Windows, by hand and for new files. Fit to a Size makes a copy under the size you type and leaves the original alone.
- **Dock and apps**: rest on a Dock icon to see its windows, click it again to hide the app, reopen what was closed last, and quit chosen apps with their last window.
- **Sound**: outputs in your order as they come and go, a limit for a loud speaker after waking or unplugging, music that goes down while a video or a call runs, and Music that no longer opens by itself.
- **Displays and power**: monitors follow the MacBook's brightness, the built-in display can go dark beside a monitor, the Mac stays awake with the lid closed for a set time, and Cable & Charging says what each port carries and why charging is slow.
- **At a glance**: camera and microphone alerts with the app's name, the desktop's number beside AOM's icon, what is left of Claude Code's and Codex's limits, and the load, disk and services of the servers in Files.

**Screens**

- **Today** opens on the day itself and says what the Mac and AOM are doing. The weather is one button.
- **Captures** are a wall of pictures with their days down the edge. The inspector opens in a narrow window too.
- **A capture is finished on its selection**: Copy, Save, Annotate or Pin with ⌘C, ⌘S, ⌘E and ⌘P. 1, 2 and 3 draw an arrow, a box and a cover before it is taken.
- **The recording editor has a timeline**: the whole recording in one band and the part around the playhead in another. Drag the ends of a part, a shortcut label or a zoom, see the pauses before they are cut and click one to keep it, bring any cut back with Show Cuts, and go from seam to seam with ↑ and ↓. ⌘Z takes back every edit.
- **Clipboard**: ⌥↩ pastes a clip as what it can be, a copied item is listed as what it is, and one that leaves the clipboard by itself says when.
- **Automations and folder rules** are sentences whose words can be changed. An automation's history says why nothing happened, and a rule shows what each file would become.
- **Sound** opens on lines from each app to its output, and the equalizer is a curve you pull.
- **System Tools** opens on the Mac itself, and the fans' curve is a graph.
- **Window Tiling** opens on your own displays and windows, and the zone editor draws a layout whole.
- **Recap** has one period for every number, and hours asleep are hatched.
- **Focus**: a round's length is a ruler you pull. **The island** is one large figure when it opens.
- **The menu bar panel**: drag its tiles to arrange them. It is grey while all is well.
- **Settings** shows what was changed and puts it back row by row.
- View › List Rows makes lists Comfortable or Compact. Korean words on the island and in short messages are one step larger.
- Capture menu › My Scripts runs your own script on a capture.

**Works differently now**

Nothing was taken out. These do something other than before:

- AI Chat: Delete Chat asks first.
- With the rule for an external display on, Keep Awake that was switched off stays off until the display is connected again.
- Free Up Space: closing it with the list open puts the list away. The count stays.
- Capture: ⇧ still held from the shortcut no longer opens the magnifier; press it again for that. The recording bar is on the display that is being recorded.
- `localhost:8080` without a scheme opens with http. A local server with a certificate needs `https://` written out.
- The capture history (⇧⌘6) opens at its start again once it has been closed for five minutes. It and the clipboard (⇧⌘V) can take a moment longer that first time, as their windows gave their memory back.
- From 6 pm the weather says "Rain all evening".
- A shape drawn in the gesture editor is recognized on the screen now. One drawn before has to be drawn again.
- Claude Code: once the hook is copied again (Settings › Menu Bar › Claude Code › Copy Hook), an agent that is done no longer turns to "Waiting for approval" a minute later. After you approve, the words stay until that turn ends.
- If ⌥⇧⌘D was ever pressed, "Hide desktop icons while capturing" may be on: the key switched that instead of the icons.
- An app's volume and its keys go by ear, as the main volume does: the same step sounds the same at any height.

**Nothing gets lost**

- Folder Sizes: moving "smaller items" to the Trash took the whole folder with it. It can't be chosen any more.
- Deleting an App Store app put its data in the Trash and left the app. Deleting an app also chose the settings of its relatives, such as Chrome Canary's with Chrome.
- Annotations: sharing a pinned picture sent the original from before the blur. Layers of a project that was saved as a picture only went without a question.
- Hide Private Info covered the wrong places in some pictures and missed card numbers.
- Captures: one that couldn't be saved on a full disk was gone at the next start. Save As in the Quick Access card could make no file and say nothing. A recovered recording was deleted again, and one bad picture threw a whole scrolling capture away.
- Automations: a change that couldn't be saved says so, and one unfinished step no longer keeps the others from being saved.
- Notes: a file that couldn't be read was written over, and ⌘Z could reach into another note. An unsaved note, recipe or floating menu survives closing its window.
- Two-factor codes: "Copied" appears only when it was copied, a damaged list isn't written over, and secrets leave the memory sooner.
- Clipboard: a copy from an excluded app could stay in the history after a quick switch, a pinboard opened with Touch ID stayed open behind the lock screen, and picking a color could change the clip edited before.
- PDF tools write a copy first and never into the original.
- Folder rules: no double runs, no name changed three times, and a drive that comes back is watched again. Undo works, and a folder that is still being copied is left alone.
- Archives keep Korean file names whole, both ways.
- Sync sees a file changed right after the last sync, copes with exFAT disks and says when a server refuses.
- Reset Preferences leaves folder backups, servers, favorites and link rules alone.

**Keys, gestures and automations**

- Leaving a shortcut recorder open could switch off every AOM shortcut or swallow the next key, in five places.
- Han/Eng pressed right after switching apps no longer jumps back.
- "Power connected" ran again at each percent of battery.
- Trackpad gestures work after a sleep that began with AOM off.
- A stopped automation lets go of the ⌘ or the drag it held.
- W held down in Mission Control or the window switcher closes one window, not several.
- Scroll Left and Scroll Right went the wrong way. Corner triggers, triple clicks, straight mouse moves after sleep and the "app quits" trigger do what they say.
- A menu command from the launcher is pressed once, and on the right menu bar icon.

**Sound**

- When macOS restarts its audio service, an app that was turned down stays down and one that was muted stays muted.
- App volumes and the equalizer reach a HomePod at once after sleep; it took up to a minute.
- A mute with a time ends in time after AOM restarts.
- The limiter works only when the sound would clip, and starting a HomePod no longer holds up the window.

**Lighter**

- Windows that were closed give their memory back after a while, the annotation editor with up to 256 MB of undo among them, and so do thumbnails, icons and previews.
- A GIF is written picture by picture instead of being held whole.
- Less work for each touch, scroll, app switch and letter typed in the launcher, and none for charts and windows that can't be seen.
- Sound changes are heard once. Each new output, app or automation used to leave one more listener behind, and every one of them answered.

**Windows, displays and words**

- A refusal or a warning is shown in the standard setting; none was. Battery care says when macOS refused.
- Snapping: the very top edge, moving a snapped window again, Undo, and two windows with the same name.
- Keep or revert of a display mode, and refresh rates.
- Focus, Today, Recap, classes and the sleep timer go by the clock through sleep.
- Files with Korean names are found, as are "내일모레", "다다음 주" and "3시간", and searching by meaning.
- Ask AI: a stopped answer no longer runs into the next, and old chats stay where they were.
- Scrolling captures: far fewer missing or doubled lines.
- Switches in Settings show what is stored, and what is chosen there applies.

## [9.3.0] - 2026-12-24 — One way to do each thing

**Tasks**

- **One list for everything that takes a while**: backups, transfers, conversions, comparisons and archives. It is a button in the toolbar while there is something in it, and it is in the menu bar panel.
- Work that is over within a second shows nothing. After ten seconds it is in the list, so its window can be closed.
- Backups are tasks: each says what it copies or checks, with one bar for its bytes and the time that is left. Several wait for each other, and one that waits can be stopped too. Stop is heard inside a big file. A backup that ends says what didn't work, file by file, and tries it again.
- Compare Folders says how far it is, also inside a big file. A copy goes on when its window is closed and is found in the list, which brings the window back; what could not be copied is named with its reason, and Retry tries only that.
- Extract from ZIP goes on when its window is closed; the archive opened again, or the row in the list, brings that window back. What could not be extracted is named with its reason and tried again on its own. Show in Finder opens one window, whatever the number of folders. A file that cannot be previewed says why in its row.
- Archives says how far it is while it unpacks or makes an archive, by the archive's own bytes, and both go on when the window is closed. Stop keeps what was unpacked and says how much that is. Finder no longer comes to the front by itself at the end; Show in Finder is in the row. After a wrong password, Try Again takes the one typed since.
- Convert Media goes on when its window is closed; it used to end with the file it was at. Its row says how many files are done, by their sizes, and how much was saved. Stop puts the file it was at back in the queue, and Retry takes only those that failed.
- Two-Pane Browser: each drop is a task of its own, with one bar for all its items by their sizes. A name that is taken is asked about in its row, where other drops go on meanwhile, instead of in a dialog over the window.
- Two-Pane Browser: Stop is heard inside a big file, and leaves nothing half-way. What is copied gets its name only when all of it is there.
- Two-Pane Browser: Retry takes just what failed, looks at the names again and never replaces anything on the answer that was given before. A folder moved to another disk is removed only if nothing in it changed while it was copied.
- Remote & Sync: downloads, uploads, deletions and shares are tasks. Each keeps the server and the folder it was asked for, whatever the window shows since, and goes on when the window is closed. Three run at a time; the others wait and can be stopped too.
- Remote & Sync: an upload asks in its row before it replaces a file of the same name; it replaced it and said nothing. A download takes the old file's place only when all of it is there, and Finder no longer comes to the front at the end: Show in Finder is in the row.
- Remote & Sync: Stop is heard inside a big file. What didn't arrive is named with its reason, and Retry takes only that. Links of shared files are copied when they are ready, unless something else was copied since.
- A sync is a task as well. It says which file it is at, Stop keeps what is done, and Retry compares the two folders again and does only what is still to do. Removing a connection ends its tasks.
- SFTP: a big file is no longer cut off after five minutes, and has its name on the server only when all of it is there.

**One bar, one menu**

- **What can be done to a thing has the same words, the same order and the same keys everywhere.** The bar at the foot of the window, the right-click menu, "…", the buttons over a picture and VoiceOver's actions are one list. The bar shows the first of it and the menu has all of it: ⌘C copies, ⌘E annotates, ⌘S saves, ⇧⌘S is Save As, ⌘P pins to the screen, ⌘Y is Quick Look.
- A right-click menu says what it does now. It kept the words from the first time it was opened, and could say Copy of one thing after three were chosen. While it is open, a ring shows what it is about.
- Captures: Space starts picking, a click or Space takes one in or out, ⇧ takes in a run, and Esc ends it. Space showed the capture large before; that is ⌘Y now.
- Captures: several can be saved at once. The ones that have no file yet each get their own, and it is a task in the list.
- Captures: a picture that can't be read any more says so. An empty one was copied, saved and shared.
- The Quick Access card, the large preview and a pin on the screen have the gallery's menu. The card's twenty lines are in five groups, with turning, flipping and resizing under Change Image and what is about all cards under All Open Captures.
- A pin shows Copy, Annotate, Save and "…" at its foot while the pointer is on it, as many as it has room for. ⌘S saves it like any capture, and Save As is ⇧⌘S.
- The large preview has all its buttons in the bar at its foot. ⌘Y closes it as Space does.
- View, Icon Sidebar is ⌥⌘S. ⌘S is Save.
- **Clips: several can be chosen and copied, pinned, tagged, given an end or deleted at once,** in the list and in the gallery: ⌘-click, ⇧-click, ⌘A, or Space and then the arrows. After a deletion the next one is chosen.
- Clips: the bar, the right-click menu, “…” and the ⇧⌘V shelf's cards have the same actions in the same words. The list has Copy, Pinboards and “…” at the end of a row under the pointer. Edit…, Expire, Duplicate, Show In, Share… and Rename… in the gallery were on the shelf or in the list only.
- Clips: Space in the gallery picks; the large view is ⌘Y, on the shelf too, where Space goes on showing the card large. The bar's Copy is ⌘C, and Return still copies.
- Clips: a title that was typed is kept when another item is chosen. It was dropped.
- **Automations: several can be chosen and turned on or off, pinned to Today, duplicated or deleted at once,** and one Undo brings them all back. ⌘-click, ⇧-click, ⌘A and Space choose, in the list and in the table alike.
- Automations: the bar, the right-click menu, “…” on a row and in the editor have the same actions in the same words. Run, Rename and Pin to Today were each in one of them only.
- Files: the shelf on the page, the floating shelf and the recent files have the same actions in the same words: Share…, AirDrop…, Convert…, Compare, Extract Files… and Copy Path As were on the floating shelf only. A right-click on one of several chosen files is about all of them, and the menu says how many.
- The floating shelf follows the rules of every list: ⇧ with an arrow or a click takes in the files on the way from where you began, and ⌘Y shows a file as Space does.
- **Lists whose order means something are reordered by dragging,** with the handle at a row's start: OCR languages, Today's quick actions, the ranges of a recording, a paste recipe's steps, launcher favorites, a folder rule's actions, layers, menu bar rules and the weather's items. Move Up and Move Down are in each row's right-click menu and in VoiceOver, and the arrow keys move a handle that has the focus.
- Layers in the picture editor are listed from the front to the back, as they lie on the picture. The one in front was at the bottom.
- **Tables are sorted by their column titles:** both file panes, remote files, ZIP contents, folder comparison and network connections. A press sorts up, the next one down, and the third gives the list its own order back, in Automation too.
- **Every warning has the button that puts it right:** Try Again, Choose Another…, Open System Settings, Trim to 120 Seconds and so on. Sixteen of them only said what was wrong.
- A folder rule that can't run yet offers to add what is missing, to move the action that ends it to the end, or to take out what is unfinished.
- A search that finds nothing has Clear Search beside it, in ZIP contents, the menu bar editor and its icons, paste recipes and gestures too.
- Runbooks and their steps are reordered by dragging too.
- **What can come back is deleted at once, with Undo:** floating menus, runbooks and paste recipes, whose apps come back with them. Undo stays in the Edit menu when the message has gone. They asked first and couldn't be brought back.
- What can't come back asks, and Return doesn't answer for you: display presets, the Trash, flattened redactions and Homebrew's removals. Several files to the Trash still take Return.
- A fan setting waits 15 seconds to be kept, as a display mode does, and goes back by itself without an answer.
- **Save is never dim:** pressed too early, it says what is missing and goes there. Remote connections, backups, scenes, runbooks, pinboards, menu bar presets and drawings follow it.
- Buttons name what they open, where seven said only “Open…”, and going back to how it came is Restore Defaults everywhere.
- **Apps are picked from one list:** the open ones, then the installed ones, with a search, Choose in Finder… and a place to drop an app. Eighteen fields asked for a bundle identifier or knew only Finder.
- What is chosen shows the app's icon and name, says Applies to 4 apps, and Not installed where the app is gone.
- **A step's text fields offer what the steps before it found:** type / or press the button, and the list says which step each value comes from. A value nothing sets any more is named under the field.
- **Shortcuts that do two things are found:** Settings opens with how many are set and how many are used more than once, and Shortcuts lists those first, with new keys set right there. The clipboard's and text capture's keys are on that page too.
- One recorder for all of them says who has a key already. Two pages took a key that another page had.
- The launcher, the ⇧⌘V shelf and both galleries show the few keys that count there. While something is recorded, or a paste stack waits, its key comes first.
- **F6 goes from the sidebar to the list, the inspector and the action bar,** and ⇧F6 back. In the bar the arrows go from button to button.

## [9.2.1] - 2026-12-24 — Captures along the top, and a menu bar you can see

- ⇧⌘6 shows recent captures in a strip along the top of the screen again, as ⇧⌘V shows clips along the bottom: the same cards, height and keys. Since 7.65 it had opened the gallery in a window. ← and → choose (with ⇧ several), Return or a double-click pastes into the app you were in, Space shows a capture large, ⌘C copies, ⌘E annotates, ⌘S saves, Delete removes from the history after asking, and typing searches. All, Screenshots, Recordings, Unsaved and Kept are its tabs, a card can be dragged out, and Open Gallery is at its end.
- The macOS menu bar has a background: a tint and a line under it, behind its words and icons. Over a white picture or window the bar couldn't be told from the page. It is on; its strength (Light, Medium or Strong) and its switch are in Menu Bar, General. It takes no clicks, follows every display, and isn't there where the bar hides itself, in a full-screen app or with Reduce Transparency.
- AOM's own menu bar panel has its glass again. Since 9.0 its words and tiles had stood on whatever was under the panel.

## [9.2.0] - 2026-12-24 — What the reviews of 9.1 found

**Today**

- A class, an event, a Focus round, a recording, an automation, a D-day and a waiting agent have one color each, on the board, in The Day and in the panel's day alike. A class was orange in one and blue in the next, an automation amber or grey.
- A timer rings on time when the Mac slept meanwhile. It rang as much later as the Mac had slept.
- When the five minutes of a paused Focus round are over, the apps it keeps away are hidden again, and the island and the menu bar say so. They stayed open until the round ended. A round also ends on time when the Mac slept meanwhile.
- The weather in Today and the panel has a switch of its own (Menu Bar, Weather). With it and the menu bar's weather off, AOM asks Open-Meteo for nothing.
- Every event under Now and Next opens: its call from two hours before until it is over, the event in Calendar at any other time. Only the next one did anything.
- A day whose events are over says "Nothing more today", not "Nothing planned today", on Today and in the menu bar panel.
- White words keep their contrast on the whole of the day's sky: its light was a little too strong low in a short card.
- The Class context turns on ten minutes before a class also when Meeting Alerts is off, and stays on until the class is over. A context you chose yourself no longer has AOM look at the front app and the calendar for it.
- Clearing the statistics no longer brings back the suggestion to make a first automation.
- The Day: the line at now no longer runs through the name of an event.

**Menu bar panel**

- The last three copies are back on the Now page: click one to paste it into the app in front, ⌥-click to only copy it. 9.0's new panel had left them out without saying so. When the clipboard history can't be saved, its place says why, with Retry or Settings beside it; Retry on the Save Copies tile works again too.
- "Actions per row" in Edit Panel is followed again, its preview draws what the Tools page draws, and a command that already runs with a row of its own is not offered twice.
- A page taller than the screen scrolls between the page bar and the footer; its foot was cut off.
- The panel has no search of its own since 9.0. What you type in its field opens the launcher, which finds everything the panel's search did.
- A menu bar item you keep in AOM’s menu opens at once. Up to 90 apps were asked for their items first, for two seconds.
- With hidden menu bar icons, the first click on the menu bar no longer cuts every window move AOM makes to a quarter second, until AOM is opened again. A busy app’s window didn’t follow a snap then.
- A menu bar preset that a rule applied goes when the rule no longer holds, also when AOM was opened again in between, and when you turn off or delete the last rule.
- The Bar with your hidden menu bar icons opens without photographing every display first.
- The Scratchpad opens when the pointer comes to the right edge and stays there. It opened only if the pointer kept moving after a quarter of a second.
- VoiceOver reads the day's band as one sentence: how many events and Focus rounds there are and when the next one starts.
- The line under History unreadable is short enough to be read whole.

**Island**

- The island takes only what fits it: the volume, the brightness, a snap, a copy and a capture. What failed, what needs a permission and anything with a second line is in its own window again, on the display and at the place chosen in Settings; in the island it was cut to one line of 160 points.
- The first row of the open island has its button too: Stop for a recording, Join for a meeting, Pause for a timer. It also says which round or which terminal, and Repeat no longer looks like a close button.
- A narrow row drops the last part of its detail instead of cutting a word.

**Keys**

- Running a numbered launcher row is ⌥1–⌥9 (hold ⌥ to see the numbers), and choosing Class, Build or Everyday in the main window is ⌃⌥1–⌃⌥3. Both used ⌃1–⌃9, which macOS keeps for "Switch to Desktop"; with those on, they never reached AOM.
- Shortcuts with a letter are heard while the Korean input source is on: ⌘T, ⌘W, ⌘C and ⌘E on a pinned capture; ⌘C, ⌘V, ⌘D, ⌘A and the tools’ letters in the annotation editor; ⌘R and the letters of the modes in All-in-One; ⌘C and ⌘A among captures and clips; the letters while presenting and in Mission Control. macOS calls such a key “ㅊ”, and AOM waited for a C. The keys shown in a recording and on the screen say ⌘C as well.
- Drawing gestures recognize every shape again. The screen counts up and the shapes count down, so drawing up ran Down, and L, Z, M, Check, Circle and Rectangle were never recognized.
- A changed long press time, drag distance or double-click time for mouse buttons counts from the next click, not after AOM is started again.
- Adding an automation while its keys were still being recorded ends the recording. All shortcuts were off after it, and the next key pressed in any app was lost.
- Show Emoji & Symbols and Start Dictation find their menu items in a Mac set to Korean, or any other language, and look for them in the background.
- Editing automations no longer runs the one of that minute again with each letter, and an automation for every so many minutes goes on counting while you edit and when AOM is turned off and on.
- Renaming an activation group no longer stops automations that are running or registers every shortcut and gesture again with each letter.
- Going from a Screen Text automation to another one keeps the other one chosen. The next step you added went into the one you had left.
- A drawing gesture counts to its end however slowly it is drawn. After two to four seconds the rest was left out and joined by a straight line, so a slow M, Circle or Rectangle was not recognized. The pad in the editor had the same limit.
- The Console keeps following new lines after the fiftieth.
- An automation that waits for a file to change runs half a second after writing stopped, and every five seconds for a file that is written to all the time. It ran up to four times a second while a log grew, and for a new permission or tag.
- View › Search… shows its real key after a capture or clipboard shortcut took ⌘K. It kept the old one until an automation was edited.
- With a Hyper key on, typing in other apps no longer waits for AOM while it is busy.

**Windows and displays**

- Maximize, Minimize and Close Window Under Cursor work on a window of any app. Over a window of an app that wasn’t in front they always said there was none.
- A monitor AOM dims in software, one without brightness controls of its own or one turned below its lowest step, stays dimmed after a wake. It came back bright while AOM still showed the dimmed level.
- AOM’s window no longer jumps in front of what you are doing. Open behind other apps, it came up with the launcher, after a capture, when the capture editor or Settings closed and when a link was followed. It stays where it is now, and the app you came from has the keyboard again. Opening AOM from Finder or Spotlight always brings its window up.
- The launcher opens over the app of a pinned window as over any other. There it brought AOM to the front, and its window with it.
- AOM’s questions and file pickers come up over the app you are in without bringing AOM’s window along, and the keyboard goes back to that app after them.
- Started at login, AOM stays in the menu bar. Its window came up at every login; now it opens when you ask for it.
- The window switcher opens at once also when an app is slow to answer, and lists the minimized windows of the apps after it. The apps were asked one after another, with five requests for each window.
- Snapping with title bars forgets a window when it closes, and AOM no longer stops for an app that answers late while you drag a snapped window.
- Drag to Snap hears only presses of the mouse button until a window really follows the pointer. It heard every key and every drag on the Mac all day, and asked the app under each drag about its window 13 times a second.
- Spotlight, Highlight Pointer and the Magnifier cost next to nothing while the pointer stands still. Every display was drawn anew 30 times a second, and the Magnifier took as many pictures of a screen that didn't change.
- A display connected while you present can be drawn on and shows the pointer effects. It had neither until everything was started again.
- Moving or resizing a window with the pointer sends it only to new places, and a slow app no longer holds up AOM: it goes to the newest place and skips those in between.
- Dim Behind Front Window follows the front window as you drag it, and no longer lists every window on the screen three times a second. The app in front tells when its window moves; an overlay for a 4K display took 33 MB and takes none now.
- With Swipe on Title Bars on, scrolling asks macOS which window is under the pointer at most once a second instead of each time two fingers touch.
- Saving, previewing and restoring Saved Windows, Gather Windows and Side by Side ask all apps for their windows at the same time, away from the main thread. One app that hangs no longer holds up AOM for seconds.
- Changing a display's resolution reads its list of modes once instead of three times; the Displays menu reads it once for all its entries.
- Closing or opening a window in Mission Control leaves the ✕ buttons of the others as they are. All that came after it in the list were made anew.
- Typing a scene's name no longer reads the open apps and looks up their icons at each letter, and a scene's plan is made when you ask for it, after a run and after an edit.
- Displays reads brightness and modes only while it is the page in front, not each time AOM comes forward with another page.
- The window switcher takes new pictures only of the windows in view, not of ones seen seconds ago, and none at all in a quick switch. A new picture redraws its own card instead of the whole grid.

**Clipboard**

- File Matching Copies looks through the whole history, not just the newest 200 copies, and pins what it finds at once.
- A runbook with two steps that paste the same text keeps both, each with its own label.

**Audio**

- The level beside an app in Signal Path moves with its sound. It stood at zero.
- AI tools that ask AOM about an app’s sound hear whether it plays when it plays on a HomePod too. It was always given as silent there.
- The sound of a timer or a meeting alert starts in the background: with Bluetooth headphones asleep, AOM stood still until they answered.

**Captures**

- Flatten Redactions asks first and says what it does: what the redactions cover is gone for good. It promised that Undo would bring it back.
- Copy, Save, Print, Pin and Share in the annotation editor take the picture that is on show. Each drew the whole document again first, blurred backdrop included.
- An older capture is unpacked away from the main thread when you open it. It was only read there; the unpacking waited for the first draw.
- Saving an annotation project and adding a picture to one no longer stop the editor while their PNGs are made, and copying an object draws that object, not the whole canvas.
- A recording with a background plays and exports with less work: the wallpaper and the shadow are drawn once, not for every frame.
- A cut without effects exports straight to the encoder instead of drawing every frame first.
- A recording with your voice and the Mac’s sound is ready sooner after Stop, and keeps the picture as it was recorded. Mixing the two encoded the whole video again.
- A recording goes on while one of AOM’s menus is open or a slider is dragged. The picture stood still for as long.
- A recording with hundreds of shortcuts or cut silences opens and edits without a delay: eight rows show at once and the rest scroll.
- An area within one display is that display’s picture as it came, with its wide colours, and takes half the memory it did.
- A scrolling capture lists the windows of the system once, not for every frame.
- Holding ⇧ while you select an area shows the magnifier as Settings says, not a black square, and turning the magnifier on no longer delays the overlay.
- Freeze Screen saves what it froze. The selection was drawn on the still picture, and then the screen of that later moment was taken.
- The large preview of a capture holds its picture while it is open. An older capture was unpacked again, on the main thread, with every change of the window’s size.
- Annotate and Pin open at once on a fresh capture. They waited until its file was written.
- One drag of a slider in the annotation editor is one step of Undo, and so is a text you type. A single drag took all 50 steps, and nothing before it could be undone.
- The steps of Undo in the annotation editor keep 256 MB of earlier pictures at most. Resizing, turning and combining a large capture many times could take gigabytes.
- After a crop, a turn or a resize, objects in the annotation editor align with the lines of text where they are now.
- The text on the large color of Color Studio is black or white, whichever reads better on it.
- A capture of the whole display, of all displays or of the last area is taken sooner: the windows of the system are listed once at most, not two or three times.
- With a background preset applied to every capture, AOM doesn’t stop while the capture gets its background and shadow.
- A recording with the camera in a circle plays and exports with less work: the camera’s movie is read in order, not searched for each frame.
- Mirror: pressing Check Mic twice while macOS asks for the microphone turns it off again, and Mirror uses less of the camera and of the Mac.
- The display and the Mac stay awake while you record. When you close the lid or choose Sleep, the recording is finished and saved first; a long one could end as fragments to recover.
- A recording doesn’t miss pictures or a piece of sound while AOM is busy, and one display is recorded with far less work: its pictures go into the movie as they come, and one that didn’t change isn’t drawn again.
- A scrolling capture doesn’t hold AOM while it compares two frames and draws its preview, and a long one stays as quick as a short one.
- The buttons on a capture card light up under the pointer each time.
- Asking whether to recover an interrupted recording comes to the front like AOM’s other questions.
- A result of Capture Text that comes while the last one fades stays on screen.
- The picker for the window to pin takes one picture of each window, and a new one each second only of the window under the pointer. It took one of every window in sight each second.

**Permissions**

- macOS's camera and microphone questions name Mirror, which uses both while its window is open and records nothing. They said that AOM used them for screen recordings and dictation only.
- While macOS waits for an administrator password (Reindex Spotlight, Low Power Mode, Flush DNS, Restart Core Audio, installing from a disk image), and until the command is done, AOM’s shortcuts, gestures and windows keep working. macOS’s dialog says what AOM wants to do.
- The Permissions page draws only the time of its check every five seconds, and the rest when an access changed.

**Settings**

- A button that leads to a section of Settings, such as Shortcuts or AI, opens it there the first time too. When Settings took a moment longer to appear, it opened where you had left it.
- With Sidebar icon size set to Large in System Settings, a small window keeps the sidebar's large rows and lets it scroll. It made them small.
- The sidebar's group of the page you are on folds as well. Its button did nothing. Choosing a page of a folded group still opens the group.
- View › Icon Sidebar shows ⌘S as its key, like every other menu command. The key was part of its name.
- Launch at login follows a change made in System Settings when you come back to AOM.
- The highlight color is kept. It went back to the one from before each time AOM was opened anew.
- What's New no longer describes the page colors, quick actions and window fix of 9.0 to people who come from 8.x: 9.1 and 9.2 changed them.
- Increase Contrast: the outlines of the launcher's filters are whole on a display without Retina.
- The picture of a launcher theme has an edge: half of Follow System's was invisible.
- In a wide Settings window the rows of Shortcuts, Privacy and AI stand under their header. The header was in the middle and the rows at the left.
- “Arrange Icons”, “Panel & Menu”, what fails without a permission and the row of plain-text apps are read whole.
- With Increase Contrast the line round a switch of System Tools goes all the way round, and the switch has one shade in Dark.
- In a low Settings window the Privacy page reaches the foot of the window. A strip of 17 points stayed empty there.

**Time report**

- An app whose window title keeps changing, such as a player that shows the time played, is counted. All of its time was missing from the report. Time while the Mac slept is no longer given to the app that was in front.
- The report keeps the days it read while its window is covered or minimized; each time it threw them away and read up to 89 files again. While days are being read it says so instead of showing a sum without them.
- The time report changes from one app to the next the moment you do, and writes to disk only when something changed. It looked every five seconds all day, also with nobody there, and wrote the whole day again every minute.
- The report adds up its days in the background, once, and today's again every half minute. The page went through all of them for every look at the app in front and every letter typed into the project fields.
- A report opened while you switched apps no longer stays at “Reading”.

**Focus**

- A list of focus rounds that can't be read is kept as it is, and the Focus page says so. The next round was saved over it.

**Automations**

- Wait For looks in the background, four times a second instead of ten, and goes on the moment an app starts, ends or comes to the front. An app that hangs no longer holds AOM while it waits for a window, and doesn't count as another window.
- Choosing a menu item, showing a context menu, activating a window by its title and minimizing an app's windows ask the other app in the background and with a limit. One that hung, or answered only when its menu or dialog was closed, held AOM until then.
- While you edit an automation, its triggers are registered once, a moment after the last change. Each letter and each step of a slider had all automations sorted, copied and compared six times.
- Save Clipboard Contents and the steps that read a selection by pressing ⌘C copy the clipboard in the background, so a large picture on it, or an app that makes its data late, no longer holds AOM. A copy over 16 MB is let go once it was restored.
- Adding an action to the favorites, or removing it, shows in Browse Actions at once.
- Typing a long text or script into a step stays quick: it is saved 0.3 seconds after the last letter, and before any click, ⌘ key, test run or change of preset. A step's slider is saved when you let it go. The voice, output and input menus say "Not connected" or "Not installed" for a choice this Mac doesn't have now, where they were blank.
- After you turn a Mission Control shortcut on in System Settings, the step that needs it says so when you come back.
- An automation that repeats while a key or mouse button is held keeps its interval exactly (50 ms was 60), and ends the moment the button is let go.
- The question before a link runs an automation numbers the steps in the order they run and says how many run a script or can't be undone. Those came first in the list, which wasn't their order.

**Files**

- Convert Image keeps a portrait photo upright. It came out on its side.
- A scheduled backup that fails is tried again after one hour, then four, then once a day, and one you stop waits for its next turn. Both started over every 15 minutes, reading both folders in full. A backup to a whole disk no longer runs while the disk is unplugged.
- A backup set to run when its disk connects runs when it connects. It ran again about every hour while the disk was there.
- Every backup that is due runs, one after the other. One that kept failing kept those after it from ever running.
- A backup checks its copies on the disk. A file just copied was read back from memory, which said nothing about what was written; copies within one disk share their blocks and are not read again.
- Automatic backups of your automations are at least 20 minutes apart, and the last one of each day is kept for a week. Every pause in editing made one, so five short pauses pushed out all the older ones.
- Stop ends the reading of an archive’s list, and so does choosing another archive or closing the window. A large 7z or tar.xz was unpacked to its end all the same.
- Compare Files reads Windows line endings as one. Every line had an empty one after it, and all of those counted as differences from the same text with Mac line endings.
- **An app or script out of an archive opens.** Archives kept neither the right to run nor the links inside: every file came out as a plain document, and packing dropped both without a word. Both are kept now, in ZIP, 7z and tar.xz, and the ZIP sheet keeps the right to run. A link that leads outside the folder is still left out and named.
- Folder Rules read only the files that changed, and look at a folder again after five minutes only where a rule asks for a date. Each change, and each five minutes, had the whole folder read.
- With the helper for Open and Save dialogs on, dragging a window no longer has AOM look at the app in front some 60 times a second. Window moves are heard only while a dialog is attached.
- A file still being downloaded no longer has the Files page drawn anew again and again: the recent files are shown again only when they differ.
- Recent Downloads in the menu bar menu opens at once, however many files the folder holds, and fills in what is new a moment later.
- With Shake to Open on, selecting text or moving a window costs AOM next to nothing: a drag is followed only once it carries something.
- Changing the Drop Shelf writes its shelves away from the main thread, and several quick changes as one.
- Dragging many pictures from Safari or Photos onto the Drop Shelf puts them there in groups as they arrive, instead of going through the whole shelf and saving it for each one.
- Moving the pointer over the Drop Shelf no longer checks every file on it for each row the pointer passes. The files are looked at when the shelf opens or changes and when the pointer comes in, and a closed shelf isn't drawn.
- Choosing all files in a big folder in the two-pane browser is quick: what is chosen and whether it may go to the other side is worked out once, not again for each row in view.
- Dropping many files into the other pane, or onto a server, no longer stops AOM while it looks for names that are taken.
- Stop ends a backup while it still reads its folders or checks a big file; it waited for the end of both. The row says how many items were read so far, and the bar covers the check after the copying too.
- Stop in Compare Folders works inside a big folder that is on one side only; it waited for the end of it.
- Copying in Compare Folders, and picking what to copy, stays quick with thousands of files: the lists and counts are worked out when they change, and only the bar follows the copying.
- Compare Files keeps two photos as large as your screen shows them, not three of the camera's full size; that took some 290 MB while the window was open. They are still compared at full size.
- Folder Rules with Kind conditions ask macOS about each type of file once, not for each rule and file.
- A Folder Rules question that gains files keeps its place and your tick at “Don't ask again for this rule”, and VoiceOver reads it once.
- Folder Rules looking at a folder where nothing happened no longer redraws its page; “Working” shows for runs longer than a third of a second.
- Folder Rules checks its rules when they change, not each time it writes its line of status.
- AOM starts without reading Folder Rules' activity and list of handled files; they are read in the background when the rules are on or the page opens.
- Folder Rules' list of handled files is a tenth of its size: it kept each rule's conditions beside every file. The old list is taken over.
- A large archive stays quick while you type its password or pick files in it: its totals are counted once.
- Batch Rename works its new names out in the background, so typing stays quick with thousands of files.
- The Open and Save dialog helper asks the disk for each folder's name once and no longer follows every favorite's links for each row.
- The two-pane browser reads your saved workspaces once, when it opens.
- The Files page looks up your favorite folders in the background, so one on a sleeping disk or a lost server no longer holds it, and names an excluded app once.
- Finder's tag names and colors are read once, and again when you rename them in Finder.
- Rows of recent files find their linked items in a list made when the links change.
- Folder Rules open a PDF once for each version of it. In a folder with more than 64 PDFs every pass opened them again, and recognized scans again; what a page says is still never stored, only whether the rule matched.
- The Folder Rules activity looks for its files in the background when it changes, not on the disk for every line each time something is drawn.
- What Sync remembers of each pair of folders is a file of its own and goes with its connection. It stayed in the app's settings, which are read whole at each launch.
- Compare PDFs reads the two pages' text in the background, once for each page you turn to. It read both twice whenever anything in the window was drawn.
- The Extract from ZIP window counts its files when a search or a pick changes, not several times for each step of the progress bar.
- A server's folder is listed in Finder's order (IMG_2 before IMG_10), sorted in the background, and a long list stays quick while files are transferred.
- A Folder Rules pattern that no rule can run with, one that repeats a repeat, says so in the editor. It only never matched.
- With automatic backups turned off, opening AOM no longer makes one.
- **Sync no longer moves the same files back and forth.** WebDAV and S3 give a file the time it was uploaded, not the date it has here, so every sync took all files across again, and one both ways brought back what it had just uploaded. Files that changed on neither side since the last sync stay where they are, and a download keeps the server’s date.
- A file you edit while a sync runs goes with the next one. It passed for synced, and a conflict could then have replaced it. A sync that ends early remembers what it had done.

**Lighter**

- Searching the clipboard looks for the words first and asks whether an item is a secret only where they were found, from what it already knows. With hidden secrets on, every letter used to read and scan the whole history again.
- A clipboard history of more than 2,000 items keeps what AOM found out about each item. It was thrown away again and again, and the check that runs every minute then read and scanned old items on the main thread; that happens in the background now.
- Captures have small pictures of their own, made away from the main thread. A card used to unpack its whole PNG each time it was drawn. Full bitmaps are let go three minutes after you last looked at one, or when memory runs short; up to 192 MB of them stayed all day.
- Whether AOM is paused is answered from what it already knows. With every touch frame, key and click it asked macOS which app is in front and which keys are held, even with no rule that needs either.
- An app you muted, or turned down and that is silent for a minute, no longer keeps the speakers running with silence and the Mac awake. Its next sound is heard from the start, at the level you set.
- What macOS needs for an app that plays through AOM is made and taken apart off the main thread, so a window of AOM's doesn't stop for a tenth of a second when such an app begins to play.
- A step of the volume, balance, Overdrive or EQ changes the sound and nothing else. On an output without a volume of its own each step read every audio process on the main thread, and an app's slider had them read again and again while you dragged.
- With an app muted or turned down, AOM read the list of every audio process each six seconds while nothing played. It does so every twenty now, as without such an app.
- Mission Control is looked for away from the main thread, and AOM remembers that macOS announces it on your Mac. A timer woke the main thread for it twice a second all day.
- AOM looks for a password field that holds the keyboard only when a shortcut of yours could stand in there, and not while the screen is off or locked. It looked twice a second all day.
- Whose a shortcut is gets decided beside the keyboard, not on AOM's main thread. A chord nothing is bound to goes to its app at once, one of AOM's works however busy AOM is, and no key is handled by both: one main was slow over could reach the app and run in AOM as well. A capture or clipboard shortcut on a function key works now; macOS's hidden fn kept it from matching.
- The panel's Volume tile hears of the volume when it changes. It read every audio device every two seconds, and once more each time the page was drawn.
- The hue and contrast sliders in Settings › Appearance move their two previews as you drag, and AOM's windows once, when you let go. Each step used to save the theme and redraw every window.
- The island never asks where the pointer is. macOS says when the pointer comes to it; while only a coding agent is at work it isn't followed at all, and a click opens the island.
- A preview you detached from the clipboard and closed lets go of its picture and its web page.
- A clipboard picture that comes back into view is shown from memory. Its file was read, decrypted and checked first each time, and a list’s 32 point marks kept 600 pixel pictures.
- A timed pause of the clipboard ends at its time, also when the Mac slept in between, and no longer redraws the panel, the shelf and the Clipboard page every second until then.
- A copied picture without any text is looked through once for the clipboard’s search, not four or five times.
- A clipboard search by meaning compares faster, and lets go of its language models and up to 12 MB of numbers five minutes later. They stayed until AOM quit.
- A Smart Rule refuses a pattern that could take forever, such as (a+)+$, and says why. Rules run on every copy, and one like it could freeze AOM.
- Paste runbooks that couldn’t be opened, with a locked keychain for instance, are no longer replaced by the next one you save.
- Text Actions, dictation and Paste String no longer stop AOM while a large picture on the clipboard is copied aside: past 16 MB the text is typed instead.
- With Text Actions on, moving a window or a scroll bar no longer sends ⌘C to ChatGPT or, with “Use Copy”, to any app.
- AOM starts without waiting for up to 128 kept menu bar icons, and the lane behind them no longer changes its shade from launch to launch.
- On a Mac that hides its menu bar, AOM no longer checks every three seconds whether its own hide arrow is still there.
- While hidden menu bar icons are shown, AOM reads the list of all windows when it is time to hide them again, not twice a second. A pointer move that isn’t on the menu bar costs it next to nothing.
- A rule that switches menu bar presets watches only what it is about, and one for a time of day waits for that time instead of looking every minute.
- Choosing a menu item from the shortcut sheet no longer holds AOM while a slow app answers.
- Opening the launcher reads nothing until you type or press ↓: the front app’s menus, your bookmarks and three Spotlight searches ran with every opening, and the whole list of rows was made for a launcher that shows only its search line.
- Searching files in one folder (in:) no longer lists that whole folder with every letter, and the last results stay until the new ones are there.
- Kill Process, Quit App and Uninstall App show and filter their lists sooner: an icon is fetched when its row is drawn.
- A question to DeepSeek Harness starts sooner: its app’s signature is checked in full once an hour, or when the app changed, not each time.
- A long question or an attachment to Claude Code no longer stops AOM until the CLI has started and reads it.
- Typing in the launcher no longer asks the disk for each folder favorite and each copied file: a network drive that was away stopped every letter.
- Switching between 한 and English, dictating and a snippet with fields no longer wait on the main thread for where the text cursor is, and an app that hangs can’t hold AOM with it.
- Scrolling with no trackpad automation set looks for none: every frame was measured for pinches, turns and swipes that nothing would have used.
- Reversed and smooth scrolling keep going while AOM itself is busy. Every scroll of every app waited for its main thread.
- Tiling by shortcut, menu or Drag to Snap lands at once, and a saved layout, a scene or Undo places its windows together. Each window took 0.4 seconds, one after the other, and a shortcut pressed meanwhile did nothing.
- An app that hangs no longer holds AOM for seconds when you place one of its windows or drag it with Drag to Snap on.
- External monitors are asked what they can do when one is connected or after a wake, once. Moving the Dock was enough to ask all of them again, and a brightness step on its way was lost.
- A scene opens its apps together and waits eight seconds at most for all of their windows, not for each; the apps it closes are asked together too.
- Comparing two large files, and adding one to an archive, takes a megabyte of memory and not the size of the files.
- Copy Missing in Compare Folders no longer stops AOM at the end when thousands of items were copied.
- Copying many files in the two-pane browser reads the folder again twice a second, not after every file.
- Convert Image converts in the background. A large photo stopped AOM until it was done.
- Folder Rules read a folder again only when something in it changed. A build or a sync in one of its subfolders set it off every few seconds, also when no rule looks into subfolders.
- While a download isn’t finished, Folder Rules look at its folder again, not at all of them, and a cloud file that doesn’t come is asked for less and less often, down to every five minutes.
- The preview of a folder rule opens only the PDFs the rule can still match, and stops when the rule is edited. Each pause in typing had every PDF of the folder read, scans included, one preview after the other.
- With Meeting Alerts on, Today, the island and the menu bar follow the next event when it changes or is a minute nearer. All of them were worked out again every 15 seconds, all day, also behind another page or with no window open.
- Checksums, the duplicate search and unpacking a ZIP take a megabyte of memory, not the size of the file.
- The duplicate search compares the first and last 64 KB of files that share their size before it reads any to its end, and stops when you close the sheet or choose another scan.
- SFTP uses one connection for a folder or a sync. It signed in again for every folder and every file.
- Comparing a folder with one on a server takes far fewer steps: S3 is asked for the whole tree at once, a thousand files at a time, and WebDAV for five folders at a time. Each folder was waited for before the next.
- Comparing and syncing a folder with a server no longer makes AOM stutter: the files are looked at, moved into place and compared in the background.
- A ZIP with many files opens without stopping its window while the list is sorted.
- A charge limit that macOS doesn’t take back after a Top Up is asked for again after 1, 5, 15 and 30 minutes, and then AOM says so. It asked without a pause, for as long as macOS refused.
- Network Info reads the traffic with a twentieth of the work, and stops while its window can’t be seen. It asked nettop for the names of addresses it doesn’t show; where those are slow to come, the list said that nettop didn’t answer.
- Recap’s Ready to Turn On list is worked out again when Recap is on screen, and once for a slider. Every step of any slider did it, on every page, once Recap had been opened.
- Folder Sizes keeps far less in memory: what is too small to see in the map is summed as it is read, each item holds its name and not a whole address, and closing the sheet lets go of the map.
- An automation that presses a button in another app no longer stops AOM until the dialog that button opens is closed.
- An automation with a condition on the window’s title waits a fifth of a second at most for an app that hangs, not several seconds for each step.
- AOM starts sooner: it waited for its trackpad database to be written anew at every launch, with what was in it already. The database is written when an automation changed.
- The rings of a Focus round, a timer and a sign-in code are drawn once a second. Each second’s step, too small to see, was animated.
- The Touch Visualizer reads the trackpad only while it can be seen and AOM is in front. With the main window closed every movement of the pointer was still read for it.
- With a remapped key, changing any setting no longer starts the key mapping tool twice. It runs at launch, when the keys change and after a wake.
- AOM no longer reads the icon of every running app at launch and whenever another one opens. The mixer reads one when its row is drawn.
- With no app muted or turned down, AOM looks at the audio processes once a minute and at the names of all running apps every ten. It did so every 20 and 40 seconds, and its timer went on with App Mixing off. What starts to play is still heard of at once.
- The list of apps with sound is made while the Audio page or the Floating Mixer is on screen. It was made anew with each change of any app’s sound, whatever AOM showed. The Floating Mixer’s meters rest while other windows cover it.
- The Audio page and the Floating Mixer hear of the volume, the microphone’s level and a new device when they change. Each read every device every two seconds, on the main thread.
- System Tools reads its states again for a change that they show. Each step of the volume had them all read, for a sound tile that left long ago.
- System Tools asks macOS for its states in the background, and reads each preference file once for all of them. It waited on the main thread for one file after another, about 14 times, every 15 seconds and three times after each tool.
- The panel, Today and Free Up Space share one reading of the Mac’s status and are drawn again when a figure they show changes. Each read the Mac for itself and was laid out anew every two seconds, for a second more of uptime.
- A step of the volume and a mute ask the speaker off the main thread. It took some 30 questions for each step, and AOM waited while a HomePod or a Bluetooth headset answered.
- Playing on a HomePod does less with each hundredth of a second of sound: some 20 counts that nothing had read since the diagnostics file went, and a record of the last 256 wake-ups for each output.
- Without Direct Stream, what sends sound to a HomePod stops when no app of the mixer uses it. It kept its clock of a hundredth of a second going for as long as any app ran.
- The Headphone EQ card follows its curves and the output. Every setting saved anywhere in AOM had it read both again.
- A capture without a background is drawn straight in the annotation editor, not through a second picture of its size, and Undo keeps what was worked out from a crop that didn’t change.
- The annotation editor keeps up with its sliders, with typing and with the arrow keys on a large capture: only what they change is drawn until they rest. Each step drew the whole document at full size, its shadow included.
- A picture file you open, drop or pin is read and unpacked in the background, and a large capture starts to drag out of the editor at once: its PNG is made when an app takes it.
- Closing the last annotation editor lets go of its captures, layers, wallpapers and blurs. They stayed in memory until AOM quit.
- A wallpaper behind a large capture is unpacked once in the annotation editor, not with each drawing.
- The annotation editor reads its saved backgrounds, your colors and the list of fonts once, not with every drawing.
- A new capture writes the history’s index once and draws the pages that show it once, not twice and five times.
- Dictation starts and stops without holding AOM while a Bluetooth microphone wakes up or lets go.
- A long dictation stays as quick as a short one: its capsule measures the words it shows, not all that was said, 10 to 30 times a second.
- With dictation on fn, AOM hears of other keys only while you dictate and for 0.4 seconds after an fn. Every key pressed in any app woke it.
- An app that plays through AOM costs less with each sample: where it goes is worked out once for a buffer, not for every one of 48,000 frames a second.
- The batteries of Bluetooth devices are read every ten minutes while one is connected, and a device that connects during a reading gets its own.
- A long recording writes what is new of the pointer, clicks and keys every two seconds, not everything since its start, and follows the pointer only when it draws one afterwards.
- Dragging Start or End in the recording editor saves the project when you let go, not with every step, and a smoothed pointer is worked out once, not with every drawing.
- Pinned screenshots that are locked look for the pointer less often the further away it is, one timer for all of them, and pins hear of no keys unless one is locked. Each locked pin looked ten times a second all day.
- While you record, the Capture page draws its clock each second and not the whole gallery, and a capture you looked at large is let go when you leave the page.
- Coming back to AOM no longer waits for how much disk space there is for recordings.
- Dragging a capture at 100 % moves the picture and nothing else on the Capture page.
- The menu of a capture card opens without reading the apps for Open With and their icons; they are read when you open that submenu.
- Editing a paste recipe tries it on the sample when you pause, not with every letter, and a clip’s menu doesn’t check the patterns of all your recipes each time.
- Saving a recording under another name copies it in the background.
- The clipboard is looked at every three seconds while nobody uses the Mac or its screen is off or locked, not twice a second. A copy with ⌘C is still read at once.
- A clipboard setting is saved by itself; the whole encrypted history was written again with each one. Excluded Apps are kept when you leave the field, and Return begins a new line in it.
- Copying a text draws the clipboard’s views once, not three times.
- Tagging, untagging and undoing it for many clips draws the clipboard once, not once for each clip.
- Reading the text of a copied picture for the clipboard’s search leaves the fast cores to what you are doing, and doesn’t work out where every word is.
- Reading the text of a copied picture file unpacks it in the background.
- Dragging the shelf’s edge saves its height once, when you let go.
- Removing a clip’s background and copying a part of a picture read, cut and pack it in the background.
- Saving the clipboard history after a copy asks the disk less: files it knows are there aren’t looked up again, and leftovers are looked for when something left. A large copy is no longer hashed a second time on the main thread.
- A card with a long text counts its characters without having its whole preview made, and the preview of a picture no longer reads the picture’s file with every drawing.
- The pictures of link cards take 20 MB at most, and go when memory runs short.
- A new copy draws its own card in the open shelf. All cards on screen, their menus included, were drawn again with every copy, paste and recognized picture.
- The window of a finished paste stack is let go.
- Reading text from a picture in several scripts compares the readings once instead of twice.
- The window that shows captured text is made when a text capture starts, not after every launch.
- A key in the shelf doesn’t go through the whole history to find the one item that is selected.
- While a paste stack is open, only ⌘V waits for AOM. Every key typed in any app did.
- Opening the Bar at the top center and the Scratchpad at the right edge follow the pointer with one watch that compares it with places measured beforehand. Each asked macOS about displays, and one about the lock screen, with every movement.
- The island counts seconds only while a clock on it runs. A paused timer or recording, or a Focus round waiting to be started, had everything read again each second.
- macOS tells AOM when a trackpad is connected or taken away. AOM asked every two seconds, all day.
- A pinned window is looked at when its app says that it moved, and otherwise once a second. That was almost seven times a second for as long as anything was pinned, and the window being worked in was asked about on the main thread.
- The main window, its sidebar and toolbar are no longer built again for every letter typed into an automation.
- A big picture copied from another app is read off the main thread before Image Optimizer shrinks it, and its original is deleted after 7 days even when nothing else is copied.
- On the Clipboard page a new copy, a pin or an edit draws only the cards that change.
- The Clipboard page's reader cuts and colors a long clip once, not at every pass.
- Writing in a long clip's editor stays quick: the text is copied when you save and counted once you pause.
- Dragging a picture out of the Clipboard page starts at once; the picture is read when the other app takes it.
- The menu bar panel is no longer built again for a battery reading or a copy, and its quick commands are made only on Tools.
- Typing in the menu bar panel no longer works out the day again at every letter.
- The Mac's readings are taken for the panel's Tools page only while the Memory tile is on it, and draw that tile alone.
- With CPU, memory or network pinned beside AOM's icon, only that figure is worked out every 2 seconds.
- The 2FA Codes window draws only the codes and rings each second, and asks the keychain once for a secret it can't read.
- A long Scratchpad note stays quick to type in; it is saved off the main thread.
- A snippet's form makes its preview once a letter, and reads the clipboard again only after a new copy.
- Convert Media draws a file's progress a hundred times at most, not for every piece of sound it reads.
- Smart Rules and paste recipes keep their patterns ready, and count a copy only as far as a rule asks.
- The Type Text editor asks the Keychain about its item when the item changes, not each time it is drawn.
- A right-click on AOM's menu bar icon no longer reads every display's modes: the Displays menu is filled when it opens, with one reading for each display.
- A gesture on the menu bar or the Dock that needs every window (minimize all, restore all, move a display's windows) asks all apps at the same time, with one request for each window; one slow app no longer makes the others wait.
- The launcher and Ask AI keep each AI provider's list of models in memory. They read it again for every letter typed and every word of an answer, and looked for each provider's app as well.
- An answer from Apple's on-device model is drawn about 30 times a second at most, as the others are; it was drawn for each word, all of it each time.
- When an AI model looks for a file by name, AOM reads Spotlight's list once through; it moved the rest of the list for every line.
- AI Chat's window draws only the part that changed: typing leaves the conversation and the list of chats alone, and an answer leaves the list and what you type alone.
- A menu bar script's menu is made when you open it, not at every run, and a script that prints all the time changes its words four times a second at most (20 before).
- A menu bar script's file is read once for a run, not three times, and scripts on a timer rest while the screen is locked or off; one that came due meanwhile runs as soon as you are back.
- A pinned processor or memory reading rests while the screen is locked or off, and is read at once when you are back.
- The weather is asked for when the last reading gets old (30 minutes), not looked at every five minutes, and not while the screen is locked or off.
- Today and the panel read the hours of a forecast once, not at every redraw.
- The menu bar panel and your own menu make only the commands they show; each redraw of the panel read the clipboard's state, the scenes and every named icon again.
- Moving the pointer over the icons in Menu Bar Layout draws the plate under it, not the whole page.
- A folder named in a question to the AI (@~/Projects) is looked up once in two seconds, not at every letter and redraw.
- An answer of the AI no longer gets slower the longer it is: only its last paragraph is read and drawn again as words arrive, about 14 times a second, and the earlier questions and answers are left alone.
- Holding ⌘ to see an app's shortcuts: AOM hears keys, clicks and scrolling only while ⌘ is down. With the option on it woke at every key and scroll in every app, all day.
- The launcher reads the installed apps again only when an Applications folder changed, not at the first opening of each minute.
- Opening the launcher no longer reads each Chrome-family browser's profile list again when it hasn't changed.
- Searching menus and bookmarks in the launcher makes no new text per item at each letter.
- Typing in the launcher no longer asks the disk about every script and running app at each letter, and opening it reads the script folder in the background.
- Searching inside a big folder in the launcher makes rows for the 200 best names only, and says how many more match.
- A long answer from Claude Code no longer leaves a timer behind for each piece of it.
- Ask AI: an earlier answer keeps the mark of the AI that wrote it when another model is chosen.
- Claude Code no longer waits in memory for ten minutes after the launcher and AI Chat have closed: it ends within a minute and a half, and the next question goes on in the same conversation.
- Someone added to Contacts is found in the launcher right away, not after AOM starts again; the list isn't kept in memory once the launcher is gone, and typing no longer lowercases every name.
- Kill Process: the rows stay where they are until a process really grows, shrinks, starts or ends.
- The launcher works out a sum, a quicklink, a city's time and the list of running apps once per letter, not two or three times.
- Typing in the launcher is lighter: the 400 commands, pages and automations are made once per opening, not once per letter.
- Typing on the launcher’s Snippets screen no longer reads every snippet’s placeholders three times and the whole clipboard once per letter.
- With a drawing gesture set up, AOM hears clicks only, and drags from a click with ⌃⌥ held to its end. It woke at every move of every drag in every app.
- Click Hints comes up in one step: up to a thousand hints were put on the screen one by one, and every name was prepared for a search that had not begun.
- Batch Rename stays quick with thousands of files: the folder is read once, in the background, not for every file at every letter.
- The window switcher's pictures are let go five minutes after it closes; up to 24 MB stayed for as long as AOM ran.
- The record of gestures and runs is written every 30 seconds while there is input, not every second, and never for a two-finger tap that only opens a menu.
- The check mark of a chosen launcher row goes by the row, not by the word at its end.
- The launcher makes a row's right-click menu when it opens, not for every row at every letter.
- The launcher's symbol search keeps what each symbol is found by, and reads the recent ones once.
- The launcher's clipboard screen makes each clip's row once while you type; up to 300 were made again for each letter.
- Input sources by app: the rules are read once, and what an app typed in last is stored when it changes, not at every change of app.
- Electron apps such as VS Code go back to normal three minutes after Click Hints was used in them; their accessibility tree stayed on until they quit.
- A trackpad frame with two or more fingers makes no sets or tables of its own any more.
- The app lists of Click Hints look each app up once, not four times per draw.
- The input source rows list the running apps when Add App opens, not at every draw.
- A gesture's preview redraws for its gesture and the highlight color only, not for every change in AOM.
- Trackpad frames no longer pile up while AOM is busy: those that wait are taken in one go, and the ones in between are left out.
- An automation that waits for text on the screen compares a small picture first. It captured the whole screen at full size every few seconds, also while nobody was at the Mac.
- Hot corners and screen edges take less work while the pointer moves: the displays are read when they change, and a rest in a corner is planned once.
- Automations with a time wait for the next one. AOM looked at the clock every 20 seconds, 4,320 times a day for one at 09:00.
- The automation screen filters its list and opens up the steps once for each drawing. It did so again for every step, and for every width while you dragged the window's edge.
- A typed key costs less when you use text expansion or key sequences: AOM knows which kinds there are, and asks once which app is in front.
- Linear mouse motion hears a mouse being plugged in or out. AOM looked at every input device, and saved what it found twice, each time it came to the front.
- Finding a menu item by its name, for tab gestures and Emoji & Symbols, prepares the names in all languages once a menu instead of once an item.
- Alert When an App Connects Somewhere New looks every 30 seconds instead of every 10 and draws nothing while its window is closed.
- Idle app rules rest while nothing can change: an app that stays open to ask about saving, or a pause, had every listed app looked at once or twice a minute. The end of a pause counts at once now, not after up to five minutes.
- The Focus page reads the listed apps, their sound, memory and the memory pressure together every 10 seconds; three loops of its own did, one of them every 5.
- Recap counts the week when something was added or a minute passed, and draws an hour of its heat map only when that hour changed. It went through every run, capture and copy whenever the page was drawn.
- An app put in the Trash that left nothing behind isn't read through any more to check its signature.
- The Bluetooth Batteries window asks for the microphones when one comes or goes, not each time it is drawn, and a microphone that is kept but unplugged reads "Not connected" instead of nothing.
- Keep Awake looks at the battery and the displays only while its display rule is on or a session can end by the battery; it did at every change of the battery.
- The hardware helper writes its safety journal when it takes a fan or gives it back, not again every five seconds while Quiet rests.
- The battery's percentage in the menu bar reads the battery only. It read every temperature sensor and fan too, asked macOS for the charge limit each time, and copied the whole of the battery's record twice.
- Temperature and fan alerts read the sensors every 8 seconds only near the alert's temperature or while a fan is set by hand, and every 30 seconds otherwise. A sensor in the menu bar rests while nobody is at the screen, and the graphs of a hidden page aren't drawn.
- Network Info opens at once: the address, Wi-Fi and DNS servers are read together in the background, where the window waited for them and asked for the Wi-Fi details again with every line.
- Measuring a large folder in Free Up Space no longer holds every file of it in memory, and the search for large files compares names before paths.
- The storage map adds up files too small to show without making an entry for each, and reads each name once.
- The storage rings are worked out once for a folder, not again for each segment the pointer crosses, and By Age colors files by the date the scan read instead of asking the disk while drawing.
- The VPN window hears from macOS when a connection changes. It ran a command every 2 seconds while it was open, asked Tailscale every 4, and looked for the Tailscale and OpenVPN apps with every drawing.
- While Homebrew runs, only its output is drawn as it comes, not the lists of packages with it, and the list of installed packages is read from brew's answer in the background.
- The display of pressed keys looks for a password field four times a second instead of eight.
- The list of local snapshots waits for its command's end instead of looking every 50 ms.
- The Focus page writes its memory sizes with one formatter instead of making one for each.
- Hotspot Saver looks its apps up when the list changes, not three times a row with each drawing.
- The processor's chart goes through its readings once for each new one, without sorting them again.
- Hotspot Saver counts from the start when the connection moves to another interface, where it could add the other's whole count, and saves its numbers only when they change.
- Memory Watch hears of memory pressure from macOS at once, and looks at swap every 2 minutes; it asked for both every 30 seconds.
- A cleanup list goes through its items once. Every row went through all of them to say its place, and every check to add up the size.
- The Focus plan is decoded once for what is saved, not with every drawing of the page around it.
- During a focus round only the clock and its ring are drawn each second, not the buttons, the rounds and the week's chart beside them.
- The permission checks, the menu bar guide and the panel's running clocks rest while their window can't be seen.
- Recap's gesture page keeps what it counted with More Numbers open and for All Time too, and no longer follows every change to your automations.
- The main window looks for new scroll views after a click or a key, not every second while the pointer moves over it.
- The steps of an automation are checked once for each run, and a window title pattern is compiled once, not twice for every run and every repeat while a key is held.
- An automation row that no page showed any more is gone.
- Browse Actions and the notice above the list of automations are drawn again when something they show changed, not for every change in the automations.
- The bar shown while you record steps counts them as they come. It made all steps of the recording anew for every key and click.
- An automation that runs finds itself at once among hundreds, where it looked through the list from the start three times.
- Groups of automations with conditions hear from macOS when power or displays change, instead of looking each second of typing, and the list of open windows is read only while a group asks for one.
- Fading touch trails take one trip to the main thread for each step instead of two.
- An AI tool that asks for the apps with sound gets the list from one reading, not one for each app.
- The helper for fans and Discharge ends five minutes after it was last needed, and starts again with the next request. It ran for good and looked for an update of itself every minute.
- A step that stores its result in variables saves them once, and not at all when they are what they were.
- Saving the automations checks what it writes once and reads the settings for a backup once. Each was done twice.
- With Text Actions on, a click on a button, a scroll bar or a toolbar asks the app two short questions instead of some twenty, and nothing at its end. A click no longer waits for looks at earlier ones in an app that is slow to answer, so the bar appears sooner there.
- Text Actions reads its settings again only when they changed, asks for the drag clipboard only after a drag and looks up the names of the apps left out once.
- A long selection is measured only as far as each action's limit, and JSON is tidied in the background.
- With a module turned off, the launcher tells which rows belong to it at a glance instead of making six names for each of a thousand rows.
- The QR code window makes its code once, in the background, and not again each time it is redrawn.
- The lines between a card's rows no longer have the card laid out twice.
- The rows of an activity list share one clock.
- Dragging the line between a list and its details saves the width when the drag rests, not at every point of it.
- A change of context, such as going to a developer tool, redraws only the sidebar's context button. It redrew the whole sidebar.
- Today, the sidebar's badge and the Automation page look at AOM's permissions together, every five seconds while one of them can be seen. Each did it on a clock of its own.
- Today is told of pauses, the microphone, modules and a clipboard manager's shortcut instead of asking every four seconds, and rests while another page is open. Every letter typed into an automation used to draw it again, also behind other pages.
- Resizing the main window draws Today and the sidebar again only when their arrangement changes, not for every point.
- Dragging a slider in Settings tells the rest of AOM once, when the slider rests, instead of at every step, and no longer draws the whole window again. The window also makes its rows once as it opens, not twice.
- Small views (the diagnostics drawer, Recap's lists of automations, the highlight color, theme and appearance rows, the notices of Text Actions, a folder rule's automation, the activation groups) are drawn again only when what they show changes, not for every change in AOM.
- The activation groups editor and Pause AOM's menu look up an app's name once, and the editor lists the open apps again only when one starts or quits.
- The clock of a floating menu wakes once a minute, as it shows minutes; it woke every second.
- AOM's menu bar icon is drawn again only when it looks different; every copy and each change of a reading beside it used to draw it.
- A tool's color and symbol are made once instead of each time a row shows them, so rows that show the same are left alone.
- Turning the volume with a scroll, a MIDI knob or Force Touch asks for the output device once instead of five times for every step.
- A row of an inspector measures its label once instead of up to three times for each pass of the layout.
- A MIDI device's clock and signs of life no longer wake AOM's main thread, and its name is read when it is connected instead of for every message.
- A gamepad's stick has only its own four directions looked at when it moves, not all 24 controls, and what an HID device is gets read once.

## [9.1.0] - 2026-12-22 — A quieter look, Today as two lists, honest states, and far less work while idle

**The look**

- Quieter all over. Corners come in four sizes instead of ten; fields, pop-ups and segmented controls are macOS's own; only the main button, chips and a page's search are capsules. The gradients, glows, sparkles and coloured page light of 9.0 are gone, and nothing lifts under the pointer.
- A tool's coloured tile is flat and appears only where tools are told apart: the sidebar, Settings and the launcher. Page titles are large plain text beside a grey symbol.
- With Increase Contrast every card has a line around it, quiet text and every state reads at 4.5:1 or more, and Today's sky becomes a plain card.
- The smallest window uses macOS's small sidebar rows, so all thirteen pages fit over the footer. The last seven days on the Focus page are no longer a card inside a card.

**Today, panel and launcher**

- Today is one band and two lists. The band has the greeting, the weather and the time. Now and Next has a line for each thing: what is running, with its Stop, then the next three with how far off they are. Waiting for You has what stops AOM, a coding agent or a break that waits, and what to fix.
- The Day follows, every hour's weather under what is planned. Quick Actions, Focus, This Mac, Recent, Suggestions and Ready to Turn On are cards you turn on in Customize Today. If you had them on Today before, turn them on again there; the order of your quick actions is kept.
- Menu bar panel: tiles are one solid colour and always say their state or value in words, names take two lines, and the slider knobs are always there. Edit Controls has a Volume tile, with Mute beside the slider.
- Launcher: a coloured tile is a page of AOM's. Apps, files and captures show their own picture, and clips, actions and answers a plain symbol. What is already chosen ends with a checkmark and the word Current, Added or In Use.

**States as they are**

- Charge limit and display brightness show what you asked for beside what is in force while the two differ, and say when macOS refused.
- Record says what it is missing (microphone, camera, macOS version, disk space) beside its button, before you draw an area, and the button opens the way to settle it.
- Esc in a capture, the window picker, the clipboard's text editor or the ruler gives the keys back to the app you were in.
- Recognising text in a picture that has none no longer replaces what you copied last, and says that nothing was copied.
- A paused recording says "REC paused" in the menu bar. A link that asks to run an automation lists its steps under the question, the ones that can't be undone first. VoiceOver reads these marks as words.

**Lighter**

- Launch: checking the clipboard history for old secrets took a core for about half a minute on a history of 280 items. A text is read once by its bytes, and most need no further search. The text model loads when a capture starts, not at launch.
- Typing in other apps no longer passes through AOM's main thread, so a busy AOM can't delay it. Only a key that can be AOM's (a shortcut, a function key, Esc, the last letter of an abbreviation) waits for an answer, 0.6 seconds at most.
- Moving the pointer with one finger on the trackpad costs AOM nothing unless a one-finger gesture is set, and AOM listens to scrolling, zooming and drags only for triggers that need them. After a title-bar snap it hears a drag only when the press was on a snapped window's title bar or a shared edge.
- Text Actions asks the app in front about each element of a click once instead of three times.
- The annotation editor draws the picture when it changes, not with every movement of the pointer. While you drag something, only that and what lies over it are drawn. An equalizer slider sets the filters once for each decibel.
- A page that can't be seen (its window closed, minimised or covered) draws nothing, a hidden launcher does no work, and the menu bar's words change with what they show instead of every 20 seconds.

**Notes**

- Seven steps, each with the sources it rests on, are listed in docs/AOM-9.0-UI-References.md, and DESIGN.md has the rules. scripts/test_quiet_native.py keeps gradients, glows, sparkles, odd corners and typed marks from coming back.
- Checked with the test suite and with pictures of every page in Light and Dark, and of the main window with Increase Contrast and with Reduce Transparency. (Corrected in 9.2: the preview passed those two settings to the main window only, so the menu bar panel, the launcher and the tool windows were pictured with them after this release.) The keyboard tap was tested on a running macOS 27 with AOM's main thread busy: letters came out at once, and a shortcut waited 0.6 seconds and then went on. The trackpad stream and the capture overlay were not tried by hand before this release.

## [9.0.0] - 2026-12-22 — A new look, Today, Recap, one island, a panel like Control Center, and six small utilities

**The look**

- AOM now looks like one of the Mac's own apps: soft white cards with large round corners, the system's glass sidebar, and every tool with its own coloured icon, the same one in the sidebar, the launcher, the panel, Settings and on its page. Each page is lit from the top by its tool's colour. Settings › Appearance sets the base hue, the highlight colour and the contrast, with Light and Dark previews side by side.
- Nothing is square any more: buttons, fields, pop-ups, segments, chips and search boxes are capsules, a selected row is a soft round plate in the page's colour, and lists, details and inspectors are cards of their own instead of columns cut by lines. A menu ends in a small arrow, and the rarer commands of a row are three grey dots.
- Translucent window shows the desktop again on macOS 26 and later. Since 8.16 it only laid a grey material over a solid page. Window glass (Subtle, Balanced, Clear) sets how much comes through.
- A tool's page opens with its icon, its name, its state and one sentence, with its main buttons and switch beside them. Titles and figures are SF Rounded; figures roll when they change; amounts are rings.
- Sidebar: five groups (Now, Make, Arrange, Run, Machine) that fold, a Search field across the top, and one row at the bottom with the AOM is on switch, the context, More and Settings. ⌘S folds it to icons. ⌘1 to ⌘9 and the View menu follow the new order.
- Settings has System Settings' layout: a sidebar with each tool under Modules, a page per tool that opens on its icon, name and switch, and search results grouped by path. Permissions is now Privacy and Data is Advanced.

**Pages**

- Today replaces Workspace. It opens on the sky outside: the hour, the real sunrise and sunset, and cloud decide its colours. On it are the greeting, the weather with today's range and the one thing worth knowing ("Rain at 14:00"), what comes next, and the day from 06 to 24 with every hour's weather under what is planned. Click the weather for the week. It uses the city of the menu bar weather, or asks you to add one; nothing is requested before you do.
- Under it: what needs you, your pinned automations and quick actions as tiles, Up Next, a Focus clock and This Mac side by side, and the last captures and copies. Customize Today hides cards and orders the actions. All Tools shows every page and fourteen utilities as cards.
- Capture opens on six large tiles, one for each way to capture, with its keys. Clipboard has Save History and Open Shelf in its header, and an item reads as a page beside the list. An automation's Run button and switch are beside its name.
- Recap replaces Activity: a poster of your week (one sentence, automation runs, Focus minutes, captures and copies, each against your own last week in words) with Save as Image, which leaves out app names and window titles; then the week hour by hour as dots, where choosing one narrows the log to that hour. In your first week it says so and compares nothing.
- Focus is one large ring, lengths to pick with one click, Start Focus, and the last seven days as bars. Files opens on the shelf, then Compare, Archives, Convert Media and Remote and Sync as tiles, then what is recent beside your favorite folders. System Tools opens on Mac Health: a score, a word for it, and only the things that cost points, each with the button that settles it.
- Window Tiling's map shows your displays as they look, with the zones as windows on their desktops. The Audio page's signal path is a line of icons that light up while a stage is applied. An automation's steps take the colour of what they touch, as in Shortcuts.

**Launcher, panel and island**

- Launcher: a larger search line with scopes (All ⌘0, Tools ⌘1, Clips ⌘2, Captures ⌘3, Files ⌘4, Actions ⌘5, and Apps), Quick Keys (⌘K › Set Quick Key… puts a command first when you type its key), and a compact form that is only the search line until you type or press ↓. Running a row by number moves from ⌘1–⌘9 to ⌃1–⌃9; if macOS's "Switch to Desktop" shortcuts use those, they win.
- Menu bar panel, rebuilt like Control Center: Now (a quick-entry field, the weather and the next hours, the next three things, the day, four ways to start), System (Mac Health and four rings) and Tools (tiles in three sizes that you resize, reorder, remove and add). System and Tools can have menu bar icons of their own. The 8.x panel's own search is gone: the field on Now hands what you type to the launcher.
- One island: the Live Strip and the volume, brightness, snap and capture HUDs are one black island growing from the notch, or a capsule on a display without one. It shows the most urgent thing, a second one beside it, a value you just changed for 1.6 s, and opens on hover. It stays out of screenshots. Settings › Menu Bar › Separate HUD windows brings the old ones back.
- Contexts: Class, Build and Everyday, guessed from your calendar and the front app, or chosen by you.

**New**

- Timers: type "timer 10", "timer 25m tea" or "타이머 10분" in the launcher or the panel. They show on the island and the Focus page, can be paused or given a minute more, and survive quitting AOM.
- Mirror: your camera and a microphone level in a small window before a meeting. The microphone is used only when you ask, and nothing is recorded.
- Cleaning Mode: blacks out the screens and locks the keys for a minute so you can wipe them; hold Esc for two seconds to end it early.
- Color Studio: pick a colour from the screen, copy it as HEX, RGB, HSL, OKLCH, SwiftUI or NSColor, and check its contrast against black and white.
- QR codes and passwords: type "qr" and some text, or "password 20". A password goes to the clipboard marked as concealed, so it is not kept in clipboard history.
- Show Cheat Sheet now lists the front app's own menu shortcuts beside AOM's, searchable; a click runs one.

**Easier to read**

- Every caption, time, count and hint now has at least 4.5:1 contrast with what is behind it; about 200 of them were in greys the system keeps for symbols. More with Increase Contrast. No text is set thinner than regular.
- On Today's sky, white text keeps 4.5:1 at every hour, in clear and cloudy weather: the middle of the card is a little deeper, and hours and events that have passed are struck through instead of going faint. With Increase Contrast the card is one plain color. The menu bar panel's weather does the same.
- Guide texts show the menu bar's hide arrow as the symbol you will click, whichever icon you chose for it, and call it by one name.

**Fixed**

- AOM's main window no longer jumps up when you capture, open or close the launcher, or close a Quick Access card. Closed with ⌘W it stays closed until you open it from the menu bar or the Dock. A capture now starts without making AOM the front app, so the app you were in stays there. (If the crosshair or the keys ever don't reach the capture overlay, `defaults write com.kyw.allofmacos AOMCaptureActivatesApp -bool true` brings the old way back.)
- With two displays, the crosshair and the resize cursors show on the display the pointer is on.

**Better**

- 2FA Codes: click anywhere on an account to copy its code; each has its own colour and a ring for the time left. Convert Media: files as rows with a picture and their size, formats to pick with one click, what each copy saved, and a drop anywhere in the window.
- Capture cards are 220 wide, three to a stack at the bottom left. The clipboard strip's cards are square, 180 by default, and drag between 140 and 240.
- The compact launcher no longer runs a row you can't see when you press Return.

**Lighter**

- About 5,300 lines are gone: the old Workspace hub and its caches, the panel's previous layout, the Live Strip's drawing, three older icon styles and code nothing reached. A new automation run or copy no longer makes the home page read the gesture log or count your week again.
- Mission Control is looked for twice a second only while someone is using the Mac, and less often once its openings are known to be announced. Lists ask for an app's icon once instead of on every redraw. The launcher listens to its 25 sources through one subscription.
- AOM wakes the Mac less while it idles: the clipboard history and the clipboard image optimizer share one check, Accessibility is checked once a minute and at every change instead of every ten seconds, App Audio looks every 20 seconds while it taps no app, a watched folder that is missing is looked for less and less often, and Folder Rules writes its memory only when it changed. Searching the clipboard no longer scans every item for secrets at each key.

**Notes**

- Not tried on a real Mac before this release: choosing Class from the calendar, Mirror, Cleaning Mode, picking a colour, and a timer's sound. Everything else was checked with the test suite and pictures of every page.
- The design follows 174 outside sources gathered for it and the 113 of the redesign spec, listed in docs/AOM-9.0-UI-References.md with how each was checked. No code was copied from any of them. Other apps' decompiled binaries on the Oracle server were used only to count which public macOS APIs they call; no decompiled code was used.

## [8.18.0] - 2026-12-21 — The Live Strip, coding agent alerts, menu bar tokens and D-days, Focus plans, Type Text from the Keychain

- The Live Strip (UI spec 1): what is running now hangs from the notch as one black band, or as a pill under the menu bar on a display without one. Collapsed it shows the most urgent thing: a coding agent waiting for approval, a recording with its clock, a class or meeting within ten minutes, a Focus round with its ring, a Paste Runbook step. Hover below the notch to see up to four lines; clicking one goes there (the agent's tab, Stop for a recording, Join for a meeting, the next Focus round, the Paste Stack). The band's top is exactly the notch's width, so menu bar items beside it stay clickable. It is left out of screenshots and recordings and is gone when nothing runs. Turn it off in Menu Bar › Live Strip.
- Coding agent alerts (utility spec U01): Menu Bar › Live Strip has Copy Hook for Claude Code and for Codex. With the hook in place, an agent that waits for approval shows "Claude is waiting" with its folder and terminal app; one that finishes shows Done for 15 minutes. Clicking brings that Terminal or iTerm2 tab forward. Several agents get a line each, and a line goes away when its process ends. The hook only opens an aom://agent link with the state and the shell's process id; AOM reads the folder and tab from the process itself and accepts no other keys.
- Menu bar tokens (UI spec 2): Menu Bar › Beside AOM's Icon adds Focus time left, the next event and a D-day, separated by "|", next to the live status and pinned value you already had. When the menu bar is crowded the lowest one folds first and the tooltip names it. The next event is skipped while the meeting countdown already shows it.
- D-days (utility spec U04): type "days until christmas" or "2027-03-02까지" in the Launcher and choose Pin to Menu Bar. Up to five; the nearest shows as "Christmas D-4" (a date typed as digits shows just "D-4"), "D-Day" on the day, and leaves the day after. Remove them in Menu Bar settings.
- Focus plans (UI spec 3): the Focus page plans a session of rounds (focus minutes, a break, how many rounds, a long break) and shows a ring with time left and "2 of 4". Protection is "Can pause" (Pause 5 Minutes lets blocked apps back briefly) or "Until it ends" (End Session waits until the plan is done; quitting AOM or turning Focus off still ends it). After each round an optional one-line note asks what you got done, with Skip; notes and rounds stay on this Mac and This Week totals them. The plan you saved before 7.58 (90 / 15 × 4) is read once. The Launcher has Start Focus Plan, Start Round, Pause and End.
- Type Text from the Keychain (utility spec U05): a Type Text step can type an item from your login Keychain by name instead of saved text, with Touch ID first if you choose. Move Text to Keychain stores what the step typed, clears it from the preset and removes it from AOM's preset backups. The value is never logged, shown in the step's description or put in a backup; if the item is missing or the Keychain says no, nothing is typed and a HUD says why. Because AOM has no Apple Team ID, macOS may ask for the login password once after an update before it types.
- Activity adds This Week (UI spec 8): what ran most, Focus rounds and minutes, and automations that did not run this week, with Review. Below it, Ready to Turn On lists features AOM has that are off (Link Router, window dimming, warmth schedule, text actions, Open/Save dialog helper, Uninstall Sentinel, meeting alerts and more), each with one button and a line saying what it does, and counts Type Text steps that still keep long text in the preset. Nothing turns on without a click.
- Not in this release, and why: the day timeline ribbon (UI 4), the radial window menu (UI 5), the health score (UI 6), desktop widgets (UI 7, needs a WidgetKit extension target), the green-button palette (UI 9), the camera and microphone check (U02), the link browser chooser (U03) and the spike log (U06) come later. The registrations in section 5 are offered in Ready to Turn On instead of being switched on for you.
- Every UI change follows 403 outside references gathered with Exa for the spec, listed in docs/AOM-8.18-UI-References.md with what each change takes from them.
- No decompiled code was used.

## [8.17.0] - 2026-12-20 — No more password prompt for Paste History, Uninstall Sentinel, Paste Recipes, notes and tags, Finder tags and workspaces

- Paste History no longer asks for your login password after an update. Its key sat in the login Keychain, and because AOM is signed without an Apple Team ID, macOS filed that item under each build's own fingerprint, so every update was a new app to it. The key now lives in a file in AOM's own folder (Application Support/AllOfMacOS/Keys), readable only by your account, and is never replaced once made. The first launch of 8.17 reads the old Keychain item one last time to copy it (choose Always Allow or Allow), and from then on updates do not ask. If that read is refused, your history is kept and AOM asks again at the next launch. History stays encrypted on this Mac as before; Paste Runbooks share the same key.
- Uninstall Sentinel (utility spec U06): in System Tools › Uninstall, turn on Offer Cleanup When an App Goes to the Trash. When you drag an app to the Trash, a card asks "Slack moved to the Trash" with Review, Not Now and Ignore Slack. Review opens the uninstall review with what the app left in your Library, grouped, and nothing checked: nothing moves until you check items and choose Move to Trash. Apple's apps, apps in /System, AOM itself and apps AOM just uninstalled are skipped; an app that wasn't validly signed is noted. The same menu lists recently trashed apps, says when the Trash can't be read (Full Disk Access) and has Choose an App… as before. It is off until you turn it on.
- Paste Recipes (utility spec U01): the Recipes button in the Clipboard page's toolbar opens Paste Recipe Studio. A recipe is up to 24 steps in order (trim, remove blank lines, collapse spaces, join lines, fix quotes and bullets, remove hidden characters, footnotes, mailto: and link tracking, clean HTML, Markdown link, case, sort, unique lines, pretty or minified JSON, slug, find and replace), each with its own checkbox; Try with Sample shows the original and the result side by side with changed lines shaded. Six built-in recipes match the existing Paste As choices. My Recipes appear under Paste As and Copy As. The Apps tab runs a recipe on paste for chosen apps; the status line names the recipe, and Paste As › Original pastes the copy untouched. Recipes never run on secrets, images or files. A find-and-replace pattern is limited to 200 characters and half a second, and patterns that can run away (back-references, nested repeats) are refused with the reason. Recipes are kept in paste-recipes-v1.json; a damaged file is reported and not overwritten.
- Clip notes and tags (utility spec U02): a clip's detail pane has Add Note and tag chips with an Add tag field that suggests tags you already use. Cards show the note's first line. The toolbar's Tags menu lists tags with counts, filters by one, and renames or deletes a tag across all clips with Undo; a card's menu adds Tags and Clear Note. Search takes tag:receipt, note:refund, has:note and has:tags; the note of a hidden secret never matches. Up to 20 tags and 2,000 characters of note per clip; older history opens unchanged.
- Finder tags in Files (utility spec U08): the selection bar's Tags button, the inspector's Tags section and a tag bar above each pane. Tags are the Finder's own, with its colours. A tag every selected item has is solid, one only some have is dashed; adding or removing writes and reads back each file, and every change has Undo in the activity log. Click a tag in the bar to show only items with it. Links and read-only places are refused and named.
- Workspaces in Files (utility spec U07, first part): the Workspace menu above the panes saves both panes' folders and tag filters under a name, and opens, updates, renames, duplicates or deletes one (Undo). A dot shows when the panes no longer match the open workspace. A folder that is offline or gone is named, not replaced. Saving tabs comes later.
- Storage Map Collector and hidden space (utility spec U11, first part): right-click an item for Add to Collector; the Collector bar totals what it holds as "up to" (nested items counted once) and Move to Trash… asks first. System folders, your home folder and its top folders and volume roots can't be collected, with the reason. Hidden Space shows purgeable space and the local snapshots macOS keeps (read with tmutil, read only) and says these are estimates. AOM does not thin snapshots or purge space.
- Coach: Show Me Where can now point at Paste Recipes and the Tags menu (25 controls), and a new Paste Your Way tour walks recipes, tags and runbooks.
- Not in this release, and why: Menu Bar Groups (U09) needs AOM to hide and bring back other apps' menu bar icons through Accessibility, which can strand an icon if it goes wrong, so it needs a spike first. Encrypted Clipboard Relay (U10): the spec itself keeps it out of a first release, and it must not ship without real pairing and end-to-end encryption. Automation Run Filmstrip (U12) needs step-by-step recording inside the automation engine and a safe retry gate. Still to come from shipped items: per-recipe shortcuts (U01), runbooks from a selection and per-runbook shortcuts (U03), tabs in workspaces (U07), and snapshot thinning with clone-aware sizes (U11). Paste Runbooks, Show Me Where and spring-loaded drops (U03 to U05) shipped in 8.16.0.
- Every UI change follows 162 outside references found with Exa, including the pages the utility spec v2 cites, listed in docs/AOM-8.17-UI-References.md with what each change takes from them.
- No decompiled code was used.

## [8.16.0] - 2026-12-20 — Show Me Where, Paste Runbooks, spring-loaded drops, reference cards and the signal path

- Show Me Where (feature spec N02): type a command's name in the Launcher (or "where", "어디") and choose Show Me Where: AOM opens its page, scrolls the control into view and draws a ring around it with a note: what it does, its shortcut and Next. Nothing is pressed and the pointer does not move. A disabled control gets a faded, dashed ring; one that is not on screen is said so, with Try Again. Walk Me Through runs three short tours (Clipboard Basics, First Day with AOM, Files Side by Side): ⌘→ and ⌘← move, Esc ends. VoiceOver hears "Coach, step 2 of 4, target …". 23 controls can be shown so far.
- Paste Runbooks (feature spec N06): in the Paste Stack, the Runbooks menu (the numbered-list button) has Save as Runbook…, which names the queue and each step, with an optional hint. Running a runbook (from that menu, or Runbooks in the Clipboard page's toolbar) loads a copy into the stack: its title reads "Receipt intake · 2 of 5" and the next step's name is shown large. Editing or deleting the runbook never changes a run in progress, and deleting one keeps its items in history. Secrets are left out and counted. Runbooks are stored encrypted with the clipboard history's Keychain key.
- Spring-loaded drops (feature spec N08): hold a dragged card over a closed pinboard in the clipboard panel or the Clipboard page, or dragged files over a folder in Files, for a quarter second and it opens, so the drop lands inside. An outline fills while you hold (a still, dashed outline with Reduce Motion), then "Drop to pin to Receipts" or "Drop to copy into …" says what a drop will do. Dropping on a card in the opened pinboard pins the item at that spot. Letting go anywhere else puts the view back. Locked pinboards do not open this way.
- Reference cards (feature spec N03): right-click a text, code, link or colour copy and choose Pin as Card to float it over other apps; a pinned capture's menu has Pin Text as Card. Colour cards show HEX, RGB and HSB, each with Copy. A link card shows the address and loads nothing until you open it. Secrets cannot be pinned. With more than six cards open they fold into one chip with Show, Hide and Close All.
- Signal path (feature spec N04): the Audio inspector shows what the selected app's sound passes through, top to bottom: App, Volume, Boost, Balance, Equalizer, Output Effect, Output. Each block says Applied (solid border), Saved (dashed), Off or Bypassed (hatched and dim) or Unavailable (lock), never by colour alone. Clicking Boost, Balance or Equalizer scrolls to its control. With mixing off the strip says "Direct · effects not in path". Read only: nothing changes from the strip.
- Smart guides (feature spec N11): moving objects in the capture editor snaps to other objects' edges, then their centres, then equal spacing between two neighbours, then lines of text in the picture. Thin guides and a distance such as "↔ 16 px" show only while dragging; distances are in pixels and snapped edges land on whole pixels on 1x and 2x pictures. ⌘ places freely, and the Smart guides checkbox in the bottom bar turns them off.
- Approach chrome (feature spec N12): on pinned captures and reference cards, the controls brighten as the pointer nears their edge and rest dim after two seconds still; keyboard and VoiceOver focus show them in full. A locked pin shows none. A card's source line and a pin's zoom read-out never hide. No timer runs while a pin sits idle.
- Not in this release, and why: the spec marks Drag Compass (N01), Live Captions (N05), the Automation Flight Recorder (N07), Fade Capsules (N09) and Moment Markers (N10) as needing a spike first: N01 a drag-session overlay across apps, N05 on-device speech of system audio, N07 step-level recording in the automation engine, N09 and N10 changes to the recorder and mixer engines. They come later.
- Every UI change follows 152 outside references found with Exa, listed in docs/AOM-8.16-UI-References.md with what each change takes from them.
- No decompiled code was used.

## [8.15.0] - 2026-12-20 — Smart Rules, Quick Look in the Launcher, presets that switch themselves, a livelier Workspace

- Capturing no longer brings the main window up over your work. After a capture AOM kept the keyboard for its Quick Access card; when the card (or the window picker, the editor, the recording editor or the text capture window) closed, macOS handed the keyboard to AOM's main window and raised it over the app you were using. Now the app the capture took the keyboard from gets it back just before that window closes. If macOS still picks the main window without your asking — no click in it, no menu command — it goes straight back where it was.
- Smart Rules for pinboards (feature spec C02): right-click a pinboard in the clipboard library and choose Smart Rules… to have new copies pinned there by themselves. A rule checks the kind (text, link, image, file, colour), the app it was copied from, text it contains, a pattern, the site a link goes to (with or without its subdomains) or the length, and needs all or any of its conditions. Start from Links, Links to a Site, Copies from an App, Email Addresses, Images or Long Text. File Matching Copies pins what is already in History. A copy that looks like a password or key is never filed, a copy you pinned by hand is never moved, and a pattern that isn't valid says so and matches nothing.
- Quick Look in the Launcher (feature spec E17): with a file selected — a file search result, a recent file or a copied file — press ⌘Y to preview it, or Space once the list has the keys. The preview stays above the Launcher, follows ↑ and ↓, and closes with Space or Esc. It is also in the Actions panel (⌘K). Clip contents are never written to disk to be previewed.
- Switch Presets Automatically (feature spec E18): Menu Bar › Presets › Switch Automatically… applies a saved preset on battery, on the power adapter, at low battery, when an external display is connected, when a chosen app is in front, or during work hours. The first matching rule wins; when the situation ends the default layout returns, unless you picked another preset yourself. Nothing about your network or location is read.
- Workspace: Now opens with a greeting, the date and today's actions, captures and copies in words. On wide windows each Today figure shows seven small bars for its week, Today and This Mac show together instead of behind a switch, and the status line has a ring for how many modules are ready.
- Menu bar panel: the Sound bar is gone. macOS's own Sound control in the menu bar already sets the volume and the output; the Audio page keeps the mixer, outputs and app audio.
- Every UI change follows 207 outside references found with Exa, listed in docs/AOM-8.15-UI-References.md with what each change takes from them.
- No decompiled code was used; the spec's reference engines were rewritten here (patterns are capped in length and in the text they read, and link hosts compare whole names, so "evilgithub.com" is not "github.com").

## [8.14.0] - 2026-12-19 — Ghost code removed

- Nothing you use changes. This release removes code that nothing in the app or its tests reached, found with a dead-code scan and checked one by one: 87 declarations and 21 import lines, about 740 lines in all. Among them: statistics for the audio log that nothing read, stop and is-running members nothing called, a status header and a peak meter no page showed, the menu bar panel's On-Screen Feedback toggle left over from 8.13, and sixteen design sizes and colours nobody used.
- Repeated code folded into one place each: the ten spots that picked a page and then showed the main window; the menu bar panel's eight close-then-open steps, which used four different waits for the same job and now share two named ones; the two Timed Mute menus; the two Erase History confirmations. Fills that repeated a colour token's value now use the token.
- Kept on purpose although the scan flagged them: settings read only through bindings, settings kept so a page redraws when they change, values that make two equal items distinct, and the XPC and battery helpers' types.
- No decompiled code was used.

## [8.13.0] - 2026-12-19 — Status in the menu bar panel, Paste As, Copy Path As and Hide Private Info

- Menu bar panel, slimmed around status: it now opens with four meters, two to a row: CPU (with its load in words), memory (with macOS's memory pressure), free disk space (with the disk's size) and the battery (charging, on battery or its charge limit). A Mac without a battery shows its network and address instead. Each figure is large, with a thin bar under it; a meter turns amber or red only with a warning glyph and words ("Almost full", "Warning pressure"). Clicking CPU, memory or disk opens System Tools; clicking the battery opens the charging choices the old battery row had (Hold Here, Top Up to 100%, Limit 80–100%, No Limit, Discharge). The readings are taken every 2 seconds only while the panel is open, and a line appears while macOS slows the Mac down to cool it.
- The panel keeps only the switches people use every day as tiles: Save Copies and Drag to Snap. Warmth and On-Screen Feedback left the tiles; type "warm" or "night" in the panel's search, or use All Commands (Displays → Warmth, Automation → On-Screen Feedback). The Drop Shelf tile shows only while the shelf holds something (Shelf stays a quick action). The separate battery row and the pinned stats rows became the status meters. Arrange Menu Bar Icons… moved from its own round button into the panel's settings menu, beside Stats in the Menu Bar… and Settings….
- Paste As and Copy As (feature spec C01): right-click a text or link copy in the clipboard panel for Paste As, or in the clipboard library for Copy As, and choose Clean Text (no HTML tags, hidden characters or repeated spaces), Without Hidden Characters (zero-width and text-direction characters; emoji joiners stay), Link Without Tracking (utm_, fbclid, gclid and similar parameters go, every other parameter stays), Markdown Link, Sorted Lines Without Duplicates or Formatted JSON. Several selected copies are joined first. The saved copy itself is never changed, and text over 1 MB, images and files are refused with the reason.
- Copy Path As (feature spec E22): in the Drop Shelf, the Files page and the Files dialog, Copy Path As copies a file's path with ~, as a file URL, quoted for Terminal (several files on one line, ready to paste as arguments) or as a Markdown link.
- Hide Private Info (feature spec E31): in the capture editor's Smart Highlight menu, Hide Private Info reads the image's text on the Mac and covers each line holding an email address, phone number, payment card number (checked with its check digit), Korean resident registration number (checked for a real date), API key or private key with Secure Blur. Lines already covered are skipped; the status line says what was covered, and Undo removes it. Nothing runs until you choose it, and the text is not kept. Text recognition can miss things, so the editor asks you to check the image before sharing.
- Not in this release, and why: the DeepSeek feature spec had 34 ideas. Audio Scenes (E20) need the app-audio engine's per-app state saved and restored safely and come later; Smart Pinboards, Menu Bar Automation and Audio Ducking overlap tools AOM already has or would add more to the menu bar panel this release just slimmed; the rest were left for later releases after a second review on Oracle (DeepSeek) agreed with this choice.
- No decompiled code was used; the spec's reference engines were rewritten here and reviewed (regular expressions that could crash were made safe, and emoji joiners are kept).

## [8.12.1] - 2026-12-19 — The main window stays down after a capture

- After a capture, AOM keeps the keyboard for its Quick Access card, so a ⌘1–⌘9, ⌥⌘1–⌥⌘9, ⌘[ or ⌘] meant for the app underneath (a browser's tab or back key) reached AOM's View menu and brought the main window up. These shortcuts now open a page or go back and forward only while the main window, or another ordinary AOM window, is in front. Choosing the same items with the pointer in AOM's menu bar works as before.
- When an overlay brings AOM forward and macOS finishes that switch late, AOM now waits up to 2 seconds for it and puts the main window back under the app that covered it. Before, it stopped watching after a quarter of a second, and a late switch left the main window in front.

## [8.12.0] - 2026-12-18 — The menu bar panel, redrawn as Control Center tiles

- Menu bar panel, redrawn: the tools are tiles, two to a row. A tool that is on lights its whole tile in the accent colour, with white type and a white disc behind its glyph; off tiles are grey. Click anywhere on a tile to turn it on or off. Its chevron, or a right click, opens its choices. A tool that needs a step (Retry, Settings…) turns amber and the tile runs the step. The Drop Shelf is a tile with its item count on a badge.
- Sound is one thick bar: click or drag anywhere on it. The level glyph sits inside it, the percentage at its end and the mute switch beside it. The mixer is a round button next to the output menu. VoiceOver adjusts the bar in sixteenths.
- Quick actions are round keys with their names under them, also in the panel editors. Tiles dip to 96 % and keys to 93 % when pressed, and a glyph bounces once when its tool turns on or off (not with Reduce Motion).
- The order is now: the running session, the tools, Sound, then quick actions. ↑↓ still walk the tools in order, → opens a tool's choices and Esc steps back as before.
- Snapshot check for the launcher opened from another app: the four keys typed during the opening hold are sent through AppKit directly, so the check no longer depends on event queue timing (from an unmerged fixture branch).

## [8.11.0] - 2026-12-18 — A clearer menu bar panel, Display Warmth and Presets, and the UI/UX Ghidra spec

- Menu bar panel: every tool row starts with a round switch that is lit in the accent colour while the tool is on, grey while it is off, and amber when it needs attention; clicking it turns the tool on or off and it dips under the pointer. The master switch is now a Pause / On button, the footer has Open All of MacOS as the main button beside All Commands, and the quick commands and rows are taller. The Sound row's mute button uses the same switch.
- Display Warmth (spec U-02): Warm (4500 K), Night (2700 K) or Off, and a night window from 20:00 to 07:00, from the new Warmth row in the menu bar panel and from Warmth in the display menu. Warmth and software dimming share one gamma owner, so neither undoes the other; quitting AOM restores every screen's own gamma. The choice is kept and comes back after sleep and display changes.
- Display Presets (spec U-01): Save Current Settings… in the display menu keeps each connected screen's mode and, if you choose, its brightness under a name (up to 32). Applying a preset changes the screens it can and joins the usual 15-second Keep / Revert card; a screen that isn't connected or no longer offers that mode is skipped and named. Presets are kept in display-presets.json in AOM's support folder; a damaged file is reported, not replaced. Arrangement and rotation are not saved.
- Launcher (spec UX-01, R-10): a command that keeps the launcher open now reports its result in the footer ("Turn On Keep Awake: done") instead of a HUD over the launcher. A success line clears after 3.5 seconds or when you type; VoiceOver reads it.
- ⌘K in AOM's own window (spec UX-03, R-32): closing the launcher with Esc gives the keyboard back to the field or row that had it, with the caret where it was. Another app in front is never activated for it.
- Folder Rules (spec UX-06, R-90): in a rule's test results, Check Conditions lists each condition with ✓, ✗ or "can't check", the file's own value ("3 days ago", "2026-12-invoice") and whether the rule takes the item. It only reads; nothing runs.
- Free Up Space (spec UX-08, R-111): the scans run since the sheet opened show as tiles with their total, item count and hidden rows; Review scans that kind again. Nothing is deleted from a tile.
- Free Up Space review (spec UX-12, R-211): ↑↓ move between rows, Space checks the row, ⌘↩ moves the checked rows to the Trash. Return alone no longer does either, and VoiceOver reads each row's place ("3 of 12").
- Already in AOM before this release: the Audio list of apps playing now, the last 60 seconds and favourites (spec UX-05, R-60) came in 8.10.
- Not in this release, and why: display rotation (U-03) and virtual displays (U-06) use private APIs and stay out of signed builds; window rules (U-04) and the local services panel (U-05) need Accessibility work and a new local network permission that should be reviewed on their own; toast shortcut hints (UX-02), the Counter renumber (UX-04), Activity hover and range selection (UX-07), Automation step tokens (UX-09), the output fallback order (UX-10) and shortcut suggestions (UX-11) each need new screens checked one at a time. The spec's order puts them in 8.12 and 8.13.

## [8.10.0] - 2026-12-17 — Fixes from the 8.9.0 analysis report

- Quitting with audio running: AOM now waits up to half a second for its audio teardown (process taps, AirPlay streams and the shared AirPlay output) before it exits, instead of leaving that work queued while the process ended. If the teardown is still running at that point, the log says how long it took (report P0-1).
- Quit by `kill` or Ctrl-C (SIGTERM, SIGINT): AOM now quits the normal way and runs the same cleanup as Quit, with an 8-second limit, instead of exiting at once and leaving audio taps and key mappings behind (report P1-4).
- Muted apps: a mute that only holds a tap is now checked against the system's tap list each pass. When the tap has been gone for two checks in a row, AOM rebuilds it, so a mute no longer stops working silently after coreaudiod restarts (report P0-2).
- Idle app audio: a tap held for an app's own setting is released after an hour without sound and comes back when the app plays again. Muted apps and apps with their own volume keep theirs; "AOMAudioKeepIdleSessions" keeps all of them (report P1-1). When an app quits, its audio session now ends at once instead of at the next pass (report P1-3, quit part).
- Actions: an action type with no handler now fails and logs "No handler for …" instead of reporting success (report P2-1).
- Relaunch AOM uses the one relaunch command, which waits 30 seconds at most and passes the app path after `--` (report P2-2).
- The Force Quit command in the launcher is now titled in English like the rest of the palette (report P2-12).
- The action log keeps only the scheme and host of an Open URL step, so a token in a link no longer lands in the log (report P3-2).
- AppleScript: the base script command throws an error instead of crashing if it is ever run (report P3-3).
- AI keys from the login shell: only names that are shell variable names are read (report P3-5).
- Release workflow: every action is now pinned to the commit its v4 tag points to today, so a moved tag can't change a signed build (report P1-6).
- Checked and left as they are: the "Start Preview" button that is disabled only in the sample preview of Display Workspace (P3-1), and the two `DispatchQueue.main.sync` calls, which already run inline on the main thread (P2-3).
- Not in this release, and why: the signed AirPlay helper for macOS 27.3 (P0-3) and notarization with the hardened runtime (P1-5) need an Apple Developer ID and new entitlements that can't be signed or checked here; freeing an AirPlay stream's IOProc in deinit (P1-2) changes the real-time audio path and needs a listening test on a Mac, and every current path already stops the stream first; the 300-second AirPlay hold (P1-3) stays because releasing sooner brings back crackle at the next play; the Mission Control probe (P1-8) needs a measurement on a Mac first; the macOS 27 design items (P1-9, P2-13) need macOS 27 snapshots; the App Sandbox (P2-4) would break features that read other apps and files; the test hooks in release builds (P2-5) are used by the tests; tests for the remaining untested service files (P1-7), the smaller audio lifecycle items (P2-6 to P2-11), the performance leftovers (P2-14), the unpinned Homebrew cmake (P3-4) and the try! regexes (P3-6) are left for later releases.

## [8.9.0] - 2026-12-16 — Locked pinboards, calmer rows and audio permission recovery

- Locked pinboards (spec R-242): right-click a pinboard and choose Lock with Touch ID. Its items leave history, search, the launcher, suggestions, the menu bar panel, the Workspace overview, automations and the MCP server. Opening the pinboard asks for Touch ID (or the login password) and keeps it open for 5 minutes; Lock Now closes it at once, and Remove Lock asks again. MCP never sees a locked pinboard, even while it is open. Older archives read as unlocked, so nothing is migrated.
- Audio permission recovery (spec R-191): when macOS refuses audio capture, which macOS 27.3 now asks for separately for AirPlay, the Audio page says so with Try Again, Open Privacy Settings and Relaunch AOM. Relaunch AOM is also in Audio Options and in Settings › About.
- Row hover (spec R-13, confirmed): list and settings rows (launcher results, Automation, Capture list, the feature directory, shelf and file rows, and every row button) no longer fill on hover; selection and press still show. Tiles, cards, chips and buttons keep their hover. DESIGN.md rule 6 says this.
- Glass (spec R-02, R-04): over Liquid Glass the launcher keeps at least a 60 % tint, so text stays readable when the system glass is set to Clear. On macOS 27 and later the glass buttons on HUDs use the system glass styles and their press bounce; macOS 26 keeps the bordered styles. Reduce Transparency and Increase Contrast already draw these surfaces opaque with a border.
- Clipboard: Show in History on a filtered result clears the search and filters and selects the item among what was copied around it (spec R-240).
- Menu bar icon: Control-click opens the command menu, like a right click (spec R-232).
- Already in AOM before this release, checked against the spec: ⌘↩ and ⌥↩ in the launcher (R-12), Timed Mute for 30 seconds, 1 and 2 minutes (R-230), arrow-key nudge of a capture area (R-220), Save All and Close All for capture overlays (R-221), ⌥ copy keeping the overlay (R-222), Restore Closed Capture Overlay (R-50), concentric corners on floating chrome (R-03), search tokens (R-40) and the paste stack (R-241).
- Not in this release, and why: the fade-in after a timed mute (R-230) changes gain in the real-time audio path and can only be checked by ear on a Mac; a signed AirPlay helper for macOS 27.3 (R-191) needs a new entitlement and helper app that can't be verified here; menu bar item search in the launcher (R-70), device order when an output disappears (R-231), the 60-second recent audio list (R-60), the launcher footer result line (R-10), shortcut hints in toasts (R-30), ⌘K focus return (R-32), the Counter renumber (R-51) and the remaining P2 polish items (R-20, R-21, R-22, R-31, R-41, R-42, R-61, R-62, R-71, R-80, R-81, R-90, R-91, R-100, R-101, R-111, R-112, R-120, R-121, R-122, R-130, R-131, R-140, R-141, R-150, R-160, R-161, R-171, R-190, R-210, R-211) each need new screens or behaviour that should be designed and checked one at a time.

## [8.8.0] - 2026-12-16 — Fixes from the external reference spec

- Free Up Space ignore list (spec R-110, after CleanMyMac): right-click a row in a Free Up Space, Caches or leftovers review and choose Don't Show Again. The row leaves the review and later scans; an ignored folder hides everything inside it. The review says how many rows it hid, a scan that found only hidden items says so, and Hidden Items beside Start brings one back or all of them. Undo is in the notice. The list only hides rows: nothing on disk moves and nothing is protected. It holds up to 500 paths in AOM's settings. Duplicates are not covered.
- Launcher clipboard (spec R-180, after Raycast): opening Clipboard in the launcher while the saved history is still being read shows "Reading clipboard history…" with an hourglass, instead of briefly saying the history is empty.
- Sidebar icons on macOS 27 (spec R-01): macOS 27 draws sidebar icons in the accent colour, as Finder and Mail do, so AOM no longer paints idle icons grey there. macOS 26 and earlier keep the neutral ink. DESIGN.md rule 8 now says this.
- Menu bar map (spec R-192, after Bartender 7): without Screen Recording the map already showed app icons; it now also says so in one line next to Show Real Icons.
- DESIGN.md rule 6 adds the one-week test for animations (spec R-170, after Things 3).
- The spec itself is now in docs/AOM-UIUX-외부레퍼런스-조사-명세서.md. Not in this release: the macOS 27.3 permission split for app protection and AirPlay (R-191, needs a helper and permission work that can't be checked yet), glass contrast and corner measurements (R-02, R-03, need macOS 27 snapshots), the glass bounce (R-04), locked pinboards (R-242, changes clipboard storage) and removing hover-only controls (R-13).

## [8.7.0] - 2026-12-16 — Answers, Focus sessions and script arguments in the launcher

- Time zones, days and currencies: "time in tokyo", "도쿄 시간", "3pm pst in seoul" and "뉴욕 오후 3시 서울" show the time there. "days until 12/25", "크리스마스까지", "d-day 2027-01-01", "100일 후" and "today + 30 days" count days. "100 usd in krw", "$100", "10만원 to usd" and "50 eur → jpy" convert money. The answer is pinned above the results and Return copies it. The European Central Bank's daily reference rates are fetched on first use and again after 12 hours; only that public file is requested, and the last rates are kept so a conversion works offline and names their day.
- Focus sessions: Start Focus Session (25 minutes), or "focus 50m", "집중 1시간" or "pomodoro 25", hides messaging, social and video apps already open and any that come to the front, with a HUD that says how long is left. Nothing is quit and nothing is stored. End Focus Session stops it early; the session also ends at its time, when AOM quits or when the Focus module is turned off, and its rows belong to the Focus module.
- Script arguments inline: "<script name or alias> <argument>" is pinned as one run, so one Return runs it (a script that asks first or shows full output still does). A bare name still opens the argument screen.
- Ported from an unreleased 8.5 launcher branch onto 8.6.0. Its Korean one-Return and Favorites parts were left out, because 8.5.0 and 8.6.0 already ship those.

## [8.6.0] - 2026-12-16 — Keep the target, state and next action visible

- Launcher and Settings: star the current app or supported command, recognize saved favorites while searching, and remove or reorder unavailable items without launching them. Find contextual actions using English or Korean wording.
- Workspace, Activity and Window Tiling: open a recent page directly, read the time of a repeated run, and search retained inputs and runs within the chosen Activity scope. Review display-profile replacement or removal without re-enabling automatic switching. Workspace no longer suggests tiling while AOM is paused, and offers setup instead of turning on zones that are empty or switched off.
- Clipboard, Capture and Files: make the pinboard search scope explicit, select a visible capture period, return to the same view after editing, and distinguish files added to the shelf from duplicates. Recent files show their preview and open keys. When the login Keychain is locked, Clipboard says that saved history is unchanged and new copies stay in memory until AOM can save them.
- Audio, Menu Bar, System Tools and Focus: distinguish stored effects from active ones, keep notch warnings off item labels, keep every placement lane visible while an icon is selected, preserve access to menu bar statistics, and show the independent idle and low-memory options.
- Automation, Folder Rules and Text Actions: recover from an empty search without clearing its other filters; browse eligible, excluded or selected files before review; try editable and read-only text examples without running an action. If AOM pauses after Folder Rules review opens, Run is refused and the checked files stay checked.

## [8.5.0] - 2026-12-16 — A faster path to familiar launcher destinations

- Launcher: pin frequently used apps and supported commands from Actions (⌘K). Move or remove them from that menu. Favorites appear above Suggestions on the empty All screen, without changing ordinary search ranking or showing unavailable tools.
- Korean input: the launcher lets the input method handle Return first. One plain Return can also open the same app or AOM page when the final Hangul syllable commits and the query, active field and selected result still match. Conversions, commands that perform other actions, drafts and uncertain matches still need a separate Return.
- Includes the larger buttons, clearer labels and persistent controls from the 8.4 changes below.

## [8.4.0] - 2026-12-16 — Bigger buttons that answer, text you can read

- Press: every AOM button style shows its press (HIG Buttons). Buttons and tiles dip to 97 % and spring back, and the fill deepens; rows and cards change fill only; Reduce Motion keeps the fill without the dip. Icon buttons had a hover wash only and now have a press fill too.
- Sizes (HIG and WCAG floors): buttons are mini 20, small 24, regular 28, large 36 and extra large 44 pt (large and extra large are capsules); icon buttons 28×28; setting rows 36 pt, 44 with a description, with regular pop-ups and steppers and small switches. Pages and cards default to regular controls and an empty page's starting action is large; inspectors, popovers, tables, the floating mixer and the menu bar panel stay small.
- Text: metadata and row descriptions are 12 pt (Callout), badges and keycaps 11 pt; 24 hard-coded 10–11 pt labels (the selection size, the HiDPI badge, ⌘-number keycaps, touch labels, the launcher's AI tags) move up a step.
- Nothing behind hover: the feature directory always shows each page's shortcut; a selected Clipboard card keeps Copy, Pin and Delete, and a selected panel card keeps Rename. Buttons over thumbnails still wait for the pointer.
- Design: DESIGN.md retires "Nothing scales" and sets size by importance; docs/design-8.4.md has the sources (Apple HIG, WWDC25, Raycast, NN/g, WCAG), the Ghidra counts across 37 apps and the CI results.

## [8.3.0] - 2026-12-16 — A line-by-line UI pass

- Shortcuts: one rule for all six recorders (Capture, Clipboard, Text Actions, Menu Bar, the tutorial and the launcher's hot keys): ⇧ or ⌥ without ⌘ or ⌃ on a key that types or selects text is refused with the reason; F-keys and ⌥Space stay free, saved keys keep working, and the F-key list exists once instead of three times.
- Focus: eye and stand reminders hold while the microphone is in use, a presentation runs or a full-screen app is in front, and show within a minute of it ending (the reminder HUD skipped AOM's own HUD rules).
- System Tools: Battery & Power has one heading; a build without the hardware helper offers no Enable button and disables Fans and Edit Fan Curve, saying what the helper is for; sensor settings are setting rows (the menu bar sensor picker at its own width, alerts a switch, the threshold rows under it).
- Audio: a read-only app's saved effects are inspector rows (Overdrive, Balance, Magic Boost, Equalizer), no longer a sentence that ran into "EQ off".
- Readability (DESIGN.md since 7.42): 11 pt detail text in 41 files moves from the secondary grey to the 4.5:1 guide ink; icons keep theirs. Two file names truncate in the middle, Activity says "inputs detected" beside its runs, Workspace's status menu is grey, the menu bar panel's Save Copies says how many are saved, Folder Rules' read-only examples disable Select All, Settings names Liquid Glass's macOS 26 requirement only on older systems, and the Menu Bar item editor's group menu has a name.

## [8.2.0] - 2026-12-16 — Workspace, menu, audio and clipboard refinements

- Workspace and shell: Workspace leads with recent work, explicit commands and live destinations; sidebar customization has undo, and Recent Work is fenced against deleted, edited or superseded clips and captures.
- Menu bar and audio: every sound command is paired with the output actually shown; mute and output are rechecked on click; the mixer fits five channels beside the inspector at minimum width, and saved destinations stay read-only.
- Launcher and Settings search: launcher targets, clips and captures are revalidated after dismissal; delayed Settings reveals are bound to the displayed query, pane and catalog.
- Clipboard: Send To, Paste Once and collection actions resolve the visible clip at review and dispatch; filters sit beside search; navigation reuses only the issued list order.
- Activity and Capture: chart axis labels sit on sampled bars and fall-back hours are distinguished; Capture honors multi-selection on keyboard and pointer paths.
- Pause and resume: Resume ends only the pause it shows, keeps per-app and macro restrictions, and Selection Bar and Click Hints tell AOM and automation resumes apart.

## [8.1.1] - 2026-12-16 — Clearer feedback, native sidebar and steadier audio

- On-screen feedback: one shared HUD with Off, Failures Only (default) and All Feedback. Window moves and Space gestures show nothing by default, refusals and permission prompts stay up long enough to read, and AOM's own captures leave transient feedback out.
- Design: the main window uses the native sidebar, read captions keep the 4.5:1 guide ink, Clipboard shows Pinned, Today and Archive sections and filters as you type, and the launcher action panel groups actions with inline shortcut and alias editors.
- Audio: volume input no longer coalesces across a rejected step, mute recovery is serialized, virtual output snapshots are validated by identity, and an unmuted app leaves an output whose route changed.
- Launcher: toggling it from the global shortcut keeps a hidden main window hidden.

## [8.1.0] - 2026-12-15 — Safer file operations and more reliable everyday controls

- Launcher and System Tools: View › Search opens the launcher without raising the main window. Awake While App Runs keeps its choices in one menu. The detached touch diagnostics view no longer depends on an open main window.
- Capture and Studio: timed capture and barcode reads stay with the window you selected. The capture gallery keeps records whose files are temporarily unavailable. Studio preserves unreadable projects and checks that the source still matches before export.
- Annotation and Clipboard: protect marked areas before rendering export effects. Updating a clipboard image in history confirms the save before closing the editor. Clipboard keeps OCR with the matching image and withdraws suggestions after sensitive content is detected.
- Files and backups: remote sync explains why it skips ambiguous paths and pauses replacements when the file no longer matches the preview. Preset restoration uses the same contents shown for review. Automatic preset backup cleanup only manages completed backups it can verify as its own, and mirror backups hold removals after a failed copy.
- Automation and Audio: unreadable value bindings remain visible but disabled. List-run approvals check both branches of nested conditions. System alert volume and mute controls distinguish a confirmed setting from an unavailable one.
- Less repeated work when drawing long annotation strokes, undoing Files Shelf changes, restoring clipboard history, and evaluating a batch of folder rules.
- Editing a remote profile keeps credentials tied to the original sign-in destination. A changed upload folder or link-sharing choice needs a fresh selection before new captures can be uploaded.
- Large Clipboard text comparisons compute in the background and show exact results in pages when possible. A comparison that exceeds the limit says so rather than presenting a partial result as complete.

## [8.0.2] - 2026-12-15 — Input, Clipboard, Capture and Menu Bar

- Scroll: choose a separate horizontal direction and exclude selected apps from smoothing. The smoothing timer uses the event display's reported refresh rate as a ceiling and discards old motion when the foreground app changes.
- Clipboard: choose which apps receive plain text. Cancel the paste if the intended app changed; Copy keeps the original format. Paste Stack displays small image previews without loading the originals into the clipboard cache.
- Capture: share concurrent OCR requests for the same image and options without storing completed recognized text. Window hover reuses a short-lived list for drawing only; capture rechecks the chosen window before starting.
- Menu Bar: explicitly approve continuous scripts. In AOM, a line containing only `~~~` publishes a complete menu frame. A normal end of output can also publish a complete final frame. Oversized frames are discarded and logged without their content; unchanged output does not redraw the menu.
- System Tools: put back files after cleanup only when the Trash item and original location still match. An item already at the destination is never overwritten. Launcher uninstall is not included in Undo.

## [8.0.1] - 2026-12-15 — Audio reliability

- Ignore stale snapshots and deferred reconnects from an earlier audio session. Let the output settle after sleep before reattaching app audio.
- Verify output identity for delayed volume and output changes. Do not carry a request to a different hardware device when macOS reuses an ID.
- Keep audio processing in time across short or missing input buffers. Do not let an invalid stereo stream appear healthy or blend pre-reset samples into the new output.
- With App Audio disabled, show saved app levels separately from live System Output. Hide live app meters and applied status until the mix is active.

## [8.0.0] - 2026-12-15 — Workbench

- Workspace is arranged around starting an action and continuing recent work. Commands, tools and items to reopen have different jobs, and the same regions stack in a smaller window.
- The launcher's Actions view shares the selection with its result list and Return key. The search stays put while another action is chosen.
- Capture and Clipboard give the preview most of the space. Think of the controls beside it as tools for the current item, not more pages to search.
- Audio starts with the Mac's current output and separates the app mixer from device details. Menu Bar keeps its current lanes and behind-the-scenes movement checks separate from configuration.
- Automation starts with a named input, Focus presents the next break without scheduling a view refresh while hidden, and Activity makes the event filter explicit. Selected actions share one dock that moves secondary commands into More at narrower widths.
- Menu and bookmark search keep a bounded page of ranked results and preserve source-order ties and browser profiles. Hidden Activity details don't build a ranking until opened.
- Design evidence: [93 official app sources and UI observations](docs/design-8.0-benchmark-ko.md). The [design rules](DESIGN.md) describe how the pieces fit.

## [7.69.0] - 2026-12-15 — Clearer controls and safer follow-through

- Launcher: keyboard movement respects active text entry, reserved actions don't repeat, and typed Keep Awake durations work in English and Korean.
- Files and Folder Rules: removal identifies what it affects, preview and apply stay distinct, and changing permission for a running rule waits for Apply.
- Audio: keyboard and VoiceOver volume steps advance consistently around 100%, including fractional readback.
- Clipboard: show a file clip's items together in Finder. Text previews show character count and keep metadata behind Details on narrow layouts. RGB literals and hex colors use swatches with contrasting labels.
- Settings and Battery: the capture shortcut recorder names conflicts without replacing the old binding. Charge Limit distinguishes a pending request from what macOS last confirmed.
- Capture and Recording: recording controls keep a stable Pause button, and the region outline is only shown when AOM is excluded from the stream.
- The 7.68 Focus, Window Tiling, System Tools, Activity and Appearance redesigns are included.

## [7.68.0] - 2026-12-15 — The redesign's five P2 screens

- Window Tiling: with no zones yet, the zone sets are a segmented choice under the display map instead of cards floating in the empty display; the picked set is drawn full size on the display, its count beside the choice, and only Use saves it. Require ⌥ Option and Show snap preview show only while Drag to Snap is on.
- System Tools: the categories are a short list beside the tools (the tab row wrapped and pushed the toggles down); the page starts with the quick toggles, then the Mac's figures in one line (Status) with the processor, memory and disk chart behind Show Chart. A search looks through every category and clearing it returns to the one that was selected; Reset Filters is gone, All is in the list.
- Activity: the period and its total sit beside the chart — the span the event log under it lists; a picked bar narrows both, and the busiest bar is a line under the total with Show Busiest. There is no failed-only filter: a run's failure isn't recorded.
- Focus: while a break reminder is on, the page starts with the next one and the time left, large, read once a minute from the reminders' own schedule (no timer of its own); a paused AOM says the reminder waits. With both off, the card says what an eye break does and Turn On Eye Breaks. The idle rules' footer names what is never touched — Finder, AOM, the app in front, apps playing or recording audio — and the 2 minutes after waking. Nothing quits by default.
- Settings: Appearance is one System / Light / Dark row with the window samples behind Preview. While Reduce Transparency or Increase Contrast keeps the window solid, the reason sits right under Translucent window and Window glass, with the saved choice beside it, read live from Accessibility.
- Source: Codex's "AOM 7.65.1 UI/UX 전면 재설계" report, priority P2 (the last 5 of 16 screens). No decompiled code, constant or string was used.
- Lines: product 226,718 → 226,853 physical lines before this entry (SLOC 182,555 → 182,659), 840 files: Window Tiling −29, System Tools +58, Activity +7, Focus +95, Settings +4. Tests 19,714 → 19,711: the appearance note's asserts follow it under the glass settings; none were added. See docs/design-7.68.md.

## [7.67.0] - 2026-12-15 — The redesign's eight P1 screens

- Workspace: the launcher field with the status beside it, whose menu holds Pause, All Tools and Insights; then three quick actions of one width in the user's order, with one accent and one keycap style (the tool's colour stays in the sidebar) and the rest as rows; recent work beside today's counts — the week's chart is Insights'. Now opens without the tool grids: View All Tools goes to All Tools, and View › Show Tool Groups brings them back.
- Launcher: the search scope is a menu at the end of the search line (⌃⇥ and ⌃⇧⇥ still step through it), so the results start right under the search; the footer no longer repeats the highlighted row's name. Menu bar panel: one row of the first quick actions as rounded keys, the tools as switch rows in one group (→ opens a tool's choices), Drop Shelf as the last row; Capture Modes left the tools (Capture Area is a quick action) and Displays moved into All Commands.
- Files: an empty shelf is one 84 pt line that grows into a row of files while something is dragged over it; the newest downloads sit at the left; favourites and tools are one quiet line each beside them; recent screenshots and Two-Pane are in Tools.
- Text Actions: under the preview only the bar's place, its names and, while the bar is on, when it shows; timing, the Copy fallback and the shortcut fold into More Options. With the bar off the preview is titled Example and one line says changes are saved.
- Folder Rules: a rule reads first in two lines (If, Then) with the items it matches right under them; Edit Rule and Test a File sit on that title instead of a tab row. Run Selected… always ends in a last look: how many items get each change, the names that clash on the way (numbered, as in Finder) and that each item is checked again first.
- Menu Bar: Shown, Hidden and Always Hidden are three short lanes, picture and name side by side at every width, so Always Hidden stays in view; the selected icon's moves and settings open under them; ⌥← and ⌥→ on the map move an icon one section. The page header no longer repeats the counts the map's brackets and the lanes give.
- Automation: the input is a filter menu beside the scope instead of a row of large buttons. The steps are one list in one group — a step inside an If or a group sits 20 pt in per level with a guide line, Then and Else are words — and the step inspector gives a nested step's path (If / Else › Else › Then).
- Source: Codex's "AOM 7.65.1 UI/UX 전면 재설계" report, priority P1 (8 of 16 screens; P2 follows). No decompiled code, constant or string was used.
- Lines: product 226,884 → 226,702 physical lines before this entry (SLOC 182,737 → 182,540), 840 files: launcher −33, quick panel −109, Files −14, Text Actions +32, Folder Rules +17, Menu Bar +13, Automation −33, Workspace −55. Tests 19,721 → 19,714: asserts on removed helpers went with them; none were added. See docs/design-7.67.md.

## [7.66.0] - 2026-12-15 — The redesign's first three screens: Clipboard, Capture, Audio

- Clipboard opens as a list with the selected item beside it, as Notes and Mail do. Each row leads with the source app's icon (the picture for an image, the colour for a colour, a lock for a hidden item), then the title over the kind and the source, and the time at the end. The list starts 294 pt wide. A saved Gallery choice stays; its cards' header is one neutral line with a 16 pt app icon instead of a band of the app's colour, so the content gets 12 pt more. Switching between the list and the gallery keeps the selected item in view.
- Capture's bar leads with Capture Area — its one filled button — then Window, Full Screen and More, which holds All-In-One, Scrolling, Text, QR Code and Measure Screen with their shortcuts. Record Screen sits plain at the bar's end until it records; then the red banner holds the time, Pause, Discard and Stop, and Stop keeps its width in a narrow window. A selection keeps Remove, Annotate, Save As… (or Show in Finder) and Copy, filled and last, at the bottom; Preview, Keep in History and Deselect All are in its menu. Pictures fit on a light well instead of the studio's dark mat.
- Audio: the system output is one line — the device as a menu, Mute, the volume and its figure; choosing another device in the menu changes the Mac's default as the device cards did, and those cards, which cut long names in the middle, are gone. Apps are a table by default: app, output (a menu that changes only that app), volume, options. Channels stays a choice and a saved one is kept. With App Audio off, the header says once that the settings are kept; the strips no longer each say "Saved". An app's Magic Boost preset moves from its row to its effects, beside a switch.
- Design: a selected object's ring is 2 pt, 1 pt outside its edge (3 pt, 4 pt outside before) — cards, the shelf, the filmstrip and the menu bar editor. DESIGN.md takes the redesign report's rules: a clip's source is its app icon, Capture Area is Capture's one filled button, Audio's apps are a table, a saved value is said once.
- Source: Codex's "AOM 7.65.1 UI/UX 전면 재설계" report, priority P0 (3 of 16 screens; P1 and P2 follow). It used the existing Ghidra analysis of 37 apps; no decompiled code, constant or string was used.
- Lines: product 226,853 → 226,884 physical lines (SLOC 182,725 → 182,737), 840 files: Clipboard +69, Capture −38, Audio −12, the selection ring +2, the version +10. Tests unchanged at 19,721 lines. See docs/design-7.66.md.

## [7.65.1] - 2026-12-15 — The 7.65 review's five problems

- Displays: changing two displays within 15 seconds no longer keeps the first one's change without asking. One card asks for both ("Keep These Display Settings?"), and Revert or the countdown takes each back to where it was before its first change. A mode that can't be read back after a change still has its way back.
- Capture History (⇧⌘6, the Capture menu, the action) opens the capture gallery in a window of its own. The main window keeps its page, and stays closed if it was closed. Pressed again while that window is in front, ⇧⌘6 closes it and returns to the app that was in front.
- Extract from ZIP: Clear clears every pick, including the ones a search hides, and the count says how many a search hides. The search field stays enabled while the archive is read, so it keeps the cursor the window opens with, and ⌘F (Edit › Find…) puts the cursor there.
- Presets: the committed preset store, the copy used when the preset file can't be read, now loads an action whose feature was removed (Start / Stop Meeting Recording, Mark Audio Glitch) as a notice naming it, as the preset file already did. Before, one such action failed the whole store. An import says how many actions became such notices.
- Audio diagnostics stay for the developer (halving report #4): ⌥ turns App Audio Mixer… in the status menu's More into Save Audio Event Log. It writes the last 200 audio events and the counters to `Application Support/AllOfMacOS/Diagnostics/audio-events-<time>.json` (0600) and shows the file in Finder. Nothing new is recorded.
- Lines: product 226,732 → 226,853 physical lines (SLOC 182,639 → 182,725), 840 files: +114 for the five fixes, +7 for the version. Tests unchanged at 19,721 lines.

## [7.65.0] - 2026-12-15 — One Compare window, one catalog, one design kit, 6,109 fewer lines

- Compare: files, folders and PDFs compare in one window, chosen at the top; two PDFs chosen as files turn the same window to PDFs. Folder and PDF comparison use the tool window layout — the sources and the primary action in the bar, the verdict as the focal line (halving report §5 #10).
- One catalog: the Setup Guide is a scope of Workspace's tool list beside All Tools and the groups, and the sidebar's ? opens it there; Welcome, What's New and the guide share one row and one permission row; the menu bar setup guide is one page; What's New lists 7.55 onward (#9).
- Capture: the shelf along the top edge is gone; Capture History opens Capture's gallery (#6).
- Removed, as chosen from the halving report: meeting recording — meeting alerts stay, and an automation step that recorded now says "“…” is no longer in All of MacOS" (#7); BetterTouchTool preset import — preset import opens AOM's JSON (#5); the audio trouble tools — glitch marks, advice, incident history, `audio-health.json`, control timings, the event-log poller and the incident ledger (#4); the manual performance and release-timing workflows and their scripts (#11).
- Design: one design kit. `AOMSection` replaces the 3.x `AOMSectionCard` (12 places; its symbol and tint were never drawn), `.aomPrimaryButton()` is the one spelling (83 places), and 144 raw text styles use `AOMFont` tokens. Words set at 10 pt — a value label, a picture's size line, the compact clip line, a world clock's city — rise to 11 pt; badges, glyphs and figures stay at 10. A HUD's glass buttons share one `GlassEffectContainer` (Text Capture, the macro recording bar), and back/forward pairs are one `ControlGroup` (Insights' period, PDF pages). Extract from ZIP uses the tool window layout: a system search field, picks and Extract To… in the bar, the archive as the focal line, the files in a card, progress and the result in the status line; no match shows `ContentUnavailableView.search`.
- Evidence: the Ghidra pseudo-code of 37 apps (558,609 functions; Ice, Thaw and AltTab, which are GPL, left out) was searched for public UI API names, counted per app. `GlassEffectContainer` (4 apps) and `ControlGroup` (2) were the gaps; most of the rest AOM already used under their SwiftUI names. App Intents (7 apps) needs an Xcode build step the SwiftPM build doesn't have. No decompiled code, constant or string was used.
- Lines: product 232,841 → 226,732 physical lines (SLOC 187,792 → 182,639), 849 → 840 files: −6,104 for the seven halving items, −16 for the design kit, +11 for the version; workflows and scripts −1,071. Tests 20,272 → 19,721 lines, removed with the features they covered; none added. 1,215 tests run in 13.7 s (run 49408468530); the UI snapshots pass in both appearances on the first attempt (run 49408550222). See docs/design-7.65.md.

## [7.64.0] - 2026-12-15 — A magnifier lens for presenting, 146 fewer lines

- Presenting: Magnifier Lens shows the screen under the pointer twice as large, in a circle that follows it — as big as the spotlight, set by "Spotlight and lens size". It is an automation action, a palette command and a button in Presenter settings, like Spotlight and Highlight Pointer; clicks pass through and Esc ends it. ScreenCaptureKit takes one picture at a time, at most 30 a second, with the drawing panels left out so the lens never shows itself; without Screen Recording it says so and stays off (Ghidra report §2 #9, Presentify's behaviour).
- Code (halving report, behaviour unchanged): one call sets up a file panel — `AOMFilePicker.open`/`save` set only what a caller passes and return the panel, which the caller runs as before; 61 panels (V4). `AOMMain.async` replaces 26 blocks of `DispatchQueue.main.async` around `MainActor.assumeIsolated`, and `AOMMain.now` three local copies that run at once on the main thread (S5). `AOMBitmap.context` replaces 25 three- to five-line `CGContext` calls; the annotation models the Quick Look extensions compile on their own keep theirs (S9, part).
- Lines: product 232,987 → 232,841 physical lines (SLOC 187,964 → 187,792), 848 → 849 files: +88 for the lens, −151 (V4), −53 (S5), −34 (S9), +4 for the version. Tests unchanged at 20,272 lines; one assert counts the lens among the 7.28 presenter actions (15 → 16). 1,244 tests run in 14.2 s (run 49352780074); the UI snapshots pass in both appearances on the first attempt (run 49352138045). No decompiled code, constant or string was used. See docs/design-7.64.md.

## [7.63.0] - 2026-12-15 — Smart Zoom follows typing, meeting notes stop with the call, link rules know where a link came from

- Capture: Suggest Smart Zooms also zooms in where you typed and scrolled, not only where you clicked. A recording keeps when and where — at the text caret when an app reports it, else the pointer — at most twice a second per kind and never the keys; ⌘ and ⌃ shortcuts aren't typing. A typing or scrolling scene lasts through 3-second pauses and follows the caret down a paragraph. The marks are an optional field of the cursor sidecar, so older recordings and click and dwell suggestions are unchanged (Ghidra report §2 #4, CleanShot X 5's behaviour).
- Meeting Notes: a recording stops two minutes after the last other app lets go of the microphone and says "Call Ended". An in-person meeting, where no other app used the microphone, records until you stop it. On by default; "Stop when the call ends" in Meeting Notes turns it off (#2).
- Link Router: a rule can take only the links opened from one app — "From" lists the running apps — and a rule with an app and no pattern takes all of that app's links. The app is read from the open request's sender (#3, Choosy's behaviour).
- Menu Bar: Undo beside "Moved … to …" puts the icon back in its old section, left of the icon that was right of it (#7).
- Also: Capture Text From Previous Area reads text from the last area again (#5); a snap zone's precise x, y, width and height take typed percentages (#6); a file's links show in Files — a link mark on a recent file and a Linked Items menu on recent and favourite rows (#10).
- Code: from the Ghidra API scan (37 apps; Ice, Thaw and AltTab, which are GPL, left out), three Accessibility walks ask once per element — the automation element search and the shortcut menu walk read their attributes together, and Click Hints reads children as a range, capped at 1,500. Direct `AXUIElementCopyAttributeValue` calls 23 → 19. One caret reader, `AOMAX.caretRect`, replaces the input source badge's and the snippet form's copies. Most of the other public APIs those apps use, AOM already did; a shared running-apps snapshot (#8) had nothing to save, as no call runs per frame.
- Lines: product 232,724 → 232,987 physical lines (SLOC 187,777 → 187,964), 848 files: +257 for the seven features, +9 for the batched reads, −16 for the caret reader, +13 for the version. Tests unchanged at 20,272 lines. 1,244 tests run in 12.9 s (run 49348046782); the UI snapshots pass in both appearances on the first attempt (run 49348053571). The decompiled apps were read only for which public APIs they call; no decompiled code, constant or string was used. See docs/design-7.63.md.

## [7.62.0] - 2026-12-14 — Connection errors say why, layouts say when they replace, 1,218 fewer lines

- Remote files and share uploads: a failed connection names its cause — offline, server not found, refused, the clock off — as AI providers and weather already did; 401/403, 429 and 5xx read as their reason (Ghidra report P1).
- Saved Windows: saving under a name already used reads "Replace Saved Layout" and says it replaced it; a removal that can't be stored keeps the layout and says so (N17).
- Text comparison: a superseded comparison of two big texts stops — AOM runs its own Myers pass, which checks between steps, where Swift's `difference(from:)` ran to the end (design-7.16 listed V15 as done, but only the LCS path stopped). The inline limit counts UTF-16 units, so Korean text isn't sent off three times sooner (N12/V15, U10).
- Folder rules: one read per PDF version — a second rule or folder asking for a PDF being read waits for that read instead of opening the file or recognizing the scan again (U12).
- Home: Recent Activity is built only when its card is drawn, and a run's line keeps its identity when a newer run arrives, so the list stops flickering (V12, N15/U14).
- Code (halving report, behaviour unchanged): 537 `.font`/`.foregroundStyle` pairs are one `.aomText` (V2); 319 comment lines that only said where code came from go; one AOMCore default gives raw-value enums their id, for 127 lines (S6); 65 pickers over a collection are one `AOMPicker` line (V1, part); 53 Accessibility reads go through AOMAX, which now also reads points, ranges and the focused element — direct `AXUIElementCopyAttributeValue` calls 81 → 23, and the macro recorder's frame read checks its types (S2, E003); 20 hand-written Bool settings are `@StoredFlag` (S1). The Quick Look extensions compile the shared raw-value id too.
- Lines: product 233,942 → 232,724 physical lines (SLOC 188,676 → 187,777), 847 → 848 files: −1,302 from the reductions, +74 for the six fixes, +10 for the version. Tests unchanged at 20,272 lines. 1,244 tests run in 12.0 s (run 49297059425); the UI snapshots pass in both appearances (run 49297065211). The Ghidra analysis was read for behaviour only; no decompiled code, constant or string was used. See docs/design-7.62.md.

## [7.61.0] - 2026-12-14 — Your scripts in the menu bar, display changes wait to be kept, choices act on what you saw

- Menu bar scripts: a script in `~/Library/Application Support/AllOfMacOS/Menu Bar Scripts` becomes a menu bar item once you approve it in Menu Bar › Scripts. Names follow SwiftBar's and xbar's plugins — `cpu.10s.sh` runs every ten seconds (ms, s, m, h or d), a name without one runs when it loads and on Refresh — so most of their plugins run as they are. A plugin that keeps running to stream its output is stopped after a minute and shows as failed; SwiftBar-only parameters such as `webview`, `md` and `ansi` are ignored. The first line printed is the title and the lines after `---` the menu, with `href`, `bash` and `param1…`, `terminal`, `refresh`, `checked`, `disabled`, `alternate`, `color`, `font`, `size`, `length`, `sfimage` and `image`. An edited script waits for a new approval, as the launcher's Script Commands do. A run has a minute; a failed one shows a warning sign and its last error line. Written from the published plugin format, not from either app's code.
- Displays: a resolution, refresh rate or HiDPI change — from the menu bar's display menu or System Tools — asks "Keep This Display Setting?" on the changed display and goes back by itself after 15 seconds. The card takes the keys: Return keeps, Esc reverts. A second change before the answer still returns to the first mode, choosing the first mode again closes the card, and a display that reconnected under the same number is left alone.
- The menu bar panel's mute glyph and the recording bar's pause glyph swap in place, as Control Center's do (opacity only under Reduce Motion).
- Line audit (Dot, Waves 11–21, the findings that came with a design only): a text action replaces or cuts only the selection it was made for; the shortcut conflict palette lists every automation and acts only on the list it showed, and runs nothing if the app quit while you chose; the snap zone editor saves only into the preset it opened on; deleting an activation group removes the automations its dialog counted; mic mute sets and reads back one device; Capture Text doesn't overwrite what you copied while it read; a click-through pin takes only ⌘T from other AOM windows; the connection map's Quit checks the process's start time; a recording menu item does what it said when the menu opened; arrow keys step the volume 5 % past 100 %; an action's summary shows "—" for a number past Int's range; Run Again goes through the first run's checks; Quick Entry reads 오전, 오후, 아침, 저녁, 밤, 새벽 and 낮 only as whole words, and a time of day alone makes no date.
- Code (Oracle function review, GPT): E029, E046, E021 and review 6's nine Accessibility reads through `AOMAX.attribute`; the weather item's macOS 27 press handling is shared with the script items; `DisplayControlService.setHiDPI`, which only the HiDPI item called, is gone; three AOMCore files that held only imports and comments since 7.27 are gone, their two overviews moved to the code they describe; `AOMLocalProxy.stopStarted` and `CaptureDragFiles.hasFiles`, kept for tests removed in 7.57–7.58, are gone.
- Lines: product 233,121 → 233,942 physical lines (SLOC 188,022 → 188,676), 848 → 847 files: +732 for the two features and the glyphs, +167 for the audit's fixes, −88 from the reductions, the empty files and the test-only functions, +10 for the version. Tests unchanged at 20,272 lines; eight lines of the weather press test call the shared presenter by its name. 1,244 tests run in 10.6 s (run 49290574854); the UI snapshots pass in both appearances on the first attempt (run 49287220698). See docs/design-7.61.md.

## [7.60.0] - 2026-12-14 — Approvals run what you saw, a new server syncs from scratch, the line audit is done

- Folder Rules: an approval acts only on the items its card showed. If more arrived for the same rule meanwhile, the card asks again.
- Files: two-way sync keeps its starting point per server. A connection pointed at another server, account or bucket syncs from scratch — it copies what each side lacks and deletes nothing — instead of reading the files missing there as deletions. A file saved again under its name shows its new thumbnail.
- Backups: a run in which a copy or move failed no longer lets old SafetyNet copies expire, and a link is replaced with one rename instead of delete-then-move.
- Records that can't be read are set aside, not overwritten: a day of time tracking or the HomePod incident history that fails to load is moved beside the original before anything new is saved.
- AI: after you switch providers, Ask Again sends only the question's words, not the attachments and records allowed for the first one. Opening a saved chat clears the records scope picked for the chat before.
- System Tools: Quit checks the process is still the one listed (same start time), and Focus quits an idle app only if it is the launch it measured. VPN Disconnect is confirmed from a fresh read, like Connect. Menu bar spacing says when it couldn't confirm the old values are back. A Free Up Space scan's result stays with the scan it was started from.
- Window switcher: a window list that arrives after another panel took over is dropped. When the window you picked closes, letting go returns you to where you were instead of switching to its neighbour, and the footer says why. No cached pictures once Screen Recording is off.
- Also: Delete… on a floating menu deletes the menu you right-clicked, as it was when asked. Locking 2FA Codes cancels a pending Touch ID request. The window picker keeps each cell's window while you search. The audio effect picker changes the effect only when you choose one. A new scene gets an automation only once it is saved. The Korean setup guide and the Scenes note no longer mention the Focus timer removed in 7.58.
- Line audit (Dot, Waves 15–21; with 7.59's Waves 01–14, all 263,448 lines in 1,081 files of 7.58 are read): 17 patches as written and 16 fixes for findings that came with a design only.
- Code: the selection overlay and the screen ruler share one capture and restore of the app in front (Oracle function review E049). The launcher footer registers no shortcuts (both callers passed false). The card surface keeps its one used style. Three files that held only imports and comments are gone.
- Lines: product 233,114 → 233,121 physical lines (SLOC 188,007 → 188,022), 851 → 848 files: −119 from the audit's patches, E049, the launcher footer and the card surface; +126 from the rest. Tests unchanged at 20,272 lines; three asserts compare menu bar spacing's new outcome. 1,244 tests run in 13.8 s (run 49240695307); the UI snapshots pass in both appearances on the first attempt (run 49240700166).

## [7.59.0] - 2026-12-14 — A failed archive keeps your file, Undo Delete brings back images, two outside audits applied

- Files: Archive writes the new archive beside the destination and moves it into place only when it is complete. A failed or cancelled archive used to empty, then delete, a file of the same name.
- Capture: Discard in the interrupted-recording prompt moves the takes to the Trash (it deleted whatever was at those paths then), and the prompt says so. A finished take leaves the recovery list only after Capture History has written the index that lists it.
- Clipboard: Undo Delete brings back images, files and other large items after the history was saved; saving had removed their stored data, so Undo restored an empty item.
- Automation: Paste Text run while another paste's text is still on the clipboard restores the clipboard from before the first one. Force Quit with no app named quits the app that was in front when it asked, not whatever was in front when you answered.
- Settings: a preset backup counts, and may push older ones out, only when its settings were saved with it.
- Line audit (Dot, Waves 01–14 of a line-by-line reading of 7.58, 159,966 of 263,448 lines): 54 fixes.
  - Late work can't act on a newer state: Clipboard's follow-up polls and Studio copies, link card previews, Free Times, the sleep timer, Media Convert's progress and results.
  - Conversions write into a private staging folder and finish with an exclusive rename, never over an existing file. Capture History's orphan sweep runs only after its index was read. Cleanup moves to the Trash only the item you reviewed (same device, inode, type and creation time). The Drop Shelf no longer treats a vanished selection as every item. A capture keeps the display you picked.
  - An exact volume asked for while the output is muted stays exact after it unmutes; fn taps always send their key-up; Esc in App Audio's mixer only closes the mixer; Stop Recording in the menu only stops.
  - Pinboard drag-move is one Undo step, a recipe's loop card shows its real count, Reveal in Finder follows the latest export, Compare reads files with a size limit, OCR debug output is DEBUG-only and leaves out the text, and the Ulanzi raw message log is gone.
- Code (Oracle function review of 7.57, GPT): 30 groups of parallel switches over the same cases are one table each (every label and symbol unchanged); 29 stored on/off settings share one property wrapper with the same keys and defaults; annotation Undo keeps one stack of snapshots instead of four; the audio device caches are one, with a generation so a read that raced a change can't refill it; display configuration is one helper; the private Accessibility copies call AOMAX; 26 plain-text copies call one function.
- Design kit, step 1 toward a separate UI module: window layout drawing, the launcher's surface, shortcut key caps and the settings categories left the kit's files. No change in behaviour.
- CI: AOMMain counts as product code, renames are checked on both sides, the DMG step doesn't sleep after its last try, snapshot runs need every PNG with its JSON and the menu bar samples, and timing or publish failures fail the run.
- Lines: product 233,591 → 233,114 physical lines (SLOC 188,549 → 188,007): −588 from the function review, +92 from the audit fixes, +19 from the design kit move and What's New. Tests 20,284 → 20,272: one empty test class; the audit's two new regression tests were left out. 1,244 tests run in 15.6 s (run 49235879832); the UI snapshots pass in both appearances (run 49235884310, the light job on its second attempt after one runner left the six tool windows undrawn).

## [7.58.0] - 2026-12-14 — Focus without the session timer, one-time migrations gone, a shorter test run

- Focus: the Pomodoro session timer is gone — its countdown in the menu bar, its menu bar item, the session log, the Shortcuts it ran at the start and end, and the session controls on the Focus page. Focus keeps quitting apps you left idle, saving memory, eye and stand breaks, the HUD and dimming.
- Migrations: code that moved data from layouts older than this Mac's is gone, each checked here first (flag set, old file absent): the time-tracking folder move, AirPlay Direct's and the sound-source model's one-time moves, clipboard v1/v2 readers and the 7.27 password-manager exclusion, the paste log's legacy file, the Drop Shelf's `shelf.json`, gesture statistics from before the snapshot file, the menu bar shelf's pre-7.6 pin keys and the launch check for builds without the instance lease.
- Code: one `#available(macOS 14.0, *)` that the deployment target already guarantees; the menu bar's status items are the main icon and the microphone; the panel preview has no Focus cell; Focus is a Form page.
- Tests: 217 tests are gone — checks that read source files, pinned design-token values or waited. The suite runs 1,244 tests in 13.6 s (run 49213815864); 7.57 ran 1,480 in 48.6 s. DESIGN.md's rules stay as design rules; the run-time checks for sidebar contrast, scroll bars and the panel's placement remain.
- Lines: product 236,175 → 233,587 physical lines; tests 24,151 → 20,284 (docs/design-7.58.md).

## [7.57.0] - 2026-12-14 — One family of colours, the app compiled once for the tests

- Colours: every tool's colour now has the same lightness and strength in each appearance (OKLCH), so no mark shouts over its neighbours. On the sidebar they keep 3.2–3.6:1 in Light and 4.6–5.0:1 in Dark (7.56's Clipboard orange was 2.0:1 in Light; Automation, Workspace and Activity were under 3:1 in Dark), 5.6:1 and 8.2:1 with Increase Contrast. None is a status colour any more: Clipboard was the warning orange itself, Folder Rules sat by the success green and Audio by the danger red. The tools are orchid, coral, gold, blue, emerald, rose, periwinkle, cyan, fuchsia and teal; Menu Bar lavender and Activity slate stay quieter.
- Menu bar panel: never wider than its screen less 8 pt a side, so it never starts left of the screen; with no screen to measure it is centred under its icon.
- Build: the app is a library and the executable one line that starts it. As an executable target, every test build compiled the whole app twice — the executable and a testable copy — and every edit to an app file rebuilt both. On one runner (run 49195389288): a clean test build 573 → 319 s (two of each), a comment in a page 80 → 41 s, a new member in AOMCore 460 → 271 s. The release build already compiled the app once; its pair on that runner (1,394 s first, 1,072 s second) is within the second build's known head start, so it is not counted. The release compiler cache follows the new layout (`Release/AllOfMacOS-t.build`, checked in that run).
- Build: the release optimiser spent 8.7 s of the app's serial optimisation time on the 30-line function that installs the app's hooks once at launch; it is no longer optimised.
- Code: the Folder Rules queue's values (approvals, requests, activity, memory, a pass's input) are checked Sendable instead of unchecked; six unused lines are gone; two more test classes share the source reader.
- Lines: measured in docs/design-7.57.md. 217,779 lines of code; clones are 1.7–3.9 % and mostly tables, and 6 of Periphery's 172 unused findings were dead. Cutting much more means removing features.
- Tests: 101 tests are gone (1,131 lines): checks that only read a source file's text outside the rules DESIGN.md says the tests hold, a benchmark with no limit, a check that started a Python web server, and one that searched every file for code removed in 7.37. The storage scan's test walks 1,000 files instead of 10,000. The suite now runs 1,480 tests in 48.6 s (run 49198373231); before the cut the same runner type took 68.7 s for 1,581 (run 49196411208), and 7.56 80.3 s. Behaviour tests, the design rules and the security checks stay. The test job is not on the release's path: it runs beside the signed build, which is the 29 minutes.
- Tests: AOM757Tests resolves the colours as macOS draws them (contrast on the sidebar, one lightness, neighbours apart, no status colour) and checks the panel's width on a narrow screen. It caught the first Dark coral sitting 0.044 from macOS 26's darker orange.
- Source: the integrated audit of 7.55.0 (2026-12-14): F01 Sendable, F05 panel width, F07 `try!` and `fatalError` (all constant patterns or unused `init(coder:)`, none reached by input).

## [7.56.0] - 2026-12-14 — Closing panels let go at once, scroll bars follow your setting, the panel under its icon

- Floating windows close at once: a closing panel is ordered out and macOS fades it as a utility window, so the click or key right after closing reaches the window behind. 7.55 faded it over 0.12 s while it still took clicks and keys. Work that waits for the window to be gone runs after the fade and skips a window shown again. The automation conflict palette, which 7.55 listed but only faded in, now leaves the same way.
- Scroll bars follow System Settings › Appearance › Show scroll bars. With "Always", lists, settings pages, the launcher, the menu bar panel, Clipboard's text editor and the zoomable canvases keep their scroll bars; 7.54 replaced them with thin overlay bars or none, whatever the setting. "Automatically" and "When scrolling" look as before. Horizontal strips (toolbars, chips, thumbnails, Clipboard's shelf) show no bar either way: one would cover half their row, and they fade at their ends.
- A list's scroll styling stays in its own scroll view. It took the nearest scroll view it could find, including one around it or beside it, so a nested list could restyle the list it sat in.
- Menu bar panel: it opens on the display of its icon (it fell back to the key window's display); its height is measured from the icon down, so with a hidden menu bar it no longer runs into the top edge; it closes when a display is added, removed or rearranged; and the icon stays highlighted while it is open, as Control Center's does.
- HUDs, panels and sheets open on the display under the pointer. 32 places had their own lookup that fell back to the key window's display, and five (What's New, Folder Rules approvals, Large Type, pinned screenshots, App Audio's mixer) used that display outright.
- Tests: 7.55's fade checks read source text. 7.56's drive real windows: a closing window lets input go at once, clean-up waits for the fade, the scroll-bar rule, nested and neighbouring scroll views, and the panel's room measured from its icon.
- Build: the two slowest functions to type-check, the menu bar layout editor's lane strip (4.4 s) and Workspace's command columns (3.0 s), now take 0.18 s and under 0.15 s, measured on a runner about 1.65 times slower overall: about 7 s less in every release compile, which type-checks on one core. Display's tile and Clipboard's tally got the same treatment without a change the runners can show. CI type-checks the helpers and extensions side by side (57 s one after another, 41 s side by side, in this release's CI runs), and the release builds the WebP codec with the other helpers while the app compiles instead of in a 26 s step before it. The release compile is still set by optimising the 195,000-line app module on one core (docs/design-7.32.md §6); splitting it further remains the lever.
- Code: 22 unused declarations, 16 unused imports and three features only the tests still called (the black display plate retired in 7.39, the weather status title that AOMMenuBarStatus replaced, selected-display-first ordering) are gone, and one pointer-display lookup replaces 32 copies. The app and AOMCore lost 312 lines and gained 250 with the fixes above (62 fewer); the tests grew 99 lines (behaviour tests in place of source checks). Periphery's other findings are equality keys, settings observed to redraw, test hooks and sources the helpers compile (Periphery 3.8: 743 findings before, 702 after).
- Source: an outside review of the installed 7.55.0 (2026-12-14), each finding checked in the code first. Its Folder Rules concurrency finding was already fixed in 7.55.0 (c6d6f7f7).

## [7.55.0] - 2026-12-13 — Panels fade in and out, the menu bar panel grows smoothly, faster UI-only builds

- Floating windows come and go with a short fade (0.16 s in, 0.12 s out): the menu bar panel, What's New, the window switcher, the shortcut sheet, Large Type, Folder Rules approvals, the automation conflict palette, the macro recorder's bar and Clipboard's editor. They had popped in and vanished at once. With Reduce Motion the fade is shorter; the recording bar and scrolling capture still hide at once, so the fade never lands in a capture.
- The menu bar panel's height eases over 0.2 s when a tool's choices open or a session appears; it had jumped. Reduce Motion keeps the jump.
- Build: the Files and Folder Rules services (21 files, about 6,900 lines) moved from the app into AOMCore, so a release that changes only screens reuses them. Measured on CI, that rebuild went from about 1,100 s to about 910 s; clean and debug builds are unchanged within the runners' noise. A release page benchmark against 7.54.1 found no slower page (Files and Folder Rules revisits +0.8 % and +2.3 %, within noise), and the six Folder Rules values handed to the rule queue are marked Sendable, clearing the move's eight warnings (docs/AOM-Core-Split-Experiment.md).
- Source: DeepSeek's binary analysis of 23 utility apps (Oracle, 2026-12-13). Its other shared rules — keyboard-only focus rings, monospaced figures, Undo toasts, click-through HUDs, hidden menu bar sections, ⌘1–9 in Clipboard, rule previews — were already in the app.

## [7.54.1] - 2026-12-13 — The panel's keys follow its tiles, Retry shows, the system volume slider

- Menu bar panel keys: ↑ and ↓ move down and up a column of tiles (they went through the tiles in reading order, so ↓ from the top left went top right), ← and → move along a row, and → at the right edge opens a tool's choices. The Drop Shelf is one of the stops; the keys skipped it.
- When saving copies stops, Retry or Settings… shows on the Save Copies tile; it was only the tile's icon. Snap's Accessibility step shows the same way.
- Sound: the volume is the system slider again inside the Sound card. The drawn bar set the level where the pointer went down, so a click on the knob at 100 % gave about 95 %, and it took no arrow keys.
- The panel is shorter (it had grown from 568 to 639 points): tighter tiles, quick buttons and gaps.
- Code: six view components no screen used are gone, the eighteen floating windows share one setup, and twenty-two test classes share one source reader (about 440 lines fewer, no feature removed).

## [7.54.0] - 2026-12-13 — A menu bar panel like Control Center

- Menu bar panel: tools are now tiles, two to a row. A tile's round badge is its switch and fills with the accent colour while the tool is on. Its name opens its choices, and ↑ ↓, Return and → work as before. The Drop Shelf is a tile next to them.
- Sound has its own card: the output to switch to, the mixer, and a wide volume bar you can drag anywhere. VoiceOver can adjust it in steps. Notes about a failed switch or a stopped drag still appear in the card.
- Quick actions are round buttons over their names, in a card like the other sections. The Panel and Menu editor previews draw the same buttons.
- The header shows the app's icon and its state, and Arrange and Settings are round buttons next to the main switch. A running recording or muted microphone shows a filled status badge.
- Launcher and sidebars: icons whose names end in "filled" no longer disappear. Tile Window Left Half, Right Half and Dim Behind Front Window had shown a blank space where their icons belong.
- Edges: the launcher, the menu bar panel, Clipboard, What's New, the recording and text bars, pins and the other floating panels no longer show black square corners around their rounded shape. Since macOS 26 the system draws a borderless window's shadow as a thin line around its rectangle. These panels now draw a soft rim of their own instead.
- Scroll bars: the launcher's results, the menu bar panel and their other lists use a thin scroll bar that appears only while you scroll, even with a mouse connected or "Show scroll bars: Always" on. Strips that should have no scroll bar (thumbnails, chips, toolbars) no longer show a thick one with a mouse connected.
- The disk review, process and batch rename lists, and Text Capture's text, sit in rounded wells instead of square frames.

## [7.53.8] - 2026-12-13 — Arrow keys in Workspace search, readable hints, and updates that say what happened

- Workspace: in the search field, ↑ and ↓ choose a tool and Return opens it. Esc clears the choice, then the search, then leaves the field, and none of these keys act while Korean input is still composing. Quick actions that open a panel show an arrow, and the Tools count says how many are ready and what it includes.
- Setup Guide and the menu bar panel's search take ⌘Space, "cmd+space" or "런처 단축키" straight to Settings › Shortcuts.
- Menu bar panel: a pinned action is hidden only while its own live session row is showing, so a renamed scene called "Stop & Save" stays. Switching the sound output says it is switching. If the switch fails, the panel names the output still in use, and outputs with the same name are numbered. A volume drag that stopped because the output changed says so in the panel.
- Menu Bar map: when the icons scroll, the three lane names and their counts stay readable and jump to their lane.
- Hints, status lines and Convert Media's progress use the guide ink. In light mode their contrast rises from 1.8–3.9:1 to about 6:1.
- System Tools: pinning every Battery & Power tool no longer hides the battery and sensor cards, and a search of only spaces counts as no search.
- Convert Media: a file that succeeds on retry is no longer also counted as failed.
- What's New covers releases up to this one again; it had stopped at 7.45. An update with nothing new no longer marks the notes as read. They count as seen once you close the panel, and Help › What's New opens them again.
- The update script reports installing, launching and running as separate steps. It says UPDATED only once the new version is running, and otherwise says where the previous copy is.

## [7.53.7] - 2026-12-13 — "On" means it works, and Replace checks again before the Trash

- Workspace and the menu bar panel: Clipboard History that is off in Settings shows "History off", with a Settings button, and isn't counted as on. Drag to Snap counts as on only when a snap area is enabled and AOM is listening. Otherwise it says "No area enabled" or "Not listening".
- Files: Replace checks the item in the destination again just before moving it to the Trash. If it changed while the new copy was being prepared, nothing is replaced. A file put in a source's place after you chose it is no longer moved or copied, and Try Again uses it as it is now. If a prepared item can't be put back, the row says where it was kept and offers Show in Finder.
- Capture: a saved file counts only if it is the same file that was saved. A different file under the same name, an empty file, a folder, or a disk that isn't connected shows "Check file", and removing the capture warns that it may be the last copy. Saved-file states are read again when AOM comes to the front.
- Automation: the recipe shows the steps inside Repeat, Cycle and Toggle On/Off, as well as If and Group. The last run's result appears once, for the whole run, instead of a tick on every step, including the If branch that didn't run.
- Menu bar volume: a drag stays on the output it started on. If another output becomes current mid-drag (AirPods connecting), the drag stops instead of changing the new output's volume.
- Convert Media: Clear can't empty the list while files convert, and each result goes to its own file even if the list changed. Files that failed get a "Retry N Failed" button, and Convert no longer retries them along with new files.

## [7.53.6] - 2026-12-13 — Approvals run only what they showed, and nothing claims success early

- Folder Rules: the approval card lists every step the rule will take, not only the first one that asks. A rule with more than one step that can't be taken back asks to run all of them. If the rule is edited while its question waits, the question is withdrawn and asked again with the new steps; an old card can no longer approve the edited rule.
- Launcher: when the panel appears before its search field takes the keyboard, it keeps what you type for up to another second and puts it in once the field is ready. If the field still isn't ready, the Launcher says your typing didn't go in, instead of showing an empty search as if nothing happened. Keys are never sent back to the app behind.
- Capture: a saved capture whose file was deleted in Finder is marked “File missing”, counts as unsaved, and can be saved again. Removing it warns that history holds the last copy, and the warning is checked again when you confirm.
- Files: Replace prepares the new copy next to the old file before moving the old one to the Trash. If the copy fails (a full disk or an unreadable file) the original stays where it was. A failed transfer can now be closed from the list.
- Clipboard: Erase History says “erased” only once the encrypted history has been written. If saving is slow, it says the change isn't saved yet.
- Quick AI: when the latest question is stopped or fails, Return offers Ask Again and Edit Question. It no longer pastes the answer to an earlier question.

## [7.53.5] - 2026-12-13 — Quit no longer hangs on a keychain prompt

- Quitting AOM no longer hangs when macOS is still asking for permission to use AOM's clipboard key in the keychain, for example while the Mac is locked. AOM waits a few seconds for clipboard history to finish saving, then quits.

## [7.53.4] - 2026-12-13 — Kill Process takes only a deliberate second Return

- Kill Process force quits only on a second ordinary Return: one pressed again after the first was let go, with no ⇧, ⌃, ⌥ or ⌘ held. A Return that is held down, repeats, or finishes Korean (or other) input in the search field leaves the process running and the question up.
- The question and its answer no longer change the Launcher while it is still drawing, which SwiftUI reported as undefined behaviour.

## [7.53.3] - 2026-12-13 — Kill Process keeps its question on the right row

- A Kill Process question now stays with the process it names. When the list refreshes and reorders, the selection follows that process, and if the selected row ever stops being that process the question is withdrawn, so a second Return can only end the process you were asked about.

## [7.53.2] - 2026-12-13 — Kill Process asks first, Tab opens AI

- Kill Process asks before it force quits. The first Return, click or footer button names the process and its PID and warns that unsaved work is lost; a second, separate press on the same process ends it. Esc, a new search, another selection, closing the Launcher or the process ending on its own withdraws the question, and holding Return down never confirms it.
- Tab in the Launcher's search field opens an AI draft even when the field is empty, bringing along anything typed. Only Return sends it, and Esc returns to the search. Shift-Tab, Korean composition and keyboard navigation for accessibility keep their usual behaviour.

## [7.53.1] - 2026-12-13 — Launcher keys typed while it opens

- Characters typed while the Launcher opens go into its search field, in order, and only once the field is ready. Return, Tab and arrow keys typed in that moment are ignored, so they never run or select a result you have not seen.
- If the search field is not ready when the Launcher appears, what was typed is discarded rather than sent anywhere else.

## [7.53.0] - 2026-12-13 — A launcher that takes typing, a lighter Workspace

- The Launcher takes the keyboard as soon as its shortcut is pressed, without bringing AOM forward. Keys typed while it opens go into the search field, and it no longer closes on its own when the Mac is busy.
- Workspace redraws only when what it shows changes. A paused clipboard history or a screen recording no longer rebuilds the whole page every second, and a long clipboard history no longer slows it down.
- Feature windows, alerts and Settings open on their own, without bringing up the main window. Clicking the Dock icon shows the main window once instead of opening another.
- Settings are grouped by task with Back and Forward. Workspace, the Launcher and the menu bar panel can be searched and driven from the keyboard, and the menu bar keeps icons clear of the notch.
- Folder and text actions preview their result before they run. Uninstall recognizes a copy of an app running from another location, and Clipboard MCP says why it is not listening.

## [7.52.0] - 2026-12-12 — Shortcuts, window tiling and media controls

- Settings search opens the matching shortcut and lets you return to the selected result. Welcome and Permissions show which setup steps remain.
- Window Tiling shows display profiles, drop areas and destinations. Undo a supported snap from Window Tiling without taking over the document’s Undo command.
- Capture adds an Unsaved filter and protects newer edits during export. Clipboard separates search recovery from filters, and Files brings Two-Pane to the header.
- Audio separates Mac output from app routing and highlights missing devices. Display controls keep brightness drafts with the selected monitor.

## [7.51.0] - 2026-12-12 — Launcher focus, Workspace and Menu Bar

- The Launcher checks that its search field has keyboard focus when opened from a global shortcut or reopened. Shortcut hints follow the registered shortcut.
- Workspace separates commands that run immediately from links that open a tool. Menu Bar brings live controls and icon placement into view.
- Quick Entry protects newer drafts while saving and keeps the working shortcut if a replacement is unavailable.
- Clipboard separates retrying a read from replacing an unreadable archive. Two-Pane Browser protects selected source folders during replacement.
- Monitor writes finish only once after a driver failure. Mouse navigation replaces a side click only when the original click can be suppressed.

## [7.50.0] - 2026-12-12 — Browser navigation, Paste Stack and display controls

- Choose native mouse clicks or the Back and Forward keyboard shortcuts separately for Chrome and Safari. Check whether an automation already uses those buttons.
- Paste Stack shows progress and lets you reorder, skip or put back an item. Using Command-V for the stack is optional.
- Capture shows how many results match each filter. Reveal all matches without clearing the search.
- Menu Bar shows icons that may be obscured or off screen and flags incomplete scans. Open Menu checks that the selected icon has one identifiable target.
- Select a display from the desktop layout and compare the current brightness with your proposed change. Refreshing another monitor no longer discards a pending adjustment.

## [7.49.0] - 2026-12-12 — Ask AI by Tab and safer actions

- Press Tab from a launcher search to open an Ask AI draft. The query is sent only when you submit it.
- Settings prioritizes more relevant matches and supports keyboard navigation. Launcher shortcut conflicts and permission checks are clearer in setup.
- Clipboard deletions and Undo target the reviewed items. Files rechecks destinations before replacing anything. Automation records into the preset and trigger that started the recording.
- Window snap previews track the correct display, input source feedback stays on the intended screen, audio status handles device disconnects and HomePod incidents better, and menu bar keyboard selection follows the current icon.

## [7.48.0] - 2026-12-12 — Workspace, Capture, and Clipboard

- Workspace leads with the command field, keeps sessions accessible, and adapts tool cards to compact windows. Settings and the sidebar use shorter search prompts.
- Capture opens with capture controls and a gallery, with selection-safe batch actions and a clearer preview.
- Clipboard Studio adds board search, guarded previews, and drag-to-pin while keeping concealed content protected.
- The standalone macOS 27 weather item handles a second click as a dismiss action.

## [7.47.1] - 2026-12-12 — The Launcher receives typing when opened by shortcut

- **Launcher:** the global shortcut brings the Launcher into keyboard focus before showing it, including when reopening a retained window. It returns focus to the previous app when dismissed. Normal text entry and input methods stay in the search field.
- **Settings:** searching for `cmd+space`, `⌘Space` or the equivalent shortcut name goes straight to Launcher shortcut. The user's chosen launcher binding is unchanged.
- **Files:** on macOS 26 and later, dragging a selected row in the Two-Pane Browser carries the pane's selected files. Dragging an unselected row carries only that file. Existing transfer confirmations and the older macOS multi-file buttons remain unchanged.

## [7.47.0] - 2026-12-12 — Search scopes, clipboard navigation and editable mouse inputs

- **Launcher** filters a search by app, command, file or automation. Use Control-Tab and Control-Shift-Tab to switch sources without retyping. Command-Space is available in shortcut settings. The current shortcut stays active if registration fails.
- **Clipboard** filters history by app and date, moves between cards with the arrow keys, and supports dragging visible items out of the board. Concealed items keep their titles hidden in the shelf.
- **Automation** lets you change a mouse button, gesture and modifiers on an existing rule. Search can combine an app name with an action inside a branch. New rules open in the editor.
- **Files** shows transfer destinations and failures and preserves pending transfers when trimming history. Workspace brings pinned commands and shortcuts into view.
- **Back and Forward** allow the window under the pointer to gain focus during lookup while still rejecting another window or app.
- **Build** validates Swift Build intermediates separately from signed products. Helper checks run alongside release compilation. The DMG and crash symbols are packaged in parallel.

## [7.46.0] - 2026-12-12 — A clearer workspace, quieter tools and visible keyboard focus

### Screens

- **Workspace and sidebar** put search and everyday actions first. The sidebar uses symbols without boxed backgrounds, and tool pages use quieter headers and clearer groups.
- **Clipboard and Files** give clip previews more room, sharpen the dual-pane file rows and add a path bar. **Capture** and **Launcher** show keyboard focus when navigating by key; the Capture library keeps a keyboard-selected item in view.
- **Audio, menu bar, Automation, Window Tiling and Focus** use controls and layouts suited to each tool rather than repeating the same card layout.

### Fixed

- **Mouse Back and Forward** verify the intended window before sending the action. If focus changed or the window cannot be verified, the action is not sent to another window.
- **Double-press automations** only run a double-press release or hold after the second key press. Editing an automation without an enabled value preserves its existing state.
- **Clipboard and capture history** finish outstanding saves when AOM quits; interrupted capture restores desktop icons. A microphone change ends dictation with an explanation.

## [7.45.0] - 2026-12-12 — Live menu bar stats and a searchable Setup Guide

### Screens

- **System Stats** lets you show CPU usage, memory usage, both percentages or network download and upload speeds beside the AOM icon. Choose a reading in Menu Bar › System Stats or Settings › Menu Bar. Turn it off to restore your previous pinned item. Readings refresh every two seconds while visible and work with icon hiding turned off.
- **Setup Guide** opens from the sidebar and both Workspace views. Search 16 tasks in English or Korean, read the next step and open the right pane. Try “iStat Menus” or “속도” for live stats. Opening a destination leaves its switches unchanged.
- **Menu Bar** puts System Stats, panel customization, icon layout and Settings in the panel’s Set Up menu. The guide’s display shortcut clears any previous System Tools search so the display controls are visible.
- **Settings** adds short descriptions and search suggestions. Everyday phrases such as “Show CPU and RAM” and “Hide icons” lead to the relevant controls.

## [7.44.0] - 2026-12-12 — A simpler Launcher, clearer tools and focused UI checks

### Screens

- **Launcher**: a short search prompt, quieter rows and one column by default leave room for the results. Open the preview only when needed; the footer follows the selected action. Plain Tab does not send a search to AI.
- **Workspace**: keep everyday destinations beside the launcher when they fit, move Quick Actions up beside recent work on laptop-width windows, and give the tool names room before their charts. Active Sessions gives Focus and clipboard pauses their remaining time. Needs Attention is for repairs; dismissed suggestions can be restored from View.
- **Menu Bar**: distinguish Hidden from Always Hidden with their own reveal instructions, show scanning and partial results as separate states, and put arranging icons and customizing the AOM panel on separate routes. Keyboard selection follows the visible module and command rows. System icons show names like Battery or Clock, not their shared process name.
- **Displays**: show logical size, rendered size and refresh rate separately for the selected display. Brightness exposes the control path and a draft that can be reverted before applying. A changed display or brightness reading invalidates the draft. Picture in Picture names the source display.

### Safety and Accessibility

- **Launcher Uninstall**: review the app and its checked support files before opening a separate confirmation. Cancel is the default and a held Return cannot advance the review. Nothing queues a move while the scan is running.
- **Capture Studio**: review the exact capture or history set before removing it. Unsaved captures and kept items are identified, and a changed target cancels the operation. Saved files are not deleted. The filmstrip announces the time and position of each capture. Unsaved screenshots offer Save As before they are removed.
- **Files**: VoiceOver no longer offers Open or Quick Look for a missing Drop Shelf file. Favorites still offer Relink. The header distinguishes a manually opened Drop Shelf from a disabled Files module.

### Build and Verification

- Snapshot runs can select the changed pages and auxiliary windows, or run a small smoke check. Global or unknown changes still get the full matrix.
- Official releases keep full tests and package verification. The signed build records separate timings and can reuse compatible SwiftPM compiler intermediates from trusted main; it makes a fresh signed app and DMG.

## [7.43.2] - 2026-12-12 — Clipboard filters by name, Focus shows when it ends, the processor's low and peak

### Screens

- **Clipboard**: the type filters are a scope bar that keeps every name (a second line when the page is narrow) instead of ten glyphs; New Pinboard stays outside the scrolling board list; the match count and Clear Filters appear while a search or filter narrows the library, and clearing keeps the current pinboard (a board is a place, not a filter). An empty filter result says so ("No Items of This Type") instead of "Pinboard Is Empty"; Resume History shows only when there is history.
- **Focus**: before Start, the length picker sits above the timer and a preview shows when the focus and the following break (or long break) would end, projected on a copy of the timer, so a cycle reset or a pending long break is respected and nothing starts. Focus-only plans show "25 min" instead of "25m / 5m".
- **System Tools**: the processor chart's header shows its low and peak over the samples it has ("with gaps" when readings are missing, never counted as zero); the category bar wraps to keep names; memory and disk drop the empty chart-high frame.

## [7.43.1] - 2026-12-12 — A calmer menu bar panel, Capture leaves the main window alone, Uninstall in two Returns

### Screens

- **The menu bar panel, rebuilt** (Oracle report "AOM 7.21 상용앱 역공학" §5.4, with Control Center, iStat Menus and Raycast): one large switch on top beside the status, the search, what is running on the first rows, the quick starts and pinned actions as one grid of round buttons (two rows, then More), the sound output and the Drop Shelf as one group (per-app volume and the mixer moved into the output's menu), then the tools as one column — a 24 pt mark, the name, its state and its switch. Every row has the same height and mark; colour is only on a mark that is on (the accent) or running (its status), never a tool's identity colour. 396 → 360 pt wide. The battery row takes the same mark.

### Fixed

- **Capture brought the main window up**: the capture overlay activated AOM, and macOS raised the main window with the activation, which lands after the call returns — after the window had been put back. It now goes back when the activation lands (and twice more for SwiftUI), the selection is key before AOM activates, and after a capture the app it was taken over gets the keyboard back unless AOM opened a window for it (the editor, a save panel); before, the keyboard went to the main window hidden behind that app.

### Launcher

- **Uninstall App in two Returns**: Return on an app (Uninstall…), then Return on the first row, Move to Trash, and the app and the leftovers ticked by default go to the Trash — no ⌘K, no dialog; Finder's Put Back restores them. A Return during the check or the scan moves it when they end; an open app is asked to quit the normal way first. The leftovers can still be ticked and unticked below the first row.

## [7.43.0] - 2026-12-12 — Workspace, the menu bar and connected displays

### Screens

- Workspace puts Displays, Mixer, Menu Bar and Shortcuts beside the launcher. Use View to fold the tool groups, hide recent activity or keep tools in one column. Small tiles keep the tool name ahead of the unit and chart. Drag snapping and title-bar swipes have separate labels.
- Menu Bar has direct section tabs and named icons. Select an icon to see its actions under the map. The layout scan no longer stops at 90 processes and reports unfinished reads. Restore Default is a draft until Apply, and the preview and panel share their quick-action order.
- System Tools › Display has a card per screen with points, pixels, refresh rate, brightness and controls. Displays also opens from the panel footer. Picture in Picture previews one physical screen in a floating, resizable window. It excludes AOM windows and audio. Use Stop Preview in Display when Click Through is on.
- Activity shows the date range, partial periods and the event limit. Audio distinguishes saved channels from live output. Settings finds category names and uses the same capture history choices as Capture.
- Short windows put the launcher and the engine on one line. Focus presets include minutes, Text Actions marks inactive controls and Folder Rules keeps one preview action.

### Fixed

- Changing the front app opens a fresh launcher session. The compact launcher's actual window follows its content height.
- Timed Mute leaves manual mutes alone and no longer writes over a volume adjustment with delayed fade steps.
- The clipboard shelf offers recovery for an unreadable archive. The shelf and Studio share one pause timer. Reset Preferences discards stale slider values.

- Esc in another app no longer ends a recording. Timed region captures use the same delay path.
- Edited clipboard items retain their expiry and single-use policy. The panel drops stale paste targets and checks the pasteboard before suggesting a manual paste.
- Move Down advances one place and Quick Look requires a valid selection. Display mode changes check configuration errors and keep fractional refresh rates distinct.

## [7.42.3] - 2026-12-11 — A pinned window doesn't take the launcher's typing or the mouse's Back

### Fixed

- **The launcher took the typing over a pinned window**: with KakaoTalk pinned, the launcher showed and the keys went to KakaoTalk. Pins activate on hover (the default), and that could bring the pinned app forward while the launcher was up. Now no AOM overlay (the launcher, the menu bar panel, the shelves, the switcher) lets a hover activate a pin, the launcher floats one level above pins, and over a pinned window's app it makes AOM active so the keys come to it.
- **The mouse's Back (⌘[) went to the pinned app**: the UGREEN side button's Back ran every time, but its ⌘[ went to whatever app was in front, and the cursor crossing the pinned window on its way had left KakaoTalk there; the keyboard's ⌘[, pressed with the browser in front, worked. A hover that only passed over a pin now gives the front app back when the cursor leaves; a click or a key inside the pin keeps its app in front as before.

## [7.42.2] - 2026-12-11 — What is running beside AOM's icon, a panel that shows its order, and keys that do what the screen shows

From the 7.42.1 menu bar and shortcuts report: its three decisions and the findings N01–N08 that go with them.

### Menu bar

- **One running state and one chosen value beside AOM's icon**: idle, the icon stands alone. Recording adds "REC 04m" ("REC ❚❚" when paused), then in this order a muted microphone, paused gestures, the next meeting and Focus ("18m"); when the one on top ends, the next that still holds shows again. A state that has its own menu bar item (Focus's countdown, the meeting countdown, the muted-mic icon) isn't repeated. Settings › Menu Bar › AOM Menu adds Show what is running (on) and Always show: nothing, the weather (the same switch as Weather › Inside AOM's icon, so a combined weather stays), the Drop Shelf's count, the volume or the battery. Minute counts and the volume or battery are read every 20 s only while one of them is shown; nothing polls while AOM is idle.

### Screens

- **The panel shows its order**: while recording, the first row is the recording with its time and Stop and Save, ahead of a muted mic, Focus and Keep Awake. A tool's choices (Capture) open in place at the body's height with the way back, the choices and the keys, instead of growing the panel (558 → 699 pt). The Drop Shelf is a row under the sound output. The footer is Open All of MacOS and All Commands; Customize This Panel and Settings are in the header's …, and the pinned actions past the row are the row's own … (N07). Capture, an action, is no longer drawn like a switch that is off (N06). The header says "Running · gestures paused" when the icon shows the pause (N05).

### Keyboard

- **Return with nothing found searches the launcher (N01)**: the one row on screen, "Search … in the launcher", is the selection and Return runs it with the same text.
- **Esc has one owner (N02)**: the panel's window closed on Esc before the field could step back. Now an input method's composition is cancelled first, then the search is cleared, then a tool's choices close, then the row selection goes, and only then the panel closes.
- **The Launcher button shows ⌘K (N03)**: it showed the launcher's global key while ⌘K is what works in the panel; the global key is in its tooltip, and what is typed goes to the launcher.
- **Blank is blank (earlier item 1)**: spaces, tabs and new lines alone are no search for the keys as for the screen, and the result the arrows reach stays in view.
- **Welcome shortcuts change in place and never get two owners (N04, earlier item 2)**: clicking a set shortcut records a new one; a combination another capture or clipboard shortcut holds asks Move or Cancel, and a move that doesn't hold restores both.
- **The panel scrolls by the icon's screen (N08)**: its body used the main screen's height while the window used the icon's.

## [7.42.1] - 2026-12-11 — No wait after launch, and the 7.42.0 report's first UI batch

From the 7.42.0 UI/UX and startup report: P0 and U01 to U04. U05 onwards are left for their own releases.

### Performance

- **The window answers at once with a long clipboard history (P0)**: at launch the clipboard trim asked for a secret verdict on every unpinned item older than the secret lifetime, and each verdict read, decrypted and scanned the item's text on the main thread. On an M1 with 622 items that held the app for 24.6 s after the window appeared (⌘1 to Workspace), and 91.2% of the main thread's samples were in `trim → itemClass → containsSecret`. The old items are now classified in the background with the same classifier and cache key (`ClipboardIntelligence.classifyInBackground`); until the verdicts are in, the trim removes only what it can decide without them (an item's own expiry, the age limit) and the item and storage limits wait, so they never push out an item a secret's removal would have kept. The trim after the sweep runs on the history as it is then, so an item copied, edited or pinned meanwhile is judged as it is now, and removals still go to Undo Delete.

### Screens

- **The empty shelf names only the gestures that are on (U01)**: it said "shake while dragging" even with every gesture off. It now names shake, ⇧ or the screen edge only when they are on in How the Shelf Opens, and has Add Files….
- **The panel's keys follow its open choices (U03)**: → opens a tool's choices and moves to the first, ↑ ↓ move through them, Return runs the highlighted one (never the tool behind it), and ← or Esc close them with the tool selected again. The highlighted choice is marked selected for VoiceOver.
- **Settings' new panes fit the sidebar (U04)**: in a 900 pt window the sidebar read "Windows &…" and "Typing & In…". They are Windows and Typing there; the pane's title, its tooltip, VoiceOver and search keep Windows & Gestures and Typing & Input.

### Accessibility

- **Sidebar group titles at 4.5:1 (U02)**: Workspace's Capture & Collect and the other group titles measured 1.88:1 (light) and 2.69:1 (dark) in the system's header ink; they use the guide color.

## [7.42.0] - 2026-12-11 — The launcher's real shortcuts, smaller Settings panes, a menu bar panel for the keyboard, and captions you can read

From the 7.41.0 UI/UX specification (U-01 to U-13). U-14 (spacing tokens) and U-15 (Korean localisation) are left for their own releases.

### Screens

- **The launcher shows the real shortcuts (U-01)**: ⌘K's page list took its ⌘ numbers from declaration order while the View menu uses sidebar order, so eight pages showed another page's number. It now lists pages in sidebar order with `pageShortcutLabel`; the unused `shortcutKey` is gone.
- **Menu Bar Items says what its button does and why the list is empty (U-04, U-13)**: "Refresh Items" is now "Read Icons Again" ("Reading…" while it runs), the description is one line with the rest behind a tooltip, ⌘F focuses the filter and Esc clears it, and an empty list says that nothing matched, that a read is running, or that no icons were read yet, with Read Icons Again beside it. The disclosure chevron clicks across 24 × 24.
- **The menu bar panel takes the keyboard (U-05)**: with nothing typed, ↑ ↓ move through the module rows, Return turns the selected one on or off, → opens its choices, ← closes them and Esc steps back. A module that is on is a filled accent circle and one that is off an outline, no longer the same mark in a fainter tint. The choices' close button clicks across 24 × 24 and names what it closes.
- **Settings in smaller panes (U-06)**: General held 48 of 103 rows. Window snapping, Dock and Mission Control gestures moved to **Windows & Gestures**, input sources, typing fixes and dictation to **Typing & Input**, and Group by Folder to Automation; General keeps 20. Home's Input Sources link opens the new pane, and the stored pane names stay as they were.
- **Dialogs name what runs (U-08)**: Files' Split, Extract, Remove, Reorder, Rotate and QR Code prompts say "Split", "Rotate", "Make QR Code" and so on instead of "OK"; an automation's Ask for Input says "Continue".
- **Shortcuts from the Help menu and the welcome (U-09, U-10)**: Help adds Keyboard Shortcuts and Show Cheat Sheet (the cheat sheet was only in the menu bar's More). The welcome's shortcut rows record a new shortcut in place (Esc cancels; a modifier is required), and Esc goes back a page. Settings' "tutorial" row is now Show Welcome Again.
- **Plain words (U-11, U-12)**: the screen says "color" everywhere (search still takes "colour"), page subtitles say "and" rather than "&", Insights says "Which gestures and shortcuts you used, and what they ran", and the glass setting explains Subtle and Clear.

### Accessibility

- **Captions at 4.5:1 (U-02, U-03)**: 158 caption lines in secondary ink and 16 sentences in tertiary ink now use the guide color; counts, separators and badges stay tertiary. `AOM742Tests` holds the rule.
- **Selection greys with its window (U-07)**: Files' Favorites and Recent rows draw the accent while the window is in front and the grey macOS uses when it is not (`AOMColor.selectionFill(active:)`), with the text to match.

## [7.41.0] - 2026-12-09 — One capture on screen, Return that stays on this Mac, guide text you can read, and a HomePod history that lasts

From the 7.40.2 UI/UX and accessibility review (13 pages at 1344×734 and 980×652, light and dark, with the macOS accessibility tree; settings, launcher and menu bar panel), its first-priority items, and a look at the HomePod record on this Mac.

### Screens

- **Capture shows one capture at a time**: the stage showed the first capture with Edit beside it while the inspector asked you to select one. The stage, the filmstrip, the inspector and the keys now share the capture on screen; opening the page on Studio selects it, and Esc in Studio no longer jumps the stage to the first capture.
- **Captures are told apart**: thirteen area captures were thirteen buttons named "Area". VoiceOver and the tooltips now say the name, when it was taken and its size ("Area capture, Dec 5, 2026 at 3:24 PM, 816 × 1170") on the strip, the grid and the stage.
- **Return stays on this Mac**: with nothing on this Mac matching, the first row and Return were "Ask" the selected AI. The launcher now says "No Matches on This Mac", Return searches your files with Spotlight, the web searches follow, and asking the AI comes last, named on its action ("Ask Claude"), chosen with ⇥ or the arrow keys.
- **Files opens on the shelf**: in a 980 pt window the shake settings stood 276 pt above what was on the Drop Shelf. The shelf comes first; how it opens (shake, ⇧, screen edge, the shortcut) folds under "Ways to open it" with a summary of what is on.
- **Audio lists the apps before the devices**: with Devices open the apps started 1,101 pt down a 652 pt window. The playing apps follow the output line; the device cards come after them, and opening Devices scrolls to them.
- **Read Icons Again where the page asks for it**: General said the last menu bar scan was incomplete while Refresh lived only on the map. Every Menu Bar pane now offers Read Icons Again in its header (the map too while a scan is incomplete), showing "Reading…" while it runs; the layout stays as it was.

### Accessibility

- **Guide text at 4.5:1**: the sentence under a page's state, a setting's description and Focus's focus-and-break cycle use the guide colour; in light mode they measured 3.82–3.95:1.
- **Buttons click across their whole square**: the ⓘ help button is 24 pt (it was 16 × 16), and the menu bar panel's mute and footer icons take clicks on their whole frame, not only the glyph's pixels (13 × 10 and 13 × 13).

### HomePod

- **No crash, but a history that was lost**: this Mac held no crash report of AOM, and launchd recorded only clean exits for three weeks (the one SIGTRAP, on 2026-11-28, was the input-source crash 7.23 fixed). What there was: 23 HAL overloads in AOM's process while it streamed to a HomePod (one on 2026-12-07, 22 on 2026-12-08 between 18:25 and 21:15 over two runs), in the system log only; AOM's incidents lived two hours in memory and installing 7.40.2 emptied them.
- **Kept for 14 days**: dropout incidents, missed deadlines (with the memory state each came under) and stable-mode proposals now go to `Diagnostics/audio-history.json`, across quits and updates.
- **A run that ends while streaming is recorded**: a marker exists only while a direct stream plays; a quit removes it. Found at the next launch, it becomes a record with that run's version, so a crash, a kill or lost power during HomePod playback can be told from a clean quit.
- ⌘K › Check HomePod Audio adds the last 14 days to its report. Nothing here changes how audio plays.

## [7.40.2] - 2026-12-08 — An app's input source holds after the launcher, and screens that say what really happened

A fix for KakaoTalk (두벌식 rule) typing English after being opened from the launcher, and sixteen fixes from a UI/UX review of 7.40.1 (13 pages at 1320×860 and 980×652, light and dark). No new tools.

### Input Sources

- **The app in front gets its rule back after the launcher**: the launcher switches to English while it is open and, after an action, kept English on purpose (it gives the earlier source back only on a plain cancel). An app opened from it that was already in front never activates again, so its rule never ran: KakaoTalk opened from ⌥Space over KakaoTalk stayed in English. When the launcher closes after an action, the app in front gets its per-app source again, unless the action itself chose a source.
- **The rule is checked until it holds**: an activation checked once more at 0.2 s, and only after a first switch that succeeded; a first switch that failed, or an app that came forward already in its source and was switched away a moment later, was left alone. It now checks at 0.15, 0.4, 0.9 and 1.6 s whenever the app has a source to type in, and logs a failed switch (`InputSources` channel).
- **Letting go of a modifier no longer cancels the check**: any key or modifier since the switch counted as the person choosing another source, so releasing ⌘ after ⌘Tab or a hotkey, or typing on, stopped the rule from being kept. Only a source change with a key or modifier just before it (a 한/영 key, Caps Lock, ⌃Space) counts as the person's own, and that still always wins.
- **The launcher's English isn't remembered for the app**: with Remember on, the launcher's brief English could be stored as the source of the app behind it.

### What the screen says matches what happened

- **Stopping a recording from Workspace**: the recording strip, the running row and the Capture tile showed "Recording saved" even when the take couldn't be finished. They stop the way Capture does: "Added to Capture history" (the HUD already says Recording Saved), or the reason in red.
- **Failures are red**: an automation run from Workspace that failed or was stopped, and a copy that failed, showed a green tick. Both are red, and the automation's quick action keeps a red mark (and says so in its tooltip and to VoiceOver) after the toast is gone.
- **Clipboard says when it isn't saving**: Workspace's tile and the menu bar panel looked only at Clipboard's own pause, so they said "Saving history" while AOM was paused and while the Keychain was locked. Both say "Paused with AOM" or "Locked, Try Again" (with Try Again), and the panel's switch is on only while copies are saved.
- **Files and Folder Rules follow Settings › Modules**: with the module off the pages still said "Files is on" / "Folder Rules is on" and Show Drop Shelf did nothing. The header is off, its controls are disabled, and "Turned Off in Settings › Modules" offers Turn On.
- **What's New is about this version**: the panel listed 7.32's highlights (a colour rule retired in 7.39 among them). Items carry their version and only those newer than the last version you saw are shown; it lists 7.40.0–7.40.2. The welcome no longer counts "Ten tools".

### Keyboard and focus

- **One Find…**: Edit › Find… (⌘F) goes to the selected page's search (Automation, Workspace, System Tools, Clipboard, Capture, Audio) and is disabled where there is none; the hidden key monitor that took ⌘F on four pages while the menu showed a disabled "Search Automations" is gone. A text view with its own find bar keeps ⌘F.
- **⌘N is the page's**: "New Automation" appears where it works (Automation, Workspace) instead of disabled on eleven pages. ⌘O no longer opens an annotation project from every page (the menu item stays), and the menu bar's sub-screens go back with Esc instead of taking ⌘[.
- **Page shortcuts follow the sidebar**: ⌘1–⌘9 follow the sidebar's order (Workspace, Capture, Clipboard, Text Actions, Files, Folder Rules, Focus, Automation, Window Tiling) and the last four have ⌥⌘1–⌥⌘4, so every page has one. Statistics is in the sidebar by default.
- **Focus rings where the keys go**: Automation's list, Clipboard's gallery, Capture's gallery and stage, and the action bar turned the system ring off without drawing their own; they draw AOM's ring, Increase Contrast included.
- **Esc goes out one level**: Folder Rules folds its inspector, then clears the selection; Capture leaves 100 % first, then clears the selection (at Fit it did nothing).

### First screens

- **Workspace says missing permissions once**: the status line, three chips and Needs Attention rows repeated them. The chips are gone; the status line counts them and its Allow… takes them in turn ("Then 2 more."), and Needs Attention lists permissions only when the status line doesn't. "Action Needed" beside "AOM needs 3 permissions" is gone. A run of a deleted automation says "Ran “Open KakaoTalk” (deleted)" instead of only its key.
- **Capture's empty page has one way to start**: the empty state says "Capture an Area to Start" under the "No captures yet" header, and Record Screen is filled red only once there is history.
- **Quick Actions aren't cut**: tiles are at least 240 pt wide and a name takes two lines before it is truncated ("Capture Win…").
- **Empty states**: Clipboard's library uses the shared empty state with its one action (a search with no match is the system's search state) instead of one grey line; Audio's inspector folds while no app is selected instead of repeating the list's empty message.

### Undo

- **Deleting a menu bar preset asks**: it names the preset and its icon count, says when the menu bar will go back to the earlier layout, and its toast has Undo (the preset comes back, applied again if it was).
- **Undo lasts past the toast**: Files' Restore Defaults and removing an excluded app are on Edit › Undo (⌘Z); an Undo toast that another toast replaces hands its Undo to Edit › Undo instead of losing it.

`AOM7402Tests` holds these. Not verified on a Mac: build and tests run on CI before release; the `ui-snapshots.yml` set should be compared with 7.40.1's.

## [7.40.1] - 2026-12-07 — A server delete that stays on its server, erased time that stays erased, and secrets a search by meaning can't find

Fixes from the review of 7.40.0 (build 2026120501). No new tools.

### Safety

- **Remote Files deletes only where you asked**: after switching servers the previous server's rows stayed listed until the new listing arrived, and a Delete… on one ran against whichever server was selected when you confirmed, at the same path. The list empties the moment the server, the folder or the connection's settings change; the question holds the server, folder and row it was asked about, names the server and the full path, and is withdrawn when any of them changes or a refresh no longer lists the row. A confirmation that no longer matches deletes nothing and says why. Download…, Open, Upload… and New Folder are pinned the same way, and a folder name with "/" is refused.
- **Erase Time Records reaches the old folder**: a day that collided during 7.40's one-time move stayed in "All of MacOS/TimeTracking" and moved back in on the next launch, undoing the erase. Erase removes the day records there too (anything else stays, and the folder goes only when empty), and the 90-day pruning covers it.
- **A hidden secret isn't found by a search by meaning**: plain search stopped matching a concealed secret's value in 7.23, but the words-only branch of a search by meaning still did. Both use the same rule, including secrets you revealed.
- **A hidden secret isn't named by its value elsewhere**: Workspace's recent activity ("Copied “…”"), Clipboard's Copied, Deleted and Added toasts and the launcher's Compare header used the item's title, which for a secret is the start of its value; they use the lock label, as the list does. The menu bar panel's search leaves hidden secrets out before taking its four clips, so they no longer push other matches off.
- **A recording isn't thrown away by one click**: Capture's banner says Discard… and asks, with the time recorded so far; the recording bar's ✕ turns into "Discard?" and discards only on a second click within three seconds.

### Screens

- **Search by meaning on Clipboard's own page**: the sparkle switch the shelf has is on the library's toolbar too.
- **Search by meaning stays off the main thread**: ranking (up to 5,000 items) ran on every key on the main thread; it runs in the search's background task and stops when you type on. Its cache held 1,500 vectors and emptied itself mid-ranking on a larger history, so every search embedded everything again; it holds 6,000 single-precision vectors and drops only items no longer compared.
- **Find a menu bar icon by its app**: a field above the layout map finds icons by app or name (case and accents ignored); a click or Return selects the icon, opens its settings and puts the map's keyboard on it.
- **PDF Compare never shows a blank side**: a PDF with no pages said nothing, and a locked PDF that PDFKit couldn't reopen showed a password field no password could satisfy; both say why instead.
- **Weather in AOM's icon keeps its contrast**: the combined temperature is drawn like the separate weather item, never as disabled.
- **Headphone EQ says what you hear**: a "Now" line says whether the chosen curve is in use on the output playing now or switches in when that output plays.

`AOM7401Tests` holds these. Not verified on a Mac: build, tests and the `ui-snapshots.yml` set (weather in light and dark, the layout finder, the recording bar's "Discard?") should run on CI before release.

## [7.40.0] - 2026-12-05 — One name for the app's folder and identity, logs that keep private things private, and rows VoiceOver can press

An overhaul pass over hard-coded values, logging, formatting and accessibility. No feature changes; Time Tracking's data moves once into the app's own folder.

### Screens (the four §5.4 items 7.39 left open, and more)

- **Capture: Record Screen is the primary button**: it is the one filled red button among the capture modes, so the capture that keeps running reads apart from the one-shot ones; while recording it goes back to plain and disabled.
- **Timers past an hour**: the recording bar, Capture's banner and Workspace's recording card showed an hour as "75:00"; one clock (`AOMFormatters.clock`) says "1:15:00", and VoiceOver reads "1 hour 15 minutes" instead of digits.
- **Recording bar on the design tokens**: the system red and fixed fonts became `AOMColor.recording` and `AOMFont`; Pause, Resume and Discard have VoiceOver names.
- **Menu bar panel says when AOM is paused**: a first line "All of MacOS is paused" with Resume beside it, instead of only a small grey "Paused" in the header (now in warning colour). A focus session reads "18 min left", "Paused, 18 min left" or "Short Break, 4 min left" instead of "Running".
- **Menu bar panel surfaces named once**: twelve fills and corners written in place (five opacities between 0.04 and 0.07, three tint washes) are `AOMMenuBarPanelStyle`'s group, control, row and wash; the battery row uses the same group surface; a session's detail is no longer below 11 pt.
- **Clipboard: search by meaning is a switch you can see**: a sparkle button beside the search field turns it on and off (it writes the "~" the field always understood); the placeholder no longer has to explain "~".
- **Empty states invite**: Scratchpad and Floating Menus use the shared empty state with their New Note and New Menu actions; the annotation layer list says to pick a tool and drag.
- **Storage map**: the Map and Rings choices have names VoiceOver reads.
- **Corners, one set of names**: 46 corners written as numbers in the views (4, 5, 6, 12, 14) are `AOMRadius` keycap, control, well, card and panel, and 37 that were drawn as plain circular arcs are continuous like the rest of macOS (36 files; `AOM740Tests` keeps it so).
- **Status colours from the palette**: the "Copied" tick in the launcher's code blocks and the drop check in Quick Access diagnostics use `AOMColor.successText` (readable in light mode and high contrast) instead of `Color.green`; the meeting prompt's microphone uses `AOMColor.recording`.
- **Loading is a spinner**: Recent Files and a folder rule's preview showed a grey "…" while loading; both show the small system progress indicator.
- **Searches that find nothing look alike**: the gesture search says so with the system's search empty state, as Settings does.
- **Storage map: empty and unreadable folders explain themselves**: the map and the rings show the shared empty state ("Nothing here takes space", "Couldn't be read" with the reason) instead of a grey line, and tile labels are 11 pt with a soft shadow so they stay legible on light tiles.
- **Files shelf menus**: "Delete “Shelf”" lost its ellipsis (it asks nothing more and offers Undo), is marked destructive and is off for the last shelf instead of answering with a refusal; Clear Shelf is destructive and off when the shelf is empty.

- **Lists name apps, not bundle identifiers**: Window Dimmer's exclusions, Window Pinning's excluded apps and the cheat sheet's app badge said "com.apple.Safari"; they say "Safari" (the identifier stays in the tooltip). `AOMAppDisplayName` looks each one up once, and an app that isn't installed keeps its identifier.
- **Sheets answer Esc and Return**: the snap zone editor, Restore Layout, the drawing gesture sheet and Highlight Matching Text cancel with Esc and confirm with Return; the cheat sheet's close button has a name and closes with Esc. A doubled button style in the snap editor is gone.
- **Deleting on a server asks first**: a server has no Trash, so Remote Files' Delete… names the file and asks before anything is removed. Items that only remove ("Remove", "Remove from Shelf", "Remove from Stack", "Remove from Favorites", "Remove from Quick Actions") are destructive in their menus.
- **Double-click is never the only way**: opening a file in the two-pane browser or Remote Files and copying a Clipboard Studio card are VoiceOver actions too; the two-pane browser's Enclosing Folder and Reload buttons have names.
- **Empty sides invite**: an empty side of PDF Compare and the cheat sheet for an app with no triggers use the shared empty state with their action.
- **Capture's recording banner says Discard**, as the recording bar does, marked destructive; its toast says "Recording discarded".
- **Small text from the type scale**: Connections, the drawing gesture sheet, the gesture preview, Live Touch and the cheat sheet drew 10 pt sentences and faded secondary text; they use `AOMFont` and `AOMColor` (11 pt and up, full secondary contrast), and section titles are title style ("Open Connections").

Not verified on a Mac: the 84-picture `ui-snapshots.yml` set should be compared with 7.39's before release.

- **One Application Support folder**: `AOMSupportDirectory` builds every store's folder (it was built in 27 places, each with its own preview and test fallback). Time Tracking had drifted to an "All of MacOS" folder beside the real one; its files move over once on first launch, and a file already in the new folder is never overwritten.
- **The app's identity is said once**: `AOMApp` holds the bundle identifier, the preview identifier, the folder and display names and the process-tap device prefix. "Is this app ours" is one check (`AOMApp.isOwn`), so the preview build no longer counts as a foreign app in about 15 places, and output lists hide every tap device.
- **Logs keep typed keys and paths private**: macro key codes, modifiers and the app in front were written to the system log at the default level and kept; they are debug-level now with the values redacted. 39 `NSLog` calls in 18 files became unified-logging `Logger` channels with private file paths, and gesture logs no longer persist on every swipe or tap.
- **Capture settings keys in one place**: 17 recording and capture preference keys are constants in `CaptureSettings.PreferenceKey` instead of strings repeated across 8 files (66 uses); the recorder reads the GIF frame rate once.
- **Times read in your language**: capture history said "5m ago" in English whatever the language and never updated; it is localised and refreshes every minute. Automation rows' "Ran 3 min ago" is localised and never shows a negative time after the clock moves back. The two relative-time helpers are one.
- **Date formatters are made once**: 11 places built a formatter on every call (one switched a single formatter through 12 formats for each capture file name); they use the shared `AOMFormatters` cache, and the menu bar calendar card's unguarded cache is locked.
- **One test-host check**: five separate "are tests running" checks are one, evaluated once.
- **Rows you can press without a mouse**: notes, the menu bar editor, ZIP entries, the storage map, menu bar icons, automation rows, capture history and Capture Studio lists, clipboard cards, drop-shelf rows and annotation layers were click-only. They are buttons to VoiceOver and Full Keyboard Access now, and say which one is selected.
- **Reduce Motion everywhere**: the folder-rule tester, the annotation background panel and the menu bar setup guide fade instead of sliding, and page buttons no longer animate hover and press.
- **Smaller fixes**: `min()` instead of sorting for one element (3 places), `contains` instead of filtering to test for emptiness (3), a force unwrap removed, and two notification names repeated in six places are constants.

## [7.39.0] - 2026-12-04 — Quieter pages: colour in the sidebar, one big title, an Audio bar that belongs

Redesigned against the Oracle design reports (AOM 7.21 상용앱 역공학 UI 분석 §5, the design-apps reference spec): the app had started to look generated again. Ledger: `docs/design-7.39.md`.

- **No more coloured bands on every page**: the stripe and tint across the top of each page, the rail down the left and the circles beside each section are gone. A tool's colour stays where it helps you find it — its mark in the sidebar — and on Workspace.
- **One big title per window**: Workspace keeps its large "Ready to work" header; every other page starts with its state in a smaller title ("App audio is off", "12 captures in history") with its controls beside it, since the page's name is already in the toolbar.
- **Audio's output bar matches the rest**: the black bar above the channel strips is now a card in the page's own colours, light or dark.

## [7.38.0] - 2026-12-04 — Settings that say whether they apply, a record of every HomePod dropout, and a smaller, faster-building app

Code that nothing used is gone, the build is faster to check, and the review of 7.37 is fixed. Ledger: `docs/design-7.38.md`.

- **Audio says when its mix is only saved**: with App Audio off, the faders and their values are dimmed and marked "Saved" instead of drawn as if they applied. The route line names the path the sound really takes: "System output" or "AirPlay by macOS" when macOS carries it, "Direct stream → HomePod" or "Queued stream → HomePod" when AOM does.
- **HomePod dropouts are recorded on one clock**: each dropout keeps the frames lost, the gap between callbacks and its cause, without a lock on the audio thread. Dropouts within a second are one event, and two events within 30 minutes leave a suggestion to steady the stream (nothing is changed yet).
- **Window Tiling offers starter sets on the empty display**: hovering a set draws its zones in place, a narrow display offers them as one Add Zones menu, and once there are zones only the chips stay under the map.
- **Files opens its inspector only for a selection**: Esc or Close clears it, and so does a download or screenshot that leaves the list.
- **Text Actions dims only the rows that wait for it to be on**: the section title keeps its contrast, and a note says the rows apply once Text Actions is on while the preview above works either way.
- **System Tools names every category in a narrow window**: a menu at the end of the glyph row lists them with their counts. **Activity** keeps only Show and Period in the toolbar; Reset Statistics… moved into Overview.
- **Workspace fills its page**: beside the rail, recent activity leads the page and quick actions sit on the rail; a narrow window stacks each at its own height. Pinned automations come before the defaults.
- **Fixed from the review**: Compare Files scrolls to the first change, and guide text such as "Drag icons here" reaches 4.5:1 contrast in light and dark.
- Unused code is gone (181 declarations), and the layer below the interface builds as its own module, so it can't reach into windows and panels by mistake.

## [7.37.0] - 2026-12-03 — Results that match what's on screen, WebP built for macOS 14, a keyboard way into the menu bar map

From Codex's review of 7.36.0 (design, performance and orphaned code). Ledger: `docs/design-7.37.md`.

- **Compare Files shows the pair you chose**: choosing another file clears the old result at once, and a comparison that finishes after a newer one (a Swap mid-comparison) changes nothing. Changed rows carry − and +, and VoiceOver reads the line numbers, the kind and both sides, so differences are found without colour; an added blank line differs from a side with no line.
- **The two-pane browser stays responsive while a folder loads**: folders are read and sorted off the main thread and only the newest listing fills a pane; Archive does the same for archives opened one after another.
- **The launcher types without touching the disk**: installed apps come from one snapshot built in the background (symlinks resolved there); an app moved to the Trash leaves the results at once, and Homebrew cask changes refresh them.
- **Workspace's recent activity opens the right thing**: runs group by their automation, captures and clips by their own id, so two triggers on one input, two clips that begin alike or two captures with one name no longer merge.
- **System Tools' CPU chart keeps real time**: each reading sits at the moment it was measured, and the line breaks across a hidden page or sleep instead of joining old readings to "now".
- **Settings offers Appearance once**: the System, Light and Dark samples in a wide pane, a picker for the same setting in a narrow one.
- **The menu bar map takes the keyboard**: Tab to it, ← and → walk the icons, Home and End go to the ends, Space or Return selects, Esc deselects; after a move or a rename the keyboard is back on that icon. A locked icon says "locked".
- **WebP export before macOS 27**: the bundled codec is built for the app's minimum macOS, 14 (it needed macOS 27); a release fails if any binary needs a newer macOS than the app, and each DMG encodes and decodes a test picture on macOS 15, the oldest macOS GitHub still runs, before it is published. Capture's settings say when WebP can't be saved on a Mac.
- **Clipboard classifies its newest clips before you open it**: once the history loads they are classified in the background, so the first visit reads their verdicts instead of starting the language and data detectors on the main thread. Input statistics notify once per main-thread turn and keep their log as a ring.
- Code nothing used is gone (an old instrument header and ring gauge, wrappers, a native declaration); the launcher, clipboard shelf, menu bar panel, window switcher and drop shelf give up their overlay place when they close.

## [7.36.0] - 2026-12-02 — Every screen with its own structure, and stores that keep their data when a read or write fails

The rest of the redesign (docs/AOM-7.33-Redesign-Spec-KO.md, all 16 screens) and of the 7.35 review. Ledger: `docs/design-7.36.md`.

- **Focus is the session**: the time left large in the middle, the phase in words and a symbol (so focus, break and waiting differ without colour), Start or Pause, Skip and Stop in one place, and today's sessions along a time band that leaves unrecorded time empty. Session settings fold away.
- **Automation's If/Else is editable**: a step's menu moves it to Else (or Then) or out of the If, each step says which branch it's in, and Add to Then… adds inside the branch.
- **Window Tiling opens on your display**: the map with Drag to Snap and whether it's applied, your zone sets as chips, starter cards, then the quick zones; gestures, keys and advanced settings fold away. Edit Snap Zones… is offered once, beside the display under the map (no toolbar button, tool card or Zones & Layouts rows repeating it).
- **System Tools opens on a live meter**: processor, memory and disk over the last minutes, above the status strip.
- **Folder Rules reads each rule as a sentence** ("When the name ends with .pdf and …, move it to …") with what it would do to the files there, before the editor.
- **Text Actions opens on its preview stage**, with a note when Text Actions is off; **Files** puts the shelf and favourites first and offers **Relink…** for a favourite whose folder moved; Show Drop Shelf is the page header's button only.
- **Settings shows the window it sets**: General opens on System, Light and Dark samples — sidebar, selected row in your highlight colour, the glass level — that follow Reduce Transparency and Increase Contrast as the real window does. Search results name their place ("General › Appearance"), and Back to Results (or Esc) returns to the search you opened a setting from; Settings reopens where you left it.
- **The launcher starts small**: an empty launcher is a short window of recent rows (searches, the meeting about to start, clips, captures, files); typing opens it to the results with the selected row's summary beside them. The footer says what Return does ("Open Safari"), the keys at the right. Return while composing Korean only commits the text. Upcoming events show only within the hour; My Schedule keeps the rest.
- **The menu bar panel** lists modules in one column with their state; pinned actions aren't repeated.
- **Capture from the keyboard**: = or ⌘0 for actual size, − or ⌘9 to fit, arrows look around at 100 %, Esc fits again; after a delete the keyboard stays on the next capture (or the empty state's button). A full-screen capture is labelled "Full Screen", as its button is.
- **Workspace groups repeats**: five runs of one automation are one line, "5 times", with each time on request.
- **Calmer text**: metadata lines keep to three parts; lists read with commas; every font size follows the system text styles; status text and the page line stay readable with Increase Contrast; an audio route error shows its whole reason without the pointer; the clipboard's lock notice can be retried from VoiceOver.
- **Headings read like System Settings**: section titles, Settings groups and the launcher's headers are title style ("Recent Searches", "Show the Bar When"); a row's description, a folder rule's sentence and a section title wrap to a second line before they're cut, and a section's detail moves under its title when the line is full. On the Shelf, Menu Bar Layout and the menu bar map's sections are title style too; an empty section of the map says Empty.
- **Activity's log reads by day**: events sit under Today, Yesterday and the date, a run of the same input with the same result is one line with its count and times, and the chart's bars wear Activity's colour (the picked hour in your accent). The header counts runs as runs ("26 automation runs in the last 7 days").
- **Window Tiling's map looks like your screen**: the menu bar and Dock are drawn, and a display without zones outlines the halves a first set adds; zone sets show as starter cards or as chips with their count, not both.
- **Focus shows its week once it has one** (sessions, focused time, the best day) instead of repeating today's count under the timer; its week chart wears Focus's colour; before the first session it says "No sessions yet" once, and Activity appears when there is some. **Text Actions** keeps its title above the preview stage.
- **System Tools offers Wi-Fi only on a Mac with Wi-Fi hardware**, instead of a switch that read "None", and the status strip names the connection as macOS does ("Ethernet" on a Mac mini), not "Wi-Fi" for whatever en0 is.
- **Free Up Space lists caches before they move**: Caches is a scan like the others — each cache with its app and size, Cancel to leave them, and what you check goes to the Trash (it used to delete everything permanently). Folders macOS keeps private are counted apart from "No caches to clear", and every scan that finds nothing says so beside Start Scan.
- **Fixed: data kept through failed reads and writes** — 2FA accounts change with their keychain items or not at all and an unreadable list is never written over; Folder Rules holds automatic runs when its memory of handled files can't be read or written (manual runs go on); Capture's index is never replaced by an empty one; recordings cut off by a crash are found even when the old journal can't be read; time tracking's Erase runs after queued saves; a drag file for a removed capture is dropped; the share extension cleans up after a failure.
- **Fixed: an agent's question in Ask AI is said to leave the Mac** (it goes to the agent's model); first run shows the manual path when System Settings won't open; Quick Entry's note says it goes to Clipboard history.

## [7.35.0] - 2026-12-02 — The menu bar as a map, a clipboard lock that says what to do, one settings row

- **Menu Bar opens on a map of your menu bar**: every icon in its real order across the full width — the app's menus, Always Hidden, the divider, Hidden, ❮ and Shown — with each section bracketed and counted underneath, then the three sections to drag between. Select an icon to see where it sits ("3 of 9 in Shown") and move it there; icons macOS won't move offer the Setup Guide and ⌘-drag instead of a move that can't succeed. General, Item Settings, Bar, Hotkeys, Advanced, Weather and AOM Menu open from a Settings menu, with ‹ Menu Bar Layout (⌘[) to return. VoiceOver names two identical icons by section and place.
- **A locked clipboard history says what to do**: the shelf and the Clipboard page show why it is locked, when AOM asks again (unlock, wake or opening the clipboard) and Try Again — or "Answer the Keychain prompt" while macOS asks. The list returns by itself once the key is allowed.
- **Settings rows match every other page**: the same row height, glyph, indent and control size as the rest of AOM; clicking a switch row's title still flips it.
- **Fixed: a backup or sync never removes files because a list was incomplete**: when a folder can't be read, a mirror backup still copies what it read but moves nothing to SafetyNet (and keeps old SafetyNet copies), says how many paths it couldn't read, and reports "finished with problems". A remote sync whose listing stopped at its limit holds those paths instead of deleting or overwriting them.
- **Fixed: a sync preview runs only where it was made**: changing the connection, either folder, the direction or the conflict rule drops the preview, so a plan checked for one folder can't run on another; a failed transfer is offered again next time.
- **Fixed: two meetings started in the same minute with the same title overwrote each other**: each meeting gets its own folder ("… 2"), a second start while the first is getting ready is ignored, and a meeting whose transcript, summary or shared mix couldn't be written says so ("Meeting Saved in Part") instead of "Saved".
- **Fixed: Ask AI could attach a clip copied as private**: @clip no longer reads an item its app marked private (a one-time code, a password manager's copy); it says why it wasn't attached.
- **Fixed: a backup check could pass a file that couldn't be read to the end.**
- Channel faders in Audio move with ↑/↓ (5 %), Home and End once selected with Tab; the clipboard's lock notice wraps in a narrow shelf.

## [7.34.0] - 2026-12-01 — Line colours: pages with their own structure, and pinboards that come back by themselves

A redesign, not another rules pass: 7.30–7.33 tightened rules on an unchanged layout, so every page stayed grey and alike. The new rulebook is `DESIGN.md`; the ledger is `docs/design-7.34.md`.

- **Each tool has its colour, from the sidebar into its page**: solid coloured marks in the sidebar (as System Settings draws its panes), a band and rule in that colour on top of the page, a bold title beside the mark, and titled sections as stations on a line in the margin. Workspace is the hub where every colour meets.
- **Workspace returns you to your work**: the launcher field first, then what needs you and what runs, then your recent activity beside the quick actions, and only then the tools.
- **Clipboard is a board**: cards whose headers wear the source app's colour (list and detail stay in the View menu).
- **Capture opens on the selected capture**: large on a dark mat with its name, size, Copy and Edit, the other captures as a filmstrip underneath (arrow keys, Return to edit, drag a frame into the Finder). **Fit or 100 %**: click a point to see it at actual size, centred there, drag to look around, click again to fit. Library stays one click away.
- **Audio opens on its master line**: the output device, mute and volume are set right there; equalizer, balance, effects and the input fold under Devices; each app is a channel strip with a fader and Mute directly below, so Safari and Zoom are reachable without scrolling.
- **Automation rows read as flows**: what starts it, an arrow, what it runs, then where and when.
- **Fixed: pinboards looked lost after an update**: a new build has to be allowed to use the clipboard key in the login Keychain again. With the display asleep macOS shows no prompt, AOM stopped asking after a minute, and the saved history with its pinboards stayed unloaded until the next launch (nothing on disk changed). AOM now asks again when you wake or unlock the Mac, switch back to your account or open the clipboard; the shelf shows "Pinboards locked" with the way to unlock them.

## [7.33.0] - 2026-12-01 — Checked against the design systems AI agents use

UI UX Pro Max (the most-starred UI skill for coding agents) was installed and its SwiftUI rules and delivery checklist applied, with OpenAI's macOS app skills, Anthropic's frontend-design and the HIG for agents. Ledger: `docs/design-7.33.md`.

- **A calmer sidebar**: every page icon is drawn in one outline style, as Finder and Mail draw theirs (it mixed filled and outline glyphs).
- **No emoji as icons**: clipboard items about to expire show as an hourglass and a number inside AOM's menu bar icon, tinted like the icon itself; hidden secrets show a lock symbol; menus mark the current battery limit, sound device and menu bar preset with the system checkmark.
- **Text follows the system's styles**: 114 fixed font sizes became the matching macOS text styles (same size today).
- **Readable status colours**: the overdrive volume, "Saved" and warning lines use colours that keep 4.5:1 contrast.
- **Said once**: no "On"/"Off" beside a switch, no second "Off" on Workspace tiles, no "today" under each figure in Focus's Today section.
- **Quieter controls**: Capture's mode buttons and Automation's scope bar are neutral (Record stays red); status lines read as plain phrases instead of "A · B" strings; clipboard pinboards show their count beside the name.

## [7.32.2] - 2026-12-01 — Type that keeps its own rules, one design vocabulary, the slow release build explained

From a design-system audit (17 token families, about 300 values) and a measured look at the slower release builds. Ledger: `docs/design-7.32.md` §6–7.

- **No more bold titles**: 17 titles used SwiftUI's headline, which is bold on macOS; they now use AOM's semibold and medium weights like every other title. The menu bar setup guide's titles use the same large rounded line as the pages.
- **Small text is readable**: 42 grey sentences in Settings, System Tools, diagnostics, the scratchpad and the menu bar shelf were 10 pt; they are 11 pt now, and warnings in orange text meet 4.5:1 contrast. The 14 that were long paragraphs are one short line each, with the rest behind ⓘ.
- **One name for each design value**: two old alias layers and the launcher's copies of the canvas, card surface, card corner and row widths now point at the shared tokens (launcher cards also follow Increase Contrast); unused tokens and duplicate components are gone. A new test keeps the type rules.
- **Release build**: the slowdown from 17 to 28 minutes came from slower GitHub runners, not from AOM's code (the same commit built in 11 minutes on one runner and 30 on another). The helper tools now build while the app compiles, and the release log names the runner's machine.

## [7.32.1] - 2026-12-01 — Live levels in the volume tracks

- **Audio shows each app's sound in its own volume track**: a thin line along the slider, as long as the app is loud right now, green while it plays and red near clipping (as Audio Hijack and SoundSource draw it). It replaces the separate meter under the app's name.
- **Smaller app**: 12 declarations nothing used anymore are gone, and slow-to-compile code was rewritten (no change in behaviour).

## [7.32.0] - 2026-11-30 — More character: rounded figures, a week on every tile, System Tools as an instrument; buried features finished

From every AOM design spec on the Oracle server (about 40 read) and 157 sources on well-known Mac apps and on what makes an interface look generated. Ledgers: `docs/design-7.32.md`, `docs/design-7.31.md`.

- **A voice of its own**: page headlines and every figure are set in SF Pro Rounded (the system's own second design, as in Reminders and Fitness).
- **Workspace shows your week**: Automation, Capture and Clipboard draw the last 7 days as a small line in their colour, from your real history.
- **System Tools reads like an instrument**: processor, memory and startup disk as rings, and the processor's last minute as a line, above the figures. Memory follows macOS's own pressure colour.
- **Plain phrases instead of dotted strings**: "15 items, 2 pinboards, and 10 pinned".
- **Quieter lines**: dividers between rows are half as strong (full strength with Increase Contrast).
- **Finished from earlier plans**: a saved "text appears on screen" trigger opens with its own text, interval and area and can be changed in place; the menu bar panel's "Search in the launcher" carries what you typed; AOM's icon shows ⏳ and a count when clipboard items expire within the hour; `aom://link?id=…` links open Linked Items for that item (Copy Link on each item); Linked Items uses the tool-window layout.
- **Lighter while idle**: typing no longer looks up the front app on every key while the Korean/English typing fix is off; with nothing playing, the audio check runs every 20 s instead of 6; the clipboard classifier no longer re-reads whole items to check its cache; image text recognition and the screen-text trigger do their heavy work off the main thread.

## [7.30.0] - 2026-11-30 — Calmer colour, a clear focus on every screen, rebuilt tool windows

From an outside design review of 7.29.1, measured in the code first (one claim was half wrong). Ledger: `docs/design-7.30.md`.

- **Archives, Convert Media, Compare Files and 2FA Codes are rebuilt** on one layout: the files and the main button at the top, one large line saying what the window is about (the archive and its size, "3 sounds → M4A", "−4 +2" lines, the top 2FA code in large digits), the list in a card, progress at the bottom. Help sits behind ⓘ.
- **Compare Files opens at the first change**; **2FA Codes** copies the top code with Return.
- **Every page leads with one large line**: page headers are bigger (22 pt), Workspace included.
- **Calmer colour**: tool colours appear in each tool's page header and in status only. The sidebar, launcher, Settings and lists use neutral symbols, and the indigo-to-pink brand gradient is gone from the window and the launcher.
- **Shorter notes**: 26 long explanations under settings became one short line with the full text behind ⓘ.
- **Native touches, from a pass over 65 design references** (Apple's guidelines, Linear, Raycast and others; listed in `docs/design-7.30.md`): sidebar symbols take your system accent colour, the window no longer carries a blue glow, Workspace hides zero counts, empty lists offer the next step (Clear Search, Scan QR Code, Choose Two Files…), and the launcher appears at once instead of fading in. Reduce Motion now also covers the Menu Bar setup guide and Automation's input picker.
- **Short tooltips**: 49 long hover texts are one short line each; the full explanations for Window Tiling's gestures and the placeholder lists sit behind ⓘ.
- **DeepSeek chat works with the new DeepSeek Harness** (0.2 and later, which ships its own command-line tool): Ask AI's DeepSeek agent runs it through your local proxy, read-only, and the old 134 MB runtime copy in AOM's cache is removed.
- **Lighter in memory**: the clipboard's decrypted-payload cache no longer fills up during the secret check and empties after 90 seconds idle or when macOS is short of memory; file icons and thumbnails share one cache macOS can trim; the menu bar panel no longer wakes every 5 seconds while open with nothing counting down.

## [7.29.2] - 2026-11-30 — Compare Files on big files, hard links in archives

From an outside review of 7.29.1; every point reproduced on this Mac before the fix. Ledger: `docs/security-review-7.29.md` § 5.

- **Compare Files stays light on large files that differ throughout**: it used to climb near a gigabyte of memory before giving up; it now stops at 64 MB and says the files differ too much. Shared beginnings and endings cost nothing, so a small edit in a long file is instant.
- **Archives keep hard-linked files**: a file stored twice in a tar or cpio archive comes out with its contents under both names (cpio left one empty, tar left one out).
- **One file that can't be written no longer stops the rest** (a name too long for the disk, for example); it's listed with the reason.
- **Password-protected archives** you make, and the files unpacked from them, are readable by you alone.
- **Archives with more than 100,000 entries** say the list shows only the first ones.
- **Smaller fixes**: making an archive of a folder at the top of the disk keeps its full name; extracting the same name twice into a folder under /private no longer skips the second copy.

## [7.29.1] - 2026-11-30 — Safer archives, upright converted photos, a locked-down release workflow

From a security review of the 7.29.0 tree (eleven fixes, applied as reviewed and checked on this Mac before CI). Ledger: `docs/security-review-7.29.md`.

- **Archives and the ZIP sheet keep the download mark**: files and folders unpacked from an archive you downloaded stay marked as downloaded, so Gatekeeper still checks an installer or disk image that was inside. Approving the archive never approves what is in it.
- **Archives never write through a link** already in the folder you chose, stop before an archive fills the disk (the cut-off file is removed), and leave an archive saved inside the folder it packs out of itself. The Files menu offers only real tarballs (`.tar.gz`, `.tgz` …), not a lone compressed file it can't open.
- **Convert Media keeps photos upright**: portrait photos no longer come out on their side.
- **Meeting Join opens only web and meeting-app links**, never a file or another app's link written into an invitation.
- **Free space on external and network disks** is read correctly when unpacking.
- **New-connection alerts** keep a bounded memory of the connections they've seen.
- **Release workflow**: only the publishing step can write to the repository, and the action that receives the signing key is pinned to a commit.

## [7.29.0] - 2026-11-29 — Archives, format conversion, file compare, a lighter clipboard and a smaller app

From DeepSeek's review of 7.28.0 (ten defects and four Mac apps, Oracle) and a whole-codebase audit of all 789 files, revised with an outside review; every claim checked in the code first. Ledger: `docs/design-7.29.md`.

- **Archives** (BetterZip, Keka): open 7z, RAR, tar and password-protected ZIP archives, and make ZIP (with an AES-256 password), 7z or tar.xz. Passwords never appear in a command line, and entries that would land outside the folder or are links aren't extracted.
- **Convert Media** (Permute): videos to MP4 (1080p, 720p), HEVC MOV, an animated GIF or sound only; sound to M4A, WAV or AIFF; images to PNG, JPEG, HEIC, TIFF, AVIF and WebP. Copies go next to the originals.
- **Compare Files** (Kaleidoscope): two texts side by side, line by line; two images with a blend slider or only what differs. Two PDFs open Compare PDFs.
- **Clipboard history uses far less memory**: images and long payloads stay encrypted on disk and are read when you paste or preview them (84 MB were kept in memory here).
- **The app is about 60 MB smaller**: debug symbols are kept apart (with each release) instead of in the app.
- **Fixes from the review**: Network Connections can't quit AOM itself; a mistyped 2FA secret is refused instead of giving wrong codes; 2FA secrets leave memory when the unlock ends; world clocks show +5:30; scratchpad drags never overwrite each other; new-connection alerts notice new ports; Bluetooth Batteries reads again when stale; Linked Items finds a moved file; Spotlight leaves the other displays alone unless you ask.
- **Smaller fixes**: Menu Bar Spacing in System Tools also restarts MenuBarAgent (macOS 27's system items); AOM's own dividers stay out of the menu bar strip; a stuck helper tool can't hang Focus shortcuts, key remapping or display sleep.
- **Under the hood**: action descriptions, symbols and categories in one place; the hardware helper's code is left out of the app; old Time Machine, port-lookup and uninstall-request code removed.

## [7.28.1] - 2026-11-29 — Steadier HomePod effects, one microphone notice

From an eight-point check of 7.28.0, each point verified in the code first (three were already right). Ledger: `docs/design-7.28.md` § 6.

- **HomePod / AirPlay**: the EQ, Magic Boost and Volume Overdrive memory the audio thread uses is kept in RAM too (7.28 covered the rest), and EQ runs without reference counting on that thread. After a dropout the fade-in also waits for Overdrive's delay when it is on.
- **Keep the microphone on**: connecting AirPods while the microphone is muted shows one notice instead of two, and if macOS keeps choosing the headset, AOM stops after three tries in 20 seconds and tries again a minute later.
- **Dim behind the front window** pauses while the Mac or its displays sleep.

## [7.28.0] - 2026-11-29 — Dimming, drawing on screen, a scratchpad, 2FA codes, linked items

From DeepSeek's roadmap-16 spec of 2026-11-29 (16 commercial Mac utilities re-judged against 7.27.0), each claim checked in the code first; one (KeyCue's menu shortcuts) was already in AOM. Ledger: `docs/design-7.28.md`.

- **Dim behind the front window** (HazeOver; System Tools › Display, Settings › General): everything but the window you're in gets darker on every display, 10–70 %, with apps you exclude. Clicks pass through; full-screen apps are left alone.
- **Presenting** (Presentify): Draw on Screen over anything, in a screen share too (1–5 colour, [ ] width, Z undo, Delete clear, W whiteboard, Shift for a straight line), Spotlight Pointer and Highlight Pointer. Esc ends. Drawings can fade after 2, 5 or 10 seconds. `aom://present-draw` and `aom://present-spotlight` for a deck key.
- **Scratchpad** (SideNotes): notes that slide in at the right edge and take typing without switching apps, optionally when the pointer rests at the edge. A line ending in = shows its answer; drag a note to Finder for a Markdown file. `aom://scratchpad`.
- **2FA Codes** (Step Two): time-based codes with the secrets in your keychain, shown after Touch ID or your password. Add from a QR code on screen, an otpauth link or a secret. A copied code is hidden from clipboard histories and cleared after 30 seconds; type "2fa" and the account in the launcher.
- **Linked Items** (Hookmark): Link Current Item marks a file, mail, page or document and links it to the next one, both ways; Show Linked Items opens what's linked. Moved files are found again.
- **Network Connections** (Little Snitch, list form; System Tools › Network): which app is connected to which address and port, with Quit, and an optional alert when an app reaches a new address. AOM can't block traffic without a Developer ID network filter.
- **Bluetooth Batteries** (AirBuddy; System Tools › Battery & Power): AirPods left, right and case, keyboards and mice; a HUD on connect and a warning at 20 % if you want them. Keep the microphone on the one you choose when a Bluetooth headset connects, so music doesn't drop to call quality.
- **Month and world clocks in the menu bar panel** (Dato; Settings › General): days with events get a dot (only times are read), up to three cities. The full-screen meeting alert has been there since 7.4.
- **Hotspot Saver** (TripMode): listed apps can be kept closed while you're on the hotspot.
- **Shortcut sheet** (KeyCue): opened from the launcher, a click on a row runs that menu item.
- Every new feature is an automation action too, so it can get any shortcut or gesture.
- **HomePod / AirPlay audio** (from an audio review against live diagnostics, each claim checked first): the direct stream asks macOS not to nap AOM while it plays; a muted app keeps only its silent tap instead of a stream running for silence, and unmuting builds the stream on that same tap; an app nothing changes plays to the receiver directly; after a dropout the fade-in waits for the limiter's delay line, so the click a moment later is gone, and it rises on an S-curve; the counters, event logs and effect buffers the audio thread touches are wired in memory; the 2-second check no longer sweeps all of CoreAudio (the full sweep is every 15 seconds while playing) and doesn't wake the mixer unless something changed.

## [7.27.1] - 2026-11-29 — Share and Quick Look extensions work, clipboard text that looked like a marker

From a review of 7.27.0; each claim checked first (two did not hold up as described). Ledger: `docs/refactor-7.27.md` § 7.27.1.

- **Share › All of MacOS, and Quick Look for annotation projects, are registered again**: the three extensions were built as libraries, which signs them without their sandbox, and macOS ignored them.
- **Clipboard history**: copying text that starts with "AOMBLOB1:" no longer makes the next launch refuse the whole history; a history set aside as unreadable keeps its images.
- **Scrolling capture**: horizontal scrolls are matched to the pixel again (the fine pass searched in the wrong direction).
- **Script actions**: a script that closes its output and keeps running no longer spins a CPU core in the helper.
- **Recording**: frames are no longer appended to a writer that is not ready or was cancelled.
- **Smaller fixes**: conditional trigger groups follow their time/power/display conditions without switching apps; a capture cancelled before it began stops at once; gesture statistics are moved to their new file only once it is written; stricter checks for risky regular expressions, the local AI router's Python, the DeepSeek Harness archive and helper processes that never exit.

## [7.27.0] - 2026-11-29 — Fewer leaks, less main-thread work, safer links, smaller files

From three audits of 7.26.0 (engine files, the whole app, and 176 more files), each claim checked in the code first; about a fifth were not defects and are recorded with the reason. Ledger: `docs/refactor-7.27.md`.

- **Memory**: a finished recording lets go of its 4K frame, its input events and its GPU caches; clipboard history saves only its small index and new payloads (images live in their own encrypted files), so saving no longer briefly takes three times the history's size; AI record search reads files in 2 MB pieces instead of copying whole 150 MB logs; scrolling capture keeps bands and draws the result once; floating menus, the menu bar picture cache, annotation caches, capture drag files, link cards, meeting keys and intelligence caches are bounded or released.
- **Responsiveness**: screen recording renders frames off the main thread; Time Tracking, pinned windows, Sound settings routing, title-bar re-snapping and Quick Access imports read Accessibility or disk off the main thread; the trackpad's 120 Hz path no longer looks up symbols, settings or triggers per frame.
- **Crashes and hangs fixed**: keyboard shortcut recording (Esc now cancels), the export renderer's key glyphs, audio render-bus effect swaps, a tick race in app audio, the silence cutter, rounded rectangles, the capture timeout that never fired, helper processes that could fill a pipe and stall, sorting click hints, and trigger pausing read from input threads.
- **Privacy and security**: Apple Passwords is excluded from clipboard history; `aom://share-images` opens only files the Share extension staged; projects can't make Quick Look draw arbitrary images; link cards check every address a name resolves to; Flatten Redactions also clears the undo history; a blur over a Black Out no longer shows what it hid; the local AI router runs only after you allow that exact script; links say which steps they run; Dictation's autofix and screen-text triggers stay off in password fields and while the screen is locked.
- **Fixes**: one-letter Korean searches in Ask AI, 32-bit network counters that wrapped every 4 GB, meeting summaries that stopped after 15 minutes, Quick Entry dates like "2월 31일" and "밤 12시", hotspot data counting, battery top-up messages, fan overheating no longer ending battery care, backups that were stopped no longer count as run, Keep Awake ending on time, calculator results like √−1, DDC monitors that gave up after one failed write, and Ulanzi plugin timers and events.
- **Under the hood**: a shared `Services/Core/` (process runner, Accessibility, screen coordinates, paths, event hooks, synthetic input, CoreAudio, atomic files, formatters, privacy defaults); 19 large files split one type per file; 34 SwiftUI views moved out of `Services/`.

## [7.26.0] - 2026-11-29 — Dictation, compression and share links, sensors, link profiles

From DeepSeek's spec of five features found in nine Mac apps (Oracle `apps725`, against 7.25.1) and the 7.25.1 code-health audit (Downloads, 2026-11-29). Ledger: `docs/design-7.25.1-follow-up.md`.

- **AOM Dictation** (Settings › General › Dictation): hold ⌃⌥D, speak, let go — the text goes into the field you were typing in, recognised on this Mac in Korean or English. Esc cancels. Double-press fn instead when macOS Dictation is off. Optional: your own terms, Apple Intelligence clean-up with a style per app, and seven days of history. Automations get Start/Stop AOM Dictation actions.
- **Scroll direction for mouse and trackpad separately**, with apps that keep the system direction (Settings › Automation › Scroll direction). Per-app input sources now remember the source you last used in each app even when macOS switches it on activation.
- **Compress Media or PDF** (Finder › Services, the Files shelf, an action): a smaller copy of an image, a PDF or a movie up to 60 seconds, next to the original. Large images you copy can be shrunk on the clipboard too (off by default); they stay JPEG, or PNG when they have transparent pixels, so every app can paste them, and only a plain image copy is touched — a Keynote shape or a web image with its page text is left alone. Originals are kept for seven days.
- **Upload and copy a link**: Remote & Sync's Share menu and Capture › After capture upload to WebDAV, S3 or SFTP and copy a public link, or an S3 link signed for 1, 3 or 7 days.
- **Sensors** (System Tools › Power): one-minute graphs of temperatures, power and fans, one reading in the menu bar, an alert when the CPU stays hot or a fan stops, and a five-point fan curve (needs the updated hardware helper; it falls back to Auto under heavy load). Adapter input, its negotiated rating and battery power with its sign.
- **Links open in a browser profile or an app**: a link rule can name a Chrome-family or Firefox profile, or an app with a URL template. Short-link domains you list are expanded first, and Test shows where a link would go.
- **Under the hood**: UI previews and benchmarks are left out of release builds; a media key test no longer reports success without sending keys; the launcher, clipboard panel and annotation editor are split into smaller files, four design-kit files were folded into the others, and shared Keychain, defaults and Accessibility helpers replace copies.

## [7.25.1] - 2026-11-28 — The menu bar panel grows instead of scrolling

- **The menu bar panel grows down with its content** (your request): opening a tile's choices or more copies makes the panel taller, down to the bottom of the screen, instead of showing a scroll bar at 560 pt. It scrolls only when the whole screen height isn't enough.

## [7.25.0] - 2026-11-28 — Recording, time, backups, remote folders, and a cleaner HUD

From DeepSeek's spec of five paid-app features (against 7.24.1), each claim checked first. Ledger: `docs/design-7.25.md`.

- **The HUD's black frame is gone** (your report): in Dark Mode macOS drew a thin dark outline round the HUD's window. HUDs now draw their own soft shadow instead. The gesture HUD stays dark with white type in Light Mode too, and its corners are one smooth curve. The Focus, microphone and Text Capture HUDs got the same fix.
- **Record Steps** (Automation editor): do it once and AOM writes the steps — clicks, keys, typing (Korean too), app switches and pauses. A click on a named button is pressed by name. Otherwise it lands on the same spot in its window or on the same display. Esc stops.
- **When one shortcut runs several automations**, a small palette asks which one (1–9, A for all, Esc). Settings › Automation turns it off.
- **Statistics › Time**: which apps your time went to, idle time left out, rated productive or distracting, grouped into billable projects, exported as CSV. Off until you turn it on; it stays on this Mac.
- **System Tools › Backups**: copy a folder to a disk or another folder, only what changed, checked afterwards. Mirror keeps deleted files in SafetyNet for 7 days. Runs daily, weekly or when the disk connects.
- **Files › Remote & Sync**: WebDAV, S3 and SFTP (with your SSH keys). Browse, upload and download, or preview a sync with a local folder and run it.
- **System Tools › Hotspot Saver**: on an iPhone hotspot, quit the apps you choose, open them again after, and get told at 80 % and 100 % of a daily data budget. Blocking apps' traffic, as TripMode does, needs an Apple-signed network filter AOM can't have.

## [7.24.1] - 2026-11-28 — The tile menus slide in again, and a cleanup

From the Codex audit of orphaned and half-connected code and agy's review of 7.24 (Downloads, 2026-11-28), each claim checked first. Ledger: `docs/design-7.24.md` §5.

- **Capture's choices slide in below the tiles again** (your request): clicking Capture, Clipboard or another tile with choices shows them under the tiles, as before 7.24, instead of switching the panel to another page. Capture's round badge opens them too.
- **Pasting a recent copy from the panel** now pastes into the app you were in when the panel opened, the same careful way as the clipboard shelf. It waits until that app is in front and checks the copy is still on the clipboard, instead of a fixed short wait that could lose to the panel's own keyboard focus.
- **The panel stays under 560 pt**: recent copies show the newest one, with “2 more” to open the rest.
- **No more launch warnings from Folder Rules**: its status update no longer happens while the window is first drawn (20 SwiftUI warnings at every launch in 7.24.0).
- **Faster Back and Forward while typing**: the menu command found for an app is remembered for 10 seconds instead of searching the menu bar each time (up to 0.35 s).
- **Lighter background work**: the clipboard is read every 0.5 s instead of 0.15 s, and right after ⌘C or ⌘X, so copies are caught as quickly as before. Regular expressions used for triggers, workflows, Folder Rules and Quick Entry are compiled once.
- **Cleanup**: seven unused views were removed. Toggle Do Not Disturb is no longer offered in the launcher, where it couldn't run without setup, matching the action browser. A setting that nothing read is no longer written.

## [7.24.0] - 2026-11-28 — A menu bar panel you can work in

From the menu bar spec of 2026-11-28 (DeepSeek, against the 7.23 code and snapshots), each claim checked first. Ledger: `docs/design-7.24.md`.

- **Settings › Appearance styles everything**: the menu bar panel, the launcher, Quick Entry and the Drop Shelf followed the system even when AOM was set to Dark or Light. They follow your choice now.
- **The menu bar panel** (now 396 pt wide):
  - The search at the top takes typing as soon as it opens. It finds AOM's commands, icons hidden in the menu bar (Enter opens one) and things you copied.
  - The sound output, mute and volume are right there.
  - Your last three copies paste with one click.
  - Every tile works the same way: the round badge switches it or runs it (Capture takes an area), and the name opens its page in place, without the panel jumping.
  - The quick actions come from four tools instead of three captures.
  - The panel no longer refreshes itself every 5 seconds unless something is counting down.
- **Menu Bar page**: icons on a light page were white on light grey until the bar was read again; the bar's colour is kept now, softened, and white pictures get a dark lane. The eight panes stay listed beside the pane from 708 pt wide.
- **Menu bar items keep their width** when a number gains a digit (Focus 9:59 → 10:00, 9° → 10°), so neighbouring icons don't shift. The weather can also sit inside AOM's own icon (Menu Bar › Weather).
- **Window Tiling**: with no snap zones, three starter sets are one click away.
- **Workspace**: every tool row's controls line up; ⋯ shows on hover (and on right-click).
- **Capture**: one slim toolbar row, with your captures right below it.

## [7.23.0] - 2026-11-28 — Quick Entry, a two-pane browser, and the rest of 7.22

From DeepSeek's design reference of 2026-11-25 (ten apps not analysed before — Things, Fantastical, Hazel, AppCleaner, DaisyDisk, Transmit, Soulver, Moom, Mimestream, Monodraw; on Drive, AOM-Reports/2026-11-27) and the items 7.22 left open. Each claim was checked against the code first. Ledger: `docs/design-7.23.md`.

- **Mouse Back no longer quits AOM**: a Back or Forward from the mouse's side buttons or a gesture read the keyboard layout off the main thread; on macOS 27 that crashed AOM once the input source had changed (한/영), after which the buttons did nothing until AOM was opened again (crash report 2026-11-28 10:20).
- **A hidden secret can't be found by typing part of it**: the clipboard card stayed locked, but a search for some of its characters still listed it — telling anyone watching that the text was there. Free-text search now skips hidden secrets (they are still found by app, type, pinboard, date or `is:secret`), on the shelf, the Clipboard page and the launcher.
- **Quick Entry** (⌃⌥N, Settings › Shortcuts; or ⌘K › Quick Entry): a small field over any app for a note, a reminder or an event, without taking focus from the app. ⌘↩ saves and keeps it open for the next one. A sentence with a time — “내일 3시 회의”, “lunch friday 12pm” — becomes an event or a reminder at that time. Calendar and Reminders are asked for only the first time you save one. A shortcut that can't be registered says what, why and what to do.
- **The launcher reads sentences**: type a title with a time (“내일 3시 회의”) and the first row adds it to Calendar (↩) or Reminders (⌘↩). Anything else searches as before.
- **Symbols** in the launcher: box drawing, arrows, maths, shapes and currency by name (“arrow”, “화살표”, “won”), with the last 18 kept.
- **Two-Pane Browser** (Files › Tools, or ⌘K): two folders side by side, drag to copy (⌘ to move); a taken name asks Replace (the old one goes to the Trash), Keep Both or Skip; transfers queue below with the reason when one fails and Try Again.
- **Folder Rules and iCloud**: files whose content is only in iCloud or a file provider are downloaded before rules apply (or left alone, your choice), and the page says how many and which.
- **Drop Shelf at the screen edge**: push a dragged file against the left or right edge of the screen to open the shelf there (Files › Drop Shelf).
- **Clearer failures**: permissions say what stops working without each one; the uninstaller warns when Full Disk Access is off (and Full Disk Access now shows its real state); AI and weather errors name the cause — clock off, address not found, server refusing, certificate — with the next step.
- **Meeting notes**: one mixed `meeting.m4a` beside the recordings; macOS 26's newer on-device speech model where available; “Others 1 / Others 2” when two voices on the call are clearly different; optional recording without asking (Settings › Capture › Meeting notes).
- **Recording Studio**: the camera fades out during pauses of 1.4 s or more; Show Pauses marks them on a strip; Add Zoom Range zooms over a stretch of time; a Precise ↔ Smooth slider for the cursor.
- **System Tools**: Network Info lists the apps using the network now; Folder Sizes can colour by kind or by age.
- **Automation**: Text appears on screen can watch the front window or a region you pick.
- **Typing**: optionally fix Korean typed in English as you press Space (“dkssud ” → “안녕 ”), never in terminals or code editors (Settings › General › Input sources).
- **Clipboard**: the menu bar panel says how many items expire within the hour.
- **Design**: denser rows (30/38 pt), tool pages without the large mark beside their sentence (Workspace keeps it), page widths by kind of page.

## [7.22.0] - 2026-11-27 — Safer clipboard, meeting notes, and commercial-app polish

From DeepSeek's 2026-11-26 report on Oracle (DaisyDisk, Screen Studio, TextExpander, Proxyman, Granola/MacWhisper and others), each claim checked against the code first. Ledger: `docs/design-7.22.md`.

- **Clipboard secrets are hidden** (the report's security finding): an item that looks like an API key, token, private key or password showed its text on the shelf, in the stack, in launcher rows and on the Clipboard page. It now shows a lock and its length; Show or ⌥-click reveals it until the panel closes. Pasting still uses the full item.
- **Items can expire**: Expire › In 1 Hour, Tomorrow, In a Week, After Pasting Once, or Never. Paste Once deletes the item right after the paste and clears the clipboard a minute later. Unpinned secrets leave history after a day (Clipboard › Privacy; Undo Delete brings them back).
- **Search by meaning**: type `~` before your words on the shelf (Korean or English, on this Mac). Code clips are coloured.
- **Meeting notes without a bot**: Record Meeting (Capture menu, the meeting alert's Join and Record, an action, or the offer when your microphone turns on during a calendar meeting) records your microphone and the call, writes a transcript on this Mac with Me / Others, and a summary with decisions and action items when Apple Intelligence is on. A red dot with the time shows in the menu bar while it records. Files: Documents › AOM Meetings.
- **Recording Studio**: Cut Silences (Screen Studio's pause detection, non-destructive, Undo Cuts, 10 ms fades at cuts); the pointer is recorded at 60 Hz and smoothed with a One Euro filter; zoom can follow the pointer.
- **Automation**: Run Scene action; Microphone turns on / off and Text appears on screen triggers (on-device text recognition, only while the screen changes).
- **Typing**: Fix Korean/English Typing (dkssud ↔ 안녕) as an action and a text transform; snippet fields are asked in a small panel at the text cursor instead of the launcher.
- **System Tools**: live download/upload with a 60-second graph in Network Info; Folder Sizes can show rings (DaisyDisk-style) as well as the map.
- **Design**: cards have a hairline edge, pages use up to 1,180 pt of a wide window, page header marks are smaller, the menu bar panel uses the type scale.

## [7.21.1] - 2026-11-26 — Sidebar selection without SwiftUI faults

- Choosing a page in the sidebar changed app state while SwiftUI was still drawing the list, so every launch and page switch logged dozens of "Publishing changes from within view updates" faults (77 at one 7.21.0 launch; traced with the fault backtraces to the sidebar selection → navigation → page activity). The selection now applies on the next run-loop turn.

## [7.21.0] - 2026-11-26 — Defect sweep and a calmer, reference-driven design pass

Ledger with evidence and the 26 references: `docs/design-7.21.md`.

- **Launcher AI answers no longer go missing**: the last line Claude Code wrote just before exiting (often the final answer) was dropped, and the error text was read while another thread wrote it. A reply sent after the agent had quit could terminate AOM (SIGPIPE); it now fails gracefully.
- **Lower idle CPU**: App Audio swept CoreAudio every 2 s whenever an app had a session, even a silent one (4–6 % CPU on this Mac with a waiting HomePod tap). Only playing sessions sweep every 2 s now; everything else every 6 s behind CoreAudio's own notifications.
- **No more menu rebuilds on every click**: any change in the app (switching pages, typing in a search) rebuilt the whole main menu, which macOS 27 then re-sent to Spotlight twice (about 700 failed donations a day). The menu now updates only when the launcher shortcut changes.
- **Empty images are skipped** instead of being decoded (link favicons with an empty reply logged ImageIO errors).
- **Design** (Apple's Liquid Glass guidance, HIG, Linear, Raycast, Figma, Vercel, iStat Menus, Things, CleanShot): segmented controls show their selection with the system's neutral thumb instead of a solid accent bar (42 controls); Workspace's Now / All Tools moved to the toolbar; automation steps show their switch, options and drag grip on hover (a step that's off keeps its switch; right-click has the same menu); sidebar states like "Off" are plain text, capsules are kept for things that need you; Workspace tool rows use a quiet ⋯ instead of a blue chevron; links and files in Clipboard keep both ends ("developer.…/sidebars"); a fast Clipboard search no longer flashes a spinner.
- UI snapshots on CI now record SwiftUI runtime issues per page.

## [7.20.0] - 2026-11-25 — Mouse navigation, device groups, faster lookups

From the performance audit and the device/storage branch (`aom/device-groups-storage-shortcuts`, 4a770ad, a9991de).

- **Mouse Back/Forward everywhere** (Settings › Automation › Keyboard & mouse, on by default): the side buttons go back and forward in the app under the pointer even when it only understands the keyboard — Finder, System Settings, Music, Notes, Slack, Notion (⌘[ ⌘]), VS Code, Cursor, Windsurf, Sublime (⌃- ⌃⇧-), Xcode (⌃⌘← →), Obsidian (⌘⌥← →). Browsers and JetBrains IDEs keep their own handling; unknown apps, the desktop, secure text fields and buttons you've bound yourself are left alone. The app under the pointer gets the keys even when another app is in front.
- **Gesture statistics**: each input was counted twice in its per-gesture total, so success rates read 50 %; fixed, and saved totals are corrected once.
- **Device automations**: Ulanzi Deck (41) and UGREEN (4) automations are grouped; storage shortcuts template — ⌥T Empty Trash (asks first), ⌥Y opens Free Up Space (`aom://open-free-up-space`), added only when the keys are free.
- **Back/Forward shortcuts in web editors**: AOM presses the app's own Back/Forward menu item while you type, in nested menus too, off the main thread.
- **Performance**: the menu bar panel refreshes every 5 s instead of every second while open; saving or restoring window layouts asks only apps that own windows and reads three window attributes in one call; PDF date patterns and trackpad diagnostics arguments are built once.

## [7.19.0] - 2026-11-25 — Calm Workbench, finished

The 7.18 ledger's open items and a second look at the 7.18 screenshots.

- **Audio** (D17): the Applications mixer is a table — Application, Mute, Volume and Magic Boost titled once over aligned columns. The floating mixer button has its own icon, apart from the options menu.
- **Capture** (D19): a List view beside the three thumbnail sizes — thumbnail, name, kind, pixel size, time and kept mark — with Open & Annotate, Copy, Show in Finder, Keep and Delete on each row.
- **Menu Bar**: lanes are calm wells; the menu bar's own colour sits only in a strip behind the icons, so captured icons keep their background. The header says when the menu bar was last read and whether some items couldn't be (N08).
- **Settings** (R08, R09): every search result has its own Show button (and Return/context menu); the catalog is built once per window.
- **Workspace** (N07, R10): a permission that is off reads apart from one AOM hasn't asked for yet; the overview rail says when its figures were read.
- **Clipboard**: Copy and the item menu act on the item you're looking at, even before you click a row.
- **Text Actions**: the Position and sample pickers keep their full width. **Automation**: the name keeps room before "Every app" and the switch.
- **Previews**: `--aom-preview-sample-data` also fills Audio (five apps with mixed states) and Capture (twelve drawn captures).

## [7.18.0] - 2026-11-25 — Calm Workbench

From the 7.17.0 independent re-review (R01–R18), the 19-app design review's open items, and a static review of the shell — planned from CI-rendered screenshots of every page (`docs/design-7.18.md`). Built by five GPT-6.2 Sol workers plus Claude; status of every item in `docs/design-7.18.md`.

- **Toolbar**: no permanently disabled Actions ⋯, no in-window palette 🔍 and no Diagnostics stethoscope on every page. Pages show their filter field, one options menu (slider icon — never a second ⋯) and their primary action. ⌘K and the sidebar open the one launcher; Diagnostics stays in the View menu with its shortcut.
- **Action bar**: a selection with more than three actions gets a More menu for the rest, destructive ones last.
- **List + detail pages** (R01, R02, R17): narrow windows really drill in — list, then the item with Back (Esc) — and the inspector no longer covers the detail's buttons; inspector widths are remembered per page (R06).
- **Clipboard** (R03, R04, R18, D16): every command acts only on a row you chose that is still on screen (never on the auto-highlighted first row or while a search is settling); each delete has its own undo; image previews decode off the main thread and stop when you move on.
- **Automation** (R05, R14, D13): search and scope in the toolbar; steps reorder by drag; branch steps are indented rows with a rail instead of cards inside cards; drafts and the inspected step survive window resizes.
- **Workspace**: the overview rail shows beside two columns at the default window size; "Nothing running" is one line instead of a card.
- **Menu Bar**: the first visit shows a Set Up banner instead of opening a sheet over the page; the five-line explanation moved behind ⓘ; the selected item is a group under the lanes, not a card in a card.
- **Settings**: the search field fits ("Search"); AI providers, model, instructions, records and agents are searchable.
- **Window Tiling** (R15): the toolbar no longer repeats the tiles; zone editing re-checks the display and says so if it was disconnected.
- **Files**: inspector with breadcrumbs and actions, remembered width; the dialog illustration folds away; missing favourites are marked.
- **Folder Rules**: inline cards no longer capture Return/Esc; inspector rows; PDF text cache expires by earliest deadline.
- **Text Actions / Activity / System Tools / Focus**: preview apart from settings, keyboard reordering; consistent chart units and empty states; one card level.
- **Launcher**: unavailable rows say why on the row. **Menu bar panel**: Running/Paused in words, not colour alone.
- **Previews**: `--aom-preview-sample-data` fills Clipboard, Automation, Files and Folder Rules; `.github/workflows/ui-snapshots.yml` renders every page light/dark on CI.

## [7.17.0] - 2026-11-25 — Native Workbench 2

From the 7.16.1 design binary review (`AOM-7.16.1-상용앱19종-디자인-바이너리검수-2026-11-25.md`, D01–D32) and its independent review. Status of every item: `docs/design-7.17-workbench2.md`. Release candidate: code CI passed on 86efcc5; real-window screenshot, accessibility and performance checks remain pending.

- **Shared layout** (D02–D04): list + detail (+ inspector) pages decide from the width they have, through one tested resolver with 20 pt of hysteresis; saved widths are checked and come back when the window widens; dividers drag from what is on screen; dragging the list wider can close the inspector.
- **Selection** (D03, D05): a search or filter that hides the selected item leaves nothing selected — in Automation, Clipboard, Capture and Audio — so ⌘↩, Return, Space, ⌫ and ⌘C never act on a different row.
- **Inspectors** (D09, D12, D15, D18, D20, D25): one inspector style (aligned label/value rows) for Clipboard (item details), Automation (the selected step's options beside When → Then), Audio (the selected app's effects), Capture (size, file, commands) and Files (a recent file's info and path). Each appears only where the page has room and toggles with ⌥⌘I.
- **Automation** (D14): one status line under the name — on and saved, off, no steps, or why it can't start or run. The list keeps its scroll position across narrow and wide windows.
- **Window Tiling** (D21, D22): the real displays and the active zones drawn to scale at the top, the usable area apart from menu bar and Dock; Saved Windows can preview what a restore would move and skip, and why.
- **Menu Bar** (D23): clicking an icon shows its section, lock reason, Move to and Rename under the lanes.
- **Folder Rules** (D27): out-of-date and updating previews can't run picked items; Test a File says match, no match or can't tell for each condition.
- **Settings** (D31): a search result opens its pane at the setting and focuses it.
- **Workspace** (D10, D11): Now starts with what needs you; the rail shows Today, This Mac or Recent, one at a time.
- **Activity** (D30): an event log apart from the figures, following the period and the chart's selected bar.
- **System Tools** (D29): the last task's result, Run Again and whether it can be undone, under the header.
- **Clipboard** (D16): the library's pinboard and type come back after the page is rebuilt.
- **View › Compact Sidebar** (D08), off by default. **Diagnostics** (D01) is no longer called Inspect.

## [7.16.0] - 2026-11-24

Fixes from GPT's independent review of 7.15 (`~/Downloads/AOM-7.15-독립검수-75refs-2026-11-24.md`, V01–V16). Status of every item: `docs/design-7.16.md`. The per-page restructuring (Inspector, Automation, Audio, Clipboard, Capture, Window Tiling) is not in this release.

- **Actions panel** (V01, V08): selection by action id, checked again when Return is pressed; a long list scrolls inside a 420 pt panel with the keyboard selection kept in view; the panel closes when the page changes.
- **Automation and Clipboard bar buttons** (V02, V03) look the automation or clipboard item (and pinboard) up by id when pressed, so they act on the current version and do nothing for one deleted meanwhile; the clipboard bar refreshes when a pinboard is renamed or reordered.
- **Page action contexts** (V04): a page rebuilt quickly can no longer lose its actions to the old copy's late clean-up.
- **Workspace header** (V05) moves its action and the Now/All Tools switch under the status in a narrow window.
- **Menu Bar page** (V06, V07): crossing the width where the pane list becomes a pop-up keeps the open pane (one layout that changes direction, 16 pt of hysteresis); the header separates "hiding is off", "AOM can't read the menu bar", "Reading the menu bar…" and "Nothing is hidden", counting each app once.
- **Toolbar** (V09): Actions and Search are separate toolbar items.
- **Permissions** (V10): a permission macOS doesn't report reads "check manually" instead of a green "allowed".
- **Clipboard comparison** (V15): one comparison at a time, latest wins; a superseded or closed comparison stops partway.
- **Folder Rules PDF text** (V16): expiry is scheduled for the oldest page's own deadline.
- Unused action-bar properties removed (V11).

## [7.15.0] - 2026-11-24

First structural pass of the Native Workbench redesign (`~/Downloads/AOM-7.14-Claude-UIUX-구현프롬프트-2026-11-24.md`, `AOM-7.14-Native-Workbench-50refs-2026-11-24.md`, mock-up M01–M36). Status of every ticket: `docs/design-7.15.md`; this release does not complete the redesign.

### Main window shell
- **No bar under every page** (M03): Actions (⋯, the same action panel) and Search (the same ⌘K palette) are in the toolbar, reachable with the sidebar hidden. A slim bar appears under the page only while a selection offers actions; their keyboard shortcuts are unchanged.
- **Solid, flat content** (M04): cards in the main window no longer take the glass rim and drop shadow; the window background still follows Settings › Appearance › Translucent Window, and the launcher, HUDs and floating panels keep their glass.
- **Page headers adapt**: when a header's controls don't fit beside its sentence (narrow window, long text), they move under it. Workspace tool rows are compact again (40 pt).

### Pages
- **Workspace** (M01, M06): one status from the same snapshot the page uses — "Ready to work", "AOM is paused" or "AOM needs 2 permissions" with its one action and the permission chips — instead of a header that only knew the master switch plus a second status card.
- **Files, Menu Bar, System Tools** headers state something ("Files is off", "Menu bar hiding is off", "Maintenance and quick fixes") instead of repeating the page name in the toolbar.
- **Menu Bar**: the eight panes are a list beside the pane (Bartender 7 / Ice preferences), a pop-up below 860 pt; ↑/↓ move between them.

## [7.14.0] - 2026-11-24

Codex's review of 7.13.0 (`~/Documents/Codex/2026-11-24/x20/outputs/AOM-7.13.0-패치-검수-보고서-2026-11-24.pdf`), a new main window look, and the Mute Mic tile removed from the menu bar panel. Details: `docs/design-7.14.md`.

### Main window (after the Native Workbench mock-up)
- **Page headers** show the tool's colour icon beside a status sentence (18 pt), with no band or shadow; Workspace says "Ready to work" (or "AOM is paused") instead of repeating its name.
- **Favorites in the sidebar**: right-click a page › Add to Favorites (up to six, Move Up/Down); it moves above the groups.
- **Sidebar icons are solid colour squircles** (System Settings, Bartender 7, Ice); its status words ("Off", "Paused", ⚠ 2) are small capsules.
- Workspace's tool rows show each tool's colour icon (One Switch, Control Center) in taller rows; section counts are capsules; empty pages show the tool's icon lifted; Automation's input kinds carry tinted icons.

### Menu bar panel
- The **Mute Mic** tile is gone. A mute started elsewhere still appears as a live row with Unmute.

### Fixes from Codex's 7.13.0 review
- **Undo of Delete Shelf** could point a row at a different file that had taken the original's name; the row now names the original in the Trash, and rows whose file is gone are left out and counted (S1).
- **Compare With…** works out a large pair (over 64 KB) in the background with "Comparing…" instead of holding the window (≈ 0.3 s for 1 MB); the result and the texts are dropped when the screen closes or the history is erased (S2).
- **Saved searches**: an impossible "modified:" (1e308y) could quit AOM while building the summary; ranges are capped at 100 years (S3).
- **Free Times** reads only start, end, all-day and free/busy from your calendars.
- **Folder Rules' PDF text** expires after 10 minutes even when nothing else is read, and a read finishing after Folder Rules stopped isn't kept.
- **Drop Shelf**: two drops receiving at once share the progress row; one timing out no longer clears the other's.
- **Files dialog panel**: recent folders are de-duplicated against Finder windows whichever list arrives first.
- **Menu bar hiding**: the same answer arriving twice no longer invalidates the restriction already in use.

## [7.13.0] - 2026-11-24

The GPT 7.12.1 spec and the Gemini 7.12.1 report, each claim checked against the code first (several of Gemini's described code that 7.10–7.12 had already changed). Details, and what was disproved or left open: `docs/design-7.13.md`.

### Launcher
- **Compare With… finds the real changes**: two equal long copies showed every line changed (a 2,000-line pair crossed the comparison's size cap); lines both texts share at the start and end are now set aside first, and a big differing middle uses a proper diff. **Swap Sides** really swaps (it always re-sorted by date), text that spells "⏎ (newline at end)" no longer equals a trailing newline, Windows line endings compare as equal, and the header counts what changed, was added and was removed.
- **Free Times**: if your calendars can't be read, the screen says so and nothing is copied — before, a failed read looked like a free week. A time that has already started drops out when you copy. Working hours are in **Settings › Shortcut Recorder › Free times**.

### Drop Shelf and Files
- Showing the shelf while it was fading out could leave it closed; the Files dialog panel could stay on screen but invisible when a new dialog appeared during its fade.
- Remove and Delete Shelf name a file the Trash refused instead of reporting success.
- Files an app promises but never delivers stop blocking the shelf after two minutes; later arrivals are still added.
- Finder windows and recent folders in the dialog panel each appear as soon as they're read.

### Menu bar, switcher, folder rules, audio
- A hide request macOS never answers fails open after 5 seconds; a late answer is discarded.
- The window switcher keeps the selected window when another card goes away.
- A folder rule without "Recognize scanned PDFs" no longer acts on text another rule recognized. Page text stays in memory at most 10 minutes / 4 MB and is dropped when Folder Rules is turned off.
- HomePod: audio-health.json counts wired code (`wiredCodeBytes`) apart from page-touched code (`touchedCodeBytes`); a stream started with `AOMAudioWireCode` off can no longer release another stream's hold.

### Cleanup and efficiency
- Six unused declarations removed (an old menu bar row view, a 7.11 HomePod check wrapper, three unused properties, an unused card parameter).
- Tolerance on the seven repeating timers that had none, so macOS can coalesce their wake-ups; the Menu Bar settings panes re-read defaults once per burst of changes.

## [7.12.1] - 2026-11-23

- **The HomePod code-residency change of 7.12.0 didn't take effect**: on the installed 7.12.0 only 1.7 of AOM's 26 MB of code was resident during a HomePod stream — macOS 27 refuses `mlock` on code pages ("Operation not permitted", measured with a test program; constant data can still be wired). While a HomePod stream runs, a utility timer now reads one byte of each code page every second (about 1,700 reads), which keeps the code resident without wiring; constant data stays wired. `AOMAudioWireCode` = NO still turns both off.

## [7.12.0] - 2026-11-23

Codex's two specs of 2026-11-23 (`AOM-7.11-개선-및-신규기능-명세서`, `AOM-상용앱-30종-기능확장-명세서`), the HomePod dropouts measured today, and bugs found in AOM's own log. Details and what is still open: `docs/design-7.12.md`.

### HomePod dropouts
- **Measured**: 7 dropouts in 6 minutes, each a HAL cycle that came 5–12 ms late at the HomePod's fixed 2.7 ms cycle, all with memory warning and 7.2–7.6 GB swapped (8 GB Mac). The HAL logged them in AOM's process only, not in coreaudiod; AirPlay's sender reported no transmit errors, so Wi-Fi was fine. One app (Ulanzi Studio, up 44 h) held 2.3 GB.
- **AOM's audio code stays in memory while a HomePod plays** (its buffers already did): about 30 MB of AOM's code and constants are wired for the stream's life and released after. `defaults write com.kyw.allofmacos AOMAudioWireCode -bool NO` turns it off. Not yet confirmed by listening.
- **⌘K › Check HomePod Audio** now counts the last 30 minutes' dropouts with the memory state each one was recorded under, names the three apps using the most memory, and offers **Quit and Reopen** for one that has grown far past normal (browsers excluded — they're usually what's playing).
- A burst of dropouts (3 in 10 minutes) while memory is short posts **one notice an hour** naming the biggest apps (`AOMAudioGlitchNotice` = NO turns it off).
- **Balance showed “100% R” on a HomePod**: the per-channel volume reads failed and their status was ignored. A device without left/right volume now shows “—”.
- A helper process that quit no longer logs “no object with given ID” when its listener is removed.

### Drop Shelf (Codex FIX-1, FIX-2, NEW-1)
- **Named shelves** (Dropover): click the shelf's name for the shelf list, New Shelf…, Rename, Pin, Also Add To, Delete. Each shelf keeps its own selection; files that arrive late, copies and ZIPs land on the shelf they started on. Type a shelf's name in the launcher to open it, pinned shelves first. Two shelves can hold the same file; a move made by AOM updates both; deleting a shelf trashes only received files no other shelf holds (Undo brings it back). The old shelf.json becomes the Default Shelf (ids, order, paths kept; read back before the old file is set aside).
- **A stopped ZIP leaves nothing**: ditto writes a hidden working file and only a finished archive gets its name (never replacing one that took the name); Stop is honoured between copied files too.
- **Missing files are counted**: Copy To / Move To ask for every chosen file and say “Copied 2 of 3 items… Couldn't copy “견적.pdf” because it no longer exists”; Compress says which file is missing and offers **Zip the Other N**; when all are missing nothing is made.

### Folder Rules read PDFs (Codex NEW-2, Hazel)
- Condition **PDF Text (first page)** contains / does not contain. Rename tokens **{after:공급자}** (the text after a label on its line) and **{pdfdate}** (the page's one date, any of 2026-11-03, 2026년 11월 3일, Nov 3, 2026).
- **Recognize scanned PDFs** per rule: a first page without text is read on this Mac (Korean and English); text PDFs never are. Nothing is written into the PDF, and the text isn't stored.
- A PDF the rule can't decide — locked, no text, label missing, no date or two dates — is recorded once as **Needs review**, stays where it is and isn't handed to a later rule. Only PDFs are opened, only for rules that need them, one version once; Approve reads it again before acting.

### Launcher
- **Snippets go back** (Codex UX-1): Previous Question or ⌘[ from the second question on; the earlier answer comes back to edit and the later question's draft is kept.
- **Saved searches** (HoudahSpot): Search Files takes `in:~/Documents kind:pdf modified:7d` (also 폴더:, 종류:, 수정:), and **Save This Search…** keeps the conditions by name; the last-7-days part is counted again each time. A folder that's gone or closed says so instead of “no file”.
- **Compare clipboard texts** (Kaleidoscope): ⌘K › Compare With… on a text in Clipboard History; − older, + newer, ± changed with the changed part in [brackets] (readable without colour, never splitting a Korean syllable or an emoji).
- **Copy Free Times** (Fantastical): weekdays 09–18 in your calendars, 30/45/60/90 minutes, pick up to three, copied as “월요일 11/24 10:30–11:30 또는 …”; busy all-day events block the day, Free events don't; checked again right before copying. Nothing is created or sent.

### Fixes
- An empty Clipboard History offered **Clear Search** with nothing typed; empty screens now offer what fits (Clear Search, Show Everything, Go Back).
- The sidebar's permission badge read tccd twice every 5 s for as long as AOM ran, window hidden or not; it now reads only while the window is on screen.
- The Files page names the active shelf when there are several.

## [7.11.0] - 2026-11-22

Kill Process, weather that shows what you pick in °C or °F, menus on the AOM panel's features, and the AOM icon that closes on the second click. The battery limit below 80 % could not be done without SMC on this Mac (macOS offers 80–100 % only). Details: `docs/design-7.11.md`.

### Kill Process
- Launcher › **Kill Process** ("kill process", "프로세스 강제 종료", "강종", "killapps"): every app, menu bar app, helper and command-line process you can end, one row per instance with its PID, its app or path, and memory. **↩ force quits the selected one at once** — no question, no menu — and the list and your search stay for the next one.
- The process is checked again right before it is ended (PID and start time), so a reused PID is never hit; a Return that finishes Korean input or a held Return does nothing; AOM, Finder, Dock, WindowServer and the session's own processes are protected. "Ended", "already ended", "not allowed" and "still running" are told apart.
- The old screen is **Quit App · 일반 종료** (asks the app to quit, so it can save).

### Launcher
- **Comes back as you left it**: closed without running anything — you clicked another app, pressed Esc or the hotkey — the launcher keeps its screen, search and selection for 90 seconds, as Raycast does; running a row, or waiting longer, starts at the root again.
- **⌘[ goes back a screen** even with the cursor in the search field, so a Back gesture or mouse button (which sends ⌘[) works there.

### Back gesture in text fields
- A Send Keyboard Shortcut action no longer loses ⌘[ (or any ⌘ shortcut) to a focused text field in another app: when that app has a menu command with the shortcut (History › Back), AOM chooses it through Accessibility; otherwise the keys go as before.

### Weather
- The menu bar reads **☀ 20°C** or **☀ 68°F**. Choose and order what sits beside the icon — temperature, feels like, today's high/low, chance of rain, humidity, wind — in Menu Bar › Weather, with a live one-line preview; the weather icon's menu has **Menu Bar Display…** and per-item toggles. Icon-only setups stay icon only.
- Switching °C/°F converts the reading you have at once (also offline) — 20 °C becomes 68 °F, never "20°F". Wind shows km/h or mph; long lines drop their last items, the tooltip shows all of it and when it was measured.

### AOM panel
- **Capture**, **Clipboard** and **Keep Awake** open their own commands when you click their name: Capture Area / Window / Full Screen (the panel closes first, nothing is captured by opening the menu), Open History / Pause or Resume Collecting, 30 Minutes / 1 Hour / Turn Off with the minutes left. The round switches still switch on their own. Workspace's Capture, Clipboard and System Tools cards have the same commands behind a visible menu button.
- **A second click on the AOM icon closes the panel** (it used to close and reopen); open menus close with it.

### Battery
- Checked on this Mac (MacBook Air M1, macOS 27.3): macOS's own charge limit accepts only 80, 85, 90, 95 and 100 % and refuses 60–75 %. A lower limit needs SMC, which this release does not touch. Settings keep offering only what macOS accepts.

## [7.10.0] - 2026-11-22

The menu bar works the way Bartender 7 does, on macOS 27: hiding actually hides, the settings follow Bartender's own panes (decoded from its app bundle for DeepSeek's report 07 on Oracle), and a Setup guide explains how to use it. Details and what is still open: `docs/design-7.10.md`.

### Hiding that works on macOS 27
- 7.9's ❮ hid nothing on macOS 27: the system drops a status item that grows very wide, so the old "long divider" never pushed icons off. AOM now uses macOS's own menu bar restriction (MenuBarClientCore, as Hidden Bar 1.11 and Bartender 7 do): you choose Shown, Hidden or Always Hidden **per app**, and macOS hides the rest and closes the gaps. macOS's own icons (clock, Control Center, battery …) always stay. This is a private macOS framework — the first exception to AOM's no-private-API rule — wrapped so a change in macOS fails open (everything shows) instead of crashing.
- If macOS ever hid AOM's own ❮ too, AOM shows everything again at once, so the menu bar can't get stuck hidden.
- Clicking a hidden icon in the Bar lets that one app back into the menu bar, clicks it, and hides it again once its menu has closed (Advanced › delay, 15 s like Bartender). The clock still opens Notification Center while icons are hidden.

### Settings, pane by pane (Bartender 7)
- **Setup Guide** (opens the first time, and from the page header or ❮'s menu): the three sections, the Accessibility and Screen Recording cards with live ticks and "Open macOS … Settings", and how to show hidden icons.
- **Menu Bar Items**: "Shown / Hidden / Always Hidden menu bar items" as strips in your menu bar's colour, icons right-aligned with their real pictures and no boxes — drag between strips. The **New Menu Bar Items** pill sets where apps seen for the first time go. **Presets** save a layout and switch to it ("Preset: … / Remove Applied Preset").
- **Item Settings**: every app with an icon, "Menu bar item should: Show / Hide / Always Hide", expand for each icon's search name, Rename… and Open.
- **General**: "Show hidden menu bar items when" — **Click on empty menu bar space** (on by default), **Swipe or scroll in menu bar**, **Hover over empty menu bar space** with both delays; Automatically rehide; the Bar; the menu bar icon (chevron, dots, dot, line); icon spacing; show everything on a display wider than a width you pick.
- **Bar**: preview, at the mouse or under ❮, hide when the pointer leaves and after how long.
- **Hotkeys**: Show hidden / Show all / Quick Search / Keyboard navigate, and **a key per menu bar item** with Left Click, Right Click, either with Option, or "None - just show".
- **Advanced**: **⌘-dragging in the menu bar shows every section**, the Bar when the menu bar has no room for the hidden icons, the temporary-show delay, the hiding method in use, Reset layout.
- ❮'s right-click menu: Show/Hide, Show All, Search, Keep Shown, the Bar, hover, empty-space click, Hide Again After, Menu Bar Settings…, Setup Guide….

### Gemini review
- About 20 points from Gemini (AI Studio) were checked against the code and fixed — among them triggers that never started at launch, nothing hiding on the first drag to Hidden, a hover-opened Bar closing under the pointer, the Setup guide's dead end without Accessibility, item hotkeys after a restart, and hiding lost after changing icon spacing. Two claims were disproved. List: `docs/design-7.10.md`.

### Cleanup
- One event monitor watches only what your settings need (pointer moves only while hover is on); menu bar hit tests run off the main thread with timeouts; launches are coalesced. Unused code found by periphery and confirmed by search was removed (dead tokens, an unused greeting and menu-editor section, stale properties).

## [7.9.0] - 2026-11-22

The Menu Bar page is rebuilt after Bartender, Ice and Hidden Bar (the Oracle analyses of Bartender 7.1, Ice 0.11.12 and Hidden Bar 1.11.1), the weather card is redesigned, and the words that showed through the window in 7.8 are gone. Details: `docs/design-7.9.md`.

### Menu bar layout (Bartender's Layout)
- The real menu bar, **pulled down into three lanes** — Shown, Hidden, Always Hidden — each drawn like a strip of the menu bar with every item's own picture. **Drag an icon to another lane** (or onto an icon to put it before that one) and AOM moves the real item: it shows everything for a moment, reads fresh positions, does the ⌘-drag you would, checks where macOS put it, and hides again. Clock and Control Center show a lock: macOS keeps them at the right.
- Click an icon to rename it, open its menu or move it from a menu; double-click opens its menu. AOM's own icons (its menu, weather) arrange like any other.
- Pictures come from Screen Recording (without it, symbols and app icons stand in) and are kept on disk, so the Bar has real icons from the start. Hidden items are shown for a moment only when a picture is missing or 30 minutes old.

### The Bar (Bartender Bar) and hiding (Hidden Bar)
- **The Bar**: hidden icons in a strip under the menu bar, right-aligned below ❮, pictures only — hover names one, a click opens its menu (a hidden item comes back into the menu bar for that click and hides again on the timer, which waits while its menu is open). ← → ↩, 1–9 and esc work.
- **Show hidden icons in the menu bar or in the Bar**, **Reveal on hover** over ❮, and the top-centre hover now opens the Bar. All in the page and in ❮'s right-click menu.
- The page is one card per job — Layout, Hidden icons, Bar, Weather, AOM menu, Icon spacing — with one line of help where a control needs it.

### Weather
- The card shows the city and condition, the temperature large with today's high, low and feels-like, **humidity, wind, UV, rain chance, sunrise and sunset**, **the next eight hours** with icons and rain chance, and **the week** with range bars on one scale (today's dot is now) — coloured symbols, tight spacing, from the same single request. Settings shows the same card live next to its controls.

### Window
- **No more ghost words**: 7.8's lighter "sidebar" blur let the text of windows behind show through the Menu Bar page. Every Window glass level now uses the heavy blur that passes the desktop's colour but not its detail; Balanced and Clear still let more colour through than 7.7.

## [7.8.0] - 2026-11-22

Codex's spec for the menu bar and the window (기능명세서, 2026-11-22) is implemented where it found what people see wrong, and the ⌥Space launcher gets themes. Details and what is still open: `docs/design-7.8.md`.

### Launcher themes
- **13 themes** — Follow System, Light, Dark, Midnight, Graphite, Ocean, Forest, Plum, Ember, Paper, Mint, Rose and Sky — set the launcher's ink, background tint, selection and highlight colour. Type "theme" in the launcher: ↑↓ tries each theme on the panel itself, ↩ keeps it, esc goes back to the one you had.
- **More of the desktop shows through**: a frosted blur of what's behind the panel under the theme's tint at 68 % (7.7 laid an 86 % pale base over the glass, so it read as a flat sheet). **Opacity** (30–100 %) and **Material** (Frosted blur or Liquid Glass) are in the same screen and in Settings › General › Launcher. Reduce Transparency and Increase Contrast get the theme's colour, opaque.

### Menu bar items (MB-01, MB-02)
- macOS 27 keeps Battery, Sound, Control Center and the clock one level inside nameless containers; AOM listed the containers, so Settings showed four identical "MenuBarAgent" rows. It now walks into them: each item has its own name and symbol, and **Open** shows its own menu (AXShowMenu, else one click).
- **Name, symbol and group of your own** for any item with a lasting identity (pencil on its row, or right-click › Rename…). They show in the Shelf, the Strip, the launcher's Menu Bar Items and AOM's menu; a volume or battery value changing keeps the name. An item that isn't there now, or that two items match, is never pressed in its place.

### AOM's menu, your way (ME-01…03)
- **Edit Menu…** (in the icon's menu, the panel's pencil, or Menu Bar › AOM menu) arranges the **right-click menu** — commands, separators, groups, renamed items, named menu bar items, Scenes — and the **click panel's** quick commands, 1–4 a row with the rest under More. The first draft starts from Workspace's quick actions; nothing runs while editing; Apply saves it all at once, Cancel and Restore Default put things back, and two editors can't overwrite each other.
- All Commands (the full menu), Edit Menu… and Quit always follow your items, and a running recording's Stop comes first.
- In the launcher: **Edit AOM Menu** and **Show All Hidden Menu Bar Icons** (both Hider sections, from any screen).

### Menu Bar Hider (HB-01)
- Shown items no longer hide while you're using the menu bar: the pointer on it, any app's menu open or a mouse button held (a ⌘-drag) starts the countdown again from the full time.

### Window (WIN-01, UI-01)
- **Translucent window** now lets the desktop's colour through: Codex measured 2/255 of change on a card with a blue and an orange window behind. The default ("Balanced") uses a lighter blur, a 32 % page tint and 60 % cards; **Window glass** in Settings › General picks Subtle (7.7's look), Balanced or Clear, and switching either applies to the open window at once. Settings says when Reduce Transparency or Increase Contrast is keeping it solid.
- **Rounded corners**: a card of rows clips its rows to its own curve, so a first or last row's hover or selection no longer squares the corners (Workspace's recent activity and the others); the annotation layers, the Menu Bar Strip and the Shelf use one continuous shape for fill, clip and rim. Folder Rules no longer lays its page tint twice.

## 7.7.0 — Menu Bar control center (2026-11-22)

- A dedicated **Menu Bar** page now appears in the main window's left sidebar, without changing existing ⌘1–⌘9 page shortcuts. The launcher and feature-directory search also find it by Menu Bar, weather, Ice, Bartender or 메뉴바.
- The page consolidates weather enablement, city, reading and units; the searchable and pinnable menu bar Shelf, a one-row Icon Strip and its optional hover; menu bar Hider and its always-hidden divider, reveal actions and auto-rehide; current-host icon spacing; live Accessibility guidance, inventory and per-item favorite/open actions. Existing module preferences and pins are retained.
- The status-bar weather icon and digits stay sharp and readable when data is absent or stale; no fake disabled alpha. The weather menu now opens a native SwiftUI condition card with last-update time, large temperature, feels-like, today's high/low, rain chance and six-hour temperatures, while preserving city switch, data source credit, refresh and controls below it. Unit changes never briefly display a cached value with the wrong unit.
- Hider rehide changes update an open section immediately. Spacing writes stay transactional and report system UI restart results; no unadvertised modification of another application's status items.
- Background AX scanning is still on-demand/once per page activation. Hover requires explicit opt-in. No new global event tap or continuous weather polling; Open-Meteo retains its five-minute timer / 30-minute cache policy.

Design / compatibility: `docs/design-7.7-menubar.md`. Oracle Bartender 7.1 and Ice 0.11.12 static-analysis evidence was consulted, with the proprietary behavior and private API boundaries distinguished from supported macOS functionality.

## [7.6.0] - 2026-11-22

Codex's audit of 7.5 is fixed where it found data, privacy or wrong-target risks, and four of its menu bar ideas are added: weather in the menu bar, a strip of every menu bar icon, an always-hidden section, and a way to mark an audio glitch so the next crackle can be explained. A Gemini review of the whole change was checked against the code: its confirmed points are fixed and three claims were disproved. Details: `docs/design-7.6.md`.

### Safer file tools
- **Duplicates** move set by set, each copy checked again just before it goes together with the copy that stays; a batch that hits a refused move or a changed set is never reported as done.
- **Compare Folders** copies a missing folder only if it's unchanged since the comparison, file by file so Stop works inside a big folder (nothing half-copied is left), shows items whose details couldn't be read as "Couldn't Compare", and keeps your folders' spelling in the rows.
- **Extract from ZIP** checks the picked total against the free space before writing, refuses sizes too large to add up, re-checks the destination folder right before each file lands, and keeps Quick Look previews apart so a late one never replaces the one you asked for.
- **Storage map** stays light in folders with tens of thousands of files and tells you how many items had no readable size.
- **Compare PDFs**: when linked pages don't line up, the badge says "No matching page" instead of comparing the wrong pages.

### Menu bar and privacy
- **Menu Bar Shelf** pins survive an icon whose title changes (a temperature, a timer), two items with the same name stay two rows, and an item is pressed only when it's still the one you picked. A scan that ran out of time says so.
- **Menu Bar Hider** shows the right chevron and VoiceOver text after a restart, and **menu bar spacing** changes both settings together or puts both back.
- **Safari tabs** with the same address and title are never chosen by guess.
- **Meeting Alerts** clear the countdown and an open alert when Calendar access is withdrawn; **Memory Watch** reads the app list only when an alert can post.
- **AI tool setup**: the connection token isn't shown as selectable text; Copy with Token marks it private (clipboard histories, AOM's too, skip it) and clears it after 90 seconds unless you copied something else.
- **aom:// links** ask before running an automation: Run Once, Always Allow or Don't Run. "Forget Link Permissions" in the launcher resets the answers.

### New
- **Menu Bar Weather** (Settings › General › Modules): the temperature of a city you choose, with feels-like, today's low and high, rain chance and the time of the reading a click away. Celsius or Fahrenheit, temperature, feels-like or icon only. The menu also shows the next six hours ("Next 6 h: 3° → -1° · rain up to 40%") and switches between your last three cities. No location or other permission; data by Open-Meteo.
- **Menu Bar Strip**: every menu bar icon AOM can reach in one row under the menu bar of the display you're on — the ones hidden behind the notch or by the Hider first. ← → and ↩ open one, 1–9 open the first nine, esc or a click elsewhere closes. In the launcher, the menu's More, and as an action you can give a shortcut.
- **Always-Hidden Section**: right-click the Hider's chevron to add a second, fainter divider. Items left of it stay hidden when the chevron shows the others; ⌥-click shows everything. Turning it on shows both dividers until you click the chevron, so the new one can be dragged into place; "Keep Open Until I Click" holds the items open while you sort them.
- **I Just Heard a Glitch** (the menu while App Audio runs, the launcher, an action): marks the moment and saves what AOM saw ten seconds before and after — output gaps with their measured cause (a late callback, the app's audio coming short, or the output clock jumping), overloads, the routes playing and the system load — to Diagnostics/audio-marks, read again ten seconds later so the file shows what changed. "Reveal Last Glitch Mark" opens the newest. Playback isn't touched.

### Removed
- Three unused functions the audit found (an old force-quit path, an activation-group overload, the manual trigger reordering chain).

## [7.5.0] - 2026-11-22

Codex's audit of 7.4 found six defects, each reproduced on synthetic data; all six are fixed with a regression test. Five of the features it proposed are added: snippet choices, picking files out of a ZIP, a storage map, Compare PDFs and Compare Folders. A Gemini review of the whole change was checked against the code: its confirmed points are fixed, three claims were disproved. Details: `docs/design-7.5.md`.

### Fixed
- **Duplicates never move a file that changed after the scan.** Each copy's identity, size, date and SHA-256 are checked again right before Move to Trash, together with a copy that stays. A set where anything was replaced, edited, removed or can't be read is held back with the reason and a Scan Again button; the other sets still go. A set with every copy checked keeps its oldest copy.
- **Airplane Mode retries only what was on.** If Wi-Fi or Bluetooth doesn't come back, AOM keeps that radio on its list, says "Wi-Fi Still Off" with the reason, and turning Airplane Mode off again retries just that radio. Each radio is read back before it counts.
- **Browser Tabs keeps every readable window.** One window that refused its addresses no longer hides the tabs of the windows after it; the screen says how many windows couldn't be read.
- **Show Tab shows the tab you picked** even after tabs were opened, moved or reordered: Chrome, Arc, Edge, Brave and Vivaldi tabs are found by their id, Safari tabs by an address that picks out one tab. A closed tab, or two tabs with the same address, is reported instead of showing another tab.
- **Meeting Alerts don't skip the next meeting** after you dismissed one, show back-to-back meetings one at a time, and close an alert whose event ended or was cancelled. Alerts read their own time range around now, so a meeting at 00:02 counts down at 23:50, and they no longer replace the week that My Schedule and the launcher search show.

### Snippets: choices and optional paragraphs
- `{choice:Delivery|*Courier|Visit}` asks to pick one (the `*` option is the default) and `{optional:Signature}` … `{/optional}` asks whether to put a paragraph in (`{optional:P.S.|off}` starts left out). Both are in the snippet editor's Insert menu.
- The launcher lists the options and Include / Leave Out as rows, default first; typing narrows them. A field with the same name is asked once, and fields inside a paragraph you leave out aren't asked. A section tag on its own line takes the line with it, so leaving out a signature leaves no empty line.

### Files
- **Extract from ZIP** (Files › Tools, the Drop Shelf, the launcher): search a ZIP by name or folder, pick files and extract only those, with or without the archive's folders. Two files with the same name in different folders stay apart; Korean names from Windows archives read correctly. Nothing already in the folder is replaced (a taken name gets a number), each file's checksum is checked, and entries that are password-protected, links, or would land outside the folder are listed with the reason and never written. The eye button shows one file in Quick Look before you extract it.
- **Compare PDFs**: two PDFs side by side, each scrolled on its own or with Link Pages (⌘L) keeping the same page number; the shorter one says when it has no such page. Swap Sides (⇧⌘S) keeps each document's page. If the revision has an extra cover page, turn Link Pages on while the matching pages are showing and it keeps that distance ("Right is +1 page"). A badge says whether the two pages shown hold the same text. A password-protected side asks for its password in place. Neither file is changed.
- **Compare Folders**: what a work folder and its copy on an external drive each lack — only on the left, only on the right, contents differ, same — with files of the same size compared byte by byte. Copy Missing copies only what the other side lacks, in the direction you pick, never replacing anything; a copy that fails leaves no partial file, and copied rows aren't offered again. Double-click a row (or use its menu) to compare two differing PDFs or show both files in Finder.
- **Storage map**: Free Up Space › Folder Sizes measures the folder once, then shows a list and a map of the same items; click a folder to go in, the path bar or ⌘↑ to come back, Show in Finder. Hard links count once, folders that couldn't be read are marked, and other disks aren't entered.

## [7.4.0] - 2026-11-22

Features picked from a comparison with Raycast 2.13, Remote for Mac, Ice, Stats, In Your Face and the ~25 apps DeepSeek inventoried on Oracle (items 2, 6 and 8 of that report).

### Ask AI reads the screen
- **@window** attaches the text of the window the launcher opened over; **@screen** the text of the display under the pointer, with AOM's own windows left out. The text is read on this Mac with OCR, and only the text goes to the model. Text that looks like a password or key is held back, as with @clip. Both need Screen Recording.
- The question shows "Reading Front window text…" while the text is read. The answer's receipt names each attachment ("Attached: Clipboard, Safari window"). Records turned off in Settings › AI still send what you attached by name.
- The Records screen lists @clip, @screen and @window under "Attach Once".

### System commands
- New actions, also in the launcher: **Dismiss All Notifications** (presses Close on each one through Accessibility), **Turn Bluetooth On / Off**, **Turn Airplane Mode On / Off** (Wi-Fi and Bluetooth off; Off turns back on only the ones that were on), and **Move Window to Desktop 1–9**. Toggle Wi-Fi joins the launcher too.
- **Desktop 1–9** rows in System Commands: ↩ goes there, ⌘↩ moves the front window there, and Rename… gives the desktop an AOM name you can search ("Desktop 2 · Mail").

### New modules (off until turned on in Settings › General › Modules)
- **Menu Bar Hider** (Ice, Hidden Bar): a chevron and a divider. Items you ⌘-drag left of the divider hide, the chevron shows them, and they hide again after 15 s. AOM never moves other apps' items. The first time it leaves the menu bar as it was and says where to drag; it collapses only while the divider sits left of the chevron.
- **Memory Watch** (Stats): every 30 s, posts a notification when memory pressure reaches Warning or swap passes 8 GB, naming the three apps or tools using the most memory (helper processes counted with their app, command-line tools such as node or ollama by name). The same alert repeats at most every 30 minutes.
- **Meeting Alerts** (In Your Face, Meeter): the next meeting counts down in the menu bar from 30 minutes before. A minute before it starts, an alert covers every display with Join (↩, when the event has a meeting link), Remind in 1 Minute and Dismiss (esc). It reads the calendar through My Schedule's Calendar access.

- Searching the launcher offers Turn On for these three while they are off.

### Launcher
- **Browser Tabs**: the open tabs of Safari, Chrome, Arc, Edge, Brave and Vivaldi, read with one JavaScript-for-Automation call per running browser. ↩ brings the tab forward and ⌘↩ copies its address. A browser that refused Automation gets a row that opens the setting.

### HUD
- **HUD at the Notch** (Settings › General): on a display with a notch, the HUD grows out of the notch as a black shape instead of a card in the middle of the screen.

## [7.3.2] - 2026-11-21

Code clean-up with the anti-defensive-writing rules (say what is true and what to do; keep the limits a user needs) and agy's review of 7.3.1, whose ten new candidates were checked against the code.

### Clearer messages
- An app that didn't quit for Uninstall, Relaunch or Kill Apps now says what to do: answer its save dialog, then try again (it said the app was "probably asking about unsaved work").
- The monitor-input menu says that this Mac's picture returns when you switch back, and why a monitor may show no checkmark.
- BTT import names the files it takes instead of listing what it doesn't.
- Code comments that only hedged ("deliberately paranoid", "best effort", "slow sanity check", what the Studio renderer "does not attempt") now state what the code does; comments that explain why a guard exists are unchanged.

### Removed (no callers)
- About 140 lines: the last pieces of the pre-7.0 menu bar panel (`header`, `urgent`, `urgentRow`), a 32-line battery-mode setter replaced in 7.0, unused helpers (`squircle`, a ping host check, a scene audio helper) and unused view state.

### Faster
- The Ask AI mention pattern, the Unicode-escape pattern for AI record results and the AutoEQ import patterns are compiled once instead of on every call (AutoEQ compiled up to four per line).
- The clipboard's excluded-app check no longer builds a set for every entry it filters.

### Fixed
- `ping(host:)` refuses a host that starts with "-" or holds characters other than letters, digits, dots, hyphens and colons, so it can't be read as an option.

## [7.3.1] - 2026-11-21

A code-hygiene and audio audit of 7.3 (teamwork_worker_m1, 71 items), taken selectively after a second opinion: every item was checked in the code first; the ones that would make audio worse or only reword old notes were left.

### Audio
- **A HomePod stall no longer stops app audio for good.** A Direct AirPlay session (the default) whose output stalled went to the path that set `retryAfter = .infinity`, so the app stayed on native playback until a manual Reconnect. It now gets the same bounded recovery as the queued path: three tries (0.75, 3 and 10 s, reset after five minutes), for an output stall only, so a capture that keeps failing can't loop.
- **Clock jitter no longer dips the sound.** The direct path counted a slip of a single frame as an IO gap and restarted its fade-in. A gap is now at least half a cycle missing; the fade-in after a real gap (silence back to signal) is unchanged — the audit's proposal to ramp down from the last gain instead was not taken, since the output is already silent across a real gap.
- The "Stable AirPlay dynamics" switch only acts on the queued AirPlay path, which the direct path never reads; it and its "Magic Boost bypassed" line now show only when the queued path is in use.
- Swallowed errors are logged with their codes: an output engine that won't start, a Direct AirPlay setup failure (also shown with its code), an audio effect whose saved settings weren't restored.
- Check HomePod Audio states the measurement ("6.2 GB of memory is swapped…", "Thermal state is serious…") instead of naming apps or guessing ("charging in the sun").

### Fixed
- **BTT import:** the compiler marked the loop that builds imported triggers "will never be executed" (it took a counter changed inside a nested function for always zero), which an optimised build may drop. The count now comes from the results; a test imports a trigger.
- Clearer messages: a fixed-volume output and an input without mute say so; tab gestures in an app without tab support list the apps where they work; a Studio export that can't be MP4 names the other quality to choose.

### Removed (no callers, checked including selectors, Info.plist and the scripting dictionary)
- 31 unbound `@objc` capture selectors in AppDelegate, the 7.0-replaced menu bar tiles, launcher bar and footer, the old AI transcript view and SSE streamer, the unused EQ curve canvas and row state, the retired Time Machine helpers, `hideMainWindow`, `promptText`, `leftoverMatches`, `popToRoot`, `dismissProblem`, `aomRoundGlass`, `OutputBox`, `statusPopover` — about 450 lines.
- Compiler warnings: a dead `default`, four unused `[weak self]` guards, eight discarded results, unused ScreenCaptureKit and Vision imports.

### Not taken from the audit
- The legacy queued AirPlay bridge and `AudioOutputRestore`'s timers stay: they are the fallback (`AOMAudioAirPlayDirect = false`) and an opt-in path, and are tested.
- Rewording of code comments that explain why a guard exists (W01–W12), the tab support list (W16) and old release notes (W19–W36).
- `previewPanelWindow` stays: it is written only, but it keeps the UI-preview window alive.

## [7.3.0] - 2026-11-21

The Codex review of 7.2.3 (`AOM-7.2.3-통합검수와-개선보고서`, five bundles P0–P2) and the DeepSeek design v2 it reviewed (`AOM-7.2.2-통합설계-v2`, Oracle report 06, with the Ghidra/REA evidence on Input Source Pro, Yoink, Bunch and Espanso). Each Codex finding was checked against the 7.2.3 code first; where the two reports disagree, the Codex correction is followed. What was taken, changed and left: `docs/design-7.3.md`.

### Files — nothing is replaced or lost
- **Batch Rename Undo puts back only the files it renamed.** Undo checked paths only, so after a renamed file was put away and a new file took its name, Undo renamed the new file (reproduced). Each rename now records the file's volume and inode; Undo leaves a different file alone, refuses a name that is taken again, and lists what it couldn't put back with Show in Finder. An edit in place still goes back. Renames use `RENAME_EXCL`, so a name taken between the preview and the move fails instead of replacing that file.
- **Image conversion never overwrites.** PNG, JPEG and HEIC were written straight to "Photo-png.png" over an existing file (reproduced). Every format is written to a temporary file and renamed to the first free name ("Photo-png 2.png"), so two conversions at once keep both.
- **An unreadable Drop Shelf or AI chat list is kept.** `shelf.json` and `chats.json` that couldn't be decoded started empty and were saved over. Like Focus since 7.2.3, they are set aside as `*.unreadable-<date>.json`, one that can't be read blocks saving, and the shelf and AI Chat show a notice.
- **Recent file activity.** The Files page lists this session's shelf moves and copies, received files, renames and conversions, with each failure and why, and Undo while it still applies.

### Ask AI — a question reads only what it names
- **No records unless a question names them.** 7.2 gave every API model all four record tools by default, and a search without sources read every source, the SSH config included. Now `@wiki`, `@memories`, `@docs` (`@mac` is all three), `@claude`, `@codex`, `@chats`, `@shell`, `@ssh` (config and known_hosts only, never keys), `@files` (a folder you choose, or `@~/path`) and `@clip` (the clipboard text, attached once) decide what one question may read; ⌘⇧M opens Records for the Next Question and reuses the last choice. The scope is fixed when the question is sent and is the same for the prompt, the tool schemas (each tool once, its source list cut to what was allowed) and every tool round; the executor checks each call again and never widens an empty or disjoint list to everything.
- **Where it goes, said before and after.** The Local Proxy counts as leaving the Mac (its Haiku route goes to DeepSeek); Ollama counts as on-device only on a loopback address with a local model. Under each answer a line says where the question went, what it was allowed, what was read, the clipboard and how many earlier turns went with it.
- **Switching provider holds the conversation back.** Earlier turns go to a newly chosen provider only after Include Earlier Turns.
- Settings › AI: "Only what a question mentions" or "Never"; the 7.2 switch turned off stays off. On-device models may read @mac without a mention if you turn that on.
- The record search stops at its time limit while listing too; Spotlight results are read as they come and the newest 40 kept (a recent file after the first 5,000 was missed); a stopped search says so. The log keeps tool names only, no queries or paths.

### Launcher
- **Folders are read whole, off the main thread.** A folder of 2,400 files lost 400 (the first 2,000 were kept, then sorted). Every item is listed and sorted in the background, a late answer for a folder you left is dropped, 400 rows draw at a time with Show More, typing searches all of them, and a missing folder, a refused one and a silent network volume each say so.
- **Snippet placeholders.** A snippet saved with placeholders can use `{clipboard}`, `{date}`, `{date:yyyy.MM.dd}`, `{time}`, `{cursor}` and `{arg:name}` (`{{`/`}}` for braces); snippets saved before stay literal. Short text is typed; a short line after `{cursor}` is typed and the caret walked back; longer text is pasted and the clipboard put back unless something else was copied meanwhile (a clipboard that can't be restored whole is never pasted over). Fields are asked in the launcher; from a typed abbreviation, Esc leaves your text as typed. The editor previews the result and points at a mistake.
- **Find a Shortcut** shows everything that uses a key combination — the launcher, launcher hotkeys, AOM shortcuts, automations with the apps they're limited to, and macOS Mission Control and Spaces keys — with the way to change each.
- **Folder favorites:** save a folder and its filter, open it from the search; a moved folder says so and can be chosen again.
- **Scenes** run from the search ("Scene: Coding").
- Script Commands run in their own folder (B14); a command cancelled before it starts never runs (B19); the week's schedule says how many events weren't listed (B17); a failed Contacts read says so (B18); expired recent searches are pruned (B15); Wi-Fi and DNS are read off the main thread; a script's trust hash is kept until the file changes.

### New
- **Input source badge.** A small 한 or A beside the text cursor — or the pointer where an app gives no caret — for a moment when the input source changes, by a rule or your own 한/영 key. No Screen Recording; never in password fields, on the lock screen or for the launcher's own switch. Settings › General. The automation trigger and the badge share one input source observer, and the per-app rule no longer re-applies over a key you pressed.
- **Scenes** (Window Tiling › Scenes): open apps and wait for their windows → arrange them with a saved layout → sound output (found by UID, then kind and name), appearance, Keep Awake → a Focus session → quit apps (politely, last). Preview shows what is already so and what can't run now; each step reports done, already, skipped or failed; Cancel stops before the next step; Run Failed Steps runs only those.
- **Module switches** (Settings › General › Modules): Files, Folder Rules, Text Actions, Focus, Mic Mute, Input Sources, Screen Ruler and Click Hints turn off without a restart — their observers, monitors, timers and panels stop, and every way in says the module is off. The launcher is always on. Focus can't be turned off during a session; turning Mic Mute off never changes the microphone.

### Drop Shelf
- A mixed drop (Finder files and an image from Safari) keeps every file; promised files are counted in ("Receiving 2 of 5…") and all of them selected at the end. All selected files drag out, not the first 64. One mouse monitor serves every row instead of one per row; moves update and save the shelf once. New option: hide after dragging files out.

### Before release: review fixes
A code review of the 7.3 branch and Codex's unfinished 7.3 probes (it stopped at its usage limit; its probe sources in `~/Documents/Codex/2026-11-21/7/work` were checked one by one):
- Ask AI keeps the scope in view during a conversation: a bar shows what the next question reads, whether it leaves the Mac, Choose Records… and Include Earlier Turns; both are in ⌘K too. ⌘⇧M opens Records (there it adds the last question's records).
- A saved chat of another provider opened to continue it sends its own turns (the model change held them back); New Chat clears records chosen for the old chat; a deleted chat isn't saved back by New Chat.
- A mention at the start of a line counts, and a question's line breaks, indentation and punctuation stay as written.
- Image conversion on exFAT drives and SMB shares (no `RENAME_EXCL`) falls back to a move that never replaces.
- Find a Shortcut opens Settings › Shortcuts and changes a launcher hotkey without piling "Launcher: " onto its title.
- Snippets are rendered and checked (size, Accessibility, lock screen) before the abbreviation is erased; if typing still fails, the abbreviation is typed back. A `{clipboard}` left empty because it looked like a password says so. Backspaces and ← presses no longer block the main thread; the caret walks back at most 200 characters (a 601-character tail stopped at 400). Keywords that differ only in case are one keyword.
- Modules: the launcher drops the tools of a module that is off, marks its page Off and offers "Turn On …"; Install Disk Image… and the Audio page's Mute button ask the switch too.
- Drop Shelf: a received file moved to one of your folders is never trashed by Remove; dragging the whole stack honours "hide after dragging out"; the drag monitor is safe if a row is freed off the main thread.
- Batch Rename refuses a file replaced after the preview, and with text to find fills tokens only in the replacement ("report-{n}.txt" stays). An exact name is first among a big folder's matches; the folder favorite that made room is named.
- Scenes reopen a running app that has no window and wait for it; the sound step reads the outputs afresh; the editor reads them once.

### Efficiency and release
- Batch Rename's preview makes no date formatter unless `{date}` is used (92 → 29 ms for 1,000 names in the Codex measurement); typed-string matching prepares its abbreviations once per change instead of on every key; Focus logs are encoded off the main thread; Large Files keeps only the top results while scanning; command output without newlines is capped.
- The annotation extensions are signed once, after their version is set; a tests-only main push runs the test workflow (B21); the local proxy counts as up only when it answers like claude-code-proxy (B23).

## [7.2.3] - 2026-11-21

The P1/P2 bugs from the integrated audit of 7.2.1 that 7.2.2 left out (B01, B06, B08, B09, B10), each reproduced against the 7.2.2 code first. Notes: `docs/design-7.2-launcher.md` § 7.2.3.

### Files
- **Shelf Undo moves only the file it moved (B01).** Undo kept just the two paths, so after you put the moved file away and another file took its name, Undo moved that other file back. Move To and the Trash now remember the file's volume and inode, and Undo leaves a different file alone and says so. A file edited in place still comes back. The Files page's Trash Undo gets the same check.
- **A Shelf action that partly fails keeps its Undo (B10).** When one file of several couldn't move, the message named it and the Undo for the ones that did move was gone. The message now says "Moved 2 of 3 items to Desktop. Couldn't move “c” because …" and Undo takes the two back. When Undo can't, it says why and where the file still is, and the shelf keeps pointing at it. Undo of Remove puts each received file back from the Trash on its own: one whose old place was taken stays in the Trash and its shelf item shows it there, instead of showing whatever took its name.
- **Convert Video no longer reports a failed export as done (B06).** `AVAssetExportSession.export()` never throws, so an export that wrote nothing (an unwritable folder, an existing file) showed "Video converted". It now uses `export(to:as:)`, which throws on failure and cancel, writes to a temporary file, checks it has a video track, and only then takes the destination's place. A file the save panel agreed to replace is replaced; before, the export failed on it and the old file stayed.

### Records
- **An unreadable focus history is kept (B08).** A `sessions.json` that couldn't be decoded loaded as an empty log and was replaced by the next session. As with Folder Rules' `rules.json`, it is now moved aside as `sessions.unreadable-<date>.json` before anything is saved, and a file that can't be read at all (permissions) is never saved over. The Focus page shows a notice with Show in Finder. Focus's app lists and activity log get the same handling.
- **A deleted AI chat stays deleted (B09).** Every save and delete wrote the whole chat list from the concurrent global queue, so a big save asked for first could finish last and bring back a chat you had just deleted. `chats.json` now has one serial writer; a write already superseded when its turn comes is skipped, so the newest list is always the last one written.

## [7.2.2] - 2026-11-21

Requests from the user after 7.2.1, plus the integrated audit of 7.2.1 (`AOM-7.2.1-통합감사보고서-2026-11-21.pdf`). What was taken and why: `docs/design-7.2-launcher.md` § 7.2.2.

### Ask AI
- **DeepSeek Harness is an Ask AI agent** next to Claude Code and Codex. It uses your own DeepSeek Harness app and sign-in, runs read-only in your home folder and continues the conversation. Each step it takes shows under the answer, and ⌘J opens the app. The app's runtime is copied out of its archive once per version (Node can't load it from inside), to `~/Library/Caches/AllOfMacOS/DeepSeekHarness`.
- **Answers no longer stall.** A records search read 360 MB of Claude logs as Swift strings line by line, so Ask AI could sit on "Thinking…" for minutes. Files are now scanned as bytes (271 MB in 0.3 s) within a 3 s budget, newest first. Korean stored as `\uXXXX` in Codex logs is found, and the closest lines come back when no line has every word. Each step shows what it is doing ("Searching records for “x”…"), a model gets six tool rounds, and a router that answers its port with something else no longer counts as healthy.

### Main window
- **Glass again:** the desktop shows through the main window by default (Settings › General › Translucent window turns it off; Reduce Transparency and Increase Contrast still win).
- **Statistics leaves the sidebar** unless you keep it (right-click › Keep in Sidebar); Large Type moved to the end of Send To.

### System Tools, smaller
- **Removed:** Force Quit and Quit All (Kill Apps does both), Ping, Ports and Renew DHCP, Time Machine and Local Snapshots, Lock Keyboard for cleaning, the Show Keystrokes tile (recordings and `aom://show-keystrokes` keep it) and Metal HUD. A starred removed tool drops from your list; Force Quit and Quit All become Kill Apps.
- **Grouped:** the five Finder display options, three Dock settings, three screenshot defaults, and the two repair commands (Rebuild Open With, Reindex Spotlight) are now one tile each, a menu with every option and its state. Search still finds each option by name.
- The page refreshes without starting helper processes when idle; seven unused views (489 lines) were deleted; the Test HUD menu item is debug-only.

### Files, Folder Rules and keys (audit N01–N03, B11, B24)
- **Batch Rename shows every new name first.** Presets: Replace Text, Add Numbers, Number Only, Date in Front, Spaces to Dashes; `{name}`, `{n}`, `{nn}`, `{nnn}`, `{date}`. A duplicate, an existing file or an empty name is marked, and nothing is renamed until all are fine. A failed move puts the earlier ones back, and Undo restores the old names. `{n}` with nothing to find used to be ignored.
- **Compress PDF compares two ways:** *Keep Text* (text and links stay; images are recompressed) and *Pages as Images* (smallest for scans, now at 150 dpi instead of 72). Each shows its size and saving, and the one you save goes next to the original as "Name (compressed).pdf", never over an existing file. Merge PDFs names the files it couldn't read instead of leaving them out silently.
- **Script passwords stay hidden:** a script argument declared as a password is typed into a secure field and never shown in the row (audit B11).
- **Key remapping gives back what it replaced:** turning the Hyper key off (or quitting) restores a mapping that was on the key before, such as Caps Lock → Escape, unless something changed it since (audit B24).
- **Folder Rules can run on picked items:** the rule preview has a checkbox per item that would run, Select All, and Run on N Selected. Each item is re-read first, and one replaced or changed since the preview is left alone and counted in the message.

## [7.2.1] - 2026-11-21

### Ask AI reads your Mac when you ask
- **Local tools for the native models.** Haiku → DeepSeek (the local router), the Claude API, DeepSeek, OpenAI and Ollama can now search your records — the LLM Wiki, Claude's memories, Claude Code and Codex conversation logs, AOM's AI chats, shell history and agent instruction files — read a text file in your home folder or /etc, list a folder and find files by name, then answer from what they found with the paths. Asked "다른 AI들 기록에 오라클 서버 접속하는 방법 찾아 줘", Haiku → DeepSeek read the wiki and `~/.ssh/config` and answered with the `ssh oracle` commands; before, it said it had no access. Everything is read-only; private keys, keychains and credential files are never opened, `.env` values and anything the clipboard secret scanner recognises are hidden, and Settings › AI › Your Mac's records turns it off. A model or server that takes no tools is asked again without them.
- **The local router starts itself.** claude-code-proxy (127.0.0.1:8082) only started when `claude` ran in Terminal, so after it stopped, Ask AI failed with "Couldn't reach 127.0.0.1. Is Ollama running?". AOM now starts it the way the wrapper does (its venv, no proxy variables, output to proxy.log) when it doesn't answer, already while the question is typed, and waits for its health check. The message names the right thing for each port (8082 the proxy, 11434 Ollama).

## [7.2.0] - 2026-11-21

The launcher does the work in place. Codex's 7.2 patch and DeepSeek's report 05 on Oracle, checked against the code: `docs/design-7.2-launcher.md`.

### Launcher screens
- **Homebrew in the launcher:** Homebrew Updates, Installed, Services and Search are screens of rows — ↩ upgrades, starts or installs, ⌘K holds Uninstall…, the homepage, formulae.brew.sh and Copy Install Command, ⇥ switches lists, and a detail pane shows the version and summary. Confirmations ask inside the panel; a running brew job shows its last line and Cancel.
- **Network Info, VPN and Tailscale, Paste Stack and Folder Rule previews** are launcher rows too (↩ copies an address, connects a VPN, pastes the next item, previews a rule as a dry run). Codex's version embedded the System Tools sheets, which the keyboard couldn't reach.
- **Search Files** (Spotlight, home folder) with a detail pane, and **folder browsing**: ↩ on a folder lists it in the launcher, folders first, with Enclosing Folder.
- **Emoji & Symbols:** `:fire` in the root search or the Emoji screen finds emoji by English and Korean name (macOS's own names plus everyday words such as 불, 하트, 체크); ↩ types it into the app in front.
- **Snippets:** the Typed String automations that type text, found by keyword or text; ↩ types one, New Snippet saves the clipboard or the typed text under a keyword that also expands as you type.
- **Script Commands:** scripts in `~/Library/Application Support/AllOfMacOS/Script Commands` with a title comment become commands; Raycast's `@raycast.*` metadata works as is. Each script asks once (again after an edit); full output stays in the launcher.
- **My Schedule and Contacts:** the next seven days with Join for meeting links, and people to copy, write, call or message. Access is asked only from the screen's Allow row; once given, the empty launcher shows the next two events and searches find people.

### Launcher keys and rows
- **Send To (⌥↩):** any row with text — a clip, an answer, a file path, an emoji, an address — goes to the front app, the clipboard, Large Type, an AI command, a web search, the Paste Stack or a new snippet.
- **Hotkeys for launcher rows:** ⌘K › Set Hotkey… gives a command, app, Settings page, quicklink, script or snippet a key that works from any app. A key the launcher, another row, a Capture shortcut or an automation already uses is refused with its owner. Settings › Shortcuts lists and removes them.
- **Recent searches** in the empty launcher (never passwords or tokens); choosing one puts the text back.
- **⌘1…⌘9** run the numbered row where nothing destructive is listed; hold ⌘ to see the numbers.
- **Clipboard filters:** All, Text, Links, Images, Files, Colors — click or ⇥.
- **Row size:** ⌘- and ⌘= (or Settings › Shortcuts) choose 36, 44 or 52 pt rows. The list fades at its edges.
- Ask AI from root search with ⇥ (an AppKit key monitor that leaves Korean input composing), ⌘P keeps the question while choosing a model, and Codex offers the models its CLI lists and passes the chosen one to `codex exec`.
- Configure Automation collects action templates in one searchable screen.

## [7.1.0] - 2026-11-21

Fixes from an outside audit of 6.11/7.0, checked line by line against the code, and from Codex's audio review (`~/Documents/Codex/2026-11-21/new-chat/outputs/AOM-오디오-검수보고서.pdf`). What was adopted, rejected and why: `docs/review-7.1-audit.md`.

### Fixed
- **Battery — Discharge stops for good at its target.** With no battery view open the app never ended the discharge, and the helper's policy re-cut the adapter as soon as the battery charged back to target + 1 % (70 ↔ 71 %). The policy now latches; a new discharge starts fresh.
- **Battery — Top Up and Discharge finish with the window closed.** While one runs, power-source changes (IOKit notification, plus a 60 s fallback) sample the battery; a Top Up interrupted by quitting resumes its watch at launch. A Top Up's limit is cleared only once macOS confirms it is back (a failed restore retries), and changing the fan mid-discharge keeps the discharge target (it fell back to 80 %).
- **Volume track (7.0):** a quick 100 → 400 → 100 % drag left 400 % saved — the mixer and the Audio page compared with a stale row. Both now set volume through one function that compares with what is stored.
- **HomePod, queued path:** a confirmed capture gap's fade-in waited for silence to end only if fewer than 32 silent frames followed; one silent frame after the gap's own zeros cancelled it and the next sound started as a step. The fade now waits for the first real sample.
- **HomePod, direct path:** the watchdog treated a running IOProc as capturing even when the tap delivered no buffer (the muted tap then kept the app silent). Capture and output are now separate facts, so a dead tap restores native playback after 5 s. Gap events record the real output sample time ("unknown" instead of a fake 0).
- **Audio after wake:** a second wake within 1.5 s no longer leaves the first wake's reconnect queued to fire early.
- **UGREEN thumb wheel:** a wheel set to natural direction no longer flips back to reversed after wake, Accessibility recovery or AOM coming to the front.
- **Hyper Key:** the Caps Lock tap is rebuilt after wake, Accessibility coming back or AOM becoming active (it had no recovery: a tap that failed or died left Caps Lock sending a bare F18).
- **Folder Rules:** a pass over one folder no longer forgets the files another folder is still waiting on (downloads restarted their settle wait on every Desktop event); a folder that failed to list, or a watched folder nested in a non-recursive one, keeps its records.
- **Clipboard privacy:** GitHub fine-grained tokens, AWS STS key ids, Stripe live/restricted keys and webhook secrets, Hugging Face, npm, PyPI and Slack app tokens are recognised as secrets.
- **Paste from the shelf:** activation is requested again at 150 and 400 ms when the first request is dropped (Space switch, Electron).

### Changed
- **Menu bar panel:** Apple's Liquid Glass is back (7.0 had made it frosted); text keeps the darker launcher ink.

### Diagnostics
- Each audio overload event now records the load average, the kernel's memory-pressure level, swap in use and the thermal state. On this Mac at the time of the audit: 9.96 of 11 GB swap, memory pressure "warn", load 13–14 and kernel_task at 88 % — the conditions under which audio threads miss their 2.67 ms deadline.

## [7.0.0] - 2026-11-20

"Craft & Fluidity": the 7.0 plan (Phases 1–4) with Codex's review of it (`~/Documents/Codex/2026-11-20/dlrj-x20/outputs/`), wired into the app. Design notes: `docs/design-7.0-craft.md`.

### Ask AI, native (the launcher)
- **Models answer directly and stream.** Apple Intelligence on this Mac (FoundationModels; private, no key — the default when no other model is set up), Anthropic (Claude Opus 5.5 / Sonnet 5.5 / Haiku 5.5 / Fable 5.2 over the Messages API, SSE, `anthropic-version: 2026-10-21`, effort per Settings, server-side fallback on a refusal), OpenAI, DeepSeek, Ollama, and a **Local Proxy** (your Anthropic-compatible router on `127.0.0.1:8082`; its haiku route answers without a key).
- **The CLI agents stay, faster.** Claude Code and Codex remain in the model menu on your own subscriptions. Claude Code now runs as one warm session (`claude -p --input-format stream-json`, plan mode, no MCP servers): only the first question waits for it to start; follow-ups start answering within ~0.1 s. ⌘J still continues an agent's conversation in Terminal. AOM never reads their sign-in.
- **Raycast's keys:** the model dropdown at the end of the field, ⌘P lists every model (searchable), ⇥ moves to the next ready one, ⌘R asks again, ⌘. stops, ⌘N new chat, ↩ on an empty line pastes the answer into the app you were in, ⌘J opens **AI Chat** — a window with your earlier chats in the sidebar.
- **Answers render as Markdown:** headings, lists, quotes, tables and code blocks with a Copy button, a caret while streaming, "Thinking…" before the first word, the stop reason when it ends early.
- **Settings › AI:** the default model, effort (Fast / Balanced / Thorough), your instructions, each provider's key (Keychain, shown masked), address and Fetch Models; **Import from Shell…** reads `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `DEEPSEEK_API_KEY` (and OpenAI's base URL and model) from your login shell once, on your click.

### The launcher, redesigned
- **Readable over anything:** a frosted surface (glass at the rim, a mostly opaque warm base under the text) and launcher ink that stays ≥ 4.5:1; the search prompt and keycaps no longer use the system's faint tertiary label.
- Raycast v2's **neutral selection** (a quiet grey fill; text keeps its colours), 56 pt search, 20 pt query, rounder rows; the entrance fades and settles instead of scaling.
- **Split preview (42 : 58):** Clipboard History shows the selected clip as its Paste card with its source, time and size; Window Management shows the layout on a miniature screen.
- **Calculator:** question and answer side by side in one card.
- **Footer:** where you are · the primary action ↩ · Actions ⌘K; the Actions panel is opaque and quieter.
- **One floating surface at a time** (`AOMOverlayCoordinator`): opening the launcher, the clipboard shelf, the menu bar panel, the window switcher or the drop shelf closes the others first — synchronously and without handing focus back, so a late fade can't steal the new surface's keyboard (`hideImmediatelyForHandoff`).

### Main window and panels
- **Warm opaque canvas** (#F7F6F3 / #18181A) with white cards; **Translucent window is off by default** (a Mac that turned it on keeps it). Mode buttons and quick actions no longer grow under the pointer; fills change in 80 ms.
- Audio and Automation draw a skeleton first and build on the next turn of the run loop.
- **Menu bar panel** (Control Center 26): live sessions on top, tinted tiles with a state line, labelled quick actions with More Actions for the rest, the launcher bar, the battery line.
- **Mixer:** one track per app from 0 to 400 % — volume to a 100 % detent, Volume Overdrive in amber beyond (arrow keys step 1 %), and a 12-segment peak meter.
- **Automations as recipes:** Steps | Recipe in an automation's Then section draws When → If → Then on one spine, If/Otherwise on coloured rails, the last run on every step.
- **Clipboard shelf:** the header picks black or white by WCAG contrast (white on red was 4.0 : 1) and gets Paste 7's top light.

### Tests
- `AOM70Tests` (stream decoders, request bodies, model refs, shell import, warm-session arguments, Markdown blocks, layout previews, recipe steps), Codex's `CraftBehaviorTests` (overlay handoff races, volume mapping, swatch ink) and `DesignTokenHygieneTests` (no raw animation, RGB or scaling in the craft views).

## [6.11.0] - 2026-11-20

### Changed
- **System Tools, sorted.** Retired from the page (the launcher, the Apple menu or the Battery card does them now): Lock Screen, Sleep, Sleep Displays, Battery Details, Metal HUD, Force Quit App… and Quit All Apps… — the last two become **Kill Apps…**, which opens the launcher's Kill Apps screen; starred or recent copies move over or drop. "Power & Session" is **Battery & Power**, headed by the battery card, with What's Keeping Awake moved in from Apps; Reset Window State moved to Fix It.
- **Automation editor (BTT, Keyboard Maestro):** Sequence options and Run only when fold away with a one-line summary ("Default", "Always", "Repeat 3× · after 200 ms", "2 conditions") and open by themselves when a step uses them. Trackpad and mouse rows show the gesture — swipe direction, pinch, rotation, corner, TipTap side, tap, force click — instead of one hand for all.
- **One search surface:** the sidebar's search button opens the launcher (it opened a second palette inside the window); the Workspace directory's field says it filters the tools below. Insights is called **Activity**.

### Added (from the Oracle REA analysis of Ice, Itsycal, Hammerspoon — `macutils-20261114`)
- **Menu Bar Items** in the launcher (`menu bar`, `메뉴바`, `ice`): every app's menu bar icon through Accessibility, right to left, including those the notch hides; ↩ opens its menu.
- **Menu Bar Spacing** (System Tools › Tweaks): Default, Compact or Tight icon spacing (`NSStatusItemSpacing`, `NSStatusItemSelectionPadding`), so more icons fit beside the notch; Control Center and the system UI relaunch, other apps follow when they restart.

## [6.10.0] - 2026-11-20

Battery care, rebuilt for what macOS 27 firmware still allows (`docs/design-6.7-launcher.md` §7).

### Why Bypass never worked
- On this Mac (macOS 27.3) the SMC keys the hardware helper wrote to pause charging — `CH0B`, `CH0C` and their macOS 26 successor `CHTE` — do not exist (key not found, 132). batt's maintainers report the same for macOS 27 firmware: Apple moved charge control behind a private entitlement that even root lacks. The helper refused every Bypass request ("unsupported or already owned"). Only `CHIE` (the adapter) still answers.

### Added (AlDente-style)
- **Charge limit 80 / 85 / 90 / 95 / 100 %** through macOS's own limit (it stays after AOM quits).
- **Hold Here** — bypass as macOS 27 allows it: the limit at the current level (5 % steps, 80 % at least), so charging stops and the Mac runs on the adapter.
- **Top Up to 100%** once; your limit comes back when the battery is full or the adapter is unplugged.
- **Discharge to 80/70/60/50/40 %**: the helper cuts the adapter (`CHIE`) so the Mac runs on its battery; the adapter comes back at the target, on sleep, or if AOM quits, and an adapter another utility has cut is never taken over.
- **Power flow** (adapter → Mac → battery, watts) and **health** (capacity vs design, cycles, temperature, adapter rating).
- A **Battery** screen in the launcher (`battery`, `aldente`, `bypass`, `충전 제한`, `방전`…): Hold Battery Here, Top Up (only when there is a limit to lift and the adapter is in), Charge Limit 80–100 % / Off, Discharge to 80 / 60 %; each shows the result macOS actually confirmed. A battery line in the **menu bar panel** with the same controls.
- **Restart Helper**: an AOM update left the 6.4 helper process running (since Nov 18); it is offered when the helper refuses a newer policy, and helpers from now on exit while idle when their binary was replaced, so launchd starts the new one.

### Removed
- The "Bypass" (SMC charge inhibit) and helper "80% limit" choices from the battery card: they cannot work on macOS 27 firmware. The code stays for Macs whose firmware still has the keys.

## [6.9.0] - 2026-11-20

### Added
- **Ask AI in the launcher, on your own agents** (Raycast's Quick AI). ⇥ in the root search sends what you typed to Claude Code or Codex — the CLIs already on this Mac (`~/.local/bin/claude` first, then Homebrew's; Codex from ChatGPT.app or the PATH), with your accounts and settings. The answer streams into the panel; type a follow-up and ↩ to continue (Claude Code resumes its session; Codex gets the earlier turns). ↩ on an empty line pastes the answer into the app you were in, ⌘↩ copies, ⌘J continues the conversation in Terminal, ⌘N starts a new chat, ⇥ switches agent. Also an Ask AI command (`ai`, `claude`, `codex`, `질문`) and an "Ask … “query”" row at the end of every search. After ten idle minutes a question starts a new chat.
- **Read-only in the panel.** Claude Code runs with `--permission-mode plan` and Codex with `--sandbox read-only`; editing files or running commands happens only after ⌘J, in an interactive Terminal session where the CLI asks you first. Errors such as Codex's usage limit are shown as they come.
- **AI Commands** on the front app's selection (Accessibility; never from a password field) or the clipboard: Summarize Selection, Fix Spelling and Grammar, Translate Selection to English / Korean, Explain Selection, Ask AI About the Clipboard.

## [6.8.0] - 2026-11-20

Windows stay where they are, AOM can capture itself, and the launcher fixes from Codex's independent 6.7 review (`~/Documents/Codex/2026-11-20/aom/work/v67/`). Battery, AI, System Tools and Automation follow as separate releases.

### Fixed
- **The main window no longer pops up.** A click on the menu bar icon used to activate AOM to show its popover, and activation brought the main window in front of the app you were in. The menu bar panel is now a non-activating panel (as Bartender, iStat Menus and Raycast do): it takes clicks and keys while your app stays active. Every overlay (clipboard, Quick Access, annotation, alerts) that has to activate AOM now puts a main window that was behind another app back under that app's window.
- **AOM can capture itself.** Captures hid AOM's main window on purpose, and window capture (hover, picker, frontmost, Capture Window) skipped every AOM window. AOM's normal windows — main, Settings, editors — can now be captured like any app's; its own overlays are still left out.
- Launcher (Codex review): one click on a Kill Apps row quit the app — inside a screen a click now selects and a second click or ↩ acts; Quit All Except the front app could include every app when the front app was unknown (it is now captured when the launcher opens, and the row is hidden without it); "Force quit X" was reported before the app had ended (now after it does, as a HUD at the root); moving only leftovers said the app was in the Trash; closing during a move lost the result (it now shows as a HUD and under Last uninstall); a partial failure can be retried for what stayed, and the list shrinks to it; a filter typed in the review hid Done; "Move 0 Items"; checkbox rows had no ticked value for VoiceOver; folders the scan couldn't read were not mentioned (one pass now reports them); protected rows looked runnable; "commands" matched every row of a screen; Clipboard History matched titles only (it now uses the main window's matcher: body text, `from:`, `type:`); a paste that never reached the app was silent; a late sound-device read could show the previous device; opening the launcher right after closing it could blank it; the menu bar's help named a key that was not registered.

### Added
- **The launcher types in English** (Raycast's auto-switch input source): with a Korean (or any non-Latin) input source the launcher switches to your ABC/U.S. layout while it is open, and switches back when you cancel. After a command runs (it may open another app) the input source stays English. `defaults write com.kyw.allofmacos AOMLauncherSwitchesToEnglish -bool false` turns it off.
- A rounder launcher, as Raycast's: 26 pt panel corners, 12 pt rows, 16 pt Actions panel.
- Menu bar panel: its own glass surface; Quick actions are the first three of your Workspace order (Customize Workspace), with labels.

## [6.7.0] - 2026-11-20

The launcher finishes what it starts. Follows the Codex launcher spec and UI/UX report of 2026-11-20 (`~/Documents/Codex/2026-11-20/aom/outputs/`), Raycast's System Commands, navigation and confirmAlert docs and macOS 26 Spotlight; the full report with sources and the defect ledger is `docs/design-6.7-launcher.md`.

### Added
- **Launcher screens (Raycast's navigation stack).** A command opens a screen in the same ⌥Space panel: the search field shows `‹ Screen`, esc goes back one screen with the search and the selected row the screen below had, and nothing brings AOM's window forward.
- **Kill Apps** (`killapps`, `kill`, `quit apps`, `강제 종료`, `앱 종료`): the running apps, heaviest first with their memory. ↩ quits the normal way and the list stays (Quitting… → Still running after 10 s); ⌘K holds Force Quit…, Hide/Unhide, Switch To and Show in Finder; Quit All Apps Except the front app… and Hide Others at the end. AOM, Finder and the system's hosts are listed as protected. The list follows app launches, quits and hides live.
- **Uninstall App** (`uninstall`, `unistall app`, `앱 삭제`, `앱 제거`): installed apps (not macOS's or AOM), then the review in the panel — quit first if open, bundle-ID leftovers ticked, name-only matches unticked, sizes, folders as groups — ⌘↩ moves the ticked items to the Trash after a confirmation, then the result with anything that stayed. Same checks, scan and final re-check as System Tools. An app row's Uninstall… now opens this review instead of switching to System Tools.
- **Sound Devices** (outputs, inputs, mute, 25–100 %), **Clipboard History** (every entry; ↩ pastes into the app you were in), **Window Management** (halves, quarters, thirds, pins), **Keep Awake** (15 minutes to 8 hours, until off, display on, the display rule) and **System Commands** (Lock, Sleep, Sleep Displays, Screen Saver, Restart…/Shut Down… via macOS's own dialog, Log Out…, Empty Trash…, Eject All Disks, Hidden Files, Appearance, Do Not Disturb, Show Desktop, Hide Others, Mission Control, Notification/Control Center, Mute, Mic). System commands are found from the root search too.
- **In-panel confirmation** for Force Quit, Quit All, Move to Trash, Log Out and Empty Trash: the question on top, Cancel selected, the action in red; a held ↩ does not repeat into it.
- **Workspace opens on Now**: a Running now card lists a recording, Keep Awake, a focus session, a muted mic, a paused clipboard or paused automations with the button that ends each; the tool directory moved to All Tools.
- Menu bar panel: "Open Launcher…" (it was a search-looking button), recording and Keep Awake rows with Stop/Turn Off.

### Fixed (Codex report L1–L5, A1–A5)
- L1 a quicklink waiting for its search closed the launcher; L2 running apps in a subfolder of /Applications were missing (subfolders are scanned now; helpers inside another app stay out); L3 apps opened from a search never came back under Suggestions; L4 the panel could exceed a small screen; L5 the launcher key was shown even when its registration had failed.
- A1 Folder Rules could approve a changed rule with the old preview's list; A2 a slow earlier test result could replace the newer file's; A3 a failed clipboard copy closed the launcher silently; A4 the launcher ignored Reduce Motion; A5 the menu bar panel kept stale state while open.

### Removed
- The power button next to Settings in the menu bar panel (Quit is in the … menu and ⌘Q). Keep Awake's 30-minute, 1-hour and display rows leave the root list (Keep Awake screen; still found by name).

## [6.6.0] - 2026-11-19

Follows the Raycast reports on Oracle (`/data/work/rea/aom-ux-20261117/report/03_raycast_클론_AOM_설계.md`, `04_raycast_uiux_복제_AOM64_통합.md`) that 6.5.0 had left out, a 14-item code review (each item checked against the source first), and the HomePod crackle measured on this Mac.

### Added
- **⌥Space launcher.** ⌘K is a floating glass panel of its own (720×490) in the upper middle of the screen with the pointer, opened from any app by a Carbon hot key (no Accessibility needed, the key never types into the front app), by ⌘K in AOM, the menu bar panel's new search bar or `aom://open-launcher`. AOM's main window is no longer involved. The panel does not activate AOM (Raycast, Alfred), so the app in front keeps its menus; a row that works on that app (tiling, its menus, links) runs after the panel has gone; rows that open AOM bring its window forward. Settings › Shortcuts › Launcher: ⌥Space, ⇧⌘Space, ⌥⌘Space or Off, and it says when another app holds the key. `defaults write com.kyw.allofmacos AOMLauncherActivatesApp -bool true` activates AOM too, should typing ever not reach the panel.
- **Palette, report 04 §5:** rows 44 pt (40), a 52 pt search line in 19 pt type, 60 pt calculator rows, the panel's entrance 0.98 → 1 over 0.22 s, the Actions panel growing from its key, ⌘, for Settings, a spinner while Spotlight answers, the launcher key shown in the empty search field.
- **Glass window.** The main window's pages let the desktop through (behind-window vibrancy, a faint accent light), cards are a see-through surface with a light top edge and a soft shadow, Workspace quick actions lift under the pointer. Settings › General › Translucent window; Reduce Transparency and Increase Contrast keep everything opaque.
- **Menu bar panel:** a search bar on top (opens the launcher, shows its key), a sixth tile (Mute Mic) closes the grid's gap, tiles that are on glow in their tool's hue.
- **Check HomePod Audio** (⌘K) and the mixer's HomePod line name what makes it crackle when AOM's stream is clean: swap in use or the Mac cooling down.

### Fixed (14-item review; verified items only)
- ⌘K redrew everything on every hover and arrow key: results are built once per query and change of a source; hover lives in the row.
- AOM's delegate had no AppState until the main window appeared, so after a hidden launch the menu bar panel's switches and the launcher had none.
- At launch the status item's window could be taken for the main window ("Open All of MacOS" did nothing); Settings was found by its English title.
- Key sequences with an optional stroke failed when an older unrelated key sat at the start of the history (the gap was measured across all of it).
- The shortcut recorder's event tap was disabled but never invalidated.
- Activation conditions read the power source and the window list on the event tap's thread every second; a stale snapshot now answers while a background read refreshes it.
- Annotation: an RRGGBBAA custom color fell back to the swatch; the cursor shape was drawn below its own box in every export (pixel test: rows 60–92 of a box ending at 60).
- Workspace's Window Switcher tile did not show its shortcut; the automation list counted today's runs on every render; presets decoded their triggers twice.
- With no trigger or shortcut, the keyboard tap that also carries Mission Control's W/M/H keys did not run.
- Folder Rules "Open with" an app that is gone still asked LaunchServices to open the file (the unit test's deleted temp file surfaced as a Finder alert).

### Not changed
- CI runner label `xcode-27`: the review called it wrong, but 6.5.0 was built and published on it.
- Two review claims did not hold: the macOS 14–15 glass fallback is not what this Mac shows (macOS 27 takes the Liquid Glass path); Window Switcher and the overlay's Esc do not depend on the keyboard tap.

### HomePod crackle (measured, not fixed by AOM)
- 21:51–22:20 on the installed 6.5.0: AOM's direct stream logged 1 IO gap and 1 overload in 28 minutes (render 30 µs mean). CoreAudio reported about 15 overloads on the AirPlay device in that half hour: Chrome's audio helper missing its 2.7 ms deadline (client timeouts, page faults on its IO thread) and 2 of AOM's (late wake-ups). At the time: 7.2 of 8 GB swap in use, kernel_task at 35 % (cooling), Chrome's GPU helper at 89 %. AOM keeps its own buffers wired; the cure is memory and heat, which the new Check HomePod Audio names.

### Validation
- 268 unit tests pass, 18 live System Tools checks skipped. New: `AOM65LauncherTests` (launcher routing, placement, shortcut choices, the results cache, the open-launcher link, sequence gaps, the stale activation cache, RRGGBBAA, the cursor inside its box — fails on the old code —, translucency rules, runs today, HomePod load causes).
- Previews: the launcher panel, Workspace and System Tools on screen with the glass canvas, the menu bar panel, the Audio page in dark mode.
- Not checked here: pressing ⌥Space (synthetic keys from this shell are dropped) and whether Raycast or ChatGPT already hold ⌥Space on this Mac (Settings shows it if registration fails).

## [6.5.0] - 2026-11-19

The 6.4.0 bug-fix and integration report (Codex, PR #10) merged first, then its merge order 1–3 (Keep Awake presets, app row actions, uninstall review entry), then a HomePod silence fix after reviewing an outside patch proposal against the audio engine.

### Fixed (6.4.0 integration report, PR #10)
- **Uninstall review**: a protected app (macOS's own, AOM) is refused before AOM asks it to quit; another running copy of the same app is never quit, the review says so; the reviewed app is checked again (bundle ID, running) right before anything moves to the Trash; leftovers and which are checked come from one scan.
- **Keep Awake**: switching duration acquires the new assertion before releasing the old one, so a refusal keeps the running session; failures reach the caller (automations, Focus, System Tools); the battery stop rule applies when you start it manually.
- **⌘K**: the footer buttons and the row menu run actions the same way as ↩ (and learn the pick); a dimmed menu item neither runs nor is learnt; installed apps match by initials and abbreviations again (ㅋㅋㅇㅌ → 카카오톡, gc → Google Chrome); two copies of an app in different folders are both listed; query learning keeps the newest 300 queries (it dropped them in dictionary order) and reads older records.
- **Clipboard search**: typing `from:"Google` keeps the opening quote and spaces; the closing quote makes it a chip.
- **Recent files**: Spotlight hits are read in batches of 64 until enough usable files are found, instead of cutting at 200 (20 for screenshots) before hidden and nested paths were filtered out; a closed palette stops the read.

### Added
- **App actions in ⌘K** (Raycast): Open, Show in Finder, Hide, Quit, Force Quit…, Uninstall…, always in that order, so ↩ opens and ⌘↩ shows in Finder whether or not the app runs; ⌘K or a right-click reaches the rest. Each action finds the running instances of that exact copy again when it runs; Force Quit names the app in a confirmation; AOM, Finder and the system hosts are never quit from here; apps that ship with macOS get no Uninstall. Running apps outside the app folders (an external volume) are listed too, marked Running.
- **Uninstall… from ⌘K** opens System Tools' own review (quit first, leftovers by folder, the final check), consumed once when the page shows. Nothing under ~/Library is scanned while you type.
- **Keep Awake presets in ⌘K**: Keep Awake for 30 Minutes, for 1 Hour, Keep Display On; found by 30분, 1시간, 화면 켜기. The toggle keeps its ID and shortcut; running, it says when a rule started the session (a manual Turn Off lasts until the next display or power change), and "Turn Off Keep Awake While a Display Is Connected" stops the rule itself.
- **Window layouts in ⌘K** while searching: top and bottom halves, the four quarters, thirds and two thirds, Center Window (the existing WindowManager layouts).
- **Reconnect App Audio** (⌘K, `aom://audio-reconnect`): the mixer's Reconnect for every app. **Restart Core Audio…** (⌘K only, confirmation and administrator prompt): `killall coreaudiod`, for a receiver that stays silent in every app; never a link.

### Fixed (HomePod silent while the app's controls work)
- A direct AirPlay session mutes the app with its tap for its whole life. After wake, or while a HomePod reconnects, AOM could attach to a receiver that was not alive and hold the app muted until the 5 s watchdog gave up. The control gather now reads each AirPlay device's alive flag and nominal rate on its own queue (never on main); a device that answers "not alive" or a zero rate is not attached to, and the app plays natively until it is back. A live session also listens to its receiver's availability and rebuilds at once instead of after 5 s.

### Reviewed, not adopted (outside "Patch 7" proposal)
- *Tear down every tap while the output is AirPlay*: that is the existing "HomePod effects" switch (`AOMAudioAirPlayProcessingEnabled`), which is on by the user's choice; the direct path has its own watchdog that restores native playback.
- *Suppress AudioOutputRestore during an AirPlay handshake*: its forced return to the speakers is opt-in, off here (`aom.audio.protectMediaPlayback = 0`) and suspended while HomePod processing is on, so it cannot fight a HomePod.
- *Soft re-route through the built-in speakers*: moving the system output, even for 500 ms, plays through the speakers and overrides the person's choice; not done automatically or from ⌘K.
- The crackle on the AirPlay direct path (6.2.1–6.3.3) is unchanged; nothing here claims it is gone.

### Not done
- The report's step 4 (680×520 / 44 pt rows against 600×480, 30+ timed opens on this Mac and an external display) and the optional clipboard / text-expansion entry points stay for a measured follow-up.

### Validation
- 256 unit tests pass, 18 live System Tools checks skipped (opt-in). New: `AOM65Tests` (app action order and protection, the searched copy only, running apps outside the folders, the six-action row, the one-shot uninstall request, Korean preset search, distinct window layouts, 30→60 min acquire-before-release, AirPlay readiness and its snapshot field, the reconnect link and the fixed restart command).
- ⌘K previews (debug binary, `--aom-ui-preview`): "잠자기" lists the presets, "홈팟" the two recoveries, "chrome" shows the six actions with Running.
- Not checked here: a real HomePod (none was the output today: `audio-health.json` since 04:25 shows no AirPlay output), quitting or uninstalling a real app from ⌘K, and the administrator prompt.

## [6.4.0] - 2026-11-19

DeepSeek's second binary round (SoundSource, Pearcleaner, LinearMouse, Shottr, Stats, Alfred, KeepingYouAwake, BetterTouchTool, Raycast, CleanShot X) and Codex's whole-app audit (`AOM-6.3.3-감사보고서.html`). Item-by-item decisions: docs/aom-6.4-plan.md.

### Added
- **⌘K learns from use** (Alfred knowledge, Raycast frecency): the row picked for a query comes first next time; equal matches order by use; an empty palette opens with Suggestions; "Forget This Suggestion" in the row menu.
- **Keep Awake rules** (KeepingYouAwake, Amphetamine): stay awake while an external display is connected; let the Mac sleep below 10/20/30/50 % battery; switching user ends Keep Awake.
- **Free Up Space › Removed Apps** (Pearcleaner): Library data of apps no longer installed, grouped by app, nothing preselected; launch agents count only when their program is gone.
- **Hide apps from the mixer** (SoundSource); search still finds them, Show All lists them under Hidden.
- **Menu bar items keep their position** (Stats): fixed autosave names.
- Scrolling capture explains what can break it (CleanShot X).

### Fixed (Codex audit)
- F04 Enable/Disable Trigger actions changed nothing. F05 MCP saves and Focus/microphone/clipboard links failed through the SwiftUI delegate. F01/F14 Folder Rules undo could lose the optimized file or move a different file. F02/F03 one damaged rule emptied all rules; an unreadable rules.json was overwritten with defaults. F06 stale Xcode project untracked (generate with XcodeGen). F07 MCP listed only enabled triggers. F08 aomctl sent spaces as "+". F09 duplicate floating-menu names. F10 bundle.sh built an incomplete app. F11 Cut Sequence rendered Studio layers. F12 closing during export. F13 capture history duplicate IDs and sizes. F15 helper timeouts could hang. F16 Open URL broke tel:/sms:/app schemes. F17 auto-update version compare. F18–F23 test, performance and dead-code items; D01–D04 in this release's own changes.

### Validation
- 234 unit tests and 18 live System Tools checks pass; all 12 pages render in the preview bench.

## [6.3.3] - 2026-11-18

### Fixed
- **Crackle when pressing play again on the HomePod.** On the AirPlay direct path a paused app lost its stream after 30 s, and playing again built a new aggregate on the receiver whose first half second overloaded (three ~6 ms gaps at 20:26:23 in `audio-health.json`). A paused app now keeps its stream for five minutes, so resuming within that time starts on the running stream. A silent stream costs one idle IO thread until then; muted apps keep theirs as before.

### Validation
- 198 unit tests pass (`testDirectSessionsDetachAfterFiveIdleMinutesUnlessMuted` replaces the 30 s case).

## [6.3.2] - 2026-11-18

Crackle check on the HomePod (AirPlay direct path). `audio-health.json` from 20:05 to 20:27: 8 overloads (each a ~6 ms gap), at three kinds of moment: AOM's own launch (2), the first half second after a session attached on resume (3), and alone during playback (3). Machine at the time: an M1 MacBook Air with a 4K display, WindowServer about 50 %, kernel_task about 27 %, Ulanzi Deck 8–13 %, a 5-minute load average of 9.6, and AOM mirroring a pinned KakaoTalk window at 60 Hz. AOM's own render cost stays far inside the cycle (6.2.2 measurement: 26 µs mean per 2.7 ms), so this release cuts the load AOM adds around the audio path; it does not claim the crackle is gone.

### Performance
- **Fewer Core Audio reads during playback.** With a session live, the backstop sweep of every process object ran every second (57 ms on average, a few hundred property reads queued in coreaudiod beside the AirPlay IO). It now runs every 2 s; playback and process-list changes still sync at once through their listeners, and the watchdog acts only after 5 s.
- **App owner cache 30 s → 120 s.** Every cached owner expired together each half minute into a burst of synchronous LaunchServices lookups; PID reuse and late-regular apps still reset it.
- **Pinned windows mirror at 30 Hz by default** (was 60). Each frame is a ScreenCaptureKit copy plus WindowServer compositing; a pinned chat or document gains nothing from 60 Hz. Settings › Window Tiling › Pinned windows offers 60, 120 or the display rate for video.

### Not changed
A muted app on the AirPlay direct path (here Terminal) still holds its own stream next to the playing app's. Holding only its muted tap would remove that second stream, but whether a bare `.muted` tap keeps the app silent has to be heard on the HomePod first.

### Validation
- 198 unit tests pass (new: `AudioLoadTests`).

## [6.3.1] - 2026-11-18

### Performance
- **AOM steps aside for Mission Control Plus.** While Mission Control Plus runs, AOM's Mission Control ✕ buttons and keys stop and their poller does not run at all. Before, both apps drew a ✕ on every thumbnail and answered the same keys, and AOM read the Dock's accessibility tree twice a second all day to notice Mission Control opening. Quitting Mission Control Plus brings AOM's back at once; Settings says which one is in charge.

### Reviewed (no change needed)
An all-day audit of AOM's timers and monitors: the clipboard check (every 0.15 s) costs 2.5 µs per read; the trackpad health check, folder rules, file watchers, secure-input hotkeys, the hold watchdog and Open/Save tracking run only while their feature needs them; the pointer and mouse-move taps exist only for a pointer automation or a drawing gesture. A muted app on the AirPlay direct path keeps its stream on purpose: releasing it would let its next sound through before the tap returns.

### Validation
- 195 unit tests pass (new: `MissionControlDeferralTests`).

## [6.3.0] - 2026-11-18

Driven by DeepSeek's binary review of nine utilities (PopClip, Hammerspoon, Maccy, Ice, SwiftBar, Itsycal, Boop, KeyCastr, Mos; Oracle, `/data/work/rea/aom-ux-20261117/`) and an idle profile of the installed 6.2.2.

### Performance
- **Silent apps no longer hold a live audio tap.** With the master EQ or Boost on, every app with an audio client (Telegram, KakaoTalk, Terminal, Chrome, Codex, Claude, Ulanzi Studio…) kept a tap for good, even when it never played: on this Mac seven taps rendered silence for hours. That held the built-in speakers' IO open (`pmset -g assertions`: a PreventUserIdleSystemSleep assertion from coreaudiod for AOM, so the Mac could not idle-sleep), kept coreaudiod at about 13 % CPU and AOM at about 2.6 %, and ran AOM's full audio sweep (67 ms on average) every second instead of every third. A tap that exists only for master effects is now released after a silent minute and attached again when the app plays; the output graph goes 15 s later. A muted, quieter, routed, balanced or boosted app, or one with its own EQ, keeps its tap, so it never plays a first moment at its native level. `defaults write com.kyw.allofmacos AOMAudioKeepIdleSessions -bool true` restores the old behaviour. The before figures were measured on 6.2.2 (built-in speakers, nothing playing); the after figure on the speakers is still to be taken, since the Mac was playing to AirPlay during the release check, a path this change leaves alone (the AirPlay direct path already detaches after 30 s). The policy itself is unit tested.
- **Secure-input hotkeys** keep the front app's PID from the activation notification instead of asking LaunchServices for it twice a second.

### Added
- **Show Keystrokes** (System Tools › Quick Toggles), after KeyCastr: the keys you press at the bottom of the screen with the pointer, for demos and recordings. Shortcuts and named keys are chips (⇧⌘4, ↩), typed text runs together; "Shortcuts Only" hides typed text. Nothing shows while secure input is on, nothing is stored, the panel is click-through. `aom://show-keystrokes` toggles it; `?mode=all|shortcuts|off` sets it.
- Permission notices name the stale-entry trap (KeyCastr): if All of MacOS is already listed and on, remove it with − and add it again.

### Removed
- System Tools: **Restart…, Shut Down…, Log Out…** (the Apple menu, same confirmation), **Startup Sound** (System Settings › Sound), **Verify Startup Disk** (Disk Utility's First Aid also repairs) and **Clear Font Caches** (`atsutil` caches no longer fix anything on current macOS). Starred and recent copies are dropped. Log Out stays available as an automation action.

### Reviewed and already in place
From DeepSeek's list: fixed-width digits in the menu bar countdown (Itsycal), clipboard polling by `changeCount` (Maccy), erase keeps pinned items and asks first (Maccy's ⇧ rule), status-first automation rows and one term "Automation" (6.1). `TriggerListPanel` stays: it holds the live Add Trigger sheet.

### Validation
- 194 unit tests pass (new: `AudioEffectsIdlePolicyTests`, `KeystrokeFormatterTests`, `SystemTools63CatalogTests`, `KeystrokeLinkTests`).
- New opt-in `SystemToolsLiveTests` (`AOM_LIVE_SYSTEM_TESTS=1`): 17 checks run every System Tools reader against this Mac — status strip, toggle and tweak states, pmset, awake reasons, battery details, Keep Awake, sleep timer and Awake While App Runs round trips, Activity, login items, uninstall review, Time Machine and snapshots, Free Up Space scans, DNS, ping, ports, public IP, speed test, VPN and Tailscale, Homebrew lists, the Metal HUD round trip and every command path. All 17 pass on macOS 27.3.
- All 12 pages render in the preview bench.
- Installed build: 6.3.0 (2026111801) runs with its AOM Dev signature; keyboard automations fire on it. Show Keystrokes was not checked on screen: synthetic key events from the test shell are dropped without Accessibility, and the Mac was in use.

## [6.2.2] - 2026-11-17

### Fixed
- **Correction to 6.2.1.** macOS's AirPlay output ignores the IO buffer size: setting 512 frames on the device or on an aggregate around it returns success but stays at 128 (measured on this Mac). The 6.2.1 change did nothing and is removed.

### Crackle investigation (no AOM code change)
- With Chrome on a HomePod, the AirPlay direct path logged HAL processor overloads about once a minute, each a ~9 ms gap — the crackle. AOM's own render cost was 26 µs on average (139 µs worst) per 2.7 ms cycle.
- Two things on the machine lined up with them: heavy compiles, and the Ulanzi deck's Home page, whose widgets kept running a 5-ping burst every 13 s, a Wi-Fi signal read every 8.5 s, GPU/temperature reads every 4–6 s, an Oracle HTTP check every 5 s and an Oracle RAM graph every second (Ulanzi Studio ~15 % CPU, airportd ~22 %).
- With those widgets moved off the deck's Home page: 0 overloads in about 8.5 minutes of playback (before: 3 in 4 minutes); Ulanzi Studio 0.9 % CPU, airportd 0 %. See docs/crackle-20261117.md.

## [6.2.1] - 2026-11-17

### Fixed
- **Crackling on the HomePod (AirPlay direct path).** The per-app aggregate ran at the AirPlay device's default 128-frame IO (2.7 ms per cycle). In a 19-minute diagnostic of Chrome on a HomePod, the HAL reported 9 processor overloads, each dropping about 420 frames (~9 ms) — one audible crackle each, every one to three minutes. The direct path now asks for 512 frames (10.7 ms per cycle, clamped to the device's range); AirPlay's own ~2 s latency makes the difference inaudible. `defaults write com.kyw.allofmacos AOMAudioAirPlayDirectIOFrames -int 128` restores the old size (128–4096). The event log's "outputStarted" line shows the size in use.

## [6.2.0] - 2026-11-17

### Changed
- **A new Automation list header.** The tall warning box, the row of scope chips, the row of input chips and the toolbar search are replaced by one composed header, after studying Raycast (a dropdown at the end of the search bar), Finder (search scope beside the query), Apple Mail (category bar: icons, the selected one widens to its name), Linear (view title with a count, quiet filters), Things and Notion (view titles), BetterTouchTool and Keyboard Maestro (apps with their own icons), Shortcuts (counts), Xcode's navigator filter, Spotify's filter pills and GitHub's filter tokens:
  - "Automations" with the count as the list's title.
  - One search field ("Search 64 automations", ⌘F) whose right end is the scope: All apps / Every app / an app (with its own icon) / a group, each with its count, plus Edit Activation Groups.
  - The input kinds as a category bar: icons, and the selected kind widens to its name and count on the automation colour.
  - A missing permission or a pause is one slim line with its fix (the full sentence in the tooltip).
- **Automation rows you can read.** A custom list replaces the system one: the input's mark, the full name on up to two lines (never cut), input → what it does on the second line, the keys; the switch appears under the pointer or on the selected row, and "Off" marks a disabled one. The selected row is a raised card with an accent edge instead of a grey block; ↑↓ and Delete still work. The list column is wider by default (380 pt, adjustable 300–480).
- **The input bar is a segmented track**: every kind shows its glyph and count; the selected one sits on a white plate with its name.

## [6.1.1] - 2026-11-17

### Fixed
- **Automation's "All Applications" hid most automations.** The list filter labelled "All Applications" showed only automations that run in every app; app-specific and group automations disappeared while the label said "All", and the editor's scope picker showed the same words with a different meaning. The list now shows every automation by default, and the filter is a row of tabs over the list (All, Every app, each app and group, with counts). The editor's picker is labelled "Applies to" with "Every app" / "Only in <app>" / "Group: <name>". The hidden toolbar filter menu is gone; Edit Activation Groups stays in the toolbar and the list's ⋯ menu.

## [6.1.0] - 2026-11-17

Plans from three reviewers were merged before building: Codex's 6.0 UX review, DeepSeek's Automation alternatives and a page-by-page inventory with a second reference sweep. See docs/design-6.1-plan.md.

### Changed
- **Automation list says what each automation does.** A second line shows input → result, where it applies (an app or group) and when it last ran; over the list, "N of M on · K runs today".
- **Automation editor opens as a summary.** Input settings and options start folded, and each automation remembers the steps and sections you opened. Before, every step opened for six or fewer steps and none for seven or more. "Done" on the input is now "Close".
- **Run, not Test.** The button and the bar's ⌘↩ run the steps for real with the latest saved version of the automation; a second run is ignored while one is running, and the bar shows "Running…".
- **Action search covers every category while you type**, the chosen category's matches first; the query survives a category change; each action shows its mark and one line on what it does.
- **New Automation sheet.** Two panes: the input kinds as a rail with a mark and what each listens to, the picker for the chosen kind beside it.
- **Focus.** A hero card with a large ring around the time (Flow, Session), the phase, the plan and Start/Pause/Skip/Stop.
- **System Tools.** Categories are tabs; tool rows have tinted marks; favourite stars show on hover or when set; quick toggles fill with the accent when on.
- **Window Tiling.** Edit Snap Zones, Display Profiles, Saved Windows and Window Switcher are tool cards with their live detail; layout footprints draw a small display in the tiling colour.
- **Notices** are cards with a tinted glyph and a hairline in their tone instead of coloured boxes.
- One name: the Settings sheet "Gestures & Triggers" is now "Automation Inputs".

### Validation
- 163 tests passed (new: `AutomationStatusTests`).
- Light preview screenshots with the real preset: Automation list and editor, New Automation sheet, Focus, System Tools, Window Tiling. Window reopen in the debug bench stays at about 130–145 ms after the first.

## [6.0.0] - 2026-11-16

### Changed
- **Calm redesign.** Tool colours now mark only *which tool*: tinted marks (the glyph on a light wash of its hue) in lists, the palette and headers; glyph-only colour in the sidebar; neutral glyphs on setting rows. The gradient greeting banner, hue-washed cards and saturated squircles are gone. See docs/design-6.0-calm.md.
- **New buttons.** Every page and Settings button uses AOM's soft button (a quiet fill, no bezel or shadow); main actions and default buttons use the accent-filled primary button.
- **Contextual action bar.** The bar under each page shows the selected item and what you can do to it: in Automation, Test ⌘↩, Turn On/Off, Duplicate, Pin and Delete; in Clipboard, Copy ⌘↩, Copy as Plain Text, Rename, pinboards and Delete. The Actions panel lists them first.
- **Automation editor.** A header with the input's mark and a summary line; steps show their mark, number and own switch; name and note fold away; the shortcut to send is one recorder field (click to record, Esc stops, × clears). Filter chips are tabs, and list rows use neutral glyphs.
- **Workspace.** A plain title with the running state, tools as one grouped list, quick actions as command tiles with their shortcuts.
- **Menu bar panel.** Clicking the menu bar icon opens a control panel: the master switch, tiles for Drag to Snap, Clipboard, App Audio, Keep Awake and Gesture HUD, an active focus session or muted microphone, six quick actions, then Open, Settings, All Commands and Quit. ⌥-click or right-click opens the full menu as before.

### Fixed
- **The main window lagged every time it opened.** All visited pages stayed built and were laid out again on every show; the Files page read the file system and the toolbar subtitle walked every page while drawing. At most five pages stay built now, and those reads moved out of drawing. Reopening stalls the main thread about 110–180 ms instead of 225–280 ms in the debug bench (`--aom-preview-bench-reopen`); the rest is SwiftUI layout.

### Validation
- 160 tests passed (new: `CalmRedesignTests`).
- Light and dark preview screenshots with the real preset: Workspace, Automation (64 automations), Capture, Audio, Text Actions and the menu bar panel.

## [5.0.0] - 2026-11-16

### Changed
- **Studio: every tool has its own identity.** Each destination now has a fixed mark — a white symbol on a squircle in the tool's colour, like System Settings and Raycast — in the sidebar, page headers, setting rows, empty states, Explore cards, quick actions, the ⌘K palette and the Settings window. Switches and selection keep the system accent; colour never replaces status words. See docs/design-5.0-studio.md.
- **Action bar under every page.** After Raycast's bottom bar: the page's mark, name and purpose on the left; related tools, an Actions panel (the page's quick actions, Go to, Search, Pause/Resume, Settings — with shortcuts, ↑↓ ↩ Esc) and Search ⌘K on the right. It replaces the Related tools strip; the duplicate toolbar search button is gone.
- **Sidebar control header.** The AOM mark, Running/Paused and the master switch sit at the top of the sidebar, so Pause is one click from every page. Automation's mark turns grey while AOM is paused.
- **Workspace.** A banner with a greeting and one line of state replaces the slogan; the "AOM is running" card appears only when something needs you or in My Workspace. Explore cards carry marks with a colour wash and hover lift; quick actions are coloured marks.
- **Automation starts from the input.** An empty Automation page lists Trackpad, Keyboard, Mouse, Drawing and Other as cards (BetterTouchTool's trigger categories, made visible).
- **Capture, palette, Settings, HUDs.** Capture modes are capture-coloured marks (Record stays red); palette commands wear their tool's colour; Settings rows use their row colours; HUD glyphs sit on a tone-coloured mark.

### Validation
- 155 tests passed (new: `StudioIdentityTests` — unique marks and SF Symbols, distinct hues in light and dark, action-bar model, greeting).
- Main window pages, the palette, the Actions panel and Settings were reviewed in light and dark preview screenshots. Real-hardware behaviour of engines is unchanged by this release.

## [4.0.0] - 2026-11-15

### Changed
- **Find every AOM tool from Workspace.** Explore displays 11 tool destinations as descriptive cards with task categories. The existing configurable dashboard remains in My Workspace, without hiding any tool from Explore.
- **Task-led navigation and bilingual search.** Sidebar groups related tools and permanently exposes Settings; Cmd-F, Search Everything, the command palette, and Korean aliases find tools and settings such as window tiling, HomePod volume, clipboard history and remapping.
- **Clearer tool controls.** Related-tool links bridge pages; System Tools adds categories and visible favorite stars; Capture utility options wrap instead of being lost offscreen; Window Tiling brings immediate layout actions forward, and Audio surfaces per-app volume and a named master switch.
- **Consistent layouts.** Shared page headers, type scale, opaque cards, adaptive grids, contrast and dark-mode surfaces have been reviewed in 16 preview screenshots, including narrow windows and keyboard searches.
- **Equalizer and app volume on the HomePod again, without crackle.** AOM no longer bridges HomePod audio across three clocks (tap → mix thread → separate AirPlay output). Each app routed to an AirPlay output now plays through one private device that holds its tap and the HomePod, with the HomePod as the only clock. The app's EQ, Magic Boost, volume, balance and Overdrive run there, followed by the −1 dBTP limiter. If the safety fuse had turned HomePod effects off, they come back on once; a choice you made yourself is kept. See docs/homepod-direct-path-20261115.md.
- **A slimmer main window.** One content size (13 pt) with weight for hierarchy, page headers on one line, quieter section titles, groups without outlines, 30 pt rows, small controls inside rows, an 860 pt content column, and smaller badges, chips and buttons. See docs/design-4.0-slim.md.

### Fixed
- **Stalls in every window while App Audio was on.** Reading which apps play, their owners, devices and transports ran on the main thread on every audio notification and once a second. It now runs on a background queue; the main thread only applies the result.
- **Page switches.** Pages you have visited stay alive instead of being rebuilt, and switching no longer re-evaluates the whole app. Later visits take about 200 ms instead of 310–400 ms in the in-app bench. Hidden pages stop their timers and polling. See docs/performance-main-window-20261115.md.

### Known
- On the HomePod path, output-wide Magic Boost, the leveler and a hosted Audio Unit master effect do not run, and each app has its own limiter. Settings › Audio still shows "Stable AirPlay dynamics", which has no effect on this path.
- An app that starts playing is heard unprocessed for a moment until its session is up.
- Specialized internal editors (e.g. automation actions, equalizer internals and annotation timeline) are unchanged; accessibility, hardware and every possible permission/preset combination need real-world QA.
- The old HomePod bridge stays for comparison: `defaults write com.kyw.allofmacos AOMAudioAirPlayDirect -bool false`, then relaunch.

### Validation
- 148 tests passed (new: navigation and page activity, audio control snapshot, direct AirPlay path pieces, bilingual tool-discovery and settings search).
- HomePod findings come from recordings made with muting taps (docs/homepod-direct-path-20261115.md). The shipped direct path was checked on the HomePod after installation as described in the release notes; listening by ear was not possible from the development session.

## [3.9.1] - 2026-11-14

### Changed
- Main page backgrounds are opaque neutral grey (#F5F5F7 in light mode, #1E1E1E in dark mode). Content cards use opaque white (#FFFFFF) or dark #2A2A2A, with a subtle 0.5 pt outline. Card corners are 12 pt rather than 16 pt; translucency remains for system chrome and floating panels.
- Workspace uses a two-column dashboard at wide window sizes: module controls, Quick actions and Utilities on the left; Today, This Mac and Recent activity in a 300 pt right rail. Narrow windows use the original one-column flow.
- Set up AOM collapses to the next actionable setup step once any step is finished, with a Show Steps override.

### Fixed
- Empty Files and Focus module metrics no longer show an ambiguous ellipsis.
- System Tools' This Mac figures attempt an equal-width single row where space permits, and wrap into a grid in narrow layouts.
- Capture's empty gallery takes 200 pt rather than 320 pt.

### Validation
- UI changes reviewed in a preview build before this release; the System Tools live figures could not be populated in that inactive preview, including on the previous release. A successful build and code tests do not establish that the live 6-figure layout was visually verified.

## [3.9.0] - 2026-11-14

### Changed
- **The Liquid Glass window, finished.** Frosted panes no longer show a brighter band with square ends at their top edge. Labels drawn over a chart or a layout preview (an empty week on Workspace and Focus, Window Tiling's layout hint) sit on an opaque backing, so grid lines no longer run through the words.
- Every page header starts at the same distance under the toolbar and on the same text line. Window Tiling, Folder Rules and Clipboard sat 4–8 pt higher than the other pages, and Focus 2 pt to the left. The Workspace header uses the same inner padding as the panes below it.
- Workspace rows end on one line: switches, buttons and chevrons line up down both columns, and the figures before them are aligned. A switch no longer has a redundant "Off" or "On" beside it. Audio now shows its count of app settings.
- Window Tiling's link buttons are all the same height. "Window Switcher" used to be 2 px taller than the rest.
- Settings sliders no longer draw a dotted row of tick marks when they have many steps, for example Text Actions' timings, capture quality and the screen ruler's tolerance. They slide freely and snap to the step.
- Settings › Backups uses the same sections, rows and monochrome symbols as the other Settings sheets. The coloured icons are gone and "Show in Finder" is now a link in the section header. All Settings sheets share one content column.

### Fixed
- **The Sound effects slider could open at the wrong level.** 3.8.0 read the alert volume from a system preference and assumed it was a linear 0–1 value, while the slider writes the volume in percent. The read and the write now use the same method, units and background queue. The row stays disabled until the real value has been read, so it never shows a guessed 65 %.
- Pinning a screenshot while macOS reported no screen at all (during a display change, for example) could crash AOM.
- A recording whose crash-recovery file kept failing to save wrote the same error every 2 seconds. An hour-long take could push every earlier entry out of the recording log. Each take now logs a failure once, and again only when the reason changes.

### Improved
- The Audio page no longer reads the alert volume with AppleScript on the main thread. That still happened on Macs where the alert volume had never been changed.
- Trackpad touch frames no longer allocate a string and an array for diagnostics. Pressure readings of 1.0 and above are labelled correctly in the diagnostics file ("1.5", not "0.15").
- The clipboard history is published to the interface once when it loads, instead of once per item (about 1,000 updates at the default limit).
- The always-running timers (trackpad health, App Audio, scheduled triggers, a locked pinned screenshot's hover fade and a few others) can now share wake-ups with other timers. The saving in wake-ups is expected but was not measured.
- Page switching shows no regression. In the isolated preview's page-switch bench with release builds (six runs each), the 12 switches took 3,075 ms on 3.8.0 and 3,119 ms on 3.9.0, within run-to-run noise.

### Validation
- 105 tests passed (100 existing, 5 new: alert-volume thread and units, clipboard load publishing, the pressure histogram, slider ticks, the first-row divider).
- Every page and Settings sheet was reviewed in an isolated preview, light and dark, from snapshots the preview renders of its own windows (new preview-only option `--aom-preview-snapshot`). System glass and the window's blur do not appear in those snapshots, and the Workspace header panel and quick-action glass were not seen. Only 2x rendering was checked, not a 1x display.
- The no-screen pin crash and the repeated sidecar failure were found in the code and not reproduced. The system alert volume was not changed to test the Sound effects fix.
- Settings › Gestures & Triggers still uses the older form layout and was left as it is.

## [3.8.0] - 2026-11-14

### Changed
- **Liquid Glass main window.** The window sits on a blur of the desktop, and pages float on it in frosted, edgeless panes with larger rounded corners. The awkward hairline borders around cards, tips, notices and pills are gone.
- **Workspace** opens with a glass header showing the status in large type. The module tiles are now rows, grouped in one pane per section, and quick actions are round glass buttons like Control Center.
- Page headers are a bold title and one line of context, with no icon badge. Window Tiling's four link cards are now capsule buttons. System Tools commands are rows in one pane per section, and Capture's mode buttons use the round glass style.

### Fixed
- **The main window stuttered when switching pages.** Measured on 3.7.0, each switch stalled the main thread for 0.3–1.5 s, and Audio froze scrolling for up to 1.9 s after it opened. Causes and fixes:
  - Audio read and wrote the alert volume with AppleScript on the main thread. It now reads the system setting, and writes happen in the background.
  - Audio Unit enumeration and the hardware helper's status check no longer run on the main thread.
  - An unused tutorial mechanism measured the sidebar on every layout and redrew the whole window. It is removed.
  - The sidebar, the Back/Forward history and all 64 automation rows redrew on every app-state change. Now they redraw only when what they show changes.
  - Pages build only the sections on screen, and they no longer re-lay themselves out a second after opening to hide scroll bars.
  - Permission checks are cached instead of being repeated on every render.
- In the same release builds with the user's preset, the 12 page switches took 35 % less time in total (9.2 s → 6.0 s). Window Tiling dropped from about 650 ms to 235 ms, and System Tools from 285 ms to 175 ms.

### Validation
- 100 tests passed. All pages were reviewed in an isolated preview build, Workspace and System Tools also in dark mode. Analysis: docs/performance-main-window-20261114.md.

## [3.7.0] - 2026-11-14

### Changed
- **A quieter main window.** The coloured gradient squircles are gone from the sidebar, Workspace tiles, quick actions, page headers and System Tools. Icons are monochrome SF Symbols, as in Finder, Mail and System Settings, and colour now marks only interaction (the accent) and status (green, orange, red).
- The sidebar uses outline symbols in one column, and its status words ("Off", "Paused", "Rec") are plain text instead of pills. The "Active" pill dock at its bottom is gone: Pause AOM is in the Workspace header, the menu bar extra and Controls › Pause AOM; Diagnostics Console and Touch Visualizer are in the Window menu; Settings is ⌘,.
- Pages sit on a neutral grey canvas instead of a blue-tinted one, in light and dark mode.
- Workspace: a status dot replaces the green check badge, the setup card loses its sparkle and tint, suggestions are no longer yellow, and "Power utilities" is now **Utilities**, one card of rows instead of eight coloured tiles.

### Improved
- Removed unused code paths and built formatters once instead of on every render or poll (capture history dates, This Mac memory, the Focus countdown). The Workspace header no longer redraws when a toast appears.

### Validation
- 100 tests passed. Workspace, Automation, Window Tiling, Capture, Clipboard, Audio, System Tools and Insights were reviewed in an isolated preview build, Workspace in light and dark mode.

## [3.6.2] - 2026-11-14

### Fixed
- **Double presses were not recognized.** 3.6.0 gave double-press shortcuts a fixed 300 ms window, so a relaxed double press on the UGREEN side buttons (about 400 ms apart) ran the single-press action twice. Like BetterTouchTool's double clicks, the window again follows the macOS double-click speed (500 ms by default). Keyboard double press in Settings still overrides it, and Restore Gesture Defaults returns to the system speed.

### Validation
- 100 tests passed, including 4 new ones that replay the user's ⌃fn← single- and double-press triggers. A 400 ms double press gave two single presses on 3.6.1 and now runs the double press.

## [3.6.1] - 2026-11-14

### Fixed
- **A keystroke sometimes disappeared.** After an AOM shortcut press whose key-up never reached AOM (Secure Input in a password field took it, or macOS briefly turned the keyboard tap off), the next ordinary press of that key was treated as autorepeat and swallowed. Only real autorepeat is swallowed now.
- **The Automation page used about 35 % CPU indefinitely** while a trackpad trigger was selected: the gesture preview kept animating after its 8-second play phase. AOM's keyboard tap runs on the same main thread, so typing could lag while the page was open. It now rests at 0 %.

### Validation
- 96 tests passed (94 existing, 2 new for the lost key-up; the main one fails on 3.6.0). Automation-page CPU was measured in an isolated preview with a copy of the user's preset: 38 % at 30 s before the fix, 0 % after.

## [3.6.0] - 2026-11-14

### Changed
- **Calmer pages.** Page headers sit on the canvas instead of in a tinted gradient card. Section titles are plain text without the accent bar, count pill or ⓘ (help shows as the title's tooltip). Cards are flat, with a hairline instead of a gloss and shadow. Workspace tiles keep colour in the badge only, and System Tools uses tinted symbols instead of filled squircles.
- Workspace drops its status card and the two always-green pills; a pill appears only when something needs attention. The sidebar loses its duplicate app name and status, and its search field reads "Search".
- Capture shows your captures before the ruler settings.

### Fixed
- **Single presses of double-press shortcuts lagged half a second.** The wait for a second press used the mouse double-click interval (500 ms by default). It now has its own setting, Keyboard double press, which defaults to 300 ms (Settings › Gestures & triggers › Edit… › Keyboard & mouse). This makes the UGREEN side buttons (⌃← / ⌃→) respond faster.

### Validation
- 94 tests passed (89 existing, 5 new for double-press pairing and the new setting). Every page was reviewed in an isolated preview build, in light and dark mode.

## [3.5.0] - 2026-11-14

### Changed
- **System Tools has nine sections and 62 tools** (127 tiles before): Quick Toggles, Display, Power & Session, Apps, Storage, Network, Homebrew, Fix It and Tweaks, under a live This Mac strip and your Favorites. Overlapping tiles were merged, for example Activity (top CPU and memory), Free Up Space, Network Info, Ports, VPN and one Homebrew tile. Old ids in favorites still open the merged tool. See `docs/system-tools-3.5.0.md`.
- The PDF, image and video conversion, QR, rename, file-lock and hash tools moved to a Tools menu on the Files page.
- Automation lists automations by name only. Counts, banners and ⓘ buttons are gone, and every tooltip is one short sentence. One Browse Actions sheet in the ⋯ menu replaces All Actions and the Add Action sheet. Floating Menus & Widgets also moved into the ⋯ menu.

### Removed
- Tiles that duplicate the Sound page or a one-click macOS control (mute, volumes, devices, Reduce Motion/Transparency, About This Mac, settings panes and similar), weather, Focus, wallpaper, `.DS_Store` cleanup, lock and hide files, Terminal here and free memory.
- Unreferenced helpers, stale design-token aliases, a second toast presenter and release-history comments. App sources shrank from 150,383 to 148,624 lines (−1.2%). The spec aimed for 5–10%. The rest of the bulk is live code in the audio engine, gestures, window snapping and System Tools, so it stays.

### Validation
- 89 tests passed (79 existing, 10 new: catalog migration and section coverage, Automation copy length). Still needs a live check: the Tweaks rows, the Activity sort picker, the Files Tools menu and Browse Actions.

## [3.4.44] - 2026-11-14

### Fixed
- **Quit could still hang with a key remap**: giving back AOM's hidutil pairs at quit ran `queue.sync` on main while that queue stored the owned pairs with `UserDefaults.set`, whose change notification waited for `queue: .main` observers (the 3.4.42 hang shape). hidutil now runs on the queue, main stores the result afterwards, and the wait is capped at 3 s; on timeout the owned pairs stay recorded for the next launch.
- Folder Rules "open with app" no longer reports success on the main thread when the app is missing or not launchable.
- Window pins and the Mission Control burst use monotonic time, so a wall-clock jump no longer stretches or skips their 0.5 s windows.

### Performance
- Folder Rules and Text Actions observe only the master switch (key-value observation, delivered to main asynchronously) instead of every `UserDefaults` write in the app.
- Secure-input hot keys refresh on app activation and poll at 2 Hz instead of 4 Hz.
- Clipboard History samples the pasteboard every 150 ms instead of 75 ms while recording.
- The scroll-chrome policy observes `didUpdate` for the managed key window only.
- The launch-time preset backup is written on the persistence queue instead of the main thread.

### Validation
- 79 tests passed (74 existing, 5 new: key-remap give-back on main and bounded, master-switch observation, poller budgets, Folder Rules missing app). Live checks still needed: quit with a key remap, idle CPU sample before and after.

## [3.4.43] - 2026-11-13

### Fixed
- **Quit hung forever**: `applicationWillTerminate` waited for the gesture-statistics I/O queue (`ioQueue.sync {}`) while that queue's `UserDefaults` write posted a change notification to `queue: .main` observers, which waited for the main thread. Quit from the menu and `NSRunningApplication.terminate()` therefore never finished (reproduced on 3.4.42: windows closed, process stayed alive). The termination flush now writes on the main thread, and a queued write that is no longer the newest is skipped.

### Performance
- Window pins (every 0.15 s) and the idle Mission Control probe (every 0.5 s) now read the screen-lock state from a cache updated by the system lock/unlock notifications, with a 3 s re-check; a 3.4.42 sample showed them spending more time in the WindowServer session query than in their own work. Anything that types or acts on input still asks WindowServer directly.
- Cache the Dock and WindowManager process IDs for the Mission Control probe; a cached pid that exits drops the cache at once. Previously every probe made two LaunchServices round trips.
- Keep resolved audio-process owners for 30 s instead of 5 s (launch, termination and newly regular apps still clear them), so the fallback that asked LaunchServices once per running app no longer runs every 5 s during playback.
- Opt-in audio diagnostics write `audio-health.json` at most every 5 s (a counter reset still writes at once) and skip collecting statistics between writes.

### Validation
- 74 tests passed, including four new cache and throttle regression tests and a termination-flush test that hangs on the 3.4.42 implementation.

## [3.4.42] - 2026-11-13

### Performance
- Avoid unnecessary CoreAudio hardware queries for unchanged default software gain and reuse each output's gain result during one app-audio synchronization.
- Move idle Mission Control lock checks, system-status sampling, and Workspace app/shortcut lookup off the main thread, discarding stale results when the view closes.
- Restrict Workspace observations to executed gestures and relevant audio display state; cache weekly activity aggregation and suppress redundant chart updates.

### Validation
- 69 tests passed in the source audit, including seven newly added responsiveness regression tests. Post-install scrolling, window navigation, and HomePod/audio operation still require live validation.

## [3.4.36] - 2026-11-08

### Performance
- Suspend System Tools, sensor, VPN, and status sampling when their actual host window is not visible; throttle fallback refreshes to 15 seconds and sensor checks to 8 seconds while keeping event-driven updates.
- Stop Mission Control fallback polling during display sleep, system sleep, and inactive sessions; retain existing interactive polling cadence.
- Index keyboard trigger chords, reuse app-owner metadata during an audio sweep, and avoid repeated trigger-list filtering.
- Add opt-in `AOM_PERFORMANCE_TRACE=1` signposts to distinguish wake-up frequency from execution duration, without recording user input contents.

### Validation
- 2,556 tests executed, with 9 skipped and no failures on macOS; 930 opt-in signpost begin/end events validated in an instrumentation smoke trace. Full-device CPU savings remain unmeasured.

## [3.4.35] - 2026-11-08

### Fixed
- **Double press could repeat itself**: a completed pair stamped the second press as a new "first" press, so a third press inside the same window ran the double-press actions again and swallowed the single-press action. The pair now clears its stamp (caught by `DoublePressGateTests.testThirdPressDoesNotStayDouble`).

## [3.4.34] - 2026-11-08

### Changed
- **Gesture preview stops burning CPU**: the editor preview played its animation forever. With the window visible on Gestures & Automation an idle app measured 30 % CPU against 7 % on Home; the preview now plays for 8 s after it appears, replays while the pointer is on it, and rests otherwise, at 24 fps instead of 30.

## [3.4.33] - 2026-11-08

### Fixed
- **Idle CPU 44% → single digits**: `GesturePreviewView` gated its 30 fps `TimelineView` and four `repeatForever` animations on `scenePhase == .active`. A SwiftUI `WindowGroup` keeps its scene active after the window is ordered out or closed, so the preview requested a frame clock with nothing on screen: measured 43–45 % CPU (and ~47 % WindowServer) while idle, 6 % after switching pages. New `AOMUIVisibility` follows real window visibility (visible + not miniaturised + not occluded, status-bar window excluded) and gates the preview, so an idle app stops animating.
- **UGREEN side buttons: real single/double press**: the two side-button triggers faked the distinction with `Cycle Through Actions` plus a 600 ms `delayBeforeMs` on the first child. A single click therefore lagged half a second, and a double click ran *both* actions (the delayed back/forward plus Mission Control / ⌘W). Shortcuts can now carry `pressCount` 1 or 2; the single press waits one multi-click window (`AOMMouseMultiClickIntervalMs`, default = the system double-click interval) and is cancelled when the second press lands.

### Added
- `DoublePressGate` (pure rules, unit-tested): a pair completes only inside the window, a third press starts a new pair, keys are independent.
- Trigger editor: a **Press count** row (Single press / Double press) for keyboard shortcuts, so the new binding can be set in the app instead of only in the preset file.
- Tests: `DoublePressGateTests`, `AOMUIVisibilityTests`.

## [3.4.30] - 2026-11-07

### Fixed
- **Selective Overlay Guard**: Keep main window visible during general overlays (clipboard shelf, annotation editor, floating menus) while preserving immediate concealment during active screen capture flows.
- **Dock Reopen Handler**: Restore standard applicationShouldHandleReopen behavior so clicking the Dock icon or Spotlight reliably raises the main window.
- **HUD Feedback**: Add tactile GestureHUD confirmations for Caffeine and Dark Mode toggle actions.

## [3.4.29] - 2026-11-07

### Fixed
- **Capture Window Concealment**: Ensure AOM main window is immediately ordered out when starting capture, even if it was previously visible on screen, preventing it from appearing in captured frames.
- **Immediate Overlay Guard**: Flush WindowServer transaction and suppress reopen requests during capture/overlay flows.

## 3.4.28 (2026-11-07)

- Stop capture and overlay flows from raising the main window. Every overlay path now activates through `AOMOverlayActivation.activateForOverlay()`, which records the main window's visibility before `NSApp.activate` and orders it back out when an activation revealed it: the SwiftUI `WindowGroup` window survives `windowShouldClose` (which only orders it out) and can be re-ordered front by activation. 30 call sites converted (selection overlay, quick access, text capture HUD, screen ruler, pinned screenshots, editors, clipboard panel/editor, files shelf, folder rules, focus, mic-mute, window picker, floating menus, palette links, shortcut conflicts, confirm-alert presenters). `AppDelegate.showMainWindow()` and `openSettings()` keep plain activation on purpose.
- Cut idle Mission Control polling in half: 0.25 s → 0.5 s with 25 % tolerance, plus a 4-second 0.2 s burst triggered by the Dock's `com.apple.spaces.shows-before` notification so the close buttons still appear with the reveal animation. A 5-second sample of 3.4.27 showed the main thread in `MissionControlOverlayService.poll → mayProbe → ScreenLock.isLocked` at idle (0.7–3.3 % CPU), the item the 3.4.26 audit left out of scope.
- Tests: `OverlayActivationTests` pins the restore decision and the polling cadence.

## 3.4.26 — 2026-11-07 (Modern Visual Architecture & Bento UI Overhaul)

- **Apple System Settings / Arc / Raycast Sidebar (`AOMSidebar`)**: Add a top Brand & Engine status header above the Command Bar button (`⌘K`) and render every sidebar navigation item with a jewel-toned gradient squircle icon badge (`tab.accentColor`) instead of monochrome glyphs.
- **Bento Hero Banner (`WorkspaceHero`) & Module Hero Headers (`AOMPageHeader`)**: Always render the Workspace Hero and every module page header as an elevated Bento banner card with a diagonal module-hue gradient wash, `0.9pt` tinted rim border, specular jewel badge, and live status pill.
- **Control Center Module Tiles (`AOMModuleTile`) & Jewel Badges (`AOMModuleBadge`)**: Upgrade active module badges to jewel-toned gradient squircles with white symbols, top specular rims, and soft colored ambient shadows; redesign Workspace module tiles with module-tinted ambient glow, top-right switches, live status dots, and bottom-right monospaced metric pills.
- **Tactile Filter Bars (`AOMScopeBar`, `AOMFilterChip`), Mode Launchpads (`AOMModeButton`), & Section Titles (`AOMSectionTitle`)**: Render selected filter chips as filled accent-gradient pills with high-contrast text and shadows, give Capture Studio mode buttons tinted icon squircles and keycap badges, add vertical accent bars and count capsules to section titles, and give Automation trigger rows and System Tool tiles category-colored jewel squircle badges.

## 3.4.25 — 2026-11-07 (UI/UX & Feature Discoverability Overhaul)

- Redesign the AOM design system (`AOMTokens`, `AOMTheme`, `AOMComponents`) after 56 commercial macOS references (Raycast, Linear, CleanShot X, Paste, BetterTouchTool, Swish, SoundSource, Arc, Things 3, Karabiner-Elements, Input Source Pro, Velja, macOS Sequoia/Tahoe HIG): replace stark white/flat-grey surfaces with a native grouped slate canvas (`#F5F6F8` / `#141518`), elevated cards with crisp `0.65pt` rim borders and hover elevation, and tinted glass squircle badges (`13%–20%` tint fill + `0.75pt` border + hierarchical accent glyph).
- Add a persistent Sidebar Footer Dock (`AOMSidebarFooterDock`) for 1-click access to Engine Pause/Resume, Live Touch Visualizer, Diagnostics Console, and Settings (`⌘,`).
- Add a Workspace Power Utilities bar (`powerUtilitiesBar`) providing direct 1-click access to Hyper Key & Remaps, App Input Sources (한/영), Browser Link Rules, Floating Menus & Widgets, Snap Zones & Profiles, Click Hints & Sequences, Floating Audio Mixer, and Global Shortcuts.
- Surface all 6 Automation input categories (`All`, `Trackpad`, `Keyboard`, `Mouse`, `Drawing`, `Other`) permanently in the Automation filter bar, auto-expand the When input inspector, Action steps (up to 6 steps), and Advanced trigger options in the Automation detail editor, and expose Groups and Presets directly in the toolbar.
- Surface Snap Zones, Display Profiles, Saved Windows, and Window Switcher at the top of Window Tiling (`quickZonesBar` + toolbar) and expand Advanced tiling options by default.
- Add direct utility strips and toolbar controls in Capture Studio (`Open & Annotate…`, `History Overlay`, `Toggle Desktop Icons`, `Append OCR Text`, `Capture Settings…`), Clipboard (`New Text`, `Settings`), Audio (`Floating Mixer`, `Show All Apps`, auto-expanded Output EQ/effects), and System Tools (group filter bar + `Floating Menus` and `VPN` toolbar buttons).

## 3.4.24 — 2026-11-07 (Text Actions regressions after 3.4.23)

- Distinguish text-bearing lists/tables from file selection; inspect the focused node and deep AX ancestors for password/media guards, with cycle and time limits.
- Resolve mouse-down and mouse-up through the same pointer/ancestor reader, retain selection geometry and focused snapshots, and retry unsettled click selections once before rejecting or recovering them.
- Accept verified word/paragraph selection despite AX focus changes, missing anchors or post-click anchor races; retain stale-selection filtering for non-text drags and media double-clicks.
- Restore narrowly scoped ChatGPT click-copy recovery only after a verified text hit; allow a fresh text drag to end on an adjacent non-media image/list.
- Classify double/triple-click expansion drags as drags, reserve native popover clearance only above the selection, and synchronize recreated menu-bar icons with Automation/Pause state without a second main-queue hop.

## 3.4.23 — 2026-11-07

- Include the new UGREEN thumb-wheel preference in exported and restored profile settings; add it to the mandatory backup coverage audit.

- Restore the observed UGREEN 2B89:0912 thumb wheel from relative Consumer AC Pan (HID 0x0C:0x0238) as horizontal pixel scrolling. Add a narrow opt-out toggle, 8-bit signed-delta decoding, report bounds, and line/point/16.16 scroll fields; ignore absolute Zoom/Z/Dial button reports.
- Give native horizontal scrolling priority over synthesized HID fallback to prevent duplicate motion. Scope HID matching to that UGREEN receiver and stop all input observers on quit; never seize the device.
- Reverse physical mouse scrolling only for discrete, non-momentum events; preserve all trackpad and touch-surface scrolling, including anomalous phase-bearing noncontinuous input.
- Keep the 3.4.22 Text Actions privacy and YouTube fullscreen fixes unchanged, adding hardware-independent regression tests for wheel decoding and event encoding.

## 3.4.22 — 2026-11-07

- Require affirmative before/after text-selection evidence for automatically triggered double- and triple-click Text Actions. Reject stale AXWebArea selections, unchanged focus/ranges and unsupported copy fallback; normal fullscreen/window/video double-clicks stay native.
- Give AX hit-test protected password/file-list/media targets priority over any stale focused selection. A blocked ancestor stops the entire search, and protects automatic copy fallback.
- Preserve mouse-down selection anchors across Chromium retry; add string snapshots for browsers without selected-text ranges.
- Place Text Actions below ChatGPT native Ask ChatGPT bubbles with extra clearance while preserving screen-edge flipping; observe AppState.globalEnabled to synchronize the menu-bar status icon.
- Add regressions for unchanged versus fresh double-click selections, secure/media AX targets, and native-popover spacing.

## 3.4.21 — 2026-11-07

- Make Text Actions recognize Chromium/ChatGPT text selected under the pointer or in an accessibility parent, rather than relying exclusively on the focused element. Retry a missing automatic selection once after the host finishes its selection UI transition.
- Give ChatGPT's unified macOS desktop application (bundle `com.openai.codex`) a narrowly scoped, clipboard-preserving local copy fallback when its native "Ask ChatGPT" selection bubble hides the AX selection. Other applications still require the user to enable Use Copy to Read the Selection.
- Raise the nonactivating Text Actions toolbar to the standard menu layer so native selection popovers do not cover it. Keep password, secure-input, file-list, exclusion and pause checks; add regression tests.
- Harden external monitor VCP 0x60/0x8D readbacks against nonstandard high bytes; refuse ghost input switching on ports with no DDC responses, add MCCS DisplayPort 2 (0x10) and explicitly labeled vendor input 0x13, and keep write-only switch requests marked unverified.
- Handle screen-corner input actions and select the focused window's external screen when the pointer is elsewhere; fail safely if more than one output remains ambiguous.
- Preserve existing per-display original ColorSync LUT snapshot/restore behavior instead of globally resetting calibrated displays. Validate normalized VCP values and combined brightness transitions with regression tests.
- Scope UGREEN HID button releases to the removed receiver, consume each CG/HID duplicate edge only once, and connect Paste Next Clipboard Item and App Audio Mixer within the existing compact More menu.
- Add deterministic OCR result-to-clipboard-index layout tests without introducing fabricated Vision OCR results; retain real Vision integration tests for capable hosts and explicit headless CI skips.

## 3.4.19 — 2026-11-06

- Recognize extra UGREEN/composite receiver side buttons through a narrowly scoped HID fallback, with CGEvent deduplication and press/release tracking.
- Add capture, recording and overlay-restore actions to the automation catalog, with completion reporting.
- Fix double-instance restart by relaunching only after shutdown; tighten invalid automation conditions and annotation redaction caching.
- Preserve the 3.4.18 AirPlay safety and hardware monitor-control implementations; the alternative experimental renderer/DDC revisions remain unshipped pending independent device validation.

## 3.4.18 (2026-11-06)

- PopClip parity: stabilize the Text Actions bar during double/triple-click selection and add an opt-in custom AI prompt template with placeholder substitution. Never automatically transmit selected text to a third party.
- Bartender/Ice-inspired Menu Bar Shelf: AX-derived menu extra search/launch, favorites, a notch-area floating secondary bar and optional hover activation. On macOS 27, third-party item manipulation is unreliable; never forcibly move, hide or capture another app's menu bar windows.
- Audio lifecycle: release active process taps and local output graphs before system sleep, schedule reattachment after the hardware output settles on wake, and stop empty local output graphs after 15 seconds of stable idleness to avoid persistent audio and sleep assertions.
- Preserve all existing 3.4.17 Ulanzi bridge, mouse button trigger, and HomePod fallback changes.
- Back up the Menu Bar Shelf user preferences and add regression tests.

## 3.4.17 (2026-11-06)

- Safety-first HomePod playback: when two independently correlated CoreAudio HAL overload/gap episodes occur within five minutes, switch back to native AirPlay instead of repeatedly reattaching muted process taps. Expose why effects were disabled and allow an explicit re-enable.
- Preserve local and HDMI per-app routing while native AirPlay bypass is active; avoid globally destroying unrelated output graphs.
- Expand normal mouse support to buttons 3–32 and add a non-suppressing learn-button recorder to the trigger editor.
- Add Ulanzi Studio Deck plugin bridge for AOM named triggers and floating menus; map sixteen physical-key action slots and three encoder slots. No vendor-app/HID driver takeover.

## 3.4.16 (2026-11-06)

- Prevent an isolated AirPlay HAL cycle miss from cycling the entire AppAudio engine. Preserve the PCM bridge's short clock-gap fade; sustained correlated overloads still trigger bounded receiver recovery.
- Scope confirmed app transport recovery to the affected AirPlay output instead of disabling all app audio or silently re-enabling the master toggle after a user turns it off.
- Add Stable AirPlay dynamics (on by default): bypass output-wide Magic Boost on AirPlay, retaining per-app volume, EQ and the network true-peak limiter to reduce repeated gain pumping. The saved boost preset still applies on local output; the AirPlay preference can be switched live without recreating devices.
- Include the new audio stability preference in settings backups, and extend synthetic regression coverage.

## 3.4.15 (2026-11-06)

- Add optional external-mouse independent wheel direction, acceleration disable, and configurable wheel smoothing. Preserve trackpad and recover owned settings on exit.
- Add Battery & Hardware view with on-demand SMC readouts for temperature, power, battery and installed fan RPM.
- Add capability-checked native 80% charging limit plus optional privileged, signed helper for supported legacy charging policies and validated fan presets. Hardware writes default off, require explicit user enablement, verify readback and restore owned settings on disconnect or timeout.
- Add policy and crash-restoration regression tests; real-device hardware control remains dependent on macOS, firmware and helper approval.

## 3.4.14 (2026-11-05)

- Add Apple Silicon external monitor control with per-display DDC/CI capability probing for hardware brightness and monitor speaker volume; fall back to software dimming when hardware brightness is unsupported or a command fails.
- Add optional media-key routing for pointer-targeted external display brightness and current HDMI/DisplayPort output volume; integrate on-screen display feedback and additional dimming below the monitor's hardware minimum.
- Keep unsupported and ambiguous display buses from receiving DDC/CI writes; add Monitor VCP and control regression coverage. Real-monitor DDC/OSD behavior remains hardware-dependent.

## 3.4.13 (2026-11-04)

- Simplify the macOS menu bar extra: remove the permanently visible Windows block (Left/Right Half, Maximize, Center, Window Switcher), while keeping window snapping and switching available through gestures, keyboard shortcuts and the main app. Keep Capture and Clipboard Shelf as the primary commands, with App Audio Engine, Keep Awake and Automation as direct stateful controls.
- Only show a productivity shortcut at the root when attention is needed: an active Focus session or an already-muted microphone. Move the other seven productivity modules to More › Productivity Tools; generate the submenu only on open so ordinary menu clicks no longer query every module or microphone hardware.
- Consolidate occasional Paste Stack and Clipboard History pause/resume actions under More › Clipboard Tools. Keep all actions available, including Display, Window Pinning, Folder Rules, Files, Text Actions, Click Hints, Screen Ruler and Mic Mute; no saved preferences or shortcuts are removed.
- Remove orphaned menu-only window selectors; add regression tests for compact menu layout, lazy submenu population, preserved actions and conditional productivity visibility.

## 3.4.12 (2026-11-04)

- Make two-finger title-bar gestures work on windows belonging to background applications, without needing to focus the app first. Match the WindowServer window under the pointer to the actual Accessibility window, with bounded fallbacks for background app hit-testing; avoid capturing AOM's or protected system windows.
- Pinching inward once closes the targeted window after a short double-gesture grace period. Two quick inward pinches force-quit the application, subject to app/window identity and protection checks; when identity cannot be verified, fall back to ordinary quit. Keep tab-pinches, tap-and-hold quit and pinch-out full screen separate.
- Reduce idle file-watcher polling while retaining event-driven changes; bound image, app icon, color and recording-background caches and cap bookmark file reads at 32 MiB (resource-efficiency patch).
- Restore Safari bookmark permission-denial detection for bounded `FileHandle` reads on macOS, including Cocoa error 513 (`fileWriteNoPermission`). Add regression tests for inactive-window selection, pinch actions and guard conditions.

## 3.4.10 (2026-11-02)

- Keep Control-Tab's AltTab-style window switcher independent of AOM's main window: its existing `nonactivatingPanel` now takes key focus without calling `NSApp.activate`, preventing the SwiftUI main window from being resurrected or flashed on each invocation. Keep the existing keyboard cycling, search, modifier-release confirmation, and explicit Open AOM action intact; remove the race-prone async cleanup that previously hid newly opened windows only after they had appeared.

## 3.4.9 (2026-11-01)

- Register `com.apple.disk-image` as an alternate file type so Finder's **Open With → All of MacOS** forwards a `.dmg` directly to the native application delegate and begins installation without manual mounting or browsing. This reuses the existing Folder Rules installer, including license/password checks, multiple-app selection, confirmations, rollback, and optional Trash after a successful install (default: keep source DMG). A `Choose DMG…` entry and cleanup preference also appear on the Files page.
- Restore automatic **AppAudio OFF → ON** recovery when active AirPlay transport telemetry identifies repeated PCM underruns, trims, or confirmed capture gaps; do not misinterpret ordinary silent audio as an error. Restore the session after 150 ms. Bound restarts to at most one every eight seconds and four per minute, and leave an explicit manual recovery path for unmeasurable external HAL distortion.
- Include the pending 3.4.8 softener correction, preventing false-positive waveform shaping that was previously reported as crackle. Add deterministic counter-policy regression tests. Both changes stay isolated from the existing live `release/340` working copy.

## 3.4.8 (2026-11-01)

- Stop shaping audio that no measurement identified as a dropout. The installed 3.4.7 build (`b821187`) reported **7,065** `softenedDropouts` in 1,162 s of Chrome playback (≈6.1 Hz) while the same snapshot showed `captureGaps 0`, `captureClockResets 0`, `underruns 0`, `trims 0` and `droppedFrames 0`: the zero-run heuristic was still modulating ordinary content for 4 ms at a time, roughly six times a second, which is the flutter left in the listener's report. The 3.4.7 step-discontinuity guard only halved the rate (12.7 Hz → 6.1 Hz), it did not stop it.
- `AudioDropoutSoftener` now shapes **only** timestamp-confirmed capture gaps (`AppAudioTransport`/`AudioCaptureTimeline`) and keeps the heuristic behind `shapesUnverifiedHoles: true`, which production never passes. `softened` counts confirmed holes, so the counter matches `captureGaps` instead of drifting into content. Unverified holes stay bit-exact behind the fixed lookahead delay.
- Capture-side `dropoutLookaheadFrames` stays 128 at 48 kHz on AirPlay and 0 on local output; no change to the delay, the HAL gap path or the −1 dBTP network limiter.
- Tests: `testProductionSoftenerNeverShapesUnverifiedZeroRuns` (hard step, quiet passage, long rest, four packet sizes) and `testProductionSoftenerStillShapesTimestampConfirmedGaps` added; heuristic assertions now opt in explicitly and the transport test pins `softenedDropouts 0` for an unverified hole. See docs/homepod-crackle-3.4.8.md.

## 3.4.7 (2026-11-01)

- Fix excessive false-positive dropout shaping in `AudioDropoutSoftener`: require a real step discontinuity (`discontinuityThreshold = 0.02`, ~ -34 dBFS) before triggering zero-run crossfades. In the live 3.4.6 session, 32-sample exact-zero detection without discontinuity checks falsely treated natural speech pauses and musical decays as dropouts (8,086 false triggers in 10 minutes, ~12.7 Hz), causing audible fluttering and crackling distortion.
- Add regression test `testNaturalSpeechPauseAndMusicalDecayAreNotMistakenForDropouts` to verify smoothly tapered silences are bit-exact and never shaped.

## 3.4.6 (2026-11-01)

- Fix a reproduced HomePod clock-skip accounting defect: the fade path consumed another tail after skipping, so a 448-frame gap discarded 688 source frames at 48 kHz while reporting only 448. Preserve exact source-clock advancement and shape both sides without a second pull.
- Use capture sample timestamps to preserve bounded missing input intervals instead of joining unrelated waveforms. Add source gap/reset counters on a separate capture event ring; preserve local output behavior and reset timestamp history on rate/route changes.
- Preserve working output/taps across isolated shared HAL faults. Require three independent correlated episodes within ten seconds for automatic rebuild; retain startup grace, bounded retries, device-loss and long-stall fallback.
- Do not interpret a failed DeviceIsAlive property read as an explicit disconnection. Remove ineffective physical HomePod buffer-size writes, including setup/reconfiguration writes.
- Live 3.4.5 evidence showed four shared device gaps/restarts with zero PCM underruns; standalone aggregate/AudioQueue probes did not increase physical IO beyond 128 frames. These changes repair AOM continuity defects; they do not establish a cure for the shared macOS/HomePod HAL fault. See docs/homepod-continuity-3.4.6.md.

## 3.4.5 (2026-11-01)

- Correct the persistent HomePod crackle response seen on the live 3.4.4 receiver. At 15:40:45 a full auto-reconnect took about 3.4 seconds, but at 15:53:25 (516 missing frames) and 15:54:20 (188 missing frames) two further CoreAudio `kAudioDeviceProcessorOverload` events were merely time-axis corrected while the user reported prolonged distortion. Local output PCM underruns, trims and mixer late wakes were zero; the 128-frame HAL remained outside AOM control. These observations identify missed HAL cycles, not a proven underlying cause in Wi-Fi, firmware or CoreAudio.
- Treat the **first** processor overload correlated with a missing 128-or-more-frame HAL cycle as a recovery event. Retain two-second event correlation and the eight-second startup grace; check health at 100 ms intervals and 20 ms after an overload notification. Fail safely back to native playback before resetting the affected output and process taps. Reduce the initial automatic reconnection delay from 3 seconds to 0.75 seconds; later retries use 3 and 10 seconds.
- Prevent reconnection storms with a per-HomePod 30-second minimum interval and no more than six reconnects in a rolling ten minutes; when suppressed, preserve native playback / existing fallback behavior. AOM does not force user settings off or turn system audio off.
- Reduce AOM's locally buffered AirPlay PCM target from 150 ms to 120 ms (5,760 frames at 48 kHz) while keeping adaptive safety headroom and the 400 ms ceiling. This reduces local latency, **not** macOS's fixed 128-frame HAL callback or HomePod's network-side buffer; it is not a cure for an upstream overload.
- Do not repeat a futile CoreAudio buffer-size property write after a HomePod has accepted a request but continued to use 128 frames, and never write a no-op 128-frame size. Preserve native HAL settings and other audio routes.
- Fix an independently reproduced output-handover defect in `AppAudioTransport`: a stale consumer ID 0 could be confused with the no-pending-handover sentinel 0 and reclaim the stream after the new owner had taken over. Only a *nonzero, explicitly pending* consumer may take over; test the old owner's delayed return after the timeout. The broader audio switch/reconnect path is thereby safer.
- Update paired-event, cooldown, restart, output-handover and 128-frame drift-loop regression tests. The growing count of Chrome exact-zero source runs is not proof of source underruns; Chrome's capture path is unchanged pending direct audio evidence. A physical HomePod listening test remains necessary.

## 3.4.4 (2026-11-01)

- Fix missed HomePod self-recovery after intermittent but recurring HAL faults. Live 3.4.3 diagnostics showed 7 matched overload/device gaps and 7 exact PCM clock corrections with no mix lateness, output underruns or queue trims; the 14:59:58 (256-frame) and 15:02:21 (384-frame) episodes were separated by 143 seconds, beyond the former 30-second reconnect threshold.
- Count two independent, correlated HAL overload + 256-or-more-frame gap episodes within 5 minutes as a candidate for a bounded output/tap reconnect. Keep the first gap's in-place clock skip and crossfade, 8-second startup grace, 2-second per-event correlation, 120-second per-device cooldown and maximum 3 recoveries per 10 minutes. No automatic restart on an isolated overload, one small gap or source silence alone.
- Add synthetic tests for the exact 143-second recurrence, stale episode expiration and duplicate-event suppression. This avoids prolonged unhealthy sessions when repeated failures occur minutes apart; it cannot prevent a HomePod HAL or network overload, and no extended physical listening test has been performed.
- Chrome's captured exact-zero dropout softening remains unchanged: its counter is not evidence of an input underrun (which was zero in the same log).

## 3.4.3 (2026-11-01)

- Align AirPlay PCM playback to HAL sample-time discontinuities: a 448-frame missed IO interval no longer leaves those samples queued to play late. A bounded source-clock skip advances the SPSC queue consumer cursor; its preallocated 5 ms held tail crossfades into newer samples without a hard splice. The PI filter baseline is re-primed after a discontinuity. The queue preserves a half-target safety reserve.
- Stop all live HAL buffer-size re-requests after the output starts, including the periodic 30/60 second retry and post-start retry. An AirPlay driver retaining 128 frames is no longer repeatedly asked for 1024 while streaming; requests are limited to configuration while the unit is stopped.
- Treat the first correlated HAL overload plus substantial device gap as recoverable in place. Only a second independent correlated episode within 30 s triggers the bounded 3.4.2 native-playback fallback/reconnect path. Existing long-stall and device-loss safeguards remain.
- Add per-output counters clockSkips / clockSkippedFrames and synthetic PCM-clock / click-continuity regression tests. This cannot alter macOS AirPlay HAL deadlines, receiver/network, or guarantee no OS-level overload. HomePod real-device validation remains necessary.

## 3.4.2 (2026-11-01)

- HomePod self-recovery after an AirPlay HAL overload **paired** with a significant missing device cycle (256+ frames within 2 seconds). The 2026-11-01 diagnostic trace captured an overload and a 448-frame gap at 12:04:58, followed by a successful user-initiated off/on restart. Source PCM underruns, output underruns and excessive render CPU were not present.
- Instead of leaving a possibly damaged audio path active, a correlated severe event triggers the existing safe fallback (unmute native playback) and bounded reconnection of the affected HomePod output and per-app taps. Single ordinary gaps, uncorrelated overloads and the first 8 seconds of session startup do not trigger recovery. Per-device cooldown allows at most three recoveries within 10 minutes, at least 120 seconds apart.
- Diagnostics now distinguish automatic recovery from suppressed recovery. Tested with synthetic HAL events; actual listening and recurrence validation on HomePod remain outstanding. The physical AirPlay receiver and network cannot be fixed by AOM.

## 3.4.1 (2026-11-01)

- HomePod/AirPlay: smooth dropout boundaries across incoming audio callbacks using a 128-frame lookahead; process large capture blocks in bounded chunks without losing trailing samples; reset softener state when routes or sample rates change. This mitigates source discontinuities, not device or network IO overloads.
- Homebrew: expose a visible System Tools toolbar entry, make the manager discoverable from Workspace search, and add a post-install recheck action.
- Verified local debug build and 130 targeted tests (0 failures). Actual HomePod listening validation remains outstanding.

## 3.4.0 (2026-11-01)

A UI overhaul on a spec with 159 new references (docs/design-3.4.0.md, #96–#254: HIG pages, WWDC23–26 sessions, 38 Mac apps and Apple's own apps), four new Productivity pages (Folder Rules, Text Actions, Files, Focus), Screen Ruler, Click Hints, a larger ⌘K palette with a window switcher and link rules, per-app input sources, 23 more System Tools, microphone mute, a SoundSource-style mixer, 25 defect fixes and HomePod dropout work. Eleven branches were merged into one release; nothing was tried on a real trackpad, in the user's other apps or by listening to the HomePod.

Tests: each branch ran its new test classes and re-ran only the tests that failed (all green in their logs, aom-335-kit). After the merge only the failing, changed and merge-affected tests were run: BackupScopeTests, N333PreferenceResetTests, StatusMenuLayoutTests, FolderRulesStoreTests, the Focus classes, two AuditFixTests, one ScreenCaptureTests, two System Tools catalog tests and the What's New test (43 tests, 0 failures); then ClickHintsModuleTests, HomePodCrackle340Tests and the two IO-size tests (17, 0 failures); then PaletteLinkRouterTests after the new default rules (5, 0 failures). Tests that had passed were not re-run.

### Main window and Workspace

- Sidebar: Tools, Productivity and Activity sections that fold, Back and Forward (⌘[ ⌘]), badges for attention and a running Focus session, a context menu on every row, and the last page restored at launch.
- Workspace: Tools and Productivity tile groups with live counts, ten quick actions (Measure Screen, Drop Shelf, Focus Session, Mute Microphone and Window Switcher are new) that can be reordered, and View › Customize Workspace… to hide sections, with Undo.
- Module kit for the new pages: list and detail with an inspector, condition rows, token fields, path rows, status headers, live logs, toasts with tone and Undo, tips and a HUD layout. Pages, Settings and panels follow the spec's 3.4 rules (docs/pages-3.4.0.md lists the 93 page items).
- The clipboard shelf and its preview keep Paste's layout (coloured card headers, the preview above the card) and one click on the title renames an item, also in the detached preview.

### New pages

- **Folder Rules** (Hazel, Clop, Rapidmg): rules per folder with conditions (name, extension, kind, dates, size, download site, tags) and actions (move or copy with subfolders, rename, tags and labels, Trash, ZIP and unZIP, optimize images, install apps from disk images, open, notify, run an automation or a Shortcut). Rules start off, show what they would do first, ask before destructive actions and can be undone. Install Disk Image… is also in the status menu and System Tools (docs/folder-rules-3.4.0.md).
- **Text Actions** (PopClip): a bar over selected text in any app with copy, cut, paste, search, open link, email, look up, Papago or Google translation, calculate, pin to clipboard and transforms; off by default, never in password fields or excluded apps (docs/text-actions-3.4.0.md).
- **Files** (Default Folder X, Dropover, Yoink): a panel beside Open and Save dialogs with Finder windows, favourites (⌘⌥1–9), recent folders and the clipboard's path; a Drop Shelf opened by shaking the pointer or pressing ⇧ while dragging files; the newest downloads and screenshots (docs/files-3.4.0.md).
- **Focus** (Session, Quitter): focus and break timers with a menu bar countdown and a log, hiding distracting apps, hiding or quitting idle apps with a memory saver for 8 GB Macs, and eye and stand-up reminders (docs/focus-3.4.0.md).

### More tools

- **Screen Ruler** (PixelSnap): ⇧⌘7 measures distances, sizes and colours on a still of every display, in points or pixels (docs/screen-ruler-3.4.0.md).
- **Click Hints** (Homerow, Shortcat): ⇧⌘Space puts one- or two-letter labels on the front window's buttons, links and fields; typing them clicks. Settings are in Text Actions › Click Hints (docs/click-hints-3.4.0.md).
- **⌘K palette**: calculator and unit conversion, quicklinks, the front app's menus, Safari and Chrome bookmarks, Copy Link to Current Item, recent files; a window switcher with thumbnails (AltTab, no default key); hold ⌘ for the front app's shortcuts (KeyClu, off by default, Settings › Shortcuts › Shortcut sheet) (docs/palette-3.4.0.md).
- **Link rules** (Velja, Choosy): Settings › General › Links. Once All of MacOS is the default browser, links lose utm_*, fbclid, gclid, si and igshid, Figma, Zoom and Notion links open in their apps, rules pick the browser (uos.ac.kr → Safari, github.com and localhost → Chrome) and ⌥-click shows a browser menu. Making AOM the default browser keeps the previous browser for other links. Off until turned on.
- **Input sources per app** (Input Source Pro): Settings › General › Input sources switches the keyboard when an app comes to the front (Terminal in English, KakaoTalk in Korean) and can bring back the source each other app used last (docs/input-sources-3.4.0.md).
- **System Tools** (23 new, 127 in all, 126 on this Mac): Homebrew (outdated, upgrade, installed, services, search, clean up, doctor), VPN and Tailscale, ten PDF page tools, Metal HUD, an opt-in Open-Meteo weather card, Install Disk Image…; the uninstaller review groups what an app left in ~/Library and checks only bundle-ID matches (docs/system-tools-3.4.0.md).
- **Audio**: microphone mute in every app with a shortcut, a HUD, a menu bar icon while muted, push to talk and mute when chosen apps open; the App Audio mixer lists apps the way SoundSource does.

### Fixes (docs/release-3.4.0-fixes.md)

- 25 defects, among them: abbreviations no longer act while AOM is paused; modifiers no longer stay held after macOS turns the keyboard or mouse tap off, or when one side of ⌘ ⇧ ⌥ ⌃ is released; a shortcut that switches apps no longer leaks autorepeat; Mission Control ✕ buttons respect Pause and the W/⇧W/M/H keys work without the buttons; the clipboard poller slows down while history is off; an unreadable automations file is kept before any fallback and older backups are found; unchanged launches keep older backups; Reset and Restore reach suppression rules, clipboard preferences and variables at once; Apple Events failures say what to allow (also for Restart, Shut Down and Login Items in System Tools).
- The Reset All Preferences menu command now says to quit and reopen, as Settings › Data does. Pasting from the shelf yields activation to the target app (macOS 14 cooperative activation).
- Backups and Reset Preferences cover every new setting; list widths, the inspector, folded sidebar sections and the last page are window layout, and recent tools and the remembered input sources are usage history.

### HomePod (docs/homepod-crackle-3.4.0.md)

- A dropout in an app's own audio (a run of exact zeros up to 85 ms) is faded out and back in over 2 ms instead of playing two hard edges, on AirPlay routes only.
- The PCM queues, work buffers and the resampling kernel are wired in memory (`mlock`), so the audio threads never wait for paged-out memory.
- The HomePod's IO size is requested at most twice per output, then left alone; each request is logged. New diagnostics counters: softenedDropouts, wiredKilobytes, wireFailures.
- Not changed: the HomePod's fixed 128-frame IO and device-wide overloads; not listened to.

### Default changes

- New global shortcuts: ⇧⌘7 Measure Screen and ⇧⌘Space Click with Keyboard (free on this Mac; ⇧⌘Space is VS Code's Trigger Parameter Hints). Change or clear them in Settings › Shortcuts › Productivity.
- AOM declares the http and https URL types so it can be chosen as the default browser; nothing changes until it is.

## 3.3.8 (2026-10-31)

An L-shaped swipe in one touch takes the top corner. docs/window-snap-3.3.8.md has the cause and the updated rows. Nothing was tried on a real trackpad.

Tests: only the new class and the class whose expectations changed were run: N338LShapeTopCornerTests (10 new, including 300 seeded random L strokes) and N337SwishUpMaximizeTests (13): 23 tests, 0 failures. Other recognizer test classes were not re-run (they passed before; the user's rule is not to re-run passing tests).

### Swish title bar

- In one touch, left then up takes the top-left quarter and right then up the top-right, as one smooth turn or with a rest at the corner, from anywhere (also a maximized window). The tooltip shows "↑ Top Left" / "↑ Top Right" during the up leg and never Maximize.
- Cause in 3.3.7: an up leg leaning back over the start re-picked the axis as a plain up (which maximizes), and a rest at the corner committed the half and started a new up (which maximizes); a short up after a long sideways leg stayed the half.
- Unchanged: a swipe up that starts a touch maximizes from every place; up after a vertical motion in the same touch maximizes; a second touch is never an L; no gesture reaches the top or bottom half. ⇧ with an L gives the corner; ⌥, ⌘ and tap and hold are unchanged.

## 3.3.7 (2026-10-30)

Title-bar gestures rebuilt on the user's two rules, checked against DeepSeek's static analysis of Swish 1.13.3 (Oracle report swish-1.13.3-rea-20261027) and the Swish 1.13.2 help strings. docs/window-snap-3.3.7.md has the full gesture table and what matches Swish or differs on purpose. Nothing was tried on a real trackpad.

Tests: only the new class and the classes whose expectations changed were run: N337SwishUpMaximizeTests (13 new), N334SwipeUpMaximizeTests, N335SwishParityTests, TitleBarSnapTests, SwishSnapGridTests, ReviewFixes332Tests: 154 tests, 0 failures.

### Swish title bar (new defaults)

- A plain two-finger swipe up always maximizes: from a free or centred window, a half, any quarter (bottom-right ↑ is maximize, no longer top-right), a third, a sixth or a ninth, at any length, also as a later motion in the same touch. A maximized window stays maximized. ⇧ ↑ still almost-maximizes.
- No title-bar gesture snaps to the top or bottom half: the double swipes (in one touch and within 0.5 s), their "↑↑/↓↓" tooltips, top half ↓, a bottom quarter ↓ and a bottom sixth ↓ growing into a half are gone; those swipes down put the window back to its size from before the snap.
- Top quarters come from ↖ ↗ diagonals or L-shapes. The upper sixths (3 × 2) and upper and middle ninths (3 × 3) are no longer reached by a swipe.
- Unchanged: sideways halves and thirds, ↓ from a half to its bottom quarter, ↓ from a top quarter to the bottom quarter, your Down action (Center), modifiers, tap and hold, pinches, double tap, multi-motion. The top and bottom half layouts stay for presets, menus, actions and snap zones.

## 3.3.6 (2026-10-30)

An Apple-style redesign of every page, built on a spec with 95 references from the Human Interface Guidelines, WWDC sessions, Apple sample code and Apple's own Mac apps (docs/design-3.3.6.md). System Tools drops Text & Developer and grows to 104 tools in 13 groups (docs/system-tools-3.3.6.md). The toggles and system-changing tools were not run against the real system.

Tests: only new and changed tests were run; tests that had passed were not re-run. SystemTools336Tests (24 new) and SystemTools335Tests (23, text cases removed): 47 tests, 0 failures. InsightsActivityTests (3 new): 0 failures.

### Design system and shell

- Text uses the macOS text styles again: body 13 pt, section titles Headline, page sentences Title 3, the Workspace sentence Title 2, figures 22 pt. No fixed 11–12 pt text.
- Regular controls by default; the page-wide small controls, the small sidebar rows and the custom toolbar title from 3.3.5 are gone (system sidebar size and system title).
- 8 pt rhythm: 24 pt margins and section gaps, 16 pt card padding, 12 pt tile gaps, 36/48 pt rows, 28 pt icon hit areas, squircle badges (32 pt tiles, 40 pt headers).

### Workspace

- A status header with a 40 pt squircle and one primary action; setup as a card with three step columns; 44 pt attention rows.
- Module tiles (104 pt) with the name, status, control and a large live count; off modules are grey.
- Quick-action launch tiles in the module colours.
- An overview row that fills the window: Recent activity, Today (actions, captures and copies with a 7-day chart) and This Mac (CPU, memory, disk, battery).

### Pages

- Automation: squircle input card and first-run choices, two-line step cards, a larger action picker.
- Window Tiling: readable layout gallery, two-line rows, wider side column. Capture: mode strip like the screenshot toolbar, four cards a row. Clipboard: roomier rows, bars, preview and cards. Audio: regular sliders, three-row Headphone EQ.
- Insights: a Swift Charts bar chart of runs per day (per hour for the last 24 hours).
- Settings: body-size text, regular controls, title over description rows. ⌘K palette with 40 pt rows; wider What's New and tour.

### System Tools (104)

- Removed: Text & Developer (Format JSON, Base64, URL Encode, Change Case, Clean Up Text, Count Words, New UUID, Unix Time, Pick Color, Hash Text). Saved favorites and recents of removed tools are dropped silently.
- New groups: Display & Sound (resolution and refresh rate, brightness, wallpaper, reduce transparency/motion state, sound output and input, volume, alert volume, startup sound), Battery & Energy (battery details, sleep timer, stay awake while an app runs, what keeps the Mac awake), Apps & Processes (force quit, top CPU, top memory, relaunch, login items, reset window state), Disk & Storage (eject all or one disk, verify the startup disk, Time Machine back up now and status, local snapshots), System Info (about this Mac, serial number, last restart and wake, open a Settings pane).
- Also new: Low Power Mode and Hide Menu Bar toggles; Library folder, Copy Finder Path, New Text File Here and Terminal Here; Find Duplicates and Folder Sizes; Wi-Fi details, public IP (only on click), ping, DNS servers, renew DHCP, listening ports, AirDrop and Bluetooth settings.
- The page has This Mac gauges, Control Center–style toggle tiles and titled sections.

## 3.3.5 (2026-10-30)

System Tools grows from 12 to 69 tools, Swish's double swipes and a cancellable swipe on title bars, and a compact main window (12 pt text). Benchmarks, the tool list and what each tool runs: docs/system-tools-3.3.5.md; gestures: docs/window-snap-3.3.5.md. Nothing below was tried on a real trackpad, and the toggles, power, maintenance and cleanup tools were not run against the real system.

Tests: only new and changed tests were run; tests that had passed were not re-run. 29 new System Tools tests (SystemTools335Tests) and 16 new title-bar tests (N335SwishParityTests) with the 5 existing tests whose expectations changed, 0 failures. The Swish run also included 5 existing classes that call the changed recognizer and queue directly (214 tests in that run, 0 failures).

### System Tools (57 new)

- Groups: Quick Toggles, Power & Session, Finder & Dock, Screenshots, Maintenance, Cleanup, Files, PDF & Media, Text & Developer, Network. Benchmarked on One Switch, Raycast system commands, OnyX, TinkerTool, Stats/iStat Menus, AppCleaner/Pearcleaner, DevUtils and Boop.
- Toggles show their live state: Dark Mode, Keep Awake (durations), Hidden Files, Desktop Icons, Dock Auto-Hide, Wi-Fi, Mute Sound, Mute Microphone, Lock Keyboard (for cleaning, ends by itself), Finder extensions/path bar/status bar/full path, Dock open-apps-only/instant/recents, screenshot shadow, format and folder. Bluetooth Device connects paired devices; Focus runs your "Toggle Focus" shortcut and says its state can't be read.
- Power & Session: Lock Screen, Sleep, Sleep Displays, Screen Saver, Restart, Shut Down, Log Out, Quit All Apps (each session-ending one asks first), Hide Other Apps, Eject All Disks.
- Maintenance: Restart Menu Bar, Rebuild Open With (Launch Services), Reindex Spotlight and Purge Disk Cache (administrator), Clear Font Caches.
- Cleanup: Uninstall App with its ~/Library leftovers, Large Files, Old Downloads, Xcode Junk; each shows a checklist with sizes and only moves to the Trash.
- Files: Batch Rename, Lock Files, Hide Files, What's Using a File, File SHA-256. Text & Developer (clipboard): Format JSON, Base64, URL Encode, Change Case, Clean Up Text, Count Words, New UUID, Unix Time, Pick Color, Hash Text. Network: Speed Test (networkQuality), What's Using a Port (lsof), Copy IP Address.
- The page has a live status strip (CPU, memory and pressure, free disk, battery with health and cycles, uptime, thermal state, local IP), Favorites (right-click a tile), Recent, the last result under the title, and search over names, groups, keywords and descriptions.
- Skipped because they need private frameworks or a privileged helper: Night Shift, Bluetooth power, battery charge limit, fan and sensor readings.

### Swish title bar (new defaults)

- A swipe down on a free window is your Down action (Minimize or Center) at any length; on a maximized window it restores at any length. Long or quick swipes no longer take the bottom half.
- Swish's double swipe: swipe up or down, rest until the trackpad taps, and swipe the same way again for the top or bottom half, in one touch. The first motion is never applied (no maximize, centre or minimize first). Lifting and swiping down again within 0.5 s after a centre or restore also takes the bottom half, as 3.3.4 did for up.
- Taking a swipe back to where it started cancels it; swiping out again past the engage distance picks the new place.
- Unsnap (swipe down, double tap, menu-bar double tap) keeps the window whole on a display (Swish's "Avoid cropping").
- The rest haptic plays only when something would happen; double swipes show two arrows in the tooltip.

### Main window

- Fixed type scale: body 12 pt, captions 11, section titles 12 semibold, page sentences 15, page headers 13; rows 22/26/34 pt, tiles 52 pt, smaller icons, padding and radii; small controls on every page and in Settings.
- Shell: smaller sidebar (12 pt, narrower), a 13 pt toolbar title on macOS 26 and later.
- Workspace: a one-line status with real counts, a slim setup strip with progress, two-line module tiles, compact attention rows, chips and recent activity.
- Pages: one-line Automation editor header, "When" card and steps; denser Window Tiling; six capture thumbnails a row; one-line Clipboard library rows; one-row Headphone EQ; two-line Insights figures; one-line Settings, Shortcuts and Permissions rows; compact empty states; denser palette, What's New and tour.

## 3.3.4 (2026-10-30)

Fixes for the 3.3.3 re-audit of 2026-10-30 (N333-01 to N333-08), a title-bar swipe up that took the top half instead of maximizing, the HomePod crackle in boosted passages, and a denser main window. docs/release-3.3.4-audit-resolution.md maps every re-audit ID to its commit and tests; docs/window-snap-3.3.4.md and the 3.3.4 addendum of docs/airplay-crackle-3.3.2.md have the details. Nothing below was tried on a real trackpad or listened to on a HomePod.

Tests: only the tests that had failed and the new or changed ones were run; tests that had passed were not re-run. The re-audit's independent tests (copied verbatim): the 4 that failed on 3.3.3 pass. Runs: 71 tests (those 4 and 67 new N333 tests), 22 (20 new swipe-up tests and the 2 existing tests whose expectations changed) and 6 new AirPlay gain-staging tests, 0 failures, 0 skipped. The audio work also re-ran 9 existing tests that pin Magic Boost's Music reference output, because the change touches it; all passed.

### Re-audit fixes

- Fixed (N333-01, P1): MCP `read_item`, search and `copy_to_clipboard` withhold credentials under quoted keys (`{"password": "…"}`, YAML `'token': '…'`, TOML, escaped JSON inside strings, camelCase names such as `accessToken`), and JSON up to 2 MiB is also read key by key. Placeholders (`***`, `<redacted>`, `null`) and schemas stay readable.
- Fixed (N333-02, P1): the Audio Unit effect hand-off uses hazard pointers, so the render thread never adopts a host a control thread has released (forced interleavings in tests).
- Fixed (N333-03): a suggestion request, the model look and the paste log ask the privacy decision again when their work lands; an app excluded, secure input turned on or the feature turned off meanwhile gets `[]`.
- Fixed (N333-04): only a successful continuous write (MIDI, pressure, scroll bindings) counts as written, a failed one is retried once, and system volume is cached per output device.
- Fixed (N333-05): tab detach stops when the tab cannot be selected and re-checks the tab and its window right before Move Tab to New Window.
- Fixed (N333-06): a snap that lands after a pause, a lock or a target change keeps its history but runs no haptic, activation, pointer move or queued motion; `bringForward` checks the pause itself.
- Fixed (N333-07, B05): Reset Preferences resets every AOM preference (`PreferenceResetRegistry`) and its alert says what is kept.
- Fixed (N333-08, B07): your two-finger triggers stay quiet on touches the Dock, menu-bar and Mission Control gestures own.

### Swish title bar

- A swipe up maximizes at any length or speed, through the lift slide and a multi-motion pause; with ⇧ it almost-maximizes. The longer-swipe tier no longer applies to up, so the preview, tooltip and haptic say Maximize throughout.
- A large free window flush with a corner or an edge is no longer read as the quarter or half it only overflows when you swipe up (that reading made a top half or a top quarter); down and diagonal swipes keep it.
- The top half is Swish's double swipe up: swipe up again on the maximized window within 0.5 s (`SwishSnap.doubleSwipeWindow`).

### HomePod / AirPlay

- AirPlay outputs run Magic Boost → a 10 ms lookahead leveler → the −1 dBTP limiter. Boosted clicks and consonants made the 1.3 ms limiter take 5–8 dB in runs (the live log matched the "10 s" crackle); now the limiter stays at 0 dB on the test material and the distortion residual is 6–8 dB lower. AirPlay latency grows by 10.7 ms; local outputs are unchanged.
- Magic Boost no longer lifts near-silent audio (under −60 dBFS) by up to +34 dB over 10 s.
- Limiter and leveler events carry the input peak, the apps' summed peak and the other stage's reduction.

### Main window

- Type: no 26 pt hero; page and hero sentences 15–17 pt semibold, section titles 13 pt semibold, tile values 13 pt.
- Density: page margin 16, section gap 20, card padding 12, tile gap 8, rows 32/40/44 pt; the Workspace hero is one or two lines (about 48–63 pt), module tiles 76 pt in System Settings' row layout, Needs attention and Recent activity rows 32 pt, compact quick actions.
- Window Tiling: the switches are the first rows of their sections, one footer instead of five, one ⓘ per section, fewer restating details, Snap Zones, Saved Windows and Always on Top sheets with one header pattern.
- Capture and Clipboard: one-line capture cards and filter row, one settings sheet with Done at the top, no row symbols in capture settings, sentence case, two footers in clipboard settings.
- Audio, System Tools, Insights: one-line device rows with 20 pt glyphs, aligned value and label columns, no per-band EQ reset links, one System Tools card of row-height tiles, Insights without empty "—" details.
- Settings, ⌘K palette, What's New, tour: Settings rows use the page geometry and names (with the old names still searchable), one value-label width, smaller palette search row, What's New sized to its content, the tour lists all six tools.

### Not done / needs hardware check

- Not done: sanitizer (ASan/TSan) runs for N333-02; withdrawing suggestions already shown when the policy changes later; arbitration when a user trigger ran before a utility gesture in the same touch; the HAL's 128-frame gaps on the HomePod; unused `TriggerListPanel` code.
- Needs a hardware check: swipe up and the double swipe on a real trackpad; tab detach in Finder, Preview and Safari with Korean and Japanese menus; the Dock and menu-bar trigger ownership; 20 minutes per state on the HomePod with diagnostics on; the denser layout at the 980 pt minimum window width.

## 3.3.3 (2026-10-30)

Fixes for the three 3.3.2 audit reports of 2026-10-29 (the main report, the Swish REA comparison, and the Swish deep report with its CleanShot X, BetterTouchTool and Paste appendix), and a redesign of the main window. docs/release-3.3.3-audit-resolution.md maps every audit ID to its fix or says why it is open; docs/window-snap-3.3.3.md has the gesture details. Backups cover every new setting; the audio diagnostics reset request and the recording camera and microphone stay out on purpose. Nothing below was tried on a real trackpad, MIDI controller, HomePod or in a real recording; the last section lists what still needs that.

Tests: the full suite ran once on the integrated tree: 1,614 tests, 3 skipped (environment-dependent), 1 failure. The failing case (`TitleBarSnapTests.testMovingToANewZoneKeepsTheGestureAlive`) assumed one gesture per touch; it now pins the multi-motion pause off and passed when re-run alone. Tests that had passed were not re-run.

### UI redesign

- One token file (`AOMTokens.swift`, 4 pt grid) and one opaque card, section, row, page header, notice and status pill for every page. Liquid Glass only on the toolbar, sidebar, ⌘K palette and floating chrome (macOS 26+, material before), following Reduce Transparency, Increase Contrast and Reduce Motion.
- Workspace: a hero with running, paused, blocked and setup states, Needs attention, module tiles with their main switch, quick actions, recent activity and a first-run checklist.
- Sidebar: search at the top, no footer switch; new Controls › Pause AOM / Resume AOM and Window › Diagnostics Console / Touch Visualizer commands.
- Window Tiling: the Trackpad Gestures card is now seven sections (Title-bar snap, Gestures, Modifiers, Grid & layout, Keyboard, Dock & menu bar, Advanced) with captions moved into ⓘ; every setting is kept.
- Automation shows a notice when Accessibility or Input Monitoring is missing or AOM is paused, and a new empty state. Audio has the App Audio switch in its header. Settings has section titles above cards and groups General's loose rows under Mission Control, Title-Bar Snap, Title-Bar Gestures and Dock & Menu Bar. System Tools has a page header with the tool count. What's New uses the same sections, badges and pills.

### Swish title bar

- Multi-motion (F01, X01–X03): rest 0.25 s on a swipe or pinch (a haptic marks the lock), then move again to start the next gesture in the same touch. Lifting commits as before, a 2 s rest cancels only the locked gesture, and up to 4 motions queue and apply in order to the same window (`AOMTitleBarSnapMotionPause`; 0 turns it off).
- Tabs (F02, G11, G12): pinch in on a tab to close it (its close button, Chromium's close action, else ⌘W to that app while the tab is selected; never the window). Tap and hold a native or Safari tab, then lift, to move it to a new window, which is then chained. Close and detach in AppKit window tabs and Safari; close only in Chrome, Brave, Vivaldi, Arc, Dia, Orion, Xcode, VS Code and UPDF; nothing in Edge, Figma and Craft. Firefox exposes no tabs, so a pinch there still closes the window (`AOMTitleBarSnapTabs`, on).
- Start areas (F04, X05): the hit-test reaches tab bars under toolbars; with Super anywhere on (`AOMTitleBarSnapSuperAnywhere`, off), holding the Super key starts a gesture anywhere on a window.
- Modifier roles (F05, X20–X22): Super, General, Screen, Secondary and Tertiary can be reassigned; clashes are refused and Restore Modifiers puts back fn, ⌥, ⌘, ⇧, ⌃. ⇧ swipes use the 3 × 2 grid (up: almost maximize), ⌃ swipes the 3 × 3 grid.
- Keyboard (F05, X13, X24–X26): ⌃⌥⌘ + a direction moves to the display that way, ⌃⌥⇧ uses the 3 × 2 grid, a center key (Esc, ⌫ or ↩; `AOMTitleBarSnapHotkeyCenter`) centres or restores, and ,AOE (Dvorak) joins the key schemes. Esc cancels a gesture on show while AOM's keyboard tap is installed. The hotkeys stay off in secure text fields.
- Native tiling (F06, X31, X32): optional macOS tiling for halves, quarters and Fill where the app has Window › Move & Resize (macOS 15+); the system's tiling options are read, never written (`AOMTitleBarSnapNativeTiling`, off).
- External display timeout 0.5–10 s, 0 = no re-snap (X38, `AOMTitleBarSnapResnapDelay`). Hold ⇧ while dragging to keep a snapped window's size (X35). A tooltip by the pointer names where the window goes (X43, `AOMTitleBarSnapTooltip`, on).
- `TitleBarWindowSnap.beginChain(window:pid:reason:)`: a chained window takes title-bar gestures wherever the pointer is, for the rest of the touch and 3 s after it lifts.
- Fixed (S03, B04): re-snapping, resizing neighbours and drag to unsnap skip windows of apps paused in AOM, and stop when AOM is paused mid-way.
- Fixed (S05): delayed full-screen steps check the pause, the screen lock and the app again before they run.

### Dock & menu bar

- Fixed (S01, B01): the Dock pinch to quit checks the target app's pause, the global pause and the screen lock right before the quit request, and never targets AOM. The shared quit request (`politeQuit`) refuses AOM and paused apps for every caller.
- Fixed (S02, B02): a third or fourth finger spends the touch until every finger lifts. A 2→3→2 touch no longer pinches, swipes, taps or holds, and a pinch still waiting is taken back; a regression test replays the audit probe's frames.
- Fixed (S04): menu-bar swipe up checks each window's app pause right before each Accessibility write.
- Fixed (S05): delayed Dock and menu-bar work (the wait for a second pinch, ⌘N after the activation, scroll to top, the app-switcher watchdog, each window move) re-checks the pause, the lock and the target when it runs.
- Fixed (S06): menu-bar swipe up restores every window minimized on that display, not only the ones AOM minimized (twice or ⇧: every display), AOM's newest first. Skipped and failed windows stay remembered, and the HUD reports partial results.
- Fixed (B03, B06): Dock ⇧ double tap no longer hides apps AOM is paused for, and Dock and menu-bar HUD lines follow the On-screen HUD setting.
- Dock double pinch (F03, G25, G26): pinch in twice on an icon to minimize all the app's windows, out twice to bring them back (`AOMDockDoublePinch`, on). A single pinch then waits 0.35 s for a second one and acts when the fingers lift. A window a Dock gesture brings forward is chained to the title-bar snap (G29, G30).
- Menu bar (F04, X08, X09): the empty area, the app's own menu, other menu titles and status items are told apart, and menu titles and status items keep their clicks. Options: Dock gestures on the app's menu (`AOMAppMenuGestures`), a two-finger tap that scrolls the front window to the top (`AOMMenuBarScrollToTop`, G02), and the macOS ⌘-Tab switcher for tap, hold and scroll (`AOMMenuBarSwitcher`, G03; the default stays AOM's window switcher).
- Mission Control and App Exposé (X07): optional gestures on a thumbnail, pinch in to close the window (twice: quit its app) and swipe down to minimize it (`AOMMissionControlGestures`, off). The ✕ buttons and W/⇧W/M/H read thumbnails from WindowManager on macOS 27 (from the Dock before) and act only on the matching window; ⇧W closes the app's windows and no longer asks the process that draws Mission Control to quit. `AOMMissionControlHotkeys` is read live.
- A second trackpad takes over cleanly from one that went quiet with spent fingers.

### Clipboard privacy & Paste

- Fixed (PA-01, PASTE-32): excluded apps are never read through Accessibility, the optional screen model or its OCR for suggestions. They get no suggestions, and their items and paste history never feed the ranker (shelf, MCP `get_suggestions`, paste log). Capture uses the same trimmed, case-insensitive test.
- Fixed (PA-02, PASTE-33): password fields and secure keyboard entry get no suggestions, no model look and no paste-log entries, and a secret is never suggested.
- Fixed (PA-03, PASTE-35): MCP secret blocking scans every representation (UTF-8 and UTF-16 text, RTF, RTFD, HTML, URLs, file URLs, titles, image text, legacy types) at any length, after decoding percent-encoding, HTML character references, zero-width and full-width characters. `read_item` re-checks its whole reply, content searches never match hidden items, and Automation MCP hides credentials in trigger and menu definitions.
- Fixed (PA-04, PASTE-36): the classification cache key hashes the whole content, so a same-length edit in the middle reclassifies the item.
- Link cards (PASTE-16): opt-in page title, site name and image, under private web previews (`AOMClipboardLinkCards`, off). An ephemeral session with byte caps, one request per page per session, and never for secret-looking, local-network or numeric-host links.
- Image text (PASTE-11): OCR keeps its line boxes, matches are highlighted in cards and previews, and a region dragged in a preview can be read or copied as text or image.
- Paste semantics (PASTE-13, PASTE-22, PASTE-23): a pinboard can be deleted with its items (undoable); an optional one-pinboard-per-item mode, where ⌥-drag copies; searching from a pinboard covers every list (on; optional); new search operators `pinboard:`, `is:pinned`/`is:unpinned`, `on:`, relative dates (7d, 2w, 3m, 1y) and plural type names; MCP `delete_pinboard` gains `delete_items`. Keep History offers 1 Year and Forever; shortening retention or storage asks first, and Undo restores only that limit.

### BTT import

- Import Preset reads plain `.bttpreset` files and copied triggers, one or many (BTT-이식, BTT-50, BTT-51): all 152 trackpad catalog IDs (95 mapped, 6 of them approximately), keyboard shortcuts with left/right modifiers, key phases and hold times, key sequences, normal-mouse buttons, clicks, scrolls and drags, named triggers and 38 Other triggers, with about 180 documented action IDs. Compressed presets are refused with an export hint. Limits: 8 MB, 2,000 triggers, 64 actions per trigger.
- Imported triggers keep their BTT names, notes, app scope and enabled state. Approximate matches arrive disabled with their reasons in the notes, dropped steps stay as disabled placeholders in place, and IF/ELSE/Repeat skip the whole trigger.
- A report in three groups (Imported, Mapped Approximately, Skipped) names each trigger's BTT name, class and ID, what it became, and why.
- Security: AppleScript, JavaScript, shell commands, Shortcuts, runnable files and custom URL schemes arrive disabled and flagged for review. Every value is type- and range-checked, and malformed JSON is rejected without crashing (seeded mutation tests).
- The Import Preset panel offers `.bttpreset` files.

### MIDI & value bindings

- Fixed (BTT-입력, BTT-21): MIDI input decoded only 0x80/0x90/0xB0. It now decodes every channel-voice message, keeps running status across packets, skips SysEx and system-common data, and ignores realtime bytes inside a message.
- MIDI trigger types Pitch Bend (14-bit), Program Change, Channel Pressure and Poly Pressure, with "any" note, controller or program.
- Continuous value bindings (BTT-07): MIDI CC, Pitch Bend, Channel and Poly Pressure, Force Touch pressure and Scroll Up/Down with a modifier set the system volume, an app's volume (macOS 14.2+) or the display brightness through an input range, inversion, curve and output range, with an optional hold-peak. At most 30 writes per second per target, on their own queue; app scope, activation groups, the master switch and pauses apply.
- Force Touch stage 1 and stage 2 triggers with hysteresis (BTT-06; `AOMForceTouchStageHysteresis`, 0.1).
- Slider widgets in floating menus, bound to a continuous target.

### Recording

- Video backgrounds (CS-45): a colour, 8 gradients, a picture or the desktop picture, with padding, rounded corners and a shadow, laid out on the output canvas so 16:9, 4:3 (new), 1:1 and 9:16 fill with the background. Live preview; MP4 and GIF exports render it. Older projects keep their backdrop until edited.
- Click marks (CS-39): ring, filled circle or double ring, separate left- and right-click colours (a ⌃-click counts as right), size, and 0.2–2 s duration. Old projects keep the blue ring.
- Fixed (CS-38): once set, Show Cursor for recordings no longer depends on Show Mouse Clicks. New: editable pointer size and a cursor highlight, also over a pointer already in the video (`pointerInVideo` in the input track).
- Keystroke overlay: choose which modifiers make a shortcut (⌘ ⌃ ⌥ by default; ⇧ optional). Presentation renders, trims and the first Edit Recording session use the recording's click, pointer, highlight and keystroke options.
- Optional "Hide desktop icons while recording" (Finder's CreateDesktop), journaled and restored on stop, cancel, a failed start or restart, and at the next launch after a crash.
- Do Not Disturb (part of CS-37): the end Shortcut is journaled and runs at the next launch if AOM quit mid-recording.
- GIF (part of CS-49): frames of 480–1280 px (960 by default), loop or play once. Also "Scale Retina videos to 1x", and a camera and microphone choice that falls back to the default when the device is missing (the microphone still needs macOS 15).

### Annotation

- Text styles (CS-22): weight, any installed font family, alignment, a box, rounded box, pill or speech bubble behind the text, text, background and outline colours, outline width and shadow; presets Classic, Plain, Outline, Shadow, Label, Light Label, Pill and Speech Bubble. Saved in projects; text without the new fields renders exactly as in 3.3.2.
- Eraser (CS-23): X, with Object and Stroke modes and a size (`AOMAnnotationEraserMode`, `AOMAnnotationEraserSize`); one undo per drag.
- Image layers (CS-21): insert from a file (⌥⌘I, or Add as Layer in the ⌘I chooser), the clipboard (⌘V with an image, ⌥⌘V) or ⌥-drop; move, resize (⇧ keeps the ratio) and rotate (⇧ snaps to 15°); Arrange with ⇧⌘] ⌘] ⌘[ ⇧⌘[. Stored as PNG in the project; blur, pixelate and secure blur over a layer hide its pixels.
- Fixed: arrows and lines follow the drag (they were always drawn from top left to bottom right); objects saved before 3.3.3 keep their course. Several spotlights share one dimmed layer instead of dimming each other.
- Crop ratios add Original, 3:2, 21:9, 9:16, 3:4, 2:3 and 4:5, with the largest centred area. Text boxes grow with their lines, and ⌥↩ adds a line.

### Audio

- HomePod / AirPlay at 128-frame IO (A01): after a skipped HAL cycle the bridge fades back in over 5 ms instead of resuming mid-waveform. coreaudiod reports those gaps as HAL safety violations; AOM's own callback measured about 20 µs of the 2.7 ms cycle. Callback cost, the device's overload notices and its IO cycle usage are now in diagnostics, and the drift loop no longer aliases the mix-block rhythm at 128-frame IO.
- Output moves (A02): one consumer at a time. The old output fades out, the new one continues with the next sample and fades in, nothing is pulled twice, and the DSP state passes over intact.
- Diagnostics (A03): audio-health.json keeps the last 200 events with wall-clock times (cycle gaps, trims, underruns, limiter, late wakes, reconfigurations, device and route changes, taps, moves), recorded through lock-free realtime rings, and counters since the last reset that survive output and session re-creation (`AOMAudioDiagnosticsResetAt` requests a reset).
- Magic Boost presets (G01): Music (the 3.3.2 boost, sample for sample), Speech, Movie and Night, for the output and per app.
- Headphone EQ (G01): named curves assigned per output and run as a second 10-band stage that follows the output; AutoEQ ParametricEQ.txt files are fitted to the 10 bands.
- Audio Unit effect (G01): one installed v2 effect on every output's master chain, before Magic Boost and the limiter, made off the render thread and swapped with a 10 ms crossfade, with the generic editor.

### Not done / needs hardware check

Not done:
- Swish: moving a window or a Space from Mission Control (G01 of the deep report; macOS 27 ignores synthetic drags), minimized-window Dock tiles as an origin (X10), Super required for all gestures (X06) and on Dock icons, Include Screen Edges (X30), the portrait 3 × 2 axis swap (X28), live Resize Adjacent (X36), going back to the original display after a reconnect (X37), per-gesture switches (X19), the Active Event Listener (X18), Magic Mouse (X12, X47), Spaces hotkeys and key hold-and-release (X27), and Swish's double vertical swipe. Reset Preferences still misses the Swish settings (B05), and Dock/menu-bar gestures still do not coordinate with user two-finger triggers (B07).
- Clipboard: iCloud and other devices, shared pinboards, a device filter, iOS (PASTE-12, PASTE-38–40), Paste import (PASTE-41), file contents (PASTE-03), image bytes over MCP (PASTE-37), Quick Paste modifiers (PASTE-27); Forever is still bounded by the item and storage limits (PASTE-06); Base64 or split secrets are not decoded, and link cards have no DNS-rebinding guard.
- BTT: Magic Mouse, drawings, Touch Bar, Stream Deck, Notch Bar, MIDI and other device classes in imports, compressed presets, text-selection and power-mode triggers (BTT-34, BTT-35), Move Window to Desktop N (BTT-47), floating-menu submenus and search (BTT-29), continuous mouse-drag and gamepad values (BTT-16, BTT-23), keyboard backlight.
- Recording: following one window (CS-32), the microphone on macOS 14 (CS-33), mono and a level meter (CS-35), restoring the previous Focus (CS-37), a full-frame camera (CS-42), motion blur options (CS-46), GIF palette and length (CS-49).
- Audio: AUv3, per-output or chained effects and latency compensation; the HAL's 128-frame safety violations themselves; a reset button for the counters.

Needs a hardware check:
- Trackpad: the multi-motion lock, tab gestures per app (and detach with Korean and Japanese menus), Dock 2→3→2 and pinch-twice timing, a Dock gesture chained into a title-bar gesture, menu-bar parts on macOS 27, scroll to top, the held ⌘-Tab switcher, Mission Control on macOS 27 and 14–26, native tiling on macOS 15 and 26, the hotkeys in a password field.
- Clipboard: a Safari password field and Secure Keyboard Entry, an excluded app, link cards, image regions, pinboard delete and Undo, a real MCP client.
- A MIDI controller, Force Touch stages, and value bindings on built-in, USB and Bluetooth outputs and an external display.
- Recording: hidden desktop icons across a force quit, Focus recovery, backgrounds in MP4 and GIF exports, click colours, Retina 1x, camera and microphone choice, GIF play-once.
- HomePod: 20 minutes per state with diagnostics on, output switches during music, the Boost presets, an AutoEQ curve on real headphones, an Audio Unit on the HomePod.

## 3.3.2 (2026-10-29)

Swish parity for the trackpad title-bar snap, the HomePod / AirPlay crackle fixes, per-app balance, and the fixes from the release review of 2026-10-29. docs/window-snap-3.3.2.md and docs/airplay-crackle-3.3.2.md have the details. Not run on hardware: a real trackpad, and listening on a HomePod.

### N01: the AirPlay clock tests on throttled hosts

- The 3.3.1 host check classed a host with priority ceiling 63, timeshare priority 4 and ~200 ms wake-ups as normal, so the realtime-only checks ran and failed. `AirPlayHostDiagnosis` now reads darwin background, the priority ceiling, ordinary threads' priority and 2 ms timed-wait lateness on an ordinary thread; `AirPlayMixVerdict` passes a realtime mix thread anywhere, skips the realtime-only checks on a throttled host with its reasons, and fails a refused promotion on a host that allows realtime. Supply checks run everywhere.
- `scripts/run-tests.sh` runs the suite under `taskpolicy -a`, the policy the installed app runs under.

### HomePod / AirPlay crackle

- Both PCM queues resample with a Kaiser-windowed sinc and follow clock drift with a PI loop (±0.2 %), and every discontinuity is shaped: starts fade in, underruns and clears fade out, backlog trims crossfade, a full queue now clears instead of splicing, and the app chain runs its delay lines empty when a stream stops.
- The AirPlay output asks for 1024-frame IO (the device default of 128 frames overloaded the HAL), re-asks only while the device runs AOM smaller (backing off from 30 s to 10 minutes), applies format changes in place, and no longer restarts at all for a format notice that leaves its rate unchanged (a new rate is confirmed 250 ms later first).
  - Measured after installing 3.3.2: the HomePod used here accepts the request (status 0) but keeps 128-frame IO. Neither AOM nor a separate test process, through the device or the audio unit, gets more than 128. On that device the larger IO buffer does not apply; AOM logs it once and asks less and less often.
- The network bus limits at −1 dBTP (true peak, 4× oversampled detection) with a 150 ms release, for the receiver's lossy decoder; an app's Volume Overdrive switches to the same release on AirPlay in place, without a second limiter.
- App Nap guard on the mix clock (`.userInitiatedAllowingIdleSystemSleep` + `.latencyCritical`); tap membership changes wait for two syncs (browser helper processes came and went every second); one device list without the HomePod no longer stops its output (it goes only once the device is dead or missing for 1.5 s).
- AirPlay app queues start at their 80 ms target; removed sources fade out and are released off the render thread; adding a source allocates before taking the mix thread's lock; an output is not released while a source still fades.
- Diagnostics: `deviceCycleGaps`/`deviceGapFrames`, `deviceBufferFrames`, `reconfigurations`, `ignoredFormatNotices`, `tapRewrites`, trims, underruns and the mix clock's scheduling in audio-health.json; the host diagnosis and verdict in the test logs.

### Swish parity (title bar, Dock, menu bar)

- Y-axis fix: TouchPoint's y grows toward the top of the pad and 3.3.1 read it the other way, so vertical swipes ran backwards and a window at the top never reached a bottom quarter.
- Faster: the window under the pointer is looked up as two fingers land, a quick flick that engaged commits (it was taken for a tap), the immediate commit path applies writes at once, and a swipe that engages while the previous commit lands is applied when it lands.
- Chaining on the grid: halves, quarters, edges that grow a cell, an L or a diagonal for a quarter from anywhere, and (new) a longer swipe down from maximize to the bottom half. Grids 2 × 2 (default, no thirds), 3 × 2 (thirds and sixths) or 3 × 3 (ninths); almost maximize.
- Sensitivity (Quick by default, engaging after 4 % of the pad), Swish's 2 s hold-still cancel before or after a swipe engages (the preview fades over the last second), a still radius of 0.018.
- Pinch in closes the window (twice or after tap and hold: quits the app politely), pinch out toggles full screen (twice or ⌘: on the other display); two-finger double tap unsnaps or centres; tap and hold, then swipe: full screen, minimize, a Space; ⌥ swipe: a Space or close (twice: quit), ⌥/⇧ double tap: hide the app or the others, ⌘ swipe: the display that way.
- Swipe down on a free window minimizes (Swish), or centres as in 3.3.1.
- Dock: tap and hold, swipe through an app's windows, swipe down/up to minimize/unminimize (⇧ all), double tap to hide (⇧ the others), pinch out for ⌘N. Menu bar: hold and swipe for the previous/next app or lift for the window switcher, double tap to unsnap (⇧ every display), swipe down/up to minimize/unminimize every window (twice or ⇧ every display), ⌘ swipe to move snapped windows to the next display. The top-bar Space swipe now switches on lift.
- ⌃⌥ + arrows / WASD / IJKL / HJKL; drag a snapped window to unsnap it; re-snap after display changes; resize windows sharing an edge together; margin, preview animation and Stage Manager offset settings.
- New defaults for everyone: swipe-down minimize, pinches, tap and hold, modifiers, Dock and menu-bar gestures are on. Turn them off in Window Tiling › Trackpad Gestures (Swipe down on a free window › Center, Pinch gestures, Tap and hold gestures, Modifier gestures, Dock gestures, Menu-bar gestures). What's New says so.

### Per-app balance

- A balance slider for every app in Audio (the far side is attenuated, the near side stays at full level; ramped over 5 ms and lock-free on the render thread), saved per app (`AOMAudioBalance_<bundle id>`), included in backups and reported by `list_audio_apps`.

### Release review fixes (2026-10-29)

- The Dock hit-test set the system-wide element's Accessibility timeout, which is AOM's process-wide timeout: it now asks the Dock's own element with per-element limits, and nothing sets the process-wide timeout (a source test checks).
- The title-bar hit-test runs against the window's owner app (PID from the window server), each request bounded to 0.25 s and the walk to 0.3 s; the frame and full-screen reads and the Space-move grab-point test are bounded too.
- An engaged swipe counts as a tap only below `min(tapTravel, 0.6 × engage)`; a 5.5 % flick commits.
- The top-band Space swipe leaves an ordinary window's title bar under the band to the snap, and switches on lift so a 2 s rest cancels it after the swipe as well.
- A two-finger touch on a title bar no longer also runs BTT-style triggers on two-finger swipes, pinches, taps, double taps or long touches; the snap owns it.
- A longer swipe down from maximize (or almost maximize) goes to the bottom half; a short one still puts the window back.
- The menu-bar and Dock window lists use per-element timeouts and a 1 s budget; gestures skip apps AOM is paused for even when they are in the background.
- The Hold still and Sensitivity pickers show every value the Settings Hub writes (0.5 s and 2.5 s, and Custom).
- Audio: no allocation under the mix lock in `add`, Overdrive keeps one limiter across routes, fading sources keep their output, AirPlay app queues start at the target, the IO re-request only while smaller, and the nap guard no longer blocks idle sleep.
- Tests: 1,376 run, 0 failures, 3 skipped (1,358 before the review fixes; `ReviewFixes332Tests` is new, and the tests that encoded the old tap rule, 40 ms start, mid-swipe Space switch, IO re-request and nap-guard options were updated).

## 3.3.1 (2026-10-28)

Stability fixes for the 2026-10-28 audit of 3.3.0 (findings F01–F12). docs/audit-3.3.1-stability-20261028.md lists causes, tests and what still needs a person to check. The stability audit is not fully passed: the hardware checks (real trackpad, AirPlay listening, a 65-minute recording) have not been run.

- Pausing (F04): Automation paused (or a timed, per-app or modifier pause) now also stops the top-bar Space swipe, Dock pinch to quit and the title-bar snap, including a gesture already under way, and releases the trackpad stream. All input layers share one pause check.
- Dock pinch to quit (F01) only asks the app to quit, like its own Quit command. It no longer force-quits an app 1.5 s later, so an app asking to save keeps its work; the HUD says when an app is still open.
- AI tools over MCP (F02, F03): large replies arrive whole on the app's non-blocking sockets (a 1 MB reply used to stop after 4 KB). Each connection queues a reply and sends it as the socket accepts data; up to 64 MiB can wait per connection, and a client that reads nothing for 30 s while a reply waits is disconnected on its own. An AI tool closing its connection can no longer terminate AOM through SIGPIPE. Unreadable or method-less requests get a JSON-RPC error instead of no answer, and when the app closes a connection the stdio bridge answers the requests still waiting with an error before it exits.
- Title-bar snap (F05): lifting applies the preview however long it was held (3.3.0 hid a held preview after 1.2 s and the lift then did nothing); a third finger, sleep or a break in the trackpad stream cancels instead of moving the window; frames from a second trackpad no longer interfere; granting Accessibility after launch turns the snap on without a relaunch.
- Recording (F06): the editable pointer track no longer stops at 50 minutes. Past 60,000 points it keeps covering the take by thinning its samples, within a 24 MB sidecar; disk space and the sidecar size still bound a take. Sidecar limits and errors are accurate; sidecar saves run off the main thread; a take that macOS or the writer cut short reports "Recording Stopped Early"; warnings no longer overwrite each other; recordings refuse to start with less than 2 GB free; outcomes are logged to Diagnostics/recording-events.jsonl.
- Backups (F07): backups cover AOM's automations and settings. They do not hold clipboard history, captures and recordings, or Keychain items. Only AOM's own backup files are listed, restored or pruned (other JSON files in a custom backup folder used to be deleted past the limit); gestures and their timing, title-bar snap, key remapping, pausing rules, shortcuts, capture, text capture, recording, clipboard, audio and appearance settings are backed up, and every other setting is left out for a stated reason (this Mac's folders, the backup options, the pause switch, AI tool and screen-reading access, runtime state); each backup keeps the settings of its own moment, including which were still at their defaults, so a restore puts them back exactly; Settings › Backups says what a backup holds and previews what a restore would change; a restore reads everything first, keeps the current automations and settings as a snapshot (and changes nothing if it cannot), never deletes the backup it restores, and never pauses or resumes automation; imports and restores report success or failure.
- Clipboard (F08): a locked Keychain or an unreadable history file is shown as such, with Try Again or Recover Storage on the same screen, instead of "Your Clipboard Is Empty".
- System Tools (F09, F10): Flush DNS checks every step and offers the administrator prompt when macOS refuses, including the "No matching processes belonging to you" answer `killall` gives a non-root caller (it used to say "flushed" regardless); Empty Trash reports what it could not delete and asks for Full Disk Access when it cannot read the Trash; on a Mac with the default Finder setting the first Desktop Icons click now hides the icons (it used to write "show"); Hidden Files and Desktop Icons report a setting that could not be written.
- AirPlay mix clock (F12): the mix thread records its start-up and every wake-up and reads back how macOS really schedules it (audio diagnostics and the log show both). The cause of the failing test was a host that demotes the realtime thread (timeshare, priority 4, wake-ups ~200 ms late) combined with a catch-up of at most four blocks per wake-up. Now a late wake-up renders every overdue block; the 4 ms time budget applies only while the thread really runs realtime. Steady supply measured 48,000 frames/s within ±0.21 % in release and debug builds, application and clamped policies, idle and loaded. The realtime test keeps its thresholds, fails on a refused promotion and is skipped only when the host clamps the test process; a new test checks start-up and steady 48 kHz ±5 % everywhere. (These default-environment passes were measured where the host's priority ceiling was 4; a throttled host with ceiling 63 still failed — see 3.3.2, N01.)
- Review fixes before release: outcome messages with a reason or an instruction are shown in full (a larger HUD for up to 8 s; a restore that needs a relaunch uses an alert); the clipboard's locked-Keychain texts say when to choose Try Again, and the ⇧⌘V shelf no longer says "History is empty" while loading.
- Updates (F11): AOM does not check for updates itself (GitHub Releases, installed by hand). The unused update checker no longer claims "up to date" and understands the published tag format.
- Layout and accessibility (F11): Window Tiling puts the trackpad and drag-to-snap switches before the preview and gallery; System Tools fits the Finder and network tools in one section; a few fixed tiny font sizes now follow text styles, the hover-only Run button has a VoiceOver action, and the Settings search field has a visible edge with Increase Contrast.
- Beyond the audit list: actions that send keys, clicks or scrolls report failure when AOM may not post events, and Screen Recording, Dark Mode, input device, force quit, window batch and copy actions report what actually happened (a multi-step automation without "Continue on Failure" now stops at such a step); an unreadable Capture History manifest or recovery journal is kept under a new name instead of being overwritten, and Capture History is rebuilt from its saved images (shown pinned, so no retention pass can delete them).

## 3.3.0 (2026-10-28)

- Window snap (Swish port, round 2): applies the DeepSeek Harness Ghidra pass of Swish 1.13.3.
  - The title-bar snap now commits like Swish: AXEnhancedUserInterface is suspended, and size → position → size is written and read back.
  - Windows with a fixed or minimum size stay flush with the edge they were snapped to, instead of failing the move. This also applies to the halves, thirds, quarters, sixths, maximize and next-display maximize actions.
  - The preview settles on the frame the window really took.
  - A swipe down on a window AOM snapped restores its pre-snap frame (unsnap).
  - Quarters snap from a swipe along both axes, in either order.
  - A haptic plays as the preview moves to a new zone.
  - New option to bring the window forward after snapping (on by default).
  - New option to keep the pointer on the title bar (off by default).
  - A readiness checklist covers Accessibility, haptic feedback and the Mission Control shortcuts.
  - The Trackpad Gestures card now groups the title-bar snap, top-bar Space swipe and Dock pinch to quit.
  - See docs/window-snap-3.3.0-swish-dsh.md.
- UI/UX finishing pass, informed by 86 new references (see docs/ux-reference-review-3.3.0.md):
  - One window minimum. The diagnostics drawer floats over the page when the window is narrow.
  - One canvas, owned by the shell.
  - Animations across the app respect Reduce Motion, and the looping gesture previews stop.
  - Increase Contrast and Differentiate Without Color outline chips, badges, notices, key caps and layout diagrams.
  - Accessible names for the remaining icon-only buttons.
  - Compact mode buttons no longer shrink their text below about 10 pt.
  - Glyph-only icons replace the decorative gradient tiles.
  - System Tools can be searched from the toolbar.
  - ⌘N and ⌘F work on Automation and from Workspace.
  - The engine is called "Automation" everywhere, and the Help menu reads Show Welcome Again.
  - The developer HUD test now appears only while ⌥ Option is held.
  - Settings sheets can be resized.
  - The Tiling side column adapts to the window width.
  - Insights says when the day or week figures are cut short by the bounded event log.
  - Removed the dead 1.x tour copy.
- Fixes:
  - The title-bar snap now keeps the trackpad stream running on its own, so it keeps working with no trackpad triggers and the Space swipe and Dock pinch both off.
  - Turning those gestures on or off takes effect without relaunching.
- What's New is updated for 3.3.0.
- Tests: 1,144 run, 0 failures, 3 skipped. TitleBarSnapTests grows from 9 to 22.

## 3.2.0 (2026-10-27)

- UI/UX: push the Liquid Glass redesign through the app. The content canvas is now a behind-window material on macOS 26, so the desktop shows through the gaps between frosted cards (the window stays non-opaque but the system toolbar/sidebar glass is preserved); the spacing scale is one notch tighter; and the Workspace, Capture, Tiling and Insights pages fill the window instead of leaving the lower half empty. Reduce Transparency keeps the opaque surfaces.
- System Tools: curated to the genuinely useful, regrouped into Finder / Network / PDF & Media / Cleanup. Removed Wi-Fi Off, Lock/Hide Flags, "Who's Using It?", Batch Rename (Finder does it) and Force Delete.
- Menu bar: leaner. A new Windows section (Left/Right Half, Maximize, Center, Window Switcher); App Audio Engine, Drag to Snap, window pinning, front-app shortcuts, displays and the HUD controls moved into a tidy More submenu; Paste Next in Stack dropped from the menu bar.
- Window snap: a Swish-style two-finger title-bar snap with a live translucent preview and a haptic on commit (off by default, in Window Tiling › Trackpad Snap). Behaviour recovered by REA/Ghidra of Swish 1.13.3; AOM's own implementation. See docs/window-snap-3.2.0-swish.md.
- Tests: 1,131 run, 0 failures, 3 skipped. Made the top-bar Space-swipe test independent of the session's screen-lock state.

## 3.1.0 (2026-10-27)

- Interface: adopt the macOS 26 design system. System window chrome and sidebar, Liquid Glass only on floating chrome, one content width and radius set, System Settings–style Settings with sidebar search, and a SoundSource-style Audio page. See docs/ui-liquid-glass-3.1.0.md.
- Audio: fix HomePod/AirPlay crackle with a realtime mix thread, a transparent lookahead limiter (ceiling 0.977), block EQ (2.95 % → 0.62 % of a core) and bounded reconnects. No core audio services are touched. See docs/audio-3.1.0-soundsource-boost.md.
- Audio: Magic Boost now follows SoundSource 6 behaviour (512-frame lookahead, one switch for the output and per app); Volume Overdrive raises an app to 400 % through its own limiter. Stored gains above 100 % migrate to Overdrive.
- Automation: 33 new actions — selected text, clipboard items and transforms, menu paths, context menus, previous app, window title and bulk window actions, input source, sound input, mirroring, eject, Dock, Bluetooth, Wi-Fi, emoji viewer, on-screen text (OCR) with click, MIDI, OSC, color picker, haptics, distributed notifications and Restart Recording. Wait For gains app quit, file gone and focused-window conditions; Toggle Do Not Disturb runs a named Shortcut.
- Keyboard and mouse: key remapping and a Hyper key (⌃⌥⇧⌘, tap for Escape) through hidutil, applied only while AOM runs; reverse a wheel mouse without changing the trackpad.
- Capture: restart a recording, Do Not Disturb while recording, a live mirrored camera bubble that stays out of the video, and a word-level Smart Highlighter.
- Clipboard: dragging between pinboards moves an item (⌥ copies); merged pastes keep HTML and RTFD formatting.
- App: a new menu bar mark with paused and off states, What's New once after an update, and app/file search in the command palette.
- Still open: continuous and pressure trackpad gestures, video backgrounds, link cards. See docs/parity-3.1.0.md.

## 3.0.11 — AirPlay playback continuity (2026-10-27)

## 3.0.14 (2026-10-27)

- Reorganize Audio into a compact mixer, devices, and effects; keep per-app volume and mute visible and reveal routing and EQ in context.
- Align the window titlebar with the content canvas, bring Audio closer on Workspace, and reduce the height of capture launchers and EQ.
- Prevent audio capture from starting in isolated UI preview mode.


## 3.0.13 (2026-10-27)

- Add an Audio entry and effect status to Workspace; improve mixer navigation, app filtering, reset actions, and accessible names.
- Process app boost per stream and output boost after mixing on each managed output, followed by the output limiter. Both can increase loudness.
- AOM's compressor has no lookahead and is not claimed to reproduce SoundSource's proprietary processing.


- Prevent zero-frame capture callbacks and paused video transitions from being interpreted as active output stalls; preserve the native route while playback switches streams.
- Keep large AirPlay output slices fully primed before rendering to avoid repeated partial-block silence at 44.1/48 kHz.
- Isolate remote-output lifecycle queues by device while preserving same-device teardown/start ordering, so one slow receiver cannot block other speakers.
- Ramp volume and mute changes over 5 ms; crossfade live EQ updates instead of applying abrupt filter state changes.
- Scope manual remote reconnection to apps sharing the chosen receiver; leave unrelated local video players and receiver sessions undisturbed.
- Clarify native/direct playback and connection errors in audio workspace; improve reconnect, mute and volume accessibility.
- Add regressions for callback transitions, large output slices, independent receiver teardown, ramp continuity, EQ changes and PCM stability. Physical-device AirPlay testing is still recommended.

## 3.0.10 — Continuous audio delivery (2026-10-26)

- Replace mutex-protected capture and AirPlay queues with bounded single-producer/single-consumer stereo queues. A busy control or producer lock no longer turns an entire IO block into silence.
- Use acquire/release atomic cursors, consumer-owned resampling state and coordinated clear requests; never overwrite frames still in use.
- The dedicated AirPlay mixing worker waits for short source-list/handoff operations instead of dropping its mix block. HAL callbacks remain non-blocking.
- Request a 1,024-frame quantum on AOM's private AirPlay capture aggregates where supported, reducing unnecessary 128-frame wakeups without changing the system output device.
- Add opt-in local queue/dropout counters without recording audio, plus wraparound, clear and concurrent ordering regressions.
- Skip EQ and compressor work while an app is idle or its capture queue is still priming, keeping spare CPU for realtime delivery.
- Retain the 3.0.9 EQ headroom, linked stereo limiter and full-session native mute protections.

## 3.0.9 — EQ distortion and audio recovery (2026-10-26)

- Hold native audio mute for the full capture session, and resolve returning helpers by verified ownership instead of shared helper bundle IDs to prevent overlapping tap membership.
- Reserve headroom from the combined app/master EQ response, avoiding hard clipping on loud material and boosted presets.
- Sum applications before linked stereo peak limiting; preserve waveform shape instead of flattening each app's peaks.
- Recover outputs whose device UID survives a changed CoreAudio object ID; restore native audio if recovery fails.
- Detect stalled capture and render callbacks, and base processing status on recent rendering rather than historical counters.
- Exclude AOM's raw audio PID before helper ownership resolution to prevent accidental self-capture.
- Mute All uses a current app snapshot. Automation rejects malformed PIDs, Boolean volume values and disconnected route UIDs, and exposes recent capture/render and EQ state.
- Reject malformed database ordering and shortcut values without crashing; leave the database intact for recovery.
- Add production PCM-path and distortion regressions, and replace an obsolete simulated boost test with the actual compressor.
- See docs/audit-3.0.9.md for measurements, verification and limits.

## 3.0.8 — Automation, audio and capture follow-up audit (2026-10-26)

- Mouse positioning uses converted Quartz display coordinates, including vertically arranged displays and Dock/menu-bar insets.
- Mouse actions and scrolling-capture events carry AOM's self-event tag to avoid recursive input triggers.
- Small smooth-scroll amounts span the requested duration. Integer extremes in imported scroll actions are rejected without overflow; function-key lookup handles extreme indices.
- EQ filters recover from NaN, infinity and arithmetic overflow instead of poisoning persistent channel state.
- Clipboard preview statistics stream through text without word/line arrays and count CRLF as one line break.
- Script client requests enter on main so its active-call dictionary and completion lifecycle share one queue. Removed unreachable legacy in-process script implementations.
- Trimming preserves click-only overlays and camera-only sidecars even without a cursor track.
- Added behavioral regressions; scope and interactive-test limitations are in docs/audit-3.0.8.md.

## 3.0.7 — File utilities and export reliability (2026-10-26)

- Recursive .DS_Store cleanup now visits hidden files and folders.
- Lock/unlock and hide/show preserve unrelated file flags and operate on the selected symlink itself.
- Batch renaming validates names and collisions before moving files, keeps literal replacement text and extensionless names, and reports filesystem failures.
- System Tools WebP conversion uses the bundled codec and refuses to overwrite an existing output.
- Cache cleanup counts only successful removals, includes top-level files, and preserves AOM caches regardless of name casing. Tests use disposable cache roots.
- Cancelling GIF export cancels its background worker and removes temporary output.
- Automation URL aliases accept mixed-case host names consistently.
- Adds regressions for these behaviors. See docs/audit-3.0.7.md for scope and verification limits.

# All of MacOS — Changelog

A concise, English-language overview of user-facing changes. Release assets, build identifiers, checksums, signing information and version-specific verification notes remain authoritative in [GitHub Releases](https://github.com/kyw1-2/All-of-MacOS/releases).

## 3.0.0 — Design overhaul
- **Native on macOS 26/27:** AOM now ships with the SDK it is built with, so the system draws Liquid Glass sidebars, toolbars and controls instead of the compatibility look. The minimum system stays macOS 14.
- **Workspace:** one card per tool with its live state and everyday action — capture modes and the latest shots, the newest clipboard items, pinned or recent automations, and your snap zones as miniature layouts. Problems and a running recording appear on top only while they exist.
- **Every page, one grammar:** a calm canvas with cards, the page title in the toolbar, and filters as chips with counts (Automation inputs, capture kinds, pinboards). Capture gets a mode bar in CleanShot's order and S/M/L thumbnails; Window Tiling previews a layout before you use it.
- **Settings:** a System Settings–style sidebar with search, titled groups, side-by-side choices for short options, labels that flip their switch, and new Shortcuts and Permissions panes with live status.
- **Command palette, first run, menu bar:** a glass palette with clearer results; a three-step welcome (the four tools, the access they need, the shortcuts) instead of the old tour; and a menu bar menu grouped into Capture, Clipboard and Automation with the everyday capture modes at the top.
- **Floating surfaces:** Quick Access, Capture History, Paste Stack, the recording bar, the capture toolbars and the text-capture HUD share one material.
- Shortcuts, automations, clipboard data and settings are unchanged. References and decisions: `docs/design-overhaul-20261024.md`.

## 2.3.0 — Natural capture behaviour and competitive parity
- **Quick Access:** a Trash button sits beside More on the hover curtain (⌘⌫ too) — one click deletes a fresh capture; only recordings ask first. Cards auto-close after 5 minutes for people who never chose a setting (they stay in Capture History); a stored choice is never changed.
- **One close rule:** Copy, Save, Pin and Annotate close the surface they were used from — Quick Access card, expanded preview, Capture History — and ⌥ keeps it open; a failure never closes it. Capture History selects on the first click, and its menu offers the same core actions as the card. The clipboard shelf's Copy stays open on purpose and now says so.
- **After Capture = Copy/Save** no longer shows a second card (Capture > "Also Show After Copy/Save" brings it back; a failed copy/save still shows it).
- **No drag stall:** unsaved captures get their drag file encoded off the main thread on hover; dragging does not save the capture.
- **Clipboard:** Erase History (pinboards kept, undoable) in Settings, the shelf and the library — the library's old "Clear All History" no longer deletes pinned items. Lowering the item limit asks before deleting. Kind, date and app filter chips under the search field, synced with typed type:/from:/board: tokens. Remove Background for images (new item; original kept), also in Quick Access and the editor.
- **Capture:** area selections snap to window and screen edges (hold ⌃ to place freely; Capture > Snap Selection to Windows). Recording keystrokes: Shortcuts Only / All Keys, position, size and light/dark style.
- **Automation:** activation groups can require days and times, power source, display count or an app's window, edited in Automation › scope menu › Edit Activation Groups…. `{{var:name}}` places workflow variables (for example a script's output) into Type Text, Open URL, HUD and notification text. AppleScript: `run trigger`, `capture`, `restore quick access`, `open aom url`.

## 2.2.0 — Glass window, compact rhythm
- **The window is glass now:** the chrome (sidebar, toolbar) sits on a real behind-window blur that shows your desktop through it — the System Settings / Things arrangement — while the page floats as an inset rounded card with a soft shadow and a hairline edge. Reduce Transparency and Increase Contrast restore the plain opaque window. The command palette keeps its material and gains the same lit rim.
- **Compact rhythm:** rows tightened (30 pt single-line, 44 pt two-line), page padding 24→20, section spacing 24→18, sidebar search field and footer trimmed — noticeably more of your content per screen at the same readability.
- **Depth with restraint:** filled buttons gained a vertical accent gradient with a lit top edge, and shortcut key caps read as tiny glass chips. Content surfaces stay opaque — glass belongs to chrome and floating layers, never to lists you read.
- Everything from 2.1.0 (selection contrast, all-input statistics, palette actions, searchable settings) is unchanged.

## 2.1.0 — Readability and honest numbers
- **Selected rows read again:** list rows (Automations, Clipboard library) used fixed label colours that macOS selection does not invert, so a selected row showed dark text on the accent fill. Rows, icons, pins and shortcut key caps now use hierarchical styles that invert with selection — key caps turn white-on-translucent inside a selected row. The command palette's keyboard selection, previously a 6% wash, is a clear accent fill; its no-results state gained a "Clear Search" button.
- **Empty states never clip:** every empty state's actions now wrap to a column when they do not fit (ViewThatFits), fixing the Automation input-filter empty state where both buttons were cut off by the list column; its primary button is "New Automation" instead of "New Trackpad Automation".
- **The editor gets its width back:** the trackpad preview in the When section shrank from a 180×140 block (plus padding) to 120×92 with proportional animation — about a third less height over the trigger summary.
- **Every automation counts:** keyboard, mouse-button, drawing and system triggers now record their runs, so Insights' figures and the Workspace's last-run times cover all inputs instead of only trackpad gestures (runs are counted once at dispatch; the trackpad keeps its own detect/fire statistics and is not double-counted).
- **Clipboard:** selected shelf filter chips and library pinboard chips use the accent fill with a luminance-derived label (yellow/orange/cyan accents get a dark label instead of unreadable white); the same rule protects every filled button. The shelf's empty state offers Resume / Open Clipboard Settings when recording is paused or storage failed; the Paste Stack panel gained the standard empty state with "Open Clipboard Library", a semantic status dot, caption-sized status text and a 22 pt remove hit target; gallery card previews end on a whole line (line limit instead of a mid-line clip) and card headers match the list-row tokens.
- **Command palette:** all capture commands show their real bound key caps (Window, Full Screen, Text, Record — previously only Area and the shelf did); secondary actions became a list — ⌘↩ keeps running the first, the rest live on the row's right-click menu.
- **Settings:** rows show their category colour icon again; menus size to their content so long labels ("Microphone + System Audio") stop truncating; the selected category is an accent-tinted chip instead of a faint grey; the permission row shows a live "All granted / n of m" badge beside Review; searching "shortcut/hotkey/단축키" now reaches Clipboard Storage, where the shelf shortcut recorder lives.
- **Consistency:** recording banners and permission/capture status colours use the app's warning/danger/positive tokens (respecting accent and high-contrast settings); the sidebar footer switch matches the app control size; capture overlay capsule labels shrink instead of clipping; the Window Tiling stage tops out at 280 pt so the layout grid leads.
- **Cleanup:** removed three dead view files' worth of unused code (the pre-2.0 sidebars, an unmounted inspector panel, a never-used shared search field — about 1,500 lines); the tiling editors moved to SnapEditors.swift. Palette search/Esc logic is extracted and unit-tested (10 new tests); automation statistics recording gained 3 tests. Known limitation (unchanged): Insights' 24-hour and 7-day figures derive from the recent-event ring buffer, so very heavy use can trim a day.

## 2.0.0 — A Mac window, built around your work
- **Navigation:** the capsule tab bar is gone. A labelled, collapsible system sidebar holds the six places (⌘1–⌘6, View ▸ Hide Sidebar) with Search at the top and the automation switch, Settings and Help at the bottom. Each page owns its toolbar: title and status, view switch, search and its primary action in the same places on every page.
- **Workspace:** problems first and only when they exist (permissions, paused automation, a shortcut conflict, clipboard storage), then Capture Area / Clipboard Shelf / Search with their real shortcuts, your pinned and recently used automations (with last-run time and a hover Run button — never for Type Text), recent captures you can copy, edit or drag, and recent clipboard items you copy with a click. The five-figure strip is one quiet line that links to Insights.
- **Automation:** list → wide editor. Rows show each automation once (no repeated input name), what it does with its key value (⌘W, Bedroom, …), its keys, pin and switch. The editor reads Name · Applies to · Enabled, then When, Do, Options; Test sits next to its result (running, ran, failed). The sortable table is a view switch. Scope moved to the toolbar; narrow windows switch between list and editor.
- **Command palette:** opens focused, ↑↓ to move, ↩ primary, ⌘↩ secondary (Run Now, Copy as Plain Text, Copy capture), Esc clears then closes; grouped when empty, one ranked list while searching. Its shortcut is ⌘K unless an automation or capture/clipboard hotkey owns it, then ⇧⌘K. Available as View ▸ Search….
- **Clipboard library:** list with a preview built for each kind (full text, image, link with Open in Browser, files), Copy and More next to it, Return copies the selected row; pinboards and type filter head the list. The ⇧⌘V shelf is unchanged.
- **Capture:** the tool column became the toolbar's Capture menu (with your shortcuts); cards offer Copy, Edit, Show in Finder and Pin on hover and drag straight into other apps.
- **Insights:** a period switch (24 hours, 7 days, all time) scopes every figure; labels say what each number is.
- **Design system:** system semantic colours and the user's accent, a 13 pt desktop type scale, spacing/size/motion tokens, glyphs without coloured squircles, hairline separators, no press-scaling. Shared row, heading, notice, run-status and key-cap components.

## 1.9.2 — No password typing at the lock screen
- Type Text refuses to run while the screen is locked, and stops if the screen locks mid-way. The lock screen also turns on Secure Event Input, so 1.9.0 and 1.9.1 registered their secure-input shortcuts (including the ⌃ alias) there as well; nothing is registered while locked now.
- Documented the one-time Keychain prompt each new build triggers for clipboard history.

## 1.9.1 — Sheet polish
- The Automation editor fits shorter windows: its header shows the scope and holds pin, duplicate and delete in a ⋯ menu, and the input type moved into the Trigger section, replacing the separate Details box.
- Capture Library thumbnails use the sheet's light inset grey instead of a dark backdrop; cards are wider so the kind, size and time caption is never cut off, and the kind is omitted when the title already states it.
- Insights' most-used rows use the 1.9 type scale (14.5 pt titles, 12 pt details).

## 1.9.0 — Unified sheets and password-field typing
- Redesigned every page as one flat sheet on a neutral canvas: sections are separated by hairlines rather than separate cards, shadows are nearly invisible and colour is limited to small icons, state and one primary blue. Glass and ambient gradients are gone.
- Rebuilt the Workspace to fit on one screen: a five-figure summary strip, the automation list with inline switches, and a This Mac column with permissions, Drag to Snap, clipboard history, password-field status and quick actions.
- Moved the Automation editor inside the page sheet with a draggable divider, so it no longer covers the navigation row; dropped the redundant Type column.
- Window Tiling, Capture, Clipboard and Insights now share the same sheet layout and fill the window height; Insights shows inputs and configuration side by side on wide windows.
- Raised the type scale (14 pt body, 26 pt titles) and verified light and dark appearance.
- Fixed Type Text in macOS password dialogs: ⌥ and ⌥⇧ hot keys are withheld by macOS during Secure Event Input, so AOM registers a ⌃-added alias (for example ⌃⌥P for ⌥P) only while Secure Input is active and never over an existing binding. Typing uses a private event source so modifiers cannot latch; the 1.8.0 pasteboard round-trip was removed.

## 1.6.0 — Unified visual design
- Introduced a consistent app-wide design system with a light-gray canvas, borderless elevated cards, clearer typography and a single blue accent.
- Refined navigation, page headers, controls and the Home dashboard for denser, more coherent presentation.
- Applied shared visual components across Gestures, Window Tiling, Capture, Clipboard, Insights and Settings.
- Multiple archived development builds share the 1.6.0 version; inspect each release's build number to distinguish artifacts.

## 1.5.0 — Navigation and Home
- Rebuilt the main window around one persistent navigation rail and a shared page header.
- Reorganized the Home screen with primary actions, automation status, metrics and responsive activity panels.
- Consolidated search, capture access and diagnostics into consistent navigation controls.

## 1.4.0 — Searchable Settings
- Replaced separate settings pages with a unified, searchable settings hub.
- Added category chips, persistent search controls and grouped settings cards.
- Applied preference changes immediately and moved advanced controls into contextual sheets.

## 1.3.1 — Capture visibility
- Extended the screen-capture visibility preference to annotation, recording export, expanded previews and floating windows.
- Centralized visibility handling across AOM-managed windows. Actual capture exclusion remains dependent on macOS and the capturing application.

## 1.3.0 — Local workflow expansion
- Added multi-file drag support, reorderable clipboard collections, expanded search and configurable clipboard interaction.
- Extended recording editing with ordered ranges, zoom suggestions, editable camera/shortcut layers and export presets.
- Added floating action menus, more local input/trigger options, scoped automation commands and Finder integrations.
- Introduced privacy-conscious, opt-in link previews. Some hardware and operating-system combinations remain unverified.

## 1.2.8 — Responsive workspace and text automation
- Refined the native main window, gesture editor, sidebar and appearance handling.
- Reduced unnecessary UI-thread work in clipboard and navigation paths.
- Updated Type Text to emit per-character key events with configurable intervals without replacing clipboard contents.
- This release reported 873 passing tests; protected input fields may still reject synthetic typing.

## 1.2.7 — Clipboard responsiveness
- Improved focus handoff before direct insertion into destination applications.
- Moved clipboard payload processing, rich-text preparation, searching and previews off the primary UI thread.
- Prevented stale background results from overwriting newer edits, selections or copied content.

## 1.2.6 — Reliable automation and editing
- Made capture-dependent workflows wait for actual output completion and report failures.
- Improved OCR option handling, encrypted clipboard activity-log persistence and legacy-data preservation.
- Reduced UI-thread work for gesture history, preset saving, image decoding and preview transforms.
- Added revision checks to reject outdated asynchronous results.

## 1.2.5 — Clipboard, capture and automation fixes
- Improved clipboard polling and support for additional rich-text and image formats.
- Reduced synchronous processing in direct insertion, screenshot encoding and file saving.
- Fixed action ordering, cancellation behavior and stale capture reuse.
- A separate 1.2.5 hotfix strengthened archive recovery, encrypted activity logging, local automation access and capture-history memory management. Distinct tags identify the two 1.2.5 source revisions.
- The initial 1.2.5 release explicitly did not run functional or regression tests; this is not a claim of verified runtime performance.

## 1.2.4 — Dynamic clipboard filters
- Populated application filters from recorded clipboard sources instead of a fixed list.
- Improved filtering for historical entries and aligned the main-window header boundary.

## 1.2.3 — Faster text capture
- Added a faster single-pass OCR path for interactive text selection, retaining configurable recognition settings.
- Reduced clipboard-shelf startup and long-item rendering work.
- Fixed cancellation-related stalls in text capture.

## 1.2.2 — Native main window
- Introduced a source-list layout, sortable gesture table and optional inspector.
- Refined the keyboard-accessible clipboard shelf and shortcut conflict handling.
- Fixed interactions across capture, navigation and gesture management.

## 1.2.1 — Design and performance
- Unified native UI components and accessibility-aware appearance.
- Improved gesture filters, scope management, window-tiling layouts and Capture Studio entry points.
- Refined clipboard history and instant text capture. An earlier build was superseded by a later 1.2.1 build.

## 1.2.0 — Native UI foundation
- Added a native navigation split view, unified toolbar and keyboard-oriented gesture controls.
- Refined the capture, clipboard, tiling and settings sections.
- Preserved document scrolling while reducing unnecessary visual chrome.

## 1.1.5 — System actions and annotation
- Improved system appearance, Focus and lock-screen actions, plus named-trigger deep links.
- Enhanced annotation controls, previews and interaction behavior.
- Refined local clipboard, screenshot and automation workflows.

## 1.1.4 — Trigger organization
- Expanded trigger and action catalogs, workflow variables and activation controls.
- Improved gesture organization, pause settings and global configuration.
- Published a verified development source snapshot.

## 1.1.3 — Local intelligence and integrations
- Expanded local clipboard intelligence, permission-scoped automation interfaces and responsive interactions.
- Refined capture, annotation and on-device text extraction.
- The supplied build record noted one failing codec-resource test; no clean-test claim is made here.

## 1.1.2 — Interaction refinements
- Improved clipboard selection, editing and preview interactions.
- Refined screenshot quick access and annotation interfaces.
- The supplied build record noted one codec-resource test failure.

## 1.1.1 — Clipboard selection fixes
- Made single-click card selection immediate and improved keyboard focus handoff.
- Consolidated multi-item text copying and corrected clipboard-stack ordering after deletion.
- Polished capture-history card interaction and related settings.

## 1.1.0 — Expanded local creative workflows
- Added scrolling capture sessions, OCR-enabled clipboard search, encrypted clipboard history and richer recording controls.
- Expanded annotations, editable projects, export formats and Finder integration.
- Included pause/recovery controls for recording and capture workflows.

## 1.0.14 — Preview and keyboard interaction
- Improved clipboard previews, keyboard shortcuts, selection after deletion and focus restoration.
- Refined capture preview controls, annotation manipulation and undo/redo.

## 1.0.13 — Preview and scrolling polish
- Refined the clipboard-preview and scrolling experience in the archived development build.

## 1.0.12 — Clipboard and capture editing
- Improved clipboard cards, searching, selection and interaction feedback.
- Expanded screenshot annotation, mosaic/blur, resizing, pinning and export controls.

## 1.0.11 — Development build
- Archived an AOM development artifact. Consult its release page for build and signing details; no additional functional changes are asserted here.

## 1.0.10 — History performance
- Made clipboard-card selection immediate and reduced forced scrolling.
- Generated image previews and metadata in the background.
- Reorganized capture history into a compact horizontal panel.

## 1.0.9 — Clipboard and capture UI
- Expanded clipboard search, filters, multi-selection and ordered copy workflows.
- Refined capture annotation, preview controls and quick actions.

## 1.0.7 — Annotation improvements
- Refined the contextual annotation toolbar and screenshot combining.
- Added reversible image merging and associated undo/redo restoration.

## 1.0.2–1.0.6 — Early development archives
- Preserved early local development artifacts with separate build identifiers, signing metadata and checksums.
- See their individual release pages for verified provenance; no additional feature or test claims are made here.

---

**Distribution notice:** These are private development builds. Self-signed or ad-hoc signatures are not Apple Developer ID notarization. Changes listed above describe documented implementation work, not guaranteed compatibility with every application, device or macOS release. Cloud synchronization and other excluded integrations are not represented as delivered features.
