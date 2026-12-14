import Foundation

/// Every Focus option, stored as one JSON value under
/// `AOMFocusSettings.v1` (Reset Preferences restores the defaults). Unknown
/// or missing fields decode to their defaults (7.58: the removed session
/// timer's fields are ignored); numbers are clamped.
public struct FocusSettings: Codable, Equatable {
    // Idle apps and memory
    public var idleAppsEnabled = false
    public var memoryPressureEnabled = false
    public var memoryPressureMinimumIdleMinutes = 5

    // Break reminders
    public var eyeBreaksEnabled = false
    public var standBreaksEnabled = false
    public var standMinutes = 50

    public static let minimumIdleRange = 1...120
    public static let standRange = 20...120

    public static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(range.upperBound, max(range.lowerBound, value)) }

    public init() {}

    public enum CodingKeys: String, CodingKey {
        case idleAppsEnabled, memoryPressureEnabled, memoryPressureMinimumIdleMinutes
        case eyeBreaksEnabled, standBreaksEnabled, standMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FocusSettings()
        idleAppsEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .idleAppsEnabled)) ?? d.idleAppsEnabled
        memoryPressureEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .memoryPressureEnabled)) ?? d.memoryPressureEnabled
        memoryPressureMinimumIdleMinutes = Self.clamp(
            (try? c.decodeIfPresent(Int.self, forKey: .memoryPressureMinimumIdleMinutes)) ?? d.memoryPressureMinimumIdleMinutes,
            Self.minimumIdleRange)
        eyeBreaksEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .eyeBreaksEnabled)) ?? d.eyeBreaksEnabled
        standBreaksEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .standBreaksEnabled)) ?? d.standBreaksEnabled
        standMinutes = Self.clamp((try? c.decodeIfPresent(Int.self, forKey: .standMinutes)) ?? d.standMinutes, Self.standRange)
    }
}

/// Durations in words: "18 min" for idle times, "18 minutes 22 seconds"
/// for VoiceOver.
public enum FocusDurationFormat {
    /// "18 min", "1 h 5 min", "45 s" for idle times and summaries.
    public static func short(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours < 48 { return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min" }
        return "\(hours / 24) d"
    }

    /// For VoiceOver: "18 minutes 22 seconds".
    public static func spoken(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let formatter = total >= 3600 ? hoursFormatter : minutesFormatter
        return formatter.string(from: TimeInterval(total)) ?? "\(total) seconds"
    }

    /// Built once each: VoiceOver reads a running time every second.
    private static let hoursFormatter = spokenFormatter([.hour, .minute])
    private static let minutesFormatter = spokenFormatter([.minute, .second])

    private static func spokenFormatter(_ units: NSCalendar.Unit) -> DateComponentsFormatter {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = units
        formatter.unitsStyle = .full
        return formatter
    }
}

/// Reads and writes `FocusSettings` in one UserDefaults key. Tests pass a
/// throwaway suite; the app uses `.standard`.
@MainActor
public final class FocusSettingsStore: ObservableObject {
    public static let defaultsKey = "AOMFocusSettings.v1"

    @Published public var settings: FocusSettings {
        didSet {
            guard settings != oldValue else { return }
            if !reloading { persist() }
            onChange?(oldValue, settings)
        }
    }

    /// Called after every change with the old and new values.
    public var onChange: ((FocusSettings, FocusSettings) -> Void)?
    private let defaults: UserDefaults
    private var reloading = false

    public init(defaults: UserDefaults) {
        self.defaults = defaults
        settings = Self.stored(in: defaults) ?? FocusSettings()
    }

    /// Re-reads the stored value, for example after Settings › Data › Reset
    /// Preferences removed it. Never writes the defaults back.
    public func reload() {
        reloading = true
        defer { reloading = false }
        let stored = Self.stored(in: defaults) ?? FocusSettings()
        if stored != settings { settings = stored }
    }

    private static func stored(in defaults: UserDefaults) -> FocusSettings? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(FocusSettings.self, from: data)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}
