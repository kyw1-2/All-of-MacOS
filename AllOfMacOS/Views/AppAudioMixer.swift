import AOMCore
import AppKit
import CoreAudio
import SwiftUI

/// A single partition per refresh for the rows, channel bank, selection and
/// inspector. In particular, a search can surface hidden apps but never twice.
struct AudioMixerListing {
    private(set) var favorites: [AppAudioState] = []
    private(set) var active: [AppAudioState] = []
    private(set) var other: [AppAudioState] = []
    private(set) var hidden: [AppAudioState] = []

    var count: Int { favorites.count + active.count + other.count + hidden.count }
    var all: [AppAudioState] { favorites + active + other + hidden }

    init() {}

    init(apps: [AppAudioState], favorites order: [String], hidden excluded: Set<String>,
         showAll: Bool, query: String, isActive: (AppAudioState) -> Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = AppAudioMixerService.partitionHidden(apps, hidden: excluded, query: trimmed)
        let includeSilent = showAll || !trimmed.isEmpty
        if showAll { hidden = pool.hidden }
        var picked = Set<String>()
        if !order.isEmpty {
            // Preserve first process per favorite and the user's order.
            var first: [String: Int] = [:]
            for (index, app) in pool.shown.enumerated() where first[app.bundleID] == nil {
                first[app.bundleID] = index
            }
            for key in order {
                guard let index = first[key] else { continue }
                let app = pool.shown[index]
                if picked.insert(app.id).inserted { favorites.append(app) }
            }
        }
        for app in pool.shown where !picked.contains(app.id) && isActive(app) {
            active.append(app)
        }
        if includeSilent {
            // During a transition two observations can share a process.
            // Don't show an active process again as a silent one.
            picked.formUnion(active.lazy.map(\.id))
            other = pool.shown.filter { !picked.contains($0.id) }
        }
        active.sort { ($0.isPlaying ? 0 : 1, $0.name) < ($1.isPlaying ? 0 : 1, $1.name) }
    }
}

