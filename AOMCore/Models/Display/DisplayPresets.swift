import Foundation

// 8.11 (spec U-01): Display Presets — save each connected display's mode
// (and, if asked, its brightness) under a name and put them back later.
// Values only: CoreGraphics invalidates mode handles after a change, so a
// preset is matched against the modes on offer when it is applied.

/// A display mode as a value.
public struct DisplayModeFingerprint: Codable, Hashable, Sendable {
    public var pointWidth: Int
    public var pointHeight: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var refreshRate: Double

    public init(pointWidth: Int, pointHeight: Int, pixelWidth: Int, pixelHeight: Int, refreshRate: Double) {
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
    }

    public var isHiDPI: Bool { pixelWidth > pointWidth }

    /// "1512 × 982, 120 Hz".
    public var label: String {
        let rate = refreshRate > 0 ? ", \(Int(refreshRate.rounded())) Hz" : ""
        return "\(pointWidth) × \(pointHeight)\(rate)"
    }

    public func matches(_ other: DisplayModeFingerprint, refreshTolerance: Double = 0.005) -> Bool {
        pointWidth == other.pointWidth && pointHeight == other.pointHeight
            && pixelWidth == other.pixelWidth && pixelHeight == other.pixelHeight
            && abs(refreshRate - other.refreshRate) < refreshTolerance
    }

    /// Pure: from strict to forgiving — the exact mode; the same point and
    /// pixel size at the nearest refresh; the same point size and HiDPI class
    /// at the nearest refresh; otherwise nil.
    public static func bestMatch(for wanted: DisplayModeFingerprint, in candidates: [DisplayModeFingerprint]) -> DisplayModeFingerprint? {
        if let exact = candidates.first(where: { $0.matches(wanted) }) { return exact }
        func nearest(_ pool: [DisplayModeFingerprint]) -> DisplayModeFingerprint? {
            pool.min { abs($0.refreshRate - wanted.refreshRate) < abs($1.refreshRate - wanted.refreshRate) }
        }
        let sameBacking = candidates.filter {
            $0.pointWidth == wanted.pointWidth && $0.pointHeight == wanted.pointHeight
                && $0.pixelWidth == wanted.pixelWidth && $0.pixelHeight == wanted.pixelHeight
        }
        if let match = nearest(sameBacking) { return match }
        return nearest(candidates.filter {
            $0.pointWidth == wanted.pointWidth && $0.pointHeight == wanted.pointHeight && $0.isHiDPI == wanted.isHiDPI
        })
    }
}

public struct DisplayPresetEntry: Codable, Equatable, Sendable {
    public var name: String
    public var mode: DisplayModeFingerprint
    /// 0…1, or nil when the preset leaves brightness alone.
    public var brightness: Double?

    public init(name: String, mode: DisplayModeFingerprint, brightness: Double? = nil) {
        self.name = name
        self.mode = mode
        self.brightness = brightness.map { min(1, max(0, $0)) }
    }
}

