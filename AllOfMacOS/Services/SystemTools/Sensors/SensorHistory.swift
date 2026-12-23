import AOMCore
import AppKit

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
}

struct SensorThreshold {
    private var firstReading: Date?
    private var alerted = false

    mutating func record(over threshold: Bool, at date: Date, duration: TimeInterval) -> Bool {
        guard threshold else { self = .init(); return false }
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
    private var timer: Timer?
    private var menuItem: NSStatusItem?
    private var lastMenuUpdate = Date.distantPast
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

    func refresh() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        let model = HardwareCareModel.shared
        model.onRead = { [weak self] sample, power, parts in
            // The page's graphs and the alerts need the sensors; the battery alone is for others.
            if parts.contains([.sensors, .battery]) { self?.record(sample, power: power) }
        }
        let visible = metric != .off
        if visible, menuItem == nil {
            menuItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        } else if !visible, let menuItem {
            NSStatusBar.system.removeStatusItem(menuItem)
            self.menuItem = nil
        }
        let needed = visible || alerts
        if needed, timer == nil {
            let timer = Timer(timeInterval: alerts ? 8 : 30, repeats: true) { _ in HardwareCareModel.shared.read([.sensors, .battery]) }
            timer.tolerance = 1
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        } else if !needed || timer?.timeInterval != (alerts ? 8 : 30) {
            timer?.invalidate()
            timer = nil
            if needed { refresh(); return }
        }
        // General settings changes also call refresh. Keep time already
        // spent above a threshold when only the menu display changed.
        let defaults = UserDefaults.standard
        let next = AlertSettings(enabled: alerts,
                                 degrees: defaults.object(forKey: Self.thresholdKey) as? Double ?? 95,
                                 duration: defaults.object(forKey: Self.durationKey) as? Double ?? 300)
        if lastAlertSettings?.enabled != next.enabled { fanAlerts = [:] }
        if lastAlertSettings != next { temperatureAlert = SensorThreshold() }
        lastAlertSettings = next
        lastMenuUpdate = .distantPast
        updateMenu(entries.last)
        if needed { model.read([.sensors, .battery]) }
    }

    func stop() {
        lastAlertSettings = nil
        timer?.invalidate()
        timer = nil
        if let menuItem { NSStatusBar.system.removeStatusItem(menuItem) }
        menuItem = nil
        HardwareCareModel.shared.onRead = nil
    }

    private func record(_ sample: HardwareSample, power: BatteryTelemetry?, at time: Date = Date()) {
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
        if let previous = entries.last, time.timeIntervalSince(previous.time) < 5 {
            entries[entries.count - 1] = entry
        } else {
            entries = Array(entries.suffix(59)) + [entry]
        }
        if menuItem != nil, time.timeIntervalSince(lastMenuUpdate) >= 29 {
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
        let defaults = UserDefaults.standard
        let threshold = defaults.object(forKey: Self.thresholdKey) as? Double ?? 95
        let seconds = defaults.object(forKey: Self.durationKey) as? Double ?? 300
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
        button.toolTip = metric.title
        button.setAccessibilityLabel(metric.title + " " + button.title)
    }

    private func notify(title: String, detail: String) {
        ExtendedActions.notify(title: title, body: detail) { delivered in
            if !delivered { DispatchQueue.main.async { GestureHUD.shared.show(title: title, detail: detail) } }
        }
    }
}
