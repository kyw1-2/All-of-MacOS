import AOMCore
import AppKit
import CoreAudio
import Foundation

/// The system default output device is machine-wide state: a change outlives
/// the process that made it. Routing every app's audio to an AirPlay room (or
/// to one of our own aggregate devices) and then quitting leaves macOS playing
/// through a route that never starts, so other apps' video freezes about a
/// second in and stays frozen with AOM gone. Record what we changed and put the
/// previous device back when the change is no longer wanted.
enum AudioOutputRestore {
    private static let previousKey = "aom.audio.previousOutputUID"
    private static let appliedKey = "aom.audio.appliedOutputUID"
    private static let stampKey = "aom.audio.outputChangedAt"
    private static let enabledKey = "aom.audio.restoreOutputOnExit"

    /// Preserving a user-selected HomePod (or any output) across app exit is
    /// the safe default. Restore only if the user explicitly opted into it.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? false
    }

    static var hasPendingChange: Bool {
        isEnabled && !(UserDefaults.standard.string(forKey: appliedKey) ?? "").isEmpty
    }

    /// Called after a successful output switch. `previousUID` is the device that
    /// was default before we touched it.
    static func record(previousUID: String?, appliedUID: String, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: enabledKey) else { clear(defaults: defaults); return }
        guard !appliedUID.isEmpty, appliedUID != previousUID else { return }
        // Consecutive AOM switches retain the original local device. A manual
        // switch in between starts a new chain. Going back ends the chain.
        let continues = previousUID != nil && defaults.string(forKey: appliedKey) == previousUID
        let original = continues ? defaults.string(forKey: previousKey) : previousUID
        guard let original, !original.isEmpty, !original.hasPrefix(AOMApp.tapAggregatePrefix),
              original != appliedUID else { clear(defaults: defaults); return }
        defaults.set(original, forKey: previousKey)
        defaults.set(appliedUID, forKey: appliedKey)
        defaults.set(Date(), forKey: stampKey)
    }

    static func clear(defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: appliedKey) != nil || defaults.object(forKey: previousKey) != nil else { return }
        defaults.removeObject(forKey: previousKey)
        defaults.removeObject(forKey: appliedKey)
        defaults.removeObject(forKey: stampKey)
    }

    /// Restores the pre-change device when — and only when — the current default
    /// is still the one we applied. A device the user picked themselves is never
    /// overridden.
    @discardableResult
    static func restoreIfNeeded(reason: String) -> Bool {
        guard isEnabled else { clear(); return false }
        guard let applied = UserDefaults.standard.string(forKey: appliedKey), !applied.isEmpty else { return false }
        guard let current = AudioOutputTarget.current else { return false }
        guard current.uid == applied else { clear(); return false }
        let previous = UserDefaults.standard.string(forKey: previousKey) ?? ""
        guard previous != applied, let target = availableOutput(previous) else {
            // Nothing to go back to: leave the device alone but stop tracking it.
            clear()
            return false
        }
        guard apply(target, replacing: current) else { return false }
        guard target.isCurrent else {
            // HAL accepted the request, not necessarily the change. Never
            // report success or discard recovery history before readback.
            GestureLog.shared.logFromAnyThread("Requested output restoration after \(reason); not yet confirmed",
                                                level: .action)
            return false
        }
        clear()
        GestureLog.shared.logFromAnyThread(
            "Restored system audio output after \(reason): \(name(of: target.id))",
            level: .action)
        return true
    }

    // MARK: - CoreAudio helpers

    private static func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        AOMCoreAudio.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)
    }

    static func name(of id: AudioDeviceID) -> String {
        AudioOutputService.string(id, kAudioObjectPropertyName)
    }

    static func defaultOutputUID() -> String? { AudioOutputTarget.current?.uid }

    private static func availableOutput(_ uid: String) -> AudioOutputTarget? {
        guard !uid.isEmpty, let id = deviceIDs().first(where: { AudioOutputService.deviceUID($0) == uid }),
              hasOutput(id) else { return nil }
        return AudioOutputTarget(id: id, uid: uid)
    }

    private static func apply(_ target: AudioOutputTarget, replacing current: AudioOutputTarget) -> Bool {
        target.apply(from: .selected(current), current: { AudioOutputOrigin.current }, lookup: AudioOutputService.deviceUID,
                     write: setDefaultOutput)
    }

    @discardableResult
    static func setDefaultOutput(_ id: AudioDeviceID) -> Bool {
        var address = propertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        var device = id
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                                UInt32(MemoryLayout<AudioDeviceID>.size), &device)
        return status == noErr
    }
}

// MARK: - Launch-time repair of a stuck AirPlay default

extension AudioOutputRestore {
    private static let lastLocalKey = "aom.audio.lastLocalOutputUID"
    private static let protectKey = "aom.audio.protectMediaPlayback"

    /// Optional legacy fallback. Never assume an AirPlay default is broken:
    /// users intentionally select HomePod as the system audio output.
    /// Automatic force-switching to built-in speakers is disabled by default.
    static var protectsMediaPlayback: Bool {
        UserDefaults.standard.object(forKey: protectKey) as? Bool ?? false
    }

