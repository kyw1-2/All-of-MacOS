import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

/// Every app's menu bar extra through Accessibility — including those the
/// notch hides — so the launcher can find one by name and open its menu.
enum PaletteMenuBarItems {
    struct Item: Equatable, Identifiable {
        let pid: pid_t
        let appName: String
        let bundleID: String?
        let title: String
        /// Its index among the app's extras, to find it again when pressed.
        let index: Int
        let x: CGFloat
        /// 7.8: the item's changing value (80 %, 18°C), when not its name.
        var detail: String? = nil
        var id: String { "menubar.\(pid).\(index)" }
    }

    /// Reads off the main thread; each app answers within a short timeout.
    /// 7.8 (Codex MB-01): the Shelf's walk, so Battery, Sound, Control
    /// Center and the clock are four named rows, not four "MenuBarAgent".
    static func scan() async -> [Item] {
        let aliases = await MainActor.run { AOMMenuBarAliasStore.shared.aliases }
        return await Task.detached(priority: .userInitiated) { () -> [Item] in
            guard AXIsProcessTrusted() else { return [] }
            let own = ProcessInfo.processInfo.processIdentifier
            var items: [Item] = []
            for app in NSWorkspace.shared.runningApplications where !app.isTerminated && app.processIdentifier != own {
                let flat = AOMMenuShelfProbe.flatItems(pid: app.processIdentifier).items
                var counts: [String: Int] = [:]
                for entry in flat where !entry.node.identifier.isEmpty { counts[entry.node.identifier, default: 0] += 1 }
                for (index, entry) in flat.enumerated() {
                    let child = entry.element
                    let raw = [entry.node.title, entry.node.description, string(child, kAXHelpAttribute) ?? ""].first { !$0.isEmpty }
                    var position: CFTypeRef?
                    var point = CGPoint.zero
                    if AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &position) == .success,
                       let value = position, CFGetTypeID(value) == AXValueGetTypeID() {
                        AXValueGetValue(value as! AXValue, .cgPoint, &point)
                    }
                    let name = app.localizedName ?? app.bundleIdentifier ?? "App"
                    let shelf = AOMMenuShelfItem(pid: app.processIdentifier, ownerBundleID: app.bundleIdentifier ?? "pid:\(app.processIdentifier)",
                                                 ownerName: name, title: raw ?? name, axIdentifier: entry.node.identifier,
                                                 ordinal: index, siblings: flat.count,
                                                 identifierIsUnique: (counts[entry.node.identifier] ?? 0) <= 1,
                                                 axDescription: entry.node.description)
                    let alias = shelf.stableKey.flatMap { aliases[$0]?.name }.flatMap { $0.isEmpty ? nil : $0 }
                    items.append(Item(pid: app.processIdentifier, appName: name, bundleID: app.bundleIdentifier,
                                      title: alias ?? shelf.baseName, index: index, x: point.x,
                                      detail: shelf.detail))
                }
            }
            // Right to left, as they sit in the menu bar.
            return items.sorted { $0.x > $1.x }
        }.value
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Opens the item's menu, found again by app and position in its list
    /// (AXShowMenu where the item offers it, else one press).
    @discardableResult
    static func press(_ item: Item) -> Bool {
        let list = AOMMenuShelfProbe.flatItems(pid: item.pid).items
        guard list.indices.contains(item.index) else { return false }
        let target = list[item.index]
        AXUIElementSetMessagingTimeout(target.element, 0.5)
        let action = target.node.actions.contains("AXShowMenu") ? "AXShowMenu" : kAXPressAction as String
        return AXUIElementPerformAction(target.element, action as CFString) == .success
    }
}
