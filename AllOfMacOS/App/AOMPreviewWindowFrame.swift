import AppKit
import ObjectiveC

/// 7.37 (D6): what an isolated preview's snapshot says about its main window
/// — the size `--aom-preview-size` asked for and whether the window really
/// has it. 7.36's "1320×860" pictures were 1024×674: CI's screen is
/// 1024×768, and AppKit fits a titled window into its screen when it is
/// shown. Nothing here runs outside an isolated preview.
@MainActor
enum AOMPreviewWindowFrame {
    private(set) static weak var window: NSWindow?
    private(set) static var requested: CGSize?

    /// Called once, when the preview first sizes its main window.
    static func adopt(_ window: NSWindow, size: CGSize) {
        guard PresetManager.isUIPreview else { return }
        self.window = window
        requested = size
        keepFrames(of: window)
        apply()
    }

    /// Sizes the main window as asked again, its top-left kept — before a
    /// snapshot, since showing it may have fitted it to the screen.
    static func apply() {
        guard let window, let requested, !matches(window.frame.size, requested) else { return }
        var frame = window.frame
        frame.origin.y += frame.height - requested.height
        frame.size = requested
        window.setFrame(frame, display: true)
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    /// A Settings window has a different minimum and lifecycle from Workspace.
    /// Resize only the window that actually hosts one of our Settings markers,
    /// preserving its own height; a requested main frame is never a substitute.
    static func applySettingsWidthIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard AOMPreviewSection.enabled, args.contains("--aom-preview-settings"),
              let i = args.firstIndex(of: "--aom-preview-settings-width"), args.indices.contains(i + 1),
              let width = Int(args[i + 1]), [680, 780, 800, 920, 1100].contains(width) else { return }
        for candidate in NSApp.windows where candidate.isVisible && candidate !== window {
            guard let root = candidate.contentView,
                  AOMPreviewSection.read(in: root).keys.contains(where: { $0.hasPrefix("settings.") }) else { continue }
            keepFrames(of: candidate)
            var frame = candidate.frame
            frame.size.width = CGFloat(width)
            // A whole page in one picture, as far as the screen goes.
            if args.contains("--aom-preview-settings-tall") {
                let top = frame.maxY
                frame.size.height = min(1_400, top - (candidate.screen?.visibleFrame.minY ?? 0))
                frame.origin.y = top - frame.size.height
            }
            candidate.setFrame(frame, display: true)
            return
        }
    }
#endif

    /// The size asked for, when `window` is the main window.
    static func requested(for window: NSWindow) -> CGSize? {
        window === self.window ? requested : nil
    }

    /// Pure: the window has the size asked for. 7.38 (review): "at least"
    /// passed a window asked to be 980 × 600 that was 980 × 652, its minimum.
    nonisolated static func reached(frame: CGSize, requested: CGSize) -> Bool {
        abs(frame.width - requested.width) <= 0.5 && abs(frame.height - requested.height) <= 0.5
    }

    /// What a snapshot's window is against the frame asked for (the
    /// contract is the window's frame, title bar and toolbar included).
    enum Fit: String {
        /// The frame asked for.
        case asked
        /// Larger: the frame asked for is below the window's minimum, which
        /// it keeps; the snapshot is named for the frame it really has.
        case minimum
        /// Smaller: fitted to a smaller screen; the size asked is unverified.
        case smaller
    }

    nonisolated static func fit(frame: CGSize, requested: CGSize) -> Fit {
        if reached(frame: frame, requested: requested) { return .asked }
        let short = frame.width < requested.width - 0.5 || frame.height < requested.height - 0.5
        return short ? .smaller : .minimum
    }

    private static func matches(_ size: CGSize, _ requested: CGSize) -> Bool {
        abs(size.width - requested.width) <= 0.5 && abs(size.height - requested.height) <= 0.5
    }

    /// In a preview process only, windows of the main window's class keep
    /// the frame they are given instead of being fitted into a smaller
    /// screen (`constrainFrameRect(_:to:)` returns the frame unchanged).
    private static func keepFrames(of window: NSWindow) {
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        let windowClass: AnyClass = type(of: window)
        let selector = #selector(NSWindow.constrainFrameRect(_:to:))
        guard let method = class_getInstanceMethod(windowClass, selector) else { return }
        let keep: @convention(block) (NSWindow, NSRect, NSScreen?) -> NSRect = { _, frame, _ in frame }
        class_replaceMethod(windowClass, selector, imp_implementationWithBlock(keep), method_getTypeEncoding(method))
        #endif
    }
}

/// 7.37 (D6): the width-driven layout pages chose — which panes are on
/// screen (Automation's list, steps and step inspector; Folder Rules' list,
/// detail and inspector) — for the preview snapshot's report, so CI checks
/// the wide layout rather than a picture.
@MainActor
enum AOMPreviewLayoutReport {
    private(set) static var pages: [String: [String: Any]] = [:]

    static func record(_ page: String, width: CGFloat, arrangement: AOMWorkbenchArrangement, panes: [String: Bool]) {
        guard PresetManager.isUIPreview, width > 0 else { return }
        var facts: [String: Any] = panes
        facts["width"] = Double(width)
        facts["arrangement"] = "\(arrangement)"
        pages[page] = facts
    }

    /// 7.38 (review): what a window did that its picture can't prove — the
    /// row Compare opened at — read by the snapshot's checks. Numbers,
    /// strings and arrays of them only (the report is JSON).
    static func note(_ page: String, _ facts: [String: Any]) {
        guard PresetManager.isUIPreview else { return }
        pages[page, default: [:]].merge(facts) { _, new in new }
    }
}
