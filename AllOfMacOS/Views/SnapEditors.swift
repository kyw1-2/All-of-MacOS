import AOMCore
import SwiftUI
import UniformTypeIdentifiers

/// The tiling sheets' fixed sizes that no shared token covers.
private enum SnapEditorMetrics {
    /// The zone editor stays narrower than the main window at its minimum
    /// (`AOMSize.windowMinWidth`), so the sheet never hangs past the window.
    static let zonesSheetMinWidth: CGFloat = 860
    static let zonesSheetIdealWidth: CGFloat = 920
    /// The zone list and the zone editor beside it.
    static let bodyHeight: CGFloat = 400
    /// A zone's diagram in the list, a quick-start layout's diagram and tile.
    static let zoneDiagram: CGFloat = 34
    static let quickDiagram: CGFloat = 48
    static let quickTile: CGFloat = 80
    /// The drop-area and window-target canvases.
    static let canvasHeight: CGFloat = 200
    /// The display-profile and saved-window lists.
    static let sheetListHeight: CGFloat = 220
    /// Zones per set (`SnapLayoutProfile.isValid` allows 32).
    static let maximumZones = 32
}

extension CustomSnapZone {
    /// What keeps the zone from being saved, in words. 9.3.1: an empty name was
    /// told as a rectangle off the screen.
    var editorProblem: String? {
        if isValid { return nil }
        if name.isEmpty { return "Give the zone a name." }
        if name.count > 128 { return "Use a zone name of 128 characters or fewer." }
        return "Keep the rectangles inside the screen and at least 5% wide and tall."
    }

    /// The nearest place or size that keeps a rectangle on the screen: a place
    /// leaves room for the size (`beside`), a size for the place.
    static func fitted(_ value: Double, isSize: Bool, beside other: Double) -> Double {
        guard value.isFinite else { return isSize ? 0.05 : 0 }
        return isSize ? min(max(value, 0.05), max(0.05, 1 - other)) : min(max(value, 0), max(0, 1 - other))
    }
}

/// The header the tiling sheets share (the Settings sheet pattern): the
/// title on the left in Headline, Done on the right, a hairline under it.
struct SnapSheetHeader: View {
    let title: String
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .aomText(AOMFont.headline, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction).aomPrimaryButton()
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
            AOMDivider()
        }
    }
}

