import CoreGraphics
import Foundation

// 9.0-c (AOM 9.0 redesign spec, "메뉴 바"; macOS Tahoe's Control Center
// panels and its Edit Controls gallery): up to three menu bar icons —
// Now (on by default), System and Tools (off by default) — each opening a
// page of one panel. With only Now on, the other two pages are a tap away
// at the top of the same panel, so one icon still reaches everything 8.18
// did. Tools is a grid of tiles a person can resize and reorder. Pure.

public enum AOMPanelPage: String, CaseIterable, Identifiable, Sendable {
    case now, system, tools

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .now: "Now"
        case .system: "System"
        case .tools: "Tools"
        }
    }

    public var symbol: String {
        switch self {
        case .now: "circle.circle"
        case .system: "gauge.with.dots.needle.33percent"
        case .tools: "square.grid.2x2"
        }
    }
}

/// Which pages have their own menu bar icon.
public struct AOMPanelIcons: Equatable, Sendable {
    public static let defaultsKey = "AOMPanelIcons"
    public var separate: Set<AOMPanelPage>

    public init(separate: Set<AOMPanelPage> = []) {
        self.separate = separate.subtracting([.now])
    }

    public static func load(_ defaults: UserDefaults = .standard) -> AOMPanelIcons {
        let raw = defaults.string(forKey: defaultsKey) ?? ""
        return AOMPanelIcons(separate: Set(raw.split(separator: ",").compactMap { AOMPanelPage(rawValue: String($0)) }))
    }

    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(AOMPanelPage.allCases.filter { separate.contains($0) }.map(\.rawValue).joined(separator: ","),
                     forKey: Self.defaultsKey)
    }

    /// The icons in the menu bar, Now first: at most three.
    public var icons: [AOMPanelPage] { AOMPanelPage.allCases.filter { $0 == .now || separate.contains($0) } }

    public func has(_ page: AOMPanelPage) -> Bool { page == .now || separate.contains(page) }
}

/// A tile's footprint on the 4-column grid: 1×1 (76 × 88, a round key with
/// its name and state), 2×1 (160 × 88) or 2×2 (160 × 184).
public enum AOMTileSize: String, CaseIterable, Codable, Sendable {
    case unit, wide, large

    public var columns: Int { self == .unit ? 1 : 2 }
    public var rows: Int { self == .large ? 2 : 1 }

    public var title: String {
        switch self {
        case .unit: "Small"
        case .wide: "Wide"
        case .large: "Large"
        }
    }

    /// The next size in Edit Controls' resize badge.
    public var next: AOMTileSize {
        switch self {
        case .unit: .wide
        case .wide: .large
        case .large: .unit
        }
    }
}

public struct AOMTileSpec: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var size: AOMTileSize

    public init(id: String, size: AOMTileSize) {
        self.id = id
        self.size = size
    }
}

/// 9.4 (U16): the tiles to add, by what they are about.
public enum AOMTileGroup: String, CaseIterable, Sendable {
    case mac = "This Mac", sound = "Sound", capture = "Capture", keeping = "Clips & Files", windows = "Windows"

    public var tiles: [String] {
        switch self {
        case .mac: ["memory", "wifi", "bluetooth", "darkMode", "brightness", "warmth", "keepAwake", "focus", "agentLimits", "lock", "cleaning"]
        case .sound: ["volume", "appAudio", "micMute"]
        case .capture: ["captureArea", "copyText", "recording", "color", "mirror"]
        case .keeping: ["clipboard", "saveCopies", "shelf"]
        case .windows: ["snap"]
        }
    }
}

/// The Tools page's tiles in order, stored as "id:size,id:size".
public struct AOMTileLayout: Equatable, Sendable {
    public static let defaultsKey = "AOMPanelTiles"
    public static let columns = 4

    /// Tiles the gallery offers, in its order.
    public static let available = AOMTileGroup.allCases.flatMap(\.tiles)

    /// 9.10: Memory 2×2 with Drag to Snap and Save Copies beside it, the two
    /// sliders, then round keys: the Mac's own switches, what AOM captures and
    /// keeps, and what runs. Seven stood here before, over an empty page.
    public static let standard = AOMTileLayout(tiles: [
        AOMTileSpec(id: "memory", size: .large), AOMTileSpec(id: "snap", size: .wide), AOMTileSpec(id: "saveCopies", size: .wide),
        AOMTileSpec(id: "volume", size: .wide), AOMTileSpec(id: "brightness", size: .wide),
        AOMTileSpec(id: "wifi", size: .unit), AOMTileSpec(id: "bluetooth", size: .unit),
        AOMTileSpec(id: "darkMode", size: .unit), AOMTileSpec(id: "warmth", size: .unit),
        AOMTileSpec(id: "captureArea", size: .unit), AOMTileSpec(id: "copyText", size: .unit),
        AOMTileSpec(id: "clipboard", size: .unit), AOMTileSpec(id: "shelf", size: .unit),
        AOMTileSpec(id: "focus", size: .unit), AOMTileSpec(id: "keepAwake", size: .unit),
        AOMTileSpec(id: "micMute", size: .unit), AOMTileSpec(id: "appAudio", size: .unit),
    ])

