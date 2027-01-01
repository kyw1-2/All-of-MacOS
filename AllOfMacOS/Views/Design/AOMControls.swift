import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// AOM 6.0 buttons. The 5.x pages used the system's bordered push button
// everywhere: a white bezel with a drop shadow, which reads as a dialog from
// an older macOS next to flat cards. 6.0 draws two buttons of its own, the
// way Linear, Raycast and Things do:
//
// - `AOMSoftButtonStyle` — the default for every page button: a quiet capsule,
//   a circle round a symbol alone, no outline, no shadow; it deepens under
//   the pointer and when pressed.
// - `AOMPrimaryButtonStyle` — a page's one main action: a capsule in the
//   accent with white text. Call sites write `.aomPrimaryButton()` (7.65: one
//   spelling; 63 wrote the style out).
//
// Both read the control size (mini … large), keep the system focus ring for
// keyboard users, dim when disabled and draw a destructive role in red.
// Increase Contrast adds a solid edge.

enum AOMButtonMetrics {
    /// Minimum target heights from 24 pt to 44 pt, independent of label length.
    static func height(_ size: ControlSize) -> CGFloat {
        switch size {
        case .mini: return 24
        case .small: return 28
        case .large: return 36
        case .extraLarge: return 44
        default: return 32
        }
    }

    static func font(_ size: ControlSize) -> Font {
        switch size {
        case .mini: return .callout.weight(.medium)
        case .small: return .callout.weight(.medium)
        case .large: return .body.weight(.medium)
        case .extraLarge: return .title3.weight(.semibold)
        default: return .body.weight(.medium)
        }
    }

    static func horizontalPadding(_ size: ControlSize) -> CGFloat {
        switch size {
        case .mini: return 9
        case .small: return 11
        case .large: return 18
        case .extraLarge: return 22
        default: return 14
        }
    }

    /// 9.10: every button is a capsule, as in the menu bar panel. A page's main
    /// one is told by its colour, not by another shape.
    static func radius(_ size: ControlSize) -> CGFloat { height(size) / 2 }
}

/// The default page button.
struct AOMSoftButtonStyle: ButtonStyle {
    /// Ends in a small chevron: it opens a menu.
    var opensMenu = false

    func makeBody(configuration: Configuration) -> some View {
        AOMButtonBody(configuration: configuration, prominent: false, opensMenu: opensMenu)
    }
}

/// The default page menu: the soft button with a chevron at its end, so
/// "Tools" and "More" read as menus before they are clicked.
struct AOMSoftMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        Menu(configuration).menuStyle(.button).buttonStyle(AOMSoftButtonStyle(opensMenu: true))
    }
}

extension MenuStyle where Self == AOMSoftMenuStyle {
    static var aomSoft: AOMSoftMenuStyle { AOMSoftMenuStyle() }
}

/// For a button whose label draws its own fill: only the press every button has.
struct AOMPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? AOMDim.pressed : 1) : AOMDim.off)
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion || configuration.isPressed ? nil : AOMMotion.pressSpring, value: configuration.isPressed)
    }
}

/// A page's one main action.
struct AOMPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        AOMButtonBody(configuration: configuration, prominent: true)
    }
}

private struct AOMButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    var opensMenu = false
    @Environment(\.controlSize) private var controlSize
    @Environment(\.menuIndicatorVisibility) private var menuIndicator
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.aomContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    /// 7.40: the hover and press fades were literals that ignored Reduce Motion.
    private static let hoverCurve = AOMMotion.hoverCurve
    private static let pressCurve = AOMMotion.pressSpring

    private var destructive: Bool { configuration.role == .destructive }

    private var fill: Color {
        if prominent {
            let base = AOMColor.textFill(destructive ? AOMColor.danger : AOMColor.accent)
            return configuration.isPressed ? base.opacity(AOMDim.pressed) : (hovering ? base.opacity(AOMDim.hover) : base)
        }
        let dark = scheme == .dark
        let rest = dark ? 0.10 : 0.055
        let hover = dark ? 0.17 : 0.10
        let press = dark ? 0.24 : 0.16
        return Color.primary.opacity(configuration.isPressed ? press : (hovering ? hover : rest))
    }

    private var foreground: Color {
        if prominent { return AOMColor.onAccent(destructive ? AOMColor.danger : AOMColor.accent) }
        return destructive ? AOMColor.dangerText : AOMColor.text
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMButtonMetrics.radius(controlSize), style: .continuous)
        AOMButtonFrame(height: AOMButtonMetrics.height(controlSize), inset: AOMButtonMetrics.horizontalPadding(controlSize)) { HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            configuration.label
            if opensMenu, menuIndicator != .hidden {
                Image(systemName: "chevron.down").imageScale(.small).foregroundStyle(AOMColor.textGuide).accessibilityHidden(true)
            }
        } }
            .aomText(AOMButtonMetrics.font(controlSize), foreground)
            .lineLimit(1)
            .background(fill, in: shape)
            .overlay {
                if contrast == .increased {
                    shape.aomInnerLine(prominent ? Color.clear : AOMColor.strongLine)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : AOMDim.off)
            // 8.4: a press dips the button and springs back (DESIGN.md §6).
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .onHover { inside in if isEnabled { hovering = inside } else { hovering = false } }
            .animation(reduceMotion ? nil : Self.hoverCurve, value: hovering)
            .animation(reduceMotion || configuration.isPressed ? nil : Self.pressCurve, value: configuration.isPressed)
    }
}

