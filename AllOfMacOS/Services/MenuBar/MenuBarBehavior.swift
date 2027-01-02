import AOMCore
import AppKit
import ApplicationServices

// AOM 7.10 — Bartender 7's General and Advanced settings, after its own
// preference panes (GeneralPreferences.nib, AdvancedPreferences.nib, decoded on
// Oracle for DeepSeek report 07): what shows hidden icons (a click or a
// scroll on empty menu bar space, a hover with its two delays), whether they
// come back in a bar below, how long a temporarily shown icon stays, showing
// every section while ⌘-dragging, the Bar when the menu bar has no room, and
// a wide display showing everything.

/// Every menu bar setting Bartender keeps in its General and Advanced panes.
enum MenuBarPrefs {
    private static var defaults: UserDefaults { .standard }

    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private static func double(_ key: String, _ fallback: Double) -> Double {
        defaults.object(forKey: key) as? Double ?? fallback
    }

    // "Show hidden menu bar items when:"
    static let clickEmptyKey = "AOMMenuBar.showOnEmptyClick"
    static var showOnEmptyClick: Bool {
        get { bool(clickEmptyKey, true) }
        set { defaults.set(newValue, forKey: clickEmptyKey) }
    }

    static let scrollKey = "AOMMenuBar.showOnScroll"
    static var showOnScroll: Bool {
        get { bool(scrollKey, false) }
        set { defaults.set(newValue, forKey: scrollKey) }
    }

    /// Hovering over empty menu bar space (the old "rest on the hide arrow" setting carries over).
    static var showOnHover: Bool {
        get { defaults.bool(forKey: "AOMMenuBarHider.hoverReveal") }
        set { defaults.set(newValue, forKey: "AOMMenuBarHider.hoverReveal") }
    }

    static let hoverShowKey = "AOMMenuBar.hoverShowDelay"
    static var hoverShowDelay: Double {
        get { double(hoverShowKey, 0.3) }
        set { defaults.set(min(5, max(0, newValue)), forKey: hoverShowKey) }
    }

    static let hoverHideKey = "AOMMenuBar.hoverHideDelay"
    static var hoverHideDelay: Double {
        get { double(hoverHideKey, 1) }
        set { defaults.set(min(10, max(0, newValue)), forKey: hoverHideKey) }
    }

    // Bar
    static let barAtMouseKey = "AOMMenuBar.barAtMouse"
    static var barAtMouse: Bool {
        get { bool(barAtMouseKey, false) }
        set { defaults.set(newValue, forKey: barAtMouseKey) }
    }

    /// "Hide the bar when your pointer leaves it" and after how long.
    static let barLeaveKey = "AOMMenuBar.barLeaveDelay"
    static var barLeaveDelay: Double {
        get { double(barLeaveKey, 1) }
        set { defaults.set(min(10, max(0.3, newValue)), forKey: barLeaveKey) }
    }

    static let barAutohideKey = "AOMMenuBar.barAutohide"
    static var barAutohide: Bool {
        get { bool(barAutohideKey, true) }
        set { defaults.set(newValue, forKey: barAutohideKey) }
    }

    // Advanced
    /// "Delay before hiding temporarily shown menu bar items from the Bar."
    static let temporaryKey = "AOMMenuBar.temporaryShowSeconds"
    static var temporaryShowSeconds: Double {
        get { double(temporaryKey, 15) }
        set { defaults.set(min(120, max(1, newValue)), forKey: temporaryKey) }
    }

    /// "When ⌘+dragging menu bar items, show all sections."
    static let commandDragKey = "AOMMenuBar.commandDragShowsAll"
    static var commandDragShowsAll: Bool {
        get { bool(commandDragKey, true) }
        set { defaults.set(newValue, forKey: commandDragKey) }
    }

