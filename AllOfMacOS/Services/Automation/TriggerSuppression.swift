import AOMCore
import Foundation
import AppKit
import Combine

/// Which family of input a trigger belongs to, for suppression rules that only
/// apply to some families (e.g. "disable trackpad gestures after a keystroke").
enum TriggerSuppressionKind: Equatable {
    case trackpad, keyboard, mouse, drawing
    /// Scheduled/system events and Named Triggers: no physical input at all.
    case system

    init(_ input: TriggerInput?) {
        switch input {
        case .trackpadGesture: self = .trackpad
        case .keyboardShortcut, .keySequence, .typedString: self = .keyboard
        case .mouseButton, .mouse: self = .mouse
        case .drawingPattern: self = .drawing
        case .namedTrigger, .systemEvent, .none: self = .system
        }
    }
}

/// The single pause check shared by every input layer: the trigger monitors
/// and the trigger-less gesture layers (top-bar Space swipe, Dock pinch to
/// quit, title-bar snap). AOM is paused by either of two independent switches:
/// the persisted master switch (`AOMGlobalEnabled`, the menu bar "off" state
/// shown as "Automation paused") and the runtime rules in `TriggerSuppression`
/// (timed or indefinite pause, per-app pause, held modifiers, palm rejection).
///
/// Until 3.3.0 each monitor read the master switch inline and the gesture
/// layers read neither, so a paused AOM still switched Spaces, quit Dock apps
/// and snapped windows.
enum AutomationGate {
    static let masterSwitchKey = "AOMGlobalEnabled"

    /// The persisted master switch, on any thread. 9.2: read again only after
    /// a setting changed; every touch frame, key and click asks.
    static var isOn: Bool {
        _ = outsideChanges
        let generation = AOMDefaultsGeneration.current
        if let known = known.value, known.generation == generation { return known.isOn }
        let isOn = isOn(.standard)
        known.value = (generation, isOn)
        return isOn
    }
    static func isOn(_ defaults: UserDefaults) -> Bool {
        defaults.object(forKey: masterSwitchKey) as? Bool ?? true
    }

    private static let known = AOMLocked<(generation: UInt64, isOn: Bool)?>(nil)
    /// Another process's write (`defaults write`) moves the counter too.
    private static let outsideChanges = UserDefaults.standard.observe(\.AOMGlobalEnabled, options: []) { _, _ in AOMDefaultsGeneration.bump() }

    /// Whether input of `kind` may act now: the master switch and every
    /// runtime suppression rule. Main thread, like `TriggerSuppression`.
    static func allows(_ kind: TriggerSuppressionKind,
                       suppression: TriggerSuppression = .shared,
                       defaults: UserDefaults = .standard) -> Bool {
        (defaults === UserDefaults.standard ? isOn : isOn(defaults)) && suppression.allows(kind: kind)
    }
}

extension UserDefaults {
    /// KVO handle for `AutomationGate.masterSwitchKey`; the name must equal the key.
    @objc dynamic var AOMGlobalEnabled: Bool { AutomationGate.isOn(self) }
}

extension AutomationGate {
    /// Calls `change` on main, asynchronously, when the master switch is written.
    /// 3.4.44: replaces `UserDefaults.didChangeNotification` observers on
    /// `queue: .main`, which woke on every defaults write in the app and made
    /// any background writer wait for the main thread (the 3.4.42 quit hang).
    static func observe(_ defaults: UserDefaults = .standard,
                        change: @escaping @MainActor () -> Void) -> NSKeyValueObservation {
        defaults.observe(\.AOMGlobalEnabled, options: []) { _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { change() } }
        }
    }
}

