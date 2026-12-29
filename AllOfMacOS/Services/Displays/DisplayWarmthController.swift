import AOMCore
import AppKit
import Combine

/// Warmth and menu bar presets follow the local clock. A jump can cross a
/// boundary in either direction, so evaluate at the jump before planning on.
enum LocalScheduleClock {
    static func nextCheck(after now: Date, calendar: Calendar = .current, minutesToEdge: (Int) -> Int?) -> Date? {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: now)
        guard let minutes = minutesToEdge((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) else { return nil }
        let edge = now.addingTimeInterval(TimeInterval(minutes * 60 - (parts.second ?? 0)))
        guard let jump = calendar.timeZone.nextDaylightSavingTimeTransition(after: now) else { return edge }
        return min(edge, jump)
    }
}

/// 8.11 (spec U-02): Display Warmth. One choice for every display (Neutral,
/// Warm 4500 K, Night 2700 K) and an optional night window that turns
/// Night on from 20:00 to 07:00. The tint is written by
/// `DisplayControlService`, which also owns the software dim, so the two
/// multiply instead of overwriting each other; quitting puts the original
/// tables back. Nothing is applied at launch unless warmth was chosen.
@MainActor
final class DisplayWarmthController: ObservableObject {
    static let shared = DisplayWarmthController()

    static let kelvinKey = "AOMDisplayWarmthKelvin"
    static let scheduleKey = "AOMDisplayWarmthSchedule"

    /// The manual choice (6500: off).
    @Published private(set) var kelvin: Int
    @Published private(set) var schedule: WarmthSchedule
    /// What is on the screens now (the schedule wins at night).
    @Published private(set) var applied: Int = DisplayWarmth.neutralKelvin
    /// Displays whose table couldn't be set, by name.
    @Published private(set) var failed: [String] = []

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.integer(forKey: Self.kelvinKey)
        kelvin = stored == 0 ? DisplayWarmth.neutralKelvin : DisplayWarmth.clampedKelvin(stored)
        if let data = defaults.data(forKey: Self.scheduleKey),
           let decoded = try? JSONDecoder().decode(WarmthSchedule.self, from: data) {
            schedule = decoded
        } else {
            schedule = WarmthSchedule()
        }
    }

    /// Pure: what the screens should show at `minute`.
    static func effectiveKelvin(manual: Int, schedule: WarmthSchedule, minute: Int) -> Int {
        schedule.kelvin(atMinute: minute) ?? DisplayWarmth.clampedKelvin(manual)
    }

    var isActive: Bool { !DisplayWarmth.isNeutral(applied) }

    /// Starts only when something is chosen; otherwise AOM never touches
    /// the tables for warmth.
    func start() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        guard !DisplayWarmth.isNeutral(kelvin) || schedule.enabled else { return }
        observe()
        apply()
    }

    func choose(_ value: Int) {
        kelvin = DisplayWarmth.clampedKelvin(value)
        defaults.set(kelvin, forKey: Self.kelvinKey)
        observe()
        apply()
    }

    func setScheduleEnabled(_ enabled: Bool) {
        schedule.enabled = enabled
        if let data = try? JSONEncoder().encode(schedule) { defaults.set(data, forKey: Self.scheduleKey) }
        observe()
        apply()
    }

    /// Writes the effective warmth to every display and plans the next
    /// change of the night window.
    func apply(now: Date = Date()) {
        let target = Self.effectiveKelvin(manual: kelvin, schedule: schedule, minute: WarmthSchedule.minute(of: now))
        var missed: [String] = []
        for display in DisplayControlService.displays() where !DisplayControlService.setWarmth(display.displayID, kelvin: target) {
            missed.append(display.name)
        }
        applied = target
        failed = missed
        planNextChange(now: now)
    }

    private func planNextChange(now: Date) {
        timer?.invalidate()
        timer = nil
        guard let next = LocalScheduleClock.nextCheck(after: now, minutesToEdge: schedule.minutesToNextChange(from:)) else { return }
        let timer = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Wake and a display change bring the tint back (the system resets
    /// tables then); nothing is observed until warmth is used.
    private func observe() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        // 9.3.1: the displays also sleep on their own, the Mac awake: the tint,
        // and a dim under it, were gone until something else changed.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            })
        }
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.schedule.enabled else { return }
                    self.apply()
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isActive || self.schedule.enabled else { return }
                self.apply()
            }
        })
    }

    /// 9.3.1: what the menu says after a choice. Off or Warm chosen at night
    /// changes nothing you can see while the schedule is on.
    func choiceText(now: Date = Date()) -> String {
        Self.waitingChoice(manual: kelvin, schedule: schedule, minute: WarmthSchedule.minute(of: now)) ?? statusText(now: now)
    }

    /// Pure: the choice the night schedule holds back, and until when.
    static func waitingChoice(manual: Int, schedule: WarmthSchedule, minute: Int) -> String? {
        guard let night = schedule.kelvin(atMinute: minute), night != DisplayWarmth.clampedKelvin(manual) else { return nil }
        return "\(title(for: manual)) from \(WarmthSchedule.clock(schedule.nightEndMinute)), when the night schedule ends"
    }

    /// "Night 2700 K · until 07:00", "Warm 4500 K", "Off".
    func statusText(now: Date = Date()) -> String {
        let minute = WarmthSchedule.minute(of: now)
        if schedule.kelvin(atMinute: minute) != nil {
            return "Night \(DisplayWarmth.label(schedule.nightKelvin)) until \(WarmthSchedule.clock(schedule.nightEndMinute))"
        }
        return Self.title(for: kelvin)
    }

    static func title(for kelvin: Int) -> String {
        switch DisplayWarmth.clampedKelvin(kelvin) {
        case DisplayWarmth.neutralKelvin: return "Off"
        case DisplayWarmth.warmKelvin: return "Warm \(DisplayWarmth.label(kelvin))"
        case DisplayWarmth.nightKelvin: return "Night \(DisplayWarmth.label(kelvin))"
        default: return DisplayWarmth.label(kelvin)
        }
    }
}
