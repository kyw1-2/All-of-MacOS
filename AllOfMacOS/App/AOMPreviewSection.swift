#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit
import SwiftUI

/// Window-local evidence, not the requested route. The snapshot can only
/// report a marker still attached behind a rendered, visible view. Names and
/// values describe fixture state, never user-entered or hardware data.
struct AOMPreviewSection: NSViewRepresentable {
    static var enabled: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-journey")
    }

    @Environment(\.colorScheme) private var colorScheme
    let name: String
    let facts: [String: Any]

    final class Marker: NSView {
        var name = ""
        var facts: [String: Any] = [:]
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker { Marker() }

    func updateNSView(_ view: Marker, context: Context) {
        view.name = name
        view.facts = facts
        view.facts["appearance"] = colorScheme == .dark ? "dark" : "light"
    }

    @MainActor static func read(in root: NSView) -> [String: [String: Any]] {
        guard enabled else { return [:] }
        var sections: [String: [String: Any]] = [:]
        @MainActor func walk(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0 else { return }
            if let marker = view as? Marker, marker.window === root.window,
               !marker.name.isEmpty, !marker.visibleRect.isEmpty {
                var state = marker.facts
                state["size"] = [Double(marker.bounds.width), Double(marker.bounds.height)]
                state["visible"] = [Double(marker.visibleRect.width), Double(marker.visibleRect.height)]
                sections[marker.name] = state
            }
            for child in view.subviews { walk(child) }
        }
        walk(root)
        return sections
    }
}

extension View {
    @MainActor @ViewBuilder
    func aomPreviewSection(_ name: String, _ facts: @autoclosure () -> [String: Any]) -> some View {
        if AOMPreviewSection.enabled {
            let values = facts()
            background { AOMPreviewSection(name: name, facts: values).allowsHitTesting(false).accessibilityHidden(true) }
        } else {
            self
        }
    }
}
#endif