/// Persisted suppression options (AOM counterpart of BTT's General →
/// "Disable BetterTouchTool while holding …" and Trackpad → "Disable trackpad
/// gestures after hitting a keyboard key").
struct TriggerSuppressionSettings: Codable, Equatable {
    /// Raw `NSEvent.ModifierFlags` limited to ⌘ ⇧ ⌃ ⌥ fn. Triggers are
    /// disabled while ANY of these is held. 0 = feature off.
    var disableWhileHoldingModifiers: UInt = 0
    /// Palm-rejection style: ignore trackpad triggers shortly after a key press.
    var disableTrackpadAfterKeyEnabled: Bool = false
    var disableTrackpadAfterKeyMs: Int = 500

    static let defaultAfterKeyMs = 500
    static let afterKeyRangeMs = 50...5000

    init() {}
    enum CodingKeys: String, CodingKey { case disableWhileHoldingModifiers, disableTrackpadAfterKeyEnabled, disableTrackpadAfterKeyMs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        disableWhileHoldingModifiers = try c.decodeIfPresent(UInt.self, forKey: .disableWhileHoldingModifiers) ?? 0
        disableTrackpadAfterKeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .disableTrackpadAfterKeyEnabled) ?? false
        disableTrackpadAfterKeyMs = try c.decodeIfPresent(Int.self, forKey: .disableTrackpadAfterKeyMs) ?? Self.defaultAfterKeyMs
    }
}

/// Why a trigger was blocked. Rendered by the UI via `description`.
enum TriggerSuppressionReason: Equatable, CustomStringConvertible {
    case paused(until: Date?)
    case pausedForApp(String)
    case holdingModifiers
    case recentKeystroke

    var description: String {
        switch self {
        case .paused(let until):
            guard let until else { return "Paused until resumed" }
            return "Paused until \(until.formatted(date: .omitted, time: .shortened))"
        case .pausedForApp(let id): return "Paused for \(id)"
        case .holdingModifiers: return "Disabled while holding a modifier key"
        case .recentKeystroke: return "Disabled briefly after a keystroke"
        }
    }
}

/// Central "should this trigger fire right now?" authority.
///
/// Pure rule evaluation lives in `evaluate` and takes every environmental input
/// (clock, frontmost app, held modifiers, time since last key) as a value so it
/// can be unit tested without real input. The class wraps it with runtime-only
/// pause state (a/b) and persisted settings (c/d), and publishes both for UI.
///
/// Threading: like every monitor in AOM it is used from the main thread only.
final class TriggerSuppression: ObservableObject {

    /// Runtime-only pause state. Deliberately never persisted: a relaunch
    /// always starts un-paused so a forgotten pause cannot silently disable AOM.
    struct PauseState: Equatable {
        /// `nil` with `indefinite == false` means not paused.
        var until: Date?
        var indefinite = false
        var appBundleIDs: Set<String> = []
        var isGloballyPaused: Bool { indefinite || until != nil }
    }

    static let settingsKey = "AOMTriggerSuppression.v1"
    static let suiteNamePrefix = "AOMTestTriggerSuppression-"

    /// Under XCTest the shared instance must never touch the user's real prefs.
    static let shared: TriggerSuppression = {
        TriggerSuppression(defaults: defaultsForCurrentProcess())
    }()

