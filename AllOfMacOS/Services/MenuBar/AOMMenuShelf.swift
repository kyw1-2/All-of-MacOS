import AOMCore
import AppKit
import SwiftUI
import ApplicationServices
import Combine

// macOS 27 merges many status items into a single WindowServer "Menubar"
// surface. Enumerate the owning accessibility menus instead of assuming that
// each extra has a CGWindow and moving unrelated apps' windows off-screen.
// The shelf NEVER changes another process's menu-bar item position.
struct AOMMenuShelfItem: Identifiable, Equatable {
    let pid: pid_t
    let ownerBundleID: String
    let ownerName: String
    let title: String
    let axIdentifier: String
    let ordinal: Int
    /// 7.6: how many items the app had in this scan, and whether this item's
    /// identifier was the only one of its kind in the app.
    var siblings = 1
    var identifierIsUnique = true
    /// Where the item sits (screen points, top-left origin), when AX says.
    var frame: CGRect? = nil
    /// 7.8 (MB-01): the item's accessibility description and whether it
    /// opens its menu with AXShowMenu (else it is pressed).
    var axDescription = ""
    var canShowMenu = false
    /// Process incarnation that was observed before the AX walk. Not persisted.
    var process: AOMRunningProcessIdentity? = nil
    /// An ordinal, title or unique identifier cannot prove identity after an
    /// incomplete source walk, even if a later walk happens to be complete.
    var scanComplete = true

    /// The Layout inspector promises a particular menu, not the item currently
    /// occupying an ordinal. A partial original scan never vouches for a unique ID.
    var canOpenIdentifiedMenu: Bool {
        scanComplete && canShowMenu && identifierIsUnique && !axIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && pid > 0 && !ownerBundleID.isEmpty && !ownerBundleID.hasPrefix("pid:")
    }

    /// 7.8: what macOS's own item is (Battery, Sound, Control Center, Clock).
    var identity: AOMMenuBarIdentity? {
        AOMMenuBarIdentity.identify(ownerBundleID: ownerBundleID, identifier: axIdentifier, description: axDescription)
    }

    /// 7.8 (MB-02): the key a person's name and symbol are saved under —
    /// the identifier, or for a system item its function, or a description
    /// that doesn't change. nil: nothing stable to remember it by.
    var stableKey: String? {
        if !axIdentifier.isEmpty && identifierIsUnique { return "\(ownerBundleID)|ax:\(axIdentifier)" }
        if let identity { return "\(ownerBundleID)|sys:\(identity.name)" }
        let text = axDescription.isEmpty ? title : axDescription
        if !text.isEmpty, !AOMMenuBarIdentity.isChanging(text), !text.hasPrefix("Item ") { return "\(ownerBundleID)|desc:\(text)" }
        return nil
    }

    /// 7.8: the name before a person renames it: the system function, a
    /// steady title, or the app's name when the title is a changing value.
    var baseName: String {
        if let identity { return identity.name }
        if title.isEmpty || title.hasPrefix("Item ") || AOMMenuBarIdentity.isChanging(title) { return ownerName }
        return title
    }

    /// The item's current value when it isn't its name (80 %, 18°C).
    var detail: String? {
        let text = !title.isEmpty ? title : axDescription
        return text.isEmpty || text == baseName ? nil : text
    }

    @MainActor var alias: AOMMenuBarAlias? { AOMMenuBarAliasStore.shared.alias(for: stableKey) }
    @MainActor var displayName: String { alias?.name.flatMap { $0.isEmpty ? nil : $0 } ?? baseName }
    /// A symbol of the person's, else the system item's; nil: the app's icon.
    @MainActor var displaySymbol: String? { alias?.symbol.flatMap { $0.isEmpty ? nil : $0 } ?? identity?.symbol }
    @MainActor var group: String? { alias?.group.flatMap { $0.isEmpty ? nil : $0 } }

    /// One scan's row: the app and the item's place in it (7.6, Codex MB01:
    /// two items sharing an identifier are two rows).
    var id: String { "\(ownerBundleID)|\(pid)|#\(ordinal)" }

