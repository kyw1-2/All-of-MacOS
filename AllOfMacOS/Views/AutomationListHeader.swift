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

    /// Fixed places for all inputs, even when one has no rules. Counts
    /// belong to the tooltip and the selected input's summary.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(compact: false)
            strip(compact: true)
            Picker("Input", selection: $input) {
                ForEach(inputs) { choice in
                    Text("\(choice.title) (\(choice.count))").tag(choice.category)
                }
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .padding(.vertical, AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter by input")
    }

    private func strip(compact: Bool) -> some View {
        HStack(spacing: AOMSpace.x0_5) {
            ForEach(inputs) { choice in
                segment(choice, compact: compact)
            }
        }
    }

    private func segment(_ choice: AutomationInputChoice, compact: Bool) -> some View {
        let selected = choice.category == input
        let shape = RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
        let title: String = switch choice.category {
        case .keyboard where compact: "Keys"
        case .trackpad where compact: "Pad"
        case .drawings where compact: "Draw"
        default: choice.title
        }
        return Button { input = choice.category } label: {
            VStack(spacing: AOMSpace.x1) {
                Image(systemName: choice.category.iconName)
                    .font(AOMFont.title)
                    .frame(height: AOMIcon.row)
                Text(title)
                    .font(AOMFont.callout.weight(selected ? .semibold : .regular))
                    .fixedSize()
            }
            .foregroundStyle(selected ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, compact ? AOMSpace.x0_5 : AOMSpace.x1)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? AOMColor.labelFill(scheme) : Color.clear, in: shape)
            .overlay {
                if selected && (contrast == .increased || differentiate) {
                    shape.strokeBorder(AOMColor.strongLine, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle())
        .help("\(choice.title) (\(choice.count))")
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
