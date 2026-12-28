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
