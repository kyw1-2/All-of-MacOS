import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// AOM 3.4 module kit (docs/design-3.4.0.md b.3–b.7): the shared pieces the
// list + detail pages (Folder Rules, Text Actions, Files, Focus) and every
// other page compose, so a rule editor, a token field, a folder row, a big
// status header and a live log look and behave the same everywhere.
//
//   AOMListDetail          list column · resizable divider · detail · optional inspector
//   AOMListColumn          a list column: header (search/filter), rows, + − footer bar
//   AOMAddRemoveBar        the + − (and ⋯) bar under a list (System Settings, Hazel)
//   AOMInspector           trailing inspector content: titled groups split by hairlines
//   AOMConditionRow        one rule condition: subject pop-ups, value, − +
//   AOMConditionGroupHeader "If [all ▾] of the following are true"
//   AOMTokenField / AOMTokenPill   tokens (extensions, app names, words) as removable pills
//   AOMPathRow             a folder or file: Finder icon, name, path, Choose…, drop target
//   AOMLogRow / AOMLogSection  live activity rows, newest first, with an empty state
//   AOMProgressRow         a determinate task with label, value and Cancel
//   AOMInlineEmpty         a one-line empty state inside a card
//   AOMHUDContent          the content of a floating HUD (mic mute, focus start)
//   AOMIconButton          a 24 pt borderless symbol button with tooltip and label
//   AOMFlowLayout          wraps chips and tokens onto new lines
//   AOMUndo                one-call undo registration with redo
//   aomFocusRing / aomDropTarget   the interaction layer (b.4)

// MARK: - Interaction layer

extension View {
    /// The keyboard focus ring for a custom focusable view, in the system
    /// focus colour, concentric with the view's corners. 7.46: only while the
    /// keyboard drives (`AOMFocusVisibility`) — a click never draws it.
    func aomFocusRing(_ isFocused: Bool, radius: CGFloat = AOMRadius.card) -> some View {
        modifier(AOMFocusRingModifier(isFocused: isFocused, radius: radius))
    }

    /// The drop-target look: an accent wash under a 2 pt accent ring while a
    /// drag hovers over the view (HIG Drag and drop: show whether a
    /// destination can accept the content).
    func aomDropTarget(_ isTargeted: Bool, radius: CGFloat = AOMRadius.card) -> some View {
        overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(AOMColor.dropWash)
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(AOMColor.accent, lineWidth: 2)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .aomAnimation(.quick, value: isTargeted)
    }
}

extension View {
    /// The line between an inspector and the page beside it, where no handle
    /// draws one. 9.10: lists and inspectors stand on the page at its full
    /// height, as in Mail and Notes; they were cards floating beside cards.
    func aomPaneLine(_ edge: Alignment = .leading) -> some View {
        overlay(alignment: edge) { AOMDivider(axis: edge == .top ? .horizontal : .vertical) }
    }
}

/// A borderless symbol button with a 24 pt hit area, a tooltip and a
/// VoiceOver label (HIG Buttons, Toolbars: symbols with `.help`).
struct AOMIconButton: View {
    let symbol: String
    let label: String
    /// Said under the pointer when the name alone does not say enough.
    let hint: String?
    var role: ButtonRole?
    let action: () -> Void

    init(_ symbol: String, label: String, help: String? = nil, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        hint = help
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .font(AOMFont.body.weight(.medium))
                .symbolRenderingMode(.hierarchical)
        }
        .buttonStyle(AOMIconButtonStyle(destructive: role == .destructive))
        .help(hint ?? label)
        .accessibilityLabel(label)
    }
}

/// A menu that looks and presses like an `AOMIconButton`: the rarer commands
/// of a row or a list behind three grey dots. The borderless menu takes the
/// accent, so a column of rows ended in a column of blue circles.
struct AOMIconMenu<Content: View>: View {
    let symbol: String
    let label: String
    let hint: String?
    @ViewBuilder let content: Content

    init(_ symbol: String = "ellipsis", label: String = "More", help: String? = nil, @ViewBuilder content: () -> Content) {
        self.symbol = symbol
        self.label = label
        hint = help
        self.content = content()
    }

    var body: some View {
        Menu { content } label: {
            Image(systemName: symbol)
                .font(AOMFont.body.weight(.medium))
                .symbolRenderingMode(.hierarchical)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(AOMIconButtonStyle(destructive: false))
        .fixedSize()
        .help(hint ?? label)
        .accessibilityLabel(label)
    }
}

/// What a toolbar's button adds besides its usual thing, right beside it.
/// 9.5.2: both were one split button, whose halves VoiceOver called "add" and
/// nothing.
struct AOMToolbarMoreMenu<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) { (self.title, self.content) = (title, content()) }

    var body: some View {
        Menu { content } label: { Label(title, systemImage: "chevron.down") }
            .menuIndicator(.hidden)
            .help(title)
            .accessibilityLabel(title)
    }
}

