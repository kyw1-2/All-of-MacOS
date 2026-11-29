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
| MEM-01.1/.2 blob store, history-v3 | done (part) | history-v3: index + content-addressed encrypted blobs (>16 KB), only new blobs written, unreferenced collected, v2/v1 migrated, hashes verified on load. Payloads stay resident in memory (34 call sites read `items` synchronously): lazy loading open |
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
| BUG-11.3 audio output races | done (part) | request queue pinned to main; NSAppleScript alert-volume calls: open |
| BUG-11.4 deleted variables, BT proxy | done (part) | deletions emit ""; Bluetooth target proxy: open |
| BUG-11.5 RecordingFocus | done | `AOMProcessRunner` |
| 4-A core modules | done | `Core/`: AOMProcessRunner, AOMPathPolicy, AOMPrivacyDefaults, AOMScreenCoords (+AOMDefaultsGeneration), AOMFormatters, AOMLocked, AOMAX, AOMEventHooks (EventMonitorBag, ManagedEventTap), AOMSyntheticEvents, AOMCoreAudio, AOMAtomicFileStore, AOMCodeSignature, AOMKeyWindowState. Adoption is partial: 99 raw AX reads and most taps still use their own code |
| 4-B god files | done (part) | 19 files split one type per file (e.g. AppAudioEngine 2,332→1,765, AirPlayOutputRenderer 1,577→678, WindowManager 1,226→742, PaletteAI 1,088→16, ClipboardMCP 969→22). The primary classes themselves (their extensions share private state) are not split; TitleBarWindowSnap had nothing separable |
| 4-C views out of Services | done | 34 views from 17 files into `Views/<domain>/<File>+Views.swift` |

## Part 2 (363 files)

