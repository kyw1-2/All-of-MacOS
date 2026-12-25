import AOMCore
import Foundation
import AppKit

enum ExecutionPolicy: String, Codable, CaseIterable {
    case ignoreWhileRunning = "Ignore while running"
    case restart = "Restart"
    case parallel = "Parallel (up to 4)"
}
/// When a keyboard trigger fires relative to the physical key.
///
/// `longPress` and `quickRelease` use the global Long Press Duration / Max
/// Quick Release Time (see `TriggerKeyHold`). Older presets only contain the
/// first two raw values, which still decode unchanged.
enum KeyboardPhase: String, Codable, CaseIterable {
    case keyDown = "Key down", keyUp = "Key up"
    case longPress = "Long press", quickRelease = "Quick release"
}

/// Physical key sequence stroke. Modifier-only presses use their native
/// keycodes (e.g. left Command = 55), not a fake printable shortcut.
///
/// `isRequired` mirrors BTT's `BTTKEYRequired`: an optional stroke may appear
/// in the sequence but does not have to. Older presets omit the key, and a
/// missing key must mean "required" so they keep matching as before.
struct KeySequenceStroke: Codable, Hashable {
    var keyCode: UInt16
    var modifiers: UInt
    var isRequired: Bool = true
    var displayName: String {
        if [54, 55].contains(keyCode) { return "⌘" }
        if [58, 61].contains(keyCode) { return "⌥" }
        if [59, 62].contains(keyCode) { return "⌃" }
        if [56, 60].contains(keyCode) { return "⇧" }
        if keyCode == 63 { return "fn" }
        return KeyboardShortcut(keyCode: keyCode, modifiers: NSEvent.ModifierFlags(rawValue: modifiers)).displayString
    }

    init(keyCode: UInt16, modifiers: UInt, isRequired: Bool = true) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isRequired = isRequired
    }

    enum CodingKeys: String, CodingKey { case keyCode, modifiers, isRequired }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try container.decode(UInt16.self, forKey: .keyCode)
        modifiers = try container.decode(UInt.self, forKey: .modifiers)
        // Absent means required: every preset written before optional strokes
        // existed must keep its original meaning.
        isRequired = try container.decodeIfPresent(Bool.self, forKey: .isRequired) ?? true
    }
}

/// Normalized on-canvas stroke coordinates. Existing preset decoding remains valid.
struct DrawingPoint: Codable, Hashable {
    var x: Double
    var y: Double
}

enum ScreenCorner: String, Codable, CaseIterable, Identifiable {
    case topLeft = "Top Left", topRight = "Top Right", bottomLeft = "Bottom Left", bottomRight = "Bottom Right"
}
enum ScreenEdge: String, Codable, CaseIterable, Identifiable {
    case top = "Top", bottom = "Bottom", left = "Left", right = "Right"
}

/// Scheduled and system-event triggers. These have no physical input, so they
/// fire from a monitor that watches time or device state rather than from the
/// trackpad, keyboard, or mouse path.
enum SystemTriggerKind: Codable, Hashable {
    /// Fires once a day at the given local time.
    case daily(hour: Int, minute: Int)
    /// Fires on selected weekdays (1 = Sunday ... 7 = Saturday) at the given time.
    case weekly(days: [Int], hour: Int, minute: Int)
    /// Fires every N minutes while enabled, anchored to when it was registered.
    case everyMinutes(Int)
    case everyMinutesInWindow(interval: Int, window: TriggerTimeWindow)
    /// Fires when the display configuration changes: a display connects or disconnects.
    case displayChanged
    /// Fires when the set of running applications changes in a way that matches.
    case appLaunched(String)     // bundle identifier
    case appQuit(String)
    /// Fires when the Mac switches between AC power and battery.
    case powerSourceChanged(ac: Bool)
    /// Fires when the screensaver starts or the screen locks.
    case screenLocked
    case screenUnlocked