public struct DisplayPreset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Keyed by the display's UUID, which survives a reconnect (an ID doesn't).
    public var displays: [String: DisplayPresetEntry]
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), name: String, displays: [String: DisplayPresetEntry],
                createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.displays = displays
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The saved presets, as `display-presets.json`.
public struct DisplayPresetGallery: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let limit = 32
    public var schemaVersion: Int
    public var presets: [DisplayPreset]

    public init(presets: [DisplayPreset] = []) {
        schemaVersion = Self.currentSchemaVersion
        self.presets = presets
    }

    public enum GalleryError: Error, Equatable { case nameEmpty, full, unsupportedSchema(Int), nothingToSave }

    public func preset(named name: String) -> DisplayPreset? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return presets.first { $0.trimmedName.lowercased() == key }
    }

    /// Creates, or replaces by name (case and spaces ignored) keeping the id
    /// and creation date.
    @discardableResult
    public mutating func upsert(name: String, displays: [String: DisplayPresetEntry], now: Date = Date()) throws -> UUID {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw GalleryError.nameEmpty }
        guard !displays.isEmpty else { throw GalleryError.nothingToSave }
        if let index = presets.firstIndex(where: { $0.trimmedName.lowercased() == clean.lowercased() }) {
            presets[index].name = clean
            presets[index].displays = displays
            presets[index].updatedAt = now
            return presets[index].id
        }
        guard presets.count < Self.limit else { throw GalleryError.full }
        let preset = DisplayPreset(name: clean, displays: displays, createdAt: now, updatedAt: now)
        presets.append(preset)
        return preset.id
    }

    @discardableResult
    public mutating func remove(id: UUID) -> Bool {
        let before = presets.count
        presets.removeAll { $0.id == id }
        return presets.count != before
    }

    /// No file is an empty gallery; a damaged file throws and is left alone.
    public static func load(from url: URL) throws -> DisplayPresetGallery {
        guard FileManager.default.fileExists(atPath: url.path) else { return DisplayPresetGallery() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(DisplayPresetGallery.self, from: Data(contentsOf: url))
        guard decoded.schemaVersion == currentSchemaVersion else { throw GalleryError.unsupportedSchema(decoded.schemaVersion) }
        return decoded
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

public struct DisplayPresetPlan: Equatable, Sendable {
    public struct Update: Equatable, Sendable {
        public var uuid: String
        public var name: String
        /// A missing resolution doesn't prevent a brightness-only restore.
        public var mode: DisplayModeFingerprint?
        public var brightness: Double?
    }

    public enum Issue: Equatable, Sendable {
        case disconnected(name: String)
        case modeUnavailable(name: String)
    }

    public var updates: [Update]
    /// Connected displays the preset doesn't name: they are left alone.
    public var untouched: [String]
    public var issues: [Issue]

    public var canApply: Bool { !updates.isEmpty }

    /// "1 display not connected, skipped" — partial application is said.
    public var issueSummary: String? {
        guard !issues.isEmpty else { return nil }
        let gone = issues.filter { if case .disconnected = $0 { return true } else { return false } }.count
        let modes = issues.count - gone
        var parts: [String] = []
        if gone > 0 { parts.append(gone == 1 ? "1 display isn’t connected" : "\(gone) displays aren’t connected") }
        if modes > 0 { parts.append(modes == 1 ? "1 mode isn’t offered now" : "\(modes) modes aren’t offered now") }
        return parts.joined(separator: "; ") + ", skipped"
    }
}

public enum DisplayPresetPlanner {
    /// Pure: what applying the preset would change, without touching hardware.
    /// - Parameter available: display UUID → modes offered now (a UUID
    ///   missing here is connected but its modes weren't read: trusted).
    public static func plan(_ preset: DisplayPreset, connected: [String],
                            available: [String: [DisplayModeFingerprint]] = [:]) -> DisplayPresetPlan {
        var updates: [DisplayPresetPlan.Update] = []
        var issues: [DisplayPresetPlan.Issue] = []
        let live = Set(connected)
        for uuid in preset.displays.keys.sorted() {
            guard let entry = preset.displays[uuid] else { continue }
            guard live.contains(uuid) else { issues.append(.disconnected(name: entry.name)); continue }
            var mode: DisplayModeFingerprint? = entry.mode
            if let modes = available[uuid], !modes.isEmpty {
                mode = DisplayModeFingerprint.bestMatch(for: entry.mode, in: modes)
                if mode == nil { issues.append(.modeUnavailable(name: entry.name)) }
            }
            guard mode != nil || entry.brightness != nil else { continue }
            updates.append(.init(uuid: uuid, name: entry.name, mode: mode, brightness: entry.brightness))
        }
        let untouched = connected.filter { preset.displays[$0] == nil }.sorted()
        return DisplayPresetPlan(updates: updates, untouched: untouched, issues: issues)
    }
}
