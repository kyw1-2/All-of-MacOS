import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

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
        /// What the scan read of it, to tell it from the others at the press.
        let shelf: AOMMenuShelfItem
        var id: String { "menubar.\(pid).\(index)" }
    }

    /// Reads off the main thread; each app answers within a short timeout.
    /// 7.8 (Codex MB-01): the Shelf's walk, so Battery, Sound, Control
    /// Center and the clock are four named rows, not four "MenuBarAgent".
    /// 9.3.1: it ends with the task that asked; leaving the screen left it
    /// asking every other app that runs.
    static func scan() async -> [Item] {
        let aliases = await MainActor.run { AOMMenuBarAliasStore.shared.aliases }
        let read = Task.detached(priority: .userInitiated) { () -> [Item] in
            guard AXIsProcessTrusted() else { return [] }
            let own = ProcessInfo.processInfo.processIdentifier
            var items: [Item] = []
            for app in NSWorkspace.shared.runningApplications where !app.isTerminated && app.processIdentifier != own {
                guard !Task.isCancelled else { return [] }
                let flat = AOMMenuShelfProbe.flatItems(pid: app.processIdentifier).items
                var counts: [String: Int] = [:]
                for entry in flat where !entry.node.identifier.isEmpty { counts[entry.node.identifier, default: 0] += 1 }
                for (index, entry) in flat.enumerated() {
                    let child = entry.element
                    let raw = [entry.node.title, entry.node.description, AOMAX.string(child, kAXHelpAttribute) ?? ""].first { !$0.isEmpty }
                    let point = AOMAX.point(child, kAXPositionAttribute) ?? .zero
                    let name = app.localizedName ?? app.bundleIdentifier ?? "App"
                    let shelf = AOMMenuShelfItem(pid: app.processIdentifier, ownerBundleID: app.bundleIdentifier ?? "pid:\(app.processIdentifier)",
                                                 ownerName: name, title: raw ?? name, axIdentifier: entry.node.identifier,
                                                 ordinal: index, siblings: flat.count,
                                                 identifierIsUnique: (counts[entry.node.identifier] ?? 0) <= 1,
                                                 axDescription: entry.node.description)
                    let alias = shelf.stableKey.flatMap { aliases[$0]?.name }.flatMap { $0.isEmpty ? nil : $0 }
                    items.append(Item(pid: app.processIdentifier, appName: name, bundleID: app.bundleIdentifier,
                                      title: alias ?? shelf.baseName, index: index, x: point.x,
                                      detail: shelf.detail, shelf: shelf))
                }
            }
            // Right to left, as they sit in the menu bar.
            return items.sorted { $0.x > $1.x }
        }
        return await withTaskCancellationHandler { await read.value } onCancel: { read.cancel() }
    }

    /// Opens the item's menu (AXShowMenu where the item offers it, else one
    /// press). 9.3.1: found again by the shelf's rule, by its identifier or by
    /// its place among as many. It went by the place alone, so once an app had
    /// shown or taken away an icon since the list was read, ↩ opened the next.
    @discardableResult
    static func press(_ item: Item) -> Bool {
        let list = AOMMenuShelfProbe.flatItems(pid: item.pid).items
        let live = list.map { AOMMenuShelfPolicy.Live(identifier: $0.node.identifier, title: $0.node.title) }
        guard let index = AOMMenuShelfPolicy.resolve(item.shelf, in: live) else { return false }
        let target = list[index]
        AXUIElementSetMessagingTimeout(target.element, 0.2)
        let action = target.node.actions.contains("AXShowMenu") ? "AXShowMenu" : kAXPressAction as String
        return opened(AXUIElementPerformAction(target.element, action as CFString))
    }

    /// Pure (9.3.1): many apps answer when their menu is closed again. Waited
    /// for that long, an open menu was announced as "Couldn't Open".
    static func opened(_ answer: AXError) -> Bool { answer == .success || answer == .cannotComplete }
}
