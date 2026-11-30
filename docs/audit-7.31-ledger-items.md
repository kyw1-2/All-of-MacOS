# AOM open-item audit (branch feat/7.30, read-only, 2026-11-30)

Method: each open / NOT_DONE / partial / deferred item in docs/design-7.12 ... 7.30 (+ 7.25.1, 7.17, 7.7, overhaul-plan skim) was grepped in AllOfMacOS/ and classified. "DONE" rows were checked by symbol or file presence (not run). Sizes: S < 50 lines, M 50-300, L > 300 or blocked. Blocked = needs signing / entitlement / private API / real hardware / macOS permission.

## A. Open items, ranked by user-visible value (DEFECT or S/M, no blocker)

| ledger § | item | status | kind | size | evidence (file:line) | what is missing / how to finish |
|---|---|---|---|---|---|---|
| 7.23 §3, 7.22 §3 (confirmed; 7.24 "not reproducible" is wrong) | Existing system-event triggers cannot be edited: screen-text text, interval and area are not loaded or shown in the Automation editor | PARTIAL | DEFECT | M | AllOfMacOS/Views/TriggerListPanel.swift:3-19 (AddTriggerSheet has only a create init, no Trigger parameter); :65-75 screenTextInterval, screenTextArea, pickScreenTextRegion; :581-606 controls; AllOfMacOS/Views/ModernGesturesWorkspace.swift:1042-1080 (When section, "Edit Input") calls TriggerConfigView(part: .input); AllOfMacOS/Views/ConfigurationPanel.swift:305-318 is the only systemEvent branch (forceTouch stage) | In TriggerConfigView add a systemEvent branch for screenTextAppears / screenTextAppearsIn that reuses the controls at TriggerListPanel.swift:581-606 (stepper, area picker, region picker), writing trigger.input through update{}. Same gap applies to other system events (display, power, wake, MIDI text): no editor after creation. Factor the system-event form out of AddTriggerSheet (lines ~270-300, 580-610, 690-750) so both sheets share it. |
| 7.24 §3 | Panel search row "Search “q” in the launcher" drops the query | PARTIAL | DEFECT | S | AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift:266-267 (row promises the query); AllOfMacOS/Views/AOMMenuBarPanel.swift:185-187 (onOpenLauncher closes and calls actions.openLauncher() with no argument); :21 openLauncher = AOMLauncherController.shared.show(); AllOfMacOS/Views/AOMLauncherController.swift:97, 127, 171 (only initialRoute is passed; reuse of kept content at :62-63); AllOfMacOS/Views/QuickCommandPalette.swift:22 initialRoute, :39 @State query; Launcher/QuickCommandPalette+Presentation.swift:265 (initialRoute applied on appear) | Add initialQuery to the panel's onOpenLauncher closure, AOMLauncherController.show(...) and QuickCommandPalette (set query on appear next to initialRoute). Bypass the kept-content path (AOMLauncherController.swift:62-63) when a query is given. |
| 7.25 §2 row 5.4 | Macro recorder does not record drags or scroll wheel | OPEN | FEATURE | M | AllOfMacOS/Services/Automation/MacroRecorder.swift (no drag or scroll event kinds; grep 0 hits); UI in AllOfMacOS/Views/Automation/MacroRecorder+Views.swift | Add leftMouseDragged (start and end points, relative to window or display as the clicks do) and scrollWheel steps in the listen-only tap; executor support in the existing macro playback. Needs a real-app run (ledger: not verified on Mac). |
| 7.23 §3 (7.22 §2 wish) | Clipboard expiry count is in the menu bar panel only, not on the status item | PARTIAL | FEATURE | S | AllOfMacOS/Views/AOMMenuBarPanel.swift:41, 63-64 (clipboardExpiring), :329 (panel text); AllOfMacOS/Services/ClipboardStore.swift:1185 expiringSoonCount(within:) | Show a badge or count on the status item from the same published value (existing status item code in AOMMenuBarPanel or App/AppDelegate.swift). Optional setting. |
| 7.28 §4a | Step Two encrypted export (2FA backup) | OPEN | FEATURE | M | No export code: grep of AllOfMacOS/Services/Vault and AllOfMacOS/Views/Vault finds no export or encrypt path; secrets live in keychain (AllOfMacOS/Services/Vault/TwoFactorVault.swift, TOTP.swift) | Passphrase-encrypted file (CryptoKit AES-GCM with a PBKDF2 or HKDF key) of names and secrets, plus an import path in TwoFactorView. Design question: 7.28 deliberately keeps secrets out of files; get a decision first. |
| 7.28 §6a | aom://link/<uuid> links and a Related section in Quick Access / Files | OPEN | FEATURE | S-M | No aom://link route (grep 0). Model: AllOfMacOS/Services/Links/ItemLinks.swift; UI: AllOfMacOS/Views/Links/LinkedItemsView.swift; URL routing pattern: AllOfMacOS/App/AppDelegate.swift:71 (open-launcher) | Register the aom://link host in the existing URL handler and open LinkedItemsView for the id; add a Related list to the Files shelf row menu / QuickAccessExpandedPreview. |
| 7.15 M09-M10 | Settings breadcrumbs and feedback | OPEN | FEATURE | S | AllOfMacOS/Views/SettingsHub.swift has no breadcrumb (grep 0); "Show in <Category>" exists at :76 and :1026 | Breadcrumb row above the detail pane in SettingsHub, from the category and section titles. |
| 7.17 D13, 7.15 M02 | Drag reorder for automation steps and for Favorites | PARTIAL | FEATURE | M (steps), S (favorites) | Steps: Move Up/Down only, AllOfMacOS/Views/ActionListPanel.swift:155-156 and ModernGesturesWorkspace.swift:1283-1284; no onDrag/onDrop in the step views. Favorites: 7.14 ledger "drag reorder NOT_DONE" | Use onDrag/onDrop with AutomationStepOrder.move (steps) and the existing Move Up/Down model (favorites). |
| 7.12 NEW-2 | History filter for "Needs review" (Folder Rules) | OPEN | FEATURE | S-M | "Needs review" is a state only: AllOfMacOS/Views/FolderRules/FolderRulesPanes.swift:135, FolderRulesPageModel.swift:492; no filter control in Views/FolderRules | Add a History segment or filter chip keyed to the needsReview state. Also check the NEW-2 page-range item (PDF rules beyond page 1) against FolderRulesPDFText.swift; not verified. |
| 7.22 §3, 7.23 §3 | System Tools storage map: duplicate-file overlay | OPEN | FEATURE | M | No hashing in Views/SystemTools (grep "duplicate" 0); map colours by folder, kind, age only | Group scanned files by size, then SHA-256 candidates (existing scan in StorageTreemap model); colour duplicates. Expensive on big trees: cap and show progress. |
| 7.16 V14, 7.15 M22-24 | Menu Bar pane list: roving focus and VoiceOver selected state | PARTIAL | DEFECT (a11y) | S-M | AllOfMacOS/Views/MenuBar/MenuBarControlPage.swift:92-95 (MenuBarPaneNavigation); ledger: traits only | Add accessibilityAddTraits(.isSelected) per row and roving focus (arrow keys already handled at MenuBarPaneNavigation); verify with VoiceOver on a real Mac. |
| 7.25 §2 row 5.2 | Remote pane inside the two-pane browser | OPEN | FEATURE | M | Remote is a separate sheet: AllOfMacOS/Views/Files/RemoteFilesView.swift, AOMToolWindows.swift; dual pane: AllOfMacOS/Services/Files/FilesDualPane.swift (local only) | Let one pane of FilesDualPane pick a RemoteConnection (RemoteFiles.swift) and reuse its listing and transfer queue. |
| 7.30 §3 | Copy pass: captions over 60 characters (27 sentences) and 49 tooltip rows | PARTIAL | DEFECT (copy) | S per page | Tooltips done (DesignSpecV2Tests enforces 75); AOMFootnote lines still long: grep AOMFootnote in Views | Shorten each AOMFootnote to one line with the rest behind the info button; extend DesignSpecV2Tests once the count reaches zero. |
| 7.13 GEM-15 | Shelf rows do not stat every row (network volumes) | OPEN | DEFECT (minor) | S | AllOfMacOS/Services/Files/FilesShelf.swift:23 exists is computed; FilesShelfPanel rows show no exists check | Add exists check when a row renders, cached per refresh. Low value unless on network volumes. |
| 7.14 F09 | Settings end time 23:59 vs reader 24:00 | OPEN | DEFECT (minor) | S | Ledger "not changed"; AllOfMacOS/Views/ShortcutsSettingsView.swift:355-372 (end picker) | Allow 24:00 in the picker or clamp the reader to 23:59. |
| 7.28 §2a | Presentify zoom lens (2x around the pointer) | OPEN | FEATURE | M-L | No zoom in AllOfMacOS/Services/Present/PresenterOverlay.swift; SCStream already used in AllOfMacOS/Services/ScreenCaptureService.swift and ScreenRecordingService.swift | Add a magnifier layer fed by one SCStream per display (crop around the pointer). Needs Screen Recording permission on the real Mac. |
| 7.24 §3 | Bartender sub-bars, image-change triggers, profile rollback | OPEN | FEATURE | L | grep sub-bar / subBar: 0 hits in AllOfMacOS | Large feature; plan separately. |
| 7.30 §3 | Gauge or sparkline redesign for Audio, System Tools, Activity | OPEN | FEATURE | M | Ledger only | Per-page snapshot review first. Low value. |
| 7.30 §3 | Density tiers 26/34/48 per page; "no two tiers on one screen" | OPEN (decided against) | FEATURE | M | Ledger: "considered, not changed" (§5) | Only if the user wants it; no user-facing density setting exists. |
| 7.30 §3 | Combined status pill; Focus / Mic / recording keep their own items | OPEN (design) | FEATURE | L | Ledger only | Decide before building. |
| 7.17 D07, D03, D06, D19 | Card nesting, selection kept on resize, toolbar overflow | PARTIAL | DEFECT (visual) | M | Needs screenshots: ledger says NOT_RUN for resize and overflow | Per-callsite audit with light, dark and Reduce Transparency snapshots (ui-snapshots CI). |
| 7.18 W4a/W4b | Audio and Capture inspector: width persistence and narrow sheet fallback | PARTIAL | DEFECT | M | Generic width key exists (AllOfMacOS/Views/AOMWorkbenchLayout.swift:62 AOMPaneWidth.inspectorKey); Automation (ModernGesturesWorkspace.swift:50) and Folder Rules (FolderRules/FolderRulesPage.swift:12-13) persist widths; Audio/Capture wiring not confirmed | Confirm Audio and Capture use AOMWorkbenchLayout; add the narrow fallback (sheet) below the inspector minimum. |
| 7.18 R11 | Audio per-row routing beyond the status line | PARTIAL | FEATURE | M | Ledger only | Per-row output picker in the Audio table. |
| 7.23 §3 | Meeting recording does not stop by itself (own mic tap keeps "in use") | OPEN | DEFECT | M | AllOfMacOS/Services/Meetings/MeetingRecorder.swift | Exclude AOM's own tap from the microphone-in-use check, then offer stop after silence. |
| 7.28 §9a | TripMode profiles by Wi-Fi name | OPEN | FEATURE | M, then blocked | Ledger: needs Location access (macOS 14+) | Add after the Location permission flow exists. |
| 7.28 §12 | SSD / NAND sensors | OPEN | FEATURE | M | No NVMe or SMART read in AllOfMacOS/Services/SystemTools/Sensors/HardwareReader.swift (only AppleSmartBattery at :32) | IOKit read of NVMe SMART; check availability on Apple Silicon first. |
| 7.28 §12 | Local Whisper model choice | OPEN | FEATURE | L | Only SFSpeechRecognizer and SpeechAnalyzer in MeetingRecorder.swift; no Whisper model code | Model download and choice UI; separate spec. |
| 7.28 §1a/§2 P1-1g | Move createDirectSession to the control queue | PARTIAL | DEFECT (perf) | M | Ledger: diagnostics JSON done; session creation still on main | Only with a glitch measurement. |