    /// `.standard` in the real app; a per-process throwaway suite under XCTest
    /// or UI preview. `tag` keeps independent subsystems in separate suites.
    static func defaultsForCurrentProcess(tag: String = "") -> UserDefaults {
        guard PresetManager.isRunningTests || PresetManager.isUIPreview else { return .standard }
        let name = suiteNamePrefix + tag + String(ProcessInfo.processInfo.processIdentifier)
        let defaults = UserDefaults(suiteName: name) ?? UserDefaults()
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    // MARK: Published state

    /// An old button must not end a new pause, even if both are indefinite.
    private var pauseRevision: UInt64 = 0
    @Published private(set) var pause = PauseState() {
        didSet {
            if oldValue != pause { pauseRevision &+= 1 }
            snapshot.withValue { $0.pause = pause }
        }
    }
    @Published var settings: TriggerSuppressionSettings {
        didSet {
            snapshot.withValue { $0.settings = settings }
            if settings != oldValue, !reloading { persist() }
        }
    }
    /// 7.27: what input threads read. `reason(for:)` runs on the multitouch,
    /// HID and event-tap threads; it read `pause` (a struct holding a Set)
    /// while main changed it, and `refresh()` mutated the @Published value
    /// there. The published values stay main-only; this copy follows them.
    private let snapshot = AOMLocked((pause: PauseState(), settings: TriggerSuppressionSettings()))
    /// Set while `settings` takes what the defaults hold, so it is not written back.
    private var reloading = false
    private var settingsObserver: NSObjectProtocol?

    // MARK: Injected environment

    private let defaults: UserDefaults
    private let now: () -> Date
    private let frontmostBundleID: () -> String?
    private let heldModifiers: () -> UInt
    private let secondsSinceLastKeyDown: () -> TimeInterval
    private let schedulesExpiry: Bool
    private var expiryTimer: Timer?

    init(defaults: UserDefaults,
         now: @escaping () -> Date = Date.init,
         frontmostBundleID: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
         heldModifiers: @escaping () -> UInt = { NSEvent.modifierFlags.rawValue },
         secondsSinceLastKeyDown: @escaping () -> TimeInterval = {
             // Hardware-level keyDown age. Events AOM posts itself do not
             // count, which is what keeps a "type text" action from silencing
             // the trackpad.
             CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
         },
         schedulesExpiry: Bool = true) {
        self.defaults = defaults
        self.now = now
        self.frontmostBundleID = frontmostBundleID
        self.heldModifiers = heldModifiers
        self.secondsSinceLastKeyDown = secondsSinceLastKeyDown
        self.schedulesExpiry = schedulesExpiry
        settings = Self.storedSettings(in: defaults)
        snapshot.value = (pause, settings) // didSet does not run in init
        // 3.4.0 audit: Reset Preferences and Restore Backup change the
        // defaults underneath; the rules read at launch stayed in force and
        // the next edit wrote them back, undoing the reset or the restore.
        // Both post .aomSettingChanged, as every Settings control does.
        settingsObserver = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil,
                                                                  queue: nil) { [weak self] _ in
            guard Thread.isMainThread else {
                DispatchQueue.main.async { self?.reloadSettings() }
                return
            }
            self?.reloadSettings()
        }
    }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    private static func storedSettings(in defaults: UserDefaults) -> TriggerSuppressionSettings {
        guard let data = defaults.data(forKey: settingsKey),
              let stored = try? JSONDecoder().decode(TriggerSuppressionSettings.self, from: data) else {
            return TriggerSuppressionSettings()
        }
        return stored
    }