| ID | Status | Notes |
|---|---|---|
| MEM-01 keyboard/mouse monitor | done | tap retain dropped last, `static weak`, Esc in the tap (FIX-05) |
| MEM-02 selection overlay / recentlyClosed | done / not a defect | overlay released on choice; recentlyClosed entries are evicted by CaptureHistory's byte budget and re-read from PNG |
| MEM-03 background removal context | done | |
| MEM-04 clipboard compression | done | no second snapshot, history skips the replacement |
| MEM-05 dictation HUD | done | one hosting view + model, width 120–340 (FIX-15) |
| MEM-06 intelligence caches | done | bounded prune, weak-keyed paste logs |
| MEM-07 other caches | done (part) | FocusAppCatalog icons bounded; DisplayControl gamma and ActionFlowState: not a defect (keyed by displays / actions that exist, a handful); approval PDF text kept (the approval preview builds PDF-derived names from it); bookmark loader: open |
| MEM-08 observers/deinit | done (part) | menu-bar icon observer no longer duplicated; PointerScroll and HyperKey observers: not a defect (installed once, guarded); Mic/Focus/Backup deinit: open |
| MEM-09 dlopen/IOHID | done (part) | lock screen, WebP, PowerUI once; PointerAcceleration IOHIDManagerOpen: kept (opening pointing devices may raise an Input Monitoring prompt; the registry is re-read on activation and wake) |
| MEM-10 finished objects | done | macro events cleared; finished NSSounds released; WindowManager history: not a defect (capped at 50) |
| MEM-11 pools | done | PDF pages-as-images (and no TIFF round trip), backup SHA-256 |
| MEM-12 SCShareableContent TTL | not a defect | the display cache is cleared on every display change; 300 s kept |
| PERF-01.1 secure-input poll | kept by design | off-secure ticks only call IsSecureEventInputEnabled (shortcuts are built only while it is on); a slower idle poll would delay hotkeys in a just-focused password field |
| PERF-01.2 second pasteboard poller | kept by design | compression must work with history off; no shared poller yet: open |
| PERF-01.3/.4 sensor timers, IOPS sources | done (part) | one AOMPowerSourceMonitor (common modes, weak handlers) replaces four IOPS sources; the sensor timers: open (they already share HardwareCareModel.sampleNow and stop when unused) |
| PERF-02 main-thread AX/I/O | done | TimeTracker titles + saves + hourly prune off main; pins' AX state read with the snapshot; Quick Access import decode off main; sendKeyStroke uses `AOMKeyWindowState` (no main.sync); MacMagic waits (runner) |
| PERF-03 TriggerGate O(N²) | done | `isTriggerActive` |
| PERF-04 formatters / NLTagger | done (part) | RemoteFiles, NLTagger; others: open |
| PERF-05 image paths | done (part) | WebP vImage unpremultiply + one dlopen; hasTransparency reads 8-bit RGBA/BGRA in place; encode via CGImageDestination: open |
| PERF-06 write amplification | done (part) | backup progress throttled, sensor snapshot every 5 min, link-router settings cached, folder-rule activity already written on a queue; AppInputSources/Hotspot batching: open |
| PERF-07 XPC/HID/dictation tap | done (part) | ScriptRunner event-driven (no 10 ms loop); connection reuse: kept by design (one Runner per connection lets two scripts run and never retries one after a crash); HID matching, dictation buffers: open |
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
| FIX-13 Zoom /my/, browser instance | not a defect (part) | a vanity /my/ link falls back to the browser (only numeric rooms map to zoommtg); browser instances: open |
| FIX-14 Finder icons timing, import checks | done | waits up to 400 ms for Finder; imports: regular file ≤200 MB, ≤32,768 px, ≤100 MP, MP4 only |
| FIX-15 HyperKey, DDC, WebDAV/Keychain | done (part) | HUD width, HyperKey reset, DDC dropped after 3 failures (newer request still sent), new keychain items ThisDeviceOnly; WebDAV http warning: open |
| FIX-16 screen-lock probe | done | InputSourceBadge uses ScreenLock |
| DEDUP-01 runners | done | Files, FolderRules, SystemTools, Palette, AI shell, MacMagic, RecordingFocus |
| DEDUP-02…12 | open (part) | formatters, synthetic tag, unique-name, in-progress extensions done |
| MOD-01…07 | done (part) | see 4-B/4-C; AppDelegate/ActionExecutor/KeyboardMonitor protocol-based handler registries and Local Swift Packages: open (they need public API across modules and a redesign of the singletons) |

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
| SEC-01 child processes inherit TCC | done (part) | local router: user-owned, not group/world-writable, SHA-256 consent once per version, stopped on timeout, log rotated; Palette Scripts already require a trusted hash; CLIs (claude/codex/dsh) are the user's own tools: kept |
| SEC-02 ASAR extraction | done | links contained, index ≤32 MB, file ≤100 MB, total ≤512 MB, depth ≤32, offset overflow, signature check |
| SEC-03 aom://share-images | done | only `<UUID>.<ext>` regular files in the Share extension's staging folder |
| SEC-04 project paths | done | annotation wallpapers only from system wallpaper folders; studio backgrounds regular files ≤50 MB |
| SEC-05 link-card SSRF | done | every resolved address checked (v4, v6, mapped), on redirects too |
| SEC-07 autofix in password fields | done | secure input + front app checked before erase and retype; JetBrains excluded |
| SEC-08 screen text OCR | done | gate, pause, lock, secure input |
| SEC-09 automation links | done | gate + pause, steps and risky steps shown, window links 1/s |
| SEC-10 ReDoS | done | nested quantifiers refused for user patterns (`AOMRegexCache.userRegex`, window-title validation) |
| SEC-11 AI files | done | AI folder 0700, chats 0600, continue file removes itself |
| SEC-12 helper signing | done (part) | ScriptRunner built per ARCHS like the hardware helper; hardened runtime: kept (the app itself is self-signed and not notarized; untested on the privileged helper) |
| BUG-16 XPC universal | not a defect | the app is built for the build Mac's architecture only; the helper matches it (ARCHS now honoured) |
| SEC-13 Ulanzi | done | loopback host + port check, textContent, JSON guard, readyState |
| SEC-14 import validation | done | one `isValidForImport` for project and clipboard; clipboard image ≤200 MB/100 MP, downsampled |
| BUG-09 Spotlight empty predicate | done | |
| BUG-10 browser tabs pipes | done | runner |
| BUG-11 highlight loop | done | empty match advances; excerpt search capped |
| BUG-13…15 Ulanzi | done | worker constant, single onmessage, escaped wildcards, falsy payloads, timeout reject, URL encoding, non-JSON errors, getProperty |
| BUG-17 input badge | done | generation token, hosting view reused |
| BUG-18 dsh start | done | kept as `task`, chat ticket |
| BUG-19 statistics flush | kept by design | `ioQueue.sync {}` is the 3.4.42 quit deadlock (UserDefaults post waits for main) |
| BUG-20 calculator | done | non-finite results and tan(90°) are math errors |
| BUG-21 snippet route | done | paste only with a target |
| BUG-22 misc | done | screen-text case, ActionTree ASCII names, `is:secret` chip, cursor thinning bound |
| PERF-01 EOF spin | done | handlers remove themselves at EOF (PaletteAI, runner); failed launches clear them |
| PERF-02 link-card bytes | done | delegate chunks |
| PERF-03 AudioAtomicCounter | kept | one indirect call per operation; swapping the realtime atomics is not testable here without HomePod/AirPlay runs |
| PERF-05 preset saves | done (part) | one write for a pending + new preset, Core Data reset after save; TriggerAction direct init: open |
| PERF-06 weather formatters | done | |
| PERF-07 capture thumbnails | kept by design | evicted entries are drawn from the PNG and not kept, which bounds the thumbnail cache |
| PERF-08 template search | done | offsets precomputed |
| PERF-09 statistics / variables | done | gesture statistics in `gesture-stats-v2.json` (defaults entry migrated once; flush now waits for the queue safely); workflow variables cached per defaults change |
| BUG-19 (again) | done | with the file store the flush is ordered (`ioQueue.sync`, no notification is posted) |
| PERF-10…12 | open | HUD hosting reuse elsewhere, pinned-window video queue, diff/digest/30 Hz tasks |
| MEM-04 CaptureHistory | done | 192 MB resident (not 96: cards would decode constantly), orphan PNGs removed at launch |
| MEM-05 meaning vectors | done | pruned past 1,500 |
| MEM-06 link failures | done | 5-minute expiry, bounded, generation |
| MEM-07 drag files | done | purged with their captures |
| MEM-08 AI process | done | handlers cleared on a failed launch; router stopped on timeout, log rotated |
| MEM-09 palette hot keys | done | deinit |
| MEM-10 Core Data | done | reset after save and rollback |
| MEM-11 system sounds | done | bounded |
| MEM-13 diff job | not a defect | cleared when the route closes (QuickCommandPalette+Routes/Presentation) |
| FEAT-05 window drag | done | 50 ms AX timeout, origin first |
| FEAT-09 relaunch | done | 30 s bound, `--` |
| FEAT-10 activation snapshot | done | window list kept once wanted |
| FEAT-02 motion blur angle | done | |
| FEAT-07 agent watchdog | done | 120 s without output ends the turn |
| FEAT-04 snippet clipboard copy | done | over 16 MB the snippet is typed |
| FEAT-08 screencapture cancel | done | |
| FEAT-01 batch rename | done | swaps and shifts in two phases, undo too |
| FEAT-06 OSD fallback | done | AOM HUD when OSDUIHelper fails |
| FEAT-03 weather language | kept | the Korean menu-bar labels are 7.11's choice; the settings show both |
| MEM-12 static dictionaries | not a defect | keyed by targets, HID elements and apps that exist (small, bounded by the devices) |
| MEM-14 lifetime observers | not a defect | process-lifetime singletons |

