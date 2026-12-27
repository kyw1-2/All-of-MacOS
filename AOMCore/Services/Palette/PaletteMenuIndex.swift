import AppKit
import ApplicationServices

/// One node of an app's menu bar as Accessibility reports it (or as a test
/// fixture builds it): a top-level menu, a submenu or an item.
public struct PaletteMenuNode {
    public var title: String
    public var isEnabled = true
    public var commandCharacter: String?
    /// kAXMenuItemModifier bits: Shift 1, Option 2, Control 4, no Command 8.
    public var commandModifiers: Int?
    /// A Carbon menu glyph (kMenuDeleteLeftGlyph …), for keys with no character.
    public var commandGlyph: Int?
    public var commandVirtualKey: Int?
    /// "✓" or "•" when the item is checked.
    public var markCharacter: String?
    public var children: [PaletteMenuNode] = []
    public var element: AXUIElement?

    public init(title: String, isEnabled: Bool = true, commandCharacter: String? = nil, commandModifiers: Int? = nil,
         commandGlyph: Int? = nil, commandVirtualKey: Int? = nil, markCharacter: String? = nil,
         children: [PaletteMenuNode] = [], element: AXUIElement? = nil) {
        self.title = title
        self.isEnabled = isEnabled
        self.commandCharacter = commandCharacter
        self.commandModifiers = commandModifiers
        self.commandGlyph = commandGlyph
        self.commandVirtualKey = commandVirtualKey
        self.markCharacter = markCharacter
        self.children = children
        self.element = element
    }
}

/// A menu item that can be chosen, flattened out of its menus.
public struct PaletteMenuItem: Identifiable, Equatable {
    /// Unique within one app's menus: the path, plus "#2" for repeats.
    public let id: String
    public let title: String
    /// The menus above the item: ["File", "Export"].
    public let path: [String]
    /// "⇧⌘S", in the HIG order ⌃⌥⇧⌘; nil when the item has none.
    public let shortcut: String?
    public let isEnabled: Bool
    public let isChecked: Bool
    /// "File › Export › PDF", made once: each letter typed looks at every item.
    public let fullPath: String

    public init(id: String, title: String, path: [String], shortcut: String?, isEnabled: Bool, isChecked: Bool) {
        self.id = id
        self.title = title
        self.path = path
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.isChecked = isChecked
        fullPath = (path + [title]).joined(separator: " › ")
    }

    /// The top-level menu ("File").
    public var menu: String { path.first ?? "" }
}

