# AOM 7.29 — DeepSeek's 7.28.0 review + the whole-codebase audit, applied

Sources (2026-11-29):

1. **DeepSeek on Oracle** (Telegram `reply-tg344820048`): `~/Downloads/AOM-7.28.0-릴리즈검증-수정-추가기능-20261129.md`
   (21,412 B, sha256 `3060f0eda71eab53…`; Drive `AOM-Reports/2026-11-29/`) — defects D1–D10, apps R1–R4.
2. **Whole-codebase audit** (this project, 7.28.1 session): `~/Downloads/AOM-7.28-전수감사-효율화명세서-20261129.md`,
   revised **r2** with an outside review the user pasted (5 corrections; § 8 of that file). Raw data
   `~/Downloads/AOM-7.28-audit-raw.json`.

Base: `main` 0af835e (7.28.1). Branch `feat/7.29`. Status words: **done**, **not a defect** (with the reason),
**open** (not in 7.29, with the reason).

## 1. DeepSeek D1–D10 (each claim checked in the code first)

| # | Claim | Checked | Status |
|---|---|---|---|
| D1 (P1) | Connections › Quit can quit AOM itself | `ConnectionMap.quit` had no own-pid guard (the view disabled only process rows, not alert rows) | **done** — `canQuit(pid:own:)` refuses AOM and pid ≤ 1; a refused `kill`/`terminate` says so |
| D2 (P1) | Base32 accepts a cut secret | `"AB"` → one 0x00 byte (verified) | **done** — left-over bits must be < 5 and zero |
| D3 (P1) | 2FA secrets stay in RAM after the 5-minute unlock | `secrets` cleared only by `lock()` | **done** — a relock task at expiry and `code(for:)` both clear them |
| D4 (P2) | World clock cuts +5:30 to +5h | integer `/ 3600` | **done** — `offsetText` in h or h:mm (+5:45 too); one formatter per zone instead of one per 30 s |
| D5 (P2) | Scratchpad export overwrites, 0644 | fixed `title.md` in one folder | **done** — one 0700 folder per note, 0600 file via `AOMAtomicFileStore` |
| D6 (P2) | Edge opening needs Accessibility, silently | `addGlobalMonitorForEvents(.mouseMoved)` | **not a defect** — Apple's documentation requires Accessibility only for key events; mouse events are delivered without it |
| D7 (P3) | New-connection alert ignores ports | key was `process\|host` | **done** — `process\|host:port` (`pairKey`) |
| D8 (P3) | Bluetooth window shows a stale reading | refresh only when never read | **done** — read again when over 60 s old (`isStale`) |
| D9 (P3) | Linked Items empty for a moved file | lookup by stored path only | **done** — falls back to file items whose bookmark resolves to the current path |
| D10 (P3) | Spotlight darkens other displays | yes | **done** — other displays stay as they are unless "Spotlight darkens the other displays too" is on |

## 2. DeepSeek R1–R4

