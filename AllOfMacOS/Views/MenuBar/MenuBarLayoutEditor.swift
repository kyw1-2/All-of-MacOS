import AOMCore
import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

// The map represents physical order. The three editable lanes show
// configuration, not a claim about the last reported screen coordinates.

/// What can be dropped on a strip: an icon's id, or the New Items pill.
private enum LayoutDrag {
    static let pill = "aom.pill.newItems"
}

extension AOMMenuShelfItem {
    /// System extras share one process, but each has its own function.
    /// Other apps can report long, constantly changing status text in AX.
    var layoutOwnerName: String { MenuBarSectionStore.systemOwners.contains(ownerBundleID) ? "macOS" : ownerName }
    @MainActor var layoutLaneName: String {
        MenuBarSectionStore.systemOwners.contains(ownerBundleID) ? displayName : ownerName
    }
}

/// The list and drag lanes are two views of the very same saved placement.
enum MenuBarPlacementPresentation: String, CaseIterable {
    case list, drag
    var title: String { self == .list ? "List" : "Drag Layout" }
}

struct MenuBarLayoutEditor: View {
    private static let wideBoardWidth: CGFloat = 820

    @ObservedObject private var model = MenuBarLayoutModel.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @State private var targeted: MenuBarSection?
    /// Not observed here: the plates behind the icons follow it.
    @State private var hover = MenuBarIconHover()
    @State private var renaming: String?
    @State private var newItems = MenuBarPrefs.newItemsSection
    /// Read on appear: these are made anew with every redraw of the page.
    @State private var presets: [MenuBarPresets.Preset] = []
    @State private var applied: String?
    @State private var naming = false
    /// 7.40.2: Delete Preset asks first, says what it did and can be undone.
    @State private var deleting: MenuBarPresets.Preset?
    /// 8.15 (E18): the automatic switching rules.
    @State private var showsScenes = false
    /// The page owns the overlay so it remains visible at any scroll position.
    let toast: AOMToastModel
    let trusted: Bool
    @State private var presetName = ""
    /// What a preset couldn't do, and how to ask for it again.
    @State private var failure: (words: AOMFailureNotice.Failure, again: () -> Void)?
    @State private var saveFailure: AOMFailureNotice.Failure?
    /// Selecting on the map brings its controls next to the map.
    @State private var selectedID: String?
    @State private var wideBoard = false
    /// 7.37 (D4): the map is the page's keyboard way in — the icon its
    /// arrow keys are on, and whether it has the keyboard.
    @State private var cursorID: String?
    @FocusState private var mapFocused: Bool
    /// 7.40.1: find an icon by its app or name instead of by its shape.
    @State private var findText = ""
    @State private var matchSection: MenuBarSection?
    @FocusState private var findFocused: Bool
    @AppStorage("AOMMenuBarShowNames") private var showNames = true
    @AppStorage("AOMMenuBarPlacementView") private var presentationRaw = MenuBarPlacementPresentation.drag.rawValue
    private var presentation: MenuBarPlacementPresentation { MenuBarPlacementPresentation(rawValue: presentationRaw) ?? .drag }

    init(toast: AOMToastModel, trusted: Bool) {
        self.toast = toast
        self.trusted = trusted
    }

    private var hiderOn: Bool { modules.isOn(.menuBarHider) || model.isSample }

