# 9.19.0: the slow presses after the Menu Bar page

What [9.18.0's measurements](AOM-9.18.0-Measurements.md) left open: after the Menu Bar page was opened for the first
time, the next presses in the main window took 1.3 to 2.6 seconds each. `scripts/bench/AOM919Benchmarks.swift` presses
through the pages in several orders, on GitHub runners (macOS 27.0.1). Times are of the main thread, in milliseconds.

## Why

- macOS's wide scroll bar takes 17 pt from the page beside it. In a window of 1320 × 860 the Menu Bar page is 660 pt
  high and has room for 623, so its bar came.
- The page, now 1007 pt wide, had its lazy column guess its height anew: 543. That fits, so the bar went. At 1024 pt it
  guessed 472, then found 660, and the bar came again.
- The two took turns in every layout of the window, 200 to 550 times for one press, and behind other pages too, since
  the last seven stay open. So each press waited until the Menu Bar page was let go.
- It took the page's first visit in the process: only then does the list of icons arrive while the page is shown.

A page is now as wide with a bar as without one (`aomSteadyWidth`, in `AOMPage` and on the Windows page). With "Show
scroll bars: Always" the bar has its room from the start; otherwise it lies over the page's margin.

## Release builds, side by side

9.18.0 (`0b7893b7`) and this branch (the code of `20afd675`, with the eight backend fixes) on one runner with wide
scroll bars, whole-module release builds, in the order before, after, after, before, twice. Each cell is the middle of
the four runs: of their medians, and for the slowest presses of the slowest of the seven and of the round's 95th
percentiles.

| What | 9.18.0 | now | Reading |
| --- | --- | --- | --- |
| The seven presses after the Menu Bar page's first visit, shows | 207 | 44 | faster in every run (154 to 328 against 41 to 49) |
| The same, whole | 1089 | 436 | faster in every run (1026 to 1100 against 363 to 449) |
| The same, works | 1369 | 531 | faster in every run |
| The same, slowest press, whole | 1773 | 651 | faster in every run (1423 to 1820 against 593 to 1058) |
| A round through all 13 pages, whole | 424 | 410 | no difference beyond the runs |
| The same round, slowest presses, whole | 1556 | 726 | faster in every run |
| Back to an open page, shows | 76 | 73 | 9.18.0's gain stays |
| Back to an open page, whole | 223 | 195 | no difference beyond the runs |
| A page's first visit, whole | 412 | 451 | no difference beyond the runs |

## Who had it

Only a Mac set to **Show scroll bars: Always** (System Settings, Appearance). Otherwise `AOMScrollChromePolicy` makes
the bars of a window in use thin a tenth of a second after a click, and thin bars take no room. The benchmarks' windows
aren't in use, so they kept the wide bar of a Mac without a trackpad; that is why 9.18.0 showed it there.

With thin bars, set as the app sets them, the same seven presses were never slow: 392 whole and 516 of work in 9.18.0,
460 and 520 now (release builds, four runs each on one runner, 362 to 751 against 380 to 509). With the system set to
"Always" they were, for all the policy does: 1346 whole and 1566 of work, now 860 and 664 (debug builds, one run each
on machines of their own, so only the size of the step says something).

## Memory

After the round AOM held 224 MB in all four runs of 9.18.0 and 241 in all four of this branch. To see where that came
from, the old and the new page were put in one release build behind a switch and measured in turn: 234, 251, 242 and
209 MB with the old page, 242, 225, 242 and 224 with the new one. What a process holds jumps by about 16 MB from run to
run of the same code, so the 17 MB say nothing about a version.