    // MARK: BTT §2.6 additions. Every payload that can be "any" uses an empty
    // string (or 0) so a trigger can be created without choosing one.
    case systemWillSleep
    case systemDidWake
    /// The frontmost app changed to / away from this bundle id ("" = any app).
    case appActivated(String)
    case appDeactivated(String)
    case screensaverStarted
    case screensaverStopped
    case activeSpaceChanged
    /// Battery charge crossed below / above the percentage (1...99).
    case batteryBelow(Int)
    case batteryAbove(Int)
    /// Wi-Fi joined / left a network. `ssid` "" = any network. Reading the
    /// network NAME needs Location permission; without it only "any" works.
    case wifiConnected(ssid: String)
    case wifiDisconnected(ssid: String)
    /// A USB / Bluetooth device appeared or went away; `name` is a
    /// case-insensitive substring filter ("" = any device).
    case usbConnected(name: String)
    case usbDisconnected(name: String)
    case bluetoothConnected(name: String)
    case bluetoothDisconnected(name: String)
    case inputSourceChanged
    case audioOutputChanged
    case clipboardChanged
    /// A file, or the immediate contents of a folder, was modified.
    case fileDidChange(path: String)
    /// The pointer rested in a screen corner / on a screen edge for `dwellMs`.
    /// Edge hover requires being within `minDistance` px of the edge.
    case screenCornerHover(corner: ScreenCorner, dwellMs: Int)
    case screenEdgeHover(edge: ScreenEdge, dwellMs: Int, minDistance: Int)
    /// A workflow variable changed value ("" = any variable).
    case variableChanged(name: String)
    /// MIDI 1 channel-voice message (see `MIDIMessageType` for the filters).
    /// Channel 0 means any channel; number -1 means any note, controller or program.
    case midiMessage(device: String, status: Int, channel: Int, number: Int, minimumValue: Int, maximumValue: Int)
    case gamepadButton(device: String, control: String, pressed: Bool)
    case hidInput(vendorID: Int, productID: Int, usagePage: Int, usage: Int, minimumValue: Int, maximumValue: Int)
    /// Force Touch trackpad pressure reached stage 1 (the click) or stage 2
    /// (the deep press). Fires once per press; see `PressureStageTracker`.
    case forceTouchStage(stage: Int)
    /// 7.22: the default microphone starts (`active`) or stops being used by
    /// any app — a call or a meeting starting or ending.
    case microphoneInUse(active: Bool)
    /// 9.4 (E2): the first camera turns on, or the last one off.
    case cameraInUse(active: Bool)
    /// 9.5: an app begins to play sound, or stops ("" = the first of all, or the last).
    case appSound(String, playing: Bool)
    /// 7.22: `text` appears on the display under the pointer, checked by
    /// on-device text recognition every `intervalSeconds` (2–60) while the
    /// screen changes. Needs Screen Recording permission.
    case screenTextAppears(text: String, intervalSeconds: Int)
    /// 7.23 (the 7.22 open item): the same, read only in `area` — the front
    /// window or a region picked on screen — so a toast in a corner or one
    /// app's status line is watched without the rest of the screen.
    case screenTextAppearsIn(text: String, intervalSeconds: Int, area: ScreenTextArea)

    static let screenTextIntervalRange = 2...60

    /// 7.31: the one encoding of a screen-text trigger (the add sheet and the
    /// editor share it): the whole display keeps the 7.22 case.
    static func screenText(_ text: String, interval: Int, area: ScreenTextArea) -> SystemTriggerKind {
        area == .display ? .screenTextAppears(text: text, intervalSeconds: interval)
                         : .screenTextAppearsIn(text: text, intervalSeconds: interval, area: area)
    }

    /// The text, interval and area of a screen-text trigger; nil for other kinds.
    var screenTextParts: (text: String, interval: Int, area: ScreenTextArea)? {
        switch self {
        case .screenTextAppears(let text, let interval): return (text, interval, .display)
        case .screenTextAppearsIn(let text, let interval, let area): return (text, interval, area)
        default: return nil
        }
    }

