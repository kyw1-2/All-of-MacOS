# AOM 7.25.0 — DeepSeek's five paid-app features, and the HUD frame

Source: DeepSeek, `~/Downloads/AOM-7.24.1-기능전수조사-미보유유료기능5종-통합명세서-20261128.md` (v2, written against 7.24.1; full replies on Oracle `~/.dsh/channels/telegram/delivered/reply-tg344820045.json`). Every "0 hits" claim was re-checked in the code before building (`rsync`, `SFTP`/`WebDAV`, `MacroRecorder`, time tracking, `NEFilter`: all absent).

## 1. HUD black frame (user report)

Reproduced on macOS 27 with the HUD's own panel setup (a scratch app capturing the screen): in Dark Mode a borderless, transparent panel with `hasShadow = true` gets a 1 px dark outline from the window server around the card. With `hasShadow = false` it's gone. The gesture HUD also cut its blur with circular corners while its rim was a continuous curve, and in Light Mode `.hudWindow` turned light grey under white type.

Fix (`AOMHUDWindow`): HUD panels have no window shadow; a soft shadow is drawn outside the card only, in a 32 pt transparent margin (a clipped blur would be a square edge again). One continuous-corner mask for blur, tint and rim. The gesture HUD is always dark. Applies to the gesture, Focus, microphone and Text Capture HUDs, the recording bar and the conflict palette.

## 2. Applied

| # | Spec | What shipped | Not done |
|---|---|---|---|
| 5.4 | Macro recording + conflict palette (Keyboard Maestro) | Automation editor › **Record Steps**: listen-only tap; clicks (with display, window-relative point, or a named AX control pressed by name), keys, typing (2-set Korean IME composed via `HangulLayoutConverter`), app switches, waits ≥ 1.5 s. ⌘Tab not recorded twice. Automations paused while recording. **Conflict palette**: a shortcut with ≥ 2 immediate automations asks (1–9, A, Esc; Settings › Automation turns it off). Runs only after the previous app is front again. | Recording drags/scrolls; other IMEs' composition |
| 5.3 | Time tracking (Qbserve) | Statistics › **Time**: 5 s samples, idle/lock/excluded apps left out, productive/neutral/distracting per app, projects with hourly rate, CSV, 90 days on disk. Off by default. | Per-website time in browsers |
| 5.1 | Backups (CCC) | System Tools › Storage › **Backups…**: incremental or mirror; SHA-256 verify of copied files + 10 % sample; SafetyNet 7 days; daily/weekly/on disk connect; safety checks; room check (1.2×). | Bootable clones (needs ASR) |
| 5.2 | Remote + sync (ForkLift) | Files › Tools › **Remote & Sync…**: WebDAV, S3 (SigV4, S3-compatible), SFTP (system `sftp`, SSH keys); browse/upload/download/delete/new folder; sync preview (upload/download/two-way with baseline), conflict policy, 3 tries with backoff. | SFTP passwords; remote↔remote; remote pane inside the two-pane browser |
| 5.5 | Per-app traffic blocking (TripMode) | **Not possible as specified**: a NetworkExtension filter needs an Apple Developer ID with the entitlement; AOM is self-signed (no Team ID). Shipped monitor-only **Hotspot Saver**: quits chosen apps on an expensive path (iPhone hotspot/tethering), reopens them after, daily budget with 80 %/100 % notices. | Blocking itself |

## 3. Review of the first cut (user, mid-turn)

- Palette ran picks right after `activate()` (async): now waits until the app is frontmost and no AOM window is key (≤ 1 s), else runs nothing and says so; a re-presented palette never records AOM as the previous app.
- Recorded clicks replayed on the display under the pointer: now `mouseDisplayID` / `mouseRelativeToWindow` (executor honours both), or a named control.
- ⌘Tab recorded twice: dropped (the Activate step stays).
- Korean typed through the IME replayed as Latin keys: composed to Hangul.

## 4. Not verified on the real Mac

Recording in real apps, the palette with two real automations, sampling over a day, a backup to an external disk, a WebDAV/S3/SFTP server, a real hotspot.

## 5. Second review (user, mid-turn)

- Compile: SwiftPM builds only on GitHub CI (house rule); SourceKit's "Cannot find ScreenLock/GestureLog" were single-file false positives (both are in the target). CI is the check.
- `MacroGeometry.target` set a messaging timeout on the system-wide AX element, which changes every AX call in AOM: it now asks the app owning the topmost window at the point (found with CGWindowList) and sets the timeout on that app element.
- `SFTPClient.quote` refuses control characters (a line break would start another batch command) and escapes backslashes.
- `BackupEngine.copy` swaps with `replaceItemAt` (the old copy survives a failure); the home folder, `/Users`, any user's home and `/Volumes` are refused as destinations; mirror's first-run dialog says extra destination files go to SafetyNet.
- Hotspot counter: a smaller reading is a wrap only near the top of the 32-bit range; otherwise a restart, adding only the new count (and at most 512 MB per 10 s).

## 6. Third review (user, before release) — the 7.25.0 release run was cancelled to take these

| Point | Checked | Change |
|---|---|---|
| Backup nesting / normalization | Nesting both ways and src == dst were already refused; paths were only standardized | Paths canonical (symlinks resolved on the deepest existing folder); test with a symlink to the source |
| Backup swap on exFAT/SMB | Temp copy already in the destination's own folder | `replaceItemAt` falls back to move-aside → move-in → restore on failure |
| SFTP option injection | Real: the destination was a bare argument | Refused if it starts with "-" or has spaces/control characters; `--` before it |
| SFTP first connection | BatchMode fails on an unknown host key | Error explains: run `ssh host` once and check the fingerprint (no silent accept-new) |
| Recorder blocking the tap | AX ran on main per click | Lookups on a serial queue (order kept for keys too); stop waits for them; 15 min limit |
| Suppression leak | Pause is in memory only (never persisted), but `resume()` also cleared hand-set per-app pauses | Recording ends only its own indefinite pause (`endIndefinitePause`) |
| Remote memory | Already streaming (`upload(fromFile:)`, `download`), backup hashes in 1 MB chunks | — (S3 single PUT is limited to 5 GB) |
| Idle timers | Time tracker and hotspot counter only run when on / on a hotspot; backups only with a scheduled set | Mount observer also removed with no scheduled set; turning Hotspot Saver off on a hotspot reopens the apps |
| `terminate()` vs force | Already `terminate()` (apps can ask to save) | — |
| HUD margin clicks | Gesture, Focus, mic HUDs ignore the mouse | Interactive panels (Text Capture HUD, recording bar, conflict palette) have no drawn-shadow margin |

## 7. Real runs before release (harness: the engine sources + stubs, run on this Mac)

- Backups, mirror → second run → change + delete → tamper, on **APFS, exFAT and FAT32** disk images: all pass, no temp files left. Found and fixed: exFAT/FAT report 0 for `volumeAvailableCapacityForImportantUsage`, so every backup there failed "Not enough room" (now falls back to the plain figure, then statfs).
- Remote two-way sync (3 files incl. 2.5 MB and two nested levels): upload → listing sizes → re-scan 0 diff → byte-identical download → delete, against **SFTP (Oracle, temp folder removed after)**, **WebDAV (rclone serve webdav)** and **S3 (rclone serve s3, SigV4)**: all pass. Found and fixed: WebDAV uploads into missing folders got 409 and SFTP made only one parent level (both now make every missing level); a remote folder that doesn't exist yet now lists as empty instead of failing. Wrong WebDAV password reports 401.
- Not run: a real external USB disk (none attached), real AWS, recording/palette/time tracking/hotspot in the installed app.
