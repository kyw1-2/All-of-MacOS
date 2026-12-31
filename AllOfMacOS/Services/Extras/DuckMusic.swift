import AOMCore
import AppKit
import CoreAudio

/// 9.4 (C1): music goes down, or pauses, while a video or a call can be heard, and
/// comes back when that ends. (Background Music does it with a sound driver of its
/// own; this needs none.) While no music plays, or nothing else does, only two
/// kinds of CoreAudio notices are kept.
@MainActor
final class DuckMusic: AOMExtraService {
    static let pausesKey = "AOMDuckMusic.pauses"
    static let levelKey = "AOMDuckMusic.level"
    static let usualLevel = 25.0
    static let musicApps = AOMAppList(key: "AOMDuckMusic.apps")
    static let ignored = AOMAppList(key: "AOMDuckMusic.ignored")
    /// What each music app was before, until it is that again.
    static let owedKey = "AOMDuckMusic.owed"
    /// These two have a volume of their own, which works for HomePod as well.
    static let scripted = ["com.apple.Music", "com.spotify.client"]

    // MARK: When, without a sound

    /// Pure: hears the loudness a few times a second and says when to act.
    struct Rule: Equatable {
        /// A shorter sound is a notification.
        static let least: TimeInterval = 1.1
        /// Quiet for this long, it is over.
        static let quiet: TimeInterval = 2
        /// Speech and music have small gaps.
        static let gap: TimeInterval = 0.45
        /// About −46 dB.
        static let audible: Float = 0.005

        enum Act: Equatable { case nothing, lower, bringBack }
        private(set) var lowering: UUID?
        var isLowered: Bool { lowering != nil }
        private var since: TimeInterval?
        private var last: TimeInterval?

        /// - inCall: the app plays and records at once; then its silence is somebody listening.
        mutating func hears(_ level: Float, inCall: Bool, at now: TimeInterval) -> Act {
            if level >= Self.audible || inCall {
                if let last, now - last <= Self.gap {} else if !isLowered { since = now }
                last = now
                if since == nil { since = now }
            }
            if isLowered {
                guard let last, now - last < Self.quiet else { return over() }
                return .nothing
            }
            guard let since, let last, now - last <= Self.gap, last - since >= Self.least else { return .nothing }
            lowering = UUID()
            return .lower
        }

        /// Nothing else plays any more, or no music does.
        mutating func over() -> Act {
            let was = isLowered
            self = Rule()
            return was ? .bringBack : .nothing
        }
    }

    /// One music app, lowered. Levels from 0 to 100.
    struct Owed: Codable, Equatable {
        var before: Double
        var lowered: Double
        var paused = false

        /// Pure: moved since by hand, it stays where it is.
        func isUntouched(_ now: Double) -> Bool {
            // A change to or from silence is intentional even inside the
            // rounding tolerance. A requested duck all the way to zero
            // still restores when it has stayed there.
            (now == 0) == (lowered == 0) && abs(now - lowered) <= 2
        }
    }

    // MARK: Running

    private var watch: AOMSoundWatch?
    private var rule = Rule()
    private var loudness: AnyObject?
    private var heard: Set<AudioObjectID> = []
    private var timer: Timer?
    private var music: Set<String> = []
    private var inCall = false
    private var notes: [NSObjectProtocol] = []
    /// What the two apps last said of themselves: Music can play to a HomePod without the Mac's sound.
    private var saidPlaying: [String: Bool] = [:]
    private var generation = 0