## B. Blocked (signing, entitlement, private API, hardware, OS permission)

| ledger § | item | blocker | evidence |
|---|---|---|---|
| 7.25 §2 5.5, 7.28 §8a | Per-app traffic blocking, Little Snitch blocking | NetworkExtension needs Developer ID; AOM is self-signed | 7.25 and 7.28 ledgers |
| 7.29 R2 | Mountain Duck, FileProvider mount | App group and provisioning profile | 7.29 §2 R2 |
| 7.28 §11 | BetterDisplay virtual display | CGVirtualDisplay is private API | 7.28 ledger |
| 7.25 §2 5.1 | Bootable clones | needs ASR (root, system tool) | 7.25 ledger |
| 7.25 §2 5.2 | SFTP passwords | by design keys only; RemoteFiles.swift:530 states it | RemoteFiles.swift:530 |
| 7.25 §2 5.3 | Per-website time in browsers | Apple Events permission per browser; no code | grep website time: 0 hits |
| 7.29 §2.5 | Selective __TEXT warming | needs an order file measured on device | 7.29 ledger |
| 7.29 §4.2 | AOMAX (99 raw AX reads) | refactor; drops AX error codes some callers use | 7.29 ledger |
| 7.29 §4.5 | Leveler / Limiter sliding window | real-time DSP; needs HomePod A/B | 7.29 ledger |
| 7.29 §5, 7.28 P2-1/P2-2, P0-3d, P0-4c | Modularization, helper process, slab, ARC on EQ | weeks of work, or measurement first | 7.28 and 7.29 ledgers |
| 7.13 CLEAN-07-18 | #if AOM_INTERNAL_TOOLS | ledger decision: no gain, CI depends on it | 7.13 §Not done |

