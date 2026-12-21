import AOMCore
import Foundation

/// 9.0-f: the saved Quick Keys, local to this Mac like aliases. Unlike an
/// alias, two rows may share a key; both come first when it is typed.
@MainActor
final class LauncherQuickKeyStore: ObservableObject {
    static let shared = LauncherQuickKeyStore()
    private let defaults: UserDefaults?
    @Published private(set) var quickKeys: AOMQuickKeys

    init(defaults: UserDefaults? = nil) {
        let storage: UserDefaults? = defaults ?? ((PresetManager.isRunningTests || PresetManager.isUIPreview) ? nil : .standard)
        self.defaults = storage
        var saved = AOMQuickKeys(keys: storage?.dictionary(forKey: AOMQuickKeys.storageKey) as? [String: String] ?? [:])
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-quick-keys") {
            try? saved.set("cap", for: "capture.area")
            try? saved.set("cap", for: "capture.window")
        }
#endif
        quickKeys = saved
    }

    func key(for itemID: String) -> String? { quickKeys.keys[itemID] }

    func set(_ text: String, for itemID: String) throws {
        var next = quickKeys
        try next.set(text, for: itemID)
        guard next != quickKeys else { return }
        quickKeys = next
        defaults?.set(next.keys, forKey: AOMQuickKeys.storageKey)
    }

    func remove(_ itemID: String) {
        guard quickKeys.keys[itemID] != nil else { return }
        quickKeys.remove(itemID)
        defaults?.set(quickKeys.keys, forKey: AOMQuickKeys.storageKey)
    }
}
