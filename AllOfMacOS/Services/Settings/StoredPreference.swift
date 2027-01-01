import Foundation

/// Keep the original property list value before an edit replaces preferences this version cannot read.
enum StoredPreference {
    static func read<Value: Decodable>(_ type: Value.Type, key: String, in defaults: UserDefaults?) -> Value? {
        guard let defaults, let stored = defaults.object(forKey: key) else { return nil }
        guard let data = stored as? Data, let value = try? JSONDecoder().decode(type, from: data) else {
            preserve(key, in: defaults)
            return nil
        }
        return value
    }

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
