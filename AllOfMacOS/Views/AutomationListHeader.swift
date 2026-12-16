import AOMCore
import AppKit
import SwiftUI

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
                .aomText(AOMFont.callout.weight(.semibold), tone.color)
            Text(text)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                .lineLimit(1)
                .help(detail ?? text)
            Spacer(minLength: AOMSpace.x1)
            Button(actionTitle, action: action)
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.small)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: 32)
        .background(tone.color.opacity(0.08))
        .overlay(alignment: .bottom) { AOMDivider() }
        .accessibilityElement(children: .combine)
    }
}