## C. Superseded or not checkable here

- 7.15 P0-2 shared Inspector and M11-M36 structure: mostly replaced by the per-page inspectors of 7.17-7.19 (AOMListDetail, Automation 3-pane, Capture and Audio columns). Left: M07-M08 Home rows, M14-M15 Window Tiling tabs, M25-M36 one-line empty states (not verified).
- 7.16 V12 derived-data measurement: needs a profile, not a code item.
- 7.2 B14-B22, B25-B26, E01-E08, N04-N09 and 7.14 F12, F20-F22: IDs come from Codex audits that are not in the repo; cannot classify.
- 7.24 "Screen-text editor doesn't restore values": ledger says not reproducible. This audit shows it is reproducible in the Automation editor (row A1).
- docs/design-overhaul-plan-20261116.md: written for 5.x to 6.0; its items are superseded by 7.x ledgers. Not itemised.

## D. DONE (checked by symbol or file presence; not run)

1. 7.22/7.23 Scenes screen-text region picker: TriggerListPanel.swift:65-75, Trigger.swift:145, TriggerWatchers722.swift:108-196 (creation path only; see A1).
2. 7.12 Free Times working-hours Settings row: ShortcutsSettingsView.swift:355-372.
3. 7.12/7.23 Free Times and Folder Rules inline defaultAction removal (7.18 W5): no matches in Views/FolderRules.
4. 7.17 D12 Automation 3-pane and step inspector width: ModernGesturesWorkspace.swift:49-59.
5. 7.17 D11 Workspace rail choice: HomeDashboardView.swift:72-73.
6. 7.17 D31 Settings search "Show in": SettingsHub.swift:76, 1026.
7. 7.17 D25 Files info inspector: Views/Files/FilesInfoInspector.swift.
8. 7.23 Clipboard expiry count in panel: AOMMenuBarPanel.swift:63-64.
9. 7.24 ShortcutMenuPress cache (MenuItemCache): Services/ShortcutMenuPress.swift.
10. 7.24 Regex cache (AOMRegexCache): Models/Action.swift, Services/TriggerSystemSignals.swift.
11. 7.24 KeyCue click-to-run sheet: Views/Launcher/QuickCommandPalette+Presentation.swift (PaletteShortcutSheet).
12. 7.28 WindowDimmer (HazeOver): AppDelegate.swift, Settings728Views.swift.
13. 7.28 PresenterOverlay (Presentify draw / spotlight / highlight): AppDelegate.swift, Settings728Views.swift.
14. 7.28 ScratchpadStore (SideNotes): AppDelegate.swift, Settings728Views.swift.
15. 7.28 TOTP and TwoFactorVault (Step Two): Services/Vault/TwoFactorVault.swift, Views/Vault/TwoFactorView.swift.
16. 7.28 ItemLinks "Link Current Item": Services/Links/ItemLinks.swift, Views/Links/LinkedItemsView.swift.
17. 7.28 Dato calendar card: Views/MenuBar/PanelCalendarCard.swift.
18. 7.28 ConnectionMap (Little Snitch-lite): AppDelegate.swift, Views/SystemTools/ConnectionsView.swift.
19. 7.28 HotspotSaver: Views/SystemToolsModel.swift, AppDelegate.swift.
20. 7.28 BluetoothBatteries and MicrophonePin (AirBuddy): AppDelegate.swift, Models/Action.swift.
21. 7.25 Time tracking (Qbserve): Services/TimeTracking/TimeTracker.swift, Views/Insights/TimeReportView.swift.
22. 7.25 Remote and sync (WebDAV, S3, SFTP): Services/Files/Remote/RemoteFiles.swift, Views/Files/RemoteFilesView.swift.
23. 7.25 Macro recorder (record steps): Services/Automation/MacroRecorder.swift, Views/Automation/MacroRecorder+Views.swift.
24. 7.29 R1 Convert media: Services/Convert/MediaConverter.swift (symbol found in Views/Files/MediaConvertView.swift).
25. 7.29 R3 Compare files (FileDiff): Services/Files/FileDiff.swift.
26. 7.30 AOMIconCache: Views/Files/FilesPageSections.swift, FilesFloatingPanels.swift.
27. 7.30 aomEvery timers: Views/TutorialView.swift, PermissionsSettingsView.swift.
28. 7.30 AOMFileToolsLauncher.pick: ViewModels/AppState.swift, Views/Settings728Views.swift.
29. 7.30 tooltip and footnote lint: AllOfMacOSTests/DesignSpecV2Tests.swift.
30. 7.30 ClipboardBlobVault cache eviction: Models/ClipboardEntry.swift, Services/ClipboardStore.swift.

Total DONE rows in section D: 30 (all symbol or file presence; none were run on a Mac).
