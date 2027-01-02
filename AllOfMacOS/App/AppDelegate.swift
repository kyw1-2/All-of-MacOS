import AOMCore
import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import os

private let appDelegateLog = AOMApp.log("app")

/// AOM's own link namespace; never claims cleanshot:// or executes arbitrary URLs.
/// A URL is a request to show native UI or perform an already user-initiated capture.
/// Unsupported parameters fail closed rather than silently changing capture behavior.
enum AOMCaptureDeepLink: Equatable {
    case allInOne, captureArea, captureFullscreen, captureWindow, previousArea
    case scrollingCapture, selfTimer, recordScreen, pauseRecording, resumeRecording, stopRecording, openProject(URL)
    case captureText(keepsLineBreaks: Bool)
    case openHistory, restoreRecentlyClosed, openSettings
    case pin, openAnnotate, openFromClipboard, addQuickAccessOverlay(URL)
    case openClipboard
    /// aom://open-launcher toggles the ⌘K launcher panel (a deck key, Raycast).
    case openLauncher
    /// 7.31 (7.28 §6a, Hookmark): `aom://link?id=<uuid>` — what a linked item is linked to.
    case openLinkedItem(UUID)
    case openFreeUpSpace
    /// 7.28: aom://present-draw, aom://present-spotlight and aom://scratchpad toggle those (a deck key).
    case presentDraw, presentSpotlight, scratchpad
    /// aom://audio-reconnect rebuilds AOM's app audio (HomePod silent while
    /// the app's controls work): the mixer's Reconnect for every app.
    case reconnectAudio
    /// aom://show-keystrokes toggles the keystroke overlay; mode=all,
    /// shortcuts or off sets it (for a deck key or an automation step).
    case keystrokes(KeystrokeLinkMode)

    enum KeystrokeLinkMode: String, Equatable { case toggle, all, shortcuts, off }

    static func parse(_ url: URL) -> Self? {
        guard url.scheme?.lowercased() == "aom",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.fragment == nil, parts.path.isEmpty || parts.path == "/",
              let command = parts.host?.lowercased() else { return nil }
        let items = parts.queryItems ?? []
        // Duplicate query keys, unknown flags and unsupported remote files are
        // never interpreted as commands.
        guard Set(items.map(\.name)).count == items.count else { return nil }
        let params = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        func exact(_ keys: Set<String> = []) -> Bool { Set(params.keys) == keys }
        switch command {
        case "all-in-one" where exact(): return .allInOne
        case "capture-area" where exact(): return .captureArea
        case "capture-fullscreen" where exact(): return .captureFullscreen
        case "capture-window" where exact(): return .captureWindow
        case "capture-previous-area" where exact(): return .previousArea
        case "scrolling-capture" where exact(): return .scrollingCapture
        case "self-timer" where exact(): return .selfTimer
        case "record-screen" where exact(): return .recordScreen
        case "pause-recording" where exact(): return .pauseRecording
        case "resume-recording" where exact(): return .resumeRecording
        case "stop-recording" where exact(): return .stopRecording
        case "open-project" where exact(["filepath"]):
            guard let path = params["filepath"], path.hasPrefix("/"), !path.contains("\0"),
                  URL(fileURLWithPath: path).pathExtension.lowercased() == "aomannotation" else { return nil }
            return .openProject(URL(fileURLWithPath: path))
        case "capture-text" where exact(): return .captureText(keepsLineBreaks: true)
        case "capture-text" where exact(["linebreaks"]):
            guard let value = params["linebreaks"], ["true", "false"].contains(value) else { return nil }
            return .captureText(keepsLineBreaks: value == "true")
        case "open-history" where exact(): return .openHistory
        case "restore-recently-closed" where exact(): return .restoreRecentlyClosed
        case "open-settings" where exact(): return .openSettings
        case "pin" where exact(): return .pin
        case "open-annotate" where exact(): return .openAnnotate
        case "open-from-clipboard" where exact(): return .openFromClipboard
        case "open-clipboard" where exact(): return .openClipboard
        case "audio-reconnect" where exact(): return .reconnectAudio
        case "open-launcher" where exact(): return .openLauncher
        case "link" where exact(["id"]):
            guard let id = params["id"].flatMap(UUID.init(uuidString:)) else { return nil }
            return .openLinkedItem(id)
        case "open-free-up-space" where exact(): return .openFreeUpSpace
        case "present-draw" where exact(): return .presentDraw
        case "present-spotlight" where exact(): return .presentSpotlight
        case "scratchpad" where exact(): return .scratchpad
        case "show-keystrokes" where exact(): return .keystrokes(.toggle)
        case "show-keystrokes" where exact(["mode"]):
            guard let mode = KeystrokeLinkMode(rawValue: params["mode"]?.lowercased() ?? ""), mode != .toggle else { return nil }
            return .keystrokes(mode)
        case "add-quick-access-overlay" where exact(["filepath"]):
            guard let path = params["filepath"], path.hasPrefix("/"), !path.contains("\0"),
                  ["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "mp4"].contains(
                    URL(fileURLWithPath: path).pathExtension.lowercased()) else { return nil }
            return .addQuickAccessOverlay(URL(fileURLWithPath: path))
        default: return nil
        }
    }
}


/// Only external capture *starts* share a budget. Never delay an immediate
/// stop/pause (or unrelated navigation), and don't show a pre-capture HUD in
/// the screenshot. Native hotkeys and menu actions do not pass through here.
struct AOMCaptureLinkGate {
    private var lastStart: TimeInterval?

    mutating func admits(_ command: AOMCaptureDeepLink, now: TimeInterval) -> Bool {
        switch command {
        case .allInOne, .captureArea, .captureFullscreen, .captureWindow, .previousArea,
             .scrollingCapture, .selfTimer, .recordScreen, .captureText, .resumeRecording:
            if let lastStart, now - lastStart < 1 { return false }
            lastStart = now
            return true
        default: return true
        }
    }
}

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    /// The running delegate. Use this, never a cast of `NSApp.delegate`:
    /// under `@NSApplicationDelegateAdaptor` NSApp's delegate is SwiftUI's own
    /// object, so such a cast is nil (Codex audit F05: MCP saves, Focus and
    /// microphone page links, the clipboard stack's library button).
    @MainActor static weak var current: AppDelegate?
    private var captureLinkGate = AOMCaptureLinkGate()
    var statusItem: NSStatusItem?
    /// 9.0-c: the System and Tools pages' own icons, and the page the panel shows.
    private var pageItems: [AOMPanelPage: NSStatusItem] = [:]
    private var shownPanelPage: AOMPanelPage?
    private var contextObserver: NSObjectProtocol?
    @MainActor private weak var trackingStatusMenu: NSMenu?
    /// Keeps the UI-preview menu bar window alive; written only, on purpose.
#if DEBUG || AOM_INTERNAL_PREVIEWS
    private var previewPanelWindow: NSWindow?
    private var previewIslandWindow: NSWindow?
