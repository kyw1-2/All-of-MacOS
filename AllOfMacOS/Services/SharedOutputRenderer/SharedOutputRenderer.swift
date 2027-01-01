import AOMCore
import AppKit
import AVFoundation
#if canImport(Synchronization)
import Synchronization
#endif

/// A stable graph per hardware output. App membership changes only the render
/// bus, never AVAudioEngine's connections while media is playing.
@MainActor
final class SharedOutputRenderer {
    static let shared = SharedOutputRenderer()
    nonisolated static let sampleRate: Double = 48000

    final class SourceToken {
        let id: UUID
        fileprivate let uid: String
        let isAirPlay: Bool
        let deviceID: AudioDeviceID
        private weak var bus: AppAudioRenderBus?
        init(id: UUID, uid: String, deviceID: AudioDeviceID, bus: AppAudioRenderBus, isAirPlay: Bool = false) {
            self.id = id; self.uid = uid; self.deviceID = deviceID; self.isAirPlay = isAirPlay
            self.bus = bus
        }

        func belongs(to current: AppAudioRenderBus?) -> Bool {
            current != nil && bus === current
        }
    }

    private final class DeviceGraph {
        let engine: AVAudioEngine
        let bus: AppAudioRenderBus
        let node: AVAudioSourceNode
        let deviceID: AudioDeviceID
        var observer: NSObjectProtocol?
        var failure: String?
        var missingSince: TimeInterval?
        /// 3.3.3 (A03): this output's ring and counters in the event log;
        /// they go when the graph does (every removal path drops it).
        var eventSource: AudioEventLog.Source?
        init(engine: AVAudioEngine, bus: AppAudioRenderBus, node: AVAudioSourceNode, deviceID: AudioDeviceID) {
            self.engine = engine; self.bus = bus; self.node = node; self.deviceID = deviceID
        }
        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let eventSource {
                AudioEventLog.shared.unregister(eventSource)
                AudioEventLog.shared.record(.outputStopped, source: eventSource.name)
            }
        }
    }
    /// Output Magic Boost is a switch, as in SoundSource; 0 = off, 1 = on.
    private var masterBoostLevel: Int = UserDefaults.standard.bool(forKey: AOMDefaultsKey.audioMasterBoost) ? 1 : 0

    func setMasterBoostLevel(_ level: Int) {
        masterBoostLevel = level > 0 ? 1 : 0
        for graph in graphs.values { graph.bus.setBoostLevel(masterBoostLevel) }
        for output in airPlayOutputs.values { output.bus.setBoostLevel(masterBoostLevel) }
    }

    /// Changes the AirPlay gain stage in place, without recreating a HAL
    /// device, process tap or mix thread. Local outputs keep their boost.
    func setAirPlayStableDynamics(_ enabled: Bool) {
        for output in airPlayOutputs.values { output.bus.setNetworkSafeDynamics(enabled) }
    }

    /// 3.3.3 (S06): the output Magic Boost preset (index into `AudioBoostPreset.all`).
    private var masterBoostPreset = AudioBoostPreset.index(of: AudioBoostPreset.storedID(bundleID: nil))

    func setMasterBoostPreset(_ index: Int) {
        masterBoostPreset = index
        for graph in graphs.values { graph.bus.setBoostPreset(index) }
        for output in airPlayOutputs.values { output.bus.setBoostPreset(index) }
    }

    /// 3.3.3 (S03): the Audio Unit effect on every output's master chain
    /// (nil: none), one instance per output, made here (main, never a
    /// render thread) and swapped in lock-free with a 10 ms crossfade.
    private(set) var masterEffect: AudioUnitEffectHost.Choice? =
        UserDefaults.standard.string(forKey: AudioUnitEffectHost.choiceKey).flatMap { AudioUnitEffectHost.Choice(key: $0) }

    /// Posted when another output effect, or none, was chosen.
    nonisolated static let masterEffectDidChange = Notification.Name("AOMAudioMasterEffectDidChange")

    private func makeMasterEffect() -> AudioUnitEffectHost? {
        guard let masterEffect else { return nil }
        return AudioUnitEffectHost(choice: masterEffect, sampleRate: Self.sampleRate,
                                   state: UserDefaults.standard.data(forKey: AudioUnitEffectHost.stateKey))
    }

    private var allBuses: [AppAudioRenderBus] { graphs.values.map(\.bus) + airPlayOutputs.values.map(\.bus) }

    /// Chooses the output effect (its saved state is kept only for the same
    /// component). False if the component could not be made; nothing changes then.
    @discardableResult
    func setMasterEffect(_ choice: AudioUnitEffectHost.Choice?) -> Bool {
        let defaults = UserDefaults.standard
        if let choice {
            guard AudioUnitEffectHost(choice: choice, sampleRate: Self.sampleRate) != nil else { return false }
            if choice.key != masterEffect?.key { defaults.removeObject(forKey: AudioUnitEffectHost.stateKey) }
            defaults.set(choice.key, forKey: AudioUnitEffectHost.choiceKey)
        } else {
            defaults.removeObject(forKey: AudioUnitEffectHost.choiceKey)
            defaults.removeObject(forKey: AudioUnitEffectHost.stateKey)
        }
        masterEffect = choice
        for bus in allBuses { bus.setEffect(makeMasterEffect()) }
        AudioEventLog.shared.record(.effectChanged, source: "system",
                                    detail: "output effect: \(choice.map { "\($0.name) (\($0.key))" } ?? "none")")
        NotificationCenter.default.post(name: Self.masterEffectDidChange, object: nil)
        return true
    }

    /// The instance an editor shows: on the default output if it has one.
    /// 9.3.1: with no output of AOM's running (nothing plays, or a HomePod
    /// does, whose stream runs no output effect) one of its own, whose state
    /// is saved like the others'. Edit… only beeped then.
    func masterEffectForEditing() -> AudioUnitEffectHost? {
        let uid = AudioOutputService.currentDeviceID().map { AudioOutputService.string($0, kAudioDevicePropertyDeviceUID) }
        if let uid, let bus = graphs[uid]?.bus ?? airPlayOutputs[uid]?.bus, let effect = bus.effect { return effect }
        return allBuses.lazy.compactMap(\.effect).first ?? makeMasterEffect()
    }

    /// After editing `edited`: its state is saved and the other outputs get
    /// fresh instances with it (each swapped in with the crossfade).
    func saveMasterEffectState(from edited: AudioUnitEffectHost) {
        // 9.3.1: another effect may have been chosen while the window was
        // open; the settings of the one before are nothing to it.
        guard edited.choice.key == masterEffect?.key, let state = edited.state else { return }
        UserDefaults.standard.set(state, forKey: AudioUnitEffectHost.stateKey)
        for bus in allBuses where bus.effect !== edited { bus.setEffect(makeMasterEffect()) }
    }

    /// The last source removal may keep AVAudioEngine alive in silence and
    /// block AirPods auto-switch / macOS idle sleep indefinitely. The graph
    /// is retired after a grace interval only if no new live source exists.
    nonisolated static let idleGraphReleaseDelay: TimeInterval = 15
    private var graphs: [String: DeviceGraph] = [:]
    private var preparations: [String: Preparation] = [:]
    private var airPlayOutputs: [String: AirPlayOutputRenderer] = [:]

    /// Start asynchronously before creating a muting process tap. A real HAL
    /// render callback must arrive before this returns ready.
    func prepareAirPlay(device: AudioOutputDevice) -> AirPlayOutputRenderer.State {
        if let old = airPlayOutputs[device.uid], old.deviceID != device.id {
            // The old device object is gone: a fade has nothing left to play to.
            guard old.bus.hasNoLiveSources else { return .failed("AirPlay device reconnected. Reconnect audio processing.") }
            old.stop(); airPlayOutputs.removeValue(forKey: device.uid)
            airPlayMissingSince[device.uid] = nil
        }
        if airPlayOutputs[device.uid] == nil {
            guard device.canStart(isAirPlay: true) else { return .failed("AirPlay output changed. Reconnect audio processing.") }
            let output = AirPlayOutputRenderer(deviceID: device.id, uid: device.uid) {
                if #available(macOS 14.2, *) { AppAudioEngine.shared.requestSync() }
            }
            output.bus.setBoostLevel(masterBoostLevel)
            output.bus.setBoostPreset(masterBoostPreset)
            output.bus.setEffect(makeMasterEffect())
            airPlayOutputs[device.uid] = output
        }
        return airPlayOutputs[device.uid]!.state
    }

    func airPlayFailure(_ token: SourceToken) -> String? {
        guard token.isAirPlay else { return nil }
        guard let output = airPlayOutputs[token.uid], token.belongs(to: output.bus) else {
            return "AirPlay disconnected. Native playback restored."
        }
        if case .failed(let message) = output.state { return message }
        return nil
    }

    /// Outputs no app wants any more stop once their last source has faded
    /// out (`isEmpty` waits for the fades; 3.3.2 review).
    func releaseUnusedAirPlayOutputs(keeping uids: Set<String>) {
        for (uid, output) in Array(airPlayOutputs) where !uids.contains(uid) && output.bus.isEmpty {
            output.stop(); airPlayOutputs.removeValue(forKey: uid)
            airPlayMissingSince[uid] = nil
        }
    }

    func resetAirPlayFailures(uid requestedUID: String? = nil) {
        // A failed output renders nothing, so its fades cannot finish.
        for (uid, output) in Array(airPlayOutputs)
            where (requestedUID == nil || requestedUID == uid) && output.bus.hasNoLiveSources {
            if case .failed = output.state {
                output.stop(); airPlayOutputs.removeValue(forKey: uid)
                airPlayMissingSince[uid] = nil
            }
        }
    }

    func addSource(device: AudioOutputDevice, isAirPlay: Bool,
                   render: @escaping AppAudioRenderBus.Render) -> SourceToken? {
        guard device.canStart(isAirPlay: isAirPlay) else { return nil }
        let uid = device.uid
        if isAirPlay {
            guard case .ready = prepareAirPlay(device: device), let output = airPlayOutputs[uid] else { return nil }
            let id = UUID()
            output.bus.add(id: id, render: render)
            return SourceToken(id: id, uid: uid, deviceID: device.id, bus: output.bus, isAirPlay: true)
        }
        // 9.18: `prepareLocal` has started it. What was still starting was
        // waited for here for up to two seconds, and what wasn't was started
        // here, both with the main thread standing still.
        guard let graph = graphs[uid], graph.deviceID == device.id, graph.failure == nil, graph.engine.isRunning else { return nil }
        let id = UUID()
        graph.bus.add(id: id, render: render)
        return SourceToken(id: id, uid: uid, deviceID: device.id, bus: graph.bus)
    }

    // MARK: Starting an output (9.3.1)

    /// Core Audio takes its time over an engine that is made, started or
    /// stopped, and the main thread, with every key, click and gesture AOM
    /// looks at, waited: each time an app played again after its output had
    /// been let go, and each time one was.
    private static let engineQueue = DispatchQueue(label: "com.kyw.allofmacos.audio.output-engine", qos: .userInitiated)

    private struct StartedEngine { let engine: AVAudioEngine; let node: AVAudioSourceNode }

    /// An output being started on `engineQueue`.
    private final class Preparation {
        let device: AudioOutputDevice
        let bus: AppAudioRenderBus
        /// Written on `engineQueue`, read once that has passed.
        var started: StartedEngine?
        var ready: [@MainActor () -> Void] = []
        init(device: AudioOutputDevice, bus: AppAudioRenderBus) { self.device = device; self.bus = bus }
    }

    /// Outputs that didn't start, and when.
    private var failures: [String: (deviceID: AudioDeviceID, at: TimeInterval)] = [:]
    /// One that didn't start is said to have failed for this long, so that
    /// whoever waited for it learns that; then a new try may be made.
    nonisolated static let failureLasts: TimeInterval = 5

    /// The last start of this output failed just now.
    func hasFailed(_ device: AudioOutputDevice, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard preparations[device.uid] == nil, let failure = failures[device.uid], failure.deviceID == device.id else { return false }
        return now - failure.at < Self.failureLasts
    }

    /// 9.18: whether `prepareLocal` comes before `addSource` for this output.
    /// Not for one that runs, nor for one that failed just now: `addSource`
    /// refuses that one at once.
    func needsStart(_ device: AudioOutputDevice, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        if let graph = graphs[device.uid], graph.deviceID == device.id || !graph.bus.hasNoLiveSources { return false }
        return !hasFailed(device, now: now)
    }

    /// Starts a local output off the main thread, so that `addSource` finds
    /// it running. `ready` comes on the main thread, whether it started or
    /// not: `addSource` refuses one that didn't.
    func prepareLocal(device: AudioOutputDevice, ready: (@MainActor () -> Void)? = nil) {
        let uid = device.uid
        if let preparation = preparations[uid] {
            if let ready { preparation.ready.append(ready) }
            return
        }
        if let existing = graphs[uid] {
            // A reconnected device may reuse its UID with a different object
            // ID. The caller first moves its old sources; they are never
            // written over. The old object is gone, so fading ones do not count.
            guard existing.deviceID != device.id, existing.bus.hasNoLiveSources else {
                if let ready { AOMMain.async(ready) }
                return
            }
            graphs.removeValue(forKey: uid)
            Self.engineQueue.async { existing.engine.stop() }
        }
        let preparation = Preparation(device: device, bus: makeBus())
        if let ready { preparation.ready.append(ready) }
        preparations[uid] = preparation
        Self.engineQueue.async { [weak self] in
            if device.canStart(isAirPlay: false) { preparation.started = Self.startEngine(device: device, bus: preparation.bus) }
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.finish(preparation) } }
        }
    }

    /// Takes over what a preparation made, once.
    private func finish(_ preparation: Preparation) {
        let uid = preparation.device.uid
        guard preparations[uid] === preparation else { return }
        preparations[uid] = nil
        failures[uid] = nil
        if let started = preparation.started, graphs[uid] == nil, started.engine.isRunning {
            let graph = adopt(started, bus: preparation.bus, uid: uid, device: preparation.device)
            graphs[uid] = graph
            retireIfIdle(graph, uid: uid)
        } else {
            if let started = preparation.started { Self.engineQueue.async { started.engine.stop() } }
            failures[uid] = (preparation.device.id, ProcessInfo.processInfo.systemUptime)
        }
        for ready in preparation.ready { AOMMain.async(ready) }
    }

    private func makeBus() -> AppAudioRenderBus {
        let bus = AppAudioRenderBus()
        bus.setBoostLevel(masterBoostLevel)
        bus.setBoostPreset(masterBoostPreset)
        bus.setEffect(makeMasterEffect())
        return bus
    }

    /// Any thread.
    private nonisolated static func startEngine(device: AudioOutputDevice, bus: AppAudioRenderBus) -> StartedEngine? {
        let engine = AVAudioEngine()
        let output = engine.outputNode
        guard let unit = output.audioUnit else { return nil }
        var deviceID = device.id
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice,
                                   kAudioUnitScope_Global, 0, &deviceID,
                                   UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr,
              output.outputFormat(forBus: 0).channelCount > 0,
              output.outputFormat(forBus: 0).sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2) else { return nil }
        let node = AVAudioSourceNode(format: format) { _, _, frames, buffers in
            bus.render(frames: Int(frames), output: buffers)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        engine.prepare()
        do { try engine.start() } catch {
            // 7.3.1 (audit AUD-04): the reason was dropped; it goes to the log now.
            let code = (error as NSError).code
            GestureLog.shared.logFromAnyThread("Audio output \(device.name) didn't start: \(error.localizedDescription) (\(code))", level: .error)
            engine.stop()
            return nil
        }
        return StartedEngine(engine: engine, node: node)
    }

    private func adopt(_ started: StartedEngine, bus: AppAudioRenderBus, uid: String, device: AudioOutputDevice) -> DeviceGraph {
        let engine = started.engine
        let graph = DeviceGraph(engine: engine, bus: bus, node: started.node, deviceID: device.id)
        graph.eventSource = AudioEventLog.shared.register(name: "output:\(uid)", rings: [bus.events]) { [weak bus] in
            ["output.limiterEngagements": bus?.limiterEngagements.load() ?? 0]
        }
        AudioEventLog.shared.record(.outputStarted, source: "output:\(uid)", detail: "\(device.name), local output")
        graph.observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self, weak graph] _ in
            // Defer out of AVAudioEngine's notification stack.
            DispatchQueue.main.async { [weak self, weak graph] in
                guard let self, let graph, self.graphs[uid] === graph else { return }
                self.recover(graph, uid: uid)
            }
        }
        return graph
    }

    private func recover(_ graph: DeviceGraph, uid: String) {
        guard !graph.engine.isRunning else { return }
        guard AudioOutputService.devices().contains(where: { $0.uid == uid && $0.id == graph.deviceID }) else {
            graph.failure = "Audio output disconnected"
            return
        }
        graph.failure = nil
        do { try graph.engine.start() }
        catch { graph.failure = "Audio output could not restart: \(error.localizedDescription)" }
    }

    func isAttached(_ token: SourceToken) -> Bool {
        token.belongs(to: token.isAirPlay ? airPlayOutputs[token.uid]?.bus : graphs[token.uid]?.bus)
    }

    func isReady(_ token: SourceToken) -> Bool {
        guard isAttached(token) else { return false }
        if token.isAirPlay {
            guard let output = airPlayOutputs[token.uid], output.deviceID == token.deviceID, case .ready = output.state else { return false }
            return true
        }
        guard let graph = graphs[token.uid], graph.deviceID == token.deviceID else { return false }
        return graph.failure == nil && graph.engine.isRunning
    }

    /// Restarts a stopped engine in place: overload or a transient format
    /// change stops the HAL cycle, and starting again keeps the tap, the
    /// aggregate and every source node attached — no player sees device loss.
    @discardableResult
    func ensureRunning(token: SourceToken) -> Bool {
        // AirPlay failures release muting taps; only explicit recovery can
        // reopen the remote session. Never start a reconnect loop here.
        guard !token.isAirPlay, let graph = graphs[token.uid], graph.deviceID == token.deviceID,
              token.belongs(to: graph.bus) else { return false }
        guard !graph.engine.isRunning else { return graph.failure == nil }
        graph.failure = nil
        do { try graph.engine.start() } catch {
            graph.failure = "Audio output restart failed: \(error.localizedDescription)"
        }
        return graph.failure == nil && graph.engine.isRunning
    }

    func removeSource(_ token: SourceToken) {
        guard isAttached(token) else { return }
        if token.isAirPlay {
            airPlayOutputs[token.uid]?.bus.remove(id: token.id)
            return
        }
        guard let graph = graphs[token.uid] else { return }
        graph.bus.remove(id: token.id)
        // Do not tear down an active output when a process briefly changes
        // gain/route. Retire an empty graph only after the fade and a quiet
        // grace interval. Never stop a graph carrying a live muted process tap.
        retireIfIdle(graph, uid: token.uid)
    }

    /// Stops an output that no app uses `idleGraphReleaseDelay` from now.
    private func retireIfIdle(_ graph: DeviceGraph, uid: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleGraphReleaseDelay) { [weak self, weak graph] in
            guard let self, let graph, self.graphs[uid] === graph,
                  graph.bus.hasNoLiveSources else { return }
            self.graphs.removeValue(forKey: uid)
            Self.engineQueue.async { graph.engine.stop() }
        }
    }

    /// When each AirPlay output's device was first missing from the device
    /// list (crackle audit 3.3.2, follow-up). One list read without the
    /// HomePod (its output streams can read empty for a moment while a route
    /// settles) used to stop the output and, through `airPlayFailure`, every
    /// HomePod tap at once: native audio cut back in mid-waveform and a
    /// reconnect followed seconds later. Now it goes once the device says it
    /// is dead, or after it has been missing for `airPlayMissingGrace`.
    private var airPlayMissingSince: [String: TimeInterval] = [:]
    nonisolated static let airPlayMissingGrace: TimeInterval = 1.5

    /// Pure: whether an AirPlay output whose device is missing from the list
    /// goes now. `deviceAlive` is kAudioDevicePropertyDeviceIsAlive of its
    /// device object (nil: the read failed, the object is gone).
    nonisolated static func releasesMissingAirPlay(missingFor: TimeInterval, deviceAlive: Bool?) -> Bool {
        guard deviceAlive == true else { return true }
        return missingFor >= airPlayMissingGrace
    }

    private static func deviceIsAlive(_ device: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &alive) == noErr else { return nil }
        return alive != 0
    }

    func rebindIfNeeded(devices: [AudioOutputDevice], now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        for (uid, output) in Array(airPlayOutputs) {
            if devices.contains(where: { $0.uid == uid && $0.id == output.deviceID }) {
                airPlayMissingSince[uid] = nil
                continue
            }
            let since = airPlayMissingSince[uid] ?? now
            airPlayMissingSince[uid] = since
            guard Self.releasesMissingAirPlay(missingFor: now - since,
                                              deviceAlive: Self.deviceIsAlive(output.deviceID)) else { continue }
            airPlayMissingSince[uid] = nil
            output.stop()
            airPlayOutputs.removeValue(forKey: uid)
        }
        for (uid, graph) in Array(graphs) {
            let present = devices.contains { $0.uid == uid && $0.id == graph.deviceID }
            if present { graph.missingSince = nil }
            else if !graph.bus.hasNoLiveSources, graph.engine.isRunning,
                    !devices.contains(where: { $0.uid == uid || $0.id == graph.deviceID }) {
                let since = graph.missingSince ?? now
                graph.missingSince = since
                if now - since < Self.airPlayMissingGrace, Self.deviceIsAlive(graph.deviceID) == true { continue }
            }
            if !present { graph.failure = "Audio output disconnected" }
            // A failed or stopped graph renders nothing, so fades do not count.
            if !present || (graph.bus.hasNoLiveSources && (graph.failure != nil || !graph.engine.isRunning)) {
                // Retire a vanished object even while tokens still reference it.
                // A reconnect can preserve the UID while replacing the numeric ID.
                graph.bus.removeAll()
                graphs.removeValue(forKey: uid)
                Self.engineQueue.async { graph.engine.stop() }
            }
        }
    }

    /// Stop only remote hardware clients when switching to native AirPlay.
    /// Local and HDMI graphs continue unaffected.
    func shutdownAirPlayOutputs() {
        for output in airPlayOutputs.values { output.stop() }
        airPlayOutputs.removeAll()
        airPlayMissingSince.removeAll()
    }

    /// 8.10 (analysis report P1-2): waits, up to `timeout` in all, for
    /// stopped AirPlay outputs to finish tearing down on their device queues.
    /// True when all did.
    @discardableResult
    nonisolated static func drain(_ outputs: [AirPlayOutputRenderer], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var finished = true
        for output in outputs where !output.waitUntilStopped(timeout: max(0, deadline.timeIntervalSinceNow)) {
            finished = false
        }
        return finished
    }

    /// Stops every output. Returns the AirPlay outputs it stopped, whose HAL
    /// teardown is still queued, for a quit to wait on (8.10).
    @discardableResult
    func shutdown() -> [AirPlayOutputRenderer] {
        let stopped = Array(airPlayOutputs.values)
        shutdownAirPlayOutputs()
        // One still being started is stopped behind that.
        for preparation in preparations.values { Self.engineQueue.async { preparation.started?.engine.stop() } }
        preparations.removeAll()
        failures.removeAll()
        for graph in graphs.values { graph.engine.stop(); graph.bus.removeAll() }
        graphs.removeAll()
        return stopped
    }
}

// MARK: - N333-02: sequentially consistent words for the effect hand-off

#if canImport(Synchronization)
#endif