/// Two-step visual snapping editor. Save is atomic; Cancel discards draft zones.
///
/// It uses the Window Tiling page's words: "zones" for the list, and the
/// Drag to Snap section's labels for its three switches. One footer says
/// what Save will do.
struct CustomSnapZonesEditor: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var zones: [CustomSnapZone]
    @State private var selectedID: UUID?
    @State private var enabled: Bool
    @State private var requiresOption: Bool
    @State private var showsPreview: Bool
    @State private var lastSet: String = "Custom"
    @State private var previousZones: [CustomSnapZone]?
    /// 7.61 (line audit W20): Save found another preset active, or the layout gone.
    @State private var saveRefused = false
    let profileID: UUID?
    let profileName: String
    private let presetID: UUID

    init(preset: Preset, profile: SnapLayoutProfile?) {
        presetID = preset.id
        let zones = profile?.zones ?? preset.customSnapZones
        _lastSet = State(initialValue: CustomSnapZone.Collection.allCases.first {
            $0.layouts.count == zones.count && Set($0.replacing(zones).map(\.id)) == Set(zones.map(\.id))
        }?.rawValue ?? "Custom")
        _zones = State(initialValue: zones)
        _selectedID = State(initialValue: zones.first?.id)
        _enabled = State(initialValue: preset.snappingEnabled)
        _requiresOption = State(initialValue: profile?.requiresOption ?? preset.snappingRequiresOption)
        _showsPreview = State(initialValue: profile?.showsPreview ?? preset.snappingShowsPreview)
        profileID = profile?.id; profileName = profile?.name ?? "Default layout"
    }
    private func applyCollection(_ collection: CustomSnapZone.Collection) {
        previousZones = zones
        zones = collection.replacing(zones)
        selectedID = zones.first?.id; lastSet = collection.rawValue
    }
    /// Read and written by the zone's ID, so a reorder or delete can't send an edit to another zone.
    private var selection: Binding<CustomSnapZone>? {
        guard let id = selectedID, let zone = zones.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { zones.first { $0.id == id } ?? zone },
                       set: { new in zones.firstIndex { $0.id == id }.map { zones[$0] = new } })
    }
    private func newZone(_ layout: CustomSnapZone.Layout) {
        guard zones.count < SnapEditorMetrics.maximumZones else { return }
        let zone = layout.zone()
        zones.append(zone)
        selectedID = zone.id; lastSet = "Custom"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            header
            controlStrip
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                zoneList
                    .frame(width: AOMSize.sidebarMin)
                Group {
                    if let selected = selection {
                        zoneDetail(selected)
                    } else {
                        emptyEditor
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: SnapEditorMetrics.bodyHeight)
            AOMDivider()
            HStack(spacing: AOMSpace.x2) {
                footerNote
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save Changes") {
                    saveRefused = !appState.updateSnapSettings(zones: zones, enabled: enabled, requiresOption: requiresOption,
                        showsPreview: showsPreview, profileID: profileID, presetID: presetID)
                    if !saveRefused { dismiss() }
                }
                    .aomPrimaryButton().keyboardShortcut(.defaultAction)
                    .disabled(!zones.allSatisfy(\.isValid))
            }
        }
        .padding(AOMSpace.x4)
        .frame(minWidth: SnapEditorMetrics.zonesSheetMinWidth, idealWidth: SnapEditorMetrics.zonesSheetIdealWidth)
    }

    /// What the sheet edits, how a zone is used, and the one way to add one.
    private var header: some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Snap Zones")
                    .aomText(AOMFont.headline, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                AOMFootnote("Drag a window into an area to resize it; Esc cancels", detail: "Drag a window by its title bar into a highlighted area and let go to resize it; Esc cancels.")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                Text("Editing \(profileName). \(appState.snapStatus).")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x3)
            if let previousZones {
                Button("Undo Set Change") {
                    zones = previousZones; self.previousZones = nil; selectedID = zones.first?.id; lastSet = "Custom"
                }
            }
            Menu {
                ForEach(CustomSnapZone.Layout.allCases) { layout in
                    Button { newZone(layout) } label: { Label(layout.rawValue, systemImage: layout.symbol) }
                }
            } label: {
                Label("Add Zone", systemImage: "plus")
            }
            .fixedSize()
            .disabled(zones.count >= SnapEditorMetrics.maximumZones)
            .help("Add a zone from a ready-made position")
        }
    }

    /// The page's own switches, under the page's labels, and the ready-made sets.
    private var controlStrip: some View {
        HStack(spacing: AOMSpace.x4) {
            Toggle("Snap windows by dragging", isOn: $enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
            Toggle("Require ⌥ Option", isOn: $requiresOption)
            Toggle("Show snap preview", isOn: $showsPreview)
            Spacer(minLength: AOMSpace.x2)
            Menu("Replace Set: " + lastSet) {
                ForEach(CustomSnapZone.Collection.allCases) { collection in
                    Button("\(collection.rawValue) · \(collection.layouts.count) zones") { applyCollection(collection) }
                }
            }
            .fixedSize()
            .help("Replace this list with a ready-made set of 3, 9 or 16 zones")
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
    }

    private var zoneList: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                // Sentence case, never tracked caps (c.2).
                Text("Zones in this set")
                    .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button("Turn On All") {
                    for index in zones.indices { zones[index].isEnabled = true }
                }
                .controlSize(.small)
                .disabled(zones.allSatisfy(\.isEnabled))
                .help(zones.isEmpty || !zones.allSatisfy(\.isEnabled) ? "Turn on every zone in this set" : "Every zone in this set is on")
            }
            ScrollView {
                LazyVStack(spacing: AOMSpace.x1) {
                    ForEach(zones) { zone in zoneRow(zone) }
                }
                .padding(AOMSpace.x0_5)
            }.scrollIndicators(.aomQuiet)
        }
    }

    /// One zone: its target as the page's layout diagram (dimmed while off),
    /// its name and size.
    private func zoneRow(_ zone: CustomSnapZone) -> some View {
        let selected = selectedID == zone.id
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        return Button { selectedID = zone.id } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMLayoutDiagram(zone: zone, highlighted: selected)
                    .frame(width: SnapEditorMetrics.zoneDiagram)
                    .opacity(zone.isEnabled ? 1 : AOMRowControlMetrics.dependentOpacity)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(zone.name.isEmpty ? "Unnamed zone" : zone.name)
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                        .lineLimit(1)
                    Text("\(Int((zone.targetWidth * 100).rounded()))% × \(Int((zone.targetHeight * 100).rounded()))%\(zone.isEnabled ? "" : " · Off")")
                        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(AOMColor.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
            .background(selected ? AOMTone.info.wash(increasedContrast: false) : AOMColor.raised, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(zone.name)
        .accessibilityLabel("\(zone.name.isEmpty ? "Unnamed zone" : zone.name), \(zone.isEnabled ? "on" : "off")")
        .accessibilityAddTraits(.aomSelected(selected))
    }

    private func zoneDetail(_ selected: Binding<CustomSnapZone>) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ScrollView {
                SnapZoneDetailEditor(zone: selected).padding(AOMSpace.x0_5)
            }.scrollIndicators(.aomQuiet)
            HStack(spacing: AOMSpace.x2) {
                Spacer()
                Button("Duplicate") {
                    guard var zone = zones.first(where: { $0.id == selectedID }) else { return }
                    zone.id = UUID(); zone.name += " Copy"
                    zones.append(zone); selectedID = zone.id
                }
                .disabled(zones.count >= SnapEditorMetrics.maximumZones)
                Button("Delete Zone", role: .destructive) {
                    zones.removeAll { $0.id == selectedID }
                    selectedID = zones.first?.id
                }
                .aomDestructive()
            }
        }
    }

    /// No zone yet: a whole set, or one of six common positions drawn the way
    /// the page's layout gallery draws them.
    private var emptyEditor: some View {
        VStack(spacing: AOMSpace.x3) {
            Image(systemName: "rectangle.split.2x1")
                .aomText(.system(size: AOMIcon.empty), AOMColor.textSecondary)
                .accessibilityHidden(true)
            Text("Choose your first zone")
                .aomText(AOMFont.section, AOMColor.text)
            Text("Pick a position below or a whole set, then set where to drop the window and where it lands.")
                .font(AOMFont.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(AOMColor.textGuide)
            Button { applyCollection(.complete) } label: {
                Label("Use \(CustomSnapZone.Collection.complete.rawValue) · \(CustomSnapZone.Collection.complete.layouts.count) zones",
                      systemImage: "checkmark.circle.fill")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AOMSpace.x3), count: 3), spacing: AOMSpace.x3) {
                ForEach([CustomSnapZone.Layout.leftHalf, .rightHalf, .maximize, .topLeft, .centerThird, .nextDisplay]) { layout in
                    let tile = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                    Button { newZone(layout) } label: {
                        VStack(spacing: AOMSpace.x2) {
                            AOMLayoutDiagram(layout: layout)
                                .frame(width: SnapEditorMetrics.quickDiagram)
                            Text(layout.rawValue)
                                .aomText(AOMFont.caption.weight(.medium), AOMColor.text)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: SnapEditorMetrics.quickTile)
                        .background(AOMColor.sunken, in: tile)
                        .contentShape(tile)
                    }
                    .buttonStyle(.plain)
                    .help("Add a \(layout.rawValue) zone")
                }
            }
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The one line that says what Save does (it replaced four captions).
    @ViewBuilder private var footerNote: some View {
        if saveRefused {
            AOMEditorNote("Not saved: the active preset changed, or this layout was removed. Cancel and open the zones again.", tone: .warning)
        } else if let zone = zones.first(where: { !$0.isValid }), let problem = zone.editorProblem {
            // 9.3.1: Save was dimmed for it, and only the zone itself said why.
            AOMEditorNote(zone.name.isEmpty ? "A zone has no name. Give it one to save." : "“\(zone.name.prefix(24))”: \(problem)", tone: .warning)
        } else if enabled {
            AOMEditorNote("\(zones.count) zones, \(zones.filter(\.isEnabled).count) on · Changes apply when you save.")
        } else {
            AOMEditorNote("Drag to Snap stays off after you save; the zones are kept.", tone: .warning)
        }
    }
}

