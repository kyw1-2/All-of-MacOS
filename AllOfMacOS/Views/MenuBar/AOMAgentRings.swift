import AOMCore
import AppKit

/// 9.5.1: what is used of each coding agent, beside AOM's icon: its app's own
/// icon in a small ring of the agent's colour, that fills clockwise from the
/// top. The figures are in the tooltip and in the panel.
enum AOMAgentRings {
    /// Stands in the title where the rings go.
    static let mark = "\u{FFFC}"

    /// The title with the rings in it. The words keep the menu bar's colour.
    @MainActor static func title(_ text: String, rings: [AgentRing], font: NSFont) -> NSAttributedString {
        let title = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let place = (text as NSString).range(of: mark)
        guard place.location != NSNotFound, !rings.isEmpty else { return title }
        let image = image(rings), attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = CGRect(x: 0, y: (font.capHeight - image.size.height).rounded() / 2, width: image.size.width, height: image.size.height)
        title.replaceCharacters(in: place, with: NSAttributedString(attachment: attachment))
        return title
    }

    /// Not a template: an app's icon has its colours. Without the app the ring
    /// is empty, and its middle fills at the limit.
    @MainActor static func image(_ rings: [AgentRing], icon: @MainActor (CodingAgent) -> NSImage? = AOMAgentMark.icon) -> NSImage {
        let icons = rings.map { icon($0.agent) }
        let side = AOMSize.menuRing, step = side + AOMSize.menuRingGap
        let size = NSSize(width: CGFloat(rings.count) * step - AOMSize.menuRingGap, height: side)
        let image = NSImage(size: size, flipped: false) { _ in
            for (index, ring) in rings.enumerated() { draw(ring, icon: icons[index], in: CGRect(x: CGFloat(index) * step, y: 0, width: side, height: side)) }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func draw(_ ring: AgentRing, icon: NSImage?, in frame: CGRect) {
        let width = AOMSize.menuRingLine, color = NSColor(ring.agent.tint.bottomColor).withAlphaComponent(ring.isOld ? 0.5 : 1)
        let track = NSBezierPath(ovalIn: frame.insetBy(dx: width / 2, dy: width / 2))
        track.lineWidth = width
        color.withAlphaComponent(color.alphaComponent * 0.3).setStroke()
        track.stroke()
        if let icon {
            let inset = (frame.width - AOMSize.menuRingIcon) / 2
            icon.draw(in: frame.insetBy(dx: inset, dy: inset), from: .zero, operation: .sourceOver, fraction: ring.isOld ? 0.5 : 1)
        }
        guard ring.percent > 0 else { return }
        let share = CGFloat(min(100, ring.percent)) / 100, arc = NSBezierPath()
        arc.appendArc(withCenter: CGPoint(x: frame.midX, y: frame.midY), radius: (frame.width - width) / 2,
                      startAngle: 90, endAngle: 90 - 360 * share, clockwise: true)
        arc.lineWidth = width
        color.setStroke()
        arc.stroke()
        guard icon == nil, ring.percent >= 100 else { return }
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
        }
    }
}
