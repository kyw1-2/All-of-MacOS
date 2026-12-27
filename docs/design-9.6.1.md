# 9.6.1 — Now, with something in it

Asked for: hourly weather where the menu bar panel said "Nothing planned today", and something of general use where it said when a Codex limit begins anew. References: [AOM-9.6.1-UI-References.md](AOM-9.6.1-UI-References.md).

| Place | Before | Now |
| --- | --- | --- |
| The day, with nothing to come | "Nothing planned today" | The weather now, what the rest of the day brings, and the next eight hours |
| Under the agents' rings | "Codex weekly limit resets 8:05", only from 90% on | Battery time left, free storage, and the emptiest connected device or the memory in use |
| The weather line above the day | Always there | Goes when the hours stand in the day's place |

## Why these three figures

A count of public API names in 37 reference apps on the analysis server (Ghidra output; AltTab and Thaw left out for their license, Dropover has no binary). The number is in how many of the app's functions the name appears. A 0 doesn't prove that an app doesn't use it.

| What | API name | Apps where it appears |
| --- | --- | --- |
| Battery and power | IOPSCopyPowerSourcesInfo | menew 3, SaneBar 2, Lunar 2, KeepingYouAwake 2, AlDente 7 |
| Free storage | volumeAvailableCapacity, statfs, NSFileSystemFreeSize | menew 3, Capso 2, Hammerspoon 3, Marta 3, ForkLift 6, AppCleaner 3 |
| Memory and processor | host_statistics | menew 5, Hammerspoon 2, Lunar 3, eqMac 2, Pure Paste 2, PastePal 3, Shortcat 2 |
| Calendar | EKEventStore | menew 9 |
| Weather | WeatherKit | none |

Power, storage and memory are what general utilities read most, and AOM reads all three without a permission. The battery of a connected device needs none either.

## States

- **Hours**: no city offers Add Weather… beside "Nothing planned today". Weather turned off, or not read yet, leaves the words. The row of rain chances is there only when one of the eight hours has 20% or more.
- **Battery**: "4 h 10 min left", "On battery" while macOS has no estimate, "Charging", "Plugged in". Orange at 20% and below, off power.
- **Storage**: "Storage free", or "Almost full" under 10%.
- **Third figure**: the connected device with the least left; its case counts only when nothing else tells a level. Memory that runs short comes first unless the device is low as well. A Mac without a battery shows both.
- Read as the panel opens and once a minute while it is seen. Devices are asked at an opening, five minutes apart at least.

No decompiled code, constant, string or icon was used.
