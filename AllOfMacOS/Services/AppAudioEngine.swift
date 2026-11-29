import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

/// Per-app control through public Core Audio process taps. Capture lifetime is
/// independent of playback activity; output is mixed by a stable device graph.
/// This is an AOM implementation, not Rogue Amoeba's proprietary ARK backend.
struct AppAudioState: Identifiable, Equatable {
    let pid: pid_t
    let name: String
    var bundleID: String = ""
    var icon: NSImage? = nil
    var gain: Float // 0...2, 1 = unity
    var muted: Bool
    var tapped: Bool
    var outputDeviceUID: String? = nil
    var magicBoost: Bool = false
    /// Volume Overdrive multiplier, 1...4 (SoundSource: up to 400 %).
    var overdrive: Float = 1
    /// Stereo balance, -1 (left) … 0 (centre) … +1 (right); see `AudioBalance`.
    var balance: Float = 0
    /// A process of this app is producing output right now.
    var isPlaying: Bool = false
    var error: String? = nil
    var peakLevel: Float = 0
    var processingStatus: String = "Ready"
    var id: String { pid > 0 ? "pid:\(pid)" : "app:\(bundleID)" }

    static func == (lhs: AppAudioState, rhs: AppAudioState) -> Bool {
        lhs.pid == rhs.pid &&
        lhs.name == rhs.name &&
        lhs.bundleID == rhs.bundleID &&
        lhs.gain == rhs.gain &&
        lhs.muted == rhs.muted &&
        lhs.tapped == rhs.tapped &&
        lhs.outputDeviceUID == rhs.outputDeviceUID &&
        lhs.magicBoost == rhs.magicBoost && lhs.overdrive == rhs.overdrive && lhs.balance == rhs.balance &&
        lhs.isPlaying == rhs.isPlaying && lhs.error == rhs.error && lhs.peakLevel == rhs.peakLevel && lhs.processingStatus == rhs.processingStatus
    }
}

/// App settings outlive processes. UI rows must never address a closed app by
/// its temporary list index (or a PID that may be reused after an app quits).
enum AppAudioPreferences {
    /// Volume is 0...100 % as in SoundSource; a request above unity (for
    /// example an automation asking for 150 %) becomes Volume Overdrive.
    static func setGain(_ gain: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, gain.isFinite else { return false }
        let clamped = Mixer.clamp(gain)
        defaults.set(Double(min(1, clamped)), forKey: "AOMAudioGain_\(bundleID)")
        if clamped > 1 { defaults.set(Double(AudioVolumeOverdrive.clamp(clamped)), forKey: "AOMAudioOverdrive_\(bundleID)") }
        return true
    }

    static func overdrive(bundleID: String, defaults: UserDefaults = .standard) -> Float {
        AudioVolumeOverdrive.clamp(Float(defaults.object(forKey: "AOMAudioOverdrive_\(bundleID)") as? Double ?? 1))
    }

    static func setOverdrive(_ value: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, value.isFinite else { return false }
        let clamped = AudioVolumeOverdrive.clamp(value)
        if clamped <= 1.0001 { defaults.removeObject(forKey: "AOMAudioOverdrive_\(bundleID)") }
        else { defaults.set(Double(clamped), forKey: "AOMAudioOverdrive_\(bundleID)") }
        return true
    }

    /// Stereo balance, -1...1 (0 = centre). A missing key is centre; a
    /// corrupt or out-of-range stored value is clamped, never trusted.
    static func balance(bundleID: String, defaults: UserDefaults = .standard) -> Float {
        AudioBalance.clamp(Float(defaults.object(forKey: "AOMAudioBalance_\(bundleID)") as? Double ?? 0))
    }

    /// Stored in whole-percent steps and only while off centre, so a centred
    /// app carries no setting (and needs no processing for balance).
    static func setBalance(_ value: Float, bundleID: String, defaults: UserDefaults = .standard) -> Bool {
        guard !bundleID.isEmpty, value.isFinite else { return false }
        let stepped = AudioBalance.stepped(value)
        if stepped == 0 { defaults.removeObject(forKey: "AOMAudioBalance_\(bundleID)") }
        else { defaults.set(Double(stepped), forKey: "AOMAudioBalance_\(bundleID)") }
        return true
    }

    /// 3.0.x stored app volume up to 200 % and boost strengths 1–3. Volume
    /// above 100 % moves to Volume Overdrive once; Magic Boost is a switch.
    static func migrateToSoundSourceModel(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "AOMAudioSoundSourceModelMigrated") else { return }
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix("AOMAudioGain_") {
            guard let gain = (value as? NSNumber)?.floatValue, gain.isFinite, gain > 1 else { continue }
            let bundleID = String(key.dropFirst("AOMAudioGain_".count))
            defaults.set(1.0, forKey: key)
            if defaults.object(forKey: "AOMAudioOverdrive_\(bundleID)") == nil {
                defaults.set(Double(AudioVolumeOverdrive.clamp(gain)), forKey: "AOMAudioOverdrive_\(bundleID)")
            }
        }
        defaults.set(true, forKey: "AOMAudioSoundSourceModelMigrated")
    }

    static func toggleMute(bundleID: String, defaults: UserDefaults = .standard) -> Bool? {
        guard !bundleID.isEmpty else { return nil }
        let key = "AOMAudioMute_\(bundleID)"
        let muted = !defaults.bool(forKey: key)
        defaults.set(muted, forKey: key)
        return muted
    }
}

/// Counts only actual transport underflows/trim events, never exact-zero PCM
/// samples: naturally quiet music must not trigger a mute/tap restart.
struct AudioCrackleRecoveryPolicy {
    private var previous: (underruns: UInt64, trims: UInt64, captureGaps: UInt64)?

    mutating func observe(underruns: UInt64, trims: UInt64, captureGaps: UInt64,
                          active: Bool) -> Bool {
        defer { previous = (underruns, trims, captureGaps) }
        guard active, let previous,
              underruns >= previous.underruns, trims >= previous.trims,
              captureGaps >= previous.captureGaps else { return false }
        return underruns - previous.underruns >= 3 ||
               trims - previous.trims >= 2 ||
               captureGaps - previous.captureGaps >= 3
    }
}

/// Playback changes independently from app names/icons. Helpers count toward
/// their owning app; a stopped or disappeared producer clears the next state.
enum AudioPlaybackActivity {
    static func playingOwners(_ objectsByOwner: [pid_t: [AudioObjectID]],
                              isOutputting: (AudioObjectID) -> Bool) -> Set<pid_t> {
        Set(objectsByOwner.compactMap { pid, objects in
            objects.contains(where: isOutputting) ? pid : nil
        })
    }
}

/// Local-output taps that exist only for master effects follow the app's
/// playback: attached when it plays, released after a silent minute. The
/// output graph goes 15 s after its last source, so the speakers stop and
/// the Mac may idle-sleep again. `AOMAudioKeepIdleSessions` keeps them.
enum AudioEffectsIdlePolicy {
    static let detachSeconds: TimeInterval = 60
    static let keepKey = "AOMAudioKeepIdleSessions"

    static func shouldDetach(effectsOnly: Bool, playing: Bool, idleSeconds: TimeInterval,
                             defaults: UserDefaults = .standard) -> Bool {
        effectsOnly && !playing && idleSeconds >= detachSeconds && !defaults.bool(forKey: keepKey)
    }

    static func mayAttach(effectsOnly: Bool, playing: Bool, defaults: UserDefaults = .standard) -> Bool {
        !effectsOnly || playing || defaults.bool(forKey: keepKey)
    }
}

/// Value snapshot for fallback helper ownership. Bundle URLs are resolved once
/// per sweep, not once per helper times every running app.
struct AudioOwnerIdentity {
    let pid: pid_t
    let bundleID: String
    let bundlePath: String?

    static func uniqueOwner(bundleID: String, processPath: String?, among apps: [Self]) -> pid_t? {
        var match: pid_t?
        for app in apps {
            let matchesBundle = bundleID == app.bundleID || bundleID.hasPrefix(app.bundleID + ".")
            let matchesPath = app.bundlePath.map { path in processPath?.hasPrefix(path + "/") == true } ?? false
            guard matchesBundle || matchesPath else { continue }
            guard match == nil else { return nil }
            match = app.pid
        }
        return match
    }
}

@available(macOS 14.2, *)
final class AppAudioEngine {
    static let shared = AppAudioEngine()

    typealias AppState = AppAudioState

    final class Session {
        let pid: pid_t
        let bundleID: String
        let tapID: AudioObjectID
        let aggregateID: AudioObjectID
        var procID: AudioDeviceIOProcID?
        var box: Unmanaged<MixerBox>
        var gain: Float
        var muted: Bool
        var processIDs: [AudioObjectID] = []
        /// Debounces tap membership rewrites (main thread, see updateProcesses).
        var membership = TapMembershipDebounce()
        /// Tap description writes after creation (diagnostics).
        var tapRewrites = 0
        var tapDescription: CATapDescription?
        var outputUID = ""
        var sampleRate: Double = 48000
        var outputSampleRate: Double = 48000
        var sourceToken: SharedOutputRenderer.SourceToken?
        var transport: AppAudioTransport?
        /// The output is an AirPlay receiver (either path).
        var isAirPlay = false
        /// One aggregate with the AirPlay device in it and one IOProc
        /// (`AirPlayDirectStream`): no transport, no shared-renderer source.
        var isDirect: Bool { stream != nil }
        var stream: AirPlayDirectStream?
        /// Direct path: when the app last played (idle detach).
        var lastPlayingAt = ProcessInfo.processInfo.systemUptime
        /// What status, the watchdog and diagnostics read, either kind.
        var capture: AppAudioActivitySource? { stream ?? transport }
        /// 3.3.3 (A03): the transport's ring and counters in the event log.
        var eventSource: AudioEventLog.Source?
        let createdAt = ProcessInfo.processInfo.systemUptime
        var watchdog = AudioActivityWatchdog()
        var cracklePolicy = AudioCrackleRecoveryPolicy()

        init(pid: pid_t, bundleID: String, tapID: AudioObjectID, aggregateID: AudioObjectID,
             procID: AudioDeviceIOProcID?, box: Unmanaged<MixerBox>, gain: Float, muted: Bool) {
            self.pid = pid; self.bundleID = bundleID; self.tapID = tapID
            self.aggregateID = aggregateID; self.procID = procID; self.box = box
            self.gain = gain; self.muted = muted
        }
    }

    private var sessions: [pid_t: Session] = [:]

    /// 7.6 (Codex M12): what plays through AOM now, for a glitch mark —
    /// the app, its path and the direct stream's counters; no device names.
    func markRoutes() -> [[String: Any]] {
        sessions.values.map { session in
            var route: [String: Any] = ["bundleID": session.bundleID, "direct": session.isDirect, "airPlay": session.isAirPlay,
                                        "sampleRate": session.sampleRate]
            if let stream = session.stream { route["counters"] = stream.statistics }
            return route
        }
    }

    var isSupported: Bool { true } // the type itself is 14.2-gated

    /// Master toggle for App Audio Engine. When disabled, all process taps and
    /// aggregate devices are destroyed, and no background audio capture will run.
    var isEnabled: Bool {
        get {
            guard !PresetManager.isUIPreview else { return false }
            return UserDefaults.standard.object(forKey: "AOMSoundEnabled") as? Bool ?? true
        }
        set {
            guard !PresetManager.isUIPreview else { return }
            UserDefaults.standard.set(newValue, forKey: "AOMSoundEnabled")
            if !newValue {
                stopAll()
            } else {
                scheduleSync()
            }
            NotificationCenter.default.post(name: NSNotification.Name("AOMAudioAppsChanged"), object: nil)
        }
    }

    static var airPlayProcessingEnabled: Bool {
        UserDefaults.standard.object(forKey: "AOMAudioAirPlayProcessingEnabled") as? Bool ?? true
    }

    static let airPlaySafetyReasonKey = "AOMAudioAirPlaySafetyReason"