    /// What a pin remembers across scans: the identifier when it names one
    /// item, else the place — never the title, which changes (18°C → 19°C).
    var pinKey: String {
        !axIdentifier.isEmpty && identifierIsUnique ? "\(ownerBundleID)|ax:\(axIdentifier)" : "\(ownerBundleID)|pos:\(ordinal)"
    }
}

enum AOMMenuShelfPolicy {
    static func ordered(_ items: [AOMMenuShelfItem], pinned: Set<String>, query: String) -> [AOMMenuShelfItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var unique = Set<String>()
        let single = items.filter { unique.insert($0.id).inserted }
        return (q.isEmpty ? single : HangulLayoutConverter.found(q) { q in
            single.filter { $0.title.lowercased().contains(q) || $0.baseName.lowercased().contains(q)
                || PaletteApplications.isCalled($0.ownerName, id: $0.ownerBundleID, q) }
        }).sorted {
                let a = pinned.contains($0.pinKey), b = pinned.contains($1.pinKey)
                if a != b { return a }
                let lhs = $0.ownerName.localizedStandardCompare($1.ownerName)
                if lhs != .orderedSame { return lhs == .orderedAscending }
                return $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
    }

    /// One item read back just before it is pressed.
    struct Live: Equatable {
        let identifier: String
        let title: String
    }

    /// Open Menu requires a unique AX identifier on both complete walks.
    /// Never enter the shelf's legacy ordinal fallback for that request.
    static func resolve(_ item: AOMMenuShelfItem, in live: [Live], truncated: Bool = false,
                        requireMenuID: Bool = false) -> Int? {
        guard item.scanComplete, !truncated, live.count <= 30 else { return nil }
        if requireMenuID {
            guard item.canOpenIdentifiedMenu else { return nil }
            let matches = live.indices.filter { live[$0].identifier == item.axIdentifier }
            return matches.count == 1 ? matches[0] : nil
        }
        if !item.axIdentifier.isEmpty {
            let matches = live.indices.filter { live[$0].identifier == item.axIdentifier }
            // A lone match counts only if the identifier was unique when scanned;
            // a twin that closed must not hand its click to the other (Gemini 7.6).
            if matches.count == 1, item.identifierIsUnique { return matches[0] }
            return matches.contains(item.ordinal) && live.count == item.siblings ? item.ordinal : nil
        }
        // No identifier: the same place in a list of the same length (a title may change).
        guard live.count == item.siblings, live.indices.contains(item.ordinal), live[item.ordinal].identifier.isEmpty else { return nil }
        return item.ordinal
    }

    /// System extras first, then apps by name; processes macOS doesn't let
    /// have a menu bar item go last, so a long list doesn't spend the
    /// deadline on them.
    static func orderedApps(_ running: [NSRunningApplication]) -> [AOMMenuShelfApp] {
        orderApps(running, pid: { $0.processIdentifier }, bundle: { $0.bundleIdentifier },
                  name: { $0.localizedName }, prohibited: { $0.activationPolicy == .prohibited },
                  process: { AOMRunningProcessIdentity($0) })
    }

    /// Snapshot each LaunchServices property once before comparing. A
    /// missing localized name sorts as empty even if the label falls back
    /// to a bundle identifier. Preserve input order for ties.
    static func orderApps<App>(_ running: [App], pid: (App) -> pid_t, bundle: (App) -> String?,
                               name: (App) -> String?, prohibited: (App) -> Bool,
                               process identity: (App) -> AOMRunningProcessIdentity? = { _ in nil }) -> [AOMMenuShelfApp] {
        var rows: [(rank: Int, sortName: String, app: AOMMenuShelfApp)] = []
        rows.reserveCapacity(running.count)
        for app in running {
            let process = pid(app)
            guard process > 0 else { continue }
            let identifier = bundle(app), label = name(app)
            let id = identifier ?? ""
            let system = id.hasPrefix("com.apple.MenuBarAgent") || id.hasPrefix("com.apple.controlcenter")
                || id.hasPrefix("com.apple.systemuiserver")
            let rank = system ? 0 : (prohibited(app) ? 2 : 1)
            let row = AOMMenuShelfApp(pid: process, bundleID: identifier ?? "pid:\(process)", name: label ?? identifier ?? "App",
                                      process: identity(app))
            rows.append((rank, label ?? "", row))
        }
        rows.sort { $0.rank == $1.rank ? $0.sortName < $1.sortName : $0.rank < $1.rank }
        return rows.map { $0.app }
    }

    /// The center of the physical top edge: appropriate for a notched screen,
    /// but never the user's regular document or browser content.
    static func hoverArea(of screen: CGRect) -> CGRect {
        guard screen.width > 300, screen.height > 300 else { return .null }
        let half = min(180, screen.width * 0.18)
        return CGRect(x: screen.midX - half, y: screen.maxY - 24, width: half * 2, height: 24)
    }
}

struct AOMMenuShelfApp: Sendable {
    let pid: pid_t
    let bundleID: String
    let name: String
    var process: AOMRunningProcessIdentity? = nil

