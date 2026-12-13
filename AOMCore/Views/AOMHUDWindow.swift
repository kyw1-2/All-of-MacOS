import AppKit
import SwiftUI

/// 7.25: HUD windows without the window-server shadow.
///
/// A borderless panel with `hasShadow = true` gets a 1 px dark outline from
/// the window server in Dark Mode, drawn round whatever shape the window has
/// — the "faint black frame" round the gesture, Focus and microphone HUDs.
/// Reproduced on macOS 27 with the HUDs' own setup: the outline goes when the
/// window has no shadow. So a HUD window has none and draws a soft shadow of
/// its own, outside the card only (a translucent card would otherwise show
/// the shadow through it), in a transparent margin large enough that the blur
/// never reaches the window's edge (a clipped blur is a square edge again).
///
/// 7.54: the same holds for every borderless window — the launcher, the menu
/// bar panel, Clipboard, What's New, the bars and the pins showed square black
/// corners round their rounded surfaces. None of them asks for the shadow; the
/// surfaces draw a hairline rim (`aomFloatingGlass`) instead.
public enum AOMHUDWindow {
    /// Transparent space round the card for the drawn shadow: blur radius 10
    /// plus a 4 pt drop is about 24 pt, so 32 leaves room.
    public static let margin: CGFloat = 32

    /// Borderless, transparent, no window shadow. 7.54.1: every borderless window with a rounded surface — the HUDs,
    /// the launcher, the menu bar panel, Clipboard, the bars, the pins.
    public static func configure(_ window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
    }

    public static func passivePanel(size: NSSize, level: NSWindow.Level, position: NSWindow.CollectionBehavior = .stationary,
                             shadow: Bool = false, lazy: Bool = false) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: lazy)
        configure(panel)
        panel.hasShadow = shadow
        panel.level = level
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, position]
        return panel
    }

    /// The window size for a card of `card` size.
    public static func windowSize(card: NSSize) -> NSSize {
        NSSize(width: card.width + margin * 2, height: card.height + margin * 2)
    }

    /// Mask for a behind-window `NSVisualEffectView`: the same continuous
    /// rounded rectangle SwiftUI draws, so blur, tint and rim share one edge
    /// (until 7.24 the blur had circular corners and the rim continuous ones,
    /// leaving slivers of bare material at each corner).
    public static func cardMask(size: NSSize, radius: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
    }
}

/// Everything except the card: where the drawn shadow may show.
public struct AOMHUDOutsideCard: Shape {
    public var radius: CGFloat
    public var margin: CGFloat

    public func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .path(in: rect.insetBy(dx: margin, dy: margin)))
        return path
    }
}

/// The soft shadow of a HUD card, drawn outside the card only. Fills a frame
/// `margin` larger than the card on every side.
public struct AOMHUDShadowRing: View {
    public var radius: CGFloat
    public var margin: CGFloat = AOMHUDWindow.margin

    public var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.black)
            .padding(margin)
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .shadow(color: .black.opacity(0.10), radius: 1, y: 0.5)
            .mask(AOMHUDOutsideCard(radius: radius, margin: margin).fill(style: FillStyle(eoFill: true)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    public init(radius: CGFloat, margin: CGFloat = AOMHUDWindow.margin) { self.radius = radius; self.margin = margin }
}

extension View {
    /// A HUD card's drawn shadow plus the transparent margin it needs. Use
    /// with a panel set up by `AOMHUDWindow.configure` that ignores the
    /// mouse: shadow pixels are not transparent to clicks.
    public func aomHUDShadow(radius: CGFloat) -> some View {
        background(AOMHUDShadowRing(radius: radius).padding(-AOMHUDWindow.margin))
            .padding(AOMHUDWindow.margin)
    }
}
