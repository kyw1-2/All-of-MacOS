import AOMCore
import AppKit
import SwiftUI

// Native Workbench 2 (D21): Window Tiling starts from the real displays.
// Each display is drawn at its arrangement position; its usable area
// (`visibleFrame`, without the menu bar and the Dock) is drawn separately from
// the full frame, and the snap zones — stored normalized, 0…1 from the top
// leading corner — are laid out inside the usable area of the selected
// display, as the snapping engine places windows. The engine is unchanged.

/// One display, in AppKit global coordinates (y up).
struct AOMMonitorInfo: Equatable, Identifiable {
    var id: Int
    var name: String
    var frame: CGRect
    var visibleFrame: CGRect
    var isMain: Bool
}

enum AOMMonitorCanvasGeometry {
    struct Placed: Equatable {
        var frame: CGRect
        var visibleFrame: CGRect
    }

    /// How high a canvas of this width is that the arrangement fills.
    static func height(_ monitors: [AOMMonitorInfo], width: CGFloat, padding: CGFloat) -> CGFloat? {
        guard let first = monitors.first, width > 2 * padding else { return nil }
        let union = monitors.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        guard union.width > 0, union.height > 0 else { return nil }
        return (union.height * (width - 2 * padding) / union.width + 2 * padding).rounded(.up)
    }

    /// Where each display is drawn in a canvas of `size` (y down), scaled
    /// uniformly so the whole arrangement fits inside `padding`.
    static func layout(_ monitors: [AOMMonitorInfo], in size: CGSize, padding: CGFloat) -> [Placed] {
        guard !monitors.isEmpty, size.width > 2 * padding, size.height > 2 * padding else { return [] }
        let union = monitors.dropFirst().reduce(monitors[0].frame) { $0.union($1.frame) }
        guard union.width > 0, union.height > 0 else { return [] }
        let scale = min((size.width - 2 * padding) / union.width, (size.height - 2 * padding) / union.height)
        let drawn = CGSize(width: union.width * scale, height: union.height * scale)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        func place(_ rect: CGRect) -> CGRect {
            // Flip: AppKit's y grows up from the bottom of the union; the canvas's down from the top.
            CGRect(x: origin.x + (rect.minX - union.minX) * scale,
                   y: origin.y + (union.maxY - rect.maxY) * scale,
                   width: rect.width * scale, height: rect.height * scale)
        }
        return monitors.map { Placed(frame: place($0.frame), visibleFrame: place($0.visibleFrame)) }
    }

    /// A normalized zone (0…1, from the top leading corner) inside a drawn
    /// usable area, clamped to it.
    static func zone(x: Double, y: Double, width: Double, height: Double, in visible: CGRect) -> CGRect {
        func unit(_ v: Double) -> CGFloat { CGFloat(v.isFinite ? min(1, max(0, v)) : 0) }
        let minX = unit(x), minY = unit(y)
        let w = min(unit(width), 1 - minX), h = min(unit(height), 1 - minY)
        return CGRect(x: visible.minX + minX * visible.width, y: visible.minY + minY * visible.height,
                      width: w * visible.width, height: h * visible.height)
    }

    /// Read-only examples assume the window and pointer start on the
    /// selected display. Use the monitor order, never the screen's numeric ID.
    static func exampleDestination(_ display: String, from sourceID: Int?, monitors: [AOMMonitorInfo]) -> Int? {
        guard let source = monitors.firstIndex(where: { $0.id == sourceID }) else { return nil }
        switch display {
        case "primary": return monitors.first(where: \.isMain)?.id
        case "next": return monitors[(source + 1) % monitors.count].id
        case "pointer", "current": return monitors[source].id
        default: return nil
        }
    }

    /// What the menu bar and the Dock take from a display, in points.
    static func reserved(frame: CGRect, visible: CGRect) -> (top: CGFloat, bottom: CGFloat, leading: CGFloat, trailing: CGFloat) {
        (top: max(0, frame.maxY - visible.maxY), bottom: max(0, visible.minY - frame.minY),
         leading: max(0, visible.minX - frame.minX), trailing: max(0, frame.maxX - visible.maxX))
    }
}

