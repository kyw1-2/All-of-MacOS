import AOMCore
import AppKit
import CoreAudio
import Combine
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

enum AudioMixerScope: String, CaseIterable, Identifiable, Hashable {
    case mix, recent, all
    static let recentSeconds: TimeInterval = 60
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mix: "Mix"
        case .recent: "Recent"
        case .all: "All Apps"
        }
    }

    var detail: String {
        switch self {
        case .mix: "Recent apps and saved mixes"
        case .recent: "The last 60 seconds, plus favorites and apps that need attention"
        case .all: "All running apps, including hidden apps"
        }
    }

    static func stored(_ defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: "AOMAudioMixerScope").flatMap(Self.init(rawValue:)) ??
            (defaults.bool(forKey: "AOMAudioShowAllApps") ? .all : .mix)
    }

    static func isRecent(last: TimeInterval, now: TimeInterval) -> Bool {
        let age = now - last
        return age >= 0 && age < recentSeconds
    }

    /// Listing scope never changes the engine, route or mute state.
    func keeps(_ app: AppAudioState, recent: Bool, configured: @autoclosure () -> Bool, selected: Bool) -> Bool {
        if app.isPlaying || recent || selected || app.muted || app.error != nil { return true }
        switch app.processing {
        case .error, .reconnecting, .connecting, .overloaded: return true
        default: return self != .recent && configured()
        }
    }
}

struct AudioMixerScopePicker: View {
    @Binding var scope: AudioMixerScope
    var body: some View {
        AOMPopUp("Applications to show", selection: $scope) {
            ForEach(AudioMixerScope.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .help(scope.detail)
        .accessibilityLabel("Applications to show")
        .accessibilityValue(scope.title)
    }
}

/// A one-shot UI invalidation while visible, not another Core Audio poll.
struct AudioRecentExpiry: ViewModifier {
    let deadline: TimeInterval?
    let onExpire: @MainActor (TimeInterval) -> Void

    func body(content: Content) -> some View {
        content.task(id: deadline) {
            guard let deadline else { return }
            do {
                try await Task.sleep(for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
                guard !Task.isCancelled else { return }
                await onExpire(deadline)
            } catch {
                // A hidden panel or a newer notice no longer needs this wake.
            }
        }
    }
}

/// 9.3.1: the mutes something is to undo: a timer, or the next Mute/Unmute All
/// Apps. An app's mute is saved, and what was to undo it was not: an app whose
/// timer ran when AOM quit or was updated stayed silent for good, and Unmute
/// All after a relaunch muted everything once more.
struct AudioMuteMemory {
    static let timedKey = "AOMAudioTimedMuteEnds"
    static let muteAllKey = "AOMAudioBeforeMuteAll"
    var defaults: UserDefaults = .standard

    /// When each timed mute ends.
    var timedEnds: [String: Date] {
        get { (defaults.dictionary(forKey: Self.timedKey) as? [String: Double] ?? [:]).mapValues { Date(timeIntervalSince1970: $0) } }
        nonmutating set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.timedKey) }
            else { defaults.set(newValue.mapValues(\.timeIntervalSince1970), forKey: Self.timedKey) }
        }
    }