    /// "The hidden section cannot be expanded as there isn't room … the Bar
    /// will show these items instead."
    static let barWhenFullKey = "AOMMenuBar.barWhenNoRoom"
    static var barWhenNoRoom: Bool {
        get { bool(barWhenFullKey, true) }
        set { defaults.set(newValue, forKey: barWhenFullKey) }
    }

    /// "Show all menu bar items when active screen is bigger than …" (0 = off).
    static let wideKey = "AOMMenuBar.showAllWiderThan"
    static var showAllWiderThan: Double {
        get { double(wideKey, 0) }
        set { defaults.set(max(0, newValue), forKey: wideKey) }
    }

    /// The section a newly seen app's icons start in ("New Menu Bar Items" pill).
    static let newItemsKey = "AOMMenuBar.newItemsSection"
    static var newItemsSection: MenuBarSection {
        get { newItemsDestination(defaults.string(forKey: newItemsKey)) }
        set { defaults.set(newValue.rawValue, forKey: newItemsKey) }
    }

    static func newItemsDestination(_ saved: String?) -> MenuBarSection {
        saved.flatMap(MenuBarSection.init(rawValue:)) ?? .shown
    }

    /// The Hider's own icon ("Bartender menu bar icon").
    enum ToggleIcon: String, CaseIterable, Identifiable {
        case chevron, ellipsis, dot, line
        var title: String {
            switch self {
            case .chevron: return "Chevron"
            case .ellipsis: return "Dots"
            case .dot: return "Dot"
            case .line: return "Line"
            }
        }
        /// The picture while icons are hidden, and while they show.
        var symbols: (collapsed: String, expanded: String) {
            switch self {
            case .chevron: return ("chevron.left", "chevron.right")
            case .ellipsis: return ("ellipsis", "ellipsis.circle")
            case .dot: return ("circle.fill", "circle")
            case .line: return ("line.diagonal", "line.diagonal.arrow")
            }
        }
    }

    static let toggleIconKey = "AOMMenuBar.toggleIcon"
    static var toggleIcon: ToggleIcon {
        get { ToggleIcon(rawValue: defaults.string(forKey: toggleIconKey) ?? "") ?? .chevron }
        set { defaults.set(newValue.rawValue, forKey: toggleIconKey) }
    }

    /// The Setup guide was finished or dismissed ("Do not show this welcome message again").
    static let setupKey = "AOMMenuBar.setupDone"
    static var setupDone: Bool {
        get { defaults.bool(forKey: setupKey) }
        set { defaults.set(newValue, forKey: setupKey) }
    }

    /// Apps seen with menu bar icons, so a new one can start in `newItemsSection`.
    static let seenKey = "AOMMenuBar.seenApps"
    static var seenApps: Set<String> {
        get { Set(defaults.stringArray(forKey: seenKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: seenKey) }
    }
}

/// One editing gate for the lane's draggable default and its keyboard picker.
struct MenuBarPlacementState: Equatable {
    let hidingOn: Bool
    let reading: Bool
    let readOnly: Bool

    var canChangeDestination: Bool { hidingOn && !reading && !readOnly }
    var destinationHelp: String {
        if readOnly { return "Icon placement is read-only on this Mac." }
        if !hidingOn { return "Turn on hiding to choose where newly seen icons go." }
        if reading { return "Wait for the menu bar scan to finish." }
        return "This applies to newly seen apps, not the icons already arranged."
    }
}

/// Pure decisions, kept out of the event monitors for the tests.
enum MenuBarTriggerPolicy {
    /// The menu bar's band on a screen (AppKit coordinates). A hidden menu bar
    /// (auto-hide) has no band in `visibleFrame`; the top 24 pt count then.
    static func band(screen: CGRect, visibleMaxY: CGFloat) -> CGRect {
        let height = max(24, screen.maxY - visibleMaxY)
        return CGRect(x: screen.minX, y: screen.maxY - height, width: screen.width, height: height)
    }

