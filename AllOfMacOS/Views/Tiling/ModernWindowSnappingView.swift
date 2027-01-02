import AOMCore
import AppKit
import SwiftUI

/// Window Tiling opens on the person's own displays and the windows open on
/// them (9.4, `AOMLiveDesk`); then the snap zones beside the profile and
/// controls that govern them, and placing the front window once. Manual tiling
/// stays independent of both automatic modes; gesture tuning lives below the
/// working area.
struct ModernWindowSnappingView: View {
    @EnvironmentObject var appState: AppState
    enum Placement: String, CaseIterable {
        case windows, zones, front, controls

        var title: String {
            switch self {
            case .windows: "Arrange Windows"
            case .zones: "Snap Zones"
            case .front: "Front Window"
            case .controls: "Gestures and Controls"
            }
        }

        var detail: String {
            switch self {
            case .windows: "Select any open window and choose where to put it. The desktop map also supports dragging."
            case .zones: "Choose the displays and zones used for automatic snapping."
            case .front: "Move the front window once, or pin a window above the others."
            case .controls: "Configure title bar gestures, keyboard shortcuts, the grid, the Dock and advanced options."
            }
        }

        var symbol: String {
            switch self {
            case .windows: "macwindow.on.rectangle"
            case .zones: "rectangle.split.2x1"
            case .front: "macwindow"
            case .controls: "hand.tap"
            }
        }
    }
    @State private var placement = ModernWindowSnappingView.opening
    private var manualTiling: Bool { placement == .front }

    /// The desk, but for the previews that are about zones.
    private static var opening: Placement {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if WindowTilingPreview.enabled || ProcessInfo.processInfo.arguments.contains("--aom-preview-zone-draft") { return .zones }
#endif
        return .windows
    }
    @State private var manualDisplayCount = 0
    @State private var pointerLayout: CustomSnapZone.Layout?
    @State private var focusedLayout: CustomSnapZone.Layout?
    @State private var zoneReview: SnapZoneStarters.Review?
    private var previewLayout: CustomSnapZone.Layout? {
        guard let layout = pointerLayout ?? focusedLayout,
              Self.canTile(layout, displayCount: manualDisplayCount) else { return nil }
        return layout
    }
    @StateObject private var toast = AOMToastModel()
    @State private var selectedDisplayID: Int?
    @State private var zoneEdit: ZoneEdit?

    private struct ZoneEdit: Identifiable {
        let id: Int
        let preset: Preset
        let profile: SnapLayoutProfile?
    }

    private func editZones(for id: Int?) {
        guard let id else {
            toast.show("Select a display to edit zones.", tone: .warning)
            return
        }
        guard AOMMonitorCanvas.isConnected(id) else {
            toast.show(AOMMonitorCanvas.disconnectedMessage, tone: .warning)
            return
        }
        zoneEdit = ZoneEdit(id: id, preset: appState.currentPreset, profile: appState.activeSnapProfile)
    }
    @State private var showingProfiles = false
    @State private var showingWindowLayouts = false
    /// 7.3: work scenes.
    @State private var showingScenes = false
    @State private var showsAdvanced = true
    @AppStorage(TitleBarWindowSnap.enabledKey) private var trackpadSnapOn = false
    @AppStorage(TitleBarWindowSnap.hapticKey) private var trackpadSnapHaptic = true
    @AppStorage(TitleBarWindowSnap.activateKey) private var trackpadSnapActivate = true
    @AppStorage(TitleBarWindowSnap.keepPointerKey) private var trackpadSnapKeepPointer = false
    @AppStorage(TitleBarWindowSnap.thirdsKey) private var trackpadSnapThirds = false
    @AppStorage(TitleBarWindowSnap.previewKey) private var trackpadSnapPreview = true
    @AppStorage(TitleBarWindowSnap.holdCancelKey) private var holdCancelSeconds = TitleBarWindowSnap.holdCancelDefault
    @AppStorage(TitleBarWindowSnap.pinchKey) private var trackpadSnapPinch = true
    @AppStorage(TitleBarWindowSnap.doubleTapKey) private var trackpadSnapDoubleTap = SwishSnap.DoubleTap.restoreOrCenter.rawValue
    @AppStorage(TitleBarWindowSnap.holdKey) private var trackpadSnapHold = true
    @AppStorage(TitleBarWindowSnap.downActionKey) private var trackpadSnapDownAction = SwishSnap.DownAction.minimize.rawValue
    @AppStorage(TitleBarWindowSnap.modifiersKey) private var trackpadSnapModifiers = true
    @AppStorage(TitleBarWindowSnap.sensitivityKey) private var trackpadSnapSensitivity = TitleBarWindowSnap.sensitivityDefault
    // 3.3.2 Swish snapping options. The grid is empty until chosen, and then
    // follows the 3.3.2 Thirds switch (`trackpadSnapGrid`).
    @AppStorage(TitleBarWindowSnap.gridKey) private var trackpadSnapGridRaw = ""
    @AppStorage(TitleBarWindowSnap.almostKey) private var trackpadSnapAlmost = false
    @AppStorage(TitleBarWindowSnap.hotkeysKey) private var trackpadSnapHotkeys = SwishSnap.HotkeyScheme.off.rawValue
    @AppStorage(TitleBarWindowSnap.dragUnsnapKey) private var trackpadSnapDragUnsnap = true
    @AppStorage(TitleBarWindowSnap.resizeAdjacentKey) private var trackpadSnapResizeAdjacent = true
    @AppStorage(TitleBarWindowSnap.resnapKey) private var trackpadSnapResnap = true
    @AppStorage(TitleBarWindowSnap.animationKey) private var trackpadSnapAnimation = SwishSnap.AnimationSpeed.normal.rawValue
    @AppStorage(TitleBarWindowSnap.marginKey) private var trackpadSnapMargin = 0.0
    @AppStorage(TitleBarWindowSnap.stageManagerOffsetKey) private var stageManagerOffset = 0.0
    @AppStorage(TrackpadUtilityGestures.spacesEnabledKey) private var topBarSpaceSwipe = true
    @AppStorage(TrackpadUtilityGestures.dockQuitEnabledKey) private var dockPinchQuit = true
    @AppStorage(TrackpadUtilityGestures.dockGesturesKey) private var dockGestures = true
    @AppStorage(TrackpadUtilityGestures.menuBarGesturesKey) private var menuBarGestures = true
    // Multi-motion, tab gestures, the tooltip, native
    // tiling, the external display timeout and the ⌃⌥ center key. The Super
    // switch and the modifier roles live in `SwishModifierRolesSection`.
    @AppStorage(TitleBarWindowSnap.motionPauseKey) private var motionPause = TitleBarWindowSnap.motionPauseDefault
    @AppStorage(TitleBarWindowSnap.tabGesturesKey) private var trackpadSnapTabs = true
    @AppStorage(TitleBarWindowSnap.tooltipKey) private var trackpadSnapTooltip = true
    @AppStorage(TitleBarWindowSnap.nativeTilingKey) private var nativeTiling = false
    @AppStorage(TitleBarWindowSnap.resnapDelayKey) private var resnapDelay = TitleBarWindowSnap.resnapDelay
    @AppStorage(TitleBarWindowSnap.hotkeyCenterKey) private var hotkeyCenter = SwishSnap.HotkeyCenterKey.escape.rawValue
    /// macOS's own tiling options, read (never written) when the page appears
    /// and when AOM comes back to the front, e.g. from System Settings.
    @State private var systemTiling: NativeTiling.SystemOptions?
    @State private var readiness: [TrackpadReadiness.Item] = []
    /// Read in actions, not observed: a page change never re-renders this view.
    @Environment(\.aomPageActivity) private var pageActivity

    /// Layouts grouped the way the Window menu groups them, with short labels
    /// (the full name stays in help and VoiceOver).
    private struct LayoutGroup: Identifiable {
        let title: String
        let layouts: [(layout: CustomSnapZone.Layout, label: String)]
        var id: String { title }
    }

