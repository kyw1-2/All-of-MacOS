import AOMCore
import SwiftUI

// 9.10: Control Center's modules in the main window. One thing is one wide
// capsule: its symbol on a disc, its name, and how it stands now. The whole of
// it is pressed, never a small switch at the end of a long line, and what is on
// is lit. Rows with a line between each made a page look ruled.

/// What a module is drawn on: the panes' own see-through white, brighter while
/// it is on. Solid with Reduce Transparency and Increase Contrast.
struct AOMModuleFill: View {
    var lit = false
    var active = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast
    @Environment(\.aomReduceTransparency) private var reduceTransparency

    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: AOMSize.module / 2, style: .continuous) }

    var body: some View {
        let solid = contrast == .increased || reduceTransparency
        Self.shape.fill(AOMColor.module(scheme, lit: lit, active: active, solid: solid))
            .overlay {
                if contrast == .increased {
                    Self.shape.aomInnerLine(AOMColor.strongLine)
                }
            }
    }
}

/// The disc a symbol sits on: in the accent while it is on.
struct AOMModuleDisc: View {
    let symbol: String
    var lit = false
    var tint: Color?
    var isBusy = false
    var size = AOMSize.moduleDisc
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(AOMFont.section)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(lit ? AOMColor.onAccent(AOMColor.accent) : tint ?? AOMColor.text)
            }
        }
        .frame(width: size, height: size)
        .background(lit ? AOMColor.accent : AOMColor.controlFill(scheme), in: Circle())
        .accessibilityHidden(true)
    }
}

/// A module's inside: the disc, the name over one or two lines, and room at the end.
struct AOMModuleFace<End: View>: View {
    let title: String
    var detail: String?
    let symbol: String
    var lit = false
    var tint: Color?
    var isBusy = false
    /// Nil: the guide's grey at rest, and the text's own ink on a lit capsule,
    /// where the grey falls to 3:1 in Dark.
    var detailInk: Color?
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            AOMModuleDisc(symbol: symbol, lit: lit, tint: tint, isBusy: isBusy)
            VStack(alignment: .leading, spacing: 1) {
                // A hyphenated name breaks at its space: "Dock / Auto-Hide".
                Text(guide: title.replacingOccurrences(of: "-", with: "\u{2011}")).aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(guide: detail).aomText(AOMFont.callout, detailInk ?? (lit ? AOMColor.text : AOMColor.textGuide))
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            end
        }
        .padding(.leading, (AOMSize.module - AOMSize.moduleDisc) / 2)
        .padding(.trailing, AOMSpace.x4)
        .padding(.vertical, AOMSpace.x2)
        .frame(maxWidth: .infinity, minHeight: AOMSize.module, maxHeight: .infinity, alignment: .leading)
    }
}

extension AOMModuleFace where End == EmptyView {
    init(title: String, detail: String? = nil, symbol: String, lit: Bool = false, tint: Color? = nil, isBusy: Bool = false,
         detailInk: Color? = nil) {
        self.init(title: title, detail: detail, symbol: symbol, lit: lit, tint: tint, isBusy: isBusy, detailInk: detailInk) { EmptyView() }
    }
}

/// 9.12: what a page is opened for, as large as two lines of the modules that
/// stand beside it, its symbol on the page's one disc in the accent. Eight
/// capsules of one size said that all eight matter as much.
struct AOMLeadModule<Accessory: View>: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void
    /// Beside the button, in its upper corner: a press on it is its own.
    @ViewBuilder var accessory: Accessory

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Image(systemName: symbol)
                    .font(AOMFont.hero.weight(.medium)).imageScale(.small)
                    .foregroundStyle(AOMColor.onAccent(AOMColor.accent))
                    .frame(width: AOMSize.leadDisc, height: AOMSize.leadDisc)
                    .background(AOMColor.accent, in: Circle())
                    .accessibilityHidden(true)
                Spacer(minLength: AOMSpace.x2)
                Text(title).aomText(AOMFont.cardTitle, AOMColor.text)
                Text(detail).aomText(AOMFont.callout, AOMColor.textGuide)
            }
            .lineLimit(1)
            .padding(AOMSpace.x3)
            .frame(maxWidth: .infinity, minHeight: AOMSize.module * 2, maxHeight: .infinity, alignment: .leading)
        }
        .buttonStyle(AOMModuleButtonStyle(lit: true))
        .accessibilityLabel(title)
        .accessibilityValue(detail)
        .overlay(alignment: .topTrailing) { accessory.padding(AOMSpace.x3) }
    }
}