    /// The roles from the element under the pointer up through its
    /// ancestors: empty space only when none of them is an item (Gemini 7.10:
    /// custom icons nest groups inside their AXMenuBarItem).
    static func isEmptySpace(chain: [String]) -> Bool {
        let itemRoles: Set<String> = ["AXMenuBarItem", "AXMenuExtra", "AXMenuItem", "AXButton", "AXImage", "AXStaticText"]
        return !chain.contains { itemRoles.contains($0) }
    }

    /// Hidden icons fit when the space left for icons (right of the notch, or
    /// right of the app's menus) holds them beside the shown ones.
    static func hasRoom(hiddenWidth: CGFloat, shownWidth: CGFloat, available: CGFloat) -> Bool {
        hiddenWidth + shownWidth + 16 <= available
    }

    /// Show everything on a display at least this wide (0 = never).
    static func showsAll(screenWidth: CGFloat, threshold: Double) -> Bool {
        threshold > 0 && Double(screenWidth) >= threshold
    }

    /// Apps never placed by the user start where the "New Menu Bar Items" pill is.
    static func sections(running: [String], stored: [String: MenuBarSection], seen: Set<String>,
                         newItems: MenuBarSection) -> [String: MenuBarSection] {
        guard newItems != .shown, !seen.isEmpty else { return stored }
        var out = stored
        for bundle in running where out[bundle] == nil && !seen.contains(bundle) && !MenuBarSectionStore.systemOwners.contains(bundle) {
            out[bundle] = newItems
        }
        return out
    }
}

/// How far the front app's menus reach (File, Edit … on the left), cached
/// per front app for a few seconds: it is asked on every reveal.
enum MenuBarAppMenus {
    @MainActor private static var cache: (pid: pid_t, screen: CGFloat, maxX: CGFloat, at: TimeInterval)?

    /// The width the menus take from the screen's left edge.
    @MainActor
    static func maxX(on screen: NSScreen) -> CGFloat {
        let fallback: CGFloat = 400
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return fallback }
        let now = ProcessInfo.processInfo.systemUptime
        if let cache, cache.pid == app.processIdentifier, cache.screen == screen.frame.minX, now - cache.at < 5 { return cache.maxX }
        let element = AOMAX.app(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        // Each element has a limit of its own (9.2): the app's doesn't cover them.
        guard let bar = AOMAX.element(element, kAXMenuBarAttribute), AXUIElementSetMessagingTimeout(bar, 0.25) == .success,
              let items = AOMMenuShelfProbe.attribute(bar, kAXChildrenAttribute as CFString) as? [AXUIElement],
              let last = items.last, AXUIElementSetMessagingTimeout(last, 0.25) == .success,
              let frame = AOMMenuShelfProbe.frame(last) else { return fallback }
        let value = frame.maxX - screen.frame.minX
        cache = (app.processIdentifier, screen.frame.minX, value, now)
        return value
    }
}

/// What lies under a point of the menu bar (Accessibility hit test), off the
/// main thread.
///
/// 9.2: the limit is on each element found, never on the system-wide one:
/// that one's holds for every element of the whole app without its own. After
/// the first click on the menu bar, AOM's window moves failed after a quarter
/// second in any app that was busy, until AOM was opened again.
enum MenuBarHitTest {
    /// An answer this late is to a click the person has forgotten.
    static let latest: TimeInterval = 1

    private static func role(_ element: AXUIElement) -> String? {
        AOMMenuShelfProbe.attribute(element, kAXRoleAttribute as CFString) as? String
    }

    /// One question at a time, so quick hovers don't pile up.
    private static let queue = DispatchQueue(label: "aom.menubar.hittest", qos: .userInitiated)

    /// True when the point (Accessibility coordinates, top-left origin) is
    /// menu bar space with no item or app menu under it. Unknown answers
    /// count as not empty.
    static func isEmpty(atAX point: CGPoint) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        var element: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
        // Over nothing at all (the empty bar belongs to no app's tree).
        guard result == .success, var current = element else { return result == .noValue }
        var chain: [String] = []
        for _ in 0..<6 {
            AXUIElementSetMessagingTimeout(current, 0.25)
            if let role = role(current) { chain.append(role) }
            guard let parent = AOMAX.element(current, kAXParentAttribute) else { break }
            current = parent
        }
        return MenuBarTriggerPolicy.isEmptySpace(chain: chain)
    }