    private let layoutGroups: [LayoutGroup] = [
        LayoutGroup(title: "Halves", layouts: [(.leftHalf, "Left"), (.rightHalf, "Right"), (.topHalf, "Top"), (.bottomHalf, "Bottom")]),
        LayoutGroup(title: "Quarters", layouts: [(.topLeft, "Top Left"), (.topRight, "Top Right"),
                                                 (.bottomLeft, "Bottom Left"), (.bottomRight, "Bottom Right")]),
        LayoutGroup(title: "Thirds", layouts: [(.leftThird, "Left"), (.centerThird, "Center"), (.rightThird, "Right")]),
        LayoutGroup(title: "Two Thirds", layouts: [(.leftTwoThirds, "Left"), (.rightTwoThirds, "Right")]),
        LayoutGroup(title: "Fill", layouts: [(.maximize, "Maximize"), (.center, "Center"), (.nextDisplay, "Next Display")])
    ]

    private var requiresOption: Bool {
        appState.activeSnapProfile?.requiresOption ?? appState.currentPreset.snappingRequiresOption
    }
    private var showsPreview: Bool {
        appState.activeSnapProfile?.showsPreview ?? appState.currentPreset.snappingShowsPreview
    }

    /// Match the set once for the strip, not once per chip and picker.
    private var currentCollection: CustomSnapZone.Collection? {
        WindowTilingOverview.collection(for: appState.effectiveSnapZones)
    }

    /// D02: one or two columns, with hysteresis (see `updateWide`).
    @State private var wideLayout = false

