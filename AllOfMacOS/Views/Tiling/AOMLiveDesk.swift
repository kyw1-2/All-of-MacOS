import AOMCore
import AppKit
import SwiftUI

/// Window Tiling's first view (9.4): the person's displays as they stand, with
/// the wallpaper, the Dock's apps and every open window. A small window is
/// dragged where the real one should go; near an edge or over a zone the place
/// it will take is shown before it is let go. Two empty squares came before.
struct AOMLiveDesk: View {
    /// At most this high; no higher than the displays need at the page's width,
    /// which left a strip of nothing over and under them.
    let height: CGFloat
    /// The person's own zones, whose drop areas count here too.
    let zones: [CustomSnapZone]
    let say: (String, AOMTone, (() -> Void)?) -> Void
    let manageLayouts: () -> Void

    @StateObject private var desk = AOMDesk()
    @State private var held: Held?
    @State private var width: CGFloat = 0
    @FocusState private var focused: Bool
    /// The place under the pointer, or the one the keys are on.
    @State private var pointed: CustomSnapZone.Layout?
    @FocusState private var keyed: CustomSnapZone.Layout?
    /// 9.16.0: the list's search, the display the places are on, and what
    /// didn't go where it was sent.
    @State private var query = ""
    @AppStorage("AOMTilingShowsDesktopMap") private var showsDesktopMap = false
    @State private var goal: Int?
    @State private var failure: Failure?
    @Environment(\.aomReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    /// A window in the hand.
    private struct Held: Equatable {
        let id: Int
        var translation: CGSize
        /// The display under the pointer and where the window would go there.
        var display: Int?
        var landing: AOMDeskGeometry.Landing?
    }

    private struct Failure {
        let window: Int
        let text: String
        let retry: () -> Void
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if !desk.isAllowed {
                notice("AOM can't see your windows", "Allow Accessibility to move them from here.", button: "Allow…") { _ = AOMPermission.accessibility.openSettings() }
            } else if !desk.isRead {
                HStack(spacing: AOMSpace.x2) {
                    ProgressView().controlSize(.small)
                    Text("Reading the open windows…").aomText(AOMFont.callout, AOMColor.textGuide)
                }
                .accessibilityElement(children: .combine)
            } else if desk.windows.isEmpty {
                notice("No window to place on this Space", "Open one, or come back from another app.", button: nil) {}
            } else {
                // Choose by title even when several windows overlap on the map.
                // The bounded, searchable list and its action area stay adjacent.
                list
                places
                if chosen == nil {
                    Text("Select a window above to choose its position or display.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Button {
                    showsDesktopMap.toggle()
                    if !showsDesktopMap { focused = false; held = nil }
                } label: {
                    Label(showsDesktopMap ? "Hide Desktop Map" : "Show Desktop Map and Drag Windows",
                          systemImage: showsDesktopMap ? "chevron.down" : "rectangle.on.rectangle")
                }
                .accessibilityValue(showsDesktopMap ? "Expanded" : "Collapsed")
                .help("The map shows real displays and lets you drag a window to another position.")
                if showsDesktopMap {
                    canvas
                    if chosen != nil { Text(Self.keys(displays: desk.displays.count)).aomText(AOMFont.callout, AOMColor.textGuide) }
                }
            }
            AOMDeskLayouts(say: say, manage: manageLayouts, save: keep,
                           saveAllowed: desk.isAllowed && desk.isRead && !desk.windows.isEmpty) { desk.look() }
        }
        .aomOnPageVisibilityChange { desk.follow($0) }
        .onChange(of: desk.chosen) { _, _ in goal = nil }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("tiling.desk", ["displays": desk.displays.count, "windows": desk.windows.count])
#endif
    }

    // MARK: The desk

    private var canvas: some View {
        GeometryReader { proxy in
            let placed = AOMMonitorCanvasGeometry.layout(desk.displays.map(\.info), in: proxy.size, padding: AOMSpace.x3)
            if placed.count == desk.displays.count, let first = desk.displays.first, let place = placed.first {
                let scale = place.frame.width / max(1, first.frame.width)
                let stage = Stage(displays: desk.displays, placed: placed, scale: scale)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(zip(desk.displays, placed)), id: \.0.id) { display, place in
                        AOMDeskDisplay(display: display, place: place, wallpaper: desk.wallpapers[display.id], dock: display.info.isMain ? desk.dock : [])
                    }
                    ForEach(desk.windows) { window in drawn(window, on: stage) }
                    if let held, let display = held.display, let landing = held.landing, let index = desk.displays.firstIndex(where: { $0.id == display }) {
                        plate(landing, in: placed[index].visibleFrame)
                    } else if held == nil, let layout = keyed ?? pointed, let window = chosen, let home = destination(of: window),
                              let index = desk.displays.firstIndex(where: { $0.id == home.id }) {
                        // Where a press of the button would put it.
                        plate(.init(name: layout.rawValue, area: Self.area(layout)), in: placed[index].visibleFrame)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .coordinateSpace(.named(Self.space))
            }
        }
        .frame(height: min(height, AOMMonitorCanvasGeometry.height(desk.displays.map(\.info), width: width, padding: AOMSpace.x3) ?? height))
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .contentShape(Rectangle())
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: [.down, .repeat], action: press)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Your displays and windows")
    }

