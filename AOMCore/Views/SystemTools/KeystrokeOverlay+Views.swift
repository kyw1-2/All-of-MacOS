import AppKit
import Carbon.HIToolbox
import SwiftUI

// 7.27: the SwiftUI views of KeystrokeOverlay.swift, moved out of Services/ so the
// service code holds no UI.

public struct KeystrokeOverlayView: View {
    @ObservedObject public var model: KeystrokeOverlay

    public var body: some View {
        HStack(spacing: 8) {
            ForEach(model.entries) { entry in
                Text(entry.text)
                    .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.horizontal, entry.isChip ? 10 : 2)
                    .padding(.vertical, entry.isChip ? 4 : 0)
                    .background(entry.isChip ? RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.16)) : nil)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.black.opacity(0.72)))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Keys pressed")
    }
}