    var body: some View {
        GeometryReader { geometry in
            let wide = wideLayout
            VStack(spacing: 0) {
                workAreaNavigation
                    .frame(maxWidth: AOMMainTab.snapping.archetype.maxWidth, alignment: .leading)
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.vertical, AOMSpace.x2)
                    .frame(maxWidth: .infinity)
                AOMRowDivider()
                ScrollView {
                    // Lazy stacks: only the sections on screen are built, so the
                    // page no longer creates every switch and pop-up (AppKit
                    // controls) of all eleven sections each time it opens.
                    LazyVStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                        header
                        if placement == .windows {
                            AOMLiveDesk(height: Self.deskHeight(for: geometry.size.height), zones: appState.effectiveSnapZones,
                                        say: { toast.show($0, tone: $1, action: $2) }, manageLayouts: { showingWindowLayouts = true })
                        } else if manualTiling {
                            if wide {
                                HStack(alignment: .top, spacing: AOMSpace.sectionGap) {
                                    gallerySection(compact: false)
                                        .frame(maxWidth: .infinity)
                                    WindowPinningCard()
                                        .frame(width: AOMSize.inspectorIdeal)
                                }
                            } else {
                                gallerySection(compact: geometry.size.width < 530)
                                WindowPinningCard()
                            }
                        } else if placement == .zones {
                            displayWorkbench(size: geometry.size)
                        } else {
                            // Make these a directly named work area, not a disclosure below
                            // an unrelated map. The original setting controls are unchanged.
                            LazyVStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                                titleBarSection
                                gesturesSection
                                SwishModifierRolesSection(snapOn: trackpadSnapOn)
                                gridSection
                                keyboardSection
                                dockSection
                                advancedSection
                                readinessSection
                            }
                        }
                    }
                    .padding(.horizontal, AOMSpace.pageMargin)
                    .padding(.top, AOMSpace.pageTop)
                    .padding(.bottom, AOMSpace.x8)
                    .frame(maxWidth: AOMMainTab.snapping.archetype.maxWidth + AOMSpace.pageMargin * 2, alignment: .topLeading)
                    .aomSteadyWidth(in: geometry.size.width)
                }
                .scrollIndicators(.automatic)
                .defaultScrollAnchor(PreviewScrollAnchor.current)
                .aomScrollEdge()
                .id(placement)
            }
            // D02: two columns from 900 pt, back to one below 900 only after
            // 20 pt of hysteresis, so a resize across it doesn't reorder the
            // sections on every point.
            .onAppear { updateWide(geometry.size.width) }
            .onChange(of: geometry.size.width) { _, width in updateWide(width) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aomPageGround()
        .aomToast(toast)
        .modifier(SnapUndoFollower(command: snapUndoCommand))
        .aomSheet(item: $zoneEdit) { target in
            CustomSnapZonesEditor(preset: target.preset, profile: target.profile)
                .environmentObject(appState)
        }
        .aomSheet(isPresented: $showingProfiles) { SnapProfilesEditor().environmentObject(appState) }
        .aomSheet(isPresented: $showingWindowLayouts) { WindowLayoutsEditor() }
        .aomSheet(isPresented: $showingScenes) { ScenesSheet() }
        // 7.3: `--aom-preview-scenes` opens the Scenes sheet in a UI preview.
        .onAppear { if PresetManager.isUIPreview, CommandLine.arguments.contains("--aom-preview-scenes") { showingScenes = true } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        // 9.4: `--aom-preview-zones` opens the zone editor on three columns.
        .onAppear {
            guard PresetManager.isUIPreview, CommandLine.arguments.contains("--aom-preview-zones") else { return }
            var preset = appState.currentPreset
            preset.customSnapZones = [CGRect(x: 0, y: 0, width: 0.25, height: 1), CGRect(x: 0.25, y: 0, width: 0.5, height: 1),
                                      CGRect(x: 0.75, y: 0, width: 0.25, height: 1)].map { CustomSnapZone.made($0) }
            zoneEdit = ZoneEdit(id: 0, preset: preset, profile: nil)
        }
#endif
        // Returning to AOM refreshes it too (below), so a quick return to
        // this page keeps the readiness read a few seconds ago.
        .aomPageLifecycle(minimumInterval: 5, onActivate: refreshReadiness)
        .onChange(of: trackpadSnapOn) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapHaptic) { _, _ in refreshReadiness() }
        .onChange(of: topBarSpaceSwipe) { _, _ in gestureSettingChanged() }
        .onChange(of: dockPinchQuit) { _, _ in gestureSettingChanged() }
        .onChange(of: dockGestures) { _, _ in gestureSettingChanged() }
        .onChange(of: menuBarGestures) { _, _ in gestureSettingChanged() }
        .onChange(of: holdCancelSeconds) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapHold) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapSensitivity) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapModifiers) { _, _ in refreshReadiness() }
        // The hotkeys and the mouse handlers start or stop with these.
        .onChange(of: trackpadSnapHotkeys) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapDragUnsnap) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapResizeAdjacent) { _, _ in gestureSettingChanged() }
        .onChange(of: trackpadSnapResnap) { _, _ in gestureSettingChanged() }
        // The recognizer reads the multi-motion pause when settings change;
        // the timeout goes with the re-snap switch.
        .onChange(of: motionPause) { _, _ in gestureSettingChanged() }
        .onChange(of: resnapDelay) { _, _ in gestureSettingChanged() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if pageActivity.isActive { refreshReadiness() }
        }
    }

    private func updateWide(_ width: CGFloat) {
        let next = AOMWorkbenchPolicy.sideBySide(available: width, minimum: Self.wideMinimum - AOMWorkbenchPolicy.hysteresis,
                                                 current: wideLayout)
        if next != wideLayout { wideLayout = next }
    }

    /// Two columns at and above this width (as before 7.17).
    private static let wideMinimum: CGFloat = 900

    // MARK: - Header

    /// Pure: the map's height, over half of what the window leaves below the
    /// header, never under 240 pt.
    static func mapHeight(for windowHeight: CGFloat) -> CGFloat {
        max(240, (windowHeight - 180) * 0.55)
    }

    /// The desk has the first screen, with the window's places and a line of
    /// kept layouts under it.
    static func deskHeight(for windowHeight: CGFloat) -> CGFloat { max(260, windowHeight - 330) }

    /// The same map and controls at every width. AnyLayout preserves the
    /// monitor selection and the starter offer as the window is resized.
    private func displayWorkbench(size: CGSize) -> some View {
        let width = min(size.width, AOMMainTab.snapping.archetype.maxWidth) - 2 * AOMSpace.pageMargin
        let inspector = WindowTilingOverview.inspectorWidth(contentWidth: width, displayCount: appState.displayIDs.count)
        let arrangement = inspector == nil
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x4))
            : AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
        let controls = inspector == nil && width >= 560
            ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.sectionGap))
        let target = zoneTarget
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            arrangement {
                AOMMonitorCanvas(zones: appState.effectiveSnapZones, selectedID: $selectedDisplayID,
                                 onEditZones: { editZones(for: $0) },
                                 height: Self.mapHeight(for: size.height),
                                 starters: target.isStarter ? SnapZoneStarters.sets : [],
                                 onStarter: { applyZones(.init($0, target: target), replacing: false) })
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                controls {
                    profileSection
                    snapControls
                }
                .frame(width: inspector, alignment: .topLeading)
                #if DEBUG || AOM_INTERNAL_PREVIEWS
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measured in
                    guard WindowTilingPreview.enabled, measured > 0 else { return }
                    AOMPreviewLayoutReport.note("Window Tiling", ["sideBySide": inspector != nil,
                                                                 "inspectorWidth": Double(measured)])
                }
                #endif
            }
            if !target.isStarter { zoneSetStrip(target) }
        }
    }

    /// A name always refers to the complete connected display set, never
    /// just the display selected for zone editing in the map.
    private var profileSection: some View {
        let automatic = appState.currentPreset.automaticSnapProfiles
        let profile = WindowTilingOverview.Profile(automatic: automatic, profiles: appState.currentPreset.snapProfiles,
                                                   displayIDs: appState.displayIDs)
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            AOMSectionTitle("Display Profile", help: "A profile applies to the complete set of connected displays.") {
                if profile.matched { AOMStatusPill("Active", tone: .success) }
            }
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack(spacing: AOMSpace.x2) {
                    AOMTitleMark(appState.displayIDs.count > 1 ? "display.2" : "display", font: AOMFont.section)
                    Text(profile.name)
                        .font(AOMFont.section)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text(profile.detail)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Switch automatically",
                       isOn: Binding(get: { appState.currentPreset.automaticSnapProfiles },
                                     set: { appState.setAutomaticSnapProfiles($0) }))
                    .toggleStyle(.switch)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(profile.hasSavedProfile ? "Manage Profiles…" : "Save Profile…") { showingProfiles = true }
                    .help("Save or manage layouts for these displays")
                    .accessibilityLabel("Save or manage display profiles")
                    .aomCoachAnchor("tiling.profiles")
            }
            .padding(AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .aomCardBackground()
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if WindowTilingPreview.enabled { AOMPreviewLayoutReport.note("Window Tiling", ["profileMatched": profile.matched]) }
        }
        #endif
    }

    /// The zone sets as a strip under the map; the current one is marked.
    private func zoneSetStrip(_ target: SnapZoneStarters.Target) -> some View {
        let selected = currentCollection
        return ScrollView(.horizontal) {
            HStack(spacing: AOMSpace.x2) {
                ForEach(CustomSnapZone.Collection.allCases) { collection in
                    let current = selected == collection
                    Button {
                        guard !current else { return }
                        let review = SnapZoneStarters.Review(collection, target: target)
                        if review.removed == 0 && review.reenabled == 0 && review.fits {
                            applyZones(review, replacing: false)
                        } else {
                            zoneReview = review
                        }
                    } label: {
                        // 7.36 (frontend-design: no middle-dot meta strings):
                        // the set's name, its zone count quieter beside it.
                        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                            AOMLayoutDiagram(layout: collection.previewLayout, highlighted: current)
                                .frame(width: 34, height: 22)
                                .accessibilityHidden(true)
                            if current {
                                Image(systemName: "checkmark")
                                    .accessibilityHidden(true)
                            }
                            Text(collection.rawValue)
                            Text("\(collection.layouts.count)")
                                .foregroundStyle(AOMColor.textGuide)
                                .monospacedDigit()
                        }
                        .font(AOMFont.callout)
                        .padding(.horizontal, AOMSpace.x3)
                        .frame(height: AOMButtonMetrics.height(.large))
                        .background(current ? AOMColor.chromeSelection : AOMColor.surface, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(AOMPressStyle())
                    .accessibilityLabel("\(collection.rawValue), \(collection.layouts.count) zones")
                    .accessibilityAddTraits(.aomSelected(current, base: .isButton))
                    .disabled(target.selectedID == nil)
                    // The one in use keeps its full colour; there is nothing to press.
                    .allowsHitTesting(!current)
                    .help(current ? "Current zone set" : "Add missing zones or review a replacement")
                }
            }
            .padding(.vertical, AOMSpace.x0_5)
        }
        .confirmationDialog("Use “\(zoneReview?.set.rawValue ?? "")” zones?", isPresented: Binding(
            get: { zoneReview != nil }, set: { if !$0 { zoneReview = nil } }
        ), titleVisibility: .visible, presenting: zoneReview) { review in
            if review.fits && !review.additions.isEmpty {
                Button("Add \(review.additions.count) and Keep Existing") { applyZones(review, replacing: false) }
            }
            Button("Replace Existing Zones", role: .destructive) { applyZones(review, replacing: true) }
            Button("Cancel", role: .cancel) { zoneReview = nil }
        } message: { review in Text(review.message) }
    }

    private var workAreaNavigation: some View {
        // Small window: the work areas wrap instead of disappearing under
        // an unlabeled Tools menu or squeezing the page description.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: AOMSpace.x2)], spacing: AOMSpace.x1) {
            ForEach(Placement.allCases, id: \.self) { area in
                let selected = placement == area
                Button { placement = area } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: area.symbol)
                            .foregroundStyle(selected ? AOMColor.accent : AOMColor.textGuide)
                            .accessibilityHidden(true)
                        Text(area.title).font(AOMFont.callout.weight(selected ? .semibold : .regular))
                            .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                    .padding(.horizontal, AOMSpace.x2)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
                    .background { if selected { AOMRowPlate(selected: true) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle())
                .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
                .accessibilityHint(area.detail)
                .help(area.detail)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Window tiling work areas")
        .onChange(of: placement) { _, _ in pointerLayout = nil; focusedLayout = nil }
    }

    private var header: some View {
        let drag = appState.currentPreset.snappingEnabled
        let status = WindowTilingOverview.status(global: appState.globalEnabled, drag: drag, swipe: trackpadSnapOn,
                                                  hasZones: appState.effectiveSnapZones.contains { $0.isEnabled && $0.isValid },
                                                  monitoring: appState.snapMonitoring)
        return VStack(alignment: .leading, spacing: AOMSpace.x3) {
            AOMPageHeader(placement.title, subtitle: placement.detail, status: placement == .zones ? status : nil) {
                SnapUndoButton(command: snapUndoCommand)
            }
            // These are destinations, not settings. They were formerly hidden
            // together in Tools and couldn't be found without opening a menu.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x2) { layoutDestinations }
                VStack(alignment: .leading, spacing: AOMSpace.x1) { layoutDestinations }
            }
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if WindowTilingPreview.enabled { AOMPreviewLayoutReport.note("Window Tiling", ["status": status.text]) }
        }
        #endif
    }

    @ViewBuilder private var layoutDestinations: some View {
        Button("Saved Windows…", systemImage: "rectangle.on.rectangle") { showingWindowLayouts = true }
            .help("Save, preview or restore window positions")
            .aomCoachAnchor("tiling.saved")
        Button("Scenes…", systemImage: "square.stack") { showingScenes = true }
            .help("Manage your work scenes")
        Button("Window Switcher", systemImage: "macwindow.badge.plus") { WindowSwitcherController.shared.show() }
            .help("Open the window switcher")
    }

    /// The captured ID, not a fresh lookup when an old menu item fires.
    /// The generic Saved Windows undo remains separate and may cover a batch.
    /// Asked for by the two views that follow the window manager (survey
    /// 12-5): the page itself redrew for every window snapped anywhere.
    private func snapUndoCommand(_ placements: WindowManager) -> AOMPageSnapUndo {
        guard let request = placements.snapUndo?.id, !placements.layoutBusy, appState.globalEnabled,
              zoneEdit == nil, !showingProfiles, !showingWindowLayouts, !showingScenes else {
            return AOMPageSnapUndo(run: nil)
        }
        return AOMPageSnapUndo(run: {
            guard pageActivity.isActive, let window = NSApp.keyWindow,
                  window.sheetParent == nil, window.attachedSheet == nil else { return }
            placements.undoLastSnap(request) { restored in
                if restored { showToast("Restored the window’s previous position") }
                else { toast.show("Couldn’t undo this snap. Check the window and its display.", tone: .warning) }
            }
        })
    }

    // MARK: - Title-bar snap

    private var swipeHelp: String {
        "Swipe two fingers on a title bar or toolbar: left or right for a half, up to maximize, down to \(trackpadSnapDownAction == SwishSnap.DownAction.center.rawValue ? "center" : "minimize"), diagonally for that quarter. A swipe up maximizes wherever the window is, except as the turn of an L in one touch: left then up takes the top-left quarter, right then up the top-right. Other swipes chain from where the window is: a half swiped down becomes its bottom quarter, a top quarter swiped down moves to the bottom, a diagonal swipe reaches any quarter from anywhere (a maximized window swiped ↙ goes to the bottom-left), and swiping sideways toward an edge grows the window along it; swipe down on a maximized or bottom-edge window to put it back. No swipe snaps to the top or bottom half. Lift to apply. To cancel, add a third finger or rest your fingers without moving (2 s by default)."
    }

    private var titleBarSection: some View {
        AOMModuleSection("Title-bar Snap", help: swipeHelp,
                   footer: trackpadSnapOn ? nil : "Turn on Swipe on title bars in Snap Controls.") {
            Group {
                AOMToggleRow("Haptic feedback", symbol: "hand.tap", indent: true, isOn: $trackpadSnapHaptic)
                // The Settings Hub slider writes any value in 0.5…2; one
                // between the presets still shows here.
                AOMChoiceRow("Swipe sensitivity", symbol: "slider.horizontal.3", indent: true, help: Self.sensitivityHelp,
                             selection: sensitivitySelection,
                             Self.choices(Self.sensitivityPresets, with: trackpadSnapSensitivity, custom: "%.2f×"))
                .help(Self.sensitivityHelp)
                AOMChoiceRow("Multi-motion pause", symbol: "timer", indent: true, selection: motionPauseSelection,
                             Self.choices(Self.motionPausePresets, with: motionPause, custom: "%.2f s"))
                .help(Self.motionPauseHelp)
                AOMChoiceRow("Swipe down on a free window", symbol: "arrow.down.to.line", indent: true, help: "A swipe down on a window that is not snapped, at any length. A snapped window keeps moving between cells, and a maximized or bottom-edge one goes back to its size from before the snap.",
                             selection: $trackpadSnapDownAction,
                             [(SwishSnap.DownAction.minimize.rawValue, "Minimize (Swish)"), (SwishSnap.DownAction.center.rawValue, "Center")])
                .help("Choose what a swipe down does to a window that isn't snapped")
            }
            .dependentSetting(on: trackpadSnapOn)
            // Swish's cancel: rest the fingers without moving. Shared by the
            // title-bar snap, the top-bar Space swipe and every menu-bar and
            // Dock gesture, so it is not indented under Swipe on title bars and
            // stays available while that is off.
            AOMChoiceRow("Hold still to cancel", symbol: "xmark.circle", help: Self.holdCancelHelp, selection: holdCancelSelection,
                         Self.choices(Self.holdCancelPresets, with: holdCancelSeconds, custom: "%.1f s"))
            .help(Self.holdCancelHelp)
        }
    }

    // MARK: - Gestures

    private var gesturesHelp: String {
        "Pinch in to close the window, twice to quit the app; pinch out for full screen. Double tap to unsnap or center. Rest your fingers, then swipe: up for full screen, down to minimize, sideways to the next Space. ⌥ Option: swipe sideways for a Space, down to close; ⌥ or ⇧ Shift double tap hides the app or the other apps. ⌘ Command: swipe to move the window to the display that way."
    }

    private var gesturesSection: some View {
        // Every row needs Swipe on title bars; Title-bar snap's footer says so.
        AOMModuleSection("Gestures", help: gesturesHelp) {
            Group {
                AOMChoiceRow("Double tap", symbol: "hand.tap", help: "Double tap two fingers on a title bar: put a window AOM snapped back where it was, or center it. With ⌥ Option it hides the app, with ⇧ Shift every other app.",
                             selection: $trackpadSnapDoubleTap,
                             [(SwishSnap.DoubleTap.restoreOrCenter.rawValue, "Unsnap or Center"), (SwishSnap.DoubleTap.center.rawValue, "Center"),
                              (SwishSnap.DoubleTap.off.rawValue, "Off")])
                .help("Choose what a two-finger double tap on a title bar does")
                AOMToggleRow("Pinch gestures", symbol: "arrow.down.right.and.arrow.up.left", help: "Pinch in on a title bar to close the window, twice to quit the app (it may ask to save). Pinch out to enter or leave full screen; with two displays, pinch out twice or hold ⌘ for full screen on the other display.", isOn: $trackpadSnapPinch)
                .help("Choose what pinching on a title bar does")
                AOMToggleRow("Tap and hold gestures", symbol: "hand.point.up.left", help: "Rest two fingers on a title bar for half a second, then swipe: up for full screen, down to minimize (also in full screen), left or right to move the window to the next Space.", isOn: $trackpadSnapHold)
                .help("Rest two fingers on a title bar, then swipe")
                AOMToggleRow("Tab gestures", symbol: "rectangle.on.rectangle", isOn: $trackpadSnapTabs)
                    .help(Self.tabsHelp)
                AOMToggleRow("Modifier gestures", symbol: "option", help: "⌥ Option: swipe sideways to move the window a Space, down to close it (rest first, or swipe down twice, to quit the app). ⌥ or ⇧ Shift double tap hides the app or the other apps. ⌘ Command: swipe to move the window to the display in that direction.", isOn: $trackpadSnapModifiers)
                .help("What ⌥ Option and ⌘ Command change in title-bar gestures")
            }
            .dependentSetting(on: trackpadSnapOn)
        }
    }

    // MARK: - Grid & layout

    private var gridHelp: String {
        "Grid 3 × 2 adds thirds and their upper and lower halves, 3 × 3 ninths (swipe toward an edge to grow a cell). Drag a snapped window by its title bar to get its old size back; resize one of two snapped windows and the other follows; snapped windows re-snap after a display change."
    }

    /// Where swipes and hotkeys put windows (3.3.2: Swish's grid, almost
    /// maximize, margin and Stage Manager offset).
    private var gridSection: some View {
        // Only the rows dim while Swipe on title bars is off; the section title
        // stays readable and Title-bar snap's footer says why.
        AOMModuleSection("Grid & Layout", help: gridHelp) {
            Group {
                AOMChoiceRow("Grid", symbol: "squareshape.split.3x3", help: "2 × 2: halves and quarters only, never a third. 3 × 2: a longer swipe or a swipe toward an edge reaches thirds and two thirds, and a third swiped down takes its lower half. 3 × 3: a third swiped down becomes its bottom ninth; swipe a ninth toward an edge it touches to grow it to two-ninths, then toward its other edge to four-ninths. A swipe up maximizes; left or right then up in one touch takes that top quarter.",
                             selection: trackpadSnapGrid,
                             [(SwishSnap.Grid.twoByTwo.rawValue, "2 × 2 · halves, quarters, no thirds"),
                              (SwishSnap.Grid.threeByTwo.rawValue, "3 × 2 · thirds, sixths"), (SwishSnap.Grid.threeByThree.rawValue, "3 × 3 · ninths")])
                .help("Choose the grid a swipe snaps windows to")
                AOMToggleRow("Almost maximize", symbol: "arrow.up.left.and.arrow.down.right", isOn: $trackpadSnapAlmost)
                .help("Swipe up to fill the screen with a small gap; again to maximize")
            }
            .dependentSetting(on: trackpadSnapOn)
            // 9.4.1: shortcuts and commands keep it too, so it can be set without the swipes.
            AOMSettingRow("Margin", symbol: "square.dashed") {
                pointSlider(value: $trackpadSnapMargin, range: TitleBarWindowSnap.marginRange, step: 1, label: "Margin")
            }
            .help("The gap kept around every window that a swipe, a shortcut or a command tiles, in points. A zone you drew stays as you drew it.")
            Group {
                AOMSettingRow("Stage Manager offset", symbol: "squares.leading.rectangle") {
                    pointSlider(value: $stageManagerOffset, range: TitleBarWindowSnap.stageManagerOffsetRange, step: 10,
                                label: "Stage Manager offset")
                }
                .help("Room left for Stage Manager's strip of recent apps")
                nativeTilingRows
            }
            .dependentSetting(on: trackpadSnapOn)
        }
    }

    // MARK: Native tiling (3.3.3, F06)

    private static var nativeTilingAvailable: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    /// Swish's "Native Window Tiling", with macOS's own options beside it,
    /// read-only (AOM never writes com.apple.WindowManager).
    @ViewBuilder private var nativeTilingRows: some View {
        // The detail is kept only to say why the switch is disabled.
        AOMToggleRow("Native window tiling",
                     detail: Self.nativeTilingAvailable ? nil : "Needs macOS 15 or later", symbol: "macwindow.on.rectangle",
                     isOn: $nativeTiling)
            .help(Self.nativeTilingHelp)
            .disabled(!Self.nativeTilingAvailable)
        if Self.nativeTilingAvailable, let options = systemTiling {
            AOMSettingRow("macOS tiling", detail: "Set in System Settings › Desktop & Dock › Windows", symbol: "gearshape", indent: true) {
                VStack(alignment: .trailing, spacing: AOMSpace.x0_5) {
                    Text("Drag to edges: \(NativeTiling.dragToEdgeLabel(options))")
                    Text("Margins: \(NativeTiling.marginsLabel(options))")
                }
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .accessibilityElement(children: .combine)
            }
            .help(Self.systemTilingHelp)
            .dependentSetting(on: nativeTiling, within: trackpadSnapOn)
        }
    }

    // MARK: - Keyboard

    private var keyboardSection: some View {
        let hotkeysOn = trackpadSnapHotkeys != SwishSnap.HotkeyScheme.off.rawValue
        // Title-bar snap's footer covers Swipe on title bars being off.
        let footer = trackpadSnapOn && !hotkeysOn ? "Choose a key set to use the center key." : nil
        return AOMModuleSection("Keyboard", help: Self.hotkeysHelp, footer: footer) {
            AOMChoiceRow("Keyboard shortcuts", symbol: "keyboard", selection: $trackpadSnapHotkeys,
                         [(SwishSnap.HotkeyScheme.off.rawValue, "Off"), (SwishSnap.HotkeyScheme.arrows.rawValue, "⌃⌥ Arrows"),
                          (SwishSnap.HotkeyScheme.wasd.rawValue, "⌃⌥ WASD"), (SwishSnap.HotkeyScheme.ijkl.rawValue, "⌃⌥ IJKL"),
                          (SwishSnap.HotkeyScheme.hjkl.rawValue, "⌃⌥ HJKL"), (SwishSnap.HotkeyScheme.dvorak.rawValue, "⌃⌥ ,AOE")])
            .help("⌃⌥ and a key swipes the front window that way")
            .dependentSetting(on: trackpadSnapOn)
            AOMChoiceRow("Center key", symbol: "dot.square", indent: true, selection: $hotkeyCenter,
                         [(SwishSnap.HotkeyCenterKey.escape.rawValue, "⌃⌥ Esc"), (SwishSnap.HotkeyCenterKey.backspace.rawValue, "⌃⌥ ⌫ Delete"),
                          (SwishSnap.HotkeyCenterKey.return.rawValue, "⌃⌥ ↩ Return"), (SwishSnap.HotkeyCenterKey.off.rawValue, "Off")])
            .help(Self.centerKeyHelp)
            // Both parents off dims it once.
            .dependentSetting(on: trackpadSnapOn && hotkeysOn)
        }
    }

    // MARK: - Dock & menu bar

    /// Why the 3.3.3 Dock and menu-bar options (`SwishDockMenuBarExtraRows`)
    /// are dimmed, if they are.
    private var dockFooter: String? {
        switch (dockGestures, menuBarGestures) {
        case (true, true): return nil
        case (false, true): return "Turn on Dock gestures to use the Dock options."
        case (true, false): return "Turn on Menu-bar gestures to use the menu-bar options."
        case (false, false): return "Turn on Dock gestures and Menu-bar gestures to use their options."
        }
    }

    private var dockSection: some View {
        // Dock gestures and Menu-bar gestures keep their own ⓘ: each stands
        // for several gestures their names can't list.
        AOMModuleSection("Dock & Menu Bar", footer: dockFooter) {
            AOMToggleRow("Top-bar Space swipe", symbol: "arrow.left.and.right", isOn: $topBarSpaceSwipe)
            .help("Two fingers on the menu bar switch Spaces")
            AOMToggleRow("Dock pinch to quit", symbol: "dock.arrow.down.rectangle", isOn: $dockPinchQuit)
            .help("Pinch in on a Dock icon to quit that app")
            AOMToggleRow("Dock gestures", symbol: "dock.rectangle",
                          help: "Two fingers on a Dock icon: tap and hold to activate the app, swipe sideways through its windows, down to minimize, up to unminimize (⇧ all), double tap to hide (⇧ the others), pinch out for ⌘N. With Tap to click on, a two-finger tap is also a right-click, so the Dock menu may open.", isOn: $dockGestures)
            .help("Control windows with two fingers on a Dock icon")
            // Dock pinch twice and the app's menu, under their switch.
            SwishDockMenuBarExtraRows.DockRows()
            AOMToggleRow("Menu-bar gestures", symbol: "menubar.rectangle",
                          help: "Two fingers on the menu bar: tap and hold, then swipe for the previous or next app, or lift for the window switcher; double tap to unsnap (⇧ every display); swipe down to minimize all, up to bring them back (twice or ⇧ every display); ⌘ swipe moves snapped windows to the next display.", isOn: $menuBarGestures)
            .help("Switch and arrange apps with two fingers on the menu bar")
            // Scroll to top and the tap-hold-scroll switcher under
            // their switch, then Mission Control gestures.
            SwishDockMenuBarExtraRows()
        }
    }

    // MARK: - Advanced

    /// What happens around a snap (3.3.2: the preview animation, drag to
    /// unsnap, resizing neighbours and re-snapping). Every row needs Swipe to
    /// snap; Title-bar snap's footer says so.
    private var advancedSection: some View {
        AOMSection {
            AOMDisclosureRows("Advanced", detail: "Preview, focus, unsnap and re-snap", isExpanded: $showsAdvanced) {
                Group {
                    AOMSettingRow("Show preview") {
                        Toggle("Show the snap preview while swiping", isOn: $trackpadSnapPreview)
                    }
                    .help("Show the snap frame and action name while fingers are down")
                    AOMToggleRow("Gesture tooltip", indent: true, isOn: $trackpadSnapTooltip)
                        .help(Self.tooltipHelp)
                        .dependentSetting(on: trackpadSnapPreview, within: trackpadSnapOn)
                    AOMSettingRow("Preview animation") {
                        AOMPopUp("Preview animation", selection: $trackpadSnapAnimation) {
                            Text("Fast").tag(SwishSnap.AnimationSpeed.fast.rawValue)
                            Text("Normal").tag(SwishSnap.AnimationSpeed.normal.rawValue)
                            Text("Off").tag(SwishSnap.AnimationSpeed.off.rawValue)
                        }
                    }
                    .help("How fast the preview moves; Off shows it at once")
                    AOMSettingRow("Bring window forward") {
                        Toggle("Bring window forward after snapping", isOn: $trackpadSnapActivate)
                    }
                    AOMSettingRow("Keep pointer on title bar") {
                        Toggle("Keep pointer on the title bar after snapping", isOn: $trackpadSnapKeepPointer)
                    }
                    AOMSettingRow("Drag to unsnap") {
                        Toggle("Drag to unsnap", isOn: $trackpadSnapDragUnsnap)
                    }
                    .help("Restore a snapped window's size when you drag it away")
                    AOMSettingRow("Resize neighbours together") {
                        Toggle("Resize neighbours together", isOn: $trackpadSnapResizeAdjacent)
                    }
                    .help("Move the neighbouring snapped window along a shared edge")
                    AOMSettingRow("Re-snap after display changes", detail: "After the external display timeout", help: "When a display is connected, disconnected or rearranged, windows still where AOM snapped them take their place again on the display they end up on. AOM first waits the external display timeout (1.5 s by default) for the displays to settle.") {
                        HStack(spacing: AOMSpace.x2) {
                            AOMPopUp("External display timeout", selection: resnapDelaySelection) {
                                ForEach(Self.resnapDelayPresets, id: \.value) { preset in
                                    Text(preset.title).tag(preset.value)
                                }
                                // 0 (re-snapping off, Swish's way) or a value from a backup.
                                if Self.preset(resnapDelay, in: Self.resnapDelayPresets) == nil {
                                    Text(resnapDelay > 0 ? "Custom (\(String(format: "%.1f", resnapDelay)) s)" : "Off (0 s)")
                                        .tag(resnapDelay)
                                }
                            }
                            .disabled(!trackpadSnapResnap)
                            .help("Wait for displays to settle before re-snapping windows")
                            Toggle("Re-snap after display changes", isOn: $trackpadSnapResnap)
                        }
                    }
                    .help("Re-snap windows after displays change")
                }
                .dependentSetting(on: trackpadSnapOn)
            }
        }
    }

    // MARK: - Readiness

    /// Status shown passively next to each prerequisite, with a shape as well
    /// as a colour, and a direct route to the setting that fixes it.
    private var readinessSection: some View {
        AOMSection("Readiness", detail: readiness.allSatisfy(\.ready) ? "Ready" : nil) {
            ForEach(readiness) { item in
                HStack(alignment: .center, spacing: AOMSpace.x2) {
                    Image(systemName: item.ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(item.ready ? AOMColor.success : AOMColor.warning)
                        .frame(width: AOMIcon.row)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(AOMFont.body).foregroundStyle(AOMColor.text).lineLimit(1)
                        Text(item.detail)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .help(item.detail)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title), \(item.ready ? "ready" : "needs attention"). \(item.detail)")
                    Spacer(minLength: AOMSpace.x2)
                    if let fix = item.fix {
                        Button("Open System Settings") { TrackpadReadiness.open(fix) }
                            .buttonStyle(AOMSoftButtonStyle())
                            .help("Open the System Settings pane that fixes this")
                            .accessibilityLabel("Open settings for \(item.title)")
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
                .frame(minHeight: AOMSize.rowDetail)
                .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
            }
        }
    }

    // MARK: - Snap controls

    /// Both master switches live beside the map. Only the two drag options
    /// depend on Drag to Snap; title-bar gestures can be used independently.
    private var snapControls: some View {
        let on = appState.currentPreset.snappingEnabled
        return AOMModuleSection("Snap Controls",
                          help: "Drag a window to an edge, corner or zone. Hold Option if required. To snap using a trackpad instead, swipe two fingers on a title bar.") {
            AOMToggleRow("Drag to Snap", symbol: "rectangle.lefthalf.filled",
                         isOn: Binding(get: { appState.currentPreset.snappingEnabled },
                                       set: { appState.setSnappingEnabled($0) }))
            // 7.68 (redesign P2): the drag options only while Drag to Snap is
            // on — the column holds what can be changed, not a disabled list.
            if on {
                AOMToggleRow("Require ⌥ Option", symbol: "option", indent: true, isOn: Binding(
                    get: { requiresOption },
                    set: { updateBehavior(requiresOption: $0, showsPreview: showsPreview) }
                ))
                .help("Hold ⌥ Option while dragging")
                AOMToggleRow("Show snap preview", symbol: "rectangle.dashed", indent: true, isOn: Binding(
                    get: { showsPreview },
                    set: { updateBehavior(requiresOption: requiresOption, showsPreview: $0) }
                ))
            }
            AOMToggleRow("Swipe on title bars", symbol: "hand.draw", help: swipeHelp,
                         isOn: Binding(get: { trackpadSnapOn },
                                       set: { trackpadSnapOn = $0; TitleBarWindowSnap.shared.refreshEnabled() }))
                .help("Swipe two fingers on a title bar or toolbar to snap the window")
        }
    }

    // MARK: - Tile the front window

    /// A miniature of the screen above the layout gallery: the layout under
    /// the pointer fills its region, so a layout is seen before it is used
    /// (Loop, Moom, Swish). Clicking a layout moves the front window.
    private func gallerySection(compact: Bool) -> some View {
        AOMSection("Tile the Front Window",
                   help: "Point at a layout (or move the keyboard focus to it) to preview it; click to move the frontmost window there right away.",
                   padding: AOMSpace.cardPadding) {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                layoutPreview
                    .frame(maxWidth: 420)
                    .frame(height: compact ? TilingGalleryMetrics.previewHeightCompact : TilingGalleryMetrics.previewHeight)
                    .frame(maxWidth: .infinity)
                Grid(alignment: .leading, horizontalSpacing: AOMSpace.x2, verticalSpacing: AOMSpace.x2) {
                    ForEach(layoutGroups) { group in
                        GridRow {
                            Text(group.title)
                                .aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                                .lineLimit(1)
                                .frame(width: compact ? TilingGalleryMetrics.groupLabelCompact : TilingGalleryMetrics.groupLabel,
                                       alignment: .leading)
                            ForEach(0..<4, id: \.self) { index in
                                if index < group.layouts.count,
                                   Self.canTile(group.layouts[index].layout, displayCount: manualDisplayCount) {
                                    let entry = group.layouts[index]
                                    SnapLayoutChip(
                                        layout: entry.layout,
                                        title: entry.label,
                                        compact: compact,
                                        isHovered: previewLayout == entry.layout,
                                        onHover: { hovering in
                                            if hovering { pointerLayout = entry.layout }
                                            else if pointerLayout == entry.layout { pointerLayout = nil }
                                        },
                                        onFocus: { focused in
                                            if focused { focusedLayout = entry.layout; pointerLayout = nil }
                                            else if focusedLayout == entry.layout { focusedLayout = nil }
                                        },
                                        onExecute: { executeSnap(entry.layout) }
                                    )
                                } else {
                                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { refreshManualDisplays() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            refreshManualDisplays()
        }
    }

    private func refreshManualDisplays() {
        manualDisplayCount = NSScreen.screens.count
        if manualDisplayCount < 2 {
            if pointerLayout == .nextDisplay { pointerLayout = nil }
            if focusedLayout == .nextDisplay { focusedLayout = nil }
        }
    }

    static func canTile(_ layout: CustomSnapZone.Layout, displayCount: Int) -> Bool {
        layout != .nextDisplay || displayCount > 1
    }

    private var layoutPreview: some View {
        let layout = previewLayout ?? .leftHalf
        return GeometryReader { geometry in
            let size = geometry.size
            let screen = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
            let inset: CGFloat = AOMSpace.x2
            let bar: CGFloat = AOMSpace.x2
            let inner = CGSize(width: size.width - inset * 2, height: size.height - inset * 2 - bar)
            let region = AOMTilingGeometry.rect(for: layout, in: inner).insetBy(dx: AOMSpace.x0_5, dy: AOMSpace.x0_5)
            ZStack(alignment: .topLeading) {
                screen.fill(AOMColor.sunken)
                // The menu bar strip, so the miniature reads as a screen.
                UnevenRoundedRectangle(topLeadingRadius: AOMRadius.well, topTrailingRadius: AOMRadius.well, style: .continuous)
                    .fill(AOMColor.track)
                    .frame(height: bar)
                // 7.46: the region is a window-sized object on the screen, lit
                // with a fill while a layout is pointed at, never outlined.
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .fill(previewLayout == nil ? AOMColor.raised : Color.accentColor.opacity(0.22))
                    .shadow(color: .black.opacity(previewLayout == nil ? 0.10 : 0.04), radius: 2, y: 1)
                    .overlay {
                        Image(systemName: layout == .nextDisplay ? "display.2" : "macwindow")
                            .aomText(AOMFont.title.weight(.regular), previewLayout == nil ? AOMColor.textSecondary : Color.accentColor)
                    }
                    .frame(width: max(0, region.width), height: max(0, region.height))
                    .offset(x: inset + region.minX, y: inset + bar + region.minY)
                    .aomAnimation(.standard, value: previewLayout)
                Text(previewLayout.map { $0 == .nextDisplay ? "Maximize on the next display" : $0.rawValue }
                     ?? "Hover or focus a layout to preview it")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .padding(.horizontal, AOMSpace.x2)
                    .padding(.vertical, AOMSpace.x0_5)
                    .background(AOMColor.overlaySurface.opacity(0.9), in: Capsule())
                    .padding(.trailing, AOMSpace.x2)
                    .padding(.bottom, AOMSpace.x2)
                    .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(previewLayout.map { "Preview: \($0.rawValue)" } ?? "Layout preview")
    }

    // MARK: - Presets

    /// The pickers' named values (3.3.2 review: the Settings Hub sliders
    /// write values these pickers did not offer, which left them blank).
    struct PickerPreset { let title: String; let value: Double }
    static let sensitivityPresets = [PickerPreset(title: "Relaxed", value: 0.8), PickerPreset(title: "Standard", value: 1.0),
                                     PickerPreset(title: "Quick", value: 1.25), PickerPreset(title: "Instant", value: 1.6)]
    static let holdCancelPresets = [PickerPreset(title: "Off", value: 0), PickerPreset(title: "0.5 s", value: 0.5),
                                    PickerPreset(title: "1 s", value: 1), PickerPreset(title: "1.5 s", value: 1.5),
                                    PickerPreset(title: "2 s", value: 2), PickerPreset(title: "2.5 s", value: 2.5),
                                    PickerPreset(title: "3 s", value: 3)]
    /// 0 is off; the snap clamps anything else to 0.15…1 s.
    static let motionPausePresets = [PickerPreset(title: "Off", value: 0), PickerPreset(title: "0.15 s", value: 0.15),
                                     PickerPreset(title: "0.25 s", value: 0.25), PickerPreset(title: "0.5 s", value: 0.5),
                                     PickerPreset(title: "0.75 s", value: 0.75), PickerPreset(title: "1 s", value: 1)]
    /// The external display timeout, 0.5…10 s (0, re-snapping off, is
    /// the switch beside it).
    static let resnapDelayPresets = [PickerPreset(title: "0.5 s", value: 0.5), PickerPreset(title: "1 s", value: 1),
                                     PickerPreset(title: "1.5 s", value: 1.5), PickerPreset(title: "2 s", value: 2),
                                     PickerPreset(title: "3 s", value: 3), PickerPreset(title: "5 s", value: 5),
                                     PickerPreset(title: "10 s", value: 10)]

    // MARK: - 3.3.3 help

    static let sensitivityHelp = "How little travel starts a swipe: Quick (default) engages after about 4 % of the trackpad, Instant after 3 %, Standard after 5 % as in 3.3.1. A quick two-finger tap never snaps at any setting; a quick flick that engaged always does."
    static let holdCancelHelp = "Rest two fingers without moving for this long to cancel a title-bar gesture (snap, display or Space move, pinch, tap and hold), a top-bar Space swipe, or a menu-bar or Dock gesture: the touch then does nothing until you lift. The snap preview fades just before it goes."
    static let motionPauseHelp = "Rest briefly on a swipe or pinch, then move again to start another gesture without lifting. Off keeps one gesture per touch, as in 3.3.2."
    static let tabsHelp = "Pinch in on a tab to close it; tap and hold a native or Safari tab, then lift, to move it to a new window. Closing follows Pinch gestures, moving follows Tap and hold gestures. Works in: \(SwishTabs.supportSummary)."
    static let tooltipHelp = "Name the destination by the pointer and on a separate preview frame. Turning off Show preview hides both labels."
    static let nativeTilingHelp = "Halves, quarters and Fill use macOS's own tiling where the app offers Window › Move & Resize (macOS 15 or later); other places use AOM's engine. Tiled windows then get macOS's margins instead of AOM's Margin and Stage Manager offset."
    static let systemTilingHelp = "Read-only: AOM shows these macOS settings and never changes them. Drag to edges is “Drag windows to screen edges to tile” and “Drag windows to menu bar to fill screen”; Margins is “Tiled windows have margins”."
    static let hotkeysHelp = "⌃⌥ and one of four keys acts like a swipe that way on the front window, chaining from where it is. Add the Screen modifier (⌘) to move it to the display that way, or the Secondary modifier (⇧) for the 3 × 2 grid. A shortcut you bound to the same keys wins; paused, or in a password field, the keys go to the app."
    static let centerKeyHelp = "With ⌃⌥, centers the front window or puts it back to its size from before the snap."

    /// The preset a stored value stands for (a slider's 1.2500000000000002
    /// is Quick), or nil for a value between them.
    static func preset(_ value: Double, in presets: [PickerPreset]) -> PickerPreset? {
        presets.first { abs($0.value - value) < 0.001 }
    }

    /// Pure: a setting's choices, with the value it has when that is none of
    /// them ("Custom (1.40×)"): a backup or Settings' slider writes any.
    static func choices(_ presets: [PickerPreset], with value: Double, custom format: String) -> [(Double, String)] {
        var choices: [(Double, String)] = presets.map { ($0.value, $0.title) }
        if preset(value, in: presets) == nil { choices.append((value, "Custom (\(String(format: format, value)))")) }
        return choices
    }

    private var sensitivitySelection: Binding<Double> {
        Binding(get: { Self.preset(trackpadSnapSensitivity, in: Self.sensitivityPresets)?.value ?? trackpadSnapSensitivity },
                set: { trackpadSnapSensitivity = $0 })
    }

    private var holdCancelSelection: Binding<Double> {
        Binding(get: { Self.preset(holdCancelSeconds, in: Self.holdCancelPresets)?.value ?? holdCancelSeconds },
                set: { holdCancelSeconds = $0 })
    }

    private var motionPauseSelection: Binding<Double> {
        Binding(get: { Self.preset(motionPause, in: Self.motionPausePresets)?.value ?? motionPause },
                set: { motionPause = $0 })
    }

    private var resnapDelaySelection: Binding<Double> {
        Binding(get: { Self.preset(resnapDelay, in: Self.resnapDelayPresets)?.value ?? resnapDelay },
                set: { resnapDelay = $0 })
    }

    /// The grid as chosen, or, never chosen, what the 3.3.2 Thirds switch
    /// meant (3 × 2 when it was on). Choosing keeps that switch in step.
    private var trackpadSnapGrid: Binding<String> {
        Binding(get: {
            SwishSnap.Grid(rawValue: trackpadSnapGridRaw)?.rawValue
                ?? (trackpadSnapThirds ? SwishSnap.Grid.threeByTwo : .twoByTwo).rawValue
        }, set: { value in
            trackpadSnapGridRaw = value
            trackpadSnapThirds = (SwishSnap.Grid(rawValue: value) ?? .twoByTwo).thirds
        })
    }

    private func pointSlider(value: Binding<Double>, range: ClosedRange<Double>, step: Double,
                             label: String) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Slider(value: value, in: range, step: step)
                .frame(width: AOMRowControlMetrics.sliderWidth)
                .accessibilityLabel(label)
                .accessibilityValue("\(Int(value.wrappedValue.rounded())) points")
            Text("\(Int(value.wrappedValue.rounded())) pt")
                .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
        }
    }

    // MARK: - Helpers

    private func refreshReadiness() {
        // Returning from System Settings may have granted Accessibility, or
        // changed macOS's tiling options (read-only here).
        TitleBarWindowSnap.shared.refreshEnabled()
        let tiling = NativeTiling.systemOptions()
        if tiling != systemTiling { systemTiling = tiling }
        // The title-bar Space moves (tap and hold or ⌥, then sideways) post
        // the same Mission Control shortcuts as the top-bar Space swipe.
        let titleBarSpaces = trackpadSnapOn && (trackpadSnapHold || trackpadSnapModifiers)
        let current = TrackpadReadiness.current(hapticsWanted: trackpadSnapOn && trackpadSnapHaptic,
                                                spaceSwipeOn: topBarSpaceSwipe || titleBarSpaces)
        if current != readiness { readiness = current }
    }

    /// The same notification Settings rows post: the trackpad stream starts or
    /// stops when these gestures are its only consumers (AppState), and the
    /// title-bar snap picks up its switch.
    /// A hidden page sees settings changed elsewhere (Settings posts its own
    /// notification) and refreshes when it is selected again.
    private func gestureSettingChanged() {
        guard pageActivity.isActive else { return }
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        refreshReadiness()
    }

    private func updateBehavior(requiresOption: Bool, showsPreview: Bool) {
        appState.updateSnapSettings(zones: appState.effectiveSnapZones,
                                    enabled: appState.currentPreset.snappingEnabled,
                                    requiresOption: requiresOption, showsPreview: showsPreview,
                                    profileID: appState.activeSnapProfile?.id)
    }

    private var zoneTarget: SnapZoneStarters.Target {
        .init(presetID: appState.currentPreset.id, profileID: appState.activeSnapProfile?.id,
              displayIDs: appState.displayIDs, selectedID: selectedDisplayID,
              zones: appState.effectiveSnapZones, drag: appState.currentPreset.snappingEnabled)
    }

    private func applyZones(_ review: SnapZoneStarters.Review, replacing: Bool) {
        let target = review.target
        guard let display = target.selectedID, AOMMonitorCanvas.isConnected(display),
              DisplayTopology.currentIDs == target.displayIDs,
              let zones = review.result(replacing: replacing, current: zoneTarget) else {
            toast.show("Displays or zones changed. Review the set again.", tone: .warning)
            return
        }
        let drag = target.isStarter || target.drag
        guard appState.updateSnapSettings(zones: zones, enabled: drag, requiresOption: requiresOption,
                                         showsPreview: showsPreview, profileID: target.profileID, presetID: target.presetID),
              appState.effectiveSnapZones == zones, appState.currentPreset.snappingEnabled == drag else {
            toast.show("Couldn’t update the zones. Check the current display profile.", tone: .warning)
            return
        }
        appState.flushPendingWrites()
        guard appState.lastPresetSaveError == nil else {
            toast.show("Zones changed in AOM but couldn’t be saved.", tone: .warning)
            return
        }
        let count = review.additions.count
        showToast(replacing ? "Selected “\(review.set.rawValue)” zones" :
                  "Added \(count) zone\(count == 1 ? "" : "s")" + (target.isStarter ? " and turned on Drag to Snap" : ""))
    }

    /// The action can fail or be cancelled after it has been queued. Show
    /// success only after the existing window action has actually succeeded.
    private func executeSnap(_ layout: CustomSnapZone.Layout) {
        // A context menu can outlive the display it was opened for.
        if layout == .nextDisplay {
            let count = NSScreen.screens.count
            guard Self.canTile(layout, displayCount: count) else {
                let result = Self.tileResult(layout, success: false, displayCount: count)
                toast.show(result.message, tone: result.tone)
                return
            }
        }
        AOMTilingGeometry.apply(layout) { success in
            let result = Self.tileResult(layout, success: success, displayCount: NSScreen.screens.count)
            toast.show(result.message, tone: result.tone)
        }
    }

    static func tileResult(_ layout: CustomSnapZone.Layout, success: Bool, displayCount: Int) -> (message: String, tone: AOMTone) {
        guard success else {
            if layout == .nextDisplay, displayCount < 2 {
                return ("Connect a second display to move the window there.", .warning)
            }
            return ("Couldn't move the front window. Check that a window is open and Accessibility is allowed.", .danger)
        }
        switch layout {
        case .center: return ("Centered the front window", .success)
        case .nextDisplay: return ("Maximized the front window on the next display", .success)
        default: return ("Tiled the front window: \(layout.rawValue)", .success)
        }
    }

    private func showToast(_ message: String) { toast.show(message) }
}

/// The Tile the front window gallery's fixed sizes (no shared token covers
/// them): the screen miniature, the group-name column and a layout's diagram,
/// in the side column (`compact`) and full width.
private enum TilingGalleryMetrics {
    // Back to a miniature and diagrams you can read beside 13 pt
    // labels (3.3.5 had 60 / 76, 60 / 72, 30 / 28).
    static let previewHeightCompact: CGFloat = 88
    static let previewHeight: CGFloat = 168
    static let groupLabelCompact: CGFloat = 76
    static let groupLabel: CGFloat = 88
    static let chipDiagramCompact: CGFloat = 40
    static let chipDiagram: CGFloat = 34
}

/// One layout in the gallery: its miniature and a short label (diagram only
/// in the narrow side column; the name stays in help and VoiceOver). Pointing
/// at it previews the layout, clicking applies it.
private struct SnapLayoutChip: View {
    let layout: CustomSnapZone.Layout
    let title: String
    var compact = false
    let isHovered: Bool
    let onHover: (Bool) -> Void
    let onFocus: (Bool) -> Void
    let onExecute: () -> Void
    /// Keyboard focus previews the layout too (b.4: nothing only on hover).
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: onExecute) {
            // 7.46: each layout is an object tile: its diagram on a card, the
            // name under it; the pointer and the keyboard preview it.
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                AOMLayoutDiagram(layout: layout, highlighted: isHovered)
                    .frame(maxWidth: .infinity)
                    .frame(height: compact ? TilingGalleryMetrics.chipDiagramCompact : TilingGalleryMetrics.chipDiagram + AOMSpace.x2)
                    .padding(AOMSpace.x1)
                    .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                            .strokeBorder(AOMColor.hairline, lineWidth: 0.5)
                    }
                if !compact {
                    Text(title)
                        .aomText(AOMFont.caption.weight(.medium), AOMColor.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(AOMSpace.x1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
        .focused($focused)
        .onHover { onHover($0) }
        .onChange(of: focused) { _, isFocused in onFocus(isFocused) }
        .contextMenu {
            Button(layout == .nextDisplay ? "Maximize on Next Display" : "Tile Front Window", action: onExecute)
        }
        .help("Move the front window: \(layout.rawValue)")
        .accessibilityLabel("Tile front window: \(layout.rawValue)")
    }
}

/// Undo Last Snap in the page's header, while there is a snap to undo.
private struct SnapUndoButton: View {
    let command: @MainActor (WindowManager) -> AOMPageSnapUndo
    @ObservedObject private var placements = WindowManager.shared

    init(command: @escaping @MainActor (WindowManager) -> AOMPageSnapUndo) { self.command = command }

    var body: some View {
        if let run = command(placements).run {
            Button("Undo Last Snap", action: run)
                .help("Return the last window AOM snapped to its previous position")
        }
    }
}

/// The same undo for the Edit menu.
private struct SnapUndoFollower: ViewModifier {
    let command: @MainActor (WindowManager) -> AOMPageSnapUndo
    @ObservedObject private var placements = WindowManager.shared

    init(command: @escaping @MainActor (WindowManager) -> AOMPageSnapUndo) { self.command = command }

    func body(content: Content) -> some View {
        content.aomPageFocusedSceneValue(\.pageSnapUndo, command(placements))
    }
}