    /// Asks off the main thread and answers on it.
    @MainActor
    static func whenEmpty(at point: CGPoint, then: @escaping @MainActor () -> Void) {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let ax = CGPoint(x: point.x, y: primary - point.y)
        let asked = ProcessInfo.processInfo.systemUptime
        queue.async {
            guard isEmpty(atAX: ax), ProcessInfo.processInfo.systemUptime - asked < latest else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { then() } }
        }
    }
}

/// Bartender's ways to show hidden icons without aiming at the hide arrow, plus the
/// ⌘-drag and wide-display rules. Global mouse monitors only watch; the
/// click or scroll still reaches the menu bar. Only the events a setting
/// needs are watched (pointer moves only while hover is on).
@MainActor
final class MenuBarTriggers {
    static let shared = MenuBarTriggers()

    private var monitor: Any?
    /// Gemini 7.10: global monitors miss events sent to AOM itself (its
    /// Settings window in front), so the same handler also watches locally.
    private var localMonitor: Any?
    private var mask: NSEvent.EventTypeMask = []
    private var activationObserver: NSObjectProtocol?
    private var arrangeEnd: DispatchWorkItem?
    private var screenObserver: NSObjectProtocol?
    /// The menu bar band of each screen, refreshed when displays change.
    private var bands: [CGRect] = []
    private var hoverWork: DispatchWorkItem?
    private var hoverHideWork: DispatchWorkItem?
    /// Shown by a hover; hidden again when the pointer leaves the menu bar.
    private var revealedByHover = false
    /// ⌘-drag in progress with every section shown.
    private var arranging = false
    private var settleUntil: TimeInterval = 0
    /// Don't let an older scheduled collapse undo a user's new drag.
    private(set) var arrangementRevision = 0
    var settling: Bool {
        arranging || ProcessInfo.processInfo.systemUptime < settleUntil
    }
    private var lastScroll: TimeInterval = 0
    /// Shown everything because the display is wide.
    private(set) var wideHold = false

