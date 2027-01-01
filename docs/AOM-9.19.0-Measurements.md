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

## Who had it

Only a Mac set to **Show scroll bars: Always** (System Settings, Appearance). Otherwise `AOMScrollChromePolicy` makes
the bars of a window in use thin a tenth of a second after a click, and thin bars take no room. The benchmarks' windows
aren't in use, so they kept the wide bar of a Mac without a trackpad; that is why 9.18.0 showed it there.

The seven presses after the Menu Bar page's first visit, debug builds, medians:

| Scroll bars | whole, 9.18.0 | whole, now | works, 9.18.0 | works, now |
| --- | --- | --- | --- | --- |
| Wide, as in 9.18.0's measurements | 1576 | 677 | 1863 | 571 |
| "Always" | 1346 | 860 | 1566 | 664 |
| Thin, as in the app by default | 600 | 470 | 707 | 570 |

"9.18.0" here already has 9.19's backend fixes. The two sides ran on different machines, so only the large steps say
something: the last row is no gain.
