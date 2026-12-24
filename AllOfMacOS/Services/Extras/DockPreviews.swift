import AOMCore
import AppKit
import ApplicationServices
import ScreenCaptureKit
import SwiftUI

/// 9.4 (A1): resting on an app's Dock icon shows its windows. The Dock itself
/// tells which icon the pointer is on, so nothing follows the pointer. The
/// windows are the switcher's, and so are their pictures. (DockDoor and
/// Vorssaint have the idea; none of their code is here.)
@MainActor
final class DockPreviews: AOMExtraService {
    static let delayKey = "AOMDockPreviews.delay"
    static let sizeKey = "AOMDockPreviews.size"
    static let skipsOneKey = "AOMDockPreviews.skipsOne"
    static let spared = AOMAppList(key: "AOMDockPreviews.spared")
    static let usualDelay = 0.3
    static let delays: ClosedRange<Double> = 0.1...1
    /// More are only counted.
    static let most = 8

    enum Size: String, CaseIterable {
        case small, medium, large
        var title: String { rawValue.capitalized }
        /// Never larger than the picture the switcher keeps.
        var picture: CGSize {
            switch self {
            case .small: CGSize(width: 128, height: 82)
            case .medium: AOMFeatureSize.switcherThumbnail
            case .large: CGSize(width: 232, height: 148)
            }
        }
        static func read(_ defaults: UserDefaults = .standard) -> Size {
            defaults.string(forKey: sizeKey).flatMap(Size.init(rawValue:)) ?? .medium
        }
    }

    /// Pure: whether the windows are worth a panel.
    nonisolated static func shows(_ count: Int, skipsOne: Bool) -> Bool { count > (skipsOne ? 1 : 0) }

    private struct Pointed: Equatable {
        var pid: pid_t
        var icon: CGRect
    }

    private var watch: DockWatch?
    private var pointed: Pointed?
    private var later: DispatchWorkItem?
    private var recovered: NSObjectProtocol?
    /// Told apart by number: windows that come late belong to another icon.
    private var asked = 0
    private var panel: DockPreviewPanel?
    private var leaving: Timer?
    private var leftAt: TimeInterval?
    private let clicks = EventMonitorBag()
    private var pictures: Task<Void, Never>?

    func start() {
        recovered = NotificationCenter.default.addObserver(forName: PermissionWatchdog.accessibilityRecovered, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.attach() }
        }
        attach()
    }

    func stop() {
        if let recovered { NotificationCenter.default.removeObserver(recovered) }
        recovered = nil
        watch = nil
        later?.cancel()
        pointed = nil
        close()
    }

    private func attach() {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview, AXIsProcessTrusted() else { return }
        watch = DockWatch(pointed: { [weak self] item, icon in self?.moved(to: item, icon) }, gone: { [weak self] in
            // It starts again by itself in a moment.
            self?.watch = nil
            self?.close()
            self?.attachSoon(tries: 10)
        })
        if watch == nil { attachSoon(tries: 3) }
    }

    private func attachSoon(tries: Int) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.recovered != nil, self.watch == nil else { return }
                self.watch = DockWatch(pointed: { [weak self] item, icon in self?.moved(to: item, icon) }, gone: { [weak self] in
                    self?.watch = nil
                    self?.close()
                    self?.attachSoon(tries: 10)
                })
                if self.watch == nil { self.attachSoon(tries: tries - 1) }
            }
        }
    }

    /// `icon`: in the window server's coordinates.
    private func moved(to item: DockItemMatcher.Item?, _ icon: CGRect) {
        guard AutomationGate.isOn, let item, NSEvent.pressedMouseButtons == 0, let app = DockLookup.running(item),
              !Self.spared.contains(app.bundleIdentifier) else {
            later?.cancel()
            pointed = nil
            return
        }
        let place = CGRect(x: icon.minX, y: AOMScreenCoords.primaryHeight - icon.maxY, width: icon.width, height: icon.height)
        let now = Pointed(pid: app.processIdentifier, icon: place)
        guard now != pointed else { return }
        pointed = now
        later?.cancel()
        if panel?.model.pid == now.pid { return }
        let stored = UserDefaults.standard.object(forKey: Self.delayKey) as? Double ?? Self.usualDelay
        // With one open, the next icon's comes sooner.
        let delay = panel == nil ? min(max(stored, Self.delays.lowerBound), Self.delays.upperBound) : 0.1
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.ask(app, now) } }
        later = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func ask(_ app: NSRunningApplication, _ place: Pointed) {
        guard pointed == place, !app.isTerminated else { return }
        asked += 1
        let number = asked
        let pid = app.processIdentifier, name = app.localizedName ?? "", bundleID = app.bundleIdentifier, isHidden = app.isHidden
        DispatchQueue.global(qos: .userInitiated).async {
            let entries = AOMAppWindows.entries(pid: pid, name: name, bundleID: bundleID, isHidden: isHidden)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.asked == number, self.pointed == place else { return }
                    self.show(entries, of: app, beside: place.icon)
                }
            }
        }
    }

    // MARK: The panel

    private func show(_ entries: [SwitcherEntry], of app: NSRunningApplication, beside icon: CGRect) {
        guard Self.shows(entries.count, skipsOne: UserDefaults.standard.bool(forKey: Self.skipsOneKey)),
              let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: icon.midX, y: icon.midY)) }) else {
            close()
            return
        }
        let model = DockPreviewModel(app: app, size: .read())
        model.seesWindows = CGPreflightScreenCaptureAccess()
        model.take(entries)
        model.chosen = { [weak self] card in self?.choose(card) }
        model.closes = { [weak self] card in self?.act(on: card) { SwitcherWindowActions.close($0) { _ in } } }
        model.minimizes = { [weak self] card in self?.act(on: card) { SwitcherWindowActions.setMinimized($0, true) { _ in } } }
        let side = AOMDockPlace.side
        let panel = self.panel ?? DockPreviewPanel()
        panel.show(model, beside: icon, side: side, on: screen.frame)
        if self.panel == nil {
            self.panel = panel
            SwitcherThumbnailCache.shared.opened()
            AOMHUDWindow.present(panel.window)
            // A click anywhere else, the icon included, ends it.
            clicks.addGlobal([.leftMouseDown, .rightMouseDown]) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookWhereThePointerIs() } }
            RunLoop.main.add(timer, forMode: .common)
            leaving = timer
        }
        leftAt = nil
        takePictures(model)
    }

    private func close() {
        asked += 1
        pictures?.cancel()
        pictures = nil
        clicks.removeAll()
        leaving?.invalidate()
        leaving = nil
        leftAt = nil
        guard let panel else { return }
        self.panel = nil
        SwitcherThumbnailCache.shared.closed()
        AOMHUDWindow.dismiss(panel.window)
    }

    private func lookWhereThePointerIs() {
        guard let panel else { return }
        if AOMDockPlace.keeps(NSEvent.mouseLocation, item: panel.icon, panel: panel.card, side: panel.side) || pointed.map({ $0.pid != panel.model.pid }) == true {
            leftAt = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let leftAt { if now - leftAt >= 0.25 { close() } } else { leftAt = now }
    }

    private func choose(_ card: DockPreviewModel.Card) {
        guard let app = panel?.model.app else { return }
        close()
        SwitcherWindowActions.bringForward(card.entry, app: app)
    }

    private func act(on card: DockPreviewModel.Card, _ action: (AXUIElement) -> Void) {
        guard let window = card.entry.axWindow, let panel else { return }
        action(window)
        let app = panel.model.app, icon = panel.icon
        // The rest of them, once the window has gone.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.45) {
            let entries = AOMAppWindows.entries(pid: app.processIdentifier, name: app.localizedName ?? "", bundleID: app.bundleIdentifier, isHidden: app.isHidden)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    LastWindowQuit.closed(app.processIdentifier)
                    guard let self, let panel = self.panel, panel.model.app == app else { return }
                    if entries.isEmpty { self.close() } else { self.show(entries, of: app, beside: icon) }
                }
            }
        }
    }

    /// New pictures of the windows that can be seen, one at a time, as in the switcher.
    private func takePictures(_ model: DockPreviewModel) {
        pictures?.cancel()
        let wanted = model.cards.filter { $0.entry.state != .minimized && !SwitcherThumbnailCache.shared.isFresh($0.id) }
        guard model.seesWindows, !wanted.isEmpty else { return }
        pictures = Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false), !Task.isCancelled else { return }
            let windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            for card in wanted {
                guard let window = windows[card.id], let image = try? await SwitcherThumbnailCache.capture(window) else { continue }
                guard !Task.isCancelled else { return }
                SwitcherThumbnailCache.shared.store(image, for: card.id)
                card.picture.image = image
            }
        }
    }
}

