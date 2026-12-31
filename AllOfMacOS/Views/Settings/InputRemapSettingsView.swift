import AOMCore
import SwiftUI

/// Settings rows for the Hyper key, key remapping and wheel reversal. Each
/// change is applied at once through `InputRemapService`.
struct HyperKeyRow: View {
    @State private var enabled = InputRemapSettings.hyperEnabled
    @State private var source = InputRemapSettings.hyperSource
    @State private var tapEscape = InputRemapSettings.hyperTapEscape
    @State private var trusted = AOMPermissionCache.accessibilityTrusted

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubRowShell(icon: "command.square.fill", tint: .orange, title: "Hyper key",
                        subtitle: "Hold one key for ⌃⌥⇧⌘ in your own shortcuts",
                        onLabelTap: { enabled.toggle() }) {
                Toggle("", isOn: $enabled).labelsHidden().toggleStyle(AOMRowSwitchStyle())
                    .accessibilityLabel("Hyper key")
            }
            if enabled {
                // Its options, indented under the switch (e.3).
                HubRowShell(icon: "keyboard", tint: .orange, title: "Key", subtitle: "", indent: true) {
                    AOMPopUp("", selection: $source, fills: true) {
                        ForEach(HIDKey.hyperSources) { Text($0.title).tag($0.usage) }
                    }.labelsHidden().frame(width: AOMFeatureSize.keyPicker)
                        .accessibilityLabel("Key for the Hyper key")
                }
                HubRowShell(icon: "escape", tint: .orange, title: "Tap alone for Escape",
                            subtitle: "A quick press without another key sends Escape", indent: true,
                            onLabelTap: { tapEscape.toggle() }) {
                    Toggle("", isOn: $tapEscape).labelsHidden().toggleStyle(AOMRowSwitchStyle())
                        .accessibilityLabel("Tap alone for Escape")
                }
                // 9.3.1: macOS turns the key into F18 with or without it, so
                // without it Caps Lock was dead and nothing said why.
                if !trusted {
                    KeyRemapNote("Allow Accessibility in System Settings › Privacy & Security. Until then this key does nothing.")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityLost)) { _ in trusted = false }
        .onReceive(NotificationCenter.default.publisher(for: PermissionWatchdog.accessibilityRecovered)) { _ in trusted = true }
        .onChange(of: enabled) { _, value in InputRemapSettings.hyperEnabled = value; InputRemapService.shared.apply(); QuickInputSwitcher.shared.apply() }
        .onChange(of: source) { _, value in InputRemapSettings.hyperSource = value; InputRemapService.shared.apply(); QuickInputSwitcher.shared.apply() }
        .onChange(of: tapEscape) { _, value in InputRemapSettings.hyperTapEscape = value; InputRemapService.shared.apply() }
    }
}

/// What keeps a remapped key from doing what its row says.
private struct KeyRemapNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: AOMTone.warning.symbol)
            .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, AOMSpace.rowSymbolInset).padding(.trailing, AOMSpace.rowInset)
            .padding(.bottom, AOMSpace.x2)
    }
}

struct KeyRemapRow: View {
    @State private var remaps = InputRemapSettings.remaps
    /// 9.3.1: followed, so the note goes when the Hyper key above is turned off.
    @AppStorage("AOMHyperKeyEnabled") private var hyperEnabled = false
    @AppStorage("AOMHyperKeySource") private var hyperSource = 0x39
    @State private var failure: String?

    /// Keys with more than one row.
    static func repeated(_ remaps: [KeyRemap]) -> [UInt32] {
        var seen = Set<UInt32>(), twice: [UInt32] = []
        for remap in remaps where !seen.insert(remap.from).inserted && !twice.contains(remap.from) { twice.append(remap.from) }
        return twice
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubRowShell(icon: "arrow.left.arrow.right.square", tint: .blue, title: "Remap keys",
                        subtitle: remaps.isEmpty ? "Turn one key into another on every keyboard while AOM runs"
                                                 : "\(remaps.count) remapped key\(remaps.count == 1 ? "" : "s"); removed when AOM quits") {
                Button("Add") { remaps.append(KeyRemap(from: 0x39, to: 0x29)) }
                    .disabled(remaps.count >= 32)
            }
            ForEach($remaps) { $remap in
                HStack(spacing: AOMSpace.x2) {
                    AOMPopUp("From", selection: $remap.from, fills: true) {
                        ForEach(HIDKey.catalog) { Text($0.title).tag($0.usage) }
                    }.labelsHidden().frame(width: AOMFeatureSize.keyPicker)
                    Image(systemName: "arrow.right").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                    AOMPopUp("To", selection: $remap.to, fills: true) {
                        ForEach(HIDKey.catalog) { Text($0.title).tag($0.usage) }
                    }.labelsHidden().frame(width: AOMFeatureSize.keyPicker)
                    Spacer()
                    Button {
                        remaps.removeAll { $0.id == remap.id }
                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(AOMColor.textSecondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(HIDKey.title(remap.from)) remap")
                }
                // Indented to the "Remap keys" title, past its 20 pt symbol (e.3).
                .padding(.leading, AOMSpace.rowSymbolInset).padding(.trailing, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x1)
            }
            if hyperEnabled, remaps.contains(where: { Int($0.from) == hyperSource }) {
                KeyRemapNote("The Hyper key takes precedence over a remap of the same key.")
            }
            ForEach(Self.repeated(remaps), id: \.self) { key in
                KeyRemapNote("\(HIDKey.title(key)) has more than one row. The last one counts.")
            }
            if let failure { KeyRemapNote(failure) }
        }
        .onChange(of: remaps) { _, value in InputRemapSettings.remaps = value; apply() }
    }

    /// 9.3.1: says so when macOS doesn't take the keys. The rows looked the same.
    private func apply() {
        InputRemapService.shared.apply()
        InputRemapService.shared.outcome { failure = $0 }
    }
}

private enum ScrollControlsPreview {
    static var enabled: Bool {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-scroll-controls")
#else
        false
#endif
    }

