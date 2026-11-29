# 7.27 refactoring ledger (specs: Part 1 "125 engine files", Part 2 "363 files", Part 3 "176 files")

Branch `feat/7.27`. Every item of the three pasted specs, with what was done.
Status: **done** (changed, CI-built), **not a defect** (checked in the code;
reason given), **kept by design** (a deliberate, measured choice; reason
given), **open** (not done yet). Spec line numbers were for compressed
sources and did not match; each item was located by grep.

## Part 1 (125 engine files)

| ID | Status | Notes |
|---|---|---|
| MEM-01.3 PNG+TIFF twice | done | `ClipboardStore.redundantBesidePNG` |
| MEM-01.4 captureTasks unbounded | done | keyed, self-removing (`track`) |
| MEM-01.5 pendingLayouts copies | not a defect | `[[String: Data]]` is copy-on-write; no bytes are duplicated |
| MEM-01.6 deinit | done | pause timer, indexing/loading/capture tasks |
| MEM-01.1/.2 blob store, history-v3 | open | storage-format migration (encrypted archive) |
| MEM-02 recording session memory | done | firstImage, events, sidecar flag, per-session CIContext, bar key monitor |
| MEM-03 AI search 150 MB copy | done | 2 MB line-aligned chunks, autorelease per file |
| MEM-04 LiveSystemSignalProvider UAF | done | deinit, source invalidate, USB contexts outlive queued callbacks, common modes |
| MEM-05 trackpad tap ports, strong static | done | CFMachPortInvalidate on both taps, `static weak` |
| MEM-06 dlopen leak (multitouch) | done | process-wide symbols resolved once |
| MEM-07.1 AirPlayDirectStream [self] | not a defect | the IOProc's strong capture keeps buffers valid until `stop()`; every owner path calls `stop()` (AppAudioEngine 1728, 1902); `[weak self]` would add RT-thread weak loads |
| MEM-07.2 MixerBox retired EQ | not a defect | `setEffects` always empties the slots and is the only maker of a new chain, so a slot is free at every swap |
| MEM-08 floating menu panels | done | window delegate drops panel/editor and content; variable widget by notification |
| MEM-09 menu bar picture cache | done | 128 cap, disk prune, PNG encode off main (serial queue). "N× didSet in init": not a defect (observers do not run in init) |
| MEM-10 deinit/collections | done | NetworkThroughput/AppTraffic, TextSelectionMonitor, TextActionBarController, meeting keys prune, title-bar snap forgets quit apps, FilesRecentModel |
| MEM-11 pools, inode key, ruler copy, PDF limit | done | PDF loops, StorageMap, Files/Cleanup walks, ruler shows its own bytes, 100 MP Int64 |
| PERF-01 multitouch | done | cached symbols/IDs, generation counter, idle frames dropped on HID thread |
| PERF-02 recording on main | done (part) | render + append on a serial render queue; sidecar NDJSON: open (recovery reads the JSON format) |
| PERF-03 scrolling capture | done | band stitcher O(N), full-res refine ±1/scale |
| PERF-04 trackpad hot paths | done (part) | applicable-trigger cache, settings snapshot, screen frames cache; single menu-bar hover coordinator: open |
| PERF-05 folder rules | done | PDF read only when it can change a verdict, signatures per pass, cached formatters |
| PERF-06 audio output | done | Settings route walk off main, absolute volume coalesced, input devices cached, queue on main |
| PERF-07.1 zip | done | no per-file fsync, write(2) from the buffer |
| PERF-07.2 floating variable widget | done | |
| PERF-07.3 text capture | done (part) | parallel re-reads, CPU invert; fuse/slots reuse: not a defect (hints change the slots) |
| PERF-07.4 pitch | done | 8 kHz + parabolic peak |
| PERF-07.5 Set(keys) per item | done | |
| PERF-07.6 app audio timer | done (part) | backstop 1 s → 2 s; MixerBox one-lock snapshot: open |
| BUG-01 MCP socket | done | close in cancel handler, 16-connection cap, 5 s auth, denial flushed, bridge line cap, `--token` warning |
| BUG-02 ClickHints ordering | done | half-point buckets |
| BUG-03 Passwords / dangling symlink | done | `AOMPrivacyDefaults` + one-time migration, lstat |
| BUG-04 AI tools | done | .env through links, one-letter CJK, mdfind SIGKILL + reaped, dated-result cap |
| BUG-05 streaming command hang | done | 3 s drain grace, single completion |
| BUG-06 text-action pasteboard | done | counted suppression, deadline first |
| BUG-07 isTriangle / append | done | |
| BUG-08 ⌘-drag tag | done | `SyntheticInput.post`; all 0x475454 literals → `SyntheticInput.selfTag` |
| BUG-09 files dialog | done (part) | newest kept, subscription narrowed, weak self; thread claim: not a defect (CFRunLoop source API is thread-safe; IsSecureEventInputEnabled is called off main across AOM) |
| BUG-10 meeting recorder | done | whole-transcript map-reduce, tap writes on a queue + drain |
| BUG-11.1 32-bit counters | done | per-interface wrap-aware totals; nettop 5 s |
| BUG-11.2 title-bar snap races | done | `AOMLocked` flags/counters, resnap reads off main |
| BUG-11.3 audio output races | done (part) | request queue pinned to main; NSAppleScript off main: open |
| BUG-11.4 deleted variables, BT proxy | done (part) | deletions emit ""; Bluetooth target proxy: open |
| BUG-11.5 RecordingFocus | done | `AOMProcessRunner` |
| 4-A core modules | done (part) | `Core/`: AOMProcessRunner, AOMPathPolicy, AOMPrivacyDefaults, AOMScreenCoords (+AOMDefaultsGeneration), AOMFormatters, AOMLocked. AOMAX, AOMEventHooks, AOMSyntheticEvents, AOMCoreAudio, AOMAtomicFileStore: open |
| 4-B god files | open | |
| 4-C views out of Services | open | |

