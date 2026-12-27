import SwiftUI

/// One of many choices in the system's own pop-up: grey, with its two arrows
/// and the corner macOS gives it (9.0-o; N017, N023, P410). Options are `Text`
/// or `Label` with a `.tag`, as in a Picker. It is as wide as its longest
/// choice and narrower where there is less room, or takes the width the caller
/// gives (`fills`). In a row its label starts the line and the choice ends it;
/// `.labelsHidden()` hides the label. 9.5.8: grey in the main window and Settings
/// too, where the window's accent turned it blue, like a link or a primary button.
struct AOMPopUp<Value: Hashable, Options: View>: View {
    let title: String
    @Binding var selection: Value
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
            AOMControlRow(title: title) {
                if fills { picker.labelsHidden().modifier(AOMFillsWidth()) } else { AOMHug { picker.labelsHidden() } }
            }
        } else {
            picker
        }
    }

    private var picker: some View { Picker(title, selection: $selection) { options }.pickerStyle(.menu).tint(nil).accentColor(nil) }
}

/// From macOS 26 on a pop-up in a wider frame stays as narrow as its choice and
/// stands in the middle, out of line with the row above.
private struct AOMFillsWidth: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) { content.buttonSizing(.flexible) } else { content }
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

/// A pop-up's or segments' label at the start of the line and the control at
/// its end, or the control alone inside `.labelsHidden()`.
@available(macOS 15.0, *)
struct AOMControlRow<Control: View>: View {
    let title: String
    @ViewBuilder let control: Control
    @Environment(\.labelsVisibility) private var labels

    var body: some View {
        if labels == .hidden || title.isEmpty {
            control
        } else {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                Text(title).lineLimit(1).accessibilityHidden(true)
                Spacer(minLength: 0)
                control
            }
        }
    }
}

/// As wide as its content asks to be, and narrower where there is less room.
/// A pop-up button on its own takes all the width it is offered.
struct AOMHug: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let ideal = content.sizeThatFits(.unspecified)
        return CGSize(width: min(ideal.width, proposal.width ?? ideal.width), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        subviews.first.map { bounds.minY + $0.dimensions(in: ProposedViewSize(bounds.size))[guide] }
    }
}