/// 8.4 (HIG Buttons: a custom button always shows its press): the icon
/// button had a hover wash only; a press now deepens it and dips the button.
private struct AOMIconButtonStyle: ButtonStyle {
    let destructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        AOMIconButtonBody(configuration: configuration, destructive: destructive)
    }
}

private struct AOMIconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let destructive: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let lit = isEnabled && (hovering || configuration.isPressed)
        configuration.label
            .foregroundStyle(destructive ? AOMColor.dangerText : (lit ? AOMColor.text : AOMColor.textSecondary))
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .background(configuration.isPressed ? AOMFill.page(.pressed) : (lit ? AOMColor.rowHover : .clear),
                        in: Circle())
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : AOMDim.off)
            .aomPressDip(configuration.isPressed)
            .onHover { hovering = $0 }
            .aomAnimation(.quick, value: hovering)
    }
}

// MARK: - Capped height

/// As high as its content, and never higher than `height`: a scroll view in it
/// takes no more room than its rows need.
struct AOMCap: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let whole = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? whole.width, height: min(whole.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - Flow layout

/// Lays chips and tokens out left to right and wraps onto new lines.
struct AOMFlowLayout: Layout {
    var spacing: CGFloat = AOMSpace.x1
    var lineSpacing: CGFloat = AOMSpace.x1

    /// One wider than a line gets a line's width, not its own.
    private func size(_ subview: LayoutSubview, in width: CGFloat) -> CGSize {
        let own = subview.sizeThatFits(.unspecified)
        return own.width <= width ? own : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = size(subview, in: width)
            if x > 0, x + size.width > width {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for subview in subviews {
            let size = size(subview, in: bounds.width)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - List + detail + inspector

/// What an inspector that was asked for does when it doesn't fit beside the
/// detail. 7.38: outside the generic type, so a page without an inspector
/// infers `EmptyView` from its default (nested, this depended on it).
enum AOMListDetailNarrowInspector {
    /// Legacy spelling: presents a sheet when a side column won't fit.
    case overlay
    /// Isn't drawn; the page shows the same content in its detail
    /// (`onArrangementChange` says when).
    case inDetail
}

/// The template for rule and editor pages (design-3.4.0 b.3): a list column
/// on the leading side, a resizable hairline, the detail for the selection,
/// and an optional trailing inspector (toggled with a toolbar button or
/// ⌥⌘I). The list width is the caller's `@AppStorage("AOM<Module>ListWidth")`
/// so it survives relaunch.
///
///     AOMListDetail(listWidth: $listWidth, showsInspector: $inspector) {
///         AOMListColumn(…) { List(selection: $selection) { … } }
///     } detail: {
///         RuleDetail(rule)
///     } inspector: {
///         AOMInspector { AOMInspectorSection("Preview") { … } }
///     }
///
/// Workbench 2 (D02–D04): plain columns, as Folder Rules has drawn them since
/// 3.4.0 (the system `.inspector` inset and blurred the first row under a
/// page header). The page measures the width it has; the list is drawn at
/// the stored width only while the detail keeps `detailMinimum`, and the
/// inspector sits beside the detail only while all three fit (with 20 pt of
/// hysteresis). In compact mode, `.aomListDetailSelection(_:)` connects the
/// page's selection to drill-in navigation without mutating it on Back.
/// An inspector that doesn't fit beside the detail can open as a sheet.
struct AOMListDetail<ListContent: View, Detail: View, InspectorContent: View>: View {
    typealias NarrowInspector = AOMListDetailNarrowInspector

    @Binding var listWidth: Double
    /// What the list may be dragged to, and what it is until it has been.
    var listRange: ClosedRange<Double>
    var listIdeal: Double
    /// The list card's distance from the page's leading edge.
    var listInset: CGFloat
    var showsInspector: Binding<Bool>?
    var narrowInspector: NarrowInspector
    var onArrangementChange: ((AOMWorkbenchArrangement) -> Void)?
    @ViewBuilder var list: ListContent
    @ViewBuilder var detail: Detail
    @ViewBuilder var inspector: InspectorContent
    @Environment(\.displayScale) private var displayScale
    @Environment(\.aomPageTab) private var pageTab
    @State private var arrangement: AOMWorkbenchArrangement = .listDetail
    @State private var didMeasure = false
    @State private var drillIn = AOMDrillInNavigation()
    @State private var inspectorWidth = Double(AOMSize.inspectorIdeal)
    @State private var listFocusToken = 0
    @FocusState private var backFocused: Bool
    private var selectionID: AnyHashable?
    private var tracksSelection = false

    private static var inspectorRange: ClosedRange<Double> {
        Double(AOMSize.inspectorWidth.lowerBound)...Double(AOMSize.inspectorWidth.upperBound)
    }

    init(listWidth: Binding<Double>, listRange: ClosedRange<Double> = AOMSize.moduleListRange,
         listIdeal: Double = AOMSize.moduleListIdeal,
         listInset: CGFloat = AOMSpace.x3, showsInspector: Binding<Bool>? = nil,
         narrowInspector: AOMListDetailNarrowInspector = .overlay,
         onArrangementChange: ((AOMWorkbenchArrangement) -> Void)? = nil,
         @ViewBuilder list: () -> ListContent,
         @ViewBuilder detail: () -> Detail,
         @ViewBuilder inspector: () -> InspectorContent = { EmptyView() }) {
        self._listWidth = listWidth
        self.listRange = listRange
        self.listIdeal = listIdeal
        self.listInset = listInset
        self.showsInspector = showsInspector
        self.narrowInspector = narrowInspector
        self.onArrangementChange = onArrangementChange
        self.list = list()
        self.detail = detail()
        self.inspector = inspector()
    }

    private var inspectorRequested: Bool { showsInspector?.wrappedValue ?? false }

    /// The ID of the item whose detail the page is drawing. Keep it bound to
    /// the native list's selection; Back changes navigation, not selection.
    func aomListDetailSelection<ID: Hashable>(_ id: ID?) -> Self {
        var view = self
        view.selectionID = id.map(AnyHashable.init)
        view.tracksSelection = true
        return view
    }

    var body: some View {
        if let pageTab {
            AOMStoredInspectorWidth(moduleID: AOMModule(tab: pageTab)?.id ?? pageTab.id) { width in
                workspace(inspectorWidth: width)
            }
        } else {
            workspace(inspectorWidth: $inspectorWidth)
        }
    }

    private func workspace(inspectorWidth: Binding<Double>) -> some View {
        GeometryReader { proxy in
            let available = proxy.size.width
            let divider = AOMResizeDivider.layoutWidth(displayScale: displayScale)
            let listShown = AOMPaneWidth.effective(stored: listWidth, range: listRange,
                                                   fallback: listIdeal, available: available,
                                                   reserved: AOMSize.detailMinimum + divider + inspectorRoom(available: available, divider: divider))
            let resolved = AOMWorkbenchArrangement.resolve(
                available: available, listMinimum: CGFloat(listRange.lowerBound),
                detailMinimum: AOMSize.detailMinimum, inspectorMinimum: AOMSize.inspectorWidth.lowerBound,
                inspectorRequested: inspectorRequested, current: arrangement, list: listShown, dividers: divider)
            let compact = resolved == .drillIn
            let compactDetail = compact && (drillIn.showsDetail || (didMeasure && arrangement != .drillIn && selectionID != nil))
            let room = AOMWorkbenchPolicy.inspectorRoom(available: available, list: listShown,
                                                         detailMinimum: AOMSize.detailMinimum, dividerWidth: divider)
            let inspectorShown = AOMPaneWidth.effective(stored: inspectorWidth.wrappedValue, range: Self.inspectorRange,
                                                        fallback: Double(AOMSize.inspectorIdeal), available: room, reserved: 0)
            let showSheet = narrowInspector == .overlay && !resolved.showsInspectorBeside && (!compact || compactDetail)
            panes(available: available, divider: divider, listShown: listShown, resolved: resolved,
                  compactDetail: compactDetail, inspectorWidth: inspectorWidth, inspectorShown: inspectorShown,
                  inspectorRoom: room, showSheet: showSheet)
                .onChange(of: resolved, initial: true) { _, next in
                    if didMeasure && next == .drillIn && arrangement != .drillIn && selectionID != nil {
                        drillIn.openDetail()
                    }
                    if !didMeasure || next != arrangement { onArrangementChange?(next) }
                    arrangement = next
                    didMeasure = true
                }
                .onChange(of: selectionID) { _, id in
                    if compact { drillIn.selectionChanged(hasSelection: id != nil) }
                }
                .onChange(of: compactDetail) { _, shown in
                    if shown {
                        listFocusToken = 0
                        backFocused = true
                    }
                }
        }
    }

    /// A wide list that nobody has dragged leaves the inspector its place, where
    /// the window has one. A width someone chose stands, as before.
    private func inspectorRoom(available: CGFloat, divider: CGFloat) -> CGFloat {
        guard inspectorRequested, listWidth == listIdeal, listIdeal > AOMSize.moduleListRange.upperBound else { return 0 }
        let room = AOMSize.inspectorWidth.lowerBound + AOMWorkbenchPolicy.hysteresis + divider
        return available - AOMSize.detailMinimum - divider - room >= CGFloat(listRange.lowerBound) ? room : 0
    }

    private func panes(available: CGFloat, divider: CGFloat, listShown: CGFloat, resolved: AOMWorkbenchArrangement,
                       compactDetail: Bool, inspectorWidth: Binding<Double>, inspectorShown: CGFloat,
                       inspectorRoom: CGFloat, showSheet: Bool) -> some View {
        let compact = resolved == .drillIn
        let listVisible = !compactDetail
        let detailVisible = !compact || compactDetail
        let showBeside = inspectorRequested && resolved.showsInspectorBeside
        let detailWidth = max(0, compact ? available : available - listShown - divider - (showBeside ? inspectorShown + divider : 0))

        // Both scroll hosts keep the same identity. The hidden pane retains its
        // content width and is excluded from layout, interaction and VoiceOver.
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                list.frame(maxHeight: .infinity)
                    .background(AOMFocusFirstControl(token: listFocusToken, target: .list))
                if compact && (!tracksSelection || selectionID != nil) {
                    Button(tracksSelection ? "Open Selected" : "Show Detail") { drillIn.openDetail() }
                        .padding(AOMSpace.x2)
                }
            }
            .onKeyPress(.return) {
                guard compact, listVisible, tracksSelection, selectionID != nil else { return .ignored }
                drillIn.openDetail()
                return .handled
            }
            .padding(.leading, compact ? 0 : listInset)
            .frame(width: compact ? available : listShown)
            .frame(width: listVisible ? (compact ? available : listShown) : 0)
            .opacity(listVisible ? 1 : 0)
            .disabled(!listVisible)
            .allowsHitTesting(listVisible)
            .accessibilityHidden(!listVisible)

            if !compact {
                AOMResizeDivider(width: $listWidth, range: listRange, paneEdge: .leading,
                                 displayed: listShown, maximum: available - AOMSize.detailMinimum - divider)
            }

            VStack(spacing: 0) {
                if compactDetail {
                    HStack {
                        Button {
                            goBack()
                        } label: {
                            Label("Back to List", systemImage: "chevron.left")
                        }
                        .focused($backFocused)
                        .keyboardShortcut(inspectorRequested && showSheet ? nil : SwiftUI.KeyboardShortcut(.escape, modifiers: []))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, AOMSpace.x3)
                    .frame(minHeight: AOMSize.rowStandard)
                    AOMDivider()
                }
                detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: detailWidth)
            .frame(width: detailVisible ? detailWidth : 0)
            .opacity(detailVisible ? 1 : 0)
            .disabled(!detailVisible)
            .allowsHitTesting(detailVisible)
            .accessibilityHidden(!detailVisible)
            .aomSheet(isPresented: Binding(get: { showSheet && inspectorRequested }, set: { open in
                // Don't turn the inspector preference off when a resize docks it.
                if !open && showSheet { showsInspector?.wrappedValue = false }
            })) {
                VStack(spacing: 0) {
                    HStack {
                        Text("Inspector").font(AOMFont.section).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button("Done") { showsInspector?.wrappedValue = false }
                            .keyboardShortcut(.cancelAction)
                    }
                    .padding(AOMSpace.x3)
                    AOMDivider()
                    inspector
                }
                .frame(width: AOMSize.inspectorWidth.upperBound, height: AOMSize.inspectorWidth.upperBound)
                .background(AOMColor.canvas)
                .environment(\.aomOpaqueContent, true)
            }

            if showBeside {
                AOMResizeDivider(width: inspectorWidth, range: Self.inspectorRange, paneEdge: .trailing,
                                 displayed: inspectorShown, maximum: inspectorRoom)
                inspector
                    .aomWindowPart(.inspector)
                    .frame(width: inspectorShown)
                    .frame(maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Inspector")
            }
        }
        .frame(width: available)
        .clipped()
    }

    private func goBack() {
        drillIn.goBack()
        listFocusToken = drillIn.returnCount
    }
}

/// A list column: an optional header (search field, scope bar), the rows
/// (usually a `List` with selection, which brings type-to-select, arrow keys
/// and the system selection), and the + − footer.
struct AOMListColumn<Header: View, Rows: View, Footer: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var rows: Rows
    @ViewBuilder var footer: Footer

    init(@ViewBuilder header: () -> Header = { EmptyView() },
         @ViewBuilder rows: () -> Rows,
         @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.header = header()
        self.rows = rows()
        self.footer = footer()
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, AOMSpace.x3)
                .padding(.top, AOMSpace.x3)
                .padding(.bottom, AOMSpace.x2)
            rows
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .frame(maxHeight: .infinity)
    }
}

/// The + − bar under a list (System Settings, Hazel, Mail rules): Add, Remove
/// (disabled with nothing selected) and an optional ⋯ pull-down for the
/// rarer commands (Duplicate, Import…). Each one has a tooltip.
struct AOMAddRemoveBar<More: View>: View {
    var addLabel: String
    var add: () -> Void
    var removeLabel: String
    var remove: (() -> Void)?
    /// Something else for what is chosen, beside −.
    var beside: AOMActionsButton?
    @ViewBuilder var more: More

    init(addLabel: String = "Add", add: @escaping () -> Void,
         removeLabel: String = "Remove", remove: (() -> Void)?, beside: AOMActionsButton? = nil,
         @ViewBuilder more: () -> More = { EmptyView() }) {
        self.addLabel = addLabel
        self.add = add
        self.removeLabel = removeLabel
        self.remove = remove
        self.beside = beside
        self.more = more()
    }

    var body: some View {
        VStack(spacing: 0) {
            AOMDivider()
            HStack(spacing: AOMSpace.x0_5) {
                // 9.14: the button that starts something says what, on every list.
                Button(addLabel, systemImage: "plus", action: add)
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(AOMSoftButtonStyle())
                    .fixedSize()
                    .help(addLabel)
                AOMIconButton("minus", label: removeLabel) { remove?() }
                    .disabled(remove == nil)
                if let beside { beside.disabled(remove == nil) }
                if !(More.self == EmptyView.self) {
                    AOMIconMenu { more }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.x1)
            .padding(.vertical, AOMSpace.x0_5)
        }
    }
}

/// Inspector content (Xcode, Shortcuts, Keynote): no cards, titled groups
/// split by hairlines, 12 pt padding, controls at small size.
struct AOMInspector<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
    }
}

/// One group in an `AOMInspector`.
struct AOMInspectorSection<Content: View>: View {
    let title: String
    var showsDivider = true
    @ViewBuilder var content: Content

    init(_ title: String, showsDivider: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.showsDivider = showsDivider
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text(title)
                .aomText(AOMFont.headline, AOMColor.text)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { if showsDivider { AOMDivider() } }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Rule builder

/// How the conditions of a group combine.
enum AOMConditionMatch: String, CaseIterable, Identifiable, Codable {
    case all, any, none
    /// The word inside "If [all] of the following are true".
    var title: String {
        switch self {
        case .all: return "all"
        case .any: return "any"
        case .none: return "none"
        }
    }
}

/// "If [all ▾] of the following are true": the sentence that heads a rule's
/// conditions (Hazel, Mail rules, Finder smart folders).
struct AOMConditionGroupHeader: View {
    @Binding var match: AOMConditionMatch
    var prefix = "If"
    var suffix = "of the following are true"
    var depth = 0

    var body: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Text(prefix)
            AOMPopUp(prefix, selection: $match, AOMConditionMatch.allCases) { Text($0.title).tag($0) }
            .labelsHidden()
            .fixedSize()
            Text(suffix)
            Spacer(minLength: 0)
        }
        .aomText(AOMFont.body, AOMColor.text)
        .padding(.leading, AOMSpace.rowInset + CGFloat(depth) * AOMSpace.x5)
        .padding(.trailing, AOMSpace.rowInset)
        .frame(minHeight: AOMSize.rowStandard)
        .accessibilityElement(children: .contain)
    }
}

/// One condition or action row of a rule (Hazel's editor): the subject
/// pop-ups (attribute, operator) at their natural width, the value filling
/// the rest, then − and +. 30 pt, a hairline above, indented per nesting
/// level. Remove is disabled for the last row instead of hidden, so rows
/// never jump.
struct AOMConditionRow<Subject: View, Value: View>: View {
    /// For rows whose order means something.
    var handle: AOMReorderHandle?
    var depth = 0
    var canRemove = true
    var showsDivider = true
    var addLabel = "Add Condition"
    var removeLabel = "Remove Condition"
    let add: () -> Void
    let remove: () -> Void
    @ViewBuilder var subject: Subject
    @ViewBuilder var value: Value

    init(handle: AOMReorderHandle? = nil, depth: Int = 0, canRemove: Bool = true, showsDivider: Bool = true,
         addLabel: String = "Add Condition", removeLabel: String = "Remove Condition",
         add: @escaping () -> Void, remove: @escaping () -> Void,
         @ViewBuilder subject: () -> Subject, @ViewBuilder value: () -> Value) {
        self.handle = handle
        self.depth = depth
        self.canRemove = canRemove
        self.showsDivider = showsDivider
        self.addLabel = addLabel
        self.removeLabel = removeLabel
        self.add = add
        self.remove = remove
        self.subject = subject()
        self.value = value()
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if let handle { handle }
            subject
                .labelsHidden()
                .fixedSize()
            value
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                AOMIconButton("minus.circle", label: removeLabel, action: remove)
                    .disabled(!canRemove)
                AOMIconButton("plus.circle", label: addLabel, action: add)
            }
        }
        .padding(.leading, AOMSpace.rowInset + CGFloat(depth) * AOMSpace.x5)
        .padding(.trailing, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowStandard)
        .overlay(alignment: .top) {
            if showsDivider { AOMRowDivider(inset: AOMSpace.rowInset + CGFloat(depth) * AOMSpace.x5) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Tokens

/// One token: a capsule with its label and a remove button (×). Context menu:
/// Copy and Remove (HIG Token fields: add value with a context menu).
struct AOMTokenPill: View {
    let text: String
    var symbol: String?
    var tint: Color?
    var onRemove: (() -> Void)?
    @Environment(\.aomContrast) private var contrast
    @State private var hoveringRemove = false

    init(_ text: String, symbol: String? = nil, tint: Color? = nil, onRemove: (() -> Void)? = nil) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
        self.onRemove = onRemove
    }

    var body: some View {
        let fill = tint ?? AOMColor.accent
        HStack(spacing: AOMSpace.x1) {
            if let symbol {
                Image(systemName: symbol).imageScale(.small).accessibilityHidden(true)
            }
            Text(text).lineLimit(1).truncationMode(.middle)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                        .font(AOMFont.callout.weight(.semibold))
                        .opacity(hoveringRemove ? 1 : AOMDim.behind)
                        .frame(width: AOMIcon.dot * 2 + AOMSpace.x0_5, height: AOMIcon.dot * 2 + AOMSpace.x0_5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringRemove = $0 }
                .help("Remove \(text)")
                .accessibilityLabel("Remove \(text)")
            }
        }
        .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
        .padding(.leading, AOMSpace.x2)
        .padding(.trailing, onRemove == nil ? AOMSpace.x2 : AOMSpace.x1)
        .frame(height: AOMSize.tokenHeight)
        .background(fill.opacity(contrast == .increased ? 0.28 : 0.16), in: Capsule())
        .overlay { if contrast == .increased { Capsule().aomInnerLine(fill) } }
        .fixedSize()
        .contextMenu {
            Button("Copy") {
                AOMPlainText.write(text)
            }
            if let onRemove { Button("Remove", role: .destructive, action: onRemove) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
    }
}

/// A token field (Mail's address field, Finder tags): existing tokens as
/// pills, then a plain text field. Return, Tab, a comma or a click in another
/// field turns the typed text into a token; Delete in an empty field removes
/// the last token. `normalize` cleans or rejects a token (return nil to
/// reject), so a module can lower-case extensions or check app names; what it
/// rejects stays in the field. Suggestions show in a trailing pull-down.
struct AOMTokenField: View {
    @Binding var tokens: [String]
    var placeholder: String
    var suggestions: [String] = []
    var symbol: ((String) -> String?)?
    var normalize: ((String) -> String?)?
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.aomContrast) private var contrast

    init(tokens: Binding<[String]>, placeholder: String, suggestions: [String] = [],
         symbol: ((String) -> String?)? = nil, normalize: ((String) -> String?)? = nil) {
        self._tokens = tokens
        self.placeholder = placeholder
        self.suggestions = suggestions
        self.symbol = symbol
        self.normalize = normalize
    }

    private var openSuggestions: [String] {
        let typed = draft.trimmingCharacters(in: .whitespaces).lowercased()
        return suggestions.filter { candidate in
            !tokens.contains(candidate) && (typed.isEmpty || candidate.lowercased().contains(typed))
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        HStack(alignment: .top, spacing: AOMSpace.x1) {
            AOMFlowLayout(spacing: AOMSpace.x1, lineSpacing: AOMSpace.x1) {
                ForEach(tokens, id: \.self) { token in
                    AOMTokenPill(token, symbol: symbol?(token)) { remove(token) }
                }
                TextField(tokens.isEmpty ? placeholder : "", text: $draft)
                    .textFieldStyle(.plain).focusEffectDisabled()
                    .font(AOMFont.body)
                    .focused($focused)
                    .frame(minWidth: 96)
                    .frame(height: AOMSize.tokenHeight)
                    .onSubmit(commit)
                    // 9.3.1: a word typed without Return looked entered and was
                    // lost, in a folder rule's condition for one.
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                    .onChange(of: draft) { _, value in
                        if value.contains(",") { commit() }
                    }
                    .onKeyPress(.delete) {
                        guard draft.isEmpty, let last = tokens.last else { return .ignored }
                        remove(last)
                        return .handled
                    }
                    .accessibilityLabel(placeholder)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !openSuggestions.isEmpty {
                Menu {
                    ForEach(openSuggestions.prefix(20), id: \.self) { suggestion in
                        // In place of what was typed to find it.
                        Button(suggestion) { draft = ""; take(suggestion) }
                    }
                } label: {
                    Image(systemName: "chevron.down.circle")
                        .foregroundStyle(AOMColor.textSecondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(height: AOMSize.tokenHeight)
                .help("Suggestions")
                .accessibilityLabel("Suggestions")
            }
        }
        .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
        .padding(.vertical, AOMSpace.x0_5 + 1)
        .frame(minHeight: AOMSize.tokenFieldMinHeight)
        .background(AOMColor.field, in: shape)
        .overlay {
            shape.strokeBorder(focused ? AOMColor.focusRing
                                       : (contrast == .increased ? AOMColor.strongLine : AOMColor.hairline),
                               lineWidth: focused ? 2 : (contrast == .increased ? 1 : 0.5))
        }
        // Clicks on the empty part of the well focus the text field; tokens
        // and the field itself keep their own clicks.
        .background { shape.fill(Color.clear).contentShape(shape).onTapGesture { focused = true } }
        .accessibilityElement(children: .contain)
    }

    private func commit() {
        if !draft.isEmpty { draft = take(draft) }
    }

    /// What can't be a token comes back.
    @discardableResult
    private func take(_ typed: String) -> String {
        let made = Self.taking(typed, into: tokens, normalize: normalize)
        if made.tokens != tokens { tokens = made.tokens }
        return made.left
    }

    /// Pure: `tokens` with what was typed, and what of it can't be one.
    static func taking(_ typed: String, into tokens: [String], normalize: ((String) -> String?)?) -> (tokens: [String], left: String) {
        var made = tokens, refused: [String] = []
        for part in typed.split(separator: ",") {
            let raw = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let cleaned: String?
            if let normalize { cleaned = normalize(raw) } else { cleaned = raw }
            let token = cleaned?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if token.isEmpty { refused.append(raw) } else if !made.contains(token) { made.append(token) }
        }
        return (made, refused.joined(separator: " "))
    }

    private func remove(_ token: String) {
        tokens.removeAll { $0 == token }
    }
}

// MARK: - Live log

/// One entry of a module's live log.
struct AOMLogEntry: Identifiable, Equatable {
    let id: UUID
    let date: Date
    var tone: AOMTone
    var message: String
    var detail: String?
    /// The file, app or rule it came from ("Invoice.pdf", "Safari").
    var source: String?

    init(id: UUID = UUID(), date: Date = Date(), tone: AOMTone = .success, message: String,
         detail: String? = nil, source: String? = nil) {
        self.id = id
        self.date = date
        self.tone = tone
        self.message = message
        self.detail = detail
        self.source = source
    }
}

/// One live log row (Console, Hazel's log, Xcode's report navigator): tone
/// glyph, time stamp in monospaced digits, the message in Body, an optional
/// detail line and source, and one trailing action (Undo, Show in Finder).
struct AOMLogRow<Trailing: View>: View {
    let entry: AOMLogEntry
    let now: Date
    let trailing: Trailing

    init(_ entry: AOMLogEntry, now: Date, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.entry = entry
        self.now = now
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: entry.tone.symbol)
                .imageScale(.small)
                .foregroundStyle(entry.tone.color)
                .frame(width: AOMIcon.row)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.message)
                    .aomText(AOMFont.body, AOMColor.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = entry.detail, !detail.isEmpty {
                    Text(detail)
                        .aomText(AOMFont.callout, entry.tone == .danger ? AOMColor.dangerText : AOMColor.textGuide)
                        .lineLimit(2)
                        // A failure's reason is often longer (9.3.1).
                        .help(detail)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            if let source = entry.source {
                Text(source)
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 160, alignment: .trailing)
            }
            Text(AOMRelativeTime.string(entry.date, now: now))
                .aomText(AOMFont.timestamp, AOMColor.textGuide)
                .lineLimit(1)
                .help(entry.date.aomStampSeconds)
            trailing
                .controlSize(.small)
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.rowPadding)
        .frame(minHeight: AOMSize.logRow)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        .contextMenu {
            Button("Copy") {
                AOMPlainText.write([entry.message, entry.detail, entry.source].compactMap { $0 }
                    .joined(separator: " — "))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A titled card of live log rows, newest first: at most `limit` rows with
/// Show All, a Clear button, and the inline empty state while there is none.
/// New rows slide in from the top (a crossfade under Reduce Motion).
struct AOMLogSection<Trailing: View>: View {
    let title: String
    let entries: [AOMLogEntry]
    var limit = 6
    var emptySymbol = "list.bullet.rectangle"
    var emptyMessage = "Nothing has happened yet."
    var clear: (() -> Void)?
    let trailing: (AOMLogEntry) -> Trailing
    @State private var showsAll = false
    @Environment(\.aomReduceMotion) private var reduceMotion

    init(_ title: String, entries: [AOMLogEntry], limit: Int = 6, emptySymbol: String = "list.bullet.rectangle",
         emptyMessage: String = "Nothing has happened yet.", clear: (() -> Void)? = nil,
         @ViewBuilder trailing: @escaping (AOMLogEntry) -> Trailing = { _ in EmptyView() }) {
        self.title = title
        self.entries = entries
        self.limit = limit
        self.emptySymbol = emptySymbol
        self.emptyMessage = emptyMessage
        self.clear = clear
        self.trailing = trailing
    }

    var body: some View {
        let visible = showsAll ? entries : Array(entries.prefix(limit))
        AOMSection(title, detail: entries.isEmpty ? nil : "\(entries.count)") {
            HStack(spacing: AOMSpace.x1) {
                if entries.count > limit {
                    AOMCardLink(showsAll ? "Show Less" : "Show All", symbol: showsAll ? "chevron.up" : "chevron.down") {
                        withAnimation(AOMMotion.standard) { showsAll.toggle() }
                    }
                }
                if let clear, !entries.isEmpty {
                    AOMCardLink("Clear", symbol: nil, action: clear)
                }
            }
        } content: {
            if entries.isEmpty {
                AOMInlineEmpty(symbol: emptySymbol, message: emptyMessage)
            } else {
                // One clock for all of them (9.2); every row had its own.
                AOMPageTimeline(every: 30) { context in
                    VStack(spacing: 0) {
                        ForEach(visible) { entry in
                            AOMLogRow(entry, now: context.date) { trailing(entry) }
                                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .aomAnimation(.standard, value: entries.first?.id)
    }
}

// MARK: - Progress and empty states

/// A task in progress (HIG Progress indicators: determinate when the amount
/// is known): label, a bar, "3 of 12" and Cancel. `progress` nil shows the
/// indeterminate bar.
struct AOMProgressRow: View {
    let title: String
    var progress: Double?
    var detail: String?
    var cancel: (() -> Void)?
    var showsDivider = true

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text).lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                if let detail {
                    Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).monospacedDigit().lineLimit(1)
                }
                if let cancel {
                    Button("Cancel", action: cancel).controlSize(.small)
                }
            }
            if let progress {
                ProgressView(value: min(1, max(0, progress)))
                    .progressViewStyle(.linear)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .top) { if showsDivider { AOMRowDivider() } }
        .accessibilityElement(children: .combine)
    }
}

/// A one-line empty state inside a card (design-3.4.0 b.5): a hierarchical
/// glyph in the rows' 16 pt symbol column, so the sentence starts on the row
/// label line, one sentence in Body medium secondary and at most one regular
/// button, in a 40 pt row. A whole empty page uses `AOMEmptyState` instead.
struct AOMInlineEmpty: View {
    let symbol: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    init(symbol: String, message: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: symbol)
                .font(AOMFont.body)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textTertiary)
                .frame(width: AOMIcon.row)
                .accessibilityHidden(true)
            Text(message)
                .aomText(AOMFont.headline, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: AOMSpace.x2)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .controlSize(.regular)
                    .fixedSize()
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tips

// MARK: - HUD

/// The content of a floating HUD (HIG Panels, HUD-style: small, brief, one
/// colour for state): a 40 pt glyph, the state in Headline and an optional
/// detail or level. Host it in a non-activating panel with
/// `.aomFloatingSurface(.hud)`; it never takes focus.
struct AOMHUDContent: View {
    let symbol: String
    let title: String
    var detail: String?
    var tone: AOMTone?
    var level: Double?

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            // The state's symbol in the state's colour, as macOS's own HUDs
            // draw theirs.
            AOMTitleMark(symbol, font: .system(size: AOMIcon.empty, weight: .medium), color: tone?.color ?? AOMColor.text)
                .frame(height: AOMIcon.hudGlyph)
            Text(title)
                .aomText(AOMFont.headline, AOMColor.text)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            if let level {
                ProgressView(value: min(1, max(0, level)))
                    .progressViewStyle(.linear)
                    .frame(width: AOMSize.quickActionMin)
            }
        }
        .padding(.horizontal, AOMSpace.x6)
        .padding(.vertical, AOMSpace.x4)
        .frame(minWidth: AOMSize.quickActionMin + AOMSpace.x8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Undo

/// One-call undo with redo (HIG Undo and redo: name the action, let people
/// undo several times). Uses the window's undo manager from
/// `@Environment(\.undoManager)`, so Edit › Undo “Hide Tile” and ⌘Z work.
@MainActor
enum AOMUndo {
    /// One change that can be taken back.
    @MainActor
    final class Change {
        fileprivate let name: String
        fileprivate weak var undoManager: UndoManager?
        fileprivate let revert: @MainActor () -> Void
        fileprivate(set) var isUndone = false

        fileprivate init(name: String, undoManager: UndoManager?, revert: @escaping @MainActor () -> Void) {
            self.name = name
            self.undoManager = undoManager
            self.revert = revert
        }

        /// For an Undo that is offered beside the change: takes back this one,
        /// once. `UndoManager.undo` takes back the last, which is another as
        /// soon as something was typed in the window's search field (9.3.1).
        func undo() {
            guard !isUndone else { return }
            if let undoManager, AOMUndo.latest === self, undoManager.undoActionName == name {
                undoManager.undo()
            } else {
                undoManager?.removeAllActions(withTarget: self)
                isUndone = true
                revert()
            }
        }
    }

    private static weak var latest: Change?

    /// Runs `perform`, then registers `revert` under `name` ("Hide Tile").
    /// Undo runs `revert` and registers `perform` as the redo, and so on.
    static func perform(_ name: String, undoManager: UndoManager?,
                        perform: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) {
        _ = change(name, undoManager: undoManager, perform: perform, revert: revert)
    }

    /// The same, for a caller that offers an Undo of its own.
    static func change(_ name: String, undoManager: UndoManager?,
                       perform: @escaping @MainActor () -> Void, revert: @escaping @MainActor () -> Void) -> Change {
        perform()
        let change = Change(name: name, undoManager: undoManager, revert: revert)
        register(change, undo: revert, redo: perform)
        return change
    }

    private static func register(_ change: Change, undo: @escaping @MainActor () -> Void, redo: @escaping @MainActor () -> Void) {
        guard let undoManager = change.undoManager else { return }
        latest = change
        // The undo manager doesn't keep its target, so this closure keeps the
        // change; and it must not keep the undo manager, which keeps it: a closed
        // window's undo manager, with all its changes hold, was never let go (9.3.1).
        undoManager.registerUndo(withTarget: change) { _ in
            MainActor.assumeIsolated {
                undo()
                change.isUndone.toggle()
                register(change, undo: redo, redo: undo)
            }
        }
        undoManager.setActionName(change.name)
    }
}

// MARK: - Search tokens