/// The press of a module: it brightens under the pointer and dips.
struct AOMModuleButtonStyle: ButtonStyle {
    var lit = false

    func makeBody(configuration: Configuration) -> some View { AOMModuleButtonBody(configuration: configuration, lit: lit) }
}

private struct AOMModuleButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let lit: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .background { AOMModuleFill(lit: lit, active: isEnabled && (hovering || configuration.isPressed)) }
            .contentShape(AOMModuleFill.shape)
            .modifier(AOMModuleDim())
            .aomPressDip(configuration.isPressed)
            .onHover { hovering = $0 }
            .aomAnimation(.hover, value: hovering)
            .aomAnimation(.quick, value: lit)
    }
}

/// Something that is on or off. All of it is the switch.
struct AOMModuleToggle: View {
    let title: String
    var detail: String?
    let symbol: String
    var help: String?
    @Binding var isOn: Bool

    private var state: String { isOn ? "On" : "Off" }

    /// How it stands is always written: under the name, or at the end where
    /// the line under the name says what it does.
    var body: some View {
        Button { isOn.toggle() } label: {
            AOMModuleFace(title: title, detail: detail ?? state, symbol: symbol, lit: isOn) {
                HStack(spacing: AOMSpace.x1) {
                    if detail != nil { AOMModuleValue(state, lit: isOn) }
                    if help != nil { Color.clear.frame(width: AOMIcon.hitArea, height: 1) }
                }
            }
        }
        .buttonStyle(AOMModuleButtonStyle(lit: isOn))
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint(detail ?? "")
        .accessibilityAddTraits(.isToggle)
        // Beside the button, not in it: a press on it says more and changes nothing.
        .overlay(alignment: .trailing) {
            if let help { AOMInfoButton(help, topic: title).padding(.trailing, AOMSpace.x3) }
        }
    }
}

/// How a module stands now, at its end.
struct AOMModuleValue: View {
    let text: String
    let lit: Bool
    init(_ text: String, lit: Bool = false) {
        self.text = text
        self.lit = lit
    }

    var body: some View {
        Text(guide: text).aomText(AOMFont.callout.weight(.medium), lit ? AOMColor.text : AOMColor.textGuide).lineLimit(1)
    }
}

/// One of a few choices. All of the capsule opens the menu, and the choice
/// stands under the name, as Control Center writes which Focus is on. It was a
/// small pop-up at the end of the line, and only that was pressed.
struct AOMModuleMenu<Items: View>: View {
    let title: String
    var detail: String?
    let value: String
    let symbol: String
    var help: String?
    @ViewBuilder let items: Items

