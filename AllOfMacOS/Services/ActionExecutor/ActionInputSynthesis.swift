import AOMCore
import AppKit
import IOKit
import IOKit.hid

/// Pure tables and planners for synthetic keyboard/mouse actions. Nothing here
/// touches the system, so the tests exercise it directly.
enum KeyCodes {
    static let pageUp: UInt16 = 116, pageDown: UInt16 = 121, home: UInt16 = 115, end: UInt16 = 119
    static let contextMenu: UInt16 = 110
    static let arrows: [String: UInt16] = ["left": 123, "right": 124, "down": 125, "up": 126]
    /// macOS only defines virtual key codes up to F20; F21–F24 have none.
    private static let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                                 105, 107, 113, 106, 64, 79, 80, 90]
    static func functionKey(_ number: Int) -> UInt16? {
        guard (1...functionKeys.count).contains(number) else { return nil }
        return functionKeys[number - 1]
    }
}

/// Modifier keys as `flagsChanged` events: their key code and the flag they set.
enum ModifierKeys {
    struct Info: Equatable { let keyCode: UInt16; let flag: CGEventFlags }
    static let table: [String: Info] = [
        "command": Info(keyCode: 55, flag: .maskCommand), "rightCommand": Info(keyCode: 54, flag: .maskCommand),
        "shift": Info(keyCode: 56, flag: .maskShift), "rightShift": Info(keyCode: 60, flag: .maskShift),
        "option": Info(keyCode: 58, flag: .maskAlternate), "rightOption": Info(keyCode: 61, flag: .maskAlternate),
        "control": Info(keyCode: 59, flag: .maskControl), "rightControl": Info(keyCode: 62, flag: .maskControl),
        "fn": Info(keyCode: 63, flag: .maskSecondaryFn)]
    /// Flags to carry after `name` is pressed or released while `held` are down.
    static func flags(held: Set<String>) -> CGEventFlags {
        held.compactMap { table[$0]?.flag }.reduce(into: CGEventFlags()) { $0.insert($1) }
    }
}

/// 9.3.1: what a run holds down: modifier keys, and the left button of Start
/// Drag. A run that ends well leaves them down, for the automation that lets
/// them go. One that stops part of the way never gets to its own step that does.
struct HeldInputs: Equatable {
    private(set) var modifiers = Set<String>()
    private(set) var isDragging = false

    mutating func note(_ action: TriggerAction) {
        switch action.actionType {
        case .modifierKeyDown: modifiers.insert(action.parameters.modifierKey ?? "command")
        case .modifierKeyUp: modifiers.remove(action.parameters.modifierKey ?? "command")
        case .allModifiersUp: modifiers.removeAll()
        case .startDrag: isDragging = true
        case .stopDrag: isDragging = false
        default: break
        }
    }
}

/// Splits a scroll into events. A duration spreads the amount over ~60 Hz steps
/// so the remainder is never lost to integer division.
enum ScrollPlan {
    struct Step: Equatable { let vertical: Int32; let horizontal: Int32; let delayMs: Int }
    static let maxSteps = 600
    static func steps(direction: String, amount: Int, durationMs: Int) -> [Step]? {
        guard ActionParameterValidation.directions.contains(direction),
              (1...Int(Int32.max)).contains(amount), (0...60_000).contains(durationMs) else { return nil }
        let count = durationMs == 0 ? 1 : min(amount, maxSteps, max(1, durationMs / 16))
        let base = amount / count, remainder = amount % count
        return (0..<count).map { index in
            let part = Int32(base + (index < remainder ? 1 : 0))
            // Spread nonzero events over the whole requested interval, even
            // when the amount is smaller than the nominal 60 Hz step count.
            func offset(_ index: Int) -> Int {
                count > 1 ? Int((Double(index) * Double(durationMs) / Double(count - 1)).rounded()) : 0
            }
            let delay = index == 0 ? 0 : offset(index) - offset(index - 1)
            switch direction {
            case "up": return Step(vertical: part, horizontal: 0, delayMs: delay)
            case "down": return Step(vertical: -part, horizontal: 0, delayMs: delay)
            // 9.3.1: a positive amount shows what is above, or what is to the left
            // (Horizontal Scrolling Capture goes right with negative ones); left
            // and right were the wrong way round.
            case "left": return Step(vertical: 0, horizontal: part, delayMs: delay)
            default: return Step(vertical: 0, horizontal: -part, delayMs: delay)
            }
        }
    }
}