    func setAirPlayProcessingEnabled(_ enabled: Bool) {
        guard enabled != Self.airPlayProcessingEnabled else { return }
        UserDefaults.standard.removeObject(forKey: Self.airPlaySafetyReasonKey)
        UserDefaults.standard.set(enabled, forKey: "AOMAudioAirPlayProcessingEnabled")
        // Release the previously captured session before switching transport.
        // Native mode never retains any AirPlay muting tap or separate sender.
        for session in Array(sessions.values) where session.isAirPlay {
            stop(pid: session.pid)
        }
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.shutdownAirPlayOutputs()
        }
        errors.removeAll(); retryAfter.removeAll(); failedProcessIDs.removeAll()
        airPlayCaptureFailures.removeAll()
        scheduleSync()
    }

    /// Safety fuse: a second independently correlated HAL deadline miss within
    /// five minutes disables only the extra AirPlay processing path. Do not
    /// repeatedly rebuild taps underneath a playing browser or toggle AppAudio
    /// itself. A user can explicitly re-enable the effects in Settings.
    func fallBackToNativeAirPlay(reason: String) {
        // Driven by the bridge sender's overload episodes: a direct session
        // has no sender, and its isolated IO gaps are only logged.
        guard Self.airPlayProcessingEnabled,
              sessions.values.contains(where: { $0.isAirPlay && !$0.isDirect }) else { return }
        setAirPlayProcessingEnabled(false)
        UserDefaults.standard.set(reason, forKey: Self.airPlaySafetyReasonKey)
        AudioEventLog.shared.record(.outputAutoRecovery, source: "system", detail: reason)
        GestureLog.shared.logFromAnyThread(reason, level: .error)
    }

    private(set) var airPlayBypassed = false
    var airPlayProcessingActive: Bool { sessions.values.contains { $0.isAirPlay } }
    var airPlayPreparing: Bool { !pendingAirPlayPIDs.isEmpty }
    private var pendingAirPlayPIDs = Set<pid_t>()
    // A capture failure on a live remote sender must not retry merely because
    // creating / destroying the failed tap changed CoreAudio's process list.
    private var airPlayCaptureFailures: [String: String] = [:]
    /// Bounded automatic recovery after a remote output fails: 3 s, 10 s and
    /// 30 s, then the explicit Reconnect. The budget refills after 5 minutes.
    private static let airPlayRetryDelays: [TimeInterval] = [0.75, 3, 10]
    private var airPlayAutoRetries: [String: (count: Int, lastAttempt: TimeInterval)] = [:]
    private var recoveringAirPlayUIDs = Set<String>()
    private var crackleRestarts: [TimeInterval] = []
    private var crackleRestartPending = false
    var airPlayRecovering: Bool { !recoveringAirPlayUIDs.isEmpty }
    private var bypassedPIDs = Set<pid_t>()
    private var playingPIDs = Set<pid_t>()
    private var playbackSnapshotAt: TimeInterval = -.infinity
    private var appIdentitySnapshot: [AppState] = []
    private var appIdentitySnapshotAt: TimeInterval = -.infinity
    /// The identity list as gathered; `appIdentitySnapshot` adds the icons.
    private var appIdentities: [AudioAppIdentity] = []
    private var bundleIDsByPID: [pid_t: String] = [:]
    /// Bumped by every invalidation: a list gathered before it is applied but
    /// does not restart the TTL, so the next gather rebuilds it.
    private var identityGeneration: UInt64 = 0
    private var iconCache: [String: NSImage] = [:]
    /// The last applied snapshot. The periodic path reads CoreAudio and
    /// LaunchServices facts only from here, never directly on main.
    private var controlSnapshot = AudioControlSnapshot.empty
    private var syncGate = AudioControlSyncGate()
    private var pendingAnnounce = false
    private var pendingPlaybackRefresh = false
    private var controlTimings = AudioControlTimingStats()
    private let controlQueue = DispatchQueue(label: "com.kyw.allofmacos.audio.control", qos: .userInitiated)
    private var timer: Timer?
    private var lastSyncAt: TimeInterval = 0
    private var syncing = false
    private var syncScheduled = false
    private var failedProcessIDs: [pid_t: [AudioObjectID]] = [:]
    private var outputTopology: [String: AudioDeviceID] = [:]
    private var processListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var errors: [pid_t: String] = [:]
    private var retryAfter: [pid_t: TimeInterval] = [:]
    private var listeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    /// A muted process tap must never survive across system sleep with its
    /// aggregate IOProc no longer serviced. Keep the user's saved preferences.
    private var systemSleeping = false
    /// 7.1: the delayed post-wake sync. A second wake inside its 1.5 s used to
    /// leave the first one queued, which then synced early (before the second
    /// wake's devices had settled) and again 1.5 s later.
    private var wakeWork: DispatchWorkItem?
    private var sleepObservers: [NSObjectProtocol] = []

    private init() {
        AppAudioPreferences.migrateToSoundSourceModel()
        if AirPlayDirectMigration.run() {
            AudioEventLog.shared.record(.effectChanged, source: "system",
                detail: "HomePod effects re-enabled on the AirPlay direct path (the safety fuse had turned them off)")
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            sleepObservers.append(workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.invalidateAppIdentities()
                Self.resetOwnerResolution()
                self?.scheduleSync()
            })
        }
        sleepObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.wakeWork?.cancel(); self.wakeWork = nil
                self.systemSleeping = true
                self.stopAll()
                AudioEventLog.shared.record(.outputStopped, source: "system",
                                            detail: "Sleep: process taps and output graphs released before HAL suspension")
        })
        sleepObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.systemSleeping = false
                // The output topology and tap process objects settle after wake.
                // A delayed sync prevents immediately muting an app against a
                // still-disconnected HomePod or Bluetooth endpoint.
                self.wakeWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.wakeWork = nil
                    guard !self.systemSleeping, self.isEnabled else { return }
                    self.errors.removeAll()
                    self.retryAfter.removeAll()
                    self.failedProcessIDs.removeAll()
                    self.airPlayCaptureFailures.removeAll()
                    AudioOutputService.invalidateDeviceCache()
                    self.scheduleSync()
                }
                self.wakeWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        })
        // Process objects can exist before playback starts; the process-list
        // notification alone does not tell us when those streams become usable.
        for selector in [kAudioHardwarePropertyProcessObjectList,
                         kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDevices] {
            var address = AudioOutputService.address(selector)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                if selector == kAudioHardwarePropertyDevices || selector == kAudioHardwarePropertyDefaultOutputDevice {
                    AudioOutputService.invalidateDeviceCache()
                    // 3.3.3 (A03): route and device changes in the event log.
                    if selector == kAudioHardwarePropertyDefaultOutputDevice {
                        AudioEventLog.shared.record(.defaultOutputChanged, source: "system",
                                                    detail: Self.defaultOutputDeviceUID() ?? "none")
                    } else {
                        AudioEventLog.shared.record(.deviceListChanged, source: "system")
                    }
                }
                self?.scheduleSync()
            }
            if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                                   DispatchQueue.main, block) == noErr {
                listeners.append((address, block))
            }
        }
        // 7.27: every 2 s (the shortest sweep interval) instead of every
        // second; half the idle wake-ups, same sweeps.
        timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.isEnabled else { return }
            // While nothing is captured the timer is only a backstop: the CoreAudio
            // process and device listeners already wake us as soon as playback starts.
            // Sweeping the whole process table every second kept an idle MacBook Air
            // at 3-4% CPU, so idle sweeps run one tick in three.
            let now = ProcessInfo.processInfo.systemUptime
            // 7.21: a session whose app is silent (a tap waiting for its
            // app to play) has nothing for the watchdog to check; its
            // IsRunningOutput listener syncs at once when playback starts.
            let playing = self.sessions.keys.contains { self.controlSnapshot.playingOwners.contains($0) }
            guard now - self.lastSyncAt >= Self.sweepInterval(hasSessions: !self.sessions.isEmpty, playing: playing) else { return }
            self.scheduleSync()
        }
        // A backstop behind the CoreAudio listeners: 10 % slack lets it
        // coalesce with other wake-ups while App Audio runs all day.
        timer?.tolerance = 0.3
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    /// Seconds between backstop sweeps. Playback edges and process-list
    /// changes still sync at once through their CoreAudio listeners, and the
    /// watchdog acts only after 5 s, so live sessions need no 1 s sweep:
    /// each one is a few hundred property reads that queue in coreaudiod
    /// beside the AirPlay IO it is running for us (57 ms on average here).
    ///
    /// 7.21: only a session that is playing needs the 2 s sweep (the
    /// watchdog judges playing sessions only). Measured on 7.20 with one
    /// silent Terminal tap held to AirPlay: a 57 ms gather every 2 s kept AOM
    /// at 4–6 % CPU and coreaudiod at ~2 % while nothing played. Everything
    /// else is a backstop behind the CoreAudio listeners: 6 s.
    static func sweepInterval(hasSessions: Bool, playing: Bool = true) -> TimeInterval {
        hasSessions && playing ? 2 : 6
    }

    func requestSync() { scheduleSync() }

    private func scheduleSync() { scheduleGather(announce: true) }

    /// Coalesces requests for 80 ms, then gathers off main. `announce: false`
    /// is a refresh the mixer asked for: it notifies only when its result
    /// changed what the mixer shows.
    private func scheduleGather(announce: Bool) {
        if announce { pendingAnnounce = true }
        guard !syncScheduled else { return }
        syncScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.syncScheduled = false
            self.startGather()
        }
    }

    /// At most one gather in flight; a request meanwhile runs one more after
    /// the apply (see `AudioControlSyncGate`).
    private func startGather() {
        guard let sequence = syncGate.beginBackground() else { return }
        let request = makeGatherRequest(sequence: sequence)
        controlQueue.async { [weak self] in
            let snapshot = AudioControlSnapshot.gather(request)
            DispatchQueue.main.async { self?.finishGather(snapshot) }
        }
    }

    private func finishGather(_ snapshot: AudioControlSnapshot) {
        let rerun = syncGate.finishBackground()
        if syncGate.accept(snapshot.sequence) { applyMeasured(snapshot) }
        if rerun { startGather() }
    }

    /// Engine facts the gather needs, captured on main as values.
    private func makeGatherRequest(sequence: UInt64, announce: Bool? = nil) -> AudioControlGatherRequest {
        var request = AudioControlGatherRequest(sequence: sequence)
        request.announce = announce ?? pendingAnnounce
        let enabled = isEnabled
        request.appAudioEnabled = enabled
        request.sweep = !systemSleeping && (enabled || pendingPlaybackRefresh)
        pendingAnnounce = false
        pendingPlaybackRefresh = false
        request.includeIdentities = ProcessInfo.processInfo.systemUptime - appIdentitySnapshotAt >= Self.appIdentityTTL
        request.identityGeneration = identityGeneration
        request.knownPIDs = Set(appIdentities.map(\.pid))
        request.sessionPIDs = Set(sessions.keys)
        request.tapIDs = Set(sessions.values.map(\.tapID))
        return request
    }

    /// Names and icons do not change with every playback edge. Workspace
    /// notifications invalidate the list; the TTL also catches renames.
    static let appIdentityTTL: TimeInterval = 30

    private func invalidateAppIdentities() {
        appIdentitySnapshotAt = -.infinity
        identityGeneration &+= 1
    }

    /// Identifies routes requiring either native bypass or the dedicated
    /// buffered AirPlay sender. Never route these through AVAudioEngine.
    /// Detect transport type, not a user-facing room name or a device ID.
    static func shouldBypassAirPlayCapture(defaultTransport: UInt32?, routeTransport: UInt32?) -> Bool {
        defaultTransport == kAudioDeviceTransportTypeAirPlay ||
            routeTransport == kAudioDeviceTransportTypeAirPlay
    }

    nonisolated static func outputTransport(_ id: AudioDeviceID?) -> UInt32? {
        guard let id, id != AudioObjectID(kAudioObjectUnknown) else { return nil }
        var property = AudioOutputService.address(kAudioDevicePropertyTransportType)
        var type: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: type))
        return AudioObjectGetPropertyData(id, &property, 0, nil, &size, &type) == noErr ? type : nil
    }

    /// Gathers on the calling (main) thread and applies at once, for callers
    /// that need the result immediately (user actions, tests). The periodic
    /// path goes through `scheduleSync()` instead.
    func syncActiveProcesses() {
        guard !syncing else { return }
        let snapshot = AudioControlSnapshot.gather(makeGatherRequest(sequence: syncGate.beginInline(), announce: true))
        if syncGate.accept(snapshot.sequence) { applyMeasured(snapshot) }
    }

    private func applyMeasured(_ snapshot: AudioControlSnapshot) {
        let interval = AOMPerformance.begin("Audio.apply")
        let start = mach_absolute_time()
        apply(snapshot)
        controlTimings.recordApply(ms: AudioHostTime.milliseconds(from: start, to: mach_absolute_time()))
        controlTimings.recordGather(ms: snapshot.gatherMS)
        AOMPerformance.end("Audio.apply", interval)
    }

    /// Main-thread bookkeeping against one gathered snapshot. Tap, aggregate
    /// and renderer changes still happen here, but only when something
    /// changed; steady state reads nothing from CoreAudio.
    private func apply(_ snapshot: AudioControlSnapshot) {
        guard !syncing else { return }
        syncing = true
        lastSyncAt = ProcessInfo.processInfo.systemUptime
        controlSnapshot = snapshot
        let wasBypassed = airPlayBypassed
        let hadSessions = !sessions.isEmpty
        var listChanged = false
        defer {
            syncing = false
            if UserDefaults.standard.bool(forKey: "AOMAudioDiagnostics"), AudioDiagnostics.isWriteDue {
                if AudioDiagnostics.isResetRequested { controlTimings.reset() }
                let capture = Dictionary(uniqueKeysWithValues: sessions.values.compactMap { session -> (String, [String: Any])? in
                    if let stream = session.stream {
                        return (String(session.pid), AirPlayDirectStream.diagnostics(
                            statistics: stream.statistics, bundleID: session.bundleID, tapRewrites: session.tapRewrites))
                    }
                    guard let transport = session.transport else { return nil }
                    var stats = transport.statistics
                    stats["bundleID"] = session.bundleID
                    stats["airPlay"] = session.isAirPlay
                    stats["tapRewrites"] = session.tapRewrites
                    return (String(session.pid), stats)
                })
                let outputs = MainActor.assumeIsolated { SharedOutputRenderer.shared.airPlayStatistics }
                AudioDiagnostics.write(captures: capture, outputs: outputs, control: controlTimings.json)
            }
            // While App Audio is off, a playback refresh the mixer asked for
            // only notifies when it changed something; otherwise the reload
            // it causes would ask again.
            if snapshot.announce || (isEnabled && !systemSleeping) || listChanged ||
                wasBypassed != airPlayBypassed || hadSessions != !sessions.isEmpty {
                NotificationCenter.default.post(name: NSNotification.Name("AOMAudioAppsChanged"), object: nil)
            }
        }
        airPlayBypassed = Self.shouldBypassAirPlayCapture(defaultTransport: snapshot.defaultOutputTransport,
                                                          routeTransport: nil) && !Self.airPlayProcessingEnabled
        pendingAirPlayPIDs.removeAll(keepingCapacity: true)
        bypassedPIDs.removeAll(keepingCapacity: true)
        if let identities = snapshot.apps {
            listChanged = applyIdentities(identities) || listChanged
            if snapshot.identityGeneration == identityGeneration { appIdentitySnapshotAt = snapshot.takenAt }
        }
        if snapshot.swept {
            listChanged = listChanged || playingPIDs != snapshot.playingOwners
            playingPIDs = snapshot.playingOwners
            playbackSnapshotAt = snapshot.takenAt
        }
        guard isEnabled, !systemSleeping else {
            if !sessions.isEmpty { stopAll() }
            return
        }
        // Gathered while App Audio was off or the Mac asleep: no process data.
        guard snapshot.swept else {
            scheduleSync()
            return
        }
        // Native mode releases taps without changing the selected HomePod.
        // Processing mode uses a separate sender, never an AVAudioEngine graph.
        // Native AirPlay bypass must not disable unrelated local/HDMI
        // per-app routes. Their captures still use separate local outputs.
        if airPlayBypassed {
            for session in Array(sessions.values) where session.isAirPlay {
                stop(pid: session.pid)
            }
            MainActor.assumeIsolated {
                SharedOutputRenderer.shared.shutdownAirPlayOutputs()
            }
        }
        // One HAL membership snapshot for listeners and owner resolution.
        updatePlaybackListeners(objects: snapshot.processObjects)
        let objectsByOwner = snapshot.objectsByOwner
        let apps = appIdentities
        // Nothing playing and nothing captured: rebinding renderers for an
        // empty session list is pure overhead.
        if apps.isEmpty && sessions.isEmpty { return }
        let devices = snapshot.devices
        // The direct path has no shared AirPlay sender: none is kept for it.
        let direct = AirPlayDirectStream.isEnabled()
        defer {
            let requested = Self.airPlayProcessingEnabled && !direct
                ? Set(apps.compactMap { snapshot.targetOutputUID(for: $0.bundleID) })
                : Set<String>()
            MainActor.assumeIsolated { SharedOutputRenderer.shared.releaseUnusedAirPlayOutputs(keeping: requested) }
        }
        let topology = Dictionary(devices.map { ($0.uid, $0.id) }, uniquingKeysWith: { first, _ in first })
        if topology != outputTopology {
            outputTopology = topology
            retryAfter.removeAll()
            failedProcessIDs.removeAll()
            airPlayCaptureFailures.removeAll()
        }
        MainActor.assumeIsolated {
            let renderer = SharedOutputRenderer.shared
            renderer.rebindIfNeeded(devices: devices)
        }
        // A stopped remote receiver cannot retain muting taps. Check before
        // any transient tap-format / process queries that might return early.
        var cracklingAirPlayUIDs = Set<String>()
        for session in Array(sessions.values) {
            if let token = session.sourceToken,
               let message = MainActor.assumeIsolated({ SharedOutputRenderer.shared.airPlayFailure(token) }) {
                failAirPlay(session, message: message)
                continue
            }
            if let capture = session.capture {
                // A live sender alone does not prove the tap can capture this
                // app (for example, offloaded playback). Restore direct audio
                // if an actively playing producer has no capture callbacks.
                // On the direct path that is a playing producer with no IO
                // callbacks; there is no shared sender to restart.
                let playing = session.processIDs.contains { snapshot.runningOutput.contains($0) }
                let activity = capture.activity
                if session.isAirPlay && !session.isDirect {
                    let counters = capture.eventCounters
                    if session.cracklePolicy.observe(
                        underruns: counters["app.underruns"] ?? 0,
                        trims: counters["app.trims"] ?? 0,
                        captureGaps: counters["app.captureGaps"] ?? 0,
                        active: playing && activity.recent && activity.rendering &&
                                ProcessInfo.processInfo.systemUptime - session.createdAt > 2) {
                        if !session.outputUID.isEmpty { cracklingAirPlayUIDs.insert(session.outputUID) }
                    }
                }
                if let failure = session.watchdog.failure(playing: playing, capturing: activity.recent,
                    rendering: activity.rendering, now: ProcessInfo.processInfo.systemUptime) {
                    let message = failure == .capture
                        ? "Audio capture stopped receiving app audio. Native playback restored; use Reconnect to retry."
                        : "Audio output stopped consuming app audio. Native playback restored; use Reconnect to retry."
                    // 7.3.1 (audit AUD-01): a Direct AirPlay session went to
                    // fail(), whose retryAfter = .infinity kept the app off
                    // the HomePod until a manual Reconnect. Every AirPlay
                    // session now takes failAirPlay's bounded recovery
                    // (three tries, 0.75/3/10 s, counter reset after 5 min),
                    // still only for an output stall, so a capture that
                    // keeps failing can't loop.
                    if session.isAirPlay { failAirPlay(session, message: message, recover: failure == .output) }
                    else { fail(session, message: message) }
                }
            }
        }
        if let affectedUID = cracklingAirPlayUIDs.sorted().first,
           restartAppAudioAfterCrackle(uid: affectedUID) { return }
        // Playback/process-object disappearance is not application termination.
        for pid in Array(sessions.keys) where snapshot.terminatedPIDs.contains(pid) { stop(pid: pid) }
        let livePIDs = Set(apps.map(\.pid)).union(sessions.keys)
        errors = errors.filter { livePIDs.contains($0.key) }
        retryAfter = retryAfter.filter { livePIDs.contains($0.key) }
        failedProcessIDs = failedProcessIDs.filter { livePIDs.contains($0.key) }
        var deviceGains: [String: Float] = [:]
        for app in apps where app.pid > 0 && app.pid != ProcessInfo.processInfo.processIdentifier {
            if let session = sessions[app.pid], session.bundleID != app.bundleID { stop(pid: app.pid) }
            let ids = objectsByOwner[app.pid] ?? []
            let route = snapshot.targetOutputUID(for: app.bundleID).flatMap { uid in snapshot.device(uid: uid) }
            if let device = route, snapshot.isAirPlay(device), !Self.airPlayProcessingEnabled {
                bypassedPIDs.insert(app.pid)
                stop(pid: app.pid)
                errors.removeValue(forKey: app.pid)
                continue
            }
            // AirPlay direct: one aggregate and IOProc per app, held only
            // while the app plays or is muted; a session whose kind or device
            // no longer matches its destination is rebuilt in this pass.
            let wantsDirect = direct && route.map { snapshot.isAirPlay($0) } == true
            let muted = UserDefaults.standard.bool(forKey: "AOMAudioMute_\(app.bundleID)")
            let appPlaying = snapshot.playingOwners.contains(app.pid)
            if let session = sessions[app.pid], appPlaying { session.lastPlayingAt = snapshot.takenAt }
            func directDecision() -> AirPlayDirectPolicy.Decision {
                let session = sessions[app.pid]
                let sameDevice = session.map { $0.outputUID == route?.uid && $0.stream?.deviceID == route?.id &&
                    $0.stream?.needsRebuild == false } ?? false
                return AirPlayDirectPolicy.decide(
                    session: session.map { $0.isDirect ? .direct : .queued }, wantsDirect: wantsDirect,
                    sameDevice: sameDevice, playing: appPlaying, muted: muted, hasProcessObjects: !ids.isEmpty,
                    idleSeconds: session.map { snapshot.takenAt - $0.lastPlayingAt } ?? 0)
            }
            var decision = directDecision()
            if decision == .recreate {
                stop(pid: app.pid)
                decision = directDecision()
            }
            if decision == .detach {
                stop(pid: app.pid)
                continue
            }
            // A local-output tap held only for master effects (EQ, boost, an
            // Audio Unit, device EQ) is released after a silent minute. Held
            // forever, seven idle taps kept the speakers' IO running, which
            // held coreaudiod at ~13 % CPU and blocked idle sleep.
            let localRoute = route.map { !snapshot.isAirPlay($0) } ?? true
            let effectsOnly = localRoute && !wantsDirect && !needsAppSpecificProcessing(app.bundleID)
            if let session = sessions[app.pid], !session.isDirect,
               AudioEffectsIdlePolicy.shouldDetach(effectsOnly: effectsOnly, playing: appPlaying,
                                                   idleSeconds: snapshot.takenAt - session.lastPlayingAt) {
                GestureLog.shared.logFromAnyThread("Audio session idle: pid \(app.pid) (\(app.bundleID))", level: .noMatch)
                stop(pid: app.pid)
                continue
            }
            if !wantsDirect, Self.airPlayProcessingEnabled, let device = route, snapshot.isAirPlay(device),
               sessions[app.pid] != nil || !ids.isEmpty {
                let key = "\(device.uid)|\(app.bundleID)"
                if let message = airPlayCaptureFailures[key] {
                    errors[app.pid] = message
                    continue
                }
                switch MainActor.assumeIsolated({ SharedOutputRenderer.shared.prepareAirPlay(device: device) }) {
                case .preparing:
                    pendingAirPlayPIDs.insert(app.pid)
                    continue
                case .failed(let message):
                    if let session = sessions[app.pid] { failAirPlay(session, message: message) }
                    errors[app.pid] = message
                    continue
                case .ready:
                    break
                }
            }
            if let failed = failedProcessIDs[app.pid], failed != ids {
                retryAfter.removeValue(forKey: app.pid)
                failedProcessIDs.removeValue(forKey: app.pid)
            }
            if let session = sessions[app.pid] {
                // Unity gain, unmute and bypass are parameter changes, not
                // reasons to destroy the app's current audio device.
                let mixer = session.box.takeUnretainedValue()
                session.gain = Self.storedGain(bundleID: app.bundleID)
                session.muted = UserDefaults.standard.bool(forKey: "AOMAudioMute_\(app.bundleID)")
                mixer.gain = session.gain; mixer.muted = session.muted
                mixer.magicBoost = UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(app.bundleID)")
                mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: app.bundleID))
                mixer.overdrive = AppAudioPreferences.overdrive(bundleID: app.bundleID)
                mixer.balance = AppAudioPreferences.balance(bundleID: app.bundleID)
                guard updateProcesses(session, ids: ids, runningOutput: snapshot.runningOutput) else {
                    continue
                }
                // A direct session renders on its device's clock: no output
                // to move or restart, and an AirPlay device has no software gain.
                if session.isDirect { continue }
                // A tap created after this snapshot was gathered is read here
                // once; the next gather covers it.
                let format = snapshot.queriedTaps.contains(session.tapID)
                    ? snapshot.tapFormats[session.tapID]
                    : Self.property(session.tapID, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self)
                guard let format, Self.supports(format) else {
                    // Transient format query during stream startup or playback state change.
                    // Never destroy the session tap here — doing so pauses media players.
                    continue
                }
                session.transport?.updateSampleRate(format.mSampleRate)
                session.sampleRate = format.mSampleRate
                guard let device = route else {
                    continue
                }
                let uid = device.uid
                let ready = session.sourceToken.map { token in
                    MainActor.assumeIsolated { SharedOutputRenderer.shared.isReady(token) }
                } ?? false
                if session.sourceToken == nil || session.outputUID != uid || session.sourceToken?.deviceID != device.id {
                    guard moveOutput(session, device: device, isAirPlay: snapshot.isAirPlay(device)) else {
                        errors[app.pid] = "Could not move audio to \(device.name). Previous output retained; use Reconnect to retry."
                        // If the previous object vanished, retaining its mute
                        // would strand the producer in silence.
                        if !ready { fail(session, message: "Audio output disconnected. Native playback restored; use Reconnect to retry.") }
                        continue
                    }
                    errors.removeValue(forKey: app.pid)
                } else if !ready {
                    // Overload or a transient format change can stop the
                    // engine. Restart it in place — the tap, aggregate and
                    // transport survive, so no player sees device loss.
                    if let token = session.sourceToken {
                        let recovered = MainActor.assumeIsolated { SharedOutputRenderer.shared.ensureRunning(token: token) }
                        if !recovered {
                            fail(session, message: "Audio output could not restart. Native playback restored; use Reconnect to retry.")
                            continue
                        }
                    }
                }
                let deviceGain = deviceGains[uid] ?? snapshot.softwareGain(uid: uid)
                deviceGains[uid] = deviceGain
                mixer.deviceGain = deviceGain
                continue
            }
            guard needsProcessing(app.bundleID, in: snapshot) else {
                errors.removeValue(forKey: app.pid)
                retryAfter.removeValue(forKey: app.pid)
                failedProcessIDs.removeValue(forKey: app.pid)
                continue
            }
            guard ProcessInfo.processInfo.systemUptime >= (retryAfter[app.pid] ?? 0) else { continue }
            // Master effects must not instantiate an aggregate for every
            // non-audio app. Process-list notifications attach new producers.
            guard !ids.isEmpty, decision == .attach,
                  AudioEffectsIdlePolicy.mayAttach(effectsOnly: effectsOnly, playing: appPlaying) else { continue }
            // 6.5: a HomePod still reconnecting (after wake, or a receiver that
            // dropped) is not attached to: the tap would mute the app into a
            // device that plays nothing while its media controls keep working.
            // The app plays natively until the device is back; the backstop
            // sweep (every 2–3 s) tries again. Read in the gather, off main.
            if wantsDirect, let device = route, !snapshot.isReadyAirPlay(device) {
                pendingAirPlayPIDs.insert(app.pid)
                continue
            }
            if attach(pid: app.pid, bundleID: app.bundleID, ids: ids, snapshot: snapshot,
                      gain: Self.storedGain(bundleID: app.bundleID), muted: muted, direct: wantsDirect) {
                GestureLog.shared.logFromAnyThread("Audio session attached: pid \(app.pid) (\(app.bundleID))", level: .noMatch)
            }
        }
    }

    /// Adopts a gathered identity list. Icons load once per bundle path, and
    /// only when the list changed. True when the list changed.
    private func applyIdentities(_ identities: [AudioAppIdentity]) -> Bool {
        guard identities != appIdentities else { return false }
        appIdentities = identities
        var icons: [String: NSImage] = [:]
        appIdentitySnapshot = identities.map { identity in
            let icon = identity.bundlePath.map { path -> NSImage in
                let image = iconCache[path] ?? NSWorkspace.shared.icon(forFile: path)
                icons[path] = image
                return image
            }
            return AppState(pid: identity.pid, name: identity.name, bundleID: identity.bundleID, icon: icon,
                            gain: 1, muted: false, tapped: false)
        }
        iconCache = icons
        bundleIDsByPID = Dictionary(identities.filter { $0.pid > 0 }.map { ($0.pid, $0.bundleID) },
                                    uniquingKeysWith: { first, _ in first })
        return true
    }

    private func updatePlaybackListeners(objects: [AudioObjectID]?) {
        // A failed read is not an empty process list: retain existing listeners.
        guard let objects else { return }
        let live = Set(objects)
        var playingAddress = AudioOutputService.address(kAudioProcessPropertyIsRunningOutput)
        // 7.12: a process object that left the list is usually gone already;
        // removing its listener then only logged "no object with given ID"
        // (11 times in 3 hours). Remove it only while the object still answers.
        for id in Array(processListeners.keys) where !live.contains(id) {
            if let block = processListeners.removeValue(forKey: id), AudioObjectHasProperty(id, &playingAddress) {
                AudioObjectRemovePropertyListenerBlock(id, &playingAddress, DispatchQueue.main, block)
            }
        }
        for id in live where processListeners[id] == nil {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.scheduleSync() }
            if AudioObjectAddPropertyListenerBlock(id, &playingAddress, DispatchQueue.main, block) == noErr {
                processListeners[id] = block
            }
        }
    }

    /// Playing and recording owners from the last sweep if it is at most
    /// `maxAge` old; otherwise nil, and a background sweep is requested.
    func recentAudioOwners(maxAge: TimeInterval) -> (playing: Set<pid_t>, recording: Set<pid_t>)? {
        let snapshot = controlSnapshot
        if snapshot.swept, ProcessInfo.processInfo.systemUptime - snapshot.takenAt <= maxAge {
            return (snapshot.playingOwners, snapshot.recordingOwners)
        }
        if !systemSleeping {
            pendingPlaybackRefresh = true
            scheduleGather(announce: false)
        }
        return nil
    }

    func level(pid: pid_t) -> Float { sessions[pid]?.box.takeUnretainedValue().peakLevel ?? 0 }

    /// The bundle identifier the engine knows for a PID, from its session or
    /// the identity list; no LaunchServices lookup.
    private func bundleID(for pid: pid_t) -> String? {
        sessions[pid]?.bundleID ?? bundleIDsByPID[pid]
    }

    func status(pid: pid_t) -> String { status(pid: pid, bundleID: bundleID(for: pid)) }

    private func status(pid: pid_t, bundleID: String?) -> String {
        if !isEnabled { return "Audio processing off — settings saved" }
        if bypassedPIDs.contains(pid) || (airPlayBypassed && sessions[pid] == nil) {
            return "AirPlay direct — volume, EQ and boost saved for local output"
        }
        if pendingAirPlayPIDs.contains(pid) { return "Preparing HomePod output — current playback continues" }
        if !recoveringAirPlayUIDs.isEmpty, let bundleID,
           let uid = controlSnapshot.targetOutputUID(for: bundleID), recoveringAirPlayUIDs.contains(uid) {
            return "Reconnecting HomePod — native playback continues meanwhile"
        }
        if let error = errors[pid] { return error }
        guard let session = sessions[pid], let transport = session.capture else {
            if pid <= 0 { return "App closed — settings saved" }
            return needsProcessing(bundleID ?? "", in: controlSnapshot) ? "Waiting for app audio" : "Native playback — no effects applied"
        }
        let activity = transport.activity
        if activity.captured == 0 || !activity.recent {
            return "Ready — waiting for app playback"
        }
        if !activity.rendering { return "Waiting for output device…" }
        if session.isAirPlay {
            if session.muted { return "Muted · HomePod" }
            // 6.5: name what makes a HomePod crackle when it is not AOM.
            return AudioSystemLoad.summary(AudioSystemLoad.current()) ?? "Processing locally → HomePod / AirPlay"
        }
        return session.muted ? "Muted" : "Processing audio"
    }

    func retry(pid: pid_t) {
        // A remote sender is shared: recovery must release all its sources
        // before replacing it, rather than recovering only one app. An
        // explicit Reconnect reads the route fresh, not from the snapshot.
        let bundleID = self.bundleID(for: pid) ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        let remoteRoute = Self.targetOutputUID(for: bundleID).flatMap { uid in
            AudioOutputService.devices().first(where: { $0.uid == uid })
        }.map { Self.outputTransport($0.id) == kAudioDeviceTransportTypeAirPlay } ?? false
        // The direct path has no shared sender: Reconnect restarts only this app.
        let direct = AirPlayDirectStream.isEnabled()
        if !direct, sessions[pid]?.isAirPlay == true || remoteRoute,
           let uid = sessions[pid]?.outputUID ?? Self.targetOutputUID(for: bundleID) {
            retryAirPlay(uid: uid, requestedPID: pid)
            return
        }
        stop(pid: pid)
        errors.removeValue(forKey: pid)
        retryAfter.removeValue(forKey: pid)
        failedProcessIDs.removeValue(forKey: pid)
        syncActiveProcesses()
    }

    private func retryAirPlay(uid: String, requestedPID: pid_t) {
        // Only apps sharing this receiver need their capture restarted.
        // A per-app Reconnect must not tear down unrelated local video players.
        var affected = Set(appIdentities.filter {
            controlSnapshot.targetOutputUID(for: $0.bundleID) == uid
        }.map(\.pid))
        affected.formUnion(sessions.values.filter { $0.outputUID == uid }.map(\.pid))
        if requestedPID > 0 { affected.insert(requestedPID) }
        for pid in affected {
            stop(pid: pid)
            errors.removeValue(forKey: pid)
            retryAfter.removeValue(forKey: pid)
            failedProcessIDs.removeValue(forKey: pid)
        }
        airPlayCaptureFailures = airPlayCaptureFailures.filter { !$0.key.hasPrefix(uid + "|") }
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.resetAirPlayFailures(uid: uid)
        }
        // An automatic recovery can be requested during sync itself. A direct
        // recursive call would be ignored by the syncing guard, leaving
        // capture stopped until an unrelated event finally wakes it.
        // Automatic recoveries (no requesting app) gather off main; an
        // explicit Reconnect reconciles at once.
        if syncing || requestedPID <= 0 { scheduleSync() } else { syncActiveProcesses() }
    }

    func retryAll() {
        // Explicit user recovery, performed in one reconciliation pass.
        for pid in Array(sessions.keys) { stop(pid: pid) }
        errors.removeAll(); retryAfter.removeAll(); failedProcessIDs.removeAll()
        airPlayCaptureFailures.removeAll()
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.resetAirPlayFailures()
            SharedOutputRenderer.shared.rebindIfNeeded(devices: AudioOutputService.devices())
        }
        syncActiveProcesses()
    }

    /// A setting of this app's own (gain, mute, route, boost, overdrive,
    /// balance, its own EQ): its tap stays while the app is silent, so a
    /// muted or quieter app never plays a first moment at its native level.
    private func needsAppSpecificProcessing(_ bundleID: String) -> Bool {
        let d = UserDefaults.standard
        return Self.storedGain(bundleID: bundleID) != 1 || d.bool(forKey: "AOMAudioMute_\(bundleID)") ||
            d.string(forKey: "AOMAudioRoute_\(bundleID)") != nil ||
            d.bool(forKey: "AOMAudioMagicBoost_\(bundleID)") ||
            AppAudioPreferences.overdrive(bundleID: bundleID) > 1 ||
            AppAudioPreferences.balance(bundleID: bundleID) != 0 ||
            Self.appEQ(bundleID: bundleID).isEnabled
    }

    private func needsProcessing(_ bundleID: String, in snapshot: AudioControlSnapshot) -> Bool {
        guard isEnabled else { return false }
        let target = snapshot.targetOutputUID(for: bundleID)
        if let destination = target.flatMap({ snapshot.device(uid: $0) }), snapshot.isAirPlay(destination) {
            // All apps on this route share the buffered clock, including unity
            // gain apps, so changing an effect never rebuilds the connection.
            return Self.airPlayProcessingEnabled
        }
        let d = UserDefaults.standard
        return Self.storedGain(bundleID: bundleID) != 1 || d.bool(forKey: "AOMAudioMute_\(bundleID)") ||
            d.string(forKey: "AOMAudioRoute_\(bundleID)") != nil ||
            d.bool(forKey: "AOMAudioMagicBoost_\(bundleID)") ||
            AppAudioPreferences.overdrive(bundleID: bundleID) > 1 ||
            AppAudioPreferences.balance(bundleID: bundleID) != 0 ||
            d.bool(forKey: "AOMAudioMasterBoostEnabled") ||
            d.string(forKey: AudioUnitEffectHost.choiceKey) != nil ||
            Self.appEQ(bundleID: bundleID).isEnabled || Self.masterEQ().isEnabled ||
            target.map { AudioDeviceEQ.hasEQ(uid: $0) } == true ||
            target.map { snapshot.softwareGain(uid: $0) != 1 } == true
    }

    private func attach(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot,
                        gain: Float, muted: Bool, direct: Bool) -> Bool {
        guard isEnabled else { return false }
        errors.removeValue(forKey: pid)
        let created = direct
            ? createDirectSession(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, gain: gain, muted: muted)
            : createSession(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, gain: gain, muted: muted)
        guard let session = created else {
            if errors[pid] == nil { errors[pid] = "Audio processing could not start. Check Screen & System Audio Recording permission." }
            // A permission/format/start failure must not repeatedly create and
            // destroy devices underneath a video player. Retry on explicit
            // request or an actual process/output topology change.
            retryAfter[pid] = .infinity
            failedProcessIDs[pid] = ids.sorted()
            if Self.airPlayProcessingEnabled, let uid = snapshot.targetOutputUID(for: bundleID),
               let device = snapshot.device(uid: uid), snapshot.isAirPlay(device) {
                let message = (errors[pid] ?? "AirPlay capture failed.") + " Native playback restored; use Reconnect to retry."
                // The bridge keys failures to its shared sender; the direct
                // path has none and relies on the retry suppression above.
                if !direct { airPlayCaptureFailures["\(uid)|\(bundleID)"] = message }
                errors[pid] = message
            }
            return false
        }
        sessions[pid] = session
        failedProcessIDs.removeValue(forKey: pid)
        retryAfter.removeValue(forKey: pid)
        return true
    }

    static func appEQ(bundleID: String, sampleRate: Double = 48000) -> AudioEQ {
        let d = UserDefaults.standard
        let gains = d.bool(forKey: "AOMAudioAppEQEnabled_\(bundleID)")
            ? (d.array(forKey: "AOMAudioAppEQGains_\(bundleID)") as? [Double] ?? []).map(Float.init)
            : AudioEQ.presetFlat
        return AudioEQ(gains: gains, sampleRate: sampleRate)
    }

    static func masterEQ(sampleRate: Double = 48000) -> AudioEQ {
        let d = UserDefaults.standard
        guard d.bool(forKey: "AOMAudioEQEnabled") else { return AudioEQ(sampleRate: sampleRate) }
        let preset = d.string(forKey: "AOMAudioEQPreset") ?? "Flat"
        let gains = AudioEQ.presets[preset] ?? (d.array(forKey: "AOMAudioEQGains") as? [Double] ?? []).map(Float.init)
        return AudioEQ(gains: gains, sampleRate: sampleRate)
    }

    /// The master EQ for a session playing to `outputUID`, with that output's
    /// own curve as the device stage (3.3.3, parity S04).
    static func masterEQ(sampleRate: Double = 48000, outputUID: String?) -> AudioEQ {
        AudioEQ(gains: masterEQ(sampleRate: sampleRate).gains, sampleRate: sampleRate,
                deviceGains: AudioDeviceEQ.deviceGains(uid: outputUID))
    }

    func updateEffects() {
        let masterBoost = UserDefaults.standard.bool(forKey: "AOMAudioMasterBoostEnabled") ? 1 : 0
        let masterPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: nil))
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.setMasterBoostLevel(masterBoost)
            SharedOutputRenderer.shared.setMasterBoostPreset(masterPreset)
        }
        for session in sessions.values {
            let mixer = session.box.takeUnretainedValue()
            mixer.setEffects(
                app: Self.appEQ(bundleID: session.bundleID, sampleRate: mixer.sampleRate),
                master: Self.masterEQ(sampleRate: mixer.sampleRate, outputUID: session.outputUID),
                appBoost: UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(session.bundleID)") ? 1 : 0)
            mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: session.bundleID))
            mixer.overdrive = AppAudioPreferences.overdrive(bundleID: session.bundleID)
            mixer.balance = AppAudioPreferences.balance(bundleID: session.bundleID)
        }
        scheduleSync()
    }

    /// 3.3.3 (S06): a named Magic Boost preset for an app, or for the output
    /// (`bundleID` nil); applied in place, no session restarts.
    func setBoostPreset(_ id: String, bundleID: String?) {
        AudioBoostPreset.store(id, bundleID: bundleID)
        updateEffects()
    }

    /// 3.3.3 (S04): the EQ curve an output uses (nil: none); every session
    /// playing to it retunes in place.
    func setDeviceEQ(_ name: String?, uid: String) {
        AudioDeviceEQ.assign(name, uid: uid)
        updateEffects()
    }

    // MARK: - Process Hierarchy & Helpers

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if size == MemoryLayout<proc_bsdinfo>.size {
            return pid_t(info.pbi_ppid)
        }
        return nil
    }

    private typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    private static let responsiblePID: ResponsiblePID? = {
        // Optional system SPI. Its absence falls back to ancestry and bundle
        // identity; never guess that every WebKit helper belongs to Safari.
        guard let handle = dlopen(nil, RTLD_LAZY) else { return nil }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsiblePID.self)
    }()

    private static func mainApp(for pid: pid_t,
                                lookup: AudioOwnerLookup<NSRunningApplication> = AudioOwnerLookup { pid in
                                    guard let app = NSRunningApplication(processIdentifier: pid),
                                          app.activationPolicy == .regular else { return nil }
                                    return app
                                }) -> NSRunningApplication? {
        if let app = lookup.value(for: pid) {
            return app
        }
        if let responsible = responsiblePID?(pid), responsible > 1, responsible != pid,
           let app = lookup.value(for: responsible) {
            return app
        }
        var current = pid
        for _ in 0..<12 {
            guard let ppid = parentPID(of: current), ppid > 1 else { break }
            if let app = lookup.value(for: ppid) {
                return app
            }
            current = ppid
        }
        return nil
    }

    /// Resolving an owner scans every running app, and the sweep used to do that
    /// once per process object. Short-lived memoisation keeps the answer stable
    /// within a sweep without changing behaviour when an app really does change.
    /// 3.4.43: a process's owner is fixed when it starts, and launch, terminate
    /// and newly regular owners clear the cache, so the TTL is only a backstop.
    /// At 5 s, every expiry re-ran the fallback, which asks LaunchServices once
    /// per running app (`-[NSRunningApplication processIdentifier]`).
    /// A helper's owning app does not change while the helper lives; PID
    /// reuse and apps that turn regular late reset the cache themselves. 120 s
    /// (30 s until 6.3.2) keeps every cached owner from expiring together
    /// into a burst of synchronous LaunchServices lookups every half minute.
    static let ownerResolutionTTL: TimeInterval = 120

    /// Sweeps run on the audio control queue and, for a few callers, on main;
    /// the cache is shared under a lock. A reset bumps the generation, so a
    /// resolution that started before it is not stored after it.
    private struct OwnerResolutionCache: Sendable {
        struct Entry: Sendable {
            let owner: pid_t?
            let at: TimeInterval
        }
        var entries: [pid_t: Entry] = [:]
        var generation: UInt64 = 0
    }
    private static let ownerResolution = OSAllocatedUnfairLock(initialState: OwnerResolutionCache())

    /// Callable from any thread (app launch/quit, newly regular owners).
    nonisolated static func resetOwnerResolution() {
        ownerResolution.withLock { cache in
            cache.entries.removeAll(keepingCapacity: true)
            cache.generation &+= 1
        }
    }

    private static func owner(of object: AudioObjectID, pid: pid_t, lookup: AudioOwnerLookup<NSRunningApplication>, fallback: () -> [AudioOwnerIdentity]) -> pid_t? {
        let now = ProcessInfo.processInfo.systemUptime
        let (hit, generation) = ownerResolution.withLock { ($0.entries[pid], $0.generation) }
        if let hit, now - hit.at < ownerResolutionTTL { return hit.owner }
        let owner = resolveOwner(of: object, pid: pid, lookup: lookup, fallback: fallback)
        ownerResolution.withLock { cache in
            guard cache.generation == generation else { return }
            if cache.entries.count > 512 { cache.entries.removeAll(keepingCapacity: true) }
            cache.entries[pid] = OwnerResolutionCache.Entry(owner: owner, at: now)
        }
        return owner
    }

    private static func resolveOwner(of object: AudioObjectID, pid: pid_t, lookup: AudioOwnerLookup<NSRunningApplication>, fallback: () -> [AudioOwnerIdentity]) -> pid_t? {
        if let app = mainApp(for: pid, lookup: lookup) { return app.processIdentifier }
        let bundleID = AudioOutputService.string(object, kAudioProcessPropertyBundleID)
        let processURL = NSRunningApplication(processIdentifier: pid)?.bundleURL?.standardizedFileURL.path
        guard let ownerPID = AudioOwnerIdentity.uniqueOwner(bundleID: bundleID, processPath: processURL,
                                                            among: fallback()) else { return nil }
        return NSRunningApplication(processIdentifier: ownerPID)?.processIdentifier
    }

    /// One pass over the process-object list with owner resolution memoised.
    /// Callers used to re-read the whole list, and re-scan every running app, once
    /// per pid, which is what made the once-a-second sweep expensive. Safe on
    /// any thread; the engine itself calls it only from the control gather.
    static func processObjectsByOwner(objects: [AudioObjectID]? = nil) -> [pid_t: [AudioObjectID]] {
        let interval = AOMPerformance.begin("Audio.processOwners")
        defer { AOMPerformance.end("Audio.processOwners", interval) }
        var map: [pid_t: [AudioObjectID]] = [:]
        var ownerCache: [pid_t: pid_t] = [:]
        // Helpers often share a responsible process and parent chain. Resolve
        // each PID's activation policy once per sweep, including negative hits.
        let lookup = AudioOwnerLookup<NSRunningApplication> { pid in
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular else { return nil }
            return app
        }
        var fallbackSnapshot: [AudioOwnerIdentity]?
        func fallback() -> [AudioOwnerIdentity] {
            if let fallbackSnapshot { return fallbackSnapshot }
            let apps = NSWorkspace.shared.runningApplications.compactMap { app -> AudioOwnerIdentity? in
                // Workspace already supplied this object; do not construct a
                // second NSRunningApplication just to check its policy.
                guard lookup.value(for: app.processIdentifier, orLoad: {
                    app.activationPolicy == .regular ? app : nil
                }) != nil, let id = app.bundleIdentifier, !id.isEmpty else { return nil }
                return AudioOwnerIdentity(pid: app.processIdentifier, bundleID: id,
                    bundlePath: app.bundleURL?.standardizedFileURL.path)
            }
            fallbackSnapshot = apps
            return apps
        }
        for obj in objects ?? processObjectList() {
            guard let rawPID = property(obj, selector: kAudioProcessPropertyPID, as: pid_t.self), rawPID > 0,
                  rawPID != ProcessInfo.processInfo.processIdentifier else { continue }
            let ownerPID: pid_t
            if let cached = ownerCache[rawPID] { ownerPID = cached }
            else {
                let resolved = owner(of: obj, pid: rawPID, lookup: lookup, fallback: fallback) ?? rawPID
                ownerCache[rawPID] = resolved
                ownerPID = resolved
            }
            map[ownerPID, default: []].append(obj)
        }
        return map.mapValues { $0.sorted() }
    }

    private static func processObjectList() -> [AudioObjectID] {
        readProcessObjectList() ?? []
    }

    nonisolated static func readProcessObjectList() -> [AudioObjectID]? {
        var address = AudioOutputService.address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return nil }
        guard size > 0 else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &objects) == noErr else { return nil }
        return objects
    }

    // MARK: - Running audio apps (process objects, 14.2+)

    /// Rows from the last applied snapshot plus UserDefaults; no CoreAudio
    /// or LaunchServices reads. A stale identity list (or, with processing
    /// off, stale playback) asks for a background gather, whose apply posts
    /// `AOMAudioAppsChanged` when the rows changed.
    func runningAudioApps() -> [AppState] {
        let now = ProcessInfo.processInfo.systemUptime
        // The mixer still lists native playback with processing switched off.
        if !isEnabled, !systemSleeping, now - playbackSnapshotAt >= 1 {
            pendingPlaybackRefresh = true
            scheduleGather(announce: false)
        }
        if now - appIdentitySnapshotAt >= Self.appIdentityTTL { scheduleGather(announce: false) }
        return currentStates(for: appIdentitySnapshot)
    }

    private func currentStates(for identities: [AppState]) -> [AppState] {
        identities.map { identity in
            var state = identity
            let d = UserDefaults.standard
            state.gain = Self.storedGain(bundleID: state.bundleID)
            state.muted = d.bool(forKey: "AOMAudioMute_\(state.bundleID)")
            state.tapped = sessions[state.pid] != nil
            state.isPlaying = playingPIDs.contains(state.pid)
            state.outputDeviceUID = d.string(forKey: "AOMAudioRoute_\(state.bundleID)")
            state.magicBoost = d.bool(forKey: "AOMAudioMagicBoost_\(state.bundleID)")
            state.overdrive = AppAudioPreferences.overdrive(bundleID: state.bundleID, defaults: d)
            state.balance = AppAudioPreferences.balance(bundleID: state.bundleID, defaults: d)
            let recovering = !recoveringAirPlayUIDs.isEmpty &&
                controlSnapshot.targetOutputUID(for: state.bundleID, defaults: d).map { recoveringAirPlayUIDs.contains($0) } == true
            state.error = airPlayBypassed || !isEnabled || recovering ? nil : errors[state.pid]
            state.processingStatus = status(pid: state.pid, bundleID: sessions[state.pid]?.bundleID ?? state.bundleID)
            // Meters have their own observable model. Do not invalidate an
            // entire application list for a changing sample peak.
            state.peakLevel = 0
            return state
        }
    }

    func addCustomApp(bundleID: String) {
        invalidateAppIdentities()
        var list = UserDefaults.standard.stringArray(forKey: "AOMAudioUserApps") ?? []
        if !list.contains(bundleID) {
            list.append(bundleID)
            UserDefaults.standard.set(list, forKey: "AOMAudioUserApps")
        }
    }

    func setRoute(uid: String?, bundleID: String) {
        UserDefaults.standard.set(uid, forKey: "AOMAudioRoute_\(bundleID)")
        for app in runningAudioApps() where app.bundleID == bundleID && app.pid > 0 {
            retryAfter.removeValue(forKey: app.pid)
            failedProcessIDs.removeValue(forKey: app.pid)
        }
        syncActiveProcesses()
    }

    func setMagicBoost(_ enabled: Bool, bundleID: String) {
        UserDefaults.standard.set(enabled, forKey: "AOMAudioMagicBoost_\(bundleID)")
        updateEffects()
    }

    /// Persists the app's stereo balance and retunes its live sessions in
    /// place (the mixer ramps to it); sync attaches an app that now needs
    /// processing only because it is off centre.
    @discardableResult
    func setBalance(_ value: Float, bundleID: String) -> Bool {
        guard bundleID != Bundle.main.bundleIdentifier,
              AppAudioPreferences.setBalance(value, bundleID: bundleID) else { return false }
        let stored = AppAudioPreferences.balance(bundleID: bundleID)
        for session in sessions.values where session.bundleID == bundleID {
            session.box.takeUnretainedValue().balance = stored
        }
        scheduleSync()
        return true
    }

    nonisolated static func property<T>(_ object: AudioObjectID, selector: AudioObjectPropertySelector,
                                                as type: T.Type) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, value) == noErr else { return nil }
        return value.pointee
    }

    static func defaultOutputDeviceUID() -> String? {
        var defOutAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var defOutID = AudioObjectID(0)
        var defOutSize = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defOutAddr, 0, nil, &defOutSize, &defOutID) == noErr else { return nil }

        let uid = AudioOutputService.string(defOutID, kAudioDevicePropertyDeviceUID)
        return uid.isEmpty ? nil : uid
    }

    static func targetOutputUID(for bundleID: String) -> String? {
        if let stored = UserDefaults.standard.string(forKey: "AOMAudioRoute_\(bundleID)"),
           AudioOutputService.devices().contains(where: { $0.uid == stored }) { return stored }
        // Keep the preference so reconnecting headphones restores the route.
        return defaultOutputDeviceUID()
    }

    // MARK: - Gain / mute / lifecycle

    /// Retune existing sessions by durable app identity. Inactive apps keep the
    /// saved settings; the normal sync path attaches only when audio is ready.
    func refreshGainAndMute(bundleID: String) {
        let gain = Self.storedGain(bundleID: bundleID)
        let muted = UserDefaults.standard.bool(forKey: "AOMAudioMute_\(bundleID)")
        for session in sessions.values where session.bundleID == bundleID {
            session.gain = gain
            session.muted = muted
            session.box.takeUnretainedValue().gain = gain
            session.box.takeUnretainedValue().muted = muted
        }
        scheduleSync()
    }

    /// Starts (or retunes) the tap session for a pid.
    func setGain(_ gain: Float, muted: Bool = false, pid: pid_t) -> Bool {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        let clamped = Mixer.clamp(gain)
        persistState(gain: clamped, muted: muted, pid: pid)
        if let session = sessions[pid] {
            session.box.takeUnretainedValue().gain = clamped
            session.box.takeUnretainedValue().muted = muted
            session.gain = clamped
            session.muted = muted
            sessions[pid] = session
            return true
        }
        // Persist quiet-app settings and arm once process objects are available.
        // All attachment policy (including failed-start suppression) lives in sync.
        syncActiveProcesses()
        return errors[pid] == nil
    }

    func stop(pid: pid_t) {
        guard let session = sessions.removeValue(forKey: pid) else { return }
        // Audit checklist 1: make teardown→attach loops visible instead of
        // guessing. Frequent lines here mean the sync loop is still churning.
        GestureLog.shared.logFromAnyThread("Audio session stopped: pid \(pid) (\(session.bundleID))", level: .noMatch)
        Self.destroy(session)
    }

    /// Bounded recovery of just the affected AirPlay receiver. Never flip the
    /// persistent master toggle (or revive it after the user turned it off),
    /// and do not disrupt unrelated local and remote audio outputs.
    @discardableResult func restartAppAudioAfterCrackle(uid: String) -> Bool {
        guard isEnabled, Self.airPlayProcessingEnabled, !uid.isEmpty,
              !crackleRestartPending else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        crackleRestarts.removeAll { now - $0 > 60 }
        guard crackleRestarts.count < 4,
              now - (crackleRestarts.last ?? -.infinity) >= 8 else { return false }
        crackleRestarts.append(now)
        crackleRestartPending = true
        GestureLog.shared.logFromAnyThread(
            "Confirmed AirPlay transport faults; reconnecting only the affected output", level: .error)
        // The audio control path runs on the main queue, never the HAL callback.
        // A bounded delay coalesces bursts and avoids rapid tap teardown.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.crackleRestartPending = false
            guard self.isEnabled, Self.airPlayProcessingEnabled else { return }
            self.retryAirPlay(uid: uid, requestedPID: 0)
        }
        return true
    }

    func stopAll() {
        pendingAirPlayPIDs.removeAll()
        for pid in Array(sessions.keys) { stop(pid: pid) }
        MainActor.assumeIsolated { SharedOutputRenderer.shared.shutdown() }
    }

    func session(pid: pid_t) -> Session? { sessions[pid] }

    private func persistState(gain: Float, muted: Bool, pid: pid_t) {
        let app = Self.mainApp(for: pid) ?? NSRunningApplication(processIdentifier: pid)
        if let bundleID = app?.bundleIdentifier, !bundleID.isEmpty {
            UserDefaults.standard.set(Double(gain), forKey: "AOMAudioGain_\(bundleID)")
            UserDefaults.standard.set(muted, forKey: "AOMAudioMute_\(bundleID)")
        }
    }

    static func storedGain(bundleID: String) -> Float {
        Mixer.clamp(Float(UserDefaults.standard.object(forKey: "AOMAudioGain_\(bundleID)") as? Double ?? 1))
    }

    // MARK: - Core Audio plumbing

    static func captureDescription(processIDs: [AudioObjectID], bundleID: String) -> CATapDescription {
        let description = CATapDescription(stereoMixdownOfProcesses: processIDs)
        description.name = "AOM App Audio \(bundleID)"
        description.isPrivate = true
        // The session owns the mute for its complete lifetime. Conditional
        // mutedWhenTapped can reopen direct audio during read interruptions;
        // buffered processed audio can still be queued on the remote receiver.
        // Every setup failure destroys this tap; the watchdog releases a failed
        // live session, restoring native playback instead of retaining silence.
        description.muteBehavior = .muted
        if #available(macOS 26.0, *) {
            description.bundleIDs = bundleID.isEmpty ? [] : [bundleID]
            // Rebuild helper membership from verified ownership. Restoring by
            // a shared helper bundle ID (e.g. WebKit.GPU) can capture another
            // app and overlap the same producer across multiple taps.
            description.isProcessRestoreEnabled = false
        }
        return description
    }

    /// `ids`: the app's process objects in `snapshot`, the same membership
    /// the apply step decided to attach for.
    private func createSession(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot,
                               gain: Float, muted: Bool) -> Session? {
        // Never mute the original producer before the remote callback clock
        // has been observed. Setup itself is asynchronous and outputs silence.
        guard let uid = snapshot.targetOutputUID(for: bundleID),
              let destination = snapshot.device(uid: uid) else { return nil }
        let isAirPlay = snapshot.isAirPlay(destination)
        if isAirPlay {
            guard Self.airPlayProcessingEnabled,
                  case .ready = MainActor.assumeIsolated({ SharedOutputRenderer.shared.prepareAirPlay(device: destination) }) else { return nil }
        }

        // 1. All CoreAudio process objects of this app (main + audio service helpers)
        let processObjIDs = ids
        guard !processObjIDs.isEmpty else { return nil }
        let description = Self.captureDescription(processIDs: processObjIDs, bundleID: bundleID)
        var tapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
        guard tapStatus == noErr, tapID != kAudioObjectUnknown else {
            errors[pid] = "Cannot capture this app’s audio (\(tapStatus)). Check Screen & System Audio Recording permission."
            return nil
        }

        // 3. The tap's UUID string
        let tapUID = description.uuid.uuidString

        // 4. Target hardware output device UID
        let outUID = uid

        // Capture-only aggregate: no microphone, hardware output streams,
        // or assumptions about the tap being the last buffer in a mixed device.
        let aggregateDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM App Audio \(pid)",
            kAudioAggregateDeviceUIDKey: "com.kyw.allofmacos.tap.\(pid).\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDict as CFDictionary, &aggregateID)
        guard aggregateStatus == noErr, aggregateID != kAudioObjectUnknown else {
            errors[pid] = "Audio capture device could not be created (\(aggregateStatus))."
            AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        if isAirPlay {
            var address = AudioOutputService.address(kAudioDevicePropertyBufferFrameSize)
            var writable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(aggregateID, &address, &writable) == noErr, writable.boolValue {
                var preferred: UInt32 = 1024
                if let range = Self.property(aggregateID, selector: kAudioDevicePropertyBufferFrameSizeRange, as: AudioValueRange.self),
                   range.mMinimum.isFinite, range.mMaximum.isFinite,
                   range.mMinimum >= 1, range.mMaximum >= range.mMinimum, range.mMaximum <= 32768 {
                    preferred = UInt32(min(range.mMaximum, max(range.mMinimum, Double(preferred))))
                }
                _ = AudioObjectSetPropertyData(aggregateID, &address, 0, nil, 4, &preferred)
            }
        }
        guard let format = Self.property(tapID, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              Self.supports(format) else {
            errors[pid] = "The app audio format or selected output is unavailable."
            AudioHardwareDestroyAggregateDevice(aggregateID)
            AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        let sampleRate = format.mSampleRate
        let mixer = MixerBox(gain: gain, muted: muted,
                             magicBoost: UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(bundleID)"),
                             eq: Self.appEQ(bundleID: bundleID, sampleRate: SharedOutputRenderer.sampleRate))
        let appBoost = UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(bundleID)") ? 1 : 0
        mixer.setEffects(app: Self.appEQ(bundleID: bundleID, sampleRate: SharedOutputRenderer.sampleRate),
                         master: Self.masterEQ(sampleRate: SharedOutputRenderer.sampleRate, outputUID: outUID),
                         appBoost: appBoost)
        mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: bundleID))
        mixer.overdrive = AppAudioPreferences.overdrive(bundleID: bundleID)
        mixer.balance = AppAudioPreferences.balance(bundleID: bundleID)
        mixer.deviceGain = snapshot.softwareGain(uid: outUID)
        let device = destination
        // Overdrive on an AirPlay output releases like the network bus.
        mixer.usesNetworkDynamics = isAirPlay
        let transport = AppAudioTransport(sampleRate: sampleRate, bufferedForAirPlay: isAirPlay)
        // Add only a software render source; the hardware graph remains fixed.
        guard let source = MainActor.assumeIsolated({ SharedOutputRenderer.shared.addSource(
            uid: outUID, device: device,
            render: { transport.render(frames: $0, output: $1, mixer: mixer, allowWaiting: isAirPlay) }) }) else {
            errors[pid] = "Cannot play through \(device.name). Choose another output or reconnect it."
            AudioHardwareDestroyAggregateDevice(aggregateID); AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        var procID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, inputTime, _, _ in
            let stamp = inputTime.pointee
            transport.capture(input, sampleTime: stamp.mFlags.contains(.sampleTimeValid) ? stamp.mSampleTime : -1)
        }
        guard procStatus == noErr, let procID else {
            errors[pid] = "Audio capture could not start (\(procStatus)). Check Screen & System Audio Recording permission."
            MainActor.assumeIsolated { SharedOutputRenderer.shared.removeSource(source) }
            AudioHardwareDestroyAggregateDevice(aggregateID); AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        let startStatus = AudioDeviceStart(aggregateID, procID)
        guard startStatus == noErr else {
            errors[pid] = "Audio capture was refused (\(startStatus)). Check Screen & System Audio Recording permission."
            MainActor.assumeIsolated { SharedOutputRenderer.shared.removeSource(source) }
            AudioDeviceDestroyIOProcID(aggregateID, procID)
            AudioHardwareDestroyAggregateDevice(aggregateID); AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        let box = Unmanaged.passRetained(mixer)
        let session = Session(pid: pid, bundleID: bundleID, tapID: tapID, aggregateID: aggregateID,
                              procID: procID, box: box, gain: gain, muted: muted)
        session.processIDs = processObjIDs.sorted()
        session.tapDescription = description
        session.outputUID = outUID
        session.sampleRate = sampleRate
        session.outputSampleRate = SharedOutputRenderer.sampleRate
        session.isAirPlay = isAirPlay
        session.transport = transport
        session.sourceToken = source
        let eventName = "app:" + (bundleID.isEmpty ? "pid-\(pid)" : bundleID)
        session.eventSource = AudioEventLog.shared.register(name: eventName, rings: [transport.events, transport.captureEvents]) { [weak transport] in
            transport?.eventCounters ?? [:]
        }
        AudioEventLog.shared.record(.tapAttached, source: eventName, value: Int64(processObjIDs.count),
                                    detail: "pid \(pid), \(processObjIDs.count) process objects, to \(device.name)")
        return session
    }

    /// AirPlay direct: the app's muted tap and the AirPlay device in one
    /// private aggregate (the device is the clock; the tap is drift
    /// compensated to it) and one IOProc running the app's chain at the
    /// aggregate's rate. No buffer size is written: the AirPlay device keeps
    /// its 128 frames whatever is asked.
    private func createDirectSession(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot,
                                     gain: Float, muted: Bool) -> Session? {
        guard let uid = snapshot.targetOutputUID(for: bundleID),
              let device = snapshot.device(uid: uid), snapshot.isAirPlay(device), !ids.isEmpty else { return nil }
        let description = Self.captureDescription(processIDs: ids, bundleID: bundleID)
        var tapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
        guard tapStatus == noErr, tapID != kAudioObjectUnknown else {
            errors[pid] = "Cannot capture this app’s audio (\(tapStatus)). Check Screen & System Audio Recording permission."
            return nil
        }
        let aggregateDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM App Audio \(pid)",
            kAudioAggregateDeviceUIDKey: "com.kyw.allofmacos.tap.\(pid).\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: device.uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: device.uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDict as CFDictionary, &aggregateID)
        guard aggregateStatus == noErr, aggregateID != kAudioObjectUnknown else {
            errors[pid] = "Audio capture device could not be created (\(aggregateStatus))."
            AudioHardwareDestroyProcessTap(tapID)
            return nil
        }
        func discard() {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            AudioHardwareDestroyProcessTap(tapID)
        }
        guard let format = Self.property(tapID, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              Self.supports(format),
              let rate = Self.property(aggregateID, selector: kAudioDevicePropertyNominalSampleRate, as: Float64.self),
              rate.isFinite, rate > 0 else {
            errors[pid] = "The app audio format or selected output is unavailable."
            discard()
            return nil
        }
        // The chain runs at the device's rate: EQ, Magic Boost and Overdrive
        // are built for it (a rate change rebuilds the session).
        let boost = UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(bundleID)")
        let mixer = MixerBox(gain: gain, muted: muted, magicBoost: boost,
                             eq: Self.appEQ(bundleID: bundleID, sampleRate: rate), sampleRate: rate)
        mixer.setEffects(app: Self.appEQ(bundleID: bundleID, sampleRate: rate),
                         master: Self.masterEQ(sampleRate: rate, outputUID: uid), appBoost: boost ? 1 : 0)
        mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: bundleID))
        mixer.overdrive = AppAudioPreferences.overdrive(bundleID: bundleID)
        mixer.balance = AppAudioPreferences.balance(bundleID: bundleID)
        mixer.deviceGain = snapshot.softwareGain(uid: uid)
        let eventName = "app:" + (bundleID.isEmpty ? "pid-\(pid)" : bundleID)
        let stream: AirPlayDirectStream
        do {
            stream = try AirPlayDirectStream(aggregateID: aggregateID, device: device, mixer: mixer, eventName: eventName,
                                             onReconfigure: { [weak self] in DispatchQueue.main.async { self?.scheduleSync() } })
        } catch AirPlayDirectStream.SetupError.start(let status) {
            errors[pid] = "Audio capture could not start (\(status)). Check Screen & System Audio Recording permission."
            discard()
            return nil
        } catch {
            // 7.3.1 (audit AUD-05): the error itself (and its OSStatus) is kept.
            let code = (error as NSError).code
            errors[pid] = "The app audio format or selected output is unavailable (\(code))."
            GestureLog.shared.logFromAnyThread("Direct AirPlay setup for \(eventName) failed: \(error) (\(code))", level: .error)
            discard()
            return nil
        }
        let startStatus = stream.start()
        guard startStatus == noErr else {
            errors[pid] = "Audio capture was refused (\(startStatus)). Check Screen & System Audio Recording permission."
            Self.directTeardown.async {
                stream.stop()
                AudioHardwareDestroyAggregateDevice(aggregateID)
                AudioHardwareDestroyProcessTap(tapID)
            }
            return nil
        }
        let box = Unmanaged.passRetained(mixer)
        let session = Session(pid: pid, bundleID: bundleID, tapID: tapID, aggregateID: aggregateID,
                              procID: nil, box: box, gain: gain, muted: muted)
        session.processIDs = ids.sorted()
        session.tapDescription = description
        session.outputUID = uid
        session.sampleRate = rate
        session.outputSampleRate = rate
        session.isAirPlay = true
        session.stream = stream
        session.eventSource = AudioEventLog.shared.register(name: eventName, rings: [stream.events]) { [weak stream] in
            stream?.eventCounters ?? [:]
        }
        AudioEventLog.shared.record(.tapAttached, source: eventName, value: Int64(ids.count),
                                    detail: "pid \(pid), \(ids.count) process objects, to \(device.name)")
        AudioEventLog.shared.record(.outputStarted, source: eventName,
                                    detail: "AirPlay direct, \(Int(rate.rounded())) Hz, \(stream.ioFrames)-frame IO")
        return session
    }

    /// Direct sessions stop here, off main: a 5 ms fade-out (waited for up to
    /// 30 ms), then IO, the IOProc, the aggregate and the tap, in that order.
    private static let directTeardown = DispatchQueue(label: "com.kyw.allofmacos.audio.direct.teardown", qos: .userInitiated)

    private static func supports(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatID == kAudioFormatLinearPCM &&
        format.mFormatFlags & kAudioFormatFlagIsFloat != 0 &&
        format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 &&
        format.mBitsPerChannel == 32 && (1...2).contains(format.mChannelsPerFrame) &&
        format.mSampleRate.isFinite && format.mSampleRate > 0
    }

    /// `runningOutput`: the snapshot's playing process objects.
    private func updateProcesses(_ session: Session, ids: [AudioObjectID], runningOutput: Set<AudioObjectID>) -> Bool {
        guard ids != session.processIDs else { session.membership.settle(); return true }
        // An empty snapshot during helper replacement is transient. Keep the
        // tap alive; the next process-list notification updates its membership.
        guard !ids.isEmpty, let description = session.tapDescription else { return true }
        // Crackle audit 3.3.2, follow-up: browsers' helper processes flap in
        // and out of the process list, and every write of the tap
        // description can glitch the tap's stream. A membership change is
        // applied once it holds for two syncs; a new member that is already
        // producing output joins at once (otherwise it would play natively,
        // unmuted, until then), and a member still producing output is
        // never dropped.
        let current = Set(session.processIDs)
        let outputting = current.union(ids).intersection(runningOutput)
        guard let next = session.membership.propose(Set(ids), current: current, outputting: outputting) else {
            return true
        }
        let members = next.sorted()
        let previous = session.processIDs
        description.processes = members
        var value = Unmanaged.passUnretained(description).toOpaque()
        var address = AudioOutputService.address(kAudioTapPropertyDescription)
        let result = AudioObjectSetPropertyData(session.tapID, &address, 0, nil,
                                                UInt32(MemoryLayout.size(ofValue: value)), &value)
        guard result == noErr else {
            // Retargeting a freshly created tap fails transiently — CoreAudio
            // is still publishing the process objects the tap itself changed.
            // Destroying the session here paused every video exactly 1 s after
            // attach. Keep the tap (the main process still gets captured) and
            // retry membership on the next tick.
            description.processes = previous
            GestureLog.shared.logFromAnyThread("Tap membership update deferred (\(result)) — keeping the session", level: .noMatch)
            return true
        }
        session.processIDs = members
        session.tapRewrites += 1
        if let events = session.eventSource {
            AudioEventLog.shared.record(.tapRewrite, source: events.name, value: Int64(members.count),
                                        detail: "\(previous.count) → \(members.count) process objects")
        }
        return true
    }

    private func moveOutput(_ session: Session, device: AudioOutputDevice, isAirPlay: Bool) -> Bool {
        guard let transport = session.transport else { return false }
        let mixer = session.box.takeUnretainedValue()
        // Bridge, don't break: the new source is added before the old one is
        // removed. A failed add must leave the session playing through its
        // existing output — losing the device is what pauses every player.
        // 3.3.3 (A02): the new output renders as its own consumer and gets
        // the stream once the old one has faded out (no frame pulled twice,
        // one DSP state; see AppAudioTransport.beginHandover).
        let consumer = transport.makeConsumer()
        guard let source = MainActor.assumeIsolated({ SharedOutputRenderer.shared.addSource(
            uid: device.uid, device: device,
            render: { transport.render(frames: $0, output: $1, mixer: mixer, allowWaiting: isAirPlay,
                                       consumer: consumer) }) }) else { return false }
        transport.beginHandover(to: consumer)
        if let old = session.sourceToken {
            MainActor.assumeIsolated { SharedOutputRenderer.shared.removeSource(old) }
        }
        transport.setBufferedForAirPlay(source.isAirPlay)
        mixer.usesNetworkDynamics = source.isAirPlay
        session.isAirPlay = source.isAirPlay
        if let events = session.eventSource {
            AudioEventLog.shared.record(.outputMoved, source: events.name,
                                        detail: "\(session.outputUID.isEmpty ? "none" : session.outputUID) → \(device.uid) (\(device.name))")
        }
        session.sourceToken = source
        session.outputUID = device.uid
        // 3.3.3 (S04): the master EQ's device stage follows the output (a
        // headphone curve switches in or out; a 10 ms EQ crossfade inside
        // the hand-over's fades).
        mixer.setEffects(app: Self.appEQ(bundleID: session.bundleID, sampleRate: mixer.sampleRate),
                         master: Self.masterEQ(sampleRate: mixer.sampleRate, outputUID: device.uid),
                         appBoost: UserDefaults.standard.bool(forKey: "AOMAudioMagicBoost_\(session.bundleID)") ? 1 : 0)
        return true
    }

    /// `recover` is false for capture failures: an app whose audio cannot be
    /// tapped (for example offloaded playback) must not be re-muted in a loop.
    private func failAirPlay(_ session: Session, message: String, recover: Bool = true) {
        let key = "\(session.outputUID)|\(session.bundleID)"
        stop(pid: session.pid)
        errors[session.pid] = message
        airPlayCaptureFailures[key] = message
        retryAfter[session.pid] = .infinity
        failedProcessIDs[session.pid] = session.processIDs
        GestureLog.shared.logFromAnyThread(message, level: .error)
        if recover { scheduleAirPlayRecovery(uid: session.outputUID) }
    }

    /// Native playback is already restored when this runs; the retry only
    /// re-attaches capture once the receiver is reachable again.
    private func scheduleAirPlayRecovery(uid: String) {
        guard !uid.isEmpty, isEnabled, Self.airPlayProcessingEnabled,
              !recoveringAirPlayUIDs.contains(uid) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var entry = airPlayAutoRetries[uid] ?? (0, 0)
        if now - entry.lastAttempt > 300 { entry.count = 0 }
        guard entry.count < Self.airPlayRetryDelays.count else { return }
        let delay = Self.airPlayRetryDelays[entry.count]
        entry.count += 1
        entry.lastAttempt = now
        airPlayAutoRetries[uid] = entry
        recoveringAirPlayUIDs.insert(uid)
        GestureLog.shared.logFromAnyThread(String(format: "AirPlay output will reconnect in %.2f s", delay), level: .noMatch)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.recoveringAirPlayUIDs.remove(uid)
            guard self.isEnabled, Self.airPlayProcessingEnabled else { return }
            self.retryAirPlay(uid: uid, requestedPID: 0)
        }
    }

    private func fail(_ session: Session, message: String) {
        // Last-resort restore after in-place recovery failed. Suppress repeated
        // tap creation until explicit recovery or a genuine topology change.
        stop(pid: session.pid)
        errors[session.pid] = message
        retryAfter[session.pid] = .infinity
        failedProcessIDs[session.pid] = controlSnapshot.objectsByOwner[session.pid] ?? []
        GestureLog.shared.logFromAnyThread(message, level: .error)
    }

    static func destroy(_ session: Session) {
        if let stream = session.stream {
            session.stream = nil
            if let events = session.eventSource {
                AudioEventLog.shared.unregister(events)
                session.eventSource = nil
                AudioEventLog.shared.record(.tapDetached, source: events.name, detail: "pid \(session.pid)")
            }
            let box = session.box, aggregateID = session.aggregateID, tapID = session.tapID
            directTeardown.async {
                stream.stop()
                AudioHardwareDestroyAggregateDevice(aggregateID)
                AudioHardwareDestroyProcessTap(tapID)
                // The IOProc that used the mixer is gone.
                box.release()
            }
            return
        }
        // Stop both callbacks before releasing the transport, mixer or tap.
        if let procID = session.procID {
            AudioDeviceStop(session.aggregateID, procID)
            AudioDeviceDestroyIOProcID(session.aggregateID, procID)
            session.procID = nil
        }
        if let source = session.sourceToken {
            MainActor.assumeIsolated { SharedOutputRenderer.shared.removeSource(source) }
            session.sourceToken = nil
        }
        if let events = session.eventSource {
            AudioEventLog.shared.unregister(events)
            session.eventSource = nil
            AudioEventLog.shared.record(.tapDetached, source: events.name, detail: "pid \(session.pid)")
        }
        session.transport = nil
        session.box.release()
        AudioHardwareDestroyAggregateDevice(session.aggregateID)
        AudioHardwareDestroyProcessTap(session.tapID)
    }
}

