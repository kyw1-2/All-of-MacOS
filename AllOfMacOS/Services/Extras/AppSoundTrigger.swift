import AOMCore
import AppKit
import CoreAudio

/// 9.5: from who plays now to who began and who stopped. Pure.
struct AppSoundChanges {
    struct Event: Equatable {
        /// Empty: the first of all apps, or the last.
        let bundleID: String
        let isPlaying: Bool
    }

    /// Between two songs an app is silent for a moment.
    static let pause: TimeInterval = 2
    private var playing: Set<String>?
    private var silentSince: [String: Date] = [:]

    /// The first reading only says how it is. `again`: look once more then.
    mutating func read(_ now: Set<String>, at time: Date) -> (events: [Event], again: TimeInterval?) {
        guard let before = playing else { playing = now; return ([], nil) }
        var after = before.union(now)
        for id in now { silentSince[id] = nil }
        for id in before.subtracting(now) {
            let since = silentSince[id] ?? time
            silentSince[id] = since
            if time.timeIntervalSince(since) >= Self.pause {
                after.remove(id)
                silentSince[id] = nil
            }
        }
        playing = after
        var events = after.subtracting(before).sorted().map { Event(bundleID: $0, isPlaying: true) }
            + before.subtracting(after).sorted().map { Event(bundleID: $0, isPlaying: false) }
        if before.isEmpty != after.isEmpty { events.append(Event(bundleID: "", isPlaying: before.isEmpty)) }
        let next = silentSince.values.map { Self.pause - time.timeIntervalSince($0) }.min()
        return (events, next.map { max(0.1, $0 + 0.05) })
    }
}

/// Tells of each app that begins or stops playing, for as long as it is kept.
@MainActor
final class AppSoundTrigger {
    private let told: @MainActor (AppSoundChanges.Event) -> Void
    private var watch: AOMSoundWatch?
    private var changes = AppSoundChanges()
    private var isReading = false
    private var isStale = false
    private var again: DispatchWorkItem?

    init(_ told: @escaping @MainActor (AppSoundChanges.Event) -> Void) {
        self.told = told
        guard #available(macOS 14.2, *) else { return }
        watch = AOMSoundWatch([kAudioProcessPropertyIsRunningOutput]) { [weak self] in self?.read() }
        read()
    }

    private func read() {
        guard !isReading else { isStale = true; return }
        isReading = true
        Task { [weak self] in
            let now = await Task.detached(priority: .utility) { Self.playing() }.value
            guard let self else { return }
            self.isReading = false
            if let now { self.took(now) }
            if self.isStale {
                self.isStale = false
                self.read()
            }
        }
    }

    private func took(_ now: Set<String>) {
        let (events, next) = changes.read(now, at: Date())
        again?.cancel()
        again = next.map { next in
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.read() } }
            DispatchQueue.main.asyncAfter(deadline: .now() + next, execute: work)
            return work
        }
        events.forEach(told)
    }

    /// Apps only, and not AOM, which plays other apps' sound for them.
    private nonisolated static func playing() -> Set<String>? {
        AOMInUse.sound().map { sound in
            Set(sound.playing.filter { $0 != getpid() }.compactMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier })
        }
    }
}
