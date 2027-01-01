import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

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
        /// The output that is being started for this app to go over to.
        var movingTo: AudioDeviceID?
        var transport: AppAudioTransport?
        /// The output is an AirPlay receiver (either path).
        var isAirPlay = false
        /// One aggregate with the AirPlay device in it and one IOProc
        /// (`AirPlayDirectStream`): no transport, no shared-renderer source.
        var isDirect: Bool { stream != nil }
        var stream: AirPlayDirectStream?
        /// 7.38 (HomePod report): the receiver as incidents name it (a hash
        /// of its UID; no name or UID kept).
        var receiverKey: String { stream?.receiverKey ?? AudioReceiverKey.make(uid: outputUID) }
        /// 7.28 (audio review P0-2): a muted app on the direct path: its
        /// `.muted` tap and nothing else (no aggregate, no IOProc).
        var muteOnly = false
        /// 9.2: a local session with nothing to play: its app is muted, or
        /// silent for a minute. No output is held for it; the tap stays, so
        /// the app is never heard at its own level.
        var isResting = false
        /// Whether the capture's IO is started. A muted app needs none; for
        /// a silent one macOS holds it until the app makes a sound.
        var captures = false
        /// Direct path: when the app last played (idle detach).
        var lastPlayingAt = ProcessInfo.processInfo.systemUptime
        /// 8.10: sweeps in a row whose system tap list lacked this mute-only tap.
        var missingTapStrikes = 0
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

    var sessions: [pid_t: Session] = [:]
    /// 9.2: apps whose capture is being made off the main thread; the ticket
    /// tells a stopped or newer try apart.
    var attaching: [pid_t: UUID] = [:]
    /// 8.10 (analysis report P1-1): apps whose app-specific local tap went
    /// after an hour of silence; attached again only when they play.
    private var idleReleasedPIDs = Set<pid_t>()
    /// Until when sweeps read processes' input state (7.28).
    private var inputInterestUntil: TimeInterval = -.infinity

    /// 7.38 (HomePod report, phase 1): a session's path change and why, in
    /// the event log before it happens.
    private func notePathChange(_ decision: AirPlayDirectPolicy.Decision, pid: pid_t, wantsDirect: Bool,
                                route: AudioOutputDevice?, takenAt: TimeInterval) {
        guard let session = sessions[pid] else { return }
        let kind: AirPlayDirectPolicy.Kind = session.isDirect ? .direct : (session.muteOnly ? .muteOnly : .queued)
        let needsRebuild = session.stream?.needsRebuild == true
        let sameDevice = session.outputUID == route?.uid && session.stream?.deviceID == route?.id && !needsRebuild
        guard let reason = AirPlayDirectPolicy.reason(for: decision, session: kind, wantsDirect: wantsDirect,
                                                      sameDevice: sameDevice, needsRebuild: needsRebuild,
                                                      idleSeconds: takenAt - session.lastPlayingAt) else { return }
        AudioEventLog.shared.record(.pathChange, source: session.eventSource?.name ?? "app:" + session.bundleID,
                                    receiver: session.receiverKey, session: session.stream?.session ?? 0, detail: reason)
    }

    /// Master toggle for App Audio Engine. When disabled, all process taps and
    /// aggregate devices are destroyed, and no background audio capture will run.
    var isEnabled: Bool {
        get {
            guard !PresetManager.isUIPreview else { return false }
            return UserDefaults.standard.object(forKey: "AOMSoundEnabled") as? Bool ?? true
        }
        set {
            guard !PresetManager.isUIPreview else { return }
            let wasEnabled = isEnabled
            UserDefaults.standard.set(newValue, forKey: "AOMSoundEnabled")
            if !newValue {
                stopAll()
            } else {
                // A gather made for the disabled mixer's playback list has
                // no session facts and cannot be used to start processing.
                if !wasEnabled {
                    syncGate.invalidate()
                    clearFailures()
                }
                scheduleSync()
            }
            rearmBackstop()
            NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
        }
    }

    static var airPlayProcessingEnabled: Bool {
        UserDefaults.standard.object(forKey: "AOMAudioAirPlayProcessingEnabled") as? Bool ?? true
    }

    static let airPlaySafetyReasonKey = "AOMAudioAirPlaySafetyReason"

    func setAirPlayProcessingEnabled(_ enabled: Bool) {
        guard enabled != Self.airPlayProcessingEnabled else { return }
        invalidatePendingControl()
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
        clearFailures()
        scheduleSync()
    }

    private func clearFailures() {
        errors.removeAll(); attachFailures.removeAll()
        airPlayCaptureFailures.removeAll()
    }

    /// Software-only outputs. Existing sessions take the step immediately;
    /// a background sweep attaches apps that need processing only now.
    func setDeviceGain(_ gain: Float, uid: String) {
        Self.publishDeviceGain(gain, uid: uid, sessions: sessions, snapshot: &controlSnapshot, gate: &syncGate)
        scheduleSync()
    }

    static func publishDeviceGain(_ gain: Float, uid: String, sessions: [pid_t: Session],
                                  snapshot: inout AudioControlSnapshot, gate: inout AudioControlSyncGate) {
        // A capture already being made takes its gain from controlSnapshot.
        // A gather already reading the old preference must not put it back.
        gate.invalidate()
        snapshot.softwareGains[uid] = gain == 1 ? nil : gain
        for session in sessions.values where session.outputUID == uid && !session.isAirPlay {
            let mixer = session.box.takeUnretainedValue()
            if session.isResting { mixer.prepareRestingGain(gain) }
            else { mixer.deviceGain = gain }
        }
    }

    func invalidatePendingControl() {
        syncGate.invalidate()
        airPlayRecovery.cancelAll()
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

    var airPlayBypassed = false
    var airPlayProcessingActive: Bool { sessions.values.contains { $0.isAirPlay } }
    var airPlayPreparing: Bool { !pendingAirPlayPIDs.isEmpty }
    var pendingAirPlayPIDs = Set<pid_t>()
    // A capture failure on a live remote sender must not retry merely because
    // creating / destroying the failed tap changed CoreAudio's process list.
    private var airPlayCaptureFailures: [String: String] = [:]
    /// Bounded automatic recovery after a remote output fails: 0.75, 3 and
    /// 10 seconds, then explicit Reconnect. The budget refills after 5 minutes.
    private static let airPlayRetryDelays: [TimeInterval] = [0.75, 3, 10]
    private var airPlayAutoRetries: [String: (count: Int, lastAttempt: TimeInterval)] = [:]
    var airPlayRecovery = AirPlayRecoveryTickets()
    var crackleRestarts: [TimeInterval] = []
    var airPlayRecovering: Bool { !airPlayRecovery.isEmpty }
    private var bypassedPIDs = Set<pid_t>()
    var playingPIDs = Set<pid_t>()
    var playbackSnapshotAt: TimeInterval = -.infinity
    var appIdentitySnapshot: [AppState] = []
    var appIdentitySnapshotAt: TimeInterval = -.infinity
    /// The identity list as gathered; `appIdentitySnapshot` adds the icons.
    private var appIdentities: [AudioAppIdentity] = []
    private var bundleIDsByPID: [pid_t: String] = [:]
    /// App launch/exit invalidates in-flight PID ownership as well as the list.
    private var identityGeneration: UInt64 = 0
    /// The last applied snapshot. The periodic path reads CoreAudio and
    /// LaunchServices facts only from here, never directly on main.
    var controlSnapshot = AudioControlSnapshot.empty
    private var syncGate = AudioControlSyncGate()
    private var pendingAnnounce = false
    var pendingPlaybackRefresh = false
    private let controlQueue = DispatchQueue(label: "com.kyw.allofmacos.audio.control", qos: .userInitiated)
    private var timer: Timer?
    private var lastSyncAt: TimeInterval = 0
    private var syncing = false
    private var syncScheduled = false
    private var settling: DispatchWorkItem?
    /// The next look at a receiver that wasn't ready, and how many there were.
    private var receiverCheck: DispatchWorkItem?
    private var receiverChecks = 0
    var attachFailures: [pid_t: AudioAttachFailure] = [:]
    private var outputTopology: [String: AudioDeviceID] = [:]
    private var processListeners: [AudioObjectID: AOMPropertyListener] = [:]
    var errors: [pid_t: String] = [:]
    private var listeners: [(address: AudioObjectPropertyAddress, told: () -> Void)] = []
    private var systemListeners: [AOMPropertyListener] = []
    /// A muted process tap must never survive across system sleep with its
    /// aggregate IOProc no longer serviced. Keep the user's saved preferences.
    var systemSleeping: Bool { syncGate.suspended }
    /// 7.1: the delayed post-wake sync. A second wake inside its 1.5 s used to
    /// leave the first one queued, which then synced early (before the second
    /// wake's devices had settled) and again 1.5 s later.
    private var wakeWork: DispatchWorkItem?
    private var sleepObservers: [NSObjectProtocol] = []

    private init() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            sleepObservers.append(workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // 8.10 (analysis report P1-3): a quit app's tap, aggregate and
                // AirPlay stream go now, not at the next sweep or after the
                // five-minute idle hold.
                if note.name == NSWorkspace.didTerminateApplicationNotification,
                   let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.stop(pid: app.processIdentifier)
                }
                self?.invalidateAppIdentities()
                Self.resetOwnerResolution()
                self?.scheduleSync()
            })
        }
        sleepObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.wakeWork?.cancel(); self.wakeWork = nil
                self.syncGate.suspend()
                self.stopAll()
                self.rearmBackstop()
                // The taps go before the Mac sleeps, not after it wakes.
                _ = Self.drainTeardown(timeout: 1)
                AudioEventLog.shared.record(.outputStopped, source: "system",
                                            detail: "Sleep: process taps and output graphs released before HAL suspension")
        })
        sleepObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.syncOnceDevicesSettle()
        })
        // Process objects can exist before playback starts; the process-list
        // notification alone does not tell us when those streams become usable.
        for selector in [kAudioHardwarePropertyProcessObjectList,
                         kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDevices,
                         kAudioHardwarePropertyServiceRestarted] {
            let told: () -> Void = { [weak self] in
                if selector == kAudioHardwarePropertyServiceRestarted {
                    self?.audioServiceRestarted()
                    return
                }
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
            listeners.append((AudioOutputService.address(selector), told))
        }
        listenToSystem()
        // 7.27: every 2 s (the shortest sweep interval) instead of every
        // second; half the idle wake-ups, same sweeps.
        timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard self.isEnabled, !self.systemSleeping else { self.rearmBackstop(); return }
            // While nothing is captured the timer is only a backstop: the CoreAudio
            // process and device listeners already wake us as soon as playback starts.
            // Sweeping the whole process table every second kept an idle MacBook Air
            // at 3-4% CPU, so idle sweeps run one tick in three.
            let now = ProcessInfo.processInfo.systemUptime
            // 7.21: a session whose app is silent (a tap waiting for its
            // app to play) has nothing for the watchdog to check; its
            // IsRunningOutput listener syncs at once when playback starts.
            let playing = self.hasPlayingSession
            // 7.28 (audio review P1-1): the watchdog reads only the sessions'
            // own atomics (no coreaudiod call), so it keeps its 2 s pace on
            // its own; the full CoreAudio sweep behind it is a backstop.
            if playing, !self.syncing { self.runWatchdog(now: now) }
            defer { self.rearmBackstop() }
            guard now - self.lastSyncAt >= Self.sweepInterval(playing: playing, sessions: !self.sessions.isEmpty) else { return }
            // A backstop notifies the mixer only when something changed.
            self.scheduleGather(announce: false)
        }
        // A backstop behind the CoreAudio listeners: 10 % slack lets it
        // coalesce with other wake-ups while App Audio runs all day.
        timer?.tolerance = 0.3
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        rearmBackstop()
    }

    /// The engine's listeners on the system object. 9.3.1: again after macOS
    /// restarted its audio service; removed first then, so none is told twice.
    private func listenToSystem() {
        systemListeners.forEach { $0.remove() }
        systemListeners = listeners.compactMap { AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), $0.address, told: $0.told) }
    }

    /// Stays suspended across *all* sync paths, including HAL callbacks,
    /// inline user actions and a gather from before, and syncs afresh once the
    /// devices are back. The output topology and tap process objects settle
    /// after a wake: a delayed sync prevents immediately muting an app against
    /// a still-disconnected HomePod or Bluetooth endpoint.
    private func syncOnceDevicesSettle() {
        syncGate.suspend()
        wakeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.wakeWork = nil
            self.syncGate.resume()
            self.clearFailures()
            Self.forgetProcessIDs()
            AudioOutputService.invalidateDeviceCache()
            self.rearmBackstop()
            if self.isEnabled || self.pendingPlaybackRefresh || self.pendingAnnounce { self.scheduleSync() }
        }
        wakeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// 9.3.1: macOS restarted its audio service, by itself after a fault or
    /// from Restart Core Audio. Every tap, device and listener AOM had there is
    /// gone, and object numbers are given out afresh. Sessions over them were
    /// kept: an app that was silent at that moment played at its own level
    /// from then on, a muted one too, and a new process could be taken for
    /// the app that had its number before.
    private func audioServiceRestarted() {
        AudioEventLog.shared.record(.outputStopped, source: "system", detail: "Core Audio restarted: process taps and output graphs are made again")
        AudioOutputService.invalidateDeviceCache()
        processListeners.values.forEach { $0.forget() }
        processListeners.removeAll()
        listenToSystem()
        stopAll()
        syncOnceDevicesSettle()
        rearmBackstop()
        NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
    }

    /// Whether an app with a session of ours makes sound.
    private var hasPlayingSession: Bool { sessions.keys.contains { controlSnapshot.playingOwners.contains($0) } }

    /// 8.19 perf: seconds until the backstop's next tick. The 2 s pace is for
    /// the watchdog, which only has work while a session's app plays (9.2: a
    /// session alone was enough, so one muted app kept it all day); without
    /// one, or with App Audio off, the timer used to wake the main thread 30
    /// times a minute to do nothing for nine ticks in ten. Pure.
    /// 9.2: nil, no tick at all, with App Audio off or the Mac asleep.
    static func backstopDelay(enabled: Bool, sleeping: Bool, playing: Bool, sessions: Bool = true, sinceSync: TimeInterval) -> TimeInterval? {
        guard enabled, !sleeping else { return nil }
        let sweep = sweepInterval(playing: false, sessions: sessions)
        if playing { return watchdogInterval }
        return min(sweep, max(watchdogInterval, sweep - sinceSync))
    }

    /// Moves the backstop's next fire to the pace the current state needs
    /// (the repeating timer keeps its 2 s interval as the upper rate).
    private func rearmBackstop() {
        guard let timer else { return }
        guard let delay = Self.backstopDelay(enabled: isEnabled, sleeping: systemSleeping, playing: hasPlayingSession,
                                             sessions: !sessions.isEmpty,
                                             sinceSync: ProcessInfo.processInfo.systemUptime - lastSyncAt) else {
            timer.fireDate = .distantFuture
            return
        }
        timer.tolerance = delay * 0.1 + 0.1
        timer.fireDate = Date(timeIntervalSinceNow: delay)
    }

    /// What a session list looks like to the mixer: which apps, and on which
    /// path (7.28: whether a sweep changed anything worth a reload).
    static func sessionSignature(_ sessions: [pid_t: Session]) -> Set<String> {
        Set(sessions.map { "\($0.key):\($0.value.isDirect ? "d" : ($0.value.muteOnly ? "m" : ($0.value.isResting ? "r" : "q"))):\($0.value.muted)" })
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
    ///
    /// 7.28 (audio review P1-1): the 2 s watchdog runs without a sweep
    /// (`watchdogInterval`); a playing session's backstop sweep is every
    /// 15 s. Measured before: a 64 ms gather (122 ms apply) every 2 s while
    /// a HomePod played, each a few hundred reads queued in coreaudiod
    /// beside the IO it runs for us.
    ///
    /// 7.31 (efficiency audit #3): with no session at all the sweep is a pure
    /// backstop — the process-list and per-process "running output" listeners
    /// start a sync the moment anything plays — so it runs every 20 s, not 6.
    /// 9.2: with silent sessions too; a muted app had the Mac swept 14,400
    /// times a day, more often than while it played. Without any session,
    /// once a minute: 4,320 sweeps a day looked after nothing.
    static func sweepInterval(playing: Bool, sessions: Bool = true) -> TimeInterval { playing ? 15 : (sessions ? 20 : 60) }

    /// How often a playing session's capture and output are checked.
    static let watchdogInterval: TimeInterval = 2

    /// The watchdog alone, against the last sweep's playing processes (a
    /// playback change syncs at once through its listener anyway).
    private func runWatchdog(now: TimeInterval) {
        let running = controlSnapshot.runningOutput
        for session in Array(sessions.values) {
            guard let capture = session.capture, !session.isResting else { continue }
            let playing = session.processIDs.contains { running.contains($0) }
            let activity = capture.activity
            guard let failure = session.watchdog.failure(playing: playing, capturing: activity.recent,
                                                         rendering: activity.rendering, now: now) else { continue }
            let message = failure == .capture
                ? "Audio capture stopped receiving app audio. Native playback restored; use Reconnect to retry."
                : "Audio output stopped consuming app audio. Native playback restored; use Reconnect to retry."
            if session.isAirPlay { failAirPlay(session, message: message, recover: failure == .output) }
            else { fail(session, message: message) }
            NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
        }
    }

    func requestSync() { scheduleSync() }

    func scheduleSync() { scheduleGather(announce: true) }

    /// 9.2: one sync a quarter second after the last of several changes. The
    /// sessions took each at once; the sync only finds apps that need one now.
    /// A slider asked for a sweep of every process with every step.
    func syncOnceSettled() {
        settling?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.settling = nil
            self?.scheduleSync()
        }
        settling = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// 9.3.1: seconds until the next look at a receiver that isn't ready. After
    /// that the backstop looks, as before. Pure.
    static func receiverCheckDelay(after checks: Int) -> TimeInterval? {
        let delays: [TimeInterval] = [2, 3, 5, 10, 20]
        return delays.indices.contains(checks) ? delays[checks] : nil
    }

    /// 9.3.1: an app plays to a HomePod that is still reconnecting, by itself
    /// and at its own level. Core Audio tells nobody when the receiver is
    /// back, so only the backstop saw it: up to a minute after the Mac woke,
    /// an app you had turned down or equalized played as if you hadn't.
    private func followReceiver(waiting: Bool) {
        receiverCheck?.cancel()
        receiverCheck = nil
        guard waiting else { receiverChecks = 0; return }
        guard let delay = Self.receiverCheckDelay(after: receiverChecks) else { return }
        receiverChecks += 1
        let work = DispatchWorkItem { [weak self] in
            self?.receiverCheck = nil
            self?.scheduleGather(announce: false)
        }
        receiverCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Coalesces requests for 80 ms, then gathers off main. `announce: false`
    /// is a refresh the mixer asked for: it notifies only when its result
    /// changed what the mixer shows.
    func scheduleGather(announce: Bool) {
        if announce { pendingAnnounce = true }
        guard !systemSleeping, !syncScheduled else { return }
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
        // A sweep nobody asked for is no hurry.
        controlQueue.async(qos: request.announce ? .userInitiated : .utility, flags: .enforceQoS) { [weak self] in
            let snapshot = AudioControlSnapshot.gather(request)
            DispatchQueue.main.async { self?.finishGather(snapshot) }
        }
    }

    private func finishGather(_ snapshot: AudioControlSnapshot) {
        let rerun = syncGate.finishBackground()
        reconcile(snapshot)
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
        // 7.28 (audio review P1-1): only queued sessions read their tap's
        // format; direct and mute-only ones never use it.
        request.tapIDs = Set(sessions.values.filter { !$0.isDirect && !$0.muteOnly }.map(\.tapID))
        // 8.10 (analysis report P0-2): a mute-only tap has no stream or
        // capture to fail, so the sweep checks the tap itself is still there.
        request.muteOnlyTapIDs = Set(sessions.values.filter(\.muteOnly).map(\.tapID))
        request.liveDirectDevices = Set(sessions.values.compactMap { $0.stream?.deviceID })
        request.readsInput = ProcessInfo.processInfo.systemUptime < inputInterestUntil
        return request
    }

    /// Names do not change with every playback edge. Workspace notifications
    /// invalidate the list, and an app that turns regular later is asked for
    /// when it plays; the TTL only catches renames (9.2: 30 s until then, so
    /// every other sweep looked at every running app again).
    static let appIdentityTTL: TimeInterval = 600

    func invalidateAppIdentities() {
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
        guard AudioObjectGetPropertyData(id, &property, 0, nil, &size, &type) == noErr,
              size == UInt32(MemoryLayout<UInt32>.size), type != 0 else { return nil }
        return type
    }

    /// Gathers on the calling (main) thread and applies at once, for callers
    /// that need the result immediately (user actions, tests). The periodic
    /// path goes through `scheduleSync()` instead.
    func syncActiveProcesses() {
        guard !systemSleeping, !syncing else { return }
        let snapshot = AudioControlSnapshot.gather(makeGatherRequest(sequence: syncGate.beginInline(), announce: true))
        reconcile(snapshot)
    }

    private func reconcile(_ snapshot: AudioControlSnapshot) {
        let current = snapshot.isCurrent(identity: identityGeneration, devices: AudioOutputService.deviceCacheGeneration)
        switch syncGate.disposition(sequence: snapshot.sequence, current: current) {
        case .discard: return
        case .retry:
            // A rejected device read must not keep a mute the user already
            // released. Only the live preference and the held tap matter.
            // One whose stream is being made keeps its tap (9.3.1): making it
            // changes the device list, which rejects the read under way.
            for session in Array(sessions.values) where session.muteOnly && attaching[session.pid] == nil &&
                !UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(session.bundleID)) {
                stop(pid: session.pid)
            }
            pendingPlaybackRefresh = pendingPlaybackRefresh || snapshot.swept
            scheduleGather(announce: snapshot.announce)
            return
        case .apply: break
        }
        let interval = AOMPerformance.begin("Audio.apply")
        apply(snapshot)
        AOMPerformance.end("Audio.apply", interval)
    }

    /// Main-thread bookkeeping against one gathered snapshot. Tap, aggregate
    /// and renderer changes still happen here, but only when something
    /// changed; steady state reads nothing from CoreAudio.
    private func apply(_ snapshot: AudioControlSnapshot) {
        guard !syncing else { return }
        syncing = true
        lastSyncAt = ProcessInfo.processInfo.systemUptime
        let wasPlaying = hasPlayingSession
        controlSnapshot = snapshot
        let wasBypassed = airPlayBypassed
        let hadSessions = !sessions.isEmpty
        let sessionsBefore = Self.sessionSignature(sessions)
        let errorsBefore = errors
        var listChanged = false
        defer {
            syncing = false
            // 8.19 perf: the first session that plays needs the watchdog's 2 s
            // pace now, not at the idle backstop's next tick (up to 20 s away).
            if wasPlaying != hasPlayingSession || hadSessions != !sessions.isEmpty { rearmBackstop() }
            // While App Audio is off, a playback refresh the mixer asked for
            // only notifies when it changed something; otherwise the reload
            // it causes would ask again.
            // 7.28 (audio review P1-1): a backstop sweep that changed nothing
            // posts nothing (it used to, every 2 s, and the mixer then read
            // every app's status on main); while the mixer is on screen its
            // live status still refreshes with each sweep (9.2: any window
            // of AOM's was enough).
            let changed = listChanged || wasBypassed != airPlayBypassed || hadSessions != !sessions.isEmpty ||
                sessionsBefore != Self.sessionSignature(sessions) || errorsBefore != errors
            let watched = isEnabled && !systemSleeping && MainActor.assumeIsolated { AppAudioMixerService.shared.isListed }
            if snapshot.announce || changed || watched {
                NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
            }
        }
        airPlayBypassed = Self.shouldBypassAirPlayCapture(defaultTransport: snapshot.knownDefaultTransport,
                                                          routeTransport: nil) && !Self.airPlayProcessingEnabled
        pendingAirPlayPIDs.removeAll(keepingCapacity: true)
        bypassedPIDs.removeAll(keepingCapacity: true)
        if let identities = snapshot.apps {
            listChanged = applyIdentities(identities) || listChanged
            appIdentitySnapshotAt = snapshot.takenAt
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
            // 9.2: for a session, or an app that plays; any running app kept
            // the sender of its output, with its 10 ms clock, for good.
            let playing = apps.filter { snapshot.playingOwners.contains($0.pid) }.compactMap { snapshot.targetOutputUID(for: $0.bundleID) }
            let requested = Self.airPlayProcessingEnabled && !direct
                ? Set(playing).union(sessions.values.map(\.outputUID))
                : Set<String>()
            MainActor.assumeIsolated { SharedOutputRenderer.shared.releaseUnusedAirPlayOutputs(keeping: requested) }
        }
        let topology = Dictionary(devices.map { ($0.uid, $0.id) }, uniquingKeysWith: { first, _ in first })
        if topology != outputTopology {
            outputTopology = topology
            attachFailures.removeAll()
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
            if let capture = session.capture, !session.isResting {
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
                    // fail(), whose retry suppression kept the app off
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
        if let affectedUID = cracklingAirPlayUIDs.min(),
           restartAppAudioAfterCrackle(uid: affectedUID) { return }
        // Playback/process-object disappearance is not application termination.
        for pid in Array(sessions.keys) where snapshot.terminatedPIDs.contains(pid) { stop(pid: pid) }
        let livePIDs = Set(apps.map(\.pid)).union(sessions.keys)
        errors = errors.filter { livePIDs.contains($0.key) }
        attachFailures = attachFailures.filter { livePIDs.contains($0.key) }
        idleReleasedPIDs.formIntersection(livePIDs)
        var deviceGains: [String: Float] = [:]
        var waitsForReceiver = false
        defer { followReceiver(waiting: waitsForReceiver) }
        // One whose capture is being made is settled when that is done.
        for app in apps where app.pid > 0 && app.pid != ProcessInfo.processInfo.processIdentifier && attaching[app.pid] == nil {
            if let session = sessions[app.pid], session.bundleID != app.bundleID { stop(pid: app.pid) }
            let ids = objectsByOwner[app.pid] ?? []
            let route = snapshot.targetOutputUID(for: app.bundleID).flatMap { uid in snapshot.device(uid: uid) }
            if let failure = attachFailures[app.pid], !failure.blocks(ids: ids, outputUID: route?.uid) {
                attachFailures.removeValue(forKey: app.pid)
            }
            let muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(app.bundleID))
            let appPlaying = snapshot.playingOwners.contains(app.pid)
            if let session = sessions[app.pid], appPlaying { session.lastPlayingAt = snapshot.takenAt }
            // 8.10 (analysis report P0-2): a mute-only tap coreaudiod no longer
            // holds mutes nothing while the page says Muted. Rebuilt here;
            // the decision below makes a new mute-only tap in this pass.
            if let session = sessions[app.pid], session.muteOnly {
                session.missingTapStrikes = AudioMuteOnlyTapCheck.strikes(
                    previous: session.missingTapStrikes, checked: snapshot.checkedMuteOnlyTaps.contains(session.tapID),
                    missing: snapshot.missingMuteOnlyTaps.contains(session.tapID))
                if AudioMuteOnlyTapCheck.shouldRebuild(strikes: session.missingTapStrikes) {
                    AudioEventLog.shared.record(.pathChange, source: "app:" + session.bundleID,
                                                detail: "pid \(app.pid): mute-only tap no longer held by the system; rebuilding it")
                    stop(pid: app.pid)
                }
            }
            if let route, snapshot.knownTransport(of: route) == nil {
                // Other destinations can use the sweep. Do not treat an
                // unknown transport as local or rebuild a live graph for it.
                // Release a tap whose only job was holding a lifted mute, and
                // never keep rendering an unmuted app to the output it left:
                // without a rebuild, native playback is the honest fallback.
                if let session = sessions[app.pid], !muted, session.muteOnly || session.outputUID != route.uid ||
                    (session.stream?.deviceID ?? session.sourceToken?.deviceID) != route.id {
                    stop(pid: app.pid)
                }
                continue
            }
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
            func directDecision() -> AirPlayDirectPolicy.Decision {
                let session = sessions[app.pid]
                let sameDevice = session.map { $0.outputUID == route?.uid && $0.stream?.deviceID == route?.id &&
                    $0.stream?.needsRebuild == false } ?? false
                return AirPlayDirectPolicy.decide(
                    session: session.map { $0.isDirect ? .direct : ($0.muteOnly ? .muteOnly : .queued) }, wantsDirect: wantsDirect,
                    sameDevice: sameDevice, playing: appPlaying, muted: muted, hasProcessObjects: !ids.isEmpty,
                    idleSeconds: session.map { snapshot.takenAt - $0.lastPlayingAt } ?? 0,
                    receiverReady: route.map(snapshot.isReadyAirPlay) == true)
            }
            var decision = directDecision()
            if decision == .recreate {
                notePathChange(.recreate, pid: app.pid, wantsDirect: wantsDirect, route: route, takenAt: snapshot.takenAt)
                stop(pid: app.pid)
                decision = directDecision()
            }
            if decision == .detach || decision == .releaseAndWait {
                notePathChange(decision, pid: app.pid, wantsDirect: wantsDirect, route: route, takenAt: snapshot.takenAt)
                stop(pid: app.pid)
                if decision == .releaseAndWait { pendingAirPlayPIDs.insert(app.pid); waitsForReceiver = true }
                continue
            }
            // 7.28 (audio review P0-2): muting keeps only the tap; unmuting
            // while the app plays builds the stream on that same tap.
            if decision == .downgrade, let session = sessions[app.pid] {
                notePathChange(.downgrade, pid: app.pid, wantsDirect: wantsDirect, route: route, takenAt: snapshot.takenAt)
                downgradeToMuteOnly(session)
                continue
            }
            if decision == .upgrade, let session = sessions[app.pid] {
                notePathChange(.upgrade, pid: app.pid, wantsDirect: wantsDirect, route: route, takenAt: snapshot.takenAt)
                upgradeToDirect(session, ids: ids, snapshot: snapshot)
                continue
            }
            if decision == .attachMuteOnly {
                guard isEnabled, attachFailures[app.pid] == nil else { continue }
                if let session = createMuteOnlySession(pid: app.pid, bundleID: app.bundleID, ids: ids, snapshot: snapshot,
                                                       gain: Self.storedGain(bundleID: app.bundleID)) {
                    sessions[app.pid] = session
                    airPlayRecovery.cancel(pid: app.pid)
                    errors.removeValue(forKey: app.pid)
                    GestureLog.shared.logFromAnyThread("Audio session muted (tap only): pid \(app.pid) (\(app.bundleID))", level: .noMatch)
                } else {
                    attachFailures[app.pid] = AudioAttachFailure(ids: ids, outputUID: route?.uid)
                }
                continue
            }
            // A local-output tap held only for master effects (EQ, boost, an
            // Audio Unit, device EQ) is released after a silent minute. Held
            // forever, seven idle taps kept the speakers' IO running, which
            // held coreaudiod at ~13 % CPU and blocked idle sleep.
            let localRoute = route.map { !snapshot.isAirPlay($0) } ?? true
            // 9.3.1: asked only for an app with a session or about to get one;
            // it read eight settings of every app that runs, every sweep.
            func effectsOnly() -> Bool { localRoute && !wantsDirect && !needsAppSpecificProcessing(app.bundleID) }
            if let session = sessions[app.pid], !session.isDirect, !appPlaying,
               AudioEffectsIdlePolicy.shouldDetach(effectsOnly: effectsOnly(), playing: appPlaying,
                                                   idleSeconds: snapshot.takenAt - session.lastPlayingAt) {
                GestureLog.shared.logFromAnyThread("Audio session idle: pid \(app.pid) (\(app.bundleID))", level: .noMatch)
                stop(pid: app.pid)
                continue
            }
            // 8.10 (analysis report P1-1): an app-specific local tap goes
            // after an hour of silence too, and waits for playback to return.
            if appPlaying { idleReleasedPIDs.remove(app.pid) }
            if let session = sessions[app.pid], !session.isDirect, !session.muteOnly, localRoute, !wantsDirect, !appPlaying, !effectsOnly(),
               AudioEffectsIdlePolicy.shouldDetachAppSpecific(muted: muted, gain: session.gain, playing: appPlaying,
                                                              idleSeconds: snapshot.takenAt - session.lastPlayingAt) {
                GestureLog.shared.logFromAnyThread("Audio session idle for an hour: pid \(app.pid) (\(app.bundleID))", level: .noMatch)
                idleReleasedPIDs.insert(app.pid)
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
                    if let session = sessions[app.pid], session.isAirPlay, session.outputUID == device.uid {
                        failAirPlay(session, message: message)
                    }
                    errors[app.pid] = message
                    continue
                case .ready:
                    break
                }
            }
            if let session = sessions[app.pid] {
                // Unity gain, unmute and bypass are parameter changes, not
                // reasons to destroy the app's current audio device.
                let mixer = session.box.takeUnretainedValue()
                session.gain = Self.storedGain(bundleID: app.bundleID)
                session.muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(app.bundleID))
                mixer.gain = session.gain; mixer.muted = session.muted
                mixer.magicBoost = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(app.bundleID))
                mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: app.bundleID))
                mixer.overdrive = AppAudioPreferences.overdrive(bundleID: app.bundleID)
                mixer.balance = AppAudioPreferences.balance(bundleID: app.bundleID)
                updateProcesses(session, ids: ids, runningOutput: snapshot.runningOutput)
                // A direct session renders on its device's clock: no output
                // to move or restart, and an AirPlay device has no software gain.
                if session.isDirect || session.muteOnly { continue }
                let shouldRest = AudioEffectsIdlePolicy.shouldRest(local: localRoute, muted: muted, playing: appPlaying,
                                                                   idleSeconds: snapshot.takenAt - session.lastPlayingAt)
                if shouldRest { rest(session) }
                if session.isResting {
                    setCapture(session, on: !muted)
                    guard let route else { continue }
                    Self.routeResting(session, to: route, snapshot: snapshot)
                    guard !shouldRest, appPlaying || !localRoute else { continue }
                }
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
                session.transport?.updateSampleRate(format.mSampleRate, requiresStereo: format.mChannelsPerFrame == 2)
                session.sampleRate = format.mSampleRate
                guard let device = route else {
                    continue
                }
                if session.isResting { wake(session) }
                let uid = device.uid
                let ready = session.sourceToken.map { token in
                    MainActor.assumeIsolated { SharedOutputRenderer.shared.isReady(token) }
                } ?? false
                // A graph removed during a device-list gap has lost all its
                // sources, even when the same UID and HAL object come back.
                let attached = ready || (session.sourceToken.map { token in
                    MainActor.assumeIsolated { SharedOutputRenderer.shared.isAttached(token) }
                } ?? false)
                if !attached || session.outputUID != uid || session.sourceToken?.deviceID != device.id {
                    if !snapshot.isAirPlay(device), MainActor.assumeIsolated({ SharedOutputRenderer.shared.needsStart(device) }) {
                        moveOnceStarted(session, to: device)
                        continue
                    }
                    guard moveOutput(session, device: device, isAirPlay: snapshot.isAirPlay(device)) else {
                        errors[app.pid] = "Couldn't move audio to \(device.name). Previous output retained; use Reconnect to retry."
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
                attachFailures.removeValue(forKey: app.pid)
                continue
            }
            guard attachFailures[app.pid] == nil else { continue }
            // Master effects must not instantiate an aggregate for every
            // non-audio app. Process-list notifications attach new producers.
            // No default output during handover is not a capture failure.
            guard let route, !ids.isEmpty, decision == .attach,
                  AudioEffectsIdlePolicy.mayAttach(effectsOnly: idleReleasedPIDs.contains(app.pid) || effectsOnly(),
                                                   playing: appPlaying) else { continue }
            // 6.5: a HomePod still reconnecting (after wake, or a receiver that
            // dropped) is not attached to: the tap would mute the app into a
            // device that plays nothing while its media controls keep working.
            // The app plays natively until the device is back; its listener
            // or the backstop sweep tries again. Read in the gather, off main.
            if wantsDirect, !snapshot.isReadyAirPlay(route) {
                pendingAirPlayPIDs.insert(app.pid)
                waitsForReceiver = true
                continue
            }
            guard route.canStart(isAirPlay: snapshot.isAirPlay(route)) else { continue }
            attach(pid: app.pid, bundleID: app.bundleID, ids: ids, snapshot: snapshot, direct: wantsDirect)
        }
    }

    /// Adopts a gathered identity list. True when the list changed. 9.2: the
    /// icons are read where a row is drawn. Those of every running app were
    /// read here, on the main thread, at launch and with each app that opened.
    private func applyIdentities(_ identities: [AudioAppIdentity]) -> Bool {
        guard identities != appIdentities else { return false }
        appIdentities = identities
        appIdentitySnapshot = identities.map { identity in
            AppState(pid: identity.pid, name: identity.name, bundleID: identity.bundleID, bundlePath: identity.bundlePath,
                     gain: 1, muted: false, tapped: false)
        }
        bundleIDsByPID = Dictionary(identities.filter { $0.pid > 0 }.map { ($0.pid, $0.bundleID) },
                                    uniquingKeysWith: { first, _ in first })
        return true
    }

    /// A successful system process list is the membership check. Probing a
    /// departed object to decide how to remove its listener is itself a HAL
    /// call on a stale ID. Forget its relay token, including queued callbacks.
    static func retireMissing<L>(_ listeners: inout [AudioObjectID: L], live: Set<AudioObjectID>, forget: (L) -> Void) {
        for id in Array(listeners.keys) where !live.contains(id) {
            guard let listener = listeners.removeValue(forKey: id) else { continue }
            forget(listener)
        }
    }

    private func updatePlaybackListeners(objects: [AudioObjectID]?) {
        // A failed read is not an empty process list: retain existing listeners.
        guard let objects else { return }
        let live = Set(objects)
        let playingAddress = AudioOutputService.address(kAudioProcessPropertyIsRunningOutput)
        Self.retireMissing(&processListeners, live: live) { $0.forget() }
        for id in live where processListeners[id] == nil {
            processListeners[id] = AOMPropertyListener(id, playingAddress) { [weak self] in self?.playbackChanged(id) }
        }
    }

    /// An app started or stopped playing. 9.2: a resting session's output comes
    /// back at once: a short sound would be over before the sweep that a sync
    /// waits for. Its capture has the sound from the start meanwhile.
    private func playbackChanged(_ object: AudioObjectID) {
        if let session = sessions.values.first(where: { $0.isResting && !$0.muted && $0.processIDs.contains(object) }),
           Self.property(object, selector: kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1 {
            resume(session)
        }
        scheduleSync()
    }

    /// Lets go of the output; it stops 15 seconds after its last source, and
    /// the Mac may sleep again.
    private func rest(_ session: Session) {
        guard !session.isResting else { return }
        session.isResting = true
        if let source = session.sourceToken {
            MainActor.assumeIsolated { SharedOutputRenderer.shared.removeSource(source) }
            session.sourceToken = nil
        }
        session.transport?.rest()
        // Started again, the capture waits for the app's next sound.
        setCapture(session, on: false)
        setCapture(session, on: !session.muted)
    }

    static func routeResting(_ session: Session, to device: AudioOutputDevice, snapshot: AudioControlSnapshot) {
        // The first packet may arrive before the playback notification. Do
        // not wait until after that packet to clear the old-rate queue.
        if let format = snapshot.tapFormats[session.tapID], supports(format) {
            session.transport?.updateSampleRate(format.mSampleRate, requiresStereo: format.mChannelsPerFrame == 2)
            session.sampleRate = format.mSampleRate
        }
        // The fast wake can render before another sweep supplies a gain.
        session.box.takeUnretainedValue().prepareRestingGain(snapshot.softwareGain(uid: device.uid))
        session.outputUID = device.uid
    }

    static func canResume(_ session: Session, prepared device: AudioOutputDevice, snapshot: AudioControlSnapshot) -> Bool {
        session.isResting && !session.muted && session.outputUID == device.uid &&
            snapshot.device(uid: device.uid)?.id == device.id &&
            snapshot.knownTransport(of: device) != nil && !snapshot.isAirPlay(device)
    }

    private func wake(_ session: Session) {
        guard session.isResting else { return }
        session.isResting = false
        session.watchdog = AudioActivityWatchdog()
        session.transport?.wake()
        setCapture(session, on: true)
    }

    /// Wakes a session now, on the output it had; the next sync puts right
    /// what has changed since.
    func resume(_ session: Session) {
        guard session.isResting, let device = controlSnapshot.device(uid: session.outputUID),
              controlSnapshot.knownTransport(of: device) != nil, !controlSnapshot.isAirPlay(device) else { return }
        session.lastPlayingAt = ProcessInfo.processInfo.systemUptime
        // 9.3.1: the output starts off the main thread; the capture has the
        // sound from the start meanwhile.
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.prepareLocal(device: device) { [weak self, weak session] in
                guard let self, let session, Self.canResume(session, prepared: device, snapshot: self.controlSnapshot),
                      self.controlSnapshot.targetOutputUID(for: session.bundleID) == device.uid,
                      self.sessions[session.pid] === session else { return }
                guard self.moveOutput(session, device: device, isAirPlay: false) else {
                    self.scheduleSync()
                    return
                }
                self.wake(session)
            }
        }
    }

    /// 9.18 (PERF-05): an app goes over to an output that doesn't run yet when
    /// it does, and plays on where it is meanwhile. The output was started on
    /// the main thread, and a headset can take a second over that.
    private func moveOnceStarted(_ session: Session, to device: AudioOutputDevice) {
        guard session.movingTo != device.id else { return }
        session.movingTo = device.id
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.prepareLocal(device: device) { [weak self, weak session] in
                guard let self, let session, session.movingTo == device.id else { return }
                session.movingTo = nil
                guard self.sessions[session.pid] === session else { return }
                let snapshot = self.controlSnapshot
                if !session.isResting, snapshot.targetOutputUID(for: session.bundleID) == device.uid,
                   snapshot.device(uid: device.uid)?.id == device.id,
                   snapshot.knownTransport(of: device) != nil, !snapshot.isAirPlay(device),
                   self.moveOutput(session, device: device, isAirPlay: false) {
                    session.box.takeUnretainedValue().deviceGain = snapshot.softwareGain(uid: device.uid)
                }
                // It says so where the app couldn't be moved.
                self.scheduleSync()
            }
        }
    }

    /// Starts or stops the capture's IO, in order with its teardown.
    private func setCapture(_ session: Session, on: Bool) {
        guard session.captures != on, let procID = session.procID else { return }
        if on { startCapture(session); return }
        session.captures = false
        let aggregateID = session.aggregateID
        LocalAudioCapture.queue.async { AudioDeviceStop(aggregateID, procID) }
    }

    /// Playing and recording owners from the last sweep if it is at most
    /// `maxAge` old; otherwise nil, and a background sweep is requested.
    func recentAudioOwners(maxAge: TimeInterval) -> (playing: Set<pid_t>, recording: Set<pid_t>)? {
        let snapshot = controlSnapshot
        // 7.28: input state is read for two minutes after each ask.
        inputInterestUntil = ProcessInfo.processInfo.systemUptime + 120
        if snapshot.swept, snapshot.readInput, ProcessInfo.processInfo.systemUptime - snapshot.takenAt <= maxAge {
            return (snapshot.playingOwners, snapshot.recordingOwners)
        }
        if !systemSleeping {
            pendingPlaybackRefresh = true
            scheduleGather(announce: false)
        }
        return nil
    }

    func level(pid: pid_t) -> Float {
        guard let session = sessions[pid], !session.isResting else { return 0 }
        return session.box.takeUnretainedValue().peakLevel
    }

    /// The bundle identifier the engine knows for a PID, from its session or
    /// the identity list; no LaunchServices lookup.
    func bundleID(for pid: pid_t) -> String? {
        sessions[pid]?.bundleID ?? bundleIDsByPID[pid]
    }

    /// AOM's path to a HomePod: its own direct stream, or the queue it mixes
    /// apps into (`AOMAudioAirPlayDirect` off).
    static func airPlayPath(direct: Bool) -> String {
        direct ? "Direct stream → HomePod" : "Queued stream → HomePod"
    }

    func status(pid: pid_t, bundleID: String?) -> (phase: AppState.Processing, detail: String) {
        if !isEnabled { return (.off, "Audio processing off — settings saved") }
        if bypassedPIDs.contains(pid) || (airPlayBypassed && sessions[pid] == nil &&
            controlSnapshot.targetOutputUID(for: bundleID ?? "") == controlSnapshot.defaultOutputUID) {
            // 7.38 (review): macOS's own AirPlay, not AOM's direct stream.
            return (.native, "AirPlay by macOS — volume, EQ and boost saved for local output")
        }
        if pendingAirPlayPIDs.contains(pid) { return (.connecting, "Preparing HomePod output — current playback continues") }
        if !airPlayRecovery.isEmpty, let bundleID, let uid = controlSnapshot.targetOutputUID(for: bundleID),
           airPlayRecovery.contains(uid: uid, pid: pid, bundleID: bundleID) {
            return (.reconnecting(uid), "Reconnecting HomePod — native playback continues meanwhile")
        }
        if let error = errors[pid] { return (.error, error) }
        if let session = sessions[pid], session.muteOnly { return (.applied(session.outputUID), "Muted · HomePod") }
        guard let session = sessions[pid], let transport = session.capture else {
            if pid <= 0 { return (.idle, "App closed — settings saved") }
            return needsProcessing(bundleID ?? "", in: controlSnapshot)
                ? (.idle, "Waiting for app audio") : (.native, "Native playback — no effects applied")
        }
        if session.isResting, session.muted { return (.applied(session.outputUID), "Muted") }
        let activity = transport.activity
        if session.isResting || activity.captured == 0 || !activity.recent {
            return (.idle, "Ready — waiting for app playback")
        }
        if !activity.rendering { return (.connecting, "Waiting for output device…") }
        if session.isAirPlay {
            if session.muted { return (.applied(session.outputUID), "Muted · HomePod") }
            // 6.5: name what makes a HomePod crackle when it is not AOM.
            // 7.38 (review): else which of AOM's two paths carries it.
            if let warning = AudioSystemLoad.summary(AudioSystemLoad.current()) {
                return (.overloaded(session.outputUID), warning)
            }
            return (.applied(session.outputUID), Self.airPlayPath(direct: session.isDirect))
        }
        return (.applied(session.outputUID), session.muted ? "Muted" : "Processing audio")
    }

    func retry(pid: pid_t) {
        guard isEnabled, !systemSleeping else { return }
        airPlayRecovery.cancel(pid: pid)
        // A remote sender is shared: recovery must release all its sources
        // before replacing it, rather than recovering only one app. An
        // explicit Reconnect reads the route fresh, not from the snapshot.
        let bundleID = self.bundleID(for: pid) ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
        let remoteRoute = Self.targetOutputUID(for: bundleID).flatMap { uid in
            AudioOutputService.devices().first(where: { $0.uid == uid })
        }.flatMap { $0.canStart(isAirPlay: true) ? $0.uid : nil }
        // The direct path has no shared sender: Reconnect restarts only this app.
        let direct = AirPlayDirectStream.isEnabled()
        let activeReceiver = sessions[pid].flatMap { $0.isAirPlay ? $0.outputUID : nil }
        if !direct, let uid = activeReceiver ?? remoteRoute {
            retryAirPlay(uid: uid, requestedPID: pid)
            return
        }
        stop(pid: pid)
        errors.removeValue(forKey: pid)
        attachFailures.removeValue(forKey: pid)
        syncActiveProcesses()
    }

    func retryAirPlay(uid: String, requestedPID: pid_t) {
        airPlayRecovery.cancel(uid: uid)
        // Only apps sharing this receiver need their capture restarted.
        // A per-app Reconnect must not tear down unrelated local video players.
        var affected = Set(appIdentities.filter {
            sessions[$0.pid] == nil && controlSnapshot.targetOutputUID(for: $0.bundleID) == uid
        }.map(\.pid))
        affected.formUnion(sessions.values.filter { $0.outputUID == uid }.map(\.pid))
        if requestedPID > 0, sessions[requestedPID] == nil { affected.insert(requestedPID) }
        for pid in affected {
            stop(pid: pid)
            errors.removeValue(forKey: pid)
            attachFailures.removeValue(forKey: pid)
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
        guard isEnabled, !systemSleeping else { return }
        invalidatePendingControl()
        for pid in Array(sessions.keys) { stop(pid: pid) }
        clearFailures()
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
        return Self.storedGain(bundleID: bundleID) != 1 || d.bool(forKey: AOMDefaultsKey.audioMute(bundleID)) ||
            d.string(forKey: AOMDefaultsKey.audioRoute(bundleID)) != nil ||
            d.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID)) ||
            AppAudioPreferences.overdrive(bundleID: bundleID) > 1 ||
            AppAudioPreferences.balance(bundleID: bundleID) != 0 ||
            Self.appEQ(bundleID: bundleID).isEnabled
    }

    /// Pure (7.28): whether the direct chain would change an app's audio —
    /// its own gain, mute, route, Magic Boost, Overdrive, balance or EQ, the
    /// master EQ, or the receiver's EQ.
    static func directChainChanges(appSpecific: Bool, masterEQ: Bool, deviceEQ: Bool) -> Bool {
        appSpecific || masterEQ || deviceEQ
    }

    private func needsProcessing(_ bundleID: String, in snapshot: AudioControlSnapshot) -> Bool {
        guard isEnabled else { return false }
        let target = snapshot.targetOutputUID(for: bundleID)
        if let destination = target.flatMap({ snapshot.device(uid: $0) }), snapshot.isAirPlay(destination) {
            guard Self.airPlayProcessingEnabled else { return false }
            // 7.28 (audio review P0-2): on the direct path each app has its
            // own stream, so an app nothing changes plays to the receiver
            // natively instead of holding a 375 Hz IO thread for a copy.
            // Only what the direct chain applies counts (the master boost
            // and Audio Unit run on the shared renderer, not here).
            if AirPlayDirectStream.isEnabled() {
                return Self.directChainChanges(appSpecific: needsAppSpecificProcessing(bundleID),
                                               masterEQ: Self.masterEQ().isEnabled,
                                               deviceEQ: target.map { AudioDeviceEQ.hasEQ(uid: $0) } == true)
            }
            // The bridge: all apps on this route share the buffered clock,
            // including unity gain apps, so changing an effect never
            // rebuilds the connection.
            return true
        }
        let d = UserDefaults.standard
        return Self.storedGain(bundleID: bundleID) != 1 || d.bool(forKey: AOMDefaultsKey.audioMute(bundleID)) ||
            d.string(forKey: AOMDefaultsKey.audioRoute(bundleID)) != nil ||
            d.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID)) ||
            AppAudioPreferences.overdrive(bundleID: bundleID) > 1 ||
            AppAudioPreferences.balance(bundleID: bundleID) != 0 ||
            d.bool(forKey: AOMDefaultsKey.audioMasterBoost) ||
            d.string(forKey: AudioUnitEffectHost.choiceKey) != nil ||
            Self.appEQ(bundleID: bundleID).isEnabled || Self.masterEQ().isEnabled ||
            target.map { AudioDeviceEQ.hasEQ(uid: $0) } == true ||
            target.map { snapshot.softwareGain(uid: $0) != 1 } == true
    }

    private func attach(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot, direct: Bool) {
        guard isEnabled else { return }
        errors.removeValue(forKey: pid)
        if direct { beginDirect(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot) }
        else { beginCapture(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot) }
    }

    /// An app's session starts here, or why it has none is kept.
    private func settle(_ session: Session?, pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot, direct: Bool) {
        guard let session else {
            if errors[pid] == nil { errors[pid] = "Audio processing could not start. Check Screen & System Audio Recording permission." }
            // A permission/format/start failure must not repeatedly create and
            // destroy devices underneath a video player. Retry on explicit
            // request or an actual process/output topology change.
            let destination = snapshot.targetOutputUID(for: bundleID)
            attachFailures[pid] = AudioAttachFailure(ids: ids, outputUID: destination)
            if Self.airPlayProcessingEnabled, let uid = destination,
               let device = snapshot.device(uid: uid), snapshot.isAirPlay(device) {
                let message = (errors[pid] ?? "AirPlay capture failed.") + " Native playback restored; use Reconnect to retry."
                // The bridge keys failures to its shared sender; the direct
                // path has none and relies on the retry suppression above.
                if !direct { airPlayCaptureFailures["\(uid)|\(bundleID)"] = message }
                errors[pid] = message
            }
            return
        }
        sessions[pid] = session
        airPlayRecovery.cancel(pid: pid)
        attachFailures.removeValue(forKey: pid)
        GestureLog.shared.logFromAnyThread("Audio session attached: pid \(pid) (\(bundleID))", level: .noMatch)
    }

    /// 9.2: a local session, or one of the AirPlay bridge: its capture is made
    /// off the main thread, and the session starts when that is there.
    private func beginCapture(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot) {
        guard let uid = snapshot.targetOutputUID(for: bundleID), let destination = snapshot.device(uid: uid), !ids.isEmpty else {
            settle(nil, pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, direct: false)
            return
        }
        // Never mute the original producer before the remote callback clock
        // has been observed. Setup itself is asynchronous and outputs silence.
        let isAirPlay = snapshot.isAirPlay(destination)
        if isAirPlay {
            guard Self.airPlayProcessingEnabled,
                  case .ready = MainActor.assumeIsolated({ SharedOutputRenderer.shared.prepareAirPlay(device: destination) }) else {
                settle(nil, pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, direct: false)
                return
            }
        } else {
            // 9.3.1: its output starts beside the capture, off the main thread too.
            MainActor.assumeIsolated { SharedOutputRenderer.shared.prepareLocal(device: destination) }
        }
        let ticket = UUID()
        attaching[pid] = ticket
        LocalAudioCapture.queue.async { [weak self] in
            let made = Result { try LocalAudioCapture.make(pid: pid, bundleID: bundleID, processIDs: ids, isAirPlay: isAirPlay) }
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    if case .success(let capture) = made { capture.discard() }
                    return
                }
                self.captureArrived(made, ticket: ticket, pid: pid, bundleID: bundleID, ids: ids, isAirPlay: isAirPlay)
            }
        }
    }

    /// A capture on its way to its output: whoever takes it, or gives it up.
    private final class WaitingCapture {
        private var capture: LocalAudioCapture?
        init(_ capture: LocalAudioCapture) { self.capture = capture }
        func take() -> LocalAudioCapture? {
            defer { capture = nil }
            return capture
        }
    }

    /// The app makes no sound while its capture waits for an output. After
    /// this it plays by itself until the output runs.
    static let longestSilentWait: TimeInterval = 2

    /// 9.18 (PERF-05): the capture is often there before its output runs. The
    /// main thread waited for that, for up to two seconds with a headset that
    /// takes its time; every key, click and gesture AOM looks at waited too.
    private func captureArrived(_ made: Result<LocalAudioCapture, Error>, ticket: UUID, pid: pid_t, bundleID: String,
                                ids: [AudioObjectID], isAirPlay: Bool) {
        guard attaching[pid] == ticket else {
            // Stopped, switched off or asleep meanwhile.
            if case .success(let capture) = made { capture.discard() }
            return
        }
        let target = controlSnapshot.targetOutputUID(for: bundleID).flatMap { controlSnapshot.device(uid: $0) }
        guard case .success(let capture) = made, !isAirPlay, let device = target, !controlSnapshot.isAirPlay(device),
              MainActor.assumeIsolated({ SharedOutputRenderer.shared.needsStart(device) }) else {
            attaching[pid] = nil
            captureMade(made, pid: pid, bundleID: bundleID, ids: ids, isAirPlay: isAirPlay)
            return
        }
        let waiting = WaitingCapture(capture)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestSilentWait) { waiting.take()?.discard() }
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.prepareLocal(device: device) { [weak self] in
                let capture = waiting.take()
                guard let self, self.attaching[pid] == ticket else {
                    capture?.discard()
                    return
                }
                if let capture {
                    self.captureArrived(.success(capture), ticket: ticket, pid: pid, bundleID: bundleID, ids: ids, isAirPlay: isAirPlay)
                    return
                }
                self.attaching[pid] = nil
                if SharedOutputRenderer.shared.hasFailed(device) {
                    self.errors[pid] = Self.cannotPlay(through: device)
                    self.settle(nil, pid: pid, bundleID: bundleID, ids: ids, snapshot: self.controlSnapshot, direct: false)
                    NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
                } else {
                    self.scheduleSync()
                }
            }
        }
    }

    private static func cannotPlay(through device: AudioOutputDevice) -> String {
        "Can't play through \(device.name). Choose another output or reconnect it."
    }

    private func captureMade(_ made: Result<LocalAudioCapture, Error>, pid: pid_t, bundleID: String, ids: [AudioObjectID], isAirPlay: Bool) {
        let snapshot = controlSnapshot
        var session: Session?
        switch made {
        case .failure(let error):
            errors[pid] = (error as? LocalAudioCapture.Refusal)?.message
        case .success(let capture):
            // The output may have changed while it was made: the next sync
            // decides afresh, with the app at its own sound until then.
            guard isEnabled, !systemSleeping, sessions[pid] == nil, let uid = snapshot.targetOutputUID(for: bundleID),
                  let device = snapshot.device(uid: uid), snapshot.isAirPlay(device) == isAirPlay else {
                capture.discard()
                scheduleSync()
                return
            }
            session = makeSession(on: capture, pid: pid, bundleID: bundleID, ids: ids, device: device, isAirPlay: isAirPlay, snapshot: snapshot)
            if session == nil { capture.discard() }
        }
        settle(session, pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, direct: false)
        if let session {
            if session.muted, AudioEffectsIdlePolicy.shouldRest(local: !isAirPlay, muted: true, playing: true, idleSeconds: 0) { rest(session) }
            else { startCapture(session) }
        }
        rearmBackstop()
        NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
    }

    private func startCapture(_ session: Session) {
        guard let procID = session.procID else { return }
        session.captures = true
        let aggregateID = session.aggregateID
        LocalAudioCapture.queue.async { [weak self, weak session] in
            let status = AudioDeviceStart(aggregateID, procID)
            guard status != noErr else { return }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, let session, self.sessions[session.pid] === session else { return }
                self.stop(pid: session.pid)
                self.errors[session.pid] = "Audio capture was refused (\(status)). Check Screen & System Audio Recording permission."
                self.settle(nil, pid: session.pid, bundleID: session.bundleID, ids: session.processIDs, snapshot: self.controlSnapshot, direct: false)
                NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
            }
        }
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
        guard d.bool(forKey: AOMDefaultsKey.audioEQEnabled) else { return AudioEQ(sampleRate: sampleRate) }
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
        let masterBoost = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMasterBoost) ? 1 : 0
        let masterPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: nil))
        MainActor.assumeIsolated {
            SharedOutputRenderer.shared.setMasterBoostLevel(masterBoost)
            SharedOutputRenderer.shared.setMasterBoostPreset(masterPreset)
        }
        for session in sessions.values {
            Self.tune(session.box.takeUnretainedValue(), bundleID: session.bundleID, outputUID: session.outputUID)
        }
        syncOnceSettled()
    }

    /// The effects an app's chain runs, as they are saved now.
    private static func tune(_ mixer: MixerBox, bundleID: String, outputUID: String) {
        mixer.setEffects(app: appEQ(bundleID: bundleID, sampleRate: mixer.sampleRate),
                         master: masterEQ(sampleRate: mixer.sampleRate, outputUID: outputUID),
                         appBoost: UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID)) ? 1 : 0)
        mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: bundleID))
        mixer.overdrive = AppAudioPreferences.overdrive(bundleID: bundleID)
        mixer.balance = AppAudioPreferences.balance(bundleID: bundleID)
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

    /// The session over a finished capture: the app's chain and its place in
    /// the output's graph. The capture itself still has to start.
    private func makeSession(on capture: LocalAudioCapture, pid: pid_t, bundleID: String, ids: [AudioObjectID],
                             device: AudioOutputDevice, isAirPlay: Bool, snapshot: AudioControlSnapshot) -> Session? {
        let gain = Self.storedGain(bundleID: bundleID)
        let muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID))
        let boost = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID))
        let mixer = MixerBox(gain: gain, muted: muted, magicBoost: boost,
                             eq: Self.appEQ(bundleID: bundleID, sampleRate: SharedOutputRenderer.sampleRate))
        mixer.setEffects(app: Self.appEQ(bundleID: bundleID, sampleRate: SharedOutputRenderer.sampleRate),
                         master: Self.masterEQ(sampleRate: SharedOutputRenderer.sampleRate, outputUID: device.uid),
                         appBoost: boost ? 1 : 0)
        mixer.boostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: bundleID))
        mixer.overdrive = AppAudioPreferences.overdrive(bundleID: bundleID)
        mixer.balance = AppAudioPreferences.balance(bundleID: bundleID)
        mixer.deviceGain = snapshot.softwareGain(uid: device.uid)
        // Overdrive on an AirPlay output releases like the network bus.
        mixer.usesNetworkDynamics = isAirPlay
        let transport = capture.transport
        // Add only a software render source; the hardware graph remains fixed.
        guard let source = MainActor.assumeIsolated({ SharedOutputRenderer.shared.addSource(
            device: device, isAirPlay: isAirPlay,
            render: { transport.render(frames: $0, output: $1, mixer: mixer, allowWaiting: isAirPlay) }) }) else {
            errors[pid] = Self.cannotPlay(through: device)
            return nil
        }
        let session = Session(pid: pid, bundleID: bundleID, tapID: capture.tapID, aggregateID: capture.aggregateID,
                              procID: capture.procID, box: .passRetained(mixer), gain: gain, muted: muted)
        session.processIDs = ids.sorted()
        session.tapDescription = capture.description
        session.outputUID = device.uid
        session.sampleRate = capture.sampleRate
        session.outputSampleRate = SharedOutputRenderer.sampleRate
        session.isAirPlay = isAirPlay
        session.transport = transport
        session.sourceToken = source
        let eventName = Self.eventName(pid: pid, bundleID: bundleID)
        session.eventSource = AudioEventLog.shared.register(name: eventName, rings: [transport.events, transport.captureEvents]) { [weak transport] in
            transport?.eventCounters ?? [:]
        }
        AudioEventLog.shared.record(.tapAttached, source: eventName, value: Int64(ids.count),
                                    detail: "pid \(pid), \(ids.count) process objects, to \(device.name)")
        return session
    }

    /// One app's stream to a receiver, made and running, before the app has
    /// its session.
    private struct DirectCapture {
        let tapID: AudioObjectID
        /// False for the tap of a muted app, taken over.
        let ownsTap: Bool
        let description: CATapDescription
        let aggregateID: AudioObjectID
        let mixer: MixerBox
        let stream: AirPlayDirectStream

        /// One that no session took over goes as a session's does, off the
        /// main thread. A tap it didn't make stays with its own session.
        func discard() {
            let (stream, aggregateID, tapID, ownsTap) = (stream, aggregateID, tapID, ownsTap)
            AppAudioEngine.directTeardown.async {
                stream.stop()
                AudioHardwareDestroyAggregateDevice(aggregateID)
                if ownsTap { AudioHardwareDestroyProcessTap(tapID) }
            }
        }
    }

    /// Direct streams are made here (9.3.1), beside the queue that ends them:
    /// a replaced stream's 30 ms fade holds up no new one.
    private static let directSetup = DispatchQueue(label: "com.kyw.allofmacos.audio.direct.setup", qos: .userInitiated)

    /// 9.3.1: an app's stream to a receiver is made off the main thread, as a
    /// local capture is since 9.2. The tap, the device over it and the start
    /// of its IO held the main thread, and every key, click and gesture AOM
    /// looks at, each time an app began to play to a HomePod or was unmuted.
    /// `muted`: the mute-only session whose tap the stream takes over. It
    /// stays, and keeps the app silent, until the stream runs.
    private func beginDirect(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot,
                             replacing muted: Session? = nil) {
        guard let uid = snapshot.targetOutputUID(for: bundleID), let device = snapshot.device(uid: uid),
              snapshot.isAirPlay(device), !ids.isEmpty else {
            refuseDirect(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, replacing: muted)
            return
        }
        let deviceGain = snapshot.softwareGain(uid: uid)
        let existingTap = muted.flatMap { session in session.tapDescription.map { (id: session.tapID, description: $0) } }
        let ticket = UUID()
        attaching[pid] = ticket
        Self.directSetup.async { [weak self] in
            let made = Result {
                try Self.makeDirect(pid: pid, bundleID: bundleID, ids: ids, device: device, deviceGain: deviceGain, existingTap: existingTap,
                                    onReconfigure: { [weak self] in DispatchQueue.main.async { self?.scheduleSync() } })
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.attaching[pid] == ticket else {
                    // Stopped, switched off or asleep meanwhile.
                    if case .success(let direct) = made { direct.discard() }
                    return
                }
                self.attaching[pid] = nil
                self.directMade(made, pid: pid, bundleID: bundleID, ids: ids, device: device, replacing: muted)
            }
        }
    }

    private func directMade(_ made: Result<DirectCapture, Error>, pid: pid_t, bundleID: String, ids: [AudioObjectID],
                            device: AudioOutputDevice, replacing muted: Session?) {
        let snapshot = controlSnapshot
        // The output or the HomePod effects may have changed while it was
        // made: the next sync decides afresh, and a refusal is no answer.
        guard isEnabled, !systemSleeping, Self.airPlayProcessingEnabled, sessions[pid] === muted,
              snapshot.targetOutputUID(for: bundleID) == device.uid,
              snapshot.device(uid: device.uid)?.id == device.id else {
            if case .success(let direct) = made { direct.discard() }
            scheduleSync()
            return
        }
        switch made {
        case .failure(let error):
            errors[pid] = (error as? LocalAudioCapture.Refusal)?.message
            refuseDirect(pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, replacing: muted)
        case .success(let direct):
            let session = makeSession(on: direct, pid: pid, bundleID: bundleID, ids: ids, device: device)
            if let muted {
                // The tap's members are what the mute-only session last wrote.
                session.processIDs = muted.processIDs
                session.membership = muted.membership
                session.tapRewrites = muted.tapRewrites
                sessions[pid] = session
                errors.removeValue(forKey: pid)
                muted.box.release()
                GestureLog.shared.logFromAnyThread("Audio session unmuted onto its tap: pid \(pid) (\(bundleID))", level: .noMatch)
            } else {
                settle(session, pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, direct: true)
            }
            // Muted again while it was made, or its receiver changed: nobody
            // else asks until the next sweep.
            if UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID)) { downgradeToMuteOnly(session) }
            else if direct.stream.needsRebuild { scheduleSync() }
        }
        rearmBackstop()
        NotificationCenter.default.post(name: .aomAudioAppsChanged, object: nil)
    }

    /// No stream: the app plays by itself, and why is kept.
    private func refuseDirect(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot, replacing muted: Session?) {
        guard muted != nil else {
            settle(nil, pid: pid, bundleID: bundleID, ids: ids, snapshot: snapshot, direct: true)
            return
        }
        // The person asked to hear the app: its muting tap goes, too.
        stop(pid: pid)
        attachFailures[pid] = AudioAttachFailure(ids: ids, outputUID: snapshot.targetOutputUID(for: bundleID))
        if errors[pid] == nil { errors[pid] = "Audio processing could not start. Native playback restored; use Reconnect to retry." }
    }

    /// AirPlay direct: the app's muted tap and the AirPlay device in one
    /// private aggregate (the device is the clock; the tap is drift
    /// compensated to it) and one IOProc running the app's chain at the
    /// aggregate's rate. No buffer size is written: the AirPlay device keeps
    /// its 128 frames whatever is asked.
    /// `existingTap`: a mute-only session's tap, taken over (7.28) — the app
    /// stays silent from the first moment; on failure it is left alone.
    /// On `directSetup`.
    private static func makeDirect(pid: pid_t, bundleID: String, ids: [AudioObjectID], device: AudioOutputDevice, deviceGain: Float,
                                   existingTap: (id: AudioObjectID, description: CATapDescription)?,
                                   onReconfigure: @escaping () -> Void) throws -> DirectCapture {
        let uid = device.uid
        let description = existingTap?.description ?? captureDescription(processIDs: ids, bundleID: bundleID)
        var tapID = existingTap?.id ?? AudioObjectID(kAudioObjectUnknown)
        let ownsTap = existingTap == nil
        if ownsTap {
            let tapStatus = AudioHardwareCreateProcessTap(description, &tapID)
            guard tapStatus == noErr, tapID != kAudioObjectUnknown else {
                throw LocalAudioCapture.Refusal(message: "Can't capture this app’s audio (\(tapStatus)). Check Screen & System Audio Recording permission.")
            }
        }
        let aggregateDict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM App Audio \(pid)",
            kAudioAggregateDeviceUIDKey: "\(AOMApp.tapAggregatePrefix)\(pid).\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: uid,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                              kAudioSubTapDriftCompensationKey: true]]
        ]
        var aggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggregateStatus = AudioHardwareCreateAggregateDevice(aggregateDict as CFDictionary, &aggregateID)
        guard aggregateStatus == noErr, aggregateID != kAudioObjectUnknown else {
            if ownsTap { AudioHardwareDestroyProcessTap(tapID) }
            throw LocalAudioCapture.Refusal(message: "Audio capture device could not be created (\(aggregateStatus)).")
        }
        func discard() {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            if ownsTap { AudioHardwareDestroyProcessTap(tapID) }
        }
        guard let format = property(tapID, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              supports(format),
              let rate = property(aggregateID, selector: kAudioDevicePropertyNominalSampleRate, as: Float64.self),
              rate.isFinite, rate > 0 else {
            discard()
            throw LocalAudioCapture.Refusal(message: "The app audio format or selected output is unavailable.")
        }
        // The chain runs at the device's rate: EQ, Magic Boost and Overdrive
        // are built for it (a rate change rebuilds the session).
        // 9.6.2: silent until it is known that this is still the receiver.
        let mixer = MixerBox(gain: storedGain(bundleID: bundleID), muted: true,
                             magicBoost: UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(bundleID)),
                             eq: appEQ(bundleID: bundleID, sampleRate: rate), sampleRate: rate)
        tune(mixer, bundleID: bundleID, outputUID: uid)
        mixer.deviceGain = deviceGain
        let eventName = Self.eventName(pid: pid, bundleID: bundleID)
        let stream: AirPlayDirectStream
        do {
            stream = try AirPlayDirectStream(aggregateID: aggregateID, device: device, mixer: mixer, eventName: eventName,
                                             onReconfigure: onReconfigure)
        } catch AirPlayDirectStream.SetupError.start(let status) {
            discard()
            throw LocalAudioCapture.Refusal(message: "Audio capture could not start (\(status)). Check Screen & System Audio Recording permission.")
        } catch {
            // 7.3.1 (audit AUD-05): the error itself (and its OSStatus) is kept.
            let code = (error as NSError).code
            GestureLog.shared.logFromAnyThread("Direct AirPlay setup for \(eventName) failed: \(error) (\(code))", level: .error)
            discard()
            throw LocalAudioCapture.Refusal(message: "The app audio format or selected output is unavailable (\(code)).")
        }
        let made = DirectCapture(tapID: tapID, ownsTap: ownsTap, description: description, aggregateID: aggregateID, mixer: mixer, stream: stream)
        let startStatus = stream.start()
        guard startStatus == noErr else {
            made.discard()
            throw LocalAudioCapture.Refusal(message: "Audio capture was refused (\(startStatus)). Check Screen & System Audio Recording permission.")
        }
        return made
    }

    private static func eventName(pid: pid_t, bundleID: String) -> String { "app:" + (bundleID.isEmpty ? "pid-\(pid)" : bundleID) }

    /// The session over a running direct stream, with the settings as they are
    /// now: they may have changed while it was made.
    private func makeSession(on direct: DirectCapture, pid: pid_t, bundleID: String, ids: [AudioObjectID], device: AudioOutputDevice) -> Session {
        let gain = Self.storedGain(bundleID: bundleID)
        let stream = direct.stream
        direct.mixer.gain = gain
        Self.tune(direct.mixer, bundleID: bundleID, outputUID: device.uid)
        direct.mixer.muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID))
        let session = Session(pid: pid, bundleID: bundleID, tapID: direct.tapID, aggregateID: direct.aggregateID,
                              procID: nil, box: .passRetained(direct.mixer), gain: gain, muted: false)
        session.processIDs = ids.sorted()
        session.tapDescription = direct.description
        session.outputUID = device.uid
        session.sampleRate = stream.sampleRate
        session.outputSampleRate = stream.sampleRate
        session.isAirPlay = true
        session.stream = stream
        // 7.38 (HomePod report, phase 1): its events carry the receiver and
        // the stream's session, and its gaps are measured at its rate.
        let eventName = Self.eventName(pid: pid, bundleID: bundleID)
        session.eventSource = AudioEventLog.shared.register(name: eventName, receiver: stream.receiverKey, session: stream.session,
                                                            sampleRate: stream.sampleRate, rings: [stream.events]) { [weak stream] in
            stream?.eventCounters ?? [:]
        }
        AudioEventLog.shared.record(.tapAttached, source: eventName, receiver: stream.receiverKey, session: stream.session,
                                    value: Int64(ids.count), detail: "pid \(pid), \(ids.count) process objects, to \(device.name)")
        AudioEventLog.shared.record(.outputStarted, source: eventName, receiver: stream.receiverKey, session: stream.session,
                                    detail: "AirPlay direct, \(Int(stream.sampleRate.rounded())) Hz, \(stream.ioFrames)-frame IO")
        return session
    }

    /// Direct sessions stop here, off main: a 5 ms fade-out (waited for up to
    /// 30 ms), then IO, the IOProc, the aggregate and the tap, in that order.
    private static let directTeardown = DispatchQueue(label: "com.kyw.allofmacos.audio.direct.teardown", qos: .userInitiated)

    /// 8.10 (analysis report P0-1): quitting waits, up to `timeout`, for the
    /// direct teardowns already queued (IO, IOProc, aggregate, tap). The
    /// queue is serial, so a marker behind them runs once they are done.
    /// Bounded: an unbounded `sync` in `applicationWillTerminate` once hung
    /// a quit (see GestureStatistics.flushPendingWrites).
    /// 9.2: and for the local captures' queue.
    static func drainTeardown(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let direct = AOMBoundedDrain.wait(on: directTeardown, timeout: timeout)
        let local = AOMBoundedDrain.wait(on: LocalAudioCapture.queue, timeout: max(0, deadline.timeIntervalSinceNow))
        return direct && local
    }

    /// 7.28 (audio review P0-2): a muted app on the direct path — its tap
    /// alone, which keeps it silent with no aggregate and no IO thread.
    private func createMuteOnlySession(pid: pid_t, bundleID: String, ids: [AudioObjectID], snapshot: AudioControlSnapshot,
                                       gain: Float) -> Session? {
        guard let uid = snapshot.targetOutputUID(for: bundleID), !ids.isEmpty else { return nil }
        let description = Self.captureDescription(processIDs: ids, bundleID: bundleID)
        var tapID = AudioObjectID(kAudioObjectUnknown)
        let status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr, tapID != kAudioObjectUnknown else {
            errors[pid] = "Can't mute this app’s audio (\(status)). Check Screen & System Audio Recording permission."
            return nil
        }
        let session = Session(pid: pid, bundleID: bundleID, tapID: tapID, aggregateID: AudioObjectID(kAudioObjectUnknown),
                              procID: nil, box: .passRetained(MixerBox(gain: gain, muted: true)), gain: gain, muted: true)
        session.processIDs = ids.sorted()
        session.tapDescription = description
        session.outputUID = uid
        session.isAirPlay = true
        session.muteOnly = true
        AudioEventLog.shared.record(.tapAttached, source: Self.eventName(pid: pid, bundleID: bundleID), value: Int64(ids.count),
                                    detail: "pid \(pid), muted: tap only, no stream")
        return session
    }

    /// Unmuted while playing: the stream on the mute-only session's own tap.
    /// A failure restores native playback (the user asked to hear the app).
    private func upgradeToDirect(_ session: Session, ids: [AudioObjectID], snapshot: AudioControlSnapshot) {
        let receiver = snapshot.targetOutputUID(for: session.bundleID).flatMap { snapshot.device(uid: $0) }
        guard receiver?.canStart(isAirPlay: true) == true, session.tapDescription != nil else {
            refuseDirect(pid: session.pid, bundleID: session.bundleID, ids: ids, snapshot: snapshot, replacing: session)
            return
        }
        beginDirect(pid: session.pid, bundleID: session.bundleID, ids: ids, snapshot: snapshot, replacing: session)
    }

    /// Muted: the stream and its aggregate go (after their 5 ms fade), the
    /// tap stays and keeps the app silent.
    private func downgradeToMuteOnly(_ session: Session) {
        guard let stream = session.stream else { return }
        let muted = Session(pid: session.pid, bundleID: session.bundleID, tapID: session.tapID,
                            aggregateID: AudioObjectID(kAudioObjectUnknown), procID: nil,
                            box: .passRetained(MixerBox(gain: session.gain, muted: true)), gain: session.gain, muted: true)
        muted.processIDs = session.processIDs
        muted.membership = session.membership
        muted.tapRewrites = session.tapRewrites
        muted.tapDescription = session.tapDescription
        muted.outputUID = session.outputUID
        muted.isAirPlay = true
        muted.muteOnly = true
        sessions[session.pid] = muted
        session.stream = nil
        if let events = session.eventSource {
            AudioEventLog.shared.unregister(events)
            session.eventSource = nil
            AudioEventLog.shared.record(.tapDetached, source: events.name, receiver: events.receiver, session: events.session,
                                        detail: "pid \(session.pid), muted: stream released, tap kept")
        }
        let box = session.box, aggregateID = session.aggregateID
        Self.directTeardown.async {
            stream.stop()
            AudioHardwareDestroyAggregateDevice(aggregateID)
            box.release()
        }
        GestureLog.shared.logFromAnyThread("Audio session muted, stream released: pid \(session.pid) (\(session.bundleID))", level: .noMatch)
    }

    static func supports(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatID == kAudioFormatLinearPCM &&
        format.mFormatFlags & kAudioFormatFlagIsFloat != 0 &&
        format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0 &&
        format.mBitsPerChannel == 32 && (1...2).contains(format.mChannelsPerFrame) &&
        format.mSampleRate.isFinite && format.mSampleRate > 0
    }

    /// `runningOutput`: the snapshot's playing process objects.
    private func updateProcesses(_ session: Session, ids: [AudioObjectID], runningOutput: Set<AudioObjectID>) {
        guard ids != session.processIDs else { session.membership.settle(); return }
        // An empty snapshot during helper replacement is transient. Keep the
        // tap alive; the next process-list notification updates its membership.
        guard !ids.isEmpty, let description = session.tapDescription else { return }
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
            return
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
            return
        }
        session.processIDs = members
        session.tapRewrites += 1
        if let events = session.eventSource {
            AudioEventLog.shared.record(.tapRewrite, source: events.name, value: Int64(members.count),
                                        detail: "\(previous.count) → \(members.count) process objects")
        }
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
            device: device, isAirPlay: isAirPlay,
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
                         appBoost: UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMagicBoost(session.bundleID)) ? 1 : 0)
        return true
    }

    /// `recover` is false for capture failures: an app whose audio cannot be
    /// tapped (for example offloaded playback) must not be re-muted in a loop.
    private func failAirPlay(_ session: Session, message: String, recover: Bool = true) {
        let key = "\(session.outputUID)|\(session.bundleID)"
        stop(pid: session.pid)
        errors[session.pid] = message
        airPlayCaptureFailures[key] = message
        attachFailures[session.pid] = AudioAttachFailure(ids: session.processIDs, outputUID: session.outputUID)
        GestureLog.shared.logFromAnyThread(message, level: .error)
        if recover { scheduleAirPlayRecovery(uid: session.outputUID, pid: session.pid, bundleID: session.bundleID) }
    }

    /// Native playback is already restored when this runs; the retry only
    /// re-attaches capture once the receiver is reachable again.
    private func scheduleAirPlayRecovery(uid: String, pid: pid_t, bundleID: String) {
        guard !uid.isEmpty, isEnabled, !systemSleeping, Self.airPlayProcessingEnabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var entry = airPlayAutoRetries[uid] ?? (0, 0)
        if now - entry.lastAttempt > 300 { entry.count = 0 }
        guard let ticket = airPlayRecovery.reserve(uid: uid, pid: pid, bundleID: bundleID,
                                                  hasBudget: entry.count < Self.airPlayRetryDelays.count) else { return }
        let delay = Self.airPlayRetryDelays[entry.count]
        entry.count += 1
        entry.lastAttempt = now
        airPlayAutoRetries[uid] = entry
        GestureLog.shared.logFromAnyThread(String(format: "AirPlay output will reconnect in %.2f s", delay), level: .noMatch)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let targets = self.airPlayRecovery.take(uid: uid, ticket: ticket),
                  self.isEnabled, !self.systemSleeping, Self.airPlayProcessingEnabled else { return }
            // Only failed producers need their retry suppression lifted.
            // Never stop a replacement session, a healthy peer or another
            // app's non-recoverable capture failure on this receiver.
            for (pid, bundleID) in targets where self.sessions[pid] == nil &&
                self.bundleIDsByPID[pid] == bundleID && self.controlSnapshot.targetOutputUID(for: bundleID) == uid {
                self.errors[pid] = nil
                self.attachFailures[pid] = nil
                self.airPlayCaptureFailures["\(uid)|\(bundleID)"] = nil
            }
            MainActor.assumeIsolated { SharedOutputRenderer.shared.resetAirPlayFailures(uid: uid) }
            self.scheduleSync()
        }
    }

    private func fail(_ session: Session, message: String) {
        // Last-resort restore after in-place recovery failed. Suppress repeated
        // tap creation until explicit recovery or a genuine topology change.
        stop(pid: session.pid)
        errors[session.pid] = message
        attachFailures[session.pid] = AudioAttachFailure(ids: controlSnapshot.objectsByOwner[session.pid] ?? [],
                                                         outputUID: session.outputUID)
        GestureLog.shared.logFromAnyThread(message, level: .error)
    }

    static func destroy(_ session: Session) {
        if session.muteOnly {
            session.box.release()
            AudioHardwareDestroyProcessTap(session.tapID)
            AudioEventLog.shared.record(.tapDetached, source: "app:" + session.bundleID, detail: "pid \(session.pid), mute-only tap")
            return
        }
        if let stream = session.stream {
            session.stream = nil
            if let events = session.eventSource {
                AudioEventLog.shared.unregister(events)
                session.eventSource = nil
                AudioEventLog.shared.record(.tapDetached, source: events.name, receiver: events.receiver, session: events.session,
                                            detail: "pid \(session.pid)")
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
        // Stop both callbacks before releasing the transport, mixer or tap:
        // the output's here, the capture's on its queue (9.2).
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
        let box = session.box, tapID = session.tapID, aggregateID = session.aggregateID, procID = session.procID
        session.procID = nil
        LocalAudioCapture.queue.async {
            LocalAudioCapture.takeApart(tapID: tapID, aggregateID: aggregateID, procID: procID)
            box.release()
        }
    }
}

extension Notification.Name {
    /// The app-audio rows changed (posted by the engine, observed by the mixer).
    /// 7.40: one name instead of the string in four places.
    static let aomAudioAppsChanged = Notification.Name("AOMAudioAppsChanged")
    /// macOS switched between light and dark (a distributed notification).
    static let appleInterfaceThemeChanged = Notification.Name("AppleInterfaceThemeChangedNotification")
}