    var body: some View {
        Menu { items } label: {
            AOMModuleFace(title: title, detail: detail ?? value, symbol: symbol) {
                HStack(spacing: AOMSpace.x1) {
                    if detail != nil { AOMModuleValue(value) }
                    Image(systemName: "chevron.up.chevron.down")
                        .aomText(AOMFont.callout.weight(.semibold), AOMColor.textGuide).imageScale(.small)
                    if help != nil { Color.clear.frame(width: AOMIcon.hitArea, height: 1) }
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(AOMModuleButtonStyle())
        .menuIndicator(.hidden)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityHint(detail ?? "")
        .overlay(alignment: .trailing) {
            if let help { AOMInfoButton(help, topic: title).padding(.trailing, AOMSpace.x3) }
        }
    }
}

/// A setting with a few choices: a module among modules, and a row with the
/// system's pop-up anywhere else.
struct AOMChoiceRow<Value: Hashable>: View {
    let title: String
    var detail: String?
    let symbol: String
    var help: String?
    var indent = false
    @Binding var selection: Value
    let choices: [(value: Value, title: String)]
    @Environment(\.aomModules) private var modules

    init(_ title: String, detail: String? = nil, symbol: String, indent: Bool = false, help: String? = nil,
         selection: Binding<Value>, _ choices: [(Value, String)]) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.help = help
        self.indent = indent
        self._selection = selection
        self.choices = choices.map { (value: $0.0, title: $0.1) }
    }

    /// Pure: the words of what is chosen; nothing for a value that isn't listed.
    static func words(_ value: Value, _ choices: [(value: Value, title: String)]) -> String {
        choices.first { $0.value == value }?.title ?? ""
    }

    private var options: some View { ForEach(choices, id: \.value) { Text($0.title).tag($0.value) } }

    var body: some View {
        if modules {
            AOMModuleMenu(title: title, detail: detail, value: Self.words(selection, choices), symbol: symbol, help: help) {
                Picker(title, selection: $selection) { options }.pickerStyle(.inline).labelsHidden()
            }
        } else {
            AOMSettingRow(title, detail: detail, symbol: symbol, indent: indent, help: help) {
                AOMPopUp(title, selection: $selection) { options }
            }
        }
    }
}

/// What a page is working on, one of two or three: big capsules, the chosen one
/// lit. Filters and sizes stay the system's small segments.
struct AOMWorkTabs<Value: Hashable>: View {
    struct Item: Identifiable {
        let id: Value
        let title: String
        let symbol: String
    }

    let label: String
    @Binding var selection: Value
    let items: [Item]

    init(_ label: String, selection: Binding<Value>, _ items: [(Value, String, String)]) {
        self.label = label
        self._selection = selection
        self.items = items.map { Item(id: $0.0, title: $0.1, symbol: $0.2) }
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            ForEach(items) { item in
                let chosen = item.id == selection
                Button { selection = item.id } label: {
                    HStack(spacing: AOMSpace.x2) {
                        Image(systemName: item.symbol).font(AOMFont.section).symbolRenderingMode(.hierarchical)
                            .foregroundStyle(chosen ? AOMColor.accent : AOMColor.textGuide)
                        Text(item.title).aomText(AOMFont.headline.weight(.semibold), chosen ? AOMColor.text : AOMColor.textGuide).lineLimit(1)
                    }
                    .padding(.horizontal, AOMSpace.x4)
                    .frame(minWidth: AOMSize.workTab.width, minHeight: AOMSize.workTab.height)
                }
                .buttonStyle(AOMModuleButtonStyle(lit: chosen))
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(.aomSelected(chosen, base: .isButton))
            }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Modules side by side, as many as fit, each as high as the tallest beside it.
/// One that needs the width takes more of the line, a notice all of it, and
/// those of one line share it evenly, so no line ends in a hole or in one that
/// is longer than its neighbours.
struct AOMModuleGrid: Layout {
    var minimum: CGFloat = AOMSize.moduleMin
    var gap: CGFloat = AOMSpace.x2 + AOMSpace.x0_5
    /// Every line holds as many as the others (eight as 8, 4 + 4 or pairs).
    var even = false

    /// Pure: how many stand side by side in `width`; one fewer where the last
    /// line would hold a single one.
    static func columns(width: CGFloat, count: Int, minimum: CGFloat, gap: CGFloat) -> Int {
        let fit = max(1, Int((width + gap) / (minimum + gap)))
        let used = min(fit, max(1, count))
        return used > 2 && count > used && count % used == 1 ? used - 1 : used
    }

    /// Pure: the most that fit side by side with every line full.
    static func evenColumns(width: CGFloat, count: Int, minimum: CGFloat, gap: CGFloat) -> Int {
        let fit = max(1, Int((width + gap) / (minimum + gap)))
        return (1...max(1, min(fit, count))).last { count % $0 == 0 } ?? 1
    }

    /// Pure: how wide each of a line is, by the places it takes.
    static func widths(spans: [Int], width: CGFloat, gap: CGFloat) -> [CGFloat] {
        let places = max(1, spans.reduce(0, +))
        let one = (width - gap * CGFloat(places - 1)) / CGFloat(places)
        return spans.map { one * CGFloat($0) + gap * CGFloat($0 - 1) }
    }

    /// Pure: which stand on each line.
    static func lines(spans: [Int], columns: Int) -> [Range<Int>] {
        var lines: [Range<Int>] = [], start = 0, used = 0
        for (index, span) in spans.enumerated() {
            let span = min(columns, max(1, span))
            if used > 0, used + span > columns {
                lines.append(start..<index)
                (start, used) = (index, 0)
            }
            used += span
        }
        if start < spans.count { lines.append(start..<spans.count) }
        return lines
    }

    struct Spot: Equatable { let index: Int; let x: CGFloat; let y: CGFloat; let width: CGFloat; let height: CGFloat }

    private func spots(_ width: CGFloat, _ subviews: Subviews) -> (spots: [Spot], height: CGFloat) {
        plan(width: width, wide: subviews.map { $0[AOMModuleWide.self] }) { index, width in
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }

    /// A single layout pass only. Never share a measurement across a text,
    /// environment, subview or proposal change.
    func plan(width: CGFloat, wide: [Bool], measure: (Int, CGFloat) -> CGSize) -> (spots: [Spot], height: CGFloat) {
        let columns = even ? Self.evenColumns(width: width, count: wide.count, minimum: minimum, gap: gap)
            : Self.columns(width: width, count: wide.reduce(0) { $0 + ($1 ? 0 : 1) }, minimum: minimum, gap: gap)
        let one = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var heights = [CGFloat?](repeating: nil, count: wide.count)
        let spans = wide.indices.map { i in
            if wide[i] { return columns }
            if even { return 1 }
            let size = measure(i, one)
            heights[i] = size.height
            return size.height > AOMSize.module + AOMSpace.x3 || size.width > one + 1 ? 2 : 1
        }
        var spots: [Spot] = [], y: CGFloat = 0
        spots.reserveCapacity(wide.count)
        for line in Self.lines(spans: spans, columns: columns) {
            let widths = Self.widths(spans: line.map { min(columns, spans[$0]) }, width: width, gap: gap)
            var height: CGFloat = -.infinity
            for i in line {
                let w = widths[i - line.lowerBound]
                if w == one, let saved = heights[i] { height = max(height, saved) }
                else { height = max(height, measure(i, w).height) }
            }
            var x: CGFloat = 0
            for i in line {
                let w = widths[i - line.lowerBound]
                spots.append(Spot(index: i, x: x, y: y, width: w, height: height))
                x += w + gap
            }
            y += height + gap
        }
        return (spots, max(0, y - gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimum * 2 + gap
        return CGSize(width: width, height: subviews.isEmpty ? 0 : spots(max(1, width), subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        for spot in spots(max(1, bounds.width), subviews).spots {
            subviews[spot.index].place(at: CGPoint(x: bounds.minX + spot.x, y: bounds.minY + spot.y),
                                       proposal: ProposedViewSize(width: spot.width, height: spot.height))
        }
    }
}

/// A whole line of the modules: a notice, a list of apps.
private struct AOMModuleWide: LayoutValueKey { static let defaultValue = false }

/// What can't be used now is dimmed once, by itself or by what holds it.
private struct AOMModuleDim: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.aomDimmed) private var dimmed

    func body(content: Content) -> some View { content.opacity(isEnabled || dimmed ? 1 : AOMRowControlMetrics.dependentOpacity) }
}

private struct AOMModulesKey: EnvironmentKey { static let defaultValue = false }
private struct AOMDimmedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The settings of a section stand as modules, not as rows.
    var aomModules: Bool {
        get { self[AOMModulesKey.self] }
        set { self[AOMModulesKey.self] = newValue }
    }

    /// The rows around are dimmed already.
    var aomDimmed: Bool {
        get { self[AOMDimmedKey.self] }
        set { self[AOMDimmedKey.self] = newValue }
    }
}

/// A page's section whose settings are modules side by side: `AOMSection`'s
/// title and footer round `AOMSettingRow`s and `AOMToggleRow`s, without a card.
struct AOMModuleSection<Accessory: View, Content: View>: View {
    let title: String
    var detail: String?
    var help: String?
    var footer: String?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @Environment(\.aomTitleInset) private var inset

    init(_ title: String, detail: String? = nil, help: String? = nil, footer: String? = nil,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.help = help
        self.footer = footer
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle(title, detail: detail, help: help) { accessory }
            AOMModuleGrid { content }.environment(\.aomModules, true)
            if let footer, !footer.isEmpty {
                Text(footer).aomText(AOMFont.callout, AOMColor.textGuide)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, inset)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// Anything else among modules: the same ground and height.
    func aomModuleGround() -> some View {
        frame(maxWidth: .infinity, minHeight: AOMSize.module, maxHeight: .infinity, alignment: .leading)
            .background { AOMModuleFill() }
            .modifier(AOMModuleDim())
    }

    /// Takes a whole line among modules.
    func aomModuleWide() -> some View { layoutValue(key: AOMModuleWide.self, value: true) }
}
