import AOMCore
import AppKit
import ApplicationServices
import Combine
import CryptoKit
import ScreenCaptureKit

// 7.9: Bartender's Layout page for AOM (Oracle: Bartender 7.1 GoldenGate
// INTEGRATION/ARCHITECTURE notes, Ice 0.11.12 LayoutBar* and
// MenuBarItemImageCache). The real menu bar is "pulled down" into three
// lanes — Shown, Hidden, Always Hidden — drawn with each item's own picture
// captured from the screen. Dragging an icon to another lane moves the real
// item: AOM shows everything, reads fresh AX geometry, then performs the
// Command-drag a person would (Bartender 7's macOS 27 mouse mover does the
// same), checks where macOS put it, and hides again. Nothing private is used:
// Accessibility for the inventory and the drag, Screen Recording for the
// pictures (without it the lanes show symbols and app icons).

enum MenuBarSection: String, CaseIterable, Identifiable, Codable {
    case shown, hidden, alwaysHidden

    var title: String { aomTitleMetadata.title }

    private var aomTitleMetadata: (title: String, caption: String, symbol: String) {
        switch self {
        case .shown: return ("Shown", "Always in the menu bar", "eye")
        case .hidden: return ("Hidden", "Shown when you click the hide arrow or open the Bar", "eye.slash")
        case .alwaysHidden: return ("Always Hidden", "Only with ⌥-click or Show All", "lock")
        }
    }

    var caption: String { aomTitleMetadata.caption }

    var symbol: String { aomTitleMetadata.symbol }
}

struct MenuBarLayoutItem: Identifiable, Equatable {
    let item: AOMMenuShelfItem
    var section: MenuBarSection
    /// Why it can't be dragged (macOS pins it, or it is AOM's own control).
    var lockedReason: String?

    var id: String { item.id }
    /// The key its picture is cached under (moves don't change it).
    var imageKey: String { item.stableKey ?? item.pinKey }
}

/// Pure rules, for tests.
enum MenuBarLayoutPolicy {
    /// An ordinal can belong to a different icon after a rescan. A retry
    /// needs one unique, live match from the original process.
    static func match(_ item: AOMMenuShelfItem, in items: [AOMMenuShelfItem]) -> AOMMenuShelfItem? {
        guard item.scanComplete else { return nil }
        let sameApp = items.filter {
            $0.pid == item.pid && $0.ownerBundleID == item.ownerBundleID && $0.scanComplete
                && $0.process == item.process
        }
        if let key = item.stableKey {
            let matches = sameApp.filter { $0.stableKey == key }
            return matches.count == 1 ? matches.first : nil
        }
        guard item.siblings == 1, sameApp.count == 1, sameApp.first?.siblings == 1 else { return nil }
        return sameApp.first
    }

    /// A first-run migration is global, unlike recording a confirmed new app.
    /// Never consume the seed flag (or preempt migration with defaults) on a
    /// partial read. Once a migration is no longer pending, independently
    /// complete app observations may be persisted even if an unrelated app
    /// missed the global deadline.
    struct Persistence: Equatable {
        let seed: Bool
        let rememberApps: Bool
    }
    static func persistence(current: Bool, complete: Bool, arrangementUnchanged: Bool,
                            migrationPending: Bool, seedGeometryAvailable: Bool) -> Persistence {
        guard current, arrangementUnchanged else { return Persistence(seed: false, rememberApps: false) }
        let seed = migrationPending && complete && seedGeometryAvailable
        return Persistence(seed: seed, rememberApps: !migrationPending || seed)
    }

    /// Which lane an item is in, from where it sits against AOM's dividers.
    /// Without the Hider everything is Shown; without a position, Hidden.
    /// Edges, not centres: a collapsed divider is 10,000 pt wide, its
    /// right edge still at the boundary.
    static func section(of frame: CGRect?, divider: CGRect?, always: CGRect?) -> MenuBarSection {
        guard let divider else { return .shown }
        guard let frame, frame.width > 0 else { return .hidden }
        if frame.midX >= divider.maxX { return .shown }
        if let always, frame.midX <= always.minX { return .alwaysHidden }
        return .hidden
    }

    /// AOM's own chevron and dividers: they are the lanes' edges, not items.
    static func isHiderControl(_ item: AOMMenuShelfItem, ownPID: pid_t) -> Bool {
        guard item.pid == ownPID else { return false }
        let text = (item.title + " " + item.axDescription).lowercased()
        return text.contains("divider") || text.contains("hidden menu bar items") || text.contains("hide menu bar items")
    }

    /// Items macOS keeps at the right end; they can't change lanes.
    static func lockedReason(_ item: AOMMenuShelfItem, ownPID: pid_t, native: Bool = false) -> String? {
        if isHiderControl(item, ownPID: ownPID) { return "AOM's own control" }
        if native {
            // No application-level persistence key if this is a transient
            // process without a bundle ID.
            if item.ownerBundleID.isEmpty || item.ownerBundleID.hasPrefix("pid:") {
                return "This app has no stable bundle identifier"
            }
            // macOS 27 hides by app and always keeps its own items.
            if MenuBarSectionStore.systemOwners.contains(item.ownerBundleID) { return "macOS keeps its own items visible" }
            if item.pid == ownPID { return "All of MacOS stays visible (the hide arrow is its switch)" }
        }
        switch item.identity?.name {
        case "Clock", "Control Center": return "macOS keeps it at the right end"
        default: return nil
        }
    }

    /// Lanes read left to right, as in the menu bar.
    static func lanes(_ items: [MenuBarLayoutItem]) -> [MenuBarSection: [MenuBarLayoutItem]] {
        var out: [MenuBarSection: [MenuBarLayoutItem]] = [:]
        for section in MenuBarSection.allCases {
            out[section] = items.filter { $0.section == section }
                .sorted { ($0.item.frame?.minX ?? -.greatestFiniteMagnitude) < ($1.item.frame?.minX ?? -.greatestFiniteMagnitude) }
        }
        return out
    }