/// The displays and the active snap zones, drawn to scale. Click a display
/// to see its zones and sizes. Reads the screens on appear and when macOS
/// reports a display change; nothing is polled.
struct AOMMonitorCanvas: View {
    let zones: [CustomSnapZone]
    @Binding var selectedID: Int?
    var onEditZones: (Int) -> Void
    /// 7.36 (spec §03): Window Tiling gives the map over half its height.
    var height: CGFloat = AOMMonitorCanvas.canvasHeight
    /// A genuinely empty preset may offer sets under the display.
    /// Previously disabled zones are never an empty preset.
    var starters: [CustomSnapZone.Collection] = []
    var onStarter: (CustomSnapZone.Collection) -> Void = { _ in }
    @State private var monitors: [AOMMonitorInfo] = []
    /// Inspect overlapping zones without replacing the set or moving a window.
    @State private var previewedZoneID: UUID?
    /// 7.68 (redesign P2): the starter set picked under the map. The
    /// empty display draws its zones full size; nothing is saved until Use.
    @State private var chosenStarter: CustomSnapZone.Collection? = nil
    /// A read-only drawing choice. Applying a set still uses the existing
    /// whole-set confirmation path, never the identity of a preview zone.
    @State private var draftLayout: CustomSnapZone.Layout?
    @Environment(\.aomContrast) private var contrast
    static let canvasHeight: CGFloat = 180
    /// A display as a Mac's: round glass in a dark edge.
    private static let glass: CGFloat = AOMRadius.well
    private static let bezel: CGFloat = AOMSpace.x1

    static func readScreens() -> [AOMMonitorInfo] {
        NSScreen.screens.enumerated().compactMap { index, screen in
            guard let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue else { return nil }
            return AOMMonitorInfo(id: number, name: screen.localizedName, frame: screen.frame,
                                  visibleFrame: screen.visibleFrame, isMain: index == 0)
        }
    }

    static func isConnected(_ id: Int) -> Bool {
        readScreens().contains { $0.id == id }
    }

    static let disconnectedMessage = "Display disconnected. Select a connected display to edit zones."

    private func select(_ id: Int) {
        // Keep the intended ID even if the click races the removal notification.
        selectedID = id
        if !Self.isConnected(id) { refreshScreens() }
    }

    private var selected: AOMMonitorInfo? {
        monitors.first { $0.id == selectedID }
    }

    private func refreshScreens() {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        if WindowTilingPreview.enabled {
            monitors = WindowTilingPreview.monitors
            previewedZoneID = zones.first?.id
            if selectedID == nil { selectedID = monitors.first(where: \.isMain)?.id }
            AOMPreviewLayoutReport.note("Window Tiling", ["displayCount": monitors.count,
                                                         "zoneCount": zones.filter(\.isEnabled).count])
            return
        }
        #endif
        monitors = Self.readScreens()
        // Choose an initial display once. Retain a disconnected ID until the
        // user explicitly picks a different display.
        if selectedID == nil { selectedID = (monitors.first(where: \.isMain) ?? monitors.first)?.id }
    }

