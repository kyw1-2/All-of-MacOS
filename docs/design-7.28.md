# AOM 7.28 — DeepSeek roadmap-16 spec, applied

Source: DeepSeek on Oracle, 2026-11-29 (Telegram reply `reply-tg344820047`), file
`~/Downloads/AOM-7.27.0-로드맵16선-적용명세서-20261129.md` (24,451 bytes; Drive `AOM-Reports/2026-11-29/`).
It re-judges the 16 apps of `docs/AOM-Commercial-Utilities-Roadmap-16.md` against 7.27.0 (tag
`aom-v7.27.0-b2026112902-g4d0494a0ca21`). Base for this work: `main` 9aedd5f (7.27.1).

Why this spec: the other DeepSeek specs on Oracle were already applied — 7.18.0/7.24.1 feature surveys
(tg…044/045) as 7.25.0 (`docs/design-7.25.md`), the 7.25.1 apps-9 spec (tg…046) as 7.26.0
(`docs/design-7.25.1-follow-up.md`, CHANGELOG 7.26.0), the 10-app design reference (tg…043) as 7.23
(`docs/design-7.23.md`), the 11/26 killer-feature report as 7.22. Only the roadmap-16 spec had no ledger
and no CHANGELOG entry.

Status words: **done** (in code and tests), **not a defect** (the claim didn't hold, with the reason),
**open** (not done in 7.28, with the reason).

## 1. Claims checked before acting

| Spec claim | Checked in the 7.27.1 code | Result |
|---|---|---|
| `NEFilter`, `CGVirtualDisplay`, `TOTP`/`otpauth`, `WorldClock`/`miniCalendar` 0 hits | `grep -rl` over `AllOfMacOS/` | true (0 each) |
| Dato's full-screen alert exists (`MeetingAlerts.swift:4-9`) | file header and `.screenSaver` panels | true — only the month/world clock is missing |
| `HotspotSaver.swift:6` says AOM can't filter traffic | header comment | true |
| KeyCue: "`showCheatSheet` shows only AOM triggers; no active-app menu shortcuts" | `PaletteShortcutSheet.swift` (7.x, KeyClu-style): hold ⌘ shows the front app's menu shortcuts read by `PaletteMenuIndex`; the launcher opens it sticky | **not a defect** for the sheet itself. Real gap: rows could not be clicked to run (the sticky sheet closed on any click). |
| Hookmark: "no item links" | `PaletteDeepLinks.swift` has "Copy Link to Current Item" (Hookmark-lite) but nothing stores links between items | true for two-way links |
| SideNotes: Quick Entry only sends text out | `QuickEntryPanel.swift` | true |
| Step Two: QR detection exists | `TextRecognitionEngine.detectBarcodes` (Vision) | true, reused |
| AirBuddy: no Bluetooth battery display | `BatteryPercent` hits are the Mac's own battery; `SystemRadios` connects devices only | true |
| AirBuddy mic: `MicMuteController.swift:356-369` watches the default input | `Services/MicMute/MicMuteController.swift:354` installs that listener (path in the spec lacks `MicMute/`) | true; AOM had no input pinning |
| Little Snitch: `AppTraffic` (`nettop`) shows bytes only | `NetworkThroughput.swift` | true |
| HazeOver: no window dimming | no `dim` feature in Focus/Window code | true |
| Presentify: annotation is for captures only | `AnnotationEditor` works on still images | true |

Measured on this Mac before designing (2026-11-29):

- `nettop -L 1 -n -x -J state`: 35 ms, every process's sockets with remote ends, no permission.
- `system_profiler SPBluetoothDataType -json`: 0.27 s, AirPods report `device_batteryLevelLeft/Right/Case`, no permission.
- RFC 6238/4226 vectors recomputed with Python's `hmac` before writing the tests.

## 2. Items

| # | App (spec §) | What 7.28 does | Status |
|---|---|---|---|
| 1 | HazeOver (§2.7) | `Services/Focus/WindowDimmer.swift`: one click-through overlay per display just above normal windows, with a rounded hole where the front window is (read from `CGWindowListCopyWindowInfo`, 0.35 s timer + app-activation/space notifications, only while on). Strength 10–70 %, apps never dimmed, full-screen spaces untouched (no `.fullScreenAuxiliary`). System Tools › Display toggle, Settings, launcher, action. | done |
| 1a | HazeOver — "order the overlay just below the front window" | Ordering AOM's window relative to another app's window number isn't a documented guarantee; the hole is drawn instead, so the front window can never be dimmed by a stacking mistake. | design change (recorded) |
| 2 | Presentify (§2.6) | `Services/Present/PresenterOverlay.swift`: screen-saver-level panels on every display; Draw (mouse captured, keys 1–5 colour, `[`/`]` width, Z undo, Delete/C clear, W whiteboard, Shift straight line), Spotlight (dark with a hole at the pointer, size in Settings), Highlight (yellow ring); Esc ends everything (global monitor only while active); strokes fade after 0/2/5/10 s; the 30 fps timer runs only for pointer effects or fading. `aom://present-draw`, `aom://present-spotlight`, launcher, actions. | done |
| 2a | Presentify zoom lens (2× around the pointer) | Needs a live ScreenCaptureKit stream per display; not built. | open |
| 3 | SideNotes (§2.4) | `Services/Scratch/ScratchpadStore.swift` + `Views/Scratch/ScratchpadPanel.swift`: notes (text, colour, pin) in `Application Support/AllOfMacOS/Scratchpad/notes.json` (0600, atomic, debounced 0.8 s, saved on quit); non-activating panel slides in at the right edge; optional edge trigger (pointer resting 0.25 s in the right edge's middle 60 %; the global mouse monitor exists only while on); lines ending in `=` answered by `AOMCalculator`; drag a note to Finder → `.md`; new note from clipboard; `aom://scratchpad`. | done |
| 3a | SideNotes SQLite store, ⌃⌥S/⌃⌥⇧S fixed hotkeys | JSON with the 7.27 atomic store instead (a few hundred notes at most); actions instead of hard-wired hotkeys so they can't clash — bind any shortcut in Automation. | design change (recorded) |
| 4 | Step Two (§2.5) | `Services/Vault/TOTP.swift` (RFC 6238 SHA1/256/512, 6–8 digits, base32, `otpauth://totp` parsing) + `TwoFactorVault.swift`: secrets in the keychain (`com.kyw.allofmacos.totp`, this device only), names in `TwoFactor/accounts.json`; unlock with `LAContext` (Touch ID or password, 5 min, locked when the window closes); copy is concealed + transient and cleared after 30 s (`ClipboardMCPSettings.copyPrivately`); add by link, base32 secret or QR scan of the display under the pointer; launcher rows "2FA Code: <account>". | done |
| 4a | Step Two encrypted export | Not built; secrets never leave the keychain in 7.28. | open |
| 5 | AirBuddy (§2.8) | `Services/Bluetooth/BluetoothBatteries.swift`: levels from `system_profiler` (on connect via `IOBluetoothDevice` notification + 4 s, every 10 min while a setting is on, or Refresh); connect HUD and ≤ 20 % warning (both off by default); `MicrophonePin`: when the default input becomes a Bluetooth/BLE device, switch back to the chosen microphone (off until one is chosen). Window: System Tools › Battery & Power › Bluetooth Batteries. | done |
| 5a | AirBuddy one-click connect / HUD on device open | System Tools › Bluetooth Device already connects paired devices; no new connect button. | not a defect (exists) |
| 6 | Hookmark (§2.3) | `Services/Links/ItemLinks.swift`: "Link Current Item" marks the front item (same resolver as Copy Link to Current Item) and links it to the next one both ways; "Show Linked Items" opens a window of what the front item links to; files carry a bookmark so a moved file still opens; JSON store. | done |
| 6a | Hookmark `aom://link/<uuid>` links and a Related section in Quick Access/Files | Not built; the Linked Items window is the one place for now. | open |
| 7 | Dato (§3.2) | `Views/MenuBar/PanelCalendarCard.swift`: the menu bar panel shows a month (event dots from busy times only — no titles read) and up to three world clocks (30 s refresh, hour offset, "·" when it's another day); a day opens My Schedule. Off by default (Settings › General › Month and world clocks). | done |
| 8 | Little Snitch (§2.1) | `Services/Network/ConnectionMap.swift` + `Views/SystemTools/ConnectionsView.swift`: processes → remote address:port with state, filter, Quit; refresh every 3 s while open; optional alert for a process reaching a new host (10 s poll, off by default). | done |
| 8a | Little Snitch blocking | Needs a Network Extension filter that macOS loads only from a Developer ID app with that entitlement; AOM is self-signed. | open (signing) |
| 9 | TripMode (§3.1) | `HotspotSaver`: "Keep them closed while on the hotspot" quits a listed app that opens on the hotspot (launch observer only while costly). | done |
| 9a | TripMode profiles by SSID | Reading the Wi-Fi name needs Location access on macOS 14+; not added. | open |
| 10 | KeyCue (§3.3) | The hold-⌘ sheet already existed (see §1). Added: the sheet opened from the launcher runs a clicked row through `PaletteMenuIndex.press`; the hint says "Click to run". | done |
| 10a | KeyCue: AOM triggers inside the app's sheet | Show Cheat Sheet keeps AOM's triggers; mixing both lists in one sheet would make it unclear which keys are the app's. | not adopted (reason) |
| 11 | BetterDisplay (§2.2) | `CGVirtualDisplay` is private API with no headers in the SDK; a self-signed build can't be tested on CI and breaks with OS updates. PIP was the fallback in the spec; not built either. | open |
| 12 | §4 small gaps: SSD/NAND sensors, bootable clones, "source app" link rules, local Whisper model choice | Each is a separate feature of an existing module; none started. | open |

Cross-cutting: 12 new actions (`Actions728`, Utility/System), 3 System Tools tiles (`windowDim`, `bluetoothBatteries`,
`connections`), 10 launcher commands plus one row per 2FA account, five Settings › General rows, start-up hooks that
do nothing unless their setting is on, and What's New for 7.28.

## 3. Tests

`AllOfMacOSTests/AOM728Tests.swift`: RFC 4226/6238 vectors (SHA1/256/512), base32, `otpauth` parsing and refusals,
launcher matching; front-window selection for dimming; scratchpad math, file names, order and persistence (0600);
link keys, two-way linking without duplicates, unlinking; nettop parsing (listeners, loopback, IPv6, repeats);
system_profiler parsing and summaries; the microphone-pin decision; month cells for Sunday/Monday-first weeks and
multi-day busy days; hotspot keep-closed never quits AOM; the scratchpad edge; the three `aom://` links; every new
action dispatched once; the new System Tools tiles. `AutomationCopyTests` covers the new action descriptions.

## 4. Not exercised on the real Mac before release

Runtime behaviour of the overlays (dimming over real windows, drawing in a screen share), the Touch ID prompt,
QR scanning, the Bluetooth connect notification and the microphone switch, and clicking rows of the shortcut sheet
were not driven on this Mac; CI covers compilation and the pure logic above.

## 5. Audio review (pasted mid-task by the user, 2026-11-29)

A review of the audio subsystem (69 files) against live `audio-health.json` numbers (Direct path to a HomePod:
`slowCycles 0`, three `ioGaps` all `lateCallback` 6.5–10.4 ms, `renderCostMean 30.1 µs / Max 969.6 µs`,
`controlGatherMean 64.4 ms`, `controlApplyMax 122.8 ms`). Each claim was checked in the 7.27.1 code first.

| # | Claim | Checked | Status in 7.28 |
|---|---|---|---|
| 0-1 | Master boost / Audio Unit don't run on the direct path | `SharedOutputRenderer.swift:46,72` only; `AirPlayDirectStream.render` runs MixerBox + limiter | true — recorded for A/B tests (use `AOMAudioEQEnabled`, not the master boost) |
| 0-2 | A ring buffer / os_workgroup can't fix a late IOProc wake | the bridge (`AirPlayPCMBridge`, 120–400 ms ring) showed the same overloads | agreed; no second clock added |
| 0-3 | 30 µs mean vs 970 µs max = stalls inside the callback | consistent with page faults; not separately measured | basis for P0-3/4 |
| P0-1 | `AirPlayNapGuard` only on the bridge | `grep`: `AirPlayOutputRenderer.swift:53` only | **done** — the direct stream holds `[.userInitiatedAllowingIdleSystemSleep, .latencyCritical]` from a successful `AudioDeviceStart` to `stop()` |
| P0-2a | Muted apps hold an aggregate + 375 Hz IOProc | `AirPlayDirectPolicy.decide`: `playing \|\| muted → keep/attach` | **done** — new `muteOnly` session: the `.muted` tap alone (Apple: `.muted` mutes whether or not the tap is read; `.mutedWhenTapped` needs a reader). Mute → `downgrade` (stream and aggregate go, tap stays); unmute while playing → `upgrade` (stream built on the same tap, so nothing leaks); unmute while silent → detach. A failed upgrade restores native playback. |
| P0-2b | `needsProcessing` is always true for AirPlay | `AppAudioEngine.swift` needsProcessing | **done** — with the direct path on, an app is attached only when the direct chain changes it (own gain/mute/route/boost/Overdrive/balance/EQ, master EQ, device EQ); others play to the receiver natively. Existing direct sessions are kept until idle detach. |
| P0-3a | `AudioAtomicCounter` = 2 heap objects + protocol witness | `AudioPCMQueue.swift:45` | **done** — one object; its word in `AudioCounterArena` (16 KB page-aligned pages, `mlock`ed when allowed), C11 atomics via `AOMMenuBarNative/include/AOMAudioAtomic.h` |
| P0-3b | `AudioEventRing(64)` = 321 cold counter objects | `AudioDiagnostics.swift:153` | **done** — one page-aligned wired block per ring; same push/read protocol |
| P0-3c | DSP buffers unwired | MixerBox 4 chunks, limiter 5 buffers, true-peak 2 | **done** — wired when a direct stream is built (`dspWired` in audio-health.json); per-page counted unwire on deinit |
| P0-3d | One ~200 KB slab for everything incl. EQ / Boost / Overdrive state | EQ processors are replaced on every curve change (`setEffects`) | open — EQ, Magic Boost and Overdrive state stay heap (they'd need re-wiring per swap) |
| P0-4a | NSLock in MixerBox on the IO thread | `MixerBox.swift:17,27-31,175` | **done** — `AudioUnfairLock` (`os_unfair_lock`, try-lock on the IO side); the peak is an atomic word, no lock either side |
| P0-4b | `vDSP_vclr` is redundant | **partly false**: a cycle whose tap delivers fewer frames than the output (`inputShortCycles`/`inputMissingCycles`) relies on the clear for the rest | **done differently** — kept the clear, as `memset` (no Accelerate code on the IO path) |
| P0-4c | ARC / exclusivity on `var appEQ`/`masterEQ` | they are class `var`s read in `filter` | open — retain/release and access checks are lock-free runtime calls; replacing them needs a different EQ ownership model; measure first |
| P0-4d | C IOProc instead of a block; one copy fewer | a block invocation is one indirect call, no `objc_msgSend`; the extra copy is 2 × 128 floats | not adopted (no measurable cost) |
| P0-5 | `retainCode` touches 27 MB at `.utility`, 250 ms leeway | `AudioRealtimeMemory.swift:129` | **done (QoS/leeway)** — `.userInitiated`, 50 ms. Not adopted: touching only RT pages — nothing marks them, and the whole-segment touch is the measured 7.12.1 HomePod fix (rejected before, see 7.27 ledger) |
| P1-1a | 2 s timer does a full gather for the watchdog | `AppAudioEngine.swift:256` | **done** — `runWatchdog` (in-process atomics only) every 2 s while playing; the full sweep is a 15 s backstop (6 s idle unchanged) |
| P1-1b | Direct taps' formats read every sweep | `request.tapIDs` included all sessions | **done** — queued sessions only |
| P1-1c | AirPlay readiness re-read for devices a stream runs on | `AudioControlSnapshot.gather` | **done** — skipped for `liveDirectDevices` (their IsAlive listener rebuilds) |
| P1-1d | `IsRunningInput` read for every process | gather loop | **done** — only for two minutes after `recentAudioOwners` was asked (Focus probes) |
| P1-1e | `AOMAudioAppsChanged` posted every sweep | `snapshot.announce \|\| (isEnabled && !systemSleeping)` | **done** — backstop sweeps post only when apps, sessions, kinds, errors or bypass changed, or while an AOM window is visible |
| P1-1f | Mixer setters lock 4× per sweep | `AppAudioEngine.swift:614` | covered — sweeps are 7.5× rarer and the lock is an unfair lock; not separately changed |
| P1-1g | Diagnostics JSON on main; direct session creation on main | `AudioDiagnostics.write` | **done (JSON)** — serialized on the writer queue. Open: moving `createDirectSession` to the control queue (session state is main-thread owned) |
| P1-2 | Gap: fade without limiter reset → hard splice at 96 (and 608 with Magic Boost); linear fade | `AirPlayDirectStream.render`, `AudioDirectFade` | **done** — on a gap the limiter is reset and the fade holds silence for `limiter.latencyFrames + Magic Boost latency` (when on), then rises on a smoothstep |
| P2-1 | Separate realtime audio helper process | — | open (architecture; after re-measuring with the above) |
| P2-2 | One aggregate per receiver with several sub-taps | — | open (needs a glitch measurement of live tap-list changes) |

Tests: `AllOfMacOSTests/AOM728AudioTests.swift` (counter semantics, arena reuse and threads, ring block read/loss,
gap hold + S-curve, the direct no-op rule, DSP wiring balance, the nap guard), `AirPlayDirectTests` (policy:
mute-only, downgrade/upgrade; smoothstep values), `AOM63Tests` (watchdog vs sweep intervals).

Not measured on the HomePod before release: whether `renderCostMax` and `lateCallbacks` drop. The A/B steps of the
review (§3.A) are the way to check after installing.

## 6. 7.28.1 — eight checks of 7.28.0 (pasted by the user)

| # | Check | Verdict | Change |
|---|---|---|---|
| A1 | EQ / Magic Boost / Overdrive buffers unwired; ARC on `appEQ`/`masterEQ` | true | `wireBuffers()` on all three (EQ processors wired as `setEffects` makes them, unwired in deinit on the control thread); `filter` calls the EQs through `Unmanaged._withUnsafeGuaranteedRef` (no retain/release on the IO thread). `dspWired` now includes the EQs |
| A2 | `retainCode` at `.userInitiated` may add swap pressure | partly not applicable: `__TEXT` pages are clean, file-backed — evicted, never compressed or swapped; keeping 27 MB resident is the real cost | kept; selective warming needs an order file (audit spec §2.5) |
| A3 | hold frames and mute-only edge cases | Boost off → 0 (verified); Overdrive's limiter delay was missing (true); mute-only: never `effectsOnly` (wantsDirect), reaches `updateProcesses` (helpers join the tap), skipped by `runWatchdog` (no capture) — all verified in code | `MixerBox.chainLatencyFrames` = Boost (active) + Overdrive (engaged) |
| A4 | arena words zeroed on reuse | already right (initial value stored on allocate, 0 on release; test) | — |
| B1 | 2FA keychain after updates | not a defect: designated requirement identical in 7.27.0 and 7.28.0 (`identifier "com.kyw.allofmacos" and certificate leaf = H"7a0b14b6…699e"`); remove deletes the item | — |
| B2 | MicrophonePin vs MicMute: two HUDs, ping-pong | true | MicMute keeps muting a headset the pin is about to leave but shows no HUD for it; `MicrophonePinThrottle` (3 restores in 20 s → 60 s rest, one notice) |
| B3 | WindowDimmer reads window names; runs while asleep | no `kCGWindowName` read (no permission prompt); polling while asleep: true | paused on will-sleep / screens-did-sleep, one refresh on wake |
| B4 | ConnectionMap 10 s nettop | off by default, 35 ms a read | none; test HomePod listening with alerts off and on separately |

Tests: `AOM728AudioTests` (chain latency, effect wiring balance, pin throttle).
The whole-codebase audit asked for in the same message is a separate spec: `~/Downloads/AOM-7.28-전수감사-효율화명세서-20261129.md` (not applied in 7.28.1).
