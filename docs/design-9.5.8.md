# 9.5.8 — figures that fit

What was looked at, what was wrong, and what changed. References: [AOM-9.5.8-UI-References.md](AOM-9.5.8-UI-References.md).

## Found in the pictures of 9.5.7

| Where | What was wrong | Now |
| --- | --- | --- |
| Menu bar panel, agent usage | "100%" was cut to "10…": its column was 32 pt wide. The sample had no full limit, so no picture showed it in the panel. | The column is as wide as "100%" in its heaviest type. The sample has a full limit. A test measures it. |
| The same, a word in place of figures | "No answer" ran into the next ring | A longer word takes its own room |
| Settings, Audio, Menu Bar | Pop-ups were blue there and grey elsewhere: the window's accent reached them | Grey everywhere |
| Tool windows | The leading line began left of the section titles; without one, ⓘ had an empty row | One left edge; ⓘ stands with the tools |
| Compare | A long file name was cut in a 280 pt well in a wide window | The well grows with the window |
| System Tools | A name on two lines made its card taller than the ones beside it | Cards of one row are one height |
| Archives | Rows began left of the title; sizes were bold | On the title's edge, in body type |
| Color Studio | The NSColor value was cut in the middle | Whole, on two lines where needed |

## The analysis notes, checked against AOM

| Note | State |
| --- | --- |
| Folder helper: leave one folder out of the recent ones | Added, with Undo in the panel and Show Again in Files |
| Folder helper: reach the recent folders in a long list | Added: the lists' names stand over it when it does not fit |
| Capture: more than the first results, save several | Already there |
| Clipboard: clear the filters or the search | Already there |
| Files: open on the other side, retry what failed | Already there |
| Paste Stack: progress, skip, put back | Already there |

## Evidence

Counts of public API names in the analysis of 37 apps (GPL apps left out), as apps / functions. They show what is common, not how any app does it. No decompiled code, constant, string or icon was used.

| Name | Apps | Functions |
| --- | --- | --- |
| lineLimit | 13 | 323 |
| monospacedDigit | 13 | 168 |
| truncationMode | 9 | 160 |
| minimumScaleFactor | 7 | 48 |
| fixedSize | 4 | 411 |
| ViewThatFits | 3 | 6 |
| contextMenu | 12 | 262 |
| undoManager | 7 | 36 |
| setToolTip | 21 | 183 |

Figures here are not scaled down to fit: beside two others, a smaller one reads as a lesser value.