    private static let space = "aom.desk"

    /// Between a point on the page and one on the displays.
    private struct Stage {
        let displays: [AOMDesk.Display]
        let placed: [AOMMonitorCanvasGeometry.Placed]
        let scale: CGFloat

        private var origin: CGPoint {
            guard let display = displays.first, let place = placed.first else { return .zero }
            return CGPoint(x: place.frame.minX - display.frame.minX * scale, y: place.frame.minY - display.frame.minY * scale)
        }

        func rect(_ frame: CGRect) -> CGRect {
            CGRect(x: origin.x + frame.minX * scale, y: origin.y + frame.minY * scale, width: frame.width * scale, height: frame.height * scale)
        }

        func point(_ at: CGPoint) -> CGPoint { CGPoint(x: (at.x - origin.x) / scale, y: (at.y - origin.y) / scale) }

        func display(at point: CGPoint) -> AOMDesk.Display? { displays.first { $0.frame.contains(point) } }
    }

    private func drawn(_ window: AOMDesk.Window, on stage: Stage) -> some View {
        let rect = stage.rect(window.frame)
        let isHeld = held?.id == window.id
        return AOMDeskWindow(window: window, picture: window.windowID.flatMap { desk.pictures[$0] }, isChosen: desk.chosen == window.id, isKeyed: focused)
            .frame(width: max(18, rect.width), height: max(14, rect.height))
            .shadow(color: .black.opacity(isHeld ? 0.34 : 0.2), radius: isHeld ? 14 : 4, y: isHeld ? 8 : 2)
            .scaleEffect(isHeld && !reduceMotion ? 1.02 : 1)
            .offset(x: rect.minX + (isHeld ? held?.translation.width ?? 0 : 0), y: rect.minY + (isHeld ? held?.translation.height ?? 0 : 0))
            .zIndex(isHeld ? 2 : 0)
            .animation(reduceMotion || isHeld ? nil : AOMMotion.standardCurve, value: window.frame)
            .gesture(drag(window, on: stage))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(window.app), \(window.title)")
            .accessibilityValue(place(of: window)?.rawValue ?? "")
            .accessibilityAddTraits(.aomSelected(desk.chosen == window.id, base: .isButton))
            .accessibilityAction { desk.chosen = window.id }
    }

