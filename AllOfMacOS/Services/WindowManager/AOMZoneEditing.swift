import AOMCore
import Foundation

/// A snap zone as the zone editor changes it (9.4).
extension CustomSnapZone {
    /// Where the window goes, as a share of the display.
    var target: CGRect {
        get { CGRect(x: targetX, y: targetY, width: targetWidth, height: targetHeight) }
        set { (targetX, targetY, targetWidth, targetHeight) = Self.kept(newValue) }
    }

    /// Where the window is let go.
    var drop: CGRect {
        get { CGRect(x: hotX, y: hotY, width: hotWidth, height: hotHeight) }
        set { (hotX, hotY, hotWidth, hotHeight) = Self.kept(newValue) }
    }

    /// Inside the display and no smaller than a zone may be, whatever the
    /// arithmetic of a drag left behind.
    private static func kept(_ rect: CGRect) -> (Double, Double, Double, Double) {
        let least = AOMZoneGrid.smallest
        let width = min(1, max(least, rect.width)), height = min(1, max(least, rect.height))
        return (min(max(0, rect.minX), 1 - width), min(max(0, rect.minY), 1 - height), width, height)
    }

    /// A place's own name, or its size where it has none.
    static func name(for target: CGRect) -> String {
        Layout.allCases.first { $0 != .nextDisplay && AOMZoneGrid.isSame($0.zone().target, target) }?.rawValue
            ?? sizeText(target)
    }

    static func sizeText(_ rect: CGRect) -> String { "\(Int((rect.width * 100).rounded())) × \(Int((rect.height * 100).rounded()))%" }

    /// Under its name in the list: its size, unless that is its name, and that
    /// it is off.
    var line: String { [name == Self.sizeText(target) ? nil : Self.sizeText(target), isEnabled ? nil : "Off"].compactMap { $0 }.joined(separator: " · ") }

    /// The zone somewhere else. A name and a drop area AOM gave follow; the
    /// person's own stay.
    func moved(to target: CGRect) -> CustomSnapZone {
        var zone = self
        zone.target = target
        if name == Self.name(for: self.target) { zone.name = Self.name(for: zone.target) }
        if AOMZoneGrid.isSame(drop, AOMZoneGrid.drop(for: self.target)) { zone.drop = AOMZoneGrid.drop(for: zone.target) }
        return zone
    }

    static func made(_ target: CGRect, display: String = "pointer") -> CustomSnapZone {
        var zone = CustomSnapZone(name: name(for: target))
        zone.target = target
        zone.drop = AOMZoneGrid.drop(for: target)
        zone.targetDisplay = display
        return zone
    }

    /// One zone made two. The first keeps what it was, its own drop area too,
    /// unless that lies over the second.
    func divided(at point: CGPoint, isUpright: Bool) -> (CustomSnapZone, CustomSnapZone)? {
        guard let (one, two) = AOMZoneGrid.split(target, at: point, isUpright: isUpright) else { return nil }
        let second = Self.made(two, display: targetDisplay)
        var first = moved(to: one)
        first.name = name == Self.name(for: target) || Layout(rawValue: name) != nil ? Self.name(for: one) : name
        if AOMZoneGrid.overlap(first.drop, second.drop) { first.drop = AOMZoneGrid.drop(for: one) }
        return (first, second)
    }

    /// A zone as AOM ships it, dropped at the edge of the display.
    var isEdgeZone: Bool {
        Layout.allCases.contains { layout in
            let stock = layout.zone()
            return stock.targetDisplay == targetDisplay && AOMZoneGrid.isSame(stock.target, target) && AOMZoneGrid.isSame(stock.drop, drop)
        }
    }

    /// Which zones answer a drag: the ones at the display's edges, the
    /// person's own, or both.
    enum Kind: String, CaseIterable, Identifiable {
        case edges = "Edges", own = "My Zones", both = "Both"
        var id: String { rawValue }

        func takes(_ zone: CustomSnapZone) -> Bool {
            switch self {
            case .edges: zone.isEdgeZone
            case .own: !zone.isEdgeZone
            case .both: true
            }
        }

        /// The choice the zones already are, if they are one.
        static func of(_ zones: [CustomSnapZone]) -> Kind? {
            let on = zones.filter(\.isEnabled)
            guard !on.isEmpty else { return nil }
            let edges = on.contains(where: \.isEdgeZone), own = on.contains { !$0.isEdgeZone }
            return edges && own ? .both : edges ? .edges : .own
        }

        /// The list with the others off. Nothing leaves it: a kind the list has
        /// none of begins with halves at the edges, or two columns.
        func chosen(in zones: [CustomSnapZone], most: Int) -> [CustomSnapZone] {
            var result = zones
            if self != .own, !zones.contains(where: \.isEdgeZone) {
                result += Collection.essentials.layouts.map { $0.zone() }
            }
            if self != .edges, !zones.contains(where: { !$0.isEdgeZone }) {
                result += [CustomSnapZone.made(CGRect(x: 0, y: 0, width: 0.5, height: 1)), .made(CGRect(x: 0.5, y: 0, width: 0.5, height: 1))]
            }
            guard result.count <= most else { return zones }
            for index in result.indices { result[index].isEnabled = takes(result[index]) }
            return result
        }
    }

    /// How near a border between two drop areas counts as both, in points.
    static let borderReach: CGFloat = 16

    /// Two zones as one, for a window let go on the line between their drop
    /// areas: the first with room for both. The stock sets have none that meet.
    static func between(_ zones: [CustomSnapZone], x: Double, y: Double, reach: CGSize) -> (zone: CustomSnapZone, other: UUID)? {
        let near = zones.filter { $0.isEnabled && $0.drop.insetBy(dx: -reach.width, dy: -reach.height).contains(CGPoint(x: x, y: y)) }
        for (index, first) in near.enumerated() {
            for second in near.dropFirst(index + 1) where first.targetDisplay == second.targetDisplay && !AOMZoneGrid.overlap(first.drop, second.drop) {
                guard let both = AOMZoneGrid.joined(first.target, second.target) else { continue }
                var zone = first
                zone.name = "\(first.name) + \(second.name)"
                zone.target = both
                return (zone, second.id)
            }
        }
        return nil
    }
}
