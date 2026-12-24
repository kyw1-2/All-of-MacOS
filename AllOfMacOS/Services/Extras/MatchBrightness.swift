import AOMCore
import AppKit

/// 9.4 (D4): the monitors follow the built-in screen's brightness, between a
/// darkest and a brightest level of each. One that is changed by hand keeps its
/// distance from then on. (Lunar and MonitorControl have the same setting.)
@MainActor
final class MatchBrightness: AOMExtraService {
    static let curvesKey = "AOMMatchBrightness.curves"

    /// How one monitor follows. Levels from 0 to 1.
    struct Curve: Codable, Equatable {
        var darkest = 0.0
        var brightest = 1.0
        /// What was changed by hand since.
        var offset = 0.0

        /// Pure: the monitor's level for the built-in screen's.
        func level(for source: Double) -> Double {
            min(1, max(0, darkest + (brightest - darkest) * min(1, max(0, source)) + offset))
        }

        /// Pure: it was put to `level` by hand while the built-in screen was at `source`.
        func moved(to level: Double, source: Double) -> Curve {
            var curve = self
            curve.offset = 0
            curve.offset = level - curve.level(for: source)
            return curve
        }
    }

    /// Smaller changes aren't sent.
    nonisolated static let step = 0.02

    /// Pure: macOS dims an unused screen before it sleeps; that isn't followed.
    nonisolated static func isDimming(from: Double, to: Double, idle: TimeInterval) -> Bool { idle > 25 && to < from - 0.15 }

    static func curves(_ defaults: UserDefaults = .standard) -> [String: Curve] { defaults.decoded([String: Curve].self, forKey: curvesKey) ?? [:] }
    static func set(_ curve: Curve, for monitor: String, _ defaults: UserDefaults = .standard) {
        var all = curves(defaults)
        all[monitor] = curve
        defaults.setEncoded(all, forKey: curvesKey)
    }

    private var news: BrightnessNews?
    private var source: CGDirectDisplayID?
    private var followed: Double?
    /// What each monitor was last put to, by its own number.
    private var sent: [String: Double] = [:]
    private var refused: [String: Int] = [:]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var isAsleep = false
    private var pending: DispatchWorkItem?

    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ work: @escaping @MainActor () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { work() } }))
        }
        on(workspace, NSWorkspace.screensDidSleepNotification) { [weak self] in self?.isAsleep = true }
        on(workspace, NSWorkspace.screensDidWakeNotification) { [weak self] in
            self?.isAsleep = false
            self?.displaysChanged(after: 3)
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.displaysChanged(after: 1) }
        displaysChanged(after: 0)
    }

    /// The monitors stay as bright as they are.
    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        pending?.cancel()
        news?.end()
        news = nil
        source = nil
        sent = [:]
        refused = [:]
        followed = nil
    }

    func settingsChanged() {
        sent = [:]
        follow()
    }

    private func displaysChanged(after delay: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.attach() } }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func attach() {
        let displays = DisplayControlService.displays()
        let builtIn = displays.first(where: \.isBuiltIn)?.displayID
        // With the lid closed, or one screen only, there is nothing to follow.
        let wanted = displays.contains { !$0.isBuiltIn } ? builtIn : nil
        refused = [:]
        if wanted != source {
            news?.end()
            source = wanted
            news = wanted.map { BrightnessNews(of: $0) { [weak self] in self?.follow() } }
        }
        followed = nil
        follow()
    }

    private func follow() {
        // A built-in screen that AOM turned off (D1) says nothing about the room.
        guard let source, !isAsleep, !ScreenLock.isLocked, !BuiltInDisplayOff.shared.isDark, let now = DisplayControlService.brightness(source).map(Double.init) else { return }
        if let followed, Self.isDimming(from: followed, to: now, idle: FocusSystemProbes.secondsSinceLastInput()) { return }
        let before = followed ?? now
        followed = now
        let curves = Self.curves()
        for monitor in DisplayControlService.displays() where !monitor.isBuiltIn {
            guard refused[monitor.id, default: 0] < 3 else { continue }
            var curve = curves[monitor.id] ?? Curve()
            // It isn't where it was put: a hand has moved it since.
            if let last = sent[monitor.id], let level = DisplayControlService.combinedBrightness(monitor.displayID).map(Double.init),
               abs(level - last) > 0.03 {
                curve = curve.moved(to: level, source: before)
                Self.set(curve, for: monitor.id)
            }
            let level = curve.level(for: now)
            guard abs(level - (sent[monitor.id] ?? -1)) >= Self.step else { continue }
            sent[monitor.id] = level
            DisplayControlService.setCombinedBrightness(monitor.displayID, Float(level)) { [weak self] done in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.answered(monitor, done) } }
            }
        }
    }

    private func answered(_ monitor: DisplayTarget, _ done: Bool) {
        guard source != nil else { return }
        guard !done else { refused[monitor.id] = nil; return }
        let count = refused[monitor.id, default: 0] + 1
        refused[monitor.id] = count
        if count == 3 {
            AOMExtraNotice.warn("\(monitor.name) Doesn’t Follow", "It took no brightness command three times. It is tried again when the displays change.", key: "matchBrightness")
        }
    }
}
