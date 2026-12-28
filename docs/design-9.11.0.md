# 9.11.0 — five small helpers

Asked for: more speed (Codex), about five more utilities (back ends by Astra, `astra/9.11-utilities`) and screens for them that leave the design as it is. References: [AOM-9.11.0-UI-References.md](AOM-9.11.0-UI-References.md), 125 pages.

## Where they are

No page, pane, switch or shortcut was added. Each one stands where the thing it works on is already in hand, and nowhere while it doesn't apply.

| Utility | Shown | Also under |
| --- | --- | --- |
| Total of a selection | In the Text Actions bar, in Calculate's place, when the selection is a list of amounts | |
| Copy as Steps | The menu of two or more captures or pictures, after Copy | Files → Tools, launcher |
| Weekday dates | The launcher's answer row | |
| Spreadsheet Cells | Clipboard → Paste As, when the clip has a Markdown table | |
| Make a Copy for Excel | A CSV's menu, after the copy for Windows | Files → Tools, launcher |

## What they leave alone

- A total is only offered when every line is one amount and all have one currency. Nothing in the selection is replaced.
- Pictures and CSV files are read only. The copy for Excel gets a new name beside the original; where that folder can't be written to, AOM asks once for another.
- Files that are only online are not downloaded.

## Speed (Codex, `codex/9.11-speed`)

Measured on CI (debug build, 3 vCPU), the median of eight alternating runs with made-up data. Each line is one part, **not the speed of the app**.

| Part | Before | After | Times |
| --- | ---: | ---: | ---: |
| Launcher, base list of 563 rows made ready | 1.048 ms | 0.0038 ms | 276 |
| Panel, 3 recent copies of 3,000 (one pinboard locked) | 1.539 ms | 0.0068 ms | 227 |
| Expiry badge, 20 times over | 21.307 ms | 0.169 ms | 126 |
| Clipboard search index, 512 clips | 424.902 ms | 5.218 ms | 81 |
| Launcher, 20 recent copies (one pinboard locked) | 1.446 ms | 0.028 ms | 51 |
| A pinboard of 3,000 in order | 45.300 ms | 2.737 ms | 17 |
| Clipboard search among pictures | 22.185 ms | 3.266 ms | 6.8 |
| Launcher, search within a group | 9.949 ms | 2.704 ms | 3.7 |
| Launcher, ranking for one letter | 10.815 ms | 3.649 ms | 3.0 |
| Launcher, ranking for four letters | 3.936 ms | 2.093 ms | 1.9 |
| Clipboard search | 13.022 ms | 7.133 ms | 1.8 |
| Capsules laid out, 100 times | 5.396 ms | 3.173 ms | 1.7 |

The launcher keeps at most 600 clipboard rows after searching instead of every one it met.
