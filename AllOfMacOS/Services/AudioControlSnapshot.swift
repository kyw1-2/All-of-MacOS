import AOMCore
import AppKit
import CoreAudio
import Darwin

extension AudioOutputDevice {
    /// Transition-only check: the HAL can reassign an object ID while a tap
    /// or renderer is being created. An unknown transport isn't proof of a
    /// local device and must never silently select AVAudioEngine.
    func canStart(isAirPlay: Bool, lookup: (AudioDeviceID) -> String? = AudioOutputService.deviceUID,
                  transport: (AudioDeviceID) -> UInt32 = AudioOutputRestore.transportType(of:)) -> Bool {
        guard lookup(id) == uid else { return false }
        let type = transport(id)
        return type != 0 && (type == kAudioDeviceTransportTypeAirPlay) == isAirPlay
    }
}

/// A running (or manually added, closed) app as the mixer lists it, as plain
/// values so the list can be built off the main thread. Icons are loaded on
/// main, once per bundle path, by the engine.
struct AudioAppIdentity: Equatable, Sendable {
    let pid: pid_t
    let name: String
    let bundleID: String
    let bundlePath: String?
}

/// What one gather needs to know about the engine, captured on main so the
/// gather itself never touches engine state.
struct AudioControlGatherRequest: Sendable {
    var sequence: UInt64
    /// Post `AOMAudioAppsChanged` after the apply even when nothing changed.
    var announce = true
    /// Read process objects, playback, devices and session facts. Off while
    /// App Audio is disabled (unless the mixer asked for playback) or asleep.
    var sweep = true
    var appAudioEnabled = true
    var includeIdentities = false
    var identityGeneration: UInt64 = 0
    /// PIDs already in the identity list: a newly playing regular app outside
    /// it forces a rebuild in the same gather.
    var knownPIDs = Set<pid_t>()
    /// 7.28 (audio review P1-1): AirPlay devices a direct stream runs on. Its
    /// IsAlive listener already rebuilds on a change, so their readiness is
    /// not read again on every sweep (a property read on a device mid-IO).
    var liveDirectDevices = Set<AudioDeviceID>()
    /// 7.28: read each process's IsRunningInput only while someone asked for
    /// recording owners recently (a third of the per-process reads).
    var readsInput = true
    /// Live sessions: whether their app terminated, and their taps' formats.
    var sessionPIDs = Set<pid_t>()
    var tapIDs = Set<AudioObjectID>()
    /// 8.10 (analysis report P0-2): mute-only taps, checked against the
    /// system's tap list.
    var muteOnlyTapIDs = Set<AudioObjectID>()
}

/// Everything the audio control apply step reads from CoreAudio and
/// LaunchServices, gathered in one pass on the control queue. A value: the
/// apply step on main only does bookkeeping against it.
struct AudioControlSnapshot: Sendable {
    var sequence: UInt64 = 0
    var announce = false
    /// False when the gather skipped the process sweep (see the request).
    var swept = false
    /// nil: the list read failed, which is not an empty list.
    var processObjects: [AudioObjectID]?
    var objectsByOwner: [pid_t: [AudioObjectID]] = [:]
    /// Process objects whose `kAudioProcessPropertyIsRunningOutput` is 1.
    var runningOutput = Set<AudioObjectID>()
    /// Process objects whose `kAudioProcessPropertyIsRunningInput` is 1.
    var runningInput = Set<AudioObjectID>()
    /// Whether `runningInput` was read in this sweep (7.28).
    var readInput = false
    var playingOwners = Set<pid_t>()
    var defaultOutputID: AudioDeviceID?
    var defaultOutputUID: String?
    var defaultOutputTransport: UInt32?
    /// Present only for a sweep whose default output agreed at both ends.
    /// A device notification after the gather also invalidates the result.
    var verifiedDeviceGeneration: UInt64?
    var devices: [AudioOutputDevice] = []
    var transport: [AudioDeviceID: UInt32] = [:]
    /// 6.5: AirPlay devices that answered "not alive" or a zero nominal rate
    /// (`AirPlayDeviceReadiness`), read here on the control queue so the apply
    /// step never asks the HAL on main while a HomePod reconnects.
    var unreadyAirPlay = Set<AudioDeviceID>()
    /// Configured software output gain per device UID (absent: unity).
    var softwareGains: [String: Float] = [:]
    /// Tap formats of the request's taps; a tap in `queriedTaps` but missing
    /// here failed its read (a transient during stream start).
    var tapFormats: [AudioObjectID: AudioStreamBasicDescription] = [:]
    var queriedTaps = Set<AudioObjectID>()
    /// 8.10: the request's mute-only taps when the system's tap list was
    /// read, and which of them it no longer holds.
    var checkedMuteOnlyTaps = Set<AudioObjectID>()
    var missingMuteOnlyTaps = Set<AudioObjectID>()
    /// Session PIDs whose application is gone.
    var terminatedPIDs = Set<pid_t>()
    /// The rebuilt identity list, or nil when the gather kept the current one.
    var apps: [AudioAppIdentity]?
    var identityGeneration: UInt64 = 0
    var takenAt: TimeInterval = -.infinity