/// Per-app audio mixer (SoundSource-lite): a floating panel listing every app
/// producing audio, with gain and mute per app. Backed by AppAudioEngine's
/// process taps on macOS 14.2+; older systems see an explanatory empty state.
@MainActor
final class AppAudioMixerService: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = AppAudioMixerService()

    @Published private(set) var apps: [AppAudioState] = []
    @Published private(set) var airPlayBypassed = false
    @Published private(set) var airPlayProcessingActive = false
    @Published private(set) var airPlayPreparing = false
    @Published var airPlayProcessingEnabled: Bool {
        didSet {
            guard airPlayProcessingEnabled != oldValue else { return }
            if #available(macOS 14.2, *) {
                AppAudioEngine.shared.setAirPlayProcessingEnabled(airPlayProcessingEnabled)
            }
            refresh()
        }
    }
    @Published var stableAirPlayDynamics: Bool {
        didSet {
            guard stableAirPlayDynamics != oldValue else { return }
            UserDefaults.standard.set(stableAirPlayDynamics, forKey: AppAudioRenderBus.stableDynamicsKey)
            SharedOutputRenderer.shared.setAirPlayStableDynamics(stableAirPlayDynamics)
            refresh()
        }
    }
    let meters = AppAudioMeters()
    private var meterClients = 0
    private var reloadScheduled = false
    @Published var soundEnabled: Bool {
        didSet {
            guard soundEnabled != oldValue else { return }
            if #available(macOS 14.2, *) {
                AppAudioEngine.shared.isEnabled = soundEnabled
            }
            refresh()
        }
    }
    @Published var allAppsBoostEnabled: Bool {
        didSet {
            guard allAppsBoostEnabled != oldValue else { return }
            UserDefaults.standard.set(allAppsBoostEnabled, forKey: AOMDefaultsKey.audioMasterBoost)
            applyEQ()
        }
    }
    /// Favourites stay at the top of the list in the order they were added
    /// (SoundSource), even while silent.
    @Published private(set) var favorites: [String] = UserDefaults.standard.stringArray(forKey: "AOMAudioFavorites") ?? []
    /// SoundSource's hidden sources: apps the user never wants in the list
    /// (a chat app's notification sounds). Search still finds them, and
    /// Show All lists them under "Hidden". Their audio is untouched.
    @Published private(set) var hiddenApps: [String] = UserDefaults.standard.stringArray(forKey: "AOMAudioHiddenApps") ?? []
    /// Also list running apps that have not played audio recently.
    @Published var showAllApps: Bool = UserDefaults.standard.bool(forKey: "AOMAudioShowAllApps") {
        didSet { UserDefaults.standard.set(showAllApps, forKey: "AOMAudioShowAllApps") }
    }
    @Published private(set) var airPlayRecovering = false
    /// Apps that played within the last minute stay listed (SoundSource).
    private var lastActive: [String: Date] = [:]
    private var timedMutes: [String: DispatchWorkItem] = [:]
    private var muteOwners: [String: UUID] = [:]
    @Published private(set) var timedMuteEnds: [String: Date] = [:]
    @Published var eqGains: [Float] = AudioEQ.presets["Flat"]!
    @Published var eqEnabled: Bool {
        didSet {
            UserDefaults.standard.set(eqEnabled, forKey: AOMDefaultsKey.audioEQEnabled)
            applyEQ()
        }
    }
    @Published var eqPreset: String = "Flat" {
        didSet {
            if let gains = AudioEQ.presets[eqPreset] { eqGains = gains }
            UserDefaults.standard.set(eqPreset, forKey: "AOMAudioEQPreset")
            UserDefaults.standard.set(eqGains.map(Double.init), forKey: "AOMAudioEQGains")
            applyEQ()
        }
    }
    @Published private(set) var isShowing = false
    private var panel: NSPanel?
    private var monitor: Any?
    private var refreshTimer: Timer?
    private var audioObserver: NSObjectProtocol?
    private var applicationObservers: [NSObjectProtocol] = []
    @Published private(set) var lastError: String?
    @Published private(set) var competingMixer: NSRunningApplication?
    private var muteSnapshot: [String: Bool]?

    var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    private override init() {
        _soundEnabled = Published(initialValue: {
            if #available(macOS 14.2, *) {
                return AppAudioEngine.shared.isEnabled
            }
            return true
        }())
        _airPlayProcessingEnabled = Published(initialValue:
            UserDefaults.standard.object(forKey: "AOMAudioAirPlayProcessingEnabled") as? Bool ?? true)
        _stableAirPlayDynamics = Published(initialValue: AppAudioRenderBus.stableDynamicsEnabled())
        _allAppsBoostEnabled = Published(initialValue: UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMasterBoost))
        _eqEnabled = Published(initialValue: UserDefaults.standard.object(forKey: AOMDefaultsKey.audioEQEnabled) as? Bool ?? false)
        let preset = UserDefaults.standard.string(forKey: "AOMAudioEQPreset")
        _eqPreset = Published(initialValue: preset ?? "Flat")
        if let preset, let gains = AudioEQ.presets[preset] {
            _eqGains = Published(initialValue: gains)
        }
        if preset == "Custom", let saved = UserDefaults.standard.array(forKey: "AOMAudioEQGains") as? [Double] {
            _eqGains = Published(initialValue: AudioEQ(gains: saved.map(Float.init)).gains)
        }
        super.init()
        updateCompetingMixer()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            applicationObservers.append(workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCompetingMixer() }
            })
        }
        audioObserver = NotificationCenter.default.addObserver(forName: .aomAudioAppsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if #available(macOS 14.2, *) {
                    if let self, self.soundEnabled != AppAudioEngine.shared.isEnabled {
                        self.soundEnabled = AppAudioEngine.shared.isEnabled
                    }
                    // The HAL safety fuse can disable only HomePod effects
                    // from the output queue; keep the switch in sync with
                    // the actual audio route without retriggering teardown.
                    if let self,
                       self.airPlayProcessingEnabled != AppAudioEngine.airPlayProcessingEnabled {
                        self.airPlayProcessingEnabled = AppAudioEngine.airPlayProcessingEnabled
                    }
                }
                self?.requestReload()
            }
        }
    }

    func refresh() {
        guard #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.requestSync()
        requestReload()
    }

    private func requestReload() {
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadScheduled = false
            self.reloadApps()
        }
    }

    private func reloadApps() {
        // 7.19: isolated previews with sample data show five made-up apps
        // (no process, no tap), so the mixer can be reviewed on CI.
        if let samples = Self.previewSamples {
            if apps != samples { apps = samples }
            let now = Date()
            for app in samples where app.isPlaying { lastActive[app.bundleID] = now }
            return
        }
        guard #available(macOS 14.2, *) else { return }
        let engine = AppAudioEngine.shared
        let updated = engine.runningAudioApps()
        if apps != updated { apps = updated }
        let error = updated.compactMap(\.error).first
        if lastError != error { lastError = error }
        if airPlayBypassed != engine.airPlayBypassed { airPlayBypassed = engine.airPlayBypassed }
        if airPlayProcessingActive != engine.airPlayProcessingActive { airPlayProcessingActive = engine.airPlayProcessingActive }
        if airPlayPreparing != engine.airPlayPreparing { airPlayPreparing = engine.airPlayPreparing }
        if airPlayRecovering != engine.airPlayRecovering { airPlayRecovering = engine.airPlayRecovering }
        let now = Date()
        for app in updated where app.isPlaying { lastActive[app.bundleID] = now }
    }

    /// Process existence changes on workspace events, not on every playback
    /// edge. Keep this system lookup out of the audio synchronization loop.
    private func updateCompetingMixer() {
        let competitor = NSRunningApplication.runningApplications(withBundleIdentifier: "com.rogueamoeba.soundsource").first
        if competingMixer?.processIdentifier != competitor?.processIdentifier { competingMixer = competitor }
    }

    // MARK: SoundSource-style application list

    func isFavorite(_ bundleID: String) -> Bool { favorites.contains(bundleID) }

    func toggleFavorite(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if let index = favorites.firstIndex(of: bundleID) { favorites.remove(at: index) }
        else {
            favorites.append(bundleID)
            // A favourite is meant to be seen (Codex D04): starring a hidden app shows it again.
            if let hidden = hiddenApps.firstIndex(of: bundleID) {
                hiddenApps.remove(at: hidden)
                UserDefaults.standard.set(hiddenApps, forKey: "AOMAudioHiddenApps")
            }
        }
        UserDefaults.standard.set(favorites, forKey: "AOMAudioFavorites")
        if #available(macOS 14.2, *), isFavorite(bundleID) { AppAudioEngine.shared.addCustomApp(bundleID: bundleID) }
        refresh()
    }

    func isHidden(_ bundleID: String) -> Bool { hiddenApps.contains(bundleID) }

    /// Hiding also takes the app out of Favorites: a starred row that never shows makes no sense.
    func toggleHidden(_ bundleID: String) {
        guard !bundleID.isEmpty else { return }
        if let index = hiddenApps.firstIndex(of: bundleID) {
            hiddenApps.remove(at: index)
        } else {
            hiddenApps.append(bundleID)
            if isFavorite(bundleID) { toggleFavorite(bundleID) }
        }
        UserDefaults.standard.set(hiddenApps, forKey: "AOMAudioHiddenApps")
    }

    /// Splits apps into the shown pool and the hidden ones. A search shows
    /// matching hidden apps in the pool too, so nothing is unreachable.
    nonisolated static func partitionHidden(_ apps: [AppAudioState], hidden: Set<String>, query: String)
        -> (shown: [AppAudioState], hidden: [AppAudioState]) {
        if !query.isEmpty {
            return (apps.filter {
                $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query)
            }, [])
        }
        guard !hidden.isEmpty else { return (apps, []) }
        var shown: [AppAudioState] = [], hiddenRows: [AppAudioState] = []
        for app in apps {
            if hidden.contains(app.bundleID) { hiddenRows.append(app) }
            else { shown.append(app) }
        }
        return (shown, hiddenRows)
    }

    /// Recently played within 60 s, still playing, or carrying settings.
    func isActive(_ app: AppAudioState, now: Date = Date()) -> Bool {
        if app.isPlaying || app.tapped && app.peakLevel > 0 { return true }
        if let last = lastActive[app.bundleID], now.timeIntervalSince(last) < 60 { return true }
        return false
    }

    func hasCustomSettings(_ app: AppAudioState) -> Bool {
        abs(app.gain - 1) > 0.001 || app.muted || app.outputDeviceUID != nil || app.magicBoost ||
            app.overdrive > 1.0001 || app.balance != 0 || appEQEnabled(app.bundleID)
    }

    /// Favourites first (in their order), then apps playing or adjusted,
    /// then — only when asked — everything else that is running.
    /// Sample rows for `--aom-preview-sample-data` previews only; nil otherwise.
    static var previewSamples: [AppAudioState]? {
        guard PresetManager.isUIPreview,
              ProcessInfo.processInfo.arguments.contains("--aom-preview-sample-data") else { return nil }
        return [
            AppAudioState(pid: 0, name: "Music", bundleID: "com.apple.Music", gain: 0.8, muted: false, tapped: false,
                          magicBoost: true, isPlaying: true, processingStatus: "Processing · Magic Boost", processing: .applied("sample.speakers")),
            AppAudioState(pid: 0, name: "Safari", bundleID: "com.apple.Safari", gain: 1, muted: false, tapped: false,
                          overdrive: 1.5, isPlaying: true, processingStatus: "Processing · Overdrive 150%", processing: .applied("sample.headphones")),
            AppAudioState(pid: 0, name: "Zoom", bundleID: "us.zoom.xos", gain: 0.6, muted: true, tapped: false,
                          isPlaying: true, processingStatus: "Muted", processing: .applied("sample.speakers")),
            AppAudioState(pid: 0, name: "Spotify", bundleID: "com.spotify.client", gain: 0.45, muted: false, tapped: false,
                          isPlaying: true, processingStatus: "Connecting…", processing: .connecting),
            AppAudioState(pid: 0, name: "카카오톡", bundleID: "com.kakao.KakaoTalkMac", gain: 1, muted: false, tapped: false,
                          isPlaying: true, error: "Can't reach the output device"),
        ]
    }

    func listedApps(matching query: String = "") -> AudioMixerListing {
        let now = Date()
        return AudioMixerListing(apps: apps, favorites: favorites, hidden: Set(hiddenApps),
                                 showAll: showAllApps, query: query) {
            isActive($0, now: now) || hasCustomSettings($0)
        }
    }

    // MARK: Volume Overdrive and Timed Mute

    /// Pure: 0…4 split as "Set App Volume" does — volume up to 1, Volume
    /// Overdrive beyond it in 5 % steps.
    nonisolated static func volumeSplit(_ value: Double) -> (gain: Float, overdrive: Float) {
        let clamped = AOMVolumeScale.clamped(value)
        return (Float(min(clamped, 1)), Float(max(1, (clamped * 20).rounded() / 20)))
    }

    /// 7.1: the one entry for the 0–400 % track (mixer panel and Audio page).
    /// Changes are judged against what is stored, not the row's snapshot:
    /// the rows refresh on the next main-queue turn, so a quick 100 → 400 →
    /// 100 % drag compared 1 with a stale 1 and left 400 % saved (Codex audio
    /// review, reproduced). Returns the gain now in effect.
    @discardableResult
    func setVolume(_ value: Double, bundleID: String) -> Float {
        let split = Self.volumeSplit(value)
        guard #available(macOS 14.2, *) else { return split.gain }
        if abs(AppAudioEngine.storedGain(bundleID: bundleID) - split.gain) > 0.0005 {
            setGain(split.gain, bundleID: bundleID)
        }
        if abs(AppAudioPreferences.overdrive(bundleID: bundleID) - split.overdrive) > 0.001 {
            setOverdrive(split.overdrive, bundleID: bundleID)
        }
        return split.gain
    }

    func setOverdrive(_ value: Float, bundleID: String) {
        guard #available(macOS 14.2, *), AppAudioPreferences.setOverdrive(value, bundleID: bundleID) else { return }
        objectWillChange.send()
        AppAudioEngine.shared.updateEffects()
        requestReload()
    }

    // MARK: Balance

    /// Per-app stereo balance, -1 (left) … +1 (right); 0 removes the setting.
    func setBalance(_ value: Float, bundleID: String) {
        guard #available(macOS 14.2, *), AppAudioEngine.shared.setBalance(value, bundleID: bundleID) else { return }
        objectWillChange.send()
        requestReload()
    }

    /// Only a mute applied by this timer may be released by it. An extension
    /// gets a new ticket, so even an already enqueued callback is harmless.
    func timedMute(bundleID: String, seconds: TimeInterval) {
        guard #available(macOS 14.2, *), soundEnabled, !bundleID.isEmpty, seconds.isFinite, seconds > 0 else { return }
        let muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID))
        if muted && muteOwners[bundleID] == nil { return }
        if !muted && !toggleMute(bundleID: bundleID) { return }
        timedMutes[bundleID]?.cancel()
        let ticket = UUID()
        muteOwners[bundleID] = ticket
        timedMuteEnds[bundleID] = Date().addingTimeInterval(seconds)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.muteOwners[bundleID] == ticket else { return }
                self.cancelTimedMute(bundleID: bundleID)
            }
        }
        timedMutes[bundleID] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func discardTimedMute(_ bundleID: String) {
        guard muteOwners.removeValue(forKey: bundleID) != nil else { return }
        timedMutes.removeValue(forKey: bundleID)?.cancel()
        timedMuteEnds.removeValue(forKey: bundleID)
    }

    func cancelTimedMute(bundleID: String) {
        guard muteOwners[bundleID] != nil else { return }
        discardTimedMute(bundleID)
        // A timer owns the mute bit only, never the user's gain or overdrive.
        if UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID)) {
            _ = toggleMute(bundleID: bundleID)
        }
    }

    func refreshMeters() {
        guard #available(macOS 14.2, *) else { return }
        var levels: [pid_t: Float] = [:]
        for app in apps where app.tapped {
            let level = AppAudioEngine.shared.level(pid: app.pid)
            levels[app.pid] = (max(0, min(1, level)) * 100).rounded() / 100
        }
        if meters.levels != levels { meters.levels = levels }
    }

    func beginMetering() {
        meterClients += 1
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMeters() }
        }
        timer.tolerance = 0.02
        refreshTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func endMetering() {
        meterClients = max(0, meterClients - 1)
        guard meterClients == 0 else { return }
        refreshTimer?.invalidate(); refreshTimer = nil
        if !meters.levels.isEmpty { meters.levels = [:] }
    }

    func reconnect(pid: pid_t) {
        guard #available(macOS 14.2, *), pid > 0 else { return }
        AppAudioEngine.shared.retry(pid: pid)
        reloadApps()
    }
    func reconnectAll() {
        guard #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.retryAll()
        reloadApps()
    }

    func quitCompetingMixer() {
        guard let app = competingMixer else { return }
        guard app.terminate() else { lastError = "SoundSource could not quit. Turn off its audio processing before reconnecting AOM."; return }
        Task { @MainActor in
            for _ in 0..<20 {
                if app.isTerminated { reconnectAll(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
            lastError = "SoundSource is still running. Finish quitting it, then reconnect audio."
        }
    }

    func perform(_ action: TriggerAction) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        if action.actionType == .toggleMuteAllApps {
            for id in Array(muteOwners.keys) { cancelTimedMute(bundleID: id) }
            if let saved = muteSnapshot {
                for (bundle, muted) in saved { UserDefaults.standard.set(muted, forKey: AOMDefaultsKey.audioMute(bundle)) }
                muteSnapshot = nil
            } else {
                let currentApps = AppAudioEngine.shared.runningAudioApps()
                muteSnapshot = Dictionary(currentApps.filter { !$0.bundleID.isEmpty }.map { ($0.bundleID, $0.muted) }, uniquingKeysWith: { first, _ in first })
                for bundle in muteSnapshot?.keys ?? Dictionary<String, Bool>().keys {
                    UserDefaults.standard.set(true, forKey: AOMDefaultsKey.audioMute(bundle))
                }
            }
            refresh()
            return lastError == nil
        }
        let specified = action.parameters.targetApplicationBundleID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let bundleID = specified.isEmpty ? NSWorkspace.shared.frontmostApplication?.bundleIdentifier : specified,
              !bundleID.isEmpty, bundleID != Bundle.main.bundleIdentifier else { return false }
        let engine = AppAudioEngine.shared
        engine.addCustomApp(bundleID: bundleID)
        let defaults = UserDefaults.standard
        let muteKey = AOMDefaultsKey.audioMute(bundleID)
        switch action.actionType {
        case .setAppVolume:
            let value = action.parameters.levelPercent ?? 100
            guard value.isFinite, (0...400).contains(value) else { return false }
            // Up to 100 % is volume; above is Volume Overdrive (SoundSource).
            _ = AppAudioPreferences.setGain(Float(min(value, 100) / 100), bundleID: bundleID)
            _ = AppAudioPreferences.setOverdrive(Float(max(value, 100) / 100), bundleID: bundleID)
            engine.updateEffects()
        case .setAppAudioOutput:
            let uid = action.parameters.audioOutputUID ?? ""
            engine.setRoute(uid: uid.isEmpty ? nil : uid, bundleID: bundleID)
        default:
            discardTimedMute(bundleID)
            defaults.set(!defaults.bool(forKey: muteKey), forKey: muteKey)
        }
        for app in engine.runningAudioApps() where app.bundleID == bundleID && app.pid > 0 {
            if !engine.setGain(AppAudioEngine.storedGain(bundleID: bundleID), muted: defaults.bool(forKey: muteKey), pid: app.pid) {
                reloadApps(); return false
            }
        }
        refresh()
        return !apps.contains { $0.bundleID == bundleID && $0.error != nil }
    }

    func start() { refresh() }

    /// Applies app effects and the shared output effects without resetting playback.
    func applyEQ() {
        guard #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.updateEffects()
        requestReload()
    }

    func appEQGains(_ bundleID: String) -> [Float] {
        let values = UserDefaults.standard.array(forKey: "AOMAudioAppEQGains_\(bundleID)") as? [Double] ?? []
        return AudioEQ(gains: values.map(Float.init)).gains
    }
    func appEQEnabled(_ bundleID: String) -> Bool {
        UserDefaults.standard.bool(forKey: "AOMAudioAppEQEnabled_\(bundleID)")
    }
    func appEQPreset(_ bundleID: String) -> String {
        UserDefaults.standard.string(forKey: "AOMAudioAppEQPreset_\(bundleID)") ?? "Flat"
    }
    func setAppEQEnabled(_ enabled: Bool, bundleID: String) {
        objectWillChange.send()
        UserDefaults.standard.set(enabled, forKey: "AOMAudioAppEQEnabled_\(bundleID)")
        applyEQ()
    }
    func setAppEQPreset(_ preset: String, bundleID: String) {
        guard let gains = AudioEQ.presets[preset] else { return }
        saveAppEQ(gains, preset: preset, bundleID: bundleID)
    }
    func setAppBand(_ index: Int, gain: Float, bundleID: String) {
        guard (0..<10).contains(index), gain.isFinite else { return }
        var gains = appEQGains(bundleID)
        gains[index] = min(12, max(-12, gain))
        saveAppEQ(gains, preset: "Custom", bundleID: bundleID)
    }
    private func saveAppEQ(_ gains: [Float], preset: String, bundleID: String) {
        objectWillChange.send()
        let d = UserDefaults.standard
        d.set(gains.map(Double.init), forKey: "AOMAudioAppEQGains_\(bundleID)")
        d.set(preset, forKey: "AOMAudioAppEQPreset_\(bundleID)")
        d.set(true, forKey: "AOMAudioAppEQEnabled_\(bundleID)")
        applyEQ()
    }

    func setBand(_ index: Int, gain: Float) {
        guard (0..<10).contains(index), gain.isFinite else { return }
        eqGains[index] = min(max(gain, -12), 12)
        eqPreset = "Custom"
    }

    func showPanel() {
        guard panel == nil else { panel?.orderFront(nil); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
                            styleMask: [.titled, .nonactivatingPanel, .closable, .resizable],
                            backing: .buffered, defer: false)
        panel.minSize = NSSize(width: 520, height: 620)
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: AppAudioMixerView(service: self))
        if let screen = NSScreen.underPointer {
            let size = CGSize(width: 640, height: 700)
            let frame = NSRect(origin: screen.visibleFrame.origin, size: size)
                .offsetBy(dx: screen.visibleFrame.width - size.width - 24,
                          dy: (screen.visibleFrame.height - size.height) / 2)
            panel.setFrame(frame, display: false)
        }
        self.panel = panel
        isShowing = true
        panel.orderFrontRegardless()
        refresh()
        beginMetering()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isShowing, event.keyCode == 53,
                  let panel = self.panel, event.window === panel else { return event }
            self.hide()
            return nil
        }
    }

    func windowWillClose(_ notification: Notification) { hide() }

    func hide() {
        if isShowing { endMetering() }
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        panel?.orderOut(nil)
        panel = nil
        isShowing = false
    }

    /// Keep the intended app identity even when rows refresh during a drag.
    func setGain(_ gain: Float, bundleID: String) {
        guard #available(macOS 14.2, *), bundleID != Bundle.main.bundleIdentifier,
              AppAudioPreferences.setGain(gain, bundleID: bundleID) else { return }
        AppAudioEngine.shared.refreshGainAndMute(bundleID: bundleID)
        requestReload()
    }

    @discardableResult
    func toggleMute(bundleID: String) -> Bool {
        guard #available(macOS 14.2, *), bundleID != Bundle.main.bundleIdentifier,
              AppAudioPreferences.toggleMute(bundleID: bundleID) != nil else { return false }
        discardTimedMute(bundleID)
        AppAudioEngine.shared.refreshGainAndMute(bundleID: bundleID)
        reloadApps()
        return true
    }

    /// Audit action: toggle the frontmost app's audio mute.
    func toggleMuteFront() {
        guard isSupported, let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        _ = toggleMute(bundleID: bundleID)
    }

    func setOutputRoute(uid: String?, bundleID: String) {
        guard #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.setRoute(uid: uid, bundleID: bundleID)
        refresh()
    }

    func toggleMagicBoost(bundleID: String) {
        guard #available(macOS 14.2, *) else { return }
        let current = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID))
        AppAudioEngine.shared.setMagicBoost(!current, bundleID: bundleID)
        refresh()
    }

    /// Back to SoundSource's defaults for one app: volume 100 %, no Volume
    /// Overdrive, balance centred, Magic Boost and the app's equalizer off.
    /// The output route stays (it's where, not how, the app plays).
    func resetEffects(bundleID: String, magicBoost: Bool) {
        guard !bundleID.isEmpty else { return }
        setGain(1, bundleID: bundleID)
        setOverdrive(1, bundleID: bundleID)
        setBalance(0, bundleID: bundleID)
        if magicBoost { toggleMagicBoost(bundleID: bundleID) }
        setAppEQEnabled(false, bundleID: bundleID)
    }

    func addCustomApp(url: URL) {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
        if #available(macOS 14.2, *) {
            AppAudioEngine.shared.addCustomApp(bundleID: bundleID)
            refresh()
        }
    }
}

