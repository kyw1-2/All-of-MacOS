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

    /// The size asked for, when `window` is the main window.
    static func requested(for window: NSWindow) -> CGSize? {
        window === self.window ? requested : nil
    }

    /// Pure: the window has at least the size asked for.
    nonisolated static func reached(frame: CGSize, requested: CGSize) -> Bool {
        frame.width >= requested.width - 0.5 && frame.height >= requested.height - 0.5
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
}