    /// Where to let go of the Command-drag (AX coordinates). Before a
    /// neighbour: over its left quarter, so macOS puts the item left of it.
    /// At a lane's end: just past the divider that bounds the lane.
    /// Gemini 7.9: a Shown drop lands right of the hide arrow (not between the divider and
    /// it), and reordering before a neighbour works without the Hider.
    static func dropPoint(section: MenuBarSection, before neighbor: CGRect?, toggle: CGRect? = nil, divider: CGRect?, always: CGRect?) -> CGPoint? {
        if let neighbor { return CGPoint(x: neighbor.minX + max(2, neighbor.width * 0.25), y: neighbor.midY) }
        guard let divider else { return nil }
        let y = divider.midY
        switch section {
        case .shown: return CGPoint(x: max(divider.maxX, toggle?.maxX ?? divider.maxX) + 4, y: y)
        case .hidden: return CGPoint(x: divider.minX - 3, y: y)
        case .alwaysHidden:
            guard let always else { return nil }
            return CGPoint(x: always.minX - 3, y: y)
        }
    }

    /// Gemini 7.9: an item behind the notch or off every display can't be
    /// dragged or photographed.
    static func isVisible(_ frame: CGRect, displays: [MenuBarStripPolicy.Display]) -> Bool {
        displays.contains { $0.frame.contains(frame) && $0.notch?.intersects(frame) != true }
    }

    /// AX coordinates can be from a different display arrangement. A frame
    /// inside a display isn't necessarily on its menu bar.
    static func inMenuBar(_ frame: CGRect, bounds: CGRect, height: CGFloat) -> Bool {
        frame.size.width > 0 && frame.size.height > 0 && bounds.contains(frame)
            && frame.maxY <= bounds.minY + height + 1
    }

    /// The colour most of the menu bar shows (its top row), for lanes that
    /// blend with the captured pictures.
    static func median(_ colors: [NSColor]) -> NSColor? {
        guard !colors.isEmpty else { return nil }
        func luminance(_ c: NSColor) -> CGFloat {
            let rgb = c.usingColorSpace(.sRGB) ?? c
            return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        }
        return colors.sorted { luminance($0) < luminance($1) }[colors.count / 2]
    }
}

/// The Command-drag a person does to rearrange the menu bar, as events.
enum MenuBarCommandDrag {
    /// Blocks for about half a second; call off the main thread. Returns the
    /// pointer where it was.
    static func perform(from start: CGPoint, to end: CGPoint, ticket: MenuBarInputTicket,
                        ownersCurrent: () -> Bool) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        // Gemini 7.9: no 250 ms freeze of the real mouse after the warp back.
        source?.localEventsSuppressionInterval = 0
        let original = CGEvent(source: nil)?.location
        let number = Int64.random(in: 10_000...9_999_999)
        func key(_ down: Bool) {
            // ⌘ is a modifier: it travels as flagsChanged, not keyDown.
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0x37, keyDown: down) else { return }
            event.type = .flagsChanged
            event.flags = down ? .maskCommand : []
            // 7.27: tagged, so AOM's ⌘-drag trigger ignores its own drag.
            SyntheticInput.post(event, tap: .cghidEventTap)
        }
        func mouse(_ type: CGEventType, _ point: CGPoint, command: Bool = true) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else { return }
            event.flags = command ? .maskCommand : []
            if type != .mouseMoved {
                // One press: the same event number and a click count of one.
                event.setIntegerValueField(.mouseEventNumber, value: number)
                event.setIntegerValueField(.mouseEventClickState, value: 1)
            }
            // 7.27: tagged, so AOM's ⌘-drag trigger ignores its own drag.
            SyntheticInput.post(event, tap: .cghidEventTap)
        }
        guard ticket.current, ownersCurrent(), AXIsProcessTrusted(), !ScreenLock.isLocked, !CGEventSource.buttonState(.combinedSessionState, button: .left) else { return false }
        CGWarpMouseCursorPosition(start)
        mouse(.mouseMoved, start, command: false)
        usleep(40_000)
        guard ticket.current, ownersCurrent(), AXIsProcessTrusted(), !ScreenLock.isLocked else { return false }
        key(true)
        defer {
            key(false)
            if let original, ticket.current { CGWarpMouseCursorPosition(original) }
        }
        usleep(40_000)
        guard ticket.current, ownersCurrent(), AXIsProcessTrusted(), !ScreenLock.isLocked else { return false }
        mouse(.leftMouseDown, start)
        var last = start
        defer {
            mouse(.leftMouseUp, last)
            usleep(40_000)
        }
        usleep(90_000)
        let steps = 14
        for step in 1...steps {
            guard ticket.current, ownersCurrent(), AXIsProcessTrusted(), !ScreenLock.isLocked else { return false }
            let t = CGFloat(step) / CGFloat(steps)
            last = CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
            mouse(.leftMouseDragged, last)
            usleep(16_000)
        }
        usleep(90_000)
        return ticket.current && ownersCurrent() && AXIsProcessTrusted() && !ScreenLock.isLocked
    }
}

/// Pictures of the items, cut from one capture of each display's menu bar.
enum MenuBarItemImager {
    struct Result {
        var images: [String: NSImage] = [:]
        var background: NSColor?
    }

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    /// 8.8 (R-192): the map's one line while Screen Recording is off.
    static let withoutPermissionNote = "Showing app icons: Screen Recording is off"

