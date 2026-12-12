import AOMCore
import AppKit
import SwiftUI

/// One segment of the input bar.
struct AutomationInputChoice: Identifiable, Hashable {
    let category: TriggerCategory
    let title: String
    let count: Int
    var id: TriggerCategory { category }
}

struct AutomationListHeader: View {
    let inputs: [AutomationInputChoice]
    @Binding var input: TriggerCategory
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    /// Labels stay in the same place when selection moves. At list widths
    /// two short rows fit all six names. Tables can use one row.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            choices(columns: 6)
            choices(columns: 3)
            Picker("Input", selection: $input) {
                ForEach(inputs) { choice in
                    Text("\(choice.title) (\(choice.count))").tag(choice.category)
                }
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.top, AOMSpace.x2)
        .padding(.bottom, AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter by input")
    }

    private func choices(columns: Int) -> some View {
        Grid(horizontalSpacing: AOMSpace.x1, verticalSpacing: AOMSpace.x1) {
            ForEach(0..<((inputs.count + columns - 1) / columns), id: \.self) { row in
                GridRow {
                    ForEach(Array(inputs.dropFirst(row * columns).prefix(columns))) { choice in
                        segment(choice)
                    }
                }
            }
        }
    }

    private func segment(_ choice: AutomationInputChoice) -> some View {
        let selected = choice.category == input
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        return Button { input = choice.category } label: {
            HStack(spacing: AOMSpace.x1) {
                Text(choice.title)
                    .font(AOMFont.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(AOMColor.text)
                Text("\(choice.count)")
                    .font(AOMFont.caption.monospacedDigit())
                    .foregroundStyle(AOMColor.textGuide)
            }
            .fixedSize()
            .padding(.horizontal, AOMSpace.x1)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(selected ? AOMColor.labelFill(scheme) : Color.clear, in: shape)
            .overlay {
                if selected && (contrast == .increased || differentiate) {
                    shape.strokeBorder(AOMColor.strongLine, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityValue(choice.count == 1 ? "1 automation" : "\(choice.count) automations")
        .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
    }
}

// MARK: - Compact status strip

/// The permission or pause notice as one slim line over the list (6.2),
/// instead of a tall box: the reason in a few words and its one fix.
struct AOMStatusStrip: View {
    let tone: AOMTone
    let text: String
    var detail: String?
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: tone.symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(tone.color)
            Text(text)
                .font(AOMFont.callout.weight(.medium))
                .foregroundStyle(AOMColor.text)
                .lineLimit(1)
                .help(detail ?? text)
            Spacer(minLength: AOMSpace.x1)
            Button(actionTitle, action: action)
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.mini)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: 32)
        .background(tone.color.opacity(0.08))
        .overlay(alignment: .bottom) { AOMDivider() }
        .accessibilityElement(children: .combine)
    }
}
