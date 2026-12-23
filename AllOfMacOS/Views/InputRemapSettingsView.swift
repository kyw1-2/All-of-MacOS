import AOMCore
import SwiftUI

/// Settings rows for the Hyper key, key remapping and wheel reversal. Each
/// change is applied at once through `InputRemapService`.
struct HyperKeyRow: View {
    @State private var enabled = InputRemapSettings.hyperEnabled
    @State private var source = InputRemapSettings.hyperSource
    @State private var tapEscape = InputRemapSettings.hyperTapEscape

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
            }
        }
        .onChange(of: enabled) { _, value in InputRemapSettings.hyperEnabled = value; InputRemapService.shared.apply() }
        .onChange(of: source) { _, value in InputRemapSettings.hyperSource = value; InputRemapService.shared.apply() }
        .onChange(of: tapEscape) { _, value in InputRemapSettings.hyperTapEscape = value; InputRemapService.shared.apply() }
    }
}

struct KeyRemapRow: View {
    @State private var remaps = InputRemapSettings.remaps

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
            if remaps.contains(where: { InputRemapSettings.hyperEnabled && $0.from == InputRemapSettings.hyperSource }) {
                Label("The Hyper key takes precedence over a remap of the same key.", systemImage: AOMTone.warning.symbol)
                    .font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
                    .padding(.leading, AOMSpace.rowSymbolInset).padding(.trailing, AOMSpace.rowInset)
                    .padding(.bottom, AOMSpace.x2)
            }
        }
        .onChange(of: remaps) { _, value in InputRemapSettings.remaps = value; InputRemapService.shared.apply() }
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
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Reverse mouse wheel", isOn: $wheel)
            AOMPopUp("Horizontal wheel", selection: $horizontal) {
                ForEach(HorizontalScrollMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("settings.scroll.horizontal", [
                "mode": horizontal.rawValue, "optionTitles": HorizontalScrollMode.allCases.map(\.title),
            ])
#endif
            Toggle("Reverse trackpad scrolling", isOn: $touch)
            AOMTokenField(tokens: $exceptions, placeholder: "Add an app bundle ID", suggestions: [],
                          normalize: { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .accessibilityLabel("Scroll exceptions")
            Button("Add App Exception…") {
                guard !ScrollControlsPreview.enabled else { return }
                let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"))
                guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier,
                      !exceptions.contains(id) else { return }
                exceptions.append(id)
            }
        }
        .padding()
        .onChange(of: wheel) { _, value in ScrollControlsPreview.apply { InputRemapSettings.reverseMouseWheel = value } }
        .onChange(of: touch) { _, value in ScrollControlsPreview.apply { InputRemapSettings.reverseTouchScroll = value } }
        .onChange(of: horizontal) { _, value in ScrollControlsPreview.apply { InputRemapSettings.horizontalScrollMode = value } }
        .onChange(of: exceptions) { _, value in ScrollControlsPreview.apply { InputRemapSettings.scrollExceptions = value } }
    }
}

struct PointerOptionsRow: View {
    @State private var linear = InputRemapSettings.linearMouse
    @State private var smooth = ScrollControlsPreview.enabled || InputRemapSettings.smoothMouseWheel
    @State private var smoothExceptions = ScrollControlsPreview.enabled
        ? ["com.example.DAW"] : InputRemapSettings.smoothScrollExceptions
    @State private var thumbWheel = InputRemapSettings.ugreenThumbWheel
    @State private var thumbWheelVolume = InputRemapSettings.ugreenThumbWheelVolume
    @State private var thumbWheelReversed = InputRemapSettings.ugreenThumbWheelReversed
    @ObservedObject private var engine = PointerAcceleration.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Linear external mouse movement", isOn: $linear)
            if engine.status != "Off" { Text(engine.status).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide) }
            Toggle("Smooth mouse wheel", isOn: $smooth)
            if smooth {
                AOMTokenField(tokens: $smoothExceptions, placeholder: "Apps that keep the raw wheel (bundle ID)",
                              suggestions: [], normalize: { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                    .accessibilityLabel("Smoothing exceptions")
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("settings.scroll.smoothing", ["enabled": smooth, "exceptions": smoothExceptions])
#endif
            }
            Toggle("Enable UGREEN side wheel (2B89:0912)", isOn: $thumbWheel)
            Toggle("Side wheel controls volume", isOn: $thumbWheelVolume)
                .disabled(!thumbWheel)
                .help("Off uses the original horizontal-scroll fallback")
            Toggle("Reverse UGREEN side-wheel direction", isOn: $thumbWheelReversed)
                .disabled(!thumbWheel)
                .help("Reverse the side wheel without reversing the main wheel")
            Text("Wheel changes require Accessibility permission.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .padding()
        .onChange(of: linear) { _, value in ScrollControlsPreview.apply { InputRemapSettings.linearMouse = value } }
        .onChange(of: smooth) { _, value in ScrollControlsPreview.apply { InputRemapSettings.smoothMouseWheel = value } }
        .onChange(of: smoothExceptions) { _, value in
            ScrollControlsPreview.apply { InputRemapSettings.smoothScrollExceptions = value }
        }
        .onChange(of: thumbWheel) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheel = value } }
        .onChange(of: thumbWheelVolume) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheelVolume = value } }
        .onChange(of: thumbWheelReversed) { _, value in ScrollControlsPreview.apply { InputRemapSettings.ugreenThumbWheelReversed = value } }
    }
}
