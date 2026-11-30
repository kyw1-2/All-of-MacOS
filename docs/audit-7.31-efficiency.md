# AOM efficiency audit (read-only, branch feat/7.30)

Scope: `/Users/kim-yong-woo/All-of-MacOS/AllOfMacOS` (Services, Views, App, Models). No build, no test, no edits.
Method: grep of every `Timer`, `DispatchSource.makeTimerSource`, `Task.sleep` loop; reading the start gate and the tick body of each always-on or common-path poller; reading the hot paths named in the brief.
Costs marked "est." are estimates from code shape, not measurements. Items already handled (clipboard blob vault cache, `aomEvery`, icon caches, event-monitor lifetimes, MenuBarHider/NativeHiding reveal timers) are not repeated.

## 1. Ranked findings

Ranking is by cost on the idle path or on a common action. "Default-on" means the cost happens with no user opt-in.

### F1. Synchronous frontmost-app lookup on every printable keystroke (default-on, common path)
- `Services/KeyboardMonitor.swift:492` (inside `handleInput`, ~line 487-496).
- Runs on every keyDown that carries printable text with no ⌘/⌃/⌥/fn and no secure input. It calls `NSWorkspace.shared.frontmostApplication?.bundleIdentifier` and then hops to main (`DispatchQueue.main.async`) to call `TypingAutoFix.shared.observe`.
- `TypingAutoFix.observe` (`Services/HangulLayoutConverter.swift:270-272`) returns at once when its opt-in `isEnabled` is off. So for the default user, the frontmost lookup and the main-queue hop are pure overhead on every letter typed system-wide.
- Cost: one LaunchServices round trip plus one main-queue dispatch per keystroke (est.; `Services/SecureInputHotKeys.swift` around `:165-170` calls the same lookup "a synchronous LaunchServices round trip").
- Fix: check `TypingAutoFix.isEnabled`, `AutomationGate.isOn` and `ActionExecutor.activeTextTypingSessions == 0` before computing `bundleID` or dispatching. Also use the front-PID cache that `TrackpadMonitor.swift:39-48` already keeps (`didActivateApplicationNotification`) instead of asking per key.