    /// Whether each app was muted before Mute All; nil when it is not in
    /// force. Once everything it muted was unmuted by hand it isn't either,
    /// and the next press mutes instead of undoing what is already undone.
    var beforeMuteAll: [String: Bool]? {
        get {
            guard let saved = defaults.dictionary(forKey: Self.muteAllKey) as? [String: Bool],
                  saved.contains(where: { !$0.value && defaults.bool(forKey: AOMDefaultsKey.audioMute($0.key)) }) else { return nil }
            return saved
        }
        nonmutating set {
            if let newValue { defaults.set(newValue, forKey: Self.muteAllKey) } else { defaults.removeObject(forKey: Self.muteAllKey) }
        }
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
            guard !PresetManager.isUIPreview, airPlayProcessingEnabled != oldValue else { return }
            if #available(macOS 14.2, *) {
                AppAudioEngine.shared.setAirPlayProcessingEnabled(airPlayProcessingEnabled)
            }
            refresh()
        }
    }
    @Published var stableAirPlayDynamics: Bool {
        didSet {
            guard !PresetManager.isUIPreview, stableAirPlayDynamics != oldValue else { return }
            UserDefaults.standard.set(stableAirPlayDynamics, forKey: AppAudioRenderBus.stableDynamicsKey)
            SharedOutputRenderer.shared.setAirPlayStableDynamics(stableAirPlayDynamics)
            refresh()
        }
    }
    let meters = AppAudioMeters()
    private var meterClients = 0
    private var panelMetering = false
    private var reloadScheduled = false
    @Published var soundEnabled: Bool {
        didSet {
            guard soundEnabled != oldValue, !PresetManager.isUIPreview else { return }
            if !soundEnabled { meters.silence() }
            // Engine notifications also mirror this property. Do not echo
            // them into a second teardown/sync or post a second notification.
            if #available(macOS 14.2, *), AppAudioEngine.shared.isEnabled != soundEnabled {
                AppAudioEngine.shared.isEnabled = soundEnabled
            }
            requestReload()
        }
    }
    @Published var allAppsBoostEnabled: Bool {
        didSet {
            guard !PresetManager.isUIPreview, allAppsBoostEnabled != oldValue else { return }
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
    @Published var appScope = AudioMixerScope.stored() {
        didSet {
            guard !PresetManager.isUIPreview, appScope != oldValue else { return }
            UserDefaults.standard.set(appScope.rawValue, forKey: "AOMAudioMixerScope")
            UserDefaults.standard.set(appScope == .all, forKey: "AOMAudioShowAllApps")
        }
    }
    var showAllApps: Bool { appScope == .all }
    @Published private(set) var airPlayRecovering = false
    /// Apps that played within the last minute stay listed (SoundSource).
    private var lastActive: [String: TimeInterval] = [:]
    private var timedMutes: [String: DispatchWorkItem] = [:]
    private var muteOwners: [String: UUID] = [:]
    @Published private(set) var timedMuteEnds: [String: Date] = [:] {
        didSet { if !PresetManager.isUIPreview { AudioMuteMemory().timedEnds = timedMuteEnds } }
    }
    @Published var eqGains: [Float] = AudioEQ.presets["Flat"]!
    @Published var eqEnabled: Bool {
        didSet {
            guard !PresetManager.isUIPreview else { return }
            UserDefaults.standard.set(eqEnabled, forKey: AOMDefaultsKey.audioEQEnabled)
            applyEQ()
        }
    }
    @Published var eqPreset: String = "Flat" {
        didSet {
            guard !PresetManager.isUIPreview else { return }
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

    var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    private override init() {
        _soundEnabled = Published(initialValue: {
            if PresetManager.isUIPreview {
                // UI evidence only; never set a default, start a tap or sync the engine.
                return Self.previewSamples != nil && ProcessInfo.processInfo.arguments.contains("--aom-preview-mix-on")
            }
            if #available(macOS 14.2, *) {
                return AppAudioEngine.shared.isEnabled
            }
            return false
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
        if PresetManager.isUIPreview {
            if let samples = Self.previewSamples { apps = samples }
            return
        }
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
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.requestSync()
        requestReload()
    }

    // MARK: Who shows the list

    /// The views that show the apps now. 9.2: with none on screen a change is
    /// noted and the list is made when one opens. Each sweep of the engine
    /// made it, with eight settings read for every app, whatever AOM showed.
    private let surfaces = NSHashTable<AnyObject>.weakObjects()
    private var isStale = false
    var isListed: Bool { !surfaces.allObjects.isEmpty }

    func setListed(_ listed: Bool, by surface: AnyObject) {
        guard listed else { surfaces.remove(surface); return }
        surfaces.add(surface)
        if isStale { reloadApps() }
    }

    private func requestReload() {
        guard isListed else {
            isStale = true
            if #available(macOS 14.2, *) {
                let engine = AppAudioEngine.shared
                mirrorState(of: engine)
                // Apps that played within the last minute are listed too.
                let now = ProcessInfo.processInfo.systemUptime
                for app in engine.appIdentitySnapshot where engine.playingPIDs.contains(app.pid) { lastActive[Self.activityKey(app)] = now }
            }
            return
        }
        guard !reloadScheduled else { return }
        reloadScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.reloadScheduled = false
            self.reloadApps()
        }
    }

    private func reloadApps() {
        // Previews are seeded once in init and never consult a live engine.
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        isStale = false
        let engine = AppAudioEngine.shared
        let updated = engine.runningAudioApps()
        if apps != updated {
            meters.reconcile(updated)
            apps = updated
        }
        let error = updated.compactMap(\.error).first
        if lastError != error { lastError = error }
        mirrorState(of: engine)
        let now = ProcessInfo.processInfo.systemUptime
        lastActive = lastActive.filter { AudioMixerScope.isRecent(last: $0.value, now: now) }
        for app in updated where app.isPlaying { lastActive[Self.activityKey(app)] = now }
    }

    /// What the sidebar shows beside Audio too.
    @available(macOS 14.2, *)
    private func mirrorState(of engine: AppAudioEngine) {
        if airPlayBypassed != engine.airPlayBypassed { airPlayBypassed = engine.airPlayBypassed }
        if airPlayProcessingActive != engine.airPlayProcessingActive { airPlayProcessingActive = engine.airPlayProcessingActive }
        if airPlayPreparing != engine.airPlayPreparing { airPlayPreparing = engine.airPlayPreparing }
        if airPlayRecovering != engine.airPlayRecovering { airPlayRecovering = engine.airPlayRecovering }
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
            return (HangulLayoutConverter.found(query) { query in
                apps.filter { PaletteApplications.isCalled($0.name, id: $0.bundleID, query) }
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

    private static func activityKey(_ app: AppAudioState) -> String { app.bundleID.isEmpty ? app.id : app.bundleID }

    /// The existing playback observations are the sole source of recency.
    func isActive(_ app: AppAudioState, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if app.isPlaying { return true }
        if let last = lastActive[Self.activityKey(app)], AudioMixerScope.isRecent(last: last, now: now) { return true }
        return false
    }

    func nextRecentExpiry(at now: TimeInterval) -> TimeInterval? {
        guard !showAllApps, !lastActive.isEmpty else { return nil }
        let playing = Set(apps.lazy.filter(\.isPlaying).map(Self.activityKey))
        return lastActive.lazy.filter { !playing.contains($0.key) }
            .map { $0.value + AudioMixerScope.recentSeconds }.filter { $0 > now }.min()
    }

    func hasCustomSettings(_ app: AppAudioState) -> Bool {
        abs(app.gain - 1) > 0.001 || app.muted || app.outputDeviceUID != nil || hasEffects(app)
    }

    func hasEffects(_ app: AppAudioState) -> Bool {
        app.magicBoost || app.overdrive > 1.0001 || app.balance != 0 || appEQEnabled(app.bundleID)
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
                          outputDeviceUID: "sample.headphones", overdrive: 1.5, isPlaying: true, processingStatus: "Processing · Overdrive 150%", processing: .applied("sample.headphones")),
            AppAudioState(pid: 0, name: "Zoom", bundleID: "us.zoom.xos", gain: 0.6, muted: true, tapped: false,
                          isPlaying: true, processingStatus: "Muted", processing: .applied("sample.speakers")),
            AppAudioState(pid: 0, name: "Spotify", bundleID: "com.spotify.client", gain: 0.45, muted: false, tapped: false,
                          isPlaying: true, processingStatus: "Connecting…", processing: .connecting),
            AppAudioState(pid: 0, name: "카카오톡", bundleID: "com.kakao.KakaoTalkMac", gain: 1, muted: false, tapped: false,
                          outputDeviceUID: "sample.missing", isPlaying: true, error: "Can't reach the output device"),
        ]
    }

    func listedApps(matching query: String = "", keeping selected: String? = nil,
                    at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> AudioMixerListing {
        return AudioMixerListing(apps: apps, favorites: favorites, hidden: Set(hiddenApps),
                                 showAll: showAllApps, query: query) {
            appScope.keeps($0, recent: isActive($0, now: now),
                           configured: hasCustomSettings($0),
                           selected: !$0.bundleID.isEmpty && selected == $0.bundleID)
        }
    }

    func matches(_ reviewed: AppAudioState) -> Bool {
        Self.matches(reviewed, in: apps)
    }

    nonisolated static func matches(_ reviewed: AppAudioState, in apps: [AppAudioState]) -> Bool {
        apps.contains { $0.id == reviewed.id && $0.bundleID == reviewed.bundleID }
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
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return split.gain }
        if abs(AppAudioEngine.storedGain(bundleID: bundleID) - split.gain) > 0.0005 {
            setGain(split.gain, bundleID: bundleID)
        }
        if abs(AppAudioPreferences.overdrive(bundleID: bundleID) - split.overdrive) > 0.001 {
            setOverdrive(split.overdrive, bundleID: bundleID)
        }
        return split.gain
    }

    func setOverdrive(_ value: Float, bundleID: String) {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *), AppAudioPreferences.setOverdrive(value, bundleID: bundleID) else { return }
        objectWillChange.send()
        AppAudioEngine.shared.refreshOverdrive(bundleID: bundleID)
        requestReload()
    }

    // MARK: Balance

    /// Per-app stereo balance, -1 (left) … +1 (right); 0 removes the setting.
    func setBalance(_ value: Float, bundleID: String) {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *), AppAudioEngine.shared.setBalance(value, bundleID: bundleID) else { return }
        objectWillChange.send()
        requestReload()
    }

    /// Only a mute applied by this timer may be released by it. An extension
    /// gets a new ticket, so even an already enqueued callback is harmless.
    func timedMute(bundleID: String, seconds: TimeInterval) {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *), soundEnabled, !bundleID.isEmpty, seconds.isFinite, seconds > 0 else { return }
        let muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID))
        if muted && muteOwners[bundleID] == nil { return }
        if !muted && !toggleMute(bundleID: bundleID) { return }
        armTimedMute(bundleID, until: Date().addingTimeInterval(seconds))
    }

    private func armTimedMute(_ bundleID: String, until end: Date) {
        timedMutes[bundleID]?.cancel()
        let ticket = UUID()
        muteOwners[bundleID] = ticket
        timedMuteEnds[bundleID] = end
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.muteOwners[bundleID] == ticket else { return }
                self.cancelTimedMute(bundleID: bundleID)
            }
        }
        timedMutes[bundleID] = work
        // At the time the row names (9.3.1): the Mac's sleep counts, too.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0, end.timeIntervalSinceNow), execute: work)
    }

    /// The timed mutes that ran when AOM last quit: each ends when it said it
    /// would, or now.
    private func resumeTimedMutes() {
        for (bundleID, end) in AudioMuteMemory().timedEnds
        where muteOwners[bundleID] == nil && UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID)) {
            armTimedMute(bundleID, until: end)
        }
        AudioMuteMemory().timedEnds = timedMuteEnds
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
        guard soundEnabled, !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        let engine = AppAudioEngine.shared
        meters.sample { source in
            // The engine may already have changed paths ahead of the UI snapshot.
            guard let session = engine.sessions[source.pid], !session.muted,
                  source.matches(bundle: session.bundleID, output: session.outputUID) else { return 0 }
            return engine.level(pid: source.pid)
        }
    }

    /// The panel can be destroyed by a window delegate before SwiftUI emits
    /// onDisappear. Its lease must never outlive the panel or end the page's.
    fileprivate func setPanelMetering(_ needed: Bool) {
        guard panelMetering != needed else { return }
        panelMetering = needed
        if needed { beginMetering() } else { endMetering() }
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
        meters.silence()
    }

    func reconnect(pid: pid_t) {
        guard soundEnabled, !PresetManager.isUIPreview, #available(macOS 14.2, *), pid > 0 else { return }
        AppAudioEngine.shared.retry(pid: pid)
        reloadApps()
    }
    func reconnectAll() {
        guard soundEnabled, !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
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

    /// A temporary mute can only be armed from an unmuted state. Hand
    /// ownership to Mute All without unmuting a live app even for one frame.
    nonisolated static func muteAllSnapshot(_ apps: [AppAudioState], timed: Set<String>) -> [String: Bool] {
        var snapshot: [String: Bool] = [:]
        for app in apps where !app.bundleID.isEmpty && !app.bundleID.hasPrefix("pid-") {
            guard snapshot[app.bundleID] == nil else { continue }
            snapshot[app.bundleID] = timed.contains(app.bundleID) ? false : app.muted
        }
        return snapshot
    }

    func perform(_ action: TriggerAction) -> Bool {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return false }
        if action.actionType == .toggleMuteAllApps {
            let memory = AudioMuteMemory()
            if let saved = memory.beforeMuteAll {
                // Do not override a later, explicitly requested timed mute.
                for (bundle, muted) in saved where muteOwners[bundle] == nil {
                    UserDefaults.standard.set(muted, forKey: AOMDefaultsKey.audioMute(bundle))
                }
                memory.beforeMuteAll = nil
            } else {
                let current = AppAudioEngine.shared.runningAudioApps()
                let saved = Self.muteAllSnapshot(current, timed: Set(muteOwners.keys))
                memory.beforeMuteAll = saved
                for bundle in saved.keys {
                    discardTimedMute(bundle)
                    UserDefaults.standard.set(true, forKey: AOMDefaultsKey.audioMute(bundle))
                }
            }
            refresh()
            // 9.3.1: an app's error from when the list was last made said that
            // this had failed.
            return true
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
            let gain = action.parameters.appVolumeGain
            _ = AppAudioPreferences.setGain(Float(min(gain, 1)), bundleID: bundleID)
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
        return !engine.runningAudioApps().contains { $0.bundleID == bundleID && $0.error != nil }
    }

    func start() {
        guard !PresetManager.isUIPreview else { return }
        resumeTimedMutes()
        refresh()
    }

    /// Applies app effects and the shared output effects without resetting playback.
    func applyEQ() {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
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
        guard !PresetManager.isUIPreview else { return }
        objectWillChange.send()
        UserDefaults.standard.set(enabled, forKey: "AOMAudioAppEQEnabled_\(bundleID)")
        applyEQ()
    }
    func setAppEQPreset(_ preset: String, bundleID: String) {
        guard let gains = AudioEQ.presets[preset] else { return }
        saveAppEQ(gains, preset: preset, bundleID: bundleID)
    }
    /// 9.4: all ten at once; ⌥ moves them together.
    func setAppBands(_ gains: [Float], bundleID: String) {
        guard gains.count == 10, gains.allSatisfy(\.isFinite) else { return }
        saveAppEQ(gains.map { min(12, max(-12, $0)) }, preset: "Custom", bundleID: bundleID)
    }
    private func saveAppEQ(_ gains: [Float], preset: String, bundleID: String) {
        guard !PresetManager.isUIPreview else { return }
        objectWillChange.send()
        let d = UserDefaults.standard
        d.set(gains.map(Double.init), forKey: "AOMAudioAppEQGains_\(bundleID)")
        d.set(preset, forKey: "AOMAudioAppEQPreset_\(bundleID)")
        d.set(true, forKey: "AOMAudioAppEQEnabled_\(bundleID)")
        applyEQ()
    }

    func setBands(_ gains: [Float]) {
        guard gains.count == 10, gains.allSatisfy(\.isFinite) else { return }
        eqGains = gains.map { min(12, max(-12, $0)) }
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
        if isStale { reloadApps() }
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
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isShowing, event.keyCode == 53,
                  let panel = self.panel, event.window === panel else { return event }
            self.hide()
            return nil
        }
    }

    func windowWillClose(_ notification: Notification) { hide() }

    func hide() {
        setPanelMetering(false)
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        panel?.orderOut(nil)
        panel = nil
        isShowing = false
    }

    /// Keep the intended app identity even when rows refresh during a drag.
    func setGain(_ gain: Float, bundleID: String) {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *), bundleID != Bundle.main.bundleIdentifier,
              AppAudioPreferences.setGain(gain, bundleID: bundleID) else { return }
        AppAudioEngine.shared.refreshGainAndMute(bundleID: bundleID)
        requestReload()
    }

    @discardableResult
    func toggleMute(bundleID: String) -> Bool {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *), bundleID != Bundle.main.bundleIdentifier,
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
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        AppAudioEngine.shared.setRoute(uid: uid, bundleID: bundleID)
        refresh()
    }

    func toggleMagicBoost(bundleID: String) {
        guard !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        let current = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID))
        AppAudioEngine.shared.setMagicBoost(!current, bundleID: bundleID)
        refresh()
    }

    func addCustomApp(url: URL) {
        guard !PresetManager.isUIPreview else { return }
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return }
        if #available(macOS 14.2, *) {
            AppAudioEngine.shared.addCustomApp(bundleID: bundleID)
            refresh()
        }
    }
}