    static let empty = AudioControlSnapshot()

    private static func knownTransport(_ type: UInt32?) -> UInt32? {
        guard let type, type != kAudioDeviceTransportTypeUnknown else { return nil }
        return type
    }

    func knownTransport(of device: AudioOutputDevice) -> UInt32? {
        Self.knownTransport(transport[device.id])
    }

    /// Used only after verifying route identity and transport compatibility.
    /// Do not backfill per-route start evidence when its own read failed.
    var knownDefaultTransport: UInt32? {
        Self.knownTransport(defaultOutputTransport) ?? defaultOutputID.flatMap { Self.knownTransport(transport[$0]) }
    }

    func isAirPlay(_ device: AudioOutputDevice) -> Bool {
        knownTransport(of: device) == kAudioDeviceTransportTypeAirPlay
    }

    func device(uid: String) -> AudioOutputDevice? { devices.first { $0.uid == uid } }

    /// An AirPlay device a direct session may attach to now.
    func isReadyAirPlay(_ device: AudioOutputDevice) -> Bool { !unreadyAirPlay.contains(device.id) }

    func softwareGain(uid: String) -> Float { softwareGains[uid] ?? 1 }

    /// A HAL object ID can be reused. Require the same UID as well as ID
    /// both in the list used for routing and at the end of the sweep. Missing
    /// transport isn't contradictory evidence about that device's identity.
    func matchesDefaultOutput(id: AudioDeviceID?, uid: String?) -> Bool {
        guard id == defaultOutputID, uid == defaultOutputUID else { return false }
        guard let id else { return uid == nil }
        guard id != kAudioObjectUnknown, let uid, !uid.isEmpty,
              devices.contains(where: { $0.id == id && $0.uid == uid }) else { return false }
        if let start = Self.knownTransport(defaultOutputTransport), let listed = Self.knownTransport(transport[id]) {
            return start == listed
        }
        return true
    }

    /// A successful zero-ID read means no default; a failed read cannot
    /// stand in for disconnection. No previous verification is reusable.
    mutating func verifyDefaultOutput(start: AudioOutputOrigin?, end: AudioOutputOrigin?,
                                      generation: UInt64, currentGeneration: UInt64) {
        verifiedDeviceGeneration = nil
        guard swept, generation == currentGeneration, let start, let end, start == end,
              matchesDefaultOutput(id: end.device?.id, uid: end.device?.uid) else { return }
        verifiedDeviceGeneration = generation
    }

    func isCurrent(identity: UInt64, devices: UInt64) -> Bool {
        guard identityGeneration == identity else { return false }
        // A failed process read is not evidence of stopped playback or a
        // change of membership that should reset failed-tap suppression.
        return !swept || (processObjects != nil && verifiedDeviceGeneration == devices)
    }

    /// Owners with a process object that records (microphone or other input).
    var recordingOwners: Set<pid_t> {
        Set(objectsByOwner.compactMap { pid, objects in objects.contains(where: runningInput.contains) ? pid : nil })
    }

    /// `AppAudioEngine.targetOutputUID(for:)` against this snapshot: a stored
    /// route while its device is connected, otherwise the default output.
    func targetOutputUID(for bundleID: String, defaults: UserDefaults = .standard) -> String? {
        if let stored = defaults.string(forKey: AOMDefaultsKey.audioRoute(bundleID)),
           devices.contains(where: { $0.uid == stored }) { return stored }
        return defaultOutputUID
    }