#endif
    var appState: AppState? {
        didSet {
            // AppState is main-actor isolated and the delegate is wired from
            // the main-actor SwiftUI .task. Observe the model, not arbitrary
            // defaults writes from unrelated modules.
            MainActor.assumeIsolated {
                enabledObserver = appState?.$globalEnabled
                    .removeDuplicates()
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in
                        // receive(on:) already defers until @Published storage is updated.
                        self?.updateStatusIcon()
                    }
            }
        }
    }
    private weak var mainWindow: NSWindow?
    private var menuBarObserver: NSKeyValueObservation?
    private var suppressionObserver: AnyCancellable?
    /// 7.31 (7.23 §3): clipboard items about to expire, counted on AOM's icon.
    private var expiryObserver: AnyCancellable?
    private var expiryTimer: Timer?
    /// 7.42.2: what moves the running state beside AOM's icon.
    private var liveStatusObservers: [AnyCancellable] = []
    @MainActor private lazy var statusClock = MenuBarStatusClock { [weak self] stats in
        guard let self, statusItem != nil else { return }
        if stats {
            StatsReadout.shared.refresh()
            updateStatusReading()
        } else {
            updateStatusTitle()
        }
    }
    private var statusExpiryTip: String?
    /// 9.10: the reading in the menu bar, and the readings it has stood for since.
    private var statusReading: (shown: StatsReadout.Value?, held: Int) = (nil, 0)
    /// What stands beside the reading, until a minute of it moves or a change
    /// is told.
    private var statusBesideReading: (live: AOMMenuBarStatus.Live?, tokens: [(MenuBarToken, String)], until: Date?)?
    private var enabledObserver: AnyCancellable?
    private var featureSettingsObserver: AnyCancellable?

    /// 9.2: macOS opened AOM at login, not the person: it stays in the menu
    /// bar, and its window waits until it is asked for. The event that opens an
    /// app says so, and is there only while the app finishes launching.
    private var startedAtLogin = false

    private static func opensAtLogin() -> Bool {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview { return ProcessInfo.processInfo.arguments.contains("--aom-preview-login-start") }
#endif
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// The window SwiftUI made before it is known who opened AOM: not seen until then.
    private static weak var windowAtLaunch: NSWindow?

    /// The main window exists, and isn't on the screen yet.
    @MainActor
    static func mainWindowIsMade(_ window: NSWindow) {
        if let current {
            current.putAwayMainWindowAtLogin(window)
        } else if !AOMSupportDirectory.isRunningTests {
            window.alphaValue = 0
            windowAtLaunch = window
        }
    }

    /// The window that opens with the app is put away before it is drawn;
    /// veiled, it stays away if SwiftUI shows it once more.
    @MainActor
    private func putAwayMainWindowAtLogin(_ made: NSWindow? = nil) {
        guard startedAtLogin, mainWindow == nil,
              let window = made ?? NSApp.windows.first(where: { !($0 is NSPanel) && $0.styleMask.contains(.titled) }) else { return }
        mainWindow = window
        AOMOverlayActivation.registerMainWindow(window)
        window.alphaValue = 0
        window.orderOut(nil)
        AOMOverlayActivation.veilClosedMainWindow(window)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        startedAtLogin = Self.opensAtLogin()
        if !PresetManager.isRunningTests, !PresetManager.isUIPreview { AOMWorkspaceDestination.startOnToday() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        MainActor.assumeIsolated { AOMOverlayPreviewReplay.shared.watchLoginStartIfRequested() }
#endif
        MainActor.assumeIsolated {
            if startedAtLogin { putAwayMainWindowAtLogin() } else { Self.windowAtLaunch?.alphaValue = 1 }
        }
        AOMKeyWindowState.start() // 7.27
        AppDelegate.current = self
        // A capture that hid the desktop icons and never finished (crash, force quit) left them hidden.
        MainActor.assumeIsolated { CaptureCoordinator.restoreInterruptedDesktopIcons() }
        if appState == nil, let state = AppState.current { appState = state }
        // 7.24: Settings › Appearance styles every AOM window and panel.
        MainActor.assumeIsolated { AOMAppAppearance.start() }
        // 7.25: opt-in time tracking (Statistics › Time).
        MainActor.assumeIsolated { TimeTracker.shared.refresh() }
        // 9.4: who changed which setting, for Settings › Changed.
        MainActor.assumeIsolated {
            SettingsChangeLog.shared.start { [weak self] id in
                self?.appState?.currentPreset.triggers.first { $0.id == id }.map { $0.name.isEmpty ? $0.input.displayName : $0.name }
            }
        }
        // 9.4: when the Mac slept, for Recap's hours.
        if !PresetManager.isRunningTests { MainActor.assumeIsolated { AOMRestLogger.shared.start() } }
        // 7.25: scheduled backup sets and Hotspot Saver (both idle unless set up).
        MainActor.assumeIsolated { BackupModel.shared.startScheduler(); HotspotSaver.shared.refresh() }
        AOMScrollChromePolicy.shared.start()
        // 3.4.32 audit: an ordered-out SwiftUI scene keeps ticking; the
        // animation gate needs a real visibility signal from the window server.
        AOMUIVisibility.shared.start()
        if !PresetManager.isRunningTests && !PresetManager.isUIPreview {
            // 8.10 (analysis report P1-4): SIGTERM quits through applicationWillTerminate.
            MainActor.assumeIsolated { AOMTerminationSignals.install() }
            MainActor.assumeIsolated {
                ScratchpadStore.reportSaveFailures { error in
                    GestureHUD.shared.show(title: "Notes Not Saved", detail: error.localizedDescription, kind: .failure)
                }
            }
            // 6.5: ⌘K from any app (⌥Space unless changed in Settings › Shortcuts).
            MainActor.assumeIsolated {
                GlobalHotKeyManager.shared.start { AOMLauncherController.shared.toggleFromGlobalShortcut() }
                // 7.23: Quick Entry from any app (⌃⌥N unless changed in Settings › Shortcuts).
                GlobalHotKeyManager.shared.startQuickEntry { QuickEntryController.shared.toggle() }
                DictationController.shared.refreshShortcut()
                SensorHistory.shared.refresh()
                ClipboardImageOptimizer.shared.refresh()
                // 7.28: each starts only when its setting is on.
                WindowDimmer.shared.start()
                ScratchpadController.shared.refreshEdgeTrigger()
                BluetoothBatteries.shared.start()
                MicrophonePin.shared.refresh()
                ConnectionMap.shared.refreshWatching()
                MenuBarScripts.shared.refresh()
                // 8.17 (U06): the Trash watcher, only when turned on.
                UninstallSentinelWatcher.shared.refresh()
                // 9.4: the helpers of December 24, those that are on.
                AOMExtras.shared.begin()
                // 9.0-b: the island replaces the Live Strip and, unless
                // "Separate HUD windows" is on, the transient HUD window.
                AOMContextStore.shared.start()
                AOMIslandController.shared.start()
                AOMJobNews.start()
                AOMTimers.shared.restore()
                // 9.8: set before the start, which hands over a pressed notification.
                FileReturnStore.shared.onOpen = { FileReminders.show($0) }
                FileReturnStore.shared.start()
                HUDPresenter.shared.islandRoute = { content, key, duration in
                    AOMIslandController.shared.show(AOMIslandTransient(
                        key: key ?? content.kind.rawValue, symbol: content.symbol, title: content.title,
                        value: content.value, detail: content.detail, duration: duration))
                }
                HUDPresenter.shared.islandDismiss = { AOMIslandController.shared.dismissTransient() }
                MenuBarDDays.prune()
                // 7.2: every launcher row's own hotkey (⌘K › Set Hotkey…).
                PaletteHotkeyStore.shared.start { AOMLauncherController.shared.run($0) }
            }
            // A slider posts this for every step; the modules apply once it rests (survey 11-2).
            featureSettingsObserver = NotificationCenter.default.publisher(for: .aomSettingChanged)
                .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
                .sink { _ in
                    MainActor.assumeIsolated {
                        DictationController.shared.refreshShortcut()
                        SensorHistory.shared.refresh()
                        ClipboardImageOptimizer.shared.refresh()
                        InputRemapService.shared.apply()
                        EverydayUtilities.apply()
                        AppInputSourcesModule.start()
                    }
                }
            DisplayMediaKeys.shared.start()
            // 8.11 (U-02): only when a warmth or the night window was chosen.
            MainActor.assumeIsolated { DisplayWarmthController.shared.start() }
            startMissionControlOverlay()
            AppAudioMixerService.shared.start()
            AudioOutputRestore.guardStartupOutputFlip()
            AudioOutputRestore.startMediaPlaybackGuard()
            AudioOutputRestore.restoreIfNeeded(reason: "a previous session")
            AudioOutputRestore.repairAirPlayDefaultAtLaunch()
        }
        let showIcon = UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool ?? true
        if showIcon {
            setupMenuBarIcon()
        }
        observeMenuBarSetting()
        MainActor.assumeIsolated {
            // 9.2.1: the menu bar's own background, after AOM's icon, which tells its look.
            MenuBarBackdrop.shared.appearance = { [weak self] in self?.statusItem?.button?.effectiveAppearance }
            MenuBarBackdrop.shared.apply()
            HUDPresenter.statusItemAnchor = { [weak self] in
                self?.hudStatusItemAnchor ?? (bounds: nil, menuOpen: false)
            }
        }
        // Reflect Pause AOM in the menu-bar icon whenever the pause state changes.
        suppressionObserver = TriggerSuppression.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updateStatusIcon() }
        observeLiveStatus()
        // Copies, pastes and removals change the count; a timer runs only
        // while some item carries an expiry (the hour window moves on its own).
        expiryObserver = ClipboardStore.shared.$entries
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] entries in
                MainActor.assumeIsolated {
                    self?.updateStatusIcon()
                    self?.scheduleExpiryRefresh(hasExpiring: entries.contains { $0.expiresAt != nil || $0.pastesOnce })
                }
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-clipboard-preview") {
            Task { @MainActor in
                let store = ClipboardStore.shared
                await store.ready()
                let board = store.createBoard(name: "Important", color: "green")
                for text in ["A calm place for everything you copy.", "https://developer.apple.com/swift/", "#4A90D9", "Meeting notes\nDesign review at 10:30\nRefine the clipboard cards\nKeep existing shortcuts", "Hello, clipboard.\n안녕하세요, 클립보드."] {
                    if let entry = store.createTextItem(text) { store.pin(entryID: entry.id, boardID: board.id) }
                }
                // Keep some items unpinned in the isolated preview so the
                // Important tab is distinguishable from Clipboard History.
                _ = store.createTextItem("Recent clipboard entry — not pinned")
                _ = store.createTextItem("Draft text available only in Clipboard History")
                // Image, file and link samples from real app identities, so
                // header colours, file icons and size pills can be reviewed.
                let samples: [(String, String, (NSPasteboard) -> Void)] = [
                    ("Safari", "com.apple.Safari", { $0.setString("https://www.apple.com/macos/", forType: .string) }),
                    ("Finder", "com.apple.finder", { $0.writeObjects([URL(fileURLWithPath: "/Applications/Safari.app") as NSURL]) }),
                    ("Finder", "com.apple.finder", { $0.writeObjects([URL(fileURLWithPath: "/System/Library/Desktop Pictures") as NSURL,
                                                                      URL(fileURLWithPath: "/etc/hosts") as NSURL]) }),
                    ("Preview", "com.apple.Preview", { board in
                        let image = NSImage(size: NSSize(width: 640, height: 400), flipped: false) { rect in
                            NSGradient(colors: [.systemTeal, .systemIndigo])?.draw(in: rect, angle: 35)
                            return true
                        }
                        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                            board.setData(png, forType: .png)
                        }
                    }),
                    ("Terminal", "com.apple.Terminal", { $0.setString("swift build -c release -j 2\ngit status --short", forType: .string) }),
                ]
                for (name, bundleID, write) in samples {
                    store.seedIsolatedPasteboard(sourceName: name, sourceBundleID: bundleID, write)
                    try? await Task.sleep(for: .milliseconds(80))
                }
                await store.finishPendingCaptures()
                let args = ProcessInfo.processInfo.arguments
                if args.contains("--aom-clipboard-preview-select") {
                    let state = ClipboardPanelController.shared.state
                    let ids = state.results(in: store).map(\.id)
                    if ids.count > 2 { state.select(ids[1], in: state.results(in: store)); state.select(ids[2], in: state.results(in: store), toggle: true) }
                    state.commandHeld = true
                    state.status = "Copied to clipboard."
                }
                if args.contains("--aom-mcp-preview") {
                    // Isolated MCP round-trip check: prints a one-off token.
                    let token = (try? ClipboardMCPSettings.shared.connect(name: "Preview", client: "Custom Tool")) ?? ""
                    print("AOM_MCP_PREVIEW_TOKEN=\(token)"); fflush(stdout)
                }
                if args.contains("--aom-clipboard-preview-filters") {
                    let state = ClipboardPanelController.shared.state
                    state.searchExpanded = true
                    state.query = "apple"
                    try? await Task.sleep(for: .milliseconds(600))
                    state.filtersExpanded = true
                }
                // `--aom-clipboard-preview-data` seeds the store without opening the shelf.
                if !args.contains("--aom-clipboard-preview-data") { ClipboardPanelController.shared.show() }
            }
        }