    /// The raw fallback may be a bundle ID or a PID, not a display name.
    var scanName: String { name.isEmpty || name == bundleID ? "Unnamed app" : name }
}

/// Accessibility requests must never block AppKit's main thread.
/// A response uses immutable identifiers, not retained foreign AXUIElements:
/// the target is resolved again immediately before it is pressed.
enum AOMMenuShelfProbe {
    /// Shared with the menu bar triggers (7.10 review: one AX read helper).
    static func attribute(_ el: AXUIElement, _ key: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, key, &value) == .success ? value : nil
    }

    private static func string(_ el: AXUIElement, _ key: CFString) -> String {
        attribute(el, key) as? String ?? ""
    }

    /// Unsupported attributes are normal on leaf nodes. A timed-out or failed
    /// read, unlike an absent attribute, cannot establish that an ID is unique.
    private static func scanned(_ el: AXUIElement, _ key: CFString, truncated: inout Bool) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(el, key, &value)
        if status == .success { return value }
        if status != .attributeUnsupported && status != .noValue { truncated = true }
        return nil
    }

    private static func children(_ el: AXUIElement, truncated: inout Bool) -> [AXUIElement] {
        guard let value = scanned(el, kAXChildrenAttribute as CFString, truncated: &truncated) else { return [] }
        guard let items = value as? [AXUIElement] else { truncated = true; return [] }
        return items
    }

    /// The extras bar's direct children.
    private static func roots(pid: pid_t, truncated: inout Bool) -> [AXUIElement] {
        let app = AOMAX.app(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        // AXExtrasMenuBar works for normal status items and Apple menu extras.
        if let bar = scanned(app, "AXExtrasMenuBar" as CFString, truncated: &truncated),
           CFGetTypeID(bar) == AXUIElementGetTypeID() {
            let menu = bar as! AXUIElement
            AXUIElementSetMessagingTimeout(menu, 0.12)
            return children(menu, truncated: &truncated)
        }
        // Some hosts publish extras under their ordinary AXMenuBar instead.
        if let bar = scanned(app, kAXMenuBarAttribute as CFString, truncated: &truncated),
           CFGetTypeID(bar) == AXUIElementGetTypeID() {
            let menu = bar as! AXUIElement
            AXUIElementSetMessagingTimeout(menu, 0.12)
            let items = children(menu, truncated: &truncated)
            return items.filter { scanned($0, kAXSubroleAttribute as CFString, truncated: &truncated) as? String == "AXMenuExtra" }
        }
        return []
    }

    private static func actions(_ element: AXUIElement, truncated: inout Bool) -> [String] {
        var names: CFArray?
        let status = AXUIElementCopyActionNames(element, &names)
        if status == .success { return names as? [String] ?? [] }
        if status != .actionUnsupported && status != .noValue { truncated = true }
        return []
    }

    /// An element read for the walk, with the elements under it.
    private struct Read {
        var node: AOMMenuExtraNode
        let element: AXUIElement
        var children: [Read]
    }

    /// Reads one element; walks into it only when it is a container
    /// (nothing to press, no name of its own) — at most `budget` more reads.
    private static func read(_ element: AXUIElement, depth: Int, budget: inout Int, truncated: inout Bool) -> Read {
        AXUIElementSetMessagingTimeout(element, 0.1)
        func text(_ key: CFString) -> String {
            scanned(element, key, truncated: &truncated) as? String ?? ""
        }
        var node = AOMMenuExtraNode(role: text(kAXRoleAttribute as CFString),
                                    subrole: text(kAXSubroleAttribute as CFString),
                                    title: text(kAXTitleAttribute as CFString),
                                    description: text(kAXDescriptionAttribute as CFString),
                                    identifier: text(kAXIdentifierAttribute as CFString),
                                    actions: actions(element, truncated: &truncated))
        var kids: [Read] = []
        let container = !node.isActionable && node.subrole != "AXMenuExtra" && (depth > 0 || !node.isNamed)
        if container, budget > 0 {
            let descendants = children(element, truncated: &truncated)
            let limit = depth < 3 ? min(8, budget) : 0
            if descendants.count > limit { truncated = true }
            for child in descendants.prefix(limit) where budget > 0 {
                budget -= 1
                kids.append(read(child, depth: depth + 1, budget: &budget, truncated: &truncated))
            }
        }
        node.children = kids.map(\.node)
        return Read(node: node, element: element, children: kids)
    }

    /// 7.8 (MB-01): the app's items — a container's menu extras in its place.
    static func flatItems(pid: pid_t) -> (items: [(element: AXUIElement, node: AOMMenuExtraNode)], truncated: Bool) {
        var budget = 60
        var truncated = false
        let allRoots = roots(pid: pid, truncated: &truncated)
        let reads = allRoots.prefix(30).map { read($0, depth: 0, budget: &budget, truncated: &truncated) }
        let flat = AOMMenuExtraFlatten.items(reads.map(\.node))
        var out: [(element: AXUIElement, node: AOMMenuExtraNode)] = []
        for path in flat.paths {
            guard let first = path.first, reads.indices.contains(first) else { continue }
            var here = reads[first]
            var ok = true
            for index in path.dropFirst() {
                guard here.children.indices.contains(index) else { ok = false; break }
                here = here.children[index]
            }
            if ok { out.append((here.element, here.node)) }
        }
        return (out, truncated || allRoots.count > 30 || flat.truncated || budget <= 0 || out.count != flat.paths.count)
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attribute(element, kAXPositionAttribute as CFString), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attribute(element, kAXSizeAttribute as CFString), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    private static func title(_ node: AOMMenuExtraNode, element: AXUIElement, index: Int) -> String {
        if !node.title.isEmpty { return node.title }
        if !node.description.isEmpty { return node.description }
        let help = string(element, kAXHelpAttribute as CFString)
        return help.isEmpty ? "Item \(index + 1)" : help
    }

    /// Only the app is known for an unfinished walk. No missing icon is inferred.
    struct Gap: Equatable {
        enum Reason: String { case partial = "Partly read", deadline = "Not reached in time", limit = "Over the app limit" }
        let name: String
        let reason: Reason
    }

    struct Snapshot {
        var items: [AOMMenuShelfItem] = []
        var overLimit = 0
        var notStarted = 0
        var partialApps = 0
        var gaps: [Gap] = []
        var appsLeft: Int { overLimit + notStarted + partialApps }
        var notice: String? {
            guard appsLeft > 0 else { return nil }
            var reasons: [String] = []
            if overLimit > 0 { reasons.append("\(overLimit) over the app limit") }
            if notStarted > 0 { reasons.append("\(notStarted) not started in time") }
            if partialApps > 0 { reasons.append("\(partialApps) partly read") }
            return "Scan incomplete. " + reasons.joined(separator: ", ") + "."
        }
    }

    /// The deadline is checked before every item, not only between apps.
    static func snapshot(apps: [AOMMenuShelfApp], deadline: TimeInterval = 2.0, appLimit: Int = 90) -> Snapshot {
        let started = ProcessInfo.processInfo.systemUptime
        var result = Snapshot()
        let list = Array(apps.prefix(max(0, appLimit)))
        result.overLimit = max(0, apps.count - list.count)
        for (number, app) in list.enumerated() {
            if ProcessInfo.processInfo.systemUptime - started >= deadline {
                result.notStarted = list.count - number
                result.gaps += list[number...].map { Gap(name: $0.scanName, reason: .deadline) }
                break
            }
            if let process = app.process, !process.isCurrent {
                result.partialApps += 1
                result.gaps.append(Gap(name: app.scanName, reason: .partial))
                continue
            }
            let flat = flatItems(pid: app.pid)
            let elements = Array(flat.items.prefix(30))
            var found: [AOMMenuShelfItem] = []
            for (index, entry) in elements.enumerated() {
                if ProcessInfo.processInfo.systemUptime - started >= deadline { break }
                let element = entry.element
                AXUIElementSetMessagingTimeout(element, 0.1)
                found.append(AOMMenuShelfItem(pid: app.pid, ownerBundleID: app.bundleID, ownerName: app.name,
                                              title: title(entry.node, element: element, index: index),
                                              axIdentifier: entry.node.identifier, ordinal: index,
                                              siblings: elements.count, frame: frame(element),
                                              axDescription: entry.node.description,
                                              canShowMenu: entry.node.actions.contains("AXShowMenu"), process: app.process))
            }
            // Codex MB-01: a walk that stopped early marks the app as read in part.
            let changedProcess = app.process?.isCurrent == false
            let partial = changedProcess || found.count < flat.items.count || flat.truncated
            if partial {
                result.partialApps += 1
                result.gaps.append(Gap(name: app.scanName, reason: .partial))
            }
            if changedProcess { continue }
            var counts: [String: Int] = [:]
            for item in found where !item.axIdentifier.isEmpty { counts[item.axIdentifier, default: 0] += 1 }
            result.items += found.map { item in
                var copy = item
                // An app read only in part can't vouch that an identifier is unique.
                copy.identifierIsUnique = !partial && (counts[item.axIdentifier] ?? 0) <= 1
                copy.scanComplete = !partial
                return copy
            }
        }
        result.gaps += apps.dropFirst(list.count).map { Gap(name: $0.scanName, reason: .limit) }
        return result
    }

    /// A menu can disappear between the scan and the click. An AXPress
    /// can toggle a setting instead, so never substitute it for a promised menu.
    static func activationAction(expectedMenu: Bool, liveActions: [String]) -> String? {
        if liveActions.contains("AXShowMenu") { return "AXShowMenu" }
        return expectedMenu ? nil : kAXPressAction as String
    }

    /// Reads the app's items again and opens the one item that matches —
    /// its menu with AXShowMenu where it offers that, else one AXPress
    /// (Codex MB-01). A target that isn't one item for sure is never pressed.
    static func activate(_ item: AOMMenuShelfItem, requireMenuID: Bool = false, ticket: MenuBarInputTicket? = nil) -> Bool {
        // PID alone is not a retained process identity. A real source scan
        // always captures the NSRunningApplication before walking AX.
        guard !requireMenuID || item.canOpenIdentifiedMenu,
              item.scanComplete, item.process?.pid == item.pid, item.process?.isCurrent == true,
              item.pid > 0, AXIsProcessTrusted(), !ScreenLock.isLocked else { return false }
        let scan = flatItems(pid: item.pid)
        let live = scan.items.map { AOMMenuShelfPolicy.Live(identifier: $0.node.identifier, title: $0.node.title) }
        guard let index = AOMMenuShelfPolicy.resolve(item, in: live, truncated: scan.truncated,
                                                    requireMenuID: requireMenuID) else { return false }
        let target = scan.items[index]
        AXUIElementSetMessagingTimeout(target.element, 0.2)
        guard let action = activationAction(expectedMenu: item.canShowMenu, liveActions: target.node.actions),
              ticket?.current != false, item.process?.isCurrent == true,
              AXIsProcessTrusted(), !ScreenLock.isLocked else { return false }
        // 9.3.1: an app that answers when its menu is closed again opened it; the
        // notice "Not Opened" came up over the open menu.
        return PaletteMenuBarItems.opened(AXUIElementPerformAction(target.element, action as CFString))
    }
}

private final class AOMMenuShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Esc closes it, as every panel (9.3.1).
    override func cancelOperation(_ sender: Any?) { AOMMenuShelfController.shared.dismiss() }
}