/// Mouse buttons for Custom Click: 0 left, 1 right, 2 middle, higher = extra buttons.
enum ClickPlan {
    struct Spec: Equatable {
        let downType: CGEventType, upType: CGEventType, button: CGMouseButton, buttonNumber: Int64
    }
    static func spec(button: Int) -> Spec? {
        switch button {
        case 0: return Spec(downType: .leftMouseDown, upType: .leftMouseUp, button: .left, buttonNumber: 0)
        case 1: return Spec(downType: .rightMouseDown, upType: .rightMouseUp, button: .right, buttonNumber: 1)
        case 2...31: return Spec(downType: .otherMouseDown, upType: .otherMouseUp, button: .center, buttonNumber: Int64(button))
        default: return nil
        }
    }
    /// 9.3.1: how a pointer that AOM moves is told to the apps. With the left
    /// button down (Start Drag) it is a drag, as from a mouse: told of a plain
    /// move, they left the file or the window where it was.
    static func move(isLeftDown: Bool) -> CGEventType { isLeftDown ? .leftMouseDragged : .mouseMoved }
    static var moveNow: CGEventType { move(isLeftDown: CGEventSource.buttonState(.combinedSessionState, button: .left)) }

    /// The fixed-modifier click actions, as (modifiers, click count).
    static func presetClick(_ type: ActionType) -> (flags: CGEventFlags, count: Int)? {
        switch type {
        case .ctrlLeftClick: return (.maskControl, 1)
        case .optionLeftClick: return (.maskAlternate, 1)
        case .shiftLeftClick: return (.maskShift, 1)
        case .cmdDoubleClick: return (.maskCommand, 2)
        default: return nil
        }
    }
    static func flags(from modifiers: UInt?) -> CGEventFlags {
        let ns = NSEvent.ModifierFlags(rawValue: modifiers ?? 0)
        var flags = CGEventFlags()
        if ns.contains(.command) { flags.insert(.maskCommand) }
        if ns.contains(.option) { flags.insert(.maskAlternate) }
        if ns.contains(.shift) { flags.insert(.maskShift) }
        if ns.contains(.control) { flags.insert(.maskControl) }
        if ns.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }
}

