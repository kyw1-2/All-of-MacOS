import AOMCore
import AppKit
import AudioToolbox
import CoreAudio
import Darwin

/// 9.5: what one app or the whole Mac plays, into a file. The sound is heard
/// as before, whatever the volume, and no microphone is on.
@MainActor
final class SoundRecorder: ObservableObject {
    static let shared = SoundRecorder()
    static let didChange = Notification.Name("AOMSoundRecorderDidChange")

    enum Source: Equatable {
        case mac
        case app(bundleID: String, name: String)

        var name: String {
            switch self {
            case .mac: "the Mac"
            case .app(_, let name): name
            }
        }
    }

    @Published private(set) var source: Source?
    private var file: AnyObject?
    private var list: AOMAudioWatch?

    /// How much sound is in the file; it begins with the first sound.
    var seconds: Int {
        guard #available(macOS 14.2, *), let file = file as? SoundFile else { return 0 }
        return Int(exactly: file.seconds.rounded(.down)) ?? 0
    }

    func isRecording(_ bundleID: String) -> Bool {
        if case .app(bundleID, _) = source { return true }
        return false
    }

    func toggle(_ source: Source) {
        if self.source == nil { start(source) } else { stop() }
    }

    func toggleFrontApp() {
        guard source == nil else { return stop() }
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
        start(.app(bundleID: id, name: app.localizedName ?? id))
    }

    func start(_ source: Source) {
        guard self.source == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard #available(macOS 14.2, *) else {
            AOMExtraNotice.warn("Sound Can’t Be Recorded", "This needs macOS 14.2 or later.", key: "soundRecorder")
            return
        }
        let folder = CaptureSettings.saveDirectory
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            AOMExtraNotice.warn("Sound Can’t Be Recorded", error.localizedDescription, key: "soundRecorder")
            return
        }
        let file = SoundFile(source, at: AOMPathPolicy.uniqueURL(folder.appendingPathComponent(Self.fileName(source, at: Date())))) { [weak self] failed in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.file === failed else { return }
                    self.stop()
                }
            }
        }
        self.file = file
        self.source = source
        // An app may bring its sound's process later, or another one.
        list = AOMAudioWatch(kAudioHardwarePropertyProcessObjectList) { [weak file] in file?.follow() }
        file.follow()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        if !AOMIslandController.isEnabled { AOMExtraNotice.say("Recording Sound", "Of \(source.name)", symbol: "waveform", key: "soundRecorder") }
    }

    func stop() {
        guard let source, #available(macOS 14.2, *), let file = file as? SoundFile else { return }
        (self.source, self.file, list) = (nil, nil, nil)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
        file.end { end in
            DispatchQueue.main.async { MainActor.assumeIsolated { Self.tell(end, source) } }
        }
    }

    /// Before AOM quits: the file is closed, or it couldn't be opened.
    func stopForQuit() {
        guard #available(macOS 14.2, *), let file = file as? SoundFile else { return }
        (source, self.file, list) = (nil, nil, nil)
        let closed = DispatchSemaphore(value: 0)
        file.end { _ in closed.signal() }
        _ = closed.wait(timeout: .now() + 2)
    }

    private static func tell(_ end: SoundFileEnd, _ source: Source) {
        switch end {
        case .nothing:
            AOMExtraNotice.say("No Sound Recorded", "Nothing was played", symbol: "waveform.slash", key: "soundRecorder", for: 4)
        case .failed(let why):
            AOMExtraNotice.warn("Sound Can’t Be Recorded", why, key: "soundRecorder")
        case .silent(let url):
            AOMExtraNotice.warn("Only Silence Was Recorded", "\(url.lastPathComponent) has no sound in it. Check that AOM is on in System Settings › Privacy & Security › Screen & System Audio Recording.", key: "soundRecorder")
        case .cut(let url, let why):
            AOMExtraNotice.warn("The Recording Ended Early", "\(url.lastPathComponent): \(why)", key: "soundRecorder")
        case .made(let url):
            DownloadNotice.shared.tell([url], "Sound of \(source.name)")
        }
    }

    nonisolated static func fileName(_ source: Source, at date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = source.name.map { "/:".contains($0) ? "-" : String($0) }.joined()
        return "Sound of \(name) \(format.string(from: date)).m4a"
    }
}

