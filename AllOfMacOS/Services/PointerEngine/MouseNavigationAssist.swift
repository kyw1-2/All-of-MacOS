import AOMCore
import AppKit
import Carbon.HIToolbox

/// 7.20: the mouse's side buttons (button 3 = Back, 4 = Forward) work in apps
/// that only understand Back/Forward from the keyboard.
///
/// macOS delivers a side-button press to the app under the pointer, which
/// ignores it unless it handles "other mouse" buttons itself (browsers and
/// JetBrains IDEs do; Finder, VS Code, Xcode, Slack and most others don't).
/// AOM records the window under the pointer (`CGWindowListCopyWindowInfo`),
/// and for an app on the list below sends that app's own Back/Forward keys to
/// its process, swallowing the click. Browsers (unless opted in below),
/// apps not on the list and the desktop get the click untouched,
/// so an unknown editor never receives ⌘[ (outdent) by accident.
enum MouseNavigationAssist {
    static let enabledKey = "AOMMouseNavigationAssist"

    static var isEnabled: Bool {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return false }
        return UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    struct Keys: Equatable {
        let back: (key: UInt16, flags: CGEventFlags)
        let forward: (key: UInt16, flags: CGEventFlags)
        static func == (a: Keys, b: Keys) -> Bool {
            a.back.key == b.back.key && a.back.flags == b.back.flags
                && a.forward.key == b.forward.key && a.forward.flags == b.forward.flags
        }
    }

    enum Policy: Equatable {
        /// The app handles the side buttons itself: leave the click alone.
        case native
        /// Send these keys instead of the click.
        case keys(Keys)
        /// Not known: leave the click alone.
        case unknown
    }

    private static let bracket = Keys(back: (UInt16(kVK_ANSI_LeftBracket), .maskCommand),
                                      forward: (UInt16(kVK_ANSI_RightBracket), .maskCommand))
    private static let controlMinus = Keys(back: (UInt16(kVK_ANSI_Minus), .maskControl),
                                           forward: (UInt16(kVK_ANSI_Minus), [.maskControl, .maskShift]))
    private static let xcode = Keys(back: (UInt16(kVK_LeftArrow), [.maskControl, .maskCommand]),
                                    forward: (UInt16(kVK_RightArrow), [.maskControl, .maskCommand]))
    private static let commandOptionArrows = Keys(back: (UInt16(kVK_LeftArrow), [.maskCommand, .maskAlternate]),
                                                  forward: (UInt16(kVK_RightArrow), [.maskCommand, .maskAlternate]))

    private static let nativeApps: Set<String> = [
        "com.apple.SafariTechnologyPreview", "com.google.Chrome.canary",
        "company.thebrowser.Browser", "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox",
        "com.vivaldi.Vivaldi", "com.operasoftware.Opera", "com.naver.Whale", "org.chromium.Chromium",
    ]

    private static let keyedApps: [String: Keys] = [
        // ⌘[ / ⌘] is Back / Forward in their menus.
        "com.apple.finder": bracket, "com.apple.systempreferences": bracket, "com.apple.AppStore": bracket,
        "com.apple.Music": bracket, "com.apple.Dictionary": bracket, "com.apple.helpviewer": bracket,
        "com.tinyspeck.slackmacgap": bracket, "notion.id": bracket, "com.apple.Notes": bracket,
        // Editors where ⌘[ outdents: their own navigation keys.
        "com.microsoft.VSCode": controlMinus, "com.microsoft.VSCodeInsiders": controlMinus,
        "com.vscodium": controlMinus, "com.todesktop.230313mzl4w4u92": controlMinus,
        "com.exafunction.windsurf": controlMinus, "com.sublimetext.4": controlMinus,
        "com.apple.dt.Xcode": xcode,
        "md.obsidian": commandOptionArrows,
    ]

    /// Only the two named browsers can opt into the alternative. Never
    /// interpret an arbitrary bundle ID or user-supplied key as a shortcut.
    enum Browser: String, CaseIterable {
        case chrome = "com.google.Chrome"
        case safari = "com.apple.Safari"