    public var tiles: [AOMTileSpec]

    public init(tiles: [AOMTileSpec]) {
        var seen = Set<String>()
        self.tiles = tiles.filter { Self.available.contains($0.id) && seen.insert($0.id).inserted }
    }

    public var encoded: String { tiles.map { "\($0.id):\($0.size.rawValue)" }.joined(separator: ",") }

    public init(encoded: String) {
        let specs = encoded.split(separator: ",").compactMap { part -> AOMTileSpec? in
            let bits = part.split(separator: ":")
            guard bits.count == 2, let size = AOMTileSize(rawValue: String(bits[1])) else { return nil }
            return AOMTileSpec(id: String(bits[0]), size: size)
        }
        self.init(tiles: specs)
    }

    public static func load(_ defaults: UserDefaults = .standard) -> AOMTileLayout {
        guard let raw = defaults.string(forKey: defaultsKey) else { return standard }
        return AOMTileLayout(encoded: raw)
    }

    public func save(_ defaults: UserDefaults = .standard) { defaults.set(encoded, forKey: Self.defaultsKey) }

    public func contains(_ id: String) -> Bool { tiles.contains { $0.id == id } }

    /// The quick action a tile already is, so the page never offers one twice.
    static let sameAs = ["captureArea": "qa.captureArea", "clipboard": "qa.clipboardHistory", "shelf": "qa.dropShelf",
                         "micMute": "qa.muteMicrophone", "recording": "qa.recordScreen",
                         "copyText": "qa.copyText", "keepAwake": "focus.awake"]

    /// Whether a tile on the page does what the command `id` does.
    public func covers(command id: String) -> Bool { tiles.contains { Self.sameAs[$0.id] == id } }

    public mutating func resize(_ id: String, to size: AOMTileSize) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].size = size
    }

    public mutating func resize(_ id: String) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        tiles[index].size = tiles[index].size.next
    }

    public mutating func remove(_ id: String) { tiles.removeAll { $0.id == id } }

    public mutating func add(_ id: String, size: AOMTileSize = .unit) {
        guard Self.available.contains(id), !contains(id) else { return }
        tiles.append(AOMTileSpec(id: id, size: size))
    }

    /// Moves a tile one place earlier (-1) or later (+1).
    public mutating func move(_ id: String, by offset: Int) {
        guard let index = tiles.firstIndex(where: { $0.id == id }) else { return }
        let target = min(tiles.count - 1, max(0, index + offset))
        guard target != index else { return }
        tiles.insert(tiles.remove(at: index), at: target)
    }

    /// The order in which `id` comes to lie nearest to where it is held, its
    /// middle at `middle`. The others keep their order. It depends on the hand
    /// alone and not on the order there is, so nothing trembles between two.
    public func moving(_ id: String, to middle: CGPoint, unit: CGFloat, height: CGFloat, gap: CGFloat) -> AOMTileLayout {
        guard let from = tiles.firstIndex(where: { $0.id == id }) else { return self }
        let held = tiles[from]
        var best: (distance: CGFloat, layout: AOMTileLayout)?
        for index in tiles.indices {
            var next = self
            next.tiles.remove(at: from)
            next.tiles.insert(held, at: index)
            guard let place = next.placed().first(where: { $0.spec.id == id }) else { continue }
            let frame = Self.frame(column: place.column, row: place.row, size: held.size, unit: unit, height: height, gap: gap)
            let distance = hypot(frame.midX - middle.x, frame.midY - middle.y)
            if best.map({ distance < $0.distance - 0.5 }) ?? true { best = (distance, next) }
        }
        return best?.layout ?? self
    }

    /// Each tile's cell (column, row) on the 4-column grid, first fit in
    /// reading order, so a 2×2 never leaves its round keys stranded.
    public func placed() -> [(spec: AOMTileSpec, column: Int, row: Int)] {
        var taken = Set<[Int]>()
        var result: [(AOMTileSpec, Int, Int)] = []
        for spec in tiles {
            var row = 0
            search: while true {
                for column in 0...(Self.columns - spec.size.columns) {
                    let cells = (0..<spec.size.rows).flatMap { r in (0..<spec.size.columns).map { [column + $0, row + r] } }
                    if cells.allSatisfy({ !taken.contains($0) }) {
                        cells.forEach { taken.insert($0) }
                        result.append((spec, column, row))
                        break search
                    }
                }
                row += 1
            }
        }
        return result
    }

    /// Rows the grid takes.
    public var rowCount: Int { placed().map { $0.row + $0.spec.size.rows }.max() ?? 0 }

    /// A tile's frame for a unit's width, a row's height and the gap (4 × 76 +
    /// 3 × 8 = 328 wide).
    public static func frame(column: Int, row: Int, size: AOMTileSize, unit: CGFloat, height: CGFloat, gap: CGFloat) -> CGRect {
        CGRect(x: CGFloat(column) * (unit + gap), y: CGFloat(row) * (height + gap),
               width: CGFloat(size.columns) * unit + CGFloat(size.columns - 1) * gap,
               height: CGFloat(size.rows) * height + CGFloat(size.rows - 1) * gap)
    }
}
