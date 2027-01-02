import AOMCore
import AppKit
import Carbon
import Combine
import CoreAudio
import Vision

// 7.22 (DeepSeek 7.21 report §4.6): two trigger sources that let a Scene or
// any action list start by itself — "a call app took the microphone" and
// "this text is on screen" (Shortery / Keyboard Maestro-style conditions).

// MARK: - Microphone in use

/// Pure: what the readings of a microphone's use amount to. In use is told at
/// once, no longer in use only when it stayed so.
///
/// 9.4.1: AirPods put in during a call end the old microphone's use and begin
/// their own a moment later. That was told as the call's end and a new call,
/// and what runs at either ran twice.
struct MicrophoneUse {
    enum Step: Equatable { case nothing, tell(Bool), wait }
    /// What was told last; at first the reading everything starts from.
    private(set) var told: Bool?

    mutating func read(_ inUse: Bool) -> Step {
        guard let told, told != inUse else { self.told = inUse; return .nothing }
        guard inUse else { return .wait }
        self.told = true
        return .tell(true)
    }

    /// The reading after the wait: true when the end is to be told.
    mutating func waited(_ inUse: Bool) -> Bool {
        guard told == true, !inUse else { return false }
        told = false
        return true
    }
}

/// Watches the default input device's "running somewhere" flag. It reports
/// changes only: the reading when the watcher starts is the baseline. When
/// the default input changes (AirPods connect) the listener moves with it.
final class MicrophoneActivityWatcher {
    /// How long the microphone is unused before that is the end of its use.
    static let rest: TimeInterval = 1
    private let onChange: (Bool) -> Void
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var running: AOMPropertyListener?
    private var chosen: AOMPropertyListener?
    private var use = MicrophoneUse()
    private var ending: DispatchWorkItem?
    private var restarts: NSObjectProtocol?

    init(onChange: @escaping (Bool) -> Void) { self.onChange = onChange }

    private static let runningAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private static let defaultInputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultInputDevice,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    func start() {
        stop() // 7.27: a second start() added a second listener
        chosen = AOMPropertyListener(AudioObjectID(kAudioObjectSystemObject), Self.defaultInputAddress) { [weak self] in self?.attachToDefault() }
        attachToDefault()
        // 9.3.1: the audio service starts again without its listeners.
        if restarts == nil {
            restarts = NotificationCenter.default.addObserver(forName: AudioServiceRestart.didRestart, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.chosen != nil else { return }
                let before = self.use
                self.start()
                // What changed meanwhile is told, not taken for the start.
                self.use = before
                self.report()
            }
            AOMMain.now { AudioServiceRestart.watch() }
        }
    }

    func stop() {
        detach()
        chosen?.remove()
        chosen = nil
        ending?.cancel()
        ending = nil
        use = MicrophoneUse()
    }

    deinit {
        stop()
        if let restarts { NotificationCenter.default.removeObserver(restarts) }
    }

    static func defaultInputDevice() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = defaultInputAddress
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// True while any process (including AOM) has the device's IO running.
    static func isRunning(_ device: AudioObjectID) -> Bool {
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = runningAddress
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    private func attachToDefault() {
        // 9.3.1: with the last microphone gone, nothing uses it any more. That was
        // never said, and "Microphone turns off" waited for the next one.
        guard let next = Self.defaultInputDevice() else { detach(); report(); return }
        if next != device {
            detach()
            device = next
            running = AOMPropertyListener(next, Self.runningAddress) { [weak self] in self?.report() }
        }
        report()
    }

    private func detach() {
        running?.remove()
        running = nil
        device = AudioObjectID(kAudioObjectUnknown)
    }

    private var isInUse: Bool { device != kAudioObjectUnknown && Self.isRunning(device) }

    private func report() {
        let step = use.read(isInUse)
        if step == .wait, ending != nil { return }
        ending?.cancel()
        ending = nil
        switch step {
        case .nothing: break
        case .tell(let inUse): onChange(inUse)
        case .wait:
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.ending = nil
                if self.use.waited(self.isInUse) { self.onChange(false) }
            }
            ending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.rest, execute: work)
        }
    }
}

// MARK: - Text on screen

/// Pure part of the screen-text trigger: normalising what to look for and
/// turning readings into "appeared" edges (absent → present). The first
/// reading is the baseline, so text already on screen when the trigger is
/// saved does not fire it.
struct ScreenTextWatchSet {
    let texts: Set<String>
    private var present: Set<String>?
    /// 7.27: each text in its normalized form (what the haystack is), mapped
    /// back to the text as written. "Error" was looked for in lower-cased
    /// screen text unchanged and never matched.
    private let normalizedTexts: [String: String]