@MainActor
final class AppAudioMeters: ObservableObject {
    @Published var levels: [pid_t: Float] = [:]
}

struct AppAudioLevelMeter: View {
    /// The meter's longest length under an app's name (no design token covers it).
    static let maxWidth: CGFloat = 100

    let pid: pid_t
    @ObservedObject private var meters = AppAudioMixerService.shared.meters
    var body: some View {
        // 7.0: SoundSource's segmented peak meter (12 cells, amber, then red).
        let level = meters.levels[pid] ?? 0
        AOMPeakMeterView(level: Double(level))
            .frame(width: 60, height: 8)
            .frame(maxWidth: Self.maxWidth, alignment: .leading)
            .accessibilityElement()
            .accessibilityLabel("Application audio level")
            .accessibilityValue("\(Int((level * 100).rounded())) percent")
    }
}

private struct AppAudioMixerView: View {
    @ObservedObject var service: AppAudioMixerService
    /// Natural height of the output and effect controls. They keep the top of
    /// the panel and scroll only when the panel is too short for them and the
    /// app list's minimum together.
    @State private var controlsHeight: CGFloat = 0
    @AppStorage("AOMAudioMixerShowsOutputEffects") private var showsOutputEffects = false
    @State private var filter = ""
    /// The filter takes focus only when clicked (HIG Focus: don't move focus
    /// without people's interaction), not when the panel opens.
    @FocusState private var filterFocused: Bool
    private static let appListMinimum = AOMSize.rowStandard * 5

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("App Audio").font(AOMFont.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                if service.isSupported {
                    // The title beside it names the switch; VoiceOver hears the page's words.
                    Toggle("App audio", isOn: $service.soundEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help(service.soundEnabled ? "Turn off app audio processing" : "Turn on app audio processing")
                        .accessibilityLabel("App audio processing")
                }
                Button { service.hide() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(AOMColor.textSecondary) }
                    .buttonStyle(.plain)
                    .help("Close the mixer")
                    .accessibilityLabel("Close mixer")
            }
            .padding(AOMSpace.x3)
            if !service.soundEnabled {
                // Off is a state, in the Audio page's words, with one way back.
                AOMEmptyState("App audio is off", systemImage: "speaker.slash",
                              message: "Apps play directly. Your app and effect settings are kept.") {
                    Button("Turn On App Audio") { service.soundEnabled = true }
                        .aomPrimaryButton()
                }
            } else {
                ScrollView {
                    controls
                        .background(GeometryReader { proxy in
                            Color.clear.preference(key: MixerControlsHeightKey.self, value: proxy.size.height)
                        })
                }
                .frame(maxHeight: controlsHeight > 0 ? controlsHeight : nil)
                .layoutPriority(1)
                .onPreferenceChange(MixerControlsHeightKey.self) { controlsHeight = $0 }
                Divider()
                appList
                    .frame(minHeight: Self.appListMinimum)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if let competitor = service.competingMixer {
                AOMNotice(.warning, "SoundSource is also changing app audio",
                          detail: "Two per-app mixers on the same audio fight each other. Quit \(competitor.localizedName ?? "SoundSource") to use AOM's, or turn App Audio off.") {
                    Button("Quit SoundSource") { service.quitCompetingMixer() }
                }
                .padding(AOMSpace.x3)
            }
            if let error = service.lastError {
                AOMNotice(.error, "Some app audio isn't processed", detail: error) {
                    Button("Reconnect Audio") { service.reconnectAll() }
                }
                .padding(AOMSpace.x3)
            }
            MixerOutputSection(isVisible: service.isShowing)
            // SoundSource keeps the output's effects folded under the output
            // so the applications get the room; 3.4 does the same.
            Button {
                withAnimation(AOMMotion.standard) { showsOutputEffects.toggle() }
            } label: {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(showsOutputEffects ? 90 : 0))
                        .foregroundStyle(AOMColor.textSecondary)
                    Text("Output effects").font(AOMFont.headline)
                    Text(outputEffectsSummary).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, AOMSpace.x3)
                .frame(minHeight: AOMSize.rowStandard)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Output effects")
            .accessibilityValue(showsOutputEffects ? "Expanded" : "Collapsed")
            .help("HomePod and AirPlay effects, EQ and an Audio Unit for this output")
            if showsOutputEffects {
                Divider()
                AirPlayProcessingControls(service: service)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
                Divider()
                MasterBoostControls(service: service)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
                Divider()
                EQSection(service: service)
                // Per-output curves and the Audio Unit effect follow the equalizer.
                Divider()
                HeadphoneEQCard(style: .panel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
                Divider()
                AudioUnitEffectCard(style: .panel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
            }
        }
    }

    private var outputEffectsSummary: String {
        var on: [String] = []
        if service.allAppsBoostEnabled { on.append("Magic Boost") }
        if service.eqEnabled { on.append("EQ \(service.eqPreset)") }
        if service.airPlayProcessingActive { on.append("HomePod") }
        return on.isEmpty ? "None on" : AOMMeta.phrase(on)
    }

    // MARK: Applications (SoundSource: favourites, then what played recently)

    @ViewBuilder private var appList: some View {
        let lists = service.listedApps(matching: filter)
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Text("Applications").font(AOMFont.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                TextField("Filter", text: $filter)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(maxWidth: 160)
                    .focused($filterFocused)
                    .onAppear { DispatchQueue.main.async { filterFocused = false } }
                    .accessibilityLabel("Filter applications")
                Toggle("Show All", isOn: $service.showAllApps)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Also list open apps that haven't played audio in the last minute")
                Button { addApp() } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Add an app that isn't open, to set it up before it plays")
                    .accessibilityLabel("Add App")
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
            if lists.count == 0 {
                AOMEmptyState(!service.isSupported ? "Per-app audio isn't available"
                                : filter.isEmpty ? "No app is playing audio" : "No app matches “\(filter)”",
                              systemImage: "waveform",
                              message: !service.isSupported ? "Per-app audio needs macOS 14.2 or newer."
                                : "Apps appear here while they play and for a minute after. Show All lists every open app.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        group("Favorites", lists.favorites)
                        group(lists.favorites.isEmpty ? nil : "Recently Active", lists.active)
                        group("Other Apps", lists.other)
                        group("Hidden", lists.hidden)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func group(_ title: String?, _ apps: [AppAudioState]) -> some View {
        if !apps.isEmpty {
            if let title {
                Text(title)
                    .aomText(AOMFont.caption.weight(.semibold), AOMColor.textSecondary)
                    .padding(.horizontal, AOMSpace.x3)
                    .padding(.top, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x0_5)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(apps) { app in
                MixerAppRow(service: service, app: app)
                if app.id != apps.last?.id { AOMRowDivider(inset: AOMSpace.rowSymbolInset, trailingInset: 0) }
            }
        }
    }

    private func addApp() {
        let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"),
                                       message: "Choose an app to set up its volume, boost and output before it plays.", prompt: "Add")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.addCustomApp(url: url)
    }
}

/// The mixer panel's measured control height (see `AppAudioMixerView`).
private struct MixerControlsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Output Magic Boost, as in SoundSource: one switch, no strength levels.
/// It listens 12 ms ahead to raise quiet passages without overdriving loud
/// ones; app boosts run first and are independent.
struct MasterBoostControls: View {
    @ObservedObject var service: AppAudioMixerService

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Toggle(isOn: $service.allAppsBoostEnabled) {
                    Label("Magic Boost", systemImage: "sparkles")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(AOMColor.indigo)
                .accessibilityLabel("Magic Boost for the output")
                .help("Raise quiet passages without overdriving loud ones")
                Text(service.allAppsBoostEnabled
                     ? "Listening ahead on each output to lift quiet passages without distortion."
                     : "Lifts quiet passages on every output without overdriving loud audio.")
                    .aomText(AOMFont.caption, AOMColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The output's preset, under its switch and off with it.
            AudioBoostPresetPicker(bundleID: nil)
                .disabled(!service.allAppsBoostEnabled)
        }
        .disabled(!service.isSupported)
    }
}

/// Master surface: the current output device, its volume and mute — the
/// SoundSource header row. Uses AudioOutputService, which exists on every
/// supported macOS version (no 14.2 gate).
struct MixerOutputSection: View {
    // This mixer lives in an NSHostingView/nonactivating NSPanel, outside a
    // SwiftUI Scene. Its explicit visibility is authoritative, not scenePhase.
    var isVisible = true
    @State private var devices: [AudioOutputDevice] = []
    @State private var volume: Double = 50
    @State private var muted = false
    @State private var isSwitchingOutput = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Output").aomSectionCaps()
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                Picker("Output device", selection: Binding(
                    get: { currentUID },
                    set: { uid in
                        // This picker drives the machine-wide default output, and
                        // SwiftUI re-syncs a picker on its own whenever its items
                        // change. AirPlay reconnects with a fresh UID, which made
                        // the control snap to it and push every other app's audio
                        // onto AirPlay — the video-stalling default that survives
                        // quitting AOM. Only a real user choice may act.
                        guard !isSwitchingOutput, uid != currentUID, !uid.isEmpty,
                              let device = devices.first(where: { $0.uid == uid }) else { return }
                        isSwitchingOutput = true
                        AudioOutputService.shared.select(name: device.name, uid: device.uid, completion: { _ in
                            isSwitchingOutput = false
                            refresh()
                        })
                    })) {
                    ForEach(devices) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                // Capped like the Headphone EQ pickers below; long names truncate.
                .frame(maxWidth: AOMSize.tileMin)
            }
            HStack(spacing: AOMSpace.x2) {
                Button {
                    AudioOutputService.shared.adjustVolume(percentagePoints: -5, completion: { _ in refresh() })
                } label: { Image(systemName: "speaker.minus") }
                    .buttonStyle(.plain)
                    .help("Volume down 5%")
                    .accessibilityLabel("Volume down")
                Slider(value: Binding(get: { volume }, set: { newValue in
                    volume = newValue
                    AudioOutputService.shared.setVolume(percent: newValue, completion: { _ in })
                }), in: 0...100, step: 1)
                    .controlSize(.small)
                    .accessibilityLabel("Output volume")
                    .accessibilityValue("\(Int(volume)) percent")
                Button {
                    AudioOutputService.shared.adjustVolume(percentagePoints: 5, completion: { _ in refresh() })
                } label: { Image(systemName: "speaker.plus") }
                    .buttonStyle(.plain)
                    .help("Volume up 5%")
                    .accessibilityLabel("Volume up")
                Text("\(Int(volume))%")
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textSecondary)
                    .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.bottom, AOMSpace.x3)
        .task(id: isVisible) {
            guard isVisible else { return }
            refresh()
            do {
                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    try Task.checkCancellation()
                    refresh()
                }
            } catch { /* Hidden or inactive audio controls stop polling hardware. */ }
        }
    }

    private var currentUID: String {
        guard let id = AudioOutputService.currentDeviceID(),
              let current = devices.first(where: { $0.id == id }) else { return "" }
        return current.uid
    }

    private func refresh() {
        devices = AudioOutputService.devices()
        volume = Double(AudioOutputService.currentVolume() ?? 0.5) * 100
        muted = false
    }
}

/// SoundSource-style 10-band EQ: vertical sliders, presets, on/off.
struct EQSection: View {
    @ObservedObject var service: AppAudioMixerService

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Text("Equalizer").aomSectionCaps()
                    .accessibilityAddTraits(.isHeader)
                // A switch like the panel's other on/off controls; the
                // heading beside it is its visible label.
                Toggle("Equalizer", isOn: $service.eqEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Applies to every app you've adjusted")
                Spacer(minLength: AOMSpace.x2)
                Picker("Equalizer preset", selection: $service.eqPreset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.eqPreset == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
            }
            AudioEqualizerControls(gains: service.eqGains, enabled: service.eqEnabled) {
                service.setBand($0, gain: $1)
            }
        }
        .padding(AOMSpace.x3)
    }
}

/// One application in the mixer panel, SoundSource-style: icon and name with
/// its live level, mute, volume (up to 100 %, Volume Overdrive beyond in the
/// effects), Magic Boost, the output it plays to, and its effects (Volume
/// Overdrive, balance, equalizer, Magic Boost preset, timed mute) folded
/// under the chevron. Every control calls what the Audio page calls, so
/// the two always agree.
struct MixerAppRow: View {
    @ObservedObject var service: AppAudioMixerService
    let app: AppAudioState
    @State private var gain: Float
    @State private var balance: Float
    @State private var expanded = false

