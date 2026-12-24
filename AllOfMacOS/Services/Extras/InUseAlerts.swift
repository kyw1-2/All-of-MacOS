import AOMCore
import AppKit
import CoreAudio

/// 9.4 (E2): says when the camera or a microphone turns on and off. CoreAudio
/// names the app that records; a camera names nobody, so its app is a guess and
/// is said as one. (OverSight reads macOS's private log for that.)
@MainActor
final class InUseAlerts: AOMExtraService {
    static let cameraKey = "AOMInUseAlerts.camera"
    static let microphoneKey = "AOMInUseAlerts.microphone"
    static let quiet = AOMAppList(key: "AOMInUseAlerts.quiet")

    // MARK: What is told, without a camera

    /// Pure: what is on, as the person was told. Off for less than ten seconds
    /// it was never off, so a call that is put through anew is told once.
    struct News: Equatable {
        static let settle: TimeInterval = 10
        struct Change: Equatable {
            var began: Set<String> = []
            var ended: Set<String> = []
            var isNothing: Bool { began.isEmpty && ended.isEmpty }
        }
        private(set) var told: Set<String>
        private var left: [String: TimeInterval] = [:]

        /// What is on already was turned on before anybody asked.
        init(_ now: Set<String> = []) { told = now }

        mutating func sees(_ now: Set<String>, at time: TimeInterval) -> Change {
            var change = Change(began: now.subtracting(told))
            told.formUnion(now)
            for id in now { left[id] = nil }
            for id in told.subtracting(now) where left[id] == nil { left[id] = time }
            change.ended = Set(left.filter { time - $0.value >= Self.settle - 0.01 }.keys)
            told.subtract(change.ended)
            for id in change.ended { left[id] = nil }
            return change
        }

        /// When to look again for what has ended.
        var due: TimeInterval? { left.values.min().map { $0 + Self.settle } }
    }

    static let camera = "camera"

    /// Pure: one line for what came together.
    static func words(_ change: News.Change, guess: String?) -> (title: String, detail: String, symbol: String)? {
        func names(_ ids: Set<String>) -> [String] { ids.subtracting([camera]).sorted() }
        func list(_ names: [String]) -> String { names.count > 1 ? "\(names[0]) and \(names.count - 1) more" : names.first ?? "" }
        if !change.began.isEmpty {
            let recording = names(change.began)
            guard change.began.contains(camera) else { return ("Microphone on", list(recording), "mic.fill") }
            let probably = guess.map { "Probably \($0)" } ?? ""
            return (recording.isEmpty ? "Camera on" : "Camera and mic on", probably, "video.fill")
        }
        guard !change.ended.isEmpty else { return nil }
        let recording = names(change.ended)
        guard change.ended.contains(camera) else { return ("Microphone off", list(recording), "mic.slash") }
        return (recording.isEmpty ? "Camera off" : "Camera and mic off", "", "video.slash")
    }

    /// Pure: whose the camera probably is: the one app that records with it, the
    /// one in front among several, else the one in front.
    static func guess(recording: [String], front: String?) -> String? {
        if recording.count == 1 { return recording[0] }
        if let front, recording.isEmpty || recording.contains(front) { return front }
        return recording.first
    }

    // MARK: Running

    private var cameras: AOMCameraWatch?
    private var sound: AOMSoundWatch?
    /// Before macOS 14.2: that a microphone is on, and not whose it is.
    private var plain: MicrophoneActivityWatcher?
    private var plainIsOn = false
    private var news: News?
    private var pending: DispatchWorkItem?
    private var later: DispatchWorkItem?

    private static func wants(_ key: String, usual: Bool) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? usual }
    private var wantsCamera: Bool { Self.wants(Self.cameraKey, usual: true) }
    private var wantsMicrophone: Bool { Self.wants(Self.microphoneKey, usual: false) }

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        settingsChanged()
    }

    func stop() {
        pending?.cancel()
        later?.cancel()
        cameras = nil
        sound = nil
        plain?.stop()
        plain = nil
        plainIsOn = false
        news = nil
    }

    /// What is on now is where it begins, whatever was switched.
    func settingsChanged() {
        stop()
        if wantsCamera { cameras = AOMCameraWatch { [weak self] _ in self?.changed() } }
        if wantsMicrophone {
            sound = AOMSoundWatch([kAudioProcessPropertyIsRunningInput]) { [weak self] in self?.changed() }
            if sound == nil {
                let watcher = MicrophoneActivityWatcher { [weak self] isOn in
                    MainActor.assumeIsolated {
                        self?.plainIsOn = isOn
                        self?.changed()
                    }
                }
                plain = watcher
                watcher.start()
            }
        }
        look()
    }

    /// The camera and the microphone of a call come within a second.
    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.look() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// An app of macOS's own that listens the whole day isn't news, and AOM's
    /// own use isn't either: whoever started it saw it start.
    nonisolated private static func name(_ pid: pid_t) -> (id: String?, name: String)? {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        if let app = NSRunningApplication(processIdentifier: pid), let name = app.localizedName {
            return (app.bundleIdentifier, name)
        }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        let file = String(cString: path)
        guard !["/System/", "/usr/libexec/", "/usr/sbin/"].contains(where: file.hasPrefix) else { return nil }
        return (nil, (file as NSString).lastPathComponent)
    }

    private func look() {
        let wantsNames = wantsMicrophone || cameras?.isOn == true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let recording = wantsNames ? (AOMInUse.sound()?.recording ?? []).compactMap(Self.name) : []
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.found(recording) } }
        }
    }

    private func found(_ recording: [(id: String?, name: String)]) {
        guard cameras != nil || sound != nil || plain != nil else { return }
        let names = recording.filter { !Self.quiet.contains($0.id) }.map(\.name)
        var now = Set<String>()
        if cameras?.isOn == true, AOMInUse.ownCameras.value == 0 { now.insert(Self.camera) }
        if wantsMicrophone {
            now.formUnion(names)
            if plainIsOn { now.insert("An app") }
        }
        let time = ProcessInfo.processInfo.systemUptime
        guard var news else { self.news = News(now); return }
        let change = news.sees(now, at: time)
        self.news = news
        later?.cancel()
        if let due = news.due {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.look() } }
            later = work
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, due - time), execute: work)
        }
        let front = NSWorkspace.shared.frontmostApplication
        let guess = Self.guess(recording: names, front: front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front?.localizedName)
        // A camera that a quiet app has turned on, as far as anybody can tell.
        var said = change
        if said.began.contains(Self.camera), names.isEmpty,
           recording.contains(where: { Self.quiet.contains($0.id) }) || Self.quiet.contains(front?.bundleIdentifier) {
            said.began.remove(Self.camera)
        }
        guard let words = Self.words(said, guess: guess) else { return }
        AOMExtraNotice.say(words.title, words.detail, symbol: words.symbol, key: "inUse", for: 3)
    }
}