/// Per-app stereo balance, -1 (full left) … 0 (centre) … +1 (full right).
/// Linear balance law: the centre is unity on both sides and moving away
/// only attenuates the opposite side, so balancing never makes an app louder.
nonisolated enum AudioBalance {
    static func clamp(_ value: Float) -> Float { value.isFinite ? min(max(value, -1), 1) : 0 }

    /// Whole-percent steps; anything that rounds to 0 % is centre (never -0).
    static func stepped(_ value: Float) -> Float {
        let stepped = (clamp(value) * 100).rounded() / 100
        return stepped == 0 ? 0 : stepped
    }

    /// left = min(1, 1 − b), right = min(1, 1 + b).
    static func sideGains(_ balance: Float) -> (left: Float, right: Float) {
        let b = clamp(balance)
        return (min(1, 1 - b), min(1, 1 + b))
    }

    static func percent(_ balance: Float) -> Int { Int((abs(clamp(balance)) * 100).rounded()) }

    /// VoiceOver value: "Center", "30% left", "30% right".
    static func spokenValue(_ balance: Float) -> String {
        let amount = percent(balance)
        guard amount > 0 else { return "Center" }
        return "\(amount)% \(balance < 0 ? "left" : "right")"
    }

    /// Compact readout beside the slider: "C", "30% L", "30% R".
    static func shortLabel(_ balance: Float) -> String {
        let amount = percent(balance)
        guard amount > 0 else { return "C" }
        return "\(amount)% \(balance < 0 ? "L" : "R")"
    }
}