    private func drag(_ window: AOMDesk.Window, on stage: Stage) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
            .onChanged { value in
                desk.chosen = window.id
                focused = true
                guard held != nil || hypot(value.translation.width, value.translation.height) > 3 else { return }
                let at = stage.point(value.location), display = stage.display(at: at)
                let landing = display.flatMap { display in
                    AOMDeskGeometry.landing(at: point(at, in: display.visible), zones: dropZones)
                }
                if landing != held?.landing, landing != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
                held = Held(id: window.id, translation: value.translation, display: display?.id, landing: landing)
            }
            .onEnded { value in
                guard let now = held else { return }
                held = nil
                let at = stage.point(value.location)
                guard let display = stage.display(at: at) ?? desk.display(of: window) else { return }
                if let landing = now.landing {
                    desk.place(window, landing.area, on: display) { told(window, $0, landing.name) }
                } else {
                    let moved = CGSize(width: value.translation.width / stage.scale, height: value.translation.height / stage.scale)
                    let frame = AOMDeskGeometry.placed(window.frame.size, middle: CGPoint(x: window.frame.midX + moved.width, y: window.frame.midY + moved.height),
                                                       in: display.visible)
                    desk.place(window, at: frame) { told(window, $0, nil) }
                }
            }
    }

    private func point(_ at: CGPoint, in visible: CGRect) -> CGPoint {
        CGPoint(x: (at.x - visible.minX) / max(1, visible.width), y: (at.y - visible.minY) / max(1, visible.height))
    }

    private var dropZones: [(name: String, drop: CGRect, area: CGRect)] {
        zones.filter { $0.isEnabled && $0.isValid && $0.targetDisplay != "next" && $0.targetDisplay != "primary" }.map {
            ($0.name, CGRect(x: $0.hotX, y: $0.hotY, width: $0.hotWidth, height: $0.hotHeight),
             CGRect(x: $0.targetX, y: $0.targetY, width: $0.targetWidth, height: $0.targetHeight))
        }
    }

    /// Where the window will stand once it is let go.
    private func plate(_ landing: AOMDeskGeometry.Landing, in visible: CGRect) -> some View {
        let rect = AOMDeskGeometry.frame(landing.area, in: visible).insetBy(dx: 2, dy: 2)
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return shape.fill(.white.opacity(0.32))
            .overlay { shape.strokeBorder(.white, lineWidth: 2) }
            .overlay(alignment: .bottom) {
                Text(landing.name).font(AOMFont.callout.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x0_5)
                    .background(.black.opacity(0.66), in: Capsule())
                    .padding(AOMSpace.x2)
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .zIndex(1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // MARK: The windows by name

    private var list: some View {
        AOMDeskWindowList(groups: AOMDeskWindowList.groups(desk.windows, displays: desk.displays.map { ($0.id, $0.info.name) }, query: query,
                                                           home: { desk.display(of: $0)?.id }, place: { place(of: $0)?.rawValue }),
                          total: desk.windows.count, showsDisplays: desk.displays.count > 1, query: $query,
                          chosen: $desk.chosen, place: { keyed = .leftHalf })
    }

    /// Where the places put the window: the display that was picked, or the one
    /// it is on.
    private func destination(of window: AOMDesk.Window) -> AOMDesk.Display? {
        desk.displays.first { $0.id == goal } ?? desk.display(of: window)
    }

    // MARK: The window chosen

    static let quick: [CustomSnapZone.Layout] = [.leftHalf, .rightHalf, .topHalf, .bottomHalf, .center, .maximize]
    private static let more: [(String, [CustomSnapZone.Layout])] = [
        ("Quarters", [.topLeft, .topRight, .bottomLeft, .bottomRight]), ("Thirds", [.leftThird, .centerThird, .rightThird]),
        ("Two Thirds", [.leftTwoThirds, .rightTwoThirds]),
    ]

    private var chosen: AOMDesk.Window? { desk.windows.first { $0.id == desk.chosen } }

    private static func area(_ layout: CustomSnapZone.Layout) -> CGRect {
        let zone = layout.zone()
        return CGRect(x: zone.targetX, y: zone.targetY, width: zone.targetWidth, height: zone.targetHeight)
    }

    /// The word under a place's picture; the whole name is in the tip.
    static func short(_ layout: CustomSnapZone.Layout) -> String {
        switch layout {
        case .leftHalf: "Left"
        case .rightHalf: "Right"
        case .topHalf: "Top"
        case .bottomHalf: "Bottom"
        case .center: "Center"
        case .maximize: "Fill"
        default: layout.rawValue
        }
    }

    /// What the keys do to the window chosen.
    static func keys(displays: Int) -> String {
        displays > 1 ? "Arrow keys place it. ⌥ with an arrow changes the display. Return brings it to the front."
            : "Arrow keys place it. Return brings it to the front."
    }

    /// The named place a window stands in now.
    private func place(of window: AOMDesk.Window) -> CustomSnapZone.Layout? {
        guard let display = desk.display(of: window) else { return nil }
        return (Self.quick + Self.more.flatMap(\.1)).first { AOMDeskGeometry.stands(window.frame, in: Self.area($0), of: display.visible) }
    }

    @ViewBuilder private var places: some View {
        if let window = chosen {
            let now = place(of: window)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                AOMSectionTitle("Place Selected Window")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        name(window)
                        Spacer(minLength: AOMSpace.x2)
                        targetDisplay(window)
                    }
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        name(window)
                        targetDisplay(window)
                    }
                }
                Text("Choose a position to move just this window.").aomText(AOMFont.callout, AOMColor.textGuide)
                buttons(window, now)
                if let failure, failure.window == window.id {
                    AOMNotice(.warning, "It didn’t move", detail: failure.text) {
                        Button("Try Again", action: failure.retry)
                        Button("Bring to Front") { desk.bringForward(window) }
                    }
                }
            }
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomCardBackground()
        }
    }

    @ViewBuilder private func targetDisplay(_ window: AOMDesk.Window) -> some View {
        if desk.displays.count > 1 { goalPicker(window) }
        else if let target = destination(of: window) {
            Label("Place on: \(target.info.name)", systemImage: "display")
                .aomText(AOMFont.callout, AOMColor.textGuide)
        }
    }

    /// Where the places put it, by the display's name.
    private func goalPicker(_ window: AOMDesk.Window) -> some View {
        AOMPopUp("Place on", selection: Binding(get: { destination(of: window)?.id ?? 0 }, set: { goal = $0 })) {
            ForEach(desk.displays) { Text($0.info.name).tag($0.id) }
        }
        .fixedSize()
        .help("The display that Left, Right and the other places are on")
    }

    private func name(_ window: AOMDesk.Window) -> some View {
        HStack(spacing: AOMSpace.x2) {
            AOMDeskIcon(bundleID: window.bundleID).frame(width: AOMIcon.launcherTile, height: AOMIcon.launcherTile)
            VStack(alignment: .leading, spacing: 0) {
                Text(window.title.isEmpty ? window.app : window.title).aomText(AOMFont.headline, AOMColor.text).truncationMode(.middle)
                let size = "\(Int(window.frame.width)) × \(Int(window.frame.height))"
                Text(window.title.isEmpty || window.title == window.app ? size : "\(window.app) · \(size)")
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
            }
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ window: AOMDesk.Window, _ now: CustomSnapZone.Layout?) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: AOMSize.placeButton.width + AOMSpace.x2),
                                         spacing: AOMSpace.x2)], spacing: AOMSpace.x2) {
                ForEach(Self.quick, id: \.self) { layout in
                    Button { place(window, layout) } label: {
                        AOMLayoutDiagram(layout: layout, highlighted: now == layout)
                            .frame(width: AOMSize.placeShape.width, height: AOMSize.placeShape.height)
                            .frame(width: AOMSize.placeButton.width, height: AOMSize.placeButton.height)
                            .background { if now != layout { Capsule().fill(AOMColor.controlFill(scheme)) } }
                    }
                    .buttonStyle(PlaceButtonStyle(name: Self.short(layout), lit: now == layout, pointed: pointed == layout))
                    .focused($keyed, equals: layout)
                    .onHover { inside in
                        if inside { pointed = layout } else if pointed == layout { pointed = nil }
                    }
                    .help(layout.rawValue)
                    .accessibilityLabel(layout.rawValue)
                    .accessibilityHint("Moves the selected window to this position")
                    .accessibilityAddTraits(.aomSelected(now == layout, base: .isButton))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) { extraPlaces(window) }
                VStack(alignment: .leading, spacing: AOMSpace.x2) { extraPlaces(window) }
            }
        }
        .controlSize(.regular)
    }

    @ViewBuilder private func extraPlaces(_ window: AOMDesk.Window) -> some View {
        Menu("More Positions") {
            ForEach(Self.more, id: \.0) { group in
                Section(group.0) { ForEach(group.1, id: \.self) { layout in Button(layout.rawValue) { place(window, layout) } } }
            }
        }
        .menuStyle(AOMSoftMenuStyle())
        .fixedSize()
        if desk.displays.count > 1 {
            Button("Move to Next Display") { desk.moveToNextDisplay(window) { told(window, $0, "Next Display") } }
        }
        Button("Bring to Front") { desk.bringForward(window) }
    }

    private func keep() {
        let now = Date()
        let name = "Layout \(now.formatted(.dateTime.month(.abbreviated).day())), \(now.aomTime)"
        // 9.5.9: two in one minute are two layouts; the second took the first one's place.
        WindowManager.shared.saveLayout(name: name, asNew: true) { done in
            let manager = WindowManager.shared
            guard done, let kept = manager.layouts.last else {
                say(manager.lastLayoutResult, .warning, nil)
                if manager.layouts.count >= WindowManager.layoutLimit { manageLayouts() }
                return
            }
            say("Saved \(WindowManager.windows(kept.windows.count)) as “\(kept.name)”", .success) { manager.removeLayout(kept.id) }
        }
    }

    private func place(_ window: AOMDesk.Window, _ layout: CustomSnapZone.Layout) {
        guard let display = destination(of: window) else { return }
        let name = desk.displays.count > 1 ? "\(layout.rawValue) on \(display.info.name)" : layout.rawValue
        desk.place(window, Self.area(layout), on: display) { done in
            told(window, done, name) { self.place(window, layout) }
        }
    }

    /// `again`: sends it to the same place once more.
    private func told(_ window: AOMDesk.Window, _ done: Bool, _ place: String?, again: (() -> Void)? = nil) {
        failure = done ? nil : Failure(window: window.id, text: desk.reason(for: window), retry: again ?? { desk.look() })
        if done {
            say(place.map { "\(window.app): \($0)" } ?? "Moved \(window.app)", .success) { desk.undo { if !$0 { say("Couldn't put it back", .warning, nil) } } }
        } else {
            say("\(window.app) didn't let its window be moved", .warning, nil)
        }
    }

    // MARK: Keys

    /// Tab goes through the windows, the arrows place the one chosen, ⌥ and an
    /// arrow takes it to the other display, Return brings it forward.
    private func press(_ press: KeyPress) -> KeyPress.Result {
        guard let window = chosen, let at = desk.windows.firstIndex(of: window) else { return .ignored }
        switch press.key {
        case .tab:
            // Front to back; past the last one the keys go on through the page.
            let next = press.modifiers.contains(.shift) ? at + 1 : at - 1
            guard desk.windows.indices.contains(next) else { return .ignored }
            desk.chosen = desk.windows[next].id
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            if press.modifiers.contains(.option) {
                guard desk.displays.count > 1 else { return .ignored }
                desk.moveToNextDisplay(window) { told(window, $0, "Next Display") }
            } else {
                place(window, press.key == .leftArrow ? .leftHalf : press.key == .rightArrow ? .rightHalf : press.key == .upArrow ? .maximize : .bottomHalf)
            }
        case .return: desk.bringForward(window)
        default: return .ignored
        }
        return .handled
    }

    private func notice(_ title: String, _ detail: String, button: String?, _ run: @escaping () -> Void) -> some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).aomText(AOMFont.headline, AOMColor.text)
                Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
            }
            Spacer(minLength: 0)
            if let button { Button(button, action: run) }
        }
        .padding(AOMSpace.x3)
        .aomCardBackground()
    }
}