/// The page and floating mixer share a reading, not a publisher for the
/// entire desk. Reconcile when an app changes; a 10 Hz tick neither builds
/// a dictionary nor invalidates a quiet neighbour. No work in audio callbacks.
@MainActor
final class AppAudioMeters {
    struct Source: Hashable {
        let pid: pid_t
        let bundle: String
        let output: String

        init?(_ app: AppAudioState) {
            guard app.pid > 0, app.isPlaying, app.tapped, !app.muted, app.error == nil,
                  case .applied(let uid) = app.processing, !uid.isEmpty,
                  app.outputDeviceUID?.isEmpty != false || app.outputDeviceUID == uid else { return nil }
            pid = app.pid
            bundle = app.bundleID
            output = uid
        }

        func matches(bundle: String, output: String) -> Bool {
            self.bundle == bundle && self.output == output
        }
    }

    @MainActor
    final class Reading: ObservableObject {
        @Published private(set) var level: Float = 0

        fileprivate func accept(_ raw: Float) {
            let next = raw.isFinite ? (max(0, min(1, raw)) * 100).rounded() / 100 : 0
            if level != next { level = next }
        }
    }

    private var readings: [Source: Reading] = [:]
    private let silent = Reading()

    func reconcile(_ apps: [AppAudioState]) {
        var next: [Source: Reading] = [:]
        for app in apps {
            guard let source = Source(app) else { continue }
            next[source] = readings[source] ?? Reading()
        }
        for (source, reading) in readings where next[source] == nil { reading.accept(0) }
        readings = next
    }

