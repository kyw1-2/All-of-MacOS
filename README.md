# All of MacOS (AOM)

**All of MacOS** is a native macOS workbench for the everyday things a Mac power user otherwise needs a dozen utilities for: a launcher with Ask AI, encrypted clipboard history, screen capture and a recording studio, window tiling, multi-input automation, per-app audio and EQ, menu bar management, file tools and folder rules, focus rules and 40+ system tools. It is built with SwiftUI and AppKit for macOS 14 and later and keeps your data on your Mac.

[![Latest Release](https://img.shields.io/github/v/release/kyw1-2/All-of-MacOS?label=release)](https://github.com/kyw1-2/All-of-MacOS/releases)
![Platform](https://img.shields.io/badge/macOS-14%2B-blue)
![Architecture](https://img.shields.io/badge/SwiftUI%20%2B%20AppKit-Apple%20Silicon-orange)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

![All of MacOS Workspace](docs/images/workspace.png)

<sub>Screenshots are the 8.4 UI as rendered by the CI snapshot run, with sample data.</sub>

---

## Why AOM

- **One app instead of many.** Launcher, clipboard manager, screenshot and recording tool, window snapping, gesture automation, audio mixer, menu bar hider and file utilities share one window, one settings search and one set of shortcuts, so they never fight over the same keys.
- **Private by default.** Clipboard history is encrypted with AES-GCM and a Keychain key, what a password manager marks as confidential is never recorded, Ask AI sends nothing until you submit and only the context you attach, and the MCP server listens on a local socket, never on the network.
- **Keyboard first.** The main pages have `⌘` numbers, the launcher (`⌥Space`) reaches commands, files, tabs and settings, and shortcut recorders refuse keys that would break typing.
- **It says what really happened.** Actions recheck their target before they run (the clip you saw, the window you picked, the output you chose), refusals explain themselves, and destructive steps end in a review you confirm.

## What's new

| Version | What changed | What it does for you |
| --- | --- | --- |
| **9.5** | The limits of Claude Code, Codex and Antigravity as rings in the panel; windows that go back to their monitor, workspaces, any file by its name, searchable PDFs, sound recording per app, Copy Rules, apps that rest in the background. | More of the small tools you would otherwise install one by one, each off until you want it. |
| **9.4** | Copy Table, Local Servers, Repositories, Save What's Open and Scan with iPhone; some thirty small helpers, most of them off at first; a timeline in the recording editor; captures finished on their selection. | Less leaving what you are doing: a table, a server or a whole desk is one step away. |
| **9.0–9.3** | One look for every page, one list for everything that takes a while, one set of words and keys for what can be done to a thing, Undo instead of questions. | Learn a thing once and it holds everywhere. |
| **8.4** | Every button shows its press; buttons, icon buttons and setting rows follow Apple HIG and WCAG minimum sizes; detail text is 12 pt; controls that only appeared on hover are always visible. | Easier targets, readable text and buttons you can find without hunting with the pointer. |
| **8.3.0** | One shortcut rule for all six recorders, Focus reminders that wait for meetings, presentations and full-screen apps, clearer Battery & Power and sensor settings, higher-contrast detail text. | Shortcuts that never swallow typing, and break reminders that don't interrupt a call. |
| **8.2.0** | Workspace leads with recent work and live destinations; sound commands are paired with the output actually shown; launcher and Clipboard actions recheck the item you saw. | What you click is what gets acted on, even if the list changed underneath. |
| **8.1.1** | One shared on-screen HUD with **Off / Failures Only / All Feedback** (Failures Only by default), the native macOS sidebar, Clipboard sections **Pinned / Today / Archive**. | Fewer pop-ups: you only see feedback when something needs your attention. |
| **8.1.0** | Safer file operations (remote sync, preset restore, backups, Studio export) and steadier everyday controls. | Files are never replaced or removed unless they still match what you reviewed. |
| **8.0.2** | Separate horizontal scroll direction and per-app smoothing exclusions, plain-text paste per app, scripts in the menu bar, Trash put-back that checks the original location. | Finer control over input and paste without global side effects. |
| **8.0.1** | Audio reliability: stale snapshots and reused device IDs are ignored, output settles after sleep. | Per-app volume and EQ survive sleep and device changes. |
| **8.0.0** | **Workbench**: Workspace arranged around starting an action and continuing recent work; Capture and Clipboard give the preview most of the space. | Open a tool, pick up where you left off, and keep your place. |

Full history: [CHANGELOG.md](CHANGELOG.md) · every build with its notes: [GitHub Releases](https://github.com/kyw1-2/All-of-MacOS/releases) · [Design rules](DESIGN.md) · [93-app UX benchmark (Korean)](docs/design-8.0-benchmark-ko.md)

## Feature Map

| Module | What It Does | What You Get | Shortcut / Entry |
| --- | --- | --- | --- |
| **Workspace** | Recent work, quick actions, live sessions, attention cards | Start or continue a task from one screen | `⌘1` |
| **Command Launcher & Ask AI** | Apps, files, tabs, symbols, math, snippets, local/API/CLI AI | One keystroke to anything on the Mac | `⌥Space` / `⌘K` (`⇥` for AI) |
| **Menu Bar Pocket Panel** | Search, Focus/Keep Awake, sound strip, tool switches, recent copies | Everyday controls without opening the app | Click Menu Bar Icon |
| **Quick Entry** | Floating capture for notes, reminders and natural-language events | Jot something down without losing focus | `⌃⌥N` |
| **Automation & Workflows** | Trackpad, keyboard, mouse, drawing, MIDI, watchers, UI/image actions, scripts | Turn repeated steps into one gesture or key | `⌘2` |
| **Window Tiling & Scenes** | Title-bar gestures, Drag-to-Snap zones, pinning, switcher, Scenes | Tidy windows in one move, restore whole setups | `⌘3` / `⌃⇥` |
| **Capture & Studio** | Screenshots, scrolling, OCR, ruler, MP4/GIF studio, annotation | Capture, explain and share without another app | `⌘4` / `⇧⌘3–7` |
| **Clipboard History** | Encrypted history, pinboards, `~` semantic search, diff | Never lose a copy; find it by meaning | `⌘5` / `⇧⌘V` |
| **Audio & Headphone EQ** | Per-app volume (`0–400%`), balance, 10-band EQ + AutoEQ, AUv2, AirPlay routing | Each app at the level and output you want | `⌘6` |
| **System Tools** | Toggles, displays, battery limit, uninstaller, storage map, network, Homebrew, VPN | Maintenance tasks in one searchable place | `⌘7` |
| **Activity** | Trigger counts, recognition rates, time-bucket charts, event log | See which automations you actually use | `⌘8` |
| **Folder Rules** | Watch folders with dry-run previews, templates, PDF OCR, `.dmg` install | Downloads and Desktop that sort themselves | `⌘9` |
| **Text Actions & Click Hints** | Selection toolbar, Korean/English layout fix, keyboard click labels | Act on selected text; click without the mouse | Sidebar / `⇧⌘Space` |
| **Files & Drop Shelf** | Open/Save sidebar, Drop Shelf, two-pane browser, PDF/folder compare | Faster file dialogs and drag-and-drop | Sidebar |
| **Focus & Keep Awake** | Idle-app rules, memory saver, break reminders, Keep Awake timer | Less clutter and memory pressure, regular breaks | Sidebar |
| **Menu Bar Manager** | Shown / Hidden / Always Hidden lanes, secondary bar, weather | A clean menu bar that still has everything | Sidebar |
| **MCP Server & `aom://`** | Local Unix-socket MCP server (`--mcp`) and URL triggers | Let AI agents and scripts use AOM safely | Settings › AI & Agents / Clipboard |

---

## 1. Workspace, Launcher (`⌥Space`), Menu Bar Panel & Quick Entry

**What you get:** one place to start: type into the launcher, pick a quick action or continue recent work, and reach sound, Focus and recent copies from the menu bar without opening the main window.

- **Workspace (`⌘1`) & App-Wide Appearance**: Leads with recent work, explicit commands and live destinations beside the launcher field and a status menu (Pause, All Tools, Insights), with permission attention banners, three customizable Quick Actions in your order, and favorite sidebar pinning (sidebar customization has Undo). The main window uses the native macOS sidebar. Supports System, Light, and Dark appearance across the main window and all floating panels, with configurable Translucent Window glass levels (`Subtle`, `Balanced`, `Clear`).
- **Menu Bar Pocket Panel (`360 pt`)**:
  - Immediate live search across AOM commands, hidden menu bar icons (`↩` reveals & opens its menu), and clipboard entries.
  - One-tap `Focus` and `Keep Awake 1 h` chips (switching cleanly to live session rows with timers/Stop controls when running).
  - Embedded Sound strip (output device picker, Mute toggle, volume slider, App Audio switch), Battery Care row (Limit / Hold Here / Discharge / Top Up), tool rows with switches (`Save Copies`, `Drag to Snap`, `On-screen feedback`, Drop Shelf) whose choices slide in, Recent Copies with destination-aware pasting (`⌥`-click copies), and one row of quick-action keys.
- **Command Launcher (`⌥Space` / `⌘K`) & Ask AI (`⇥`)**:
  - **Search & Utilities**: Launch apps, Spotlight file search (`in:`, `kind:`, `modified:`), saved searches, folder browsing, browser tabs (Safari, Chrome, Arc, Edge, Brave, Vivaldi), arithmetic/unit/hex/currency calculator (`12 * 11`, `20% of 150`, `10 km in mi`), Emoji & Symbol pickers (`:fire`, `arrow`, `won`), Dynamic Snippets, **Kill Apps / Kill Process**, App Uninstaller, Shortcut Conflict Finder, Calendar availability (**Copy Free Times**), and **13 Launcher Themes** with adjustable opacity and Frosted/Glass material.
  - **Ask AI (`⇥`)**: Streams responses from **Apple Intelligence**, **Anthropic**, **OpenAI**, **DeepSeek**, **Ollama**, **Local Proxy**, **Claude Code CLI**, **Codex CLI**, or **DeepSeek Harness**, with explicit opt-in context attachments (`@window`, `@screen`, `@clip`, `@wiki`, `@chats`, `@shell`, `@ssh`, `@files` / `@~/path`).
- **Quick Entry (`⌃⌥N`)**: Non-activating floating capture box for clipboard notes (kept in Clipboard history, not the Notes app), Reminders, and Calendar Events that parses Korean and English time expressions (e.g., `"내일 3시 회의"`, `"lunch friday 12pm"`). `⌘↩` saves and keeps the panel ready for the next item without stealing focus.

| Floating Launcher (`⌥Space` / `⌘K`) | Menu Bar Pocket Panel |
| :---: | :---: |
| ![Launcher](docs/images/launcher.png) | ![Menu Bar Panel](docs/images/menu-bar-panel.png) |

---

## 2. Multi-Input Automation & Activity Telemetry (`⌘2`, `⌘8`)

**What you get:** any input you already use (a trackpad swipe, a mouse button, a key, a MIDI pad) can run a multi-step action, and Activity shows which ones earn their place.

- **Trigger Sources**:
  - **Trackpad**: 1-to-5 finger swipes, taps, pinches, rotations, edge swipes, touch start / long touch holds, release-last-finger, Force Touch, and modifier-held trackpad scrolling.
  - **Keyboard**: Global hotkeys, key sequences, Hyper Key (`⌃⌥⇧⌘`), key remapping, and app/window activation conditions.
  - **Normal Mouse & Devices**: Buttons 3–32 (click, double, triple, long press, 4-direction drag & scroll), pointer-aware **Mouse Back / Forward everywhere** (automatically falls back to each app's native navigation shortcut or AX menu-item cache while typing), Drawing gestures, MIDI, Ulanzi Deck & UGREEN HID device groups, and **`.bttpreset` import**.
  - **Watchers & Custom Triggers**: Microphone on/off, localized on-screen OCR **Text Appears**, system signals, Named Triggers, and customizable **Floating Menus & Widgets**.
- **Action Engine & Scripting**: Over 100 native actions organized into **Steps | Recipe** workflows with drag reordering, `If / Else`, `Wait`, variables (`{{var:name}}`), window/mouse/keystroke synthesis, Accessibility (`AXPress` / value setting), local image template matching, and sandboxed AppleScript / Shell / JXA / Swift execution via the `com.kyw.allofmacos.ScriptRunner` XPC helper.
- **On-Screen Feedback**: one shared HUD with `Off`, `Failures Only` (default) and `All Feedback`. Window moves and Space gestures stay quiet; refusals and permission prompts stay up long enough to read.
- **Activity (`⌘8`)**: `24h` / `7d` / `All Time` charts with the period and its total beside the chart, an event log of the same span (pick a bar to narrow both), most-used triggers, input recognition hit-rate and configuration totals.

| Automation (`Steps \| Recipe`) | Activity & Analytics |
| :---: | :---: |
| ![Automation](docs/images/automation.png) | ![Activity](docs/images/activity.png) |

---

## 3. Window Tiling, Scenes, Pinning & Window Switcher (`⌘3`)

**What you get:** windows go where you want with one gesture or drag, and a whole working setup (apps, window places, audio, Focus) comes back with one Scene.

- **Title-Bar Trackpad Gestures**: Hover two fingers over any window title bar to swipe left/right (halves & thirds), up (maximize / almost-maximize / top half), diagonal L-shapes (quarters), down (unsnap / minimize), or pinch (close / quit / fullscreen).
- **Drag-to-Snap & Zone Profiles**: Drag windows to customizable screen edge zones across multiple displays, start immediately with **Starter Sets** (`Essentials`, `Corners & Halves`, `Complete Set`) picked under the display map and drawn on it before Use, switch per-display profiles, or restore **Saved Windows** snapshots with move/skip previews.
- **Scenes, Live Pinning & Window Switcher (`⌃⇥`)**:
  - **Scenes**: Launch or focus groups of apps, restore exact window placements, switch audio/Focus state in one command.
  - **Window Pinning**: Keep live windows Always on Top (`togglePinFrontWindow`, `selectWindowToPin`, `showPinnedWindowPicker`).
  - **Window Switcher (`⌃⇥`)**: Live thumbnail switcher across all open windows.

![Window Tiling](docs/images/window-tiling.png)

---

## 4. Screen Capture, Recording Studio & Annotation (`⌘4`)

**What you get:** capture, annotate, redact and record from one toolbar, then edit the recording without a separate video app.

- **Copy text from the screen**: Press **⇧⌘2**, drag over text with the macOS selector, then paste. In the default instant mode, AOM uses macOS Live Text for supported languages. When it cannot read the selection, local Vision takes over. Choose **Vision** in Text Recognition settings for Vision-only recognition.
- **Capture Modes**: Slim adaptive toolbar led by **Capture Area** (`⇧⌘4`), **Window** (`⇧⌘5`) and **Full Screen** (`⇧⌘3`), with **All-In-One**, **Scrolling Capture** (`⌥⇧⌘S`), **OCR Text Capture (`⇧⌘2`)**, QR recognition and **Screen Ruler (`⇧⌘7`)** under More and **Record Screen** (`⌥⇧⌘R`) at its end, plus Self-Timer, Pin Last Capture (`⌥⇧⌘P`), Toggle Desktop Icons (`⌥⇧⌘D`), and Capture History (`⇧⌘6`): recent captures in a strip along the top of the screen, as `⇧⌘V` shows clips along the bottom.
- **Finish on the selection**: Copy, Save, Annotate or Pin with `⌘C`, `⌘S`, `⌘E` and `⌘P` before the picture is taken; `1`, `2` and `3` draw an arrow, a box or a cover on it.
- **Copy Table**: select a table on the screen and paste its cells into Numbers, Excel or Google Sheets, or as CSV or Markdown. **Scan with iPhone** brings paper in as a capture, and **Receipt Rows** makes a spreadsheet row of each receipt.
- **My Scripts**: your own scripts in a capture's menu.
- **Recording Timeline**: trim parts, move shortcut labels and zooms, see the pauses before they are cut and bring any cut back, all under the player; `⌘Z` takes back every edit.
- **Recording Studio & Export**: Records screen MP4/GIF with 60 Hz pointer tracking, One-Euro cursor smoothing, zoom follow & manual zoom ranges, click rings, keystroke overlay, camera bubble (auto-fading during pauses), custom canvas/backgrounds, and non-destructive pause removal (**Cut Silences**).
- **Annotation Editor**: Layered vector editor with arrows, shapes, callouts, numbered steps, blur/pixelate/secure redaction, crop presets, image overlays, plus macOS Preview/Thumbnail/Share extensions.

![Capture Studio](docs/images/capture.png)

---

## 5. Encrypted Clipboard (`⇧⌘V`) & Text Actions (`⌘5`)

**What you get:** everything you copied is kept, encrypted, and findable by text, by meaning or by app, and selected text gets a toolbar of actions.

- **Encrypted Clipboard History (`⇧⌘V`)**:
  - **Library**: Opens as a list with the selected item beside it, each row led by its source app's icon, in **Pinned**, **Today** and **Archive** sections that filter as you type; Gallery shows the same items as cards. Send To, Paste Once and collection actions act on the clip you see at the moment you confirm.
  - AES-GCM + Keychain encrypted storage in Application Support, colored **Pinboards**, `Paste Stack` (`⇧⌘C`) sequential pasting, and Smart Paste Delivery (relinquishes focus → activates destination → checks `changeCount` → `⌘V`).
  - **Confidential Copies & Expiry**: What an app marks as confidential, as password managers do, is never recorded. Items can auto-expire (`1 Hour`, `Tomorrow`, `In a Week`, or `After Pasting Once`).
  - **Search, OCR & Diff**: Full image OCR indexing, **Compare With…** side-by-side text diff, local semantic `~` search, and structured operators (`type:`, `from:`, `board:`, `is:pinned|unpinned`, `after:|before:|on:`, `"phrase"`, `-exclude`).
- **Text Actions & Click Hints (`⇧⌘Space`)**:
  - Floating selection bar triggered on drag, double/triple-click, or shift-arrow selection: Copy, Cut, Paste, Web/GitHub Search, Open Link, New Email, Look Up, Translate, Calculate, Word Count, Speak, Pin, Custom AI Prompts, and Korean/English layout fix (`dkssud ↔ 안녕`, including optional real-time Space-bar fix outside terminals/editors).
  - **Click Hints (`⇧⌘Space`)**: Displays keyboard labels over clickable macOS UI controls via Accessibility.

| Clipboard History & Inspector | Text Actions & Click Hints |
| :---: | :---: |
| ![Clipboard](docs/images/clipboard.png) | ![Text Actions](docs/images/text-actions.png) |

---

## 6. Files, Drop Shelf & Folder Rules (`⌘9`)

**What you get:** file dialogs jump straight to the folder you need, dragged files have somewhere to wait, and watched folders sort new files after you preview what each rule will do.

- **Files Workspace**:
  - **Open/Save Dialog Panel**: Attaches a quick-jump sidebar beside standard macOS file dialogs showing open Finder windows, Favorites (`⌘⌥1–⌘⌥9`), recent folders, and the clipboard path.
  - **Drop Shelf**: Shake the pointer or push dragged files to the screen edge to collect items into multiple named/pinned shelves.
  - **Check Submission**: from the shelf's menu, whether the files are all there, fit a limit together and would clash by name where they are sent.
  - **Remind Me**: come back to a file on the shelf in 30 minutes, tomorrow at 9:00 or at a time you pick; it stands in Today until it is done.
  - **File Utilities**: **Two-Pane File Browser** (drag copy/move with collision handling), **Compare PDFs** (linked scrolling + text parity check), **Compare Folders** (byte-for-byte diff + Copy Missing), **Extract from ZIP** (selective extraction + Quick Look), **Storage Map** (ring chart + size scanner), **Batch Rename** (`{date} {name} {nn}` + undo), and Image/Video/PDF conversion.
- **Finder helpers** (off until you switch them on): `⌘X` and `⌘V` move files, `⌘V` makes a file of a copied picture, New File, Copy Path and Open in Terminal on a right-click, Space looks into a zip or tar, and Korean names stay whole in a ZIP for Windows.
- **Fit to a Size**: a copy of a picture, PDF, film or sound under the size you type; the original stays as it is.
- **HWP to Text**: a Hangul document as Markdown, tables included. The command `aom read <file>` does the same in a terminal.
- **Folder Rules (`⌘9`)**: Hazel-style directory watchers (Downloads, Desktop, custom folders) with safe **Dry-Run Previews**, iCloud hydration, `{year}-{month}` subfolder templates, rename tokens (`{name}`, `{date:...}`, `{pdfdate}`, `{after:Label}`), on-device scanned PDF OCR, image optimization, and automatic `.dmg` installation.

| Files & Drop Shelf | Folder Rules |
| :---: | :---: |
| ![Files](docs/images/files.png) | ![Folder Rules](docs/images/folder-rules.png) |

---

## 7. Focus & Productivity

**What you get:** apps you left idle stop using memory, and reminders to rest your eyes or stand up arrive at sensible times, not in the middle of a call or presentation.

- **Focus**: idle-app rules that hide or quit apps you left (never a force quit; apps with unsaved work ask first), a memory saver for 8 GB Macs, and eye and stand-up break reminders, with the next break and the time left at the top of the page. The Pomodoro session timer was removed in 7.58.

![Focus](docs/images/focus.png)

---

## 8. Menu Bar Management, Weather & Per-App Audio (`⌘6`)

**What you get:** a clean menu bar that still has every icon a click away, and each app's sound at its own level, EQ and output.

- **Menu Bar Manager (`⌘13`)**:
  - **3-Lane Layout Editor**: Drag real status items between three short **Shown**, **Hidden**, and **Always Hidden** lanes rendered with your calmed menu bar tint (`MenuBarLaneColor`), or move them from the keyboard (`⌥←` / `⌥→` on the map), with **Presets**; lock indicators mark macOS-pinned items (Clock, Control Center).
  - **Secondary Bar Strip & Behavior**: Reveal hidden items in-place or inside a collapsible secondary **Bar** strip under the menu bar, trigger on empty-space click/hover/scroll or per-item hotkeys, customize icon names/symbols, adjust menu bar spacing, and edit AOM's own right-click menu & panel layout.
  - **Menu Bar Weather**: Open-Meteo weather in `°C` / `°F` with multi-city switching, 8-hour & 7-day forecast card, figure-space width stabilization, and optional **Inside AOM's icon** combined view.
- **Per-App Audio (`⌘6`, macOS 14.2+)**:
  - Core Audio process taps with **0–400% Volume Overdrive**, per-app Mute & Stereo Balance, Magic Boost dynamics, **10-band Headphone Equalizer** with **AutoEQ** import, **Audio Unit v2** plugin hosting, and per-app output routing.
  - **HomePod / AirPlay Streaming**: Direct AirPlay stream continuity and the page residency guard (`AOMAudioWireCode`).
  - **Mixer**: The system output on one line (device menu, mute, volume) over the apps as a table — app, output, volume, options — or, if you choose, a channel strip per app.

| Menu Bar Layout & Hider | Per-App Audio & Equalizer |
| :---: | :---: |
| ![Menu Bar](docs/images/menu-bar.png) | ![Audio](docs/images/audio.png) |

---

## 9. System Tools (`⌘7`) & Settings (`⌘,`)

**What you get:** maintenance, display, battery, network and cleanup tools in one searchable page, and settings that say whether a change applies.

- **System Tools (`⌘7`)**: Searchable maintenance & utility grid across 9 categories, listed beside the tools; the page starts with the quick toggles and the Mac's figures in one line (the CPU / memory / disk chart behind Show Chart):
  - **Quick Toggles**: Dark Mode, Keep Awake, Hide Menu Bar, Dock Auto-Hide, Hidden Files, Desktop Icons, Wi-Fi, Bluetooth Device, Low Power Mode.
  - **Display & Power**: Display Resolution/Refresh Rate switcher, hardware DDC/CI Brightness, Battery Care (`80–100%` native charge limit, Hold Here, Discharge/Top Up), Sleep Timer, Awake While App Runs, Wake Assertions.
  - **Apps & Storage**: CPU/Memory Activity sheet, Kill Apps, Relaunch App, **App Uninstaller** (scans `~/Library` leftovers), Login Items, **Free Up Space** (Storage Map / Duplicates / Xcode junk / Caches), similar photos, **App Updates**, **SSD Health**, Eject Volumes, `.dmg` Installer.
  - **Network, Homebrew, Fix It & Tweaks**: Live Network Throughput 60s graph, Network Info, Apple `networkQuality` Speed Test, VPN / Tailscale controls, Flush DNS, Homebrew package/service manager, Restart Finder/Dock/Menu Bar, Repair Launch Services & Spotlight, and grouped Finder/Dock/Screenshot/Menu Bar Spacing tweaks.
  - **For developers**: **Local Servers** (which project answers on which port, with Stop), **Repositories** (what isn't committed or pushed yet) and **Agent limits** (what is used of Claude Code's, Codex's and Antigravity's, as rings in the menu bar panel; `aom limits` in a terminal).
  - **Everyday helpers** (off until you switch them on): right `⌘` and a letter for an app, drag a window from anywhere, reopen what was closed, a volume limit, music that goes down for a call, camera and microphone alerts, Cable & Charging, awake with the lid closed for a set time, windows that go back to their monitor, workspaces, any file by its name, a word when a download is done, and chosen apps that rest in the background.
- **Settings Hub (`⌘,`)**: Fast keyword-searchable settings in three groups, **Essentials** (`General`, `Shortcuts`, `Menu Bar`), **Tools** (`Windows`, `Typing`, `Capture`, `Clipboard`, `Automation`, `AI`) and **System** (`Permissions`, `Data`, `About`), with Jump To, including **Appearance (`System` / `Light` / `Dark`, one row with window samples behind Preview)** and **Window Glass (`Subtle` / `Balanced` / `Clear`)** applied app-wide across the main window, Menu Bar Panel, Quick Entry, Drop Shelf, and Launcher.

| System Tools | Settings Hub (`⌘,`) |
| :---: | :---: |
| ![System Tools](docs/images/system-tools.png) | ![Settings](docs/images/settings.png) |

### App-Wide Dark Mode Comparison (`Settings › General › Appearance`)
Switching Appearance applies immediately across the main workbench, floating Launcher (unless overridden by a custom theme), and Menu Bar Pocket Panel:

| Workspace (Dark) | Floating Launcher (Dark) | Menu Bar Panel (Dark) |
| :---: | :---: | :---: |
| ![Workspace Dark](docs/images/workspace-dark.png) | ![Launcher Dark](docs/images/launcher-dark.png) | ![Menu Bar Panel Dark](docs/images/menu-bar-panel-dark.png) |

---

## 10. Usage Examples, MCP & URL Automation

### Launcher Search & Calculator (`⌥Space` or `⌘K`)
```text
12 * 11                                     -> 132
20% of 150                                  -> 30
10 km in mi                                 -> 6.21371 mi
255 in hex                                  -> 0xFF
in:~/Documents kind:pdf modified:7d invoice -> Filtered Spotlight search
:fire / arrow / won                         -> Emoji & Symbol insertion
```

### Clipboard Filter Operators (`⇧⌘V`)
```text
type:image from:Safari board:"Project Notes" is:pinned after:7d -draft
~deployment rollback checklist              -> Local semantic search
```
Supported filters: `type:text|link|image|file|color`, `from:<App>`, `board:<Name>` / `pinboard:<Name>`, `is:pinned` / `is:unpinned`, `before:` / `after:` / `on:` (`yyyy-MM-dd`, `today`, `yesterday`, `7d`, `2w`, `3m`, `1y`), `"exact phrase"`, `-exclude`.

### Ask AI Context Scopes (`⇥` in Launcher)
```text
@window summarize these error logs
@screen explain what is selected here
@files ~/Projects/notes find references to release signing
```
Available scopes: `@window`, `@screen`, `@clip`, `@wiki`, `@chats`, `@shell`, `@ssh`, and `@files` / `@~/path`.

### Dynamic Snippets & Folder Rules Tokens
- **Interactive Snippet Template**:
  ```text
  Hello {arg:recipient},

  Shipping method: {choice:Delivery|Courier|*Visit}
  Date: {date:yyyy-MM-dd}

  {optional:Signature}Best regards,
  {clipboard}{/optional}{cursor}
  ```
- **Folder Rules Tokens**: Subfolders `{year}-{month}` (`2026-11/Invoices`), rename `{name} {date:yyyy-MM-dd}`, `{pdfdate}`, `{after:Vendor}`.
- **Batch Rename Tokens**: `{date} {name} {nn}` with collision preview and inode-checked Undo.

### Title-Bar Trackpad Window Gestures
| Gesture (2 Fingers on Title Bar) | Action |
| --- | --- |
| Swipe `←` / `→` | Snap Left Half / Right Half (continue for Thirds) |
| Swipe `↑` | Maximize (`⇧` Almost Maximize; `↑` twice for Top Half) |
| Swipe `←↑` / `→↑` (L-shape) | Snap Top-Left / Top-Right Quarter |
| Swipe `↓` | Unsnap to prior frame / Minimize free window |
| Pinch In / Out | Close window (Pinch In twice to Quit) / Toggle Full Screen |
| Hold still `2 s` | Cancel gesture before lifting |

### URL Automation (`aom://`)
```bash
open "aom://capture-area"
open "aom://record-screen"
open "aom://show-keystrokes?mode=shortcuts"
open "aom://trigger?name=Tidy%20the%20front%20window"
```
External `aom://trigger` links always ask for explicit consent (`Run Once` / `Always Allow` / `Don't Run`).

### Local MCP Server (`AllOfMacOS --mcp`)
All of MacOS can expose a local stdio MCP server (`AllOfMacOS --mcp`) over an authenticated Unix-domain socket (`~/Library/Application Support/AllOfMacOS/mcp.sock`, mode `0600`, per-client SHA-256 tokens, never listening on the network):
- **Clipboard MCP**: `search`, `read_item`, `create_item`, `update_item`, `delete_item`, `copy_to_clipboard`, `list_pinboards`, `create_pinboard`, `rename_pinboard`, `delete_pinboard`, `add_item_to_pinboard`, `remove_item_from_pinboard`, `get_suggestions` (copies that look like passwords or keys are never given to it).
- **Automation & Audio MCP** *(per-client opt-in scope)*: `automation_catalog`, `automation_list_triggers`, `automation_save_named_trigger`, `automation_run_named_trigger`, `automation_list_menus`, `automation_save_menu`, `automation_show_menu`, `automation_hide_menus`, `automation_list_audio_apps`, `automation_set_app_volume`, `automation_set_app_mute`, `automation_route_app_audio`.

---

## Default Keyboard Shortcuts

Shortcut recorders (Capture, Clipboard, Text Actions, Menu Bar, the tutorial and the launcher's hot keys) refuse `⇧` or `⌥` without `⌘` or `⌃` on a key that types or selects text, so a shortcut never swallows your typing. F-keys and `⌥Space` stay free.


| Feature | Shortcut | Feature | Shortcut |
| --- | --- | --- | --- |
| Global Launcher | `⌥Space` (`⌘K` in app) | Capture Area | `⇧⌘4` |
| Ask AI (in Launcher) | `⇥` | Capture Window | `⇧⌘5` |
| Quick Entry | `⌃⌥N` | Capture Full Screen | `⇧⌘3` |
| Clipboard History Shelf | `⇧⌘V` | Capture Text (OCR) | `⇧⌘2` |
| Paste Stack | `⇧⌘C` | Scrolling Capture | `⌥⇧⌘S` |
| Thumbnail Window Switcher | `⌃⇥` | Record Screen | `⌥⇧⌘R` |
| Screen Ruler (Measure) | `⇧⌘7` | Capture History | `⇧⌘6` |
| Click Hints | `⇧⌘Space` | Pin Last Capture | `⌥⇧⌘P` |
| Toggle Desktop Icons | `⌥⇧⌘D` | Page Navigation | `⌘1`–`⌘9` |
| Next Part of the Window | `F6` (`⇧F6` back) | Icon Sidebar | `⌥⌘S` |

---

## Build, Test & Distribution

- **Requirements**: macOS 14+, Xcode / Swift toolchain, `webp` (`brew install webp` for packaging).
- **Runs on**: Apple silicon. Release builds are arm64 only; each release's notes list the architecture and minimum macOS read from every binary in it. Intel isn't tested.
- **Development entry**: the Swift package (`Package.swift`; open it in Xcode to edit). It builds the app with the native menu bar module; `build-and-sign.sh` adds the XPC helper, the hardware helper, WebP and the extensions. The XcodeGen spec (`project.yml`) was retired in 7.36: it built neither the native module nor the extensions.
- **CI**: `tests.yml` (the suite, run for test-only changes and on request), `release.yml` (suite and signed release for product changes), `ui-snapshots.yml` (`[snapshots]`), `code-health.yml` (`[health]`), `design-board.yml`, `live-checks.yml` (on request, real-Mac readers).
- **App Identifier**: `com.kyw.allofmacos` · **XPC Helper**: `com.kyw.allofmacos.ScriptRunner`
- **Build & Self-Sign**:
  ```bash
  brew list webp >/dev/null 2>&1 || brew install webp
  ALLOFMACOS_SCRATCH_PATH="$HOME/.cache/aom-build" ALLOFMACOS_SKIP_AUTO_RELEASE=1 ./build-and-sign.sh
  codesign --verify --deep --strict "build/All of MacOS.app"
  ```
- **Run Tests (SwiftPM)**:
  ```bash
  scripts/run-tests.sh -j "$(sysctl -n hw.ncpu)"
  ```
- **Distribution**: Prebuilt `.dmg` releases are published on [GitHub Releases](https://github.com/kyw1-2/All-of-MacOS/releases) signed with the self-signed **AOM Dev** certificate (not Apple Developer ID notarized; Gatekeeper may request manual approval on first launch). Detailed release notes live in [CHANGELOG.md](CHANGELOG.md).

---

## License

Released under the [MIT License](LICENSE). See [IDENTITY.md](IDENTITY.md) and [CHANGELOG.md](CHANGELOG.md) for bundle metadata and version history.
