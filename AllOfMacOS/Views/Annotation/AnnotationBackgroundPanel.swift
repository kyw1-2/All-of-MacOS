import AOMCore
import AppKit
import SwiftUI

/// The Background Tool as a left sidebar (CleanShot `ANBackgroundSettings`):
/// Presets · Gradients · Wallpapers · Blurred · Plain color · Padding / Inset /
/// Shadow / Corners · Auto-balance · Alignment · Ratio.
struct AnnotationBackgroundPanel: View {
    @Binding var background: AnnotationBackground
    /// Opens one undo step before a discrete change (or a slider drag). What
    /// follows under the same name belongs to it, until `held` ends it.
    let beginChange: (String?) -> Void
    /// A slider was taken or let go.
    let held: (Bool) -> Void
    /// A small copy of the screenshot for the "Blurred" swatch.
    let screenshotThumbnail: CGImage?
    let onClose: () -> Void

    /// Read when the panel shows (9.2: with each drawing of the editor, to be
    /// thrown away but for the first).
    @State private var store = AnnotationBackgroundPresetStore()
    @StateObject private var toast = AOMToastModel()
    @State private var selectedPresetID: UUID?
    @State private var wallpapers: [AnnotationWallpaperLibrary.Wallpaper] = []
    @State private var showsAllWallpapers = false
    @State private var showsAllGradients = false
    @State private var namingPreset: NamingMode?
    @State private var presetName = ""
    /// The colour well is still sending colours.
    @State private var settling: Task<Void, Never>?

    private enum NamingMode: Identifiable {
        case add, rename(UUID)
        var id: String {
            switch self {
            case .add: return "add"
            case .rename(let id): return id.uuidString
            }
        }
    }

