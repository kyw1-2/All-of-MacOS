import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

/// Configure only the enclosing scroll surface. Reapply when SwiftUI changes
/// scroller visibility, so the system's "Always" setting cannot add a gutter to
/// a timeline or tool strip. Content, wheel events and momentum remain native.
struct NativeScrollChrome: NSViewRepresentable {
    enum Mode: Equatable { case hidden, overlay }
    var mode: Mode
    init(_ mode: Mode) { self.mode = mode }
    func makeNSView(context: Context) -> ScrollChromeView { ScrollChromeView(mode: mode) }
    func updateNSView(_ view: ScrollChromeView, context: Context) {
        guard view.mode != mode else { return }
        view.mode = mode
        view.attach()
    }

    final class ScrollChromeView: NSView {
        var mode: Mode
        private weak var scrollView: NSScrollView?
        private var observations: [NSKeyValueObservation] = []
        private var applying = false
        private var attachScheduled = false
        init(mode: Mode) { self.mode = mode; super.init(frame: .zero) }
        required init?(coder: NSCoder) { return nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attach() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        // Layout runs on every scroll frame of a lazy stack; only look for the
        // scroll view until it has been found (it never changes afterwards).
        override func layout() { super.layout(); if scrollView == nil { attach() } }
        func attach() {
            guard window != nil else { observations.removeAll(); scrollView = nil; return }
            guard !attachScheduled else { return }
            attachScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.attachScheduled = false
                guard self.window != nil else { return }
                var target = self.enclosingScrollView
                if target == nil {
                    var parent = self.superview
                    for _ in 0..<3 {
                        guard let current = parent else { break }
                        target = current.subviews.compactMap { $0 as? NSScrollView }.first
                        if target != nil { break }
                        parent = current.superview
                    }
                }
                guard let target else { return }
                if self.scrollView !== target {
                    self.observations.removeAll()
                    self.scrollView = target
                    self.observations = [
                        target.observe(\.hasHorizontalScroller, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } },
                        target.observe(\.hasVerticalScroller, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } },
                        target.observe(\.scrollerStyle, options: [.new]) { [weak self] _, _ in MainActor.assumeIsolated { self?.apply() } }
                    ]
                }
                self.apply()
            }
        }
        private func apply() {
            guard !applying, let scrollView else { return }
            applying = true
            defer { applying = false }
            if scrollView.scrollerStyle != .overlay { scrollView.scrollerStyle = .overlay }
            if !scrollView.autohidesScrollers { scrollView.autohidesScrollers = true }
            if scrollView.borderType != .noBorder { scrollView.borderType = .noBorder }
            if mode == .hidden {
                if scrollView.hasHorizontalScroller { scrollView.hasHorizontalScroller = false }
                if scrollView.hasVerticalScroller { scrollView.hasVerticalScroller = false }
            }
        }
    }
}

/// Transparency is visible without making a preview depend on desktop colours.
struct TransparencyGrid: View {
    var body: some View {
        Canvas { context, size in
            let side = AOMSpace.x3 - AOMSpace.x0_5
            var squares = Path()
            for row in 0..<Int(ceil(size.height / side)) {
                for column in 0..<Int(ceil(size.width / side)) where (row + column).isMultiple(of: 2) {
                    squares.addRect(CGRect(x: CGFloat(column) * side, y: CGFloat(row) * side, width: side, height: side))
                }
            }
            context.fill(squares, with: .color(AOMColor.track))
        }.background(AOMColor.raised).allowsHitTesting(false)
    }
}

// MARK: - Paste-like palette and height resizing, using original UI primitives.

enum PasteClipboardPalette {
    /// Pinboard colours in Paste's order.
    static let boardColors = ClipboardStore.boardColors

    static func board(_ name: String) -> Color { Color(nsColor: nsBoard(name)) }

    static func nsBoard(_ name: String) -> NSColor {
        switch name.lowercased() {
        case "red": return .systemRed
        case "orange": return .systemOrange
        case "yellow": return .systemYellow
        case "green": return .systemGreen
        case "purple": return .systemPurple
        case "pink": return .systemPink
        case "gray": return .systemGray
        default: return .systemBlue
        }
    }

