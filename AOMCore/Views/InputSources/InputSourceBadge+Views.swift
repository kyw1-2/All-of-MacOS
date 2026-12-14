import AppKit
import ApplicationServices
import Carbon
import SwiftUI

public struct InputSourceBadgeView: View {
    public let glyph: String

    public var body: some View {
        Text(glyph)
            .font(.system(.title3, design: .rounded).weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
    }

    public init(glyph: String) { self.glyph = glyph }
}