## Part 2 (363 files)

| ID | Status | Notes |
|---|---|---|
| MEM-01 keyboard/mouse monitor | done | tap retain dropped last, `static weak`, Esc in the tap (FIX-05) |
| MEM-02 selection overlay / recentlyClosed | done / not a defect | overlay released on choice; recentlyClosed entries are evicted by CaptureHistory's byte budget and re-read from PNG |
| MEM-03 background removal context | done | |
| MEM-04 clipboard compression | done | no second snapshot, history skips the replacement |
| MEM-05 dictation HUD | done | one hosting view + model, width 120–340 (FIX-15) |
| MEM-06 intelligence caches | done | bounded prune, weak-keyed paste logs |
| MEM-07 other caches | open | FocusAppCatalog icons, bookmark loader, ActionFlowState, DisplayControl gamma, approvals PDF text |
| MEM-08 observers/deinit | open | |
| MEM-09 dlopen/IOHID | done (part) | lock screen, WebP, PowerUI once; PointerAcceleration open/close: open |
| MEM-10 finished objects | done (part) | macro events cleared; NSSound delegate, WindowManager prune: open |
| MEM-11 pools | done | PDF pages-as-images (and no TIFF round trip), backup SHA-256 |
| MEM-12 SCShareableContent TTL | not a defect | the display cache is cleared on every display change; 300 s kept |
| PERF-01.1 secure-input poll | kept by design | off-secure ticks only call IsSecureEventInputEnabled (shortcuts are built only while it is on); a slower idle poll would delay hotkeys in a just-focused password field |
| PERF-01.2 second pasteboard poller | kept by design | compression must work with history off; no shared poller yet: open |
| PERF-01.3/.4 sensor timers, IOPS sources | open | |
| PERF-02 main-thread AX/I/O | open | TimeTracker, WindowPinningService, CaptureCoordinator decode, main.sync in sendKeyStroke; MacMagic waits: done (runner) |
| PERF-03 TriggerGate O(N²) | done | `isTriggerActive` |
| PERF-04 formatters / NLTagger | done (part) | RemoteFiles, NLTagger; others: open |
| PERF-05 image paths | done (part) | WebP vImage unpremultiply; hasTransparency, encode via CGImageDestination: open |
| PERF-06 write amplification | open | |
| PERF-07 XPC/HID/dictation tap | open | |
| FIX-01 capture deadline | done | unstructured tasks + once-resume |
| FIX-02 pipe deadlocks | done | shellEnvironment, lsof (runner) |
| FIX-03 assumeIsolated | done | keep awake, audio mixer |
| FIX-04 macro recorder | done | secure input, ordered activations, duplicate publish removed |
| FIX-06 secret scanner / MessageBox | done (part) | MessageBox locked; RTF off main: not a defect (only HTML import needs main) |
| FIX-07 hardware care | done | status race, outdated both ways, top-up message, overheat keeps battery, interruption handler |
| FIX-08 hotspot | done | |
| FIX-09 quick entry | done | |
| FIX-10 backup | done | + progress throttle (PERF-06 part) |
| FIX-11 MacMagic | done | lsof -F, openApplication |
| FIX-12 keep awake | done | |
| FIX-13 Zoom /my/, browser instance | open | |
| FIX-14 Finder icons timing, import checks | open | |
| FIX-15 HyperKey, DDC, WebDAV/Keychain | done (part) | HUD width done; rest open |
| FIX-16 screen-lock probe | open | |
| DEDUP-01 runners | done | Files, FolderRules, SystemTools, Palette, AI shell, MacMagic, RecordingFocus |
| DEDUP-02…12 | open (part) | formatters, synthetic tag, unique-name, in-progress extensions done |
| MOD-01…07 | open | |

## Part 3 (176 files)

| ID | Status | Notes |
|---|---|---|
| BUG-01 studio lockFocus off main | done | CoreGraphics + CoreText glyphs |
| BUG-02 render-bus effect getter | done | control lock around getter and exchange |
| MEM-02 idle AU leak | not a defect | a retired host waits until the bus renders again, the next swap, or teardown (`deinit` frees every retired host) |
| sweep() dealloc under lock | not a defect | finished sources are moved out and released after the lock already |
| BUG-03 shared-page munlock | done | per-page wiring counts in AudioRealtimeMemory |
| PERF-04 __TEXT toucher | kept by design | 7.12.1: macOS 27 refuses mlock on code; touching __TEXT only while a HomePod plays was measured to stop the IO-thread page faults (crackle) |
| BUG-04 silence cutter | done | whole floats, guarded copy, running RMS |
| BUG-05 ActionTree overflow | done | checked multiply (the 1,000 cap already bounded it); variable names ASCII like WorkflowVariables |
| BUG-06 TriggerSuppression | done | locked snapshot for input threads, refresh on main |
| BUG-07 rounded-rect radius | done | |
| BUG-08 blur over Black Out | done | mirror of everything below from the first covering layer |
| blur/pixelate scale, counter Y | done | |
| SEC-06 flatten keeps originals | done | undo/redo and analysis caches cleared |
| BUG-12 transport tick underflow | done | |
| AudioPCMQueue slot | done | `%=` |
| MEM-01 annotation caches | done (part) | wallpapers 12/64 MB with cost, secure redaction 32 MB with cost, image layers 256 MB |
| everything else in Part 3 | open | worked through in spec order |
