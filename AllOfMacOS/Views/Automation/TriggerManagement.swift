import AOMCore
import SwiftUI

/// A trigger's copy: new ids for it and every action (7.60, line audit W16:
/// nothing read the old `copied` state).
enum TriggerClipboard {
    static func duplicate(_ source: Trigger) -> Trigger {
        var copy = source
        copy.id = UUID()
        copy.actions = source.actions.map(ActionTree.duplicate)
        return copy
    }
}

enum GestureSensitivity {
    static let globalVelocityKey = "AOMGlobalSwipeMinVelocity"
    private static let known = AOMLocked<(generation: UInt64, speeds: [TrackpadGesture: Double])>((0, [:]))

    /// 9.3.1: the app's own setting, read again only after a setting changed. A
    /// slow scroll with a swipe trigger asked for two of them with every frame.
    static func velocity(for gesture: TrackpadGesture) -> Double {
        let generation = AOMDefaultsGeneration.current
        let kept = known.value
        if kept.generation == generation, let speed = kept.speeds[gesture] { return speed }
        let speed = velocity(for: gesture, defaults: .standard)
        known.withValue {
            if $0.generation != generation { $0 = (generation, [:]) }
            $0.speeds[gesture] = speed
        }
        return speed
    }

    static func velocity(for gesture: TrackpadGesture, defaults: UserDefaults) -> Double {
        let individual = defaults.double(forKey: "AOMSwipeMinVelocity_\(gesture.rawValue)")
        let global = defaults.double(forKey: globalVelocityKey)
        let value = individual.isFinite && individual > 0 ? individual : (global.isFinite && global > 0 ? global : 200)
        return min(2000, max(50, value))
    }
}

struct GestureSettingsView: View {
    /// The gesture's own page has these two sliders as well. 9.16: each page had
    /// a range of its own, and a value past the other's end jumped when touched.
    static let restRange = 0.02...0.5, dragRange = 10.0...1000

    @ObservedObject private var suppression = TriggerSuppression.shared
    @AppStorage("AOMGlobalSwipeMinVelocity") private var velocity = 200.0
    @AppStorage("AOMTipTapMinRestTime") private var tipTap = 0.12
    @AppStorage("AOMPressDragThreshold") private var drag = 300.0
    @AppStorage("AOMKeyboardLongPressMs") private var longPress = 500
    @AppStorage("AOMKeyboardQuickReleaseMaxMs") private var quickRelease = 250
    @AppStorage("AOMKeyboardDoublePressMs") private var doublePress = TriggerTimingSettings.keyboardDoublePressMs()
    @AppStorage("AOMMouseLongPressMs") private var mouseLongPress = 500
    @AppStorage("AOMMouseDragThresholdPx") private var mouseDrag = 40
    @AppStorage("AOMForcePressEnabled") private var forcePressEnabled = false
    @AppStorage("AOMForcePressThreshold") private var forcePressThreshold = 0.95