    func reading(for app: AppAudioState) -> Reading {
        guard let source = Source(app) else { return silent }
        return readings[source] ?? silent
    }

    func sample(_ value: (Source) -> Float) {
        for (source, reading) in readings { reading.accept(value(source)) }
    }

    func silence() {
        for reading in readings.values { reading.accept(0) }
    }
}

/// A model that is told which views show it.
@MainActor
protocol AudioListed: AnyObject { func setListed(_ listed: Bool, by surface: AnyObject) }
extension AppAudioMixerService: AudioListed {}

/// A retained Audio page and a transient Floating Mixer share one service,
/// not one refresh lifetime. Forwarding changes per surface also means every
/// child (including menus and the inspector) sees the same live model. The
/// gate never caches device or control values, only a missed-change bit.
@MainActor
final class AudioSurfaceUpdates<Service: ObservableObject>: ObservableObject {
    let service: Service
    private let changes: AOMPageObservation
    let objectWillChange: ObservableObjectPublisher

    init(_ service: Service, visible: Bool = true) {
        self.service = service
        let changes = AOMPageObservation([service.aomChanges])
        self.changes = changes
        objectWillChange = changes.objectWillChange
        setVisible(visible)
    }

    func setVisible(_ visible: Bool) {
        (service as? AudioListed)?.setListed(visible, by: self)
        changes.setActive(visible)
    }

