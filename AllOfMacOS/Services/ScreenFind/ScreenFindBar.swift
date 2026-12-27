import AOMCore
import SwiftUI

/// The field, where one is among the matches, and what to do when the window
/// changed under them.
struct ScreenFindBar: View {
    static let height: CGFloat = 48

    @ObservedObject var model: ScreenFindModel
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "text.magnifyingglass").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
            TextField("Find on Screen", text: $model.query)
                .textFieldStyle(.plain)
                .font(AOMFont.body)
                .focused($typing)
                .onSubmit { model.step(NSEvent.modifierFlags.contains(.shift) ? -1 : 1); typing = true }
                .onKeyPress(.downArrow) { model.step(1); return .handled }
                .onKeyPress(.upArrow) { model.step(-1); return .handled }
            state
            AOMIconButton("xmark", label: "Close (Esc)") { model.close() }
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, AOMSpace.x2)
        .frame(height: Self.height)
        .aomFloatingSurface(.panel, radius: AOMRadius.card)
        .onAppear { typing = true }
        .onExitCommand { model.close() }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var state: some View {
        switch model.phase {
        case .reading:
            ProgressView().controlSize(.small).accessibilityLabel("Reading the window")
        case .ready:
            if let summary = model.summary {
                Text(summary).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).lineLimit(1).fixedSize()
            }
            HStack(spacing: 0) {
                AOMIconButton("chevron.up", label: "Previous (⇧⌘G)") { model.step(-1) }
                AOMIconButton("chevron.down", label: "Next (⌘G)") { model.step(1) }
            }
            .disabled(model.count == 0)
            AOMIconButton("arrow.clockwise", label: "Read the Window Again (⌘R)") { model.refresh() }
        case .changed:
            again("Window changed")
        case .failed(let why):
            again("Couldn’t read it").help(why)
        }
    }

    private func again(_ why: String) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text(why).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).fixedSize()
            Button("Refresh") { model.refresh() }.buttonStyle(AOMSoftButtonStyle()).fixedSize()
        }
    }
}