    func start() {
        guard screenObserver == nil else { return }
        readBands()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                MenuBarTriggers.shared.readBands()
                MenuBarTriggers.shared.applyWideRule()
            }
        }
        reconfigure()
        applyWideRule()
    }

    func stop(pausing: Bool = false) {
        for item in [monitor, localMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(item) }
        monitor = nil
        localMonitor = nil
        mask = []
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        arrangeEnd?.cancel()
        arrangeEnd = nil
        hoverWork?.cancel()
        hoverHideWork?.cancel()
        hoverWork = nil
        hoverHideWork = nil
        revealedByHover = false
        arranging = false
        settleUntil = 0
        arrangementRevision &+= 1
        if !pausing { wideHold = false }
    }

    /// Pure: the events the current settings need. Clicks are always
    /// watched while hiding (the clock hand-off needs them).
    static func mask(click: Bool, scroll: Bool, hover: Bool, commandDrag: Bool) -> NSEvent.EventTypeMask {
        var mask: NSEvent.EventTypeMask = [.leftMouseDown]
        if commandDrag { mask.insert(.leftMouseUp) }
        if scroll { mask.insert(.scrollWheel) }
        if hover { mask.formUnion([.mouseMoved, .leftMouseDragged]) }
        _ = click
        return mask
    }

    /// Re-installs the monitor when a setting changed what it must watch.
    func reconfigure() {
        guard screenObserver != nil, MenuBarHider.shared.isRunning else { return }
        if !MenuBarPrefs.showOnHover {
            hoverWork?.cancel(); hoverWork = nil
            hoverHideWork?.cancel(); hoverHideWork = nil
            revealedByHover = false
        }
        if arranging, !MenuBarPrefs.commandDragShowsAll { endArranging() }
        let wanted = Self.mask(click: MenuBarPrefs.showOnEmptyClick, scroll: MenuBarPrefs.showOnScroll,
                               hover: MenuBarPrefs.showOnHover, commandDrag: MenuBarPrefs.commandDragShowsAll)
        guard wanted != mask || monitor == nil else { return }
        for item in [monitor, localMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(item) }
        mask = wanted
        monitor = NSEvent.addGlobalMonitorForEvents(matching: wanted) { event in
            MainActor.assumeIsolated { MenuBarTriggers.shared.receive(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: wanted) { event in
            // Clicks on AOM's own menu bar items (the hide arrow has its own action) and
            // on the Bar are not menu bar space.
            let own = event.window.map { String(describing: type(of: $0)).contains("StatusBar") || $0 is MenuBarStripPanel } ?? false
            if !own { MainActor.assumeIsolated { MenuBarTriggers.shared.receive(event) } }
            return event
        }
    }

    private func receive(_ event: NSEvent) {
        // 9.2: almost every move and scroll is somewhere else, and says so
        // before the event is made into one of Core Graphics'.
        if [.mouseMoved, .leftMouseDragged, .scrollWheel].contains(event.type), !revealedByHover, hoverWork == nil,
           !inBar(NSEvent.mouseLocation) { return }
        // AOM's own synthetic clicks (item hotkeys, ⌘-drag moves) are not the user's.
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) == SyntheticInput.selfTag { return }
        var delta: CGFloat = 0
        // Scroll fields only on scroll events (they raise on others); the
        // momentum after a swipe is ignored, and the direction is the
        // fingers' (natural scrolling flips the numbers).
        if event.type == .scrollWheel, event.momentumPhase.isEmpty {
            let raw = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
            delta = event.isDirectionInvertedFromDevice ? -raw : raw
        }
        handle(event.type, flags: event.modifierFlags, scroll: delta)
    }

    private func readBands() {
        bands = NSScreen.screens.map { MenuBarTriggerPolicy.band(screen: $0.frame, visibleMaxY: $0.visibleFrame.maxY) }
    }

    private static func screen(at point: CGPoint) -> NSScreen? { NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } }

    fileprivate func inBar(_ point: CGPoint) -> Bool { bands.contains { $0.contains(point) } }

    private func handle(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags, scroll: CGFloat) {
        let hider = MenuBarHider.shared
        guard hider.isRunning else { return }
        let point = NSEvent.mouseLocation
        switch type {
        case .leftMouseDown:
            guard inBar(point) else { return }
            if flags.contains(.command) {
                arrangementRevision &+= 1
                settleUntil = ProcessInfo.processInfo.systemUptime + 1.2
                if MenuBarPrefs.commandDragShowsAll { beginArranging() }
                return
            }
            // macOS 27 ignores the clock while anything is hidden: hand it over.
            if MenuBarNativeHiding.shared.handleClockClick(at: point) { return }
            guard MenuBarPrefs.showOnEmptyClick else { return }
            let revision = arrangementRevision
            MenuBarHitTest.whenEmpty(at: point) { [weak self] in
                guard self?.arrangementRevision == revision, MenuBarPrefs.showOnEmptyClick else { return }
                MenuBarHider.shared.toggleFromTrigger(on: Self.screen(at: point))
            }
        case .leftMouseUp:
            if arranging { endArranging() }
        case .scrollWheel:
            guard abs(scroll) > 0.5, inBar(point) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastScroll > 0.6 else { return }
            lastScroll = now
            // Scrolling down (or right) shows, up (or left) hides — as in Bartender.
            if scroll < 0 { hider.revealFromTrigger(on: Self.screen(at: point)) } else { hider.hideFromTrigger() }
        case .mouseMoved, .leftMouseDragged:
            if inBar(point) { pointerInBar() } else if revealedByHover || hoverWork != nil { pointerLeftBar() }
        default:
            break
        }
    }

    private func pointerInBar() {
        hoverHideWork?.cancel()
        hoverHideWork = nil
        guard MenuBarHider.shared.isCollapsed, hoverWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverWork = nil
            let now = NSEvent.mouseLocation
            guard self.inBar(now), MenuBarHider.shared.isCollapsed, NSEvent.pressedMouseButtons == 0 else { return }
            let revision = self.arrangementRevision
            MenuBarHitTest.whenEmpty(at: now) {
                // The answer can come late: only if the pointer is still there.
                let triggers = MenuBarTriggers.shared
                guard triggers.arrangementRevision == revision, triggers.inBar(NSEvent.mouseLocation),
                      MenuBarHider.shared.isCollapsed else { return }
                triggers.revealByHover()
            }
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MenuBarPrefs.hoverShowDelay, execute: work)
    }

    /// Shown by resting the pointer (on empty space or on the hide arrow): hidden again
    /// when it leaves the menu bar for the hover-hide delay.
    func revealByHover() {
        guard screenObserver != nil, MenuBarPrefs.showOnHover else { return }
        revealedByHover = true
        MenuBarHider.shared.revealFromTrigger(on: Self.screen(at: NSEvent.mouseLocation))
    }

    private func pointerLeftBar() {
        hoverWork?.cancel()
        hoverWork = nil
        guard revealedByHover, hoverHideWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverHideWork = nil
            guard !self.inBar(NSEvent.mouseLocation) else { return }
            // Gemini 7.10: the hover opened the Bar and the pointer went down
            // into it — the Bar's own leave timer decides, not this one.
            if MenuBarStripController.shared.isVisible { self.revealedByHover = false; return }
            // A menu or popover of a shown icon is open: look again shortly.
            guard !MenuBarHider.isMenuBarBusy() else { self.pointerLeftBar(); return }
            self.revealedByHover = false
            MenuBarHider.shared.hideFromTrigger()
        }
        hoverHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.2, MenuBarPrefs.hoverHideDelay), execute: work)
    }

    /// ⌘ held on the menu bar: every section shows so icons can be dragged.
    private func beginArranging() {
        arrangeEnd?.cancel()
        arrangeEnd = nil
        guard !arranging else { return }
        arranging = true
        MenuBarHider.shared.showAllForArranging()
    }

    private func endArranging() {
        arranging = false
        settleUntil = ProcessInfo.processInfo.systemUptime + 1.2
        // A moment for macOS to settle the drop, then back to how it was
        // (a second ⌘-drag in that moment cancels it).
        let work = DispatchWorkItem { MenuBarHider.shared.endArranging() }
        arrangeEnd = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    /// "Show all menu bar items when active screen is bigger than …".
    func applyWideRule() {
        guard screenObserver != nil else { return }
        let threshold = MenuBarPrefs.showAllWiderThan
        if threshold > 0, activationObserver == nil {
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { MenuBarTriggers.shared.applyWideRule() }
            }
        } else if threshold <= 0, let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
        guard threshold > 0 || wideHold else { return }
        let mouse = NSEvent.mouseLocation
        let width = NSScreen.containing(mouse)?.frame.width ?? 0
        let wide = MenuBarTriggerPolicy.showsAll(screenWidth: width, threshold: threshold)
        guard wide != wideHold else { return }
        wideHold = wide
        if wide { MenuBarHider.shared.expand(all: true, holdOpen: true) } else { MenuBarHider.shared.collapse(quiet: true) }
    }
}