    /// Pure-ish: pixels close to the picture's border colour (the menu bar
    /// behind the icon) become transparent, with a soft edge.
    static func removeBackground(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard width > 2, height > 2,
              let context = AOMBitmap.context(width: width, height: height, bytesPerRow: width * 4),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var border: [(Int, Int, Int)] = []
        for x in 0..<width { for y in [0, height - 1] { let i = (y * width + x) * 4; border.append((Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))) } }
        for y in 0..<height { for x in [0, width - 1] { let i = (y * width + x) * 4; border.append((Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))) } }
        func median(_ values: [Int]) -> Int { values.sorted()[values.count / 2] }
        let bg = (median(border.map(\.0)), median(border.map(\.1)), median(border.map(\.2)))
        for index in 0..<(width * height) {
            let i = index * 4
            let d = abs(Int(pixels[i]) - bg.0) + abs(Int(pixels[i + 1]) - bg.1) + abs(Int(pixels[i + 2]) - bg.2)
            // Within 24 of the bar: gone; past 72: kept; between: a ramp.
            let keep = d <= 24 ? 0.0 : d >= 72 ? 1.0 : Double(d - 24) / 48
            if keep < 1 {
                for c in 0..<4 { pixels[i + c] = UInt8(Double(pixels[i + c]) * keep) }
            }
        }
        return context.makeImage()
    }

    /// `frames` in AX coordinates (top-left origin of the main display).
    /// Display scales and notches, read on the main thread (Gemini 7.9: NSScreen
    /// isn't for the capture's background executor).
    struct Displays: Sendable {
        var scales: [CGDirectDisplayID: CGFloat] = [:]
        var bounds: [CGDirectDisplayID: CGRect] = [:]
        var heights: [CGDirectDisplayID: CGFloat] = [:]
        var notches: [CGDirectDisplayID: CGRect] = [:]
    }

    @MainActor static func displays() -> Displays {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        var out = Displays()
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { continue }
            out.scales[id] = screen.backingScaleFactor
            out.bounds[id] = MenuBarStripPolicy.axRect(screen.frame, primaryHeight: primary)
            out.heights[id] = max(24, NSStatusBar.system.thickness, screen.safeAreaInsets.top)
            if let notch = GestureHUD.notchRect(screen) { out.notches[id] = MenuBarStripPolicy.axRect(notch, primaryHeight: primary) }
        }
        return out
    }

    static func capture(_ frames: [String: CGRect], displays info: Displays) async -> Result {
        guard hasPermission, !frames.isEmpty, !ScreenLock.isLocked,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return Result() }
        var result = Result()
        for display in content.displays {
            let bounds = CGDisplayBounds(display.displayID)
            guard bounds == info.bounds[display.displayID], let height = info.heights[display.displayID] else { continue }
            let notch = info.notches[display.displayID]
            // Only items wholly on this display and clear of its notch: an item
            // pushed off the next display, or under the notch, would come back
            // as app-menu text or black (Gemini 7.9).
            let mine = frames.filter { _, rect in
                MenuBarLayoutPolicy.inMenuBar(rect, bounds: bounds, height: height) && notch?.intersects(rect) != true
            }
            guard !mine.isEmpty, !ScreenLock.isLocked else { continue }
            let band = CGRect(x: 0, y: 0, width: bounds.width,
                              height: min(bounds.height, max(24, (mine.values.map(\.maxY).max() ?? 24) - bounds.minY + 1)))
            let scale = info.scales[display.displayID] ?? 2
            let configuration = SCStreamConfiguration()
            configuration.sourceRect = band
            configuration.width = Int(band.width * scale)
            configuration.height = Int(band.height * scale)
            configuration.showsCursor = false
            configuration.captureResolution = .best
            let filter = SCContentFilter(display: display, excludingWindows: [])
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { continue }
            // The scale the image really has (rounding, even widths).
            let sx = CGFloat(image.width) / max(1, band.width), sy = CGFloat(image.height) / max(1, band.height)
            for (key, frame) in mine {
                let local = CGRect(x: (frame.minX - bounds.minX) * sx, y: (frame.minY - bounds.minY) * sy,
                                   width: frame.width * sx, height: frame.height * sy).integral
                guard let crop = image.cropping(to: local) else { continue }
                // 7.10: the bar behind the icon is keyed out, so pictures sit on
                // any background without a box around them.
                let clean = removeBackground(crop) ?? crop
                result.images[key] = NSImage(cgImage: clean, size: NSSize(width: CGFloat(crop.width) / sx, height: CGFloat(crop.height) / sy))
            }
            if result.background == nil {
                // The right side, where the status items sit — not the notch or app menus.
                let bitmap = NSBitmapImageRep(cgImage: image)
                let start = Int(Double(bitmap.pixelsWide) * 0.65)
                let samples = stride(from: start, to: bitmap.pixelsWide, by: max(1, (bitmap.pixelsWide - start) / 24)).compactMap { bitmap.colorAt(x: $0, y: 1) }
                result.background = MenuBarLayoutPolicy.median(samples)
            }
        }
        return result
    }
}

@MainActor
final class MenuBarLayoutModel: ObservableObject {
    static let shared = MenuBarLayoutModel()

    @Published private(set) var items: [MenuBarLayoutItem] = []
    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var barColor: NSColor?
    /// 7.24: how bright the cached pictures are (see MenuBarLaneColor.lane).
    private(set) var pictureLuminance: Double?
    @Published private(set) var busy = false
    @Published private(set) var status: String? {
        // An Undo belongs to the move its message reports.
        didSet { lastMove = nil }
    }
    /// 7.63 (Ghidra report §2 #7, Bartender's and Ice's undo): the last move
    /// and where the icon was — its lane, and the icon right of it there.
    struct MoveUndo {
        let item: AOMMenuShelfItem
        let section: MenuBarSection
        let neighbor: AOMMenuShelfItem?
    }
    @Published private(set) var lastMove: MoveUndo?
    /// A single physical move can be outstanding. Retry only after the user
    /// asks, and never infer the target or its neighbour from a reused row.
    @Published private(set) var unconfirmedMove: MoveUndo?
    private var assignmentRevision = 0
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var scanNotice: String?
    @Published private(set) var positionReview: MenuBarPositionReview?
    @Published private(set) var lastScanComplete = false
    /// True in an isolated preview filled with sample items.
    @Published private(set) var isSample = false
    fileprivate var lastReveal = Date.distantPast

    private let worker = DispatchQueue(label: "com.kyw.aom.menubar-layout", qos: .userInitiated)
    private var generation = 0