    static func apply(_ settings: () -> Void) {
        guard !enabled else { return }
        settings()
        InputRemapService.shared.apply()
    }
}

struct ReverseWheelRow: View {
    @State private var wheel = InputRemapSettings.reverseMouseWheel
    @State private var touch = InputRemapSettings.reverseTouchScroll
    @State private var horizontal = ScrollControlsPreview.enabled ? .matchVertical : InputRemapSettings.horizontalScrollMode
    @State private var exceptions = InputRemapSettings.scrollExceptions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMToggleRow("Reverse mouse wheel", isOn: $wheel)
            AOMSettingRow("Horizontal wheel") {
                AOMPopUp("Horizontal wheel", selection: $horizontal) {
                    ForEach(HorizontalScrollMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("settings.scroll.horizontal", [
                "mode": horizontal.rawValue, "optionTitles": HorizontalScrollMode.allCases.map(\.title),
            ])
#endif
            AOMToggleRow("Reverse trackpad scrolling", isOn: $touch)
            AOMAppsField("Keep macOS’s direction in", empty: "No exceptions.", bundleIDs: $exceptions)
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
        }
        .onChange(of: wheel) { _, value in ScrollControlsPreview.apply { InputRemapSettings.reverseMouseWheel = value } }
        .onChange(of: touch) { _, value in ScrollControlsPreview.apply { InputRemapSettings.reverseTouchScroll = value } }
        .onChange(of: horizontal) { _, value in ScrollControlsPreview.apply { InputRemapSettings.horizontalScrollMode = value } }
        .onChange(of: exceptions) { _, value in ScrollControlsPreview.apply { InputRemapSettings.scrollExceptions = value } }
    }
}

/// 9.5: one mouse or trackpad and its own speed.
private struct PointerSpeedRow: View {
    let device: PointerAcceleration.Device
    let isLinear: Bool
    /// Nil: macOS's.
    @Binding var speed: Double?

    var body: some View {
        AOMSettingRow(device.name, symbol: device.isTrackpad ? "rectangle.and.hand.point.up.left" : "computermouse") {
            if isLinear {
                Text("Linear").foregroundStyle(AOMColor.textGuide)
            } else {
                HStack(spacing: AOMSpace.x2) {
                    Slider(value: Binding(get: { speed ?? device.speed }, set: { speed = ($0 * 16).rounded() / 16 }), in: PointerAcceleration.speeds)
                        .frame(width: 160)
                        .accessibilityLabel("Pointer speed of \(device.name)")
                    Button("Use macOS’s") { speed = nil }
                        .disabled(speed == nil)
                        .help("The speed set in System Settings for all mice, or all trackpads")
                }
            }
        }
        .help("AOM remembers this speed for \(device.name) and sets it whenever it is connected")
    }
}

/// 9.5: what a button does while it is held and the mouse moves.
struct ButtonDragRow: View {
    @AppStorage(ButtonDrag.buttons[0].key) private var middle = 0
    @AppStorage(ButtonDrag.buttons[1].key) private var back = 0
    @AppStorage(ButtonDrag.buttons[2].key) private var forward = 0
    @State private var exceptions = UserDefaults.standard.stringArray(forKey: ButtonDrag.exceptionsKey) ?? []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(zip(ButtonDrag.buttons, [$middle, $back, $forward])), id: \.0.number) { button, use in
                AOMSettingRow("Hold the \(button.title.lowercased()) and move", detail: button.number == 2 ? "Without moving it stays a click" : nil,
                              symbol: button.number == 2 ? "computermouse" : nil, indent: button.number != 2,
                              help: button.number == 2 ? "Scrolls: the page goes with the pointer in every direction, and glides on when you let go. Switches desktops: left and right go to the next desktop, up opens Mission Control, down shows the app’s windows. A button that one of your automations uses stays with it." : nil) {
                    AOMPopUp(button.title, selection: use) {
                        ForEach(ButtonDragTracker.Use.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                }
            }
            if middle + back + forward > 0 {
                AOMAppsField("Leave the buttons alone in", empty: "No exceptions.", bundleIDs: $exceptions)
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.vertical, AOMSpace.x2)
            }
        }
        .onChange(of: [middle, back, forward]) { _, _ in changed() }
        .onChange(of: exceptions) { _, value in
            UserDefaults.standard.set(value, forKey: ButtonDrag.exceptionsKey)
            changed()
        }
    }