/// Bartender's presets: a named copy of every app's section, applied over
/// the default layout and removable ("Remove Applied Preset").
enum MenuBarPresets {
    struct Preset: Codable, Equatable, Identifiable {
        var name: String
        var sections: [String: MenuBarSection]
        var id: String { name }
    }

    static let listKey = "AOMMenuBar.presets"
    static let appliedKey = "AOMMenuBar.appliedPreset"
    /// The default layout kept while a preset is applied.
    static let baseKey = "AOMMenuBar.presetBase"

    /// Read again only when the stored list is another one (9.2): the rules
    /// ask for the names with every change of the app in front.
    static var all: [Preset] { read(.standard) ?? [] }

    static func read(_ defaults: UserDefaults) -> [Preset]? {
        guard let object = defaults.object(forKey: listKey) else { return [] }
        guard let data = object as? Data else { return nil }
        if let known = known.value, known.data == data { return known.list }
        guard let list = try? JSONDecoder().decode([Preset].self, from: data) else { return nil }
        known.value = (data, list)
        return list
    }

    private static let known = AOMLocked<(data: Data, list: [Preset])?>(nil)

    @discardableResult
    static func update(in defaults: UserDefaults = .standard, _ change: ([Preset]) -> [Preset]) -> Bool {
        guard let list = read(defaults), let data = try? JSONEncoder().encode(change(list)) else { return false }
        defaults.set(data, forKey: listKey)
        return true
    }