    private init() {
        // Pictures from earlier reads, so the bar has real icons from the start
        // (Bartender keeps them on disk too; keys are identities, never places).
        // A new look (dark/light, wallpaper) gets new pictures at the next read.
        DistributedNotificationCenter.default().addObserver(forName: .appleInterfaceThemeChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MenuBarLayoutModel.shared.lastReveal = .distantPast }
        }
        // A position measured before unplugging a display must not be
        // blamed on the new screen's notch. No background reveal or rescan.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isSample, let review = self.positionReview,
                      !review.stale, review.screens != MenuBarPositionReview.currentScreens() else { return }
                self.positionReview = review.invalidated()
            }
        }
        // 7.24 (menu bar spec §3.2): the bar's colour is kept with its
        // pictures; without it, white icons from a dark bar were drawn on the
        // window's light grey until the next read.
        barColor = MenuBarLaneColor.stored()
        guard let folder = Self.cacheFolder else { return }
        // Gemini 7.9: names are hashes (a long key overran the 255-byte limit);
        // index.json maps them back. 9.2: up to 128 files, read off the main
        // thread; AOM's start waited for them.
        Self.diskQueue.async { [weak self] in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
                  let index = try? JSONDecoder().decode([String: String].self, from: data) else { return }
            var kept: [String: NSImage] = [:]
            for (file, key) in index { kept[key] = NSImage(contentsOf: folder.appendingPathComponent(file)) }
            let luminance = MenuBarLaneColor.iconLuminance(kept)
            AOMMain.async { [weak self] in
                guard let self, !self.isSample else { return }
                // One taken meanwhile is newer.
                self.pictureLuminance = self.pictureLuminance ?? luminance
                self.images = kept.merging(self.images) { _, new in new }
            }
        }
    }

    /// Application Support/AllOfMacOS/MenuBarImages (never in previews or tests).
    private static var cacheFolder: URL? {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return nil }
        let folder = AOMSupportDirectory.folder("MenuBarImages")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A fixed-length file name for a key (SHA-256, hex).
    nonisolated static func file(forKey key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).hex + ".png"
    }

    static let pictureLimit = 128
    private static let diskQueue = DispatchQueue(label: "com.kyw.aom.menubar-pictures", qos: .utility)

    /// Whether two pictures of an icon are the same, pixel by pixel.
    nonisolated static func samePixels(_ a: CGImage?, _ b: CGImage?) -> Bool {
        guard let a, let b, a.width == b.width, a.height == b.height, a.bytesPerRow == b.bytesPerRow, a.bitsPerPixel == b.bitsPerPixel,
              let left = a.dataProvider?.data, let right = b.dataProvider?.data else { return false }
        return CFEqual(left, right)
    }

    /// `earlier`: the pictures these replace. 9.2: one that hasn't changed is
    /// not written again.
    private func store(_ pictures: [String: NSImage], replacing earlier: [String: NSImage]) {
        guard let folder = Self.cacheFolder, !pictures.isEmpty else { return }
        // The index lists only the keys still pictured (no endless growth).
        let index = Dictionary(images.keys.map { (Self.file(forKey: $0), $0) }, uniquingKeysWith: { a, _ in a })
        let indexData = try? JSONEncoder().encode(index)
        let sources: [(URL, CGImage, NSSize, CGImage?)] = pictures.compactMap { key, image in
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return (folder.appendingPathComponent(Self.file(forKey: key)), cg, image.size,
                    earlier[key]?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        // 7.27: PNG encoding off the main thread, and files no longer in the
        // index are deleted (the folder only ever grew). One serial queue, so
        // an older write's clean-up never removes a newer write's picture.
        Self.diskQueue.async {
            for (url, cg, size, before) in sources where !Self.samePixels(cg, before) {
                // The point size goes into the PNG's resolution, so it loads at its size.
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = size
                if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: url, options: .atomic) }
            }
            if let indexData { try? indexData.write(to: folder.appendingPathComponent("index.json"), options: .atomic) }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasSuffix(".png") && index[name] == nil {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    var lanes: [MenuBarSection: [MenuBarLayoutItem]] { MenuBarLayoutPolicy.lanes(items) }

    // MARK: Reading the menu bar

    /// An isolated preview showing the 18-item sample
    /// (`--aom-preview-menubar-sample`). 7.38 (review): it never reads the
    /// real menu bar — a read the page started before the sample finished
    /// after it and replaced the sample with the runner's own items.
    static var showsSample: Bool {
        PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-menubar-sample")
    }

    /// Icons a picture was tried of without one coming back (behind the
    /// notch, off the screen); the next full read tries them again.
    private var pictureless = Set<String>()

    /// Shows everything for a moment if the Hider has items hidden, reads
    /// every item's place, takes their pictures and puts the Hider back.
    ///
    /// `onlyMissingPictures` (9.2): for a read that is about places. The Bar
    /// photographed every display for the icons that aren't in it, each time
    /// it opened, and wrote the same pictures to disk again.
    func refresh(quietly: Bool = false, reveal allowReveal: Bool = true, onlyMissingPictures: Bool = false) {
        // Gemini 7.9: one read at a time — a second one used to end the first's
        // reveal while it was still reading, and could cut into a move.
        guard !isSample, !busy, !Self.showsSample else { return }
        guard AXIsProcessTrusted() else {
            items = []
            positionReview = nil
            scanNotice = nil
            lastRefresh = nil
            lastScanComplete = false
            status = "Allow Accessibility so AOM can read the menu bar."
            return
        }
        generation &+= 1
        let ticket = generation
        busy = true
        if !quietly { status = nil }
        let hider = MenuBarHider.shared
        // Hidden items are read where they are (off screen); they are shown
        // for a moment only to take pictures still missing or 30 minutes old.
        // 9.3.1: never without Screen Recording, where no picture can come of
        // it, nor again for an icon that had none a moment ago: the hidden
        // icons flashed up each time the page opened.
        let tried = quietly ? pictureless : []
        let needsPictures = MenuBarItemImager.hasPermission
            && (items.isEmpty || items.contains { $0.section != .shown && images[$0.imageKey] == nil && !tried.contains($0.imageKey) }
                || Date().timeIntervalSince(lastReveal) > 30 * 60)
        let reveal = allowReveal && needsPictures && hider.isRunning
            && (hider.native ? MenuBarNativeHiding.shared.isHolding : hider.isCollapsed)
        if reveal { lastReveal = Date() }
        if reveal { hider.revealForInspection() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reveal ? (hider.native ? 0.9 : 0.45) : 0)) { [weak self] in
            self?.scan(ticket: ticket, onlyMissingPictures: onlyMissingPictures) { [weak self] current in
                // The Hider is put back whichever read this was; busy and the
                // time are the current read's (7.38 review: a read the sample
                // had replaced still cleared them).
                if reveal { MenuBarHider.shared.endInspection() }
                guard current else { return }
                self?.busy = false
                self?.lastRefresh = Date()
            }
        }
    }

    /// Reads the menu bar; `done(current)` runs once, `current` false when a
    /// newer read or the sample took over (`generation` moved on), in which
    /// case the read changed nothing.
    private func scan(ticket: Int, onlyMissingPictures: Bool = false, then done: @escaping @MainActor (_ current: Bool) -> Void) {
        let apps = AOMMenuShelfPolicy.orderedApps(NSWorkspace.shared.runningApplications)
        let hiderFrames = MenuBarHider.shared.axFrames()
        let screens = MenuBarPositionReview.currentScreens()
        let own = ProcessInfo.processInfo.processIdentifier
        let startingArrangement = MenuBarTriggers.shared.arrangementRevision
        let startingAssignment = assignmentRevision
        worker.async { [weak self] in
            let snapshot = AOMMenuShelfProbe.snapshot(apps: apps, deadline: 2.5, appLimit: apps.count)
            AOMMain.async { [weak self] in
                guard let self, ticket == self.generation else { done(false); return }
                guard AXIsProcessTrusted() else {
                    self.items = []
                    self.positionReview = nil
                    self.scanNotice = nil
                    self.lastScanComplete = false
                    self.status = "Allow Accessibility so AOM can read the menu bar."
                    done(true); return
                }
                let complete = snapshot.appsLeft == 0 && snapshot.items.allSatisfy { $0.process?.isCurrent == true }
                self.lastScanComplete = complete
                // AOM's own icons (its menu, weather) are items like any other;
                // only the Hider's chevron and dividers are left out.
                let native = MenuBarNativeHiding.isAvailable
                let arrangementUnchanged = startingArrangement == MenuBarTriggers.shared.arrangementRevision
                    && startingAssignment == self.assignmentRevision
                let current = screens == MenuBarPositionReview.currentScreens() && AOMScreenUse.shared.isInUse
                    && !ScreenLock.isLocked && arrangementUnchanged
                let migrationPending = native && !UserDefaults.standard.bool(forKey: "AOMMenuBarSections.seeded")
                    && MenuBarSectionStore.all.isEmpty
                let persistence = MenuBarLayoutPolicy.persistence(current: current, complete: complete,
                    arrangementUnchanged: arrangementUnchanged, migrationPending: migrationPending,
                    seedGeometryAvailable: hiderFrames.toggle != nil && !MenuBarNativeHiding.shared.isHolding)
                if persistence.seed, let chevron = hiderFrames.toggle {
                    // First run on macOS 27: what already sat left of the hide arrow starts Hidden.
                    let seed = MenuBarSectionStore.seed(items: snapshot.items.filter { $0.pid != own && !$0.ownerBundleID.isEmpty && !$0.ownerBundleID.hasPrefix("pid:") }.compactMap { item in
                        item.frame.map { (item.ownerBundleID, $0.minX) } }, chevronMinX: chevron.minX)
                    for (bundle, section) in seed { MenuBarSectionStore.set(section, for: bundle) }
                    UserDefaults.standard.set(true, forKey: "AOMMenuBarSections.seeded")
                }
                // 7.10: an app seen for the first time starts where the
                // "New Menu Bar Items" pill is (the policy `hide` also uses).
                let seen = MenuBarPrefs.seenApps
                let owners = Set(snapshot.items.filter {
                    $0.pid != own && !$0.ownerBundleID.isEmpty && !$0.ownerBundleID.hasPrefix("pid:")
                        && $0.scanComplete && $0.process?.isCurrent == true
                }.map(\.ownerBundleID))
                var sections = MenuBarSectionStore.all
                if native {
                    let placed = MenuBarTriggerPolicy.sections(running: Array(owners), stored: sections, seen: seen,
                                                               newItems: MenuBarPrefs.newItemsSection)
                    if persistence.rememberApps {
                        for (bundle, section) in placed where sections[bundle] == nil { MenuBarSectionStore.set(section, for: bundle) }
                        sections = placed
                    }
                }
                if persistence.rememberApps, !owners.isSubset(of: seen) { MenuBarPrefs.seenApps = seen.union(owners) }
                let laid = snapshot.items.filter { $0.process?.isCurrent == true && !MenuBarLayoutPolicy.isHiderControl($0, ownPID: own) }.map { item -> MenuBarLayoutItem in
                    let locked = MenuBarLayoutPolicy.lockedReason(item, ownPID: own, native: native)
                    let section: MenuBarSection = native
                        ? (locked == nil ? sections[item.ownerBundleID] ?? .shown : .shown)
                        : MenuBarLayoutPolicy.section(of: item.frame, divider: hiderFrames.divider, always: hiderFrames.always)
                    return MenuBarLayoutItem(item: item, section: section, lockedReason: locked)
                }
                self.items = laid
                self.scanNotice = snapshot.notice
                self.positionReview = MenuBarPositionReview(items: laid, screens: screens, gaps: snapshot.gaps,
                                                           stale: !current)
                guard current else { done(true); return }
                var frames: [String: CGRect] = [:]
                // While anything is hidden only the Shown items are where they look.
                let collapsed = MenuBarHider.shared.isRunning
                    && (native ? MenuBarNativeHiding.shared.isHolding : MenuBarHider.shared.isCollapsed)
                // What was hidden during this read wasn't tried by it.
                if !onlyMissingPictures {
                    let untried: Set<String> = collapsed ? Set(laid.filter { $0.section != .shown }.map(\.imageKey)) : []
                    self.pictureless.formIntersection(untried)
                }
                for entry in laid where !collapsed || entry.section == .shown {
                    let key = entry.imageKey
                    if onlyMissingPictures, self.images[key] != nil || self.pictureless.contains(key) { continue }
                    if let frame = entry.item.frame { frames[key] = frame }
                }
                let displays = MenuBarItemImager.displays()
                Task { @MainActor [weak self] in
                    let pictures = await MenuBarItemImager.capture(frames, displays: displays)
                    guard let self, ticket == self.generation else { done(false); return }
                    guard AOMScreenUse.shared.isInUse, screens == MenuBarPositionReview.currentScreens(),
                          startingArrangement == MenuBarTriggers.shared.arrangementRevision,
                          startingAssignment == self.assignmentRevision,
                          AXIsProcessTrusted(), MenuBarItemImager.hasPermission, !ScreenLock.isLocked
                    else { done(true); return }
                    let tried = collapsed || onlyMissingPictures ? Set(frames.keys) : Set(laid.map(\.imageKey))
                    self.pictureless.formUnion(tried.subtracting(pictures.images.keys))
                    // Pictures stay from earlier reads (an item behind the notch keeps its last one).
                    let earlier = self.images
                    var merged = earlier.merging(pictures.images) { _, new in new }
                    // 7.27: bounded. Past the limit only today's items and
                    // fresh pictures stay (removed apps' pictures piled up).
                    if merged.count > Self.pictureLimit {
                        let keep = Set(laid.map(\.imageKey)).union(pictures.images.keys)
                        merged = merged.filter { keep.contains($0.key) }
                    }
                    if !pictures.images.isEmpty {
                        self.pictureLuminance = MenuBarLaneColor.iconLuminance(merged)
                        self.images = merged
                    }
                    self.store(pictures.images, replacing: earlier)
                    if let color = pictures.background {
                        self.barColor = color
                        MenuBarLaneColor.store(color)
                    }
                    done(true)
                }
            }
        }
    }

    // MARK: Moving

    /// An AX position that belongs to multiple screens cannot safely be
    /// used for a move. This check does not alter any hiding preference.
    var mirrorReadOnly: Bool { !isSample && positionReview?.mirrored == true }

    /// Moves the real item to `section`, before `neighbor` in that lane (or
    /// at the lane's end nearest the divider), then reads the menu bar again
    /// and says whether macOS put it there.
    func move(_ id: String, to section: MenuBarSection, before neighbor: String? = nil, undoable: Bool = true) {
        guard !isSample else { sampleMove(id, to: section, before: neighbor); return }
        guard !busy, let entry = items.first(where: { $0.id == id }) else { return }
        guard entry.item.scanComplete, entry.item.process?.isCurrent == true else {
            status = "The icon could not be identified from the last read. Read the icons again."
            return
        }
        let undo = undoable ? MoveUndo(item: entry.item, section: entry.section, neighbor: rightNeighbor(of: entry)) : nil
        guard !mirrorReadOnly, !MenuBarPositionReview.currentScreens().contains(where: { $0.mirrored }) else {
            status = "Turn off display mirroring and read the icons again before moving them."
            return
        }
        if let reason = entry.lockedReason { status = "\(entry.item.displayName) can't move: \(reason)."; return }
        if MenuBarNativeHiding.isAvailable {
            assign(entry.item.ownerBundleID, to: section, name: entry.item.ownerName)
            if entry.section != section { lastMove = undo }
            return
        }
        let hider = MenuBarHider.shared
        guard hider.isRunning || section == .shown else {
            status = "Turn on Hide Icons to give the menu bar hidden sections."
            return
        }
        busy = true
        status = "Moving \(entry.item.displayName)…"
        // The state to come back to is read before the always-hidden divider
        // is added (Gemini 7.9: adding it first left everything shown).
        hider.revealForInspection()
        if section == .alwaysHidden, !hider.hasAlwaysSection {
            hider.setAlwaysSection(true, announce: false)
        }
        let target = entry.item
        let neighborItem = neighbor.flatMap { key in items.first { $0.id == key }?.item }
        let request = MoveUndo(item: target, section: section, neighbor: neighborItem)
        let input = MenuBarInputTicket()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self else { return }
            let frames = hider.axFrames()
            let apps = AOMMenuShelfPolicy.orderedApps(NSWorkspace.shared.runningApplications.filter {
                $0.processIdentifier == target.pid || $0.processIdentifier == neighborItem?.pid })
            self.worker.async { [weak self] in
                // Fresh geometry for both, found again by their identity.
                let snapshot = AOMMenuShelfProbe.snapshot(apps: apps, deadline: 1.5)
                func fresh(_ item: AOMMenuShelfItem?) -> CGRect? {
                    guard let item else { return nil }
                    return MenuBarLayoutPolicy.match(item, in: snapshot.items)?.frame
                }
                let from = fresh(target)
                let before = fresh(neighborItem)
                let to = MenuBarLayoutPolicy.dropPoint(section: section, before: before, toggle: frames.toggle,
                                                       divider: frames.divider, always: frames.always)
                var moved = false
                if let from, let to, snapshot.appsLeft == 0, neighbor == nil || before != nil,
                   target.process?.isCurrent == true, neighborItem == nil || neighborItem?.process?.isCurrent == true,
                   input.contains(from), input.contains(CGRect(origin: to, size: CGSize(width: 1, height: 1))),
                   before.map(input.contains) ?? true {
                    moved = MenuBarCommandDrag.perform(from: CGPoint(x: from.midX, y: from.midY), to: to, ticket: input) {
                        target.process?.isCurrent == true && (neighborItem == nil || neighborItem?.process?.isCurrent == true)
                    }
                }
                usleep(450_000)
                AOMMain.async { [weak self] in
                    guard let self else { return }
                    self.busy = false
                    if !moved || !input.current {
                        hider.endInspection()
                        if neighbor == nil || neighborItem != nil { self.unconfirmedMove = request }
                        self.status = "\(target.displayName) isn't on screen (behind the notch?). ⌘-drag it yourself, then Refresh."
                        return
                    }
                    self.generation &+= 1
                    let ticket = self.generation
                    self.busy = true
                    self.scan(ticket: ticket) { [weak self] current in
                        hider.endInspection()
                        guard let self, current else { return }
                        self.busy = false
                        self.lastRefresh = Date()
                        let placed = self.entry(for: target)
                        let neighbor = neighborItem.flatMap { self.entry(for: $0) }
                        let orderConfirmed = neighborItem == nil || (neighbor?.section == section &&
                            (placed?.item.frame?.midX ?? .infinity) < (neighbor?.item.frame?.midX ?? -.infinity))
                        if placed?.section == section && placed?.item.frame != nil && orderConfirmed {
                            self.unconfirmedMove = nil
                            self.status = "Moved \(target.displayName) to \(section.title)."
                            self.lastMove = undo
                        } else {
                            self.unconfirmedMove = request
                            self.status = "macOS didn't move \(target.displayName). Hold ⌘ and drag it in the menu bar, then Refresh."
                        }
                    }
                }
            }
        }
    }

    func retryMove() {
        guard !busy, !isSample, let request = unconfirmedMove else { return }
        let neighbor = request.neighbor.flatMap { self.entry(for: $0) }
        guard let entry = self.entry(for: request.item), request.neighbor == nil || neighbor?.section == request.section,
              !MenuBarTriggers.shared.settling, NSEvent.pressedMouseButtons == 0 else {
            status = "The icons changed. Read the icons again and select the one to move."
            return
        }
        move(entry.id, to: request.section, before: neighbor?.id)
    }

    /// Puts the last moved icon back: its old lane, left of the icon that
    /// was right of it (both found again after the rescans).
    func undoLastMove() {
        guard !busy, !mirrorReadOnly, !MenuBarPositionReview.currentScreens().contains(where: { $0.mirrored }) else { return }
        // 9.3.1: on macOS 27 a move is the app's section and nothing else. With
        // two icons of one app side by side, Undo looked for the neighbour in
        // the old section, or for the icon by its place, and gave up.
        if let undo = lastMove, MenuBarNativeHiding.isAvailable {
            guard !busy else { return }
            lastMove = nil
            assign(undo.item.ownerBundleID, to: undo.section, name: undo.item.ownerName)
            return
        }
        guard let undo = lastMove, let moved = self.entry(for: undo.item) else { lastMove = nil; return }
        let neighbor = undo.neighbor.flatMap { self.entry(for: $0) }
        guard undo.neighbor == nil || neighbor?.section == undo.section else {
            status = "The neighboring icon changed. Read the icons again."
            return
        }
        move(moved.id, to: undo.section, before: neighbor?.id, undoable: false)
    }

    private func entry(for item: AOMMenuShelfItem) -> MenuBarLayoutItem? {
        guard let match = MenuBarLayoutPolicy.match(item, in: items.map(\.item)) else { return nil }
        return items.first { $0.item == match }
    }

    /// The icon right of `entry` in its lane, as the last scan placed them.
    private func rightNeighbor(of entry: MenuBarLayoutItem) -> AOMMenuShelfItem? {
        guard let x = entry.item.frame?.minX else { return nil }
        return items.filter { $0.section == entry.section && $0.id != entry.id && ($0.item.frame?.minX ?? -.infinity) > x }
            .min { ($0.item.frame?.minX ?? 0) < ($1.item.frame?.minX ?? 0) }?.item
    }

    /// 7.10 (macOS 27): an app's section is a setting, applied at once —
    /// all of its icons move together, nothing is dragged in the menu bar.
    func assign(_ bundle: String, to section: MenuBarSection, name: String) {
        guard !bundle.isEmpty, !bundle.hasPrefix("pid:") else {
            status = "This app has no stable bundle identifier."
            return
        }
        assignmentRevision &+= 1
        let ticket = assignmentRevision
        let arrangement = MenuBarTriggers.shared.arrangementRevision
        MenuBarSceneMonitor.shared.manualChoice()
        MenuBarSectionStore.set(section, for: bundle)
        positionReview = positionReview?.invalidated()
        for index in items.indices where items[index].item.ownerBundleID == bundle && items[index].lockedReason == nil {
            items[index].section = section
        }
        let hider = MenuBarHider.shared
        if hider.isRunning { hider.reapply() }
        // Gemini 7.10: with icons showing, a move to Hidden changed nothing you
        // could see — hide now, as Bartender does when you drop it there.
        if section != .shown, hider.isRunning, !hider.isCollapsed, !MenuBarTriggers.shared.wideHold {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                let triggers = MenuBarTriggers.shared
                guard self?.assignmentRevision == ticket, triggers.arrangementRevision == arrangement,
                      !triggers.settling, !triggers.wideHold, NSEvent.pressedMouseButtons == 0,
                      MenuBarSectionStore.all[bundle] == section, hider.isRunning, !hider.isCollapsed else { return }
                hider.collapse(quiet: true)
            }
        }
        // Wait for the native bar to settle. Only a new scan can assert that a collision is gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.assignmentRevision == ticket, !self.busy, !self.isSample else { return }
            self.refresh(quietly: true, reveal: false)
        }
        switch section {
        case .shown: status = "\(name) stays in the menu bar."
        case .hidden: status = hider.isRunning ? "\(name) assigned to Hidden. Use the hide arrow or the Bar to reveal it." : "\(name) will hide once Hide icons is on."
        case .alwaysHidden: status = hider.isRunning ? "\(name) assigned to Always Hidden. Use ⌥-click or Show All." : "\(name) will hide once Hide icons is on."
        }
    }

    /// A preset changed every app's section: the lanes follow at once.
    func reloadSections() {
        guard !isSample else { return }
        assignmentRevision &+= 1
        let sections = MenuBarSectionStore.all
        positionReview = positionReview?.invalidated()
        for index in items.indices where items[index].lockedReason == nil {
            items[index].section = sections[items[index].item.ownerBundleID] ?? .shown
        }
    }

    /// One row per app for the list under the lanes (Bartender's item list).
    var apps: [(bundle: String, name: String, items: [MenuBarLayoutItem])] {
        var order: [String] = []
        var groups: [String: [MenuBarLayoutItem]] = [:]
        for entry in items.sorted(by: { ($0.item.frame?.minX ?? 0) > ($1.item.frame?.minX ?? 0) }) {
            let key = entry.item.ownerBundleID
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(entry)
        }
        return order.map { key in
            let name = MenuBarSectionStore.systemOwners.contains(key) ? "macOS" : groups[key]?.first?.item.ownerName ?? key
            return (key, name, groups[key] ?? [])
        }
    }

    // MARK: Sample (isolated previews)

    /// `--aom-preview-menubar-sample`: 18 items with long Korean names, as a
    /// full menu bar looks, so the page is checked with real-looking data.
    func loadSample() {
        // 7.38 (review): a read still running belongs to the real menu bar;
        // a new generation makes it change nothing when it finishes.
        generation &+= 1
        busy = false
        isSample = true
        let entries: [(String, String, String, String, MenuBarSection, String?)] = [
            ("com.kakao.KakaoTalkMac", "카카오톡", "카카오톡 새 메시지 3개", "message.fill", .shown, nil),
            ("com.microsoft.OneDrive", "OneDrive", "원드라이브 동기화 일시 중지됨", "cloud.fill", .shown, nil),
            ("com.agilebits.onepassword7", "1Password 7", "1Password 7 – 암호 관리자", "key.fill", .shown, nil),
            ("eu.exelban.Stats", "Stats", "CPU 사용량 미니 그래프 23%", "cpu", .shown, nil),
            ("com.raycast.macos", "Raycast", "Raycast", "magnifyingglass.circle.fill", .shown, nil),
            ("com.apple.MenuBarAgent", "MenuBarAgent", "Battery", "battery.75percent", .shown, nil),
            ("com.apple.MenuBarAgent", "MenuBarAgent", "Sound", "speaker.wave.2.fill", .shown, nil),
            ("com.apple.MenuBarAgent", "MenuBarAgent", "Control Center", "switch.2", .shown, "macOS keeps it at the right end"),
            ("com.apple.MenuBarAgent", "MenuBarAgent", "Clock", "clock", .shown, "macOS keeps it at the right end"),
            ("com.docker.docker", "Docker Desktop", "Docker Desktop 엔진 실행 중", "shippingbox.fill", .hidden, nil),
            ("com.getdropbox.dropbox", "Dropbox", "Dropbox 최신 상태", "drop.fill", .hidden, nil),
            ("com.knollsoft.Rectangle", "Rectangle", "Rectangle 창 정리", "rectangle.split.2x1.fill", .hidden, nil),
            ("com.if.Amphetamine", "Amphetamine", "잠자기 방지 남은 시간 1시간 25분", "pills.fill", .hidden, nil),
            ("com.bjango.istatmenus", "iStat Menus", "iStat Menus 배터리 남은 시간", "gauge.with.dots.needle.67percent", .hidden, nil),
            ("kr.co.hancom.input", "한컴 입력기", "한글 입력기 상태 표시", "character.bubble.fill", .hidden, nil),
            ("com.weather.widget", "날씨 위젯", "서울특별시 종로구 맑음 6°", "sun.max.fill", .alwaysHidden, nil),
            ("com.tailscale.ipn.macos", "Tailscale", "Tailscale 연결됨 – 사무실 네트워크", "network", .alwaysHidden, nil),
            ("org.pqrs.Karabiner-Elements", "Karabiner-Elements", "Karabiner 프로필 기본값", "keyboard.fill", .alwaysHidden, nil),
        ]
        var x: CGFloat = 400
        var laid: [MenuBarLayoutItem] = []
        var pictures: [String: NSImage] = [:]
        for (index, entry) in entries.enumerated() {
            let item = AOMMenuShelfItem(pid: pid_t(9000 + index), ownerBundleID: entry.0, ownerName: entry.1, title: entry.2,
                                        axIdentifier: entry.0 == "com.apple.MenuBarAgent" ? "com.apple.menuextra.\(entry.2.lowercased().replacingOccurrences(of: " ", with: ""))" : "",
                                        ordinal: 0, siblings: 1, frame: CGRect(x: x, y: 0, width: 30, height: 24),
                                        axDescription: entry.2)
            x += 32
            let row = MenuBarLayoutItem(item: item, section: entry.4, lockedReason: entry.5)
            laid.append(row)
            pictures[row.imageKey] = Self.sampleImage(entry.3)
        }
        items = laid
        // A deterministic sample, not the runner's display or a live scan.
        let screen = MenuBarPositionReview.Screen(id: 1, name: "Sample display",
            geometry: .init(frame: CGRect(x: 0, y: 0, width: 960, height: 600),
                            notch: CGRect(x: 454, y: 0, width: 52, height: 30)))
        positionReview = MenuBarPositionReview(items: laid, screens: [screen])
        scanNotice = nil
        lastScanComplete = true
        pictureLuminance = MenuBarLaneColor.iconLuminance(pictures)
        images = pictures
        status = nil
        // 7.24: a dark slate bar with white icons (was a saturated blue that
        // stood out on the dark page).
        barColor = NSColor(srgbRed: 0.165, green: 0.192, blue: 0.251, alpha: 1)
        lastRefresh = Date()
    }

    private func sampleMove(_ id: String, to section: MenuBarSection, before neighbor: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].lockedReason == nil else { return }
        let bundle = items[index].item.ownerBundleID
        for other in items.indices where items[other].item.ownerBundleID == bundle && items[other].lockedReason == nil {
            items[other].section = section
        }
        if let review = positionReview { positionReview = MenuBarPositionReview(items: items, screens: review.screens) }
        status = "Moved \(items[index].item.displayName) to \(section.title)."
    }

    /// A menu-bar-sized template picture for sample items.
    static func sampleImage(_ symbol: String) -> NSImage {
        let size = NSSize(width: 30, height: 24)
        return NSImage(size: size, flipped: false) { rect in
            guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 13, weight: .medium)) else { return false }
            let tinted = NSImage(size: glyph.size, flipped: false) { inner in
                glyph.draw(in: inner)
                NSColor.white.set()
                inner.fill(using: .sourceAtop)
                return true
            }
            tinted.draw(in: NSRect(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2,
                                   width: glyph.size.width, height: glyph.size.height))
            return true
        }
    }
}