    init(service: AppAudioMixerService, app: AppAudioState) {
        self.service = service
        self.app = app
        _gain = State(initialValue: min(max(app.gain, 0), 1))
        _balance = State(initialValue: AudioBalance.clamp(app.balance))
    }

    private var hasBundle: Bool { !app.bundleID.isEmpty && !app.bundleID.hasPrefix("pid-") }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                icon
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    HStack(spacing: AOMSpace.x1) {
                        Text(app.name).font(AOMFont.callout.weight(.medium)).lineLimit(1)
                        if service.isFavorite(app.bundleID) {
                            Image(systemName: "star.fill").imageScale(.small).foregroundStyle(AOMColor.warning)
                                .accessibilityLabel("Favorite")
                        }
                        if let ends = service.timedMuteEnds[app.bundleID] {
                            Text("muted until \(ends.formatted(date: .omitted, time: .shortened))")
                                .font(AOMFont.caption).foregroundStyle(AOMColor.warningText).lineLimit(1)
                        }
                    }
                    activityLine
                }
                .frame(minWidth: 110, alignment: .leading)
                .layoutPriority(1)
                Spacer(minLength: AOMSpace.x1)
                Button { service.toggleMute(bundleID: app.bundleID) } label: {
                    Image(systemName: app.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(app.muted ? AOMColor.danger : AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasBundle)
                .help(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
                .accessibilityLabel(app.muted ? "Unmute \(app.name)" : "Mute \(app.name)")
                // 7.0: one track for 0–400 % (SoundSource): volume up to the
                // 100 % detent, Volume Overdrive in amber beyond it.
                AOMOverdriveSlider(value: Binding(get: { Double(gain) * Double(app.overdrive) }, set: { newValue in
                    setCombinedVolume(newValue)
                }), isMuted: app.muted)
                    .frame(width: 150, height: 18)
                    .disabled(!hasBundle)
                    .opacity(hasBundle ? 1 : 0.5)
                    .accessibilityLabel("Volume for \(app.name)")
                Text("\(Int((gain * app.overdrive * 100).rounded()))%")
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(app.overdrive > 1.0001 ? AOMCraftColor.overdriveAmber : AOMColor.textSecondary)
                    .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
                    .help(app.overdrive > 1.0001 ? "Volume Overdrive \(Int((app.overdrive * 100).rounded()))%" : "Volume")
                    .accessibilityHidden(true)
                Button { service.toggleMagicBoost(bundleID: app.bundleID) } label: {
                    Image(systemName: app.magicBoost ? "sparkles" : "sparkle")
                        .foregroundStyle(app.magicBoost ? AOMColor.indigo : AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasBundle)
                .help(app.magicBoost ? "Turn off Magic Boost for \(app.name)" : "Magic Boost: lift quiet passages of \(app.name)")
                .accessibilityLabel("Magic Boost for \(app.name)")
                .accessibilityValue(app.magicBoost ? "On" : "Off")
                outputMenu
                Button { withAnimation(AOMCraftMotion.resolve(AOMCraftMotion.inlineFold, reduceMotion: AOMMotion.systemReduceMotion)) { expanded.toggle() } } label: {
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(AOMColor.textSecondary)
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasBundle)
                .help(expanded ? "Hide effects" : "Effects: Volume Overdrive, balance, equalizer, timed mute")
                .accessibilityLabel("Effects for \(app.name)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x1)
            .frame(minHeight: AOMSize.rowDetail)
            .contentShape(Rectangle())
            // 7.0: the row's fill answers the pointer in 80 ms; nothing moves.
            .aomCalmHover(radius: AOMCraftRadius.row)
            .contextMenu { contextMenu }
            if expanded { effects }
        }
        .onChange(of: app.gain) { _, value in gain = min(max(value, 0), 1) }
        .onChange(of: app.balance) { _, value in balance = AudioBalance.clamp(value) }
    }

    /// 0…4: up to 1 is the app's volume, above it Volume Overdrive (as the
    /// "Set App Volume" action splits it), in 5 % steps for the effect.
    private func setCombinedVolume(_ value: Double) {
        gain = service.setVolume(value, bundleID: app.bundleID)
    }

    @ViewBuilder private var icon: some View {
        if let image = app.icon {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                .frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow)
                .opacity(app.isPlaying || app.tapped ? 1 : 0.6)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app.dashed").frame(width: AOMIcon.identityRow, height: AOMIcon.identityRow).accessibilityHidden(true)
        }
    }

    /// The live level while AOM processes the app; otherwise what it's doing
    /// (SoundSource's outlined meter for "made noise in the last minute").
    @ViewBuilder private var activityLine: some View {
        if app.tapped {
            AppAudioLevelMeter(pid: app.pid)
        } else if let error = app.error {
            // 7.36 (Codex Audio P1): the whole reason, without the pointer.
            Text(error).font(AOMFont.caption).foregroundStyle(AOMColor.warningText).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true).help(error)
        } else if app.isPlaying {
            Label("Playing", systemImage: "waveform").font(AOMFont.caption).foregroundStyle(AOMColor.successText)
        } else if app.pid <= 0 {
            Text("Not open, settings kept").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        } else if service.isActive(app) {
            Capsule().strokeBorder(AOMColor.textTertiary, lineWidth: 1)
                .frame(width: AppAudioLevelMeter.maxWidth, height: 5)
                .help("Played in the last minute")
                .accessibilityLabel("Played in the last minute")
        } else {
            Text("Silent").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }

    // MARK: Output (SoundSource: per-app output redirection)

    private var routeName: String {
        guard let uid = app.outputDeviceUID else { return "System Output" }
        return AudioOutputService.devices().first(where: { $0.uid == uid })?.name ?? "Disconnected device"
    }

    /// AirPlay outputs take one app only through AOM's buffered HomePod
    /// sender; with HomePod / AirPlay effects off they can't be chosen here
    /// (the app would silently stay on the Mac's output).
    private var outputMenu: some View {
        let devices = AudioOutputService.devices()
        let current = app.outputDeviceUID
        return Menu {
            Toggle("System Output (Follows the Mac)", isOn: Binding(get: { current == nil }, set: { on in
                if on, current != nil { service.setOutputRoute(uid: nil, bundleID: app.bundleID) }
            }))
            if let current, !devices.contains(where: { $0.uid == current }) {
                Text("Chosen output is disconnected; using System Output")
            }
            Divider()
            ForEach(devices) { device in
                let airPlay = AudioOutputRestore.transportType(of: device.id) == kAudioDeviceTransportTypeAirPlay
                Toggle(device.name, isOn: Binding(get: { current == device.uid }, set: { on in
                    if on, current != device.uid { service.setOutputRoute(uid: device.uid, bundleID: app.bundleID) }
                }))
                .disabled(airPlay && !service.airPlayProcessingEnabled)
            }
            if !service.airPlayProcessingEnabled, devices.contains(where: { AudioOutputRestore.transportType(of: $0.id) == kAudioDeviceTransportTypeAirPlay }) {
                Divider()
                Text("AirPlay needs HomePod / AirPlay effects (Output effects)")
            }
        } label: {
            Image(systemName: current == nil ? "hifispeaker" : "hifispeaker.fill")
                .foregroundStyle(current == nil ? AOMColor.textSecondary : AOMColor.accent)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
        .disabled(!hasBundle)
        .help("Plays to: \(routeName)")
        .accessibilityLabel("Output for \(app.name)")
        .accessibilityValue(routeName)
    }

    // MARK: Effects

    private var effects: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            effectRow("Volume Overdrive") {
                Slider(value: Binding(get: { Double(app.overdrive) },
                                      set: { service.setOverdrive(Float($0), bundleID: app.bundleID) }),
                       in: 1...Double(AudioVolumeOverdrive.maximum), step: 0.05)
                    .controlSize(.small)
                    .frame(width: AOMRowControlMetrics.sliderWidth)
                    .accessibilityLabel("Volume Overdrive for \(app.name)")
                    .accessibilityValue("\(Int((app.overdrive * 100).rounded())) percent")
                    .help("Up to 400%, limited so loud audio never clips")
                Text("\(Int((app.overdrive * 100).rounded()))%")
                    .font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
            }
            effectRow("Balance") {
                Text("L").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                Slider(value: Binding(get: { Double(balance) }, set: { newValue in
                    balance = AudioBalance.stepped(Float(newValue))
                    service.setBalance(balance, bundleID: app.bundleID)
                }), in: -1...1, step: 0.01)
                    .controlSize(.small)
                    .frame(width: AOMRowControlMetrics.sliderWidth)
                    .accessibilityLabel("Balance for \(app.name)")
                    .accessibilityValue(AudioBalance.spokenValue(balance))
                Text("R").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                Button("Center") { balance = 0; service.setBalance(0, bundleID: app.bundleID) }
                    .controlSize(.small)
                    .disabled(balance == 0)
            }
            effectRow("Magic Boost") {
                Toggle("Magic Boost for \(app.name)", isOn: Binding(get: { app.magicBoost },
                                                                   set: { _ in service.toggleMagicBoost(bundleID: app.bundleID) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                AudioBoostPresetPicker(bundleID: app.bundleID, style: .menu)
                    .disabled(!app.magicBoost)
            }
            effectRow("Equalizer") {
                Toggle("Equalizer for \(app.name)", isOn: Binding(get: { service.appEQEnabled(app.bundleID) },
                                                                  set: { service.setAppEQEnabled($0, bundleID: app.bundleID) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                Picker("Equalizer preset for \(app.name)", selection: Binding(
                    get: { service.appEQPreset(app.bundleID) },
                    set: { service.setAppEQPreset($0, bundleID: app.bundleID) })) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.appEQPreset(app.bundleID) == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
                .disabled(!service.appEQEnabled(app.bundleID))
            }
            HStack(spacing: AOMSpace.x2) {
                Menu("Timed Mute") { timedMuteItems }
                    .controlSize(.small).fixedSize()
                Button(service.isFavorite(app.bundleID) ? "Unfavorite" : "Favorite",
                       systemImage: service.isFavorite(app.bundleID) ? "star.fill" : "star") {
                    service.toggleFavorite(app.bundleID)
                }
                .controlSize(.small)
                Spacer(minLength: AOMSpace.x2)
                Button("Reset") { resetEffects() }
                    .controlSize(.small)
                    .help("Volume 100%, no overdrive, balance centered, Magic Boost and equalizer off")
            }
            if let error = app.error {
                HStack(spacing: AOMSpace.x2) {
                    Label(error, systemImage: "exclamationmark.triangle").font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                    Spacer(minLength: AOMSpace.x2)
                    Button("Reconnect") { service.reconnect(pid: app.pid) }.controlSize(.small)
                        .disabled(app.pid <= 0 || !service.soundEnabled)
                }
            }
        }
        .padding(.leading, AOMSpace.rowSymbolInset)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.bottom, AOMSpace.x3)
    }

    private func effectRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text(title)
                .aomText(AOMFont.caption, AOMColor.textSecondary)
                .frame(width: 112, alignment: .leading)
                .accessibilityHidden(true)
            content()
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var timedMuteItems: some View {
        Button("30 Seconds") { service.timedMute(bundleID: app.bundleID, seconds: 30) }
        Button("1 Minute") { service.timedMute(bundleID: app.bundleID, seconds: 60) }
        Button("2 Minutes") { service.timedMute(bundleID: app.bundleID, seconds: 120) }
        Button("5 Minutes") { service.timedMute(bundleID: app.bundleID, seconds: 300) }
        if service.timedMuteEnds[app.bundleID] != nil {
            Divider()
            Button("End Timed Mute") { service.cancelTimedMute(bundleID: app.bundleID) }
        }
    }

    @ViewBuilder private var contextMenu: some View {
        Button(app.muted ? "Unmute" : "Mute") { service.toggleMute(bundleID: app.bundleID) }
        Menu("Timed Mute") { timedMuteItems }
        Button(service.isFavorite(app.bundleID) ? "Remove from Favorites" : "Add to Favorites") {
            service.toggleFavorite(app.bundleID)
        }
        Button(service.isHidden(app.bundleID) ? "Show in List" : "Hide from List") {
            service.toggleHidden(app.bundleID)
        }
        Divider()
        Button("Reset Effects") { resetEffects() }
        Button("Reconnect") { service.reconnect(pid: app.pid) }.disabled(app.pid <= 0 || !service.soundEnabled)
    }

    private func resetEffects() {
        gain = 1
        balance = 0
        service.resetEffects(bundleID: app.bundleID, magicBoost: app.magicBoost)
    }
}

/// Controls describe audible behavior; transport mechanics stay out of the UI.
/// The mixer panel shows a labelled switch over its status line; the Audio
/// page passes its label column's width (`labelWidth`) so the name sits in
/// that column and the status lines up under the switch.
struct AirPlayProcessingControls: View {
    @ObservedObject var service: AppAudioMixerService
    /// The Audio page's label column; nil in the mixer panel.
    var labelWidth: CGFloat?

    var body: some View {
        if let labelWidth {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x3) {
                    Text("HomePod effects")
                        .aomText(AOMFont.caption, AOMColor.textSecondary)
                        .lineLimit(1)
                        .frame(width: labelWidth, alignment: .leading)
                        .accessibilityHidden(true)
                    toggle.labelsHidden()
                    Spacer(minLength: 0)
                }
                stableDynamicsToggle
                    .padding(.leading, labelWidth + AOMSpace.x3)
                status
                    .padding(.leading, labelWidth + AOMSpace.x3)
            }
        } else {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                toggle
                stableDynamicsToggle
                status
            }
        }
    }

    private var toggle: some View {
        Toggle("HomePod / AirPlay effects", isOn: $service.airPlayProcessingEnabled)
            .toggleStyle(.switch).controlSize(.small)
            .disabled(!service.soundEnabled)
    }

    /// 7.3.1 (audit AUD-03): the setting drives SharedOutputRenderer's
    /// queued AirPlay path only. The direct path (the default since 6.5)
    /// never reads it, so the switch is shown only when the queued path is in use.
    private var usesQueuedAirPlay: Bool { !AirPlayDirectStream.isEnabled() }

    @ViewBuilder
    private var stableDynamicsToggle: some View {
        if usesQueuedAirPlay {
            Toggle("Stable AirPlay dynamics (reduce crackling)", isOn: $service.stableAirPlayDynamics)
                .toggleStyle(.switch).controlSize(.small)
                .disabled(!service.soundEnabled || !service.airPlayProcessingEnabled)
        }
    }

    private var status: some View {
        Group {
            if !service.soundEnabled {
                Text("Audio processing off — settings saved")
            } else if service.airPlayPreparing {
                Label("Connecting; the current audio continues", systemImage: "airplay.audio")
            } else if service.airPlayProcessingActive {
                Label(service.stableAirPlayDynamics && usesQueuedAirPlay
                      ? "App volume and EQ → HomePod; output-wide Magic Boost bypassed for stability"
                      : "App volume, EQ and boost → HomePod", systemImage: "airplay.audio")
            } else {
                Text(service.airPlayProcessingEnabled
                     ? "Apply app volume, EQ and boost to Mac audio sent to HomePod. Buffered playback adds latency."
                     : (UserDefaults.standard.string(forKey: "AOMAudioAirPlaySafetyReason")
                        ?? "Direct playback: effects and app volume are bypassed on AirPlay."))
            }
        }
        .aomText(AOMFont.caption, AOMColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}
