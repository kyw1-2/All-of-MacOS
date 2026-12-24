import AOMCore
import Foundation

enum HUDFeedbackMode: String, CaseIterable {
    case off, failuresOnly, all

    var title: String {
        switch self {
        case .off: "Off"
        case .failuresOnly: "Failures Only"
        case .all: "All Feedback"
        }
    }
}

enum HUDPlacement: String, CaseIterable {
    case menuItem, topCenter, bottomCenter

    var title: String {
        switch self {
        case .menuItem: "Below AOM Menu"
        case .topCenter: "Top Center"
        case .bottomCenter: "Bottom Center"
        }
    }
}

enum HUDSize: String, CaseIterable {
    case compact, standard

    var title: String { self == .compact ? "Compact" : "Standard" }
}

enum HUDScreenTarget: String, CaseIterable {
    case affected, cursor

    var title: String { self == .affected ? "Affected Display" : "Display With Pointer" }
}

struct HUDPreferences: Equatable {
    static let modeKey = "AOMHUDFeedbackMode"
    static let positionKey = "AOMHUDPlacement"
    static let sizeKey = "AOMHUDDisplaySize"
    static let screenKey = "AOMHUDScreenTarget"
    static let valueKey = "AOMHUDShowValues"
    static let gestureKey = "AOMHUDShowGestures"
    static let completedKey = "AOMHUDShowCompleted"
    static let lastModeKey = "AOMHUDLastEnabledMode"
    static let legacyNotchKey = "AOMHUDAtNotch"
    static let keys = [modeKey, positionKey, sizeKey, screenKey, valueKey, gestureKey, completedKey, lastModeKey]

    var mode: HUDFeedbackMode = .failuresOnly
    var placement: HUDPlacement = .menuItem
    var size: HUDSize = .standard
    var screen: HUDScreenTarget = .affected
    var valuesEnabled = true
    var gesturesEnabled = true
    var completionsEnabled = true

    static func read(defaults: UserDefaults = .standard) -> Self {
        // The legacy AOMHUDEnabled switch only silenced gesture banners, so
        // turning it off maps to Failures Only, never to Off: refusals and
        // permission prompts kept showing under the old toggle.
        Self(
            mode: defaults.string(forKey: modeKey).flatMap(HUDFeedbackMode.init(rawValue:)) ?? .failuresOnly,
            placement: defaults.string(forKey: positionKey).flatMap(HUDPlacement.init(rawValue:))
                ?? (defaults.bool(forKey: legacyNotchKey) ? .topCenter : .menuItem),
            size: defaults.string(forKey: sizeKey).flatMap(HUDSize.init(rawValue:)) ?? .standard,
            screen: defaults.string(forKey: screenKey).flatMap(HUDScreenTarget.init(rawValue:)) ?? .affected,
            valuesEnabled: defaults.object(forKey: valueKey) as? Bool ?? true,
            gesturesEnabled: defaults.object(forKey: gestureKey) as? Bool ?? true,
            completionsEnabled: defaults.object(forKey: completedKey) as? Bool ?? true
        )
    }

    static func setMode(_ mode: HUDFeedbackMode, defaults: UserDefaults = .standard) {
        if mode != .off { defaults.set(mode.rawValue, forKey: lastModeKey) }
        defaults.set(mode.rawValue, forKey: modeKey)
    }

    @discardableResult
    static func toggleQuickMode(defaults: UserDefaults = .standard) -> HUDFeedbackMode {
        let old = read(defaults: defaults).mode
        if old != .off {
            defaults.set(old.rawValue, forKey: lastModeKey)
            setMode(.off, defaults: defaults)
            return .off
        }
        let previous = defaults.string(forKey: lastModeKey).flatMap(HUDFeedbackMode.init(rawValue:))
        let next = previous == .all ? HUDFeedbackMode.all : .failuresOnly
        setMode(next, defaults: defaults)
        return next
    }
}

enum HUDFeedbackKind: String, Equatable {
    case failure, permission, unsupported, busy, completed, gesture, volume, brightness, explicit, progress

    var isFailure: Bool { self == .failure || self == .permission || self == .unsupported }

    /// A capture countdown, a refusal or a permission prompt explains what
    /// just happened, so it still shows over full screen, secure input or an
    /// open menu. Capture and recording exclusion still hides it.
    var passesForegroundGuard: Bool { self == .progress || self == .permission || self == .failure }

    /// A completion, gesture, value or countdown tick is a glance.
    static let acknowledgementDuration: TimeInterval = 1.2
    static let longestDuration: TimeInterval = 8

    /// How long the panel stays after this request. A refusal, permission
    /// prompt, busy notice or explicit Show HUD stays about as long as it
    /// takes to read, as before the cleanup: 2.5 s plus 1 s per 25
    /// characters of title and detail, at most 8 s.
    func displayDuration(title: String, detail: String?) -> TimeInterval {
        switch self {
        case .completed, .gesture, .volume, .brightness, .progress:
            return Self.acknowledgementDuration
        case .failure, .permission, .unsupported, .busy, .explicit:
            let characters = min(320, title.count + (detail?.count ?? 0))
            return min(Self.longestDuration, 2.5 + Double(characters) / 25)
        }
    }
}

/// What a short acknowledgement is about, where the island may say it.
enum HUDSubject {
    /// A window gesture: "Full Screen", "Detach Tab", "Cancelled".
    case snap
    case copy
}

struct HUDPresentationContext: Equatable {
    var secureInput = false
    var locked = false
    var fullScreen = false
    var recording = false
    var presenting = false
    var menuOpen = false