/// 7.24 (menu bar spec §3.2): the lane behind the icon pictures — the read
/// bar colour, kept between launches and calmed (saturation × 0.55) so a
/// vivid wallpaper doesn't shout from the page; before any read, a slate
/// when the cached pictures are light (white icons), else the window colour.
enum MenuBarLaneColor {
    static let key = "AOMMenuBarLaneColor"

    static func store(_ color: NSColor, defaults: UserDefaults = .standard) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests,
              let rgb = color.usingColorSpace(.sRGB) else { return }
        defaults.set([Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent)], forKey: key)
    }

    static func stored(defaults: UserDefaults = .standard) -> NSColor? {
        guard !PresetManager.isUIPreview,
              let parts = defaults.array(forKey: key) as? [Double], parts.count == 3 else { return nil }
        return NSColor(srgbRed: parts[0], green: parts[1], blue: parts[2], alpha: 1)
    }

    /// Pure: the same lightness with less colour.
    static func calmed(_ color: NSColor) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB) else { return color }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s * 0.55, brightness: b, alpha: 1)
    }

    static let slate = NSColor(srgbRed: 0.165, green: 0.192, blue: 0.251, alpha: 1)

    /// Of the same icons each time (9.2): a dictionary's first 24 are others
    /// at every launch, and the lane's shade changed with them.
    static func iconLuminance(_ images: [String: NSImage]) -> Double? {
        iconLuminance(images.sorted { $0.key < $1.key }.prefix(24).map(\.value))
    }

    /// Mean luminance (0…1) of the opaque pixels of `images`, nil without any.
    static func iconLuminance(_ images: [NSImage]) -> Double? {
        var total = 0.0, count = 0.0
        for image in images.prefix(24) {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let w = 16, h = 12
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 128 {
                let alpha = Double(pixels[i + 3]) / 255
                let r = Double(pixels[i]) / 255 / alpha, g = Double(pixels[i + 1]) / 255 / alpha, b = Double(pixels[i + 2]) / 255 / alpha
                total += 0.2126 * r + 0.7152 * g + 0.0722 * b
                count += 1
            }
        }
        return count > 0 ? total / count : nil
    }

    /// Pure: the lane before any bar colour is known.
    static func fallback(iconLuminance: Double?) -> NSColor? {
        guard let iconLuminance, iconLuminance > 0.6 else { return nil }
        return slate
    }

    static func luminance(_ color: NSColor) -> Double? {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        return Double(0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent)
    }

    /// Pure: the lane to draw. Light pictures (white icons from a dark bar)
    /// never sit on a light lane — pictures and the bar colour can come from
    /// different reads (a cached picture, a bar read after the look changed).
    static func lane(bar: NSColor?, iconLuminance: Double?) -> NSColor? {
        guard let bar else { return fallback(iconLuminance: iconLuminance) }
        if let icons = iconLuminance, icons > 0.6, (luminance(bar) ?? 0) > 0.55 { return slate }
        return bar
    }
}