        var preferenceKey: String {
            switch self {
            case .chrome: "AOMMouseNavigationChromeMode"
            case .safari: "AOMMouseNavigationSafariMode"
            }
        }
    }

    enum BrowserMode: String { case native, shortcuts }

    static func policy(for bundleID: String?, defaults: UserDefaults = .standard) -> Policy {
        guard let bundleID, !bundleID.isEmpty else { return .unknown }
        if let browser = Browser(rawValue: bundleID) {
            return defaults.string(forKey: browser.preferenceKey) == BrowserMode.shortcuts.rawValue
                ? .keys(bracket) : .native
        }
        if nativeApps.contains(bundleID) || bundleID.hasPrefix("com.jetbrains.") { return .native }
        if let keys = keyedApps[bundleID] { return .keys(keys) }
        return .unknown
    }

    /// AutomationGate checks the foreground app. The owner under the pointer
    /// can be a different, paused app: leave its click alone and never raise it.
    /// Re-evaluate after AX resolution and before dispatch; do not cache a pause.
    static func eligibleKeys(for bundleID: String, defaults: UserDefaults = .standard,
                             suppression: TriggerSuppression = .shared) -> Keys? {
        guard case .keys(let keys) = policy(for: bundleID, defaults: defaults),
              !suppression.isPaused(forApp: bundleID) else { return nil }
        return keys
    }

    /// Called on a side-button press (3 or 4) with no modifiers and no user
    /// trigger for that button. True when AOM accepted the press and the
    /// click (and its release) must be swallowed.
    static func handle(button: Int, at point: CGPoint) -> Bool {
        // 7.46: not refused while Secure Input is on — it is global, so a
        // password field in another app stopped Back in Finder.
        guard isEnabled, (3...4).contains(button),
              // 7.46: the same window rule as the triggers (AOM's own windows
              // on top keep the click; a window beneath them is not the target).
              let owner = PointerNavigationTarget.owner(at: point),
              let app = NSRunningApplication(processIdentifier: owner.pid),
              let bundleID = app.bundleIdentifier,
              let keys = eligibleKeys(for: bundleID) else { return false }
        let stroke = button == 3 ? keys.back : keys.forward
        let name = button == 3 ? "back" : "forward"
        // 9.3.1: the click is taken by now, so the log says when nothing came of it.
        func missed(_ why: String) { GestureLog.shared.logFromAnyThread("mouse \(name): \(bundleID) \(why)", level: .error) }
        // The front app may have several windows. Resolve and verify the
        // actual one off the event tap even if its process is already in front.
        DispatchQueue.global(qos: .userInitiated).async {
            guard let target = PointerNavigationTarget.resolve(at: point, expected: owner) else {
                missed("did not say which window is under the pointer")
                return
            }
            guard isEnabled, AutomationGate.allows(.mouse),
                  eligibleKeys(for: bundleID) == keys else { return }
            PointerNavigationTarget.bringForward(target) { ready in
                // Resolving a background window takes time. Do not dispatch
                // after the user turns off the assist or restores native clicks.
                guard isEnabled, AutomationGate.allows(.mouse),
                      eligibleKeys(for: bundleID) == keys else { return }
                guard ready, target.isFocused() else { missed("did not bring its window forward"); return }
                send(key: stroke.key, flags: stroke.flags, to: target.pid)
                GestureLog.shared.logFromAnyThread("mouse \(name) → \(bundleID)", level: .action)
            }
        }
        return true
    }

    /// Pin both halves of the stroke to the verified PID. Never fall back to
    /// global delivery if another app takes focus during dispatch.
    private static func send(key: UInt16, flags: CGEventFlags, to pid: pid_t) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
            event.postToPid(pid)
        }
    }
}

extension UserDefaults {
    /// KVO for the Settings switch, so the mouse monitor re-registers at once.
    @objc dynamic var AOMMouseNavigationAssist: Bool {
        object(forKey: MouseNavigationAssist.enabledKey) as? Bool ?? true
    }
}
