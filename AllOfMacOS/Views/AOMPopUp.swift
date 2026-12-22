import SwiftUI

/// 9.0: one of many choices as a capsule that opens the system's menu. The
/// system's own pop-up is a small white box with a blue stepper on some
/// versions of macOS and a grey one on others, and neither sits well beside
/// AOM's buttons. Options are `Text` or `Label` with a `.tag`, as in a Picker;
/// the capsule shows the chosen one. A row in a form keeps its label
/// (`.labelsHidden()` hides it). Before macOS 15, which can't read the options
/// back, it is the system control.
struct AOMPopUp<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    /// Take the width the caller gives; otherwise as wide as the choice.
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
            AOMPopUpRow(title: title, selection: $selection, fills: fills, options: options)
        } else {
            Picker(title, selection: $selection) { options }.pickerStyle(.menu)
        }
    }
}

extension AOMPopUp {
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
private struct AOMPopUpRow<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
    let fills: Bool
    let options: Options
    @Environment(\.labelsVisibility) private var labels

    var body: some View {
        if labels == .hidden || title.isEmpty {
            menu
        } else {
            // Its label at the start of the row and the choice at the end, as
            // in System Settings; side by side where the row is only as wide.
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                Text(title).lineLimit(1).accessibilityHidden(true)
                Spacer(minLength: 0)
                menu
            }
        }
    }

    private var menu: some View {
        Menu {
            Picker(title, selection: $selection) { options }.pickerStyle(.inline).labelsHidden()
        } label: {
            Group(subviews: options) { choices in
                if let chosen = choices.first(where: { $0.containerValues.tag(for: Value.self) == selection }) {
                    chosen
                } else {
                    // A saved value that is no longer offered.
                    Text(title.isEmpty ? "Choose" : title).foregroundStyle(AOMColor.textGuide)
                }
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(AOMPopUpButtonStyle(fills: fills))
        // The control is named for what it sets; the button inside says the choice.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The soft button's fill with the two small arrows that say there is more.
private struct AOMPopUpButtonStyle: ButtonStyle {
    let fills: Bool

    func makeBody(configuration: Configuration) -> some View { AOMPopUpButtonBody(configuration: configuration, fills: fills) }
}

private struct AOMPopUpButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let fills: Bool
    @State private var hovering = false
    @Environment(\.controlSize) private var size
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let side = AOMButtonMetrics.horizontalPadding(size)
        HStack(spacing: AOMSpace.x2) {
            configuration.label
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .truncationMode(.middle)
            if fills { Spacer(minLength: 0) }
            Image(systemName: "chevron.up.chevron.down")
                .imageScale(.small)
                .foregroundStyle(AOMColor.textGuide)
                .accessibilityHidden(true)
        }
        .aomText(AOMButtonMetrics.font(size), AOMColor.text)
        .padding(.leading, side)
        .padding(.trailing, side - AOMSpace.x0_5)
        .frame(minHeight: AOMButtonMetrics.height(size))
        .background {
            Capsule().fill(AOMColor.controlFill(scheme))
            if hovering || configuration.isPressed { Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.08 : 0.04)) }
        }
        .overlay { if contrast == .increased { Capsule().strokeBorder(AOMColor.strongLine, lineWidth: 1) } }
        .contentShape(Capsule())
        .opacity(isEnabled ? 1 : 0.45)
        .aomPressDip(configuration.isPressed)
        .onHover { hovering = $0 && isEnabled }
        .aomAnimation(.hover, value: hovering)
    }
}
