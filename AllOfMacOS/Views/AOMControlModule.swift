import AOMCore
import SwiftUI

// 9.10: Control Center's modules in the main window. One thing is one wide
// capsule: its symbol on a disc, its name, and how it stands now. The whole of
// it is pressed, never a small switch at the end of a long line, and what is on
// is lit. Rows with a line between each made a page look ruled.

/// What a module is drawn on: see-through like the panes of Control Center,
/// brighter while it is on. Solid with Reduce Transparency and Increase Contrast.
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
                    Self.shape.strokeBorder(AOMColor.strongLine, lineWidth: 1)
                } else if lit, scheme == .light {
                    Self.shape.strokeBorder(AOMColor.hairline.opacity(0.55), lineWidth: 1)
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
        .frame(width: AOMSize.moduleDisc, height: AOMSize.moduleDisc)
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
    var detailInk: Color = AOMColor.textGuide
    @ViewBuilder var end: End

    var body: some View {
        HStack(spacing: AOMSpace.x2 + AOMSpace.x0_5) {
            AOMModuleDisc(symbol: symbol, lit: lit, tint: tint, isBusy: isBusy)
            VStack(alignment: .leading, spacing: 1) {
                Text(guide: title).aomText(AOMFont.headline.weight(.semibold), AOMColor.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(guide: detail).aomText(AOMFont.callout, detailInk)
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
         detailInk: Color = AOMColor.textGuide) {
        self.init(title: title, detail: detail, symbol: symbol, lit: lit, tint: tint, isBusy: isBusy, detailInk: detailInk) { EmptyView() }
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

    var body: some View {
        Button { isOn.toggle() } label: {
            AOMModuleFace(title: title, detail: detail ?? (isOn ? "On" : "Off"), symbol: symbol, lit: isOn) {
                if help != nil { Color.clear.frame(width: AOMIcon.hitArea, height: 1) }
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

/// Modules side by side, as many as fit, each as high as the tallest beside it.
/// One that needs the width takes more of the line, a notice all of it, and the
/// last of a line reaches its end, so no line ends in a hole.
struct AOMModuleGrid: Layout {
    var minimum: CGFloat = AOMSize.moduleMin
    var gap: CGFloat = AOMSpace.x2 + AOMSpace.x0_5

    /// Pure: how many stand side by side in `width`; one fewer where the last
    /// line would hold a single one.
    static func columns(width: CGFloat, count: Int, minimum: CGFloat, gap: CGFloat) -> Int {
        let fit = max(1, Int((width + gap) / (minimum + gap)))
        let used = min(fit, max(1, count))
        return used > 2 && count > used && count % used == 1 ? used - 1 : used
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

    private struct Spot { let index: Int; let x: CGFloat; let y: CGFloat; let width: CGFloat; let height: CGFloat }

    private func spots(_ width: CGFloat, _ subviews: Subviews) -> (spots: [Spot], height: CGFloat) {
        let columns = Self.columns(width: width, count: subviews.filter { !$0[AOMModuleWide.self] }.count, minimum: minimum, gap: gap)
        let one = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        // What grows past two lines of words in one column, or whose control
        // would press its name together, takes two.
        let spans = subviews.map { view in
            if view[AOMModuleWide.self] { return columns }
            let size = view.sizeThatFits(ProposedViewSize(width: one, height: nil))
            return size.height > AOMSize.module + AOMSpace.x3 || size.width > one + 1 ? 2 : 1
        }
        var spots: [Spot] = [], y: CGFloat = 0
        for line in Self.lines(spans: spans, columns: columns) {
            var x: CGFloat = 0, widths: [CGFloat] = []
            for index in line {
                let span = CGFloat(min(columns, spans[index]))
                let wide = one * span + gap * (span - 1)
                widths.append(index == line.upperBound - 1 ? width - x : wide)
                x += wide + gap
            }
            let height = zip(line, widths).map { subviews[$0].sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
            x = 0
            for (index, wide) in zip(line, widths) {
                spots.append(Spot(index: index, x: x, y: y, width: wide, height: height))
                x += wide + gap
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