/// Interactive display mock: drag rectangle to position, corner grip to resize.
private struct SnapZoneCanvas: View {
    @Binding var zone: CustomSnapZone
    let destination: Bool
    @State private var dragStart: CGRect?
    @State private var resizeStart: CGRect?
    private var rect: CGRect {
        CGRect(x: destination ? zone.targetX : zone.hotX,
               y: destination ? zone.targetY : zone.hotY,
               width: destination ? zone.targetWidth : zone.hotWidth,
               height: destination ? zone.targetHeight : zone.hotHeight)
    }
    private func set(_ rect: CGRect) {
        if destination {
            zone.targetX = rect.minX; zone.targetY = rect.minY
            zone.targetWidth = rect.width; zone.targetHeight = rect.height
        } else {
            zone.hotX = rect.minX; zone.hotY = rect.minY
            zone.hotWidth = rect.width; zone.hotHeight = rect.height
        }
    }
    var body: some View {
        GeometryReader { geometry in
            let frame = rect
            let screen = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
            let area = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
            ZStack(alignment: .topLeading) {
                screen.fill(AOMColor.raised)
                // A window title bar, so the mock reads as a display.
                VStack(spacing: 0) {
                    HStack(spacing: AOMSpace.x1) {
                        Circle().fill(.red.opacity(0.65)).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                        Circle().fill(.yellow.opacity(0.65)).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                        Circle().fill(.green.opacity(0.65)).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                        Spacer()
                        Text("Preview")
                            .aomText(AOMFont.badge, AOMColor.textGuide)
                    }
                    .padding(.horizontal, AOMSpace.x3).frame(height: AOMSpace.x6)
                    AOMDivider()
                    Spacer()
                }
                area
                    .fill(Color.accentColor.opacity(0.30))
                    .overlay {
                        area.strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                    .overlay(alignment: .center) {
                        VStack(spacing: AOMSpace.x1) {
                            Image(systemName: destination ? "macwindow" : "cursorarrow.rays")
                                .font(AOMFont.pageStatus.weight(.regular))
                            Text(destination ? "Window" : "Drop here")
                                .font(AOMFont.badge.weight(.semibold))
                        }.foregroundStyle(Color.accentColor).allowsHitTesting(false)
                    }
                    .frame(width: geometry.size.width * frame.width,
                           height: geometry.size.height * frame.height)
                    .position(x: geometry.size.width * frame.midX, y: geometry.size.height * frame.midY)
                    .gesture(DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if dragStart == nil { dragStart = frame }
                            guard let base = dragStart else { return }
                            let x = min(1-base.width, max(0, base.minX + value.translation.width/geometry.size.width))
                            let y = min(1-base.height, max(0, base.minY + value.translation.height/geometry.size.height))
                            set(CGRect(x: x, y: y, width: base.width, height: base.height))
                        }.onEnded { _ in dragStart = nil })
                Circle().fill(Color.accentColor)
                    .frame(width: AOMIcon.row, height: AOMIcon.row)
                    .overlay(Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(AOMFont.badge.weight(.bold)).foregroundStyle(.white))
                    .position(x: geometry.size.width * frame.maxX, y: geometry.size.height * frame.maxY)
                    .gesture(DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if resizeStart == nil { resizeStart = frame }
                            guard let base = resizeStart else { return }
                            let width = min(1-base.minX,max(0.05,base.width+value.translation.width/geometry.size.width))
                            let height = min(1-base.minY,max(0.05,base.height+value.translation.height/geometry.size.height))
                            set(CGRect(x: base.minX,y: base.minY,width: width,height: height))
                        }.onEnded { _ in resizeStart = nil })
            }
            .overlay(screen.strokeBorder(AOMColor.hairline, lineWidth: 1))
        }
    }
}