    /// Takes the settings the defaults hold now, without writing them back.
    func reloadSettings() {
        let stored = Self.storedSettings(in: defaults)
        guard stored != settings else { return }
        reloading = true
        settings = stored
        reloading = false
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.settingsKey) }
    }

    // MARK: Pause API (a)

    static let modifierMask: UInt = NSEvent.ModifierFlags([.command, .shift, .control, .option, .function]).rawValue

    /// "Disable Triggers for X seconds". Non-positive durations are ignored.
    func pause(for seconds: TimeInterval) {
        guard seconds > 0, seconds.isFinite else { return }
        let end = now().addingTimeInterval(seconds)
        // Never shorten an existing indefinite pause; extend rather than shrink a timed one.
        if pause.indefinite { return }
        if let current = pause.until, current > end { return }
        pause.until = end
        scheduleExpiry()
    }

    func pauseUntilResumed() {
        pause.indefinite = true
        pause.until = nil
        expiryTimer?.invalidate(); expiryTimer = nil
    }

    /// 7.25: ends only an indefinite pause (the one a recording set), so the
    /// apps paused by hand stay paused — `resume()` would clear them too.
    func endIndefinitePause() {
        pause.indefinite = false
    }

    /// An explicit Resume Automations button is not the Resume All command.
    /// Keep only a revision and safe display information in the UI.
    struct GlobalPause: Equatable {
        fileprivate let service: ObjectIdentifier
        fileprivate let revision: UInt64
        let until: Date?
        let recordingMacro: Bool

        var detail: String {
            if recordingMacro { return "Finish recording the macro before resuming automations." }
            if let until { return TriggerSuppressionReason.paused(until: until).description }
            return "Gestures and shortcuts are paused until you resume."
        }
    }

    @MainActor var globalPause: GlobalPause? {
        snapshotOfGlobalPause(recordingMacro: MacroRecorder.shared.isRecording)
    }

    /// `globalPause` now and whenever it changes, for a view that shows it.
    /// Both sources say so before they change, so it is read a turn later.
    @MainActor var globalPauses: AnyPublisher<GlobalPause?, Never> {
        $pause.map { _ in () }
            .merge(with: MacroRecorder.shared.$isRecording.removeDuplicates().map { _ in () })
            .receive(on: DispatchQueue.main)
            .map { [weak self] in MainActor.assumeIsolated { self?.globalPause } }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    @MainActor func snapshotOfGlobalPause(recordingMacro: Bool) -> GlobalPause? {
        // SwiftUI can read this while rendering a notice. isPaused calls
        // refresh(), which may publish a change during that update. Ignore
        // elapsed deadlines here and let the normal expiry path clear them.
        let until = pause.until.flatMap { $0 > now() ? $0 : nil }
        guard pause.indefinite || until != nil else { return nil }
        return GlobalPause(service: ObjectIdentifier(self), revision: pauseRevision,
                           until: until, recordingMacro: recordingMacro)
    }

    @MainActor @discardableResult
    func resumeGlobalPause(matching shown: GlobalPause) -> Bool {
        guard !shown.recordingMacro, globalPause == shown else { return false }
        expiryTimer?.invalidate(); expiryTimer = nil
        pause = PauseState(appBundleIDs: pause.appBundleIDs)
        return true
    }

    /// Clears global AND per-app pauses.
    func resume() {
        pause = PauseState()
        expiryTimer?.invalidate(); expiryTimer = nil
    }

    // MARK: Pause API (b)

    func pauseApp(_ bundleID: String) {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        pause.appBundleIDs.insert(id)
    }
    func resumeApp(_ bundleID: String) { pause.appBundleIDs.remove(bundleID) }
    func toggleApp(_ bundleID: String) {
        if pause.appBundleIDs.contains(bundleID) { resumeApp(bundleID) } else { pauseApp(bundleID) }
    }

    /// Drops an expired timed pause so published state is current.
    func refresh() {
        guard Thread.isMainThread else {
            // Published state changes on main only, and only for a pause that
            // has run out (9.2: any thread that asked woke main each time).
            guard let until = snapshot.value.pause.until, until <= now() else { return }
            DispatchQueue.main.async { [weak self] in self?.refresh() }
            return
        }
        if let until = pause.until, until <= now() { pause.until = nil }
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate(); expiryTimer = nil
        guard schedulesExpiry, let until = pause.until else { return }
        let timer = Timer(timeInterval: max(0.05, until.timeIntervalSince(now())), repeats: false) { [weak self] _ in
            self?.refresh()
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    // MARK: Queries

    var isPaused: Bool {
        refresh()
        var pause = Thread.isMainThread ? self.pause : snapshot.value.pause
        if let until = pause.until, until <= now() { pause.until = nil }
        return pause.isGloballyPaused
    }

    /// Whether AOM is paused for this app (rule b). `evaluate` keys that
    /// pause to the frontmost app; the gestures that act on a background
    /// app's windows (the title-bar snap, the Dock and menu-bar gestures)
    /// ask about the app they would act on as well (3.3.2 review).
    func isPaused(forApp bundleID: String?) -> Bool {
        guard let bundleID, !bundleID.isEmpty else { return false }
        let pause = Thread.isMainThread ? self.pause : snapshot.value.pause
        return pause.appBundleIDs.contains(bundleID)
    }

    /// Menu-bar/UI status line, or nil when nothing is paused.
    var statusDescription: String? {
        refresh()
        var parts: [String] = []
        if pause.indefinite { parts.append("Paused until resumed") }
        else if let until = pause.until { parts.append(TriggerSuppressionReason.paused(until: until).description) }
        let apps = pause.appBundleIDs.count
        if apps > 0 { parts.append("Paused for \(apps) \(apps == 1 ? "app" : "apps")") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The reason this family of input is blocked now, or nil if allowed.
    func reason(for kind: TriggerSuppressionKind) -> TriggerSuppressionReason? {
        let current = now()
        var (pause, settings) = Thread.isMainThread ? (self.pause, self.settings) : snapshot.value
        // An expired timed pause no longer counts; main drops it from the state.
        if let until = pause.until, until <= current {
            pause.until = nil
            refresh()
        }
        // 9.2: the app in front and the held keys are asked for only when a
        // rule needs them. Each is a call to the system, and this runs with
        // every touch frame, key and click.
        let pointer = kind != .keyboard && kind != .system
        return Self.evaluate(kind: kind, pause: pause, settings: settings, now: current,
                             frontmostBundleID: pause.appBundleIDs.isEmpty ? nil : frontmostBundleID(),
                             heldModifiers: pointer && settings.disableWhileHoldingModifiers & Self.modifierMask != 0 ? heldModifiers() : 0,
                             secondsSinceLastKeyDown: settings.disableTrackpadAfterKeyEnabled && kind == .trackpad
                                ? secondsSinceLastKeyDown() : .infinity)
    }

    /// True when `trigger` (nil = unregistered/ad-hoc) may fire now.
    func allows(_ trigger: Trigger?) -> Bool { reason(for: TriggerSuppressionKind(trigger?.input)) == nil }
    func allows(kind: TriggerSuppressionKind) -> Bool { reason(for: kind) == nil }

    // MARK: Pure rule (unit-tested with injected values)

    static func evaluate(kind: TriggerSuppressionKind,
                         pause: PauseState,
                         settings: TriggerSuppressionSettings,
                         now: Date,
                         frontmostBundleID: String?,
                         heldModifiers: UInt,
                         secondsSinceLastKeyDown: TimeInterval) -> TriggerSuppressionReason? {
        // (a) global pause applies to everything, including system triggers.
        if pause.indefinite { return .paused(until: nil) }
        if let until = pause.until, until > now { return .paused(until: until) }
        // (b) per-app pause, keyed by the frontmost app's bundle id.
        if let front = frontmostBundleID, pause.appBundleIDs.contains(front) { return .pausedForApp(front) }
        // (c) Modifier-held disable covers pointer-style input. Keyboard
        // triggers are exempt: a ⌘-disables-AOM rule would otherwise make
        // every ⌘-shortcut trigger impossible to fire. System/named triggers
        // have no physical input to be "held over".
        let mask = settings.disableWhileHoldingModifiers & modifierMask
        if mask != 0, kind != .keyboard, kind != .system, heldModifiers & mask != 0 { return .holdingModifiers }
        // (d) trackpad-only palm rejection after a key press.
        if kind == .trackpad, settings.disableTrackpadAfterKeyEnabled {
            let window = Double(clamp(settings.disableTrackpadAfterKeyMs)) / 1000
            if secondsSinceLastKeyDown >= 0, secondsSinceLastKeyDown < window { return .recentKeystroke }
        }
        return nil
    }

    static func clamp(_ ms: Int) -> Int {
        min(max(ms, TriggerSuppressionSettings.afterKeyRangeMs.lowerBound), TriggerSuppressionSettings.afterKeyRangeMs.upperBound)
    }
}