/// Quotes a value for a single-quoted POSIX shell word.
enum ShellQuote {
    static func single(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// A full copy of a pasteboard so Paste String can put the user's clipboard back.
struct PasteboardSnapshot: Equatable {
    var items: [[String: Data]]
    /// However much it is: for what the person asked to be saved.
    static func capture(_ pasteboard: NSPasteboard) -> PasteboardSnapshot {
        read(pasteboard, limit: .max) ?? PasteboardSnapshot(items: [])
    }

    /// The same in the background: an app may make its data only when it is
    /// asked for, and AOM waited for it on the main thread. nil when something
    /// else was copied meanwhile.
    static func capture(_ pasteboard: NSPasteboard, limit: Int = .max, then: @escaping @MainActor (PasteboardSnapshot?) -> Void) {
        let name = pasteboard.name, change = pasteboard.changeCount
        DispatchQueue.global(qos: .userInitiated).async {
            let board = NSPasteboard(name: name)
            // Many apps offer a type that they then don't deliver (Office,
            // some browsers): the rest is worth keeping, as before.
            let copy = read(board, limit: limit)
            AOMMain.async { then(NSPasteboard(name: name).changeCount == change ? copy : nil) }
        }
    }

    var size: Int { items.reduce(0) { $1.values.reduce($0) { $0 + $1.count } } }

    /// 9.2: nil past `limit` bytes. A copy made on the way to something else
    /// reads the clipboard on the main thread, and a large picture there, or a
    /// type the app that copied it only makes now, held AOM for as long.
    static func bounded(_ pasteboard: NSPasteboard, limit: Int = 16 << 20) -> PasteboardSnapshot? { read(pasteboard, limit: limit) }

    /// `complete`: also nil when a type can't be read, which would be lost.
    fileprivate static func read(_ pasteboard: NSPasteboard, limit: Int, complete: Bool = false) -> PasteboardSnapshot? {
        var left = limit
        var items: [[String: Data]] = []
        let contents = pasteboard.pasteboardItems
        if contents == nil, pasteboard.types?.isEmpty == false { return nil }
        for item in contents ?? [] {
            var entry: [String: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else {
                    if complete { return nil }
                    continue
                }
                guard data.count <= left else { return nil }
                left -= data.count
                entry[type.rawValue] = data
            }
            items.append(entry)
        }
        return PasteboardSnapshot(items: items)
    }

    /// The clipboard's items as they are, or nil when an item can't be
    /// copied whole (a promised or lazily provided type), so putting it
    /// back would lose something (Codex: check before writing).
    ///
    /// 7.27: a clipboard over 16 MB (a large image or file) is not copied
    /// aside just to paste a snippet; the snippet is typed instead.
    static func whole(_ pasteboard: NSPasteboard = .general) -> PasteboardSnapshot? { read(pasteboard, limit: 16 << 20, complete: true) }
    static let expiryType = "com.allofmacos.private-copy-expiry"
    static func privateText(_ text: String) -> [String: Data] {
        [NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8),
         "org.nspasteboard.ConcealedType": Data(), "org.nspasteboard.TransientType": Data()]
    }

    @discardableResult
    func restore(to pasteboard: NSPasteboard) -> Bool {
        pasteboard.clearContents()
        guard !items.isEmpty else { return true }
        // Restoring a temporary paste changes the version watched by the
        // original expiry timer. Keep its deadline across every restoration.
        let deadline = items.first?[Self.expiryType].flatMap { Double(String(decoding: $0, as: UTF8.self)) }
        if let deadline, !deadline.isFinite || deadline <= Date.timeIntervalSinceReferenceDate { return true }
        let restored: [NSPasteboardItem] = items.map { entry in
            let item = NSPasteboardItem()
            for (type, data) in entry { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        guard pasteboard.writeObjects(restored) else { return false }
        if let deadline {
            let written = pasteboard.changeCount
            let delay = min(90, max(0, deadline - Date.timeIntervalSinceReferenceDate))
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if pasteboard.changeCount == written { pasteboard.clearContents() }
            }
        }
        return true
    }
}

/// The macOS shortcuts the Spaces / Mission Control actions rely on. Read-only:
/// `com.apple.symbolichotkeys` is only ever read, never written.
struct SymbolicHotKey: Equatable {
    let id: Int
    let keyCode: UInt16
    let flags: CGEventFlags
    let isEnabled: Bool
    /// False when the preference file has no entry and the macOS default applies.
    let isConfigured: Bool
}

enum SymbolicHotKeys {
    static let missionControl = 32, appWindows = 33, showDesktop = 36, spaceLeft = 79, spaceRight = 81
    static func desktop(_ number: Int) -> Int { 117 + number } // 118…126 = Desktop 1…9

    /// Defaults macOS applies when the user has never touched the shortcut.
    static func defaultKey(_ id: Int) -> SymbolicHotKey? {
        let control = CGEventFlags.maskControl.rawValue
        let fn = CGEventFlags.maskSecondaryFn.rawValue
        func make(_ code: UInt16, _ flags: UInt64, _ enabled: Bool) -> SymbolicHotKey {
            SymbolicHotKey(id: id, keyCode: code, flags: CGEventFlags(rawValue: flags), isEnabled: enabled, isConfigured: false)
        }
        switch id {
        case missionControl: return make(126, control | fn, true)
        case appWindows: return make(125, control | fn, true)
        case showDesktop: return make(103, fn, true)
        case spaceLeft: return make(123, control | fn, true)
        case spaceRight: return make(124, control | fn, true)
        case 118...126:
            let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
            return make(digits[id - 118], control, false)
        default: return nil
        }
    }

    /// Resolves one shortcut from the `AppleSymbolicHotKeys` dictionary.
    static func hotKey(id: Int, in table: [String: Any]?) -> SymbolicHotKey? {
        guard let entry = table?[String(id)] as? [String: Any] else { return defaultKey(id) }
        let enabled = (entry["enabled"] as? Bool) ?? ((entry["enabled"] as? NSNumber)?.boolValue ?? false)
        guard let value = entry["value"] as? [String: Any],
              let parameters = value["parameters"] as? [Any], parameters.count >= 3,
              let code = (parameters[1] as? NSNumber)?.intValue, (0...0xFFFF).contains(code),
              let flags = (parameters[2] as? NSNumber)?.uint64Value else {
            return defaultKey(id).map { SymbolicHotKey(id: id, keyCode: $0.keyCode, flags: $0.flags, isEnabled: enabled, isConfigured: true) }
        }
        return SymbolicHotKey(id: id, keyCode: UInt16(code), flags: CGEventFlags(rawValue: flags), isEnabled: enabled, isConfigured: true)
    }

    static func load() -> [String: Any]? {
        CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString) as? [String: Any]
    }

    /// Shown once, the first time an action needs a shortcut that is switched off.
    static let hintShownKey = "AOMSpaceShortcutHintShown"
    static func hintText(for id: Int) -> String {
        "Turn this on in System Settings › Keyboard › Keyboard Shortcuts › Mission Control, then try again."
        + (id >= 118 ? " (Switch to Desktop N)" : "")
    }
}

/// Permission state that decides whether an action really did something.
///
/// macOS drops synthetic keyboard and mouse events without telling the
/// sender when the app may not post events (the Accessibility permission).
/// Until 3.3.1 every click, key, scroll and paste action then reported
/// success (3.3.1, alongside audit 2026-10-28 F09). The checks are injectable so tests can
/// prove the denied paths without posting anything.
enum ActionPermissions {
    nonisolated(unsafe) static var postEventCheck: () -> Bool = { CGPreflightPostEventAccess() }
    nonisolated(unsafe) static var screenRecordingCheck: () -> Bool = { CGPreflightScreenCaptureAccess() }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: (value: Bool, at: TimeInterval)?