    /// Non-template colour dot for NSMenu items (SF Symbols would be tinted).
    static func swatch(_ name: String, selected: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            nsBoard(name).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)).fill()
            if selected {
                NSColor.white.setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: 5, dy: 5)).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Paste 6.5 on macOS 26 uses a Liquid Glass shelf (radius 26, 8 pt inset);
/// earlier systems keep the translucent popover material.
/// The shelf uses the shared floating material, so it gains the same
/// Reduce Transparency / Increase Contrast fallbacks as every other panel.
struct PastePanelBackground: ViewModifier {
    func body(content: Content) -> some View {
        content.aomFloatingSurface(.panel, radius: AOMRadius.panel + 4)
    }
}

struct PastePanelResizeGrip: NSViewRepresentable {
    func makeNSView(context: Context) -> ResizableGripView { ResizableGripView() }
    func updateNSView(_ nsView: ResizableGripView, context: Context) {}

    final class ResizableGripView: NSView {
        private var initialY: CGFloat = 0
        private var initialHeight: CGFloat = 0

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            // Double-clicking the edge restores the default shelf height.
            if event.clickCount == 2 {
                var frame = window.frame
                frame.size.height = ClipboardPanelController.defaultHeight
                window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                UserDefaults.standard.removeObject(forKey: "AOMClipboardPanelHeight")
                return
            }
            initialY = window.convertPoint(toScreen: event.locationInWindow).y
            initialHeight = window.frame.height
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let y = window.convertPoint(toScreen: event.locationInWindow).y
            let height = ClipboardPanelController.clampedHeight(initialHeight + y - initialY,
                                                               visibleHeight: window.screen?.visibleFrame.height ?? 900)
            var frame = window.frame
            frame.size.height = height
            window.setFrame(frame, display: true)
            UserDefaults.standard.set(Double(height), forKey: "AOMClipboardPanelHeight")
        }
    }
}

enum PasteClipboardDrag {
    static let entryType = "com.kyw.allofmacos.clipboard-pinboard-entry"
    static let boardType = "com.kyw.allofmacos.clipboard-pinboard"
}

/// Visible-card tracking for ⌘1–9. On macOS 15+ the indices come from the
/// scroll offset arithmetically and are published only when the visible range
/// changes; the old per-card geometry preference (re-evaluated every scroll
/// frame) remains only for macOS 14.
struct ClipboardVisibleRangeTracker: ViewModifier {
    let ids: [UUID]
    let pitch: CGFloat
    let side: CGFloat
    let inset: CGFloat
    let viewportWidth: CGFloat
    let state: ClipboardPanelState

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { _, offset in
                publish(offset: offset)
            }
            .onAppear { publish(offset: 0) }
            .onChange(of: ids) { _, _ in publish(offset: 0) }
        } else {
            content.onPreferenceChange(ClipboardVisibleCardsKey.self) { frames in
                let viewport = CGRect(x: 0, y: 0, width: viewportWidth, height: .greatestFiniteMagnitude)
                let visible = frames.filter { $0.value.intersects(viewport) }
                    .sorted { $0.value.minX < $1.value.minX }.map(\.key)
                if state.visibleCardIDs != visible { state.visibleCardIDs = visible }
            }
        }
    }

    private func publish(offset: CGFloat) {
        let range = ClipboardShelfGeometry.visibleRange(offset: offset, viewportWidth: viewportWidth,
                                                        pitch: pitch, side: side, inset: inset, count: ids.count)
        let visible = Array(ids[range])
        if state.visibleCardIDs != visible { state.visibleCardIDs = visible }
    }
}

struct ClipboardLegacyVisibilityProbe: ViewModifier {
    let id: UUID
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content } else {
            content.background(GeometryReader { geometry in
                Color.clear.preference(key: ClipboardVisibleCardsKey.self,
                                       value: [id: geometry.frame(in: .named("clipboardViewport"))])
            })
        }
    }
}

