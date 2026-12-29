import AOMCore
import AppKit
import SwiftUI

// MARK: - Compact status strip

/// Let the reason wrap rather than hiding the blocked operation or its fix.
struct AOMStatusStrip: View {
    let tone: AOMTone
    let text: String
    var detail: String?
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: tone.symbol)
                .aomText(AOMFont.callout.weight(.semibold), tone.color)
                .accessibilityHidden(true)
            Text(text)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .help(detail ?? text)
            Spacer(minLength: AOMSpace.x1)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.small)
                    .fixedSize()
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: 32)
        .background(tone.color.opacity(0.08))
        .overlay(alignment: .bottom) { AOMDivider() }
        .accessibilityElement(children: .contain)
    }
}