    var body: some View {
        // The selected icon's row and the three lanes fit the smallest window
        // together; the map scrolls away above them.
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            if let applied { presetRow(applied).disabled(model.mirrorReadOnly) }
            if let failure { AOMFailureNotice(failure: failure.words, again: failure.again).disabled(model.mirrorReadOnly) }
            if !trusted && !model.isSample {
                permissionNotice
            } else {
                let lanes = model.lanes
                let artwork = model.artwork
                let labels = MenuBarMap.accessibilityIndex(lanes, review: model.positionReview)
                header(lanes, labels: labels)
                // A reported position isn't a saved preference. Show the
                // map together with scan evidence and temporary reveal.
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    MenuBarMap(lanes: lanes, selectedID: $selectedID, cursorID: $cursorID, focused: $mapFocused,
                               artwork: artwork, review: model.positionReview, move: keyboardMove,
                               declined: { toast.show($0, tone: .info) }, indexedLabels: labels)
                        .onKeyPress(keys: ["z"], action: undoMapMove)
                    if let review = model.positionReview {
                        MenuBarScanDetails(review: review, lanes: lanes, sample: model.isSample, select: jump)
                    }
                    mapActions
                }
                .padding(AOMSpace.x3)
                .aomCardBackground()
                // Don't make someone scroll past a page of unrelated
                // icons to move the one they found with Search.
                selectedItemPanel(lanes, artwork: artwork)
                    .id("menu.selected")
                VStack(alignment: .leading, spacing: 0) {
                    placementBar.padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x2)
                    AOMRowDivider()
                    if presentation == .list {
                        placementList(lanes, labels: labels)
                    } else {
                        ForEach(MenuBarSection.allCases) { section in
                            if section != .shown { AOMRowDivider() }
                            strip(section, items: lanes[section] ?? [], labels: labels, artwork: artwork)
                        }
                    }
                }
                .aomCardBackground()
                .background(GeometryReader { geometry in
                    Color.clear.onChange(of: geometry.size.width >= Self.wideBoardWidth, initial: true) { _, wide in
                        wideBoard = wide
                    }
                })
                .coordinateSpace(name: "ConfiguredIconLanes")
                #if DEBUG || AOM_INTERNAL_PREVIEWS
                .aomPreviewSection("menu.placementBoard", [
                    "groups": MenuBarSection.allCases.count, "selected": selectedID != nil
                ])
                .background {
                    if model.isSample {
                        GeometryReader { proxy in
                            Color.clear.onChange(of: proxy.size, initial: true) { _, size in
                                AOMPreviewLayoutReport.note("Menu Bar", [
                                    "laneSize": [Double(size.width), Double(size.height)], "names": showNames,
                                    "newIconsSection": newItems.rawValue,
                                    "placementLayout": size.width >= Self.wideBoardWidth ? "wide" : "compact"
                                ])
                            }
                        }
                    }
                }
                #endif
            }
        }
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { findFocused = true })
        .onAppear {
            reloadPresets()
            if model.lastRefresh == nil { model.refresh() }
        }
        // Row IDs include an ordinal. A rescan can reuse that row for a
        // different menu; require a new selection rather than retargeting it.
        .onChange(of: model.items, initial: true) { previous, current in
            if let selectedID, !MenuBarMapCursor.retained(selectedID, from: previous, to: current) {
                self.selectedID = nil
            }
            if let cursorID, !MenuBarMapCursor.retained(cursorID, from: previous, to: current) {
                self.cursorID = nil
                if mapFocused {
                    mapFocused = false
                    toast.show("Icons changed. Select the icon again.", tone: .info)
                }
            }
            #if DEBUG || AOM_INTERNAL_PREVIEWS
            // Seed the initial preview selection *after* retiring any stale
            // ordinal. isSample and the entries arrive in one render pass.
            if model.isSample, PresetManager.isUIPreview,
               ProcessInfo.processInfo.arguments.contains("--aom-preview-menu-selection"),
               let first = model.lanes[.shown]?.first {
                selectedID = first.id
                cursorID = first.id
            }
            #endif
        }
        .aomSheet(isPresented: $naming) { presetSheet }
        .aomSheet(isPresented: $showsScenes, onDismiss: reloadPresets) { MenuBarScenesSheet(presets: presets) }
        .confirmationDialog(deleting.map { "Delete the preset “\($0.name)”?" } ?? "",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { preset in
            Button("Delete Preset", role: .destructive) { deletePreset(preset) }
            Button("Cancel", role: .cancel) {}
        } message: { preset in
            Text(applied == preset.name
                 ? "It holds the places of \(preset.sections.count) icons and is applied now: the menu bar goes back to the layout you had before it."
                 : "It holds the places of \(preset.sections.count) icons. The current menu bar doesn't change.")
        }
        // 7.37 (D4): a rename started from the selected item ends back on the map.
        .onChange(of: renaming) { old, new in
            if let old, new == nil, old == selectedID { returnToMap(old) }
        }
    }

    /// One search field irrespective of the space available. Enter only
    /// selects from the visible scope; it never opens a menu or moves an icon.
    private func finder(first: MenuBarLayoutItem?) -> some View {
        TextField("Find by app, icon or display", text: $findText)
            .focused($findFocused)
            .onChange(of: findText) { _, text in
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { matchSection = nil }
            }
            .accessibilityLabel("Find a menu bar icon")
            .help("Search by app, icon, section, display, notch or off screen")
            .accessibilityHint("Search by app, icon, section, display, notch or off screen")
            .onExitCommand { findText = ""; findFocused = false }
            .onSubmit {
                guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
                if let first { jump(to: first) }
            }
            .aomSearchBox($findText)
    }

    @ViewBuilder private func searchMatches(_ results: MenuBarIconResults, labels: [String: String]) -> some View {
        if results.count == 0 {
            AOMInlineEmpty(symbol: "magnifyingglass", message: "No menu bar icon matches “\(findText)”.",
                           actionTitle: "Clear Search") { findText = "" }
        } else {
            AOMScopeBar(items: results.scopes, selection: $matchSection, accessibilityLabel: "Icon section",
                        wrapsLabels: true)
            if results.visible.isEmpty {
                AOMInlineEmpty(symbol: "magnifyingglass", message: "No matching icons in this section.",
                               actionTitle: "Search All Sections") { matchSection = nil }
            } else {
                // Keep all three scope counts and the map within reach.
                // Short results are ordinary rows, without a nested scroll.
                if results.visible.count > MenuBarMapCursor.findLimit {
                    ScrollView {
                        LazyVStack(spacing: 0) { matchRows(results.visible, labels: labels) }
                    }
                    .frame(height: AOMSize.rowDetail * CGFloat(MenuBarMapCursor.findLimit))
                    .scrollIndicators(.automatic)
                    .id(results.visible.first?.id)
                } else {
                    VStack(spacing: 0) { matchRows(results.visible, labels: labels) }
                }
            }
        }
    }

    @ViewBuilder private func matchRows(_ matches: [MenuBarLayoutItem], labels: [String: String]) -> some View {
        ForEach(matches) { entry in
            placementListRow(entry, label: labels[entry.id], fromSearch: true, firstMatch: entry.id == matches.first?.id)
        }
    }

    private func placementListRow(_ entry: MenuBarLayoutItem, label: String?, fromSearch: Bool = false, firstMatch: Bool = false) -> some View {
        let selected = selectedID == entry.id
        return Button {
            if fromSearch {
                jump(to: entry)
            } else {
                guard model.items.contains(entry) else { return }
                selectedID = entry.id
                cursorID = entry.id
                mapFocused = false
            }
        } label: {
            HStack(spacing: AOMSpace.x2) {
                MenuBarItemGlyph(item: entry.item, size: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(entry.item.displayName).font(AOMFont.body.weight(selected ? .semibold : .regular)).lineLimit(2)
                    if entry.item.displayName != entry.item.layoutOwnerName {
                        Text(entry.item.layoutOwnerName).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(2)
                    }
                    if let position = model.positionReview?.positions[entry.id] {
                        Text(position.label).aomText(AOMFont.caption, position.isObstructed ? AOMColor.warningText : AOMColor.textGuide)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if entry.lockedReason != nil { Image(systemName: "lock").accessibilityHidden(true) }
                Text(entry.section.title).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(AOMColor.accent).accessibilityHidden(true)
                } else if firstMatch {
                    Image(systemName: "return").foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1)
            .frame(minHeight: AOMSize.rowDetail)
            .background { if selected { AOMRowPlate(selected: true) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("Select to inspect or move this icon")
        .accessibilityLabel(label ?? entry.item.displayName)
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
        .accessibilityHint("Shows the icon’s configured placement and actions above the list")
    }

    private static let visiblePlacementRows = 6
    static func placementListScrolls(_ count: Int) -> Bool { count > visiblePlacementRows }

    private func placementList(_ lanes: [MenuBarSection: [MenuBarLayoutItem]], labels: [String: String]) -> some View {
        let count = lanes.values.reduce(0) { $0 + $1.count }
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if count == 0 {
                Text(model.busy ? "Reading icons…" : "No icons are available to list yet.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .padding(AOMSpace.x3)
            } else if Self.placementListScrolls(count) {
                ScrollViewReader { scroll in
                    ScrollView {
                        placementRows(lanes, labels: labels)
                    }
                    .frame(height: AOMSize.rowDetail * CGFloat(Self.visiblePlacementRows))
                    .scrollIndicators(.visible)
                    .onChange(of: selectedID) { _, id in if let id { scroll.scrollTo(id) } }
                }
                Text("Scroll to see all \(count) icons.")
                    .aomText(AOMFont.caption, AOMColor.textGuide).padding(.horizontal, AOMSpace.x3)
                    .padding(.bottom, AOMSpace.x2)
            } else {
                placementRows(lanes, labels: labels)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Configured icon placement list")
    }

    private func placementRows(_ lanes: [MenuBarSection: [MenuBarLayoutItem]], labels: [String: String]) -> some View {
        LazyVStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            ForEach(MenuBarSection.allCases) { section in
                let entries = lanes[section] ?? []
                HStack(spacing: AOMSpace.x2) {
                    Label(section.title, systemImage: section.symbol)
                        .font(AOMFont.callout.weight(.semibold))
                    Text("\(entries.count)").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, AOMSpace.x3).padding(.top, AOMSpace.x1)
                ForEach(entries) { entry in
                    placementListRow(entry, label: labels[entry.id]).id(entry.id)
                }
                if entries.isEmpty {
                    Text("No assigned icons").aomText(AOMFont.caption, AOMColor.textGuide)
                        .padding(.horizontal, AOMSpace.x3).padding(.bottom, AOMSpace.x1)
                }
            }
        }
        .padding(.bottom, AOMSpace.x2)
    }

    /// ⌥← and ⌥→ on the map: the same move as dragging, one section along the bar.
    private func undoMapMove(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers == .command, mapFocused, model.lastMove != nil,
              !model.busy, !model.mirrorReadOnly else { return .ignored }
        model.undoLastMove()
        return .handled
    }

    private func keyboardMove(_ entry: MenuBarLayoutItem, to section: MenuBarSection) {
        if let reason = MenuBarMap.moveBlocker(section, current: model.items.contains(entry),
                                               locked: entry.lockedReason, state: placementState) {
            toast.show(reason, tone: .info)
            return
        }
        model.move(entry.id, to: section)
        selectedID = entry.id
        returnToMap(entry.id)
    }

    private func jump(to entry: MenuBarLayoutItem) {
        guard model.items.contains(entry) else { return }
        selectedID = entry.id
        findText = ""
        returnToMap(entry.id)
    }

    /// 7.37 (D4): after a move, a rename or Deselect in the selected item's
    /// panel the keyboard is back on the map, at that icon.
    private func returnToMap(_ id: String) {
        cursorID = id
        mapFocused = true
    }

    static let help = """
    Drag your menu bar items to the Shown section to keep them in the menu bar. Drag them to the Hidden section to hide them until you click the hide arrow (or empty menu bar space). Drag them to the Always Hidden section to keep them hidden until you ⌥-click the hide arrow or choose Show All. Set where new menu bar items go by moving the New Menu Bar Items pill to any section. On macOS 27 hiding works by app, so an app's icons move together, and macOS's own icons (clock, Control Center) stay shown.
    """

    // The map is the only full-width simulation. Keep its editing tools
    // in one line at laptop widths, above the configured positions.
    private func header(_ lanes: [MenuBarSection: [MenuBarLayoutItem]], labels: [String: String]) -> some View {
        let searching = !findText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let matches = searching ? MenuBarMapCursor.matches(findText, in: lanes, review: model.positionReview) : []
        let results = MenuBarIconResults(matches: matches, section: matchSection)
        let row = wideBoard
            ? AnyLayout(HStackLayout(spacing: AOMSpace.x2))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x1))
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            row {
                finder(first: results.visible.first).frame(minWidth: 210, maxWidth: .infinity)
                layoutControls
            }
            if searching { searchMatches(results, labels: labels) }
            if let status = model.status, !model.busy {
                HStack(spacing: AOMSpace.x2) {
                    Text(guide: status).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    if let undo = model.lastMove {
                        Button("Undo") { model.undoLastMove() }
                            .help("Puts \(undo.item.displayName) back where it was")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Menu Bar Layout"))
    }

    private var layoutControls: some View {
        HStack(spacing: AOMSpace.x2) {
            if !MenuBarItemImager.hasPermission && !model.isSample {
                // 8.8 (R-192, Bartender 7): without Screen Recording the map
                // still works, with app icons; say so in one line.
                Text(MenuBarItemImager.withoutPermissionNote)
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .lineLimit(1).truncationMode(.tail)
                // 9.3.1: macOS asks once; after that the button did nothing.
                Button("Show Real Icons…") {
                    if !CGRequestScreenCaptureAccess() { _ = AOMPermission.screenRecording.openSettings() }
                }
                    .help("Allow Screen Recording to draw each icon as it looks")
            }
            presetMenu.disabled(model.mirrorReadOnly || model.busy)
        }
        .controlSize(.regular)
    }

    @ViewBuilder private var mapActions: some View {
        // 9.16.0: what was read, what wasn't, when, and reading again, together.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x2) { readLine; Spacer(minLength: AOMSpace.x2); revealControls }
            VStack(alignment: .leading, spacing: AOMSpace.x2) { readLine; revealControls }
        }
        .controlSize(.regular)
    }

    private var readLine: some View {
        MenuBarReadLine(summary: MenuBarReadSummary(icons: model.items.count, unread: model.positionReview?.gaps.count ?? 0,
                                                    isComplete: model.lastScanComplete, isReading: model.busy,
                                                    wasRead: model.lastRefresh != nil, isSample: model.isSample),
                        read: model.lastRefresh, again: { model.refresh() })
    }

    /// The keyboard destination and drag handle share one setting, separate
    /// from the actions that only reveal hidden items temporarily.
    private var placementBar: some View {
        // Keep the same picker and focus when the window crosses the
        // layout breakpoint. Its label stays visible at the narrow width.
        let layout = wideBoard
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: AOMSpace.x3))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x1))
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            layout {
                AOMSectionTitle("Icon Placement") {
                    AOMInfoButton(Self.help, topic: "Arranging menu bar items")
                    AOMSegmented("Placement view", selection: $presentationRaw) {
                        ForEach(MenuBarPlacementPresentation.allCases, id: \.rawValue) { style in
                            Text(style.title).tag(style.rawValue)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("Icon placement view")
                    .help("List for names and selection, Drag Layout for visual arrangement")
                    if presentation == .drag {
                        Toggle("Names", isOn: $showNames)
                            .toggleStyle(.checkbox)
                            .help("Show app names and locked items beside the icons")
                    }
                }
                newItemDestination
            }
            // 9.16.0: the way without a mouse was only in a tip.
            Text(presentation == .list
                 ? "Select an icon, then choose Move to above. The icon’s menu bar position remains separate from its saved placement."
                 : "Drag an icon to a section. Or select it and choose Move to, or press ⌥← and ⌥→ on the map.")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .controlSize(.regular)
    }

    private var placementState: MenuBarPlacementState {
        .init(hidingOn: hiderOn, reading: model.busy, readOnly: model.mirrorReadOnly)
    }

    private var newItemDestination: some View {
        AOMPopUp("New icons go to", selection: Binding(get: { newItems }, set: { setDestination($0) })) {
            ForEach(MenuBarSection.allCases) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
        }
        .fixedSize()
        .disabled(!placementState.canChangeDestination)
        .help(placementState.destinationHelp)
    }

    private func setDestination(_ section: MenuBarSection) {
        guard placementState.canChangeDestination, newItems != section else { return }
        newItems = section
        if !model.isSample { MenuBarPrefs.newItemsSection = section }
    }

    @ViewBuilder private var revealControls: some View {
        if hiderOn && !model.isSample {
            HStack(spacing: AOMSpace.x1) {
                Button("Show Hidden") { MenuBarHider.shared.revealFromTrigger() }
                    .help("Reveal Hidden icons, leaving Always Hidden out")
                Button("Show All") { MenuBarHider.shared.revealFromTrigger(includeAlways: true) }
                    .help("Reveal both Hidden and Always Hidden icons")
                    .accessibilityHint("Includes Always Hidden. Show Hidden alone leaves those icons out.")
                Button("Hide Again") { MenuBarHider.shared.hideFromTrigger() }
                    .disabled(MenuBarTriggers.shared.wideHold)
                    .help(MenuBarTriggers.shared.wideHold ? "Everything stays shown on this wide display" : "Hide the revealed icons again")
            }
            .fixedSize()
            .disabled(model.busy || !MenuBarHider.shared.isRunning)
        }
    }

    private var permissionNotice: some View {
        AOMNotice(.warning, "AOM needs Accessibility to read the menu bar",
                  detail: "System Settings › Privacy & Security › Accessibility › All of MacOS.") {
            Button("Allow…") { AOMMenuShelfController.shared.requestPermission() }.controlSize(.small)
        }
    }

    // MARK: Presets (Bartender: "Preset:" row and its menu)

    /// 9.18 (AOM-UX-02): a preset that couldn't be applied, removed, deleted or
    /// brought back looked as if it had been.
    @discardableResult
    private func attempt(_ title: String, _ change: @escaping () -> Bool) -> Bool {
        let done = change()
        failure = done ? nil : (.init(title: title, detail: "What is saved of your presets couldn’t be read, so it was left as it is."),
                                { attempt(title, change) })
        reloadPresets()
        return done
    }

    private func deletePreset(_ preset: MenuBarPresets.Preset) {
        let wasApplied = applied == preset.name
        guard attempt("Couldn’t delete “\(preset.name)”", { MenuBarPresets.delete(preset.name) }) else { return }
        toast.show("Deleted “\(preset.name)”", tone: .neutral) {
            attempt("Couldn’t bring “\(preset.name)” back") { MenuBarPresets.restore(preset, wasApplied: wasApplied) }
        }
    }

    private var presetMenu: some View {
        Menu {
            if presets.isEmpty { Text("No presets yet") }
            ForEach(presets) { preset in
                Toggle(preset.name, isOn: Binding(get: { applied == preset.name },
                                                  set: { _ in attempt("Couldn’t apply “\(preset.name)”") { MenuBarPresets.apply(preset.name) } }))
            }
            Divider()
            Button("Save Current Layout as Preset…") { presetName = ""; saveFailure = nil; naming = true }
            Button("Switch Automatically…") { showsScenes = true }
            if !presets.isEmpty {
                Menu("Delete Preset") {
                    ForEach(presets) { preset in Button(preset.name + "…", role: .destructive) { deleting = preset } }
                }
            }
        } label: {
            Label("Presets", systemImage: "square.stack.3d.up")
        }
        .fixedSize()
        .help("Save this layout and switch between layouts")
    }

    private func presetRow(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Preset:").font(AOMFont.body.weight(.semibold))
                Image(systemName: "square.stack.3d.up.fill").foregroundStyle(AOMColor.accent)
                Text(name).font(AOMFont.body)
                Spacer()
                Button("Remove Applied Preset") { attempt("Couldn’t remove “\(name)”") { MenuBarPresets.removeApplied() } }.controlSize(.small)
            }
            Text("Changes here won’t update this preset or your default layout.")
                .aomText(AOMFont.caption, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(AOMColor.sunken, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
    }

    @FocusState private var presetNameFocused: Bool
    private var presetSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save Preset").font(AOMFont.title)
            Text("Keeps which section every app is in.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            TextField("Preset name (e.g. Work, Presenting)", text: $presetName).textFieldStyle(.roundedBorder).frame(width: 300)
                .focused($presetNameFocused)
            // 9.3.1: one of the same name was replaced without a word.
            if let same = presets.first(where: { $0.name.caseInsensitiveCompare(presetName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame }) {
                Text("Replaces the preset “\(same.name)”.").font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
            }
            if let saveFailure { AOMFailureNotice(failure: saveFailure, again: savePreset).frame(maxWidth: 440) }
            HStack {
                Spacer()
                Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                AOMSaveButton("Save Preset", missing: presetName.aomIsBlank ? [.init(message: "Type a name.") { presetNameFocused = true }] : [],
                              save: savePreset)
            }
        }
        .padding(18)
    }

    private func savePreset() {
        guard MenuBarPresets.saveCurrent(as: presetName) else {
            saveFailure = .init(title: "Couldn’t save the preset", detail: "The saved presets couldn’t be read, so they were left as they are.")
            return
        }
        naming = false
        reloadPresets()
    }

    private func reloadPresets() {
        presets = MenuBarPresets.all
        applied = MenuBarPresets.applied
    }

    // MARK: Configured positions

    /// Wrap whole icons instead of cropping the leading apps behind a
    /// trailing scroll anchor. The map still shows the physical bar order.
    private func strip(_ section: MenuBarSection, items: [MenuBarLayoutItem], labels: [String: String],
                       artwork: MenuBarArtwork) -> some View {
        let isTarget = targeted == section && !model.busy && !model.mirrorReadOnly && MenuBarMap.allows(section, hiderOn: hiderOn)
        let targetText = isTarget ? "Drop in \(section.title)" : (model.busy ? "Wait for the scan" : "Placement unavailable")
        let arrangement = wideBoard
            ? AnyLayout(HStackLayout(alignment: .top, spacing: AOMSpace.x4))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x2))
        return arrangement {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x2) {
                    Label(section.title, systemImage: section.symbol).font(AOMFont.section)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("\(items.count)").font(AOMFont.callout.weight(.medium).monospacedDigit())
                        .foregroundStyle(AOMColor.textGuide)
                    if !wideBoard && newItems == section { pill }
                }
                Text(guide: targeted == section ? targetText : section.caption)
                    .font(wideBoard ? AOMFont.callout : AOMFont.caption)
                    .foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if wideBoard && newItems == section { pill }
            }
            .frame(width: wideBoard ? 168 : nil, alignment: .leading)
            if items.isEmpty {
                Text(isTarget ? "Drop here"
                     : model.mirrorReadOnly || model.busy || !MenuBarMap.allows(section, hiderOn: hiderOn)
                        ? "No icons here" : "Drag icons here")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .frame(maxWidth: .infinity, minHeight: AOMSize.rowStandard, alignment: .leading)
            } else {
                AOMFlowLayout(spacing: AOMSpace.x1 + AOMSpace.x0_5, lineSpacing: AOMSpace.x1) {
                    ForEach(items) { entry in
                        icon(entry, accessibility: labels[entry.id] ?? entry.item.displayName, artwork: artwork)
                            #if DEBUG || AOM_INTERNAL_PREVIEWS
                            .background {
                                if model.isSample {
                                    GeometryReader { proxy in
                                        Color.clear.onChange(of: proxy.frame(in: .named("ConfiguredIconLanes")), initial: true) { _, rect in
                                            // Typed: the untyped literal took 4 s to check.
                                            let lane: [Double] = [rect.minX, rect.minY, rect.width, rect.height].map { Double($0) }
                                            let fact: [String: Any] = [entry.id: lane]
                                            AOMPreviewLayoutReport.note("Menu Bar Lanes", fact)
                                        }
                                    }
                                }
                            }
                            #endif
                    }
                }
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .aomDropTarget(isTarget, radius: AOMRadius.card)
        .dropDestination(for: String.self) { ids, _ in
            guard !model.busy, !model.mirrorReadOnly, let id = ids.first, MenuBarMap.allows(section, hiderOn: hiderOn) else { return false }
            if id == LayoutDrag.pill {
                guard hiderOn else { return false }
                setDestination(section)
                return true
            }
            guard let source = model.items.first(where: { $0.id == id }), source.lockedReason == nil else { return false }
            model.move(id, to: section)
            return true
        } isTargeted: { inside in
            targeted = inside ? section : (targeted == section ? nil : targeted)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(section.stripTitle), \(items.count)")
    }

    /// Bartender's "New Menu Bar Items" pill: where apps seen for the first time go.
    private var pill: some View {
        Label("New icons", systemImage: "tray.and.arrow.down")
            .font(AOMFont.caption.weight(.medium))
            .lineLimit(1).fixedSize()
            .foregroundStyle(AOMColor.textGuide)
            .padding(.horizontal, AOMSpace.x2).padding(.vertical, AOMSpace.x1)
            .background(AOMColor.sunken, in: Capsule())
            .draggable(LayoutDrag.pill) {
                Label("New Menu Bar Items", systemImage: "tray.and.arrow.down").font(AOMFont.caption.weight(.semibold))
                    .padding(6).background(Capsule().fill(AOMColor.accent)).foregroundStyle(.white)
            }
            .disabled(!placementState.canChangeDestination)
            .help(placementState.canChangeDestination
                  ? "New menu bar icons land here; drag the pill to change that" : placementState.destinationHelp)
            .accessibilityLabel("New menu bar icons go to \(newItems.title)")
            .accessibilityHint("Use the New icons go to picker to change the destination")
    }

    /// The selected icon: where it is, why it can't move if it can't, and
    /// the same moves as dragging it, for the keyboard and VoiceOver.
    /// The selected item and its destinations share one row when there is
    /// room. Expanding an inspector must not bury the last drag destination.
    @ViewBuilder private func selectedItemPanel(_ lanes: [MenuBarSection: [MenuBarLayoutItem]], artwork: MenuBarArtwork) -> some View {
        if let id = selectedID, let entry = model.items.first(where: { $0.id == id }) {
            let row = wideBoard
                ? AnyLayout(HStackLayout(spacing: AOMSpace.x3))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: AOMSpace.x2))
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                row {
                    selectionIdentity(entry, position: MenuBarMap.positionText(entry, in: lanes), artwork: artwork)
                    selectionActions(entry)
                }
                if let reason = entry.lockedReason {
                    Label { Text(guide: reason) } icon: { Image(systemName: "lock") }
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: AOMSpace.x2) {
                        Button("Setup Guide…") { NotificationCenter.default.post(name: .aomMenuBarSetup, object: nil) }
                            .controlSize(.small)
                        Text("Or ⌘-drag it, then choose Read Icons Again.")
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                } else if let review = model.positionReview, review.stale || review.positions[id]?.state == .notch {
                    HStack {
                        if review.stale || (!model.isSample && (model.lastRefresh ?? .distantPast).timeIntervalSinceNow < -120) {
                            Button("Read Positions Again") { model.refresh() }.disabled(model.busy)
                        } else {
                            Text(MenuBarNativeHiding.isAvailable ? "Move this app’s icons out of the notch. Reveal them with the hide arrow." : "Reveal the icon later with the hide arrow.")
                                .aomText(AOMFont.callout, AOMColor.textGuide)
                            Spacer()
                            Button("Move to Hidden") {
                                keyboardMove(entry, to: .hidden)
                            }
                            .disabled(model.busy || model.mirrorReadOnly || !hiderOn)
                        }
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMSpace.x2)
            .aomCardBackground()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Selected icon")
            #if DEBUG || AOM_INTERNAL_PREVIEWS
            .onChange(of: entry.id, initial: true) { _, id in
                if model.isSample { AOMPreviewLayoutReport.note("Menu Bar", ["selected": id]) }
            }
            #endif
        } else {
            Text("Select an icon by name or on the map to inspect its placement and move it without dragging.")
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectionIdentity(_ entry: MenuBarLayoutItem, position: String, artwork: MenuBarArtwork) -> some View {
        let name = entry.item.displayName
        let owner = entry.item.layoutOwnerName
        return HStack(spacing: AOMSpace.x2) {
            artwork.picture(entry, height: 24)
                .padding(.horizontal, AOMSpace.x2)
                .frame(minWidth: AOMSpace.x10, minHeight: AOMSpace.x10)
                .background(artwork.background, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(spacing: AOMSpace.x2) {
                    Text(name).font(AOMFont.section).lineLimit(2).truncationMode(.middle)
                        .layoutPriority(1).help(name)
                    if name != owner {
                        Text(owner).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).help(owner)
                    }
                }
                Text("Configured: \(position)")
                    .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    .lineLimit(1).help(position)
                if let reading = model.positionReview?.positions[entry.id] {
                    HStack(spacing: AOMSpace.x1) {
                        if reading.isObstructed { Image(systemName: "exclamationmark.triangle").accessibilityHidden(true) }
                        Text("Last read: \(reading.label)").lineLimit(2).help(reading.label)
                    }
                    .aomText(AOMFont.callout, reading.isObstructed ? AOMColor.warningText : AOMColor.textGuide)
                } else if entry.section == .alwaysHidden && hiderOn {
                    Text(guide: "Reveal with Show All or ⌥-click the hide arrow, not Show Hidden.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
                if MenuBarNativeHiding.isAvailable && !MenuBarSectionStore.systemOwners.contains(entry.item.ownerBundleID) {
                    Text("Moves every icon of \(entry.item.ownerName) on macOS 27.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func selectionActions(_ entry: MenuBarLayoutItem) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if entry.lockedReason == nil {
                HStack(spacing: AOMSpace.x2) {
                    Text("Move to").aomText(AOMFont.callout, AOMColor.textGuide)
                        .help("On the map, ⌥← and ⌥→ move it too")
                    ForEach(MenuBarSection.allCases) { section in
                        Button(section.title) {
                            guard selectedID == entry.id else { return }
                            keyboardMove(entry, to: section)
                        }
                        .disabled(section == entry.section || !MenuBarMap.allows(section, hiderOn: hiderOn))
                        .accessibilityLabel(section == entry.section ? "Already in \(section.title)" : "Move to \(section.title)")
                        .help(MenuBarMap.allows(section, hiderOn: hiderOn) ? "Move to \(section.title)"
                              : "Turn on hiding to use \(section.title)")
                    }
                }
                .disabled(model.busy || model.mirrorReadOnly)
                Divider().frame(height: AOMIcon.hitArea)
            }
            if entry.item.canOpenIdentifiedMenu && !model.isSample {
                Button("Open Menu") { MenuBarExplicitMenu.open(entry) }
                    .disabled(model.busy)
                    .help("Open this icon’s menu without changing its section")
            }
            Button("Rename…") {
                guard selectedID == entry.id, model.items.contains(entry) else { return }
                renaming = entry.id
            }
            .disabled(entry.item.stableKey == nil || model.busy)
            .help(entry.item.stableKey == nil ? "This icon has no stable identifier." : "Set a name for search")
            AOMIconButton("xmark", label: "Deselect") { selectedID = nil; returnToMap(entry.id) }
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Retain the sampled background only under the icon's picture. The
    /// editable name is ordinary high-contrast text, not part of the image.
    private func icon(_ entry: MenuBarLayoutItem, accessibility: String, artwork: MenuBarArtwork) -> some View {
        let selected = selectedID == entry.id
        let spot = MenuBarIconHover.Icon(id: entry.id, app: entry.item.ownerBundleID)
        let reading = model.positionReview?.positions[entry.id].map { "\nLast read: \($0.label)" } ?? ""
        let helpText: String = "\(entry.item.displayName) — \(entry.item.layoutOwnerName)" + reading
            + (entry.lockedReason.map { "\n\($0)" } ?? "\nDrag to another section")
        let obstruction = model.positionReview?.positions[entry.id]?.isObstructed == true
        // 7.67 (redesign P1): picture and name side by side at every width,
        // so the three lanes stay short and Always Hidden stays in view.
        return HStack(spacing: AOMSpace.x1) {
            artwork.picture(entry, height: 21)
                .padding(.horizontal, AOMSpace.x1)
                .frame(minWidth: AOMSpace.x8, minHeight: 28)
                .background(artwork.background, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            if showNames {
                HStack(spacing: AOMSpace.x1) {
                    if entry.lockedReason != nil {
                        Image(systemName: "lock.fill").font(AOMFont.caption)
                    }
                    Text(entry.item.layoutLaneName)
                        .font(AOMFont.callout.weight(.medium))
                        .lineLimit(2)
                        .frame(maxWidth: 150, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if entry.lockedReason != nil {
                Image(systemName: "lock.fill").font(AOMFont.caption)
            }
            // Reserve space in the flow layout. An overlay here covered the
            // last letters (often the number distinguishing sibling icons).
            // The indexed accessibility name already includes the scan result.
            if obstruction {
                Image(systemName: "exclamationmark.triangle.fill")
                    .aomText(AOMFont.caption.weight(.medium), AOMColor.warningText)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
            .foregroundStyle(AOMColor.text)
            .padding(AOMSpace.x1)
            .frame(minHeight: AOMSize.rowStandard)
            .background { MenuBarIconPlate(hover: hover, icon: spot, selected: selected) }
            .aomTapTarget(isSelected: selected) { cursorID = entry.id; selectedID = entry.id }
            .accessibilityLabel(entry.item.displayName)
            .onHover { hover.pointer(isInside: $0, spot) }
            .help(helpText)
            .modifier(DraggableUnlessLocked(id: entry.id, locked: entry.lockedReason != nil || model.busy || model.mirrorReadOnly, preview: { artwork.picture(entry, height: 22) }))
            .contextMenu { MenuBarItemMenu(entry: entry, rename: { renaming = entry.id }) }
            .aomPopover(isPresented: Binding(get: { renaming == entry.id }, set: { if !$0 { renaming = nil } }), arrowEdge: .bottom) {
                MenuBarItemAliasEditor(item: entry.item) { renaming = nil }
            }
            .accessibilityElement()
            .accessibilityLabel(accessibility)
            .accessibilityAddTraits(.aomSelected(selectedID == entry.id, base: .isButton))
            .accessibilityAction { cursorID = entry.id; selectedID = entry.id }
    }
}

/// The icon under the pointer. Moving over the board changes the plates it
/// leaves and enters, not the page around them (9.2, re-review 05-14).
@MainActor
final class MenuBarIconHover: ObservableObject {
    struct Icon: Equatable {
        let id: String
        let app: String
    }
    @Published private(set) var icon: Icon?

    func pointer(isInside: Bool, _ icon: Icon) {
        if isInside { self.icon = icon } else if self.icon?.id == icon.id { self.icon = nil }
    }
}

private struct MenuBarIconPlate: View {
    @ObservedObject var hover: MenuBarIconHover
    let icon: MenuBarIconHover.Icon
    let selected: Bool

    /// On macOS 27 an app's other icons move with the one under the pointer.
    private var isLit: Bool {
        hover.icon == icon || (MenuBarNativeHiding.isAvailable && hover.icon?.app == icon.app)
    }

    var body: some View {
        if selected {
            AOMRowPlate(selected: true, tint: .blue)
        } else {
            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(isLit ? AOMColor.groupHover : Color.clear)
        }
    }
}

extension MenuBarSection {
    /// Bartender's strip titles, in title style as every section title (7.36).
    var stripTitle: String { aomStripTitleMetadata.stripTitle }

    private var aomStripTitleMetadata: (stripTitle: String, shouldTitle: String) {
        switch self {
        case .shown: return ("Shown Menu Bar Items", "Show")
        case .hidden: return ("Hidden Menu Bar Items", "Hide")
        case .alwaysHidden: return ("Always Hidden Menu Bar Items", "Always Hide")
        }
    }

    /// Bartender's "Menu bar item should:" choices.
    var shouldTitle: String { aomStripTitleMetadata.shouldTitle }
}

extension MenuBarLayoutModel {
    /// The parent already observes layout changes. Resolve the bar and all
    /// image keys from one revision, once per board, not once per icon.
    var artwork: MenuBarArtwork {
        MenuBarArtwork(images: images, bar: MenuBarLaneColor.lane(bar: barColor, iconLuminance: pictureLuminance))
    }
}

struct MenuBarArtwork {
    let images: [String: NSImage]
    let background: Color
    let ink: Color

    init(images: [String: NSImage], bar: NSColor?) {
        self.images = images
        guard let bar else {
            background = Color(nsColor: .windowBackgroundColor)
            ink = AOMColor.text
            return
        }
        let swatch = MenuBarLaneColor.calmed(bar)
        background = Color(nsColor: swatch)
        // Reuse the card renderer’s linear-light calculation. In particular,
        // mid-grey sampled bars can need black ink even in a dark window.
        ink = Self.prefersDarkInk(on: swatch) ? .black : .white
    }

    static func prefersDarkInk(on swatch: NSColor) -> Bool {
        let value = ClipboardBannerStyle.luminance(swatch) + 0.05
        return value / 0.05 >= 1.05 / value
    }

    @MainActor func picture(_ entry: MenuBarLayoutItem, height: CGFloat) -> MenuBarItemPicture {
        MenuBarItemPicture(entry: entry, image: images[entry.imageKey], height: height, ink: ink)
    }
}

/// The icon's own picture, or its glyph until a picture is taken.
struct MenuBarItemPicture: View {
    let entry: MenuBarLayoutItem
    let image: NSImage?
    let height: CGFloat
    let ink: Color

    var body: some View {
        if let image, image.size.height > 0 {
            // Its own width at this height (a fixed frame: `.fit` with a max
            // width spread the icons across the strip).
            let width = min(height * 4, max(height * 0.6, height * image.size.width / image.size.height))
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: width, height: height)
        } else {
            MenuBarItemGlyph(item: entry.item, size: height * 0.85, ink: ink)
        }
    }
}

/// A label promising a menu must never fall through to an AXPress.
/// A row's ordinal can be reused after a scan. Check the exact entry before
/// revealing it; the strip does the second, live AX identity check.
@MainActor
enum MenuBarExplicitMenu {
    static func allows(_ entry: MenuBarLayoutItem, items: [MenuBarLayoutItem],
                       busy: Bool, sample: Bool, locked: Bool, trusted: Bool) -> Bool {
        !busy && !sample && !locked && trusted && entry.item.canOpenIdentifiedMenu && items.contains(entry)
    }

    static func open(_ entry: MenuBarLayoutItem) {
        let model = MenuBarLayoutModel.shared
        guard allows(entry, items: model.items, busy: model.busy, sample: model.isSample,
                     locked: ScreenLock.isLocked, trusted: AXIsProcessTrusted()) else { return }
        MenuBarStripController.shared.openItem(entry.item, section: entry.section, requireMenuID: true)
    }
}

struct MenuBarItemMenu: View {
    let entry: MenuBarLayoutItem
    let rename: () -> Void
    @ObservedObject private var model = MenuBarLayoutModel.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared

    private func canMove(to section: MenuBarSection) -> Bool {
        !model.busy && !model.mirrorReadOnly && model.items.contains(entry) && entry.lockedReason == nil &&
            MenuBarMap.allows(section, hiderOn: model.isSample || modules.isOn(.menuBarHider))
    }

    var body: some View {
        if entry.item.canOpenIdentifiedMenu && !model.isSample {
            Button("Open Its Menu") { MenuBarExplicitMenu.open(entry) }
                .disabled(model.busy)
        }
        Button("Rename…", action: rename).disabled(entry.item.stableKey == nil)
        if entry.lockedReason == nil {
            Divider()
            ForEach(MenuBarSection.allCases.filter { $0 != entry.section }) { section in
                Button("Move to \(section.title)") {
                    guard canMove(to: section) else { return }
                    model.move(entry.id, to: section)
                }
                .disabled(!canMove(to: section))
            }
        }
    }
}

/// Locked items can't be picked up; the drag shows the bare icon.
private struct DraggableUnlessLocked<Preview: View>: ViewModifier {
    let id: String
    let locked: Bool
    @ViewBuilder let preview: () -> Preview

    func body(content: Content) -> some View {
        if locked { content } else { content.draggable(id) { preview() } }
    }
}

// MARK: - Item Settings (Bartender's MenuItemsPreferences)

/// Every app with a menu bar icon, one group each: "Menu bar item should:"
/// for the app, and under it each icon with its search name.
struct MenuBarItemSettingsList: View {
    let trusted: Bool
    @ObservedObject private var model = MenuBarLayoutModel.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @State private var filter = ""
    @State private var open: Set<String> = []
    @State private var renaming: String?
    @FocusState private var filterFocused: Bool

    // 7.42 (U-04): the same words as every other Menu Bar pane ("Read Icons
    // Again", 7.41), a field with Clear that ⌘F reaches, a one-line
    // description, and the shared empty states instead of an empty bordered
    // card over a tertiary caption.
    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            TextField("Filter apps and icons", text: $filter)
                .focused($filterFocused)
                .accessibilityLabel("Filter apps and menu bar icons")
                .onExitCommand { filter = "" }
                .aomSearchBox($filter)
            let apps = filtered
            if !model.isSample && !trusted {
                AOMNotice(.warning, "Allow Accessibility to read icons", detail: "Your saved choices stay in place.") {
                    Button("Allow…") { AOMMenuShelfController.shared.requestPermission() }.controlSize(.small)
                }
            } else if apps.isEmpty {
                if model.busy {
                    AOMEmptyState("Reading the Menu Bar", systemImage: "menubar.rectangle",
                                  message: "Each app's icons appear here as they are read.")
                } else if !filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    AOMEmptyState.noResults(for: filter) { filter = "" }
                } else {
                    AOMEmptyState("No Icons Read Yet", systemImage: "menubar.rectangle",
                                  message: "Use Read Icons Again above to find apps in the menu bar.")
                }
            } else {
                if model.mirrorReadOnly {
                    Text("Icon placement is read-only while mirroring displays.")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                }
                Text("Expand an app to name its icons for search.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                // 9.3.1: every menu below was dimmed, and nothing said why.
                if !modules.isOn(.menuBarHider) && !model.isSample {
                    HStack(spacing: AOMSpace.x2) {
                        Text("Hiding is off, so every icon stays shown.")
                            .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        Button("Turn On Hiding") { modules.set(.menuBarHider, on: true) }.controlSize(.small)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(apps.enumerated()), id: \.element.bundle) { index, app in
                        appGroup(app, first: index == 0)
                    }
                }
                .background(AOMColor.field.opacity(0.5), in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            }
        }
        .aomPageFocusedSceneValue(\.pageFind, AOMPageFind { filterFocused = true })
        .onAppear { if model.lastRefresh == nil { model.refresh() } }
    }

    private var filtered: [(bundle: String, name: String, items: [MenuBarLayoutItem])] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return model.apps }
        return HangulLayoutConverter.found(query) { query in
            model.apps.filter { app in
                PaletteApplications.isCalled(app.name, query) || app.items.contains { $0.item.displayName.lowercased().contains(query) }
            }
        }
    }

    @ViewBuilder
    private func appGroup(_ app: (bundle: String, name: String, items: [MenuBarLayoutItem]), first: Bool) -> some View {
        let lead = app.items[0]
        let expanded = open.contains(app.bundle)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { toggle(app.bundle) } label: {
                    Image(systemName: "chevron.right").font(AOMFont.badge.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMPressStyle()).foregroundStyle(AOMColor.textSecondary)
                .accessibilityLabel(expanded ? "Collapse \(app.name)" : "Expand \(app.name)")
                AppIconView(bundle: app.bundle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(AOMFont.headline).lineLimit(1)
                    Text(app.items.count == 1 ? "1 menu bar item" : "\(app.items.count) menu bar items")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .aomTapTarget { toggle(app.bundle) }
                .accessibilityElement(children: .combine)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if let locked = lead.lockedReason {
                    Text(guide: locked).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
                } else {
                    AOMPopUp("Visibility for \(app.name)", selection: Binding(get: { lead.section }, set: { section in
                        guard !model.busy, !model.mirrorReadOnly, model.items.contains(lead),
                              model.isSample || modules.isOn(.menuBarHider) else { return }
                        model.move(lead.id, to: section)
                    })) {
                        ForEach(MenuBarSection.allCases) { Text($0.shouldTitle).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(model.busy || model.mirrorReadOnly || (!modules.isOn(.menuBarHider) && !model.isSample))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if expanded {
                ForEach(app.items) { entry in itemRow(entry) }
            }
        }
        .overlay(alignment: .top) { if !first { Rectangle().fill(AOMColor.hairline).frame(height: 0.5) } }
    }

    private func itemRow(_ entry: MenuBarLayoutItem) -> some View {
        let artwork = model.artwork
        return HStack(spacing: AOMSpace.rowGap) {
            ZStack {
                RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous).fill(artwork.background)
                artwork.picture(entry, height: 16)
            }
            .frame(width: 40, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.item.displayName).font(AOMFont.callout).lineLimit(1)
                Text("Text search name: " + (AOMMenuBarAliasStore.shared.alias(for: entry.item.stableKey)?.name ?? "—"))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Rename…") { renaming = entry.id }
                .controlSize(.small)
                .disabled(entry.item.stableKey == nil)
                .aomPopover(isPresented: Binding(get: { renaming == entry.id }, set: { if !$0 { renaming = nil } }), arrowEdge: .leading) {
                    MenuBarItemAliasEditor(item: entry.item) { renaming = nil }
                }
            if entry.item.canOpenIdentifiedMenu && !model.isSample {
                Button("Open Menu") { MenuBarExplicitMenu.open(entry) }
                    .controlSize(.small)
                    .disabled(model.busy)
                    .accessibilityLabel("Open menu for \(entry.item.displayName)")
            }
        }
        .padding(.leading, 48).padding(.trailing, 12).padding(.vertical, 6)
        .background(AOMColor.sunken.opacity(0.5))
    }

    private func toggle(_ bundle: String) {
        if open.contains(bundle) { open.remove(bundle) } else { open.insert(bundle) }
    }
}

/// An app's Finder icon (the macOS group shows the gear).
struct AppIconView: View {
    let bundle: String
    var size: CGFloat = 24

    var body: some View {
        Image(nsImage: Self.icon(bundle)).resizable().frame(width: size, height: size)
    }

    /// AOM's shared (bounded) app icon cache; macOS's own items show System Settings.
    @MainActor
    static func icon(_ bundle: String) -> NSImage {
        let owner = MenuBarSectionStore.systemOwners.contains(bundle) ? "com.apple.systempreferences" : bundle
        return AppMetadataCache.shared.icon(for: owner) ?? NSWorkspace.shared.icon(for: .application)
    }
}

/// The Bar as it will look, drawn from the same pictures (Settings preview).
struct MenuBarBarPreview: View {
    @ObservedObject private var model = MenuBarLayoutModel.shared
    @ObservedObject private var modules = AOMModuleSwitches.shared

    var body: some View {
        let entries = MenuBarStripController.shared.entries
        let artwork = model.artwork
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        HStack(spacing: 6) {
            if entries.isEmpty {
                Text("Nothing hidden").aomText(AOMFont.caption, artwork.ink).padding(.horizontal, AOMSpace.x2)
            }
            ForEach(entries.prefix(12)) { entry in
                artwork.picture(entry, height: 18).help(entry.item.displayName)
            }
            if entries.count > 12 {
                Text("+\(entries.count - 12)").aomText(AOMFont.badge.weight(.semibold), artwork.ink)
            }
            Rectangle().fill(artwork.ink.opacity(0.25)).frame(width: 1, height: 16)
            ForEach(["eye", "magnifyingglass", "gearshape"], id: \.self) { symbol in
                Image(systemName: symbol).font(AOMFont.caption).foregroundStyle(artwork.ink.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(artwork.background, in: shape)
        .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bar preview, \(entries.count) hidden icons")
    }
}

// MARK: - The map (7.34)

/// 7.34 (docs/AOM-7.33-Redesign-Spec-KO.md §13, Bartender, Ice): the menu
/// bar as it runs across the screen — the app's menus, then Always Hidden,
/// AOM's divider, Hidden, the hide arrow and Shown — each section bracketed
/// underneath with its count. Hidden icons are drawn fainter, as they are
/// out of sight in the real bar. Clicking one selects it for the moves
/// below; a narrow window scrolls only this bar, from its right end.
struct MenuBarMap: View {
    let lanes: [MenuBarSection: [MenuBarLayoutItem]]
    @Binding var selectedID: String?
    /// 7.37 (D4): the icon the arrow keys are on while the map has the keyboard.
    @Binding var cursorID: String?
    var focused: FocusState<Bool>.Binding
    let artwork: MenuBarArtwork
    @Environment(\.aomContrast) private var contrast
    @Environment(\.controlActiveState) private var windowState
    private var ink: Color { artwork.ink }
    var review: MenuBarPositionReview? = nil
    let move: (MenuBarLayoutItem, MenuBarSection) -> Void
    let declined: (String) -> Void
    var indexedLabels: [String: String] = [:]

    static let barHeight: CGFloat = 38
    /// Left to right, as in the menu bar.
    static let order: [MenuBarSection] = [.alwaysHidden, .hidden, .shown]

    var body: some View {
        // The whole bar when it fits; without the app's menus when it is
        // tight; and only then scrolling, from the bar's right end.
        ViewThatFits(in: .horizontal) {
            row(menus: true)
            row(menus: false)
            scrollingMap
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Menu bar map")
        // 7.37 (D4): the keyboard's way in. Tab (with keyboard navigation
        // on) or a click gives the map the keyboard; ← and → walk the icons
        // left to right across the sections, Home and End go to the ends,
        // Space or Return selects one for the moves below, Esc deselects;
        // 7.67: ⌥← and ⌥→ move the icon into the section beside it.
        // Each step says the icon's name, section and place (and whether it
        // is locked), so two icons with one name stay apart.
        .focusable()
        .focused(focused)
        .focusEffectDisabled()
        .onChange(of: focused.wrappedValue) { _, now in
            if now { moveCursor(to: MenuBarMapCursor.landing(cursor: cursorID, selected: selectedID, in: lanes)) }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end]) { press in
            if press.modifiers == .option, press.key == .leftArrow || press.key == .rightArrow {
                guard let entry = MenuBarMapCursor.order(lanes).first(where: { $0.id == (cursorID ?? selectedID) }),
                      let index = Self.order.firstIndex(of: entry.section) else {
                    declined("Select a menu bar icon before moving it.")
                    return .handled
                }
                let next = index + (press.key == .leftArrow ? -1 : 1)
                if Self.order.indices.contains(next) {
                    move(entry, Self.order[next])
                } else {
                    let other = press.key == .leftArrow ? "⌥→" : "⌥←"
                    declined("Already in \(entry.section.title). Use \(other) to move the other way.")
                }
                return .handled
            }
            let step: MenuBarMapCursor.Step
            switch press.key {
            case .leftArrow: step = .left
            case .rightArrow: step = .right
            case .home: step = .first
            default: step = .last
            }
            moveCursor(to: MenuBarMapCursor.move(cursorID, selected: selectedID, step: step, in: lanes))
            return .handled
        }
        .onKeyPress(keys: [.space, .return]) { _ in
            guard let id = MenuBarMapCursor.activation(cursor: cursorID, selected: selectedID, in: lanes) else {
                // A refresh removed the focused icon. Show the new landing
                // point, but do not select an unrelated icon on this press.
                selectedID = nil
                cursorID = nil
                moveCursor(to: MenuBarMapCursor.landing(cursor: nil, selected: nil, in: lanes))
                return .handled
            }
            cursorID = id
            selectedID = id
            return .handled
        }
        .onKeyPress(.escape) {
            guard selectedID != nil else { return .ignored }
            selectedID = nil
            return .handled
        }
    }

    /// Puts the cursor on `id` and says where it is (again at an end).
    private func moveCursor(to id: String?) {
        guard let id else { return }
        cursorID = id
        guard let entry = MenuBarMapCursor.order(lanes).first(where: { $0.id == id }) else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: Self.accessibilityName(entry, in: lanes, review: review),
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// Every part keeps its own width (an HStack otherwise shares the room
    /// out evenly and wraps the menu titles); the gap takes the rest.
    /// Only the icons scroll. The three counts remain readable at either
    /// edge, and each label jumps to its lane without changing selection.
    private var scrollingMap: some View {
        ScrollViewReader { proxy in
            VStack(spacing: AOMSpace.x1) {
                ScrollView(.horizontal, showsIndicators: true) {
                    row(menus: false, scrolling: true).fixedSize()
                }
                .defaultScrollAnchor(.trailing)
                .onChange(of: cursorID, initial: true) { _, id in
                    if let id = id ?? selectedID { proxy.scrollTo(id) }
                }
                .onChange(of: selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                HStack(spacing: AOMSpace.x1) {
                    ForEach(Self.order) { section in
                        let count = lanes[section]?.count ?? 0
                        Button {
                            proxy.scrollTo(section, anchor: .center)
                        } label: {
                            HStack(spacing: AOMSpace.x1) {
                                Text(section.title)
                                Text(count.formatted()).monospacedDigit()
                            }
                            .aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                            .frame(maxWidth: .infinity, minHeight: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(AOMRowButtonStyle())
                        .help("Scroll to " + section.title)
                        .accessibilityLabel("Scroll to \(section.title), \(count) icons")
                    }
                }
            }
        }
    }

    private func row(menus: Bool, scrolling: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if menus {
                // 7.35 (review): a placeholder for whichever app is in front,
                // not a made-up Finder menu.
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "apple.logo")
                    Text("App menus").italic()
                }
                .aomText(AOMFont.callout, ink.opacity(contrast == .increased ? 1 : 0.78))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, AOMSpace.x3)
                .frame(height: Self.barHeight)
                .accessibilityHidden(true)
            }
            Spacer(minLength: menus ? AOMSpace.x6 : AOMSpace.x2)
            ForEach(Self.order) { section in
                group(section, scrolling: scrolling)
                    .fixedSize(horizontal: true, vertical: false)
                    .id(section)
            }
        }
        .padding(.trailing, AOMSpace.x2)
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous).fill(artwork.background)
                .frame(height: Self.barHeight)
                .overlay(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
        }
    }

    private func group(_ section: MenuBarSection, scrolling: Bool) -> some View {
        let items = lanes[section] ?? []
        return VStack(spacing: AOMSpace.x1) {
            HStack(spacing: 0) {
                if items.isEmpty {
                    // 7.36: an empty section says so; "None" read as a setting.
                    Text("Empty").aomText(AOMFont.caption, ink.opacity(contrast == .increased ? 1 : 0.78))
                        .padding(.horizontal, AOMSpace.x2)
                }
                ForEach(items) { entry in icon(entry, section: section) }
                switch section {
                case .alwaysHidden:
                    Rectangle().fill(ink.opacity(0.35)).frame(width: 1, height: 16).padding(.horizontal, AOMSpace.x1)
                        .accessibilityHidden(true)
                case .hidden:
                    Image(systemName: "chevron.left").font(AOMFont.caption.weight(.bold)).foregroundStyle(ink.opacity(0.8))
                        .padding(.horizontal, AOMSpace.x1)
                        .accessibilityHidden(true)
                case .shown:
                    EmptyView()
                }
            }
            .frame(height: Self.barHeight)
            if !scrolling { bracket(section, count: items.count) }
        }
    }

    private func icon(_ entry: MenuBarLayoutItem, section: MenuBarSection) -> some View {
        let selected = selectedID == entry.id
        let cursor = focused.wrappedValue && cursorID == entry.id
        let label = indexedLabels[entry.id] ?? Self.accessibilityName(entry, in: lanes, review: review)
        return artwork.picture(entry, height: 23)
            .padding(.horizontal, AOMSpace.x1)
            .frame(height: Self.barHeight - 4)
            .opacity(Self.faintness(section, increasedContrast: contrast == .increased))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                        .strokeBorder(windowState == .inactive ? ink.opacity(0.75) : ink, lineWidth: 2)
                }
            }
            .aomFocusRing(cursor, radius: AOMRadius.control)
            .contentShape(Rectangle())
            .onTapGesture { cursorID = entry.id; selectedID = entry.id; focused.wrappedValue = true }
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
            .accessibilityAction { cursorID = entry.id; selectedID = entry.id }
            .id(entry.id)
    }

    private func bracket(_ section: MenuBarSection, count: Int) -> some View {
        VStack(spacing: AOMSpace.x0_5) {
            Rectangle().fill(AOMColor.textTertiary).frame(height: 1)
                .overlay(alignment: .leading) { Rectangle().fill(AOMColor.textTertiary).frame(width: 1, height: 5) }
                .overlay(alignment: .trailing) { Rectangle().fill(AOMColor.textTertiary).frame(width: 1, height: 5) }
                .padding(.horizontal, AOMSpace.x1)
            Text("\(section.title) \(count)")
                .aomText(AOMFont.caption.weight(.medium).monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityHidden(true)
    }

    /// How faint a section's icons are drawn: out of sight in the real bar.
    static func faintness(_ section: MenuBarSection, increasedContrast: Bool = false) -> Double {
        // Zone labels still distinguish hidden groups without reducing contrast.
        if increasedContrast { return 1 }
        switch section {
        case .shown: return 1
        case .hidden: return 0.82
        case .alwaysHidden: return 0.66
        }
    }

    /// Pure: where an icon sits — "3 of 9 in Shown, from the left".
    static func positionText(_ entry: MenuBarLayoutItem, in lanes: [MenuBarSection: [MenuBarLayoutItem]]) -> String {
        let lane = lanes[entry.section] ?? []
        guard let index = lane.firstIndex(where: { $0.id == entry.id }) else { return entry.section.title }
        return "\(index + 1) of \(lane.count) in \(entry.section.title), from the left"
    }

    /// One pass over the three sorted lanes. Search, the map and the board
    /// use identical descriptions without sorting all items again per icon.
    @MainActor static func accessibilityIndex(_ lanes: [MenuBarSection: [MenuBarLayoutItem]],
                                               review: MenuBarPositionReview?) -> [String: String] {
        var labels: [String: String] = [:]
        for lane in lanes.values {
            for (index, entry) in lane.enumerated() {
                labels[entry.id] = accessibilityName(entry, place: ", \(index + 1) of \(lane.count)", review: review)
            }
        }
        return labels
    }

    @MainActor static func accessibilityName(_ entry: MenuBarLayoutItem, in lanes: [MenuBarSection: [MenuBarLayoutItem]],
                                              review: MenuBarPositionReview? = nil) -> String {
        let lane = lanes[entry.section] ?? []
        let place = lane.firstIndex(where: { $0.id == entry.id }).map { ", \($0 + 1) of \(lane.count)" } ?? ""
        return accessibilityName(entry, place: place, review: review)
    }

    @MainActor private static func accessibilityName(_ entry: MenuBarLayoutItem, place: String,
                                                      review: MenuBarPositionReview?) -> String {
        // 7.37 (D4): a locked icon says so before it is chosen.
        let reading = review?.positions[entry.id].map { ", last read: \($0.label)" } ?? ""
        return "\(entry.item.displayName), \(entry.section.title)\(place)\(entry.lockedReason == nil ? "" : ", locked")\(reading)"
    }

    /// Pure: the sections a move may target; without hiding only Shown exists.
    static func allows(_ section: MenuBarSection, hiderOn: Bool) -> Bool {
        hiderOn || section == .shown
    }

    static func moveBlocker(_ destination: MenuBarSection, current: Bool, locked: String?,
                            state: MenuBarPlacementState) -> String? {
        if !current { return "Icons changed. Select the icon again." }
        if state.readOnly { return "Turn off display mirroring, then read the icons again." }
        if state.reading { return "Wait for the menu bar scan to finish." }
        if let locked { return locked }
        if !allows(destination, hiderOn: state.hidingOn) { return "Turn on hiding to use \(destination.title)." }
        return nil
    }
}

/// Search never filters the actual drag map. In particular, the count on
/// each lane is not changed by a search, and all drop targets stay put.
struct MenuBarIconResults {
    let visible: [MenuBarLayoutItem]
    let count: Int
    let scopes: [AOMScopeItem<MenuBarSection?>]

    init(matches: [MenuBarLayoutItem], section: MenuBarSection?) {
        visible = section.map { scope in matches.filter { $0.section == scope } } ?? matches
        count = matches.count
        guard !matches.isEmpty else { scopes = []; return }
        var counts: [MenuBarSection: Int] = [:]
        for match in matches { counts[match.section, default: 0] += 1 }
        var choices: [AOMScopeItem<MenuBarSection?>] = [.init(id: nil, title: "All", count: matches.count)]
        for scope in MenuBarSection.allCases {
            choices.append(.init(id: scope, title: scope.title, symbol: scope.symbol, count: counts[scope] ?? 0))
        }
        scopes = choices
    }
}

/// 7.37 (D4): the map's keyboard cursor. Pure, so it is tested without a window.
enum MenuBarMapCursor {
    enum Step { case left, right, first, last }

    /// Keep the scope choices in sight by scrolling longer result sets.
    static let findLimit = 6

    /// 7.40.1: icons whose name or app contains every word typed, ignoring
    /// case and accents, in the map's order; names that start with the text
    /// come first.
    @MainActor static func matches(_ text: String, in lanes: [MenuBarSection: [MenuBarLayoutItem]],
                                   review: MenuBarPositionReview? = nil) -> [MenuBarLayoutItem] {
        HangulLayoutConverter.found(text) { found($0, in: lanes, review: review) }
    }

    @MainActor private static func found(_ text: String, in lanes: [MenuBarSection: [MenuBarLayoutItem]],
                                         review: MenuBarPositionReview?) -> [MenuBarLayoutItem] {
        let korean = PaletteAppNames.isKorean(text)
        let fold: (String) -> String = { $0.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil) }
        let words = fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let hits = order(lanes).filter { entry in
            let section: String
            switch entry.section {
            case .shown: section = "shown 표시"
            case .hidden: section = "hidden 숨김"
            case .alwaysHidden: section = "always hidden 항상 숨김"
            }
            let position = review?.positions[entry.id]
            let fields = [entry.item.displayName, entry.item.baseName, entry.item.layoutOwnerName,
                          entry.item.ownerName, section, position?.label ?? "", position?.state.searchTerms ?? ""]
                + (korean ? PaletteApplications.others(named: entry.item.ownerName) : [])
            let haystack = fold(fields.joined(separator: " "))
            return words.allSatisfy { haystack.contains($0) }
        }
        let first = words[0]
        let leading = hits.filter { entry in
            fold(entry.item.displayName).hasPrefix(first) || fold(entry.item.ownerName).hasPrefix(first)
        }
        let ids = Set(leading.map(\.id))
        return leading + hits.filter { !ids.contains($0.id) }
    }

    /// Ordinals can be reused by a different item in the same process.
    /// Keep neither the keyboard cursor nor selection on a new target.
    static func retained(_ id: String, from previous: [MenuBarLayoutItem], to current: [MenuBarLayoutItem]) -> Bool {
        guard let before = previous.first(where: { $0.id == id })?.item,
              let after = current.first(where: { $0.id == id })?.item,
              before.process == after.process, before.scanComplete, after.scanComplete,
              before.axIdentifier == after.axIdentifier, before.identifierIsUnique == after.identifierIsUnique else { return false }
        if let stable = before.stableKey { return stable == after.stableKey }
        return after.stableKey == nil && before.siblings == after.siblings && before.baseName == after.baseName
    }

    /// Left to right, as in the menu bar and the map.
    static func order(_ lanes: [MenuBarSection: [MenuBarLayoutItem]]) -> [MenuBarLayoutItem] {
        MenuBarMap.order.flatMap { lanes[$0] ?? [] }
    }

    /// Where the cursor is when the map gets the keyboard: where it was,
    /// else the selected icon, else the bar's right end (shown first, as
    /// in the menu bar).
    static func landing(cursor: String?, selected: String?, in lanes: [MenuBarSection: [MenuBarLayoutItem]]) -> String? {
        let ids = order(lanes).map(\.id)
        if let cursor, ids.contains(cursor) { return cursor }
        if let selected, ids.contains(selected) { return selected }
        return ids.last
    }

    /// A refresh may remove the cursor's icon while the map keeps focus.
    /// Never select a vanished ID or activate a different icon as a fallback.
    static func activation(cursor: String?, selected: String?, in lanes: [MenuBarSection: [MenuBarLayoutItem]]) -> String? {
        let live = landing(cursor: cursor, selected: selected, in: lanes)
        guard cursor != nil || selected != nil else { return live }
        return live == cursor || live == selected ? live : nil
    }

    /// One step, stopping at the ends.
    static func move(_ cursor: String?, selected: String?, step: Step,
                     in lanes: [MenuBarSection: [MenuBarLayoutItem]]) -> String? {
        let ids = order(lanes).map(\.id)
        guard !ids.isEmpty else { return nil }
        switch step {
        case .first: return ids.first
        case .last: return ids.last
        case .left, .right:
            // Not on the bar yet: the first step lands (see `landing`).
            guard let cursor, let index = ids.firstIndex(of: cursor) else {
                return landing(cursor: nil, selected: selected, in: lanes)
            }
            return ids[step == .left ? max(0, index - 1) : min(ids.count - 1, index + 1)]
        }
    }
}
