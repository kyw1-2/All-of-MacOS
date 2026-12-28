# 9.10.0 — big, and see-through

Asked for: the main window as good as the menu bar panel, in the manner of Control Center (large capsules pressed anywhere, few lines, see-through, all that is needed on them), and sound faults and more speed in the services (Codex). References: [AOM-9.10.0-UI-References.md](AOM-9.10.0-UI-References.md), 130 pages. The rules are in [DESIGN.md](../DESIGN.md), "9.10.0".

## Screens

| Place | Before | Now |
| --- | --- | --- |
| Switches | A small switch at the end of a ruled line | A capsule, 64 pt high: symbol, name, state; pressed anywhere, lit while on |
| Tools | Tiles and rows of their own on each page | The same capsule everywhere |
| Page | An opaque ground with bordered cards | The desktop's colour through it, panes a step lighter, no border |
| Lines | Between every two rows | Space; a line stays between panes that can be resized, and with Increase Contrast |
| Buttons, pop-ups, segments | Three shapes | One capsule |
| Choices in a setting | A pop-up at the end of a line | A capsule: name and what is chosen; pressed anywhere it opens the choices |
| Parts of a page | A small segmented control | Tabs, 44 pt high, with a symbol |
| Capture | One flat bar of small words | Eight capsules with their keys, every line full |
| Window Tiling | Places to press 38 pt high | 64×48 pt, with a shape that can be told apart |
| Audio | A line for the output, the switch in the title | App mixing beside the output, both capsules |
| Today | A card for each part | Two panes: this Mac; next, agents and activity |

The first round changed switches that stand further down the pages, so the first screens looked as before. A review of the pictures by a second model (Astra) named that and gave measures; this table's lower half follows it. Left as they were: the panel's look, the focus ruler, the gallery and the clipboard list.

## The menu bar panel

| Page | Before | Now |
| --- | --- | --- |
| System | Health and four meters | Also the connection by the second, the four busiest apps, six figures (battery time, power, heat, health, cycles, time on) and connected devices |
| Tools | 7 controls, 3 rows | 17 controls, 6 rows; three switches of the Mac, Copy Text, Focus and Lock are new |

The new readings run only while the page is seen: the connection each second, the apps each 5 seconds (one `ps`), the sensors each 10. Bluetooth is asked once if the last answer is older than five minutes. A switch shows what macOS says, not what was pressed, and says so when macOS refuses. A layout of one's own is kept.

## At rest

A 20-second sample of 9.9.0 with the CPU figure in the menu bar: 445 of the main thread's 14,358 samples were busy, and some 350 of these were macOS drawing the status item again for a figure that had moved. It is drawn twice for each new title. A percentage now waits until it has moved by three points or stood for ten seconds. Over one measured minute that is 14 drawings instead of 25. The panel and Settings follow every reading as before.

## Services (Codex, `codex/9.10-sound-speed`)

Measured on CI, the median of eight alternating runs with made-up data. Each line is one part, **not the speed of the app**.

| Part | Before | After | Times |
| --- | ---: | ---: | ---: |
| Equalizer headroom, 8 sessions, again | 16.860 ms | 0.032 ms | 527.6 |
| Equalizer headroom, 8 sessions, the first time | 17.842 ms | 1.629 ms | 11.0 |
| One second of stereo, volume as it is | 9.069 ms | 0.107 ms | 84.7 |
| One second of stereo at 70% | 8.729 ms | 7.184 ms | 1.2 |
| Automation conditions, 200 groups, 80 triggers | 55.589 ms | 2.338 ms | 23.8 |
| Automation conditions, 32 groups, 1 trigger | 9.040 ms | 3.536 ms | 2.6 |
| Sync, checking 3,000 paths | 153.793 ms | 33.806 ms | 4.5 |
| Menu bar list, 243 apps | 1.960 ms | 0.852 ms | 2.3 |
| Backup plan, 12,000 entries | 60.738 ms | 42.710 ms | 1.4 |

The samples that come out of the sound chain are the same, bit for bit.

Seven sound faults had a failing test first: `VolumeLimit910Tests`, `DuckMusic910Tests`, `Recording910Tests`, `ProcessOwner910Tests`, `PlaybackListener910Tests`, `DeviceGain910Tests`, `RestingRoute910Tests`.

Not settled: what ended one connection to macOS's audio component helper, and 19 log lines about objects already gone (one way they could come about is closed). Switching between speakers, headphones and a HomePod, and waking from sleep, need ears on a real Mac.
