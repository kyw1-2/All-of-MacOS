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
    /// Where each display is drawn in a canvas of `size` (y down), scaled
    /// uniformly so the whole arrangement fits inside `padding`.
    struct Placed: Equatable {
        var frame: CGRect
        var visibleFrame: CGRect
    }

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
    /// 7.38: while there are no zones, the sets to start from, offered on
    /// the selected display itself (the review: the guide inside the empty
    /// display and the starter cards under the map were a screen apart).
    /// Empty: no offer.
    var starters: [CustomSnapZone.Collection] = []
    var onStarter: (CustomSnapZone.Collection) -> Void = { _ in }
    @State private var monitors: [AOMMonitorInfo] = []
    /// Inspect overlapping zones without replacing the set or moving a window.
    @State private var previewedZoneID: UUID?
    /// The starter set under the pointer; the empty display outlines it.
    @FocusState private var focusedStarter: CustomSnapZone.Collection?
    @State private var previewedStarter: CustomSnapZone.Collection? = nil
    /// The starter row's own width, read once it is laid out. A display
    /// narrower than this gets the one menu instead.
    @State private var starterRowWidth: CGFloat? = nil
    static let canvasHeight: CGFloat = 180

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
        let preview = enabled.first { $0.id == previewedZoneID }
        let targetID = preview.flatMap {
            AOMMonitorCanvasGeometry.exampleDestination($0.targetDisplay, from: selectedID, monitors: monitors)
        }
        return AOMSection("Displays", help: "Choose a display and preview a zone. The dashed area is where you drop the window. The fill shows where it will land.",
                          padding: AOMSpace.x3) {
            if !enabled.isEmpty, selected != nil {
                Picker("Preview zone", selection: Binding<UUID?>(get: { preview?.id }, set: { previewedZoneID = $0 })) {
                    Text("All zones").tag(UUID?.none)
                    ForEach(enabled) { zone in Text(zone.name).tag(Optional(zone.id)) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: AOMSize.sidebarMin)
                .help("Preview a drop from the selected display without moving a window")
            }
        } content: {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                GeometryReader { proxy in
                    let placed = AOMMonitorCanvasGeometry.layout(monitors, in: proxy.size, padding: AOMSpace.x2)
                    ZStack(alignment: .topLeading) {
                        if placed.count == monitors.count {
                            ForEach(monitors.indices, id: \.self) { index in
                                display(monitors[index], placed[index], enabled: enabled, preview: preview, targetID: targetID)
                            }
                            // Over the display, not inside it: the display is
                            // one VoiceOver element, and these are buttons.
                            if !starters.isEmpty, !zones.contains(where: \.isEnabled),
                               let index = monitors.firstIndex(where: { $0.id == selectedID }) {
                                starterOffer(in: placed[index].visibleFrame)
                            }
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                }
                .frame(height: height)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Display arrangement")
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
                            Button("Show All") { previewedZoneID = nil }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("\(preview.name), drop on \(monitor.name), destination \(target.name)")
                    }
                    details(monitor)
                } else {
                    Text(selectedID == nil ? "No displays available." : Self.disconnectedMessage)
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.textSecondary)
                }
            }
        }
        .onAppear { refreshScreens() }
        .onChange(of: zones) { _, _ in previewedZoneID = nil }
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
            // 7.36 (frontend-design: build from the subject's own materials):
            // the display reads as a screen — its menu bar across the top and
            // its Dock along the bottom — not as an empty white box.
            RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                .fill(AOMColor.raised)
            if usable.minY > 0.5 {
                Rectangle()
                    .fill(AOMColor.text.opacity(0.09))
                    .frame(width: place.frame.width, height: usable.minY)
            }
            if let dock {
                Capsule()
                    .fill(AOMColor.text.opacity(0.13))
                    .frame(width: dock.width, height: dock.height)
                    .offset(x: dock.minX, y: dock.minY)
            }
            if let preview {
                if targetID == monitor.id {
                    let rect = AOMMonitorCanvasGeometry.zone(x: preview.targetX, y: preview.targetY, width: preview.targetWidth,
                                                             height: preview.targetHeight, in: usable)
                    Rectangle()
                        .fill(AOMColor.accent.opacity(0.20))
                        .overlay { Rectangle().strokeBorder(AOMColor.accent, lineWidth: 1) }
                        .overlay {
                            if rect.width >= 64, rect.height >= AOMSize.rowStandard {
                                Text(preview.name)
                                    .font(AOMFont.caption.weight(.medium))
                                    .foregroundStyle(AOMColor.text)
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
                    Rectangle()
                        .strokeBorder(AOMColor.text, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .frame(width: drop.width, height: drop.height)
                        .offset(x: drop.minX, y: drop.minY)
                }
            } else if isSelected {
                if enabled.isEmpty {
                    emptyZones(in: usable)
                }
                ForEach(enabled) { zone in
                    let rect = AOMMonitorCanvasGeometry.zone(x: zone.targetX, y: zone.targetY, width: zone.targetWidth,
                                                             height: zone.targetHeight, in: usable)
                    Rectangle()
                        .fill(AOMColor.accent.opacity(0.14))
                        .overlay { Rectangle().strokeBorder(AOMColor.accent.opacity(0.6), lineWidth: 1) }
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                        .help(zone.name)
                }
            }
            RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                .strokeBorder(isSelected ? AOMColor.accent : AOMColor.hairline, lineWidth: isSelected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .frame(width: place.frame.width, height: place.frame.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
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

    /// Pure: the Dock drawn in the strip under the usable area, centred, as
    /// wide as a Dock with a handful of apps; nil when the Dock isn't there.
    static func dockRect(frameSize: CGSize, usable: CGRect) -> CGRect? {
        let strip = frameSize.height - usable.maxY
        guard strip > 1, frameSize.width > 0 else { return nil }
        let width = frameSize.width * 0.42
        let height = max(2, strip * 0.6)
        return CGRect(x: (frameSize.width - width) / 2, y: usable.maxY + (strip - height) / 2, width: width, height: height)
    }

    /// The zones `set` would add (Next Display has no place), outlined on a
    /// display with none.
    static func ghostZones(_ set: CustomSnapZone.Collection = .essentials) -> [CustomSnapZone] {
        set.layouts.filter { $0 != .nextDisplay }.map { $0.zone() }
    }

    /// 7.36 (frontend-design: an empty screen is an invitation to act): no
    /// zones yet — the zones a first set adds, dashed. 7.38: the set under
    /// the pointer in the offer, else the first one offered.
    private func emptyZones(in usable: CGRect) -> some View {
        let zones = Self.ghostZones(previewedStarter ?? focusedStarter ?? starters.first ?? .essentials)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zones.enumerated()), id: \.offset) { _, zone in
                let rect = AOMMonitorCanvasGeometry.zone(x: zone.targetX, y: zone.targetY, width: zone.targetWidth,
                                                         height: zone.targetHeight, in: usable).insetBy(dx: 3, dy: 3)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(AOMColor.textTertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .frame(width: max(0, rect.width), height: max(0, rect.height))
                    .offset(x: rect.minX, y: rect.minY)
            }
            // With no offer (a snap profile is active), where the sets are.
            if starters.isEmpty {
                VStack(spacing: AOMSpace.x0_5) {
                    Text("No zones on this display")
                        .font(AOMFont.callout.weight(.medium))
                        .foregroundStyle(AOMColor.textSecondary)
                    Text("Choose a set below to add them")
                        .font(AOMFont.caption)
                        .foregroundStyle(AOMColor.textGuide)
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

    /// 7.38: the empty display says so and holds the sets a first click
    /// adds (Drag to Snap turns on with them); a display too small for three
    /// buttons offers them as one menu. The menu is built only for such a
    /// display: the row's width, once read, decides (`starterRowWidth`).
    /// A `ViewThatFits` holding both made Window Tiling's first switch about
    /// 17% slower in the page benchmark (run 47249745280, four of four runs).
    private func starterOffer(in usable: CGRect) -> some View {
        let rowFits = usable.height >= 126 && (starterRowWidth.map { $0 <= usable.width - 2 * AOMSpace.x3 } ?? true)
        return VStack(spacing: AOMSpace.x2) {
            if usable.height >= 74 && usable.width >= 136 {
                Text("Choose a Zone Set")
                    .font(AOMFont.headline)
                    .foregroundStyle(AOMColor.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Group {
                if rowFits {
                    HStack(spacing: AOMSpace.x2) {
                        ForEach(starters) { set in
                            Button { onStarter(set) } label: {
                                VStack(spacing: AOMSpace.x1) {
                                    AOMLayoutDiagram(layout: set.previewLayout, highlighted: previewedStarter == set)
                                        .frame(width: 46, height: 28)
                                        .accessibilityHidden(true)
                                    Text(set.shortName).font(AOMFont.callout.weight(.medium))
                                }
                                .padding(.vertical, AOMSpace.x1)
                            }
                            .buttonStyle(AOMSoftButtonStyle())
                            .focused($focusedStarter, equals: set)
                            .onHover { inside in
                                if inside { previewedStarter = set } else if previewedStarter == set { previewedStarter = nil }
                            }
                            .help("\(set.rawValue) adds \(set.layouts.count) zones and turns on Drag to Snap")
                            .accessibilityLabel("Add \(set.rawValue), \(set.layouts.count) zones")
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { starterRowWidth = $0 }
                } else {
                    Menu("Add Zones") {
                        ForEach(starters) { set in
                            Button("\(set.rawValue), \(set.layouts.count) zones") { onStarter(set) }
                        }
                    }
                    .fixedSize()
                    .help("Adds a set of zones and turns on Drag to Snap")
                }
            }
            .controlSize(.small)
            if usable.height >= 150 && usable.width >= 242 {
                Text("Choosing a set turns on Drag to Snap.")
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x2)
        .background(AOMColor.surface, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .frame(width: usable.width, height: usable.height)
        .offset(x: usable.minX, y: usable.minY)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("No zones on this display")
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
            Button("Edit Snap Zones…") { onEditZones(monitor.id) }.aomPrimaryButton()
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