/// Five-millisecond, sample-counted ramps stay continuous across callback sizes.
struct AudioGainRamp {
    private(set) var current: Float
    private var target: Float
    private var remaining = 0
    init(_ value: Float) { current = value; target = value }
    mutating func setTarget(_ value: Float) {
        guard value != target else { return }
        target = value
        remaining = 240
    }
    mutating func next() -> Float {
        if remaining > 0 {
            current += (target - current) / Float(remaining)
            remaining -= 1
        }
        return current
    }
}

/// Control writes are short and synchronized. The audio callback never waits
/// for the UI; it retains the previous render configuration on contention.
/// Rendering is block based: EQ, Magic Boost, volume with balance and Volume
/// Overdrive run over preallocated deinterleaved chunks.
final class MixerBox {
    static let chunk = 512
    private let lock = NSLock()
    private var desiredGain: Float
    private var desiredMuted: Bool
    private var desiredBoost: Bool
    private var desiredOverdrive: Float = 1
    private var desiredDeviceGain: Float = 1
    private var peak: Float = 0
    var peakLevel: Float {
        lock.lock(); defer { lock.unlock() }; return peak
    }
    func publishPeak(_ value: Float) {
        guard lock.try() else { return }
        peak = value
        lock.unlock()
    }
    private var desiredAppEQ: AudioEQProcessor
    private var desiredMasterEQ: AudioEQProcessor
    private var desiredEQHeadroom: Float
    fileprivate var renderEQHeadroom: Float
    fileprivate var gainRamp: AudioGainRamp
    private var hasRendered = false
    fileprivate var previousAppEQ: AudioEQProcessor?
    fileprivate var previousMasterEQ: AudioEQProcessor?
    fileprivate var previousEQHeadroom: Float = 1
    fileprivate var eqTransitionRemaining = 0
    fileprivate var renderGain: Float
    fileprivate var renderMuted: Bool
    /// SoundSource-style Magic Boost: on or off, no strength levels.
    fileprivate var renderBoost = false
    fileprivate var renderOverdrive: Float = 1
    fileprivate var renderDeviceGain: Float = 1
    fileprivate var appEQ: AudioEQProcessor
    fileprivate var masterEQ: AudioEQProcessor
    /// The rate the chain runs at: the shared renderer's for queued
    /// sessions, the aggregate's nominal rate on the AirPlay direct path.
    let sampleRate: Double
    fileprivate let boostProcessor: AudioMagicBoost
    /// 3.3.3 (S06): the app's Magic Boost preset (an index into
    /// `AudioBoostPreset.all`); the processor takes it up lock-free.
    var boostPreset: Int {
        get { boostProcessor.presetIndex }
        set { boostProcessor.setPreset(index: newValue) }
    }
    /// Volume Overdrive. While the app plays to AirPlay (`usesNetworkDynamics`)
    /// its limiter releases like the network bus; the release switches in
    /// place (3.3.2 review: a second, preallocated processor took over with a
    /// stale delay line, which could click when an overdriven app moved).
    fileprivate let overdriveProcessor: AudioVolumeOverdrive
    private let networkDynamicsFlag = AudioAtomicCounter()
    /// Snapshot per callback (render thread only).
    fileprivate var renderNetworkDynamics = false
    /// Set on the control thread when the app's output is (or stops being)
    /// an AirPlay receiver; one atomic load per callback.
    var usesNetworkDynamics: Bool {
        get { networkDynamicsFlag.load() == 1 }
        set { networkDynamicsFlag.store(newValue ? 1 : 0) }
    }
    /// EQ processors the render thread retired, freed later on the control
    /// thread (`setEffects`) so no deinit/free runs on the mix thread.
    private var retiredAppEQ: AudioEQProcessor?
    private var retiredMasterEQ: AudioEQProcessor?
    fileprivate let left: UnsafeMutablePointer<Float>
    fileprivate let right: UnsafeMutablePointer<Float>
    fileprivate let previousLeft: UnsafeMutablePointer<Float>
    fileprivate let previousRight: UnsafeMutablePointer<Float>
    var inputBufferOffset = 0 // immutable once the IOProc starts
    var leftOutputChannel = 0
    var rightOutputChannel = 1
    /// Stereo balance is published lock-free into this preallocated box: the
    /// control thread stores the clamped value's bit pattern and the render
    /// callback loads it once per callback (no lock, allocation or ObjC call),
    /// then ramps each side over the same 5 ms as the gain.
    private let balanceBits = AudioAtomicCounter(UInt64(Float(0).bitPattern))
    fileprivate var leftBalanceRamp = AudioGainRamp(1)
    fileprivate var rightBalanceRamp = AudioGainRamp(1)
    private var balanceStarted = false

