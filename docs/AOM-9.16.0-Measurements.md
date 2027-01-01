# 9.16.0 measured against 9.15.1

The UI/UX specification, part 13. `scripts/bench/AOM916Benchmarks.swift` in both versions' tests, built and run on one
GitHub runner (macOS 27.0.1, 26A434, Apple M1 virtual), in the order before, after, after, before, three times. Debug
builds: the numbers compare the two versions and aren't those of the released app.

Commits: 9.15.1 `a7a59822`, 9.16 `bd263e39` and its benchmark file. Middle of six runs' medians and of their 95th percentiles, in milliseconds.

| What | 9.15.1 median / p95 | 9.16 median / p95 | Reading |
| --- | --- | --- | --- |
| The runner alone (the same arithmetic) | 62 / 80 | 54 / 65 | how much the machine itself moves |
| Searching 10,000 clips, 10 searches | 92 / 136 | 87 / 131 | no difference beyond the runner |
| A page's first visit, 13 pages | 566 / 1002 | 561 / 895 | no difference beyond the runner |
| Going back to a page, 13 pages | 515 / 960 | 537 / 896 | no difference beyond the runner |
| A key in the launcher, 2,000 items | 4.4 / 9.0 | 6.6 / 11.6 | slower by about 2 ms: Korean words and order-free words are looked at. Under one frame (16.7 ms) |

Not measured here, and why:

- Reading the menu bar's icons: a runner gives no app the Accessibility permission, and its menu bar is empty.
- Several displays, a HomePod, battery and heat: a runner has one virtual display and no such hardware.
- The released build on the user's Mac: nothing was measured there, so as not to disturb the work on it.
