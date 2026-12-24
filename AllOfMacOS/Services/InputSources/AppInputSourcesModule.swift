import AOMCore
import AppKit
import Carbon
import OSLog

/// Per-app input sources (Input Source Pro parity, 3.4): Terminal types in
/// English, KakaoTalk in Korean, and so on. When an app becomes active, AOM
/// selects the input source its rule names, or (with Remember on) the one
/// that app used last. It reacts only to app activation (no polling, no
/// event tap) and never reads what is typed.
///
/// Preferences (all reset by Settings › Advanced › Reset Preferences):
/// `AOMInputSourcesEnabled`, `AOMInputSourcesRules`, `AOMInputSourcesRemember`,
/// `AOMInputSourcesFallback`, `AOMInputSourcesMemory`.
struct AppInputSourcesRule: Codable, Equatable, Identifiable, Hashable {
    var bundleID: String
    var appName: String
    var inputSourceID: String
    var id: String { bundleID }
}

enum AppInputSourcesPolicy {
    /// Which input source to select for the app that just became active, or
    /// nil to leave the current one. A rule wins; then, with Remember on,
    /// the source the app used last; then the fallback for other apps.
    /// A target that is already selected, or no longer enabled, gives nil.
    static func target(for bundleID: String?, rules: [AppInputSourcesRule], memory: [String: String],
                       remembers: Bool, fallback: String?, current: String?, enabled: Set<String>) -> String? {
        guard let wanted = wanted(for: bundleID, rules: rules, memory: memory, remembers: remembers,
                                  fallback: fallback, enabled: enabled),
              wanted != current else { return nil }
        return wanted
    }

    /// 7.40.2: the source the app should type in, whether or not it is
    /// selected already. The activation keeps checking against this, so an
    /// app that comes forward already in its source is still held to it when
    /// something switches it away a moment later.
    static func wanted(for bundleID: String?, rules: [AppInputSourcesRule], memory: [String: String],
                       remembers: Bool, fallback: String?, enabled: Set<String>) -> String? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        let wanted: String?
        if let rule = rules.first(where: { $0.bundleID == bundleID }) {
            wanted = rule.inputSourceID
        } else if remembers, let remembered = memory[bundleID] {
            wanted = remembered
        } else {
            wanted = fallback
        }
        guard let wanted, !wanted.isEmpty, enabled.contains(wanted) else { return nil }
        return wanted
    }

    /// 7.40.2: when the activation checks again (seconds after it began).
    /// One check at 0.2 s missed a source that changed later, and was never
    /// made when the first switch failed or wasn't needed.
    static let checkDelays: [TimeInterval] = [0.15, 0.4, 0.9, 1.6]

    /// The memory after the app that is being left used `source`: only apps
    /// without a rule are remembered, at most `limit` apps (oldest dropped).
    /// 9.2 (re-review 07-19): an app among the newer half that used the same
    /// source stays where it is, so going back and forth writes nothing.
    static func remembering(_ source: String?, for bundleID: String?, in memory: [String: String],
                            order: [String], rules: [AppInputSourcesRule], limit: Int = 200) -> (memory: [String: String], order: [String]) {
        guard let source, !source.isEmpty, let bundleID, !bundleID.isEmpty,
              !rules.contains(where: { $0.bundleID == bundleID }) else { return (memory, order) }
        if memory[bundleID] == source, order.suffix(max(1, limit / 2)).contains(bundleID) { return (memory, order) }
        var memory = memory
        var order = order.filter { $0 != bundleID }
        memory[bundleID] = source
        order.append(bundleID)
        while order.count > limit, let oldest = order.first {
            order.removeFirst()
            memory.removeValue(forKey: oldest)
        }
        return (memory, order)
    }
}

/// Reads and writes the preferences; injectable for tests.
struct AppInputSourcesSettings {
    static let enabledKey = "AOMInputSourcesEnabled"
    static let rulesKey = "AOMInputSourcesRules"
    static let rememberKey = "AOMInputSourcesRemember"
    static let fallbackKey = "AOMInputSourcesFallback"
    static let memoryKey = "AOMInputSourcesMemory"
    static let memoryOrderKey = "AOMInputSourcesMemoryOrder"

    var defaults: UserDefaults = .standard