/// A label with its room on both sides, or a circle round one that is no wider
/// than a symbol.
private struct AOMButtonFrame: Layout {
    let height: CGFloat
    let inset: CGFloat

    private func inset(_ label: CGSize) -> CGFloat { label.width <= height * 0.75 ? (height - label.width) / 2 : inset }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let label = subviews.first else { return .zero }
        let ideal = label.sizeThatFits(.unspecified)
        let room = inset(ideal) * 2
        guard let width = proposal.width, width < ideal.width + room else { return CGSize(width: ideal.width + room, height: max(height, ideal.height)) }
        let tight = label.sizeThatFits(ProposedViewSize(width: max(0, width - room), height: nil))
        return CGSize(width: tight.width + room, height: max(height, tight.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let label = subviews.first else { return }
        let room = inset(label.sizeThatFits(.unspecified)) * 2
        label.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                    proposal: ProposedViewSize(width: max(0, bounds.width - room), height: nil))
    }

    /// The label's own baseline: a button stands on the line of the words beside it.
    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard guide == .firstTextBaseline || guide == .lastTextBaseline, let label = subviews.first else { return nil }
        let room = inset(label.sizeThatFits(.unspecified)) * 2
        let size = label.dimensions(in: ProposedViewSize(width: max(0, bounds.width - room), height: nil))
        return bounds.minY + (bounds.height - size.height) / 2 + size[guide]
    }
}

/// A system pop-up or segments in the buttons' shape and height. A pop-up is
/// grey like the buttons beside it, not in the window's tint.
private struct AOMCapsuleControl: ViewModifier {
    @Environment(\.controlSize) private var size

    func body(content: Content) -> some View {
        content.buttonBorderShape(.capsule).tint(nil).accentColor(nil).controlSize(size == .regular ? .large : size)
    }
}

extension View {
    func aomCapsuleControl() -> some View { modifier(AOMCapsuleControl()) }

    /// The page default: buttons and menus without a style of their own become
    /// soft. Pop-ups, segments, fields and steppers are the system's.
    func aomButtonDefaults() -> some View {
        buttonStyle(AOMSoftButtonStyle()).menuStyle(.aomSoft)
    }

    /// A sheet or a popover with the page's buttons and menus. SwiftUI hands
    /// them the page's data but not its styles, so a plain button in one was
    /// the system's, tinted with the accent beside AOM's own.
    func aomSheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                 @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) { content().font(AOMFont.body).aomButtonDefaults() }
    }

    func aomSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                     @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item, onDismiss: onDismiss) { content($0).font(AOMFont.body).aomButtonDefaults() }
    }

    func aomPopover<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                   arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> Content) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) { content().font(AOMFont.body).aomButtonDefaults() }
    }

    /// 8.4 (HIG Buttons: "Always include a press state for a custom button"):
    /// a button or tile dips while pressed and springs back. Rows and cards
    /// don't move; Reduce Motion keeps only the fill change.
    func aomPressDip(_ pressed: Bool) -> some View { modifier(AOMPressDip(pressed: pressed)) }
}

private struct AOMPressDip: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion || pressed ? nil : AOMMotion.pressSpring, value: pressed)
    }
}

// Settings-row controls for the 3.3.3 audio and capture pages, built only on
// AOMTokens and AOMComponents (both stay as the UI stream left them): a slider
// that shows its value, a colour well for `#RRGGBBAA` settings, the
// dependent-row treatment (ui.md, e.3), and the widths they share so trailing
// controls line up from row to row.

enum AOMRowControlMetrics {
    /// A slider inside a settings row: four 40 pt steps.
    static let sliderWidth: CGFloat = AOMSpace.x10 * 4
    /// The value shown after a slider ("100%", "0.65 s", "1.5×").
    static let valueWidth: CGFloat = AOMSpace.x12
    /// A text field inside a settings row (a Workspace tile at its minimum).
    static let fieldWidth: CGFloat = AOMSize.tileMin
    /// How far dependent rows fade while their parent is off (ui.md, e.3).
    static let dependentOpacity = 0.55
}

extension View {
    /// Dependent options (e.3): indented by the caller, disabled rather than
    /// hidden while their parent is off, and dimmed so their titles read as
    /// unavailable too. Apply it inside the section, never to the section.
    func aomDependentRows(enabled: Bool) -> some View {
        modifier(AOMDependentRows(enabled: enabled))
    }
}

private struct AOMDependentRows: ViewModifier {
    let enabled: Bool
    @Environment(\.aomModules) private var modules
    @Environment(\.aomDimmed) private var dimmed