    /// -1 (left) … 0 (centre) … +1 (right).
    var balance: Float {
        get { Float(bitPattern: UInt32(truncatingIfNeeded: balanceBits.load())) }
        set { balanceBits.store(UInt64(AudioBalance.clamp(newValue).bitPattern)) }
    }

    var deviceGain: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredDeviceGain }
        set { lock.lock(); desiredDeviceGain = Mixer.clamp(newValue); lock.unlock() }
    }
    var gain: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredGain }
        set { lock.lock(); desiredGain = Mixer.clamp(newValue); lock.unlock() }
    }
    var muted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return desiredMuted }
        set { lock.lock(); desiredMuted = newValue; lock.unlock() }
    }
    var magicBoost: Bool {
        get { lock.lock(); defer { lock.unlock() }; return desiredBoost }
        set { lock.lock(); desiredBoost = newValue; lock.unlock() }
    }
    /// Volume Overdrive multiplier, 1...4 (100–400 %), limited after gain.
    var overdrive: Float {
        get { lock.lock(); defer { lock.unlock() }; return desiredOverdrive }
        set { lock.lock(); desiredOverdrive = AudioVolumeOverdrive.clamp(newValue); lock.unlock() }
    }
    init(gain: Float, muted: Bool, magicBoost: Bool = false, eq: AudioEQ = AudioEQ(),
         sampleRate: Double = SharedOutputRenderer.sampleRate) {
        let rate = sampleRate.isFinite && sampleRate > 0 ? sampleRate : SharedOutputRenderer.sampleRate
        self.sampleRate = rate
        boostProcessor = AudioMagicBoost(sampleRate: rate)
        overdriveProcessor = AudioVolumeOverdrive(sampleRate: rate, chunk: MixerBox.chunk)
        desiredGain = Mixer.clamp(gain); renderGain = Mixer.clamp(gain)
        gainRamp = AudioGainRamp(muted ? 0 : Mixer.clamp(gain))
        desiredMuted = muted; renderMuted = muted
        desiredBoost = magicBoost
        let app = AudioEQProcessor(eq), master = AudioEQProcessor(AudioEQ(sampleRate: eq.sampleRate))
        desiredAppEQ = app; appEQ = app
        desiredMasterEQ = master; masterEQ = master
        let headroom = AudioEQ.headroomGain(app: eq, master: master.eq)
        desiredEQHeadroom = headroom; renderEQHeadroom = headroom
        left = .allocate(capacity: Self.chunk); left.initialize(repeating: 0, count: Self.chunk)
        right = .allocate(capacity: Self.chunk); right.initialize(repeating: 0, count: Self.chunk)
        previousLeft = .allocate(capacity: Self.chunk); previousLeft.initialize(repeating: 0, count: Self.chunk)
        previousRight = .allocate(capacity: Self.chunk); previousRight.initialize(repeating: 0, count: Self.chunk)
    }
    deinit {
        left.deallocate(); right.deallocate(); previousLeft.deallocate(); previousRight.deallocate()
    }
    /// `appBoost` is the Magic Boost switch (any value above zero is on).
    func setEffects(app: AudioEQ, master: AudioEQ, appBoost: Int) {
        // Coefficients and headroom are prepared on the control thread. The
        // audio callback uses its previous configuration on lock contention.
        lock.lock(); defer { lock.unlock() }
        if desiredAppEQ.eq != app || desiredMasterEQ.eq != master {
            desiredEQHeadroom = AudioEQ.headroomGain(app: app, master: master)
            // Both chains need independent histories during a crossfade, even
            // if only one EQ changed. Never process the same filter twice.
            desiredAppEQ = AudioEQProcessor(app)
            desiredMasterEQ = AudioEQProcessor(master)
        }
        desiredBoost = appBoost > 0
        // Free what the render thread retired (this thread, under the lock
        // the render thread only try-locks).
        retiredAppEQ = nil; retiredMasterEQ = nil
    }
    fileprivate func beginRender() {
        renderNetworkDynamics = networkDynamicsFlag.load() == 1
        // An AirPlay route releases Overdrive's limiter like the network bus,
        // switched in place (no second limiter, no stale delay line).
        overdriveProcessor.useNetworkRelease(renderNetworkDynamics)
        // Balance does not wait on the control lock below: one atomic load
        // per callback. The first callback starts at the target; changes ramp.
        let sides = AudioBalance.sideGains(balance)
        if balanceStarted {
            leftBalanceRamp.setTarget(sides.left); rightBalanceRamp.setTarget(sides.right)
        } else {
            leftBalanceRamp = AudioGainRamp(sides.left); rightBalanceRamp = AudioGainRamp(sides.right)
            balanceStarted = true
        }
        guard lock.try() else { return }
        renderGain = desiredGain; renderMuted = desiredMuted
        renderBoost = desiredBoost
        renderOverdrive = desiredOverdrive
        renderDeviceGain = desiredDeviceGain
        if !hasRendered || (eqTransitionRemaining == 0 && appEQ !== desiredAppEQ) {
            if hasRendered {
                // The processor dropped here would be freed on the render
                // (AirPlay mix) thread; park it for `setEffects` instead.
                // A swap needs a new desired chain, which only `setEffects`
                // makes after emptying these slots, so they are free here.
                if retiredAppEQ == nil { retiredAppEQ = previousAppEQ }
                if retiredMasterEQ == nil { retiredMasterEQ = previousMasterEQ }
                previousAppEQ = appEQ; previousMasterEQ = masterEQ
                previousEQHeadroom = renderEQHeadroom
                eqTransitionRemaining = 480
            }
            renderEQHeadroom = desiredEQHeadroom
            if !hasRendered {
                // `setEffects` may have replaced the initial chain before the
                // first callback: park those processors too, or their deinit
                // (a free) would run here, on the render (AirPlay mix) thread.
                if retiredAppEQ == nil, appEQ !== desiredAppEQ { retiredAppEQ = appEQ }
                if retiredMasterEQ == nil, masterEQ !== desiredMasterEQ { retiredMasterEQ = masterEQ }
            }
            appEQ = desiredAppEQ; masterEQ = desiredMasterEQ
        }
        let target = renderMuted ? 0 : renderGain * renderDeviceGain
        if !hasRendered { gainRamp = AudioGainRamp(target); hasRendered = true }
        else { gainRamp.setTarget(target) }
        lock.unlock()
    }

    /// Headroom + app EQ + master EQ over the current chunk, crossfading a
    /// replaced curve for 10 ms.
    fileprivate func filter(frames: Int) {
        let transition = eqTransitionRemaining > 0 && previousAppEQ != nil && previousMasterEQ != nil
        if transition, let previousAppEQ, let previousMasterEQ {
            for frame in 0..<frames {
                previousLeft[frame] = left[frame] * previousEQHeadroom
                previousRight[frame] = right[frame] * previousEQHeadroom
            }
            previousAppEQ.process(previousLeft, frames: frames, channel: 0)
            previousAppEQ.process(previousRight, frames: frames, channel: 1)
            previousMasterEQ.process(previousLeft, frames: frames, channel: 0)
            previousMasterEQ.process(previousRight, frames: frames, channel: 1)
        }
        if renderEQHeadroom != 1 {
            for frame in 0..<frames { left[frame] *= renderEQHeadroom; right[frame] *= renderEQHeadroom }
        }
        appEQ.process(left, frames: frames, channel: 0)
        appEQ.process(right, frames: frames, channel: 1)
        masterEQ.process(left, frames: frames, channel: 0)
        masterEQ.process(right, frames: frames, channel: 1)
        guard transition else { return }
        for frame in 0..<frames where eqTransitionRemaining > 0 {
            let blend = Float(481 - eqTransitionRemaining) / 480
            left[frame] = previousLeft[frame] + (left[frame] - previousLeft[frame]) * blend
            right[frame] = previousRight[frame] + (right[frame] - previousRight[frame]) * blend
            eqTransitionRemaining -= 1
        }
    }
}