    private let grid = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    presets
                    gradients
                    wallpaperSection
                    blurred
                    plainColor
                    Divider()
                    sliders
                    alignmentAndRatio
                }
                .padding(14)
            }.scrollIndicators(.aomQuiet)
        }
        .frame(width: 264)
        .background(.bar)
        .aomToast(toast)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Background tool")
        .task {
            let found = await Task.detached(priority: .utility) { AnnotationWallpaperLibrary.catalog() }.value
            wallpapers = found
        }
        .aomSheet(item: $namingPreset) { mode in namingSheet(mode) }
        .onAppear {
            store = .load()
            // An auto-applied preset shows as the current one.
            if selectedPresetID == nil, let auto = store.autoApplyPreset, auto.background == background {
                selectedPresetID = auto.id
            }
        }
        // 9.3.1: closed (B) with a slider in hand, it never said that it was
        // let go, and the picture stayed the coarse one of a drag.
        .onDisappear {
            settling?.cancel()
            held(false)
        }
    }

    // MARK: - Header & presets

    private var header: some View {
        HStack {
            Image(systemName: "photo.artframe").foregroundStyle(.secondary)
            Text("Background").font(AOMFont.headline)
            Spacer()
            Button("None") { change { $0 = AnnotationBackground() } }
                .controlSize(.small)
                .disabled(!background.isExpanded)
                .help("Remove the background")
            Button { onClose() } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(.plain)
                .help("Hide Background Tool (B)")
                .accessibilityLabel("Hide Background Tool")
        }
        .padding(.horizontal, 14).frame(height: 40)
    }

    private var selectedPreset: AnnotationBackgroundPreset? {
        selectedPresetID.flatMap { id in store.presets.first { $0.id == id } }
    }

    private var presets: some View {
        section("Presets") {
            HStack(spacing: 6) {
                Menu {
                    if store.presets.isEmpty { Text("No saved presets") }
                    ForEach(store.presets) { preset in
                        Button {
                            selectedPresetID = preset.id
                            change { $0 = preset.background }
                        } label: {
                            if preset.id == selectedPresetID { Label(preset.name, systemImage: "checkmark") }
                            else { Text(preset.name) }
                        }
                    }
                    Divider()
                    // 9.16: one more took the oldest away without a word.
                    let isFull = store.presets.count >= AnnotationBackgroundPresetStore.limit
                    Button(isFull ? "Add New Preset (\(AnnotationBackgroundPresetStore.limit) at Most)" : "Add New Preset…") {
                        presetName = "Preset \(store.presets.count + 1)"; namingPreset = .add
                    }
                    .disabled(isFull)
                    Button("Apply Previous Settings") {
                        if let previous = store.previous { change { $0 = previous } }
                    }
                    .disabled(store.previous == nil)
                    if let preset = selectedPreset {
                        Divider()
                        Button("Update “\(preset.name)” with Current Settings") {
                            changeStore { $0.update(preset.id, with: background) }
                        }
                        Button("Rename “\(preset.name)”…") { presetName = preset.name; namingPreset = .rename(preset.id) }
                        Button("Delete “\(preset.name)”", role: .destructive) { delete(preset) }
                    }
                } label: {
                    Text(selectedPreset?.name ?? "Choose Preset")
                        .lineLimit(1)
                }
                .help("Background presets")
                .accessibilityLabel("Background presets")
                Button { presetName = "Preset \(store.presets.count + 1)"; namingPreset = .add } label: {
                    Image(systemName: "plus")
                }
                .help("Save current settings as a new preset")
                .accessibilityLabel("Add New Preset")
                .disabled(!background.isExpanded)
            }
            Toggle("Automatically apply preset to new screenshots", isOn: Binding(
                get: { selectedPresetID != nil && store.autoApplyID == selectedPresetID },
                set: { on in changeStore { $0.autoApplyID = on ? selectedPresetID : nil } }))
                .toggleStyle(.checkbox)
                .font(AOMFont.caption)
                .disabled(selectedPresetID == nil)
                .help(selectedPresetID == nil ? "Choose or save a preset first"
                                              : "New screenshots open with this background")
            if let auto = store.autoApplyPreset, auto.id != selectedPresetID {
                Text("Auto-applied: \(auto.name)").font(AOMFont.caption).foregroundStyle(.aomGuide)
            }
        }
    }

    private func namingSheet(_ mode: NamingMode) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text({ if case .add = mode { return "Add New Preset" } else { return "Rename Preset" } }())
                .font(AOMFont.headline)
            TextField("Preset name", text: $presetName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .accessibilityLabel("Preset name")
            HStack {
                Spacer()
                Button("Cancel") { namingPreset = nil }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    switch mode {
                    case .add:
                        if let id = changeStore({ $0.add(name: presetName, background: background) }) { selectedPresetID = id }
                    case .rename(let id):
                        changeStore { $0.rename(id, to: presetName) }
                    }
                    namingPreset = nil
                }
                .keyboardShortcut(.defaultAction).aomPrimaryButton()
                .disabled(AnnotationBackgroundPresetStore.sanitizedName(presetName) == nil)
            }
        }
        .padding(20)
    }

    // MARK: - Sources

    private var gradients: some View {
        section("Gradients") {
            let all = AnnotationBackground.GradientPreset.gallery
            LazyVGrid(columns: grid, spacing: 6) {
                ForEach(showsAllGradients ? all : Array(all.prefix(8))) { preset in
                    tile(selected: on(.gradient) && background.gradientPreset == preset,
                         label: "\(preset.displayName) gradient") {
                        LinearGradient(colors: preset.stops.map { Color(red: $0.0, green: $0.1, blue: $0.2) },
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    } action: {
                        change(revealing: true) { $0.kind = .gradient; $0.gradientPreset = preset }
                    }
                }
                tile(selected: on(.gradient) && background.gradientPreset == .custom,
                     label: "Custom gradient") {
                    LinearGradient(colors: [Color(nsColor: background.gradientStart.nsColor),
                                            Color(nsColor: background.gradientEnd.nsColor)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .overlay(Image(systemName: "slider.horizontal.3").font(AOMFont.caption).foregroundStyle(.white))
                } action: {
                    change(revealing: true) { $0.kind = .gradient; $0.gradientPreset = .custom }
                }
            }
            if all.count > 8 {
                Button(showsAllGradients ? "Show Less" : "Show More") { showsAllGradients.toggle() }
                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
            }
            if on(.gradient) && background.gradientPreset == .custom {
                Text("From").font(AOMFont.caption).foregroundStyle(.aomGuide)
                swatches(selection: background.gradientStart) { color in change { $0.gradientStart = color } }
                Text("To").font(AOMFont.caption).foregroundStyle(.aomGuide)
                swatches(selection: background.gradientEnd) { color in change { $0.gradientEnd = color } }
            }
        }
    }

    private var wallpaperSection: some View {
        section("Wallpapers") {
            if wallpapers.isEmpty {
                Text("No system desktop pictures found.").font(AOMFont.caption).foregroundStyle(.aomGuide)
            } else {
                LazyVGrid(columns: grid, spacing: 6) {
                    ForEach(showsAllWallpapers ? wallpapers : Array(wallpapers.prefix(12))) { wallpaper in
                        tile(selected: on(.wallpaper) && background.wallpaperPath == wallpaper.path,
                             label: "\(wallpaper.name) wallpaper") {
                            WallpaperThumbnail(path: wallpaper.thumbnailPath)
                        } action: {
                            change(revealing: true) { $0.kind = .wallpaper; $0.wallpaperPath = wallpaper.path }
                        }
                    }
                }
                if wallpapers.count > 12 {
                    Button(showsAllWallpapers ? "Show Less" : "Show All \(wallpapers.count)") {
                        showsAllWallpapers.toggle()
                    }
                    .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                }
            }
        }
    }

    private var blurred: some View {
        section("Blurred") {
            LazyVGrid(columns: grid, spacing: 6) {
                tile(selected: on(.blurred), label: "Blurred screenshot") {
                    if let screenshotThumbnail {
                        Image(decorative: screenshotThumbnail, scale: 1).resizable().scaledToFill().blur(radius: 4)
                    } else {
                        Color.gray
                    }
                } action: {
                    change(revealing: true) { $0.kind = .blurred }
                }
            }
        }
    }

    private var plainColor: some View {
        section("Plain color") {
            swatches(selection: on(.solid) && background.solidHex == nil ? background.color : nil) { color in
                change(revealing: true) { $0.kind = .solid; $0.color = color; $0.solidHex = nil }
            }
            HStack {
                ColorPicker("Custom color", selection: Binding(
                    get: { Color(nsColor: background.resolvedSolidColor) },
                    set: { value in
                        guard let rgb = NSColor(value).usingColorSpace(.sRGB) else { return }
                        let hex = String(AnnotationColorLibrary.hex(of: rgb).prefix(6))
                        // 9.3.1: one step and quick pictures until it rests, as with
                        // a slider: each colour the pointer passed was a step of
                        // Undo and the whole canvas drawn at full size.
                        change(revealing: true, joining: "background color") { $0.kind = .solid; $0.solidHex = hex }
                        held(true)
                        settling?.cancel()
                        settling = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(300))
                            if !Task.isCancelled { held(false) }
                        }
                    }), supportsOpacity: false)
                    .font(AOMFont.caption)
                    .help("Choose any plain color")
            }
        }
    }

    // MARK: - Geometry

    private var sliders: some View {
        VStack(alignment: .leading, spacing: 10) {
            slider("Padding", value: $background.padding, range: 0...200, unit: "pt")
            slider("Inset", value: $background.inset, range: 0...100, unit: "pt")
            slider("Shadow", value: Binding(get: { background.shadow * 100 }, set: { background.shadow = $0 / 100 }),
                   range: 0...100, unit: "%")
            slider("Corners", value: $background.cornerRadius, range: 0...60, unit: "pt")
            Toggle("Auto-balance", isOn: Binding(get: { background.autoBalance },
                                                  set: { on in change { $0.autoBalance = on } }))
                .toggleStyle(.switch).controlSize(.small)
                .help("Center the content, treating uniform borders as padding")
        }
    }

    private var alignmentAndRatio: some View {
        HStack(alignment: .top, spacing: 18) {
            section("Alignment") {
                VStack(spacing: 3) {
                    ForEach(0..<3) { row in
                        HStack(spacing: 3) {
                            ForEach(0..<3) { column in
                                let cell = row * 3 + column
                                Button { change { $0.alignment = cell } } label: {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(background.alignment == cell ? Color.accentColor : Color.primary.opacity(0.12))
                                        .frame(width: 20, height: 16)
                                }
                                .buttonStyle(.plain)
                                .help(Self.alignmentNames[cell])
                                .accessibilityLabel("Align \(Self.alignmentNames[cell])")
                                .accessibilityAddTraits(.aomSelected(background.alignment == cell))
                            }
                        }
                    }
                }
            }
            section("Ratio") {
                AOMPopUp("Ratio", selection: Binding(get: { background.ratio },
                                                   set: { ratio in change { $0.ratio = ratio } }), fills: true) {
                    ForEach(AnnotationBackground.Ratio.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 92)
                .help("Canvas aspect ratio")
            }
        }
    }

    /// A source is only "selected" while a background is actually shown.
    private func on(_ kind: AnnotationBackground.Kind) -> Bool {
        background.isExpanded && background.kind == kind
    }

    static let alignmentNames = ["Top Left", "Top", "Top Right", "Left", "Center", "Right",
                                 "Bottom Left", "Bottom", "Bottom Right"]

    // MARK: - Helpers

    /// 9.3.1: on the presets as they are saved now. Every editor's panel has
    /// the list it read when it showed, and the second one to save a preset
    /// put its own older list over the first one's.
    @discardableResult
    /// 9.16: with Undo, as every other delete. ⌘Z stays the drawing's.
    private func delete(_ preset: AnnotationBackgroundPreset) {
        let now = AnnotationBackgroundPresetStore.load()
        guard let index = now.presets.firstIndex(where: { $0.id == preset.id }) else { return }
        let autoApplied = now.autoApplyID == preset.id
        AOMDelete.now("Delete Preset", said: "Preset deleted", undoManager: nil, toast: toast, perform: {
            changeStore { $0.delete(preset.id) }
            selectedPresetID = nil
        }, revert: {
            changeStore { $0.restore(preset, at: index, autoApplied: autoApplied) }
            selectedPresetID = preset.id
        })
    }

    private func changeStore<Result>(_ change: (inout AnnotationBackgroundPresetStore) -> Result) -> Result {
        var fresh = AnnotationBackgroundPresetStore.load()
        let result = change(&fresh)
        fresh.save()
        store = fresh
        return result
    }

    /// One undoable change; picking a source on a bare canvas also adds padding
    /// so the choice is visible straight away.
    private func change(revealing: Bool = false, joining step: String? = nil, _ mutate: (inout AnnotationBackground) -> Void) {
        var updated = background
        mutate(&updated)
        if revealing, !updated.isExpanded { updated.padding = 32 }
        guard updated != background else { return }
        beginChange(step)
        background = updated
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AOMFont.caption).fontWeight(.semibold).foregroundStyle(.aomGuide)
            content()
        }
    }

    private func tile<Content: View>(selected: Bool, label: String, @ViewBuilder content: () -> Content,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            // Overlay on a fixed-size base so scaled-to-fill thumbnails cannot
            // grow the grid cell.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .overlay(content())
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : AOMFill.page(.pressed),
                                  lineWidth: selected ? 2.5 : 0.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.aomSelected(selected))
    }

    private func swatches(selection: AnnotationColor?, choose: @escaping (AnnotationColor) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
            ForEach(AnnotationColor.allCases) { choice in
                Button { choose(choice) } label: {
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .fill(Color(nsColor: choice.nsColor))
                        .frame(height: 18)
                        .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                            .strokeBorder(selection == choice ? Color.accentColor : AOMFill.page(.pressed),
                                          lineWidth: selection == choice ? 2 : 0.5))
                }
                .buttonStyle(.plain)
                .help(choice.displayName)
                .accessibilityLabel(choice.displayName)
                .accessibilityAddTraits(.aomSelected(selection == choice))
            }
        }
    }

    private func slider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>, unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(AOMFont.caption)
                Spacer()
                Text("\(Int(value.wrappedValue.rounded())) \(unit)").font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(.aomGuide)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = CGFloat($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound)) { editing in
                settling?.cancel()
                if editing { beginChange(nil) }
                held(editing)
            }
            .controlSize(.small)
            .accessibilityLabel(title)
            .accessibilityValue("\(Int(value.wrappedValue.rounded())) \(unit)")
        }
    }
}

/// Lazily decoded wallpaper thumbnail (system file, read at runtime).
private struct WallpaperThumbnail: View {
    let path: String
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Color.primary.opacity(0.08)
            }
        }
        .task(id: path) {
            let path = path
            image = await Task.detached(priority: .utility) {
                AnnotationWallpaperLibrary.image(atPath: path, maxPixelSize: 128)
            }.value
        }
    }
}