    /// Modules dim themselves; whatever is dimmed here isn't dimmed again inside.
    func body(content: Content) -> some View {
        content.disabled(!enabled)
            .environment(\.aomDimmed, dimmed || (!enabled && !modules))
            .opacity(enabled || modules ? 1 : AOMRowControlMetrics.dependentOpacity)
    }
}

/// A slider in a settings row with its value after it (e.3: "slider with its value").
struct AOMRowSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let format: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
         format: @escaping (Double) -> String) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.format = format
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            // A regular slider (design-336 b.6); the value in Callout digits.
            slider
                // Each Slider already supplies Text(title) as its native label.
                .frame(width: AOMRowControlMetrics.sliderWidth)
                .accessibilityValue(format(value))
            Text(format(value))
                .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                .lineLimit(1)
                .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// A stepped slider draws one tick per step; past this many the ticks
    /// read as a dotted rule under the track (Text Actions' 0.05 s timings,
    /// Capture's edge tolerance), so such a slider slides freely and the
    /// value is rounded to the step instead (Settings' HubSliderRow rule).
    static let maximumTickMarks = 11

    static func drawsTicks(range: ClosedRange<Double>, step: Double) -> Bool {
        step > 0 && (range.upperBound - range.lowerBound) / step + 1 <= Double(maximumTickMarks)
    }

    /// The nearest step from the lower bound, clamped to the range.
    static func snapped(_ value: Double, range: ClosedRange<Double>, step: Double) -> Double {
        guard step > 0 else { return value }
        let steps = ((value - range.lowerBound) / step).rounded()
        return min(range.upperBound, max(range.lowerBound, range.lowerBound + steps * step))
    }

    @ViewBuilder private var slider: some View {
        if let step, Self.drawsTicks(range: range, step: step) {
            Slider(value: $value, in: range, step: step) { Text(title) }
        } else if let step {
            Slider(value: Binding(get: { value }, set: { newValue in
                let rounded = Self.snapped(newValue, range: range, step: step)
                if rounded != value { value = rounded }
            }), in: range) { Text(title) }
        } else {
            Slider(value: $value, in: range) { Text(title) }
        }
    }

    static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    static func multiple(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + "×" }
    static func seconds(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) + " s" }
}

/// A colour well for a `#RRGGBBAA` setting: read with `AOMRGBAColor(hex:)`
/// (unset or unreadable shows `fallback`) and written back as `.hex`.
struct AOMHexColorWell: View {
    let title: String
    @Binding var hex: String?
    let fallback: AOMRGBAColor
    var supportsOpacity = true

    init(_ title: String, hex: Binding<String?>, fallback: AOMRGBAColor, supportsOpacity: Bool = true) {
        self.title = title
        self._hex = hex
        self.fallback = fallback
        self.supportsOpacity = supportsOpacity
    }

    var body: some View {
        ColorPicker(title, selection: Binding(
            get: { (hex.flatMap(AOMRGBAColor.init(hex:)) ?? fallback).cgColor },
            set: { if let color = AOMRGBAColor(cgColor: $0) { hex = color.hex } }),
                    supportsOpacity: supportsOpacity)
            .labelsHidden()
            .accessibilityLabel(title)
    }
}

/// 7.64 (halving report V4): an open or save panel set up in one call.
/// Only what a caller passes is set; the rest keeps AppKit's defaults. The
/// caller runs the panel as before — modal, as a sheet or with `begin`.
@MainActor
enum AOMFilePicker {
    static func open(files: Bool? = nil, folders: Bool? = nil, multiple: Bool? = nil, types: [UTType]? = nil,
                     directory: URL? = nil, createsFolders: Bool? = nil, title: String? = nil,
                     message: String? = nil, prompt: String? = nil) -> NSOpenPanel {
        let panel = NSOpenPanel()
        if let files { panel.canChooseFiles = files }
        if let folders { panel.canChooseDirectories = folders }
        if let multiple { panel.allowsMultipleSelection = multiple }
        set(panel, types, directory, createsFolders, title, message, prompt)
        return panel
    }

    static func save(name: String? = nil, types: [UTType]? = nil, directory: URL? = nil, createsFolders: Bool? = nil,
                     title: String? = nil, message: String? = nil, prompt: String? = nil) -> NSSavePanel {
        let panel = NSSavePanel()
        if let name { panel.nameFieldStringValue = name }
        set(panel, types, directory, createsFolders, title, message, prompt)
        return panel
    }

    private static func set(_ panel: NSSavePanel, _ types: [UTType]?, _ directory: URL?, _ createsFolders: Bool?,
                            _ title: String?, _ message: String?, _ prompt: String?) {
        if let types { panel.allowedContentTypes = types }
        if let directory { panel.directoryURL = directory }
        if let createsFolders { panel.canCreateDirectories = createsFolders }
        if let title { panel.title = title }
        if let message { panel.message = message }
        if let prompt { panel.prompt = prompt }
    }
}
