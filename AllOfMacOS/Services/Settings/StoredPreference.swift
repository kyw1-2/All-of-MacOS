import Foundation

/// Keep the original property list value before an edit replaces preferences this version cannot read.
enum StoredPreference {
    static func preserve(_ key: String, in defaults: UserDefaults) {
        guard let old = defaults.object(forKey: key) as? NSObject else { return }
        var index = 1
        var name = key + ".unreadable"
        while let previous = defaults.object(forKey: name) {
            if old.isEqual(previous) { return }
            index += 1
            name = key + ".unreadable.\(index)"
        }
        defaults.set(old, forKey: name)
    }
}
