# 9.28 — a quieter Today

The goal was to remove the feeling of a dashboard that shows everything at once:
one lead, a small number of secondary facts, and detail on request.

## References and what was taken

| Reference | Principle used in AOM |
|---|---|
| [Samsung One UI — One Thought, One UI](https://design.samsung.com/global/contents/one-ui/) | Remove decoration that does not help the task; let the essence stand out; make less important information quieter. |
| [Samsung Developer — One UI overview](https://developer.samsung.com/one-ui/index.html) | Focus on the task at hand; use focus blocks to draw the eye to the content that should be emphasised. |
| [One UI design guide](https://design.samsung.com/global/contents/one-ui/download/oneui_design_guide_eng.pdf) | A focus block is for a small number of related items. Important content is high; do not show several structural levels competing on one screen. |
| [Samsung Developer — Visual depth](https://developer.samsung.com/one-ui/structure/visual-depth.html) | Do not overuse blur, dim or shadow; one clear hierarchy rather than layered effects. |
| [One UI 4 — One Way, Your Way](https://design.samsung.com/global/contents/one-ui-4/) | Classify information in layers, make secondary information monotone, reserve strong colour for warnings or important actions. |
| [LG webOS TV design principles](https://webostv.developer.lge.com/develop/guides/design-principles) | Keep it simple; fewer ideas on screen; fewer features and a flatter hierarchy; consistent controls and terminology. |
| [Figma Learn — define your design system](https://help.figma.com/hc/en-us/articles/14552740206743-Lesson-2-Define-your-design-system) | Limit type and colour roles; use a consistent spacing/grid rhythm and functional hierarchy rather than decorative variety. |
| [Figma — typography systems](https://www.figma.com/best-practices/typography-systems-in-figma/) | Use a small set of type styles and consistent line spacing; hierarchy comes from role, weight and space, not from more sizes. |

## Applied to Today

- The header is the date and weather. The four-part daily tally is gone; it
  duplicated the Recent Activity rows.
- Next is the only focus block. The secondary lines under it are plain time,
  name and place, without a second row of coloured dots.
- Agent Limits shows one number and one thin bar for the limit with the least
  room. The 5-hour/weekly table and every reset stay in the menu bar and
  Settings; Today writes a reset only when a limit is nearly used up.
- DeepSeek Harness internal usage is no longer an agent source. AOM does not
  read `dsh-codex.json`, and the three remaining agents are Claude Code,
  Codex and Antigravity.
- This Mac shows processor, memory and the battery (or storage) in a plain
  section. Storage, network and charts remain in System Tools.
- Secondary lists are capped: Next 3 before More, Made Today 4, Recent
  Activity 3. The two side columns have no card surface, so the focus block
  is the only strong container near the top.

The existing design tokens, 8-point spacing rhythm and type styles are kept;
no new colour or font is introduced.

## Reference screens actually opened

- One UI layout guide images: `layout_basic_img-01`, `-10`, `-11`, `-14`, `-15` (viewing area margins, focus-block types, grouped list, card/list/image decisions).
- One UI 4 article and its section images (the colour and weather/calendar/health examples): strong colour only for the state that matters, secondary information in monotone grey.
- Things 3 design study hero image and article: mostly neutral surface, colour only for Today/Deadline/Evening, list-and-whitespace instead of a card for every row.
- SaaS UI article with real dashboard screens (Mixpanel, Olvy, Outplay, PandaDoc, PostHog): one focal signal, deliberate spacing rhythm, task-specific screen rather than the same dashboard grid.
- Figma Community files chosen:
  - [macOS 27 UI kit](https://www.figma.com/community/file/1651309434229735362/macos-27): native macOS sidebar/toolbar/table hierarchy and materials; keep AOM's native window chrome instead of imitating a web dashboard.
  - [Linear Design System](https://www.figma.com/community/file/1360217143064610932/linear-design-system): quiet neutral canvas, compact list rows, one accent for selection/primary action.
  - [Raycast UIKit](https://www.figma.com/community/file/1239440022662828277/raycast-uikit): command surfaces read as a focused list; shortcuts are hints, not competing buttons.
  - [Granola for macOS](https://www.figma.com/community/file/1621324496539635584/granola-macos-the-ai-notepad-for-back-to-back-meetings): one working surface leads, secondary controls recede until needed.
  - [WhatsApp Desktop for macOS](https://www.figma.com/community/file/1485395366629964492/whatsapp-desktop-ui-for-macos): list/detail separation and hover-revealed row actions.

## Page-by-page application

| Page | What was wrong | Applied |
|---|---|---|
| Sidebar | Every page icon had its own colour; normal values (last copy time, mixing off, disk free, remaining focus) competed with warnings. | Unselected icons use one quiet ink, the selected page uses the tool colour. Recording/paused/locked/review and waiting-agent states remain; ordinary values and folded counts are gone. |
| Today | Four-count header, two-column agent table, five readings, six-row activity, coloured dots, boxed secondary blocks. | Date/weather only; Next is the focal card. Agent Limits is one line per agent with a short always-visible reset and one figure/bar. This Mac shows 3 readings in a plain section. Secondary lists are shorter; dense rows are neutral. |
| Capture | Capture tools, library title, filter row and selection row stacked over the photos. | One compact tool row (Area, Screenshot Modes, Text, Record, More), timer folded into More, redundant library title removed; filter and library actions share one row. Photos start higher. |
| Clipboard | Board row carried Shelf/Save History/Hide Contents/Tools, then search/filters, then toolbar actions. | Board row keeps Open Shelf and Clipboard Tools; Save History/Pause already lives in History Options, Hide/Show Contents added there. Search and filters share the next row. |
| Automation | Each row had title, When line, Then line and scope/last-run line. | Two lines: name and a single condition/action line. Scope, last run and full flow stay in the editor/inspector when selected and in the row help. |
| System Tools | Seven equal readings, nine equal category capsules above tools, eight toggle cards. | Abnormal readings come first. Favorites and four common toggles lead; remaining toggles fold into More Toggles. Categories become one Browse Categories menu and All Tools, placed after the switches. |
| All Tools | Repeated large coloured icon tiles and long descriptions. | Small monochrome icons, one-line names/descriptions, full detail in help. |
| Files | Every favorite row exposed Open and Remove. | Row actions fade in on hover; right-click menu and VoiceOver actions remain. |
| Recap, Focus, Window Tiling, Menu Bar, Audio, Text Actions, Folder Rules | Reviewed in the before/after set. Their main job already leads (chart/log, timer, display map, icon placement, mixer, action list/detail, rule list/preview). | No forced redesign. Existing task-specific hierarchy and controls are kept. |

## AI-slop self-check

- Everything a card? No: Today's Agent Limits and This Mac, Sidebar rows, Automation rows, All Tools rows and Files favorites use canvas/space/lines; the focus card is reserved for Next and the primary tool surfaces.
- One uniform gap everywhere? The heading-to-content gap is tight; sections are separated by the larger section gap.
- No focal point? Next is the largest object on Today; Capture starts with the photos; Clipboard keeps list/detail as the body; System Tools leads with findings and common switches.
- Colour everywhere? Sidebar is neutral until selection; dense agenda rows are neutral; semantic warning/accent colour is reserved for attention, selection and primary action.
- Same dashboard repeated? Capture is a gallery, Clipboard is list/detail, Automation is a list/editor, System Tools is readings/switches, Files is workspace/list.
- Copy repeating the title or inventing status? Header tally, library title, row metadata and ordinary sidebar values were removed from the face of the page and kept in tooltips/inspectors.

## Second pass

Looked at again beside Things 3, Granola and Raycast on the Mac, iStat Menus 7 and Apple's own guidelines for layout,
sidebars and toolbars. Nothing was removed; this is where things stand now.

| Page | Still wrong after the first pass | Now |
|---|---|---|
| System Tools | Seven readings of one weight; a menu hid whether the other toggles were on; the lower half was empty. | Four large figures, out of range first, and one line for the rest. Every toggle with its switch in one list. Categories as plain rows with their counts. |
| Capture | Three rows over the pictures at 1320 points, and the unsaved count twice. | One row: Capture Area, Record Screen, More; then filter, size, Select and Quick Look. |
| Menu Bar | Ten names in two rows before the map. | Four places, the one on screen, and All Settings with the same two headings. |
| Audio | Four layers before the mixer. | Tabs, layout and scope on one line; the app count is gone. |
| Clipboard | Two filled buttons. | Copy only. |
| Today | The agents' bars sat under their figures; Recent Activity was one more card. | Bars and figures have columns; Recent Activity stands on the page. |
| Automation | A shortcut's row didn't say its keys. | Keys, then what it does. |
| All Tools | Setup Guide alone on a second line of filters; tall rows in one column. | Setup Guide beside the search; lower rows in two columns. |
| Recap, Focus, Text Actions | Three buttons by the title, closing cards, the same sentence twice, setting capsules. | One button and a menu, plain closing rows, said once, setting rows. |
| Files | Row buttons could take the keyboard while invisible. | They show when the keyboard is on them. |
| Sidebar | A running Focus round and a full disk said nothing. | Both speak, and only then. |

Window Tiling and Folder Rules were looked at and left as they were.
