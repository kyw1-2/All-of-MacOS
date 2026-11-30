# AOM 7.31 — unfinished items from the ledgers, the efficiency audit

Request (2026-11-30): go through every feature for inefficiency, broken or weak UI, and what was planned but got
buried. Two read-only audits ran in parallel with the 7.30 release work:

- `docs/audit-7.31-ledger-items.md`: every open, not-done, partial or unverified item in the 7.12–7.30 ledgers,
  checked against the code. About 30 were already done in later versions (the ledgers had not been updated); the
  rest are classified DEFECT/FEATURE, sized, with blockers.
- `docs/audit-7.31-efficiency.md`: always-on timers, per-event work and main-thread work, ranked by idle cost.

Each item below was checked again in the code before it was changed.

## 1. Finished from the ledgers

| Ledger | Item | Fix |
|---|---|---|
| 7.23 §3 | A saved screen-text trigger opened again showed the whole-screen default; the editor never loaded system-event values | `TriggerConfigView` gets a "Text on screen" section (`ScreenTextTriggerRows`): the saved text, interval and area, editable, region picked again in place. One encoding, `SystemTriggerKind.screenText(_:interval:area:)` and `screenTextParts`, shared with the add sheet |
| 7.24 §3 | The menu bar panel's "Search “q” in the launcher" row opened an empty launcher | `AOMLauncherController.show(query:)` → `QuickCommandPalette(initialQuery:)`; a query always gets a fresh screen, never the kept one |
| 7.23 §3 | The clipboard expiry count was in the panel only | AOM's icon shows `⏳n` for items that expire within the hour (after the combined weather), with a tooltip; updated on every history change and every 5 min only while some item can expire |
| 7.28 §6a | `aom://link/<uuid>` links (Hookmark) were planned, not built | `aom://link?id=<uuid>` (the strict parser takes no path) opens Linked Items for that item; each item has Copy Link. Linked Items moved onto the tool-window layout (it was the last 7.28 window with literal padding and system fonts) and into `DesignSpecV2Tests` |
| 7.22 §3 | Panel search matched inside a hidden secret | Already fixed (`ClipboardSearchQuery.matches(_:boards:contentHidden:)`): no change |

## 2. Efficiency (audit ranks in brackets)

| # | Finding (checked) | Fix |
|---|---|---|
| [1] | Every printable keystroke system-wide asked for the front app and hopped to the main thread before the opt-in typing fix (off by default) returned | `TypingAutoFix.isEnabledForTap` is read first in the tap |
| [3] | With no audio session the full CoreAudio sweep ran every 6 s although the process-list and per-process "running output" listeners start a sync as soon as anything plays | backstop every 20 s with no session; 15 s / 6 s for sessions unchanged |
| [4] | `itemClass` hashed the full text and every inline payload on each call (card renders, the 60 s trim) | `verdictKey`: the content revision (every body edit sets one — checked in `ClipboardStore`) plus the title, kind and OCR text, which change without one. All four cache sites use it; the unused full `digest` removed |
| [5] | The OCR backlog read and decrypted image blobs on the main thread, and filled the paste cache with full-size images | decrypted in a detached task, read through (`imageData(caching: false)`); an unreadable blob no longer ends the backlog |
| [8] | Screen-text triggers downsampled the full display capture on the main thread every 2–60 s | the 32 × 18 downsample runs detached |

Considered, not changed:
- [2] Mission Control's idle probe (2 Hz) already runs off the main thread with a burst on the Dock's own
  notification; slowing it would delay the ✕ buttons.
- [6][7][10] Window dimming, window pinning and hover triggers poll only while the user has turned them on.
- [9] Workspace's 4 s status read runs only while the page is visible, already detached.

Measured on the installed app (7.29.2, 11 h): the 1–2 % CPU and wake-ups seen while sampling came from Chrome's
audio running through AOM's per-app tap (`pmset -g assertions`), not idle work.

## 3. Still open (from the ledger audit)

Features or blocked: macro recorder drags/scrolls (7.25), Step Two encrypted export (needs a decision: 7.28 keeps
secrets in the keychain), Settings breadcrumbs (7.15 M09), drag reorder of steps and favorites (7.17 D13), Folder
Rules "Needs review" history filter (7.12 NEW-2), storage-map duplicates (needs hashing), Menu Bar pane roving focus
(7.16 V14), remote pane in the two-pane browser, meeting auto-stop (AOM's own mic tap), Presentify lens, Bartender
sub-bars, SSD sensors, Whisper model choice; blocked by signing or private API: traffic blocking, FileProvider,
virtual displays, bootable clones, Wi-Fi-name profiles.

Tests: `AllOfMacOSTests/AOM7310Tests.swift`.