    /// The local-output fallback must not undo a HomePod processing session.
    /// Keep the legacy preference stored, but suspend it while this mode is on.
    private static var shouldForceLocalOutput: Bool {
        if #available(macOS 14.2, *), AppAudioEngine.airPlayProcessingEnabled { return false }
        return protectsMediaPlayback && !AudioOutputService.shared.isSelectingOutput
    }

    static func transportType(of id: AudioDeviceID) -> UInt32 {
        var address = propertyAddress(kAudioDevicePropertyTransportType)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = propertyAddress(kAudioDevicePropertyStreams)
        address.mScope = kAudioDevicePropertyScopeOutput
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Remembers the device to come back to when a later AirPlay route has to be
    /// undone.
    static func rememberLocalDefault() {
        guard let target = AudioOutputTarget.current, isLocal(target), target.isCurrent else { return }
        UserDefaults.standard.set(target.uid, forKey: lastLocalKey)
    }

    private static func isLocal(_ target: AudioOutputTarget) -> Bool {
        let kind = transportType(of: target.id)
        return kind != 0 && kind != kAudioDeviceTransportTypeAirPlay
    }

    private static func localFallback() -> AudioOutputTarget? {
        let saved = UserDefaults.standard.string(forKey: lastLocalKey) ?? ""
        if let target = availableOutput(saved), isLocal(target) { return target }
        if let target = availableOutput("BuiltInSpeakerDevice"), isLocal(target) { return target }
        for id in deviceIDs() where transportType(of: id) == kAudioDeviceTransportTypeBuiltIn && hasOutput(id) {
            if let uid = AudioOutputService.deviceUID(id) { return AudioOutputTarget(id: id, uid: uid) }
        }
        return nil
    }

    /// Protection and exit restoration are independent opt-ins. An intentional
    /// AOM switch must survive even when there is no exit-restore record.
    private static func unexpectedAirPlay() -> AudioOutputTarget? {
        guard shouldForceLocalOutput, !hasPendingChange, let current = AudioOutputTarget.current,
              current.uid != AudioOutputService.shared.selectedOutputUID,
              transportType(of: current.id) == kAudioDeviceTransportTypeAirPlay else { return nil }
        return current
    }

    /// macOS keeps moving the default output onto an AirPlay route while a media
    /// app is playing, and it stays there after AOM quits — which is what freezes
    /// video about a second in. When the user opts in, hold the output on the last
    /// local device for as long as AOM runs.
    private nonisolated(unsafe) static var mediaGuardInstalled = false

    static func startMediaPlaybackGuard() {
        guard !mediaGuardInstalled, shouldForceLocalOutput else { return }
        mediaGuardInstalled = true
        listenForMediaGuard()
        // 9.4: macOS forgets who listens when its audio service starts again.
        DispatchQueue.main.async { MainActor.assumeIsolated { AudioServiceRestart.onRestart { listenForMediaGuard() } } }
    }

    private static func listenForMediaGuard() {
        var address = propertyAddress(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            // Give the change a moment to settle, then only act on a route that is
            // still AirPlay and was not a change the user made inside AOM.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                guard let current = unexpectedAirPlay(), let target = localFallback(),
                      apply(target, replacing: current) else { return }
                GestureLog.shared.logFromAnyThread(
                    "Requested media audio on \(name(of: target.id)) — macOS had moved it to AirPlay",
                    level: .action)
            }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address,
                                            DispatchQueue.main, block)
    }

    /// Starting the app-audio engine can make macOS re-open the last AirPlay route
    /// and take it as the system default a few seconds after launch. The captured
    /// apps then play into an AirPlay buffer, which stalls video about a second in
    /// and keeps stalling after AOM quits. Watch the first seconds of a launch and
    /// put the device we started on back.
    static func guardStartupOutputFlip() {
        // Only run when explicitly enabled. By default, users intentionally choose
        // HomePod / AirPlay and AOM must never revert or fight their choice.
        guard shouldForceLocalOutput, !hasPendingChange else { return }
        guard let baseline = AudioOutputTarget.current, isLocal(baseline) else { return }
        let name = self.name(of: baseline.id)
        for delay in [2.0, 5.0, 9.0, 14.0, 20.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let current = unexpectedAirPlay() else { return }
                // Re-resolve a UID: a disconnected device's numeric ID can be
                // reused by an unrelated output before this delayed task fires.
                guard let target = availableOutput(baseline.uid), isLocal(target),
                      apply(target, replacing: current) else { return }
                GestureLog.shared.logFromAnyThread(
                    "AirPlay became the default; requested a return to \(name)",
                    level: .action)
            }
        }
    }

    /// An AirPlay default that outlives the process is what keeps video frozen
    /// about a second in, even with AOM quit. Put a local device back once, at
    /// launch, before anything tries to play.
    @discardableResult
    static func repairAirPlayDefaultAtLaunch() -> Bool {
        guard shouldForceLocalOutput, !hasPendingChange else { return false }
        guard let current = unexpectedAirPlay() else {
            rememberLocalDefault()
            return false
        }
        guard let target = localFallback(), apply(target, replacing: current) else { return false }
        GestureLog.shared.logFromAnyThread(
            "Requested a return of system audio to \(name(of: target.id)) — an AirPlay default stalls video playback",
            level: .action)
        return true
    }
}