    @available(macOS 14.2, *)
    nonisolated static var playbackChanges: [AudioObjectPropertySelector] {
        [kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyIsRunningInput]
    }

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, #available(macOS 14.2, *) else { return }
        watch = AOMSoundWatch(Self.playbackChanges) { [weak self] in self?.look() }
        for (name, id) in [("com.apple.Music.playerInfo", Self.scripted[0]), ("com.spotify.client.PlaybackStateChanged", Self.scripted[1])] {
            notes.append(DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] note in
                let isPlaying = note.userInfo?["Player State"] as? String == "Playing"
                MainActor.assumeIsolated {
                    self?.saidPlaying[id] = isPlaying
                    self?.look()
                }
            })
        }
        look()
    }

    func stop() {
        watch = nil
        notes.forEach(DistributedNotificationCenter.default().removeObserver)
        notes = []
        generation += 1
        if rule.over() == .bringBack { Self.bringBack() }
        rest()
    }

    func settingsChanged() { look() }

    /// Who plays now; read off the main thread.
    private func look() {
        guard #available(macOS 14.2, *), watch != nil else { return }
        generation += 1
        let mine = generation
        DispatchQueue.global(qos: .userInitiated).async {
            guard let objects = AppAudioEngine.readProcessObjectList() else { return }
            var players: [pid_t: [AudioObjectID]] = [:], recorders = Set<pid_t>()
            for (pid, objects) in AppAudioEngine.processObjectsByOwner(objects: objects) {
                let playing = objects.filter { AppAudioEngine.property($0, selector: kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1 }
                if !playing.isEmpty { players[pid] = playing }
                if objects.contains(where: { AppAudioEngine.property($0, selector: kAudioProcessPropertyIsRunningInput, as: UInt32.self) == 1 }) { recorders.insert(pid) }
            }
            let names = Dictionary(uniqueKeysWithValues: players.keys.map { ($0, NSRunningApplication(processIdentifier: $0)?.bundleIdentifier ?? "") })
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.generation == mine else { return }
                    self.found(players, recorders: recorders, names: names)
                }
            }
        }
    }

    @available(macOS 14.2, *)
    private func found(_ players: [pid_t: [AudioObjectID]], recorders: Set<pid_t>, names: [pid_t: String]) {
        let known = Set(Self.scripted + Self.musicApps.ids())
        var playing = Set(names.values).intersection(known)
        playing.formUnion(saidPlaying.filter { $0.value && !NSRunningApplication.runningApplications(withBundleIdentifier: $0.key).isEmpty }.map(\.key))
        // Paused by this, it isn't playing and still waits to go on.
        if rule.isLowered { playing.formUnion(Self.owed().keys) }
        let others = players.filter { pid, _ in
            guard let id = names[pid], !id.isEmpty, id != Bundle.main.bundleIdentifier else { return false }
            return !known.contains(id) && !Self.ignored.contains(id)
        }
        music = playing
        inCall = others.keys.contains(where: recorders.contains)
        guard !playing.isEmpty, !others.isEmpty else {
            if rule.over() == .bringBack { Self.bringBack() }
            rest()
            return
        }
        let objects = Set(others.values.joined())
        if objects != heard {
            (loudness as? AppLoudness)?.end()
            loudness = AppLoudness(of: objects.sorted())
            heard = objects
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.listen() } }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func rest() {
        timer?.invalidate()
        timer = nil
        if #available(macOS 14.2, *) { (loudness as? AppLoudness)?.end() }
        loudness = nil
        heard = []
    }

    private func listen() {
        guard #available(macOS 14.2, *) else { return }
        switch rule.hears((loudness as? AppLoudness)?.level ?? 0, inCall: inCall, at: ProcessInfo.processInfo.systemUptime) {
        case .nothing: break
        case .lower:
            guard let ticket = rule.lowering else { return }
            Self.lower(music) { [weak self] in self?.rule.lowering == ticket }
        case .bringBack: Self.bringBack()
        }
    }

    // MARK: The volume

    static func owed(_ defaults: UserDefaults = .standard) -> [String: Owed] { defaults.decoded([String: Owed].self, forKey: owedKey) ?? [:] }
    private static func set(_ owed: Owed?, for id: String) {
        var all = Self.owed()
        all[id] = owed
        if all.isEmpty { UserDefaults.standard.removeObject(forKey: owedKey) } else { UserDefaults.standard.setEncoded(all, forKey: owedKey) }
    }

    /// One after the other, so that coming back never overtakes going down.
    private static let scripts = DispatchQueue(label: "com.kyw.allofmacos.duck", qos: .userInitiated)

    @available(macOS 14.2, *)
    private static func lower(_ apps: Set<String>, stillWanted: @escaping @MainActor () -> Bool) {
        let part = (UserDefaults.standard.object(forKey: levelKey) as? Double ?? usualLevel) / 100
        let pauses = UserDefaults.standard.bool(forKey: pausesKey)
        for id in apps where owed()[id] == nil {
            guard scripted.contains(id) else {
                // A volume of the app's own in AOM's mixer; it has its ramp there.
                let before = AppAudioEngine.storedGain(bundleID: id)
                set(Owed(before: Double(before) * 100, lowered: Double(before) * part * 100), for: id)
                AppAudioMixerService.shared.setGain(Float(Double(before) * part), bundleID: id)
                continue
            }
            scripts.async {
                guard let before = run(readScript(id)) else { return }
                let owed = Owed(before: before, lowered: pauses ? before : (before * part).rounded(), paused: pauses)
                // Stop may already have restored everything while the player was answering.
                let committed = DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard stillWanted(), Self.owed()[id] == nil else { return false }
                        set(owed, for: id)
                        return true
                    }
                }
                guard committed else { return }
                _ = run(pauses ? "tell application id \"\(id)\" to pause" : rampScript(id, from: before, to: owed.lowered))
            }
        }
    }

    /// Those that are owed something, wherever AOM left them.
    static func bringBack() {
        guard #available(macOS 14.2, *) else { return }
        for (id, owed) in owed() where !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty {
            guard scripted.contains(id) else {
                if owed.isUntouched(Double(AppAudioEngine.storedGain(bundleID: id)) * 100) {
                    AppAudioMixerService.shared.setGain(Float(owed.before / 100), bundleID: id)
                }
                set(nil, for: id)
                continue
            }
            scripts.async {
                if owed.paused {
                    _ = run("tell application id \"\(id)\" to if player state is paused then play")
                } else if let now = run(readScript(id)), owed.isUntouched(now) {
                    _ = run(rampScript(id, from: now, to: owed.before))
                }
                DispatchQueue.main.async { MainActor.assumeIsolated { set(nil, for: id) } }
            }
        }
    }

    /// At launch: AOM ended while music was down. One that isn't open now is
    /// put right when it opens.
    static func settleWhatIsOwed() {
        guard !owed().isEmpty, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        // A pause is long over; nobody wants music to begin by itself.
        for (id, owed) in owed() where owed.paused { set(nil, for: id) }
        bringBack()
        guard !owed().isEmpty, opening == nil else { return }
        opening = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let id, owed()[id] != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    MainActor.assumeIsolated {
                        bringBack()
                        if owed().isEmpty, let opening { NSWorkspace.shared.notificationCenter.removeObserver(opening); Self.opening = nil }
                    }
                }
            }
        }
    }
    private static var opening: NSObjectProtocol?

    /// `id` is one of the two above, never anything read.
    nonisolated static func readScript(_ id: String) -> String {
        "tell application id \"\(id)\"\nif it is running then return sound volume\nend tell"
    }

    /// Five steps in a quarter of a second.
    nonisolated static func rampScript(_ id: String, from: Double, to: Double) -> String {
        let steps = (1...5).map { Int((from + (to - from) * Double($0) / 5).rounded()) }.map { min(100, max(0, $0)) }
        return "tell application id \"\(id)\"\nrepeat with level in {\(steps.map(String.init).joined(separator: ", "))}\nset sound volume to level\ndelay 0.05\nend repeat\nreturn sound volume\nend tell"
    }

    private nonisolated static func run(_ script: String) -> Double? {
        let result = AOMProcessRunner.run("/usr/bin/osascript", ["-e", script], timeout: 5)
        guard result.succeeded else { return nil }
        return Double(String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
