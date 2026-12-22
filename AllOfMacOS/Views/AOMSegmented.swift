import SwiftUI

/// 9.0: a few choices side by side in a capsule, the chosen one on a light
/// thumb that slides. The system's segmented control has near-square corners
/// at the sizes a page uses, and the owner found the app too angular. Options
/// are `Text`, `Label` or `Image` with a `.tag`, as in a Picker, and a row in
/// a form keeps its label (`.labelsHidden()` hides it). Before macOS 15, which
/// can't read the options back, it is the system control.
struct AOMSegmented<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    /// Share the width the caller gives; otherwise each choice takes its own.
    let fills: Bool
    let options: Options

    init<S: StringProtocol>(_ title: S, selection: Binding<Value>, fills: Bool = false, @ViewBuilder options: () -> Options) {
        self.title = String(title)
        self._selection = selection
        self.fills = fills
        self.options = options()
    }

    var body: some View {
        if #available(macOS 15.0, *) {
            LabeledContent(title) {
                AOMSegmentedTrack(title: title, selection: $selection, options: options)
                    .fixedSize(horizontal: !fills, vertical: true)
            }
        } else {
            Picker(title, selection: $selection) { options }.pickerStyle(.segmented).tint(nil).accentColor(nil)
        }
    }
}

extension AOMSegmented {
    /// `AOMPicker`'s shorthand: one option per element.
    init<S: StringProtocol, Data: RandomAccessCollection, Row: View>(
        _ title: S, selection: Binding<Value>, fills: Bool = false, _ data: Data, @ViewBuilder row: @escaping (Data.Element) -> Row
    ) where Data.Element: Identifiable, Options == ForEach<Data, Data.Element.ID, Row> {
        self.init(title, selection: selection, fills: fills) { ForEach(data, content: row) }
    }

    init<S: StringProtocol, Data: RandomAccessCollection, ID: Hashable, Row: View>(
        _ title: S, selection: Binding<Value>, fills: Bool = false, _ data: Data, id: KeyPath<Data.Element, ID>,
        @ViewBuilder row: @escaping (Data.Element) -> Row
    ) where Options == ForEach<Data, ID, Row> {
        self.init(title, selection: selection, fills: fills) { ForEach(data, id: id, content: row) }
    }
}

@available(macOS 15.0, *)
private struct AOMSegmentedTrack<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    let options: Options
    @Namespace private var thumb
    @Environment(\.controlSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { AOMButtonMetrics.height(size) }

    var body: some View {
        HStack(spacing: 0) {
            Group(subviews: options) { choices in
                ForEach(choices) { choice in
                    segment(choice, value: choice.containerValues.tag(for: Value.self))
                }
            }
        }
        .padding(AOMSpace.x0_5)
        .background(AOMColor.controlFill(scheme), in: Capsule())
        .overlay { if contrast == .increased { Capsule().strokeBorder(AOMColor.strongLine, lineWidth: 1) } }
        // A form row lines its label up with the words, not with the capsule's top.
        .alignmentGuide(.firstTextBaseline) { $0.height / 2 + AOMSpace.x1 }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ choice: Subview, value: Value?) -> some View {
        let chosen = value == selection
        return Button {
            guard let value, value != selection else { return }
            withAnimation(reduceMotion ? nil : AOMMotion.quickCurve) { selection = value }
        } label: {
            choice
                .font(AOMButtonMetrics.font(size).weight(chosen ? .semibold : .medium))
                .foregroundStyle(chosen ? AOMColor.text : AOMColor.textGuide)
                .lineLimit(1)
                .padding(.horizontal, AOMButtonMetrics.horizontalPadding(size) - AOMSpace.x0_5)
                .frame(maxWidth: .infinity, minHeight: height - 2 * AOMSpace.x0_5)
                .background {
                    if chosen {
                        Capsule().fill(scheme == .dark ? Color.white.opacity(0.22) : .white)
                            .shadow(color: AOMColor.cardShadow.opacity(scheme == .dark ? 0 : 0.14), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "thumb", in: thumb)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.aomSelected(chosen, base: .isButton))
    }
}

/// 9.0: a text field as a soft capsule (a rounded box when it holds several
/// lines), with the accent round it while it has the keyboard. The bordered
/// field is a white box with near-square corners on every page.
struct AOMFieldStyle: TextFieldStyle {
    /// A few digits in a narrow field: less room at the ends.
    var compact = false

    // swiftlint:disable:next identifier_name
    func _body(configuration: TextField<Self._Label>) -> some View { AOMFieldBody(compact: compact) { configuration } }
}

extension TextFieldStyle where Self == AOMFieldStyle {
    static var aom: AOMFieldStyle { AOMFieldStyle() }
    static var aomCompact: AOMFieldStyle { AOMFieldStyle(compact: true) }
}

private struct AOMFieldBody<Field: View>: View {
    let compact: Bool
    @ViewBuilder let field: Field
    @FocusState private var focused: Bool
    @Environment(\.controlSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let height = AOMButtonMetrics.height(size)
        let shape = RoundedRectangle(cornerRadius: height / 2, style: .continuous)
        field
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .focused($focused)
            .padding(.horizontal, compact ? AOMSpace.x2 : height * 0.42)
            .padding(.vertical, AOMSpace.x1)
            .frame(minHeight: height)
            .background(AOMColor.controlFill(scheme), in: shape)
            .overlay {
                shape.strokeBorder(focused ? AOMColor.accent : contrast == .increased ? AOMColor.strongLine : .clear,
                                   lineWidth: focused ? 2 : 1)
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
            .aomAnimation(.quick, value: focused)
    }
}
