# AOM design — Apple's own look, one island (9.0)

The durable visual decisions for All of MacOS. Read this before changing any UI; agents load it through
`AGENTS.md`. Ledgers with the reasoning behind each pass live in `docs/design-7.*.md`; this file is the
current rulebook. Where an older ledger disagrees, this file wins. The sources for 9.0 are in
`docs/AOM-9.0-UI-References.md`.

## 9.28 — one lead, and the rest quiet

Sources and what changed on each page: `docs/design-9.28-calm-today.md`. Where an older rule below disagrees, this one holds.

- **One thing leads a page**, by size and by place: the next event, the pictures, the list, the map, the readings. What is beside it stands on the page with space and a thin line, not on a card of its own.
- **At most two buttons stand out beside the lead.** The other ways to do it share one menu, and a row's own actions wait for the pointer, the keyboard or the right-click menu.
- **Choices over a collection share one line.** Which items and how large are pop-ups that say their choice; a second line only in a narrow window.
- **A switch is a row in a list**, several to a card, when a page has many of them. The capsule is for a page's own master switch.
- **The sidebar has one ink**; only the page on screen has its colour. A row's end speaks only when something needs a look: a round that runs, a recording, a disk that runs short, an agent that waits, a tool that is paused.
- **Said once.** No count beside a list that shows it, no sentence that repeats the title or the line under it.

## 9.27 — folders in a list

- **A folder is for reading a list, a group says where something runs.** The Automations list has folders (`AutomationFolders`, kept in `Trigger.folder`, which no monitor reads). "Group" stays the word for activation groups.
- **What is done to several is in three places with the same words**: beside − under the list, in the middle of the page while nothing else is there, and in the right-click and ··· menus. A new folder comes first, as Finder's New Folder with Selection, then those there are, then the way out.
- **After a move the picking ends and a shut folder stays shut**; the list goes to its line, and the message has Undo.

## 9.24 — Today says before it offers

Sources and where every control went: `docs/AOM-9.24-Today.md`.

- **A first page is read, not pressed.** What is next stands large with how long there is, the agents' usage has its figures with a bar and the time it begins anew, the Mac is five figures. Each can be taken in without a press.
- **A capsule is for something that waits for an answer**, and there is one on its line. What merely opens another page is a plain line, a chevron link or the whole card.
- **What can be started is in one menu** (Start, in the toolbar). Cards to start things are off until a person turns them on in Customize Today.
- **Five things that open one page are one press.**
- **AOM starts on Today.** All Tools is a place of its own in the sidebar, never what the name Today opens.
- **A day with nothing planned has the next hours' weather** in the same card.

## 9.18 — one account in use

Sources: `docs/AOM-9.18-Codex-Accounts.md`.

- **Of several, the one in use has a check mark and the others the press that changes it** ("Use in Codex"), on the same line of their rows. No alert before it: the one that leaves is one press away.
- **A change that has to close another app waits for that app's work** and says what it waits for, with Cancel beside it. It says why when it came to nothing, in its row, and never ends a program itself.

## 9.16.0 — what is so, and where you are

Sources: `docs/AOM-9.16.0-UI-References.md`.

- **On and working are two states** (`AOMWorkState`): off, working, waiting for something named, not known. The line says what it waits for; the button beside it is the step that helps.
- **A number says what it counts and when it was read.** What couldn't be read is counted apart, never added in as nothing.
- **A run over many things shows its list first and its outcome after**: done, skipped and failed, each with its reason. Canceling the list changes nothing.
- **Usage opens where it is seen.** The panel's rings stay one line, one ring for each agent and one "+2" for the added accounts; a press opens the list under them. Refresh, signing in and adding an account are in that list. Settings has the names and the switch, and every link to it goes to that row (`AOMSettingsLink.agentAccounts`).
- **The list stands with the least left first**, the table on Today keeps the agents' order. An account without a reading says why, never 0 %.
- **A sign-in that came to nothing says what to do next** in its own row: not finished, called off, nobody there in time, the same account twice.
- **What a press does is seen before it**: a small switch for what it turns on, ▶ for what it runs, › for what it opens.
- **Hiding contents is the person's choice**, off at first. What is covered keeps its kind, its app and its time.

## 9.15.0 — one clock, one edge

Sources: `docs/AOM-9.15.0-UI-References.md`.

- **A time is `date.aomTime` ("18:30"), a day with its time `date.aomStamp`.** Never `.formatted(time: .shortened)` on a page: one evening had two clocks. A field to pick a time stays the system's.
- **Tiles that stand over one another share both edges.** The panel's unit is what fills its width.
- **What edits a tile stands over its corner, not on its name.**
- **Tiles in a row all have a second line or none has**; an action's is its keys.
- **A tool window's big line says what it found, never the window's name again**: "2 Updates" under a title bar that reads App Updates. One small button stands on that line (`barOnFocus`), not on a row of its own.
- **A window built by hand gets what a tool window gets**: a clear title bar over the canvas and `aomButtonDefaults()` on its root. The recording editor had the system's square buttons under a white strip.
- **A setting is an `AOMSettingRow` in a titled group**, never a stack of bare controls. Its title says what it is of ("Dictation shortcut", not "Global shortcut").
- **A list of files is in Finder's order**, whatever order the source had.
- **In a line of two parts the one that tells rows apart is whole**; the other is cut.

## 9.14.1 — words that fit

Sources: `docs/AOM-9.14.1-UI-References.md`.

- The closed island's two wings stay alike and narrow. A state too long for one gets a shorter word (`closedTrailing`), not a wider side; the open island and VoiceOver say it whole. `AOM92IslandTests` measures every agent state against the wing.
- A filter's label is the choice it holds: an app's or group's own name.
- While a feature is off, a count of its parts says “chosen”, never “on”.

## 9.14.0 — a word where a picture isn't enough

Sources: `docs/AOM-9.14.0-UI-References.md`.

- **A picture that has to be pointed at to be understood gets a word**: a place for a window, a view of a page, a column of small buttons. The tip keeps the whole name.
- **The bar under a list names what it adds** (`AOMAddRemoveBar`): "+ New Rule", not "+".
- **What changes a search stands with its field.** One magnifier on a page.
- **A state is said in the words of the person who has it**, with what to do: "behind the notch", not "notch overlap"; "couldn't be read", not "unavailable". What wasn't found is not called hidden.
- **A sample says what the app says.** The island's read "Waiting" while a real agent's words were cut to "Waiting for a…"; now both say "Needs approval".
- **Words beside toolbar pictures give way to the page's search field** in a small window.
- **Offers open with six**, then Show All with their number.

## 9.12.0 — one material, one lead

Sources: `docs/AOM-9.12.0-UI-References.md`. The layout it was weighed against: `docs/AOM-9.12.0-Layout-Spec.md`.

