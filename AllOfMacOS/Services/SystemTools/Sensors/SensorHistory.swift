import AOMCore
import AppKit
import Combine

enum SensorMenuMetric: String, CaseIterable, Identifiable {
    case off, temperature, fan, charging
    var id: Self { self }
    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, channel: String) {
        switch self {
        case .off: return ("Off", "")
        case .temperature: return ("CPU temperature", "Tp09")
        case .fan: return ("Fan speed", "fan0")
        case .charging: return ("Adapter input", "adapter")
        }
    }
    var channel: String { aomTitleMetadata.channel }

    /// The part of the Mac in System Tools that a click on it opens.
    var part: AOMMacPart { self == .charging ? .battery : .heat }
}

struct SensorThreshold {
    private var firstReading: Date?
    private var lastReading: Date?
    private var alerted = false
    /// 9.6.2: longer without a reading, the Mac slept or nobody looked: what was
    /// before it doesn't count as the same stretch.
    static let longestGap: TimeInterval = 150

    mutating func record(over threshold: Bool, at date: Date, duration: TimeInterval) -> Bool {
        guard threshold else { self = .init(); return false }
        if let lastReading, date.timeIntervalSince(lastReading) > max(Self.longestGap, duration / 2) { firstReading = nil }
        lastReading = date
        if firstReading == nil { firstReading = date }
        guard !alerted, let firstReading, date.timeIntervalSince(firstReading) >= duration else { return false }
        alerted = true
        return true
    }
}

@MainActor
final class SensorHistory: ObservableObject {
    struct Reading: Identifiable, Codable, Equatable {
        let id: String
        let title: String
        let value: Double
        let unit: String
    }
    struct Entry: Identifiable, Codable, Equatable {
        let time: Date
        let readings: [Reading]
        var id: Date { time }
    }

    static let shared = SensorHistory()
    nonisolated static let menuKey = "AOMSensorMenu"
    nonisolated static let alertsKey = "AOMSensorAlerts"
    nonisolated static let thresholdKey = "AOMSensorAlertTemperature"
    nonisolated static let durationKey = "AOMSensorAlertDuration"
    nonisolated static let snapshotKey = "AOMSensorLatestSnapshot"
    @Published private(set) var entries: [Entry] = []
    /// The channels the last reading held, nil before the first one.
    @Published private(set) var reported: Set<String>?
    private var timer: Timer?
    private var menuItem: NSStatusItem?
    private let click = SensorClick()
    private var lastMenuUpdate = Date.distantPast
    /// The last reading that held what the menu bar and the alerts look at.
    private var latest: Entry?
    private var screenUse: AnyCancellable?
    private var screenInUse = true
    private struct AlertSettings: Equatable {
        let enabled: Bool
        let degrees: Double
        let duration: Double
    }
    private var lastAlertSettings: AlertSettings?
    private var temperatureAlert = SensorThreshold()
    private var fanAlerts: [Int: SensorThreshold] = [:]

    var metric: SensorMenuMetric { SensorMenuMetric(rawValue: UserDefaults.standard.string(forKey: Self.menuKey) ?? "") ?? .off }
    var alerts: Bool { UserDefaults.standard.bool(forKey: Self.alertsKey) }
    private var lastSnapshotWrite = Date.distantPast

    /// What the menu bar's sensor and the alerts read.
    nonisolated static func parts(metric: SensorMenuMetric, alerts: Bool, screenInUse: Bool = true) -> HardwareCareModel.Part {
        var parts: HardwareCareModel.Part = []
        if alerts || screenInUse && (metric == .temperature || metric == .fan) { parts.insert(.sensors) }
        if screenInUse && metric == .charging { parts.insert(.battery) }
        return parts
    }

    /// Seconds until the next look, nil for none. 9.2 (re-review 12-14): alerts
    /// read the sensors every eight seconds all day; they do near the alert's
    /// temperature and while a fan is set by hand, and else twice a minute. A
    /// sensor in the menu bar rests while nobody is at the screen.
    nonisolated static func interval(metric: SensorMenuMetric, alerts: Bool, cpu: Double?, threshold: Double,
                                     fanByHand: Bool, screenInUse: Bool) -> TimeInterval? {
        guard alerts || metric != .off && screenInUse else { return nil }
        return alerts && (fanByHand || cpu.map { $0 >= threshold - 10 } ?? false) ? 8 : 30
    }

    private var threshold: Double { UserDefaults.standard.object(forKey: Self.thresholdKey) as? Double ?? 95 }

    private func schedule() {
        let cpu = latest?.readings.first { $0.id == "Tp09" }?.value
        let interval = Self.interval(metric: metric, alerts: alerts, cpu: cpu, threshold: threshold,
                                     fanByHand: HardwareCareModel.shared.fan != .auto, screenInUse: screenInUse)
        guard interval != timer?.timeInterval else { return }
        timer?.invalidate()
        timer = nil
        guard let interval else { return }
        let next = Timer(timeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        next.tolerance = interval / 8
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func look() {
        let parts = Self.parts(metric: metric, alerts: alerts, screenInUse: screenInUse)
        if !parts.isEmpty { HardwareCareModel.shared.read(parts) }
    }

    private func screen(isInUse: Bool) {
        screenInUse = isInUse
        schedule()
        guard isInUse, metric != .off else { return }
        lastMenuUpdate = .distantPast
        look()
    }

    func refresh() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        HardwareCareModel.shared.onRead = { [weak self] sample, power, parts in self?.record(sample, power: power, parts: parts) }
        let visible = metric != .off
        if visible, menuItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            // 9.4.1: a click did nothing.
            item.button?.target = click
            item.button?.action = #selector(SensorClick.pressed)
            menuItem = item
        } else if !visible, let menuItem {
            NSStatusBar.system.removeStatusItem(menuItem)
            self.menuItem = nil
        }
        if !visible {
            screenUse = nil
            screenInUse = true
        } else if screenUse == nil {
            screenInUse = AOMScreenUse.shared.isInUse
            screenUse = AOMScreenUse.shared.$isInUse.removeDuplicates().dropFirst().sink { [weak self] isInUse in
                MainActor.assumeIsolated { self?.screen(isInUse: isInUse) }
            }
        }
        schedule()
        // General settings changes also call refresh. Keep time already
        // spent above a threshold when only the menu display changed.
        let defaults = UserDefaults.standard
        let next = AlertSettings(enabled: alerts,
                                 degrees: threshold,
                                 duration: defaults.object(forKey: Self.durationKey) as? Double ?? 300)
        if lastAlertSettings?.enabled != next.enabled { fanAlerts = [:] }
        if lastAlertSettings != next { temperatureAlert = SensorThreshold() }
        lastAlertSettings = next
        lastMenuUpdate = .distantPast
        updateMenu(latest)
        if visible || alerts { look() }
    }

