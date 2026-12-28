import AOMCore
import AppKit
import Accelerate
import CoreAudio
import AudioToolbox
import AVFoundation
import Darwin
import os

// 7.36 (review P2-02): split out of AppAudioEngine.swift — the process
// hierarchy (which app a helper plays for), the running audio apps, and gain,
// mute and the session lifecycle. Core Audio plumbing stays in the engine.

/// Main-queue ownership for delayed recovery. Removing a UID from a set
/// alone is not enough: an old callback can then consume a *new* request
/// for the same receiver. Failed direct streams also share a retry budget,
/// not a lifetime: a healthy app on that receiver must keep playing.
struct AirPlayRecoveryTickets {
    private struct Attempt {
        let ticket = UUID()
        var targets: [pid_t: String]
    }
    private var pending: [String: Attempt] = [:]
    private var crackle: (uid: String, ticket: UUID)?
    var isEmpty: Bool { pending.isEmpty }

    func contains(uid: String, pid: pid_t, bundleID: String) -> Bool {
        pending[uid]?.targets[pid] == bundleID
    }

    mutating func reserve(uid: String, pid: pid_t, bundleID: String, hasBudget: Bool) -> UUID? {
        if pending[uid] != nil {
            pending[uid]?.targets[pid] = bundleID
            return nil
        }
        guard hasBudget else { return nil }
        if crackle?.uid == uid { crackle = nil }
        let attempt = Attempt(targets: [pid: bundleID])
        pending[uid] = attempt
        return attempt.ticket
    }

    mutating func take(uid: String, ticket: UUID) -> [pid_t: String]? {
        guard pending[uid]?.ticket == ticket else { return nil }
        return pending.removeValue(forKey: uid)?.targets
    }

    mutating func reserveCrackle(uid: String) -> UUID? {
        guard crackle == nil, pending[uid] == nil else { return nil }
        let ticket = UUID()
        crackle = (uid, ticket)
        return ticket
    }

    mutating func takeCrackle(_ ticket: UUID) -> Bool {
        guard crackle?.ticket == ticket else { return false }
        crackle = nil
        return true
    }

    mutating func cancel(pid: pid_t) {
        for uid in Array(pending.keys) where pending[uid]?.targets[pid] != nil {
            pending[uid]?.targets[pid] = nil
            if pending[uid]?.targets.isEmpty == true { pending[uid] = nil }
        }
    }

    mutating func cancel(uid: String) {
        pending[uid] = nil
        if crackle?.uid == uid { crackle = nil }
    }

    mutating func cancelAll() { pending.removeAll(); crackle = nil }
}

@available(macOS 14.2, *)
extension AppAudioEngine {
    // MARK: - Process Hierarchy & Helpers

