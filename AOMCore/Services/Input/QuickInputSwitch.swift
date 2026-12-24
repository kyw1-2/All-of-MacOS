import Foundation

// 9.4: Caps Lock as a 한/영 key that answers at once. macOS waits to see
// whether Caps Lock is tapped (switch) or held (capitals), and the switch
// itself takes a few hundredths of a second more; letters typed meanwhile land
// in the old language. AOM turns the key into one macOS has no use for, starts
// the switch as it goes down and holds what is typed until the switch is done.
// Pure: what waits, in which order it goes on, and what a press means.

/// The keys that wait for a switch of input source. `Key` is the event itself;
/// tests use letters.
public struct QuickInputSwitch<Key> {
    private enum Item { case key(Key), press }

    /// The switch under way, by number, so that late news of an earlier one is told apart.
    public private(set) var running: Int?
    private var serial = 0
    /// What came since the switch began, in order; a press among it is the next switch.
    private var waiting: [Item] = []

    public init() {}

    /// Nothing waits and no switch is under way: a key passes as if AOM weren't there.
    public var isIdle: Bool { running == nil && waiting.isEmpty }

    /// The switch key went down: the number of the switch to start now, or nil
    /// when it has its turn after what waits.
    public mutating func press() -> Int? {
        guard isIdle else { waiting.append(.press); return nil }
        return begin()
    }

    private mutating func begin() -> Int {
        serial += 1
        running = serial
        return serial
    }

    /// True: the key waits, and must not go on now.
    public mutating func holds(_ key: @autoclosure () -> Key) -> Bool {
        guard !isIdle else { return false }
        waiting.append(.key(key()))
        return true
    }

    /// The source changed, or it is no use waiting longer: `drain` gives out
    /// what waited. False: news of a switch that is over.
    @discardableResult
    public mutating func settled(_ number: Int) -> Bool {
        guard running == number else { return false }
        running = nil
        return true
    }

    /// The keys that may go on now, in order, and the switch that follows
    /// them if the switch key was pressed again.
    public mutating func drain() -> (keys: [Key], start: Int?) {
        guard running == nil else { return ([], nil) }
        var keys: [Key] = []
        while !waiting.isEmpty {
            switch waiting.removeFirst() {
            case .key(let key): keys.append(key)
            case .press: return (keys, begin())
            }
        }
        return (keys, nil)
    }

    /// Everything that still waits, for the moment the tap goes away.
    public mutating func giveUp() -> [Key] {
        let keys = waiting.compactMap { item -> Key? in if case .key(let key) = item { key } else { nil } }
        waiting = []
        running = nil
        return keys
    }
}

public enum QuickInputSwitchPolicy {
    /// How long typing waits for macOS at most. Measured by others on macOS 27: 0.02 to 0.13 s.
    public static let patience: TimeInterval = 0.3
    /// How often the input source is looked at while a switch is under way.
    public static let lookInterval: TimeInterval = 0.005
    /// The app in front hears of the new source about when AOM does; its keys wait this much more.
    public static let grace: TimeInterval = 0.012
    /// Held this long, the key is Caps Lock.
    public static let holdForCapsLock: TimeInterval = 0.5

    /// F19 on the HID page and as a virtual key. F18 is the Hyper key's.
    public static let hidUsage: UInt32 = 0x6E
    public static let keyCode: UInt16 = 80

    public enum Press: Equatable, Sendable {
        case switchSource
        /// Capitals are on: the key puts them out, as Caps Lock does.
        case capsLockOff
        /// The key repeats while it is held.
        case nothing
    }

    public static func press(isRepeat: Bool, capsLockIsOn: Bool) -> Press {
        isRepeat ? .nothing : capsLockIsOn ? .capsLockOff : .switchSource
    }

    /// Held for capitals: capitals are Latin, so the source goes back to it if
    /// the press had just left it.
    public static func returnsToLatin(currentIsLatin: Bool) -> Bool { !currentIsLatin }

    public enum Trouble: Equatable, Sendable {
        /// Only one source is turned on in System Settings.
        case oneSource
        /// The Hyper key has the same key.
        case hyperKey
        case accessibility
    }

    /// Why the key can't switch, the first thing to settle first.
    public static func trouble(sources: Int, source: UInt32, hyperSource: UInt32?, trusted: Bool) -> Trouble? {
        if sources < 2 { return .oneSource }
        if hyperSource == source { return .hyperKey }
        return trusted ? nil : .accessibility
    }

    /// The source to change to when macOS's own shortcut for it is off: the
    /// last one used before this, else the next in the list.
    public static func other(than current: String?, last: String?, in sources: [String]) -> String? {
        if let last, last != current, sources.contains(last) { return last }
        guard let index = sources.firstIndex(where: { $0 == current }) else { return sources.first }
        return sources.count > 1 ? sources[(index + 1) % sources.count] : nil
    }
}