    func stop() {
        lastAlertSettings = nil
        timer?.invalidate()
        timer = nil
        screenUse = nil
        if let menuItem { NSStatusBar.system.removeStatusItem(menuItem) }
        menuItem = nil
        HardwareCareModel.shared.onRead = nil
    }

    private func record(_ sample: HardwareSample, power: BatteryTelemetry?, parts: HardwareCareModel.Part, at time: Date = Date()) {
        let readings = sample.sensors.map { Reading(id: $0.id, title: $0.name, value: $0.value, unit: $0.unit) }
            + sample.fans.map { Reading(id: "fan\($0.id)", title: "Fan \($0.id + 1)", value: $0.rpm, unit: "RPM") }
        var current = readings
        if power?.externalConnected == true, let value = power?.adapterWatts {
            current.append(Reading(id: "adapter", title: "Adapter input", value: value, unit: "W"))
        }
        if let value = power?.batteryWatts ?? sample.batteryWatts {
            current.append(Reading(id: "battery", title: "Battery", value: value, unit: "W"))
        }
        if power?.externalConnected == true, let value = power?.adapterRating {
            current.append(Reading(id: "adapterRating", title: "Negotiated adapter rating", value: Double(value), unit: "W"))
        }
        let entry = Entry(time: time, readings: current)
        let wanted = Self.parts(metric: metric, alerts: alerts, screenInUse: screenInUse)
        let isWanted = !wanted.isEmpty && parts.isSuperset(of: wanted), isWhole = parts.contains([.sensors, .battery])
        if isWanted || isWhole {
            let channels = Set(current.map(\.id))
            if reported != channels { reported = channels }
        }
        // The page's graphs: an open page reads all of it, so nothing is
        // published for a page nobody looks at.
        if isWhole {
            if let previous = entries.last, time.timeIntervalSince(previous.time) < 5 {
                entries[entries.count - 1] = entry
            } else {
                entries = Array(entries.suffix(59)) + [entry]
            }
        }
        guard isWanted else { return }
        latest = entry
        schedule()
        if screenInUse, menuItem != nil, time.timeIntervalSince(lastMenuUpdate) >= 29 {
            lastMenuUpdate = time
            // 7.27: the reading kept for the next launch is written every five
            // minutes, not every 30 s (each write rewrites the whole defaults plist).
            if time.timeIntervalSince(lastSnapshotWrite) >= 300 {
                lastSnapshotWrite = time
                if let data = try? JSONEncoder().encode(entry) { UserDefaults.standard.set(data, forKey: Self.snapshotKey) }
            }
            updateMenu(entry)
        }
        guard alerts else { return }
        let threshold = threshold
        let seconds = UserDefaults.standard.object(forKey: Self.durationKey) as? Double ?? 300
        let cpu = current.first { $0.id == "Tp09" }
        if temperatureAlert.record(over: cpu.map { $0.value >= threshold } ?? false, at: time, duration: seconds),
           let cpu {
            notify(title: "CPU temperature alert", detail: "\(Int(cpu.value)) °C for \(Int(seconds / 60)) minutes.")
        }
        fanAlerts = fanAlerts.filter { key, _ in sample.fans.contains { $0.id == key } }
        for fan in sample.fans {
            let stalled = fan.rpm == 0 && HardwareCareModel.shared.fan != .auto
            if fanAlerts[fan.id, default: SensorThreshold()].record(over: stalled, at: time, duration: 16) {
                notify(title: "Fan speed alert", detail: "Fan \(fan.id + 1) reports 0 RPM while manual control is active.")
            }
        }
    }

    private func updateMenu(_ entry: Entry?) {
        guard let button = menuItem?.button else { return }
        let snapshot = entry ?? UserDefaults.standard.data(forKey: Self.snapshotKey)
            .flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
        let reading = snapshot.flatMap { Date().timeIntervalSince($0.time) < 60 ? $0 : nil }?
            .readings.first { $0.id == metric.channel }
        button.title = reading.map { "\(Int($0.value.rounded())) \($0.unit)" } ?? "—"
        button.toolTip = metric.title + ". Click for System Tools."
        button.setAccessibilityLabel(metric.title + " " + button.title)
    }

    private func notify(title: String, detail: String) {
        ExtendedActions.notify(title: title, body: detail) { delivered in
            if !delivered { DispatchQueue.main.async { GestureHUD.shared.show(title: title, detail: detail) } }
        }
    }
}

/// A click on the sensor in the menu bar opens what it is about in System Tools.
@MainActor
private final class SensorClick: NSObject {
    @objc func pressed() { AOMSetupRoute.systemTools.open(part: SensorHistory.shared.metric.part) }
}