public enum PaletteMenuFlattener {
    /// Every choosable item under `menus` (the menu bar's top-level menus,
    /// the Apple menu already left out). Separators, untitled custom views
    /// and the submenu items themselves are skipped; items inside submenus
    /// carry the submenu in their path. At most `limit` items.
    public static func flatten(_ menus: [PaletteMenuNode], limit: Int = 2000) -> [(item: PaletteMenuItem, element: AXUIElement?)] {
        var result: [(item: PaletteMenuItem, element: AXUIElement?)] = []
        var seen: [String: Int] = [:]
        func visit(_ node: PaletteMenuNode, path: [String], depth: Int) {
            guard result.count < limit, depth <= 6 else { return }
            let title = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            if !node.children.isEmpty {
                for child in node.children { visit(child, path: path + [title], depth: depth + 1) }
                return
            }
            let key = (path + [title]).joined(separator: "\u{1F}")
            let count = (seen[key] ?? 0) + 1
            seen[key] = count
            let item = PaletteMenuItem(
                id: count == 1 ? key : "\(key)#\(count)", title: title, path: path,
                shortcut: shortcut(character: node.commandCharacter, modifiers: node.commandModifiers,
                                   glyph: node.commandGlyph, virtualKey: node.commandVirtualKey),
                isEnabled: node.isEnabled,
                isChecked: !(node.markCharacter ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
            result.append((item, node.element))
        }
        for menu in menus {
            let title = menu.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            for child in menu.children { visit(child, path: [title], depth: 1) }
        }
        return result
    }

    // MARK: Shortcuts

    /// The key equivalent as macOS menus draw it: modifiers in ⌃⌥⇧⌘ order,
    /// then the key ("⇧⌘S", "⌥⌘←", "⌃F2"). Nil when the item has no key.
    public static func shortcut(character: String?, modifiers: Int?, glyph: Int?, virtualKey: Int?) -> String? {
        let key: String
        if let glyph, glyph != 0, let name = glyphNames[glyph] {
            key = name
        } else if let character, !character.isEmpty {
            key = displayKey(character)
        } else if let virtualKey, let name = virtualKeyNames[virtualKey] {
            key = name
        } else {
            return nil
        }
        let bits = modifiers ?? 0
        var text = ""
        if bits & 4 != 0 { text += "⌃" }
        if bits & 2 != 0 { text += "⌥" }
        if bits & 1 != 0 { text += "⇧" }
        if bits & 8 == 0 { text += "⌘" }
        return text + key
    }

    public static func displayKey(_ character: String) -> String {
        guard let scalar = character.unicodeScalars.first else { return character }
        switch scalar.value {
        case 0x08, 0x7F: return "⌫"
        case 0x0D: return "↩"
        case 0x03: return "⌤"
        case 0x09: return "⇥"
        case 0x1B: return "⎋"
        case 0x20: return "Space"
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF70F: return "F\(scalar.value - 0xF704 + 1)"
        case 0xF728: return "⌦"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        default: return character.uppercased()
        }
    }

    /// Carbon's menu glyphs (HIToolbox Menus.h) for keys without a character.
    public static let glyphNames: [Int: String] = {
        var names: [Int: String] = [0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "Space", 0x0A: "⌦", 0x0B: "↩", 0x0D: "↩",
                                    0x17: "⌫", 0x1B: "⎋", 0x1C: "⌧", 0x62: "⇞", 0x63: "⇪", 0x64: "←", 0x65: "→",
                                    0x66: "↖", 0x68: "↑", 0x69: "↘", 0x6A: "↓", 0x6B: "⇟", 0x8C: "⏏",
                                    0x87: "F13", 0x88: "F14", 0x89: "F15", 0x8F: "F16", 0x90: "F17", 0x91: "F18", 0x92: "F19"]
        for index in 0..<12 { names[0x6F + index] = "F\(index + 1)" }
        return names
    }()

    public static let virtualKeyNames: [Int: String] = [
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}

public enum PaletteMenuSearch {
    /// Items matching `query`, best first: the title counts more than the
    /// path, unavailable items sink, ties keep menu order.
    public static func results(_ items: [PaletteMenuItem], query: String, limit: Int = 30) -> [PaletteMenuItem] {
        guard let prepared = PaletteFuzzy.Query(query) else { return [] }
        return PaletteFuzzy.ranked(items, matching: prepared, limit: limit) { item, match in
            let unavailable = item.isEnabled ? 0 : 400
            match.consider(item.title, penalty: unavailable)
            match.consider(item.fullPath, penalty: unavailable + 60)
        }
    }

    /// The items that have a key equivalent, grouped by top-level menu in
    /// menu-bar order (the hold-⌘ shortcut sheet).
    public static func shortcutGroups(_ items: [PaletteMenuItem]) -> [(menu: String, items: [PaletteMenuItem])] {
        var order: [String] = []
        var groups: [String: [PaletteMenuItem]] = [:]
        for item in items where item.shortcut != nil {
            if groups[item.menu] == nil { order.append(item.menu) }
            groups[item.menu, default: []].append(item)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}

/// Reads an app's menu bar through Accessibility. Every call is bounded by
/// `AXDeadline` (per request and in all) and must run off the main thread.
public enum PaletteMenuReader {
    private static let attributes: [String] = [
        kAXTitleAttribute, kAXEnabledAttribute, "AXMenuItemCmdChar", "AXMenuItemCmdModifiers",
        "AXMenuItemCmdGlyph", "AXMenuItemCmdVirtualKey", "AXMenuItemMarkChar", kAXChildrenAttribute,
    ]

    /// The top-level menus of `pid` without the Apple menu, or nil when the
    /// app has no readable menu bar.
    public static func read(pid: pid_t, budget: TimeInterval = 1.5, maximumItems: Int = 2000) -> [PaletteMenuNode]? {
        let application = AOMAX.app(pid)
        let limit = AXDeadline(perRequest: 0.3, budget: budget)
        guard limit.allow(application), let menuBar = AOMAX.element(application, kAXMenuBarAttribute),
              limit.allow(menuBar), let barItems = children(menuBar) else { return nil }
        var count = 0
        var menus: [PaletteMenuNode] = []
        // The first menu-bar item is the Apple menu (About This Mac, Shut Down…).
        for barItem in barItems.dropFirst() {
            guard !limit.isSpent, !Task.isCancelled, var node = readItem(barItem, limit: limit, depth: 0, count: &count, maximum: maximumItems) else { continue }
            node.element = barItem
            menus.append(node)
        }
        return menus
    }

    private static func readItem(_ item: AXUIElement, limit: AXDeadline, depth: Int, count: inout Int,
                                 maximum: Int) -> PaletteMenuNode? {
        guard depth <= 6, count < maximum, !Task.isCancelled, limit.allow(item) else { return nil }
        count += 1
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(item, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0),
                                                     &values) == .success,
              let list = values as? [AnyObject], list.count == attributes.count else { return nil }
        func value(_ index: Int) -> AnyObject? {
            let raw = list[index]
            if CFGetTypeID(raw) == AXValueGetTypeID(), AXValueGetType(raw as! AXValue) == .axError { return nil }
            return raw
        }
        var node = PaletteMenuNode(title: value(0) as? String ?? "",
                                   isEnabled: value(1) as? Bool ?? true,
                                   commandCharacter: value(2) as? String,
                                   commandModifiers: (value(3) as? NSNumber)?.intValue,
                                   commandGlyph: (value(4) as? NSNumber)?.intValue,
                                   commandVirtualKey: (value(5) as? NSNumber)?.intValue,
                                   markCharacter: value(6) as? String,
                                   element: item)
        // A submenu: the item's one child is an AXMenu holding the items.
        if let children = value(7) as? [AXUIElement], let submenu = children.first, limit.allow(submenu),
           let entries = PaletteMenuReader.children(submenu) {
            node.children = entries.compactMap { readItem($0, limit: limit, depth: depth + 1, count: &count, maximum: maximum) }
        }
        return node
    }

    private static func children(_ parent: AXUIElement) -> [AXUIElement]? {
        AOMAX.attribute(parent, kAXChildrenAttribute) as? [AXUIElement]
    }

    /// How long a press waits for the app's answer.
    static let pressSeconds: TimeInterval = 0.6

    /// Presses a menu item (the same as choosing it).
    public static func press(_ element: AXUIElement) -> AXError {
        AXUIElementSetMessagingTimeout(element, Float(pressSeconds))
        let asked = ProcessInfo.processInfo.systemUptime
        let answer = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return outcome(answer, waited: ProcessInfo.processInfo.systemUptime - asked)
    }

    /// Pure (9.3.1): many apps answer only once the command has run, or once
    /// the dialog it opened is closed. No answer in the whole time means the
    /// press got there; read as "the app didn't respond", the item was found
    /// and chosen a second time (two new windows, two exports). An answer that
    /// fails at once is an old element, and is looked for again.
    static func outcome(_ answer: AXError, waited: TimeInterval) -> AXError {
        answer == .cannotComplete && waited >= pressSeconds * 0.8 ? .success : answer
    }
}

/// One app's flattened menus, as read at `readAt`.
public struct PaletteMenuSnapshot {
    public let pid: pid_t
    public let appName: String
    public let bundleID: String?
    public let version: String?
    public let items: [PaletteMenuItem]
    public let elements: [String: AXUIElement]
    public let readAt: Date

    public init(pid: pid_t, appName: String, bundleID: String?, version: String?, items: [PaletteMenuItem],
                elements: [String: AXUIElement], readAt: Date) {
        self.pid = pid; self.appName = appName; self.bundleID = bundleID; self.version = version; self.items = items
        self.elements = elements; self.readAt = readAt
    }
}

/// Menus of recently searched apps, read once and kept for a short time:
/// the palette reuses them for 60 s, the shortcut sheet (keys rarely change)
/// for 10 minutes. At most four apps are kept.
public final class PaletteMenuIndex: @unchecked Sendable {
    public static let shared = PaletteMenuIndex(watchingApps: true)

    public enum Failure: Error, Equatable {
        /// AOM may not use Accessibility.
        case notTrusted
        /// The app has no menu bar AOM can read (or it didn't answer in time).
        case unreadable
    }

    public static let paletteLifetime: TimeInterval = 60
    public static let sheetLifetime: TimeInterval = 600
    public static let capacity = 4

    private let lock = NSLock()
    private var cache: [pid_t: PaletteMenuSnapshot] = [:]
    private var recency: [pid_t] = []
    private var dropsLater = false
    public var now: () -> Date = Date.init
    /// Test seam: the reader (the real one asks Accessibility).
    public var reader: (pid_t) -> [PaletteMenuNode]? = { PaletteMenuReader.read(pid: $0) }
    public var isTrusted: () -> Bool = { AXIsProcessTrusted() }

    /// The shared one forgets an app's menus when the app quits.
    private init(watchingApps: Bool) {
        guard watchingApps else { return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
                                                          object: nil, queue: nil) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.invalidate(pid: app.processIdentifier)
        }
    }

    public convenience init() { self.init(watchingApps: false) }

    public func cached(pid: pid_t, maxAge: TimeInterval) -> PaletteMenuSnapshot? {
        lock.lock(); defer { lock.unlock() }
        dropOld()
        guard let snapshot = cache[pid], now().timeIntervalSince(snapshot.readAt) < maxAge else { return nil }
        return snapshot
    }

    /// The app's menus, from the cache when fresh enough, else read now, until
    /// the task that asked is cancelled. Call off the main thread.
    public func snapshot(pid: pid_t, appName: String, bundleID: String?, version: String?,
                  maxAge: TimeInterval = PaletteMenuIndex.paletteLifetime) -> Result<PaletteMenuSnapshot, Failure> {
        if let cached = cached(pid: pid, maxAge: maxAge), cached.version == version { return .success(cached) }
        guard isTrusted() else { return .failure(.notTrusted) }
        // One given up on is part of the menus: never kept as all of them.
        guard let menus = reader(pid), !Task.isCancelled else { return .failure(.unreadable) }
        let flat = PaletteMenuFlattener.flatten(menus)
        var elements: [String: AXUIElement] = [:]
        for entry in flat { if let element = entry.element { elements[entry.item.id] = element } }
        let snapshot = PaletteMenuSnapshot(pid: pid, appName: appName, bundleID: bundleID, version: version,
                                           items: flat.map(\.item), elements: elements, readAt: now())
        store(snapshot)
        return .success(snapshot)
    }

    public func invalidate(pid: pid_t) {
        lock.lock(); defer { lock.unlock() }
        cache[pid] = nil
        recency.removeAll { $0 == pid }
    }

    /// Under the lock: what nobody would use any more. An app's menus stayed,
    /// with every item's element, until four others had been read.
    private func dropOld() {
        let limit = now().addingTimeInterval(-Self.sheetLifetime)
        for (pid, snapshot) in cache where snapshot.readAt < limit {
            cache[pid] = nil
            recency.removeAll { $0 == pid }
        }
    }

    /// Looks again when the menus just read are past their time, whether or
    /// not anything asks for menus by then.
    private func dropLater() {
        guard !dropsLater else { return }
        dropsLater = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.sheetLifetime + 1) { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            self.dropsLater = false
            self.dropOld()
            if !self.cache.isEmpty { self.dropLater() }
        }
    }

    private func store(_ snapshot: PaletteMenuSnapshot) {
        lock.lock(); defer { lock.unlock() }
        dropLater()
        dropOld()
        cache[snapshot.pid] = snapshot
        recency.removeAll { $0 == snapshot.pid }
        recency.insert(snapshot.pid, at: 0)
        while recency.count > Self.capacity, let oldest = recency.popLast() { cache[oldest] = nil }
    }

    /// Chooses `item`: presses the element read with the snapshot, and when
    /// the app rebuilt its menus since (the element is gone), reads them
    /// again and presses the item at the same path. Call off the main thread.
    /// 9.6.2: no answer doesn't say that nothing ran, so only an element that
    /// is gone is looked for again; a new window or an export came twice.
    public func press(_ item: PaletteMenuItem, in snapshot: PaletteMenuSnapshot) -> AXError {
        if let element = snapshot.elements[item.id] {
            let result = PaletteMenuReader.press(element)
            if result != .invalidUIElement { return result }
        }
        invalidate(pid: snapshot.pid)
        guard let menus = reader(snapshot.pid) else { return .invalidUIElement }
        guard let fresh = PaletteMenuFlattener.flatten(menus).first(where: { $0.item.id == item.id }),
              let element = fresh.element else { return .invalidUIElement }
        return PaletteMenuReader.press(element)
    }

    public static func failureReason(_ error: AXError) -> String {
        switch error {
        case .apiDisabled: return "All of MacOS isn't allowed to use Accessibility"
        case .invalidUIElement: return "the menu item is no longer there"
        case .cannotComplete: return "the app didn't say whether it ran"
        case .actionUnsupported: return "the item can't be chosen this way"
        default: return "the app refused it (error \(error.rawValue))"
        }
    }
}