    /// A locked session, AOM's own capture or recording, or a presentation:
    /// nothing shows, whatever the kind.
    var hidesAllFeedback: Bool { locked || recording || presenting }

    /// Secure input, full screen or an open menu: automatic feedback waits,
    /// but kinds that pass the foreground guard still show.
    var guardsForeground: Bool { secureInput || fullScreen || menuOpen }

    var suppressesFeedback: Bool { hidesAllFeedback || guardsForeground }

    func suppresses(_ kind: HUDFeedbackKind) -> Bool {
        hidesAllFeedback || (guardsForeground && !kind.passesForegroundGuard)
    }
}

enum HUDPolicy {
    static func allows(_ kind: HUDFeedbackKind, preferences: HUDPreferences = .read(),
                       context: HUDPresentationContext = .init()) -> Bool {
        guard !context.suppresses(kind) else { return false }
        // An opt-in countdown or explicit Show HUD action is its own output,
        // not an automatically generated success acknowledgement.
        // Off suppresses automatic feedback only (docs/design-hud-cleanup.md).
        if kind == .progress || kind == .explicit { return true }
        switch preferences.mode {
        case .off: return false
        // A busy refusal ("Capture In Progress") says why nothing happened.
        case .failuresOnly: return kind.isFailure || kind == .busy
        case .all:
            switch kind {
            case .volume, .brightness: return preferences.valuesEnabled
            case .gesture: return preferences.gesturesEnabled
            case .completed: return preferences.completionsEnabled
            case .failure, .permission, .unsupported, .busy, .explicit, .progress: return true
            }
        }
    }

    /// 9.2: what the island takes in place of a window: a volume or brightness
    /// value, and a snap or a copy that its title says whole. (A capture says
    /// itself there.) A failure, a permission to give or a file's name is more
    /// than one line of a 160 pt wing holds, so it keeps its window, on the
    /// display and at the place chosen in Settings.
    static func islandTakes(_ kind: HUDFeedbackKind, subject: HUDSubject?, detail: String?, value: Double?) -> Bool {
        switch kind {
        case .volume, .brightness: value != nil
        case .gesture, .completed: subject != nil && (detail ?? "").isEmpty
        case .failure, .permission, .unsupported, .busy, .explicit, .progress: false
        }
    }

    /// Audio deadline notices belong in the Audio status and diagnostics,
    /// not in an on-screen panel, including with All Feedback selected.
    static func isAudioOverload(title: String, detail: String?) -> Bool {
        let text = (title + " " + (detail ?? "")).lowercased()
        return text.contains("crackle") || text.contains("audio overload") ||
            (text.contains("overload") && (text.contains("airplay") || text.contains("homepod"))) ||
            (text.contains("과부하") && (text.contains("오디오") || text.contains("홈팟")))
    }

    /// Compatibility for old notices that were plain strings. New callers
    /// send a typed outcome instead; this is not an execution/permission gate.
    ///
    /// 9.3.1: what reads as a completion is not shown at all with Failures
    /// Only, the default. macOS writes its own errors with a curly apostrophe
    /// ("couldn’t be completed"), so those were dropped, and so was a refusal
    /// whose title only names the tool ("Cleaning Mode", "Allow Accessibility
    /// first"): a key that did nothing, and no word why.
    static func classifyLegacy(title: String, detail: String?) -> HUDFeedbackKind {
        func plain(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "’", with: "'") }
        let title = plain(title), detail = plain(detail ?? "")
        let text = title + " " + detail
        if ["permission needed", "permission denied", "needs accessibility", "needs calendar access",
            "microphone access", "screen recording needed", "권한 부족"].contains(where: text.contains) { return .permission }
        if ["unsupported", "not supported", "needs macos", "can't use", "미지원"].contains(where: text.contains) { return .unsupported }
        if ["failed", "didn't", "cannot", "couldn't", "refused", "not found", "no window", "no image",
            "nothing ran", "not opened", "not expanded", "not copied", "access denied", "실패"].contains(where: text.contains) { return .failure }
        if ["in progress", "try again in", "already", "is running"].contains(where: title.contains)
            || detail.contains("are running already") {
            return .busy
        }
        // A detail that opens with the step to take first is the refusal.
        if detail.hasPrefix("allow ") { return .permission }
        if ["turn on ", "turn it on ", "isn't "].contains(where: detail.hasPrefix) { return .unsupported }
        // Background status ("Reconnecting Audio") is an acknowledgement, not
        // a refusal: All Feedback with completions only, never Failures Only.
        if ["reconnecting", "preparing"].contains(where: title.contains) { return .completed }
        return classifyLegacyTitleWords(title) ?? (detail.contains("could not") ? .failure : .completed)
    }

    /// Untyped titles that refuse or explain why nothing happened ("Could Not
    /// Pin", "No Text Found", "Accessibility Needed", "Video Unavailable").
    /// Whole words of the title only, so a success whose detail happens to
    /// contain "not" or "no" stays a completion.
    private static func classifyLegacyTitleWords(_ title: String) -> HUDFeedbackKind? {
        let words = Set(title.split { !($0.isLetter || $0 == "'") }.map(String.init))
        if words.contains("needed"), !words.isDisjoint(with: ["accessibility", "permission", "access"]) { return .permission }
        if !words.isDisjoint(with: ["unavailable", "isn't", "aren't"]) || title.contains("not available")
            || title.contains(" is off") { return .unsupported }
        if !words.isDisjoint(with: ["no", "nothing"]) { return .unsupported }
        if !words.isDisjoint(with: ["not", "can't", "missing", "interrupted", "rejected", "ignored", "warning",
                                    "error", "cancelled", "changed"]) || title.contains("battery low") { return .failure }
        return nil
    }
}