// MARK: - What is on it

/// An app's own icon; a plain window where the app is gone.
struct AOMDeskIcon: View {
    let bundleID: String

    var body: some View {
        if let icon = AppMetadataCache.shared.icon(for: bundleID) {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else {
            Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(AOMColor.textSecondary)
        }
    }
}

/// One display: its wallpaper, the menu bar and the apps in the Dock.
private struct AOMDeskDisplay: View {
    let display: AOMDesk.Display
    let place: AOMMonitorCanvasGeometry.Placed
    let wallpaper: CGImage?
    let dock: [String]
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        let usable = place.visibleFrame.offsetBy(dx: -place.frame.minX, dy: -place.frame.minY)
        let glass = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        ZStack(alignment: .topLeading) {
            if let wallpaper, contrast != .increased {
                Image(decorative: wallpaper, scale: 1).resizable().interpolation(.medium).scaledToFill()
                    .frame(width: place.frame.width, height: place.frame.height)
            } else {
                AOMTint.color(AOMTint.desktop)
            }
            if usable.minY > 0.5 { Color.black.opacity(0.28).frame(height: usable.minY) }
            if let strip = AOMMonitorCanvas.dockRect(frameSize: place.frame.size, usable: usable), !dock.isEmpty {
                HStack(spacing: strip.height * 0.12) {
                    ForEach(dock, id: \.self) { AOMDeskIcon(bundleID: $0).frame(width: strip.height * 0.8, height: strip.height * 0.8) }
                }
                .padding(.horizontal, strip.height * 0.2)
                .frame(height: strip.height)
                .background(.white.opacity(0.36), in: RoundedRectangle(cornerRadius: strip.height * 0.32, style: .continuous))
                .frame(width: place.frame.width)
                .offset(y: strip.minY)
            }
        }
        .frame(width: place.frame.width, height: place.frame.height, alignment: .topLeading)
        .clipShape(glass)
        .overlay {
            RoundedRectangle(cornerRadius: AOMRadius.well + AOMSpace.x1, style: .continuous)
                .strokeBorder(AOMTint.ink.bottomColor, lineWidth: AOMSpace.x1).padding(-AOMSpace.x1)
        }
        .offset(x: place.frame.minX, y: place.frame.minY)
        .help("\(display.info.name), \(Int(display.frame.width)) × \(Int(display.frame.height))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(display.info.name)\(display.info.isMain ? ", main display" : "")")
    }
}