#endif
        if !PresetManager.isUIPreview {
            ClipboardMCPServer.shared.refresh()
            requestAccessibilityPermissions()
            Task { @MainActor in WindowPinRestoration.recover() }
            GestureHUD.shared.start()
            AppActivationHistory.shared.start()
            TitleBarWindowSnap.shared.refreshEnabled()
            // A window a Dock gesture brings forward (tap and hold, the
            // swipes, pinch out twice) is chained to the title-bar snap, so the
            // next title-bar gesture applies to it wherever the pointer is. True
            // means the snap took the window; the Dock then lets go of the touch.
            TrackpadUtilityGestures.shared.chainWindow = { window in
                guard let element = window.element else { return false }
                return TitleBarWindowSnap.shared.beginChain(window: element, pid: window.pid, reason: "Dock gesture")
            }
            // 3.4 modules (Folder Rules, Text Actions, Files, Focus, Screen
            // Ruler, microphone mute): each starts only what its saved
            // settings turn on.
            if !PresetManager.isRunningTests { AOMProductivityModules.start() }
            KeepAwakeRules.shared.start()
            if !PresetManager.isRunningTests {
                InputRemapService.shared.apply()
                MainActor.assumeIsolated { EverydayUtilities.apply() }
                // 7.1: a Top Up that was running when AOM quit still ends at 100 %.
                HardwareCareModel.shared.updateBackgroundWatch()
                // After the menu bar and audio settle, so an update never opens on a busy launch.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { MainActor.assumeIsolated { WhatsNew.presentIfUpdated() } }
            }
            NSApp.servicesProvider = self
            Task { @MainActor in ScreenRecordingService.shared.offerInterruptedRecordingRecovery() }
            // A clipboard manager launched later can take the shelf shortcut.
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                                              object: nil, queue: .main) { note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier?.hasPrefix("com.wiheads.paste") == true else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { ShortcutConflicts.resolveIfNeeded() } }
            }
            // 9.0 (survey 06-4): the text model and the window list are read
            // when a capture starts, while the person still selects. Read
            // here, both stayed in memory all day for a capture that may
            // never come.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                AOMSystemSound.prewarm()
                ShortcutConflicts.resolveIfNeeded()
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-whats-new") {
            // Isolated previews can show What's New for review; the panel's
            // own preview path never reads or records the last-seen version.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { WhatsNew.presentIfUpdated() } }
        }
        // Isolated previews only: `--aom-preview-insights-sample` fills the
        // preview's own statistics with a few inputs and runs from now, so
        // Insights' chart and Most used list can be reviewed in screenshots.
        // Real launches never take this path.
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-insights-sample") {
            MainActor.assumeIsolated {
                let stats = GestureStatistics.shared
                stats.reset()
                let sample: [(String, Int, Int)] = [("3 Finger Swipe Up", 14, 12), ("⌃⌥←", 9, 9),
                                                    ("Button 4", 6, 5), ("3 Finger Tap", 4, 0)]
                for (gesture, detected, fired) in sample {
                    for _ in 0..<detected { stats.recordDetection(gesture) }
                    for _ in 0..<fired { stats.recordFire(gesture) }
                }
            }
        }
#endif
        // Monitor start-up is owned by AppState (see AppState.init) — it runs
        // whether or not a window is ever shown, which is what an LSUIElement
        // menu-bar app needs.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            // 6.5: a window that can be main — the status item's own window is
            // visible too, and was taken for the main window after a launch
            // with the main window hidden, so Open All of MacOS did nothing.
            MainActor.assumeIsolated { putAwayMainWindowAtLogin() } // one that came late
            if let window = mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }) {
                // The minimum size comes from the SwiftUI scene alone
                // (AOMSize.windowMinWidth/Height); a second AppKit minimum
                // here used to make the window's limit depend on launch timing.
                mainWindow = window
                AOMOverlayActivation.registerMainWindow(window)
                window.delegate = self
            }
            // 9.2: from here on AOM comes forward without its main window.
            MainActor.assumeIsolated { AOMStandIn.shared.install() }
            // The provider is already live. Refresh the Services list and do
            // housekeeping after the icon and first window (also for hidden launches).
            if !PresetManager.isUIPreview {
                NSUpdateDynamicServices()
                if !PresetManager.isRunningTests {
                    MainActor.assumeIsolated { AOMRestLogger.shared.finishStart() }
                    Task.detached(priority: .utility) {
                        DictationHistory.prune()
                        RemoteSyncBaselines.shared.takeOver(from: .standard)
                    }
                }
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
            // Isolated previews can be reviewed as the active app, so window
            // chrome, selection and glass render in their key-window state.
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-activate") {
                NSApp.setActivationPolicy(.regular)
                showMainWindow()
            }
            // 7.10: `--aom-menubar-selftest <folder>` (real launches only).
            if !PresetManager.isUIPreview { MainActor.assumeIsolated { MenuBarSelfTest.runIfRequested() } }
            // 7.9: `--aom-preview-menubar-sample` fills the Menu Bar page with
            // 18 items (long Korean names) and a full weather reading, so it is
            // checked with real-looking data; `--aom-preview-menubar-bar` opens the Bar.
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-menubar-sample") {
                MainActor.assumeIsolated {
                    MenuBarLayoutModel.shared.loadSample()
                    MenuBarWeather.shared.loadSample()
                    if ProcessInfo.processInfo.arguments.contains("--aom-preview-menubar-bar") {
                        MenuBarStripController.shared.show()
                    }
                }
            }
            // Isolated previews can show the menu bar panel in a window for
            // screenshots (`--aom-preview-menubar-panel`).
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-menubar-panel") {
                MainActor.assumeIsolated {
                    let model = AOMMenuBarPanelModel(appState: self.appState)
                    let actions = AOMMenuBarPanelActions(openWindow: {}, openSettings: {}, showAllCommands: {},
                                                         quit: {}, close: {})
                    // 9.0-c: the three pages side by side, then Tools in Edit Controls.
                    let host = NSHostingController(rootView: HStack(alignment: .top, spacing: AOMSpace.x4) {
                        ForEach(AOMPanelPage.allCases) { page in
                            AOMMenuBarPanel(model: model, actions: actions, startPage: page)
                        }
                        AOMMenuBarPanel(model: model, actions: actions, startPage: .tools)
                            .environment(\.aomTilesEditing, true)
                    }
                    // Each as high as what is in it: a panel takes the height its window has (9.18).
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(AOMSpace.x4))
                    let window = NSWindow(contentViewController: host)
                    window.title = "AOM Menu Bar Panel"
                    window.styleMask = [.titled]
                    window.setFrameOrigin(NSPoint(x: 60, y: 200))
                    window.makeKeyAndOrderFront(nil)
                    self.previewPanelWindow = window
                }
            }
            // 9.3 (U1): every state of a task on one sheet (`--aom-preview-jobs`).
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-jobs") {
                MainActor.assumeIsolated {
                    let window = NSWindow(contentViewController: NSHostingController(rootView: AOMJobGallery()))
                    window.title = "AOM Tasks"
                    window.styleMask = [.titled]
                    window.setFrameOrigin(NSPoint(x: 80, y: 120))
                    window.makeKeyAndOrderFront(nil)
                    self.previewIslandWindow = window
                }
            }
            // 9.3 (U3 to U8): the shared parts (`--aom-preview-parts`).
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-parts") {
                MainActor.assumeIsolated {
                    let window = NSWindow(contentViewController: NSHostingController(rootView: AOMPartsGallery()))
                    window.title = "AOM Parts"
                    window.styleMask = [.titled]
                    window.setFrameOrigin(NSPoint(x: 40, y: 80))
                    window.makeKeyAndOrderFront(nil)
                    self.previewIslandWindow = window
                }
            }
            // 9.4: Copy Table, Local Servers, Repositories and Save What's Open.
            MainActor.assumeIsolated { UIPreviewSamples.openIfRequested() }
            // 9.3 (U2): the Quick Access card, two pins and the large preview.
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-capture-surfaces") {
                MainActor.assumeIsolated { CapturePreviewSamples.openSurfaces() }
            }
            // 9.2.1: the strip of recent captures, two of them chosen (`--aom-preview-capture-shelf`).
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-capture-shelf") {
                MainActor.assumeIsolated {
                    CapturePreviewSamples.seedIfRequested(into: .shared)
                    let shelf = CaptureShelfController.shared
                    shelf.show()
                    shelf.state.move(1, in: shelf.shown)
                    shelf.state.move(1, extending: true, in: shelf.shown)
                }
            }
            // 9.0-b: every state of the island on one sheet (`--aom-preview-island`).
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-island") {
                MainActor.assumeIsolated {
                    let window = NSWindow(contentViewController: NSHostingController(rootView: AOMIslandGallery()))
                    window.title = "AOM Island"
                    window.styleMask = [.titled]
                    window.setFrameOrigin(NSPoint(x: 80, y: 120))
                    window.makeKeyAndOrderFront(nil)
                    self.previewIslandWindow = window
                }
            }
            if AOMMenuEditorView.showsPanelDraftFixture {
                MainActor.assumeIsolated { AOMMenuEditorNavigation.open(target: .panel) }
            }
            if PresetManager.isUIPreview {
                AOMLauncherPreviewReplay.shared.startIfRequested()
                AOMLauncherPreviewReplay.shared.startInactiveIfRequested()
                AOMLauncherPreviewReplay.shared.startHiddenToggleIfRequested()
                AOMOverlayPreviewReplay.shared.startIfRequested()
            }
            let visits = appState.map(AOMPreviewVisit.runIfRequested) ?? 0
            AOMPreviewSnapshot.scheduleIfRequested(after: visits)
