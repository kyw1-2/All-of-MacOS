import AppKit
import ApplicationServices
import SwiftUI

// 7.27: the SwiftUI views of MissionControlOverlayService.swift, moved out of Services/ so the
// service code holds no UI.

/// The ✕ button rendered inside a tile-sized click-through panel; only the
/// button itself intercepts clicks, the rest passes through to Mission Control.
public struct MissionControlTileOverlay: View {
    public let onHover: (Bool) -> Void
    public let onClose: () -> Void
    @State private var hovering = false

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).allowsHitTesting(false)
                Button { onClose() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(.white, .black.opacity(0.55))
                        .shadow(radius: 3)
                }
                .buttonStyle(.plain)
                .frame(width: 26, height: 26)
                .offset(x: 10, y: 10)
                .opacity(hovering ? 1 : 0)
                .onHover { hovering in
                    onHover(hovering)
                    self.hovering = hovering
                }
                .accessibilityLabel("Close window")
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    public init(onHover: @escaping (Bool) -> Void, onClose: @escaping () -> Void) { self.onHover = onHover; self.onClose = onClose }
}