/// Optional, on-demand secondary menu bar. An extra keyboard/mouse event tap
/// is never installed. The hover monitor is opt-in and only watches mouseMoved.
@MainActor
final class AOMMenuShelfController: ObservableObject {
    static let shared = AOMMenuShelfController()
    private static let pinnedKey = "AOMMenuShelfPinnedItems"
    private static let hoverKey = "AOMMenuShelfNotchHover"
    @Published private(set) var items: [AOMMenuShelfItem] = []
    @Published private(set) var loading = false
    @Published var query = ""
    @Published private(set) var message: String?
    @Published private(set) var pinned: Set<String> {
        didSet { UserDefaults.standard.set(Array(pinned).sorted(), forKey: Self.pinnedKey) }
    }
    @Published var hoverEnabled: Bool {
        didSet {
            UserDefaults.standard.set(hoverEnabled, forKey: Self.hoverKey)
            configureHover()
        }
    }

    private var panel: AOMMenuShelfPanel?
    private let worker = DispatchQueue(label: "com.kyw.aom.menubar-shelf-ax", qos: .userInitiated)
    private var scanGeneration = 0

    private init() {
        pinned = Set(UserDefaults.standard.stringArray(forKey: Self.pinnedKey) ?? [])
        hoverEnabled = UserDefaults.standard.bool(forKey: Self.hoverKey)
    }