    private static func parentPID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        if size == MemoryLayout<proc_bsdinfo>.size {
            return pid_t(info.pbi_ppid)
        }
        return nil
    }

    typealias ResponsiblePID = @convention(c) (pid_t) -> pid_t
    static let responsiblePID: ResponsiblePID? = {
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

    static func owner(of object: AudioObjectID, pid: pid_t, lookup: AudioOwnerLookup<NSRunningApplication>, fallback: () -> [AudioOwnerIdentity]) -> pid_t? {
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

    /// 9.2: the PID of a process object stays the same for as long as the
    /// object is in the list. Half of what an idle sweep read was this.
    private struct ProcessPIDs {
        var entries: [AudioObjectID: pid_t] = [:]
        var generation: UInt64 = 0
    }
    private static let processPIDs = OSAllocatedUnfairLock(initialState: ProcessPIDs())

    static func processIDs(of objects: [AudioObjectID],
                           read: (AudioObjectID) -> pid_t? = { property($0, selector: kAudioProcessPropertyPID, as: pid_t.self) }) -> [AudioObjectID: pid_t] {
        // The engine, recorder and ducking can read concurrently. Do not
        // hold this lock over HAL, or publish across a reset or newer list.
        let (known, generation) = processPIDs.withLock { cache in
            cache.generation &+= 1
            return (cache.entries, cache.generation)
        }
        var pids: [AudioObjectID: pid_t] = [:]
        for object in objects { pids[object] = known[object] ?? read(object) }
        let listed = pids
        processPIDs.withLock { cache in
            if cache.generation == generation { cache.entries = listed }
        }
        return pids
    }

    /// 9.3.1: numbers given out afresh (Core Audio restarted) name other processes.
    static func forgetProcessIDs() {
        processPIDs.withLock { cache in
            cache.generation &+= 1
            cache.entries.removeAll()
        }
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
        let objects = objects ?? processObjectList()
        let pids = processIDs(of: objects)
        for obj in objects {
            guard let rawPID = pids[obj], rawPID > 0, rawPID != ProcessInfo.processInfo.processIdentifier else { continue }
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

    /// What AOM itself plays through, which the owners above leave out.
    static func ownProcessObjects() -> [AudioObjectID] {
        let objects = processObjectList(), pids = processIDs(of: objects), own = ProcessInfo.processInfo.processIdentifier
        return objects.filter { pids[$0] == own }
    }

    private static func processObjectList() -> [AudioObjectID] {
        readProcessObjectList() ?? []
    }

    nonisolated static func readProcessObjectList() -> [AudioObjectID]? {
        var address = AudioOutputService.address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        return readProcessObjectList(byteCount: size) { storage, bytes in
            AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, storage) == noErr
        }
    }

    /// The process list can shrink between HAL calls. Never register a
    /// listener on unfilled tail entries, or hand HAL a partial-ID buffer.
    nonisolated static func readProcessObjectList(byteCount: UInt32,
        read: (UnsafeMutableRawPointer, inout UInt32) -> Bool) -> [AudioObjectID]? {
        let stride = UInt32(MemoryLayout<AudioObjectID>.stride)
        guard byteCount > 0 else { return [] }
        guard byteCount.isMultiple(of: stride) else { return nil }
        var objects = [AudioObjectID](repeating: 0, count: Int(byteCount / stride))
        var actual = byteCount
        guard objects.withUnsafeMutableBytes({ read($0.baseAddress!, &actual) }),
              actual <= byteCount, actual.isMultiple(of: stride) else { return nil }
        if actual < byteCount { objects.removeLast(Int((byteCount - actual) / stride)) }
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
            state.muted = d.bool(forKey: AOMDefaultsKey.audioMute(state.bundleID))
            state.tapped = sessions[state.pid] != nil
            state.isPlaying = playingPIDs.contains(state.pid)
            state.outputDeviceUID = d.string(forKey: AOMDefaultsKey.audioRoute(state.bundleID))
            state.magicBoost = d.bool(forKey: AOMDefaultsKey.audioMagicBoost(state.bundleID))
            state.overdrive = AppAudioPreferences.overdrive(bundleID: state.bundleID, defaults: d)
            state.balance = AppAudioPreferences.balance(bundleID: state.bundleID, defaults: d)
            let status = self.status(pid: state.pid, bundleID: sessions[state.pid]?.bundleID ?? state.bundleID)
            state.error = status.phase == .error ? status.detail : nil
            state.processing = status.phase
            state.processingStatus = status.detail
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
        UserDefaults.standard.set(uid, forKey: AOMDefaultsKey.audioRoute(bundleID))
        for pid in pids(of: bundleID) {
            airPlayRecovery.cancel(pid: pid)
            retryAfter.removeValue(forKey: pid)
            failedProcessIDs.removeValue(forKey: pid)
        }
        scheduleSync()
    }

    /// The running copies of an app in the last identity list.
    private func pids(of bundleID: String) -> [pid_t] {
        appIdentitySnapshot.compactMap { $0.bundleID == bundleID && $0.pid > 0 ? $0.pid : nil }
    }

    /// AOM's own volume for an output without one (9.2): the sessions that
    /// play to it take the step at once, and the next sync, off the main
    /// thread, adds an app that needs a session only now. Each step used to
    /// read the whole process table on the main thread.
    func setDeviceGain(_ gain: Float, uid: String) {
        for session in sessions.values where session.outputUID == uid && !session.isAirPlay {
            session.box.takeUnretainedValue().deviceGain = gain
        }
        scheduleSync()
    }

    func setMagicBoost(_ enabled: Bool, bundleID: String) {
        UserDefaults.standard.set(enabled, forKey: AOMDefaultsKey.audioMagicBoost(bundleID))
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
        if lacksSession(bundleID) { syncOnceSettled() }
        return true
    }

    /// The app's stored Volume Overdrive, in its live sessions.
    func refreshOverdrive(bundleID: String) {
        let stored = AppAudioPreferences.overdrive(bundleID: bundleID)
        for session in sessions.values where session.bundleID == bundleID {
            session.box.takeUnretainedValue().overdrive = stored
        }
        if lacksSession(bundleID) { syncOnceSettled() }
    }

    /// Whether a running copy of the app has no session yet, so a change of
    /// its settings needs a sync to make one. 9.2: one that has them all took
    /// the change already; a slider asked for a full sweep with every step.
    private func lacksSession(_ bundleID: String) -> Bool {
        let running = pids(of: bundleID)
        return running.isEmpty || running.contains { sessions[$0] == nil }
    }

    /// 8.10 (analysis report P0-2): every process tap the system holds, or
    /// nil when the list can't be read (which is not an empty list).
    nonisolated static func systemTapList() -> Set<AudioObjectID>? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTapList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return nil }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var taps = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &taps) == noErr
        else { return nil }
        return Set(taps.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    nonisolated static func property<T>(_ object: AudioObjectID, selector: AudioObjectPropertySelector,
                                                as type: T.Type) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, value) == noErr,
              size == UInt32(MemoryLayout<T>.size) else { return nil }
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
        if let stored = UserDefaults.standard.string(forKey: AOMDefaultsKey.audioRoute(bundleID)),
           AudioOutputService.devices().contains(where: { $0.uid == stored }) { return stored }
        // Keep the preference so reconnecting headphones restores the route.
        return defaultOutputDeviceUID()
    }

    // MARK: - Gain / mute / lifecycle

    /// Retune existing sessions by durable app identity. Inactive apps keep the
    /// saved settings; the normal sync path attaches only when audio is ready.
    func refreshGainAndMute(bundleID: String) {
        let gain = Self.storedGain(bundleID: bundleID)
        let muted = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMute(bundleID))
        var changesKind = false
        for session in sessions.values where session.bundleID == bundleID {
            changesKind = changesKind || session.muted != muted
            session.gain = gain
            session.muted = muted
            session.box.takeUnretainedValue().gain = gain
            session.box.takeUnretainedValue().muted = muted
            hearAgain(session)
        }
        // Mute moves a session to its tap alone and back.
        if changesKind || lacksSession(bundleID) { scheduleSync() }
    }

    /// Unmuted while its app plays: a resting session is heard at once, not
    /// after the next sweep.
    private func hearAgain(_ session: Session) {
        if session.isResting, !session.muted, controlSnapshot.playingOwners.contains(session.pid) { resume(session) }
    }

    /// Starts (or retunes) the tap session for a pid.
    func setGain(_ gain: Float, muted: Bool = false, pid: pid_t) -> Bool {
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        let clamped = Mixer.clamp(gain)
        persistState(gain: clamped, muted: muted, pid: pid)
        if let session = sessions[pid] {
            session.box.takeUnretainedValue().gain = clamped
            session.box.takeUnretainedValue().muted = muted
            let changesKind = session.muted != muted
            session.gain = clamped
            session.muted = muted
            sessions[pid] = session
            hearAgain(session)
            // 7.28: mute moves a direct session to its tap alone and back;
            // 9.2: a local one lets go of its output, too.
            if changesKind { scheduleSync() }
            return true
        }
        // Persist quiet-app settings and arm once process objects are available.
        // All attachment policy (including failed-start suppression) lives in
        // sync. 9.3.1: off the main thread. A shortcut that set an app's volume
        // read the whole process table on it, for a session that is made later.
        scheduleSync()
        return errors[pid] == nil
    }

    func stop(pid: pid_t) {
        attaching[pid] = nil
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
        guard isEnabled, !systemSleeping, Self.airPlayProcessingEnabled, !uid.isEmpty else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        crackleRestarts.removeAll { now - $0 > 60 }
        let affected = sessions.values.filter { $0.outputUID == uid && $0.isAirPlay && !$0.isDirect }
        guard crackleRestarts.count < 4,
              now - (crackleRestarts.last ?? -.infinity) >= 8, !affected.isEmpty,
              let ticket = airPlayRecovery.reserveCrackle(uid: uid) else { return false }
        crackleRestarts.append(now)
        GestureLog.shared.logFromAnyThread(
            "Confirmed AirPlay transport faults; reconnecting only the affected output", level: .error)
        // The audio control path runs on the main queue, never the HAL callback.
        // A bounded delay coalesces bursts and avoids rapid tap teardown.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.airPlayRecovery.takeCrackle(ticket),
                  self.isEnabled, !self.systemSleeping, Self.airPlayProcessingEnabled,
                  affected.allSatisfy({ self.sessions[$0.pid] === $0 && $0.outputUID == uid }) else { return }
            self.retryAirPlay(uid: uid, requestedPID: 0)
        }
        return true
    }

    func stopAll() {
        invalidatePendingControl()
        pendingAirPlayPIDs.removeAll()
        attaching.removeAll()
        for pid in Array(sessions.keys) { stop(pid: pid) }
        _ = MainActor.assumeIsolated { SharedOutputRenderer.shared.shutdown() }
    }

    /// 8.10 (analysis report P0-1, P1-2): quitting. Stops every session, then
    /// waits a bounded time for the teardowns that run off main (AirPlay
    /// direct streams and AirPlay output renderers), so no tap, aggregate or
    /// output unit is left to the process exit. True when all finished.
    @discardableResult
    func stopAllForTermination(timeout: TimeInterval = AOMBoundedDrain.terminationBudget) -> Bool {
        invalidatePendingControl()
        pendingAirPlayPIDs.removeAll()
        attaching.removeAll()
        for pid in Array(sessions.keys) { stop(pid: pid) }
        let outputs = MainActor.assumeIsolated { SharedOutputRenderer.shared.shutdown() }
        let deadline = Date().addingTimeInterval(timeout)
        let captures = Self.drainTeardown(timeout: timeout)
        let renderers = SharedOutputRenderer.drain(outputs, timeout: max(0, deadline.timeIntervalSinceNow))
        if !captures || !renderers {
            AudioEventLog.shared.record(.outputStopped, source: "system",
                                        detail: "Quit: audio teardown still running after \(Int(timeout * 1000)) ms")
        }
        return captures && renderers
    }

    func session(pid: pid_t) -> Session? { sessions[pid] }

    private func persistState(gain: Float, muted: Bool, pid: pid_t) {
        let app = Self.mainApp(for: pid) ?? NSRunningApplication(processIdentifier: pid)
        if let bundleID = app?.bundleIdentifier, !bundleID.isEmpty {
            UserDefaults.standard.set(Double(gain), forKey: AOMDefaultsKey.audioGain(bundleID))
            UserDefaults.standard.set(muted, forKey: AOMDefaultsKey.audioMute(bundleID))
        }
    }

    static func storedGain(bundleID: String) -> Float {
        Mixer.clamp(Float(UserDefaults.standard.object(forKey: AOMDefaultsKey.audioGain(bundleID)) as? Double ?? 1))
    }
}