    var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }
    var remembers: Bool {
        get { defaults.bool(forKey: Self.rememberKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.rememberKey) }
    }
    var fallback: String? {
        get { defaults.string(forKey: Self.fallbackKey).flatMap { $0.isEmpty ? nil : $0 } }
        nonmutating set { defaults.set(newValue ?? "", forKey: Self.fallbackKey) }
    }
    var rules: [AppInputSourcesRule] {
        get {
            // Read twice at each change of app: decoded once, until they are
            // stored anew (9.2, re-review 07-19).
            guard let stored = defaults.data(forKey: Self.rulesKey) else { return [] }
            if let read = Self.lastRead.value, read.stored == stored { return read.rules }
            guard let decoded = try? JSONDecoder().decode([AppInputSourcesRule].self, from: stored) else { return [] }
            var seen = Set<String>()
            let rules = decoded.filter { seen.insert($0.bundleID).inserted }
            Self.lastRead.value = (stored, rules)
            return rules
        }
        nonmutating set { defaults.setEncoded(newValue, forKey: Self.rulesKey) }
    }
    private static let lastRead = AOMLocked<(stored: Data, rules: [AppInputSourcesRule])?>(nil)
    var memory: [String: String] {
        get { defaults.dictionary(forKey: Self.memoryKey) as? [String: String] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Self.memoryKey) }
    }
    var memoryOrder: [String] {
        get { defaults.stringArray(forKey: Self.memoryOrderKey) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Self.memoryOrderKey) }
    }
}

/// The running switcher: one NSWorkspace activation observer while it is on,
/// nothing at all while it is off.
@MainActor
final class AppInputSources: ObservableObject {
    static let shared = AppInputSources()

    @Published private(set) var lastSwitch: (app: String, source: String)?
    private var observer: NSObjectProtocol?
    private var activeBundleID: String?
    private var activeSource: String?
    private var changeToken: UUID?
    private var activationID = UUID()
    /// 7.40.2: the source the current activation holds the app to, and when
    /// the person last switched away from it themself (that always wins).
    private var holding: (target: String, since: Date)?
    private var userSwitchedAt: Date?
    /// 9.3.1: the source as AOM last read it. macOS tells of a change a moment
    /// after it, so another one means a change that nobody has judged yet.
    private var lastRead: String?
    private let settings = AppInputSourcesSettings()
    private let log = AOMApp.log("InputSources")

    var isRunning: Bool { observer != nil }

    /// Starts or stops observing to match the switch.
    func refresh() {
        // 7.3: the Input Sources module switch wins over the setting.
        if settings.isEnabled, AOMModuleSwitches.shared.isOn(.inputSources) { begin() } else { end() }
    }