enum SoundRecordingInput {
    static func removeEmptyTake(at url: URL, createdIdentity: String?) {
        guard let createdIdentity, let current = CaptureHistoryEntry.facts(url.path),
              current.isRegularFile, current.identity == createdIdentity else { return }
        _ = unlink(url.path)
    }

    // One preallocated atomic word describes the current Float32 layout.
    // No ASBD, object or pointer replacement on the recording thread.
    static let mono: UInt64 = 1
    static let stereo: UInt64 = 2
    static let planar: UInt64 = 3

    static func layout(_ format: AudioStreamBasicDescription) -> UInt64 {
        if format.mChannelsPerFrame == 1 { return format.mBytesPerFrame == 4 ? mono : 0 }
        guard format.mChannelsPerFrame == 2 else { return 0 }
        if format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 {
            return format.mBytesPerFrame == 4 ? planar : 0
        }
        return format.mBytesPerFrame == 8 ? stereo : 0
    }

    @inline(__always)
    static func frames(_ input: UnsafePointer<AudioBufferList>, layout: UInt64) -> UInt32 {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard buffers.count == (layout == planar ? 2 : 1) else { return 0 }
        let first = buffers[0]
        guard first.mData != nil, first.mNumberChannels == (layout == stereo ? 2 : 1) else { return 0 }
        if layout == stereo { return first.mDataByteSize / 8 }
        if layout == mono { return first.mDataByteSize / 4 }
        guard layout == planar else { return 0 }
        let second = buffers[1]
        guard second.mData != nil, second.mNumberChannels == 1 else { return 0 }
        return min(first.mDataByteSize, second.mDataByteSize) / 4
    }

    static func needsReformat(rate: Double, layout: UInt64, next: AudioStreamBasicDescription) -> Bool {
        next.mSampleRate != rate || Self.layout(next) != layout
    }

    static func rescaledFrames(_ count: UInt64, from old: Double, to new: Double) -> UInt64? {
        guard old >= 1, old.isFinite, new >= 1, new.isFinite,
              let scaled = UInt64(exactly: (Double(count) / old * new).rounded()) else { return nil }
        // end() removes a take with zero frames. A rate change cannot empty it.
        return count == 0 ? 0 : max(1, scaled)
    }

    static func follow(_ now: [AudioObjectID], members: inout [AudioObjectID], write: ([AudioObjectID]) -> Bool) {
        guard !now.isEmpty, now != members else { return }
        // A refused rewrite must be eligible at the next process notice.
        if write(now) { members = now }
    }
}

enum SoundFileEnd: Equatable {
    static let restartProblem = "Core Audio restarted."
    case nothing, failed(String), silent(URL), made(URL)
    /// 9.6.2: a full disk, say: what came before it is in the file.
    case cut(URL, String)

    static func recorded(_ url: URL, problem: String?, silent: Bool) -> Self {
        if let problem { return .cut(url, problem) }
        return silent ? .silent(url) : .made(url)
    }
}

/// The tap on what is played and the file it goes to. All of it on
/// `LocalAudioCapture.queue`, but for what CoreAudio's own thread writes.
@available(macOS 14.2, *)
private final class SoundFile: @unchecked Sendable {
    private let source: SoundRecorder.Source
    private let url: URL
    private let gaveUp: @Sendable (SoundFile) -> Void
    private let frames = AudioAtomicCounter()
    private let loudest = AudioAtomicCounter()
    /// Not 0 once a piece couldn’t be written.
    private let broken = AudioAtomicCounter()
    private let rateBits = AudioAtomicCounter()
    private let layout = AudioAtomicCounter()

    private var members: [AudioObjectID] = []
    private var description: CATapDescription?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var file: ExtAudioFileRef?
    private var createdIdentity: String?
    private var formatWatch: AOMPropertyListener?
    private var restartWatch: AOMPropertyListener?
    private var isOver = false
    private var problem: String?