/// One window: its picture where AOM may take one, else a plain one with its
/// app's icon, under a title bar with its name.
private struct AOMDeskWindow: View {
    let window: AOMDesk.Window
    let picture: CGImage?
    let isChosen: Bool
    /// The keys are the desk's: the chosen one is ringed in the accent.
    let isKeyed: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        GeometryReader { proxy in
            let size = proxy.size, bar = min(AOMSpace.x4, size.height * 0.3)
            ZStack(alignment: .topLeading) {
                if let picture {
                    Image(decorative: picture, scale: 1).resizable().interpolation(.high).frame(width: size.width, height: size.height)
                } else {
                    AOMColor.surface
                    HStack(spacing: AOMSpace.x1) {
                        if size.width > 60 {
                            Text(window.title.isEmpty ? window.app : window.title)
                                .font(AOMFont.badge).foregroundStyle(AOMColor.text).lineLimit(1).truncationMode(.middle)
                        }
                    }
                    .frame(width: size.width - AOMSpace.x2, height: bar)
                    .padding(.horizontal, AOMSpace.x1)
                    .background(AOMColor.sunken)
                }
                let icon = min(44, min(size.width, size.height) * (picture == nil ? 0.36 : 0.26))
                AOMDeskIcon(bundleID: window.bundleID)
                    .frame(width: icon, height: icon)
                    .shadow(color: .black.opacity(picture == nil ? 0 : 0.35), radius: 3, y: 1)
                    .position(x: size.width / 2, y: picture == nil ? bar + (size.height - bar) / 2 : size.height - icon * 0.7)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.black.opacity(0.2), lineWidth: 0.5) }
        .overlay {
            if isChosen {
                RoundedRectangle(cornerRadius: AOMRadius.control + 3, style: .continuous)
                    .strokeBorder(isKeyed ? AnyShapeStyle(AOMColor.accent) : AnyShapeStyle(.white), lineWidth: 2).padding(-3)
            }
        }
        .contentShape(shape)
        .help(window.title.isEmpty ? window.app : "\(window.app): \(window.title)")
    }
}