/// Told by the Dock which icon the pointer is on. Ends with its owner.
@MainActor
private final class DockWatch {
    private let observer: AXObserver
    private let list: AXUIElement
    private let pointed: (DockItemMatcher.Item?, CGRect) -> Void
    private let exit: DispatchSourceProcess
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.dock-previews", qos: .userInteractive)
    private var number = 0

    init?(pointed: @escaping (DockItemMatcher.Item?, CGRect) -> Void, gone: @escaping () -> Void) {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let list = (AOMAX.attribute(app, kAXChildrenAttribute) as? [AXUIElement])?.first(where: { AOMAX.string($0, kAXRoleAttribute) == kAXListRole as String }) else { return nil }
        AXUIElementSetMessagingTimeout(list, 0.1)
        var made: AXObserver?
        let heard: AXObserverCallback = { _, _, _, listener in
            guard let listener else { return }
            let watch = Unmanaged<DockWatch>.fromOpaque(listener).takeUnretainedValue()
            MainActor.assumeIsolated { watch.look() }
        }
        guard AXObserverCreate(dock, heard, &made) == .success, let made else { return nil }
        observer = made
        self.list = list
        self.pointed = pointed
        exit = DispatchSource.makeProcessSource(identifier: dock, eventMask: .exit, queue: .main)
        exit.setEventHandler { MainActor.assumeIsolated { gone() } }
        guard AXObserverAddNotification(made, list, kAXSelectedChildrenChangedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success else {
            exit.activate()
            exit.cancel()
            return nil
        }
        exit.activate()
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
    }

    deinit {
        exit.cancel()
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func look() {
        number += 1
        let mine = number, list = AXBox(list)
        Self.queue.async { [weak self] in
            let found = Self.selected(list.element)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.number == mine else { return }
                    self.pointed(found?.item, found?.frame ?? .zero)
                }
            }
        }
    }

    private struct AXBox: @unchecked Sendable {
        let element: AXUIElement
        init(_ element: AXUIElement) { self.element = element }
    }

    private nonisolated static func selected(_ list: AXUIElement) -> (item: DockItemMatcher.Item, frame: CGRect)? {
        guard let item = (AOMAX.attribute(list, kAXSelectedChildrenAttribute) as? [AXUIElement])?.first else { return nil }
        AXUIElementSetMessagingTimeout(item, 0.1)
        guard let facts = AOMAX.values(item, [kAXTitleAttribute, kAXSubroleAttribute, kAXURLAttribute]),
              let frame = AOMAX.frame(of: item) else { return nil }
        return (DockItemMatcher.Item(title: facts[0] as? String, url: facts[2] as? URL, subrole: facts[1] as? String), frame)
    }
}