    private func changed() { ScrollControlsPreview.apply {} }
}

struct PointerOptionsRow: View {
    @State private var linear = InputRemapSettings.linearMouse
    @State private var smooth = ScrollControlsPreview.enabled || InputRemapSettings.smoothMouseWheel
    @State private var smoothExceptions = ScrollControlsPreview.enabled
        ? ["com.example.DAW"] : InputRemapSettings.smoothScrollExceptions
    @State private var thumbWheel = InputRemapSettings.ugreenThumbWheel
    @State private var thumbWheelVolume = InputRemapSettings.ugreenThumbWheelVolume
    @State private var thumbWheelReversed = InputRemapSettings.ugreenThumbWheelReversed
    @State private var speeds = InputRemapSettings.pointerSpeeds
    @ObservedObject private var engine = PointerAcceleration.shared

    private var devices: [PointerAcceleration.Device] {
        PresetManager.isUIPreview ? [.init(id: "1", name: "MX Master 3S", isTrackpad: false, speed: 1), .init(id: "2", name: "Built-in Trackpad", isTrackpad: true, speed: 0.6875)]
            : engine.devices
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AOMSettingRow("Linear external mouse movement",
                          detail: ["Off", "On"].contains(engine.status) ? "The pointer goes as far as the hand, however fast it moves" : engine.status,
                          showsDivider: false, onLabelTap: { linear.toggle() }) {
                Toggle("Linear external mouse movement", isOn: $linear)
            }
            ForEach(devices) { device in
                PointerSpeedRow(device: device, isLinear: linear && !device.isTrackpad, speed: Binding(get: { speeds[device.id] }, set: { speeds[device.id] = $0 }))
            }
            AOMSettingRow("Smooth mouse wheel", detail: "Needs Accessibility access", onLabelTap: { smooth.toggle() }) {
                Toggle("Smooth mouse wheel", isOn: $smooth)
            }
            if smooth {
                AOMAppsField("Keep the raw wheel in", empty: "No exceptions.", bundleIDs: $smoothExceptions)
                    .padding(.horizontal, AOMSpace.rowInset)
                    .padding(.vertical, AOMSpace.x2)
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("settings.scroll.smoothing", ["enabled": smooth, "exceptions": smoothExceptions])
#endif
            }
            AOMSettingRow("UGREEN side wheel", detail: "Model 2B89:0912. Needs Accessibility access", onLabelTap: { thumbWheel.toggle() }) {
                Toggle("UGREEN side wheel", isOn: $thumbWheel)
            }
            Group {
                AOMSettingRow("Side wheel controls volume", detail: "Off scrolls sideways", indent: true,
                              onLabelTap: { if thumbWheel { thumbWheelVolume.toggle() } }) {
                    Toggle("Side wheel controls volume", isOn: $thumbWheelVolume)
                }
                AOMSettingRow("Reverse the side wheel", detail: "The main wheel stays as it is", indent: true,
                              onLabelTap: { if thumbWheel { thumbWheelReversed.toggle() } }) {
                    Toggle("Reverse the side wheel", isOn: $thumbWheelReversed)
                }
            }
            .dependentSetting(on: thumbWheel)
        }
        .onAppear { if !PresetManager.isUIPreview { engine.look() } }
        .onChange(of: linear) { _, value in ScrollControlsPreview.apply { InputRemapSettings.linearMouse = value } }
        .onChange(of: speeds) { _, value in ScrollControlsPreview.apply { InputRemapSettings.pointerSpeeds = value } }
        .onChange(of: smooth) { _, value in ScrollControlsPreview.apply { InputRemapSettings.smoothMouseWheel = value } }
        .onChange(of: smoothExceptions) { _, value in
            ScrollControlsPreview.apply { InputRemapSettings.smoothScrollExceptions = value }
        }
        .onChange(of: thumbWheel) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheel = value } }
        .onChange(of: thumbWheelVolume) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheelVolume = value } }
        .onChange(of: thumbWheelReversed) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheelReversed = value } }
    }
}