// MARK: - Layouts kept

/// Saved layouts apply to all windows, separate from the selected-window controls.
struct AOMDeskLayouts: View {
    let say: (String, AOMTone, (() -> Void)?) -> Void
    let manage: () -> Void
    let save: () -> Void
    let saveAllowed: Bool
    let moved: () -> Void
    @State private var layouts = WindowManager.shared.layouts
    @State private var review: Review?
    @State private var request = UUID()

    private struct Review: Identifiable {
        var id: UUID { layout.id }
        let layout: SavedWindowLayout
        let plan: SavedWindowRestorePlan
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle("Saved Window Layouts", detail: "Keep or restore the positions of all windows.") {
                Button("Manage…", action: manage).help("Manage saved window layouts")
                Button("Save Current Layout", systemImage: "plus", action: save)
                    .disabled(!saveAllowed)
            }
            if !layouts.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: AOMSpace.x3) {
                        ForEach(layouts) { layout in
                            Button { restore(layout) } label: { AOMDeskCover(layout: layout) }
                                .buttonStyle(AOMCardButtonStyle(radius: AOMRadius.well))
                                .help("Put \(layout.windows.count) windows back as in “\(layout.name)”")
                                .contextMenu {
                                    Button("Put Windows Back") { restore(layout) }
                                    Button("Manage Saved Windows…", action: manage)
                                }
                        }
                    }
                    .padding(AOMSpace.x0_5)
                }
                .scrollIndicators(.automatic)
            } else {
                Text("No saved layouts. Save the current positions to return to them later.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
            }
        }
        .onReceive(WindowManager.shared.$layouts) { layouts = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kept layouts")
        .aomSheet(item: $review) { item in
            AOMLayoutReview(layout: item.layout, plan: item.plan, cancel: { review = nil }) {
                review = nil
                apply(item.layout, plan: item.plan)
            }
        }
    }

    private func restore(_ layout: SavedWindowLayout) {
        let token = UUID()
        request = token
        WindowManager.shared.restorePreview(name: layout.name) { plan in
            guard token == request else { return }
            guard let plan else { say("Couldn't read this layout", .warning, nil); return }
            if !plan.needsReview { apply(layout, plan: nil) }
            else { review = Review(layout: layout, plan: plan) }
        }
    }

    private func apply(_ layout: SavedWindowLayout, plan: SavedWindowRestorePlan?) {
        let manager = WindowManager.shared
        guard manager.layouts.contains(where: { $0.id == layout.id && $0.name == layout.name && $0.windows == layout.windows && $0.displayFrames == layout.displayFrames }) else {
            say("This layout changed. Review it again.", .warning, nil)
            return
        }
        let before = manager.lastPlacementID
        manager.restoreLayout(name: layout.name, reviewed: plan) { done in
            let result = manager.lastLayoutResult
            var undo: (() -> Void)?
            if let token = manager.lastPlacementID, token != before {
                undo = {
                    manager.undoPlacement(token) { ok in
                        if !ok { say("Couldn't restore the previous windows", .warning, nil) }
                        moved()
                    }
                }
            }
            say(done ? "Windows are back as in “\(layout.name)”" : result.isEmpty ? "Couldn't put the windows back" : result, done ? .success : .warning, undo)
            moved()
        }
    }
}