    var visibleItems: [AOMMenuShelfItem] {
        AOMMenuShelfPolicy.ordered(items, pinned: pinned, query: query)
    }

    func installHoverIfEnabled() { configureHover() }

    func toggle() {
        if let panel, panel.isVisible { dismiss() }
        else { show() }
    }

    func show() {
        guard !ScreenLock.isLocked else { return }
        if panel == nil {
            let window = AOMMenuShelfPanel(
                contentRect: NSRect(x: 0, y: 0, width: 550, height: 398),
                styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                backing: .buffered, defer: false)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.isMovableByWindowBackground = true
            window.hidesOnDeactivate = false
            window.contentView = NSHostingView(rootView: AOMMenuShelfView(controller: self))
            panel = window
        }
        guard let panel else { return }
        let point = NSEvent.mouseLocation
        let screen = NSScreen.containing(point)
        if let screen {
            let visible = screen.visibleFrame
            let originX = max(visible.minX, min(screen.frame.midX - panel.frame.width / 2,
                                                visible.maxX - panel.frame.width))
            let originY = max(visible.minY, visible.maxY - panel.frame.height - 8)
            panel.setFrameOrigin(NSPoint(x: originX, y: originY))
        }
        panel.makeKeyAndOrderFront(nil)
        refresh()
    }