    init(_ source: SoundRecorder.Source, at url: URL, gaveUp: @escaping @Sendable (SoundFile) -> Void) {
        (self.source, self.url, self.gaveUp) = (source, url, gaveUp)
    }

    var seconds: Double {
        let rate = Double(bitPattern: rateBits.load())
        return rate == 0 ? 0 : Double(frames.load()) / rate
    }

    /// Looks again at who plays for the app.
    func follow() {
        LocalAudioCapture.queue.async { [self] in
            guard !isOver, problem == nil else { return }
            // The shared delayed restart signal can arrive in the next take.
            // Tie this listener to the file and serialize it with end().
            if restartWatch == nil {
                restartWatch = AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject),
                    AOMCoreAudio.address(kAudioHardwarePropertyServiceRestarted), on: LocalAudioCapture.queue) { [weak self] in
                    self?.serviceRestarted()
                }
            }
            let owners = AppAudioEngine.processObjectsByOwner()
            switch source {
            case .mac:
                // All but AOM: what it plays for apps with an effect is their own sound again.
                guard tap == kAudioObjectUnknown else { return }
                begin(CATapDescription(stereoGlobalTapButExcludeProcesses: AppAudioEngine.ownProcessObjects()))
            case .app(let bundleID, _):
                let now = owners.filter { NSRunningApplication(processIdentifier: $0.key)?.bundleIdentifier == bundleID }.flatMap(\.value).sorted()
                // While a helper is replaced there may be none for a moment.
                if let description, tap != kAudioObjectUnknown {
                    let id = tap
                    SoundRecordingInput.follow(now, members: &members) { proposed in
                        let previous = description.processes
                        description.processes = proposed
                        var value = Unmanaged.passUnretained(description).toOpaque()
                        var address = AudioOutputService.address(kAudioTapPropertyDescription)
                        let result = AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value)
                        if result != noErr { description.processes = previous }
                        return result == noErr
                    }
                } else if !now.isEmpty, now != members {
                    members = now
                    begin(CATapDescription(stereoMixdownOfProcesses: now))
                }
            }
        }
    }

    private func begin(_ description: CATapDescription) {
        description.name = "AOM Sound Recording"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        self.description = description
        let made = AudioHardwareCreateProcessTap(description, &tap)
        guard made == noErr, tap != kAudioObjectUnknown else {
            return fail("macOS didn’t let AOM hear it (\(made)). Check System Settings › Privacy & Security › Screen & System Audio Recording.")
        }
        let parts: [String: Any] = [
            kAudioAggregateDeviceNameKey: "AOM Sound Recording",
            kAudioAggregateDeviceUIDKey: "\(AOMApp.tapAggregatePrefix)recording.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        guard AudioHardwareCreateAggregateDevice(parts as CFDictionary, &device) == noErr, device != kAudioObjectUnknown,
              var format = AppAudioEngine.property(tap, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              AppAudioEngine.supports(format), format.mSampleRate >= 1, SoundRecordingInput.layout(format) != 0 else { return fail("The sound comes in a form that can’t be recorded.") }
        guard let file = create(url, for: &format) else { return fail("The file couldn’t be made in \(url.deletingLastPathComponent().lastPathComponent).") }
        self.file = file
        rateBits.store(format.mSampleRate.bitPattern)
        layout.store(SoundRecordingInput.layout(format))
        let (frames, loudest, broken, layout) = (frames, loudest, broken, layout)
        guard AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil, { _, input, _, _, _ in
            let count = SoundRecordingInput.frames(input, layout: layout.load())
            guard count > 0 else { return }
            // Made for this thread: it is written elsewhere.
            guard broken.load() == 0 else { return }
            guard ExtAudioFileWriteAsync(file, count, input) == noErr else { return broken.store(1) }
            let (total, overflow) = frames.load().addingReportingOverflow(UInt64(count))
            guard !overflow else { broken.store(1); return }
            frames.store(total)
            guard loudest.load() == 0 else { return }
            // Each channel may have a buffer of its own.
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for index in 0..<(Int(count) * Int(buffer.mNumberChannels)) where data[index] != 0 { loudest.store(1); return }
            }
        }) == noErr, let proc, AudioDeviceStart(device, proc) == noErr else { return fail("The recording couldn’t start.") }
        formatWatch = AOMPropertyListener(tap, AOMCoreAudio.address(kAudioTapPropertyFormat, scope: kAudioObjectPropertyScopeGlobal), on: LocalAudioCapture.queue) { [weak self] in
            self?.reformat()
        }
    }

    /// Another output may bring another rate: the file goes on in its own.
    private func reformat() {
        let oldRate = Double(bitPattern: rateBits.load())
        guard !isOver, let file, let proc, var format = AppAudioEngine.property(tap, selector: kAudioTapPropertyFormat, as: AudioStreamBasicDescription.self),
              AppAudioEngine.supports(format),
              SoundRecordingInput.needsReformat(rate: oldRate, layout: layout.load(), next: format) else { return }
        let next = SoundRecordingInput.layout(format)
        guard next != 0, AudioDeviceStop(device, proc) == noErr else {
            return fail("The recording format changed.")
        }
        if format.mSampleRate != oldRate {
            guard let scaled = SoundRecordingInput.rescaledFrames(frames.load(), from: oldRate, to: format.mSampleRate) else {
                return fail("The recording format changed.")
            }
            frames.store(scaled)
            rateBits.store(format.mSampleRate.bitPattern)
        }
        layout.store(next)
        guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr,
              AudioDeviceStart(device, proc) == noErr else { return fail("The sound’s form changed, and the recording ended there.") }
    }

    private func create(_ url: URL, for format: inout AudioStreamBasicDescription) -> ExtAudioFileRef? {
        var kept = AudioStreamBasicDescription()
        kept.mFormatID = kAudioFormatMPEG4AAC
        kept.mSampleRate = min(format.mSampleRate, 48_000)
        kept.mChannelsPerFrame = format.mChannelsPerFrame
        var file: ExtAudioFileRef?
        guard ExtAudioFileCreateWithURL(url as CFURL, kAudioFileM4AType, &kept, nil, 0, &file) == noErr, let file else { return nil }
        createdIdentity = CaptureHistoryEntry.facts(url.path)?.identity
        guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr else {
            ExtAudioFileDispose(file)
            return nil
        }
        // The first call makes its buffers, before the sound's own thread needs them.
        ExtAudioFileWriteAsync(file, 0, nil)
        return file
    }

    private func serviceRestarted() {
        guard !isOver, problem == nil else { return }
        // HAL has discarded the IOProc and may already have reassigned its
        // object numbers. Only the file still belongs to this recording.
        formatWatch?.forget()
        proc = nil
        tap = AudioObjectID(kAudioObjectUnknown)
        device = AudioObjectID(kAudioObjectUnknown)
        fail(SoundFileEnd.restartProblem)
    }

    private func fail(_ why: String) {
        problem = why
        takeApart()
        gaveUp(self)
    }

    private func takeApart() {
        restartWatch = nil
        formatWatch = nil
        if tap != kAudioObjectUnknown || device != kAudioObjectUnknown { LocalAudioCapture.takeApart(tapID: tap, aggregateID: device, procID: proc) }
        proc = nil
        tap = AudioObjectID(kAudioObjectUnknown)
        device = AudioObjectID(kAudioObjectUnknown)
        // Writes what is left, and the file's index.
        if let file, ExtAudioFileDispose(file) != noErr { broken.store(1) }
        file = nil
    }

    func end(_ told: @escaping @Sendable (SoundFileEnd) -> Void) {
        LocalAudioCapture.queue.async { [self] in
            isOver = true
            takeApart()
            if frames.load() == 0 {
                // An empty file AOM made just now.
                SoundRecordingInput.removeEmptyTake(at: url, createdIdentity: createdIdentity)
                return told(problem.map(SoundFileEnd.failed) ?? .nothing)
            }
            if broken.load() != 0 { return told(.cut(url, "The file couldn’t be written to the end. Check the space on the disk.")) }
            told(.recorded(url, problem: problem, silent: loudest.load() == 0))
        }
    }
}
