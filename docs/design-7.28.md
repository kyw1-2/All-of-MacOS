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