/// A kept layout as a small desk: every window where it was, with its icon.
struct AOMDeskCover: View {
    let layout: SavedWindowLayout
    var showsName = true

    var body: some View {
        let displays = layout.windows.reduce(into: [String]()) { if !$0.contains($1.displayID) { $0.append($1.displayID) } }.prefix(3)
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x0_5) {
                ForEach(Array(displays), id: \.self) { display in
                    GeometryReader { proxy in
                        ZStack(alignment: .topLeading) {
                            AOMTint.color(AOMTint.desktop)
                            ForEach(Array(layout.windows.filter { $0.displayID == display }.prefix(12).enumerated()), id: \.offset) { _, window in
                                let rect = AOMDeskGeometry.frame(window.normalizedFrame, in: CGRect(origin: .zero, size: proxy.size))
                                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(AOMColor.surface)
                                    .overlay { RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(.black.opacity(0.2), lineWidth: 0.5) }
                                    .overlay { AOMDeskIcon(bundleID: window.bundleID).frame(width: min(16, rect.height * 0.7), height: min(16, rect.height * 0.7)) }
                                    .frame(width: max(4, rect.width - 1), height: max(4, rect.height - 1))
                                    .offset(x: rect.minX, y: rect.minY)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: AOMSpace.x1, style: .continuous))
                    }
                }
            }
            if showsName { Text(layout.name).aomText(AOMFont.callout, AOMColor.text).lineLimit(1) }
        }
        .padding(AOMSpace.x2)
        .frame(width: AOMSize.deskCover.width, height: AOMSize.deskCover.height)
    }
}

/// 9.14: a place as its picture with its name under it. Six pictures without
/// names had to be pointed at one by one. The name is pressed too.
private struct PlaceButtonStyle: ButtonStyle {
    let name: String
    let lit: Bool
    let pointed: Bool

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: AOMSpace.x0_5) {
            configuration.label
                .background { AOMModuleFill(lit: lit, active: pointed || configuration.isPressed) }
            Text(name)
                .aomText(AOMFont.caption.weight(lit ? .semibold : .regular), lit ? AOMColor.text : AOMColor.textGuide)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .aomPressDip(configuration.isPressed)
        .aomAnimation(.hover, value: pointed)
        .aomAnimation(.quick, value: lit)
    }
}
