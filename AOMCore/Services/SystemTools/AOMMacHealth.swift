import Foundation

/// 9.0: how the Mac is doing as one number out of 100, with every point it
/// lost explained in words (CleanMyMac's and Sensei's scores hide theirs).
/// Pure: readings in, findings out. It measures what macOS itself reports —
/// free disk, memory pressure, heat, battery wear, time since a restart —
/// and promises nothing it can't read.
public struct AOMMacHealth: Equatable, Sendable {
    public struct Reading: Equatable, Sendable {
        /// Free share of the startup disk, 0…1.
        public var diskFree: Double?
        /// macOS's own memory pressure: 1 normal, 2 warning, 4 critical.
        public var memoryPressure: Int?
        /// `ProcessInfo.ThermalState`'s raw value, 0 nominal … 3 critical.
        public var thermal: Int
        /// Full charge against a new battery's, in percent; nil without one.
        public var batteryHealth: Int?
        public var uptime: TimeInterval

        public init(diskFree: Double? = nil, memoryPressure: Int? = nil, thermal: Int = 0,
                    batteryHealth: Int? = nil, uptime: TimeInterval = 0) {
            self.diskFree = diskFree
            self.memoryPressure = memoryPressure
            self.thermal = thermal
            self.batteryHealth = batteryHealth
            self.uptime = uptime
        }
    }

    public enum Area: String, CaseIterable, Sendable { case storage, memory, heat, battery, uptime }

    /// One thing that cost points: what, how much, and what it means.
    public struct Finding: Identifiable, Equatable, Sendable {
        public var id: Area { area }
        public let area: Area
        public let points: Int
        public let title: String
        public let detail: String
    }

    public let score: Int
    /// The costliest first; empty when nothing needs attention.
    public let findings: [Finding]

    public var word: String {
        switch score {
        case 90...: "Excellent"
        case 75..<90: "Good"
        case 55..<75: "Fair"
        default: "Needs attention"
        }
    }

    public static func assess(_ reading: Reading) -> AOMMacHealth {
        var found: [Finding] = []
        func lose(_ points: Int, _ area: Area, _ title: String, _ detail: String) {
            found.append(Finding(area: area, points: points, title: title, detail: detail))
        }
        if let free = reading.diskFree, free.isFinite {
            let percent = Int((min(1, max(0, free)) * 100).rounded())
            if free < 0.05 {
                lose(40, .storage, "Startup disk almost full", "\(percent) % free; macOS needs room for updates and swap")
            } else if free < 0.10 {
                lose(22, .storage, "Startup disk is filling up", "\(percent) % free")
            } else if free < 0.15 {
                lose(8, .storage, "Startup disk is getting full", "\(percent) % free")
            }
        }
        switch reading.memoryPressure {
        case 4?: lose(35, .memory, "Memory pressure is critical", "Quit an app you don't need")
        case 2?: lose(15, .memory, "Memory pressure is high", "The Mac is compressing memory to keep up")
        default: break
        }
        switch reading.thermal {
        case 3...: lose(30, .heat, "The Mac is very hot", "macOS is slowing it down a lot")
        case 2: lose(15, .heat, "The Mac is running hot", "macOS is slowing it down to cool it")
        default: break
        }
        if let health = reading.batteryHealth, health > 0 {
            if health < 70 {
                lose(20, .battery, "Battery needs service soon", "Holds \(health) % of what it did when new")
            } else if health < 80 {
                lose(12, .battery, "Battery is worn", "Holds \(health) % of what it did when new")
            }
        }
        let days = Int(reading.uptime / 86_400)
        if days >= 30 {
            lose(8, .uptime, "Up for \(days) days", "A restart installs updates and clears leftovers")
        } else if days >= 14 {
            lose(4, .uptime, "Up for \(days) days", "A restart now and then helps")
        }
        found.sort { $0.points != $1.points ? $0.points > $1.points : $0.area.rawValue < $1.area.rawValue }
        return AOMMacHealth(score: max(0, 100 - found.reduce(0) { $0 + $1.points }), findings: found)
    }
}
