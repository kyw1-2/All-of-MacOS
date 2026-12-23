import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Keeps a capture floating on top of everything else, the way CleanShot's pin
/// does.
///
/// The window is resizable and stays above normal windows but below the level a
/// screen saver uses, so a pin never covers the menu bar or a system alert.
@MainActor
final class PinnedScreenshotController {
    static let shared = PinnedScreenshotController()
    private init() {}

    private var pins: [UUID: PinnedWindow] = [:]

    /// Floats `entry` on screen. Repeated calls pin additional captures rather
    /// than replacing the previous one, which is what the feature is for —
    /// holding several references side by side.
    func pin(entry: CaptureHistoryEntry, url: URL?) {
        let id = UUID()
        let window = PinnedWindow(entry: entry, url: url)
        window.onClose = { [weak self] in self?.pins.removeValue(forKey: id) }
        pins[id] = window
        window.present()
    }

    /// CleanShot "Pin to the Screen…": choose image files to pin.
    func chooseAndPin() {
        let panel = AOMFilePicker.open(multiple: true, types: [.png, .jpeg, .heic, .tiff, .webP, .gif, .bmp], prompt: "Pin")
        AOMOverlayActivation.begin(panel) { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                for url in panel.urls {
                    guard let entry = await AnnotationEditorController.reading(imageAt: url) else {
                        GestureHUD.shared.show(title: "Could Not Pin", detail: url.lastPathComponent)
                        continue
                    }
                    self?.pin(entry: entry, url: url)
                }
            }
        }
    }

    func unpinAll() {
        for window in Array(pins.values) { window.closePin() }
        pins.removeAll()
    }

    var count: Int { pins.count }
}

/// Pure pin geometry, kept AppKit-free for tests.
enum PinnedGeometry {
    static let minimumZoom: CGFloat = 0.1
    static let maximumZoom: CGFloat = 8

    /// How soon to look for the pointer again when the nearest locked pin is
    /// this far away: at once beside one, about once a second across the display.
    static func lockedPinWait(distance: CGFloat) -> TimeInterval {
        distance < 80 ? 0.1 : (distance < 400 ? 0.3 : 0.8)
    }

    /// 0 inside the frame.
    static func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
    }

    /// Initial on-screen size: the capture's *point* size (100 %), shrunk to
    /// fit 70 % of the visible screen.
    static func initialSize(pointSize: CGSize, visible: CGSize) -> CGSize {
        guard pointSize.width > 0, pointSize.height > 0 else { return CGSize(width: 120, height: 80) }
        let fit = min(1, (visible.width * 0.7) / pointSize.width, (visible.height * 0.7) / pointSize.height)
        return CGSize(width: max(40, pointSize.width * fit), height: max(30, pointSize.height * fit))
    }

    static func zoom(contentWidth: CGFloat, pointWidth: CGFloat) -> CGFloat {
        guard pointWidth > 0 else { return 1 }
        return contentWidth / pointWidth
    }

    /// Scroll-wheel / pinch step → new zoom, clamped.
    static func zoom(_ current: CGFloat, scrollDelta: CGFloat, precise: Bool) -> CGFloat {
        let factor = 1 + scrollDelta * (precise ? 0.01 : 0.08)
        return min(maximumZoom, max(minimumZoom, current * max(0.5, factor)))
    }

    static let zoomPresets: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.5, 2]
    static let opacityPresets: [Double] = [1, 0.9, 0.8, 0.7, 0.6, 0.5, 0.4, 0.3, 0.2, 0.1]
}

@MainActor
private final class PinnedInteractionState: ObservableObject {
    /// CleanShot "lock": the pin ignores the mouse and fades while hovered.
    @Published var clickThrough = false
    @Published var opacity = 1.0
    @Published var zoom: CGFloat = 1
    @Published var zoomBadgeVisible = false
    @Published var hasShadow = CaptureSettings.pinnedShadow
    @Published var rounded = CaptureSettings.pinnedRoundedCorners
    @Published var bordered = CaptureSettings.pinnedBorder
    @Published var positionLocked = false
}

