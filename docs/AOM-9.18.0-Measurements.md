# 9.18.0: what was measured

`scripts/bench/AOM918Benchmarks.swift`, on GitHub runners (macOS 27.0.1, Apple M1 virtual, no Accessibility
permission). Times are of the main thread, in milliseconds: *shows* is from the press until something new is on screen,
*whole* until the page stands, *works* what the main thread did meanwhile and in the quarter of a second after it.

## 9.17.0, release build

Whole-module release build, the middle of six runs' medians and of their 95th percentiles.

| What | shows | whole | works |
| --- | --- | --- | --- |
| A page's first visit, 13 pages | 76 / 325 | 377 / 646 | 465 / 726 |
| To and fro between two open pages | 439 / 736 | 913 / 1333 | 1225 / 1615 |
| A round through all pages | 89 / 282 | 417 / 849 | 482 / 988 |
| Menu bar panel, Now | 65 / 105 | | 75 / 163 |
| Menu bar panel, System | 60 / 87 | | 66 / 93 |
| Menu bar panel, Tools | 104 / 139 | | 109 / 702 |

Going back to a page that was still open took longer than building one. That was the stutter, and the audit didn't
name it. 9.18.0 beside it, in the same build on the same machine, was still running when 9.18.0 was released.

## Where a press between two open pages went

Debug builds with one thing changed at a time, medians of 24 presses. Only numbers of one run can be compared: the
machines differ by half.

| Run | What | shows | works |
| --- | --- | --- | --- |
| 1 | 9.17.0's page host | | 670, 688 |
| 1 | the same without the pages' toolbars | | 180, 159 |
| 2 | pages compared by which one they are (`AOMKeptPage`), seven kept | 246 | 393 |
| 2 | and the toolbar a turn of the run loop later | 154 | 280 |
| 2 | and the toolbar's items hidden instead of taken out | 182 | 356 |
| 2 | without toolbars | 77 | 83 |
| 3 | pages compared by which one they are, seven kept | 148, 103 | 272, 202 |
| 3 | and the toolbar a turn of the run loop later | 173, 100 | 293, 187 |
| 3 | and the toolbar a frame later (released) | 70, 90 | 298, 323 |

- Half of the work of a press is AppKit laying out the toolbar for new items. It can't be made smaller from here, so it
  comes after the page: the page shows as soon as it would without a toolbar, and the work as a whole stays what it is.
- Hidden items were dropped: a hidden page's search kept the keyboard.

## On the Mac

9.17.0 used 3.6 % of one core over 105 minutes of ordinary use on a MacBook Air (`ps`, January 1, 2027). Nothing was
sampled on it: `sample` stops AOM's threads for a moment each time, which can be heard.

## Not measured

Reading the menu bar's icons and the start of a Bluetooth output (a runner has neither), battery and heat.
