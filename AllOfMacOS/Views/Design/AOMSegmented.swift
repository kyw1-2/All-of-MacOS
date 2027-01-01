import SwiftUI

/// A few choices side by side in the system's segmented control, a grey capsule
/// as at the head of the menu bar panel (9.10). Options are `Text` or `Image` with a `.tag`, as in a Picker.
/// Each choice takes its own width, or they share the one the caller gives
/// (`fills`). In a row its label starts the line and the choices end it;
/// `.labelsHidden()` hides the label.
struct AOMSegmented<Value: Hashable, Options: View>: View {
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
            AOMControlRow(title: title) { picker.labelsHidden().fixedSize(horizontal: !fills, vertical: true) }
        } else {
            picker.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var picker: some View { Picker(title, selection: $selection) { options }.pickerStyle(.segmented).aomCapsuleControl() }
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