    /// Does every blocking read. Callable from any queue: it uses only the
    /// request and thread-safe statics (the owner cache is locked).
    @available(macOS 14.2, *)
    static func gather(_ request: AudioControlGatherRequest) -> AudioControlSnapshot {
        let interval = AOMPerformance.begin("Audio.sync")
        defer { AOMPerformance.end("Audio.sync", interval) }
        var snapshot = AudioControlSnapshot(sequence: request.sequence, announce: request.announce,
                                            identityGeneration: request.identityGeneration,
                                            takenAt: ProcessInfo.processInfo.systemUptime)
        let deviceGeneration = AudioOutputService.deviceCacheGeneration
        let origin = AudioOutputOrigin.current
        snapshot.defaultOutputID = origin?.device?.id
        snapshot.defaultOutputTransport = AppAudioEngine.outputTransport(snapshot.defaultOutputID)
        snapshot.defaultOutputUID = origin?.device?.uid
        var includeIdentities = request.includeIdentities
        if request.sweep {
            snapshot.swept = true
            snapshot.readInput = request.readsInput
            let objects = AppAudioEngine.readProcessObjectList()
            snapshot.processObjects = objects
            snapshot.objectsByOwner = AppAudioEngine.processObjectsByOwner(objects: objects ?? [])
            for object in snapshot.objectsByOwner.values.joined() {
                if AppAudioEngine.property(object, selector: kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1 {
                    snapshot.runningOutput.insert(object)
                }
                if request.readsInput,
                   AppAudioEngine.property(object, selector: kAudioProcessPropertyIsRunningInput, as: UInt32.self) == 1 {
                    snapshot.runningInput.insert(object)
                }
            }
            let running = snapshot.runningOutput
            snapshot.playingOwners = AudioPlaybackActivity.playingOwners(snapshot.objectsByOwner) { running.contains($0) }
            snapshot.devices = AudioOutputService.devices()
            for device in snapshot.devices {
                if let type = AppAudioEngine.outputTransport(device.id) {
                    snapshot.transport[device.id] = type
                    if type == kAudioDeviceTransportTypeAirPlay, !request.liveDirectDevices.contains(device.id),
                       !AirPlayDeviceReadiness.isReady(deviceID: device.id) {
                        snapshot.unreadyAirPlay.insert(device.id)
                    }
                }
                let gain = AudioOutputService.softwareGain(uid: device.uid, in: snapshot.devices,
                                                           appAudioEnabled: request.appAudioEnabled)
                if gain != 1 { snapshot.softwareGains[device.uid] = gain }
            }
            if !request.muteOnlyTapIDs.isEmpty, let live = AppAudioEngine.systemTapList() {
                snapshot.checkedMuteOnlyTaps = request.muteOnlyTapIDs
                snapshot.missingMuteOnlyTaps = request.muteOnlyTapIDs.subtracting(live)
            }
            for tap in request.tapIDs {
                snapshot.queriedTaps.insert(tap)
                if let format = AppAudioEngine.property(tap, selector: kAudioTapPropertyFormat,
                                                        as: AudioStreamBasicDescription.self) {
                    snapshot.tapFormats[tap] = format
                }
            }
            // Playback or process-object disappearance is not termination.
            for pid in request.sessionPIDs where NSRunningApplication(processIdentifier: pid)?.isTerminated != false {
                snapshot.terminatedPIDs.insert(pid)
            }
            // Some apps become regular only after their launch notification.
            // A newly playing owner must not wait for the identity TTL to
            // appear; its helpers may have been resolved while it was not
            // yet regular, so the next sweep re-resolves them.
            if !includeIdentities, snapshot.playingOwners.subtracting(request.knownPIDs).contains(where: {
                NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular
            }) {
                includeIdentities = true
                AppAudioEngine.resetOwnerResolution()
            }
        }
        if includeIdentities { snapshot.apps = appIdentities() }
        if request.sweep {
            let end = AudioOutputOrigin.current
            snapshot.verifyDefaultOutput(start: origin, end: end, generation: deviceGeneration,
                                         currentGeneration: AudioOutputService.deviceCacheGeneration)
        }
        return snapshot
    }

    /// Regular apps and known media players, then manually added apps that
    /// are not running (negative PIDs), sorted by name.
    static func appIdentities(defaults: UserDefaults = .standard) -> [AudioAppIdentity] {
        let knownMedia: Set<String> = [
            "com.apple.Music", "com.spotify.client", "com.apple.Safari",
            "com.google.Chrome", "org.mozilla.firefox", "org.videolan.vlc",
            "com.apple.QuickTimePlayerX", "com.tinyspeck.slackmacgap",
            "com.hnc.Discord", "us.zoom.xos", "com.apple.FaceTime",
            "com.apple.Podcasts", "com.apple.TV"
        ]
        let customApps = Set(defaults.stringArray(forKey: "AOMAudioUserApps") ?? [])
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier
        var results: [AudioAppIdentity] = []
        var seenPIDs = Set<pid_t>()
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid != ownPID, !seenPIDs.contains(pid) else { continue }
            let bundleID = app.bundleIdentifier ?? ""
            let isMedia = knownMedia.contains(bundleID) || customApps.contains(bundleID)
            guard isMedia || (app.activationPolicy == .regular && bundleID != ownBundleID) else { continue }
            seenPIDs.insert(pid)
            results.append(AudioAppIdentity(pid: pid, name: app.localizedName ?? bundleID, bundleID: bundleID,
                                            bundlePath: app.bundleURL?.path))
        }
        // Manually added apps remain configurable while closed.
        for (index, bundleID) in customApps.sorted().enumerated() where !results.contains(where: { $0.bundleID == bundleID }) {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            let name = url.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String }
                ?? url?.deletingPathExtension().lastPathComponent ?? bundleID
            results.append(AudioAppIdentity(pid: -pid_t(index + 1), name: name, bundleID: bundleID, bundlePath: url?.path))
        }
        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Don't repeat a failed tap on the same producer and output. A different
/// default can be selected without any change to the HAL device list.
struct AudioAttachFailure {
    private let processIDs: [AudioObjectID]
    private let outputUID: String?