    static var applied: String? { UserDefaults.standard.string(forKey: appliedKey) }

    /// Pure: a new list with `preset` added or replacing one of the same name.
    static func upserting(_ preset: Preset, into list: [Preset]) -> [Preset] {
        var out = list.filter { $0.name.caseInsensitiveCompare(preset.name) != .orderedSame }
        out.append(preset)
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    static func saveCurrent(as name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return update { upserting(Preset(name: trimmed, sections: MenuBarSectionStore.all), into: $0) }
    }

    /// False, here and below, when what is stored can't be read: then nothing
    /// is changed (9.18: and the page says so). An applied preset is taken
    /// off first, so that none stays applied that isn't there any more.
    @MainActor
    @discardableResult
    static func delete(_ name: String) -> Bool {
        guard read(.standard) != nil, applied != name || removeApplied() else { return false }
        return update { list in list.filter { $0.name != name } }
    }

    /// 7.40.2: Undo for Delete Preset: the preset comes back, applied again
    /// when it was the applied one.
    @MainActor
    @discardableResult
    static func restore(_ preset: Preset, wasApplied: Bool) -> Bool {
        guard update({ upserting(preset, into: $0) }) else { return false }
        return !wasApplied || apply(preset.name)
    }

    @MainActor
    @discardableResult
    static func apply(_ name: String) -> Bool {
        guard let preset = all.first(where: { $0.name == name }) else { return false }
        MenuBarSceneMonitor.shared.manualChoice()
        install(preset)
        return true
    }

    @MainActor
    static func install(_ preset: Preset) {
        if applied == nil, let data = try? JSONEncoder().encode(MenuBarSectionStore.all) {
            UserDefaults.standard.set(data, forKey: baseKey)
        }
        MenuBarSectionStore.replaceAll(preset.sections)
        UserDefaults.standard.set(preset.name, forKey: appliedKey)
        MenuBarLayoutModel.shared.reloadSections()
        MenuBarHider.shared.reapply()
    }

    @MainActor
    @discardableResult
    static func removeApplied() -> Bool {
        guard removeFromLayout() else { return false }
        MenuBarSceneMonitor.shared.manualChoice()
        return true
    }

    @MainActor
    static func removeFromLayout() -> Bool {
        guard applied != nil else { return true }
        if let object = UserDefaults.standard.object(forKey: baseKey) {
            guard let data = object as? Data,
                  let base = try? JSONDecoder().decode([String: MenuBarSection].self, from: data) else { return false }
            MenuBarSectionStore.replaceAll(base)
        }
        UserDefaults.standard.removeObject(forKey: appliedKey)
        UserDefaults.standard.removeObject(forKey: baseKey)
        MenuBarLayoutModel.shared.reloadSections()
        MenuBarHider.shared.reapply()
        return true
    }
}