    var displayName: String {
        switch self {
        case .midiMessage(_, let status, let channel, let number, _, _):
            let type = MIDIMessageType(rawValue: status)
            let name = type?.shortTitle ?? String(format: "status 0x%02X", status)
            let what = type?.numberTitle.map { number < 0 ? " · any \($0.lowercased())" : " \(number)" } ?? ""
            return "MIDI \(name)\(what) · channel \(channel == 0 ? "any" : String(channel))"
        case .forceTouchStage(let stage):
            return stage == 2 ? "Force Touch stage 2 (deep press)" : "Force Touch stage \(stage) (click)"
        case .hidInput(let vendor, let product, let page, let usage, _, _): return "HID \(vendor):\(product) · \(page)/\(usage)"
        case .gamepadButton(_, let control, let pressed): return "Gamepad \(control) \(pressed ? "pressed" : "released")"
        case .daily(let h, let m): return String(format: "Every day at %02d:%02d", h, m)
        case .weekly(let days, let h, let m):
            let names = SystemTriggerKind.weekdayNames(days)
            return String(format: "%@ at %02d:%02d", names, h, m)
        case .everyMinutesInWindow(let n, _): return "Every \(n) minutes in time window"
        case .everyMinutes(let n): return n == 1 ? "Every minute" : "Every \(n) minutes"
        case .displayChanged: return "Display configuration changes"
        case .appLaunched(let id): return "App launches: \(SystemTriggerKind.appName(id))"
        case .appQuit(let id): return "App quits: \(SystemTriggerKind.appName(id))"
        case .powerSourceChanged(let ac): return ac ? "Power connected" : "Switched to battery"
        case .screenLocked: return "Screen locks"
        case .screenUnlocked: return "Screen unlocks"
        case .systemWillSleep: return "Mac is about to sleep"
        case .systemDidWake: return "Mac wakes from sleep"
        case .appActivated(let id): return id.isEmpty ? "Any app becomes active" : "App becomes active: \(SystemTriggerKind.appName(id))"
        case .appDeactivated(let id): return id.isEmpty ? "Any app becomes inactive" : "App becomes inactive: \(SystemTriggerKind.appName(id))"
        case .screensaverStarted: return "Screensaver starts"
        case .screensaverStopped: return "Screensaver stops"
        case .activeSpaceChanged: return "Active space changes"
        case .batteryBelow(let p): return "Battery drops below \(p)%"
        case .batteryAbove(let p): return "Battery rises above \(p)%"
        case .wifiConnected(let s): return s.isEmpty ? "Wi-Fi connects" : "Wi-Fi connects: \(s)"
        case .wifiDisconnected(let s): return s.isEmpty ? "Wi-Fi disconnects" : "Wi-Fi disconnects: \(s)"
        case .usbConnected(let n): return n.isEmpty ? "USB device connects" : "USB device connects: \(n)"
        case .usbDisconnected(let n): return n.isEmpty ? "USB device disconnects" : "USB device disconnects: \(n)"
        case .bluetoothConnected(let n): return n.isEmpty ? "Bluetooth device connects" : "Bluetooth device connects: \(n)"
        case .bluetoothDisconnected(let n): return n.isEmpty ? "Bluetooth device disconnects" : "Bluetooth device disconnects: \(n)"
        case .inputSourceChanged: return "Input source changes"
        case .audioOutputChanged: return "Audio output device changes"
        case .clipboardChanged: return "Clipboard changes"
        case .fileDidChange(let path): return path.isEmpty ? "File or folder changes" : "File changes: \((path as NSString).lastPathComponent)"
        case .screenCornerHover(let c, _): return "Pointer hovers \(c.rawValue.lowercased()) screen corner"
        case .screenEdgeHover(let e, _, _): return "Pointer hovers \(e.rawValue.lowercased()) screen edge"
        case .variableChanged(let n): return n.isEmpty ? "Any variable changes" : "Variable changes: \(n)"
        case .microphoneInUse(let active): return active ? "Microphone turns on" : "Microphone turns off"
        case .cameraInUse(let active): return active ? "Camera turns on" : "Camera turns off"
        case .appSound(let id, let playing):
            let name = id.isEmpty ? "Any app" : SystemTriggerKind.appName(id)
            return playing ? "\(name) starts playing sound" : id.isEmpty ? "No app plays sound any more" : "\(name) stops playing sound"
        case .screenTextAppears(let text, _): return text.isEmpty ? "Text appears on screen" : "Text appears on screen: \(text)"
        case .screenTextAppearsIn(let text, _, let area): return "Text appears \(area.phrase): \(text)"
        }
    }