enum ClipboardShelfGeometry {
    /// Indices of cards intersecting the viewport for a horizontal shelf
    /// whose card `i` spans `inset + i·pitch … + side`.
    static func visibleRange(offset: CGFloat, viewportWidth: CGFloat, pitch: CGFloat,
                             side: CGFloat, inset: CGFloat, count: Int) -> Range<Int> {
        guard count > 0, pitch > 0 else { return 0..<0 }
        let first = Int(floor((offset - inset - side) / pitch)) + 1
        let last = Int(floor((offset + viewportWidth - inset) / pitch))
        let lower = min(max(first, 0), count), upper = min(max(last + 1, lower), count)
        return lower..<upper
    }
}

private struct ClipboardVisibleCardsKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

/// Every referenced file gets the same Quick Look surface; multi-file clips
/// retain their order and let the user navigate without leaving the preview.
@MainActor
struct ClipboardFilesPreview: View {
    let urls: [URL]
    @State var selected = 0
    var current: URL? { urls.indices.contains(selected) ? urls[selected] : urls.first }

    var body: some View {
        VStack(spacing: 0) {
            if let url = current {
                if urls.count > 1 {
                    HStack(spacing: AOMSpace.x3) {
                        Button { selected = max(0, selected - 1) } label: { Image(systemName: "chevron.left") }
                            .disabled(selected == 0).help("Previous File")
                        Picker("File", selection: $selected) {
                            ForEach(Array(urls.enumerated()), id: \.offset) { index, item in
                                Text("\(index + 1). \(item.lastPathComponent)").tag(index)
                            }
                        }.labelsHidden()
                        Text("\(selected + 1) / \(urls.count)").font(AOMFont.caption).monospacedDigit().foregroundStyle(AOMColor.textSecondary)
                        Button { selected = min(urls.count - 1, selected + 1) } label: { Image(systemName: "chevron.right") }
                            .disabled(selected >= urls.count - 1).help("Next File")
                    }.padding(AOMSpace.x3)
                    Divider()
                }
                if FileManager.default.fileExists(atPath: url.path) {
                    ClipboardFileQuickLookView(url: url).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: AOMSpace.x3) {
                        Image(systemName: "doc.badge.ellipsis").font(AOMFont.hero.weight(.regular))
                            .symbolRenderingMode(.hierarchical).foregroundStyle(AOMColor.textSecondary)
                        Text("File is no longer at its original location").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                        Text(url.path).font(AOMFont.caption).textSelection(.enabled).foregroundStyle(AOMColor.textSecondary)
                    }.padding(AOMSpace.x4).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                HStack {
                    Text(url.lastPathComponent).font(AOMFont.caption).foregroundStyle(AOMColor.text).lineLimit(1)
                    Spacer()
                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Open") { NSWorkspace.shared.open(url) }
                        .disabled(!FileManager.default.fileExists(atPath: url.path))
                }.padding(AOMSpace.x3)
            }
        }
        .onChange(of: urls) { _, _ in selected = 0 }
    }
}

/// Paste-style relative dates: "Just now", "16 minutes ago", "2 hours ago",
/// "Yesterday", then "5 days ago".
enum ClipboardRelativeDate {
    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .named
        return formatter
    }()

    static func string(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return String(localized: "Just now") }
        return formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

/// The shelf card's header strip: one line (3.3.5, was 38 / 42 pt for two).
/// How long a shelf message stays: long enough to read it.
enum ClipboardStatusTiming {
    static func seconds(for message: String) -> Double {
        let words = message.split(whereSeparator: \.isWhitespace).count
        return min(8, max(3.5, Double(words) / 3))
    }
}

/// Paste's card measurements, which the shelf keeps (design-3.4.0 b.17).
enum ShelfCardMetrics {
    /// The coloured header: the title over the time.
    static let header: CGFloat = 48
    static let headerCompact: CGFloat = 38
    /// The source app's icon, drawn over the header's trailing edge.
    static let icon: CGFloat = 56
    static let iconCompact: CGFloat = 43
    static let radius: CGFloat = 10
}
