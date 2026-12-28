# 9.9.0 — it answers first

Asked for: the services as fast as they can be made (Codex), and the screens gone over with more references and the Ghidra data (here). References: [AOM-9.9.0-UI-References.md](AOM-9.9.0-UI-References.md), 150 pages.

## Screens

| Place | Before | Now |
| --- | --- | --- |
| Changing the page | The sidebar moved only once the new page was built | The sidebar and title change with the press; an unbuilt page follows a frame later |
| Arrow keys down the sidebar | Every page passed was built | Only the page stopped at is built |
| Island, no more than one thing | Its title slid to the notch, or off centre without one | It keeps its place |
| Capture viewer | An empty title bar over a header | One bar |
| Review sheets | One fixed height, a broken outline round the list | As high as what they list, one sunken field |
| Today | 18:30 in the schedule, 2:14 AM beside the limits | One way of writing the time |
| Clipboard rows | An empty line took one of the lines shown | Empty lines are left out of the row, not of the clip |
| Edit Controls, small tiles | The resize badge lay on the value | The value steps aside while editing |
| Files | "Shelf gestures and the Open and Save helper are off.", cut in a narrow window | "Its gestures and Open and Save helper are off." |

What the tests hold: with a page that isn't kept, the press changes the selection and leaves the old page standing; of three pages chosen in one turn only the last is built; each press tells the views once. How long a page takes to build is the same as before: the change is in what comes first and in what is not built at all.

Measured after the release: 9.8.0 and 9.9.0, optimised builds, by turns on the same two CI machines (virtual, slower than a Mac; the ratio counts). The middle of the 13 pages:

| | Machine 1 | Machine 2 |
| --- | ---: | ---: |
| A page never opened, until the press is answered | 845 → 153 ms | 948 → 178 ms |
| A page built again, until the press is answered | 996 → 206 ms | 980 → 196 ms |
| The page's own work (processor time), never opened | 865 → 864 ms | 1,015 → 1,011 ms |
| Six pages in passing, processor time | 1,722 → 1,217 ms | 1,911 → 1,290 ms |

A page that is kept, the launcher, the clipboard, the captures, the panel and Settings show no difference beyond what the two machines disagree about.

## Services (Codex, `codex/9.9-speed`)

A debug build on CI, the median of eight alternating runs with made-up data. Each line is one part, **not the speed of the app**.

| Part | Before | After | Times |
| --- | ---: | ---: | ---: |
| Folder Rules, the extension doesn't match | 9.421 ms | 0.020 ms | 463.8 |
| A copy seen before, near the front | 2.093 ms | 0.0054 ms | 389.4 |
| Picking 3 recent clips of 3,000 | 3.667 ms | 0.024 ms | 149.9 |
| Paste Once, 100 clips looked at again | 155.086 ms | 1.871 ms | 82.9 |
| 128 reminders looked up | 3.142 ms | 0.043 ms | 72.6 |
| 64 reminder times written | 17.453 ms | 0.781 ms | 22.3 |
| Agents' help text, 30 times | 3.161 ms | 0.162 ms | 19.5 |
| Recent files, 10,000 with one time | 381.449 ms | 23.074 ms | 16.5 |
| File search, the best 200 of 16,000 | 154.698 ms | 9.606 ms | 16.1 |
| Recent files, 12 of 10,000 | 33.464 ms | 3.021 ms | 11.1 |
| Fields of a receipt | 80.403 ms | 16.055 ms | 5.0 |
| Folder Rules, a PDF rule | 13.600 ms | 2.718 ms | 5.0 |

The order of results is the same; tests compare both ways.

## What others use

A count of public API names in 37 reference apps on the analysis server (Ghidra output; AltTab, Ice and Thaw left out for their license). A 0 or a low count doesn't prove that an app doesn't use it.

| What | API name | Apps |
| --- | --- | ---: |
| Menus beside the window | NSMenuItem | 28 |
| Keys for them | keyEquivalent | 27 |
| Help under the pointer | setToolTip | 21 |
| Popovers | NSPopover | 16 |
| Keeping what was made once | NSCache | 9 |
| Focus that follows the keyboard | FocusState | 9 |
| Quick Look | QLPreviewPanel | 5 |
| Less motion when asked | accessibilityDisplayShouldReduceMotion | 5 |

AOM has all of these already, so the count led to no new control; it spoke for keeping the native ones. No decompiled code, constant, string or icon was used.