/// Routes by channel count, not buffer count: mono, interleaved stereo and
/// planar stereo all share the same gain/mute/EQ path. Extra outputs are silent.
nonisolated enum Mixer {
    static func clamp(_ gain: Float) -> Float { gain.isFinite ? min(max(gain, 0), 2) : 1 }

    static func mix(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>, box: MixerBox) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs {
            if let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
                vDSP_vclr(data, 1, vDSP_Length(Int(buffer.mDataByteSize) / MemoryLayout<Float32>.stride))
            }
        }
        var peak: Float = 0
        defer { box.publishPeak(peak) }
        guard box.inputBufferOffset < inputs.count else { return }
        box.beginRender()
        let first = inputs[box.inputBufferOffset]
        let planar = first.mNumberChannels == 1 && inputs.count > box.inputBufferOffset + 1
        let channels = planar ? 2 : Int(first.mNumberChannels)
        guard channels > 0, let leftInput = first.mData?.assumingMemoryBound(to: Float.self) else { return }
        let second = planar ? inputs[box.inputBufferOffset + 1] : first
        let rightInput = planar ? second.mData?.assumingMemoryBound(to: Float.self) : leftInput
        var frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * Int(first.mNumberChannels))
        if planar { frames = min(frames, Int(second.mDataByteSize) / MemoryLayout<Float>.size) }
        let outputChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard outputChannels > 0 else { return }
        // Balance needs a stereo source and a stereo destination. A mono
        // input is duplicated to both sides and a mono output sums them, so
        // attenuating one side there would only lose level: left untouched.
        // Only the first two input channels form the app's bus, so a wider
        // input is balanced on exactly those two.
        let balanced = channels >= 2 && outputChannels >= 2
        var offset = 0
        while offset < frames {
            let count = min(MixerBox.chunk, frames - offset)
            for index in 0..<count {
                let frame = offset + index
                let l = leftInput[planar ? frame : frame * channels]
                let r = planar ? (rightInput?[frame] ?? 0) : leftInput[frame * channels + min(1, channels - 1)]
                box.left[index] = l.isFinite ? l : 0
                box.right[index] = r.isFinite ? r : 0
            }
            box.filter(frames: count)
            box.boostProcessor.process(left: box.left, right: box.right, frames: count, enabled: box.renderBoost)
            for index in 0..<count {
                let gain = box.gainRamp.next()
                // Both side ramps advance every sample, so a bypassed block
                // never leaves them behind their target.
                let leftBalance = box.leftBalanceRamp.next(), rightBalance = box.rightBalanceRamp.next()
                box.left[index] *= balanced ? gain * leftBalance : gain
                box.right[index] *= balanced ? gain * rightBalance : gain
            }
            // No class reference is copied into a local here (no retain on
            // the render thread). One Overdrive whose release follows the
            // route (`beginRender`).
            box.overdriveProcessor.process(left: box.left, right: box.right, frames: count,
                                           multiplier: box.renderOverdrive)
            for index in 0..<count {
                let frame = offset + index
                // Preserve peaks until the linked limiter on the final summing bus.
                let l = box.left[index].isFinite ? box.left[index] : 0
                let r = box.right[index].isFinite ? box.right[index] : 0
                peak = max(peak, max(abs(l), abs(r)))
                var channel = 0
                for buffer in outputs {
                    let width = Int(buffer.mNumberChannels)
                    if width > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self),
                       frame < Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * width) {
                        for slot in 0..<width {
                            let target = channel + slot
                            data[frame * width + slot] = outputChannels == 1 ? (l + r) * 0.5
                                : (target == box.leftOutputChannel ? l : (target == box.rightOutputChannel ? r : 0))
                        }
                    }
                    channel += width
                }
            }
            offset += count
        }
    }
}