/// The locked pins, which let clicks through and so hear of no pointer: where
/// it is, and ⌘T over one of them to unlock it.
///
/// 9.2: one watcher for all of them, that looks the less often the further
/// away the pointer is, and only while a pin is locked. Each locked pin looked
/// ten times a second all day, and each pin, locked or not, was told of every
/// key pressed in any app.
@MainActor
private final class LockedPins {
    static let shared = LockedPins()
    private let pins = NSHashTable<PinnedWindow>.weakObjects()
    private var timer: Timer?
    private var keys: Any?

    func add(_ pin: PinnedWindow) {
        pins.add(pin)
        if keys == nil {
            keys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, PinnedWindow.togglesClickThrough(event) else { return }
                    let pointer = NSEvent.mouseLocation
                    self.pins.allObjects.first { $0.isVisible && $0.ignoresMouseEvents && $0.frame.contains(pointer) }?.toggleClickThrough()
                }
            }
        }
        look()
    }

    func remove(_ pin: PinnedWindow) {
        pins.remove(pin)
        if pins.allObjects.isEmpty { stop() }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
    }

    private func look() {
        timer?.invalidate()
        timer = nil
        let locked = pins.allObjects
        guard !locked.isEmpty else { stop(); return }
        let pointer = NSEvent.mouseLocation
        locked.forEach { $0.fade(under: pointer) }
        let wait = PinnedGeometry.lockedPinWait(distance: locked.map { PinnedGeometry.distance(from: pointer, to: $0.frame) }.min() ?? .infinity)
        let next = Timer(timeInterval: wait, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
        next.tolerance = wait * 0.25
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}

private final class PinnedWindow: NSPanel {
    var onClose: (() -> Void)?
    private let entry: CaptureHistoryEntry
    private let openedURL: URL?
    /// The capture's file, which may have been written after the pin opened.
    private var url: URL? { entry.currentCaptureURL ?? openedURL }
    private let interaction = PinnedInteractionState()
    private var eventMonitor: Any?
    private var badgeHideWork: DispatchWorkItem?
    private static let padding: CGFloat = 6

    init(entry: CaptureHistoryEntry, url: URL?) {
        self.entry = entry
        openedURL = url
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let content = PinnedGeometry.initialSize(pointSize: entry.pointSize, visible: visible)
        let size = NSSize(width: content.width + Self.padding * 2, height: content.height + Self.padding * 2)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // Above ordinary windows, below the screen-saver level the selection
        // overlay uses, so a pin never hides a capture in progress.
        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false   // drawn by SwiftUI so the Shadow toggle is per pin
        // Pinned references should be draggable by their image background.
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 60, height: 44)
        contentAspectRatio = size
        setAccessibilityLabel("Pinned screenshot")
        interaction.zoom = PinnedGeometry.zoom(contentWidth: content.width, pointWidth: entry.pointSize.width)

        let view = PinnedScreenshotView(
            // Use the full capture so zooming does not enlarge a cached thumbnail.
            image: NSImage(cgImage: entry.image, size: entry.pointSize),
            padding: Self.padding,
            onClose: { [weak self] in self?.closePin() },
            onLock: { [weak self] in self?.toggleClickThrough() },
            interaction: interaction
        )
        let hosting = PinnedHostingView(rootView: view)
        hosting.menuProvider = { [weak self] in self?.buildMenu() }
        contentView = hosting
    }

    override var canBecomeKey: Bool { true }

    func present() {
        // Cascade new pins so a second one does not land exactly on the first.
        let offset = CGFloat(PinnedScreenshotController.shared.count) * 24
        // No screen at all while displays reconfigure (or the lid closes on
        // an external display): `screens[0]` trapped. The pin then keeps
        // its default frame instead.
        if let screen = NSScreen.underPointer {
            let visible = screen.visibleFrame
            setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2 + offset,
                                   y: visible.midY - frame.height / 2 - offset))
        }
        orderFrontRegardless()
        installInteractionMonitors()
    }

    // MARK: - Menu (CleanShot order: Close, Close All, Copy, Save As…, Annotate,
    // Opacity ▸, Shadow, Rounded Corners, Border; AOM extras after a separator)

    private func buildMenu() -> NSMenu {
        let menu = NSMenu(title: "Pinned Screenshot")
        menu.autoenablesItems = false
        func add(_ title: String, _ symbol: String?, key: String = "", mods: NSEvent.ModifierFlags = [],
                 state: Bool? = nil, _ handler: @escaping () -> Void) {
            let item = QuickAccessMenuAction.item(title, symbol: symbol, keyEquivalent: key, modifiers: mods, handler)
            if let state { item.state = state ? .on : .off }
            menu.addItem(item)
        }
        add("Close", "xmark", key: "w", mods: .command) { [weak self] in self?.closePin() }
        add("Close All", "xmark.rectangle") { PinnedScreenshotController.shared.unpinAll() }
        menu.addItem(.separator())
        add("Copy", "doc.on.doc", key: "c", mods: .command) { [weak self] in self?.copyImage() }
        add("Save As…", "square.and.arrow.down", key: "s", mods: .command) { [weak self] in self?.saveAs() }
        add("Annotate", "pencil.tip.crop.circle", key: "e", mods: .command) { [weak self] in self?.annotate() }
        add("Extract Text", "text.viewfinder") { [weak self] in self?.extractText() }
        add("Pin Text as Card", "note.text") { [weak self] in self?.extractText(asCard: true) }
        menu.addItem(.separator())

        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        opacity.image = NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)
        let opacityMenu = NSMenu(title: "Opacity")
        for value in PinnedGeometry.opacityPresets {
            let item = QuickAccessMenuAction.item("\(Int((value * 100).rounded()))%", symbol: nil) { [weak self] in
                self?.setOpacity(value)
            }
            item.state = abs(interaction.opacity - value) < 0.05 ? .on : .off
            opacityMenu.addItem(item)
        }
        opacity.submenu = opacityMenu
        menu.addItem(opacity)

        let zoom = NSMenuItem(title: "Zoom", action: nil, keyEquivalent: "")
        zoom.image = NSImage(systemSymbolName: "plus.magnifyingglass", accessibilityDescription: nil)
        let zoomMenu = NSMenu(title: "Zoom")
        for value in PinnedGeometry.zoomPresets {
            let item = QuickAccessMenuAction.item(value == 1 ? "Actual Size (100%)" : "\(Int(value * 100))%",
                                                  symbol: nil) { [weak self] in
                self?.setZoom(value, animated: true)
            }
            item.state = abs(interaction.zoom - value) < 0.01 ? .on : .off
            zoomMenu.addItem(item)
        }
        zoom.submenu = zoomMenu
        menu.addItem(zoom)

        add("Shadow", nil, state: interaction.hasShadow) { [weak self] in self?.interaction.hasShadow.toggle() }
        add("Rounded Corners", nil, state: interaction.rounded) { [weak self] in self?.interaction.rounded.toggle() }
        add("Border", nil, state: interaction.bordered) { [weak self] in self?.interaction.bordered.toggle() }
        menu.addItem(.separator())
        add("Lock and Hide on Mouse Over", "lock", key: "t", mods: .command,
            state: interaction.clickThrough) { [weak self] in self?.toggleClickThrough() }
        add("Lock Position", "pin", state: interaction.positionLocked) { [weak self] in
            guard let self else { return }
            self.setPositionLocked(!self.interaction.positionLocked)
        }
        return menu
    }

    // MARK: - State

    private func setOpacity(_ value: Double) {
        interaction.opacity = min(1, max(0.1, value))
        if !interaction.clickThrough { alphaValue = CGFloat(interaction.opacity) }
    }

    fileprivate func toggleClickThrough() {
        interaction.clickThrough.toggle()
        ignoresMouseEvents = interaction.clickThrough
        if interaction.clickThrough {
            LockedPins.shared.add(self)
            GestureHUD.shared.show(title: "Pin Locked", detail: "Hover the pin and press ⌘T to unlock")
        } else {
            LockedPins.shared.remove(self)
            alphaValue = CGFloat(interaction.opacity)
        }
    }

    /// Locked pins fade while the pointer is over them so the content
    /// underneath stays readable (CleanShot behaviour).
    fileprivate func fade(under pointer: CGPoint) {
        guard interaction.clickThrough else { return }
        let inside = frame.contains(pointer)
        let target = inside ? min(0.15, CGFloat(interaction.opacity)) : CGFloat(interaction.opacity)
        if abs(alphaValue - target) > 0.01 {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                alphaValue = target
            } else {
                NSAnimationContext.runAnimationGroup { $0.duration = 0.12; animator().alphaValue = target }
            }
        }
    }

    private func setPositionLocked(_ locked: Bool) {
        interaction.positionLocked = locked
        isMovableByWindowBackground = !locked
        styleMask = locked ? styleMask.subtracting(.resizable) : styleMask.union(.resizable)
    }

    private func setZoom(_ zoom: CGFloat, animated: Bool = false) {
        guard !interaction.positionLocked else { return }
        let clamped = min(PinnedGeometry.maximumZoom, max(PinnedGeometry.minimumZoom, zoom))
        let content = NSSize(width: entry.pointSize.width * clamped, height: entry.pointSize.height * clamped)
        let size = NSSize(width: max(minSize.width, content.width + Self.padding * 2),
                          height: max(minSize.height, content.height + Self.padding * 2))
        let old = frame
        let target = NSRect(x: old.midX - size.width / 2, y: old.midY - size.height / 2,
                            width: size.width, height: size.height)
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().setFrame(target, display: true) }
        } else {
            setFrame(target, display: true)
        }
        interaction.zoom = clamped
        flashZoomBadge()
    }

    private func flashZoomBadge() {
        interaction.zoomBadgeVisible = true
        badgeHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.interaction.zoomBadgeVisible = false }
        badgeHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        // Manual window resizing updates the zoom readout too.
        let width = frameRect.width - Self.padding * 2
        interaction.zoom = PinnedGeometry.zoom(contentWidth: width, pointWidth: entry.pointSize.width)
    }

    // MARK: - Input

    private func installInteractionMonitors() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel, .magnify]) { [weak self] event in
            guard let self else { return event }
            let recover = self.ignoresMouseEvents && self.frame.contains(NSEvent.mouseLocation)
            guard event.window === self || recover else { return event }
            if event.type == .keyDown {
                // 7.61 (line audit W21): over a click-through pin, another AOM
                // window gives up only ⌘T — its ⌘W, ⌘C, ⌘S… stay its own.
                guard event.window === self || Self.togglesClickThrough(event) else { return event }
                return self.handleKey(event) ? nil : event
            }
            guard !self.ignoresMouseEvents else { return event }
            if event.type == .scrollWheel {
                // ⌥-scroll keeps the AOM opacity gesture; plain scroll zooms (CleanShot).
                if event.modifierFlags.contains(.option) {
                    self.setOpacity(self.interaction.opacity + Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.003 : 0.03))
                } else {
                    self.setZoom(PinnedGeometry.zoom(self.interaction.zoom, scrollDelta: event.scrollingDeltaY,
                                                     precise: event.hasPreciseScrollingDeltas))
                }
                return nil
            }
            if event.type == .magnify {
                self.setZoom(self.interaction.zoom * max(0.5, 1 + event.magnification))
                return nil
            }
            return event
        }
    }

    /// ⌘T, the key that makes a click-through pin clickable again.
    fileprivate static func togglesClickThrough(_ event: NSEvent) -> Bool {
        event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
            && event.charactersIgnoringModifiers?.lowercased() == "t"
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command {
            switch key {
            case "t": toggleClickThrough(); return true
            case "w": closePin(); return true
            case "c": copyImage(); return true
            case "s": saveAs(); return true
            case "e": annotate(); return true
            case "0": setZoom(1, animated: true); return true
            case "=", "+": setZoom(interaction.zoom * 1.25, animated: true); return true
            case "-": setZoom(interaction.zoom / 1.25, animated: true); return true
            default: return false
            }
        }
        guard event.window === self else { return false }
        // Arrow keys move the pin precisely (Shift = 10 pt).
        if !interaction.positionLocked, modifiers.subtracting(.shift).isEmpty {
            let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
            var origin = frame.origin
            switch event.keyCode {
            case 123: origin.x -= step
            case 124: origin.x += step
            case 125: origin.y -= step
            case 126: origin.y += step
            default: break
            }
            if origin != frame.origin { setFrameOrigin(origin); return true }
        }
        if event.keyCode == 53 { closePin(); return true }
        if modifiers.isEmpty, let digit = Int(key), (0...9).contains(digit) {
            setOpacity(digit == 0 ? 1 : Double(digit) / 10)
            return true
        }
        return false
    }

    /// Unpins this window. Deliberately not named `close()`: `NSWindow` already
    /// has one, and overriding it would also catch the system's own close paths.
    func closePin() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        LockedPins.shared.remove(self)
        badgeHideWork?.cancel()
        orderOut(nil)
        onClose?()
        onClose = nil
    }

    // MARK: - Actions

    private var result: CaptureResult {
        CaptureResult(image: entry.image, globalRect: CGRect(origin: .zero, size: entry.pointSize),
                      scale: entry.scale, kind: entry.kind,
                      windowTitle: entry.windowTitle, capturedAt: entry.capturedAt)
    }

    private func copyImage() {
        // F-04B: encode off the main thread, then report the outcome once.
        let capture = result
        Task { @MainActor in
            do {
                try await ScreenCaptureService.shared.copyToClipboardAsync(capture)
                GestureHUD.shared.show(title: "Copied", about: .copy)
            } catch {
                GestureHUD.shared.show(title: "Copy Failed", detail: error.localizedDescription)
            }
        }
    }

    private func saveAs() {
        let format = CaptureSettings.format
        let panel = AOMFilePicker.save(types: [format.contentType], directory: CaptureSettings.saveDirectory)
        panel.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent
            ?? CaptureNaming.defaultName(for: result)) + "." + format.fileExtension
        AOMOverlayActivation.begin(panel) { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // F-04D: snapshot the pixels before the await, then encode and
                // atomically write to the panel's URL off the main actor.
                let capture = self.result
                do {
                    try await ScreenCaptureService.shared.writeToURLAsync(capture, to: destination, format: format)
                    GestureHUD.shared.show(title: "Saved As", detail: destination.lastPathComponent)
                } catch {
                    GestureHUD.shared.show(title: "Save Failed", detail: error.localizedDescription)
                }
            }
        }
    }

    /// 8.16 (N03): the recognised text, copied or pinned as a card beside the picture.
    private func extractText(asCard: Bool = false) {
        let image = entry.image
        Task { @MainActor in
            do {
                let read = try await TextRecognitionService.recognize(
                    image, keepsLineBreaks: CaptureSettings.ocrKeepsLineBreaks)
                guard let text = TextCaptureController.worthCopying(read) else {
                    GestureHUD.shared.show(title: "No Text Found", detail: TextCaptureController.nothingFound)
                    return
                }
                if asCard {
                    ReferenceCardController.shared.pin(.ocrExcerpt(String(text.prefix(PinnedContent.maximumCharacters))),
                                                       source: "Capture")
                    return
                }
                AOMPlainText.write(text)
                GestureHUD.shared.show(title: "Text Copied", detail: "\(text.count) characters")
            } catch {
                GestureHUD.shared.show(title: "Text Recognition Failed", detail: error.localizedDescription)
            }
        }
    }

    private func annotate() {
        AnnotationEditorController.shared.open(capture: entry, url: url)
        closePin()
    }
}