    static func weekdayNames(_ days: [Int]) -> String {
        let symbols = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let sorted = days.filter { (1...7).contains($0) }.sorted()
        if sorted.isEmpty { return "No days" }
        if sorted == Array(1...7) { return "Every day" }
        if sorted == [2, 3, 4, 5, 6] { return "Weekdays" }
        if sorted == [1, 7] { return "Weekends" }
        return sorted.map { symbols[$0] }.joined(separator: ", ")
    }

    private static func appName(_ bundleID: String) -> String { AOMAppDisplayName.name(bundleID) }
}

enum TriggerInput: Codable, Hashable {
    case trackpadGesture(TrackpadGesture)
    case keyboardShortcut(KeyboardShortcut)
    case keySequence([KeySequenceStroke])
    /// Text expansion (espanso / BTT Typed Strings parity): typing the
    /// abbreviation in any app erases it and types the replacement.
    case typedString(TypedStringSpec)
    case mouseButton(MouseButton)
    /// Richer Normal Mouse trigger (any button, multi-click, long press, drag
    /// direction, scroll). `.mouseButton` stays for buttons 3-7 single presses
    /// so every existing preset decodes and behaves exactly as before.
    case mouse(MouseTriggerSpec)
    case drawingPattern(String)
    case namedTrigger(String)
    case systemEvent(SystemTriggerKind)

    var displayName: String {
        switch self {
        case .trackpadGesture(let gesture): return gesture.rawValue
        case .keyboardShortcut(let shortcut): return shortcut.displayString
        case .keySequence(let strokes): return strokes.map(\.displayName).joined(separator: " → ")
        case .typedString(let spec): return "Typed “\(spec.abbreviation)”"
        case .mouseButton(let button): return button.rawValue
        case .mouse(let spec): return spec.displayName
        case .drawingPattern(let name): return "Drawing: \(name)"
        case .namedTrigger(let name): return name
        case .systemEvent(let kind): return kind.displayName
        }
    }

    var category: TriggerCategory {
        switch self {
        case .trackpadGesture: return .trackpad
        case .keyboardShortcut, .keySequence, .typedString: return .keyboard
        case .mouseButton, .mouse: return .normalMouse
        case .drawingPattern: return .drawings
        case .namedTrigger, .systemEvent: return .otherTriggers
        }
    }
}

/// A text-expansion rule. The replacement is typed in place of the
/// abbreviation; when it is empty the trigger's own actions run instead.
struct TypedStringSpec: Codable, Hashable {
    var abbreviation: String
    var replacement: String = ""
    /// 7.3: 2 reads {clipboard}, {date}, {cursor}, {arg:name} … in the
    /// replacement (SnippetTemplate); nil (every snippet saved before) types
    /// it literally, braces and all.
    var syntax: Int? = nil
    var displayName: String { "Typed “\(abbreviation)”" }
    var usesPlaceholders: Bool { syntax == SnippetTemplate.currentSyntax }
}