### F2. Mission Control probe walks the Dock and WindowManager AX trees at 2 Hz even when Mission Control is closed (default-on, idle)
- Gate: `Services/MissionControlOverlayService.swift:35-38` (`isEnabled` defaults to true), `:45-53` (`shouldProbe`), `:81` (`idleInterval = 0.5`), `:120-130` (timer).
- Tick: `:218-229`. `probeQueue.async` calls `MissionControlWindows.liveThumbnails()` (`Services/MissionControl/MissionControlWindows.swift:117-134`) every 0.5 s whenever the switches are on and automation is on. That function creates `AXUIElementCreateApplication` for the WindowManager and Dock PIDs, reads `AX.children(app)` for each, then reads `AXIdentifier` for every child (IPC each), and walks any `mc` group found.
- Result: roughly 2 AX round trips per second per process, every second of the session, even with no Mission Control on screen. Burst mode (0.2 s for 3 s after activity) is also triggered by activity.
- Cost: est. a few percent of one core while idle on a busy Dock; wakeups every 0.5 s (the timer at `:125` sets no tolerance, so the wakeups cannot coalesce with others).
- Fix: when `isMissionControlActive` is false, poll the cheap signal instead (e.g. `CGWindowListCopyWindowInfo` filtered to the Dock's "Mission Control" windows, or a Dock AX observer for window creation) and only walk the AX tree once that signal fires. Alternatively back off to 1-2 s when idle and keep 0.2 s only in burst.

### F3. App Audio full CoreAudio sweep every 6 s with no sessions (default-on, idle)
- Timer: `Services/AppAudioEngine.swift:261-262` (2 s tick, tolerance 0.3). Gate: `:81-84` (`AOMSoundEnabled` defaults to true).
- Sweep interval: `:309-311` `sweepInterval(hasSessions:playing:)` returns 6 s when there are no sessions. The tick then calls `scheduleGather(announce: false)` at `:278`.
- Each sweep is `AudioControlSnapshot.gather` (`Services/AudioControlSnapshot.swift:112-160`): `readProcessObjectList`, `IsRunningOutput` (and `IsRunningInput` when input is read) for every process object, `AudioOutputService.devices()`, transport and software gain for every device, and `AirPlayDeviceReadiness` checks.
- The listeners already wake the engine on playback changes (comment at `:262-266`), so the 6 s sweep is a backstop with no sessions to protect.
- Cost: est. 20-60 CoreAudio property calls per sweep, about 3-10 per second on average at idle, on `controlQueue` with a main hop back to `finishGather`.
- Fix: when `sessions.isEmpty`, raise the backstop to 30-60 s. Keep the 6 s sweep only when a session exists but nothing is playing. Measure with `AOMPerformance` key `Audio.sync` (already emitted at `AudioControlSnapshot.swift:113`).

### F4. Clipboard item classification rehashes the full text on every call; `trim()` runs a classification sweep on the main thread every 60 s (default-on)
- Hash on every call: `Services/ClipboardIntelligence.swift:703-710`. `itemClass` calls `Self.digest(entry)` before it checks `classCache`. `digest` (`:719+`) feeds `entry.text`, `recognizedText`, and every text representation through SipHash in full (the comment says so at `:712-718`).
- Main-thread sweep: `Services/ClipboardStore.swift:448` (`poll()` calls `trim()` every 60 s) → `trim` at `:1208-1212` → `removalPlan` at `:998-1018`. With the default `secretLifetimeHours = 24` (`:27-29`), every unpinned entry older than 24 h is passed to `isSecret`, so each minute the whole old history is re-hashed on the main actor.
- Render path: `Views/Clipboard/ClipboardPanelView.swift:728` and `Views/Clipboard/ClipboardPanelCard.swift:493` call `itemClass` per visible row. The `&&` short-circuit limits this to rows with `conceals` true, but the hash still runs once per row per body evaluation.
- Cost: est. about 1 ms per MB of old text per minute (SipHash about 1 GB/s, per the comment), so about 200 ms worst case at the 200 MB cap; small for typical histories. Per-row cost while the panel is open when concealment is on.
- Fix: key `classCache` on `entry.contentVersion` (the vector cache at `Services/ClipboardCodeAndMeaning.swift:110-112` already does this), so a cache hit costs O(1). Keep the digest only for the miss path.

### F5. Image OCR backlog loop resolves and decrypts blob payloads on the main actor
- `Services/ClipboardStore.swift:1287-1320`. `scheduleImageIndexing()` creates a `Task` inside the `@MainActor` class. The `while` condition evaluates `entry.imageData` (`:1295`).
- `ClipboardEntry.imageData` (`Models/ClipboardEntry.swift:83-91`) calls `ClipboardBlobVault.shared.resolve(data)`, which on a cache miss does `Data(contentsOf:)` and decryption (`Services/Clipboard/ClipboardBlobVault.swift:76-90`). That is disk I/O and AES on main, once per image.
- Trigger: `scheduleImageIndexing()` runs after every save and every load (`:1285`, `:946`). Any image without `recognizedImageDigest` is picked up. After the first pass each image has its digest, so the cost is one main-thread blob read per newly copied image and one per image on the first launch after an upgrade.
- Fix: move the `entry.imageData` read into the detached OCR work (`ClipboardImageText.recognize` already runs off main), and keep main for the `entries[index]` update only.

### F6. Window dimmer copies the full on-screen window list every 0.35 s (opt-in, heavy when on)
- Timer: `Services/Focus/WindowDimmer.swift:18` (`interval = 0.35`) and `:66-70`. Started only when `AOMWindowDimEnabled` is on (`:39-41`, called from `App/AppDelegate.swift:149`).
- Tick: `:128-133`. Each tick calls `NSWorkspace.shared.frontmostApplication` and `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], …)` (full list, a dictionary per window), then computes the hole. The redraw is skipped only after the list is built (`:136`).
- Cost: about 2.9 full window-list copies per second while the dimmer is on (est. several ms each with many windows, plus the frontmost lookup).
- Fix: track the front PID from `didActivateApplication` and the frame from AX move/resize notifications (or a 1 s timer); query only the front window by ID. Skip the full list when the frontmost PID and the pointer have not changed.

### F7. Window pins poll at 6.7 Hz with a window-list query and AX reads (only while a pin exists)
- Timer: `Services/WindowPinningService.swift:304` (0.15 s, tolerance 0.03). `tick` at `:337-353` returns early when no pins exist.
- Per tick: `WindowPinSnapshot.read` (`:515-541`) calls `CGPreflightScreenCaptureAccess()` (`:518`), `WindowInfoQuery.descriptions` (CGWindowList from array, `Services/WindowInfoQuery.swift:7-14`), and two AX reads per pin for minimized and full-screen state (`:528-534`). The read runs off main via `snapshotPoller`, so the main thread cost is small.
- Cost: est. 6.7 × (1 window-list query + 2 × pins) IPC calls per second for as long as a pin is on screen, which is a wakeup-and-IPC cost rather than a main-thread one.
- Fix: relax to 0.3-0.5 s when the pinned windows did not move in the last tick, or use AX move/resize/miniaturize observers (`kAXMovedNotification`, `kAXWindowMiniaturizedNotification`) and keep polling only to catch Space changes.

### F8. Screen-text trigger captures the display every 2-60 s and downsamples it on the main actor (only when a screen-text trigger is configured)
- Timer: `Services/TriggerWatchers722.swift:163-172`. Tick: `:174-192`. The capture is `ScreenCaptureService.shared.captureArea` (`:184`, off main), but the `Task` is `@MainActor` and calls `Self.thumbnail(capture.image)` at `:185`, which draws the full-resolution screen image into a 32×18 `CGContext` (`:220-231`) on main.
- Cost: est. several ms per tick on main for a Retina display, plus a full screen capture every interval even when nothing changed (the change check only prevents OCR).
- Fix: move the thumbnail draw into the detached task (or ask ScreenCaptureKit for a 32×18 configuration), and raise the default minimum interval when nothing is changing.

### F9. Home Workspace polls the shortcut-conflict scan and the audio device list every 4 s while visible
- Loop: `Views/HomeDashboardView.swift:83` (`statusInterval = 4`), `:212-218`. `refreshStatus` at `:225-258` runs in `Task.detached`: `ShortcutConflicts.clipboardHistoryConflict` (`Services/ShortcutConflicts.swift:24-38`: `NSWorkspace.shared.runningApplications` plus one `readPreference` (CFPreferences, cross-process) per known app that is running), `AudioOutputService.currentDeviceID()` and `AudioOutputService.devices()` (full device enumeration), and `AOMModuleStatusBoard.all`.
- Gate: only while the Workspace page is on screen (`aomVisibleTask`), so this is not idle cost, but it is the heaviest visible poll in the app.
- Fix: compute the conflict only when the front app or the clipboard shortcut changes (`didActivateApplication` / shortcut change notification); read the default output device from the CoreAudio default-device listener that `AppAudioEngine` already has, not by enumerating all devices every 4 s.

### F10. Global mouse-move monitor for hover zones does per-event screen enumeration on main (only with hover triggers)
- Monitor: `Services/TriggerSystemSignals.swift:680-683` (`addGlobalMonitorForEvents` for `.mouseMoved`, `.leftMouseDragged`, `.rightMouseDragged`), each event → `send(.pointer(...))`.
- Consumer: `Services/SystemTriggerMonitor.swift:144-146` → `hover.move(to:screens: screenFrames(), now:)` and `pollHover()` on every event, so `screenFrames()` (`NSScreen` enumeration) and the zone evaluation run per mouse move on main (up to 120 Hz).
- Fix: coalesce to 30 Hz (the dwell timers only need that), and cache screen frames until `didChangeScreenParametersNotification`.

## 2. Additional items (lower impact or unverified)

- `Services/TimeTracking/TimeTracker.swift:188` (5 s tick, opt-in, default off): per sample it calls `NSWorkspace.shared.frontmostApplication` (`:206`), `CGEventSource.secondsSinceLastEventType` (`:207`), `Calendar` day-key math (`:252-255`), and `String(format:)`. It publishes `today = ledger.kept` every 5 s (`:231`) and saves every 12 samples (`:231`, about 60 s). Fix: use the front-PID cache (same as F1); publish only on change.
- `Services/Focus/FocusIdleAppsController.swift:272-274`: a one-shot timer rescheduled per evaluation, not polling. OK.
- `Services/ActionWindowSupport.swift:153-190`: 60 Hz timer during an active window drag or resize (bounded by mouse release and deadline). Each step calls `NSRunningApplication(processIdentifier:)` (`:168`) and AX setters on main. Fix: check the target once per 0.5 s or via the app's termination notification.
- `Services/Files/FilesDialogTracker.swift:246-251`: 1 s AX liveness on a background queue, only while an Open/Save dialog is attached. Low impact.
- `Services/AudioHomePod/AudioRealtimeMemory.swift:146-151`: touches the whole `__TEXT` segment every 1 s on a global queue while an AirPlay direct stream runs. Deliberate and documented (7.12.1); keep.
- `Services/SystemTools/Sensors/SensorHistory.swift:81` (30 s, 8 s when alerts): calls `HardwareCareModel.refreshBattery()` → IOKit `AppleSmartBattery` property dump (`Services/BatteryCare/BatteryTelemetry.swift:54-62`) and six SMC reads plus fan reads (`Services/SystemTools/Sensors/HardwareReader.swift:8-33`), off main. Low; only while the sensor menu item is visible.
- `Services/SystemTools/SystemToolsStatus.swift:284-289` (2 s while System Tools is visible): slow reads (Wi-Fi, disk, battery) run once (`:310`), then only the cheap set. Fine.
- `Services/SystemTools/NetworkThroughput.swift:36` (1 s while the gauge sheet is open): `getifaddrs`-style counter read; OK.
- `Services/PermissionWatchdog.swift:86-93`: 10 s when granted, 2 s when untrusted. `AXIsProcessTrusted` is cheap. Low.
- `Services/SecureInputHotKeys.swift:174` (0.5 s, always on): `IsSecureEventInputEnabled()` plus an unchanged-set check; the shortcut closure runs only when secure input is on (`:134-140`). Acceptable.
- `Services/TrackpadMonitor.swift:273-276` (2 s, always on when monitoring): `checkHardwareHealth` returns at once unless triggers or utility layers need the hardware (`:281-283`). Acceptable. The per-frame path uses the cached front app (`:39-57`) and a cached applicable-trigger list keyed by front app and modifiers (`:547-557`). Good.
- `Services/LiveTouchState.swift:70-125` and `Services/TrackpadMonitor.swift:397-401`: the touch display is gated on `visualizerCount > 0` and throttled to 30 Hz. Good.
- `Services/ClipboardStore.swift:411` (0.5 s while history is on, 60 s when paused): reads `NSPasteboard.changeCount` only. The comment at `:390-393` records the deliberate trade-off. Keep; it is the largest always-on wakeup source in the app, though, so any cheaper change signal would be worth more than anything else here.
- `Views/AppAudioMixer.swift:390-408`: 10 Hz meters, reference-counted by `beginMetering`/`endMetering`, stopped when the mixer closes. Good. Meter levels go to a separate `meters` object so the whole mixer does not re-render (`Views/AppAudioMixer.swift:33`, `:384`).
- `Views/AOMMenuBarPanel.swift:216`: `aomEvery(5, while: hasActiveSessions)`: gated. Good.
- `Views/PermissionsSettingsView.swift:48`, `Views/TutorialView.swift:61`, `Views/MenuBar/MenuBarSetupGuide.swift:62` and `:228`: visible-only tickers. Good.
- `Views/Clipboard/ClipboardPanelView.swift:19`, `Services/ClipboardStore.swift:151-156`, `Views/ClipboardPanelState.swift:157-169`, `:179-190`: the clipboard result list is memoised on `revision` and a results key. No O(n²) found on the open-panel path.
- `Views/Launcher/QuickCommandPalette+Presentation.swift:83-110`: many `objectWillChange` subscriptions call `sourcesChanged()`. Only while the launcher is open; the list is cached per key. Low.
- `App/AppDelegate.swift` and `Services/Focus/FocusSessionController.swift:387`: 1 s tick only while a focus timer is running. Good.
- `Services/MicMute/MicMuteController.swift:251`: 0.25 s hold watchdog only while a modifier is held. Good.
- Not verified (did not read the gate or the body): `Services/PointerEngine/PointerScroll.swift:76` (120 Hz), `Services/AirPlayOutputRenderer.swift:291` (10 Hz health check), `Services/AudioDiagnostics.swift:357`, `Services/Palette/PaletteRoutes/PaletteRouteModels.swift:118` (3 s process list), `Services/Present/PresenterOverlay.swift:136` (30 Hz), `Services/FolderRules/FolderRulesEngine.swift:147` (sweep while active), `Services/ResilientFileWatcher.swift:36` (adaptive interval), `Services/MenuBar/MenuBarWeather.swift:126` (300 s). Check these gates before acting on them.

## 3. Always-on / idle poll inventory

Interval and what runs. "Default" is the state on a fresh install unless the gate says otherwise.

| Interval | Where | Gate | What it does |
|---|---|---|---|
| 0.5 s | `Services/ClipboardStore.swift:411` | default on (history enabled) | `NSPasteboard.changeCount`; `trim()` every 60 s (`:448`) |
| 0.5 s | `Services/SecureInputHotKeys.swift:174` | always | secure-input check, shortcut set compare |
| 0.5 s / 0.2 s burst | `Services/MissionControlOverlayService.swift:81-125` | default on | AX walk of Dock and WindowManager (F2) |
| 2 s (tol 0.5) | `Services/TrackpadMonitor.swift:273` | when monitoring | health check, returns early unless needed |
| 2 s (tol 0.3) tick, 6 s sweep | `Services/AppAudioEngine.swift:261` | default on (`AOMSoundEnabled`) | full CoreAudio sweep when idle (F3) |
| 10 s (2 s untrusted) | `Services/PermissionWatchdog.swift:86` | when started | `AXIsProcessTrusted` |
| 20 s | `Services/SystemTriggerMonitor.swift:213` | only with daily / interval triggers | trigger tick |
| 0.35 s | `Services/Focus/WindowDimmer.swift:67` | opt-in dimmer | full window list (F6) |
| 0.15 s | `Services/WindowPinningService.swift:304` | only while a pin exists | window list + AX (F7) |
| 2-60 s | `Services/TriggerWatchers722.swift:163` | only with screen-text triggers | screen capture + OCR on change (F8) |
| 1 s (watchers) | `Services/SystemTools/NetworkThroughput.swift:36` | gauge visible | interface counters |
| 2 s | `Services/SystemTools/SystemToolsStatus.swift:284` | System Tools visible | CPU, memory, thermal |
| 4 s | `Views/HomeDashboardView.swift:83,213` | Workspace visible | conflict scan, device list (F9) |
| 5 s | `Services/TimeTracking/TimeTracker.swift:188` | opt-in | frontmost app, idle, title (main + IO queue) |
| 8 s / 30 s | `Services/SystemTools/Sensors/SensorHistory.swift:81` | sensor item visible | battery and SMC (off main) |
| 8 s / 60 s | `Services/BatteryCare/HardwareCareModel.swift:67,340` | Battery view / background need | battery sample |
| 10 s | `Services/Network/HotspotSaver.swift:203` | costly connection | counter delta, UserDefaults write |
| 3 s / 10 s | `Services/Network/ConnectionMap.swift:60,73` | view open / watch setting | connection refresh |
| 30 s | `Services/SystemWatch/MemoryWatch.swift:26` | module on | memory and swap; app list only on alert (good) |
| 300 s | `Services/MenuBar/MenuBarWeather.swift:126` | weather module on | weather refresh |
| 600 s | `Services/Bluetooth/BluetoothBatteries.swift:57` | HUD or alerts on | battery refresh |
| 1 s | `Services/Focus/FocusSessionController.swift:387` | focus timer running | session tick |
| 1 s | `Services/Files/FilesDialogTracker.swift:248` | Open/Save dialog attached | AX liveness |
| 1 s | `Services/AudioHomePod/AudioRealtimeMemory.swift:146` | AirPlay direct stream | __TEXT touch (by design) |
| 0.25 s | `Services/MicMute/MicMuteController.swift:251` | modifier held | modifier tracker |
| 60 Hz | `Services/ActionWindowSupport.swift:153` | window drag or resize | AX set per frame |
| 30 Hz | `Services/LiveTouchState.swift:114` | visualizer visible, trails present | fade |
| 10 Hz | `Views/AppAudioMixer.swift:390` | mixer open (refcounted) | level meters |
| per mouse move | `Services/TriggerSystemSignals.swift:680` | hover triggers | screen frames and zones (F10) |

## 4. Checked and fine (short list)

- Clipboard blob vault read-through cache and idle clear (`Services/Clipboard/ClipboardBlobVault.swift`), already handled.
- `Timer.publish` in SwiftUI bodies replaced by `aomEvery` (`Views/AOMPeriodic.swift:16-21`).
- Regexes are static or cached (`Services/AOMRegexCache.swift`; the `try!` statics in `ClipboardSecretScanner` and `ClipboardIntelligence`). No `NSRegularExpression` creation inside loops found.
- `DateFormatter` creation per call exists in about 20 places (e.g. `Services/PresetManager.swift:359`, `Services/ScreenRecordingService.swift:101`, `Services/Backup/BackupEngine.swift:192`, `Services/Palette/PaletteFreeSlots.swift:79-84`, `Views/Files/...`). None found in an idle timer; `Services/Core/AOMFormatters.swift` has shared ones. Low.
- `AppState` (`ViewModels/AppState.swift`) has 15 `@Published` properties, all low-frequency. No high-rate publisher found on it.
- High-frequency `@Published` values are on small objects that are visible-gated: `AppAudioMixer.meters` (10 Hz), `LiveTouchState` (touch frames, visualizer-gated), `ScreenRecordingService.elapsedSeconds`.
- `ClipboardStore.persist` (`:1433-1500`) runs on a background queue; blob hashing happens only for payloads not yet written; `releaseWrittenPayloads` keeps the resident set down. Each save still re-encodes the whole index JSON and re-stats the blob directory (`:1490-1492`): O(history) per save, after an 800 ms debounce. Medium on common copy actions for large histories; not ranked above because it is off main and debounced.
- `ClipboardStore.swift:942` restore-path loop is `O(n*m)` (`entries.contains` inside a loop over restored ids); only on restore/undo, not on idle.
- `ClipboardStore.swift:1134` (`ids.filter { entries.contains }`) is O(selection × history) on paste-stack actions; small in practice.

## 5. Suggested next step (not done)

Measure before changing anything: `AOMPerformance` already has keys `Audio.sync`, `MissionControl.probe`, `WindowPin.snapshot`, `Keyboard.handleInput`, `SystemStatus.sample`, `Hardware.sample`. Run the app idle for 10 minutes with the default settings and compare the `MissionControl.probe` and `Audio.sync` counts and durations against the 2 Hz and 6 s expectations above. Use `powermetrics` or Activity Monitor's Idle Wake Ups column for F2 and F3.
