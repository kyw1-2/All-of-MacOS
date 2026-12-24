import Foundation

// 9.4: where sound goes when a speaker or headphones come and go, in the order
// the user put them. Pure: what counts as the user's own pick, and where the
// sound belongs. macOS moves the sound by itself for a moment after something
// connects or leaves; what changes later is someone's choice, and stays.

public struct SoundOutputOrder: Equatable, Sendable {
    public struct Output: Equatable, Sendable {
        public let uid: String
        /// A room or a HomePod: it is there only while it was chosen.
        public let isAirPlay: Bool
        public init(uid: String, isAirPlay: Bool = false) { self.uid = uid; self.isAirPlay = isAirPlay }
    }

    /// Changes this long after a device came or went are macOS's own.
    public static let settling: TimeInterval = 3
    /// macOS has made up its mind by then.
    public static let patience: TimeInterval = 1

    /// Chosen by hand: the sound stays there until it leaves, or something
    /// higher in the order is put on.
    public private(set) var picked: String?
    private var connected: Set<String>
    private var current: String?
    private var settlesAt: TimeInterval = -.infinity

    /// What plays now was the user's business before AOM looked: nothing moves
    /// at launch, or when this is turned on.
    public init(outputs: [Output], current: String?) {
        connected = Set(outputs.map(\.uid))
        self.current = current
        picked = current
    }

    /// Something connected or left, or the sound moved. `byAOM`: it moved
    /// because of `wanted`; `inAOM`: someone chose it in AOM.
    /// Returns whether something came or went.
    @discardableResult
    public mutating func changed(outputs: [Output], current now: String?, order: [String], byAOM: Bool = false,
                                 inAOM: Bool = false, at time: TimeInterval) -> Bool {
        let present = Set(outputs.map(\.uid))
        let came = present.subtracting(connected), left = connected.subtracting(present)
        let before = current, isSettling = time < settlesAt || !came.isEmpty || !left.isEmpty
        connected = present
        current = now
        if !came.isEmpty || !left.isEmpty { settlesAt = time + Self.settling }
        if let held = picked {
            let rank = order.firstIndex(of: held) ?? order.count
            if left.contains(held) || came.contains(where: { (order.firstIndex(of: $0) ?? order.count) < rank }) { picked = nil }
        }
        if let now, now != before, !byAOM {
            let isAirPlay = outputs.first { $0.uid == now }?.isAirPlay ?? false
            if inAOM || isAirPlay || !isSettling { picked = now }
        }
        return !came.isEmpty || !left.isEmpty
    }

    /// Where the sound belongs, nil where it is already or nothing better is there.
    public func wanted(order: [String], never: Set<String>) -> String? {
        let best = picked ?? order.first { connected.contains($0) && !never.contains($0) }
        return best == current ? nil : best
    }

    /// Where a device not seen before goes: at the end, so it takes the sound
    /// only when nothing else is there.
    public static func adding(_ found: [String], to order: [String]) -> [String] {
        order + found.filter { !order.contains($0) }
    }

    /// The first order, before anyone changed it: what is worn, what was
    /// plugged in for sound, the Mac's own, and screens last.
    public enum Kind: Int, Comparable, Sendable {
        case worn, plugged, builtIn, other, screen
        public static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }

    public static func firstOrder(_ found: [(uid: String, kind: Kind)]) -> [String] {
        found.enumerated().sorted { ($0.element.kind, $0.offset) < ($1.element.kind, $1.offset) }.map(\.element.uid)
    }
}