    func binding<Value>(_ path: ReferenceWritableKeyPath<Service, Value>) -> Binding<Value> {
        Binding(get: { [service] in service[keyPath: path] }, set: { [service] in service[keyPath: path] = $0 })
    }
}

typealias AudioMixerSurface = AudioSurfaceUpdates<AppAudioMixerService>

private struct AppAudioMixerView: View {
    @StateObject private var updates: AudioMixerSurface
    private var service: AppAudioMixerService { updates.service }

    init(service: AppAudioMixerService) {
        _updates = StateObject(wrappedValue: AudioMixerSurface(service))
    }

    @StateObject private var outputs = AudioWorkspaceOutputs()
    @StateObject private var toast = AOMToastModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Natural height of the output and effect controls. They keep the top of
    /// the panel and scroll only when the panel is too short for them and the
    /// app list's minimum together.
    @State private var controlsHeight: CGFloat = 0
    @AppStorage("AOMAudioMixerShowsOutputEffects") private var showsOutputEffects = false
    @State private var filter = ""
    @State private var selectedBundleID: String?
    @State private var expiry: TimeInterval = 0
    /// Not behind other windows or on another Space.
    @State private var isSeen = true
    /// The filter takes focus only when clicked (HIG Focus: don't move focus
    /// without people's interaction), not when the panel opens.
    @FocusState private var filterFocused: Bool
    private static let appListMinimum = AOMSize.rowStandard * 5