    /// 9.3.1: its view goes with it, once the click that closed it is over; it
    /// was drawn again, unseen, at each scan. `show` makes it and places it anew.
    func dismiss() {
        panel?.orderOut(nil)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, !panel.isVisible else { return }
                panel.contentView = nil
                self.panel = nil
            }
        }
    }

    /// Apps not read in the last scan (0: all were).
    @Published private(set) var appsLeft = 0

    func refresh() {
        // 7.6 (Codex MB03): a scan already running can't publish after this.
        scanGeneration &+= 1
        let generation = scanGeneration
        guard AXIsProcessTrusted() else {
            items = []; loading = false; appsLeft = 0
            // What was asked for can't be opened, now or by a later scan.
            pendingOpen = nil
            message = "Accessibility permission is required to list other apps' menu-bar controls."
            return
        }
        loading = true
        message = nil
        let ordered = AOMMenuShelfPolicy.orderedApps(NSWorkspace.shared.runningApplications)
        worker.async { [weak self] in
            let result = AOMMenuShelfProbe.snapshot(apps: ordered)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scanGeneration == generation else { return }
                guard AXIsProcessTrusted() else {
                    self.items = []; self.loading = false; self.appsLeft = 0
                    self.pendingOpen = nil
                    self.message = "Accessibility permission is required to list other apps' menu-bar controls."
                    return
                }
                self.items = result.items
                self.appsLeft = result.appsLeft
                self.loading = false
                defer { self.finishPendingOpen() }
                if let notice = result.notice {
                    self.message = notice
                } else if result.items.isEmpty {
                    self.message = "No accessible menu-bar items. macOS may not expose every third-party icon."
                }
            }
        }
    }

    func activate(_ item: AOMMenuShelfItem, retry: String = "Open the shelf and pick it again.", requireMenuID: Bool = false) {
        dismiss()
        let ticket = MenuBarInputTicket()
        worker.async { [weak self] in
            guard ticket.current else { return }
            let success = AOMMenuShelfProbe.activate(item, requireMenuID: requireMenuID, ticket: ticket)
            if !success, ticket.current {
                DispatchQueue.main.async {
                    self?.message = "Couldn't activate \(item.title); its menu-bar item may have moved or closed."
                    GestureHUD.shared.show(title: "Menu Bar Item Not Opened",
                                           detail: "\(item.title) moved, closed, or two items now match it. \(retry)")
                }
            }
        }
    }

    /// 7.8 (ME, MB-02): opens an item kept in AOM's menu by its lasting
    /// key. The inventory is read again first; an item that isn't there now
    /// (its app quit, two items match) is reported, and nothing else pressed.
    func open(stableKey key: String) {
        guard AXIsProcessTrusted() else {
            GestureHUD.shared.show(title: "Menu Bar Item", detail: "AOM needs Accessibility to open other apps' menu bar items.")
            return
        }
        pendingOpen = key
        // 9.2: the key names its app, so that one alone is read. Up to 90 apps
        // were, for two seconds, to open one item; now only when it isn't there.
        let owner = NSRunningApplication.runningApplications(withBundleIdentifier: String(key.prefix { $0 != "|" }))
        guard !owner.isEmpty else { refresh(); return }
        let apps = AOMMenuShelfPolicy.orderedApps(owner)
        worker.async { [weak self] in
            let found = AOMMenuShelfProbe.snapshot(apps: apps).items.filter { $0.stableKey == key }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingOpen == key else { return }
                guard found.count == 1 else { self.refresh(); return }
                self.pendingOpen = nil
                self.activate(found[0], retry: Self.keptItemRetry)
            }
        }
    }

    private static let keptItemRetry = "Check it in Menu Bar › Arrange Icons."
    private var pendingOpen: String?

    private func finishPendingOpen() {
        guard let key = pendingOpen else { return }
        pendingOpen = nil
        let matches = items.filter { $0.stableKey == key }
        if matches.count == 1 {
            activate(matches[0], retry: Self.keptItemRetry)
        } else {
            let name = AOMMenuBarAliasStore.shared.alias(for: key)?.name ?? "The item"
            GestureHUD.shared.show(title: "Menu Bar Item Not Found",
                                   detail: matches.isEmpty ? "\(name) isn't in the menu bar now." : "\(name) matches more than one item, so nothing was opened.")
        }
    }

    func togglePinned(_ item: AOMMenuShelfItem) {
        if pinned.contains(item.pinKey) { pinned.remove(item.pinKey) }
        else { pinned.insert(item.pinKey) }
    }

    func requestPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// 7.9: the top center opens the Bar (Bartender's show on hover); the
    /// searchable Shelf stays one click away in it and in the launcher.
    private func configureHover() {
        let center = AOMRestZones.Zone(area: AOMMenuShelfPolicy.hoverArea(of:), delay: 0.45) { [weak self] in
            guard self?.panel?.isVisible != true, !ScreenLock.isLocked, !MenuBarStripController.shared.isVisible else { return }
            MenuBarStripController.shared.show()
        }
        AOMRestZones.shared.set(hoverEnabled ? center : nil, for: "menu-bar")
    }
}
