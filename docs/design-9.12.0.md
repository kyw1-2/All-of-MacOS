# 9.12.0 — calmer pages, ten features fewer

Asked for: take out the ten least needed features (Codex, `codex/9.12-remove`), mend what exists and write a layout spec (Astra, `astra/9.12-fixes`, `astra/9.12-layout-spec`), and a design that doesn't look generated. References: [AOM-9.12.0-UI-References.md](AOM-9.12.0-UI-References.md), 132 pages. Removed and why: [removed-9.12.0.md](removed-9.12.0.md).

## What looked generated in 9.11

- Grey slabs on white panes: two materials for one kind of thing.
- Eight equal tiles at the top of a page, none of them the main one.
- A colored square before every row, so color said nothing.
- A second sidebar, a button alone on its own line, empty ends of rows.

## From the layout spec

| Screen | Taken | Not taken, and why |
| --- | --- | --- |
| Today | Schedule and usage over the Mac's numbers; Focus and Keep Awake by the title | |
| Capture | One main tool | Six in a row with the timer and More in the toolbar. One large lead with six beside it says which one is meant, and the timer stays by the tools it works on. |
| Clipboard | | Search over the list only. The field would change its place between list and gallery, and Korean being typed could be lost. It needs a field that isn't rebuilt first. |
| System Tools | Categories as one row; eight switches four by four | |
| Text Actions | Preview first, then place and name | |
| Files | A higher drop place as the page's lead; nothing in the room Servers left | The two lists end where their own rows end. Filling the shorter one would only add an empty strip. |

The B and C screens weren't written: Astra's usage had run out.

## Mended (Astra, twelve)

Each was shown first by a failing test (CI 52414890397) and then fixed (CI 52416533655, 72 tests). The list is in the changelog. In review, one rule was widened: a printed address in brackets or at the end of a sentence counts as the code's own, so it isn't added twice.

## Kept data (Codex, unfinished)

Codex's usage ran out in the middle of its next task. It had shown four ways to lose data with failing tests (CI 52418239509).

- Capture pictures are deleted only once the index without them is on disk: taken as written.
- The 101st pinboard: mended where the loaded archive is merged. Codex's version refused every new pinboard while storage was loading or locked.
- A backup of a preset that couldn't be restored: left out. Refusing the copy also refused the restore, which is the way out of a broken preset.

## Automations with a removed step

The step's original JSON stays on disk with its place, switch and parameters. AOM shows “No longer in AOM”, skips it and runs the rest. An older version of AOM reads it as before.