/// Tap membership debounce (crackle audit 3.3.2, follow-up). Every sync
/// (once a second, plus CoreAudio notifications) rewrote the tap description
/// whenever an app's set of process objects changed, and browsers' helper
/// processes come and go constantly; each rewrite can glitch the tap stream.
/// Pure and main-thread only.
struct TapMembershipDebounce: Equatable {
    /// Syncs a changed membership must hold before it is applied.
    static let confirmations = 2
    private(set) var pending: Set<AudioObjectID>?
    private(set) var seen = 0

    /// `proposed`: the app's process objects now; `current`: the tap's
    /// members; `outputting`: those (of either) whose
    /// kAudioProcessPropertyIsRunningOutput is set. Returns the membership to
    /// write now, or nil to leave the tap as it is.
    mutating func propose(_ proposed: Set<AudioObjectID>, current: Set<AudioObjectID>,
                          outputting: Set<AudioObjectID>) -> Set<AudioObjectID>? {
        // A member that still produces output is never dropped.
        let effective = proposed.union(current.intersection(outputting))
        guard !effective.isEmpty, effective != current else { settle(); return nil }
        // A new member already playing joins at once: until it is in the
        // muted tap its audio plays natively, beside the captured copy.
        if !effective.subtracting(current).isDisjoint(with: outputting) { settle(); return effective }
        if pending == effective { seen += 1 } else { pending = effective; seen = 1 }
        guard seen >= Self.confirmations else { return nil }
        settle()
        return effective
    }

    /// The tap matches the app again (or a change was applied).
    mutating func settle() { pending = nil; seen = 0 }
}