    init(texts: Set<String>) {
        self.texts = texts
        normalizedTexts = Dictionary(texts.map { (Self.normalized($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Case-, width- and diacritic-insensitive, whitespace collapsed.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The watched texts that are in `recognized` now and were not before.
    mutating func appeared(in recognized: String?) -> [String] {
        guard let recognized else { return [] }
        let haystack = Self.normalized(recognized)
        let now = Set(normalizedTexts.filter { !$0.key.isEmpty && haystack.contains($0.key) }.map(\.value))
        defer { present = now }
        guard let present else { return [] }
        return now.subtracting(present).sorted()
    }

    /// The screen did not change: nothing appears or disappears.
    var hasBaseline: Bool { present != nil }

    /// Do not infer appearances from text while this watcher could not look.
    mutating func resetBaseline() { present = nil }
}

/// Looks at the display under the pointer every `interval` seconds and runs
/// fast on-device text recognition — only when the screen changed since the
/// last check (a 32×18 grey thumbnail is compared first), so a static screen
/// costs one small capture per interval. 9.2 (re-review 08-13): that capture
/// is small on its way already; it was the whole screen at full size, some
/// 60 MB on a 5K display every two seconds. It rests while nobody can be at
/// the screen. Without Screen Recording permission it does nothing (and
/// never prompts).
final class ScreenTextWatcher {
    private var watch: ScreenTextWatchSet
    private let interval: TimeInterval
    private let area: ScreenTextArea
    private let onAppear: (String) -> Void
    private var timer: Timer?
    private var screenUse: AnyCancellable?
    private var busy = false
    /// Counts the starts and stops: what a look before one brings is dropped.
    private var epoch = 0
    private var lastThumbnail: [UInt8] = []
    private var lastTarget: CaptureTarget?
    struct CaptureTarget: Equatable {
        enum Identity: Equatable {
            case display(CGDirectDisplayID), window(pid_t, CGWindowID), region
        }
        var identity: Identity
        var bounds: CGRect
    }
    /// Pixels across the picture that tells whether anything changed.
    private static let lookWidth: CGFloat = 480

    init(texts: Set<String>, interval: TimeInterval, area: ScreenTextArea = .display, onAppear: @escaping (String) -> Void) {
        watch = ScreenTextWatchSet(texts: texts)
        self.area = area
        self.interval = min(60, max(2, interval))
        self.onAppear = onAppear
    }

    func start() {
        stop()
        MainActor.assumeIsolated {
            screenUse = AOMScreenUse.shared.$isInUse.removeDuplicates().sink { [weak self] in self?.screen(isInUse: $0) }
        }
    }

    private func screen(isInUse: Bool) {
        epoch &+= 1
        timer?.invalidate()
        timer = nil
        clearReadings()
        guard isInUse else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        timer.tolerance = interval * 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        epoch &+= 1
        screenUse = nil
        timer?.invalidate()
        timer = nil
        clearReadings()
    }

    private func clearReadings() {
        watch.resetBaseline()
        lastThumbnail = []
        lastTarget = nil
    }

    deinit { stop() }

    /// 7.27: never while the screen is locked, a password field has focus,
    /// or AOM's automation is off or paused.
    private static var mayLook: Bool {
        ScreenCaptureService.hasPermission && !PresetManager.isRunningTests
            && AutomationGate.isOn && !TriggerSuppression.shared.isPaused
            && !ScreenLock.isLockedForPolling && !IsSecureEventInputEnabled()
    }

    private func tick() {
        guard Self.mayLook else {
            epoch &+= 1
            clearReadings()
            return
        }
        guard !busy, let target = Self.target(for: area) else { return }
        busy = true
        let epoch = self.epoch
        Task { @MainActor [weak self] in
            defer { self?.busy = false }
            guard let self, self.mayContinue(epoch, target) else { return }
            let service = ScreenCaptureService.shared
            guard let look = try? await service.captureArea(target.bounds, showsCursor: false, pixelSnap: true, widest: Self.lookWidth) else { return }
            let thumbnail = Self.thumbnail(look.image)
            guard self.mayContinue(epoch, target) else { return }
            if self.watch.hasBaseline, target == self.lastTarget, thumbnail == self.lastThumbnail { return }
            guard let capture = try? await service.captureArea(target.bounds, showsCursor: false, pixelSnap: true) else { return }
            guard self.mayContinue(epoch, target) else { return }
            guard let text = await ClipboardScreenContextOCR.recognizeIfAvailable(capture.image),
                  self.mayContinue(epoch, target) else { return }
            // Only cache the first thumbnail when a second, equal-sized cheap
            // frame confirms it after OCR. Comparing a full-sized image's
            // thumbnail exactly would invalidate the cache on static screens
            // due to different scaling. The extra small capture is needed only
            // when OCR ran; ordinary unchanged ticks still take one small frame.
            let check = try? await service.captureArea(target.bounds, showsCursor: false, pixelSnap: true, widest: Self.lookWidth)
            guard self.mayContinue(epoch, target) else { return }
            self.lastThumbnail = check.map { Self.thumbnail($0.image) } == thumbnail ? thumbnail : []
            self.lastTarget = target
            for appeared in self.watch.appeared(in: text) {
                guard self.mayContinue(epoch, target) else { return }
                self.onAppear(appeared)
            }
        }
    }

    /// Validate the original target and permission after each suspension.
    /// Two windows may occupy exactly the same rectangle.
    private func mayContinue(_ revision: Int, _ target: CaptureTarget) -> Bool {
        guard revision == epoch else { return false }
        guard Self.mayLook else {
            epoch &+= 1
            clearReadings()
            return false
        }
        return Self.target(for: area) == target
    }

    static func bounds(for area: ScreenTextArea) -> CGRect? { target(for: area)?.bounds }

    static func target(for area: ScreenTextArea) -> CaptureTarget? {
        switch area {
        case .display:
            let point = NSEvent.mouseLocation
            let screen = NSScreen.containing(point)
            guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = number.uint32Value
            return CaptureTarget(identity: .display(id), bounds: CGDisplayBounds(id))
        case .frontWindow:
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
            else { return nil }
            for info in list where (info[kCGWindowOwnerPID as String] as? pid_t) == pid && (info[kCGWindowLayer as String] as? Int) == 0 {
                guard let dict = info[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: dict), rect.width >= 40, rect.height >= 40,
                      let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
                return CaptureTarget(identity: .window(pid, number), bounds: rect)
            }
            return nil
        case .region:
            return area.rect.map { CaptureTarget(identity: .region, bounds: $0) }
        }
    }

    /// 32×18 8-bit grey pixels; equal arrays mean nothing visible changed
    /// enough to re-read the screen.
    nonisolated static func thumbnail(_ image: CGImage) -> [UInt8] {
        let width = 32, height = 18
        var pixels = [UInt8](repeating: 0, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }
}