    var body: some View {
        // Sentence-case section titles, like every other settings pane.
        Form {
            Section("Trackpad sensitivity") {
                LabeledContent("Default swipe minimum speed", value: "\(Int(velocity)) pt/s")
                Slider(value: $velocity, in: 50...2000, step: 50)
                AOMFootnote("Lower speeds catch gentler swipes", detail: "Lower speeds recognize gentler swipes. Individual swipe overrides take priority; choose Use Global Default in the trigger settings to remove an override.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                LabeledContent("TipTap resting time", value: "\(Int(tipTap * 1000)) ms")
                Slider(value: $tipTap, in: Self.restRange, step: 0.01)
                LabeledContent("Press-drag distance", value: "\(Int(drag)) pt")
                Slider(value: $drag, in: Self.dragRange, step: 10)
            }
            Section("Force Click") {
                Toggle("Recognize Force Click triggers", isOn: $forcePressEnabled)
                if forcePressEnabled {
                    LabeledContent("Pressure threshold", value: forcePressThreshold.formatted(.number.precision(.fractionLength(2))))
                    Slider(value: $forcePressThreshold, in: 0.5...1, step: 0.05)
                    // 9.3.1: a reading is 0 to 1 (`TouchFrameDecoder`), so nothing gets past that.
                    // The slider went to 1.5 until 9.16; one set there is still told.
                    if forcePressThreshold > 1.001 {
                        AOMEditorNote("No press reads above 1.00, so Force Click triggers never run with this threshold.", tone: .warning)
                    }
                }
                // Force Touch stage triggers (Other Triggers) read their own
                // pressure monitor, so this applies whether or not the
                // Force Click switch above is on.
                ForceTouchStageSettingsRow()
                AOMFootnote("Off, so ordinary clicks never count as force clicks", detail: "Off by default so ordinary clicks never count as force clicks. Turn it on when you assign a Force Click trigger.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            Section("Keyboard & mouse") {
                Stepper("Keyboard long press: \(longPress) ms", value: $longPress, in: 100...5000, step: 50)
                Stepper("Keyboard quick release: \(quickRelease) ms", value: $quickRelease, in: 50...2000, step: 50)
                Stepper("Keyboard double press: \(doublePress) ms", value: $doublePress, in: 150...1500, step: 25)
                Stepper("Mouse long press: \(mouseLongPress) ms", value: $mouseLongPress, in: 100...5000, step: 50)
                Stepper("Mouse drag distance: \(mouseDrag) px", value: $mouseDrag, in: 5...500, step: 5)
            }
            Section("Prevent accidental gestures") {
                Toggle("Ignore trackpad gestures briefly after typing", isOn: $suppression.settings.disableTrackpadAfterKeyEnabled)
                Stepper("After typing: \(suppression.settings.disableTrackpadAfterKeyMs) ms",
                        value: $suppression.settings.disableTrackpadAfterKeyMs, in: 50...5000, step: 50)
                    .disabled(!suppression.settings.disableTrackpadAfterKeyEnabled)
                Text("Ignore trackpad, mouse and drawing gestures while holding:")
                HStack {
                    modifier("⌘", .command, "Command"); modifier("⌥", .option, "Option")
                    modifier("⌃", .control, "Control"); modifier("⇧", .shift, "Shift"); modifier("fn", .function, "Function")
                }
            }
            Button("Restore Gesture Defaults") {
                velocity = 200; tipTap = 0.12; drag = 300
                longPress = 500; quickRelease = 250; mouseLongPress = 500; mouseDrag = 40
                // Back to following the macOS double-click speed.
                UserDefaults.standard.removeObject(forKey: TriggerTimingSettings.keyboardDoublePressKey)
                suppression.settings = TriggerSuppressionSettings()
            }
        }.formStyle(.grouped)
    }
    private func modifier(_ title: String, _ flag: NSEvent.ModifierFlags, _ name: String) -> some View {
        Toggle(title, isOn: Binding(get: { suppression.settings.disableWhileHoldingModifiers & flag.rawValue != 0 }, set: {
            if $0 { suppression.settings.disableWhileHoldingModifiers |= flag.rawValue }
            else { suppression.settings.disableWhileHoldingModifiers &= ~flag.rawValue }
        })).toggleStyle(.button)
            .accessibilityLabel(name)
            .help(name)
    }
}

struct WorkflowVariableCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandMenu("Automation") {
            Button("Workflow Variables…") { openWindow(id: "workflow-variables") }
        }
    }
}

struct WorkflowVariablesView: View {
    @State private var values = WorkflowVariables.snapshot()
    @State private var selection: String?
    @State private var name = ""
    @State private var value = ""
    @State private var error: String?
    var body: some View {
        // The window's title bar already says "Workflow Variables"; the page
        // starts with what they are for.
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMEditorNote("Shared by your automations and saved across restarts. Do not store passwords.")
            List(values.keys.sorted(), id: \.self, selection: $selection) { key in
                HStack { Text(key).font(AOMFont.mono); Spacer(); Text(values[key] ?? "").lineLimit(1).foregroundStyle(.aomGuide) }
                    .tag(key)
            }
            HStack(spacing: AOMSpace.x2) {
                TextField("Name", text: $name).frame(width: AOMRowControlMetrics.fieldWidth)
                TextField("Value", text: $value)
                Button("Save") {
                    if WorkflowVariables.set(name, value: value) { error = nil; refresh(); selection = name }
                    else { error = "Use 1–64 ASCII letters, digits or underscores; up to 512 characters per value and 128 variables." }
                }.disabled(name.isEmpty)
            }
            HStack(spacing: AOMSpace.x2) {
                Button("New") { selection = nil; name = ""; value = ""; error = nil }
                Button("Delete", role: .destructive) {
                    if let selection { WorkflowVariables.remove(selection) }
                    selection = nil; name = ""; value = ""; refresh()
                }.disabled(selection == nil)
                Spacer()
                Text("\(values.count) / 128")
                    .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
            }
            if let error { AOMEditorNote(error, tone: .danger) }
        }
        .padding(AOMSpace.x4).frame(minWidth: 560, minHeight: 360)
        .onChange(of: selection) { _, selected in
            if let selected { name = selected; value = values[selected] ?? ""; error = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkflowVariables.changed)) { _ in refresh() }
    }
    private func refresh() { values = WorkflowVariables.snapshot() }
}