private final class PinnedHostingView: NSHostingView<PinnedScreenshotView> {
    var menuProvider: (() -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() ?? super.menu(for: event) }
}

/// The pinned image itself. Hovering reveals close (top-left) and lock
/// (top-right); zooming shows a transient percentage badge.
private struct PinnedScreenshotView: View {
    let image: NSImage
    let padding: CGFloat
    let onClose: () -> Void
    let onLock: () -> Void
    @ObservedObject var interaction: PinnedInteractionState

    /// 8.16 (N12): the controls brighten near the top edge they sit on, rest
    /// dim after 2 s still, and show in full for VoiceOver. A locked pin shows none.
    @StateObject private var approach = AOMApproachTracker()
    @State private var size: CGSize = .zero
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var chrome: AOMApproachChrome.Level {
        AOMApproachChrome.level(pointer: approach.pointer, size: size, idle: approach.idle,
                                focused: voiceOver, locked: interaction.clickThrough)
    }

    var body: some View {
        ZStack {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(clipShape)
                .overlay {
                    if interaction.bordered {
                        clipShape.stroke(AOMFeatureColor.pinBorder, lineWidth: 1)
                    }
                }
                .shadow(color: interaction.hasShadow ? AOMFeatureColor.pinShadow : .clear,
                        radius: interaction.hasShadow ? 5 : 0, y: interaction.hasShadow ? 2 : 0)

            if chrome != .hidden {
                controls
                    .opacity(AOMApproachChrome.opacity(chrome))
                    .animation(reduceMotion ? nil : AOMMotion.quick, value: chrome)
                    .transition(.opacity)
            }

            if interaction.zoomBadgeVisible {
                Text("\(Int((interaction.zoom * 100).rounded()))%")
                    .font(AOMFont.body.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, AOMSpace.x3 - AOMSpace.x0_5).padding(.vertical, AOMSpace.x1 + 1)
                    .aomMediaBadge(radius: AOMRadius.panel)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Zoom \(Int((interaction.zoom * 100).rounded())) percent")
            }
        }
        .padding(padding)
        .contentShape(Rectangle())
        .background(GeometryReader { proxy in
            Color.clear.onAppear { size = proxy.size }.onChange(of: proxy.size) { _, new in size = new }
        })
        .onContinuousHover { phase in
            switch phase {
            case .active(let point): approach.moved(to: point)
            case .ended: approach.moved(to: nil)
            }
        }
        .aomAnimation(.quick, value: interaction.zoomBadgeVisible)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pinned screenshot")
        // The hover buttons as actions, so VoiceOver reaches them without hovering.
        .accessibilityAction(named: "Close", onClose)
        .accessibilityAction(named: "Lock", onLock)
    }