struct Trigger: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var input: TriggerInput {
        didSet { if valueBindingIssue != nil { isEnabled = false } }
    }
    var actions: [TriggerAction]
    var isEnabled: Bool {
        didSet { if isEnabled && valueBindingIssue != nil { isEnabled = false } }
    }
    var appBundleID: String? // nil means global unless activationGroupID is set
    var activationGroupID: UUID?
    var order: Int
    var isFavorite = false
    var suppressClick: Bool
    var hapticFeedback: Bool = false
    // nil preserves legacy wildcard behavior; zero explicitly requires no modifiers.
    var requiredModifiers: UInt?
    var executionPolicy: ExecutionPolicy = .ignoreWhileRunning
    var keyboardPhase: KeyboardPhase = .keyDown
    var repeatWhileHeld: Bool = false
    var holdDelayMs: Int = 400
    var holdIntervalMs: Int = 150
    var sequenceMaxGapMs: Int = 450
    /// When false the required strokes may arrive in any order, matching BTT's
    /// `BTTKEYOrderRelevant`. Absent means order matters.
    var sequenceOrderRelevant: Bool = true
    var sequenceHoldMs: Int = 0 // A one-key sequence fires after this uninterrupted hold, if > 0.
    /// Keyboard shortcuts: 1 (default) runs on the first press, 2 requires a
    /// quick second press. A shortcut that carries both kinds defers the
    /// single-press trigger for one multi-click window and cancels it when the
    /// second press lands, so a double press never runs both actions.
    var pressCount: Int = 1
    var drawingSamples: [[DrawingPoint]] = [] // User-drawn templates for .drawingPattern
    var drawingCertainty: Double = 0.7
    var drawingIgnoreDirection: Bool = false
    // MARK: Trigger-level options (BTT parity). All default to "off" so presets
    // written before they existed behave exactly as before.
    /// Free-form note shown in the editor (BTT's trigger description).
    var notes: String = ""
    /// Wait this long after the trigger is recognized before running its
    /// actions (BTTDelayBeforeTriggering). 0 = immediately.
    var delayBeforeTriggeringMs: Int = 0
    /// Keyboard shortcuts: minimum / maximum time the key must be held
    /// (BTTKeyboardShortcutMinTime / MaxTime). 0 = no limit.
    var minHoldMs: Int = 0
    var maxHoldMs: Int = 0
    /// Trackpad "Long Touch": how long the fingers must rest, in ms (BTT 0.1–5 s, default 0.5 s).
    var longTouchDurationMs: Int = 500
    /// 9.5: a daily or weekly time that passed while the Mac slept or AOM
    /// wasn't open is made up for, once.
    var runsWhenMissed = false
    /// Display-only color tag; the engine never reads it. Free-form name or hex.
    var colorLabel: String?
    /// Display-only grouping folder name; the engine never reads it.
    var folder: String?
    /// When set, the trigger's input drives this continuous value instead of
    /// running its actions (MIDI CC/Pitch Bend/pressure, Force Touch stages,
    /// Scroll Up/Down). nil keeps the ordinary discrete trigger.
    private var savedBinding: SavedTriggerBinding?
    var valueBinding: ContinuousValueBinding? {
        get {
            guard case let .mapped(value)? = savedBinding else { return nil }
            return value
        }
        set {
            // A missing editor value must not erase an unreadable mapping.
            if case .preserved? = savedBinding, newValue == nil { return }
            savedBinding = newValue.map(SavedTriggerBinding.mapped)
            if valueBindingIssue != nil { isEnabled = false }
        }
    }

    var valueBindingIssue: String? {
        switch savedBinding {
        case nil: return nil
        case .mapped(let value): return value.problem(for: input)
        case .preserved:
            return ContinuousValueBinding.supports(input)
                ? "The saved value binding can’t be read. Set a new one in Options before turning this automation on."
                : "This input can’t use the saved value binding. Open the preset in a compatible version."
        }
    }

    var supportsHold: Bool {
        switch input {
        case .keyboardShortcut, .mouseButton: return true
        case .mouse(let spec): return spec.kind == .click
        case .trackpadGesture(let g): return g.rawValue.contains("Click")
        default: return false
        }
    }
    var modifierLabel: String {
        guard let value = requiredModifiers else { return "Any modifiers" }
        if value == 0 { return "No modifiers" }
        let flags = NSEvent.ModifierFlags(rawValue: value)
        return [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"), (.function, "fn")]
            .filter { flags.contains($0.0) }.map { $0.1 }.joined()
    }

    init(name: String, input: TriggerInput, appBundleID: String? = nil) {
        self.id = UUID()
        self.name = name
        self.input = input
        self.actions = []
        self.isEnabled = true
        self.appBundleID = appBundleID
        self.activationGroupID = nil
        self.order = 0
        self.suppressClick = false
    }

    enum CodingKeys: String, CodingKey {
        case id, name, input, actions, isFavorite, isEnabled, appBundleID, activationGroupID, order, suppressClick, hapticFeedback, requiredModifiers, executionPolicy, keyboardPhase, repeatWhileHeld, holdDelayMs, holdIntervalMs, sequenceMaxGapMs, sequenceOrderRelevant, sequenceHoldMs, drawingSamples, drawingCertainty, drawingIgnoreDirection
        case notes, delayBeforeTriggeringMs, minHoldMs, maxHoldMs, colorLabel, folder, longTouchDurationMs
        case pressCount, runsWhenMissed
        case savedBinding = "valueBinding"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        input = try container.decode(TriggerInput.self, forKey: .input)
        actions = try container.decode([TriggerAction].self, forKey: .actions)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        appBundleID = try container.decodeIfPresent(String.self, forKey: .appBundleID)
        activationGroupID = try container.decodeIfPresent(UUID.self, forKey: .activationGroupID)
        order = try container.decode(Int.self, forKey: .order)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        suppressClick = try container.decodeIfPresent(Bool.self, forKey: .suppressClick) ?? false
        hapticFeedback = try container.decodeIfPresent(Bool.self, forKey: .hapticFeedback) ?? false
        requiredModifiers = try container.decodeIfPresent(UInt.self, forKey: .requiredModifiers)
        executionPolicy = try container.decodeIfPresent(ExecutionPolicy.self, forKey: .executionPolicy) ?? .ignoreWhileRunning
        keyboardPhase = try container.decodeIfPresent(KeyboardPhase.self, forKey: .keyboardPhase) ?? .keyDown
        repeatWhileHeld = try container.decodeIfPresent(Bool.self, forKey: .repeatWhileHeld) ?? false
        holdDelayMs = try container.decodeIfPresent(Int.self, forKey: .holdDelayMs) ?? 400
        holdIntervalMs = try container.decodeIfPresent(Int.self, forKey: .holdIntervalMs) ?? 150
        sequenceMaxGapMs = try container.decodeIfPresent(Int.self, forKey: .sequenceMaxGapMs) ?? 450
        sequenceOrderRelevant = try container.decodeIfPresent(Bool.self, forKey: .sequenceOrderRelevant) ?? true
        sequenceHoldMs = try container.decodeIfPresent(Int.self, forKey: .sequenceHoldMs) ?? 0
        pressCount = min(max(try container.decodeIfPresent(Int.self, forKey: .pressCount) ?? 1, 1), 2)
        drawingSamples = try container.decodeIfPresent([[DrawingPoint]].self, forKey: .drawingSamples) ?? []
        drawingCertainty = try container.decodeIfPresent(Double.self, forKey: .drawingCertainty) ?? 0.7
        drawingIgnoreDirection = try container.decodeIfPresent(Bool.self, forKey: .drawingIgnoreDirection) ?? false
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        delayBeforeTriggeringMs = max(0, try container.decodeIfPresent(Int.self, forKey: .delayBeforeTriggeringMs) ?? 0)
        minHoldMs = max(0, try container.decodeIfPresent(Int.self, forKey: .minHoldMs) ?? 0)
        maxHoldMs = max(0, try container.decodeIfPresent(Int.self, forKey: .maxHoldMs) ?? 0)
        longTouchDurationMs = min(max(try container.decodeIfPresent(Int.self, forKey: .longTouchDurationMs) ?? 500, 100), 5000)
        runsWhenMissed = try container.decodeIfPresent(Bool.self, forKey: .runsWhenMissed) ?? false
        colorLabel = try container.decodeIfPresent(String.self, forKey: .colorLabel)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        // Absent or null means ordinary actions. An unreadable binding never does.
        if container.contains(.savedBinding), try !container.decodeNil(forKey: .savedBinding) {
            if let value = try? container.decode(ContinuousValueBinding.self, forKey: .savedBinding),
               value.problem(for: input) == nil {
                // All fields have defaults. A legacy empty object uses those
                // defaults, but a wholly unfamiliar schema is not a volume map.
                let fields = try container.nestedContainer(keyedBy: ContinuousValueBinding.CodingKeys.self, forKey: .savedBinding)
                if fields.allKeys.isEmpty {
                    let raw = try container.decode([String: SavedTriggerBinding.JSON].self, forKey: .savedBinding)
                    if !raw.isEmpty {
                        savedBinding = .preserved(.object(raw))
                        isEnabled = false
                        return
                    }
                }
                savedBinding = .mapped(value)
            } else {
                savedBinding = .preserved(try container.decode(SavedTriggerBinding.JSON.self, forKey: .savedBinding))
                isEnabled = false
            }
        }
    }

    var displayName: String {
        if name.isEmpty {
            return input.displayName
        }
        return name
    }
}

