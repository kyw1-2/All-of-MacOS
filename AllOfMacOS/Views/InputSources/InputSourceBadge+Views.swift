import AppKit
import ApplicationServices
import Carbon
import SwiftUI

// 7.27: the SwiftUI views of InputSourceBadge.swift, moved out of Services/ so the
// service code holds no UI.

struct InputSourceBadgeView: View {
    let glyph: String

    var body: some View {
        Text(glyph)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
    }
}
