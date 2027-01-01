import AOMCore
import AppKit

/// 9.5.1: what is used of each coding agent, beside AOM's icon: its app's own
/// icon in a small ring of the agent's colour, that fills clockwise from the
/// top. The figures are in the tooltip and in the panel.
enum AOMAgentRings {
    private static let allowance = String(repeating: "0", count: MenuBarTokenLine.budget)

    /// Stands in the title where the rings go.
    static let mark = "\u{FFFC}"

    static func width(count: Int) -> CGFloat {
        CGFloat(count) * AOMSize.menuRing + CGFloat(max(0, count - 1)) * AOMSize.menuRingGap
    }

    /// 9.18 (AOM-PERF-01): how wide words are in the menu bar's font. The
    /// allowance and every word beside the icon were set in type again with
    /// each reading; they are the same few all day.
    @MainActor private static var widths: (font: NSFont, points: [String: CGFloat])?

    @MainActor static func points(_ text: String, in font: NSFont) -> CGFloat {
        if let widths, widths.font == font, let known = widths.points[text] { return known }
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        if widths?.font != font || (widths?.points.count ?? 0) > 300 { widths = (font, [:]) }
        widths?.points[text] = width
        return width
    }

    /// Keep the existing 34-character allowance, expressed in font points when
    /// the title includes an attachment. A ring is wider than its placeholder.
    @MainActor static func compose(live: String?, tokens: [(MenuBarToken, String)], pinned: String?,
                                   count: Int, font: NSFont) -> (text: String, folded: [MenuBarToken]) {
        guard count > 0 else { return MenuBarTokenLine.compose(live: live, tokens: tokens, pinned: pinned) }
        func points(_ text: String) -> CGFloat { Self.points(text, in: font) }
        let budget = Int(points(allowance))
        return MenuBarTokenLine.compose(live: live, tokens: tokens, pinned: pinned, budget: budget) { text in
            let parts = text.components(separatedBy: mark)
            let letters = parts.reduce(CGFloat.zero) { $0 + points($1) }
            return Int(ceil(letters + CGFloat(parts.count - 1) * width(count: count)))
        }
    }

    /// The title with the rings in it. The words keep the menu bar's colour.
    @MainActor static func title(_ text: String, rings: [AgentRing], font: NSFont) -> NSAttributedString {
        let title = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let place = (text as NSString).range(of: mark)
        guard place.location != NSNotFound, !rings.isEmpty else { return title }
        let image = flat(rings) { agent in
            AOMAgentMark.icon(agent) ?? NSImage(systemSymbolName: agent.symbol, accessibilityDescription: agent.name)
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height).rounded() / 2, width: image.size.width, height: image.size.height)
        title.replaceCharacters(in: place, with: NSAttributedString(attachment: attachment))
        return title
    }

    /// 9.5.3: the rings as pixels, made once for a reading. A figure beside them
    /// that moves every two seconds had macOS draw the whole title up to four
    /// times, and each time every app's icon was read and scaled down again.
    @MainActor static func flat(_ rings: [AgentRing], icon: @MainActor (CodingAgent) -> NSImage?) -> NSImage {
        let icons = rings.map { icon($0.agent) }
        if let made, made.rings == rings, made.icons.elementsEqual(icons, by: { $0 === $1 }) { return made.image }
        let drawn = image(rings) { agent in zip(rings, icons).first { $0.0.agent == agent }?.1 }
        let flat = NSImage(size: drawn.size)
        for scale in 1...2 {
            guard let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(drawn.size.width) * scale, pixelsHigh: Int(drawn.size.height) * scale,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
                                                bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .displayP3) else { return drawn }
            pixels.size = drawn.size
            guard let context = NSGraphicsContext(bitmapImageRep: pixels) else { return drawn }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            drawn.draw(in: NSRect(origin: .zero, size: drawn.size))
            flat.addRepresentation(pixels)
        }
        made = (rings, icons, flat)
        return flat
    }

    @MainActor private static var made: (rings: [AgentRing], icons: [NSImage?], image: NSImage)?

    /// Use the icon’s own colours. A missing icon falls back to the panel symbol.
    @MainActor static func image(_ rings: [AgentRing], icon: @MainActor (CodingAgent) -> NSImage? = AOMAgentMark.icon) -> NSImage {
        let icons = rings.map { icon($0.agent) }
        let side = AOMSize.menuRing, step = side + AOMSize.menuRingGap
        let size = NSSize(width: width(count: rings.count), height: side)
        let image = NSImage(size: size, flipped: false) { _ in
            for (index, ring) in rings.enumerated() { draw(ring, icon: icons[index], in: CGRect(x: CGFloat(index) * step, y: 0, width: side, height: side)) }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(_ ring: AgentRing, icon: NSImage?, in frame: CGRect) {
        let width = AOMSize.menuRingLine, color = NSColor(ring.agent.tint.bottomColor)
        if let icon {
            let inset = (frame.width - AOMSize.menuRingIcon) / 2
            icon.draw(in: frame.insetBy(dx: inset, dy: inset), from: .zero, operation: .sourceOver, fraction: 1)
        }
        let track = NSBezierPath(ovalIn: frame.insetBy(dx: width / 2, dy: width / 2))
        guard let percent = ring.percent else {
            // Dots: there is no reading, which isn't 0 %.
            track.lineWidth = width
            track.lineCapStyle = .round
            track.setLineDash([0.1, 3.9], count: 2, phase: 0)
            color.setStroke()
            track.stroke()
            return
        }
        track.lineWidth = percent == 0 ? width * 0.75 : width
        // Without an arc beside it the track alone says 0 %.
        color.withAlphaComponent(percent == 0 ? 0.75 : 0.38).setStroke()
        track.stroke()
        guard percent > 0 else { return }
        let share = CGFloat(min(100, percent)) / 100, arc = NSBezierPath()
        arc.appendArc(withCenter: CGPoint(x: frame.midX, y: frame.midY), radius: (frame.width - width) / 2,
                      startAngle: 90, endAngle: 90 - 360 * share, clockwise: true)
        arc.lineWidth = width
        color.setStroke()
        arc.stroke()
        guard icon == nil, percent >= 100 else { return }
        color.setFill()
        NSBezierPath(ovalIn: frame.insetBy(dx: width + 1.5, dy: width + 1.5)).fill()
    }
}

extension CodingAgent {
    /// The colour the agent is known by, in the menu bar and in the panel. 3:1
    /// on a light menu bar and on a dark one.
    var tint: AOMTint {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .antigravity: .antigravity
        case .harness: .harness
        }
    }
}