#endif
        }
    }

    // Action names follow the public screenshot-workflow terminology; the
    // namespace remains AOM-only to avoid hijacking another app's URLs.
    // Web links arrive only after the user makes AOM the default
    // browser (Settings › General › Link rules); the router passes each on
    // to a browser and never back to AOM.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard !PresetManager.isUIPreview else { return }
        // 7.63: the app that asked to open them (the Apple event's sender),
        // for link rules limited to one app.
        let source = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr))
            .flatMap { NSRunningApplication(processIdentifier: $0.int32Value)?.bundleIdentifier }
        Self.saySomeStayClosed(of: urls.filter(\.isFileURL).count)
        for link in urls.prefix(Self.openLimit) {
            if let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                Task { @MainActor in PaletteLinkRouter.shared.route(link, from: source) }
                continue
            }
            if let request = AOMSharedImages.parse(link) {
                Task { @MainActor in
                    for file in request.files {
                        if request.mode == .annotate { self.openLocalDocument(file) }
                        else if let entry = await AnnotationEditorController.reading(imageAt: file) {
                            PinnedScreenshotController.shared.pin(entry: entry, url: file)
                        }
                    }
                }
                continue
            }
            if link.isFileURL {
                if link.pathExtension.lowercased() == "dmg" {
                    Task { @MainActor in DMGQuickInstaller.open(link) }
                } else {
                    Task { @MainActor in self.openLocalDocument(link) }
                }
                continue
            }
            // 9.4 (B1): chosen in the Finder menu; only AOM's own extension can seal one.
            if FinderMenuRequest.isOne(link) {
                Task { @MainActor in FinderMenuHost.receive(link) }
                continue
            }
            // 8.18 (U01): a coding agent's hook. It opens no window, so it
            // isn't limited like the links that do.
            if let signal = AgentSignal.parse(link) {
                Task { @MainActor in AgentAlerts.shared.receive(signal) }
                continue
            }
            if let command = AOMAutomationLink.parse(link) {
                Task { @MainActor in
                    // 7.27: links that open AOM's own windows are limited to one
                    // a second, so a page cannot flood the screen with them.
                    if case .trigger = command {} else { guard AOMLinkConsent.allowsWindowLink() else { return } }
                    switch command {
                    case .trigger(let name): AOMLinkConsent.run(name)
                    case .showMenu(let name):
                        if !FloatingMenuController.shared.show(name) {
                            let shared = FloatingMenuStore.shared.isAmbiguous(name)
                            GestureHUD.shared.show(title: shared ? "Two Menus Share This Name" : "Menu Not Found",
                                                   detail: shared ? "Rename one of the menus named “\(name)”." : name)
                        }
                    case .editMenus: FloatingMenuController.shared.edit()
                    case .hideMenus: FloatingMenuController.shared.hideAll()
                    }
                }
                continue
            }
            guard let command = AOMCaptureDeepLink.parse(link) else { continue }
            Task { @MainActor [weak self] in
                self?.handleCaptureDeepLink(command)
            }
        }
    }

    /// A page or a selection can't flood the screen with windows.
    private static let openLimit = 8

    /// 9.3.1: the files past the limit were left out without a word.
    private static func saySomeStayClosed(of files: Int) {
        guard files > openLimit else { return }
        GestureHUD.shared.show(title: "Opening \(openLimit) of \(files) Files", detail: "AOM opens up to \(openLimit) at a time.")
    }

    @MainActor
    private func handleCaptureDeepLink(_ command: AOMCaptureDeepLink) {
        guard captureLinkGate.admits(command, now: ProcessInfo.processInfo.systemUptime) else { return }
        switch command {
        case .allInOne: CaptureCoordinator.shared.captureAllInOne()
        case .captureArea: CaptureCoordinator.shared.captureArea()
        case .captureFullscreen: CaptureCoordinator.shared.captureFullscreen()
        case .captureWindow: CaptureCoordinator.shared.captureWindowFromPicker()
        case .previousArea: CaptureCoordinator.shared.capturePreviousArea()
        case .scrollingCapture: CaptureCoordinator.shared.captureScrolling()
        case .selfTimer: CaptureCoordinator.shared.captureWithSelfTimer()
        case .recordScreen: ScreenRecordingService.shared.promptAndStartRecording()
        case .pauseRecording: ScreenRecordingService.shared.pauseRecording()
        case .resumeRecording: ScreenRecordingService.shared.resumeRecording()
        // It says itself why a take can't be finished and how to get it back;
        // a notice of the link's own took that one's place.
        case .stopRecording: Task { @MainActor in _ = try? await ScreenRecordingService.shared.stopRecording() }
        case .openProject(let url): AnnotationEditorController.shared.openProject(at: url)
        case .captureText(let keepsLineBreaks):
            CaptureCoordinator.shared.captureText(keepsLineBreaks: keepsLineBreaks)
        case .openHistory: CaptureShelfController.shared.toggle()
        case .openClipboard: ClipboardPanelController.shared.toggle()
        case .reconnectAudio: AudioRecovery.reconnect()
        case .openLauncher: AOMLauncherController.shared.toggle()
        case .openLinkedItem(let id): ItemLinks.shared.showRelated(to: id)
        case .presentDraw: PresenterOverlay.shared.toggleDrawing()
        case .presentSpotlight: PresenterOverlay.shared.togglePointer(.spotlight)
        case .scratchpad: ScratchpadController.shared.toggle()
        case .openFreeUpSpace:
            showMainWindow(on: .tools)
            SystemToolsRequests.shared.requestFreeUpSpace()
        case .keystrokes(let mode):
            let overlay = KeystrokeOverlay.shared
            let shortcutsOnly: Bool? = switch mode {
            case .toggle: overlay.isActive ? nil : overlay.shortcutsOnly
            case .all: false
            case .shortcuts: true
            case .off: nil
            }
            PresenterOverlay.shared.showKeys(shortcutsOnly)
        case .restoreRecentlyClosed: CaptureCoordinator.shared.restoreRecentlyClosedOverlay()
        case .openSettings: openSettings()
        case .pin: CaptureActions.pinLastCapture()
        case .openAnnotate: AnnotationEditorController.shared.openMostRecent()
        // 9.3.1: the editor's own way, which also takes a copied file and
        // opens a Retina picture at its size on screen.
        case .openFromClipboard: AnnotationEditorController.shared.openFromClipboard()
        case .addQuickAccessOverlay(let url):
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  (values.fileSize ?? Int.max) <= 200_000_000 else {
                GestureHUD.shared.show(title: "Import Rejected", detail: "Select a regular media file up to 200 MB.")
                return
            }
            CaptureCoordinator.shared.importQuickAccessFiles([url])
        }
    }

    @MainActor
    func openLocalDocument(_ url: URL) {
        if url.pathExtension.lowercased() == "aomannotation" {
            AnnotationEditorController.shared.openProject(at: url)
            return
        }
        // 9.3.1: read and unpacked off the main thread, like Open… in the
        // editor. "Annotate" is offered for any file in Finder, and on one that
        // isn't a picture nothing happened at all.
        Task {
            guard let entry = await AnnotationEditorController.reading(imageAt: url) else {
                GestureHUD.shared.show(title: "Couldn't Open", detail: "“\(url.lastPathComponent)” isn't a picture, or is too large to annotate.",
                                       kind: .failure)
                return
            }
            AnnotationEditorController.shared.open(capture: entry, url: url)
        }
    }

    @objc func compressFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        var files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if files.isEmpty, let paths = pasteboard.propertyList(forType: .init("NSFilenamesPboardType")) as? [String] {
            files = paths.map { URL(fileURLWithPath: $0) }
        }
        guard !files.isEmpty else { error.pointee = "Select one or more files to compress."; return }
        let selected = files
        Task { @MainActor in _ = await ShareUpload.compressFiles(selected) }
    }

    @objc func annotateFiles(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        var urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if urls.isEmpty, let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] {
            urls = paths.map { URL(fileURLWithPath: $0) }
        }
        guard !urls.isEmpty else { error.pointee = "Select one or more pictures to annotate."; return }
        Self.saySomeStayClosed(of: urls.count)
        for url in urls.prefix(Self.openLimit) where url.isFileURL {
            Task { @MainActor in self.openLocalDocument(url) }
        }
    }

    @objc private func editFloatingMenus() {
        MainActor.assumeIsolated { FloatingMenuController.shared.edit() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    private var restoringWorkspaces = false

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard !restoringWorkspaces else { return .terminateLater }
            let reply = AOMQuitQuestion.reply()
            guard reply == .terminateNow else { return reply }
            restoringWorkspaces = Workspaces.shared.deferQuit {
                sender.reply(toApplicationShouldTerminate: true)
            }
            return restoringWorkspaces ? .terminateLater : .terminateNow
        }
    }

    /// A software dim lives in the display's gamma table, which outlives the
    /// process. Without this, quitting while dimmed would leave the screen dark
    /// until the user changed the resolution or logged out.
    func applicationWillTerminate(_ notification: Notification) {
        // First, while sound, displays and the helper still answer: what the helpers changed goes back.
        MainActor.assumeIsolated { AOMExtras.shared.end() }
        MainActor.assumeIsolated { TimeTracker.shared.save(); AOMRestLogger.shared.stop() }
        MainActor.assumeIsolated { GlobalHotKeyManager.shared.stop(); DictationController.shared.stop(); SensorHistory.shared.stop(); ClipboardImageOptimizer.shared.stop() }
        MainActor.assumeIsolated { WindowDimmer.shared.stop(); MenuBarBackdrop.shared.stop(); ScratchpadStore.saveIfOpened(); ClipboardStore.shared.flushForQuit(); BluetoothBatteries.shared.stop() }
        MainActor.assumeIsolated { CaptureCoordinator.restoreInterruptedDesktopIcons() }
        MainActor.assumeIsolated { CaptureHistory.drainPendingWritesForQuit() }
        HardwareCareModel.shared.stop()
        MainActor.assumeIsolated { EverydayUtilities.stopForQuit(); SoundRecorder.shared.stopForQuit() }
        ActionExecutor.cancelAllSequences()
        // Key remaps live only while AOM runs; give back exactly AOM's pairs.
        if !PresetManager.isRunningTests && !PresetManager.isUIPreview { InputRemapService.shared.removeOwnedMappingsNow() }
        MainActor.assumeIsolated {
            // 8.10 (analysis report P0-1): taps, aggregates and AirPlay
            // output units are gone before the process exits, within 0.5 s.
            if #available(macOS 14.2, *) { AppAudioEngine.shared.stopAllForTermination() }
            _ = AudioOutputRestore.restoreIfNeeded(reason: "quit")
            AudioOutputRestore.rememberLocalDefault()
            WindowPinningService.shared.unpinAll()
            ClipboardMCPServer.shared.stopForTermination()
            MenuBarScripts.shared.stopForTermination()
            // macOS 27's menu bar restriction is AOM's to give back: no icon
            // stays hidden after AOM quits.
            MenuBarNativeHiding.shared.release()
            PaletteKnowledgeStore.flushForQuit()
            GestureStatistics.shared.flushPendingWrites()
            AutomationRuns.shared.flush(waits: true)
            appState?.flushPendingWrites()
        }
        DisplayMediaKeys.shared.stop()
        // 8.11: dims and Display Warmth alike; no screen stays dark or tinted.
        DisplayControlService.restoreAllGamma()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A capture or overlay in progress must not drag the main window up.
        // 7.53: AOM decides alone. `true` let AppKit/SwiftUI run their own
        // reopen as well, which brought the main window up even when the
        // guard had just declined (a capture or overlay on screen).
        guard AOMOverlayActivation.shouldHandleReopen() else { return false }
        let hadWindow = AOMOverlayActivation.mainWindow != nil
        showMainWindow()
        // Only with no window at all does SwiftUI make one.
        return !hadWindow
    }

    @objc private func toggleSnapping() {
        MainActor.assumeIsolated { if let appState { appState.setSnappingEnabled(!appState.currentPreset.snappingEnabled) } }
    }

    @objc private func showCheatSheet() { GestureHUD.shared.toggleCheatSheet() }
    @objc private func toggleHUD() {
        if HUDPreferences.toggleQuickMode() == .off { GestureHUD.shared.dismiss() }
    }
    @objc private func testHUD() {
        GestureHUD.shared.show(title: "Three Finger Swipe Up", detail: "Mission Control", kind: .explicit)
    }
    @objc private func saveAudioEventLog() {
        do {
            let saved = try AudioEventLog.shared.save()
            NSWorkspace.shared.activateFileViewerSelecting([saved])
        } catch {
            AOMOverlayActivation.runModal(NSAlert(error: error))
        }
    }
    // MARK: - Menu Bar

    private var combinedObserver: NSObjectProtocol?

    private func setupMenuBarIcon() {
        guard statusItem == nil else { return }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Stats' "keep the menu bar items position": a fixed name makes macOS
        // remember where the user ⌘-dragged each AOM item. Without one the
        // position is keyed by creation order ("Item-0"), and the microphone
        // item, which comes and goes, shuffled the others.
        statusItem?.autosaveName = AOMStatusItemName.main
        if let button = statusItem?.button {
            button.action = #selector(statusItemClicked)
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusIcon()
        if let combinedObserver { NotificationCenter.default.removeObserver(combinedObserver) }
        combinedObserver = NotificationCenter.default.addObserver(forName: AOMCombinedStatus.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusIcon()
        }
        // 9.0-c: the context dot follows the context.
        if let contextObserver { NotificationCenter.default.removeObserver(contextObserver) }
        contextObserver = NotificationCenter.default.addObserver(forName: AOMContextStore.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.updateStatusIcon()
        }
        // Optional Ice-style notch reveal installs a mouse-move listener
        // only when enabled; normal startup keeps its old event budget.
        MainActor.assumeIsolated { AOMMenuShelfController.shared.installHoverIfEnabled() }
        MainActor.assumeIsolated { syncPageIcons() }
    }

    private func removeMenuBarIcon() {
        MainActor.assumeIsolated {
            AOMStatusPanelController.shared.close()
            trackingStatusMenu = nil
            statusClock.stop()
            StatsReadout.shared.configure(.none)
        }
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        MainActor.assumeIsolated { syncPageIcons() }
        // 7.27: the icon's status observer goes with it; showing the icon
        // again added another one each time.
        if let combinedObserver { NotificationCenter.default.removeObserver(combinedObserver) }
        combinedObserver = nil
        if let contextObserver { NotificationCenter.default.removeObserver(contextObserver) }
        contextObserver = nil
    }

    private func observeMenuBarSetting() {
        menuBarObserver = UserDefaults.standard.observe(\.showMenuBarIcon, options: [.new]) { [weak self] _, change in
            DispatchQueue.main.async {
                if change.newValue == true {
                    self?.setupMenuBarIcon()
                } else {
                    self?.removeMenuBarIcon()
                }
            }
        }
    }

    /// The status menu, grouped by tool with the most-used block first
    /// (CleanShot leads with its capture modes; HIG: verbs, sections, toggles
    /// that show their state, one level of submenus). The version lives in
    /// Settings › About instead of heading the menu.
    nonisolated static func statusClickWantsMenu(rightClick: Bool, modifiers: NSEvent.ModifierFlags) -> Bool {
        rightClick || modifiers.contains(.option) || modifiers.contains(.control)
    }

    @objc private func statusItemClicked() {
        // 6.0: a left click opens the control panel; ⌥-click or a right
        // click opens the full command menu, as before. 8.9 (R-232): a
        // Control-click is a right click on the Mac, so it opens the menu too.
        let event = NSApp.currentEvent
        let wantsMenu = Self.statusClickWantsMenu(rightClick: event?.type == .rightMouseUp,
                                                  modifiers: event?.modifierFlags ?? [])
            || UserDefaults.standard.bool(forKey: "AOMClassicStatusMenu")
        if !wantsMenu {
            MainActor.assumeIsolated { toggleStatusPanel() }
            return
        }
        MainActor.assumeIsolated { showClassicStatusMenu(full: false) }
    }

    /// 7.8 (ME-02): the right-click menu is the person's own once they've
    /// applied one; "All Commands" (the panel's ⋯) is always the full menu.
    @MainActor private func showClassicStatusMenu(full: Bool = true) {
        guard let item = statusItem, let button = item.button else { return }
        let menu = (full ? nil : makeUserStatusMenu()) ?? makeStatusMenu()
        menu.delegate = self
        item.menu = menu
        button.performClick(nil)
        // Clear the completed menu, not another status item/menu that opened since.
        DispatchQueue.main.async { [weak item, weak menu] in
            guard let item, let menu, item.menu === menu else { return }
            item.menu = nil
        }
    }

    @MainActor func menuWillOpen(_ menu: NSMenu) {
        if statusItem?.menu === menu {
            trackingStatusMenu = menu
            GestureHUD.shared.dismiss()
        }
    }

    @MainActor func menuDidClose(_ menu: NSMenu) {
        if trackingStatusMenu === menu { trackingStatusMenu = nil }
    }

    /// Resolve only when a HUD is requested. Hidden/off-screen menu items do
    /// not provide an anchor; the presenter chooses a safe display fallback.
    @MainActor private var hudStatusItemAnchor: (bounds: CGRect?, menuOpen: Bool) {
        let menuOpen = trackingStatusMenu != nil || AOMStatusPanelController.shared.isShown
        guard let item = statusItem, item.isVisible, let button = item.button,
              !button.isHiddenOrHasHiddenAncestor, !button.visibleRect.isEmpty,
              let window = button.window, window.isVisible else { return (nil, menuOpen) }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard !anchor.isEmpty, !anchor.isInfinite, !anchor.isNull,
              let screen = NSScreen.screens.first(where: {
                  $0.frame.insetBy(dx: -1, dy: -1).contains(anchor)
              }), screen.frame.maxY - anchor.maxY <= anchor.height else { return (nil, menuOpen) }
        return (anchor, menuOpen)
    }

    /// 6.8: a non-activating panel (`AOMStatusPanelController`): a click on
    /// the icon no longer activates AOM, so its main window stays where it was.
    @MainActor private func toggleStatusPanel(page: AOMPanelPage = .now, from source: NSStatusBarButton? = nil) {
        let controller = AOMStatusPanelController.shared
        let sameIcon = shownPanelPage == page
        if controller.isShown {
            controller.close()
            // Closed by this click itself: the next click may open it at once.
            _ = controller.consumeIconPressClose()
            // 9.0-c: another page's icon opens its page at once.
            if sameIcon { return }
        } else if controller.consumeIconPressClose(), sameIcon {
            // 7.11 (spec §4): this click's own press already closed it.
            return
        }
        guard let button = source ?? statusItem?.button else { return }
        shownPanelPage = page
        let model = AOMMenuBarPanelModel(appState: appState)
        let actions = AOMMenuBarPanelActions(
            openWindow: { [weak self] in self?.showMainWindow() },
            openSettings: { [weak self] in self?.openSettings() },
            showAllCommands: { [weak self] in
                controller.close()
                DispatchQueue.main.async { self?.showClassicStatusMenu(full: true) }
            },
            quit: { NSApp.terminate(nil) },
            close: { controller.close() },
            resized: { controller.contentMayHaveChanged() })
        GestureHUD.shared.dismiss()
        controller.show(AOMMenuBarPanel(model: model, actions: actions, startPage: page)
                            .tint(appState?.accentColorChoice.color ?? .accentColor),
                        under: button, page: page)
    }

    // MARK: - 9.0-c: the System and Tools pages' own icons

    /// Adds or removes the System and Tools icons to match Settings. Each
    /// keeps its place in the menu bar by name; a click opens its page.
    @MainActor func syncPageIcons() {
        let icons = AOMPanelIcons.load()
        for page in [AOMPanelPage.system, .tools] {
            let wanted = icons.has(page) && statusItem != nil
            if wanted, pageItems[page] == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.autosaveName = page == .system ? AOMStatusItemName.system : AOMStatusItemName.tools
                if let button = item.button {
                    button.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.title)
                    button.image?.isTemplate = true
                    button.target = self
                    button.action = #selector(pageItemClicked(_:))
                    button.identifier = NSUserInterfaceItemIdentifier(page.rawValue)
                    button.setAccessibilityLabel("AOM \(page.title)")
                    button.toolTip = "AOM \(page.title)"
                }
                pageItems[page] = item
            } else if !wanted, let item = pageItems[page] {
                NSStatusBar.system.removeStatusItem(item)
                pageItems[page] = nil
            }
        }
    }

    @objc private func pageItemClicked(_ sender: NSStatusBarButton) {
        guard let page = sender.identifier.flatMap({ AOMPanelPage(rawValue: $0.rawValue) }) else { return }
        MainActor.assumeIsolated { toggleStatusPanel(page: page, from: sender) }
    }

    /// 9.0-c (spec: Now icon = mark + tokens + context dot): a 4 pt dot in
    /// the context's colour at the mark's lower right. Off with Increase
    /// Contrast, where the context is said in words in Settings and the
    /// panel; VoiceOver hears the context's name on the icon either way.
    @MainActor private func updateContextDot(on button: NSStatusBarButton) {
        let id = NSUserInterfaceItemIdentifier("aom.context.dot")
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let kind = AOMContextStore.shared.state.current
        let alpha = AOMContextKind.alpha(.menuDot, increaseContrast: contrast)
        let dot = button.subviews.first { $0.identifier == id } ?? {
            let view = NSView(frame: .zero)
            view.identifier = id
            view.wantsLayer = true
            view.layer?.cornerRadius = AOMSize.menuContextDot / 2
            button.addSubview(view)
            return view
        }()
        let rgb = kind.rgb
        let color = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha).cgColor
        if dot.layer?.backgroundColor != color { dot.layer?.backgroundColor = color }
        let hidden = alpha == 0 || button.image == nil
        if dot.isHidden != hidden { dot.isHidden = hidden }
        let mark = button.image?.size ?? .zero
        let left: CGFloat = button.imagePosition == .imageOnly ? (button.bounds.width - mark.width) / 2 : AOMSize.menuContextDotInset
        let frame = CGRect(x: left + mark.width - AOMSize.menuContextDot, y: AOMSize.menuContextDotInset,
                           width: AOMSize.menuContextDot, height: AOMSize.menuContextDot)
        if dot.frame != frame { dot.frame = frame }
    }

    /// Builds the status menu fresh for each click (state, frontmost app).
    func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()

        func entry(_ title: String, _ symbol: String?, _ selector: Selector, key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            item.target = self
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return item
        }

        // Capture — the everyday modes, then every tool one level down.
        menu.addItem(.sectionHeader(title: "Capture"))
        for item in MainActor.assumeIsolated({ CaptureMenu.quickItems() }) { menu.addItem(item) }
        if let capture = MainActor.assumeIsolated({ CaptureMenu.build() }) {
            capture.title = "All Capture Tools"
            capture.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
            menu.addItem(capture)
        }
        menu.addItem(.separator())

        // Clipboard: keep the shelf one click away. Stack/pause controls live
        // under More; showing them on every menu opening added three rows.
        menu.addItem(.sectionHeader(title: "Clipboard"))
        menu.addItem(entry("Clipboard Shelf", "rectangle.bottomthird.inset.filled", #selector(showClipboard)))
        menu.addItem(.separator())

        // Situational productivity control: a muted microphone. Idle or
        // unconfigured modules don't take over the menu; they stay under More.
        let urgent = MainActor.assumeIsolated { () -> [NSMenuItem] in
            guard MicMuteController.shared.isMuted, let mic = MicMuteModule.statusMenuItems().first else { return [] }
            return [mic]
        }
        for item in urgent { menu.addItem(item) }
        if !urgent.isEmpty { menu.addItem(.separator()) }

        // Quick toggles people reach for often; everything else moved to More.
        // "Automation" is the engine's one name across the app (sidebar
        // footer, Workspace notice, Settings).
        let awakeMenuItem = MainActor.assumeIsolated { keepAwakeMenu() }
        menu.addItem(awakeMenuItem)
        // Frequently useful for the HomePod/AppAudio route: direct access,
        // with a checkmark instead of having to open More on every recovery.
        if #available(macOS 14.2, *) {
            let audio = entry("App Audio Engine", "speaker.wave.2", #selector(toggleAppAudio))
            audio.state = AppAudioEngine.shared.isEnabled ? .on : .off
            menu.addItem(audio)
        }
        let enabled = MainActor.assumeIsolated { appState?.globalEnabled ?? true }
        let engine = entry("Automation", "bolt", #selector(toggleEnabled))
        engine.state = enabled ? .on : .off
        engine.toolTip = enabled ? "Pause every gesture and shortcut" : "Resume automation"
        menu.addItem(engine)
        if let desktops = MainActor.assumeIsolated({ DesktopNumber.menuItem() }) { menu.addItem(desktops) }
        if let workspaces = MainActor.assumeIsolated({ Workspaces.menuItem() }) { menu.addItem(workspaces) }
        if let limits = MainActor.assumeIsolated({ AgentLimitsMonitor.shared.menuItem() }) { menu.addItem(limits) }
        menu.addItem(.separator())

        // The window, then Settings (HIG The menu bar, menu bar extras: every
        // item here is also in the window or the app's menus).
        menu.addItem(entry("Open All of MacOS", "macwindow", #selector(showMainWindow as () -> Void)))
        menu.addItem(entry("Settings…", "gearshape", #selector(openSettings), key: ","))

        // More — the controls you set once in a while, kept out of the way.
        let more = NSMenuItem(title: "More", action: nil, keyEquivalent: "")
        more.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        let moreMenu = NSMenu(title: "More")
        // Secondary commands stay accessible, but never occupy the
        // main status menu. The productivity submenu is populated lazily when
        // opened, avoiding seven module queries on every menu-bar click.
        let clipboardTools = NSMenuItem(title: "Clipboard Tools", action: nil, keyEquivalent: "")
        clipboardTools.image = NSImage(systemSymbolName: "square.on.square", accessibilityDescription: nil)
        let clipboardMenu = NSMenu(title: "Clipboard Tools")
        clipboardMenu.addItem(entry("Paste Stack", "square.stack.3d.down.right", #selector(showClipboardStack)))
        clipboardMenu.addItem(entry("Paste Next Clipboard Item", "doc.on.clipboard", #selector(pasteNextClipboard)))
        let paused = MainActor.assumeIsolated { ClipboardStore.shared.paused }
        clipboardMenu.addItem(entry(paused ? "Resume Clipboard History" : "Pause Clipboard History",
                                    paused ? "play.circle" : "pause.circle", #selector(toggleClipboardPause)))
        clipboardTools.submenu = clipboardMenu
        moreMenu.addItem(clipboardTools)
        if #available(macOS 14.2, *) {
            let mixer = entry("Floating Mixer…", "slider.horizontal.3", #selector(showAudioMixer))
            mixer.keyEquivalentModifierMask = []
            moreMenu.addItem(mixer)
            // 7.65.1 (halving report §5 #4): the audio diagnostics stay for
            // the developer only, as ⌥'s alternate of the mixer — a snapshot
            // of the audio event log, shown in Finder.
            let audioLog = entry("Save Audio Event Log", "waveform", #selector(saveAudioEventLog))
            audioLog.keyEquivalentModifierMask = [.option]
            audioLog.isAlternate = true
            moreMenu.addItem(audioLog)
        }
        let productivityTools = NSMenuItem(title: "Productivity Tools", action: nil, keyEquivalent: "")
        productivityTools.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let productivityMenu = NSMenu(title: "Productivity Tools")
        productivityMenu.delegate = MainActor.assumeIsolated { AOMProductivityMenuDelegate.shared }
        productivityMenu.addItem(NSMenuItem(title: "Open to Load Tools", action: nil, keyEquivalent: ""))
        productivityTools.submenu = productivityMenu
        moreMenu.addItem(productivityTools)
        moreMenu.addItem(.separator())
        let snapping = MainActor.assumeIsolated { appState?.currentPreset.snappingEnabled ?? false }
        let snapItem = entry("Drag to Snap", "rectangle.split.2x2", #selector(toggleSnapping))
        snapItem.state = snapping ? .on : .off
        moreMenu.addItem(snapItem)
        moreMenu.addItem(MainActor.assumeIsolated { WindowPinningService.shared.statusMenuItem() })
        moreMenu.addItem(pauseMenuItem())
        if let appState = MainActor.assumeIsolated({ self.appState }),
           let triggers = MainActor.assumeIsolated({ TriggerMenu.build(from: appState) }) {
            triggers.title = "Front-App Shortcuts"
            moreMenu.addItem(triggers)
        }
        if let displays = MainActor.assumeIsolated({ DisplayMenu.build() }) {
            moreMenu.addItem(displays)
        }
        moreMenu.addItem(.separator())
        moreMenu.addItem(entry("Floating Menus & Widgets…", "square.grid.2x2", #selector(editFloatingMenus)))
        moreMenu.addItem(entry("Menu Bar Shelf…", "rectangle.topthird.inset.filled", #selector(toggleMenuBarShelf)))
        moreMenu.addItem(entry("Menu Bar Strip", "menubar.rectangle", #selector(showMenuBarStrip)))
        moreMenu.addItem(entry("Show Cheat Sheet", "list.bullet.rectangle", #selector(showCheatSheet)))
        let hudItem = entry("On-Screen Feedback", "rectangle.on.rectangle", #selector(toggleHUD))
        let hudMode = HUDPreferences.read().mode
        hudItem.toolTip = "Current mode: \(hudMode.title). Change it in Settings › General."
        switch hudMode {
        case .off: hudItem.state = .off
        case .failuresOnly: hudItem.state = .mixed
        case .all: hudItem.state = .on
        }
        hudItem.keyEquivalentModifierMask = []
        moreMenu.addItem(hudItem)
        // A developer check, not an everyday command (Codex audit R03): debug
        // builds only, as ⌥'s alternate of On-Screen Feedback.
        #if DEBUG
        let hudTest = entry("Test HUD Overlay", "rectangle.topthird.inset.filled", #selector(testHUD))
        hudTest.keyEquivalentModifierMask = [.option]
        hudTest.isAlternate = true
        moreMenu.addItem(hudTest)
        #endif
        moreMenu.addItem(.separator())
        moreMenu.addItem(entry("Restart All of MacOS", "arrow.clockwise", #selector(restartApp)))
        more.submenu = moreMenu
        menu.addItem(more)
        menu.addItem(.separator())

        // 7.8 (ME-01): the same editor from every entry point.
        menu.addItem(entry("Edit Menu…", "slider.horizontal.below.rectangle", #selector(editStatusMenu)))
        let quitItem = NSMenuItem(title: "Quit All of MacOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)
        return menu
    }

    /// 7.8 (ME-02): the person's menu — a running recording's Stop first,
    /// their commands, groups and separators, then the part that is always
    /// there: All Commands (the full menu), Edit Menu… and Quit. nil while
    /// they haven't applied a menu of their own.
    @MainActor func makeUserStatusMenu() -> NSMenu? {
        guard let entries = AOMStatusMenuStore.shared.layout.menu else { return nil }
        let menu = NSMenu()
        let target = AOMMenuCommandTarget.shared
        if ScreenRecordingService.shared.isRecording {
            let stop = NSMenuItem(title: "Stop Recording", action: #selector(stopRecordingFromMenu), keyEquivalent: "")
            stop.target = self
            stop.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: nil)
            menu.addItem(stop)
            menu.addItem(.separator())
        }
        let items = target.items(for: entries, index: AOMMenuCommandCatalog.index(only: AOMStatusMenuLayout.commandIDs(entries)))
        for item in items { menu.addItem(item) }
        if !items.isEmpty { menu.addItem(.separator()) }
        let all = NSMenuItem(title: "All Commands", action: nil, keyEquivalent: "")
        all.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        let full = makeStatusMenu()
        // The full menu without its own Edit Menu… and Quit (they follow here).
        let fullItems = full.items
        full.removeAllItems()
        let allMenu = NSMenu(title: "All Commands")
        for item in fullItems where item.action != #selector(NSApplication.terminate(_:)) && item.action != #selector(editStatusMenu) {
            allMenu.addItem(item)
        }
        while allMenu.items.last?.isSeparatorItem == true { allMenu.removeItem(at: allMenu.items.count - 1) }
        all.submenu = allMenu
        menu.addItem(all)
        let edit = NSMenuItem(title: "Edit Menu…", action: #selector(editStatusMenu), keyEquivalent: "")
        edit.target = self
        edit.image = NSImage(systemSymbolName: "slider.horizontal.below.rectangle", accessibilityDescription: nil)
        menu.addItem(edit)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit All of MacOS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        menu.addItem(quitItem)
        return menu
    }

    @objc func editStatusMenu() {
        MainActor.assumeIsolated { AOMMenuEditorNavigation.open() }
    }

    @objc private func stopRecordingFromMenu() {
        Task { @MainActor in _ = try? await ScreenRecordingService.shared.stopRecording() }
    }

    // MARK: - Actions

    @objc private func toggleEnabled() {
        MainActor.assumeIsolated {
            appState?.toggleGlobalEnabled()
        }
        updateStatusIcon()
    }

    @objc private func toggleAppAudio() {
        if #available(macOS 14.2, *) {
            AppAudioEngine.shared.isEnabled.toggle()
        }
    }

    @objc private func showMenuBarStrip() {
        MainActor.assumeIsolated { MenuBarStripController.shared.toggle() }
    }

    @objc private func toggleMenuBarShelf() {
        MainActor.assumeIsolated { AOMMenuShelfController.shared.toggle() }
    }

    @objc private func openSettings() { openSettingsWindow() }

    /// The app menu's Settings item, found by its ⌘, key rather than its
    /// title (6.5: "Settings" never matched a localized "설정…").
    @objc func openSettingsWindow() {
        // Settings is a window of its own: the main window stays where it was.
        // The first time takes a while.
        AOMOverlayActivation.activateForOverlay(patience: 6)
        if let appMenu = NSApp.mainMenu?.item(at: 0)?.submenu,
           let item = appMenu.items.first(where: { $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command })
               ?? appMenu.items.first(where: { $0.title.contains("Settings") || $0.title.contains("Preferences") }),
           let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
            return
        }
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    @objc private func restartApp() {
        guard MainActor.assumeIsolated({ AOMQuitQuestion.mayRestart() }) else { return }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = AppRelaunch.arguments(pid: ProcessInfo.processInfo.processIdentifier,
                                               bundlePath: Bundle.main.bundleURL.path)
        // Never launch the replacement until the original has finished cleanup.
        do { try task.run() }
        catch {
            MainActor.assumeIsolated { AOMQuitQuestion.restartFailed() }
            appDelegateLog.error("Couldn't schedule restart: \(error.localizedDescription, privacy: .public)")
            // 7.46 audit: a failed restart used to do nothing at all, silently.
            GestureHUD.shared.show(title: "Restart Didn't Start", detail: "AOM stays open. Quit and open it again.")
            return
        }
        NSApp.terminate(nil)
    }


    // MARK: - Window management

    /// Close was asked for in full screen.
    private var closesAfterFullScreen = false

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // 9.3.1: out of full screen first: its Space stayed, black and empty.
        if sender.styleMask.contains(.fullScreen) {
            closesAfterFullScreen = true
            sender.toggleFullScreen(nil)
            return false
        }
        MainActor.assumeIsolated {
            // The app behind it gets the keys (9.2), not another window of
            // AOM's from behind that app.
            if sender === mainWindow { AOMStandIn.shared.mainWindowClosed() }
            sender.orderOut(nil)
            // 8.19: closed, it can no longer be raised into view by an overlay's
            // activation; Open All of MacOS (showMainWindow) shows it again.
            if sender === mainWindow { AOMOverlayActivation.veilClosedMainWindow(sender) }
        }
        return false
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard closesAfterFullScreen, let window = notification.object as? NSWindow else { return }
        closesAfterFullScreen = false
        _ = windowShouldClose(window)
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) { closesAfterFullScreen = false }

    @objc func showMainWindow() {
        MainActor.assumeIsolated { AOMOverlayActivation.noteExplicitMainWindowOpen() }
        NSApp.activate(ignoringOtherApps: true)
        if let window = mainWindow {
            window.makeKeyAndOrderFront(nil)
        } else {
            // Find any suitable window
            for window in NSApp.windows where window.canBecomeMain && !(window is NSPanel) {
                mainWindow = window
                AOMOverlayActivation.registerMainWindow(window)
                window.delegate = self
                window.makeKeyAndOrderFront(nil)
                return
            }
        }
    }

    /// 8.16 (N02): the window the coach draws over when its control is not on screen.
    var mainWindowForCoach: NSWindow? { mainWindow }

    /// The main window on `tab` — one call for the pages opened from menus,
    /// panels and modules (8.14: ten places set the tab and showed the
    /// window in two lines each).
    @MainActor
    func showMainWindow(on tab: AOMMainTab) {
        appState?.selectedMainTab = tab
        showMainWindow()
    }

    // MARK: - Mission Control buttons

    /// The overlay polls the Dock's AX tree only while the setting is on.
    func startMissionControlOverlay() {
        MainActor.assumeIsolated {
            if UserDefaults.standard.object(forKey: "AOMMissionControlButtons") as? Bool ?? true {
                MissionControlOverlayService.shared.start()
            }
            // The W/⇧W/M/H shortcuts while Mission Control is open. The key
            // events themselves arrive through KeyboardMonitor's global tap.
            MissionControlHotKeyHandler.shared.start()
        }
    }

    // MARK: - Keep Awake

    /// Keep Awake ▸ Indefinitely / 30 minutes / 1 hour / 2 hours / Turn Off.
    @MainActor private func keepAwakeMenu() -> NSMenuItem {
        let service = KeepAwakeService.shared
        // One stable title; a checkmark shows it's in effect (HIG Menus,
        // toggled items) and the tooltip says until when.
        let item = NSMenuItem(title: "Keep Awake", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: service.isActive ? "cup.and.saucer.fill" : "cup.and.saucer",
                             accessibilityDescription: nil)
        item.state = service.isActive ? .on : .off
        if service.isActive {
            item.toolTip = service.endsAt.map { "On until \($0.aomTime)" } ?? "On until you turn it off"
        }
        let submenu = NSMenu()
        func duration(_ title: String, _ minutes: Int?) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: #selector(keepAwakeFor(_:)), keyEquivalent: "")
            entry.target = self
            entry.state = service.isActive && service.currentMinutes == minutes ? .on : .off
            entry.tag = minutes ?? -1
            return entry
        }
        submenu.addItem(duration("Indefinitely", nil))
        submenu.addItem(duration("30 Minutes", 30))
        submenu.addItem(duration("1 Hour", 60))
        submenu.addItem(duration("2 Hours", 120))
        // Offer Turn Off while any assertion exists — even one whose deadline
        // already passed — so the state can always be cleared from the menu.
        if service.hasAssertion {
            submenu.addItem(.separator())
            let off = NSMenuItem(title: "Turn Off", action: #selector(keepAwakeOff), keyEquivalent: "")
            off.target = self
            submenu.addItem(off)
        }
        item.submenu = submenu
        return item
    }

    @objc func keepAwakeFor(_ sender: NSMenuItem) {
        let minutes = sender.tag >= 0 ? sender.tag : nil
        _ = MainActor.assumeIsolated { KeepAwakeService.shared.start(minutes: minutes, keepDisplay: false) }
    }

    @objc func keepAwakeOff() { MainActor.assumeIsolated { KeepAwakeService.shared.stop() } }
    @objc func showAudioMixer() { MainActor.assumeIsolated { AppAudioMixerService.shared.showPanel() } }

    // MARK: - Pause AOM (TriggerSuppression)

    /// "Pause AOM ▸ For 5 Minutes / For 1 Hour / Until Resumed · Pause for <App> · Resume".
    private func pauseMenuItem() -> NSMenuItem {
        let suppression = TriggerSuppression.shared
        let item = NSMenuItem(title: "Pause AOM", action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: suppression.isPaused ? "pause.circle.fill" : "pause.circle", accessibilityDescription: nil)
        item.state = suppression.isPaused ? .on : .off
        let submenu = NSMenu()
        // 9.3.1: left to itself the menu enables every item that has an
        // action, so Resume could be chosen with nothing paused.
        submenu.autoenablesItems = false
        if let status = suppression.statusDescription {
            let header = NSMenuItem(title: status, action: nil, keyEquivalent: "")
            header.isEnabled = false
            submenu.addItem(header)
            submenu.addItem(.separator())
        }
        for (title, seconds) in AppDelegate.pauseDurations {
            let entry = NSMenuItem(title: title, action: #selector(pauseForDuration(_:)), keyEquivalent: "")
            entry.target = self; entry.representedObject = NSNumber(value: seconds)
            submenu.addItem(entry)
        }
        let untilResumed = NSMenuItem(title: "Until Resumed", action: #selector(pauseUntilResumed), keyEquivalent: "")
        untilResumed.target = self
        submenu.addItem(untilResumed)
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
           id != Bundle.main.bundleIdentifier {
            submenu.addItem(.separator())
            let paused = suppression.pause.appBundleIDs.contains(id)
            let name = front.localizedName ?? id
            let appItem = NSMenuItem(title: paused ? "Resume for \(name)" : "Pause for \(name)",
                                     action: #selector(togglePauseForApp(_:)), keyEquivalent: "")
            appItem.target = self; appItem.representedObject = id
            appItem.state = paused ? .on : .off
            submenu.addItem(appItem)
        }
        // Apps paused earlier but no longer frontmost stay reachable.
        for id in suppression.pause.appBundleIDs.sorted() where id != NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            let entry = NSMenuItem(title: "Resume for \(AOMAppDisplayName.name(id))", action: #selector(togglePauseForApp(_:)), keyEquivalent: "")
            entry.target = self; entry.representedObject = id; entry.state = .on
            submenu.addItem(entry)
        }
        submenu.addItem(.separator())
        let resume = NSMenuItem(title: "Resume", action: #selector(resumeTriggers), keyEquivalent: "")
        resume.target = self
        resume.isEnabled = suppression.isPaused || !suppression.pause.appBundleIDs.isEmpty
        submenu.addItem(resume)
        item.submenu = submenu
        return item
    }

    static let pauseDurations: [(String, TimeInterval)] = [("For 5 Minutes", 300), ("For 1 Hour", 3600)]

    @objc private func pauseForDuration(_ sender: NSMenuItem) {
        guard let seconds = (sender.representedObject as? NSNumber)?.doubleValue else { return }
        TriggerSuppression.shared.pause(for: seconds)
        ActionExecutor.cancelAllSequences()
    }
    @objc private func pauseUntilResumed() {
        TriggerSuppression.shared.pauseUntilResumed()
        ActionExecutor.cancelAllSequences()
    }
    @objc private func togglePauseForApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        TriggerSuppression.shared.toggleApp(id)
    }
    @objc private func resumeTriggers() { TriggerSuppression.shared.resume() }

    /// What AOM's mark shows. It is drawn and set again only for another one
    /// (9.2, re-review 15-16): every copy and each change of a live reading
    /// drew the same one.
    private struct StatusMark: Equatable {
        let state: AOMMenuBarIcon.State
        let expiring: Int
    }
    private var statusMark: StatusMark?
    /// The agents' rings in the title (9.5.1).
    private var statusRings: [AgentRing] = []

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let enabled = MainActor.assumeIsolated { appState?.globalEnabled ?? true }
        let paused = TriggerSuppression.shared.isPaused
        // 7.31 (7.23 §3): items that expire within the hour, beside the icon.
        // 7.33 (UI UX Pro Max, no emoji as icons): an hourglass symbol and the
        // count drawn into the template image, so the menu bar tints them like
        // the mark; "⏳" in the title stayed in colour on every background.
        let expiring = MainActor.assumeIsolated { ClipboardStore.shared.expiringSoonCount(within: 3_600) }
        let mark = StatusMark(state: !enabled ? .disabled : (paused ? .paused : .active), expiring: expiring)
        if mark != statusMark || button.image == nil {
            statusMark = mark
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            button.image = AOMMenuBarIcon.image(mark.state, expiring: expiring)
        }
        // 7.40.1: the combined weather keeps the separate item's contrast
        // (MenuBarWeather sets the same); a disabled-looking button washes
        // the temperature out.
        if button.appearsDisabled { button.appearsDisabled = false }
        statusExpiryTip = expiring > 0 ? "\(expiring) clipboard item\(expiring == 1 ? " expires" : "s expire") within the hour" : nil
        MainActor.assumeIsolated {
            updateStatusTitle()
            updateContextDot(on: button)
        }
    }

    /// Stats ticks only change text. The clipboard observer and expiry clock
    /// update the badge and its tooltip together in updateStatusIcon().
    @MainActor private func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if AOMMenuEditorView.showsPanelDraftFixture {
            // Exercise the real status button, without a wake assertion,
            // preference writes or scheduling a status timer in the fixture.
            var inputs = AOMMenuBarStatus.Inputs()
            let now = Date(timeIntervalSince1970: 0)
            inputs.keepAwakeMinutesLeft = KeepAwakeService.remainingMinutes(
                until: now.addingTimeInterval(17 * 60 + 1), now: now)
            applyStatusTitle(to: button, live: AOMMenuBarStatus.live(inputs), pinned: nil, spokenReading: nil)
            AOMPreviewLayoutReport.note("Menu Bar Timed Keep Awake", [
                "title": button.title, "accessibilityLabel": button.accessibilityLabel() ?? "", "fixture": true,
            ])
            return
        }
#endif
        let inputs = AOMMenuBarStatus.currentInputs()
        let live = AOMMenuBarStatus.showsLive ? AOMMenuBarStatus.live(inputs) : nil
        let pinned = AOMMenuBarStatus.pinned
        let changed = StatsReadout.shared.configure(pinned)
        let pinnedText = AOMMenuBarStatus.pinnedText(pinned)
        // 8.18 (spec UI 2): the chosen tokens sit between the two.
        let tokens = MenuBarTokens.texts(inputs: inputs)
        if changed { statusClock.stop() }
        let now = Date()
        statusClock.follow(AOMMenuBarStatus.needs(live: live, pinned: pinned,
                                                  countdowns: AOMMenuBarStatus.countdowns(live: live, now: now), now: now))
        statusBesideReading = pinned.isStat ? (live, tokens, MenuBarStatusClock.nextMinute(
            after: now, towards: AOMMenuBarStatus.countdowns(live: live, now: now))) : nil
        statusReading = (StatsReadout.shared.value, 0)
        applyStatusTitle(to: button, live: live, tokens: tokens, pinned: pinnedText, spokenReading: StatsReadout.shared.value?.spoken)
    }

    /// A pinned reading moves every few seconds, and only it. 9.2 (re-review
    /// 04-20): the recording, the meeting, Focus, the tokens and the dates
    /// were asked again with each one.
    @MainActor private func updateStatusReading() {
        guard let button = statusItem?.button, let beside = statusBesideReading, beside.until.map({ Date() < $0 }) ?? true else {
            updateStatusTitle()
            return
        }
        let reading = StatsReadout.shared.value
        guard StatsReadout.isWorthDrawing(reading, over: statusReading.shown, held: statusReading.held, every: statusClock.needs.every) else {
            statusReading.held += 1
            return
        }
        statusReading = (reading, 0)
        applyStatusTitle(to: button, live: beside.live, tokens: beside.tokens, pinned: reading?.text, spokenReading: reading?.spoken)
    }

    @MainActor private func applyStatusTitle(to button: NSStatusBarButton, live: AOMMenuBarStatus.Live?,
                                            tokens: [(MenuBarToken, String)] = [], pinned: String?, spokenReading: String?) {
        let now = Date(), monitor = AgentLimitsMonitor.shared
        let available = tokens.contains { $0.0 == .agentLimits } ? monitor.rings(now: now) : []
        let font = button.font ?? .menuBarFont(ofSize: 0)
        let composed = AOMAgentRings.compose(live: live?.text, tokens: tokens, pinned: pinned,
                                             count: available.count, font: font)
        let shown = tokens.filter { !composed.folded.contains($0.0) }
        let shownTokens = shown.map { $0.0 == .agentLimits ? monitor.statusHelp(now: now) : $0.1 }
        let rings = shown.contains { $0.0 == .agentLimits } ? available : []
        let title = composed.text
        if title.isEmpty {
            if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
        } else if button.imagePosition != .imageLeading {
            button.imagePosition = .imageLeading
        }
        if button.title != title || statusRings != rings {
            statusRings = rings
            if rings.isEmpty { button.title = title } else {
                button.attributedTitle = AOMAgentRings.title(title, rings: rings, font: font)
            }
        }
        let tips = [live?.spoken] + shownTokens.map { Optional($0) } + [spokenReading, statusExpiryTip]
        let tip = tips.compactMap { $0 }.joined(separator: " · ")
        if (button.toolTip ?? "") != tip { button.toolTip = tip.isEmpty ? nil : tip }
        let context = "\(AOMContextStore.shared.state.current.title) context"
        let spoken = ["All of MacOS", context, live?.spoken] + shownTokens.map { Optional($0) } + [spokenReading]
        let label = spoken.compactMap { $0 }.joined(separator: ", ")
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
    }

    /// 7.42.2: the recording's minutes, a mic muted or unmuted and the
    /// shelf's count redraw the title when they change; nothing polls while
    /// AOM is idle.
    @MainActor private func observeLiveStatus() {
        liveStatusObservers.removeAll()
        let redraw: () -> Void = { [weak self] in self?.updateStatusIcon() }
        liveStatusObservers.append(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, self.statusItem != nil else { return }
                StatsReadout.shared.configure(.none)
                self.updateStatusIcon()
            })
        let recorder = ScreenRecordingService.shared
        liveStatusObservers.append(recorder.$isRecording.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        liveStatusObservers.append(recorder.$isPaused.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        liveStatusObservers.append(recorder.$elapsedSeconds.map { $0 / 60 }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        liveStatusObservers.append(MicMuteController.shared.$isMuted.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        // Starts, replacements and expiry redraw immediately. Minute changes
        // use the same timer as the other visible status readouts.
        liveStatusObservers.append(KeepAwakeService.shared.$current.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        liveStatusObservers.append(FilesShelfStore.shared.$items.map(\.count).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in redraw() })
        liveStatusObservers.append(HardwareCareModel.shared.$power.map { $0?.percent }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in
                MainActor.assumeIsolated { if AOMMenuBarStatus.pinned == .battery { redraw() } }
            })
        // 8.18: the next-event token follows the meeting reads; a D-day moves at midnight.
        liveStatusObservers.append(NotificationCenter.default.publisher(for: MeetingAlerts.didUpdate)
            .receive(on: DispatchQueue.main).sink { _ in
                MainActor.assumeIsolated { if MenuBarTokens.isOn(.nextEvent) { redraw() } }
            })
        liveStatusObservers.append(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main).sink { _ in
                MainActor.assumeIsolated { MenuBarDDays.prune() }
                redraw()
            })
    }

    /// Re-reads the count every 5 minutes while any item can expire.
    @MainActor private func scheduleExpiryRefresh(hasExpiring: Bool) {
        guard hasExpiring else { expiryTimer?.invalidate(); expiryTimer = nil; return }
        guard expiryTimer == nil else { return }
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatusIcon() }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    @objc private func showClipboard() { MainActor.assumeIsolated { ClipboardPanelController.shared.show() } }
    @objc private func showClipboardStack() { MainActor.assumeIsolated { ClipboardPanelController.shared.showStack() } }
    @objc private func pasteNextClipboard() { MainActor.assumeIsolated { ClipboardPanelController.shared.pasteNext() } }
    @objc private func toggleClipboardPause() { MainActor.assumeIsolated { ClipboardStore.shared.paused.toggle() } }

    // MARK: - Permissions

    // There is deliberately no automation (Apple Events) request here. Nothing
    // the app does needs it: keystrokes go out as CGEvents and the one action
    // that used to drive System Events now toggles Appearance in-process. The
    // old check sent an Apple Event on every launch just to probe the grant,
    // which made macOS raise the Automation consent prompt each time — and
    // because an ad-hoc signature gives the app a new identity on every build,
    // re-granting never stuck.

    private func requestAccessibilityPermissions() {
        let trusted = AXIsProcessTrusted()
        if !trusted {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            AppState.log.notice("Accessibility not granted; prompt requested")
        } else {
            AppState.log.debug("Accessibility already granted")
        }
    }
}

extension UserDefaults {
    @objc dynamic var showMenuBarIcon: Bool {
        return object(forKey: "showMenuBarIcon") as? Bool ?? true
    }
}