- **One material on a page.** Modules are the same white glass as the panes (`AOMModuleFill`). Grey slabs on white panes are out.
- **One lead on a page** (`AOMLeadModule`, or the page's own object: the desk, the drop place, the preview). Everything else is one size down.
- **Color says something or isn't there**: the lead's fill, what is on, what is chosen in a filter, warnings, an app's own icon. Lists and the sidebar have outline symbols without a square (`AOMToolGlyph`); a chosen row is neutral.
- **What is next comes before how things are.** On Today the schedule stands over the Mac's numbers.
- **No second sidebar.** Categories of one page are filters on a row (`AOMScopeBar`) over what they filter.
- **What can be started stands by the title**, not at the foot of a column where a low window cuts it off.
- **The last line of a set is full.** A button that belongs to the set is its last key, never alone under it.
- Settings, launcher results and automation steps keep their colored tiles: there the color finds the row.

## 9.10.0 — big capsules on a see-through page

Control Center is the model for the main window. Sources: `docs/AOM-9.10.0-UI-References.md`.

- **One thing is one capsule** (`AOMModuleToggle`, `AOMModuleFace`, `AOMModuleGrid`): its symbol on a 40 pt disc, its name, and how it stands under it, 64 pt high at least. **All of it is pressed**, never a small switch at the end of a line. On is a lit capsule with the disc in the accent; off is grey glass.
- **A page's settings are an `AOMModuleSection`**: the same `AOMToggleRow` and `AOMSettingRow`, drawn as modules side by side. A list of things a click selects (automations, rules, text actions) stays a list with switches.
- **A module's name keeps its room**: beside a wide pop-up or slider it takes two places. A notice or a list of apps takes a whole line (`aomRowInset()`). What can't be used is dimmed once.
- **Under the toolbar** there is nothing at rest. Once a page is scrolled its canvas stands there, solid (`aomScrollEdge()`), so the title stays readable.
- **The page and its panes are see-through** (`AOMColor.pane`, `AOMColor.module`, `AOMTranslucency.Level.page`). Reduce Transparency and Increase Contrast make them solid. Plain fills, not one glass effect each.
- **No lines between rows on a page**; space parts them. Settings and sheets, with lower rows, keep theirs. A row with a switch flips from anywhere on it.
- **Every button, pop-up and segment is a capsule**, from `AOMControls` and `AOMDesignKit` only. Grey, with the accent on the main action and on the chosen segment.
- **Lists and inspectors stand on the page at its full height**, one line between them. No card beside a card.
- **A title starts where its panes start.** Only inside a card is it set in.
- **Three heights**: 64 pt for a switch, a choice or a tool; 44 pt for the parts of a page (`AOMWorkTabs`) and for places; 32 pt for filters. A choice is `AOMChoiceRow`, never a pop-up at the end of a line.
- **Modules that are one set fill every line** (`AOMModuleGrid(even: true)`): eight stand 8, 4+4 or 2+2+2+2, not 5+3.
- **The first screen shows it.** What changes only further down hasn't changed for the person who opens the page.
- **The panel's readings run while they are seen** (`aomTileReads`), and a switch shows what macOS says, not what was pressed.

## 9.9.0 — the press is answered first

- **What was pressed changes at once**; what has to be built for it comes a frame later. Nothing is built for a page that was only passed on the way.
- **A sheet is as high as what it lists**, up to its most, and scrolls from there. Its list is one sunken field, never a white card on a white sheet.
- **One clock on one page.** Times beside a schedule are written as the schedule writes them (18:05), in Today, the panel and the weather.
- **A window's name stands in its own bar.** No empty strip over it.
- **An editing badge never lies on words**: they step aside while the badge is there.
- **A part that can be empty keeps its place** (an `HStack`, not a `Group`), so what stands beside it doesn't move.

## 9.8.0 — only what is in doubt

- **What is certain is done at once**; what isn't is asked in one small window, filled in as far as it is known.
- **A value has its evidence beside it**: the page, scrolled to the line the value was read from. A mark on the value says it needs a look, and what the page offers stands under its row, one press each.
- **A row that can be finished has Done on it.** Showing the thing doesn't finish it.
- **A list says what it didn't read.** "Nothing open twice" is only said of the windows that were compared.

## 9.7.0 — an answer before the list

- **A check opens with its answer**: how many, how much and by how much it is too much, in the title line; what that means under it. Then the limits, then a line for each file.
- **What was chosen is what is shown.** A file that is gone keeps its row and comes first. "3 of 4 checked" is never "3 files".
- **It meets only what was typed.** Without a limit the answer is that all files are there. A limit that can't be read isn't met.
- **A row has the reason in words with its sign**, and the one thing that helps (Fit to a Size…). Colour alone says nothing.

## 9.6.2 — it says what is so

- **Today is one surface.** Two columns with a line between, not a card for each part. The agenda has the first column to itself from three lines on; under that the agents' usage stands over it.
- **An event has a dot in its colour**, the one the day's line gives it. No bars or bands of colour beside a row.
- **In the panel, what has a time is one tile**: the weather, what comes next, the day's line, all from the same leading edge. "Open AOM" has the fill of the round buttons at the foot.

- **Not known is its own state.** What couldn't be read is never 0, Off, None or Up to date; it says that it isn't known, or how old the figure is ("Was 61%").
- **Done is said when it is done.** A press that got no answer says so. It isn't repeated by itself.
- **Undo takes back one thing**: what that press changed, and only while it is still as the press left it.
- **Ink on a color comes from `AOMContrast`**: 4.5 to 1 at least, on every accent. No view picks white by itself.
- **While a word is being composed**, Return, Esc and the arrows belong to the input method (`hasMarkedText`).
- **What a hover shows has a key or an accessibility action** that does the same.

## 9.6.1 — an empty place shows something useful

- **"Nothing" is not content.** Where a list has nothing to come, the next most useful thing stands in its place (the hours' weather on Now). The words come back only when there is nothing else to show.
- **A thing is shown once.** When the hours stand in the day's place, the weather line above them goes.
- **A panel's line serves everyone.** What only one app needs, such as when a limit begins anew, stands a press away in that app's details.
- **A glance is a figure and words**: three at most, always in one order, orange only when low. It is read as the panel opens and once a minute while seen.

## 9.6.0 — tools for one moment

- **Say only what was seen.** "Selected" is said when the dialog shows the file selected; otherwise say where it went and what is left to do.
- **The last press is the person's.** AOM selects a file and marks a word; it never presses Open, Attach or Send for them.
- **Marks belong to what they were read from.** When the window moves, scrolls or is used, they go at once and Refresh stands in their place. Nothing is read again unasked.
- **Never call a picture safe.** What was found is counted, and the message says that some can be missed.
- **Things of one name show their folder**, and only they do.

## 9.5.9 — a press does what it says

- A button that starts something never replaces what is running. Its title follows the state, and the state is read again at the press.
- What isn't known is said as what it is: "Not read", "Was 61%", "Couldn’t Check". It is never 0, empty or up to date. The last figure stays while a new one is asked for.
- An action on many things says how many before it runs. Undo takes back only what that press did.
- A failure keeps the work and the way to try again. Clearing what is done never clears what failed.
- Ask first only when something that already happened would happen again. A first try asks nothing.
- An export leaves out what is private unless it is chosen by name.
- "N more" is a button. Whatever a pointer can choose, the keys can reach, and they skip what can't be chosen.

## 9.5.8 — figures that fit

- A column of figures is as wide as its widest value in its heaviest type: lay the value over that one, hidden. No width in points, and no smaller type to make it fit. A sample for pictures holds the widest value.
- A pop-up is grey under any accent (`AOMPopUp`). Blue is for the one leading action.
- In a tool window the leading line, the section titles and the rows share one left edge. ⓘ stands with the tools when there is no leading line; no row is drawn for it alone.
- Cards in one row are one height. A value that gets copied is shown whole.
- What is hidden from a list can be brought back twice: at once where it was hidden, and later in settings.

## 9.5.7 — Quiet Native

This section supersedes earlier values and examples. The [reference index](docs/AOM-9.5.7-UI-References.md) maps the existing Exa studies to these decisions.

- Use 24 pt page margins, 16 pt below system chrome, 20 pt between tasks and 8 pt from a heading to its contents. Rows align to a 16 pt inset. Keep 28/36/44 pt list heights and the 8/12/18/26 corner steps.
- Use 17 pt semibold for a work area, 15 pt for a group, 13 pt for controls and rows and 12 pt for metadata, keys and badges. Align changing numbers with tabular digits. A primary measurement may be larger. Keep native toolbar labels and standard keyboard focus.
- Use the canvas for reading and navigation. Group related editable rows once. Use a separator between subsections. A selected row has a quiet fill. Pointer presses change fill immediately, with no accent outline. Keep contrast borders and focus feedback for keyboard navigation.
- A toolbar carries actions for its entire window. Put local actions with their subject. An empty area explains the next step with a single title and an available action. Keep all existing commands reachable on a narrow window.
- A sheet has a leading title and summary, a scrollable body, then Cancel and the named operation in a stable trailing footer. Preserve action eligibility and existing shortcuts. Keep popovers attached to their owner.
- Today leads with what needs action, activity and usage. The weather is one small button beside the date, as Menu Bar settings promise. Keep app icons and rings in the menu bar, one horizontal line of three rings in Now and named rows in Today. The capture strip stays at the top. Keep the menu bar backdrop, overlay activation guard and current confirmation policy.
- CI fixtures use inert callbacks. No setup, login or filesystem operation is allowed from a preview.

## 9.5.6 — readings, actions and recovery

- Now keeps a single row of rings. Its selected agent expands in the panel so the panel keeps the keyboard. Today uses a popover. Keep both standard periods in place and identify every other period. Show reading times, models and resets in the disclosure.
- A refresh belongs to the requested agent. A download asks once, and its sign-in follows from that. A cell whose word is Sign In does it at one press. A missing command cannot erase a valid local reading.
- Preserve the user's selection through a cancelled review. A window restore is reviewed only when the displays changed; closed apps are skipped without asking. Window restore and automation cancellation refer to a specific placement or invocation. Unrecorded steps stay unknown.
- Confirm actual switch states before reporting a change. Saved audio preferences can differ from playback. Incomplete menu bar reads count applications, never inferred missing icons.
- A quiet Today skips empty timeline ticks. Clipboard puts capture controls in the toolbar and previews rewrites before copying. Recap filters the event log by the chosen weekday.

## 9.0 — the look

The bar is an app people take for one of Apple's: System Settings, Control Center, Weather, Fitness and Clock on
macOS 27. Nothing here invents a style; it picks the parts of theirs that suit a set of utilities.

1. **White cards on a neutral page.** The page is `canvas` (#F4F4F7 / #1C1C1E) and nothing else, on every page and
   behind its toolbar, which is the system's own bar (`aomPageGround`; N004, N016, N025). A group is a white card
   (#29292C in Dark), lighter than its page in both appearances, never a grey box on white. A tool's colour is on its
   tile and on the plate of what is selected, where it says which tool. With Translucent window on, the canvas is a
   tint over the window's blur (9.10: 56 % in Light, 82 % in Dark, where a thinner one over a bright desktop takes the
   grey words under 4.5:1), never a material over a solid page, which reads as grey.
2. **Quiet native (9.0-o).** Nothing is drawn that a Mac app would not draw. `scripts/test_quiet_native.py` holds
   the parts a script can see.
   - *Four corners* (`AOMRadius`; N015, N016, N026): 8 for a control, 12 for what sits in a card, 18 for a card, an
     object or a tile, 26 for what floats or leads. They nest: a panel holds cards, a card holds wells, a well holds
     controls. No view writes a number; marks drawn at 4 pt or less keep theirs.
   - *Controls are the system's*: a text field, a pop-up (`AOMPopUp`), segments (`AOMSegmented`), a slider and a switch
     take macOS's own bezel, so they look right on every macOS. **A capsule is the one filled button, a chip, or the
     one search field of a page** (P410, N023); it is how those are found.
   - *One shadow step* (`aomCardShadow`), short and black, in Light only. A shadow with a colour is a glow, and nothing
     glows (N012, N021). Under the pointer a fill changes and nothing lifts.
   - *Flat colour*: no gradient on a tile, a ring, a card or a poster (N012, N024). Only Today's sky has one, because a
     sky does.
   - *No sparkles* (N012, N022): a symbol says what the thing is. Ask AI is a speech bubble with words in it.
   - A menu on a page ends in a small chevron (`.menuStyle(.aomSoft)`, the default); the rarer commands of a row or a
     list are three grey dots (`AOMIconMenu`). Page styles stop at the page (`aomPageToolbar`). A sheet or a popover
     opens with `aomSheet` or `aomPopover`, which bring the page's buttons along, and its default button is the filled
     one (`aomPrimaryButton`).

   *Icon tiles tell tools apart in a list*: a white symbol on a flat coloured rounded square with one hairline
   (`AOMIconTile`, corner 0.24 of its side), in Settings, on a launcher
   result and at the front of a list (28). A tool keeps one tint everywhere, no two look alike, and the white symbol is
   3:1 on each (`AOM90ThemeTests`). A page's header, a sheet's title, an empty page and a HUD have the symbol plain
   (`AOMTitleMark`), and so has a button: the sidebar has already said which tool this is. In the launcher only a page
   or a Settings pane has a tile (9.0-r; P586, N012): apps, files and captures show their own picture, and a clip, an
   action or an answer its outline symbol in grey.
   *A mark is a symbol* (9.0-s; N006, N002): never a character typed into a string (✓, ✗, ⚠, •, ❚❚). A chosen row ends
   with a checkmark symbol and the word ("Current", "Added", "In Use"); VoiceOver reads the word.
3. **One primary task per page.** Keep the relevant action or record in view at minimum window size.
   Recap reserves its large colour field for the exported image.
4. **Round shapes for amounts.** A share of something is a ring in one colour (`AOMRing`), a figure is SF Rounded with
   tabular digits and rolls when it changes (`numericText`). Meters, Focus, timers and 2FA codes all use the same ring.
5. **Glass is the system's.** Sidebar, toolbar and floating panels take the system's glass and AOM adds no wash,
   band or dimming over it. Glass never sits on a page and never on glass; tiles in the menu bar panel are plain
   light fills.
6. **What is happening now grows in one place.** Everything in progress — a recording, a Focus round, a timer, an
   agent waiting, the volume you just set, a capture — is one black island that grows from the notch (a floating
   capsule on a screen without one). Its expanded form keeps the compact form's layout and only grows it. It takes a
   value, a snap, a copy and a capture; what failed or has a second line keeps a window (`HUDPolicy.islandTakes`).
   Separate HUD windows are a Settings choice, off by default.
7. **State first, tools second.** Today answers two questions — what is now and next, what waits for me — and nothing
   else until a person adds a card (9.0-p; N014, N023, N025). The menu bar panel shows what comes next before any tool.

**Theme.** Three numbers make every surface: the base hue (0–359, 286 and nearly grey by default), the person's
accent swatch and contrast (0–100), turned into OKLCH roles by `AOMThemeEngine` (canvas, sidebarWash, group,
object, overlay, text, textGuide) for Light and Dark. Text keeps 4.5:1 at every hue and contrast
(`AOM90ThemeTests`). Settings › Appearance shows both appearances as live thumbnails.

**Contexts.** Class, Build and Everyday are chosen automatically (a class within ten minutes, a developer tool in
front) or by hand. A context's colour appears in two places: the island's rim and the dot beside Now in the menu
bar; the sidebar's footer has its glyph. Increase Contrast turns the colour off, and the context is always named in
words as well.

**Surfaces.**
- *Sidebar*: the system's own list and glass (`List(.sidebar)`) with an icon tile per page and a soft plate in the
  page's colour behind the selected one (`aomSoftSelection`, `aomRowPlate`), its title semibold, and a full-width Search field on top.
  9.18: seven pages stand first — Today, Capture, Clipboard, Window Tiling, Menu Bar, Automation, Audio — and the other
  six are under *More Pages*, folded (HIG Sidebars: disclosure controls keep the height manageable, and people choose
  what is in it). Sidebar Options › Pages Above More and a row's own menu change which; View › Show All Pages in
  Sidebar brings back the five groups (Now, Make, Arrange, Run, Machine). A page under More keeps its key, its place in
  the View menu and every way to it, and opening it that way opens More.
  One footer row holds the "AOM is on" switch, the context, More and Settings; nothing critical sits there alone.
  9.28: unselected pages have their symbol in one quiet ink; the page on screen has its tool's colour, or what its tool
  holds (`AOMSidebarTile`: the date, a copied colour or picture, the ring of a Focus round). A row's end says only what
  needs a look (`AOMSidebarValue`: agents that wait, the minutes of a round, a disk that runs short). A warning takes
  the value's place. They follow events, never a clock faster than half a minute, and ask no tool to work. View › Show Content in Sidebar turns them off.
- *Today* (9.4) says what AOM is doing and what can be done next, in the order it is looked for, and has something real
  in every part on a new Mac without a calendar. A pending request and its action share the date and weather row.
  Multiple requests have their own rows directly under it. Quick actions and *This Mac* share a surface.
  The CPU, memory, free space, battery and network readings expand to show their charts and update only while visible.
  *Recent Activity* lists work and counts beside agent usage, the next events and actions to start a session.
  A clear schedule leaves room for those actions. The rest of the day follows below.
  *Made Today*, the last things made as themselves (`AOMMadeRow`; a press takes one back), over a ruler from 06 to 24
  (`AOMDayRulerView`) with the plan, the apps the day went to, and a capture as its picture, a copy as a mark. The ruler's
  line can be held: drag it, or use ← and →, ⇧ for an hour, Return for the first thing made, Esc for now. It moves only by
  a press, a drag or a key, never by the pointer passing. Every card but Now and Next can be turned off in Customize
  Today; the hourly weather on its own sky, Focus, Recent, suggestions and what is ready to turn on can be turned on.
  Reading order, Tab order and screen order are one. The weather is the menu bar weather's city; with none chosen one
  small link offers it and nothing is asked of the network. A kind of thing has one colour wherever it is
  drawn (`AOMTint.Day`: class, event, Focus, recording, automation, D-day, agent), and its name is always beside it.
- *Recap* opens with activity counts, focus duration and a compact chart. Save as Image exports the rose poster
  without app names or window titles. The event log follows the collapsed Runs by Hour section. Expanding it
  reveals the heatmap and its table. Focus duration is independent of the activity count. Compare only with
  the person's own history, never with other
  people or an average. 9.4: one period in the toolbar, which every number on the page follows (24 hours against the
  day before, seven days against last week, all time against nothing). A dot's area is its count, an hour without runs
  has none, one in which the Mac slept or AOM was closed is hatched, and the legend is up to four dots beside each other
  with their real counts. The grid is one thing to focus: arrows, Return, Esc; Show as Table gives the figures.
- *Focus* at rest is a length of time on a ruler (`AOMTimeRuler`, 9.4): pull it, press a tick, use ← and → (⇧ for five)
  or type the minutes; the fives hold it. Under it the plan as a sentence whose words are menus ("4 rounds of 25 min
  with 5 min breaks") and one Start button. While a round runs it is one large ring with the time in it. The last seven
  days are bars beside it; timers sit under it.
- *Window Tiling* (9.4) opens on the person's own displays (`AOMLiveDesk`): the wallpaper, the Dock's apps and every
  window open on this Space, small. A small window is dragged and the real one goes there; near an edge or over a snap
  zone a white plate shows the place before it is let go, and the toast's Undo and ⌘Z put it back. Under it the chosen
  window with six places as pictures and the rest in More, then the kept layouts, each as the desk it was. Read when the
  page or an app comes to the front and after a move, never on a clock; a window's own picture only where Screen
  Recording is allowed already. Snap Zones and Tile Window are the two other views, as they were.
  The zone editor (`AOMZoneBoard`) draws the chosen zone with the ones that stand beside it: a border two zones share
  moves both, a click in the chosen zone splits it where the dashed line stands (⇧ the other way), Tab goes round the
  borders and the arrows move one by 10 pt, with ⌘ by 1. Edges snap within 8 pt to halves, thirds, quarters and each
  other; ⌘ held lets go. *Edges*, *My Zones* and *Both* turn zones on and off and take none out. On the line where two
  drop areas meet, a dragged window takes both zones.
- *Files* opens on the shelf, then Recent and Favorites side by side. The four common tools follow in one group.
- *System Tools* keeps warnings above the tools. The overview expands to show the Mac, the health score and Restart…
  Only confirmed binary settings get a switch, and the whole row is pressed. Words other than On and Off stand beside
  it ("Until 5:00 PM"). A device picker or unknown reading remains a labelled action.
  A click on a component shows its tools. The fans' curve opens from the fans, on
  the graph the equalizer uses, saved as a point is let go and never under the fan's own slowest speed.
- *Lists, details and inspectors* are cards of their own on the page (`aomPaneCard`), 12 pt clear of the
  window's edges, and a list's headers scroll with it. No full-height column with a line beside it; the resizer is a handle that shows under the pointer.
- *Menu bar panel*: 360 pt, up to three named pages (Now, System, Tools). Now opens with the same sky as Today: the
  weather and the next eight hours. Tiles come in three sizes in rows of 88 pt (9.0-q; N013, N065); while editing,
  remove is at a tile's top left and resize at its bottom right. A tile is one solid colour whatever it says: only its
  round key takes the accent while on, and the state is always a word or a figure under the name, at every size. A
  name takes two lines before it loses its middle, and is whole in the tip. A slider's knob and figure always show,
  and Mute is a button beside the slider, never under its knob (the Volume tile, offered in Edit Controls; the mixer).
  A reading's ring is one quiet blue while it is fine, orange or red with a warning glyph when it isn't.
- *Launcher*: a large search line, scopes as words (All · Tools · Clips · Captures · Files · Actions, ⌘0–⌘5),
  results with an app's or file's own icon, a tool's tile or a grey symbol, Quick Keys, ⌥1–⌥9 for a numbered row, an action bar, and a compact form that shows
  only the search line until you type or press ↓. It also answers: a sum, a unit, "timer 10m", "qr …", "password 20".
- *A changed setting* (9.4): a row that keeps a value says which (`SettingStored`) and what it is when nobody has
  chosen. Where it differs, the row has a 2 pt bar at its edge (`strongLine`, never the accent) and ↩︎ at its end, which
  puts that row back alone; the button's place is there before, so no switch moves under the pointer. Settings ›
  Changed holds them all, then who changed what (you, an automation by name, a reset, a restore) with the value before.
  A link into Settings names the row ("capture#captureFormat"): it is scrolled to and marked for a moment.
- *A long settings page* opens with about ten rows. The other sections are one line each that names the settings inside
  (`aomFoldedSections`); "Advanced" alone is no name. A setup of several settings lists what it changes before it does.
- *Settings*: System Settings' layout, 780 × 560 (minimum 680 × 480) with a 200 pt sidebar — Changed, General, Appearance,
  Shortcuts, Contexts; Modules with each tool under it; Privacy, AI, Advanced, About. A module's page opens on its
  60 pt tile, its name, one line and its switch. Search results are grouped by path; Esc goes back.
- *Island* (`AOMIsland`): compact, with a detached circle for a second activity; transient (a value change for
  1.6 s, `AOMMotion.islandTransientSeconds`); expanded when the pointer comes to it or on a click, and on a click only
  while nothing but an agent at work shows; never in screenshots. 9.4: open, it is an instrument and not a list. What it
  is stands beside the notch, its figure is as large as it goes on the left with its buttons under it, up to three
  others are small rows on the right (under the pointer a row's figure becomes what a press does), and what is done of
  something that runs is a line along the island's own bottom edge, open and closed. Always as high.
- *Capture cards*: up to three, 220 wide, stacked at the bottom left; the island says "Captured" as one arrives.
- *Clipboard strip* (⌘⇧V): square cards 180 by default, dragged between 140 and 240, on the pointer's display; a
  concealed or locked item shows no value.
- *Capture strip* (⇧⌘6): the clipboard strip turned over, along the top edge: the same glass, header, card size and
  keys, the gallery's five filters where the pinboards are, and one button to the gallery. Never a window of its own.
- *Menu bar background* (Menu Bar, General): macOS draws its bar without one. A tint of black (8, 14 or 24 %) and a
  one-point line at its foot, in a window under the bar's level: the system's own words and icons are not touched.
  None where the bar hides, in a full-screen Space or with Reduce Transparency, whose bar is solid.
- *Side by side*: a section's title is one height with or without a button (`AOMSize.sectionTitleHeight`), so two
  cards in a row start level; cards in a row share its height.
- *Tool windows* (2FA Codes, Convert Media, Color Studio, QR, Mirror, Shortcuts): rows you can click anywhere,
  a picture or a tile at the left, the result at the right, and the outcome said where you clicked ("Copied").
- *Automation* opens with its input, scope and editing controls above the steps. Full Sentence reveals the
  interactive wording and its Copy Sentence command. No interactive words are clipped when it is closed. A step's switch shows
  under the pointer, on the chosen step and wherever a step is off. *Last Runs* (`AutomationRunsSection`) tells how things
  were first and then what came of it ("Safari was in front, on battery. No step's conditions were met."), over a grid of
  the last 25 times by step. A run that didn't begin (another app, paused, still running) is there too, the same one
  counted and not listed. Red is a step that failed and nothing else; every sign has its word under the grid.
- *Folder Rules* (9.4): a rule is one sentence, and under it stands what it would do now, file by file: the name it has,
  an arrow, the name or place it gets. What is left alone says why, and the rest is one line ("41 other files stay").
- *Sound* (9.4, `AudioSoundLines`): each app that plays has a line, and the line ends at the card of the output its
  sound goes to. The straight part under the name is the volume, thick up to the value, with a tick at 100 %; its
  end is a round grip that is pulled to another card (⌥↑ and ⌥↓ do the same). The Mac's own output is the first card and
  holds its volume; outputs nothing goes to are one row each. A line is as thick as what is sent, swings with the sound
  only while something plays on the visible page, and a muted one is broken in its middle. No boxes round the apps, no
  arrows, no dotted lines. Eight lines at most; quiet apps are one row. List and Channels stay beside it, and a narrow
  window shows the list.
- *A volume is shown by ear* (9.4, `AOMVolumeScale`): 0 to 100 % is 40 dB long, above that it is the boost, and the
  decibels stand beside the percent. What is kept is the gain. A drag stops at 100 % once.
- *Curves* (9.4, `AOMCurveGraph`: the equalizer, the fans): the handles are on the curve, each takes the arrow keys and
  says its value beside it while it is moved. Neighbours make room, ⌥ moves all, ⇧ goes in small steps.
- *What it finds out by itself* (9.4: Local Servers, Repositories, Save What's Open): what waits for the person stands
  in a section on top and the rest under it, a row says the one thing that waits in the warning ink, and nothing is read
  while the window can't be seen. Stop, Leave Out and Remove are in the row or its menu; the words say what it reaches
  ("Stop vite of my-app?"). *Copy Table* shows a table as cells to correct (hairlines, the first row on the canvas) and
  says "Check the Cells" when they were worked out from positions.
- *Tool pages*: a header (`AOMPageHeader`) of one line (9.4): the state in one sentence, a pill when it needs one, ⓘ and
  at most three actions at its end. The name is the toolbar's and the sidebar's; a header writes a name only where it
  says something else (Selection Bar, 3 h 24 m tracked). `scripts/test_tool_headers.py` holds the three actions in CI.
  The page's own thing starts within 132 pt of the window's top. 28 pt margins, the main region at least 60 % of the first screen. Rarer options fold into one card that names what is inside
  (`AOMDisclosureCardStyle`).

## Current rules — Apple system chrome, AOM work surfaces

- **Keep the two layers separate.** Sidebar, toolbar and a few floating controls are the functional layer.
  Let standard SwiftUI and AppKit draw their chrome first. Reserve custom Liquid Glass for at most three
  primary control surfaces; combine adjacent custom glass controls with `GlassEffectContainer` when needed.
  Cards, lists, inspectors, canvas and empty states use standard surface colors/materials, never `glassEffect`.
- **Let the system draw the edge.** On macOS 26+, no replacement blur, dark overlay or custom titlebar
  background behind the native sidebar/toolbar. Extend the content backdrop below the system chrome with
  `backgroundExtensionEffect`. Prefer `.inspector(isPresented:)` and place custom bars in `safeAreaBar`
  on supported systems; on older macOS keep the functional fallback. Don't put two layers of chrome in one place.
- **Build with roles.** Start with system base, system/user accent and system contrast. Navigation uses icon tiles
  in each tool's tint (`AOMModule.tint`); an app icon remains source evidence, not a band.
  Status has words and, when helpful, a symbol. Group toolbar commands by task with fixed spacers; keep
  text and icon groups legible, hide the whole toolbar item and provide names for icon-only controls.
- **Read at the smallest supported window.** Respect content and window safe areas; use concentric native
  shapes where the platform exposes them and named AOM radii otherwise. At narrow widths the sidebar may
  collapse automatically, but the View command and native controls let the user reopen it. Collapse does
  not change their wider-layout preference. Keep sections at two levels and primary controls near the top.
- **Prefer boring defaults.** System text styles, leading-aligned titles, SF Rounded with tabular digits for figures,
  one shared keycap, one empty-state pattern with one sentence and one primary next action. Keep secondary
  actions discoverable rather than deleting them. Use motion only for a short state transition; no decorative
  pulse in Reduce Motion. Test Light and Dark at minimum size with Reduce Transparency, Increase Contrast
  and Reduce Motion, and keep captured frames and before/after evidence.

Sources: [Materials](https://developer.apple.com/design/human-interface-guidelines/materials),
[Sidebars](https://developer.apple.com/design/human-interface-guidelines/sidebars),
[Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass),
[Applying Liquid Glass to custom views](https://developer.apple.com/documentation/SwiftUI/Applying-Liquid-Glass-to-custom-views),
[Build a SwiftUI app with the new design](https://developer.apple.com/videos/play/wwdc2025/323/).

## Workbench behavior

**Start with a task.** Today (Workspace before 9.0) is an instrument panel for starting or continuing work, not a landing page for the app. The search entry has one purpose. Recent items, pinned tools and exceptions have different roles and appear in that order of intent; don't use cards to make equal things out of unlike things.

**One track, three views.** A surface has (1) a short context strip, (2) the instrument or collection and (3) a selected item or advanced inspector when needed. Keep navigation in the system sidebar, scope and search next to the collection, and a selection's real verb near the selected item. The same item and selection semantics survive shrinking a window and opening an inspector. Move secondary controls to overflow or disclosure; never silently remove them.

**Bench, not brochure.** Paper neutral by day, graphite by night; content surfaces and deliberate separators form the structure. One accent is reserved for focus/selection/primary action. A status communicates by words, not hue. Keep the tool's shape: a mixer is not a capture gallery, and a launcher is not an app directory. Use system type, SF Symbols, keycaps and native menus; glass belongs to actual chrome, never nested list rows. No extra decoration, continuous animation, or polling for layout.

**Fast by default.** Evaluate work only for the active surface or selected item, except background services the user already enabled. Cache shallow indexes, not live sensor output or private payloads; preserve identity and tie order as queries narrow. Publish target/action changes atomically. Measure specific workloads against the previous implementation instead of using snapshot success as a speed claim.

**Safety and access.** Keep tab identity, route and hotkey preferences, Cancel, VoiceOver labels, permission prompts, shortcut conflicts, input method composition, and exact reviewed targets. A draft cannot become execution by moving or resizing a control. The compatibility details below apply within the current visual rules above.

## The world

**Thesis.** AOM is a dozen Mac utilities in one place, and each page should read as the tool it is — a mixer, a
board, a darkroom — not as a slide that introduces it. The source is the Oracle design reports
(`/data/work/rea/aom-killer-20261126` "AOM 7.21 상용앱 역공학 기능·UI 적용 분석" §5,
`/data/work/rea/design-apps` reference spec, `/data/work/rea/aom-ux-20261117` 01–08): one title per window,
a structure per page, cards with edges, and colour that means one thing.

**Scene.** Mac power users at a desk, in daylight and in the evening, opening the main window to check or set up
something and leaving again. The app follows the system appearance; both are first-class.

**What changed in 9.4.** Each page starts with the one real thing its tool works on, not with the tool's name: this Mac
and AOM's own work on Today, the clips by what they are, the pictures at their size, this Mac's own screens, the wires sound takes. The
name is said once, in the toolbar.

**What changed in 7.39.** 7.34's "Line colours" (a coloured band and rule on top of every page, a rail with
stations beside the sections, a mark and Large Title on every page, a black plate on Audio) is retired: the user
found it "too unpretty again", and the reports name exactly that — identity colour used as decoration, every page
opening like an introduction.

## Calm canvas, real objects

**Why.** The owner: "a blue border on everything I click, and the whole app reads as AI slop" — the bar is Paste and
CleanShot X. The Oracle reports name the same tells: every page the same card rhythm (모든 페이지가 같은 카드 리듬),
screens that fill a template (템플릿을 채운 화면), wireframe look (와이어프레임처럼 보인다), colour as decoration
(색이 장식). Sources: `PASTE-UIUX-SPEC.md`, `CLEANSHOT-UIUX-SPEC.md` (Oracle `/data/work/rea/design-apps`), the
7.21 report §5, Apple HIG (focus and selection, materials, sidebars), and the four Apple design skills
(dickwu apple-design-skill, twostraws SwiftUI skill, heyimjames macOS design, rshankras Apple skills).

**Rules.**
1. *Content first.* A tool page opens on its content — the clips, the captures, the rules, the mixer — not on a
   paragraph about the tool, and not on its name, which the toolbar has. The header is one line: one short sentence, a
   state as a pill and at most three controls. A longer explanation lives behind ⓘ.
2. *Two surfaces, no more.* **Groups** (settings rows, lists, a form) are white cards (`aomCardBackground`,
   `AOMColor.group`), radius `AOMRadius.card` (18), a short shadow in Light and none in Dark. **Objects** (a clip, a
   capture, a tile, a device) are the same card one step up (`AOMColor.object`); its fill changes under the pointer.
   Fields, chips and pictures inside a card use `sunken`. A part of a card is set apart by a line or by space, never
   by another card (F14: Focus's week stood in one until 9.1). A group never holds a card that holds a group.
3. *Rhythm varies.* A page has one dominant region (a board, a gallery, a mixer, an editor) and secondary groups
   that are visibly lighter. Three cards in a row are for three things people compare or start side by side, never
   decoration.
4. *Color means one thing.* A tool's colour says where you are: its tile and the plate of a selected row. The accent is the primary action and a control that is on; green, amber and red are states, always
   with words. No colour bands or rails.
5. *Selection is a highlight, focus is the keyboard's.* A selected object gets a 2 pt accent ring just outside its edge
   (grey when the window is inactive or the search field has the keyboard); a selected row a soft plate
   (`AOMRowPlate`) light enough that its text keeps its colour. The focus ring shows only after a navigation key
   (`AOMFocusVisibility`); a click never draws one. A field shows focus as macOS draws it; a search capsule has an accent line.
6. *Interaction answers.* Hover is a 5 % fill on buttons, tiles and objects; list and settings rows show no hover
   fill, only press 10 % and selection (8.9, R-13). 0.12 s ease-out. A button or tile also dips to 97 %
   while pressed (on macOS 27 and later a glass button uses the system's own press bounce instead, R-04) and springs back (`AOMMotion.pressScale`, `pressSpring`; HIG Buttons: a custom button always
   shows its press); rows and cards change fill only, so a list never ripples, and Reduce Motion keeps the fill
   without the dip. Nothing lifts on hover. Panels open in 0.2 s, no bounce. Reduce Motion crossfades.
   An animation earns its place by telling what happened: use the build for a week, and an animation that has
   become boring by then goes (Things 3's test; 8.8).
7. *Copy is short.* Titles are nouns ("Clipboard"), state is words in a pill ("On · 1,204 clips"), buttons are
   verbs. No "is on" sentences as titles, no helper line under every row.
8. *Sidebar like the system's.* Use `List(.sidebar)` with its glass, arrow keys and type-to-select; only the
   highlight is AOM's (rule 5). Icons are 22 pt tiles in fixed colours, which HIG Sidebars allows when a colour
   helps recognise the item, as System Settings does. 9.4: or they show the one thing the tool
   holds.

## Palette

| Role | Token | Use |
|---|---|---|
| Source | Actual app icon or named semantic data series | content only |
| Tint | `AOMTint`: a full and a light colour per tool; `.tile` is the full one, flat | tiles, rings, a selected row's plate; never a card, a page or a control |
| Ground | 9.0 theme roles at the default theme: `AOMColor.canvas` (#F4F4F7 light, #1C1C1E dark), groups `AOMColor.group` (#FFFFFF / #29292C), objects `AOMColor.object` (#FFFFFF / #2D2D31), overlays (#FFFFFF / #39393D); `sidebarWash` (#EBEBEF / #18181A) only where the system draws no sidebar glass | pages, grouped content and objects |
| Context | Class, Build, Everyday | the island's rim and the Now dot only; off under Increase Contrast |
| Island | `AOMColor.island` (black in both appearances), `islandInk` white | the island only |
| Words | `AOMColor.text` and, for every quiet word, `textGuide` (4.5:1 on every ground); `.aomGuide` in a table or a list the system may paint | captions, times, counts, units, hints |
| Symbols | `AOMColor.textSecondary` (3.9:1); `textTertiary` (2:1) only for a chevron, a drag handle, a rule | never words |
| Accent | `AOMColor.accent` (the person's) | primary actions, selection, switches |
| Status | `AOMColor.success/warning/danger`, text in `successText/warningText/dangerText` | state, always with a glyph or words; small text uses the `*Text` variants (4.5:1) |

Controls never take an identity colour (Today's Start is the ring's indigo, the one exception).

## Type

- System fonts. SF Pro for every word, titles included (`toolTitle`, `cardTitle`, `section`, `focus`); SF Rounded for
  figures only (N003, P426): the island (`islandCompact`), the ring's time (`ringClock`), Recap's numbers
  (`recapNumber`), meters (`metric`, `metricLarge`), Today's times and temperature. No Expanded or Condensed width.
- One window title, in native toolbar chrome. Today can lead with the task and current context without a
  duplicate oversized title. A tool starts with its state or working control and no decorative mark.
- Rows and sentences: Body 13 regular or medium; section titles semibold; metadata 12 (`AOMFont.caption` is
  Callout since 8.4); 11 only for badges, keycaps and units (`AOMFont.badge`).
- Text styles, not fixed sizes: no numeric `.system(size:)`; sizes above Large Title live in `AOMDisplaySize`.
- Nothing in a sentence is below 12 pt, and nothing at all below 11 pt (8.4). Hierarchy comes from weight and
  colour, never from smaller type.
- Section titles (`AOMSectionTitle`, `AOMFont.section`) are Title 3 semibold in the label colour, a size
  above the rows; the count beside them stays secondary.
- Headings are title style, as System Settings sets its groups: section titles, Settings groups and the launcher's
  headers ("Recent Searches", "Show the Bar When"); articles, conjunctions and short prepositions stay lower case
  inside a title. Row labels, descriptions and sentences stay sentence case.

## Surfaces

- Groups (`aomCard`, `AOMCardSurface`, `AOMSection`, settings rows) are `AOMCardFill` with `AOMColor.pane`: see-through
  (9.10), and `AOMColor.group` with its `groupHover` and `groupPressed` where transparency is off. Glass is chrome only (toolbar, sidebar, HUDs,
  floating panels), never a card.
- Objects (`aomObjectCard`: a clip, a capture, a tile) are `AOMColor.object`, a card like the rest whose fill changes
  under the pointer. A selected object gets a 2 pt ring 1 pt outside its edge.
- Radii: control 8, well 12, card 18, panel 26, a tile's own corner 0.24 of its side; always `.continuous`. Rows and
  free content start 16 pt in, so nothing reaches into a card's round corner.
- Segments are the system's in a page (`AOMSegmented`) and in a toolbar (`aomToolbarSegments`), which draws them in
  its glass.
- Selected chips and segments take `AOMColor.labelFill(scheme)` (a soft label fill) with a semibold label; text-only
  scope chips draw no edge unless Increase Contrast or Differentiate Without Color is on.
- An instrument's master strip (`AOMDisplayPlate`, Audio's output line) is a card like any other, in both
  appearances.
- `aomPageGround` lays a page's ground once; panes inside it draw none of their own, or the tint over the window's blur
  would show twice. No bands or rails.
- Hover and press are one curve, `AOMMotion.hoverCurve` (0.12 s ease-out): rows 10 % of the label colour on press only (no hover fill),
  buttons a soft fill one step deeper plus the 97 % dip on `pressSpring`. Rows, cards and lists never scale.

## Header and sidebar

- A tool header contains its state and the actions that matter on that surface; secondary help belongs behind ⓘ.
- Navigation and keyboard equivalents have the same names and order as the View menu. The sidebar is native, with
  no custom dimming overlay. Keep the last row reachable
  at minimum size when the sidebar is open. The title and important controls do not move to the footer.

## Page structures (archetypes)

Pages share the rules, not a template. `AOMMainTab.archetype` names each page's structure.

| Archetype | Pages | Structure |
|---|---|---|
| Today | Today | Current actions, usage by agent, recent work and the day’s captures and copies |
| Hub (8.18) | Workspace | on Now a greeting and the date with today's line in words first (8.15: the Today screens of Things, Cadence and OneMacTools), then the launcher field (Raycast, Linear) with the status beside it — its menu holds Pause, All Tools and Insights — then what needs you and what runs, then three quick actions of one width in the user's order (one accent and one keycap style) with the rest as rows, then recent work beside today's counts (repeated runs are one line with a count and their times); from 900 pt Today and This Mac stack instead of sharing a switch, and each figure carries seven thin bars for its week — today in the label colour, earlier days in the guide ink; the full charts are Insights' — and the status shows a thin ring for the share of modules ready beside the count in words; Now lists no tool grids unless View › Show Tool Groups is on — View All Tools opens All Tools |
| Board | Clipboard, Recap | 9.0: Recap is the poster, the heatmap, the folded log and Ready to Turn On (see the 9.0 section); content first: Clipboard is a list with the item beside it (Notes, Mail; 7.66) — the source app's icon, the title over the kind and the source, the time at the end — and a saved Gallery choice keeps the board of cards, whose header is one neutral line with the app's icon at 16 pt. Activity opens on its chart with the period and its total beside it (the busiest bar a line under the total) and the event log under it, listing the same span; picking an hour (or ←/→ on the chart) narrows both, Esc returns; no failure filter, since a run's failure isn't recorded; totals fold away |
| Studio | Capture, Menu Bar | 9.4: one bar with the six ways to capture, each with its icon, name and keys (icons over names in a narrow window), the timer and More at its end; how much there is stands under the page's name. The gallery is a wall (`AOMPictureWall`): every line as wide as the page, every picture in its own proportions with its name and time under it, and with three days or more a rail of the days down the edge (`CaptureDayRail`; press or drag to go there). A selection pins Copy (filled), Save As… and Annotate at the bottom. The studio: the selected capture on a dark mat (Fit or 100 %; a click zooms to that point; = or ⌘0 actual size, − or ⌘9 Fit, arrows look around, Esc fits) with a filmstrip under it, the Library one click away (CleanShot); after a delete the keyboard stays on the neighbour or the empty state's action. Menu Bar: the menu bar's map — its real order across the full width, each section bracketed and counted, so the page header counts nothing while all is well — over three short lanes (picture and name side by side at every width), the selected icon's moves and settings under them; on the map ⌥← and ⌥→ move the icon into the section beside it; the other panes sit behind a Settings menu (Bartender, Ice) |
| Instrument | Audio, System Tools | the live state first: Audio's master line on one row (the output as a menu, mute and volume set in place; Devices folds the equalizer, balance, effects and input) over the apps as a table — app, output, volume, options (7.66) — or, chosen, a channel strip per app (SoundSource); since 9.4 it opens on the sound lines, with the table and the strips one click away; System Tools' Mac with its figures first (9.4), the live meter (processor, memory, disk) behind Show Chart, then the categories as a short list beside the tools, the quick toggles first; a search looks through every category |
| Flow | Automation, Folder Rules, Text Actions | list + editor; an automation row reads as its flow: the input, an arrow, the action (Shortcuts, BetterTouchTool), and a step moves between Then and Else or out of the If from its menu; the input is a filter menu beside the scope, not a row of buttons; the steps are one list in one group — a nested step sits 20 pt in per level with a hairline guide per level, Then and Else are words, and the step inspector's In row gives the path (If / Else › Else › Repeat › Then); a folder rule reads as two lines (If, Then) with the items it matches right under them; Edit Rule is a button on that title, not a tab, and a run is its own step whose last look gives the counts per change, the names that clash and the re-check (Hazel); Text Actions opens on the preview stage, with only the bar's place, its names and its triggers under it and the rest in More Options |
| Form | Window Tiling, Files, Focus, Settings | grouped rows, as System Settings, after the page's object: Window Tiling's display map with its zone sets — picked under the map while there are none, the picked set drawn full size on the display and saved only by Use; Focus's next break, large, over its reminders while one is on (with both off, what a reminder does and Turn On Eye Breaks), the Mac's idle apps and memory under them, with what is never touched in the idle rules' footer; the drag options show only while Drag to Snap is on (advanced settings folded); Files' shelf — one 84 pt line while empty, a row of files while dragged over (7.67) — then the newest downloads at the left with the favourites and tools as one quiet line each beside them, the recent screenshots and Two-Pane in Tools (Relink… for a missing favourite); Settings' appearance as one System / Light / Dark row with its window samples behind Preview, the reason the glass is solid (Reduce Transparency, Increase Contrast) right under the glass setting it overrides, saved choice and what shows apart, result groups named by their path ("Appearance › Theme") and Back to Results (Esc); 9.0: Settings is its own System Settings layout, above |

Two windows outside the main one follow the same rules. The launcher (⌥Space) opens small on recent rows —
searches, the event about to start, clips, captures, files — and opens up as you type to the results with the
selected row's summary beside them; 9.0: its scopes are chips under the search line (⌘0–⌘5), and it opens compact
— only the search line — until you type or press ↓; the footer says where the row is from, what Return does and Actions ⌘K, not the
row's name again. Return while composing text belongs to the input method.
Only a plain, nonrepeating Return committing a single final syllable in the
Apple Korean root search may also open the same visible app or AOM page.
Require the same live editor, query and result before and after native commit.
Conversions, actions, drafts and ambiguous cases need a separate Return.
The menu bar panel reads as Control Center
(since 7.54; tiles since 8.12; status since 8.13; 9.0: up to three pages — Now, System and Tools — with tiles in
three sizes, the Now page leading with the next thing and the context's dot): the app's mark, its state and one lit On/Paused switch on top,
with one round button for Arrange Menu Bar Icons…, menu bar stats and Settings…; the running session; then Status —
CPU, memory, disk and battery (the network on a Mac without one) as four meters two to a row, each a name with its
glyph, the figure large beside it, a ring and one line saying what the figure means. 9.4: a reading that is fine is
grey (`AOMTint.gray`), so the one in amber or red, always with a warning glyph, is the first thing seen; Mac Health
names its first reason ("Disk 8% free") under its word. A meter opens System Tools, the battery its charging choices; sampled every
2 s only while the panel is open, fixed readings in snapshots. Then the two daily switches as tiles (Save Copies, Drag
to Snap) — a disc with the glyph, the name and state — the whole tile its switch and lit in the accent (white type,
white disc) while on, grey while off, amber with the step in its corner when the tool needs one; a tile's chevron or a
right click opens its choices; the Drop Shelf joins them as a wide tile only while it holds something; ↑↓ walk the
tiles in order; no Sound card since 8.15 — the system menu bar's Sound control and the Audio page set the volume, and
a panel does not repeat what the menu bar already has; then one row of the person's first quick actions as round keys with their names under them, the rest a
search or All Commands away. Tiles and meters dip to 96 % and keys to 93 % when pressed. Capture's modes are quick
actions, not a tile; Warmth and On-Screen Feedback are found by the panel's search and All Commands, not tiles.
9.4, Edit Controls: a tile is dragged to its place and the others make room as it goes (`AOMTileLayout.moving`, by the
hand alone); the controls to add stand under what they are about (`AOMTileGroup`); Undo, Default Controls and Done
share one row, and the first two are always in it. A tile that can't be used says why on its second line ("No access",
"macOS 14.2"), on the smallest too. A right-click on any tile or meter begins with "Open Settings for …". What a tile
reads goes through `aomTileReads` and nothing else: it begins a tenth of a second after the tile is seen, once the page
is drawn (9.18), and ends with the panel. The panel opens as high as that page was when it last came to rest, and asks
for a new height once a frame at most: whoever changes the height calls `resized()`, never a turn later by itself.
What unfolds in a page does so in `AOMStatusPanelController.unfold`, in the time the window takes to grow. Until the
window is as high as its page, the page keeps its place and its width and has no bar (`AOMPanelScroll`); only one
higher than the screen scrolls, and its bar lies over the margin: nothing in the panel is ever set narrower for a bar.

## Design rules

Review keeps these. Until 7.58 tests read the sources to hold them; those checks were removed to shorten CI. Run-time
checks remain for sidebar contrast (`AOM757Tests`), scroll bars and the menu bar panel's placement (`AOM756Tests`).

- tool pages start with their header; no page draws a band, rail or stations; Audio opens on its master line (a card),
  then its channels; Today on its one sentence and this Mac; Capture's stage fits without
  upscaling and pans within the capture;
- no authored labels, timestamps or keycaps below 12 pt; fixed sizes that equal a text style use the style;
- no emoji as icons; menus mark the current choice with the system checkmark (`Toggle`), not "✓" in the title;
- page headers read as phrases (no "A · B" strings, no "Word — fragment" labels);
- a dotted metadata line has three parts at most (`AOMMeta`, `aomMetaLine()`); lists and sentences use commas;
- no numeric `.system(size:)`: every size is a text style, and the few above Large Title live in `AOMDisplaySize`;
- captions ≤ 60 characters (longer help goes behind ⓘ, `AOMFootnote`); one token name per role;
- a tool's tint is drawn by `AOMIconTile`, `AOMRing` or a selected row's plate, nowhere else;
- section titles, Settings groups and launcher headers are title style; the event log folds runs under their days;
  an empty display outlines the zones a first set adds; Text Actions keeps its title above the stage; no "..." in
  an interface string; a section's detail moves under its title rather than being cut; the network figure names
  the interface's kind; Edit Snap Zones… and Show Drop Shelf are offered once; Caches is
  scanned and reviewed, never deleted in one step.
- since 7.37: Appearance is one Settings item (samples in a wide pane, a picker for the same key
  in a narrow one); the menu bar map takes the keyboard and the selected icon's panel hands it back; a Compare row
  carries − or + and reads its line numbers, kind and both sides; every overlay panel releases its showing when it
  closes; Workspace groups activity by what it opens.
- Sidebar symbols must be discernible in Light and Dark. Selection must remain distinguishable with system
  contrast and when inactive. Legacy hue contrast coverage remains relevant only to semantic data series.
- since 7.56: a closing window leaves at once — `AOMHUDWindow.dismiss` orders it out and the system
  fades it as a utility window, so clicks and keys go back the moment it starts to go (7.55 faded it while it still
  took them); clean-up waits for the fade and skips a window shown again. The menu bar panel opens on its icon's
  display, measures its room down from the icon (a hidden menu bar too), closes when displays change, and highlights
  its icon while open. HUDs and panels open on the pointer's display (`NSScreen.underPointer` / `.containing(_:)`),
  never on `NSScreen.main`, which is the key window's. Scroll bars follow System Settings: with "Show scroll bars:
  Always" lists and canvases keep their bars (`AOMScrollBars`, `.scrollIndicators(.aomQuiet)` instead of `.never`);
  otherwise thin overlay bars as before. A page is as wide with a bar as without one (`aomSteadyWidth`, 9.19): a
  lazy column made narrower by its bar guesses its height anew, and the two can take turns in every layout. A
  horizontal strip (toolbar, chips, thumbnails, the Clipboard shelf) keeps `.never` either way: a bar would cover half
  its row, and it fades at its ends. A scroll chrome styles only the scroll view it sits in.
- since 7.55: a floating window comes and goes through `AOMHUDWindow.present` and `dismiss` — a
  0.16 s fade in, opacity only (0.08 s under Reduce Motion), out as 7.56 says — except where a fade would be
  captured (the recording bar, scrolling capture); the menu bar panel's height eases over 0.2 s when its content
  changes (Reduce Motion jumps).
- since 7.54: no borderless window asks for the system shadow (since macOS 26 it is a 1 px line
  round the window's rectangle, square corners outside a rounded panel) — each calls `AOMHUDWindow.configure`, and
  floating surfaces draw their own rim; a
  scroll view that hides its scroller says `.never` (`.hidden` still shows the thick legacy bar with a mouse), and
  the launcher and the menu bar panel keep a thin overlay one (`AOMOverlayScrollers`, unless Always); a list sits in a rounded
  well (`aomListWell`), never the square `.bordered` style.
- since 7.40: a running timer says its hours ("1:15:03", `AOMFormatters.clock`), never "75:03";
  Capture Area is Capture's one filled button (7.66; Record Screen until then); the menu bar panel draws its fills from `AOMMenuBarPanelStyle` and
  says "paused" on its first line with Resume; Clipboard's By Meaning is a visible switch; empty lists use
  `AOMEmptyState` with their action; corners in the views are `AOMRadius` names drawn `.continuous`; status
  colours come from `AOMColor` (no `Color.green` or `.red`); loading is a `ProgressView`, not "…"; a search with
  no match is `ContentUnavailableView.search`; a menu item that only removes is `role: .destructive` and is
  disabled rather than refused; a list names an app, not its bundle identifier (`AOMAppDisplayName`); a sheet's
  Cancel answers Esc and its primary button Return; a delete that can't be undone (a server has no Trash) asks
  first; an action reached only by double-click is an accessibility action too.
- since 7.40.1: an action on a listed server row runs on the server and folder it was listed
  from, and a question about one is withdrawn when they change; a destructive step with no undo asks (a dialog,
  or a second click in a floating panel); a side of PDF Compare never ends blank.
- since 7.42: the launcher shows the ⌘ number the View menu uses, in sidebar order; a filter that matches nothing is
  `ContentUnavailableView.search`, and ⌘F reaches a pane's filter; General stays a short pane (window gestures and
  typing have their own); a dialog's button names what runs ("Split",
  "Continue"), not "OK"; the screen says "color" and "and", not "colour" and "&" in page subtitles.
- since 7.46: a card is a group with no edge (a hairline only under Increase Contrast or Show Borders); glass is
  never a card's fill; hover and press take 0.12 s (`hoverCurve`); scope chips are text-only with a label fill for
  the selection.
- since 8.4: size follows importance (`AOMButtonMetrics`: mini 22, small 26, regular 30, large 36, extra
  large 44; since 9.10 each is a capsule). Pages and cards default to regular controls (`AOMPage`); an
  empty page's starting action is large; inspectors, popovers, tables, the floating mixer and the menu bar panel
  stay small, the dense exception Apple keeps. Icon buttons are 28×28 (`AOMIcon.hitArea`). An action or value
  appears without hover: a page's shortcut is always shown, and a selected card keeps its actions; only buttons
  over a thumbnail wait for the pointer, as in other capture and clipboard apps.
- since 8.16: a coach ring (`AOMCoachController`) points at a real control and never presses it: 3 pt, 6 pt
  outside the control, a note beside it that cannot take the keyboard; a disabled control gets a faded, dashed
  ring, one not on screen is said so in words. A drag held 0.25 s over a closed pinboard or folder opens it
  (`AOMSpringLoader`; Reduce Motion keeps the hold and drops only the animation, so a passing drag never opens
  anything) and a sentence says what the drop will do; letting go elsewhere puts the view back. A state in a chain
  (the Audio signal path) is a word at the end of its line, and the stage's tile has its colour only while it is
  applied (9.0; dashed and hatched boxes before). Controls over a floating pin or card follow the pointer's distance (`AOMApproachChrome`: full
  within 40 pt of an edge, dim after 2 s still, full for keyboard and VoiceOver focus, none on a locked pin); the
  content and its source line never fade. Guides while moving annotations show only during the drag and say
  distances in pixels.
- since 8.17: a watcher that notices something (Uninstall Sentinel) only offers: one floating card at a time,
  Review / Not Now / Ignore, and the review it opens starts with nothing checked; it is off until turned on and
  says in words when it cannot watch. A paste that a saved rule rewrote says so in the status line and names the
  way back (Paste As › Original). Tags are chips with a remove button and a typed field with suggestions; a tag
  that only some of the selected items carry is drawn dashed, one all of them carry is solid; every tag change
  has Undo. Read-only estimates (hidden space, purgeable) say they are estimates; a Collector totals what it
  holds as "up to", and nothing leaves it without a confirming alert that moves items to the Trash.
- since 8.18, as 9.0 has it: one live surface. What is running (an agent waiting, a recording, a class within ten
  minutes, a Focus round, a Paste Runbook) shows in the island, most urgent first; it hangs from the notch with its
  top exactly the notch's width, so the menu bar beside it stays clickable, opens from the notch itself (or the pill)
  when the pointer comes to it or on a click, is never in screenshots, and is gone when nothing runs; a value change (volume, brightness, a snap, a capture) shows
  in it for 1.6 s instead of its own HUD window. Values beside AOM's icon are tokens separated by " | "
  that fold lowest priority first, and the tooltip names what was folded. A Focus session states its protection
  in words ("Can pause" or "Until it ends"); a reflection after a round is one optional line with Skip, kept on
  this Mac. A secret that an automation types is shown by its Keychain item's name only, never its value, and
  moving it to the Keychain also removes it from preset backups. A feature that is off is offered with one button
  and a line saying what it does; nothing turns on without a click.
- since 9.0: a context's colour is never the only sign of it (its name is beside it) and never on a content
  surface; choosing the chosen context again goes back to Auto. The launcher's ⌘0–⌘5 pick a scope and ⌥1–⌥9 run a
  numbered row; a Quick Key is 1–12 letters or digits and is shown on its row as a keycap. A Settings page has no
  big title of its own (the toolbar names it). A Recap figure compares only with your own last week, in words
  ("+12 % vs last week"); the hour under the pointer or the keys is named with its count under the grid and to VoiceOver. A tool header holds
  at most three actions (`scripts/test_tool_headers.py` counts them). Raw sizes for all of this live in `AOMTokens.swift`.

- since 9.0-t (the Ghidra comparison of AlDente, Audio Hijack, Homerow and TextSniper): a value that was asked for and
  one that is in force are two readings while they differ ("Asked for 85%, In force 80%"; "Asked for 72%; the display
  reports 68%"). What a start is missing is written beside its button before the start, and the button then opens the
  way to settle it (`RecordingStep`). A result with nothing in it changes nothing: an empty OCR leaves the last copy
  where it was and says so (`TextCaptureController.worthCopying`).
- since 9.0-t every window over another app comes up one way: `AOMOverlayActivation.present`, `runModal` for an alert,
  `begin` for a file picker. A nonactivating panel takes the keys and leaves the app at work in front; an ordinary
  window brings AOM forward. Closing either, Esc included, gives the keys back to the app they came from. Don't call
  `NSApp.activate` or `activateForOverlay` for a new window.
- since 9.2 the main window never comes up by itself. It opens from Finder, Spotlight, AOM's menu or a button that
  names a page. An overlay, an editor, a question, a file picker and a start at login leave it where it is:
  `AOMStandIn` takes the place macOS would give it, and `scripts/test_app_activation.py` finds a call that goes round it.
- since 9.2 a control shows its value at once and saves it when it rests: a slider when it is let go, a text 0.3 s after
  the last letter and before any click or key command (`AOMTypingSave`). A list that grows with a person's files is
  worked out in the background and says "Reading…" meanwhile, never that it is empty. What nobody can see rests: a page
  behind another, a covered window, a closed panel, everything while the screen is locked.
- since 9.2 a key with a letter is compared through `AOMKeyLetter` or `KeyPress.shortcutKey`, never through
  `charactersIgnoringModifiers` or `KeyPress.key`: with the Korean input source on, macOS says "ㅊ" for ⌘C.
- since 9.3 work that can take more than a second is a task (`AOMJobs.shared.start`), never a sheet, a spinner of its own
  or a button that stays dimmed. Its row says nothing for the first second, then what it does and how far it is ("13 of
  19 files", "About 5 minutes left"), and always has a Stop, which holds inside a file as well. "Stop" leaves what is
  done, "Cancel" puts everything back. After 10 seconds it is also in the list the toolbar and the menu bar panel show,
  so its window can be closed; the work goes on. A question is asked in the row, before anything is touched, and holds up
  nothing else. How it ended stays in the row: a sum in words, each failure with its reason, and a button that tries only
  those again. A file gets its name when all of it is there. In a tool's window the row is `AOMJobFoot` or `AOMJobRows`.
- since 9.3 what can be done to a thing is said once, as a list of `AOMBarAction` in the order of `AOMVerb`. The bar at
  the foot, the right-click menu, "…", the buttons over a picture, the keys and VoiceOver's actions are all made from
  that list: the word, the symbol, the key and the place belong to the action, not to the screen. The menu has every
  action. The bar has the first few of them, and the end of a row two symbols; both end in "…", named for its thing
  ("Clip Actions"). What takes a thing away is last and in red, and never in the bar. A right-click on one of several
  chosen things is about all of them, on another thing about that one alone. The menu is AppKit's and is made anew each
  time it opens (`aomActionMenu`, `AOMActionsButton`): SwiftUI's `contextMenu` keeps the lines of its first opening. While
  it is open, a ring in the accent shows a thing it is about that isn't chosen.
- since 9.4 the menu of a capture (`asCaptureMenu`) begins with a row of symbols, AppKit's own, for what is done most: copy,
  annotate, save, pin, share. Then come the lines that open it, those that make something of it, the person's scripts,
  what AOM keeps, and last what takes it away. No other menu has such a row.
- since 9.4 a selection ends where it was made (`CaptureFinish`): the All-In-One bar has Copy, Save, Annotate and Pin at its end,
  with ↩ on the one the settings name, and an arrow, a box or a cover can be drawn on the selection with 1, 2 and 3.
  The letters choose what is captured. A picture whose marks can't be drawn opens in the editor; it never goes out without.
- since 9.4 what goes by itself says when, and with a clip goes its copy on the system clipboard. ⌥↩ on the shelf lists
  only the recipes that change the clip. Since 9.4.1 a copy that looks like a password or a key is shown, found and kept
  as any other; it is only never given to AI tools.
- since 9.4 what has a time is moved on a timeline (`RecordingTimeline`), not typed: a low band with the whole recording, a high
  one with the part around the playhead. What would be cut is painted before it is cut, the player shows the frame under
  the hand, and a limit says why it holds. ⌘Z takes back one drag or one press at a time, whatever it changed.
- since 9.4 a state has a named fill (`AOMFill`: rest, raised, pressed, chosen, on a page, on dark and in the accent) and a
  named dimming (`AOMDim`); a screen writes no opacity for one. Rows are 28, 36 or 44 high. A list takes its rows from
  `aomListRow`, which follows View › List Rows (Comfortable or Compact); what is pressed in a row stays 24 high.
- Agent usage in the menu bar panel is one line (9.5.5, the owner's choice over a table): a 36 pt ring for each app with
  the app's own icon inside and small five-hour and seven-day figures beside it. Today has the room for a table: each app
  has a name and aligned five-hour and seven-day columns. In both, show a reported zero as 0%, an absent window as a dash, and any additional period with its label.
  An unread app shows its setup or sign-in action when available. Keep all readings and times in help.
  The 18 pt menu bar rings keep their individual app icons and a dotted outline for a missing reading.
- In short windows Recap scales down its chart. Automation keeps the optional sentence folded at all heights.
- since 9.5.4 a part that folds stays as it was left (`@AppStorage`), so nobody opens it again on every visit. It is opened
  by a button pressed anywhere on its words (`AOMFoldButton`, `AOMDisclosureCardStyle`), not by a bare triangle.
- since 9.5.2 a toolbar's add button is a button with its own name, and what else can be added is in a menu beside it with
  a name of its own (`AOMToolbarMoreMenu`). A split button had one name for both.
- since 9.5.2 what is only kept, because its tool is off, is drawn thin and dotted and says so; it can still be changed.
- since 9.4 an inspector that has no room beside its page lies over it (raised). Its button is never off for want of width.
- since 9.4 words that are read at a glance, on the island and in a HUD, are one step larger in Korean (`AOMFont.glance`).
- since 9.3 choosing is one set of rules (`AOMListSelection`). An arrow moves, and with ⇧ takes in what it passes. A
  click with ⌘ takes one more in or out, with ⇧ a run. Space starts picking, where a click or Space takes one in or out;
  in a list of files Space is Quick Look, as in Finder, and ⇧Space starts it. The ⇧⌘V shelf keeps Space for the large
  view too: it is there to paste one thing quickly. Esc ends it, and the bar says how.
- since 9.3 a list whose order means something is reordered by its handle (`AOMReorderStack`, `AOMReorderHandle`): drag it,
  press ↑ or ↓ on it, or use the menu, never a pair of arrow buttons. A list that is looked through is a
  table with titles that sort (`AOMSortHeader`): up, down, and its own order again.
- since 9.3 a warning or an error has the button that puts it right; `AOMNotice` doesn't compile without one. An empty
  list says why in one of three ways (`AOMEmptyState`): nothing there yet, nothing found (with Clear Search), or it can't
  be read (with Try Again).
- since 9.3 what can come back is deleted at once, with Undo in its message and in the Edit menu. What can't come back asks
  first (`AOMDelete`), and Return answers only for things that go to the Trash. A change that could leave the Mac hard to use, like a
  display mode or the fans, waits 15 seconds to be kept (`AOMKeepOrRevert`).
- since 9.3 Save is never dim (`AOMSaveButton`): pressed too early, it says what is missing and goes there. What a page keeps
  by itself has no Save. A button that opens something names it, and the way back to how it came is "Restore Defaults".
- since 9.3 an app is chosen in `AOMAppField` or `AOMAppsField`, by its icon and name; nobody types a bundle identifier. A
  step's text field that takes values is `AOMValueField`: "/" lists what the steps before it set.
- since 9.3 a key that can be changed is read and set through `AOMKey`, and recorded in `AOMKeyRecorder`; a test finds one
  that is written into a screen. The foot of a gallery, the shelf and the launcher shows five keys at most (`AOMKeyHints`),
  what is going on first. A part of a window says where it is (`aomWindowPart`), so F6 finds it.

## Retired rules (and why)

Retired in 9.0 (sources in `docs/AOM-9.0-UI-References.md`):

- **Everything a capsule, ten radii from 6 to 32, tiles that glow in their own colour, a page lit by its tool, a
  gradient on tiles, rings and Recap, SF Rounded titles, sparkles for AI** (9.0.0): the owner found contrast and
  "decoration that looks AI-made" to be what was left to fix. See Quiet native.
- **A one-line header with its sentence behind ⓘ, full-height columns cut by hairlines, a solid accent bar for a
  selected row** (9.0's second pass, never released): the owner found it empty and too angular, "nowhere near
  Apple's". The header says what the tool does and lists are cards.
- **A day bar with blocks only** (the same pass): most of it was empty on most days. Every hour has its weather.

- **Grey groups on a near-white page** (7.46–8.18): a box darker than its page read as a wireframe. Groups are
  white cards on a grey page, as in System Settings.
- **"No tool-coloured tile", thin grey glyphs in the sidebar** (7.46–8.18): thirteen grey outlines look alike.
  macOS 27 gave sidebar icons their colour back, and System Settings' tiles are how people already find a row.
- **SF Pro Expanded for titles and figures, a coloured wash on the sidebar, a warm paper canvas** (tried in 9.0's
  first pass, never released): the width shouted on every page, and the wash hid the system's glass.
- **A giant copy of the top 2FA code, a bare list in Convert Media, a shortcut sheet with AOM's triggers only**
  (7.28–8.18): each row is the control, with its own state on it.
- **Settings as one long grouped form** (Form archetype, until 8.18): Settings is System Settings' layout with a
  sidebar, search and a Modules list.
- **One menu bar panel page** (7.54–8.18): up to three pages and three tile sizes, as Control Center in macOS Tahoe
  (MacStories).
- **A window per HUD** (`AOMHUDWindow` for volume, brightness and snaps; until 8.18): short feedback goes into the
  island. Separate HUD windows remain a choice in Settings.
- **The Hub archetype** (a greeting, the launcher field, three quick actions; until 8.18): Today's board — the
  day's ribbon and what comes next (Flighty; Things 3's Today with its calendar timeline).
- **Thirteen pages in one flat list** (until 8.18): five groups whose titles fold (Reeder's folding sidebar; Bear
  2's pinned sidebar). Since 9.18 the groups are a choice: thirteen rows and five headings were still thirteen rows
  to read before the one you wanted.
- **The Live Strip** (8.18): it became the island, which also carries the HUDs.
- **The launcher's scope menu** (7.67–8.18) and **⌘1–⌘9 to run a row**: scopes are chips on ⌘0–⌘5, so running a
  numbered row moved to ⌃1–⌃9 and, since those are macOS's keys to switch desktops, to ⌥1–⌥9 in 9.2.
- **The empty state's big glyph** (`ContentUnavailableView`, until 8.18): one sentence, what it means and one
  large button, under a tile where a page has room for one.

Retired before 9.0:

- **"Nothing scales"** (7.30–8.3): a button that only deepened its fill felt dead to the user, and HIG Buttons
  asks every custom button for a visible press state. Since 8.4 buttons and tiles dip; rows and cards still don't.
- **"Never bold"** (7.30–7.33): it flattened every page into one weight. A page title is bold at Large Title size,
  as Music and the App Store set theirs, and macOS sets sheet titles bold.
- **Line colours** (7.34–7.38): a band and rule in the tool's colour on top of every page, a rail with stations
  beside its sections, a mark and Large Title on every page, a black display plate on Audio. Retired in 7.39: the
  Oracle design report (§5.2) names identity colour as decoration and every page opening like an introduction as
  what makes the app look generated, and the user found it "too unpretty again". The mark stays on Workspace and
  in the sidebar.

## Accessibility floor

- **Words are 4.5:1 or they are not there** (9.0-n; N001, N419). Two inks, `text` and `textGuide`; the greys under
  them are for symbols. No weight lighter than regular (N003). `scripts/test_text_ink.py` holds all of it in CI.
- **Nothing says "past", "off" or "not yet" by going faint.** What has passed is struck through, a row that is off
  takes `textGuide`, and the word says which it is.
- **White on the sky** is measured, not judged: a black veil across the card's middle, a well of 34 to 38 % under
  the day's bar, and black plates, never white ones, under anything pressed (`AOMDaySky.ground`,
  `AOM90TodayTests`, every quarter of an hour, clear to covered). With Increase Contrast the sky is a card in one
  colour at 7:1.
- **A sentence shows the control it names** (N006). `Text(guide:)` draws "the hide arrow" as the symbol the menu bar
  has; tooltips, notices and VoiceOver keep the words. One name for a control, everywhere.
- **A colour of AOM's own has four forms** (N004): Light, Dark, and each with Increase Contrast, as numbers a test
  reads (`AOMInk`). Another app's colour is taken deeper or lighter until it reads (`ClipboardBannerStyle`).

Contrast 4.5:1 for text (`*Text` status colours on small text; `blueText` for blue numbers), Increase Contrast
variants for custom surfaces — the `*Text` colours darken further so they hold 4.5:1 on that mode's stronger tone
washes — Reduce Motion through `AOMMotion.resolve` and `aomAnimation`, VoiceOver labels on icon buttons,
decorative marks hidden.
Colour is never the only cue: Compare Files marks a changed row − on the left and + on the right, and VoiceOver
reads its line numbers, its kind and both sides ("a blank line" is not "nothing"). Nothing is pointer-only: the
menu bar map takes Tab, ← →, Home and End, Space or Return and Esc, draws its cursor in the system's focus colour,
announces where it is, and gets the keyboard back after a move, a rename or Deselect.

## Rows

One settings row for every page: `AOMSettingRow` (36 pt, 44 with a description, 20 pt glyph, one indent rule,
regular pop-ups and steppers, small switches; 8.4). Settings' `HubRowShell` only forwards to it; a switch row's title flips its switch through
`onLabelTap`. A description wraps to a second line before it truncates (`AOMSettingRowText.detailLines`), and so
does a section title (`AOMSectionTitleText.lines`); when a title, its detail and its button don't fit on one line,
the detail moves under the title and wraps (`AOMSectionTitleText.detailLines`).

## Content: empty, repeated, long

- **Empty** is an invitation, never a blank box or a strip of zeros: Window Tiling's map draws the display as a
  screen (menu bar, Dock) and, with no zones, draws the starter set picked under the map across that display; a
  section with nothing in it stays away until it has something (Focus's activity), so a page says "nothing
  yet" once; a control the Mac can't use isn't offered (no Wi-Fi switch without Wi-Fi hardware), never one that
  reads "None"; an empty section of the menu bar map says "Empty".
- **Repeated** entries fold: a run of the same input with the same result is one line with a count, and a log sits
  under its days ("Today", "Yesterday") with times only (Activity's event log, Workspace's recent activity).
  Lines fold by what they open — an automation's id, a capture's or a clip's — never by a title two things share.
- **Long** text that carries a reason wraps before it truncates (row descriptions, an audio strip's route error, a
  folder rule's sentence in its list: `AOMListRow(detailLines: 2)`); "…" and curly quotes, never "..." or straight
  quotes around a value in a sentence.
- **Data** uses named series with text/shape distinctions; the accent marks the chosen bar. A reading
  sits at the time it was measured, and a line breaks where nothing was measured (System Tools' processor line
  across a hidden page or sleep) instead of joining old readings to "now".
- The same choice is offered once: the starter zone sets show on the map's empty display while there are no zones, as chips after;
  Edit Snap Zones… sits beside the chosen display under the map (not in the map's toolbar, a tool card or a
  "Zones & Layouts" list as well); Show Drop Shelf is the Files header's button, not the shelf section's too.
- **Names** are the ones macOS and the page already use: the status strip names the connection by its
  interface's kind from SystemConfiguration ("Ethernet" on a Mac mini's en0, never "Wi-Fi" because it is en0),
  Capture says "Full Screen" as its button does, and a count says what it counts ("26 automation runs", not
  "26 automations ran").
- **Saved is not applied**: a value that isn't in effect says so, once. With App Audio off, the Audio header says
  the settings are kept, its strips and rows draw quiet (7.66: no "Saved" under every strip), and the route line
  names macOS's own path ("System output", "AirPlay by
  macOS"); on, it names AOM's ("Direct stream → HomePod", "Queued stream → HomePod"). Rows that wait for a switch
  dim inside their section; the title and the line saying why keep full contrast (Text Actions' Show the Bar When).
- **Panels follow the selection**: Files' inspector shows what was selected and folds while nothing is (Esc or
  Close Inspector clears it), so a first visit has the page's whole width.
- **Choices stay readable when space runs out**: a scope bar whose chips have become glyphs ends in a menu that
  names every choice; a page's toolbar holds its view choices and rare actions sit in the
  page (Activity's Reset Statistics under Totals), so the mode and period never drop into the overflow menu.
- **Actions show their targets first**: a cleanup lists what it would move, with sizes, before anything moves, and
  Cancel leaves it all (Free Up Space's Caches included; nothing deletes a cache permanently). What a scan couldn't
  read ("3 folders macOS keeps private weren't read") is said apart from "nothing found", beside the button that ran
  it.

- **A page's parts are named on the page, and only one is open** (9.23): Files, Focus, an automation, a folder rule,
  Menu Bar and the devices in Audio each name their parts in one row near the top. Nothing a part holds is listed
  in a menu only. What a page leads with (the desktop map, the lanes, the desk) stays open when a part changes.
- **All Tools is a place** (9.23): a row under Today in the sidebar and an item in the View menu. It lists pages and
  utilities by what one wants to do. The sidebar still starts with seven pages.

## How a change is checked

A UI or UX change is backed by at least 100 outside references found with a search tool (Exa) and listed in
`docs/AOM-<version>-UI-References.md` with what each change takes from them (8.15: 207 sources; 8.16: 152; 9.0:
113 for the first pass and 174 for the second, each marked as read or known only from Exa's summary).

Check a design pass against the agent design skills as well as this file: Anthropic's frontend-design (structure is
information, empty states invite, the generated-design tells), Vercel's Web Interface Guidelines (content handling,
headings, focus and motion) and UI UX Pro Max (`--stack swiftui`, `--domain ux`).

CI only (never build on the MacBook): `gh workflow run tests.yml --ref <branch>` for the suite, and
`gh workflow run ui-snapshots.yml --ref <branch>` for 84 light and dark screenshots of every page, the launcher,
the menu bar panel and the tool windows. Compare them side by side with the previous release's set before
calling a design change done. Each main-window picture has a `<name>-wN.json` beside it: the size asked for, the
window's frame and content rect in points, the scale and the PNG's pixels. A size the window didn't reach is listed
in `unverified.txt`, never passed as checked (7.36's "1320×860" pictures were 1024×674), and the 1320 pt
Automation and Folder Rules shots fail unless their list, detail and inspector are on screen (`failures.txt`).

The design review board is generated, never edited: `docs/design-board.json` holds each screen's status
(`implemented`, `verified`, `partial` with what is missing, `unstarted`); `python3 scripts/build-design-board.py
import <snapshot dir>` takes a CI snapshot set as the screens' "after" images, `build` writes
`docs/design-board.html`, and `table` prints the ledger's status table. The `AOM design board` workflow checks it.
