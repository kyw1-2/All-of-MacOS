import AOMCore
import Combine
import SwiftUI

/// Which rows of Settings differ from their defaults. It looks once when the
/// window opens and after a change; with the window closed it hears nothing.
@MainActor
final class SettingsChangedModel: ObservableObject {
    /// A preference kept without a row: it belongs to a tool's own page.
    struct Other: Identifiable, Equatable {
        let key: String
        let title: String
        let area: String
        let value: String
        var id: String { key }
    }

    @Published private(set) var rows: Set<String> = []
    @Published private(set) var others: [Other] = []
    /// Grows as a row is put back: the row is made anew and shows what is saved.
    @Published private(set) var turns: [String: Int] = [:]

    private let defaults: UserDefaults
    private let domain: String?
    private var items: [SettingItem] = []
    private var owners: [String: (item: SettingItem, stored: SettingStored)] = [:]
    private var watching: AnyCancellable?

    init(defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier) {
        self.defaults = defaults
        self.domain = domain
    }

    func follow(_ items: [SettingItem]) {
        self.items = items
        owners = [:]
        for item in items { for one in item.stored where owners[one.key] == nil { owners[one.key] = (item, one) } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-settings-changed") { return showSample() }
#endif
        let center = NotificationCenter.default
        watching = center.publisher(for: .aomSettingChanged).merge(with: center.publisher(for: UserDefaults.didChangeNotification))
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        look()
    }

    func rest() { watching = nil }

    func look() {
        let changed = Set(items.filter { item in item.stored.contains { $0.isChanged(in: defaults) } }.map(\.id))
        if changed != rows { rows = changed }
        let left = SettingDefaults.saved(in: defaults, domain: domain).filter { owners[$0.key] == nil && !SettingValue($0.value).isEmpty }
            .map { Other(key: $0.key, title: SettingDefaults.readable($0.key), area: PresetManager.settingArea($0.key),
                         value: SettingStored.any($0.key).words($0.value) ?? "Saved") }
            .sorted { ($0.area, $0.title, $0.key) < ($1.area, $1.title, $1.key) }
        if left != others { others = left }
    }

    /// The row a preference is on, and what the row calls it.
    func owner(of key: String) -> (item: SettingItem, stored: SettingStored)? { owners[key] }

    func putBack(_ item: SettingItem) { change(rows: [item.id]) { SettingDefaults.putBack(item.stored, in: defaults) } }

    func putBack(_ other: Other) { change(rows: []) { defaults.removeObject(forKey: other.key) } }

    /// Whether the value is still the one this change made. 9.6.2: an older
    /// line's arrow said it undid the change, and took later ones with it.
    func isCurrent(_ change: SettingsChange) -> Bool {
        let current = defaults.object(forKey: change.key)
        if change.newOmitted == true { return false }
        return current == nil ? change.new == nil : change.new != nil && SettingsChange.data(current) == change.new
    }

    /// The value one change replaced.
    func undo(_ change: SettingsChange) {
        guard change.canRestore else {
            if !PresetManager.isRunningTests {
                GestureHUD.shared.show(title: "Setting Kept", detail: "The previous value isn't available in history.", kind: .failure)
            }
            return
        }
        self.change(rows: owners[change.key].map { [$0.item.id] } ?? []) {
            if let old = change.oldValue { defaults.set(old, forKey: change.key) } else { defaults.removeObject(forKey: change.key) }
        }
    }

    private func change(rows ids: [String], _ work: () -> Void) {
        SettingsChangeLog.shared.by(.you)
        work()
        SettingsLive.apply()
        for id in ids { turns[id, default: 0] += 1 }
        look()
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    private func showSample() {
        rows = ["captureFormat", "recordingFPS", "titleBarSnap", "typingAutoFix"]
        others = [.init(key: "AOMAudioSample", title: "Audio limiter", area: "Audio", value: "On"),
                  .init(key: "AOMPinnedBorder", title: "Pinned border", area: "Capture", value: "On")]
        func change(_ key: String, _ old: Any?, _ new: Any?, _ minutes: Double, _ author: SettingsChange.Author) -> SettingsChange {
            .init(key: key, at: Date(timeIntervalSinceNow: -minutes * 60), author: author, old: SettingsChange.data(old), new: SettingsChange.data(new))
        }
        SettingsChangeLog.shared.showPreview([
            change("AOMCaptureFormat", "png", "jpeg", 4, .you),
            change("AOMCaptureRecordingFPS", 30, 60, 38, .automation("Lecture")),
            change(TitleBarWindowSnap.enabledKey, nil, true, 1_500, .restore),
        ])
    }
#endif

    func turn(_ id: String) -> String { "\(id)#\(turns[id] ?? 0)" }
}

/// Has the parts of AOM that hold a preference read it again.
@MainActor
enum SettingsLive {
    static func apply() {
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        AOMThemeStore.shared.reload()
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        AppDelegate.current?.appState?.readAccentAgain()
        WindowDimmer.shared.readAgain()
        ConnectionMap.shared.refreshWatching()
        ScratchpadController.shared.refreshEdgeTrigger()
    }
}
