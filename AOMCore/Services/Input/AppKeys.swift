import Foundation

// 9.4: a letter with the right ⌘ brings an app. Pure: which letters an app
// answers to, which app a letter means now, and what the held key does to the
// keys around it.

public enum AppKeys {
    public struct App: Equatable, Sendable {
        public let bundleID: String
        /// As macOS shows it and as its maker wrote it: "카카오톡" and "KakaoTalk".
        public let names: [String]
        public init(bundleID: String, names: [String]) { self.bundleID = bundleID; self.names = names }
    }

    /// The key a Korean consonant is on, on the two-set keyboard.
    static let hangulKeys: [Character: Character] = {
        let pairs = zip("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ", "RRSEEFAQQTTDWWCZXVG")
        return Dictionary(uniqueKeysWithValues: pairs.map { ($0, $1) })
    }()

    /// The letter on the keyboard for the start of a name.
    public static func letter(for name: String) -> Character? {
        guard let first = name.precomposedStringWithCanonicalMapping.first(where: { $0.isLetter }), let scalar = first.unicodeScalars.first else { return nil }
        if let key = hangulKeys[first] { return key }
        if (0xAC00...0xD7A3).contains(scalar.value) {
            let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
            return hangulKeys[initials[Int(scalar.value - 0xAC00) / 588]]
        }
        let plain = String(first).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US")).uppercased()
        return plain.first.flatMap { $0.isASCII && $0.isLetter ? $0 : nil }
    }

    /// Every letter with its apps. A letter given to an app by hand is that
    /// app's alone; the others belong to the running apps by their names.
    public static func table(running: [App], fixed: [Character: String], byName: Bool) -> [Character: [String]] {
        var table: [Character: [String]] = fixed.mapValues { [$0] }
        guard byName else { return table }
        for app in running {
            for letter in Set(app.names.compactMap(letter(for:))) where fixed[letter] == nil {
                table[letter, default: []].append(app.bundleID)
            }
        }
        return table
    }

    public enum Step: Equatable, Sendable {
        case open(String)
        /// The only one, and in front already: out of the way.
        case hide(String)
    }

    /// `recent`: the apps as they were in front, the last one first.
    public static func step(_ apps: [String], front: String?, recent: [String]) -> Step? {
        guard let front, let place = apps.firstIndex(of: front) else {
            return (recent.first(where: apps.contains) ?? apps.first).map(Step.open)
        }
        return apps.count == 1 ? .hide(front) : .open(apps[(place + 1) % apps.count])
    }

    /// Letters and their key codes; the same on every layout that has Latin letters where ABC does.
    public static let codes: [Character: UInt16] = [
        "A": 0, "S": 1, "D": 2, "F": 3, "H": 4, "G": 5, "Z": 6, "X": 7, "C": 8, "V": 9, "B": 11, "Q": 12, "W": 13, "E": 14, "R": 15,
        "Y": 16, "T": 17, "O": 31, "U": 32, "I": 34, "P": 35, "L": 37, "J": 38, "K": 40, "N": 45, "M": 46
    ]
    public static let letters: [UInt16: Character] = Dictionary(uniqueKeysWithValues: codes.map { ($1, $0) })
}

/// The key that is held. The bits tell the two ⌘ and the two ⌥ apart.
public enum AppKeysModifier: String, CaseIterable, Sendable {
    case rightCommand, rightOption

    public var title: String { self == .rightCommand ? "Right Command" : "Right Option" }
    public var symbol: String { self == .rightCommand ? "⌘" : "⌥" }

    private static let shift: UInt64 = 0x20000, control: UInt64 = 0x40000, option: UInt64 = 0x80000, command: UInt64 = 0x100000
    private static let leftCommand: UInt64 = 0x8, rightCommandBit: UInt64 = 0x10, leftOption: UInt64 = 0x20, rightOptionBit: UInt64 = 0x40

    /// It is down, and no other key that changes the meaning of a letter.
    public func isHeldAlone(_ flags: UInt64) -> Bool {
        switch self {
        case .rightCommand:
            return flags & Self.command != 0 && flags & Self.rightCommandBit != 0 && flags & Self.leftCommand == 0
                && flags & (Self.shift | Self.control | Self.option) == 0
        case .rightOption:
            return flags & Self.option != 0 && flags & Self.rightOptionBit != 0 && flags & Self.leftOption == 0
                && flags & (Self.shift | Self.control | Self.command) == 0
        }
    }
}

/// What the held key does to the keys that go by.
public struct AppKeysHold: Equatable, Sendable {
    public enum Answer: Equatable, Sendable {
        case pass
        /// Kept from the app in front.
        case swallow
        case press(UInt16)
    }

    public private(set) var isHeld = false
    /// Held since this time without a letter: how the list knows it is still wanted.
    public private(set) var serial = 0
    private var taken = Set<UInt16>()
    public init() {}

    /// A modifier went down or up. True when the key's state changed.
    public mutating func modifiers(_ flags: UInt64, _ key: AppKeysModifier) -> Bool {
        let now = key.isHeldAlone(flags)
        guard now != isHeld else { return false }
        isHeld = now
        serial += 1
        return true
    }

    public mutating func down(_ code: UInt16, flags: UInt64, isRepeat: Bool, _ key: AppKeysModifier, codes: Set<UInt16>) -> Answer {
        serial += 1
        if isRepeat, taken.contains(code) { return .swallow }
        guard key.isHeldAlone(flags), codes.contains(code) else { taken.remove(code); return .pass }
        taken.insert(code)
        return .press(code)
    }

    public mutating func up(_ code: UInt16) -> Answer { taken.remove(code) == nil ? .pass : .swallow }
}