## 7.27.1 (review of 7.27.0 at 4d0494a: 6 "blockers", 8 medium)

Each claim was checked before changing anything; measurements were taken
on this Mac (macOS 27.3) with small probes built from the real source.

| Item | Status | Evidence / what changed |
|---|---|---|
| B1 clipboard "AOMBLOB1:" text | done | confirmed: inline text starting with the marker was read as a blob reference and `invalidArchive` locked storage. Index `blobFormat: 2` escapes such payloads with `AOMRAW1:`; a 7.27.0 index (no format) reads marker-looking text as text when it is not a valid reference or its blob is missing; a lost blob drops that one payload, not the history. Quarantine now moves `blobs/` with the index (`blobs.unreadable-<stamp>`), so the next save no longer deletes the backup's payloads. Tests: `AOM7271Tests` index values and a reload of copied marker text |
| B2 Share extension path | done (different cause) | the claim that a sandboxed process's temporary folder is `/var/folders/…` is wrong: a sandboxed probe printed `~/Library/Containers/<id>/Data/tmp`. The real fault was older: all three extensions were linked as dylibs (`-emit-library`), codesign put no entitlements on them, and pluginkit silently refused them (`pluginkit -m` listed none of AOM's; a probe copy with an executable appex registered at once, the dylib one did not). Extensions now link with `-e _NSExtensionMain`; the build fails if an appex is not an executable with the sandbox entitlement. Both sides use `AOMSharedImageStaging.directory` (built from `getpwuid`'s real home). Not checked yet: the Share menu end to end in Finder and macOS asking to let AOM read the extension's container |
| B3 XPC ScriptRunner | done | EOF spin confirmed: `exec >/dev/null; sleep 3` used 2.99 s CPU in 3 s (0.00 s after). The `io.sync` hang did not reproduce (an endless writer, also a `setsid` grandchild), but reads are now bounded per event (32 chunks), EOF cancels the source, and the exit is watched on its own queue |
| B4 redirect guard shadowed | not a defect (hardened) | a probe with a session delegate and a task delegate lacking the redirect method: the session's `willPerformHTTPRedirection` was called and the 302 to loopback stopped. `BoundedFetch` now forwards both callbacks to the guard explicitly; the DNS check runs off the cooperative pool |
| B5 recording writer | done | readiness and writer status re-checked on the render queue before each append; renders drained before `cancelWriting` on cancel and on a failed start; zero-size camera frames skipped. Kept 2 frames in flight (the queue is serial) |
| B6 horizontal refinement | done | confirmed by computation and a probe: true shifts 10/90 gave 14/89 with the +90° turn, 10/90 with −90°. Test added |
| M1 lock around addObserver | done | observers registered once by `static let`, outside the lock |
| M2 conditional groups cached | done | the cache key gains the current second while any enabled group has conditions |
| M3 cancel before `withDeadline` | done | one locked state; a cancel that came first answers with `CancellationError` at once. Test added |
| M4 statistics migration | done | written synchronously at load, the defaults entry dropped only after the write succeeds. Test with an unwritable file |
| M5 CoreAudio list size | done | the buffer's whole-element size is what is passed |
| M6 ReDoS check | done | a structural scan: nested repeats at any depth, repeats over overlapping alternatives (`(a|aa)+`, `(|a)+`); `(a|b)+` stays allowed |
| M7 runner pipe race / D-state | done | handler and final drain serialized per pipe (`PipeReader`); no unbounded `waitUntilExit` (status −1 if the child never exits); nettop runs through the runner |
| M8 proxy / harness / alpha scan | done | the previous router is stopped before another starts; `.venv` interpreter used only when its folders are private and its target is the user's or root's and not writable by others; harness parents checked by real path, unpacked files counted toward the limits; alpha scan guards size, stride and the last row |
| SEC-12 hardened runtime | kept | still self-signed without a Team ID; library validation would refuse the bundled WebP libraries. Revisit with Developer ID |