    var body: some View {
        let enabled = zones.filter(\.isEnabled)
        let draft = offersStarter
            ? Self.draftZone(draftLayout, in: shownStarter, displayCount: monitors.count) : nil
        let preview = draft ?? enabled.first { $0.id == previewedZoneID }
        let targetID = preview.flatMap {
            AOMMonitorCanvasGeometry.exampleDestination($0.targetDisplay, from: selectedID, monitors: monitors)
        }
        return AOMSection("Displays", detail: offersStarter ? "Preview only" : nil,
                          help: "Choose a display and preview a zone. The dashed area is where you drop the window. The fill shows where it will land.",
                          padding: AOMSpace.cardPadding) {
            if offersStarter {
                draftPicker(current: draft == nil ? nil : draftLayout)
            } else if !enabled.isEmpty, selected != nil {
                AOMPopUp("Preview zone", selection: Binding<UUID?>(get: { preview?.id }, set: { previewedZoneID = $0 }), fills: true) {
                    Text("All zones").tag(UUID?.none)
                    ForEach(enabled) { zone in Text(zone.name).tag(Optional(zone.id)) }
                }
                .labelsHidden()
                .frame(maxWidth: AOMSize.sidebarMin)
                .help("Preview a drop from the selected display without moving a window")
            }
        } content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                GeometryReader { proxy in
                    let placed = AOMMonitorCanvasGeometry.layout(monitors, in: proxy.size, padding: AOMSpace.x3)
                    ZStack(alignment: .topLeading) {
                        if placed.count == monitors.count {
                            ForEach(Array(zip(monitors, placed)), id: \.0.id) { monitor, placement in
                                display(monitor, placement, enabled: enabled, preview: preview, targetID: targetID)
                            }
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .frame(height: height)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Display arrangement")
                if offersStarter { starterRow }
                if let monitor = selected {
                    if let preview, let target = monitors.first(where: { $0.id == targetID }) {
                        HStack(spacing: AOMSpace.x2) {
                            AOMLayoutDiagram(zone: preview, highlighted: true)
                                .frame(width: 40, height: 26)
                                .accessibilityHidden(true)
                            Text(preview.name).font(AOMFont.headline)
                            Image(systemName: "arrow.right").accessibilityHidden(true)
                            Text(target.name).font(AOMFont.body)
                            Spacer()
                            Button("Show All") { draftLayout = nil; previewedZoneID = nil }
                        }
                        #if DEBUG || AOM_INTERNAL_PREVIEWS
                        .aomPreviewSection("tiling.destination", [
                            "draft": draft != nil, "savedCount": zones.count,
                            "selectedSource": monitor.id == selectedID,
                            "sameScreen": monitor.id == target.id,
                            "fullArea": preview.targetWidth == 1 && preview.targetHeight == 1
                        ])
                        #endif
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(preview.name), drop on \(monitor.name), destination \(target.name)")
                    }
                    details(monitor)
                } else {
                    Text(selectedID == nil ? "No displays available." : Self.disconnectedMessage)
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
        }
        .onAppear {
            refreshScreens()
            #if DEBUG || AOM_INTERNAL_PREVIEWS
            if AOMWorkbenchPreviewData.enabled, ProcessInfo.processInfo.arguments.contains("--aom-preview-zone-draft"),
               offersStarter {
                draftLayout = .maximize
            }
            #endif
        }
        .onChange(of: zones) { _, _ in draftLayout = nil; previewedZoneID = nil }
        .onChange(of: starters) { _, _ in draftLayout = nil; chosenStarter = nil }
        .onChange(of: monitors.map(\.id)) { _, ids in
            if draftLayout == .nextDisplay && ids.count < 2 { draftLayout = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshScreens()
        }
    }

    /// One display: its full frame, its usable area inside it and, when it
    /// is the selected one, the zones. Everything is laid out relative to the
    /// display, which is then moved into place, so its click area is the
    /// display itself.
    private func display(_ monitor: AOMMonitorInfo, _ place: AOMMonitorCanvasGeometry.Placed,
                         enabled: [CustomSnapZone], preview: CustomSnapZone?, targetID: Int?) -> some View {
        let isSelected = monitor.id == selected?.id
        let usable = place.visibleFrame.offsetBy(dx: -place.frame.minX, dy: -place.frame.minY)
        let dock = Self.dockRect(frameSize: place.frame.size, usable: usable)
        return ZStack(alignment: .topLeading) {
            // 7.36: the display reads as a screen, with its menu bar and its
            // Dock. 9.0: with a desktop behind them, so a zone looks like the
            // window it will hold instead of a blue square on white.
            Rectangle().fill(contrast == .increased ? AnyShapeStyle(AOMColor.raised) : AnyShapeStyle(AOMTint.color(AOMTint.desktop)))
                .opacity(isSelected ? 1 : AOMDim.behind)
            if usable.minY > 0.5 {
                Rectangle()
                    .fill(Color.white.opacity(0.38))
                    .frame(width: place.frame.width, height: usable.minY)
            }
            if let dock {
                RoundedRectangle(cornerRadius: dock.height * 0.36, style: .continuous)
                    .fill(Color.white.opacity(0.42))
                    .overlay {
                        HStack(spacing: dock.height * 0.22) {
                            ForEach(Self.dockTints, id: \.self) { tint in
                                RoundedRectangle(cornerRadius: dock.height * 0.16, style: .continuous).fill(tint.tile)
                                    .frame(width: dock.height * 0.62, height: dock.height * 0.62)
                            }
                        }
                    }
                    .frame(width: dock.width, height: dock.height)
                    .offset(x: dock.minX, y: dock.minY)
            }
            if let preview {
                if targetID == monitor.id {
                    let rect = AOMMonitorCanvasGeometry.zone(x: preview.targetX, y: preview.targetY, width: preview.targetWidth,
                                                             height: preview.targetHeight, in: usable)
                    zoneShape(filled: 0.86)
                        .overlay {
                            if rect.width >= 64, rect.height >= AOMSize.rowStandard {
                                Text(preview.name)
                                    .aomText(AOMFont.callout.weight(.semibold), contrast == .increased ? AOMColor.text : Color.black.opacity(0.86))
                                    .lineLimit(1)
                                    .padding(.horizontal, AOMSpace.x1)
                            }
                        }
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .help(preview.name)
                }
                if isSelected {
                    let drop = AOMMonitorCanvasGeometry.zone(x: preview.hotX, y: preview.hotY, width: preview.hotWidth,
                                                             height: preview.hotHeight, in: usable)
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .strokeBorder(contrast == .increased ? AOMColor.text : Color.white, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .frame(width: drop.width, height: drop.height)
                        .offset(x: drop.minX, y: drop.minY)
                }
            } else {
                if isSelected && enabled.isEmpty { emptyZones(in: usable) }
                // All Zones uses the same destinations as a single-zone preview.
                ForEach(enabled.filter {
                    AOMMonitorCanvasGeometry.exampleDestination($0.targetDisplay, from: selectedID, monitors: monitors) == monitor.id
                }) { zone in
                    let rect = AOMMonitorCanvasGeometry.zone(x: zone.targetX, y: zone.targetY, width: zone.targetWidth,
                                                             height: zone.targetHeight, in: usable)
                    zoneShape(filled: 0.34)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .help(zone.name)
                }
            }
        }
        .frame(width: place.frame.width, height: place.frame.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: Self.glass, style: .continuous))
        // The display's own edge, then the ring of the chosen one of several.
        .overlay {
            RoundedRectangle(cornerRadius: Self.glass + Self.bezel, style: .continuous)
                .strokeBorder(AOMTint.ink.bottomColor, lineWidth: Self.bezel)
                .padding(-Self.bezel)
                .opacity(isSelected ? 1 : AOMDim.behind)
                .allowsHitTesting(false)
        }
        .overlay {
            if isSelected, monitors.count > 1 || contrast == .increased {
                RoundedRectangle(cornerRadius: Self.glass + Self.bezel + AOMSpace.x1, style: .continuous)
                    .strokeBorder(AOMColor.accent, lineWidth: 2)
                    .padding(-(Self.bezel + AOMSpace.x1))
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { select(monitor.id) }
        .focusable(monitors.count > 1 || !isSelected)
        .onKeyPress(keys: [.space, .return], phases: .down) { press in
            guard press.modifiers.isEmpty else { return .ignored }
            select(monitor.id)
            return .handled
        }
        .offset(x: place.frame.minX, y: place.frame.minY)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(monitor.name)
        .accessibilityValue("\(Int(monitor.frame.width)) by \(Int(monitor.frame.height)) points\(monitor.isMain ? ", main display" : "")")
        .accessibilityAddTraits(.aomSelected(isSelected, base: .isButton))
        .accessibilityAction { select(monitor.id) }
    }

    /// A zone as the window it will hold: a light pane with an edge, inset so
    /// neighbours don't touch.
    private func zoneShape(filled: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return shape.fill(contrast == .increased ? AOMColor.accent.opacity(0.2) : Color.white.opacity(filled))
            .overlay(shape.strokeBorder(contrast == .increased ? AOMColor.accent : Color.white.opacity(0.9), lineWidth: 1.5))
            .padding(1.5)
    }

    private static let dockTints: [AOMTint] = [.blue, .green, .orange, .purple, .graphite]

    /// Pure: the Dock drawn in the strip under the usable area, centred, as
    /// wide as a Dock with a handful of apps; nil when the Dock isn't there.
    static func dockRect(frameSize: CGSize, usable: CGRect) -> CGRect? {
        let strip = frameSize.height - usable.maxY
        guard strip > 1, frameSize.width > 0 else { return nil }
        let width = frameSize.width * 0.42
        let height = max(2, strip * 0.6)
        return CGRect(x: (frameSize.width - width) / 2, y: usable.maxY + (strip - height) / 2, width: width, height: height)
    }

    private var offersStarter: Bool { !starters.isEmpty && zones.isEmpty && selected != nil }
    private var shownStarter: CustomSnapZone.Collection {
        if let chosenStarter, starters.contains(chosenStarter) { return chosenStarter }
        return starters.first ?? .essentials
    }

    /// Draft shapes are immutable. Stage them once; an actual Use action
    /// still creates independent identities through Collection.replacing.
    private static let draftShapes = Dictionary(uniqueKeysWithValues:
        CustomSnapZone.Layout.allCases.map { ($0, $0.zone()) })

    static func draftZone(_ layout: CustomSnapZone.Layout?, in set: CustomSnapZone.Collection,
                          displayCount: Int) -> CustomSnapZone? {
        guard let layout, displayCount > 0, set.layouts.contains(layout),
              layout != .nextDisplay || displayCount > 1 else { return nil }
        return draftShapes[layout]
    }

    private func draftPicker(current: CustomSnapZone.Layout?) -> some View {
        let selection = Binding<CustomSnapZone.Layout?>(get: { current }, set: { draftLayout = $0 })
        return AOMPopUp("Preview destination", selection: selection, fills: true) {
            Text("All zones").tag(CustomSnapZone.Layout?.none)
            ForEach(shownStarter.layouts) { layout in
                let unavailable = layout == .nextDisplay && monitors.count < 2
                Label(unavailable ? "Needs a second display" : layout.rawValue, systemImage: layout.symbol)
                    .tag(Optional(layout))
                    .disabled(unavailable)
            }
        }
        .labelsHidden()
        .frame(maxWidth: AOMSize.sidebarMin)
        .help("Inspect a drop area and destination without moving a window or saving the set")
    }

    /// 7.68 (redesign P2): the sets under the map, not floating inside the
    /// empty display — the display shows the picked set's zones full size,
    /// and only Use saves them (and turns on Drag to Snap).
    private var starterRow: some View {
        let set = shownStarter
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x2) { starterPicker; starterNote(set); Spacer(minLength: AOMSpace.x2); starterUse(set) }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                starterPicker
                HStack(spacing: AOMSpace.x2) { starterNote(set); Spacer(minLength: AOMSpace.x2); starterUse(set) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zone sets")
    }

    private var starterPicker: some View {
        AOMSegmented("Zone set", selection: Binding(get: { shownStarter }, set: { chosenStarter = $0; draftLayout = nil })) {
            ForEach(starters) { Text($0.shortName).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .help("Preview a set of zones on the display; nothing changes until you use it")
    }

    private func starterNote(_ set: CustomSnapZone.Collection) -> some View {
        let needsDisplay = monitors.count < 2 && set.layouts.contains(.nextDisplay)
        return Text("\(set.layouts.count) zones. Turns on Drag to Snap." + (needsDisplay ? " Next Display needs another screen." : ""))
            .aomText(AOMFont.callout, AOMColor.textGuide)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func starterUse(_ set: CustomSnapZone.Collection) -> some View {
        Button("Use \(set.shortName)") { onStarter(set) }
            .aomPrimaryButton()
            .help("Adds these \(set.layouts.count) zones and turns on Drag to Snap")
    }

    /// The zones `set` would add (Next Display has no place), drawn on a
    /// display with none.
    static func ghostZones(_ set: CustomSnapZone.Collection = .essentials) -> [CustomSnapZone] {
        set.layouts.compactMap { $0 == .nextDisplay ? nil : draftShapes[$0] }
    }

    /// Dashed shapes preview the selected starter only, never a disabled layout.
    private func emptyZones(in usable: CGRect) -> some View {
        let previews = offersStarter ? Self.ghostZones(shownStarter) : []
        return ZStack(alignment: .topLeading) {
            ForEach(Array(previews.enumerated()), id: \.offset) { _, zone in
                let rect = AOMMonitorCanvasGeometry.zone(x: zone.targetX, y: zone.targetY, width: zone.targetWidth,
                                                         height: zone.targetHeight, in: usable).insetBy(dx: 3, dy: 3)
                zoneShape(filled: 0.34)
                    .frame(width: max(0, rect.width), height: max(0, rect.height))
                    .offset(x: rect.minX, y: rect.minY)
            }
            // With no offer (a snap profile is active), where the sets are.
            if !offersStarter {
                VStack(spacing: AOMSpace.x0_5) {
                    Text(zones.isEmpty ? "No zones on this display" : "All zones are off")
                        .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                    Text(zones.isEmpty ? "Choose a set below to add them" : "Edit Snap Zones to turn them on")
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, AOMSpace.x3)
                .padding(.vertical, AOMSpace.x2)
                .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .frame(width: usable.width, height: usable.height)
                .offset(x: usable.minX, y: usable.minY)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// "1024 × 677 pt (menu bar 31, Dock 60)": what the menu bar and the Dock
    /// take, in parentheses rather than a middle-dot string.
    static func usable(_ monitor: AOMMonitorInfo, reserved: (top: CGFloat, bottom: CGFloat, leading: CGFloat, trailing: CGFloat)) -> String {
        var taken: [String] = []
        if reserved.top > 0 { taken.append("menu bar \(Int(reserved.top))") }
        if reserved.bottom + reserved.leading + reserved.trailing > 0 {
            taken.append("Dock \(Int(max(reserved.bottom, reserved.leading, reserved.trailing)))")
        }
        let size = "\(Int(monitor.visibleFrame.width)) × \(Int(monitor.visibleFrame.height)) pt"
        return taken.isEmpty ? size : "\(size) (\(taken.joined(separator: ", ")))"
    }

    private func details(_ monitor: AOMMonitorInfo) -> some View {
        let reserved = AOMMonitorCanvasGeometry.reserved(frame: monitor.frame, visible: monitor.visibleFrame)
        let enabled = zones.filter(\.isEnabled).count
        let dimensions = "\(Int(monitor.frame.width)) × \(Int(monitor.frame.height)) pt"
        return HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x1) {
                    Text(monitor.isMain ? "\(monitor.name), main display" : monitor.name)
                        .font(AOMFont.headline)
                        .lineLimit(2)
                    AOMInfoButton("Usable area: \(Self.usable(monitor, reserved: reserved))", topic: "Display")
                }
                Text(dimensions).font(AOMFont.metric).foregroundStyle(AOMColor.textGuide)
                if let text = Self.zonesText(enabled: enabled, total: zones.count) {
                    Text(text).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
            }
            Spacer(minLength: 0)
            let edit = Button("Edit Snap Zones…") { onEditZones(monitor.id) }
            if offersStarter {
                edit.buttonStyle(AOMSoftButtonStyle())
            } else {
                edit.aomPrimaryButton()
            }
        }
    }

    /// "2 on, drawn in the usable area", "4 set up, none on", or nil when
    /// there are no zones yet.
    static func zonesText(enabled: Int, total: Int) -> String? {
        guard total > 0 else { return nil }
        return enabled == 0 ? "\(total) set up, none on" : "\(enabled) on, drawn in the usable area"
    }
}

extension CustomSnapZone.Collection {
    /// The full name and zone count stay in the menu, tooltip and VoiceOver.
    var shortName: String {
        switch self {
        case .essentials: return "Essentials"
        case .corners: return "Corners"
        case .complete: return "Complete"
        }
    }

    /// One characteristic window position from each set, for the picker.
    var previewLayout: CustomSnapZone.Layout {
        switch self {
        case .essentials: return .leftHalf
        case .corners: return .topLeft
        case .complete: return .rightThird
        }
    }
}