    var body: some View {
        let now = max(expiry, ProcessInfo.processInfo.systemUptime)
        let listing = service.listedApps(matching: filter, keeping: selectedBundleID, at: now)
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text("Floating Mixer").font(AOMFont.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                if service.isSupported {
                    Toggle("App mixing", isOn: updates.binding(\.soundEnabled))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help(service.soundEnabled ? "Turn off app audio processing" : "Turn on app audio processing")
                        .accessibilityLabel("App mixing")
                }
                AOMIconButton("xmark.circle.fill", label: "Close mixer") { service.hide() }
            }
            .padding(AOMSpace.x3)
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
            appList(listing).frame(minHeight: Self.appListMinimum)
        }
        .environmentObject(updates)
        .environmentObject(outputs)
        .environmentObject(toast)
        .aomToast(toast)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: isSeen && needsMetering(listing.all), initial: true) { _, needed in service.setPanelMetering(needed) }
        .aomOnWindowVisibilityChange { isSeen = $0; updates.setVisible($0) }
        .modifier(AudioRecentExpiry(deadline: service.isShowing && filter.isEmpty
                                    ? service.nextRecentExpiry(at: now) : nil) { expiry = $0 })
    }

    private func needsMetering(_ visible: [AppAudioState]) -> Bool {
        service.isShowing && service.soundEnabled && visible.contains {
            $0.tapped && outputs.presentation(for: $0, enabled: true, airPlayEffects: service.airPlayProcessingEnabled).showsMeter
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            if service.soundEnabled, let competitor = service.competingMixer {
                AOMNotice(.warning, "SoundSource is also changing app audio",
                          detail: "Two per-app mixers on the same audio fight each other. Quit \(competitor.localizedName ?? "SoundSource") to use AOM's, or turn App Audio off.") {
                    Button("Quit SoundSource") { service.quitCompetingMixer() }
                }
                .padding(AOMSpace.x3)
            }
            AudioMasterLine(floating: true)
                .padding(.horizontal, AOMSpace.x3)
            if !service.soundEnabled {
                Text(service.isSupported ? "Mixing off. Saved values apply when you enable mixing." :
                        "App mixing requires macOS 14.2 or newer.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(AOMSpace.x3)
            } else {
                outputEffects
            }
        }
    }

    @ViewBuilder private var outputEffects: some View {
        // SoundSource keeps the output's effects folded under the output
        // so the applications get the room; 3.4 does the same.
        Button {
            withAnimation(AOMCraftMotion.resolve(AOMCraftMotion.inlineFold, reduceMotion: reduceMotion)) { showsOutputEffects.toggle() }
        } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: showsOutputEffects ? "chevron.down" : "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(AOMColor.textSecondary)
                Text("Output effects").font(AOMFont.headline)
                Text(outputEffectsSummary).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(1)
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
            AirPlayProcessingControls()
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

    private var outputEffectsSummary: String {
        var on: [String] = []
        if service.allAppsBoostEnabled { on.append("Magic Boost") }
        if service.eqEnabled { on.append("EQ \(service.eqPreset)") }
        if service.airPlayProcessingActive { on.append("HomePod") }
        return on.isEmpty ? "None on" : AOMMeta.phrase(on)
    }

    // MARK: Applications (SoundSource: favourites, then what played recently)

    @ViewBuilder private func appList(_ lists: AudioMixerListing) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Text("Applications").font(AOMFont.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x2)
                TextField("Filter", text: $filter)
                    .focused($filterFocused)
                    .onAppear { DispatchQueue.main.async { filterFocused = false } }
                    .accessibilityLabel("Filter applications")
                    .aomSearchBox($filter)
                    .controlSize(.small)
                    .frame(maxWidth: 160)
                AudioMixerScopePicker(scope: updates.binding(\.appScope))
                AOMIconButton("plus", label: "Add App", help: "Add an app that isn't open, to set it up before it plays") { addApp() }
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
            if lists.count == 0 {
                AOMEmptyState(!service.isSupported ? "Per-app audio isn't available"
                                : filter.isEmpty ? "No app is playing audio" : "No app matches “\(filter)”",
                              systemImage: "waveform",
                              message: !service.isSupported ? "Per-app audio needs macOS 14.2 or newer."
                                : !filter.isEmpty ? "The filter looks at every open app. Use + to add one that isn't open."
                                : "Apps appear here while they play and for a minute after. All Apps lists every open app.")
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
                    .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x3)
                    .padding(.top, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x0_5)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(apps) { app in
                ApplicationAudioRow(app: app, isSelected: selectedBundleID == app.bundleID,
                                    inspectorShown: false, compact: true, onSelect: { selectedBundleID = app.bundleID })
                    .id(app.id + ":" + app.bundleID)
                if app.id != apps.last?.id { AOMRowDivider(inset: AOMSpace.rowSymbolInset, trailingInset: 0) }
            }
        }
    }

    private func addApp() {
        let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"),
                                       message: "Choose an app to set up its volume, boost and output before it plays.", prompt: "Add")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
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
                    Label("Magic Boost", systemImage: "waveform.badge.plus")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(AOMColor.accent)
                .accessibilityLabel("Magic Boost for the output")
                .help("Raise quiet passages without overdriving loud ones")
                Text(caption)
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The output's preset, under its switch and off with it.
            AudioBoostPresetPicker(bundleID: nil)
                .disabled(!service.allAppsBoostEnabled)
        }
        .disabled(!service.isSupported)
    }

    /// 9.3.1: a HomePod's direct stream runs each app's own boost and not the
    /// output's, and the switch said it was at work there.
    private var caption: String {
        if service.airPlayProcessingActive, AirPlayDirectStream.isEnabled() {
            return service.allAppsBoostEnabled
                ? "On, but not for the HomePod playing now. There, turn on Magic Boost for each app."
                : "Lifts quiet passages on this Mac's outputs. For the HomePod playing now, turn it on for each app."
        }
        return service.allAppsBoostEnabled
            ? "Listening ahead on each output to lift quiet passages without distortion."
            : "Lifts quiet passages on every output without overdriving loud audio."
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
                    .controlSize(.small)
                    .help("Applies to every app that plays, after the app's own equalizer")
                Spacer(minLength: AOMSpace.x2)
                AOMPopUp("Equalizer preset", selection: $service.eqPreset) {
                    ForEach(Array(AudioEQ.presets.keys.sorted()), id: \.self) { Text($0).tag($0) }
                    if service.eqPreset == "Custom" { Text("Custom").tag("Custom") }
                }
                .labelsHidden().controlSize(.small).fixedSize()
            }
            AudioEqualizerControls(gains: service.eqGains, enabled: service.eqEnabled) { service.setBands($0) }
        }
        .padding(AOMSpace.x3)
    }
}

