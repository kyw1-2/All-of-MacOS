# 9.18.0 measured against 9.17.0

`scripts/bench/AOM918Benchmarks.swift` in both versions' tests, on one GitHub runner (macOS 27.0.1, Apple M1 virtual,
no Accessibility permission). Whole-module release builds, in the order before, after, after, before, twice. A third
round was planned and cut off by the job's time limit, so there are four runs of each version. 9.17.0 is `edd33200`; the
9.18 side is the released code but for `AOMMainTab: Sendable`, texts and tests.

Times are of the main thread, in milliseconds: *shows* is from the press until something new is on screen, *whole* until
the page stands, *works* what the main thread did meanwhile and in the quarter of a second after it. Each cell is the
middle of the four runs' medians; the slowest presses are the middle of their 95th percentiles.

| What | 9.17.0 | 9.18.0 | Reading |
| --- | --- | --- | --- |
| Back to an open page, shows | 209 | 80 | faster in every run (197 to 322 against 67 to 112) |
| Back to an open page, whole | 266 | 248 | no difference beyond the runs |
| Back to an open page, works | 329 | 329 | the same |
| A page's first visit, shows | 88 | 52 | faster in every run |
| A page's first visit, whole | 689 | 523 | faster in every run (606 to 860 against 494 to 569) |
| A round through all 13 pages, shows | 117 | 57 | faster in every run |
| A round through all 13 pages, whole | 627 | 484 | faster, the runs touch (587 to 698 against 419 to 597) |
| **The same round, slowest presses, whole** | **1580** | **1989** | **slower in every run** (1337 to 1642 against 1718 to 2115) |
| The window shown again, works | 11 | 22 | slower by about 11, under one frame |
| Menu bar panel, Now / System / Tools, shows | 86 / 80 / 138 | 86 / 88 / 135 | no difference beyond the runs |
| The words beside the icon made | 6.2 | 5.9 | no difference beyond the runs |

## What is left

After the Menu Bar page is opened for the first time, the next presses take 1.3 to 2.6 seconds each until that page is
let go (seen press by press in debug builds). 9.17.0 has it too. Seven pages stay open instead of five, so it lasts
about two presses longer in 9.18.0, which fits the slower slowest presses above. The cause isn't found. It was only seen
on a runner, which has no Accessibility permission; whether it happens on a Mac that gave it is not known.

## Where a press between two open pages went

Debug builds with one thing changed at a time, medians of 24 presses. Only numbers of one run can be compared.

| Run | What | shows | works |
| --- | --- | --- | --- |
| 1 | 9.17.0's page host | 470, 512 | 670, 688 |
| 1 | pages compared by which one they are (`AOMKeptPage`) | 545, 362 | 670, 512 |
| 1 | without the pages' toolbars | 208, 156 | 180, 159 |
| 2 | `AOMKeptPage`, seven kept | 148, 103 | 272, 202 |
| 2 | and the toolbar a turn of the run loop later | 173, 100 | 293, 187 |
| 2 | and the toolbar a frame later (released) | 70, 90 | 298, 323 |

- The toolbar was the larger part, not the other pages being drawn up again: comparing pages by which one they are
  shows no clear gain by itself.
- The toolbar's work is AppKit laying out new items. It now comes after the page, so the page shows sooner and the work
  as a whole stays what it was.
- Hiding the items instead of taking them out was tried and dropped: a hidden page's search kept the keyboard.

An earlier run (9.17.0 alone) gave 439 / 913 / 1225 for going back to an open page. It went there after visiting all 13
pages, so it held the slow stretch above and can't be set beside the table.

## On the Mac

With nobody at the Mac, 9.17.0 used 0.70 % of one core over 43 minutes and 9.18.0 0.42 % over the 59 minutes after its
install (`ps`, January 1, 2027, one stretch each). Nothing was sampled: `sample` stops AOM's threads for a moment each
time, which can be heard.

## Not measured

Reading the menu bar's icons and the start of a Bluetooth output (a runner has neither), battery and heat.