    init(ids: [AudioObjectID], outputUID: String?) {
        processIDs = ids.sorted()
        self.outputUID = outputUID
    }

    /// Gathered IDs are sorted. A gap during handover isn't a new route.
    func blocks(ids: [AudioObjectID], outputUID: String?) -> Bool {
        processIDs == ids && (outputUID == nil || self.outputUID == outputUID)
    }
}

/// Main-thread bookkeeping for background gathers: at most one in flight, a
/// request meanwhile runs exactly one more afterwards, and a snapshot older
/// than one already applied (an inline sync overtook it) is dropped.
struct AudioControlSyncGate: Equatable {
    private(set) var inFlight = false
    private(set) var dirty = false
    private(set) var issued: UInt64 = 0
    private(set) var applied: UInt64 = 0
    private(set) var suspended = false
    private var retried = false

    /// Keep the background slot until its callback arrives, but fence off
    /// all work issued before sleep or a switch of processing mode.
    mutating func invalidate() {
        applied = issued
        retried = false
    }

    mutating func suspend() {
        invalidate()
        suspended = true
        dirty = false
    }

    mutating func resume() { suspended = false }

    /// The new background gather's sequence, or nil while one is running.
    mutating func beginBackground() -> UInt64? {
        guard !suspended else { return nil }
        guard !inFlight else { dirty = true; return nil }
        inFlight = true
        issued += 1
        return issued
    }

    /// An inline gather neither waits for nor blocks a background one.
    mutating func beginInline() -> UInt64 {
        issued += 1
        return issued
    }

    /// The background gather returned. True when another one should run.
    mutating func finishBackground() -> Bool {
        inFlight = false
        defer { dirty = false }
        return dirty
    }

    /// Whether a finished gather is newer than the last applied one.
    mutating func accept(_ sequence: UInt64) -> Bool {
        guard !suspended, sequence > applied else { return false }
        applied = sequence
        return true
    }

    enum Disposition: Equatable { case apply, retry, discard }

    /// One coalesced retry per burst; if HAL is down, the listeners and
    /// periodic sweep remain the backstop rather than an 80 ms retry loop.
    mutating func disposition(sequence: UInt64, current: Bool) -> Disposition {
        guard accept(sequence) else { return .discard }
        if current { retried = false; return .apply }
        guard !retried else { return .discard }
        retried = true
        return .retry
    }
}