/// Controls describe audible behavior; transport mechanics stay out of the UI.
/// The mixer panel shows a labelled switch over its status line; the Audio
/// page passes its label column's width (`labelWidth`) so the name sits in
/// that column and the status lines up under the switch.
struct AirPlayProcessingControls: View {
    @EnvironmentObject private var updates: AudioMixerSurface
    @EnvironmentObject private var outputs: AudioWorkspaceOutputs
    private var service: AppAudioMixerService { updates.service }
    /// The Audio page's label column; nil in the mixer panel.
    var labelWidth: CGFloat?

    var body: some View {
        if let labelWidth {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x3) {
                    Text("HomePod effects")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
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
        Toggle("HomePod / AirPlay effects", isOn: updates.binding(\.airPlayProcessingEnabled))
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
            Toggle("Stable AirPlay dynamics (reduce crackling)", isOn: updates.binding(\.stableAirPlayDynamics))
                .toggleStyle(.switch).controlSize(.small)
                .disabled(!service.soundEnabled || !service.airPlayProcessingEnabled)
        }
    }

    /// 9.16: one of a few states with its reason. "On" stood over a HomePod
    /// that played without it.
    private var status: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            AOMStateLine(state: AudioEffectReach.homePod(
                isOn: service.airPlayProcessingEnabled, mixing: service.soundEnabled, preparing: service.airPlayPreparing,
                active: service.airPlayProcessingActive, recovering: service.airPlayRecovering,
                playsToAirPlay: outputs.directory.currentIsAirPlay))
            if let note {
                Text(note).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var note: String? {
        guard service.soundEnabled else { return nil }
        if service.airPlayProcessingActive {
            return service.stableAirPlayDynamics && usesQueuedAirPlay
                ? "App volume and EQ reach the HomePod. Magic Boost for the output is left out so that it plays steadily."
                : "App volume, EQ and each app’s boost reach the HomePod."
        }
        guard !service.airPlayProcessingEnabled else {
            return "App volume, EQ and boost for what plays on a HomePod. It plays a little later than without."
        }
        return UserDefaults.standard.string(forKey: "AOMAudioAirPlaySafetyReason")
    }
}