    private var clipShape: AnyShape {
        interaction.rounded ? AnyShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)) : AnyShape(Rectangle())
    }

    private var controls: some View {
        VStack {
            HStack {
                iconButton("xmark", label: "Close", help: "Close (⌘W)", onClose)
                Spacer()
                iconButton("lock.open", label: "Lock",
                           help: "Lock and hide screenshot on mouse over (⌘T to unlock)", onLock)
            }
            Spacer()
        }
        .padding(AOMSpace.x1 + AOMSpace.x0_5)
    }

    private func iconButton(_ symbol: String, label: String, help: String,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .aomText(AOMFont.caption.weight(.semibold), AOMFeatureColor.onMedia)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .contentShape(Circle())
        }
        // Hover and press now show (3.3 drew both states as "resting").
        .buttonStyle(PinnedControlButtonStyle())
        .help(help)
        .accessibilityLabel(label)
        .accessibilityHint(help)
    }
}

/// A round media control on the pin: the shared media-control fill that
/// lightens on hover and darkens on press, like Quick Access's.
private struct PinnedControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PinnedControlBody(configuration: configuration)
    }

    private struct PinnedControlBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(AOMFeatureColor.mediaControl(pressed: configuration.isPressed, hovering: hovering), in: Circle())
                .overlay(Circle().strokeBorder(AOMFeatureColor.mediaControlEdge(hovering: hovering), lineWidth: 0.5))
                .aomPressDip(configuration.isPressed)
                .onHover { hovering = $0 }
                .aomAnimation(.quick, value: hovering)
        }
    }
}