| # | App | 7.29 | Status |
|---|---|---|---|
| R1 | Permute — format conversion | `Services/Convert/MediaConverter.swift` + Convert Media window: MP4 (H.264) 1080p/720p, MOV (HEVC), animated GIF (≤ 15 s, 480 px, 10 fps), M4A (AAC), WAV, AIFF; images PNG/JPEG/HEIC/TIFF, AVIF when ImageIO writes it, WebP (AOM's encoder). Copies next to the original, never overwriting. Real-run harness (§5) | **done**. MP3: macOS has no MP3 encoder — not offered (said in the window) |
| R2 | Mountain Duck — Finder mount (FileProvider) | DeepSeek itself makes signing verification a precondition: a FileProvider domain needs an app-group container shared with the extension, which on macOS 15+ must be authorised by a provisioning profile; AOM is self-signed (no team) | **open** (precondition not met) |
| R3 | Kaleidoscope — file comparison | `Services/Files/FileDiff.swift` (Myers line diff with a 5 s budget; image difference via `CIDifferenceBlendMode` + changed-pixel share) + Compare Files window (side-by-side text, image overlay slider, difference view); two PDFs open Compare PDFs | **done**. 3-way merge: out of scope (DeepSeek too) |
| R4 | BetterZip / Keka — archive formats | `Services/Files/AOMArchive.swift` over the system libarchive (declared in `AOMMenuBarNative/include/AOMArchive.h`, linked `-larchive`): reads every libarchive format (7z, RAR/RAR5, tar.*, protected ZIP…), writes ZIP (AES-256 with a password), 7z, tar.xz; passwords through the API, never argv; extraction refuses absolute paths, `..`, NUL and links. Archives window. Real-run harness (§5) | **done**. 7z/tar passwords: libarchive's writers have none — refused with a message |

Entry points (DeepSeek R1/R3/R4 "진입점"): launcher commands and actions, the Files page's Tools menu
(Archives…, Compare Two Files…, Convert Media…), the Files shelf's ⋯ menu (Open in Archives, Convert, Compare the
Two Files), and Compare Folders (a differing file row's menu and double-click open Compare Files). Drop onto the
Convert Media and Archives windows; progress and Stop in both.

DeepSeek § 5 (open items of earlier ledgers: BetterDisplay, local Whisper, bootable clones, SSD sensors, SSID
profiles, `aom://link`, 2FA export, zoom lens) were listed as priorities, not part of this spec: still **open**.

## 3. Audit spec r2

| § | Item | Status |
|---|---|---|
| 2.1 | Clipboard payloads resident (84 MB) | **done** — `ClipboardBlobVault`: on load, blobs stay encrypted on disk and entries hold `AOMLAZY1:<sha256>:<size>`; after each save, payloads now in blobs leave memory; read back on demand (paste, preview, OCR, editor, secret scan of text types) through a 24 MB LRU; `byteCount`/`payloadDigest` work from the reference (de-duplication unchanged across reloads). r2 text rule: `entry.text` stays whole in memory (search covers everything); only duplicate payload copies go lazy |
| 2.3 | Caches without eviction (5, "hold") | open — measure after a long session; bounded by bookmarks/scripts/models in practice |
| 2.4 | SwiftUI kept by closed tool windows | **not a defect as written** — `AOMToolWindows` already drops closed windows; added: the content view controller is cleared on close so the SwiftUI tree can't outlive it |
| 2.5 | `__TEXT` touch (27 MB) | kept (clean pages, never swapped; 7.12.1 fix); selective warming needs an order file — open |
| 3.1 | 10 orphans | **done for 9**; **`enum AOMLauncher` is the `@main` entry point** — the audit (and the review that confirmed it) were wrong; kept |
| 3.2 | 9 test-only functions | **done**: `planDuplicateTrash` removed, its tests now run the app's `trashDuplicates`; `restoreUserDefaultsFromBackup` removed (test calls `restoreSettings`); the uninstall request channel removed (⌘K runs `PaletteUninstallFlow`); Time Machine parsers and the whole port-lookup chain (`listeningUsers`, `users(ofPort:)`, `parsePortUsers`, `PortUser`, …) removed (tiles gone since 7.2.2); `lowercasedASCII` removed (test calls `lowerASCII`); **`isOwnDivider` was a real gap — now used by the strip's filter**; `stopStarted`/`didDismiss` kept (test hook; coordinator API) |
| 3.3 | Helper code in the app (+`SMCWriteSession`, r2) | **done** — `HardwareController`/`SMCWriteSession` (+ `SMCTransport: SMCWriting`) compile under `AOM_HELPER` (helper build) or `AOM_HELPER_TESTS` (debug builds, for AOM68Tests); release app leaves them out |
| 4.1 | ActionType metadata (266 cases; r2 layered) | **done (Model)** — `ActionType.metadata` (category, symbol, description) in one exhaustive switch replaces three (−592 lines); View `formKind` and Service `handled` sets stay in their layers; a test checks every action has metadata and at most one runner |
| 4.2 | Shared helpers | **done**: `AOMSystemRestarter` (the System Tools copy left out **MenuBarAgent** — a real bug on macOS 27), `FocusProcess`/`hidutil`/`ActionExtended.runProcess` through `AOMProcessRunner`; `AOMDefaultsKey` for the keys used across files (60 lines); formatters in the panel clock. **open**: 99 raw AX reads → `AOMAX` (it drops AX error codes some callers branch on — needs a per-site pass), the other inline formatters (one-shot paths), `AudioSettingsSnapshot` (M3 prerequisite). `print` (6, all behind `AOM_OCR_DEBUG` or a preview stdout contract) and `NSLog` (unified log) kept |
| 4.3 | Strip + dSYM (r2: CI keeps it) | **done** — `build-and-sign.sh`: `dsymutil` → `build/dsym`, `strip -x` (measured 93.4 → 33.8 MB); `release.yml` zips the dSYM, uploads it as artifact (90 days) and release asset |
| 4.4 | Blocking calls | **done**: `FilesDialogHelper` reads the focused app through AX (no `main.sync`); the rest verified off main (background queues) |
| 4.5 | Duplicates | ActionType done (4.1); CaptureShortcuts/ShortcutsSettingsView and AOMIdentity/ModernTabs are parallel exhaustive switches (one attribute each) — not merged; Leveler/Limiter sliding window: open (real-time DSP; needs an A/B on the HomePod) |
| 5 | Modularization M1–M5 | open (r2-revised plan; weeks of work, needs `public` APIs and the § 4.2 settings split first). This release does the prerequisites that were in reach: `AOMDefaultsKey`, helper-code split, Model-layer action metadata |

## 4. Tests

`AllOfMacOSTests/AOM729Tests.swift` (D1–D9 pure functions, lazy references and the save→release→resolve round trip,
digest stability, action metadata/runner invariant, defaults keys, MenuBarAgent); `AOM727Tests` (history-v3 reload
now asserts the reference and the resolved bytes); `FileOperationRecoveryTests` (now the app's `trashDuplicates`).

## 5. Real-run harnesses (scratchpad, not AOM builds)

- **Archives**: ZIP/7z/tar.xz create → list → extract with a 300 KB binary: identical; AES ZIP: no password and a
  wrong one → `needsPassword`, right one → content; 7z password → refused; a tar entry `../../escape.txt` → skipped,
  nothing written outside.
- **Media**: images → PNG/JPEG/HEIC/TIFF/AVIF; AIFF → M4A/WAV/AIFF (checked with `afinfo`: WAVE 22.05 kHz Int16,
  AIFC big-endian, 1.39 s); a 2 s screen recording → MP4 1080p/720p, HEVC MOV, GIF. **Found and fixed**: WAV
  passthrough raised an Objective-C exception (would have crashed AOM); a silent clip's "sound only" gave a raw
  AVFoundation error.
- **Text diff**: 3,000 random pairs — the script rebuilds both sides and has the minimum edit count (vs LCS); 20,000
  lines in 5 ms.