private struct SnapZoneDetailEditor: View {
    @Binding var zone: CustomSnapZone
    @State private var mode = 0
    @State private var showPrecision = false
    private func configure(x: Double,y: Double,width: Double,height: Double) {
        if mode == 0 {
            zone.hotX=x; zone.hotY=y; zone.hotWidth=width; zone.hotHeight=height
        } else {
            zone.targetX=x; zone.targetY=y; zone.targetWidth=width; zone.targetHeight=height
        }
    }
    /// 9.3.1: a value past the edge goes to the edge. It was refused without a
    /// word: the slider sprang back, and a typed number was gone.
    private func preciseValue(_ title: String) -> Binding<Double> {
        let key = coordinate(title), isSize = title == "Width" || title == "Height"
        let other = coordinate(["X": "Width", "Y": "Height", "Width": "X", "Height": "Y"][title] ?? "X")
        return Binding(get: { zone[keyPath: key] },
                       set: { zone[keyPath: key] = CustomSnapZone.fitted($0, isSize: isSize, beside: zone[keyPath: other]) })
    }
    /// A number of the drop area or the window target, by its title.
    private func coordinate(_ title: String) -> WritableKeyPath<CustomSnapZone, Double> {
        switch (mode, title) {
        case (0, "X"): return \.hotX
        case (0, "Y"): return \.hotY
        case (0, "Width"): return \.hotWidth
        case (0, _): return \.hotHeight
        case (_, "X"): return \.targetX
        case (_, "Y"): return \.targetY
        case (_, "Width"): return \.targetWidth
        default: return \.targetHeight
        }
    }
    /// 7.63 (Ghidra report §2 #6, Moom's and Rectangle Pro's number fields):
    /// the same value as a percentage to type, through the same check.
    private func percent(_ title: String) -> Binding<Double> {
        let value = preciseValue(title)
        return Binding(get: { (value.wrappedValue * 1000).rounded() / 10 }, set: { value.wrappedValue = min(max($0, 0), 100) / 100 })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x3) {
                TextField("Zone name", text: $zone.name).textFieldStyle(.roundedBorder)
                Toggle("Enabled", isOn: $zone.isEnabled).toggleStyle(.switch).controlSize(.small)
            }
            AOMEditorNote("Move the colored rectangles, or use the ready-made positions below.")
            HStack(alignment: .top, spacing: AOMSpace.x3) {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Label("1 · Where to drop", systemImage: "cursorarrow.rays")
                        .font(AOMFont.caption.weight(.semibold))
                    SnapZoneCanvas(zone: $zone, destination: false)
                        .frame(height: SnapEditorMetrics.canvasHeight)
                        .accessibilityLabel("Drop area preview. Drag to position, use corner to resize.")
                    HStack(spacing: AOMSpace.x1) {
                        Button("Top-left") { mode = 0; configure(x: 0,y: 0,width: 0.15,height: 0.15) }
                        Button("Top-right") { mode = 0; configure(x: 0.85,y: 0,width: 0.15,height: 0.15) }
                        Button("Bottom-right") { mode = 0; configure(x: 0.85,y: 0.85,width: 0.15,height: 0.15) }
                    }.buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                    AOMEditorNote("Release the dragged window inside this area.")
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Label("2 · Where it moves", systemImage: "macwindow")
                        .font(AOMFont.caption.weight(.semibold))
                    SnapZoneCanvas(zone: $zone, destination: true)
                        .frame(height: SnapEditorMetrics.canvasHeight)
                        .accessibilityLabel("Window destination preview. Drag to position, use corner to resize.")
                    HStack(spacing: AOMSpace.x1) {
                        Button("Left ½") { mode = 1; configure(x: 0,y: 0,width: 0.5,height: 1) }
                        Button("Right ½") { mode = 1; configure(x: 0.5,y: 0,width: 0.5,height: 1) }
                        Button("Full") { mode = 1; configure(x: 0,y: 0,width: 1,height: 1) }
                        Button("Center") { mode = 1; configure(x: 0.2,y: 0.13,width: 0.6,height: 0.74) }
                    }.buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                    AOMEditorNote("The window is resized to this target after release.")
                }.frame(maxWidth: .infinity)
            }
            AOMPopUp("Target display", selection: $zone.targetDisplay) {
                Text("Display under pointer").tag("pointer")
                Text("Window's current display").tag("current")
                Text("Main display").tag("primary")
                Text("Next display").tag("next")
            }
            AOMDivider()
            AOMSegmented("Fine tune", selection: $mode) {
                Text("Drop area coordinates").tag(0)
                Text("Window target coordinates").tag(1)
            }
            DisclosureGroup("Precise coordinates", isExpanded: $showPrecision) {
                VStack(spacing: AOMSpace.x1) {
                    ForEach(["X", "Y", "Width", "Height"], id: \.self) { title in
                        HStack {
                            Text(title).frame(width: AOMSpace.x12, alignment: .leading)
                            Slider(value: preciseValue(title), in: 0...1, step: 0.01)
                                .accessibilityLabel(title)
                            TextField(title, value: percent(title), format: .number.precision(.fractionLength(0...1)))
                                .labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit()
                                .multilineTextAlignment(.trailing).frame(width: AOMRowControlMetrics.valueWidth + AOMSpace.x2)
                            Text("%").foregroundStyle(AOMColor.textGuide)
                        }
                    }
                }.padding(.vertical, AOMSpace.x2)
            }
            if let problem = zone.editorProblem { AOMEditorNote(problem, tone: .warning) }
        }
    }
}


