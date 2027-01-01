import AOMCore
import AppKit
import Foundation

/// Other apps that register the same global hotkey as an AOM built-in.
///
/// Hotkeys registered with the system (Paste, many clipboard managers) are
/// delivered to their owner before any event tap sees the key, so AOM never
/// receives it: the other app's window flashes instead and the shelf does
/// not open. This finds such conflicts so the user can resolve them.
enum ShortcutConflicts {
    struct Conflict: Equatable {
        let appName: String
        let bundleID: String
        let shortcut: KeyboardShortcut
    }

    /// Known apps whose activation shortcut lives in their preferences as
    /// `{"keyCode":…, "internalModifiers":…}` JSON (Paste 4–7).
    private static let knownApps: [(bundleID: String, key: String)] = [
        ("com.wiheads.paste", "activationShortcut"),
        ("com.wiheads.paste-setapp", "activationShortcut"),
    ]

    /// Whether an app that starts or quits can change the answer.
    static func involves(_ bundleID: String?) -> Bool { knownApps.contains { $0.bundleID == bundleID } }

    static func clipboardHistoryConflict(
        shortcut: KeyboardShortcut? = MainActor.assumeIsolated { ClipboardShortcuts.shared.shortcut(for: .history) },
        running: [NSRunningApplication] = NSWorkspace.shared.runningApplications,
        preference: (String, String) -> Data? = ShortcutConflicts.readPreference
    ) -> Conflict? {
        guard let shortcut else { return nil }
        let mask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        for app in knownApps {
            guard let process = running.first(where: { $0.bundleIdentifier == app.bundleID && !$0.isTerminated }),
                  let data = preference(app.key, app.bundleID),
                  let other = decode(data) else { continue }
            if other.keyCode == shortcut.keyCode,
               other.modifiers.intersection(mask) == shortcut.modifiers.intersection(mask) {
                return Conflict(appName: process.localizedName ?? "Paste", bundleID: app.bundleID, shortcut: shortcut)
            }
        }
        return nil
    }

    /// Sandboxed apps (Paste from the App Store) keep preferences inside
    /// their container, which CFPreferences does not search for other apps.
    static func readPreference(_ key: String, _ bundleID: String) -> Data? {
        if let value = CFPreferencesCopyAppValue(key as CFString, bundleID as CFString) as? Data { return value }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = [home.appendingPathComponent("Library/Containers/\(bundleID)/Data/Library/Preferences/\(bundleID).plist"),
                     home.appendingPathComponent("Library/Preferences/\(bundleID).plist")]
        for url in paths {
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let value = plist[key] as? Data else { continue }
            return value
        }
        return nil
    }

    static func decode(_ data: Data) -> KeyboardShortcut? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let keyCode = object["keyCode"] as? Int, (0...65535).contains(keyCode) else { return nil }
        let raw = (object["internalModifiers"] as? Int) ?? (object["modifiers"] as? Int) ?? 0
        guard raw >= 0 else { return nil }
        return KeyboardShortcut(keyCode: UInt16(keyCode), modifiers: NSEvent.ModifierFlags(rawValue: UInt(raw)))
    }

    /// The alternative AOM offers when the default is taken.
    static let alternativeHistoryShortcut = KeyboardShortcut(keyCode: 9, modifiers: [.command, .option])

    /// Asks once per conflicting app (and again if the user changes either
    /// shortcut back into a clash).
    /// The alert is modal and the main queue still runs under it: a second
    /// request (the launch check and Paste starting) must not stack another.
    @MainActor private(set) static var isAsking = false

    @MainActor private static var lookup: Task<Void, Never>?

    @MainActor
    static func resolveIfNeeded() {
        guard !isAsking, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        lookup?.cancel()
        guard let shortcut = ClipboardShortcuts.shared.shortcut(for: .history) else { return }
        lookup = Task {
            guard !Task.isCancelled else { return }
            let conflict = await readConflict(for: shortcut)
            guard !Task.isCancelled else { return }
            lookup = nil
            guard let conflict, !isAsking, ClipboardShortcuts.shared.shortcut(for: .history) == shortcut,
                  NSRunningApplication.runningApplications(withBundleIdentifier: conflict.bundleID)
                    .contains(where: { !$0.isTerminated }) else { return }
            ask(conflict)
        }
    }

    static func readConflict(for shortcut: KeyboardShortcut,
                             read: @escaping @Sendable (KeyboardShortcut) -> Conflict? = { clipboardHistoryConflict(shortcut: $0) }) async -> Conflict? {
        await Task.detached(priority: .utility) { read(shortcut) }.value
    }

    @MainActor
    private static func ask(_ conflict: Conflict) {
        let key = "AOMShortcutConflictDismissed_\(conflict.bundleID)_\(conflict.shortcut.displayString)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let alert = NSAlert()
        alert.messageText = "\(conflict.appName) is also using \(conflict.shortcut.displayString)"
        alert.informativeText = "macOS gives this shortcut to \(conflict.appName), so the All of MacOS clipboard shelf can't open with it and \(conflict.appName)'s window appears instead.\n\nChoose a different shortcut for All of MacOS, or quit \(conflict.appName)."
        alert.addButton(withTitle: "Use \(alternativeHistoryShortcut.displayString) for All of MacOS")
        alert.addButton(withTitle: "Quit \(conflict.appName)")
        alert.addButton(withTitle: "Keep Both")
        isAsking = true
        defer { isAsking = false }
        switch AOMOverlayActivation.runModal(alert) {
        case .alertFirstButtonReturn:
            ClipboardShortcuts.shared.setShortcut(alternativeHistoryShortcut, for: .history)
            GestureHUD.shared.show(title: "Clipboard Shortcut", detail: "Open the shelf with \(alternativeHistoryShortcut.displayString)")
        case .alertSecondButtonReturn:
            NSRunningApplication.runningApplications(withBundleIdentifier: conflict.bundleID).forEach { $0.terminate() }
        default:
            UserDefaults.standard.set(true, forKey: key)
        }
    }
}