    /// Cached for a second: scrolls and repeated keys post many events.
    static var canPostEvents: Bool {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock(); defer { lock.unlock() }
        if let cached, now - cached.at < 1 { return cached.value }
        let value = postEventCheck()
        cached = (value, now)
        return value
    }

    static var canRecordScreen: Bool { screenRecordingCheck() }

    /// What a refused Record Screen shows: a HUD and the system prompt (the
    /// prompt appears once per app; later it only opens nothing). Tests
    /// replace it so no prompt or panel appears.
    nonisolated(unsafe) static var screenRecordingDenied: () -> Void = {
        DispatchQueue.main.async {
            GestureHUD.shared.show(title: "Screen Recording Permission Needed",
                                   detail: "Allow All of MacOS in System Settings › Privacy & Security › Screen & System Audio Recording.")
            _ = CGRequestScreenCaptureAccess()
        }
    }

    static let postEventsDenied = "AOM needs the Accessibility permission to send keys and clicks (System Settings › Privacy & Security › Accessibility)."
    static let screenRecordingDeniedMessage = "AOM needs the Screen Recording permission to record (System Settings › Privacy & Security › Screen & System Audio Recording)."
}

/// How a batch action reports: success only when something was attempted and
/// nothing failed. A partly done batch used to count as success as soon as
/// one item worked (3.3.1, alongside audit 2026-10-28 F09).
enum ActionOutcome {
    static func batch(attempted: Int, failed: Int) -> Bool { attempted > 0 && failed == 0 }
}


/// Screen rectangles supplied here use Quartz/Accessibility top-left coordinates.
enum PointerGeometry {
    static func visibleFrame(at point: CGPoint, screens: [(frame: CGRect, visible: CGRect)]) -> CGRect {
        screens.first { $0.frame.contains(point) }?.visible ?? screens.first?.visible ?? .zero
    }
}