struct SnapProfilesEditor: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var message = ""
    @State private var pending: Review?

    private struct Review {
        let draft: SnapProfileDraft
        let existing: SnapLayoutProfile
        let replacementName: String?

        var title: String { replacementName == nil ? "Remove “\(existing.name)”?" : "Replace “\(existing.name)”?" }
        var detail: String {
            if let replacementName {
                let active = draft.automatic ? "The new profile will be active." : "Automatic switching will stay off."
                return "Replace the saved layout (\(existing.zones.count) zones) with “\(replacementName)” (\(draft.zones.count) zones)? \(active)"
            }
            return draft.automatic && draft.existing == existing
                ? "Removing this profile returns these displays to the default layout."
                : "This saved display layout will be removed."
        }
    }

    private var current: SnapProfileDraft { SnapProfileDraft(preset: appState.currentPreset, displays: appState.displayIDs) }

    var body: some View {
        let draft = current
        let saved = draft.existing
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = draft.automatic ? saved?.name : nil
        return VStack(spacing: 0) {
            SnapSheetHeader(title: "Display Profiles") { dismiss() }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                Toggle("Switch layouts automatically when displays change", isOn: Binding(
                    get: { appState.currentPreset.automaticSnapProfiles }, set: { appState.setAutomaticSnapProfiles($0) }))
                Text("\(displayCount(draft.displayIDs.count)) connected · Active: \(active ?? "Default layout")")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(2)
                    .help(active ?? "Default layout")
                AOMEditorNote(draft.automatic
                    ? "Saving uses these zones whenever this display setup is connected."
                    : "Saving keeps the default layout active until you switch automatically.")
                HStack(spacing: AOMSpace.x2) {
                    TextField("Profile name", text: $name)
                    Button(saved == nil ? "Save for These Displays" : "Replace Profile…") {
                        if let saved { pending = Review(draft: draft, existing: saved, replacementName: normalized) }
                        else { save(normalized, draft: draft, confirming: nil) }
                    }
                    .disabled(normalized.isEmpty || normalized.count > 128 || draft.displayIDs.isEmpty)
                }
                if normalized.count > 128 {
                    AOMEditorNote("Use a name of 128 characters or fewer.")
                }
                if draft.profiles.isEmpty {
                    AOMInlineEmpty(symbol: "display", message: "Name the current layout to save your first profile.")
                } else {
                    List(draft.profiles) { profile in
                        HStack(spacing: AOMSpace.x2) {
                            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                                Text(profile.name).font(AOMFont.headline).lineLimit(2).help(profile.name)
                                Text("\(displayCount(profile.displayIDs.count)) · \(profile.zones.count) zones")
                                    .aomText(AOMFont.caption, AOMColor.textGuide)
                            }
                            Spacer()
                            if saved?.id == profile.id {
                                AOMStatusPill(draft.automatic ? "Active" : "This Setup", tone: draft.automatic ? .success : .neutral)
                            }
                            Button("Remove…") { pending = Review(draft: draft, existing: profile, replacementName: nil) }
                                .accessibilityLabel("Remove display profile: \(profile.name)")
                        }
                    }
                    .frame(height: SnapEditorMetrics.sheetListHeight)
                }
                if !message.isEmpty { AOMEditorNote(message) }
            }
            .padding(AOMSpace.x4)
        }
        .frame(width: AOMSize.readableText)
        .confirmationDialog(pending?.title ?? "Change Display Profile?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { review in
            Button(review.replacementName == nil ? "Remove Profile" : "Replace Profile", role: .destructive) {
                if let next = review.replacementName {
                    save(next, draft: review.draft, confirming: review.existing)
                } else {
                    let screens = NSScreen.screens
                    guard review.draft.isCurrent(current, liveIDs: screens.compactMap(DisplayTopology.identifier),
                                                 screenCount: screens.count) else {
                        message = "Displays or profiles changed. Review the layout again."
                        return
                    }
                    appState.removeDisplayProfile(review.existing.id)
                    report("Profile removed.")
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: { review in Text(review.detail) }
    }

    private func displayCount(_ count: Int) -> String { "\(count) \(count == 1 ? "display" : "displays")" }

    private func save(_ title: String, draft: SnapProfileDraft, confirming old: SnapLayoutProfile?) {
        guard appState.saveDisplayProfile(name: title, draft: draft, confirming: old) else {
            message = draft.profiles.count >= 16 && old == nil
                ? "Remove a profile before saving another. AOM can keep up to 16."
                : "Displays or zones changed. Check the connected displays and try again."
            return
        }
        name = ""
        report("Profile saved.")
    }

    private func report(_ success: String) {
        appState.flushPendingWrites()
        message = appState.lastPresetSaveError == nil ? success : "Changed in AOM, but the profile could not be saved."
    }
}

struct WindowLayoutsEditor: View {
    @ObservedObject private var manager = WindowManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()
    @State private var name = ""
    /// D22: the layout whose restore plan is shown, and that plan.
    @State private var previewing: String?
    /// 7.61 (line audit W20): with the layout as it was then, so the plan's
    /// window indexes read the list they were made from.
    @State private var preview: (layout: SavedWindowLayout, plan: SavedWindowRestorePlan)?
    var body: some View {
        VStack(spacing: 0) {
            // Titled like the "Saved Windows" row that opens it.
            SnapSheetHeader(title: "Saved Windows") { dismiss() }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                AOMEditorNote("Save where the visible windows are, then put them back together. Closed or ambiguous windows and disconnected displays are skipped; saving with an existing name updates that layout.")
                HStack(spacing: AOMSpace.x2) {
                    TextField("Layout name", text: $name)
                    // 7.62 (N17): the button says when it replaces a saved layout.
                    Button(manager.layouts.contains { $0.name == name.trimmingCharacters(in: .whitespacesAndNewlines) }
                           ? "Replace Saved Layout" : "Save Current Windows") { manager.saveLayout(name: name) { _ in } }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || manager.layoutBusy)
                }
                if manager.layouts.isEmpty {
                    AOMInlineEmpty(symbol: "macwindow.on.rectangle", message: "Arrange your windows, then name the layout to save the first one.")
                } else {
                    List(manager.layouts) { layout in
                        HStack(spacing: AOMSpace.x2) {
                            Text(layout.name).font(AOMFont.headline).lineLimit(1).help(layout.name)
                            Text(WindowManager.windows(layout.windows.count)).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            Spacer()
                            Button("Preview…") {
                                manager.restorePreview(name: layout.name) { plan in
                                    preview = plan.map { (layout: layout, plan: $0) }
                                    previewing = layout.name
                                }
                            }
                            .help("What Restore would move now, and what it would skip")
                            .aomPopover(isPresented: Binding(get: { previewing == layout.name },
                                                          set: { if !$0 { previewing = nil } }), arrowEdge: .bottom) {
                                restorePreview()
                            }
                            Button("Restore") { manager.restoreLayout(name: layout.name) { _ in } }
                            Button("Remove") { remove(layout) }
                                .accessibilityLabel("Remove layout: \(layout.name)")
                        }.disabled(manager.layoutBusy)
                    }
                    .frame(height: SnapEditorMetrics.sheetListHeight)
                }
                HStack(spacing: AOMSpace.x2) {
                    if !manager.lastLayoutResult.isEmpty { AOMEditorNote(manager.lastLayoutResult) }
                    Spacer()
                    Button("Undo Last Placement") { manager.undoLastPlacement { _ in } }
                        .disabled(manager.historyCount == 0 || manager.layoutBusy)
                        .help("Put windows back where they were; Undo lasts until AOM quits")
                }
            }
            .padding(AOMSpace.x4)
        }
        .frame(width: AOMSize.readableText)
        .aomToast(toast)
    }

    /// 9.3.1: with an Undo; the saved places of a dozen windows went at one press.
    private func remove(_ layout: SavedWindowLayout) {
        guard let index = manager.layouts.firstIndex(where: { $0.id == layout.id }) else { return }
        AOMDelete.now("Remove Layout", said: "Removed “\(layout.name)”", undoManager: undoManager, toast: toast,
                      perform: { manager.removeLayout(layout.id) }, revert: { manager.bringBackLayout(layout, at: index) })
    }

    /// The plan: each saved window that would move (and to which display),
    /// then each one that would be skipped and why — current state on the
    /// left of the arrow, the saved target on the right.
    private func restorePreview() -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            if let preview {
                let layout = preview.layout
                let plan = preview.plan
                Text("Restore “\(layout.name)”").font(AOMFont.headline)
                Text("\(plan.moves.count) of \(layout.windows.count) windows move · \(plan.skipped.count) skipped")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                ScrollView {
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        ForEach(plan.moves, id: \.placement) { move in
                            let window = layout.windows[move.placement]
                            Label("\(Self.windowName(window)) → display \(move.display + 1), \(Int(move.frame.width)) × \(Int(move.frame.height))",
                                  systemImage: "arrow.right.circle")
                                .font(AOMFont.callout)
                        }
                        ForEach(plan.skipped, id: \.placement) { skip in
                            Label("\(Self.windowName(layout.windows[skip.placement])) — \(skip.reason.text)",
                                  systemImage: "minus.circle")
                                .aomText(AOMFont.callout, AOMColor.warningText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: SnapEditorMetrics.sheetListHeight)
                HStack {
                    Spacer()
                    Button("Cancel") { previewing = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Restore") {
                        previewing = nil
                        manager.restoreLayout(name: layout.name) { _ in }
                    }.aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(plan.moves.isEmpty || manager.layoutBusy)
                }
            } else {
                Text("This layout is gone.").font(AOMFont.callout)
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: AOMSize.helpPopoverWidth + AOMSpace.x12 * 2)
    }

    private static func windowName(_ window: SavedWindowPlacement) -> String {
        let app = AOMAppDisplayName.name(window.bundleID)
        return window.title.isEmpty ? app : "\(app): \(window.title)"
    }
}
