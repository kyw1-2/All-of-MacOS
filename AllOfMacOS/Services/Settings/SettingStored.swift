import AOMCore
import Foundation

/// What a saved preference holds, as far as Settings can say it.
enum SettingValue: Hashable {
    case flag(Bool)
    case number(Double)
    case text(String)
    case list(Int)
    /// Something with parts of its own (a theme, a table).
    case other

    init(_ object: Any) {
        switch object {
        case let number as NSNumber:
            self = CFGetTypeID(number) == CFBooleanGetTypeID() ? .flag(number.boolValue) : .number(number.doubleValue)
        case let text as String: self = .text(text)
        case let list as [Any]: self = .list(list.count)
        case let table as [String: Any]: self = .list(table.count)
        default: self = .other
        }
    }

    /// Nothing in it: as good as not saved.
    var isEmpty: Bool { self == .text("") || self == .list(0) }
}

/// 9.4 (U12): one value a row of Settings keeps, and what it is when nobody has
/// chosen. A row that says what it stores can be shown as changed, put back on
/// its own and named in Recent Changes.
struct SettingStored {
    let key: String
    /// nil: anything saved is a choice.
    var usual: SettingValue?
    /// What the row calls each value.
    var names: [SettingValue: String] = [:]
    var percent = false
    var decimals = 1
    /// For a value with parts: whether what is saved is the usual one.
    var isUsual: ((Any) -> Bool)?

    static func flag(_ key: String, _ usual: Bool = false) -> Self { .init(key: key, usual: .flag(usual)) }
    static func number(_ key: String, _ usual: Double, percent: Bool = false, decimals: Int = 0) -> Self {
        .init(key: key, usual: .number(usual), percent: percent, decimals: decimals)
    }
    static func text(_ key: String, _ usual: String, _ names: [(label: String, value: String)] = []) -> Self {
        .init(key: key, usual: .text(usual), names: Dictionary(names.map { (.text($0.value), $0.label) }, uniquingKeysWith: { first, _ in first }))
    }
    /// A list, or anything that isn't there until it is chosen.
    static func any(_ key: String) -> Self { .init(key: key) }

    /// Whether `defaults` holds something else than the usual value.
    func isChanged(in defaults: UserDefaults = .standard) -> Bool {
        guard let object = defaults.object(forKey: key) else { return false }
        if let isUsual { return !isUsual(object) }
        var value = SettingValue(object)
        // `defaults write … -int 1` and older versions saved a switch as a number.
        if case .flag = usual, case .number(let number) = value { value = .flag(number != 0) }
        if case .number(let usual) = usual, case .number(let number) = value { return abs(usual - number) > 0.000_1 }
        guard let usual else { return !value.isEmpty }
        return value != usual
    }

    /// The value in the row's own words; nil for text Settings has no name for.
    func words(_ object: Any?) -> String? {
        guard let value = object.map(SettingValue.init) ?? usual else { return "Not set" }
        if let name = names[value] { return name }
        switch value {
        case .flag(let on): return on ? "On" : "Off"
        case .number(let number):
            if case .flag = usual { return number != 0 ? "On" : "Off" }
            if percent { return "\(Int((number * 100).rounded()))%" }
            return number.rounded() == number ? "\(Int(number))" : String(format: "%.\(max(decimals, 1))f", number)
        case .list(let count): return count == 1 ? "1 item" : "\(count) items"
        case .text, .other: return nil
        }
    }
}

/// The names of what is stored but has no row, and putting values back.
enum SettingDefaults {
    /// "AOMTitleBarSnapGrid" → "Title bar snap grid".
    static func readable(_ key: String) -> String {
        var name = key
        for prefix in ["AOMExtra.", "aom.", "AOM"] where name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)); break }
        if name.hasSuffix(".v1") || name.hasSuffix(".v2") { name = String(name.dropLast(3)) }
        var words: [String] = [], word = ""
        let letters = Array(name)
        for (index, letter) in letters.enumerated() {
            guard letter.isLetter || letter.isNumber else {
                if !word.isEmpty { words.append(word); word = "" }
                continue
            }
            let before = index > 0 ? letters[index - 1] : nil, after = index + 1 < letters.count ? letters[index + 1] : nil
            let begins = letter.isUppercase && (before?.isLowercase == true || before?.isNumber == true
                || before?.isUppercase == true && after?.isLowercase == true)
            if begins, !word.isEmpty { words.append(word); word = "" }
            word.append(letter)
        }
        if !word.isEmpty { words.append(word) }
        let said = words.enumerated().map { index, word in
            word.count > 1 && word.allSatisfy { $0.isUppercase || $0.isNumber } ? word
                : index == 0 ? word.prefix(1).uppercased() + word.dropFirst() : word.lowercased()
        }.joined(separator: " ")
        return said.isEmpty ? key : said
    }

    /// Whether a saved value is a preference: what Reset Preferences clears and
    /// isn't a trace of use, a window's layout or a state of this moment.
    static func isPreference(_ key: String) -> Bool {
        PreferenceResetRegistry.resets(key) && PresetManager.settingsNotBackedUp[key] == nil && !quiet.contains(key)
    }

    /// Where Settings itself was left.
    private static let quiet: Set<String> = ["AOMSettingsLastCategory", "AOMSettingsReturnQuery", "AOMInsightsHoursAsTable"]

    /// Every preference saved now. Only AOM's own values, not the Mac's.
    static func saved(in defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) -> [String: Any] {
        let all = domain.flatMap(defaults.persistentDomain(forName:)) ?? defaults.dictionaryRepresentation()
        return all.filter { isPreference($0.key) }
    }

    /// Back to what each is when nobody has chosen.
    static func putBack(_ stored: [SettingStored], in defaults: UserDefaults = .standard) {
        for one in stored { defaults.removeObject(forKey: one.key) }
    }
}