    private func begin() {
        guard observer == nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        activeBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        activeSource = InputSources.currentID()
        changeToken = InputSourceChangeHub.shared.subscribe { [weak self] in
            self?.sourceDidChange()
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.appDidActivate(app) }
        }
    }

    func stop() { end() }

    private func end() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        if let changeToken { InputSourceChangeHub.shared.unsubscribe(changeToken) }
        changeToken = nil
        observer = nil
        activeBundleID = nil
        activeSource = nil
        holding = nil
        userSwitchedAt = nil
        activationID = UUID()
    }

    /// The selected source changed (anyone's switch, AOM's included).
    private func sourceDidChange() {
        // 7.40.2: the launcher's English while its panel is open is not the
        // app's own source: it is neither remembered for the app nor taken
        // for the person switching away from the rule.
        guard !PaletteInputSource.isHolding else { return }
        guard activeBundleID == NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              mayAct(in: activeBundleID) else { return }
        let now = InputSources.currentID()
        if let holding, now != holding.target,
           AppInputSourcesPolicy.isPersonsSwitch(
               sinceKey: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown),
               sinceFlags: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged),
               sinceHoldBegan: Date().timeIntervalSince(holding.since)) {
            userSwitchedAt = Date()
            log.debug("person switched away from \(holding.target, privacy: .public)")
        }
        activeSource = now
        lastRead = now
    }

    private func appDidActivate(_ app: NSRunningApplication?) {
        let bundleID = app?.bundleIdentifier
        let current = InputSources.currentID()
        // macOS may already have restored the new document's input source.
        // Keep the last source observed while the previous app was in front.
        if settings.remembers, let previous = activeBundleID, previous != bundleID, previous != Bundle.main.bundleIdentifier {
            let memory = settings.memory, order = settings.memoryOrder
            let next = AppInputSourcesPolicy.remembering(activeSource, for: previous, in: memory, order: order, rules: settings.rules)
            if next.memory != memory { settings.memory = next.memory }
            if next.order != order { settings.memoryOrder = next.order }
        }
        activeBundleID = bundleID
        activeSource = current
        let activation = UUID()
        activationID = activation
        guard mayAct(in: bundleID), let wanted = wanted(for: bundleID) else { holding = nil; return }
        hold(bundleID, to: wanted, appName: app?.localizedName, activation: activation)
    }

    /// 7.40.2: selects `target` for the app in front and keeps checking for
    /// a moment that it stays selected. macOS can restore a document's own
    /// source right after activation (Keyboard › "Automatically switch to a
    /// document's input source") and a first switch can fail; before, the one
    /// later check ran only after a first switch that succeeded, and a
    /// modifier merely let go (⌘ after ⌘Tab or a hotkey) cancelled it. Now
    /// only a switch the person makes themself (a key with the change, see
    /// `isPersonsSwitch`) ends the hold.
    private func hold(_ bundleID: String?, to target: String, appName: String?, activation: UUID) {
        let began = Date()
        holding = (target, began)
        if InputSources.currentID() != target {
            if let chosen = InputSources.select(target) {
                activeSource = chosen.id
                lastSwitch = (appName ?? bundleID ?? "", chosen.name)
            } else {
                log.error("select failed for \(bundleID ?? "?", privacy: .public) → \(target, privacy: .public); retrying")
            }
        }
        lastRead = InputSources.currentID()
        for delay in AppInputSourcesPolicy.checkDelays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.check(bundleID, target: target, began: began, activation: activation) }
            }
        }
    }

    private func check(_ bundleID: String?, target: String, began: Date, activation: UUID) {
        guard isRunning, activationID == activation, mayAct(in: bundleID),
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID,
              !PaletteInputSource.isHolding else { return }
        let current = InputSources.currentID()
        guard current != target else { return }
        // 9.3.1: 한/영 pressed a moment ago, of which macOS hasn't told yet, was
        // taken for macOS's own switch and undone: just after changing the app
        // the key sometimes did nothing.
        if current != lastRead { sourceDidChange() }
        guard (userSwitchedAt ?? .distantPast) < began else { return }
        log.info("\(bundleID ?? "?", privacy: .public) was on \(current ?? "?", privacy: .public); selecting \(target, privacy: .public) again")
        if let chosen = InputSources.select(target) { activeSource = chosen.id }
        lastRead = InputSources.currentID()
    }

    /// 7.40.2: the launcher closed after an action and left its English in
    /// place (it gives the earlier source back only on a plain cancel). An
    /// app opened from it that was already in front gets no activation, so
    /// KakaoTalk stayed in English. The app in front once the launcher is
    /// gone gets its rule again, unless the action itself chose a source
    /// (the source is then no longer the launcher's `english`). An app that
    /// comes forward later is handled by its own activation.
    func launcherReleased(english: String) {
        guard isRunning else { return }
        let activation = UUID()
        activationID = activation
        holding = nil
        let delays: [TimeInterval] = [0.2, 0.45, 0.9, 1.5]
        for delay in delays {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.applyAfterLauncher(english: english, activation: activation) }
            }
        }
    }

    private func applyAfterLauncher(english: String, activation: UUID) {
        guard isRunning, activationID == activation, !PaletteInputSource.isHolding,
              !AOMLauncherController.shared.isVisible else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let bundleID = front?.bundleIdentifier
        // Another app coming forward is its activation's to handle (and the
        // launcher's English never counts as anyone's remembered source).
        guard bundleID == activeBundleID, mayAct(in: bundleID), InputSources.currentID() == english else { return }
        guard let wanted = wanted(for: bundleID), wanted != english else { return }
        log.info("after the launcher: \(bundleID ?? "?", privacy: .public) → \(wanted, privacy: .public)")
        let next = UUID()
        activationID = next
        hold(bundleID, to: wanted, appName: front?.localizedName, activation: next)
    }

    private func wanted(for bundleID: String?) -> String? {
        AppInputSourcesPolicy.wanted(for: bundleID, rules: settings.rules, memory: settings.memory,
                                     remembers: settings.remembers, fallback: settings.fallback,
                                     enabled: Set(InputSources.enabled().map(\.id)))
    }

    /// Pause AOM (everywhere or for this app) stops it; AOM's own windows and
    /// secure input (a password field) are left alone.
    private func mayAct(in bundleID: String?) -> Bool {
        AutomationGate.isOn && bundleID != Bundle.main.bundleIdentifier && !IsSecureEventInputEnabled()
            && !TriggerSuppression.shared.isPaused && !TriggerSuppression.shared.isPaused(forApp: bundleID)
    }
}

/// The module's entry point for app launch (the integrator adds
/// `AppInputSourcesModule.start()` to `AOMProductivityModules.start()`).
@MainActor
enum AppInputSourcesModule {
    static func start() {
        AppInputSources.shared.refresh()
        InputSourceBadge.shared.refresh()
    }

    /// 7.3: the module switch turns both off.
    static func stop() {
        AppInputSources.shared.stop()
        InputSourceBadge.shared.stop()
    }
}

extension AppInputSourcesPolicy {
    /// 7.40.2: whether a change of source the activation didn't ask for is
    /// the person's own (a 한/영 key, Caps Lock or ⌃Space) rather than macOS
    /// or the app switching back: a key or modifier went down or up just
    /// before the change (`window`) and after the hold began. Before, any
    /// modifier since the switch counted, so letting go of ⌘ after ⌘Tab or a
    /// hotkey, or typing on, cancelled the check. Times are seconds since.
    static func isPersonsSwitch(sinceKey: TimeInterval, sinceFlags: TimeInterval, sinceHoldBegan: TimeInterval,
                                window: TimeInterval = 0.3) -> Bool {
        min(sinceKey, sinceFlags) < min(window, sinceHoldBegan)
    }
}