/// Preserve unsupported JSON under the original key through both the preset
/// and the trackpad store. Regular bindings retain their existing wire format.
private enum SavedTriggerBinding: Hashable, Encodable {
    case mapped(ContinuousValueBinding)
    case preserved(JSON)

    func encode(to encoder: Encoder) throws {
        switch self {
        case .mapped(let value): try value.encode(to: encoder)
        case .preserved(let json): try json.encode(to: encoder)
        }
    }

    /// For unrecognized or invalid bindings only; never interpreted as actions.
    enum JSON: Hashable, Codable {
        case object([String: JSON]), array([JSON]), text(String), boolean(Bool), number(Decimal), real(Double), null

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .null }
            else if let flag = try? c.decode(Bool.self) { self = .boolean(flag) }
            else if let text = try? c.decode(String.self) { self = .text(text) }
            else if let number = try? c.decode(Decimal.self) { self = .number(number) }
            else if let number = try? c.decode(Double.self) { self = .real(number) }
            else if let object = try? c.decode([String: JSON].self) { self = .object(object) }
            else { self = .array(try c.decode([JSON].self)) }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .object(let value): try c.encode(value)
            case .array(let value): try c.encode(value)
            case .text(let value): try c.encode(value)
            case .boolean(let value): try c.encode(value)
            case .number(let value): try c.encode(value)
            case .real(let value): try c.encode(value)
            case .null: try c.encodeNil()
            }
        }
    }
}

enum TriggerSortMode: String, CaseIterable { case manual = "Manual", alphabetical = "Alphabetical" }

enum TriggerListQuery {
    static func sorted(_ triggers: [Trigger], mode: TriggerSortMode) -> [Trigger] {
        triggers.sorted {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite }
            if mode == .manual && $0.order != $1.order { return $0.order < $1.order }
            let comparison = $0.displayName.localizedStandardCompare($1.displayName)
            if comparison != .orderedSame { return comparison == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

/// 7.23: where a screen-text trigger reads.
enum ScreenTextArea: Codable, Hashable {
    /// The display under the pointer (the 7.22 behaviour).
    case display
    /// The frontmost app's front window.
    case frontWindow
    /// A fixed region in global top-left coordinates.
    case region(x: Double, y: Double, width: Double, height: Double)

    var phrase: String {
        switch self {
        case .display: "on screen"
        case .frontWindow: "in the front window"
        case .region(_, _, let w, let h): "in a \(Int(w))×\(Int(h)) region"
        }
    }

    var rect: CGRect? {
        if case .region(let x, let y, let w, let h) = self, w >= 8, h >= 8 { return CGRect(x: x, y: y, width: w, height: h) }
        return nil
    }
}
