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
            if let marker = view as? Marker, marker.window === root.window, !marker.name.isEmpty {
                // A nonclipping NSView may report an ancestor's whole viewport
                // in local coordinates, larger than this marker's bounds.
                let visible = marker.bounds.intersection(marker.visibleRect)
                guard !visible.isEmpty else { return }
                var state = marker.facts
                state["size"] = [Double(marker.bounds.width), Double(marker.bounds.height)]
                state["visible"] = [Double(visible.width), Double(visible.height)]
                if marker.name == "launcher.favoriteUnavailable" {
                    state["keyWindow"] = marker.window?.isKeyWindow == true && marker.window === NSApp.keyWindow
                }
                if marker.name == "sidebar.footer" {
                    state["top"] = Double(marker.convert(marker.bounds, to: nil).maxY)
                } else if marker.name == "sidebar.last" {
                    observeSidebarRow(marker, in: root, state: &state)
                }
                sections[marker.name] = state
            }
            for child in view.subviews { walk(child) }
        }
        walk(root)
        return sections
    }

    // “Visible rows 0...16” included the last row even with the bottom of its
    // selection cut off. Measure the complete native row, not just its label.
    @MainActor private static func observeSidebarRow(_ marker: Marker, in root: NSView,
                                                      state: inout [String: Any]) {
        var ancestor = marker.superview
        while let view = ancestor, !(view is NSTableView) { ancestor = view.superview }
        guard let table = ancestor as? NSTableView else { return }
        let label = marker.convert(marker.bounds, to: table)
        let index = table.row(at: NSPoint(x: label.midX, y: label.midY))
        guard index >= 0 else { return }
        let row = table.rect(ofRow: index)
        let center = NSPoint(x: row.midX, y: row.midY)
        let hit = root.hitTest(table.convert(center, to: root.superview))
        state["last"] = index == table.numberOfRows - 1
        state["nativeSelected"] = table.selectedRowIndexes.contains(index)
        state["hittable"] = table.isEnabled && (hit === table || hit?.isDescendant(of: table) == true)
        state["rowHeight"] = Double(row.height)
        state["visibleHeight"] = Double(row.intersection(table.visibleRect).height)
        state["bottom"] = Double(table.convert(row, to: nil).minY)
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
